# Report 61 — Wave 3 (`v0.2.3`): Real-World CUDA 13.0.2 `llama.cpp` (`Qwen3.8-27B` & `Llama-3.2-3B`) + `nvdriver` SwiGLU MLP & Full `GV11B` Channel RMAPI Lifecycle

**Date:** 2026-11-29  
**Target board:** `xavier-board` (`ssh xavier`, `192.0.2.11`), Linux `7.3.6-xavier1-gpu` + `tegra194-p2972-0000-dla.dtb` (`arch-mainline-L4` DEFAULT)  
**Upstream fork branches:**
- `BlivionIaG/volta-forever@feat/aarch64-xavier-sm72` (`526edc0`)
- `BlivionIaG/nvdriver@feat/arm64-xavier-gv11b` (`b86c62b`, advancing `79b80bd` with `GpuFacts::class_stage()` fix and `gv11b_channel_and_engine_lifecycle_succeeds`)
- `BlivionIaG/xavier-os@main` release **`v0.2.3`**

---

## 1. Objective

Wave 3 moves both ports from synthetic kernels and unit probes to end-to-end real-world compute workloads and complete channel/engine RMAPI lifecycle coverage on live hardware with zero regressions on native CUDA `12.6.85`, Hyprland desktop CMA, or upstream `GV100`/`x86_64` paths:

1. **CUDA `13.0.2` (`volta-forever`):** Compile and execute upstream `llama.cpp` (`aa75ff323`) natively using `/usr/local/bin/xavier-nvcc-13` (`13.0.88`) against `/opt/cuda-13.0` + `/opt/volta-forever/forward/*`, benchmark head-to-head against native CUDA `12.6.85` on both `Llama-3.2-3B-Instruct-Q4_K_M.gguf` and recent `Qwen3.8-27B-UD-Q4_K_M.gguf` (`15.42 GiB`, `qwen35`), and pass the complete `cuda-extended` suite (`0 fail`).
2. **`nvdriver` (`BlivionIaG/nvdriver@feat/arm64-xavier-gv11b` + `gv11b_bridge`):** Fix `GpuFacts::class_stage()` so `GV11B` (`display_fuse == None`) unlocks channel/engine RMAPI object allocation cleanly without altering `GV100`, verify `build_check.sh` and live `7.3.6-xavier1-gpu` `nvidia_rs.ko` Kbuild (`182/182` ksymtab), execute Gate 5 Kernel E (`1024x1024x1024` bank-free SMEM WMMA Tensor Core GEMM) and Pipeline F (`--swiglu-pipeline` 4-kernel Transformer SwiGLU MLP on one `GpuChannel`), and pass Gate 7 full `GV11B` channel & engine RMAPI allocation/query/teardown (`0x41`..`0xc361`) on Xavier.

---

## 2. CUDA `13.0.2` Real-World `llama.cpp` & `Qwen3.8-27B`

### 2.1 Build, Linkage & `VF_CAPABILITY=7.5` Root Cause

- `llama.cpp` (`aa75ff323`, `/home/user/llama.cpp-cuda126` on board) was configured with `-DCMAKE_CUDA_COMPILER=/usr/local/bin/xavier-nvcc-13`, `-DCUDAToolkit_ROOT=/opt/cuda-13.0`, `-DCMAKE_CUDA_ARCHITECTURES=75`, `-DGGML_NATIVE=OFF`, `-DGGML_CPU_ARM_ARCH=armv8.2-a+fp16`, and linked with `/opt/volta-forever/forward:/opt/cuda-13.0/lib64`.
- `readelf -d libggml-cuda.so.0.29.0` confirmed direct CUDA 13 dynamic linkage: `NEEDED [libcudart.so.13]`, `[libcublas.so.13]`, `[libcuda.so.1]`.
- **Launch-bound mismatch (`mmvq.cu`) resolved:** Compiling with `xavier-nvcc-13` (`-arch=sm_75`) sets `__CUDA_ARCH__ == 750`, compiling `MMVQ_PARAMETERS_TURING` (`nwarps = 2`, 64 threads) into `__launch_bounds__`, whereas host `cudaGetDeviceProperties` returning `7.2` selects `MMVQ_PARAMETERS_GENERIC` (`nwarps = 4`, 128 threads), causing `CUDA error: invalid argument`. Running with `VF_CAPABILITY=7.5` aligns host launch heuristics with the compiled `sm_75` kernel metadata (`pp16 = 86.66`, `tg4 = 18.52 tok/s`, exit 0). Reproducible script committed at [`xavier_os/ports/volta-forever/bench_llama_cuda13.sh`](../../../xavier_os/ports/volta-forever/bench_llama_cuda13.sh).

