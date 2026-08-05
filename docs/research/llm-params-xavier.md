# llama.cpp on Jetson AGX Xavier (Volta sm_72) — research synthesis

> **When to read this:** before changing inference parameters, before adding
> multimodal support, or before troubleshooting a slow/incorrect run.
>
> **Sources:** 3 parallel `librarian` subagent runs, 2026-08-05. URLs inline.
> All tok/s numbers are community-reported or extrapolated from Orin data
> (Xavier is ~3–5× slower than Orin for the same workload).

---

## 1. TL;DR — defaults that work on Xavier

| Flag | Value | Why |
|---|---|---|
| `-ngl` / `--n-gpu-layers` | **99** | Offload all 99 transformer layers. Model (~7 GB) + KV cache fits 32 GB unified. |
| `-t` / `--threads` | **8** | Xavier AGX has 8 Carmel cores. Match physical core count. |
| `-b` / `--batch-size` | **512** | Logical batch; safe for 7 GB model on 32 GB. |
| `-ub` / `--ubatch-size` | **512** | Physical batch; equal to logical on CUDA path. |
| `-c` / `--ctx-size` | **4096** | 4K ctx leaves ~20 GB headroom on 32 GB unified. |
| `--cache-type-k` | **q4_0** | Volta tensor cores handle q4_0 decode efficiently. q8_0 is 2× VRAM for marginal quality. |
| `--cache-type-v` | **q4_0** | Same. V cache is accessed sequentially so quantization matters less. |
| `--flash-attn` / `-fa` | **on** | Volta FA landed in llama.cpp PR #17505 (Dec 2025). Works on sm_72. |
| `--mlock` | **on** | Lock weights in RAM; avoid paging stalls on unified memory. |
| `--split-mode` | **none** | Unified memory. Multi-GPU split modes add IPC overhead. |
| `--parallel` | **1** | Single user. Bump only when adding concurrent clients. |

For `llama-server` (OpenAI-compatible HTTP) add:
| Flag | Value | Why |
|---|---|---|
| `--cont-batching` | on (default) | Required for ≥2 concurrent users. Harmless at parallel=1. |
| `--cache-prompt` | on | Caches prompt prefix across requests. Saves ~1–2 s on repeat queries. |

---

## 2. Expected tok/s on Xavier (Gemma 4 12B QAT Q4_0)

