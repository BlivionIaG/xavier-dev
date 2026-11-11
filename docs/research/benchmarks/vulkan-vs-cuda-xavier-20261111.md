# E0: llama.cpp Vulkan vs CUDA 12.2 on Xavier (2026-11-11) - PARTIAL

Status: ICD probe done; build and benchmarks NOT run (board ethernet unplugged mid-setup). No gate verdict yet.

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
apt on Ubuntu 20.04: `libvulkan-dev` 1.2.131 (too old headers), `glslang-tools` 8.13, no `glslc`. Plan: Vulkan-Headers v1.3.296 + shaderc built from source into `~/llama.cpp-vulkan/sdk`, cmake 3.30.5 tarball at `~/tools/cmake-3.30.5-linux-aarch64`.

## State on the board (partial, may be corrupt)
`~/llama.cpp-vulkan/` created; a foreground `git clone` of src, Vulkan-Headers and shaderc + `git-sync-deps` was killed when the link dropped. Treat all subdirs as possibly incomplete.

## Resume steps
1. `ssh xavier 'rm -rf ~/llama.cpp-vulkan/{src,vkhdr,shaderc}'` (nothing else there).
2. Run the reproducer under nohup: `scp scripts/llm/bench_llama_vulkan.sh xavier:~/llama.cpp-vulkan/ && ssh xavier 'cd ~/llama.cpp-vulkan && nohup bash bench_llama_vulkan.sh > run.log 2>&1 &'`. Adjust model file names in the script to `/mnt/llm-models` first.
3. Fill results table, gates (>=70% continue, <50% abort), power mode MODE_15W_DESKTOP, clocks, noise, temps; then append the E0 section to report 11.

## Results
| model | backend | fa | pp512 | tg128 | %CUDA |
|---|---|---|---|---|---|
| pending | | | | | |
