# GV11B Direct Hardware Compute Bridge (`nv_rs_core` over `/dev/nvgpu/igpu0/*` + `/dev/nvmap`)

Pure-Rust hardware bridge driving the Jetson AGX Xavier's integrated `GV11B` (`17000000.gpu`,
chip ID `0x15b`) directly through Linux `/dev/nvgpu/igpu0/*` and `/dev/nvmap` using
`QuixiAI/nvdriver`'s `nv_rs_core` crate (`compute::gv100`, `channels::GpEntry`,
`gpu::gr_netlist`, `gpu::chip_arch`, `gpu::gr_golden`) — with **zero** `libcuda.so.1` or
`libcudart.so` linkage or runtime usage.

## Why This Exists

`QuixiAI/nvdriver` targets discrete PCIe NVIDIA GPUs (`nv_rs_core` + `nvidia_rs.ko`). Xavier's
on-die `GV11B` iGPU is wired on Tegra `host1x` / `nvmap` and driven by `nvgpu.ko` rather than
PCIe. This bridge connects `nv_rs_core`'s Volta compute/channel/netlist modules directly to
the live `nvgpu` UAPI on Xavier without modifying `nv_rs_core`.

## Verification Gates

1. **Gate 1 — Live Characteristics (`NVGPU_GPU_IOCTL_GET_CHARACTERISTICS`):**
   Opens `/dev/nvgpu/igpu0/ctrl`, handles both R36+ (`328 B` with `numa_domain_id` + tail) and
   R35 (`312 B`) structs, verifies `chip_id == 0x15b` (`arch = 0x150`, `impl = 0xb`),
   `compute_class == 0xc3c0`, `threed_class == 0xc397`, `gpfifo_class == 0xc36f`,
   `dma_copy_class == 0xc3b5`, and cross-checks against `nv_rs_core::gpu::chip_arch`
   (`tegra_soc_profile(TegraSocId::T194)`, `is_gpfifo_class`, `is_copy_engine_class`) and
   `nv_rs_core::gpu::gr_golden::method_class_kind`.
2. **Gate 2 — Live Firmware Netlist Parse:**
   Reads `/usr/lib/firmware/gv11b/NET{A,B,C,D}_img.bin` on the board and parses all four via
   `nv_rs_core::gpu::gr_netlist::Netlist::parse()`, asserting region counts `[31, 31, 31, 34]`.
3. **Gate 3 — Direct `GV11B` Compute Dispatch (Zero `libcuda`):**
   - Opens `/dev/nvmap` and `/dev/nvgpu/igpu0/ctrl`, allocates a unified GPU AS (`[0x4000000,
     0x2000000000)`), reserves a fixed VA window at `0x1_0000_0000` (`ALLOC_SPACE`), allocates
     write-combined zeroed buffers (`code`, `constants`, `output`, `qmd`, `completion`,
     `pushbuf`, `gpfifo`, `userd`, `err_notifier`), and maps the compute pages into GPU VA space
     (`MAP_BUFFER_EX`, R36 `SYSTEM_COHERENT` / R35 dialect fallback).
   - Opens a TSG and channel, binds AS and TSG, runs `SETUP_BIND` (usermode doorbell via
     `USERMODE_SUPPORT` + `mmap(ctrl_fd)` when `USERMODE_SUBMIT` is advertised, or kernel
     `SUBMIT_GPFIFO` via `--submit-ioctl`), and allocates `VOLTA_COMPUTE_A` (`0xc3c0`) via
     `ALLOC_OBJ_CTX`.
   - Populates `gv100::CODE` (`native_hello_sm70.bin`), `gv100::write_constants`,
     `gv100::write_qmd`, `gv100::write_pushbuffer` (targeting compute subchannel `1`), and
     encodes the GPFIFO entry via `GpEntry::encode(HostFormat::Turing, ...)`.
   - Issues an AArch64 `dsb sy` barrier before kicking the hardware doorbell (or ioctl submit),
     polls `completion[0]` with a bounded 2 s timeout, and verifies `completion[0] == payload`
     plus all 64 words `output[0..64] == gv100::expected_output(seed, i)` across 3 distinct
     seeds.

## Files

- `Cargo.toml`: Standalone pure-Rust crate depending on `nv-rs-core` (pinned commit
  `4e77c1b9a13a581e73143428e0cca0369beca0b1`, zero crates.io dependencies).
- `src/nvgpu_abi.rs`: Hand-written MIT ABI structs, ioctl encodings, compile-time size/request
  assertions, and minimal libc FFI bindings.
- `src/main.rs`: Gate 1–3 runner (`nvdriver-gv11b-runner`).
- `run_live_gv11b.sh`: Board verification script (`ldd`, live gates, `dmesg` check, `--rebuild`).

## Usage

Run the installed live check on Xavier from a host with SSH configured:

```bash
ssh xavier 'bash -s' < xavier_os/ports/nvdriver/gv11b_bridge/run_live_gv11b.sh
```

Rebuild from source on Xavier, reinstall `/opt/nvdriver-gv11b/bin/nvdriver-gv11b-runner`,
and run all gates:

```bash
ssh xavier 'bash -s -- --rebuild' < xavier_os/ports/nvdriver/gv11b_bridge/run_live_gv11b.sh
```

Select a specific gate or submission path:

```bash
/opt/nvdriver-gv11b/bin/nvdriver-gv11b-runner [--gate1] [--gate2] [--gate3] [--usermode|--submit-ioctl]
```
