"""xavier_lite: PagedAttention-lite inference server for Jetson AGX Xavier.

A W4A16 inference server using 1Cat-vLLM's arch-agnostic kernels for Volta GPUs.
Targets 2-3× llama.cpp throughput with ~4 concurrent slots.

## Quick start (after Phase 1 re-flash + Phase 2 kernel build)

```bash
# 1. Install xavier_lite
cd /home/user/Projects/infrastructure/xavier
pip install -e xavier_lite/

# 2. Download an AWQ model (uses HF cache, no --local-dir)
huggingface-cli download Qwen/Qwen2.5-7B-Instruct-AWQ

# 3. Run the server
python -m xavier_lite --model Qwen/Qwen2.5-7B-Instruct-AWQ --port 8000

# 4. Test it
curl -X POST http://localhost:8000/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "Qwen/Qwen2.5-7B-Instruct-AWQ",
    "messages": [{"role": "user", "content": "Hello!"}],
    "max_tokens": 100
  }'
```

## Architecture

```
FastAPI (OpenAI API) → Scheduler (4 slots) → PagedAttention-lite Engine
    → AWQ GEMM kernel (1Cat-VLLM) + FlashAttention-2 (1Cat-VLLM)
```

## Components

- `model/awq_loader.py` — AWQ model loader (HF safetensors → packed W4A16)
- `engine/paged_kv_cache.py` — Paged KV cache (block_size=16)
- `engine/scheduler.py` — Continuous batching scheduler (4 concurrent slots)
- `engine/forward.py` — Batched forward pass
- `server/app.py` — OpenAI-compatible HTTP API (FastAPI + SSE)
- `kernels/` — CUDA kernel bindings (1Cat-vLLM, built for sm_72)

## Build status

- [x] Skeleton code (Phase 2.0)
- [ ] 1Cat-vLLM kernels built for sm_72 (Phase 2.1)
- [ ] AWQ model loader tested with real model (Phase 2.2)
- [ ] Forward pass with kernel calls (Phase 2.3)
- [ ] Continuous batching tested (Phase 2.4)
- [ ] OpenAI API tested (Phase 2.5)
- [ ] Benchmark vs llama.cpp (Phase 2.6)

See `docs/projects/phase2-paged-attention-lite.md` for the full design.
"""
