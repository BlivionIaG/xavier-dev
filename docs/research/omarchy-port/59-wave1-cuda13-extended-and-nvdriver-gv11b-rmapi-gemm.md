# Report 59 — Wave 1: Upstream-PR Branches, Unlocked `GV11B` RMAPI + Gate 8 + `256^3` WMMA GEMM, and Extended CUDA `13.0.2` Parity

Date: 2026-11-29  
Board: Jetson AGX Xavier 32 GB DevKit (`xavier-board`, `7.3.6-xavier1-gpu` + `dla.dtb`, native login default CUDA `12.6.85`, opt-in CUDA `13.0.2` via `/opt/cuda-13.0`, driver `12060`, **0 reboots**)  
Scope: Upstream-PR-ready fork branches for `nvdriver` and `volta-forever`, Wave 1 `nvdriver` `GV11B` RMAPI unlock + Gate 8 concurrency + tiled `256x256x256` WMMA Tensor Core GEMM, Wave 1 CUDA `13.0.2` extended validation (`cublasLtMatmul` BF16 TC, streams/events/graphs/managed/warp-shuffle, `cuEventElapsedTime_v2`, `xavier-cuda-select`, and `cuda-extended` replay), leak audit, and scrubbed `xavier-os` `v0.2.1` export.

---

## 1. Upstream-PR-Ready Fork Branches (Classic `x86_64` / `V100` Untouched)

Both forks were cleaned, verified, and pushed without opening upstream PRs:

1. **`BlivionIaG/nvdriver` (`feat/arm64-xavier-gv11b`, HEAD `8ac81bd`, forked from `QuixiAI/nvdriver`):**
   - `70567b7`: ARM64 kernel-module target, LP64 ioctl checks, Linux `6.12+`/`7.x` compat.
   - `64314e1`: Tegra194 `GV11B` (`0x15b`) profile (`ArchFamily::Volta`, non-GSP, `MmuFormat::Ver2`, `Architecture::VoltaIntegrated`), `gv11b_fw` `#![no_std]` firmware validators.
   - `069d859`: Opt-in `tegra_gv11b` `platform_driver` + bus-agnostic `rmapi_node` registration.
   - `8ac81bd` (Wave 1): Added `GpuFacts::is_gv11b()` (`(0x150, 0xb)`) and `GpuFacts::is_volta()` (`is_gv100() || is_gv11b()`) in `src/nvidia/src/rmapi/gpu.rs`, enabling `va_space`, `register_memory`, `video_memory`, `channel_device`, and `GpuClasses::control` for `GV11B` (`0x15b`) while leaving `GV100` (`0x140`) and PCIe-only `gpu_needs_attach_registers` (`is_gv100()`) unchanged; added unit test `gv11b_volta_device_and_subdevice_controls_succeed_while_non_volta_is_rejected` in `src/nvidia/src/rmapi/gpu_tests.rs`.
   - Exported into [`xavier_os/ports/nvdriver/patches/0002-tegra194-gv11b-igpu-platform.patch`](../../../xavier_os/ports/nvdriver/patches/0002-tegra194-gv11b-igpu-platform.patch).
   - Verified via [`xavier_os/ports/nvdriver/build_check.sh`](../../../xavier_os/ports/nvdriver/build_check.sh): `2` `nv-rs-abi` + `860` `nv-rs-core` unit tests + `8` integration suites, `95` PCI mock checks (`physical_device_access: false`), `platform_driver.c` host fixture, `check_kernel_module.py --object-only` (`largest_stack = 1040`), `aarch64-elf-gcc -Werror` on `ioctl_policy.h` & `platform_driver.c` PASS.
2. **`BlivionIaG/volta-forever` (`feat/aarch64-xavier-sm72`, HEAD `624fc51`, forked from `nbald/volta-forever`):**
   - Clean pure-text branch keeping `scripts/build.sh`, `kernels.fatbin`, `kernels.manifest`, and `x86_64` `V100` `PINNED_DEFAULT` untouched; `cuGetProcAddress*` and `cuDeviceGetAttribute` fallbacks gated on `drv < 13000` / `drv < 12070`.
   - `624fc51` (Wave 1): Added unconditional `#[unsafe(no_mangle)] pub unsafe extern "C" fn cuEventElapsedTime_v2` in `crates/vf-proxy/src/hooks.rs` (`real!(cuEventElapsedTime_v2)` on `not(target_arch = "aarch64")`, `real!(cuEventElapsedTime)` on `aarch64` Tegra `540.5.0` driver `12060`).
   - Exported into [`xavier_os/ports/volta-forever/patches/0001-aarch64-xavier-sm72-cuda126.patch`](../../../xavier_os/ports/volta-forever/patches/0001-aarch64-xavier-sm72-cuda126.patch).
   - Verified on Xavier with `cargo test --workspace` + release `libcuda.so.1` (`cuEventElapsedTime` and `cuEventElapsedTime_v2` both exported).

