# How far can CUDA go on the AGX Xavier, and is a 1Cat-vLLM port worth it?

Researched 2026-11-11 (two read-only research agents, claims spot-checked against this repo).
Board: AGX Xavier, sm_72 (8 SMs, 96 KB shared mem/SM), 32 GB LPDDR4 (137 GB/s spec, ~110-114 GB/s
measured D2D), JetPack 5.1.7 / L4T R35.6.5, Ubuntu 20.04, gcc 9.4, glibc 2.31, Python 3.8.10.
Items marked [INFERENCE] were not verified by a source or by us on hardware. Nothing here has
been run on our board yet, except where marked "verified on our board" (section 1, CUDA 12.2, 2026-11-11).

## 1. CUDA ceiling

**Safe ceiling: 12.2 via NVIDIA's compat package (stock 11.4 stays the default).
Practical hack ceiling: 12.4 in an Ubuntu 22.04 container. 12.6+ breaks at runtime.
CUDA 13 cannot target sm_72.** 12.9 is the last toolkit that compiles for sm_72.

| CUDA | Status on Xavier | Evidence |
|---|---|---|
| 11.4.19 (stock) | works | modern llama.cpp builds with `-DCMAKE_CUDA_ARCHITECTURES=72` ([dnewcome/jetson-llm](https://github.com/dnewcome/jetson-llm)) |
| 11.8 | works, official | install confirmed on Xavier ([forum](https://forums.developer.nvidia.com/t/trying-to-update-to-cuda-11-8-on-nvidia-xavier-dev-board/317971)); no deviceQuery found |
| 12.0 / 12.1 | official "compatible" | no Xavier report found |
| **12.2** | **works with caveats (highest safe)** | deviceQuery PASS 12.2/12.2, matrixMul 367 GFlop/s; PyTorch 2.7 built on it ([corupta](https://github.com/corupta/jetson-containers-jp5), [wildlifelabs](https://github.com/wildlifelabs/pytorch-on-jetson)); llama.cpp finds "Xavier, 7.2" ([#13629](https://github.com/ggml-org/llama.cpp/issues/13629)) |
| 12.3 | unsupported | official "X"; no `ubuntu2004` tegra deb (404) |
| **12.4** | works, unofficial (practical max) | deviceQuery PASS, D2D 110.6 GB/s, matrixMul 358 GFlop/s; uses JP6 compat inside 22.04 containers, measured on r35.6.1 (corupta) |
| 12.5 | avoid | PASS but H2D/D2H 3.2 GB/s, D2D 10.7 GB/s; breaks TRT 8.6 headers (corupta) |
| 12.6, 12.8 | broken | error 803 (corupta); NVIDIA: no 12.6 for JP5 |
| 12.9 | broken | deviceQuery segfault (corupta) |
| 13.x | impossible | nvcc dropped offline compile below sm_75 ([NVIDIA](https://developer.nvidia.com/blog/navigating-gpu-architecture-support-a-guide-for-nvidia-cuda-developers)) |

Mechanism: the CUDA Upgrade Package puts `libcuda`, `libnvidia-nvvm`, `libnvidia-ptxjitcompiler`
under `/usr/local/cuda-X/compat`; it only takes effect when that directory is first in
`LD_LIBRARY_PATH` ([NVIDIA blog](https://developer.nvidia.com/blog/simplifying-cuda-upgrades-for-nvidia-jetson-users/)).
NVIDIA's own table lists 11.8-12.2 as compatible on JetPack 5.x and 12.3+ as not
([CUDA for Tegra](https://docs.nvidia.com/cuda/cuda-for-tegra-appnote/index.html)); NVIDIA staff:
"latest upgradable CUDA toolkit for JetPack 5 is 12.2" ([forum](https://forums.developer.nvidia.com/t/cuda-error-system-has-unsupported-display-driver-cuda-driver-combination-code-803/312156)).
TensorRT 8.5.2 works only with 11.4 ([forum](https://forums.developer.nvidia.com/t/how-to-use-tensorrt-after-updating-cuda-11-4-on-jetpack-5-1-2/318211)).
Repos: `ubuntu2004/arm64` has 11.8, 12.0-12.2 only; `ubuntu2204/arm64` (JP6 repo) has 12.4-12.9.

### Errata to ADR 0002 / `docs/projects/xavier-modern-stack.md`

Both say r35.6.5's `nvidia.ko` "hardcodes" CUDA 11.4 and that NVIDIA "downgraded" the driver
after r35.6.1. No source supports this, and Xavier has `nvgpu`, not `nvidia.ko`. `cuDriverGetVersion()==11040`
plus "driver version is insufficient" is what you get when the BSP `libcuda` is loaded instead of
the compat one. [INFERENCE] The **re-flash to r35.6.1 (Phase 1) is probably unnecessary**: test
compat on the current r35.6.5 board first; that costs minutes and needs no recovery mode.

### Procedure: CUDA 12.2 beside 11.4 (verified on our board 2026-11-11, see `cuda-122-install-20261111.md`)

```bash
dpkg --get-selections > ~/pkgs.before; sudo cp -a /etc/apt ~/apt.bak
sudo apt-mark hold nvidia-container-toolkit nvidia-container-toolkit-base libnvidia-container1 libnvidia-container-tools
wget https://developer.download.nvidia.com/compute/cuda/repos/ubuntu2004/arm64/cuda-keyring_1.1-1_all.deb
sudo dpkg -i cuda-keyring_1.1-1_all.deb
printf 'Package: *\nPin: origin developer.download.nvidia.com\nPin-Priority: 100\n' | sudo tee /etc/apt/preferences.d/cuda-low
sudo apt-get update
sudo apt-get install --no-upgrade cuda-toolkit-12-2 cuda-compat-12-2    # NOT the `cuda` metapackage
sudo update-alternatives --set cuda /usr/local/cuda-11.4                # only if /usr/local/cuda flipped
export LD_LIBRARY_PATH=/usr/local/cuda-12.2/compat:/usr/local/cuda-12.2/lib64:$LD_LIBRARY_PATH
python3 -c "import ctypes as c;l=c.CDLL('libcuda.so.1');v=c.c_int();l.cuInit(0);l.cuDriverGetVersion(c.byref(v));print(v.value)"   # expect 12020, 11040 = compat not loaded
```

The hold/pin lines are [INFERENCE] from the forum conflict where installing `cuda` broke
`nvidia-container-toolkit` ([forum 316621](https://forums.developer.nvidia.com/t/cuda-12-2-update-for-jetpack-5-1-2/316621)).
Containers need `-v /usr/local/cuda-12.2:/usr/local/cuda-12.2` and `LD_LIBRARY_PATH` pointing at compat
([wildlifelabs flags](https://raw.githubusercontent.com/wildlifelabs/pytorch-on-jetson/main/test_cuda_docker.sh)).
Network `cuda` metapackage silently picks 12.2; use the versioned local deb for 11.8.

**Rollback (all additive):** unset `LD_LIBRARY_PATH`; `update-alternatives --set cuda /usr/local/cuda-11.4`;
`apt-get purge 'cuda-*-12-2' cuda-compat-12-2`; remove `/etc/apt/preferences.d/cuda-low` and the CUDA
`.list`; `apt-get install --reinstall nvidia-jetpack`; `apt-mark unhold` the container packages;
if apt breaks, diff `dpkg --get-selections` against `~/pkgs.before` and restore `~/apt.bak`.

**Verified on our board (2026-11-11, r35.6.5, no reflash needed):** with `compat` first in `LD_LIBRARY_PATH`,
`cuDriverGetVersion()` = 12020 (11040 without it); nvcc 12.2.140; deviceQuery PASS "Xavier" 7.2, driver/runtime 12.2/12.2;
bandwidthTest PASS; vector-add (`-arch=sm_72`) PASS. apt plan was 53 new packages, 0 removals/upgrades. The host had no
CUDA 11.4 toolkit, so there was no `/usr/local/cuda` alternative to restore (role removes the one 12.2 creates). This
confirms the "re-flash to r35.6.1 is probably unnecessary" inference above for 12.2.

### 12.4 route (practical max, higher risk)

Base `corupta/l4t-jetpack:r35.6.1-22.04`; install `cuda-tegra-repo-ubuntu2204-12-4-local_12.4.1-1_arm64.deb`;
extract `cuda-compat-12-4` from `/var/cuda-tegra-repo-ubuntu2204-12-4-local/` into `/`; run `--runtime nvidia`;
PyTorch 2.7.1, cuDNN 9.10, TRT 8.6.1. Risks: corupta's data is r35.6.1 only; JP6 compat libcuda on an R35
kernel is unsupported; the working range ends at 12.5; flash-attn/flashinfer needed manual patches; no
working Xavier vLLM recipe found (forum, Feb 2026). [INFERENCE] a 12.4-12.9 `nvcc` emitting sm_72 SASS
running on 12.2 compat is untested.

## 2. Other routes and facts

- JetPack 6 on Xavier: not supported ([forum](https://forums.developer.nvidia.com/t/excuse-me-when-will-jetpack-6-be-available-on-agx-xavier/275159)); JP6 wheels target sm_87 only.
- **JetPack 5.1.8 / L4T R35.7 was released 2026-10-30 as the final JP5 release** (same CUDA 11.4 stack)
  ([EOL notice](https://forums.developer.nvidia.com/t/announcing-end-of-life-for-nvidia-jetpack-5-with-the-release-of-jetpack-5-1-8/387449)). Our board is R35.6.5; repo docs call 5.1.7 latest.
- Ubuntu 22.04 on the host: unsupported hack; 22.04 userland in a container works.
- OE4T `kirkstone`/`scarthgap-l4t-r35.x` do cover AGX Xavier (R35.6.4) ([OE4T](https://oe4t.github.io/master/print.html)), contradicting ADR 0002 "Orin only"; they still ship 11.4.
- `dustynv/llama_cpp:r35.4.1-cu126` does not exist; Docker Hub has no `cu12*` tag for r35. `pypi.jetson-ai-lab.dev` returns 410. `scripts/post-install/bootstrap_llm.sh` still uses the dead tag/index.
- llama.cpp today (CUDA 11.4, MAXN, full offload, [dnewcome](https://github.com/dnewcome/jetson-llm)): Qwen3-8B Q4_K_M 13.7 tok/s tg / 277 pp; Qwen2.5-14B Q4_K_M 7.6 / 139; Qwen2.5-Coder-3B 27.6 / 643.

## 3. Porting 1Cat-vLLM (V100/sm_70) to sm_72

**Verdict: use llama.cpp now. Do not port 1Cat-vLLM unless you need speculative decoding (MTP/DFlash2) or
NVFP4/Qwen3.x hybrid models. Expected single-stream gain at most ~1.2x [INFERENCE].**

What it is: [1CatAI/1Cat-vLLM](https://github.com/1CatAI/1Cat-vLLM), a vLLM v1 fork (v1.5.2, 2026-11-06), pins torch 2.10.0,
CUDA 12.8, Python 3.12; the release wheel is x86_64 only and needs glibc >= 2.38. Kernels: TurboMind SM70
(`mma.sync.m8n8k4`, AWQ/GPTQ/NVFP4/FP8), Flash-V100 attention (no `cp.async`/`ldmatrix` on Volta), Marlin-V100;
everything FP16.

sm_72 vs sm_70: same ISA and MMA; `Sm70: Arch<700,750>` already covers 720 and
[PR #803](https://github.com/1CatAI/1Cat-vLLM/pull/803) (2026-10-02) widened the gates (author had no
Jetson hardware to test). You still must compile for sm_72 (cubin is not binary-compatible on Tegra). The
real blockers are the platform:

| Gap | Detail |
|---|---|
| CUDA | 1Cat pins 12.8, unreachable (ceiling 12.2/12.4); torch must be source-built against 12.2/12.4 |
| PyTorch | NVIDIA JP5 index stops at 2.1.0a0 / cp38; source build takes hours (corupta did 2.7.1; torch 2.10 builds with gcc 9.4) |
| Python | stock 3.8; needs >= 3.10 (uv/deadsnakes or a 22.04 container) |
| Triton | no cp38 wheel; build from source; MMAv1 deprecated so Triton ops use FMA (no tensor cores) on sm_72 |
| Deps | `requirements/cuda.txt` pins flashinfer, tilelang, cutlass-dsl[cu13], humming-kernels[cu13]; must be stripped/verified |
| Flash-V100 | 96 KB shared-memory wall on head_dim=128 prefill; Xavier has the same 96 KB |
| Memory | no NVML (vLLM tolerates it); `--no-mmap` and `GGML_CUDA_NO_VMM=1` needed on Xavier for llama.cpp |

Bandwidth reality: ceiling at 113 GB/s is about 24 tok/s for a 4.7 GB 7-8B 4-bit model and about 15 tok/s for a
7.5 GB 12B. llama.cpp reaches roughly 64 GB/s (57%). PagedAttention gives nothing here (4 slots x 4k ctx of a
7B model is about 1 GB KV in 32 GB). llama.cpp's MMVQ already handles batches up to 8 with one weight read.

Alternatives: LMDeploy TurboMind (same kernel ancestry; corupta built 0.8.0 for Xavier and reports AWQ works, no
numbers; needs r35.6.1, CUDA 12.2-12.4, Python 3.12, torch 2.7); old vLLM 0.6.6 + xformers (~90 tok/s on V100,
predates Qwen3, container build fails at triton on Jetson); MLC (no working 0.20 on Xavier); TensorRT-LLM (not
viable); ExLlamaV3 sm_70 is an open PR only.

### Plan (ranked)

1. **llama.cpp, half a day** (CUDA 11.4):
   ```bash
   sudo nvpmodel -m 0 && sudo jetson_clocks      # needs an ADR/approval: repo rule says do not change nvpmodel
   pip install cmake                              # stock cmake 3.16 is too old
   cmake -B build -DGGML_CUDA=ON -DCMAKE_CUDA_ARCHITECTURES=72 -DGGML_NATIVE=OFF && cmake --build build -j8
   GGML_CUDA_NO_VMM=1 ./build/bin/llama-bench -m m.gguf -ngl 99 -fa 0,1 --mmap 0 -p 512 -n 128
   ./build/bin/llama-server -m m.gguf -ngl 99 -fa on --no-mmap -np 4 -c 16384
   ```
   Benchmark pp512 with and without `-DGGML_CUDA_FORCE_MMQ=ON`: llama.cpp's Volta MMA path is compiled only for
   `__CUDA_ARCH__ == 700`, so on sm_72 prompts of 64+ tokens go through cuBLAS FP16.
2. **CUDA 12.2 compat test** (10 minutes, no flashing) from section 1, before any re-flash decision.
3. **LMDeploy TurboMind AWQ** via corupta's recipe, 2-4 days, only if step 1 leaves a clear gap.
4. **1Cat-vLLM source build**, 1-3 weeks, only if step 3 shows a clear win. Order of validation:
   `flash_attn_v100` import, TurboMind AWQ GEMM against a dequantized reference, then Qwen2.5-7B-AWQ.
   Build with `TORCH_CUDA_ARCH_LIST=7.2 CMAKE_CUDA_ARCHITECTURES=72 MAX_JOBS=3` and a trimmed `requirements/cuda.txt`.

## 4. State of this repo's own Volta work (verified 2026-11-11)

- `xavier_lite/kernels/__init__.py` imports `xavier_lite.kernels.awq_gemm` / `flash_attn_v100`, which do not
  exist, so `HAS_KERNELS` is always False (the file itself says "NOT YET BUILT").
- `xavier_lite/model/awq_loader.py` assumes `qweight[out, in/8]` with a -8 offset; real AWQ is
  `qweight[K, M//8]` with an interleaved nibble order ([vLLM awq_triton](https://raw.githubusercontent.com/vllm-project/vllm/main/vllm/model_executor/layers/quantization/awq_triton.py)). The 109 tests exercise synthetic data only, so they say nothing about real checkpoints.
- Performance claims in its docs (25-30 tok/s) exceed the ~21 tok/s bandwidth ceiling for the 7.2 GB model
  described there. [INFERENCE: from the research agent's arithmetic, not re-derived]
- `scripts/post-install/build_awq_kernels.sh` patches strings that no longer exist and calls a
  `csrc/sm70_turbomind/setup.py` that does not exist (TurboMind builds inside the root CMake).
  [from the research agent; not re-checked line by line]

| xavier_lite component | 1Cat-vLLM equivalent |
|---|---|
| `awq_linear` | `torch.ops._C.uint4_sm70_prepare` + `vllm._sm70_ops` TurboMind GEMM (layout-conversion step, not a raw qweight call) |
| `flash_attn_paged` | `flash_attn_v100.flash_attn_decode_paged` / paged prefill |
| `awq_loader` | `sm70_turbomind.unpack_gptq_weight` / vLLM AWQ loader |
| `paged_kv_cache` + `scheduler` | vLLM v1 KV manager, prefix cache, chunked prefill |
| `rms_norm` / `rope` / SwiGLU | `vllm._C` ops |
| `server` / `metrics` | vLLM OpenAI server + Prometheus |

If 1Cat is ever used, every row has a vLLM equivalent and `xavier_lite`'s engine becomes redundant.
