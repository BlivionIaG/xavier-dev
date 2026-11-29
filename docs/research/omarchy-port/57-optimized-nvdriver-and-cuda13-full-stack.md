# Report 57 — Optimized `nvdriver` (`7.3.6` `.ko` + 7-Gate `GV11B` Engine) & Full CUDA `13.0.2` + `bf16tc` Stack

Date: 2026-11-29  
Board: Jetson AGX Xavier 32 GB DevKit (`xavier-board`, `7.3.6-xavier1-gpu` + `dla.dtb`, pure CUDA `12.6.85`, driver `12060`, **0 reboots**)  
Scope: Completing all three optimization tracks across [`xavier_os/ports/nvdriver/`](../../../xavier_os/ports/nvdriver/README.md) and [`xavier_os/ports/volta-forever/`](../../../xavier_os/ports/volta-forever/README.md) with independent live hardware and Kbuild verification.

---

## 1. Executive Summary

All three tracks passed independent end-to-end verification on `7.3.6-xavier1-gpu`:

1. **Track 1 — Full CUDA `13.0.2` Opt-In Toolchain + `volta-forever` `bf16tc` (`xavier_os/ports/volta-forever/`):**
   - Ported `bf16tc` (`libvf_cublas_bf16.so`, `forward/bf16tc/{libcublas.so.13,libcublasLt.so.13}`, native `sm_72` `kernels.fatbin` compiled from `kernels.cu` via CUDA 12.6 `nvcc`, AAPCS64 `bti c` stubs in `bf16_variant.S`, `runtime.c` support for `sm_72` + cuBLAS `12.6.1`).
   - Added [`install_cuda13_toolchain.sh`](../../../xavier_os/ports/volta-forever/install_cuda13_toolchain.sh) fetching and SHA-256-verifying 6 pinned NVIDIA `linux-sbsa` `FETCH-ONLY` archives (`cuda_nvcc 13.0.88`, `libnvvm 13.0.88`, `cuda_cudart 13.0.96`, `cuda_cccl 13.0.85`, `cuda_crt 13.0.88`, `libnvjitlink 13.0.88` headers) into `/opt/cuda-13.0`, plus `/usr/local/bin/xavier-nvcc-13` and `/usr/local/bin/xavier-cuda-13-env`.
   - Fixed CUDA 13 runtime adaptation in `vf-proxy`: `cuGetProcAddress*` falls back to `12060` on CUDA `12.7+`/`13.0` queries and `cuDeviceGetAttribute` returns `0` for unsupported attributes `136..=147` on valid devices, without spoofing `cuDriverGetVersion` (which breaks `libcudart` with `cudaErrorSoftwareValidityNotEstablished = 103`).
   - **Live verification (`test_cuda13_full.sh` + `test_xavier_sm72.sh`):**
     - **Gate A (`nvcc 13.0.88 -arch=sm_75 -cudart shared`):** `sm_75` ELF cubins only; `compile_cudart=13000`, `runtime=12060`, `driver=12060`; `tanhf` `max_err=5.96e-08`, FP16 WMMA `16x16x16` `max_err=0.00e+00`, `__nv_bfloat16` `max_err=0.00e+00`.
     - **Gate B (`bf16tc` Volta HMMA Tensor Cores):** `1024^3` BF16 TN GEMM (`CUDA_R_16BF`) accelerated from `0.394 TFLOPS` (default) to `0.672 TFLOPS` (`1.71x`; `0.262 -> 0.668 TFLOPS` = `2.55x` and `0.357 -> 0.670 TFLOPS` = `1.88x` in prior runs), `skinny_1024x16` `0.080 TFLOPS`, `max_err=0.00e+00`.
     - **Gate C (10-library suite):** `libcudart.so.13`, `libcublas.so.13`, `libcublasLt.so.13`, `libcufft.so.12`, `libcurand.so.10`, `libcusolver.so.12`, `libcusparse.so.12`, `libnvrtc.so.13`, `libnvJitLink.so.13` (`v13.5`, `2472 B` cubin), and `libcudnn.so.9` (`v91002`) all linked via `DT_NEEDED` and passed live GPU execution under `vf`.
     - **Gate D & Smokes 1–4:** `vf doctor` reports `ok bf16 cuBLAS variants`, Smokes 1–4 pass (`tanh.approx.f32` `max_err=1.095441e-07`, `sm_75` cubin `errs=0`, SGEMM exact, `VF_CAPABILITY=8.0` NVML spoof, `nvJitLink`), `0` new `nvgpu` dmesg errors, `CmaFree=449324->449324 KiB`.

