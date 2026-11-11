# E0: llama.cpp Vulkan vs CUDA 12.2 on Xavier (2026-11-11) - PARTIAL

Status: COMPLETE. Gate verdict: CONTINUE (Qwen3-8B Vulkan tg = 75-79% of CUDA, >= 70%).

## Vulkan ICD on stock L4T R35.6.5 (works for compute, no DISPLAY needed)
- `/etc/vulkan/icd.d/nvidia_icd.json` -> `libGLX_nvidia.so.0` (in `/usr/lib/aarch64-linux-gnu/tegra/`), declared API 1.3.212. No `/usr/share/vulkan/icd.d`.
- Packages already present: `nvidia-l4t-3d-core`, `nvidia-l4t-libvulkan` (loader 1.3.204), `vulkan-tools` 1.2.131 (`vulkaninfo --summary` unsupported in this old version; plain `vulkaninfo` used). Nothing installed by us so far.
- Device: `NVIDIA Tegra Xavier (nvgpu)`, INTEGRATED_GPU, vendor 0x10de, apiVersion 1.3.212, driverVersion 0x8c18140.
- subgroupSize 32 (min=max=32, subgroup size control true); ops: basic, vote, arithmetic, ballot, shuffle, shuffle-relative, clustered, quad, partitioned (NV).
- maxComputeSharedMemorySize 49152; maxComputeWorkGroupInvocations 1536; maxStorageBufferRange 4 GiB-1; maxMemoryAllocationSize 0xffe00000 (~4 GiB - 2 MiB) per allocation.
- Heaps: [0] 30.26 GiB device-local (budget ~24.2 GiB at probe), [1] 672 MiB device-local. Unified memory, 32 GB-class.
- Exposed: VK_KHR_16bit_storage, 8bit_storage, shader_float16_int8 (shaderFloat16, shaderInt8 true), shaderInt16/Int64, VK_KHR_shader_integer_dot_product, bufferDeviceAddress, vulkanMemoryModel, push_descriptor, synchronization2, maintenance4, subgroup_extended_types, EXT_shader_atomic_float.
- NOT exposed: VK_KHR_cooperative_matrix, VK_NV_cooperative_matrix (no tensor-core path; matches the report 11 prefill expectation).
- Note: the 4 GiB maxMemoryAllocationSize cap (risk R4) means llama.cpp must split weights across buffers; ggml-vulkan handles this via max buffer size, to be confirmed with an 8B model.

## Host toolchain finding
apt on Ubuntu 20.04: `libvulkan-dev` 1.2.131 (too old headers), `glslang-tools` 8.13, no `glslc`. Done: Vulkan-Headers v1.3.296 + shaderc (glslc) built from source (~1 h at -j4) plus SPIRV-Headers installed from shaderc/third_party into `~/llama.cpp-vulkan/sdk`, cmake 3.30.5 tarball at `~/tools/cmake-3.30.5-linux-aarch64`.

## Build
`~/llama.cpp-vulkan/build/bin/{llama-bench,llama-cli}` (llama.cpp aa75ff323 / b12282, same commit as the CUDA baseline, `-DGGML_VULKAN=ON`, gcc 9.4, cmake 3.30.5 tarball at `~/tools`, `nice -n 10 -j4`; shaderc ~1 h + llama.cpp ~1 h wall). Source cloned separately into `~/llama.cpp-vulkan/src`; the CUDA tree was untouched. Build fixes (in the script): SPIRV-Headers must be installed as a CMake package (`CMAKE_PREFIX_PATH=$SDK`), and `<spirv/unified1/spirv.hpp>` needs `CPLUS_INCLUDE_PATH=$SDK/include`.
Packages installed via apt: **none** (vulkan-tools 1.2.131 and libvulkan-dev were already present). Built from source into `~/llama.cpp-vulkan/sdk`: glslc (shaderc, git master), SPIRV-Headers; Vulkan-Headers v1.3.296 in `~/llama.cpp-vulkan/vkhdr`. The shaderc build tree was deleted afterwards (the script re-clones it only if `sdk/bin/glslc` is missing); `~/llama.cpp-vulkan` is 1.2 GB.
llama.cpp detects: `uma: 1 | rebar: 1 | fp16: 1 | bf16: 0 | warp size: 32 | shared memory: 49152 | int dot: 1 | matrix cores: none`.

