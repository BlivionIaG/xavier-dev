# Report 56 — `QuixiAI/nvdriver` Ported to Internal `GV11B` (`0x15b`) + Live Rust Compute Execution (`gv11b_bridge`)

Date: 2026-11-28  
Board: Jetson AGX Xavier 32 GB DevKit (`xavier-board`, `7.3.6-xavier1-gpu` + `dla.dtb`, **0 reboots**)  
Scope: Extending [`xavier_os/ports/nvdriver/`](../../../xavier_os/ports/nvdriver/README.md) from ARM64 PCIe eGPU support (`0001`) to cover the AGX Xavier's integrated `GV11B` SoC GPU (`0x15b`, `17000000.gpu`), plus building and running a direct hardware compute bridge (`gv11b_bridge/`) on live Xavier silicon with zero `libcuda.so.1` linkage.

---

## 1. Architectural Key That Unlocked Internal `GV11B`

1. **Live Xavier `GV11B` characteristics match `GV100` Volta hardware classes (`0xc3c0`, `0xc397`, `0xc36f`, `0xc3b5`):**
   - `NVGPU_GPU_IOCTL_GET_CHARACTERISTICS` (`328 B` on R36.5 with `numa_domain_id`) reports `arch = 0x150`, `impl = 0xb` (`chip_id = 0x15b`), `rev = 0xa2`, `1` GPC × `4` TPC (`sm_72`), `USERMODE_SUBMIT = true`, `IO_COHERENCE = true`, and exact `VOLTA_COMPUTE_A` (`0xc3c0`), `VOLTA_A` (`0xc397`), `VOLTA_CHANNEL_GPFIFO_A` (`0xc36f`), and `VOLTA_DMA_COPY_A` (`0xc3b5`).
