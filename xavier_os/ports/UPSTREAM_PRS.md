# Prepared Upstream PRs (`volta-forever` & `nvdriver`, 2026-12-01)

Both port forks have been synced and rebased onto their current upstream heads, reconciled with upstream improvements, cleanly split into stacked reviewable PR branches on `BlivionIaG/*`, and live-verified on Jetson AGX Xavier (`15w-stock`, `GPU_MAX=675750000`, `DMESG_DELTA=0`, `CmaFree=426852->426852 KiB`).

> **Note:** No PRs have been opened against `nbald/volta-forever` or `QuixiAI/nvdriver`. All branches below are pushed to `BlivionIaG/*` with ready-to-run `gh pr create` commands.

---

## 1. `nbald/volta-forever` (`BlivionIaG/volta-forever`)

* **Upstream base:** `main` @ `f36b04fea42b7d74f6ddc5bdc3122dd58286caf1` (`+51` upstream commits from `e9cb5376`)
* **Integration branch (`feat/aarch64-xavier-sm72`):** `f7366282c2f376d0d7090eb1137e8da5a11f35c0`
* **Key upstream changes pulled in & reconciled:**
  - Mixed-GPU caller gating (`3e53e3e`, `18563e6`): `vf-proxy/src/hooks.rs` (`device_attribute`) reconciled so caller gating remains device-first while parameterizing `config().policy.device_sm` (`sm_70` / `sm_72`) instead of hardcoding `(7, 0)`.
  - Refactored `vf-sass` translation modules (`translate/{mod,cubin,tests}.rs`), PTX cache bounds/eviction (`137c050`), register borrow cap `R254` (`de43b39`), and scoreboard/`written_pair` validator hardening (`2cd5e9b`, `685c606`, `dac65a3`).

### Stacked PR Branches

