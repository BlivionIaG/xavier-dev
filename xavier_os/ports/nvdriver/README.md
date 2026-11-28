# QuixiAI/nvdriver — Dual-Bus ARM64 Port for Jetson AGX Xavier (PCIe + Internal `GV11B`)

Reproducible ARM64 (AArch64) dual-bus adaptation of [`QuixiAI/nvdriver`](https://github.com/QuixiAI/nvdriver)
(pinned upstream commit `4e77c1b9a13a581e73143428e0cca0369beca0b1`) targeting Linux `7.3.6` on the
NVIDIA Jetson AGX Xavier:

1. **Discrete PCIe NVIDIA GPUs** in the DevKit PCIe Gen4 x8 (x16 mechanical) expansion slot
   (`patches/0001-arm64-pcie-xavier-support.patch`).
2. **Internal Tegra194 `GV11B` iGPU** (`0x15b`, `sm_72`, `nvidia,gv11b` at `0x17000000`, unified
   `SYSMEM`, `patches/0002-tegra194-gv11b-igpu-platform.patch`).
3. **Live userspace-bridged compute runner** in [`gv11b_bridge/`](gv11b_bridge/Cargo.toml)
   (`nvdriver-gv11b-runner`), driving `nv_rs_core` command/class/MMU/netlist logic over Linux
   `/dev/nvgpu/igpu0/*` and `/dev/nvmap` without unloading or replacing `nvgpu.ko`.

## Honest Status & Boundaries

- **Full Linux `7.3.6` Kbuild `.ko` link (`KERNEL_SRC=...`):** **NOT-TESTED** here because Linux
  `7.3.6` ARM64 kernel build headers are not installed on this Mac build environment.
- **Replacing `nvgpu.ko` in kernel space:** Building and loading a standalone `nvidia_rs.ko` to
  bind `nvidia,gv11b` requires target kernel headers (`KERNEL_SRC=/lib/modules/$(uname -r)/build`)
  and, when module signing is enforced, the kernel's module-signing keys. The opt-in platform
  shim (`tegra_gv11b=1`, no `MODULE_DEVICE_TABLE(of, ...)`) never autoloads or competes with
  `nvgpu.ko` by default.
- **Live discrete PCIe GPU bring-up:** **NOT-TESTED** (no physical discrete PCIe GPU attached in
  the DevKit x16 slot).

## What Each Patch Adapts

### 1. `patches/0001-arm64-pcie-xavier-support.patch` (ARM64 PCIe Base)

Preserves `x86_64` behavior intact while adding clean ARM64 kernel-object build and ABI support:

- **`utils.mk`, `Makefile`, `src/nvidia/Makefile`, `rust-toolchain.toml`:**
  Selects `aarch64-unknown-none` (or `aarch64-unknown-none-softfloat`) for `ARCH=arm64`, applies
  `-C code-model=small -C target-feature=-fp-armv8,-neon,+strict-align`, supports `KERNEL_SRC`,
  `LD`, `OBJCOPY`, and strips unreferenced archive symbols from `nv-rust.o_binary`.
- **`src/nvidia/src/hypervisor.rs` & `src/nvidia/kernel/lib.rs`:**
  Non-x86 fallback returning `HypervisorType::Unknown`; AArch64 `udf #0` panic trap.
- **`kernel-open/nvidia/pci_adapter.c` & `ioctl_policy.h`:**
  `dsb st` / `wmb()` barrier support and LP64 C11 `_Static_assert` checks (`sizeof == 16`).
- **`tools/check_kernel_module.py`:**
  AArch64 ELF disassembly/relocation/stack/redzone/SIMD checks and `--object-only` mode.

### 2. `patches/0002-tegra194-gv11b-igpu-platform.patch` (Tegra194 `GV11B` iGPU Platform)

Preserves `x86_64` and discrete ARM64 PCIe defaults while adding Tegra194 `GV11B` (`0x15b`) support:

- **`src/nvidia/src/gpu/chip_arch.rs`:**
  Maps `0x15 => Some(ArchFamily::Volta)` in `ArchFamily::from_boot42_arch` so `GV11B`
  (`boot0`/`boot42 = 0x15b0_00a2`, `arch=0x15, impl=0xb`) resolves to `ArchFamily::Volta`,
  `MmuFormat::Ver2`, `compute=0xc3c0`, `3d=0xc397`, `channel=0xc36f`, `copy=0xc3b5`,
  `usermode=Some(0xc361)`, `gsp_supported=false`, `gsp_default=false`. Fixes
  `TEGRA_SOC_PROFILES[0]` (`TegraSocId::T194`) to `boot42_arch: 0x15`, `boot42_impl: 0xb`,
  `gsp_supported: false`, `gsp_default: false`, with unit tests.
- **`src/nvidia/src/mmu.rs` (+ `arena_tables.rs`, `table_store.rs`, `tests.rs`):**
  Adds `Architecture::VoltaIntegrated` (`va_bits: 49`, `page_sizes: &[K4, K64, M2]`, `format: 2`,
  40-bit physical/SMMU `address_bits`), allowing both `Aperture::SystemCoherent` and
  `Aperture::SystemNonCoherent` in `encode_pte` with the contiguous sysmem PTE encoding.
- **`src/nvidia/src/gpu/gv11b_fw.rs` (exported from `src/nvidia/src/gpu.rs`):**
  Pure `#![no_std]` safe Rust firmware header validators (`parse_netlist`, `parse_acr_header`,
  `parse_falcon_desc`, `parse_pmu_desc`) and `GV11B_POLICY` (`Gv11bBringupPolicy` with
  `has_sec2/vbios/vram/nvlink/rebar/uses_xve_eoi = false`, `compute_cap = (7, 2)`).
- **`kernel-open/nvidia/platform_driver.{c,h}`, `kernel-open/Kbuild`, `kernel-open/nvidia/pci_driver.c`:**
  Opt-in Linux `platform_driver` (`tegra_gv11b=0` default, binds `"nvidia,gv11b"` only when
  `tegra_gv11b=1`, no `MODULE_DEVICE_TABLE(of, ...)`). Supports `#ifdef NV_RS_PLATFORM_HOST_FIXTURE`
  for headerless host fixture compilation/testing and Linux `platform_get_resource`,
  `devm_ioremap_resource`, optional BPMP clocks/reset, `pm_runtime`, `platform_get_irq`,
  40/36/32-bit `dma_set_mask_and_coherent`, `PMC_BOOT_0`/`PMC_BOOT_42` (`0x15b`) identity check,
  and bounds/mutex-guarded MMIO `read32`/`write32` helpers.

## Live Compute Runner (`gv11b_bridge/`)

`gv11b_bridge/` provides `nvdriver-gv11b-runner` (`gv11b_bridge/Cargo.toml`), a standalone Rust
userspace bridge over `/dev/nvgpu/igpu0/*` and `/dev/nvmap` that uses `nv_rs_core` primitives
(`chip_arch`, `channels`, `compute::gv100`, `gr_netlist`, `gr_golden`) for live `GV11B` compute
execution without replacing `nvgpu.ko`.

## Reproducible Build & Verification

### 1. Automated check (without kernel headers)

```bash
bash xavier_os/ports/nvdriver/build_check.sh
```

This clones upstream at `4e77c1b9a13a581e73143428e0cca0369beca0b1`, applies both `0001` and
`0002`, runs `cargo test --workspace`, `tools/test_pci_bridge.sh`, and the `platform_driver.c`
host fixture, builds `nv-rust.o_binary` for `aarch64-unknown-none`, runs
`tools/check_kernel_module.py --object-only`, and compile-checks `ioctl_policy.h` and
`platform_driver.c` (`-DNV_RS_PLATFORM_HOST_FIXTURE`) with AArch64 GCC when available.

### 2. Full Linux 7.3.6 `.ko` Kbuild (on Xavier or with ARM64 kernel headers + signing keys)

On the AGX Xavier running `7.3.6` (with `rustup target add aarch64-unknown-none` or `rust-src`,
kernel build headers at `/lib/modules/$(uname -r)/build`, and module signing configured if the
kernel enforces signed modules):

```bash
KERNEL_SRC="/lib/modules/$(uname -r)/build" bash xavier_os/ports/nvdriver/build_check.sh
```

Or manually from a patched clone:

```bash
make modules ARCH=arm64 KERNEL_SRC=/lib/modules/$(uname -r)/build
```

Opt-in device binding (never autoloads):

```bash
# Discrete PCIe GPU in the DevKit x16 slot:
sudo insmod kernel-open/nvidia_rs.ko pci_target=0005:01:00.0

# Or internal Tegra194 GV11B platform device (only when nvgpu is unbound):
sudo insmod kernel-open/nvidia_rs.ko tegra_gv11b=1
```
