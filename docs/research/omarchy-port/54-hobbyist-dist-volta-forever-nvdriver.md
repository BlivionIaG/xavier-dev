# Report 54: Hobbyist Distribution Audit, `BlivionIaG/volta-forever`, and `QuixiAI/nvdriver` Feasibility (2026-11-28)

Audit and planning report covering:
1. Readiness of `xavier-os` for hobbyist distribution (`xavier_os/ship/`, `docs/ship/`, `scrub_check.sh`).
2. Source-level evaluation & porting plan for **[`BlivionIaG/volta-forever`](https://github.com/BlivionIaG/volta-forever)** (`e9cb537609fcc820ab04196db0f3ea4cf46de735`) on Xavier (`aarch64`, `sm_72`, R36 `12060`).
3. Source-level evaluation of **[`QuixiAI/nvdriver`](https://github.com/QuixiAI/nvdriver)** (`4e77c1b9a13a581e73143428e0cca0369beca0b1`) for built-in `GV11B` iGPU vs PCIe x16 dGPU on ARM64 `7.3.6`.

---

## 1. Hobbyist Distribution & Export Gate (`xavier_os/ship/`, `docs/ship/`)

### 1.1 Automated Ship Suite & Export Gate State
- **`make -C xavier_os ship-test`:** **`360 assertions passed, 0 failed, 0 skipped`** (`2026-11-28`, covering static lint, config precedence, `--dry-run`, stubbed `doctor`/`fetch`/`image`, and fixture export determinism).
- **Clean-room NVML scrub fix:** Fixed our one finding flagged by `scrub_check.sh` in [`xavier_os/nvml/nvml_xavier.c`](../../../xavier_os/nvml/nvml_xavier.c#L34) (`"GPU-00000000-0000-0000-0000-000000000000"`, matching `allowlist.txt`). All Report 51–53 scripts, unit files, config drop-ins, `nvml`, Vulkan shim, Ansible roles, and pure CUDA 12.6 recipes under our files scan with **zero scrub findings**.
- **`bash xavier_os/ship/xavier-os export` on `HEAD`:** Currently **REFUSED** by `xavier_os/ship/scrub/scrub_check.sh` with **`46` findings** across pre-existing files committed since `551960f` (`2026-11-23`):
  - `EMAIL` (5 / 5 files), `HOSTNAME` (17 / 7 files, e.g. builder hostname references in `xavier_os/kernel-mainline/MANIFEST.md`, `build_nvfs_73.sh`, `lock/artifacts.lock`, `scripts/usb/stage_dla_candidate.sh`), `MAC` (1 in `kernel-mainline/MANIFEST.md`), `PRIVATE_IP` (10 in `lock/inputs.lock` & `cuda-toolkit-12-6/PKGBUILD` — CUDA `10.3.x.x` component versions matching IP regex, whereas only 12.2's `10.3.3.141` is allowlisted in `allowlist.txt`), `USERNAME` (10 across `docs/decisions/0018`, `scripts/llm/...`, `gds/xcufile/tools/xcufile_writetest.c`, `validate/ort/README.md`), `UUID` (2 in `selftest_system_validation.sh` and `test_stage_dla_candidate.sh`).

### 1.2 Stale `docs/ship/` & Packaging Items to Refresh for v0.2.0
1. **Versions & feature baseline:** [`docs/ship/README.md`](../../ship/README.md) and [`docs/ship/SUPPORT-MATRIX.md`](../../ship/SUPPORT-MATRIX.md) still describe `6.18.63-xavier3-gpu`, `CUDA 12.2`, old counts (`61/49/4/32/16 = 162` vs current `72/51/4/1/27/12 = 167`), and list `xavier_lite` (`CU26`), Podman (`C07`), DLA (`Z02`), NVMe throughput (`S04`), CVE watch (`X06`), and `7.x` kernels as broken/not planned/untested.
2. **Manifest & license audit (`components.tsv`, `LICENSES.md`):** Add `xavier_os/nvml/` (`Apache-2.0` clean-room), `xavier_os/scripts/gpu/{install_r36_vulkan_icd.sh,xavier_vk_icd.c}`, `xavier_os/scripts/containers/publish_podman_cdi.sh`, `xavier_os/scripts/security/install_cve_watch.sh`, `xavier_os/files/*`, `xavier_os/validate/vulkan/`, and resolve `UNKNOWN` rows (`xavier_lite`, kernel `7.3.6`, CUDA 12.6 standalone flow).
3. **Pure CUDA 12.6 + Kernel 7.3.6 onboarding:** Already landed in `xavier_os/Makefile`, `build_rootfs.sh`, `xavier_os/ansible/roles/{xavier_base,xavier_cuda}`, `nvml/Makefile` (deterministic `-ffile-prefix-map` + `--build-id=none`), `install_r36_vulkan_icd.sh` (pinned `nvidia-l4t-3d-core` deb + SHA-256), and `xavier_os/validate/`. Only the `xavier_os/ship/` wrapper (`lib/build.sh`, `lib/fetch.sh`, `lib/onboard.sh`) and `docs/ship/` guides need a dedicated v0.2.0 refresh pass plus clearing the 45 pre-existing scrub findings before distributing an export tarball.

---

## 2. Source Audit: `BlivionIaG/volta-forever` (`e9cb537609fcc820ab04196db0f3ea4cf46de735`)

### 2.1 Why It Fits Xavier (`sm_72`) & Direct Impact on `CU25`
`volta-forever` (`Apache-2.0`, instruction tables `LGPL-2.1` in `crates/vf-tables/LICENSE`) is a userspace CUDA 13 -> Volta compatibility layer (`libcuda.so.1` proxy + PTX lowerer + `sm_75`/`sm_80`->Volta SASS translator + `LD_AUDIT` library forwarder/version spoofer).

- **`tanh.approx.f32` already lowered:** [`crates/vf-ptx/src/lower/products.rs`](https://github.com/BlivionIaG/volta-forever/blob/main/crates/vf-ptx/src/lower/products.rs) expands `tanh.approx.f32 d, s;` (`1 - 2 / (exp(2s) + 1)`) cleanly — the exact PTX Turing instruction (`Feature 'tanh' requires .target sm_75 or higher`) that broke `vllm-main` (`CU25`) on `sm_72` in Report 53 §6.
- **PTX retargeting:** `vf_ptx::retarget(text, max_version, sm)` already takes arbitrary `(ptx_max, device_sm)` rather than hardcoding `70`.
- **`sm_72` recognition already present in places:** `crates/vf-adapt/src/lib.rs:71` (`of_cubin`) already matches `70 | 72 | 75`, and `vf-audit`'s `NVML_SM` spoofing integrates cleanly with `xavier_os/nvml` (`libnvidia-ml.so.1`).
- **Host compiler note:** On macOS `aarch64-apple-darwin`, `cargo test --workspace` fails only at link stage on Linux-specific `memfd_create`/`prctl` syscalls in `vf-ptxas` and `vf-proxy`.

### 2.2 File-by-File Adaptation Plan (`x86_64`/V100 -> `aarch64`/Xavier `sm_72`)

| Crate / File | Current Upstream Assumption (`x86_64` / V100 `580`) | Required Xavier Adaptation (`aarch64` / `GV11B sm_72` / R36 `12060`) |
|---|---|---|
| `crates/vf-proxy/build.rs` | `core::arch::naked_asm!("lock inc qword ptr [rip + ...]", "jmp qword ptr [rip + ...]")`; static `symbols/libcuda-580.178.04.txt` | Add `#[cfg(target_arch = "aarch64")]` AAPCS64 naked trampolines (`x16`/`x17` indirect tail jump + relaxed `ldadd`/`ldxr` counter, preserving `x0..x8`/`q0..q7`); add R36.5.2 `libcuda-540.5.0-r36-aarch64.txt` symbol list |
| `crates/vf-fwdgen/src/{common.S,bf16_variant.S,emit.rs,libs.rs}` | `common.S` & `bf16_variant.S` use x86_64 SysV ABI (`%rsp`, `%rdi..%r9`, `%xmm0..%xmm7`); `libs.rs` targets CUDA 13 -> `12.9.2` | Add `common_aarch64.S` & `bf16_variant_aarch64.S` saving/restoring AAPCS64 `x0..x8`, `q0..q7` around resolver calls (`br x16`/`br x17`); map CUDA 13 math SONAMEs (`libcublas.so.13`, `libcufft.so.12`, `libnvJitLink.so.13`, etc.) to Xavier's native `/usr/local/cuda-12.6/lib64/*.so.12` (note: CUDA 12.6 target `12.6.1.4` instead of `12.9.2`) |
| `crates/vf-adapt/src/lib.rs`, `crates/vf-sass/` | `Policy` defaults `device_sm = 70`, `ptx_max = (9, 0)`; `vf-sass` emits `sm_70` ELF flags & decodes/encodes against Volta SM70 tables | Parameterize `device_sm = 72` and `ptx_max = (8, 5)` (R36 `12060` CUDA 12.6 JIT ceiling); verify `nvgpu` acceptance of `sm_70`-flagged vs `EF_CUDA_SM72` cubins (GV11B is ISA-compatible with SM70 opcodes + INT8 dot products) |
| `crates/vf-proxy/src/lib.rs` | Discovers real `libcuda.so` via `/sys/module/nvidia/version` + x86 paths | Add Tegra R36 path `/usr/lib/aarch64-linux-gnu/nvidia/libcuda.so.1` discovery when `/sys/module/nvidia/version` is absent on `nvgpu` |
| `crates/vf-audit/src/lib.rs` | `la_objopen` uses `size_of::<usize>()` (`8`, valid on AArch64); comments assume x86_64 `la_symbind64` | Validate `la_symbind` (`La_aarch64_regs`) against Arch Linux ARM glibc `2.43` and test `@cudnn-version` + `nvmlDeviceGetCudaComputeCapability` spoofing against `xavier_os/nvml/libnvidia-ml.so.1` |
| Build environment | Requires Rust >= `1.88`, edition `2024` | Cross/native build in `aarch64` container or install Rust on Xavier (`30 GiB` RAM, zero issue) |

**Verdict:** **Recommended next port.** Adapting `volta-forever` to `aarch64` + `sm_72` + CUDA `12.6` unlocks unmodified CUDA 13 wheels (upstream PyTorch/vLLM PTX & `sm_75` SASS kernels) directly on Xavier.

---

## 3. Source Audit: `QuixiAI/nvdriver` (`4e77c1b9a13a581e73143428e0cca0369beca0b1`)

### 3.1 Built-In `GV11B` (`T194` SoC iGPU): **NO-GO as `nvgpu.ko` Replacement**
- `nvdriver` (`nvidia_rs.ko`) is a clean-room `#![no_std]` Rust + C-shim replacement for NVIDIA's **discrete PCIe Resource Manager (RM)** (`pci_register_driver`, BAR0/BAR1/BAR2 MMIO/VRAM, `/dev/nvidiactl`, `/dev/nvidia0`, `580.178.04` `CONFIG_MODVERSIONS` bridges to `nvidia-uvm.ko` and `nvidia-modeset.ko`).
- Even on Volta (`GV100`), `src/nvidia/src/gpu/pf_construct.rs` explicitly restricts native bringup: *"Only the recovered GV100 legacy PF profile is supported"*.
- Xavier's built-in `GV11B` sits on platform bus `17000000.gpu` with `host1x` syncpoints, `nvmap` unified DRAM/IOMMU heaps (no PCIe BAR1 VRAM, no VBIOS ROM), and a completely separate Tegra ioctl ABI (`/dev/nvgpu/igpu0/*`, `/dev/nvhost-ctrl`). Substituting `nvidia_rs.ko` for `nvgpu.ko` is architecturally impossible without writing a separate Tegra driver from scratch, though selected Volta (`GV100`) hardware modules (`src/nvidia/src/mmu/`, `fifo/`, `gpu/`) serve as clean-room Rust reference code.

### 3.2 Discrete PCIe GPU in AGX Xavier DevKit PCIe Gen4 x8 (x16 Slot) on ARM64 `7.3.6`
For running a discrete Maxwell–Blackwell/V100 PCIe GPU plugged into the Xavier DevKit's PCIe slot, the Rust core (`src/`) is already remarkably portable, with **four concrete `x86_64` -> `aarch64` porting boundaries**:
1. **`utils.mk` line 7:** Hardcodes `RUST_KERNEL_TARGET := x86_64-unknown-none` and x86 flags (`-C code-model=kernel -C no-redzone=yes`) -> add `aarch64-unknown-none` soft-float / `+strict-align` + `-C target-feature=-fp-armv8,-neon` (matching Linux ARM64 `-mgeneral-regs-only`).
2. **`src/nvidia/src/hypervisor.rs:97-107`:** Only `#[cfg(target_arch = "x86_64")]` around `core::arch::x86_64::__cpuid_count` -> add `#[cfg(not(target_arch = "x86_64"))]` fallback returning `HypervisorType::None`.
3. **`kernel-open/nvidia/pci_adapter.c:531-535`:** `nv_rs_pci_context_wc_flush()` uses inline x86 asm `__asm__ __volatile__("sfence" ::: "memory");` -> guard `#ifdef __x86_64__` with ARM64 `wmb()`/`dma_wmb()`.
4. **ARM64 Kernel & Userland ABI (`64K`/`4K` + PCIe WC):** Verify `ioctl_policy.h` alignment on ARM64 (commented *"Native x86_64 only"*), match `nvidia-uvm`/`nvidia-modeset` CRCs against **aarch64 `580.178.04`** open-kernel headers, check ARM64 `pgprot_writecombine` / coherent PCIe DMA cacheability (Tegra PCIe RP quirks), and handle `64K` page sizing cleanly (`L5`).

**License (`NOTICE.txt`, `licenses/supported-gpus.txt`):** Kernel C shim is `GPL-2.0`; repository carries no NVIDIA proprietary RM objects, `libcuda`, or firmware binaries (`gv100.fw`/GSP firmware stays user-fetched/extracted).

---

## 4. Recommended Next Phases (Awaiting User Direction)

1. **Phase 1 — Port `volta-forever` to Xavier (`aarch64` + `sm_72` + CUDA `12.6`):** Implement AAPCS64 trampolines (`vf-proxy` + `vf-fwdgen`), R36 `libcuda` (`12060`, PTX `8.5`) discovery, and test against `CU25` (`vllm-main`) and unmodified PyPI CUDA 13 PyTorch/triton wheels.
2. **Phase 2 — Hobbyist Distribution v0.2.0 Refresh (`docs/ship/` + `xavier_os/ship/`):** Update `docs/ship/{README,SUPPORT-MATRIX,INSTALL,ARCHITECTURE,LICENSES,RELEASE-CHECKLIST}.md`, `components.tsv`, and `xavier_os/ship/lib/` for Kernel `7.3.6` + pure CUDA `12.6.85` + NVML/Podman/Vulkan, clean or exclude the 45 pre-existing scrub findings, and verify `xavier-os export` passes `scrub_check.sh` end-to-end.
3. **Phase 3 (Optional) — `nvdriver` ARM64 PCIe Port:** Target discrete PCIe eGPUs in the Xavier DevKit x16 slot once physical PCIe test hardware is attached.
