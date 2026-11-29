# Report 62 — Wave 4 (`v0.2.4`): CUDA 13 cuBLAS Prefill Parity (`Llama-3.2-3B` / `Qwen3.8-27B`) + Upstream `GV11B` Sysmem USERD + `2.65x` Double-Buffered WMMA & Causal Self-Attention

**Date:** 2026-11-29  
**Target board:** `xavier-board` (`ssh xavier`, `192.0.2.11`), Linux `7.3.6-xavier1-gpu` + `tegra194-p2972-0000-dla.dtb` (`arch-mainline-L4` DEFAULT)  
**Upstream fork branches:**
- `BlivionIaG/volta-forever@feat/aarch64-xavier-sm72` (`526edc0`)
- `BlivionIaG/nvdriver@feat/arm64-xavier-gv11b` (**`aa2fcca`**, `aa2fcca6b8f43f878b48064efe0d7e273668fef4`)
- `BlivionIaG/xavier-os@main` release **`v0.2.4`**

---

## 1. CUDA `13.0.2` Real-World `llama.cpp` Prefill Optimization & Login Toggle

### 1.1 Seamless `xavier-cuda-select` 13.0/12.6 Toggle & Linker Hygiene

Updated [`install_cuda13_toolchain.sh`](../../../xavier_os/ports/volta-forever/install_cuda13_toolchain.sh) (adding `--wrappers-only` for fast off-network wrapper updates):
- `xavier-nvcc-13` passes `-Xlinker -rpath-link=/opt/volta-forever/forward`.
- Created `/opt/cuda-13.0/bin-wrap/nvcc -> /usr/local/bin/xavier-nvcc-13`.
- `xavier-cuda-select 13.0` writes `/etc/profile.d/zz-xavier-cuda-13.sh` with `PATH="/opt/cuda-13.0/bin-wrap:/opt/cuda-13.0/bin:$PATH"` and `LD_LIBRARY_PATH="/opt/volta-forever/lib:/opt/volta-forever/forward/bf16tc:/opt/volta-forever/forward:/usr/local/cuda-12.6/lib64"` (keeping `LD_AUDIT` scoped to `vf` / `xavier-cuda-13-env` so setuid binaries such as `sudo` remain unaffected).
- Live round-trip toggle verified on Xavier:
  - `sudo xavier-cuda-select 13.0` -> fresh `bash -lc` (`which nvcc` = `/opt/cuda-13.0/bin-wrap/nvcc`, `V13.0.88`) compiled `nvcc -arch=sm_72 -std=c++14 t_login13.cu -lcublas` directly with zero extra env flags (`ldd` resolved `libcublas.so.13` & `libcudart.so.13`, `LOGIN13_OK scaled=2.0,8.0 sgemm=23.0,46.0`).
  - `sudo xavier-cuda-select 12.6` restored `login_default=12.6 (native zero-shim default)` (`/usr/local/cuda-12.6/bin/nvcc`, `V12.6.85`).

### 1.2 `-DGGML_CUDA_FORCE_CUBLAS=ON` Eliminates Prefill Bottleneck on `llama.cpp` (`aa75ff323`)

Rebuilt `/var/tmp/llama-cuda13-cublas` cleanly without link-time `LD_LIBRARY_PATH` overrides (via `-Wl,-rpath-link,/opt/cuda-13.0/lib64:/opt/volta-forever/forward`; `NEEDED [libcudart.so.13]`, `[libcublas.so.13]`, `[libcuda.so.1]`) and benchmarked head-to-head on Xavier (`MODE_15W_DESKTOP`, `-ngl 99`, `VF_CAPABILITY=7.5`):

| Model | Workload | Wave 3 CUDA 13 (`MMQ` default) | Wave 4 CUDA 13 (`FORCE_CUBLAS=ON`, `-fa 1`) | Wave 4 (`FORCE_CUBLAS=ON`, `-fa 0`) | Native CUDA `12.6.85` (`-fa 1`) |
|---|---|---|---|---|---|
| `Llama-3.2-3B-Instruct-Q4_K_M.gguf` | `-p 512 -n 128 -r 2` | `148.76 / 17.97` | **`357.24 ± 2.38 / 17.65 ± 0.45`** (**`2.40x` pp**) | `345.01 ± 2.98 / 16.52 ± 0.46` | `349.32 ± 3.02 / 17.74 ± 0.15` |
| `Qwen3.8-27B-UD-Q4_K_M.gguf` (`15.42 GiB`, `qwen35`) | `-p 128 -n 32 -r 1` | `16.24 / 2.68` | **`23.45 ± 0.00 / 2.68 ± 0.00`** (**`+44.4%` pp**) | `23.25 ± 0.00 / 2.64 ± 0.00` | `23.42 ± 0.00 / 2.69 ± 0.00` |

Updated [`bench_llama_cuda13.sh`](../../../xavier_os/ports/volta-forever/bench_llama_cuda13.sh) to default `FORCE_CUBLAS=ON`, use `-Wl,-rpath-link` during build, and redirect `</dev/null` on `llama-cli` (`qwen35` generation coherence verified at `5.4 / 2.5 t/s`).

---

## 2. Upstream `nvdriver`: Native `GV11B` Unified System-Memory USERD (`aa2fcca`)

