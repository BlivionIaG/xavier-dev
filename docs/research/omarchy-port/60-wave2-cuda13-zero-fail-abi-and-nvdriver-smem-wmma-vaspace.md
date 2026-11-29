# Report 60 — Wave 2: CUDA 13 Zero-Fail ABI Parity (`cudaDeviceProp` + `cuCtxCreate_v4`) & `nvdriver` `GV11B` `FERMI_VASPACE_A` + SMEM-Tiled `512^3` WMMA (`v0.2.2`)

**Date:** 2026-11-29  
**Host / Kernel:** `xavier-board` (Jetson AGX Xavier 32 GB, `GV11B` `sm_72`), Linux `7.3.6-xavier1-gpu` (`4 KiB` + `dla.dtb`)  
**Login CUDA Default:** Pure native CUDA `12.6.85` (`xavier-cuda-select status`: `login_default=12.6`)  
**Fork Branches Updated:**
- [`BlivionIaG/volta-forever@feat/aarch64-xavier-sm72`](https://github.com/BlivionIaG/volta-forever/tree/feat/aarch64-xavier-sm72): `624fc51` → **`526edc0`** (`526edc00f6eab04201032733b612c91ae83dc9ac`)
- [`BlivionIaG/nvdriver@feat/arm64-xavier-gv11b`](https://github.com/BlivionIaG/nvdriver/tree/feat/arm64-xavier-gv11b): `8ac81bd` → **`79b80bd`**

---

## 1. Summary

Wave 2 eliminates every remaining functional failure in the `cuda-extended` CUDA `13.0.2` suite on Xavier (`20 pass / 3 fail / 4 warn / 4 skip` in Report 59 → **`24 pass / 0 fail / 3 warn / 4 skip`**), adds pinned `cuobjdump`/`nvdisasm` (`13.0.85`) binaries to `/opt/cuda-13.0`, extends the unlocked `nvdriver` `GV11B` `rmapi` path to cover `FERMI_VASPACE_A` (`0x90f1`) + `CMD_VA_CAPS` (`0x801806`), and adds a 4-warp shared-memory (`4 KiB` SMEM, `__syncthreads()`) `512^3` FP16 HMMA Tensor Core GEMM (`wmma_gemm_smem_512`) running natively through `nvdriver-gv11b-runner` with zero `libcuda.so.1`/`libcudart.so` linkage. All changes are exported cleanly into scrubbed distribution release **`v0.2.2`**.

---

## 2. `volta-forever` Wave 2 (`526edc0`): `cudaDeviceProp` ABI Translation & `cuCtxCreate_v4` Fallback

### Root causes & upstreamable fixes (`BlivionIaG/volta-forever@526edc0`)

1. **`cuCtxCreate_v4` null-params SIGSEGV (`CUDX-07`, `CUDX-27`):** On Tegra R36 `540.5.0`, calling `cuCtxCreate_v4(&ctx, nullptr, 0, dev)` triggers a SIGSEGV (`exit 139`). `crates/vf-proxy/src/hooks.rs` now installs an unconditional `cuCtxCreate_v4` hook that forwards `ctx_create_params.is_null() && config().adapt && drv > 0 && drv < 13000` to `real!(cuCtxCreate_v2)`, while passing non-null or native `>= 13000` calls through to `real!(cuCtxCreate_v4)`.
2. **`libcudart.so.13` → `12` `cudaDeviceProp` ABI layout mismatch (`CUDX-02`) & `_v2` unified-memory symbols (`CUDX-04`):** CUDA `12.6` defines `sizeof(cudaDeviceProp) == 1032` (`multiProcessorCount` at offset `388`) whereas CUDA `13.0` defines `sizeof(cudaDeviceProp) == 1008` (`multiProcessorCount` at offset `384`). Under `spec.key == "cudart"` (`cuda12_self_only: true`), `crates/vf-fwdgen/src/emit.rs` now skips raw asm jumps for `cudaGetDeviceProperties` / `cudaGetDeviceProperties_v2` and emits `vf_cudart13_get_device_properties` in `fwd.c` translating all 84 shared non-reserved fields across 12 contiguous `memcpy` runs into a caller `cudaDeviceProp` (leaving `x86_64`/CUDA-13 builds unaffected), and `crates/vf-fwdgen/src/main.rs` remaps `cudaMemPrefetchAsync`, `cudaMemPrefetchAsync_ptsz`, and `cudaMemAdvise` to their `*_v2` counterparts.
3. **`cuobjdump` / `nvdisasm` `13.0.85` (`CUDX-01` SASS inspection):** `xavier_os/ports/volta-forever/install_cuda13_toolchain.sh` now fetches and SHA-256-verifies 8 pinned `FETCH-ONLY` `linux-sbsa` archives including `cuda_cuobjdump-linux-sbsa-13.0.85-archive.tar.xz` (`cd0304f7...64e827`) and `cuda_nvdisasm-linux-sbsa-13.0.85-archive.tar.xz` (`77e2ef14...1c463c`).

### Live verification on Xavier

- **`test_cuda13_full.sh` Gates A–E:** `ALL CUDA 13 FULL STACK GATES PASSED`
  - **Gate A:** `compile_cudart=13000 runtime=12060 driver=12060 prop(name="Xavier", sm=7.2, sms=8, integrated=1, l2=524288)`, `max_tanh_err=5.960464e-08`, `max_wmma_err=0.000000e+00`, `max_bf16_err=0.000000e+00`.
  - **Gate B:** `1024^3` BF16 cuBLAS `0.324 -> 0.669 TFLOPS` (`2.06x`, `max_err=0.00e+00`), `cublasLt` `0.402 -> 0.668 TFLOPS` (`1.66x`, `max_err=0.00e+00`), `skinny_1024x16=0.080 TFLOPS` (`VF_CUBLAS_BF16_TC=1` & `SKINNY=1` defaults in `xavier-cuda-13-env`).
  - **Gate C:** All 10 forwarded CUDA 13 libraries (`libcudart.so.13`, `libcublas.so.13`, `libcublasLt.so.13`, `libcufft.so.12`, `libcurand.so.10`, `libcusolver.so.12`, `libcusparse.so.12`, `libnvrtc.so.13`, `libnvJitLink.so.13`, `libcudnn.so.9`) verified on `GV11B`.
  - **Gate E:** streams/events (`3.457 ms`), CUDA Graph `10x` replay (`20.0`), warp-shuffle & `cudaMallocManaged` OK.
  - **Gate D & `CmaFree`:** `vf doctor` clean; `dmesg` `0` new `nvgpu` errors; `CmaFree=449324->449324 KiB`.
- **`cuda-extended` under CUDA `13.0.2` (`EXPECT_RUNTIME=12060 CUDX_EXPECT_SM=sm_75 --no-stress --no-session`):**
  - **`24 pass, 0 fail, 3 warn, 4 skip, 0 error`** (`profile mainline-l4`).
  - `CUDX-01` (`PASS`: `nvcc release 13.0, V13.0.88`, `cuobjdump` verifies embedded `sm_75` SASS), `CUDX-02` (`PASS`: `sm_72 8 SMs driver=12060 runtime=12060`), `CUDX-07` (`PASS`), `CUDX-27` (`PASS`), `CUDX-30` (`PASS`), and `CUDX-25` (`PASS`: `CmaFree` worst drop `0 MiB`, start `438 MiB`) all pass.
  - **Warnings (`3`) & skips (`4`):** `CUDX-04` `WARN` (`3 prefetch/advise hint call(s) returned an error` — matches native CUDA 12.6 Xavier hardware `concurrentManagedAccess=0` behavior); `CUDX-15` `WARN` (`cuda-gdb` absent in `/opt/cuda-13.0/bin`); `CUDX-16` `WARN` (`cuDNN` present while `thresholds.conf` expects absent); `CUDX-14` (`compute-sanitizer`), `CUDX-19` (`--no-stress`), `CUDX-20` (no `--bench MODEL.gguf`), `CUDX-21` (`--no-session`) skipped.
- **Native CUDA `12.6.85` control spot check (`login_default=12.6`):** `CUDX-01,02,04,07,27,30` → `5 pass, 0 fail, 1 warn` (`CUDX-04` same 3 prefetch/advise hints) `, 0 skip, 0 error`.

---

## 3. `nvdriver` Wave 2 (`79b80bd` + `gv11b_bridge`): `FERMI_VASPACE_A` & `wmma_gemm_smem_512`

### Changes

- **`BlivionIaG/nvdriver@feat/arm64-xavier-gv11b` (`79b80bd`) & `patches/0002-tegra194-gv11b-igpu-platform.patch`:** Extended `gv11b_volta_device_and_subdevice_controls_succeed_while_non_volta_is_rejected` in `src/nvidia/src/rmapi/gpu_tests.rs` to allocate `CLASS_VASPACE` (`0x90f1`) and execute `CMD_VA_CAPS` (`0x801806`) with the `vaspace` handle at `va_caps[164..168]`, asserting `NvStatus::OK` on `GV100` + `GV11B` and `NOT_SUPPORTED` on `TU102`.
- **`xavier_os/ports/nvdriver/gv11b_bridge/`:**
  - **Gate 7 (`src/main.rs`):** Added `RM_ALLOC 0x90f1` (`FERMI_VASPACE_A`) + `CMD_VA_CAPS` (`0x801806`) asserting `vaBitCount == 49`.
  - **Gate 5 (`run_live_gv11b.sh` + `src/main.rs`):** Added `wmma_gemm_smem_512` (4-warp `128`-thread CTA, `4096 B` `__shared__` double-stage tile buffer, `__syncthreads()` barriers, `512x512x512` FP16 HMMA Tensor Core GEMM).

### Verification (macOS cross-check + live Xavier `run_live_gv11b.sh --rebuild`)

- **macOS `build_check.sh`:** Exited `0` (`nv-rs-abi` `2/2`, `nv-rs-core` `860 passed / 0 failed / 124 ignored`, 8 integration suites `15/15`, `95` PCI mock checks, `platform_driver.c` & `ioctl_policy.h` AArch64 GCC checks PASS, `check_kernel_module.py` `passed: true`, `largest_stack: 1040`; `.ko` Kbuild `NOT-TESTED` without `KERNEL_SRC`, verified in Report 55).
- **Live Xavier (`--rebuild` + installed binary rerun):**
  - `cargo test`: `2 passed; 0 failed`; `cargo build --release` clean; `ldd /opt/nvdriver-gv11b/bin/nvdriver-gv11b-runner` shows **zero `libcuda`/`libcudart` linkage**.
  - **Gates 1–8 PASS:** `VOLTA_DMA_COPY_A` (`0xc3b5`) `32x4 MiB = 8.73–8.84 GB/s`; Gate 6 `100/100` zero-syscall `USERMODE_SUBMIT` (`median=10.7–11.3 us`, `52,451–64,470 launches/s`, `fd_delta=0`, `CmaFree=449324->449324 KiB`); Gate 7 `RM_ALLOC 0x41/0x80/0x2080/0x2081/0x90f1`, `VA_BITS=49`; Gate 8 `16/16` dual-channel `VOLTA_DMA_COPY_A` + `VOLTA_COMPUTE_A` overlap (`0` mismatches, `fd_delta=0`, `CmaFree delta=0 KiB`).
  - **Gate 5 pure-Rust `sm_72` cubins (`0` `libcuda`):** `axpy_kernel` (`16,384` elems, `0` mismatches), `wmma_matmul_16x16x16` (`max_abs_diff=0.000000`), `wmma_gemm_256` (`max_abs_diff=0.000000` across `65,536` elems, `avg 909.3 us`–`1289.6 us`), **`wmma_gemm_smem_512`** (`smem=4096 B`, `regs=48`, `code=4096 B`, `max_abs_diff=0.000000` across `262,144` elems, **`avg 4368.0–4384.9 us`, `0.061 TFLOPS`**). `dmesg`: `0` new `nvgpu` errors.

---

## 4. Resource Leak Audit & Release Hygiene (`v0.2.2`)

- **`xavier_os/validate/audit_leaks_and_perf.sh` on Xavier:**
  - Baseline: `kernel=7.3.6-xavier1-gpu`, `failed_systemd_units=0`, `journald=172.9M`, `CmaFree=449324 KiB`, `Hyprland_fds=116`, `dockerd_fds=22`.
  - Native CUDA `12.6.85` `100x16 MiB` alloc/kernel/free stress: `fd_delta=0 (29->29)`, `rss_delta_kb=192 (84532->84724)`, `CmaFree delta=0 KiB`.
  - Open-source NVML `500`-cycle stress: `fd_delta=0 (4->4)`, `rss_delta_kb=4 (15084->15088)`.
  - `nvdriver-gv11b-runner` Gate 4 `8.82 GB/s`, Gate 6 `10.0 us` median (`76,969 launches/s`), Gate 7 `0x90f1`/`VA_BITS=49`, Gate 8 `16/16` `0` mismatches.
  - Post-audit: `CmaFree=449324 KiB (total_delta=0 KiB)`, `Hyprland_fds=116->116`, `dockerd_fds=22->22`, `failed_units=0` → **`PASS  audit_leaks_and_perf: 0 leaks, 0 kernel errors`**.
- **Release & validation harnesses on macOS:** `cuda-extended/tests/selftest.sh` (`162` assertions passed, `0` failed), `scrub_check.sh` on `xavier_os/ports` (`21` files), `xavier_os/validate` (`124` files), and `docs/ship` (`14` files) — `PASS - no findings`; `check_manifest.sh --summary --verify-lock` OK (`203` rows: `12 DO-NOT-SHIP`, `164 FETCH-ONLY`, `24 SHIP-OK`, `3 UNKNOWN`); `make -C xavier_os ship-test` (`360 assertions passed, 0 failed, 0 skipped`).
