# QuixiAI/nvdriver — ARM64 PCIe Port for Jetson AGX Xavier DevKit

Reproducible ARM64 (AArch64) adaptation of [`QuixiAI/nvdriver`](https://github.com/QuixiAI/nvdriver)
(pinned upstream commit `4e77c1b9a13a581e73143428e0cca0369beca0b1`) targeting Linux `7.3.6` on the
Jetson AGX Xavier Developer Kit's PCIe Gen4 x8 (x16 mechanical) expansion slot.

## Hardware Scope & Limitations

- **Supported scope (compile/port target):** **Discrete PCIe NVIDIA GPUs ONLY** installed in the
  AGX Xavier DevKit's PCIe x16 slot.
- **Built-in `GV11B` iGPU is NOT supported:** The Jetson AGX Xavier integrated SoC GPU (`GV11B`)
  is wired over Tegra `host1x`/`nvmap` and uses `nvgpu` (not PCIe); `nvdriver` is a PCIe driver
  and cannot drive `GV11B`.
- **Unverified stages (honest status):**
  - Full Linux Kbuild `.ko` link (`KERNEL_SRC=...`): **NOT-TESTED** here (no Linux `7.3.6` ARM64
    kernel build headers are installed in this workspace).
  - Live PCIe discrete GPU bring-up: **NOT-TESTED** (no physical PCIe eGPU attached in the x16 slot).

## What the Patch Adapts

`patches/0001-arm64-pcie-xavier-support.patch` preserves `x86_64` behavior intact while adding
clean ARM64 support:

1. **`utils.mk`, `Makefile`, `src/nvidia/Makefile`, `rust-toolchain.toml`:**
   - Detects `ARCH=arm64` / `aarch64` (or native `aarch64` host) and selects
     `RUST_KERNEL_TARGET ?= aarch64-unknown-none` (also supports `aarch64-unknown-none-softfloat`).
   - Uses `-C code-model=small` and `-C target-feature=-fp-armv8,-neon,+strict-align` (instead of
     x86_64's `-C code-model=kernel`) alongside `-C relocation-model=static -C no-redzone=yes`.
   - Accepts `KERNEL_SRC` (in addition to `SYSSRC`/`KERNEL_SOURCES`), `LD`, `OBJCOPY`, and falls
     back to `PATH` for `rustc`/`cargo` when not in `$HOME/.cargo/bin`.
   - Strips unreferenced archive symbols (`--strip-unneeded` on `objcopy`) so dead
     `compiler_builtins` symbol-table entries do not pollute `nv-rust.o_binary`.
2. **`src/nvidia/src/hypervisor.rs`:**
   - Adds `#[cfg(not(target_arch = "x86_64"))]` fallback for `detect_current_x86` returning
     `HypervisorType::Unknown` (x86 CPUID probing does not exist on AArch64), plus unit test.
3. **`src/nvidia/kernel/lib.rs`:**
   - Gates `core::arch::asm!("ud2", ...)` behind `#[cfg(target_arch = "x86_64")]` and adds
     `#[cfg(target_arch = "aarch64")]` `udf #0` (plus portable `spin_loop` fallback).
4. **`kernel-open/nvidia/pci_adapter.c`:**
   - Gates x86 `sfence` behind `#ifdef __x86_64__`, uses `dsb st` on AArch64 host fixtures
     (`NV_RS_PCI_HOST_FIXTURE`), and uses Linux kernel `wmb()` on `#else` (ARM64 kernel build).
5. **`kernel-open/nvidia/ioctl_policy.h`:**
   - Documents LP64 AArch64 `asm-generic/ioctl.h` equivalence and adds C11 `_Static_assert` checks
     for `sizeof == 16` and field offsets (`size` @ 4, `pointer` @ 8) on `nv_rs_xfer` and
     `nv_rs_request`.
6. **`tools/check_kernel_module.py`:**
   - Adds AArch64 ELF disassembly/relocation/stack/redzone/SIMD checks, `OBJDUMP`/`READELF`/`NM`
     overrides, and `--object-only` mode when `.ko` is not built.

## Reproducible Build & Verification

### 1. Automated check (without kernel headers)

```bash
bash xavier_os/ports/nvdriver/build_check.sh
```

This clones upstream at `4e77c1b9a13a581e73143428e0cca0369beca0b1`, applies the patch, runs
`cargo test --workspace` and `tools/test_pci_bridge.sh`, compiles `nv-rust.o_binary` for
`aarch64-unknown-none`, runs `tools/check_kernel_module.py --object-only`, and compile-checks
`ioctl_policy.h` with an AArch64 GCC toolchain when present.

### 2. Full Linux 7.3.6 `.ko` Kbuild (on Xavier or with ARM64 kernel headers)

On the AGX Xavier running `7.3.6` (with `rustup target add aarch64-unknown-none` or `rust-src`,
and kernel build headers at `/lib/modules/$(uname -r)/build`):

```bash
KERNEL_SRC="/lib/modules/$(uname -r)/build" bash xavier_os/ports/nvdriver/build_check.sh
```

Or manually from a patched clone:

```bash
make modules ARCH=arm64 KERNEL_SRC=/lib/modules/$(uname -r)/build
```

Cross-compiling from an x86_64 host with ARM64 kernel headers:

```bash
KERNEL_SRC=/path/to/linux-7.3.6-arm64-build CROSS_COMPILE=aarch64-linux-gnu- \
    bash xavier_os/ports/nvdriver/build_check.sh
```

To bind a discrete PCIe GPU in the DevKit x16 slot (explicit opt-in BDF, never autoloads):

```bash
sudo insmod kernel-open/nvidia_rs.ko pci_target=0005:01:00.0
```