---

## 2. `nvdriver` Wave 1 Live Hardware Verification (`ssh xavier`)

Updated [`xavier_os/ports/nvdriver/gv11b_bridge/src/main.rs`](../../../xavier_os/ports/nvdriver/gv11b_bridge/src/main.rs), [`gpu_ctx.rs`](../../../xavier_os/ports/nvdriver/gv11b_bridge/src/gpu_ctx.rs), [`run_live_gv11b.sh`](../../../xavier_os/ports/nvdriver/gv11b_bridge/run_live_gv11b.sh), and [`README.md`](../../../xavier_os/ports/nvdriver/gv11b_bridge/README.md), rebuilt with `--rebuild` (LTO release profile), and re-verified on Xavier:

- **Zero CUDA runtime linkage (`ldd`):** only `linux-vdso.so.1`, `libgcc_s.so.1`, `libc.so.6`, `ld-linux-aarch64.so.1`.
- **Shared session usermode doorbell (`gpu_ctx.rs`):** `GpuSession` caches the single `mmap(ctrl_fd)` doorbell mapping (avoiding `EBUSY` on a second `mmap` per `ctrl_fd` in Tegra `nvgpu`) and unmaps it once in `GpuSession::drop`.
- **Gates 1–4:** `0x15b` (`VoltaIntegrated`, `sm_72`), `NET{A..D}_img.bin` `[31, 31, 31, 34]`, `gv100` compute across 3 seeds, `VOLTA_DMA_COPY_A` (`0xc3b5`) `4 MiB` exact (`0` mismatches, `8.79–8.85 GB/s`).
- **Gate 6:** `100/100` zero-syscall `USERMODE_SUBMIT` launches (`0` mismatches, `10.0 us` median / `10.7 us` p95 / `77,930 launches/s`, `fd_delta = 0`, `CmaFree delta = 0 KiB`).
- **Gate 7 (`nv_rs_core::rmapi` unlocked `GV11B`):** `RM_ALLOC` (`0x41`/`0x80`/`0x2080`/`0x2081`), client controls, device `CMD_NUM_SUBDEVICES` (`NvStatus::OK`, `1`), subdevice `CMD_MC_GET_MANUFACTURER` (`NvStatus::OK`, `0x10de`), and `CMD_ARCH_INFO` (`NvStatus::OK`, `0x150/0xb/0xa2`) all PASS.
- **Gate 8 (Concurrent Dual-Channel `VOLTA_DMA_COPY_A` + `VOLTA_COMPUTE_A`):** Two `USERMODE_SUBMIT` channels sharing one `GpuSession` address space submitted concurrently before polling completion semaphores across `16/16` rounds (`1 MiB` copy + `gv100` compute): `0` mismatches, `fd_delta = 0`, `CmaFree delta = 0 KiB (449,324 -> 449,324 KiB)`.
- **Gate 5 Cubins (`nvcc -arch=sm_72 -cubin`, `zero libcuda`):**
  - `axpy_kernel`: `64x256 = 16,384` FP32 elements, `0/16,384` mismatches.
  - `wmma_matmul_16x16x16`: HMMA FP16 Tensor Core `16x16x16`, `max_abs_diff = 0.000000`.
  - `wmma_gemm_256`: Tiled HMMA FP16 Tensor Core `256x256x256`, **`max_abs_diff = 0.000000` across `65,536` elements**, `1,049.6 us` (`0.032 TFLOPS`).
- **`dmesg` check:** `0` new `nvgpu` errors.

---

## 3. CUDA `13.0.2` Wave 1: Toolchain Ergonomics, `test_cuda13_full.sh`, and `cuda-extended` Replay

1. **Wrapper & reversible selector ([`install_cuda13_toolchain.sh`](../../../xavier_os/ports/volta-forever/install_cuda13_toolchain.sh)):**
   - `/usr/local/bin/xavier-nvcc-13` transparently rewrites `-arch=sm_72`/`compute_72` -> `sm_75`/`compute_75` and `-std=c++14` -> `c++17` alongside `-ccbin /usr/bin/g++-12 -isystem /opt/volta-forever/nvcc-host -cudart shared`.
   - `/usr/local/bin/xavier-cuda-select [12.6 | 13.0 | status]` manages `/etc/profile.d/zz-xavier-cuda-13.sh` (sorting after `/etc/profile.d/xavier-userland.sh`). Verified `13.0` (`bash -lc`: `CUDA_HOME=/opt/cuda-13.0`, `nvcc=/opt/cuda-13.0/bin/nvcc`) and restored **`login_default=12.6`** (`CUDA_HOME=/usr/local/cuda-12.6`).