### 2.2 Live `llama-cli` Generation & `llama-bench` Parity (Single Board, `MODE_15W_DESKTOP`)

Downloaded `/mnt/llm-models/Qwen3.8-27B-UD-Q4_K_M.gguf` (`15.42 GiB`, `qwen35` hybrid gated-delta-net; kept on NVMe):

- **`llama-cli` (`VF_CAPABILITY=7.5 xavier-cuda-13-env`):**
  - `Llama-3.2-3B-Instruct-Q4_K_M.gguf`: coherent text generation (`Prompt: 44.0 t/s | Generation: 13.9 t/s`, 9 lowered kernels).
  - `Qwen3.8-27B-UD-Q4_K_M.gguf`: coherent Volta Tensor Core technical explanation (`Prompt: 0.1 t/s | Generation: 0.4 t/s`, 35 lowered kernels including `2688 FP16 TC`, `7008 INT TC`, `1704 ldmatrix`, `228 movmatrix`, `60 tanh`, zero runtime/dmesg errors).
- **Head-to-head `llama-bench` (`-ngl 99 -fa 1`, `new_dmesg=0`, `dmesg_errors=0`):**

| Model | Workload | Native CUDA `12.6.85` (`pp / tg` tok/s) | CUDA `13.0.2` + `VF_CAPABILITY=7.5` (`pp / tg` tok/s) | Decode (`tg`) Parity |
|---|---|---|---|---|
| `Llama-3.2-3B-Instruct-Q4_K_M.gguf` (`1.87 GiB`) | `-p 512 -n 128 -r 2` | `349.32 ± 3.02 / 17.74 ± 0.15` | `148.76 ± 1.99 / 17.97 ± 0.12` | **`101.3%`** |
| `Qwen3.8-27B-UD-Q4_K_M.gguf` (`15.42 GiB`) | `-p 128 -n 32 -r 1` | `23.42 ± 0.00 / 2.69 ± 0.00` | `16.24 ± 0.00 / 2.68 ± 0.00` (`27` lowered kernels) | **`99.6%`** |

Note: Prefill (`pp`) under CUDA `13.0.2` reflects software lowering / emulation overhead of `sm_75` PTX/SASS constructs (e.g. `ldmatrix`/`tanh`) on `sm_72`, while DRAM-bound token decode (`tg`) matches native CUDA `12.6.85` within noise.

### 2.3 Full `cuda-extended` under CUDA `13.0.2`

- Updated [`xavier_os/validate/cuda-extended/run.sh`](../../../xavier_os/validate/cuda-extended/run.sh) so `CUDX-16` reports optional libraries cleanly for CUDA `13.0` as well as `12.6` (`selftest.sh`: `162 assertions held, 0 failed`).
- Full run under CUDA `13.0.2` (`BENCH_PP_mainline_l4=145`, `BENCH_TG_mainline_l4=17.5`, `--bench Llama-3.2-3B-Instruct-Q4_K_M.gguf`, `LLAMA_BENCH=llama-bench-cu13.sh`, `BENCH_ARGS="-ngl 99 -fa 1 -p 512 -n 128 -r 2"`):
  - **`27 pass, 0 fail, 2 warn, 2 skip, 0 error`**
  - `PASS CUDX-16`, `PASS CUDX-18` (`300`/`299`), `PASS CUDX-19` (`16.00 GiB`, peak RAM `60.4%`), `PASS CUDX-20` (`pp512 152.85 / tg128 18.02 tok/s`), `PASS CUDX-22/23/24/25` (`CmaFree` worst drop `0 MiB` from `435 MiB`).
  - `WARN`: `CUDX-04` (managed prefetch/advise hints unsupported on Tegra `concurrentManagedAccess=0`), `CUDX-15`.
  - `SKIP`: `CUDX-14`, `CUDX-21` (`DPMS off` because connected TV was powered off).

