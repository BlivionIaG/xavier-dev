# E0: llama.cpp Vulkan vs CUDA 12.2 on Xavier (2026-11-11) - PARTIAL

Status: PARTIAL. ICD probe and Vulkan build done; only one quick data point (Llama-3.2-3B, -r 1) measured before the board was needed for E1. Full matrix and Qwen load check pending.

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

## Build (done)
`~/llama.cpp-vulkan/build/bin/llama-bench` (llama.cpp aa75ff323 / b12282, same commit as CUDA, `-DGGML_VULKAN=ON`, gcc 9.4, cmake 3.30.5 tarball). `llama-cli` target was interrupted (not built) so the correctness check is pending. Two build fixes recorded in the script: SPIRV-Headers must be installed as a CMake package (`CMAKE_PREFIX_PATH=$SDK`), and `<spirv/unified1/spirv.hpp>` needs `CPLUS_INCLUDE_PATH=$SDK/include`. Packages installed via apt: none (vulkan-tools, libvulkan-dev already present). Installed by source into `~/llama.cpp-vulkan/sdk`: glslc, SPIRV-Headers. Scratch: `shaderc/`, `vkhdr/` can be deleted after use.
llama.cpp detected: `uma: 1 | fp16: 1 | bf16: 0 | warp size: 32 | shared memory: 49152 | int dot: 1 | matrix cores: none`.

## Results so far (board MODE_15W_DESKTOP, not changed; GPU idles 318 MHz, ramps under load; `-r 1`, same session, no thermal data)
| model | backend | fa | pp512 | tg128 | %CUDA (pp / tg) |
|---|---|---|---|---|---|
| Llama-3.2-3B Q4_K_M | CUDA 12.2 | 1 | 348.10 | 19.10 | 100 / 100 |
| Llama-3.2-3B Q4_K_M | Vulkan (stock Tegra ICD) | 1 | 127.89 | 15.46 | 37 / 81 |

Provisional reading [INFERENCE, single run, one model]: 3B tg is 81% of CUDA, above the 70% continue gate; the gate is defined on Qwen3-8B, which is still unmeasured, as are the 4 GiB allocation cap check and run-to-run noise. No verdict declared.

## Resume steps (E0 resumes after E1)
1. Board up, nothing running. Build exists; to finish `llama-cli`: `ssh xavier 'cd ~/llama.cpp-vulkan && CPLUS_INCLUDE_PATH=$HOME/llama.cpp-vulkan/sdk/include nice -n 10 ~/tools/cmake-3.30.5-linux-aarch64/bin/cmake --build build -j4 --target llama-cli'`.
2. `scp scripts/llm/bench_llama_vulkan.sh xavier:~/llama.cpp-vulkan/ && ssh xavier 'cd ~/llama.cpp-vulkan && (nohup setsid bash bench_llama_vulkan.sh > run.log 2>&1 < /dev/null &)'` (build steps skip; runs 3 models x fa 0/1 x cuda/vulkan, then generation checks into `logs/`). Do not watch with `pgrep -f`; use `kill -0 <pid>`.
3. Fill table, check Qwen3-8B / Qwen2.5-7B load under the ~4 GiB maxMemoryAllocationSize, apply gates (>=70% continue, <50% abort), append E0 section to report 11.