## Method
`llama-bench -ngl 99 -fa {0,1} -p 512 -n 128 -r 3`, CUDA 12.2 build (`cuda12-env`, `~/llama.cpp-cuda122/build-default`) and Vulkan build run back to back in one session (2026-11-11 ~22:30 UTC, after the reboot into stock Ubuntu). Power mode `MODE_15W_DESKTOP` unchanged (GPU max 675.75 MHz, idle 318.75 MHz), no `jetson_clocks`. Thermal zones 44-50 C before and after the runs (no sign of throttling; GPU clock under load not sampled). Raw logs: `~/llama.cpp-vulkan/logs/` (`env.txt` has full vulkaninfo).

## Results (tok/s, mean of 3 reps)
| model (Q4_K_M) | backend | fa | pp512 | tg128 | %CUDA pp | %CUDA tg |
|---|---|---|---|---|---|---|
| Qwen3-8B | CUDA | 0 | 149.56 | 8.46 | 100 | 100 |
| Qwen3-8B | Vulkan | 0 | 51.64 | 6.71 | 34.5 | 79.3 |
| Qwen3-8B | CUDA | 1 | 150.86 | 9.07 | 100 | 100 |
| Qwen3-8B | Vulkan | 1 | 53.40 | 6.85 | 35.4 | 75.5 |
| Qwen2.5-7B | CUDA | 0 | 158.28 | 8.78 | 100 | 100 |
| Qwen2.5-7B | Vulkan | 0 | 56.73 | 7.20 | 35.8 | 82.0 |
| Qwen2.5-7B | CUDA | 1 | 158.38 | 9.17 | 100 | 100 |
| Qwen2.5-7B | Vulkan | 1 | 58.11 | 7.28 | 36.7 | 79.4 |
| Llama-3.2-3B | CUDA | 0 | 353.11 | 17.87 | 100 | 100 |
| Llama-3.2-3B | Vulkan | 0 | 122.98 | 15.18 | 34.8 | 84.9 |
| Llama-3.2-3B | CUDA | 1 | 353.80 | 19.16 | 100 | 100 |
| Llama-3.2-3B | Vulkan | 1 | 128.68 | 15.52 | 36.4 | 81.0 |

CUDA numbers reproduce the earlier baseline (Qwen3-8B fa1 pp 151 / tg 9.04; 3B tg ~19; Qwen2.5-7B ~158 / 9.1). Run-to-run noise: reported stddev <= 0.05 tok/s on tg and <= 4.9 on pp (CUDA 3B), Vulkan <= 0.05, i.e. under 1.5% everywhere. Vulkan fa=1 gives only +1-5% over fa=0 (CUDA fa=1 gains ~5-7% on tg). An earlier `-r 1` quick run (3B fa1) gave 127.89 / 15.46 Vulkan and 348.10 / 19.10 CUDA, consistent.

## Correctness
`llama-cli -st --simple-io -s 1 --temp 0 -n 32 -p "The capital of France is"` (this llama.cpp removed `-no-cnv`; the chat template is applied identically on both backends): the generated text is identical between CUDA and Vulkan for all three models (3B "Paris.", Qwen2.5-7B "The capital of France is Paris.", Qwen3-8B the same thinking text), no garbage. The prompt/generation t/s printed by llama-cli (includes warm-up) are not benchmark numbers.

## 4 GiB allocation cap (risk R4)
The ICD reports `maxMemoryAllocationSize` 0xffe00000 (~4 GiB) and `maxStorageBufferRange` 4 GiB-1. Qwen3-8B (4.68 GiB) and Qwen2.5-7B (4.36 GiB) with `-ngl 99` load and run correctly, so the cap does not block 8B models on the 32 GB board. ggml-vulkan limits buffer size to `max_buffer_size` derived from the driver limits, and llama.cpp then splits larger weights over several buffers [INFERENCE on mechanism; the observed outcome is load success]. Qwen2.5-14B and Gemma-3-12B were not tried.

## Gates (report 11 D1)
- Continue to NVK if Vulkan tg >= 70% of CUDA: Qwen3-8B Q4_K_M tg 75.5% (fa1) / 79.3% (fa0); 7B 79-82%; 3B 81-85%. **Met.**
- Abort if < 50% or allocation caps block loading: neither happened.
- Prefill is only ~35% of CUDA on every model (no coopmat, `matrix cores: none`), the top of report 11's 15-35% range.
- Caveat: this is NVIDIA's closed Tegra Vulkan driver, so it is the API/compiler ceiling for llama.cpp's Vulkan shaders on GV11B, not NVK. An NVK derate of 10-30% would put 8B tg near or below the 70% line.

## Reproduce / location
`scripts/llm/bench_llama_vulkan.sh` (on the board under `nohup setsid`; skips finished steps; logs in `~/llama.cpp-vulkan/logs`). Binaries: `~/llama.cpp-vulkan/build/bin`.