---

## 3. `nvdriver` Upstream-Clean `GV11B` RMAPI Fix & `gv11b_bridge` SwiGLU / 1024³ WMMA

### 3.1 `BlivionIaG/nvdriver@feat/arm64-xavier-gv11b` (`b86c62b`)

- Fixed `GpuFacts::class_stage()` in `src/nvidia/src/rmapi/gpu.rs` (`display_fuse.or_else(|| self.is_gv11b().then_some(DisplayFuse { jtag: 0, fuse: 1 }))`) so `GV11B` (`display_fuse == None`) does not return `NOT_SUPPORTED` (`0x56`) for `0xc3c0`/`0xc3b5`/`CMD_CLASS_LIST` after `gpu_open`, while leaving discrete `GV100` completely untouched.
- Added `gv11b_channel_and_engine_lifecycle_succeeds` to `src/nvidia/src/rmapi/channel_tests.rs`.
- Refreshed [`xavier_os/ports/nvdriver/patches/0002-tegra194-gv11b-igpu-platform.patch`](../../../xavier_os/ports/nvdriver/patches/0002-tegra194-gv11b-igpu-platform.patch).
- Verification:
  - Upstream `cargo test --workspace` (`2` `nv-rs-abi`, `862` passed `nv-rs-core`, `8` integration suites) + `sh tools/test_pci_bridge.sh` (`95` PCI mock checks) PASS.
  - macOS `bash xavier_os/ports/nvdriver/build_check.sh` PASS (`861` passed / `124` ignored `nv-rs-core`, `check_kernel_module.py --object-only` `largest_stack: 1040`, `ioctl_policy.h` & `platform_driver.c` AArch64 GCC PASS).
  - Live Xavier `kbuild_736_check.sh` on `7.3.6-xavier1-gpu` PASS (`vermagic: 7.3.6-xavier1-gpu SMP preempt mod_unload aarch64`, `0` modpost errors, `182/182` ksymtab symbols in `/proc/kallsyms`, `largest_stack: 1040`, `modinfo` PASS).

### 3.2 `gv11b_bridge` Gates 1–8, Kernel E (`1024³` WMMA) & SwiGLU 4-Kernel MLP Pipeline

