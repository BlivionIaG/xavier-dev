# LLM Inference Stacks on Jetson Xavier AGX (sm_72)

> Last reviewed: 2026-08-03. See [`hacks.md`](./hacks.md) for build flags, kernels, and memory tuning.
> Versions and reproductions are recorded in `docs/decisions/0001-*.md`.

---

## TL;DR — the rankings

| Rank | Engine | Why |
|---|---|---|
| **1 (primary)** | **llama.cpp** | Only engine with native sm_72 CUDA support. Build with `-DCMAKE_CUDA_ARCHITECTURES=72`. |
| 2 (UX) | Ollama | Wraps llama.cpp. Use if you want a REST API and OCI image management. |
| 3 (alt backend) | MLC-LLM | dusty-nv container, TVM/CUDA. FP8 not supported on Jetson. |
| 4 (alt quant) | exllamav2 | GPTQ/EXL2 via dusty-nv container. No Jetson-specific benchmarks. |
| ❌ | TensorRT-LLM | Requires sm_80+. **Closes the door on Xavier AGX.** |
| ❌ | vLLM | Requires newer CUDA / NVML; no Xavier support. |
| ❌ | TGI | In maintenance mode, heavy, community patches flaking. |

**What to expect on Xavier AGX 32 GB (max-N, jetson_clocks, llama.cpp, 7B Q4_K_M, 2048 ctx):** ~8–12 tok/s generation, ~1500 pp512.

**What to avoid:**
- FP8 models — Volta has no FP8 tensor cores.
- TensorRT-LLM, vLLM, TGI — sm_72 unsupported.
- Pre-built PyTorch wheels without `+nv` suffix — they often lack sm_72 kernels and JIT (slow load).

---

## 1. llama.cpp — primary

### Status
✅ **Working on Xavier AGX.** First-line option.

### Critical build
```
cmake -B build \
  -DGGML_CUDA=ON \
  -DCMAKE_CUDA_ARCHITECTURES=72 \
  -DGGML_CUDA_F16=ON \
  -DGGML_CPU_ARM_ARCH=armv8-a \
  -DGGML_NATIVE=OFF
cmake --build build --config Release -j $(nproc)
```

**Why `-DCMAKE_CUDA_ARCHITECTURES=72`:** without it, llama.cpp's pre-built SASS has no sm_72 path and the kernel JIT-compiles at runtime — first load goes from ~30s to ~7-8 minutes for an 8 GB model. The fix is documented in [llama.cpp#4006](https://github.com/ggerganov/llama.cpp/issues/4006).

### Build flags that matter
- `-DCMAKE_CUDA_ARCHITECTURES=72` — native SASS, fixes slow load.
- `-DGGML_CUDA_F16=ON` — half-precision tensor cores.
- `-DGGML_CUDA_DMMV_X=64` — wider matrix tile.
- `-DGGML_CPU_ARM_ARCH=armv8-a` — explicit ARMv8.
- `-DGGML_NATIVE=OFF` — avoid `-march=native` host-spec tunings.

### Quantization
**Q4_K_M** is the sweet spot for Xavier AGX 32 GB on 7B models:
- ~4.7 GB weights + ~1.5 GB KV cache (4096 ctx) ≈ 6–7 GB resident.
- Higher quality than Q3_K_M, ~20% faster than Q5_K_M.

Other formats: Q5_K_M is fine if you have the memory; Q3_K_M is fast but quality loss. AWQ/GPTQ/EXL2 only matter if you switch to exllamav2.

### FlashAttention
- llama.cpp flag `-fa 1` — ~5–10% tok/s improvement + ~50% KV cache reduction. **Use it.**
- Reduces context-4k KV cache from ~1.5 GB to ~0.75 GB.

### Memory math (Q4_K_M, 7B)
| Context | Weights | KV cache | Total |
|---|---|---|---|
| 2048 | 4.7 GB | ~1.0 GB | ~5.7 GB |
| 4096 | 4.7 GB | ~1.5 GB | ~6.2 GB |
| 8192 | 4.7 GB | ~3.0 GB | ~7.7 GB |

Plenty of headroom on 32 GB Xavier AGX for 7B. A 13B Q4_K_M wants ~9.5 GB model + ~1.5 GB KV @ 4k ctx ≈ 11 GB resident — still fits.

