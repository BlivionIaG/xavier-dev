# Report 58 — `7.3.6` Distro Alignment, Release Optimizations, Memory/CMA/FD Leak Audit & Private Repositories

Date: 2026-11-29  
Board: Jetson AGX Xavier 32 GB DevKit (`xavier-board`, `7.3.6-xavier1-gpu` + `dla.dtb`, pure CUDA `12.6.85`, driver `12060`, **0 reboots**)  
Scope: Final release alignment, compiler/runtime optimizations, multi-stack memory/CMA/FD leak audit, secret redaction, deterministic scrubbed export, and private GitHub repository publishing (`BlivionIaG/xavier-os` + `BlivionIaG/xavier-dev`).

---

## 1. Distro Alignment & Optimizations Applied

1. **Linux `7.3.6` aligned as default build & manifest line:**
   - [`xavier_os/kernel-mainline/versions.env`](../../../xavier_os/kernel-mainline/versions.env): `DEFAULT_KVER:=7.3.6`, `KVER_LTS:=6.18.63` (`L4-prev` rollback).
   - [`xavier_os/Makefile`](../../../xavier_os/Makefile): `KVER ?= 7.3.6`.
   - [`xavier_os/lock/inputs.lock`](../../../xavier_os/lock/inputs.lock) & [`xavier_os/ship/manifest/components.tsv`](../../../xavier_os/ship/manifest/components.tsv): added SHA-256 pin for `linux-7.3.6.tar.xz` (`8183d475a76a0faffa92d6cd500af421f589dfd0300a0f1060bb875e11d45723`); [`docs/ship/LICENSES.md`](../../ship/LICENSES.md) updated to `203` rows (`164` `FETCH-ONLY`).
2. **LTO-optimized `gv11b_bridge` binary (`xavier_os/ports/nvdriver/gv11b_bridge/Cargo.toml`):**
   - Added `[profile.release]` (`opt-level = 3`, `lto = "thin"`, `codegen-units = 1`, `strip = "symbols"`).
   - Binary size on Xavier (`/opt/nvdriver-gv11b/bin/nvdriver-gv11b-runner`) dropped `32%` from `1,176,512 B` to **`799,744 B`**, preserving zero `libcuda.so.1`/`libcudart.so` linkage and `2/2` unit tests.
3. **Default-on `bf16tc` Tensor Core acceleration in `xavier-cuda-13-env`:**
   - Native login `$PATH` stays pure zero-shim **CUDA `12.6.85`**.
   - Opt-in [`install_cuda13_toolchain.sh`](../../../xavier_os/ports/volta-forever/install_cuda13_toolchain.sh) (`/usr/local/bin/xavier-cuda-13-env`) now enables `VF_CUBLAS_BF16_TC=1` and `VF_CUBLAS_BF16_SKINNY=1` by default (overridable with `=0`).
4. **Credential redaction in [`AGENTS.md`](../../../AGENTS.md):**
   - Redacted the legacy `user` plaintext password from `HEAD` (`§0.0`, `§1`, and `SECURITY NOTE`), keeping the private full repo (`BlivionIaG/xavier-dev`) separate from the scrubbed public-ready distro (`BlivionIaG/xavier-os`).

---

## 2. Live Memory, CMA, FD & Performance Audit (`audit_leaks_and_perf.sh`)

Executed live on `ssh xavier` (`7.3.6-xavier1-gpu`, uptime `14h43+`, **0 reboots**):