Updated [`xavier_os/ports/nvdriver/gv11b_bridge/src/main.rs`](../../../xavier_os/ports/nvdriver/gv11b_bridge/src/main.rs) and [`run_live_gv11b.sh`](../../../xavier_os/ports/nvdriver/gv11b_bridge/run_live_gv11b.sh):
- Fixed Gate 7 `CLASS_VASPACE` `va_params` flags (`0x48` = `FLAG_EXTERNALLY_OWNED | FLAG_PAGE_FAULTING`) and wired `CLASS_VIDEO` (`0x40`) USERD (`facts.video = 0..0x7_ffff_ffff`) + `CLASS_SYSTEM` (`0x3e`) notifier (`attr = 0x3a00_0000`) to execute the complete `GV11B` RMAPI channel/engine sequence end-to-end.
- Live hardware run results on Xavier (zero `libcuda.so.1`/`libcudart.so` linkage verified by `ldd`):
  - **Gate 1–3:** `0x15b` / `VoltaIntegrated`, `NET{A..D}` `[31, 31, 31, 34]` + `acr`/`fecs`/`gpccs`/`gpmu`, 3-seed compute dispatch PASS.
  - **Gate 4:** `VOLTA_DMA_COPY_A` (`0xc3b5`) `4 MiB` exact copy (`0` mismatches, `8.20–8.85 GB/s`).
  - **Gate 5 Kernel A–D:** `axpy_kernel` (`16,384` FP32 `0` mismatches), `wmma_matmul_16x16x16`, `wmma_gemm_256` (`0.000000` diff, `0.035 TFLOPS`), `wmma_gemm_smem_512` (`0.000000` diff, `0.062 TFLOPS`).
  - **Gate 5 Kernel E (`wmma_gemm_smem_1024`):** `sm_72 code=6400B regs=52 smem=5120B (wmma=true)`, bank-free SMEM HMMA FP16 Tensor Core `1024x1024x1024`, `max_abs_diff=0.000000` across `1,048,576` elements, `avg 12033.4–12114.8 us`, **`0.177–0.178 TFLOPS`**, zero `libcuda`.
  - **Gate 5 Pipeline F (`--swiglu-pipeline`):** 4-kernel Transformer SwiGLU MLP (`256x256` Gate / Up / SiLU / Down) chained on 1 `GpuChannel` via `USERMODE_SUBMIT`, `65,536` elements `max_abs_diff=0.000000`, `total 4615.3–4619.8 us`, `fd_delta=0`, `CmaFree delta=0 KiB (445764->445764 KiB)`, zero `libcuda`.
  - **Gate 6:** `100/100` zero-syscall `USERMODE_SUBMIT` launches (`median=10.3–10.7 us`, `68,388–78,868 launches/s`, `fd_delta=0`, `CmaFree 445764->445764 KiB`).
  - **Gate 7:** Full `GV11B` RMAPI lifecycle (`RM_ALLOC 0x41/0x80/0x2080/0x2081/0x90f1/0x40/0x3e/0xa06c/0x9067/0xc36f/0xc3c0/0xc3b5/0xc361`, `work_token=0x10`, `VA_BITS=49`, `MFG=0x10de`, `ARCH_INFO=0x150/0xb/0xa2`, `GPC_MASK=0x1`, clean `RM_FREE`) `NvStatus::OK`.
  - **Gate 8:** `16/16` dual-channel `0xc3b5` + `0xc3c0` concurrent overlap (`0` mismatches, `fd_delta=0`, `CmaFree 445764->445764 KiB`), `0` new `nvgpu` dmesg errors.

---

## 4. Final Audit & Release Verification (`v0.2.3`)

- **Xavier live post-audit (native default `12.6` preserved):**
  - `xavier-cuda-select status`: `login_default=12.6 (native zero-shim default)`, `cuda_12_6=V12.6.85`, `cuda_13_0=V13.0.88`.
  - `run_live_gv11b.sh` PASS; `test_cuda13_full.sh` `ALL CUDA 13 FULL STACK GATES PASSED` (`CmaFree=445764->445764 KiB`, zero new `nvgpu` errors).
  - `audit_leaks_and_perf.sh`: `CUDA12.6 100x16MiB fd_delta=0 (29->29) CmaFree delta=0 KiB`, `NVML 500x fd_delta=0 (4->4)`, `Hyprland_fds=116->116`, `dockerd_fds=22->22`, `failed_units=0`, **`PASS audit_leaks_and_perf: 0 leaks, 0 kernel errors`**.
  - Targeted `cuda-extended` (`--no-stress --no-session --only CUDX-01,CUDX-02,CUDX-04,CUDX-07,CUDX-16,CUDX-27,CUDX-30`): **`6 pass, 0 fail, 1 warn (CUDX-04), 0 skip, 0 error`**.
- **macOS release checks:**
  - `build_check.sh` PASS; `cuda-extended/tests/selftest.sh` `162 assertions held, 0 failed`; `scrub_check.sh` (`ports`, `validate`, `ship`, `docs/ship`) PASS; `check_manifest.sh --summary --verify-lock` OK; `make -C xavier_os ship-test` `360 assertions passed, 0 failed, 0 skipped`.
  - Two clean `xavier-os export` runs verified `scrub: passed` and bit-identical tarball SHA-256 before publishing `v0.2.3` to `BlivionIaG/xavier-os`.