Pushed `aa2fcca` to `BlivionIaG/nvdriver@feat/arm64-xavier-gv11b` and refreshed [`0002-tegra194-gv11b-igpu-platform.patch`](../../../xavier_os/ports/nvdriver/patches/0002-tegra194-gv11b-igpu-platform.patch):
- Added `runlist_entry_with_aperture` (`channel_image.rs`), `allow_sysmem_userd` + `userd_aperture: Aperture` (`channel.rs`, gating `Backing::System` -> `Aperture::SystemCoherent` cleanly and skipping discrete BAR2 `userd_clear` when `Aperture::SystemCoherent`), and `GpuFacts::is_gv11b` lookup in `gpu.rs::gpfifo_channel`.
- Added unit tests `gv11b_sysmem_userd_channel_lifecycle_succeeds` (verifying `fb_size = 0`, `facts.video = None`, `CLASS_SYSTEM` USERD + `CMD_SCHEDULE`, `SystemCoherent` runlist bits `0x80`, and zero `userd-clear` calls) and `gv100_rejects_sysmem_userd` (`status::NOT_SUPPORTED` preserved for `GV100`).
- Verification: `cargo test --workspace` (`2` `nv-rs-abi`, **`864` passed `nv-rs-core`**, `8` integration suites) + `test_pci_bridge.sh` (`95` PCI checks + PCI boundary test) + macOS `build_check.sh` (`largest_stack: 1040`, `ioctl_policy.h` & `platform_driver.c` PASS) + live Xavier `kbuild_736_check.sh` (`vermagic: 7.3.6-xavier1-gpu SMP preempt mod_unload aarch64`, `object_only: false`, `182/182` ksymtab symbols in `/proc/kallsyms`, `modinfo` PASS).

---

## 3. `gv11b_bridge` Gate 7 Sysmem USERD, `0.474 TFLOPS` Double-Buffered WMMA & Causal Self-Attention

Updated [`gv11b_bridge/src/main.rs`](../../../xavier_os/ports/nvdriver/gv11b_bridge/src/main.rs) and [`run_live_gv11b.sh`](../../../xavier_os/ports/nvdriver/gv11b_bridge/run_live_gv11b.sh):
- **Gate 7 authentic unified memory:** Removed `VideoRegion` / `fb_size` / `CLASS_VIDEO` stand-in; allocates `CLASS_SYSTEM` (`0x3e`) USERD (`0x20_0000`) + notifier (`0x1000`), invokes `CMD_SCHEDULE` (`0xa06c0101` on `tsg`), checks `work_token=0x10`, and tears down via `RM_FREE` (`NvStatus::OK`).
- **Kernel F (`wmma_gemm_opt_1024`):** `64x64` CTA (`128` threads / `4` warps, `2x2` = `4` `16x16` WMMA accumulators/warp, `uint4` loads, double-buffered bank-free `19,456 B` SMEM `As[2][64][40]` + `Bs[2][32][72]`, 1 barrier/stage):
  - `1024x1024x1024` (`1,048,576` outputs): **`max_abs_diff=0.000000`**, `avg 4534.0–4673.3 us` = **`0.460–0.474 TFLOPS`** (**`2.58–2.65x`** vs `wmma_gemm_smem_1024` `11991.1–12086.5 us` / `0.178–0.179 TFLOPS`), zero `libcuda`.
- **Pipeline G (`--attention-pipeline`, 3-kernel Multi-Head Causal Self-Attention `H=4, S=128, D=64`):** `attn_qk_scores` -> `attn_causal_softmax` -> `attn_pv_matmul` chained on 1 `GpuChannel` via `USERMODE_SUBMIT`:
  - All `32,768` FP32 outputs matched CPU f64 reference with **`max_abs_diff=0.000000`**, `total 3947.7–4093.1 us`, `fd_delta=0`, `CmaFree delta=0 KiB`, zero `libcuda`.

---

## 4. Final Live Xavier Audit & macOS Release Verification (`v0.2.4`)

- **Xavier post-audit (`login_default=12.6`):**
  - `run_live_gv11b.sh` PASS (`0` `libcuda`/`libcudart`, Gates 1–8 + Kernels A–F + SwiGLU MLP + Causal Attention, `PASS dmesg check: zero new nvgpu errors`).
  - `test_cuda13_full.sh` `ALL CUDA 13 FULL STACK GATES PASSED` (`10/10` libs, `cuBLAS` BF16 `0.668 TFLOPS`, `cublasLt` BF16 `0.731 TFLOPS`, `CmaFree=189576->189576 KiB`).
  - `audit_leaks_and_perf.sh`: `CUDA12.6 100x16MiB fd_delta=0`, `NVML 500x fd_delta=0`, `Hyprland_fds=116->116`, `dockerd_fds=22->22`, `failed_units=0`, `CmaFree=443272->443272 KiB (total_delta=0 KiB)`, **`PASS audit_leaks_and_perf: 0 leaks, 0 kernel errors`**.
  - Targeted `cuda-extended` (`--no-stress --no-session --only CUDX-01,CUDX-02,CUDX-04,CUDX-07,CUDX-16,CUDX-27,CUDX-30`): **`6 pass, 0 fail, 1 warn (CUDX-04), 0 skip, 0 error`**.
- **macOS checks:** `build_check.sh` PASS, `selftest.sh` `162/0`, `scrub_check.sh` (`ports`, `validate`, `docs/ship`) PASS, `check_manifest.sh` OK, `make -C xavier_os ship-test` `360/0/0`, two `xavier-os export` passes `scrub: passed` with bit-identical tarball SHA-256 -> `BlivionIaG/xavier-os@main` tag **`v0.2.4`**.