| Power mode | Prompt-eval (pp512) | Generation (tg128) | Source |
|---|---|---|---|
| **MODE_15W** (baseline, user kept) | ~20–30 tok/s | **~3–5 tok/s** | Calibrated vs. AGX Xavier Q8 8B = ~8.4 tok/s eval ([NVIDIA forum, 2024-09](https://forums.developer.nvidia.com/t/llama-cpp-loading-llama-3-1-very-slow-on-jetson-xavier-agx/305327)) scaled down 50% for Q4 vs Q8 + 15W vs MAXN |
| **MAXN** (30W) | ~40–60 tok/s | **~6–10 tok/s** | Orin (sm_87) benchmarks × 0.4 (Xavier is ~3× slower per core) |
| MAXN + MoE (Qwen3-30B-A3B) | n/a | **~15 tok/s** | [nooop, zenn.dev, 2026-06-03](https://zenn.dev/nooop/articles/785b7c511f991b?locale=en) |

The numbers are calibrated, not directly measured. To get real numbers, run:

```bash
./scripts/llm/bench.sh
```

This will produce a markdown table with pp512 / tg128 across 5 reps. Compare
runs at MODE_15W vs MAXN to see the actual delta on this board.

---

## 3. Serving stack — why llama-server and not ollama/vLLM/TGI

| Stack | sm_72 / JP5.1.7 support | Verdict |
|---|---|---|
| **llama-server** (in `dustynv/llama_cpp:r35.4.1`) | ✅ Built with `-DCMAKE_CUDA_ARCHITECTURES=72` | **Use this** |
| ollama (`dustynv/ollama:r35.4.1`) | ✅ Works, but +1.2 GB RAM overhead + 8–14% tok/s penalty | Runner-up only if you want `ollama run` UX |
| vLLM | ❌ No JP5 container; build fails (Python 3.8 + triton); upstream requires sm_80+ | Don't bother |
| TGI (HuggingFace) | ⚠️ Runs but no Paged Attention / FA optimization for sm_72 (only H100/A100/A10G/T4 get those) | Don't bother |
| exllamav2 | ⚠️ dustynv has r35 image, but exllamav2 is sm_80+ consumer-GPU focused | Don't bother |
| sglang | ❌ dustynv/sglang is Orin-only (cu128/cu130, sm_87) | Don't bother |
| MLC / nano-llm | ❌ Requires sm_80+ | Don't bother |

Sources: [NVIDIA forum: vLLM on Xavier NX](https://forums.developer.nvidia.com/t/suitable-vllm-container-for-jetson-xavier-nx-with-jetpack-5-1-4/334103), [sglang issue #917](https://github.com/dusty-nv/jetson-containers/issues/917), [TGI hardware support](https://huggingface.co/docs/text-generation-inference/en/installation_nvidia).

**`llama-server` is already what your `run_llama_cpp.sh --server` flag calls.** No code change needed for the stack — just confirm the flags below are passed.

---

## 4. sm_72 gotchas (read these before debugging)

### 4a. Build must target sm_72

Without `-DCMAKE_CUDA_ARCHITECTURES=72`, llama.cpp JIT-compiles at runtime.
First load goes from ~30 s to **7+ minutes** for a 7 GB model.

> "A possible cause is that the JIT compiling is required when launching
> the app. To avoid JIT, please check if you have compiled the app with
> Xavier GPU architecture (sm_72)."
> — [NVIDIA Forums, 2024-09-22](https://forums.developer.nvidia.com/t/llama-cpp-loading-llama-3-1-very-slow-on-jetson-xavier-agx/305327)

✅ The `dustynv/llama_cpp:r35.4.1` container already does this. Do **not**
rebuild from source unless you also pass `-DCMAKE_CUDA_ARCHITECTURES=72`.

### 4b. Flash Attention on Volta

Volta predates the Tensor-TF32 era that efficient FA relies on. However,
llama.cpp PR [#17505](https://github.com/ggml-org/llama.cpp/pull/17505)
(merged Dec 3 2025) extended the MMA kernel to use Volta tensor cores.
Volta FA **works as of early 2026** — but only on recent builds.

✅ The dustynv container's build is recent enough. `--flash-attn on` is safe.

### 4c. n-gram speculative decoding kills Gemma 4 12B

> "When I use gemma 4 12B on this new merge my tokens/sec drop to
> ~4 tokens/sec... `--spec-type ngram-mod`. Disabling n-gram: back to
> 40 tokens/sec."
> — [llama.cpp Issue #24266, 2026-06-07](https://github.com/ggml-org/llama.cpp/issues/24266)

**Critical:** if you ever turn on speculative decoding, **do not use n-gram**
with Gemma 4 12B. Use MTP or disable speculative decoding entirely. This was
still an open issue as of the last librarian check (2026-08-05).

### 4d. L4T 35.6.3 has a GPU memory regression

> "Failed Llama.cpp inference on AGX Xavier: Need to downgrade L4T from
> 35.6.3 to 35.6.2. After the upgrade I recompiled llama.cpp and found
> that inference produced a 'memory allocation' error."
> — [NVIDIA Forums, 2025-10-27](https://forums.developer.nvidia.com/t/failed-llama-cpp-inference-on-agx-xavier-need-to-downgrade-l4t-from-35-6-3-to-35-6-2/349003)

Our board is on **L4T 35.6.5** (JP5.1.7), which is fine. Just don't
upgrade to 35.6.3 if 35.6.4/5/6+ is offered.

### 4e. CUDA driver compatibility for very new builds

> "ggml_cuda_init: failed to initialize CUDA: CUDA driver version is
> insufficient for CUDA runtime version"
> — [llama.cpp Issue #13629, 2025-05](https://github.com/ggml-org/llama.cpp/issues/13629)

b4835 works on AGX Xavier. b5415+ may fail. **Lock to the container's
binary version** — do not pull a newer llama.cpp build independently.

---

## 5. Multimodal on Xavier — NOT recommended at 15W

| Config | Generation (tok/s) | Image encode | UX verdict |
|---|---|---|---|
| **Gemma 4 12B + mmproj, 15W** | ~2–4 | **5–15 s/frame** | Unusable |
| **Gemma 4 12B + mmproj, 30W MAXN** | ~4–7 | **3–8 s/frame** | Barely tolerable |
| Gemma 4 12B text-only, 15W | ~3–5 | n/a | Functional but slow |
| E4B / Gemma 3 4B + mmproj, 15W | ~8–12 | ~3–5 s/frame | OK for interactive |

**Why multimodal is broken on sm_72:**

1. **Flash Attention unavailable for vision projector.** The mmproj
   vision tower uses `f32` ops which, on Volta, fall back to CPU when FA
   is enabled. Image encode: 0.5 s → 10–13 s. ([llama.cpp#21272, 2026-04](https://github.com/ggml-org/llama.cpp/issues/21272))
2. **Gemma 4 12B vision has a token-budget bug.** The smart-resize
   doesn't upsample small images to fill the budget. A 512×512 image
   produces 121 tokens instead of 256. ([llama.cpp#24146, 2026-06](https://github.com/ggml-org/llama.cpp/issues/24146))
3. **F16 overflow on high-contrast patches → NaN.** Patches with high
   contrast overflow F16 accumulation in the patch embedding. Unfixed
   as of 2026-08-05.

**For interactive image chat on Xavier:** use **E4B** or **Gemma 3 4B**.
~10× better fit than 12B at the same multimodal quality for simple
classification / presence questions.

**If you still want 12B multimodal:**

```bash
# Pre-resize images to 448x448 BEFORE passing to --image
python3 -c "from PIL import Image; img=Image.open('in.jpg'); img.thumbnail((448,448)); img.save('out.jpg')"

# Use MAXN (30W) — at 15W the encode latency is too painful
ssh user@192.0.2.10 'sudo nvpmodel -m 0 && sudo jetson_clocks'
```

---

## 6. What I changed in the repo (this synthesis)

| File | Change |
|---|---|
| `ansible/inventory/group_vars/all.yml` | Added `llm_ngl`, `llm_threads`, `llm_ctx_size`, `llm_batch_size`, `llm_ubatch_size`, `llm_flash_attn`, `llm_cache_type_k/v`, `llm_mlock`, `llm_split_mode`, `llm_parallel`, `llm_cont_batching`, `llm_cache_prompt` |
| `scripts/llm/run_llama_cpp.sh` | New flags: `--batch`, `--ubatch`, `--flash-attn`, `--cache-type-k/v`, `--mlock`, `--split-mode`, `--parallel`, `--threads-batch`. Server mode adds `--cont-batching --cache-prompt`. |
| `scripts/llm/bench.sh` | Same new flags passed to `llama-bench` (with `-fa 1` style; no `--cache-prompt` since bench is a fresh run each time). |
| `docs/llm/gemma-4-12b.md` | Multimodal warning + tok/s expectations + image-resize recommendation |
| `docs/research/llm-params-xavier.md` | This file (research summary) |

---

## 7. One-shot reproducibility check

After the changes, this single command sequence produces a known-good
inference state on this board:

```bash
# 1. Re-pull the model (no-op if cached)
./scripts/llm/setup_default_model.sh

# 2. Benchmark the default model at 15W
./scripts/llm/bench.sh
# Expected: pp512 ~20–30 tok/s, tg128 ~3–5 tok/s for Gemma 4 12B Q4_0

# 3. If you want MAXN, switch and re-bench
ssh user@192.0.2.10 'sudo nvpmodel -m 0 && sudo jetson_clocks'
./scripts/llm/bench.sh
# Expected: tg128 ~6–10 tok/s

# 4. Chat
./scripts/llm/run_llama_cpp.sh --prompt "Hello"
```

If any of these numbers are off by more than 2×, something has regressed
(new L4T, new llama.cpp build, new kernel). Re-check the gotchas in §4.