2. **`QuixiAI/nvdriver@4e77c1b9` already carries `nv_rs_core::compute::gv100`, `channels::GpEntry`, and `gr_netlist::Netlist`:**
   - Two missing `GV11B` gaps existed in `nvdriver` itself: `ArchFamily::from_boot42_arch` stopped at `0x14` (missing Tegra Volta `0x15`) and `TegraSocId::T194` mis-flagged `boot42_arch=0x14` + `gsp_supported=true`; and `mmu.rs` lacked an integrated `VoltaIntegrated` sysmem MMU variant permitting both `SystemCoherent` and `SystemNonCoherent` PTEs.
   - Instead of risking a blind `nvgpu.ko` unload over remote SSH (with `7.3.6` kernel build headers and the board's module-signing key absent on Xavier), we implemented:
     - **`0002-tegra194-gv11b-igpu-platform.patch`**: fixes `chip_arch` (`0x15` -> `Volta`, `T194` non-GSP), adds `Architecture::VoltaIntegrated` sysmem PTEs in `mmu.rs`, adds clean-room `#![no_std]` `gv11b_fw` firmware header parsers + `GV11B_POLICY`, and adds an opt-in (`tegra_gv11b=0` default) Linux `platform_driver.c` matching `"nvidia,gv11b"` with BPMP clock/reset/IRQ/MMIO adapters.
     - **`gv11b_bridge/`**: a standalone pure-Rust binary (`/opt/nvdriver-gv11b/bin/nvdriver-gv11b-runner`) linking `nv_rs_core` directly to Xavier's live `/dev/nvgpu/igpu0/*` + `/dev/nvmap` character devices with **zero** `libcuda.so.1` or `libcudart.so`, proving end-to-end live silicon execution on internal `GV11B`.

---

## 2. Independent Verification Results (2026-11-28)

### A. Kernel Port Build, Unit Tests & Binary Hygiene (`bash xavier_os/ports/nvdriver/build_check.sh`)
- **`cargo test --workspace -- --quiet`:** `nv_rs_abi` (`2` passed), `nv_rs_core` (`859` passed, `0` failed, `124` x86-oracle ignored), plus all integration suites (`fecs_mailbox`, `gpfifo_oracle`, `gr_load`, `gr_netlist`, `native_gpfifo`, `recorded_trace`, `software_control_replay`, `transport_replay`) passed.
- **`tools/test_pci_bridge.sh`:** `95` mock checks passed (`0` failed) + Rust IRQ/FIFO owner boundary test passed.
- **`platform_driver.c` host fixture:** `PASS` (native test + `/opt/homebrew/bin/aarch64-elf-gcc -ffreestanding -std=gnu11 -Werror`).
- **`aarch64-unknown-none` `nv-rust.o_binary` + `tools/check_kernel_module.py --object-only`:** `passed: true`, `arch: "aarch64"`, `largest_stack: 1040`, zero FP/NEON instructions, zero unwind sections.
- **`ioctl_policy.h` AArch64 LP64 check:** `PASS`.
- **`scrub_check.sh xavier_os/ports/nvdriver`:** `scanned 10 files ... PASS - no findings`.

### B. Live Xavier Internal-`GV11B` Silicon Compute (`ssh xavier 'bash -s' < xavier_os/ports/nvdriver/gv11b_bridge/run_live_gv11b.sh`)
- **`ldd` linkage check on `/opt/nvdriver-gv11b/bin/nvdriver-gv11b-runner`:** only `linux-vdso.so.1`, `libgcc_s.so.1`, `libc.so.6`, `/lib/ld-linux-aarch64.so.1` (`PASS`, zero `libcuda`/`libcudart`).
- **Gate 1:** `chip_id=0x15b` (`arch=0x150, impl=0xb, rev=0xa2, chars=328B, gpc=1, tpc/gpc=4, compute=0xc3c0, USERMODE_SUBMIT=true, IO_COHERENCE=true`) matched `nv_rs_core::gpu::chip_arch::profile_for(0x15, 0xb)` (`Tegra194 (Xavier / GV11B)`, non-GSP, `sm_72`) + `Architecture::VoltaIntegrated` coherent & non-coherent sysmem PTEs.
- **Gate 2:** Live `/usr/lib/firmware/gv11b/NET{A,B,C,D}_img.bin` (`[31, 31, 31, 34]` regions) + `acr_ucode_prod.bin` (`magic=0x10de, data=24320 B`), `fecs.bin` (`256 B`), `gpccs.bin` (`256 B`), and `gpmu_ucode_desc.bin` (`app=96000 B`) all validated via `nv_rs_core::gpu::gv11b_fw`.
- **Gate 3 (Live `GV11B` Compute Dispatch via `nv_rs_core::compute::gv100` + `USERMODE_SUBMIT`):**
  - `nvmap` `R36 (20 B)` write-combined zeroed buffers mapped with `SYSTEM_COHERENT` (`map_flags=0xa01`), `SETUP_BIND(R36, usermode=true)` doorbell mapped (`65536 B`), `ALLOC_OBJ_CTX(0xc3c0)` bound, `gv100::write_pushbuffer(..., subchannel=1)`, `GpEntry::encode(HostFormat::Turing, ...)`, `dsb sy`, doorbell kick:
    - `run 1: seed=0x12f04321 completion=0x11110001 output[0..64] verified`
    - `run 2: seed=0xdeadbeef completion=0x22220002 output[0..64] verified`
    - `run 3: seed=0x5a5a1337 completion=0x33330003 output[0..64] verified`
  - **Kernel log (`dmesg` diff):** `0` new `nvgpu` `[ERR]`, `fe exception`, or `hww_global_esr` lines.

---

## 3. Honest Boundaries

- **Standalone `nvidia_rs.ko` Kbuild `.ko` link (`KERNEL_SRC`):** `NOT-TESTED` in this workspace (Linux `7.3.6` kernel headers and the board's `CONFIG_MODULE_SIG_FORCE=y` signing private key live on the offline build host, not here).
- **Physical PCIe discrete GPU:** `NOT-TESTED` (no discrete PCIe GPU installed in the DevKit x16 slot).
- **Live internal-`GV11B` compute (`gv11b_bridge/`):** **VERIFIED** on real `7.3.6-xavier1-gpu` hardware with zero `libcuda.so.1` usage and zero reboot/session disruption.
