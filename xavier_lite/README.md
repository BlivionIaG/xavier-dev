# xavier_lite

PagedAttention-lite W4A16 inference server for **Jetson AGX Xavier** (sm_72, Volta).

Built on top of [1CatAI/1Cat-vLLM](https://github.com/1CatAI/1Cat-vLLM)'s arch-agnostic
Volta kernels (TurboMind SM70 AWQ GEMM + FlashAttention-2 V100). Targets 2-3x
[llama.cpp](https://github.com/ggerganov/llama.cpp) Q4_0 throughput with ~4
concurrent slots.

## Status

| Phase | Status |
|-------|--------|
| **Phase 1** (re-flash r35.6.5 -> r35.6.1 for CUDA 12.x driver) | **BLOCKED** on manual recovery mode. BSP downloaded, flash script ready. See `scripts/flash/reflash_r3561.sh`. |
| **Phase 2** (port 1Cat-vLLM kernels, build inference server) | **SKELETON READY** - 1002-line Python package, 20/20 host tests passing, Dockerfile + AWQ build script. |
| **Phase 3** (CybrixSystems-style custom BSP for CUDA 12.6) | **BLOCKED** - OE4T does not support Xavier (T194 SoC). 4-6 month BSP port or buy Orin ($1,500-2,000). |

See `docs/projects/xavier-modern-stack.md` for the full roadmap and
`docs/projects/phase2-paged-attention-lite.md` for the Phase 2 design.

## Quick start

```bash
# Install (host-side test only - Jetson build requires Phase 1 re-flash first)
cd /home/user/Projects/infrastructure/xavier
pip install -e xavier_lite/
pip install pytest

# Run tests (no GPU required - uses PyTorch fallback)
pytest xavier_lite/tests/test_xavier_lite.py -v
```

### On the Jetson (after Phase 1 re-flash)

```bash
# 1. Install CUDA 12.4 toolkit
bash scripts/post-install/post_flash_r3561.sh

# 2. Build PyTorch 2.7+ against CUDA 12.4 (4-8 hours)
bash scripts/post-install/build_pytorch.sh

# 3. Build 1Cat-vLLM AWQ kernels for sm_72
bash scripts/post-install/build_awq_kernels.sh

# 4. Download an AWQ model (HF cache, no --local-dir)
huggingface-cli download Qwen/Qwen2.5-7B-Instruct-AWQ

# 5. Run the server
python -m xavier_lite.server.app --model Qwen/Qwen2.5-7B-Instruct-AWQ --port 8000
```

### Docker

```bash
docker build -f xavier_lite/Dockerfile -t xavier-lite:latest .
docker run --runtime nvidia -p 8000:8000 xavier-lite:latest
```

## Architecture

```
FastAPI (OpenAI API) -> Scheduler (4 slots) -> PagedAttention-lite Engine
    -> AWQ GEMM kernel (1Cat-VLLM) + FlashAttention-2 (1Cat-VLLM)
```

## Key insight: arch-agnostic kernels

The 1Cat-vLLM kernels are **arch-agnostic for Volta** (sm_70/sm_72):
- `arch.h` dispatch: `Sm70: Arch<700, 750>` includes sm_72 (720)
- `common.h` auto-defines `TURBOMIND_ARCH_SM70` when `__CUDA_ARCH__ >= 700`
- Volta WMMA PTX `mma.sync.aligned.m8n8k4.row.col.f32.f16.f16.f32` works on both
- Only build flag changes: `-gencode arch=compute_70,code=sm_70` -> `arch=compute_72,code=sm_72`

See `docs/projects/phase2-paged-attention-lite.md` for details.

## Testing

```bash
# Host-side (no GPU, no Jetson)
pytest xavier_lite/tests/test_xavier_lite.py -v -W ignore
```

20 tests covering: AWQ dequantize (8-nibble unpack), PagedKVCache (block
allocation gated on layer_idx==0), scheduler (continuous batching), kernel
fallback (PyTorch matmul), config defaults.

## Repository layout

```
xavier_lite/
  __init__.py
  _exports.py          # convenience exports
  config.py            # ModelConfig, EngineConfig, ServerConfig
  model/
    __init__.py
    awq_loader.py    # AWQ model loader
  engine/
    __init__.py
    paged_kv_cache.py # Paged KV cache
    scheduler.py     # Continuous batching
    forward.py       # Batched forward pass
  server/
    __init__.py
    app.py           # OpenAI-compatible API
  kernels/
    __init__.py      # CUDA kernel bindings
  tests/
    __init__.py
    test_xavier_lite.py # 20 host-side tests
  Dockerfile           # Reproducible build
  README.md            # This file
  pyproject.toml       # Package metadata
```

## License

Apache-2.0