2. **[`test_cuda13_full.sh`](../../../xavier_os/ports/volta-forever/test_cuda13_full.sh) (Gates A–E PASS):**
   - **Gate A (`nvcc V13.0.88`):** `compile_cudart=13000 runtime=12060 driver=12060`, `max_tanh_err=5.96e-08`, `max_wmma_err=0.00e+00`, `max_bf16_err=0.00e+00`.
   - **Gate B (`libcublas.so.13` & `libcublasLt.so.13` BF16 TC):** `1024^3` `cuBLAS` BF16 `0.387 -> 0.669 TFLOPS` (`1.73x`), `cublasLtMatmul` BF16 `0.249 -> 0.668 TFLOPS` (`2.68x`, `max_err=0.00e+00`), `skinny_1024x16` `0.082 -> 0.168 TFLOPS`.
   - **Gate C (10-lib suite):** all 10 forwarded CUDA 13/12 libraries PASS.
   - **Gate E (`gate_e.cu`):** non-blocking streams + events (`14.001 ms`), CUDA Graph capture + `10x` replay (`20.0`), `__shfl_down_sync`, and `cudaMallocManaged` PASS.
   - **Gate D:** `vf doctor` + `test_xavier_sm72.sh` Smokes 1–4 PASS, `0` new `nvgpu` dmesg errors, `CmaFree = 449,324 -> 449,324 KiB`.
3. **[`cuda-extended`](../../../xavier_os/validate/cuda-extended/run.sh) dual-compatibility (`12.6` + `13.0.2`):**
   - Updated `t_props.cu` (`cudaDevAttrComputeMode`), `t_managed.cu` (`cudaMemLocation` under `CUDART_VERSION >= 13000`), `t_nvrtc.cu` / `t_vmm_ipc.cu` (`cuCtxCreate(&ctx, nullptr, 0, dev)` under `CUDA_VERSION >= 13000`), and `run.sh` (`CUDX_EXPECT_SM`, `shellcheck`-clean).
   - [`selftest.sh`](../../../xavier_os/validate/cuda-extended/tests/selftest.sh): **`162 assertions held, 0 failed`**.
   - **CUDA 13 replay (`--no-stress --no-session`, `CUDX_EXPECT_NVCC_RELEASE=13.0 CUDX_EXPECT_SM=sm_75`):** **`20 pass, 3 fail, 4 warn, 4 skip, 0 error`** (`CmaFree` worst drop `0 MiB`, peak `44 C`, `0` kernel errors; `CUDX-30` driver API PASSED via `cuEventElapsedTime_v2`; `CUDX-01` built all `20` programs cleanly, `WARN` only from absent `cuobjdump`; `CUDX-04` `WARN` on Tegra prefetch hints). The 3 remaining `FAIL` items identify exact CUDA 13 runtime/driver differences for Wave 2:
     - `CUDX-02` (`t_props`): `cudaDeviceProp` ABI layout change between CUDA 13 headers and `libcudart.so.12` (`SM count 1 != 8`) plus forwarded `runtime 12060 != 13000`.
     - `CUDX-07` (`t_nvrtc`) & `CUDX-27` (`t_vmm_ipc`): `exit 139` (`SIGSEGV`) inside Tegra `540.5.0` `libcuda.so.1` `cuCtxCreate_v4(&ctx, nullptr, 0, dev)` when `ctxCreateParams` is `nullptr`.
   - **Native CUDA `12.6.85` spot-check (`--only CUDX-01,CUDX-02,CUDX-04,CUDX-07,CUDX-27,CUDX-30`):** **`5 pass, 0 fail, 1 warn, 0 skip`** (`CUDX-04` expected Tegra prefetch `WARN`).

---

## 4. Final Audit & Release Validation

- **`audit_leaks_and_perf.sh` on `ssh xavier`:** `CUDA 12.6 100x16MiB` `fd_delta=0` (`CmaFree delta=0 KiB`), `NVML 500x` `fd_delta=0` (`rss_delta=4 KiB`), `gv11b_bridge` 8-gate re-run (`fd_delta=0`), post-audit `CmaFree = 449,324 KiB` (`total_delta = 0 KiB`), `Hyprland_fds = 116 -> 116`, `dockerd_fds = 22 -> 22`, `failed_units = 0`, `0` new kernel errors.
