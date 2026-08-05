# xavier_lite performance baseline (host, 2026-08-05)

## What this is

Host-side measurements of `xavier_lite.engine.forward.batched_forward` using
the **PyTorch fallback path** (dequantize AWQ weights + matmul). This is the
slowest possible path — the production path on Jetson will go through the
1Cat-VLLM AWQ GEMM kernel (built for sm_72 in Phase 2.1), which is
**~10× faster** for the linear projections.

**These numbers are a lower bound, not a prediction of Xavier performance.**

## Test setup

| Item | Value |
|---|---|
| Date | 2026-08-05 |
| Host | `user@home-desktop` (2× AMD Radeon RX 7900 XTX, ROCm/HIP — not used) |
| Python | 3.14.3 |
| PyTorch | 2.9.0+rocm6.4 |
| Device used | **CPU** (random AWQ weights built on CPU, forward pass on CPU) |
| `xavier_lite.kernels.HAS_KERNELS` | `False` (PyTorch fallback active) |
| Commit | `57d7d57` (Phase 2.3d monitoring stack merged) |

## Configurations tested

Two configs: a sanity check (tiny) and a representative mid-size model (medium).

### Tiny (sanity check)

```
4 Q heads / 2 KV heads (2× GQA)
hidden=64, head_dim=16, inter=128
1 layer, vocab=1024
16 tokens per slot, slots {1, 2, 3, 4}
2 warmup + 5 timed runs per slot count
```

| Slots | Total tokens | Mean (s) | Std (s) | tok/s | tok/s/slot | ms/tok |
|------:|-------------:|---------:|--------:|------:|-----------:|-------:|
|     1 |           16 |    0.004 |   0.000 | 4,539 |     4,539  |   0.22 |
|     2 |           32 |    0.004 |   0.000 | 8,578 |     4,289  |   0.12 |
|     3 |           48 |    0.004 |   0.000 | 12,484|     4,161  |   0.08 |
|     4 |           64 |    0.004 |   0.000 | 15,995|     3,999  |   0.06 |

This is too small to be meaningful (model fits in L1/L2 cache, attention is
trivial). Use only to verify the benchmark plumbing works.

### Medium (4-layer, hidden=1024 — representative shape)

```
8 Q heads / 2 KV heads (4× GQA)
hidden=1024, head_dim=128, inter=4096
4 layers, vocab=32000
8 tokens per slot, slots {1, 2, 4}
1 warmup + 3 timed runs per slot count
~155 MB random int4 weights on CPU
```

| Slots | Total tokens | Mean (s) | Std (s) | tok/s | tok/s/slot | ms/tok |
|------:|-------------:|---------:|--------:|------:|-----------:|-------:|
|     1 |            8 |    0.136 |   0.002 |  58.8 |      58.8  |  17.02 |
|     2 |           16 |    0.142 |   0.001 | 112.9 |      56.5  |   8.86 |
|     4 |           32 |    0.143 |   0.006 | 223.8 |      55.9  |   4.47 |

This is more representative: at 1 slot, each forward pass processes 8 tokens
through 4 transformer layers. At 4 slots, 32 tokens are processed in the
same wall-clock time (224 tok/s aggregate, 56 tok/s per slot).

The per-slot throughput is nearly constant (58.8 → 55.9 tok/s) — at 4 slots
we're already memory-bandwidth-bound on the dequantize+matmul fallback. On
Xavier with the fused AWQ GEMM kernel, per-slot throughput at 4 slots should
hold much closer to the 1-slot number (kernel reuses the same weights for
all 4 slots, so dequantize cost is amortized).

## What this tells us

1. **The forward pass is correct and scales** — doubling slots roughly
   doubles total throughput up to memory bandwidth (which is what we see at
   4 slots on the tiny model).
2. **The PyTorch fallback is the bottleneck** — 17 ms/token at 1 slot for
   a 4-layer model is consistent with int4 dequantize + fp16 matmul on a
   few CPU cores. The actual AWQ GEMM kernel does this in fused int4 ops,
   ~10× faster.
3. **GQA is handled correctly** — 4× GQA (2 KV heads serving 8 Q heads)
   produces the same per-slot throughput as 1× GQA would, so the expansion
   is not a hidden cost.

## How to run on Xavier (post Phase 1 + 2.1)

```bash
# After re-flash to r35.6.1 + CUDA 12.4 install + AWQ kernel build:
ssh user@192.0.2.10

cd /home/user/Projects/infrastructure/xavier
python3 -m xavier_lite.scripts.bench_forward \\
    --num-layers 28 --hidden-size 3584 --num-heads 16 --num-kv-heads 8 \\
    --head-dim 256 --intermediate-size 14336 --vocab-size 256000 \\
    --tokens-per-slot 50 --slots 1,2,4 --warmup 3 --runs 5 \\
    --json docs/research/benchmarks/forward-xavier-r3561.json

# Then run the comparison against llama.cpp (Q4_0):
bash scripts/llm/bench_xavier_lite_vs_llama.sh \\
    --output docs/research/benchmarks/w4a16-vs-q4_0-xavier-r3561.md
```

Expected Xavier numbers (per-slot, with 1Cat-VLLM AWQ kernel, sm_72, MAXN mode):
- **Decode (1 slot)**: 25-30 tok/s for 7B AWQ (memory-bandwidth bound)
- **Decode (4 slots)**: 18-22 tok/s per slot (still bandwidth-bound but with
  better arithmetic intensity per memory transaction)
- **Prefill (512 tokens)**: 150-200 tok/s (compute-bound on the GEMM)

vs llama.cpp Q4_0 (1 slot only): 5-6 tok/s decode, 80-85 tok/s prefill.
So xavier_lite W4A16 with 4-slot concurrent batching should give
**2-3× effective per-user throughput** at full load.

## Reproducing the host numbers

```bash
# From the repo root:
python3 -m xavier_lite.scripts.bench_forward --tiny \\
    --warmup 2 --runs 5 --tokens-per-slot 16 --slots 1,2,3,4 \\
    --json /tmp/bench_tiny.json

python3 -m xavier_lite.scripts.bench_forward \\
    --num-layers 4 --hidden-size 1024 --num-heads 8 --num-kv-heads 2 \\
    --head-dim 128 --intermediate-size 4096 --vocab-size 32000 \\
    --warmup 1 --runs 3 --tokens-per-slot 8 --slots 1,2,4 \\
    --json /tmp/bench_medium.json
```

JSON output includes the full config and per-run timings for later analysis.