2. **Track 2 — Full Linux `7.3.6-xavier1-gpu` ARM64 `nvidia_rs.ko` Kbuild & Dual-Bus Wiring (`xavier_os/ports/nvdriver/`):**
   - Updated `0001` for Linux `7.3.6` kernel APIs (`nonseekable_open()` / `no_llseek` `< 6.12`, `vm_flags_set`/`vm_flags_clear` `>= 6.3`, `PCI_IRQ_INTX`, `timer_container_of`/`hrtimer_setup`, `MAX_PAGE_ORDER + 1`, `CONFIG_X86`-guarded PTE checks) and `0002` for `kref`-counted dual-bus `platform_driver.c` -> `rmapi_node` BAR0/device registration (`NV_RS_PLAT_DOMAIN = 0xffff`, `NV_RS_GV11B_PCI_DEVICE = 0x015b`).
   - Added [`kbuild_736_check.sh`](../../../xavier_os/ports/nvdriver/kbuild_736_check.sh): built real `kernel-open/nvidia_rs.ko` on Xavier against Linux `7.3.6-xavier1-gpu` (`0` modpost errors, all `182` imported kernel symbols verified in `/proc/kallsyms` `__ksymtab_*`), passed full `python3 tools/check_kernel_module.py` (`object_only: false`, all 11 checks `true`, `largest_conservative_function_stack_bytes: 1040`), and verified `modinfo` (`vermagic: 7.3.6-xavier1-gpu SMP preempt mod_unload aarch64`, `license: GPL`, `tegra_gv11b`, `pci_target`).
   - Independent Mac verification (`build_check.sh`): `nv-rs-abi` `2/2`, `nv-rs-core` `859/859` (+ `124` x86-oracle ignored) + all 8 integration suites, `test_pci_bridge.sh` `95/95`, `platform_driver.c` host fixture, `check_kernel_module.py --object-only` `passed: true`, `aarch64-elf-gcc -Werror` on `ioctl_policy.h` and `platform_driver.c` PASS.

3. **Track 3 — Multi-Engine Live `GV11B` Bridge (`xavier_os/ports/nvdriver/gv11b_bridge/`):**
   - Refactored into modular `nvgpu_abi.rs`, `gpu_ctx.rs`, `qmd.rs` (parameterized `NVC3C0_QMDV02_02` parity-tested against `nv_rs_core::compute::gv100`), `cubin.rs` (zero-dependency 64-bit `EM_CUDA` ELF parser), and `main.rs`, installed to `/opt/nvdriver-gv11b/bin/nvdriver-gv11b-runner`.
   - **Live 7-gate run (`run_live_gv11b.sh`) on Xavier internal `GV11B` (`0` `libcuda.so.1`/`libcudart.so` via `ldd`):**
     - **Gate 1–3:** `0x15b` (`sm_72`, `VoltaIntegrated`), `NET{A..D}_img.bin` `[31,31,31,34]` + `acr`/`fecs`/`gpccs`/`gpmu`, `native_hello_sm70.bin` 3-seed compute PASS.
     - **Gate 4 (`VOLTA_DMA_COPY_A` `0xc3b5`, subchannel `4`):** `4,194,304/4,194,304` bytes exact (`0` mismatches), `32x4 MiB = 8.85 GB/s` (`median 473.5 us/copy`).
     - **Gate 5 (`--cubin` offline `nvcc -arch=sm_72 -cubin`):** `axpy_kernel` (`64x256=16,384` FP32 elements, `0/16384` mismatches) and `wmma_matmul_16x16x16` (Volta FP16 HMMA Tensor Core `16x16x16`, `max_abs_diff=0.000000 < 1e-2` across `256` elements) PASS.
     - **Gate 6 (100x zero-syscall `USERMODE_SUBMIT`):** `100/100` exact (`0/100` mismatches), `median=10.8 us`, `p95=11.0 us`, `min=10.0 us`, `65,169 launches/s`, `fd_delta=0`, `CmaFree delta=0 KiB (449324->449324 KiB)`.
     - **Gate 7 (`nv_rs_core::rmapi`):** `ControlNode` `ESC_CARD_INFO`, `RM_ALLOC` (`0x41`/`0x80`/`0x2080`/`0x2081`), `PROBED/ATTACHED_IDS=0x15b`, `ARCH_INFO=0x150/0xb/0xa2` all `NvStatus::OK`.
     - **`dmesg` diff:** `0` new `nvgpu` errors.

---

## 2. Repo Hygiene & Honest Boundaries

- `bash xavier_os/ship/scrub/scrub_check.sh xavier_os/ports` -> `PASS - no findings` (`21` files).
- `make -C xavier_os ship-test` -> `360 assertions passed, 0 failed, 0 skipped`.
- `bash xavier_os/ship/manifest/check_manifest.sh --summary --verify-lock` -> `OK` (`202` rows).
- **Boundaries:**
  - `nvidia_rs.ko` is built and audited cleanly against Linux `7.3.6-xavier1-gpu`, but unsigned module loading (`insmod`) into the running `CONFIG_MODULE_SIG_FORCE=y` kernel and unbinding `nvgpu.ko` are not performed (offline signing key), and physical discrete PCIe eGPUs remain untested (no card in the x16 slot).
  - CUDA `13.0.2` binaries compiled with `xavier-nvcc-13` must use `-cudart shared` (default) so `libcudart.so.13` forwards via `vf` to `libcudart.so.12`; `libcudart_static.a` embeds internal driver table checks incompatible with Tegra driver `540.5.0` (`12060`).
  - Software PTX/SASS adaptation stays bounded by `GV11B` (`sm_72`) silicon (no native FP8, TMA, or `sm_80+` instructions).