### Common issues
- **Slow first load**: see `-DCMAKE_CUDA_ARCHITECTURES=72` above.
- **CUDA driver/runtime mismatch**: [llama.cpp#13629](https://github.com/ggml-org/llama.cpp/issues/13629). Stay on CUDA 11.4/11.8 from the JetPack.
- **Speed vs Orin**: Orin runs ~3.5× faster per the [llama.cpp scoreboard](https://github.com/ggml-org/llama.cpp/discussions/15013) — that's the hardware ceiling.

---

## 2. Ollama — easiest UX

### Status
✅ Works. Uses llama.cpp under the hood.

### Container
```bash
jetson-containers run $(autotag ollama)
# or: dustynv/ollama:r35.4.1
```

### Pros
- REST API (`/api/generate`, `/api/chat`)
- Model registry (`ollama pull llama3.1:8b-q4_K_M`)
- Easy to swap models

### Cons
- Approximately **half** of llama.cpp raw speed because of the wrapper overhead ([proventusnova benchmark](https://proventusnova.com/blog/llm-inference-jetson-orin-llamacpp-ollama/)).
- New model versions may not be in the JetPack 5 container.

### Use when
- You want a REST API for an app.
- You're fine trading ~50% throughput for ergonomics.

---

## 3. MLC-LLM — TVM/CUDA backend

### Status
✅ Via dusty-nv container.

### Images
```
dustynv/mlc:0.21.0-r36.4.0  # JetPack 6+
dustynv/mlc:0.19.0-r36.4.0  # older
```

For Xavier (JetPack 5): use a dusty-nv JetPack 5 tag.

### Pros
- Multiple backend paths (CUDA, Vulkan, TVM).
- Officially supported by MLC team.

### Cons
- **FP8 not supported on Jetson** ([mlc-llm#3087](https://github.com/mlc-ai/mlc-llm/issues/3087)) — limits latest-quant gains.
- Compilation is involved.

---

## 4. exllamav2 — GPTQ / EXL2

### Status
✅ Via dusty-nv container.

### Images
```
dustynv/exllama:v2-r36.2.0
dustynv/exllama:r35.4.1
```

### Pros
- Fastest quantization format on CUDA when it works ([oobabooga benchmarks](https://oobabooga.github.io/blog/posts/gptq-awq-exl2-llamacpp/)).
- EXL2 bitrate tuning (2–8 bpw).

### Cons
- No Jetson-specific benchmarks.
- RTX 4090 numbers (198 tok/s 7B GPTQ) don't transfer to Xavier.
- Probably ~same as llama.cpp with Q4_K_M on sm_72.

### Pick exllama only if
- You have EXL2 models you specifically want to use.
- Or a particular GPTQ checkpoint has no GGUF equivalent.

---

## 5. TensorRT-LLM — **not supported**

The hard fact. From the [TensorRT-LLM support matrix](https://nvidia.github.io/TensorRT-LLM/reference/support-matrix.html):

> *"GPU Model Architectures: NVIDIA GB200, Blackwell, Grace Hopper, Hopper, Ada Lovelace, Ampere"*

Xavier (Volta, sm_72) is **not in the list**. The only TRT-LLM branch that ever built aarch64 kernels was `v0.12.0-jetson`, targeted at **Orin (sm_87)** — not Xavier. Newer TRT-LLM fails to build aarch64 kernels at all.

NVIDIA's replacement for Jetson is **TensorRT Edge-LLM** — supports **Orin and Thor only**, not Xavier ([GitHub](https://github.com/nvidia/tensorrt-edge-llm)).

**Conclusion:** no TensorRT path on Xavier AGX. Stop looking.

---

## 6. vLLM — **not supported**

- vLLM needs `cublasLT` + tensor cores, requires **sm_80+** for its pre-built kernels.
- vLLM uses NVML for CUDA detection, which doesn't work on Jetson ([vllm#5640](https://github.com/vllm-project/vllm/issues/5640)).
- Pre-built aarch64 wheels **do not exist**. Containers are x86_64 + Orin only; nothing for Xavier.
- Even on Orin, the Marlin GPTQ kernel is missing for sm_87 → falls back to slow CUDA core.

**Conclusion:** use llama.cpp. vLLM is not coming to Xavier AGX.

---

## 7. TGI (text-generation-inference) — **not recommended**

- [Entered maintenance mode](https://github.com/huggingface/text-generation-inference) late 2025.
- Heavy dep tree (PyTorch distributed, NCCL) — problematic on Jetson.
- Community builds for AGX Orin; nothing stable for Xavier AGX.

---

## 8. Quantization format ranking for sm_72

| Format | Quality | Speed | Size (7B) | Hardware req | Use it? |
|---|---|---|---|---|---|
| **Q4_K_M (GGUF)** | Good | Fast | 4.7 GB | Any CUDA | **Default** |
| **Q5_K_M (GGUF)** | Better | -20% | 5.8 GB | Any CUDA | When memory allows |
| Q3_K_M (GGUF) | Fair | Faster | 3.9 GB | Any CUDA | When memory tight |
| EXL2 4.0 bpw | Good | Fast | ~4 GB | exllamav2 | Alternative |
| GPTQ | Good | Fast | variable | exllamav2 | If no GGUF |
| AWQ | Good | Fast | ~4 GB | TRT-LLM/MLC | Not on Xavier AGX |
| FP16 | Best | Baseline | ~14 GB | — | Won't fit 7B + KV on 32 GB |
| FP8 | Good | Fast | ~7 GB | sm_89+ | ❌ no FP8 on Volta |

---

## 9. Container images that work on JetPack 5 / Xavier AGX

```
dustynv/llama_cpp:r35.4.1                 # primary (CUDA 12.6 baked in)
dustynv/ollama:r35.4.1                     # UX wrapper
dustynv/mlc:0.19.0-r36.4.0                 # older MLC, but matches JP5
dustynv/exllama:v2-r36.2.0                 # EXL2; cross-check JP5 tag matches
dustynv/l4t-pytorch:r35.4.1-cp38           # raw PyTorch base
dustynv/jupyterlab:r35.4.1                 # dev environment
```

> **Tag format caveat (verified 2026-08-05 against hub.docker.com):** R35 tags
> are bare (`r<l4t>`); the `<llama_cpp_ver>-r<l4t>-cu<cuda>-<os>` format used
> for R36 (e.g. `0.3.7-r36.4.0-cu128-24.04`) is **not** applied retroactively to
> R35. Pinning `r35.4.1-cu126` or `0.3.7-r35.4.1-cu126` returns 404.

Source: [dusty-nv/jetson-containers](https://github.com/dusty-nv/jetson-containers).

---

## 10. Power-budget guidance

| Mode | nvpmodel | GPU clock | Expected 7B Q4_K_M tok/s |
|---|---|---|---|
| 15 W (default) | -m 2 / 7 | 670 MHz | ~4–6 |
| 20 W | -m 1 | 670 MHz | ~5–7 |
| 30 W MAXN | -m 0 | 1377 MHz | ~8–12 |
| 30 W + jetson_clocks | -m 0 + `jetson_clocks` | 1377 MHz locked | ~10–15 |

**Always run LLM inference on MAXN + jetson_clocks.** See [`hacks.md`](./hacks.md).

---

## 11. References

- [llama.cpp sm_72 fix (issue #4006)](https://github.com/ggerganov/llama.cpp/issues/4006)
- [llama.cpp slow load on Xavier AGX (forum)](https://forums.developer.nvidia.com/t/llama-cpp-loading-llama-3-1-very-slow-on-jetson-xavier-agx/305327)
- [llama.cpp CUDA scoreboard discussion](https://github.com/ggml-org/llama.cpp/discussions/15013)
- [vLLM#5640 — NVML on Jetson](https://github.com/vllm-project/vllm/issues/5640)
- [mlc-llm#3087 — FP8 on Jetson](https://github.com/mlc-ai/mlc-llm/issues/3087)
- [TensorRT-LLM support matrix](https://nvidia.github.io/TensorRT-LLM/reference/support-matrix.html)
- [TensorRT Edge-LLM](https://github.com/nvidia/tensorrt-edge-llm)
- [dusty-nv/jetson-containers](https://github.com/dusty-nv/jetson-containers)
- [Jetson AI Lab: Ollama tutorial](https://www.jetson-ai-lab.com/tutorials/ollama/)
- [proventusnova: Ollama vs llama.cpp on Jetson](https://proventusnova.com/blog/llm-inference-jetson-orin-llamacpp-ollama/)
- [oobabooga: GPTQ vs AWQ vs EXL2 vs llama.cpp](https://oobabooga.github.io/blog/posts/gptq-awq-exl2-llamacpp/)
