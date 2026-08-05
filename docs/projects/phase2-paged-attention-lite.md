# Phase 2: PagedAttention-lite Inference Server for Xavier (sm_72)

**Status:** Design phase (can start immediately after Phase 1 re-flash)
**Target:** 2-3× llama.cpp throughput with W4A16 models and ~4 concurrent slots
**Engine:** Ported 1Cat-vLLM kernels (arch-agnostic, just need build flag change)

---

## Architecture

```
┌─────────────────────────────────────────────────────────────┐
│                   FastAPI HTTP Server                        │
│  OpenAI-compatible API (/v1/chat/completions, /v1/models)   │
│  SSE streaming for token-by-token responses                  │
└──────────────────────┬──────────────────────────────────────┘
                       │
┌──────────────────────▼──────────────────────────────────────┐
│              Continuous Batching Scheduler                   │
│  - Request queue (asyncio)                                  │
│  - Slot manager (4 concurrent slots)                        │
│  - Iteration loop: schedule → forward → yield tokens         │
└──────────────────────┬──────────────────────────────────────┘
                       │
┌──────────────────────▼──────────────────────────────────────┐
│              PagedAttention-lite Engine                      │
│  - AWQ model loader (HF safetensors → AWQ)                  │
│  - Paged KV cache (block_size=16, page table per slot)      │
│  - Forward pass: TurboMind SM70 GEMM + FlashAttention-2     │
│  - Sampling: greedy + top-p + top-k + temperature           │
└──────────────────────┬──────────────────────────────────────┘
                       │
┌──────────────────────▼──────────────────────────────────────┐
│              CUDA Kernels (from 1Cat-vLLM)                   │
│  - csrc/sm70_turbomind/ops/awq_sm70_gemm.cu (build sm_72)  │
│  - flash-attention-v100/kernel/*.cu (build sm_72)          │
│  - Volta WMMA PTX: mma.sync.aligned.m8n8k4                 │
└─────────────────────────────────────────────────────────────┘
```

---

## Components

### 1. AWQ Model Loader
- Read HuggingFace safetensors (`.safetensors`)
- Dequantize AWQ W4A16 weights: `weight_fp16 = scale * (qweight - zero_point)`
- Pack for GEMM: int4 weights in `int32` format
- Move to GPU in pinned memory
- **File**: `xavier_lite/model/awq_loader.py`

### 2. Paged KV Cache
- Block size: 16 tokens
- Page table per slot: `slot_id → [block_id, ...]`
- Total blocks: 2048 (configurable), ~1 GB at f16
- **File**: `xavier_lite/engine/paged_kv_cache.py`

### 3. Continuous Batching Scheduler
- 4 concurrent slots
- Iteration loop:
  1. Collect new requests from queue
  2. Assign to free slots
  3. Run forward pass for all active slots (batched)
  4. Yield generated tokens to clients
  5. Free slots where `finish_reason` is set
- **File**: `xavier_lite/engine/scheduler.py`

### 4. Forward Pass (PagedAttention-lite)
- Embedding lookup
- For each layer:
  - RMSNorm
  - QKV projection (AWQ GEMM)
  - FlashAttention-2 with paged KV
  - Output projection (AWQ GEMM)
  - FFN: gate + up + down (3× AWQ GEMM)
- LM head
- **File**: `xavier_lite/engine/forward.py`

### 5. OpenAI-Compatible HTTP API
- `POST /v1/chat/completions` — chat (with messages array)
- `POST /v1/completions` — text completion
- `GET /v1/models` — list models
- SSE streaming for token-by-token
- **File**: `xavier_lite/server/app.py`

---

## Build System

### 1Cat-vLLM kernel build (sm_72)

```bash
# Set arch to sm_72 (Xavier)
export TORCH_CUDA_ARCH_LIST="7.2"
export FLASH_ATTN_V100_CUDA_ARCH_LIST="7.2"

# Build flash-attention-v100
cd flash-attention-v100
# Edit setup.py: change "arch=compute_70,code=sm_70" to "arch=compute_72,code=sm_72"
pip install -e .

# Build awq_sm70_gemm (via PyTorch CUDAExtension)
cd ../csrc/sm70_turbomind
# Edit build config: change SM70_TURBOMIND_ARCHS from "7.0" to "7.2"
# Edit setup.py: change MARLIN_SM70_ARCHS from "7.0" to "7.2"
python setup.py build_ext --inplace
```

### CMakeLists.txt changes (root)

```cmake
# Change "7.0" to "7.2" in these lines:
cuda_archs_loose_intersection(SM70_TURBOMIND_ARCHS "7.2" "${CUDA_ARCHS}")
cuda_archs_loose_intersection(MARLIN_SM70_ARCHS "7.2" "${CUDA_ARCHS}")
```

---

## Benchmark Plan

Compare against llama.cpp Q4_0 baseline (6 t/s gen, 83 t/s pp):

| Metric | llama.cpp Q4_0 | xavier-lite W4A16 | Speedup |
|--------|----------------|-------------------|---------|
| Single-stream tg128 | 6.2 t/s | ~10-12 t/s (est) | 1.6-2× |
| 4-stream concurrent tg128 | 6.2 t/s (serialized) | ~6-8 t/s (est, shared) | 1-1.3× |
| Total throughput 4-stream | 6.2 t/s | ~24-32 t/s (est) | 4-5× |
| pp512 single | 83 t/s | ~80-100 t/s (est) | 1-1.2× |
| pp512 batch=4 | ~20 t/s (est) | ~80-100 t/s (est) | 4-5× |

**Expected**: 2-3× total throughput at 4 concurrent slots, driven by
batching efficiency and AWQ's better memory access pattern vs Q4_0.

---

## Timeline

| Week | Task |
|------|------|
| 1 | Build 1Cat-vLLM kernels for sm_72, verify compilation |
| 1 | Write AWQ model loader, test with Gemma 2 9B AWQ |
| 2 | Write PagedAttention-lite engine, test forward pass |
| 2 | Write continuous batching scheduler, test multi-slot |
| 3 | Write FastAPI server, test OpenAI API |
| 3 | Benchmark vs llama.cpp, write report |

**Total: 3 weeks** (revised from 3-4 due to arch-agnostic kernel finding)

---

## Open Questions

1. Does the 1Cat-vLLM `awq_sm70_gemm` kernel work with Gemma 4 12B
   (vs the V100-tested models)? Need to test.
2. Does FlashAttention-2 V100 work with sm_72 paged KV cache? Need
   to verify the `fused_mha_forward_paged.cu` kernel.
3. What's the memory overhead of the PagedAttention-lite engine?
   Target: 4 concurrent × 4K context = 4 × 1 GB KV = 4 GB
4. Can we use `huggingface-cli download` for AWQ models? Yes, same
   pattern as current setup.

---

## Dependencies

- PyTorch 2.7+ (built in Phase 1)
- CUDA 12.4 toolkit (installed in Phase 1)
- 1Cat-vLLM kernels (built in this phase)
- FastAPI + uvicorn (Python packages)
- safetensors (Python package)
- pydantic (Python package)