| Order | Head Branch -> Base | Head SHA | Scope |
|---|---|---|---|
| 1 | `pr/vf-sass-target-sm` -> `nbald:main` | `a1f65d985baf6d25447c1c9712eb6fb569bddae3` | Parameterize `Options::target_sm` (`sm_70` default, `sm_72` `EF_CUDA_SM72` for Xavier) in `vf-sass` & `vf-adapt` (`Policy::cuda_12_6()`, `VF_DEVICE_SM`, `target_sm_tags_cubin_for_70_and_72` test) |
| 2 | `pr/aarch64-proxy-audit` -> `BlivionIaG:pr/vf-sass-target-sm` (or after PR #1 merges: `nbald:main`) | `52b0eccec3447e893f431420475a4560587f704c` | AAPCS64 trampolines (`vf-proxy/build.rs`), 644-symbol Tegra R36 export table (`symbols/libcuda-540.5.0-r36-aarch64.txt`), `sm_72` detection, CUDA 13->12.6 compat hooks (`cuGetProcAddress*` `12060`, `136..=147` attrs, `cuEventElapsedTime_v2`, `cuCtxCreate_v4`), `vf-audit` `(7, 0) \| (7, 2)` |
| 3 | `pr/aarch64-fwdgen-bf16tc` -> `BlivionIaG:pr/aarch64-proxy-audit` (or after PR #2 merges: `nbald:main`) | `b1513bcffeec884c272779ca9bdf3ff623f4afb1` (`f26c4c3` + `b1513bc`) | AAPCS64 forwarding stubs (`common.S`, `bf16_variant.S`, `bf16.rs`, `emit.rs`, `libs.rs`, `main.rs`, `verify.rs`, `elf.rs`, `bf16tc/runtime.c`, `scripts/`), `libcudart` 13 `cudaDeviceProp` + prefetch/advise ABI adapter, optional CUDA `13.0` header allowance for `CUBLAS_FP32_EMULATED_BF16X9_MATH` |
| — | `feat/aarch64-xavier-sm72` (integration branch) | `f7366282c2f376d0d7090eb1137e8da5a11f35c0` | Adds `vf-jitlink`, `vf-cli`, `scripts/vf` AArch64/Xavier defaults & `vf doctor` support on top of PR #3 |

### Verification Receipts (`volta-forever`)

* Portable crates locally (`macOS`): `cargo test -p vf-ptx -p vf-sass -p vf-adapt -p vf-fatbin -p vf-tables` -> `448 passed, 0 failed`.
* Full workspace on Xavier (`aarch64` Linux, `xavier_os/ports/volta-forever/build_and_test.sh --install`): `cargo test --workspace` -> **`604 passed, 0 failed, 1 ignored`**; all 11 forwarder libraries + `bf16tc/libvf_cublas_bf16.so` export/dependency checks PASS.
* Smoke gates (`test_xavier_sm72.sh`, build dist and `/opt/volta-forever`): `4/4` PASS (`tanh.approx.f32` `max_err=1.095441e-07`, `sm_75` cubin `e_flags=0x4b0548` `errs=0`, `libcudart.so.13` + `libcublas.so.13` SGEMM + `VF_CAPABILITY=8.0`, `libnvJitLink.so.13` `v13.5`).
* Full CUDA 13 stack (`test_cuda13_full.sh`): Gate A..E PASS (Gate B: `1024^3` cuBLAS BF16 `0.293 -> 0.696 TFLOPS` `2.38x`, `cublasLt` `0.333 -> 0.698 TFLOPS` `2.10x`, skinny `0.166 TFLOPS`, `max_err=0.00e+00`; `dmesg` zero new `nvgpu` errors; `CmaFree=426852->426852 KiB`).

### Ready-to-Run `gh pr create` Commands (`nbald/volta-forever`)

```bash
# PR 1 (base: nbald/volta-forever:main)
gh pr create --repo nbald/volta-forever --base main \
  --head BlivionIaG:pr/vf-sass-target-sm \
  --title "vf-sass,vf-adapt: parameterize target Volta SM (sm_70 default, sm_72 for Xavier)" \
  --body "Parameterizes target SM (70 default, 72 Xavier EF_CUDA_SM72) across vf-sass ELF emission and vf-adapt Policy, keeping sm_70 bit-identical by default. Verified on Xavier aarch64 and cargo test."

# PR 2 (after PR 1 merges onto main, or target pr/vf-sass-target-sm on fork)
gh pr create --repo nbald/volta-forever --base main \
  --head BlivionIaG:pr/aarch64-proxy-audit \
  --title "vf-proxy,vf-audit: AArch64 AAPCS64 trampolines, Tegra R36 table, sm_72 & CUDA 13->12.6 compat" \
  --body "Adds AAPCS64 proxy assembly trampolines, 644-symbol Tegra R36 libcuda export table, sm_72 detection with device-first caller gating, and pre-13.0 driver compatibility fallbacks (cuGetProcAddress* 12060, attrs 136..=147, cuCtxCreate_v4, cuEventElapsedTime_v2). Verified on Xavier."

# PR 3 (after PR 2 merges onto main)
gh pr create --repo nbald/volta-forever --base main \
  --head BlivionIaG:pr/aarch64-fwdgen-bf16tc \
  --title "vf-fwdgen,bf16tc: AArch64 forwarding stubs, CUDA 12.6 self-forward, sm_72 bf16tc, and cudart13 ABI" \
  --body "Adds AArch64 AAPCS64 forwarding stubs, CUDA 12.6 self-forwarding, sm_72 bf16tc kernels/stubs/runtime, libcudart 13 cudaDeviceProp + prefetch/advise ABI adapter, and optional CUDA 13.0 BF16X9 header matching. Verified with test_cuda13_full.sh (Gate B 2.38x BF16, max_err=0.00e+00) on Xavier."
```

---

## 2. `QuixiAI/nvdriver` (`BlivionIaG/nvdriver`)

* **Upstream base:** `master` @ `7ed49fbf73cdd490fbda1cd6a43e698f5070e6ef` (`+176` upstream commits from `4e77c1b9`)
* **Integration branch (`feat/arm64-xavier-gv11b`):** `43d1ca66feca0724ab04378e4c18a53c1269ff95`
* **Key upstream changes pulled in & reconciled:**
  - Upstream absorbed ~90% of our earlier `0001-arm64-pcie-xavier-support.patch` (`Makefile`, `utils.mk` `aarch64-unknown-none` + BTI/PAC/SCS/KCFI, Linux 6.12+/7.x shims across `diagnostic.c`, `gpu_owner.c`, `irq_adapter.c`, `nano_timer_adapter.c`, `rom_fw_adapter.c`, `uvm_node.c`, `rmapi_node.c`, `kernel/lib.rs`, `tools/check_kernel_module.py`), shrinking `0001` from `44.8K` to `20K` (mostly patch context; `7` files modified in `3e3ac04`).
  - Integrated Round 2 Waves 6–9 (`7f7021e`, `e83dd0e`, `a93577a`, `e7a1a5a`): `facts.boot0 != 0` multi-gen `gpu.rs` routing reconciled alongside `is_gv11b()`/`is_volta()`, Wave 6 hot-unplug `unmap_dev` reconciled with bus-agnostic `node->dev` + `node->pdev` in `rmapi_node.c`, and `9021e9d` `LIST_POISON` fix preserved.
  - Caught and fixed three AArch64 build/gate regressions introduced during upstream Waves 6–9:
    1. `tools/check_kernel_module.py`: Wave 7's `no_ARM64_NEON_FP` regex matched `objdump -dr` hex line offsets (`d0:`, `d4:`, `d8:`) and unprefixed branch targets (`b.ne d8 <...>`), causing every AArch64 object check to fail; restricted check to real instruction operands and fixed `--object-only` positional parsing.
    2. `utils.mk`: added `-C unsafe-allow-abi-mismatch=branch-protection` on ARM64 BTI/PAC flags (matching upstream's x86_64 `RETPOLINE` flag) + optional `RUST_KERNEL_EXTRA_FLAGS` hook.
    3. `src/nvidia/Makefile`: retained `--strip-unneeded` on `$(OBJCOPY)` so dead GC'd `core`/`compiler_builtins` soft-float/`u128` `UND` entries do not remain in `nv-rust.o_binary`'s `.symtab` on AArch64.

### Stacked PR Branches

| Order | Head Branch -> Base | Head SHA | Scope |
|---|---|---|---|
| 1 | `pr/arm64-linux7-kbuild-compat` -> `QuixiAI:master` | `3e3ac04b20895a006e4c30db00ec2460ec2ac76d` | Fix Wave 7 `check_kernel_module.py` AArch64 NEON/FP false positive & `--object-only` arg handling, add `-C unsafe-allow-abi-mismatch=branch-protection` + `RUST_KERNEL_EXTRA_FLAGS` in `utils.mk`, `--strip-unneeded` in `src/nvidia/Makefile`, `aarch64-unknown-none` target in `rust-toolchain.toml`, `dsb st` in `pci_adapter.c` host fixtures, `ioctl_policy.h` LP64 `_Static_assert`s, and non-x86 `hypervisor.rs` fallback |
| 2 | `pr/gv11b-arch-mmu-fw` -> `BlivionIaG:pr/arm64-linux7-kbuild-compat` (after PR #1 merges: `QuixiAI:master`) | `394f88b1c55de5f39c1fa23cbb695c3747d6979e` | Tegra194 `GV11B` (`0x15b`) `chip_arch` profile, `VoltaIntegrated` sysmem MMU PTE format, and `gv11b_fw` netlist/ucode parsers + unit tests |
| 3 | `pr/gv11b-rmapi-sysmem-userd` -> `BlivionIaG:pr/gv11b-arch-mmu-fw` | `31d278577317679f6f0e5465789678d067309501` (`f1d5784`, `5f8ecf8`, `5d8aa61`, `31d2785`) | Enable `GV11B` (`0x15b`) Volta device/subdevice controls, `FERMI_VASPACE_A`, channel/engine lifecycle (`is_gv11b()`/`is_volta()`), and unified `Backing::System -> Aperture::SystemCoherent` USERD |
| 4 | `pr/gv11b-platform-driver` (`= feat/arm64-xavier-gv11b`) -> `BlivionIaG:pr/gv11b-rmapi-sysmem-userd` | `43d1ca66feca0724ab04378e4c18a53c1269ff95` | Opt-in (`tegra_gv11b=0` default) `nvidia,gv11b` Linux `platform_driver` and bus-agnostic `rmapi_node` (`node->dev` + `node->pdev`) registration |

### Verification Receipts (`nvdriver`)

* Upstream CI gates (`macOS` + `Xavier`): `cargo fmt --all -- --check`, `cargo clippy --workspace --all-targets -- -D warnings`, and `cargo test --workspace` (`981 passed, 0 failed, 124 ignored`: `nv-rs-abi` 2, `nv-rs-core` 963 unit + 16 integration tests) all PASS; refactored `gv11b_bridge` (`src/{util,dispatch,pipelines,gates,rmapi_gate,main,gpu_ctx,nvgpu_abi,cubin,qmd}.rs`) passes `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, and `4/4` unit tests.
* `kbuild_736_check.sh` on Xavier (`Linux 7.3.6-xavier1-gpu` `15w-stock`): `bootstrap_rust_core.sh` cache hit (`Using cached aarch64-unknown-none core/compiler_builtins`); `nvidia_rs.ko` + `nvidia_rs_{modeset,peermem,drm}.ko` Kbuild PASS; `tools/check_kernel_module.py` **18/18 checks `"passed": true`** (`largest_stack: 960`, `no_ARM64_NEON_FP: true`); `ksymtab audit: all 202 imported kernel symbols present in /proc/kallsyms`; `modinfo audit: PASS` (`vermagic: 7.3.6-xavier1-gpu`, `Dual MIT/GPL`).
* `build_check.sh` on Xavier: `cargo test --workspace` (`981` passed), `tools/test_pci_bridge.sh` (`106` mock checks + `1` unit test), `platform_driver.c` host fixture (`PASS`), `aarch64-unknown-none` `nv-rust.o_binary`, `check_kernel_module.py --object-only` (`14/14` `"passed": true`), and AArch64 GCC `ioctl_policy.h` LP64 / `platform_driver.c` compile PASS.
* `gv11b_bridge/run_live_gv11b.sh --rebuild` on Xavier (`0` `libcuda`/`libcudart` linkage, `/opt/nvdriver-gv11b/bin/nvdriver-gv11b-runner`):
  - Unit tests (`4/4` PASS) and live Gates 1–8 PASS:
    - Gate 4 (`VOLTA_DMA_COPY_A` `0xc3b5`): `4 MiB` `0` mismatches, `32x4 MiB = 8.77 GB/s` (median `473.5 us/copy`).
    - Gate 5 Kernel A..G (`sm_72` cubins, single-page control slot packing & bulk WC slice uploads): `axpy_kernel` `0/16384` mismatches; `wmma_matmul_16x16x16` `0.000000`; `wmma_gemm_256` `0.058 TFLOPS` (`578.3 us`); `wmma_gemm_smem_512` `0.078 TFLOPS` (`3433.7 us`); `wmma_gemm_smem_1024` `0.214 TFLOPS` (`10052.7 us`); double-buffered `64x64` `wmma_gemm_opt_1024` **`0.788 TFLOPS`** (`max_abs_diff=0.000000`); double-buffered 8-warp `128x128` `wmma_gemm_128x128_2048` **`1.397 TFLOPS`** (`12298.5 us`, `max_abs_diff=0.000000`); `--swiglu-pipeline` (`65,536` elems `0.000000` diff, `4522.5 us`, `0` leaks); `--attention-pipeline` (`H=4 S=128 D=64`, `32,768` elems `0.000000` diff, `3997.9 us`, `0` leaks).
    - Gate 6 (`USERMODE_SUBMIT` `100/100`): median `11.2 us`, p95 `21.4 us`, `56,331 launches/s`, `fd_delta=0`, `CmaFree 426852->426852 KiB`.
    - Gate 7 (`nv_rs_core::rmapi` GV11B lifecycle): `NvStatus::OK`, `RM_ALLOC 0x41..0xc361`, `VA_BITS=49`, `ARCH_INFO=0x150/0xb/0xa2`, `work_token=0x10`, `CMD_SCHEDULE=OK`.
    - Gate 8 (`VOLTA_DMA_COPY_A` + `VOLTA_COMPUTE_A` concurrent): `16/16` rounds, `0` mismatches, `fd_delta=0`, `CmaFree 426852->426852 KiB`.
  - `DMESG_DELTA=0` (`sudo dmesg`), `GPU_MAX=675750000` (`15w-stock`).

### Ready-to-Run `gh pr create` Commands (`QuixiAI/nvdriver`)

```bash
# PR 1 (base: QuixiAI/nvdriver:master)
gh pr create --repo QuixiAI/nvdriver --base master \
  --head BlivionIaG:pr/arm64-linux7-kbuild-compat \
  --title "arm64: fix check_kernel_module NEON/FP false positive, PAC/BTI ABI mismatch, strip-unneeded, and LP64 guards" \
  --body "Fixes Wave 7's check_kernel_module.py AArch64 NEON/FP regex false-positive on objdump hex offsets/branch targets and --object-only arg handling, adds -C unsafe-allow-abi-mismatch=branch-protection + RUST_KERNEL_EXTRA_FLAGS in utils.mk, retains --strip-unneeded in src/nvidia/Makefile, adds aarch64-unknown-none to rust-toolchain.toml, dsb st in pci_adapter host fixtures, LP64 ioctl_policy assertions, and non-x86 hypervisor fallback. Verified with Linux 7.3.6 Kbuild (18/18 check_kernel_module + 202/202 ksymtab) and cargo clippy/test on Jetson AGX Xavier."

# PR 2 (after PR 1 merges onto master)
gh pr create --repo QuixiAI/nvdriver --base master \
  --head BlivionIaG:pr/gv11b-arch-mmu-fw \
  --title "gpu,mmu: add Tegra194 GV11B (0x15b) architecture profile, VoltaIntegrated MMU, and gv11b_fw parsers" \
  --body "Adds Tegra194 GV11B (0x15b) chip_arch profile, VoltaIntegrated system-memory GMMU V2 PTE helpers, and gv11b_fw netlist/ucode descriptor parsers. Verified live against /usr/lib/firmware/gv11b and /dev/nvgpu/igpu0 on Xavier."

# PR 3 (after PR 2 merges onto master)
gh pr create --repo QuixiAI/nvdriver --base master \
  --head BlivionIaG:pr/gv11b-rmapi-sysmem-userd \
  --title "rmapi(gv11b): enable GV11B (0x15b) Volta controls, channels, and SystemCoherent USERD" \
  --body "Enables GV11B (0x15b) device/subdevice controls, FERMI_VASPACE_A, swept class stage/channel lifecycle, and unified Backing::System -> Aperture::SystemCoherent USERD while keeping discrete GV100 and Wave 6-9 multi-gen boot0 checks unchanged. Verified live via Gate 7 rmapi self-test and cargo test."

# PR 4 (after PR 3 merges onto master)
gh pr create --repo QuixiAI/nvdriver --base master \
  --head BlivionIaG:pr/gv11b-platform-driver \
  --title "kernel-open: add opt-in Tegra194 GV11B platform_driver and bus-agnostic rmapi_node" \
  --body "Adds opt-in (tegra_gv11b=0 default) nvidia,gv11b platform_driver and bus-agnostic rmapi_gpu_desc registration (node->dev + node->pdev) reconciled with Wave 6 hot-unplug unmap_dev. Verified via Linux 7.3.6 Kbuild and platform_driver host fixtures."
```