- **OS & Omarchy health:** `uname -r = 7.3.6-xavier1-gpu`, `0` failed systemd units, journald usage `172.9M` (within `200M` cap), baseline `CmaFree = 449,324 KiB`, `Hyprland` FDs `116`, `dockerd` FDs `22`.
- **Native CUDA `12.6.85` 100x `16 MiB` alloc/kernel/free stress:** `fd_delta = 0` (`29 -> 29`), `rss_delta_kb = 192`, **`CmaFree = 449,324 KiB` (`delta = 0 KiB`)**.
- **Open-source NVML (`/usr/local/lib/libnvidia-ml.so.1`) 500x init/telemetry/shutdown stress:** `fd_delta = 0` (`4 -> 4`), `rss_delta_kb = 4` (`14,560 -> 14,564 KiB`).
- **CUDA `13.0.2` (`xavier-cuda-13-env` default `bf16tc`, `test_cuda13_full.sh`):**
  - **Gate A (`nvcc 13.0.88 -arch=sm_75 -cudart shared`):** `sm_75` cubins only, `compile_cudart=13000`, `runtime=12060`, `tanhf` `5.96e-08`, FP16 WMMA `0.00e+00`, `__nv_bfloat16` `0.00e+00`.
  - **Gate B (`bf16tc` default-on vs `=0` baseline):** `1024^3` BF16 TN GEMM `0.293 -> 0.669 TFLOPS` (**`2.28x`**), `skinny_1024x16` `0.080 TFLOPS`, `max_err = 0.00e+00`.
  - **Gate C (10-library suite):** `libcudart.so.13`, `libcublas.so.13`, `libcublasLt.so.13`, `libcufft.so.12`, `libcurand.so.10`, `libcusolver.so.12`, `libcusparse.so.12`, `libnvrtc.so.13`, `libnvJitLink.so.13` (`v13.5`), `libcudnn.so.9` (`v91002`) all PASS.
  - **Gate D:** `vf doctor` `ok bf16 cuBLAS variants`, `0` new `nvgpu` dmesg errors, `CmaFree = 449,324 -> 449,324 KiB`.
- **LTO-optimized `gv11b_bridge` (`run_live_gv11b.sh`, 7 gates, zero `libcuda.so.1`):**
  - Gate 4 (`VOLTA_DMA_COPY_A` `0xc3b5`): `4,194,304/4,194,304 B` exact (`0` mismatches), `32x4 MiB = 8.84 GB/s` (`473.4 us` median).
  - Gate 5 (`--cubin`): `axpy_kernel` (`16,384` elems `0` mismatches) + `wmma_matmul_16x16x16` (`max_abs_diff = 0.000000`).
  - Gate 6 (`100/100` zero-syscall `USERMODE_SUBMIT`): **`10.7 us` median / `11.0 us` p95 / `75,140 launches/s`**, `fd_delta = 0`, **`CmaFree delta = 0 KiB`**.
  - Gate 7 (`nv_rs_core::rmapi`): `NvStatus::OK`.
- **Post-audit total:** `CmaFree = 449,324 KiB` (`total_delta = 0 KiB`), `Hyprland` FDs `116 -> 116`, `dockerd` FDs `22 -> 22`, `failed_units = 0`, `0` new kernel/OOM/BUG dmesg errors.
- **Tier 1 board validation (`make -C xavier_os validate BOARD=xavier`):** `107 pass, 2 fail, 14 warn, 1 skip, 0 error` (`SVC-03`/`SVC-04` reflect boot-lifetime counters from earlier Nov 28 experiments at `11693s` / `13:43 UTC`; `0` errors during this audit).

---

## 3. Repository Verification & Private GitHub Publishing

- `scrub_check.sh` passed on `xavier_os/ports`, `xavier_os/validate`, and `docs/ship` (`0` findings).
- `check_manifest.sh --summary --verify-lock` passed (`OK`, `203` rows).
- `make -C xavier_os ship-test` passed (`360` assertions, `0` failed).
- `nvdriver/build_check.sh` passed on macOS (`859` core + integration + `95` PCI mock + `platform_driver.c` fixture + `check_kernel_module.py --object-only` `largest_stack=1040` + AArch64 GCC `-Werror`).
- Two deterministic `xavier_os/ship/xavier-os export` runs passed `scrub` with bit-identical SHA-256 archives, exported cleanly to private `BlivionIaG/xavier-os` (tagged `v0.2.0`), alongside private `BlivionIaG/xavier-dev` (`main`).
