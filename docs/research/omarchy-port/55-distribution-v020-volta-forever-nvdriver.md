# Report 55 — Distribution v0.2.0, `volta-forever` (`sm_72`), and `nvdriver` (ARM64 PCIe)

Date: 2026-11-28  
Board: Jetson AGX Xavier 32 GB DevKit (`xavier-board`, `7.3.6-xavier1-gpu` + `dla.dtb`, pure CUDA `12.6.85`, driver `12060`, **0 reboots**)  
Scope: Parallel multi-agent port & release-engineering execution building on [Report 54](./54-hobbyist-dist-volta-forever-nvdriver.md).

---

## 1. Executive Summary

All three parallel tracks executed cleanly, passed independent verification gates, and integrated into hobbyist distribution **`0.2.0`**:

1. **Track A — `BlivionIaG/volta-forever` (`e9cb5376`) ported & installed (`/opt/volta-forever`, `xavier_os/ports/volta-forever/`):**
   - Ported to `aarch64`, Tegra R36 (`12060`), `GV11B sm_72`, and CUDA `12.6.85` (644 dynamic `cu*` exports, AAPCS64 `vf-proxy` & `vf-fwdgen` trampolines, 9 CUDA 13 -> CUDA 12.6 forwarders covering `2996/2996` symbols, `vf-audit` AArch64 glibc `2.43` integration with `xavier_os/nvml`).
   - Discovered and fixed a Tegra R36 `nvgpu` loader requirement: `cuModuleLoadData` rejects `sm_70` `e_flags` with `CUDA_ERROR_INVALID_SOURCE (300)` unless `EF_CUDA_SM72` (`0x48` low byte) is stamped (`vf_sass::translate::Options.target_sm = 72`, emitted `e_flags=0x4b0548`).
   - **Live GPU verification on `ssh xavier` (`test_xavier_sm72.sh`) passed 4/4 hardware gates:**
     - `SMOKE 1 PASS`: PTX `.version 8.7 / .target sm_75` kernel executing `tanh.approx.f32` (exact `CU25` `vllm-main` instruction) lowered cleanly to `sm_72` (`1 tanh expanded`, `max_err=1.095441e-07`).
     - `SMOKE 2 PASS`: `ptxas -arch=sm_75` cubin translated & executed on `GV11B` (`errs=0, out[5]=36.5`).
     - `SMOKE 3 PASS`: `libcudart.so.13` + `libcublas.so.13` forwarded SGEMM (`C=[19,22; 43,50]`) + `VF_CAPABILITY=8.0` NVML spoofing (`cc=8.0`).
     - `SMOKE 4 PASS`: `libnvJitLink.so.13` (`13.5`) linked `-arch=sm_80` PTX (`2472` bytes cubin).

2. **Track C — `QuixiAI/nvdriver` (`4e77c1b9`) ARM64 PCIe eGPU port (`xavier_os/ports/nvdriver/`):**
   - Ported for discrete PCIe NVIDIA GPUs in the AGX Xavier DevKit x16 (PCIe Gen4 x8) slot on Linux `7.3.6` (`utils.mk`/`Makefile` `ARCH=arm64`, `aarch64-unknown-none`, `-C code-model=small -C target-feature=-fp-armv8,-neon,+strict-align`, `hypervisor.rs` non-x86 fallback, `lib.rs` `udf #0` panic handler, `pci_adapter.c` `wmb()` / `dsb st` guard, LP64 `_Static_assert`s in `ioctl_policy.h`, and AArch64 ELF checks in `check_kernel_module.py`).
   - Verified cleanly via `bash xavier_os/ports/nvdriver/build_check.sh`:
     - `cargo test --workspace`: `nv-rs-abi` (`2` passed), `nv-rs-core` lib (`852` passed, `0` failed, `124` x86-oracle ignored), plus all integration suites (`fecs_mailbox`, `gpfifo_oracle`, `gr_load`, `gr_netlist`, `native_gpfifo`, `recorded_trace`, `software_control_replay`, `transport_replay`) and `test_pci_bridge.sh` (`95` mock checks).
     - `nv-rust.o_binary` compiled cleanly for `aarch64-unknown-none` and passed `check_kernel_module.py --object-only` (`largest_stack=1040`, zero FP/NEON instructions, zero unwind sections).
     - `ioctl_policy.h` LP64 check passed under `aarch64-elf-gcc -Werror`.
   - **Honest scope:** Built-in `GV11B` iGPU is NOT supported by `nvdriver`; full Linux `7.3.6` Kbuild `.ko` link (`KERNEL_SRC` headers absent here) and live PCIe eGPU silicon remain `NOT-TESTED`.

3. **Track B — Hobbyist Distribution `0.2.0` & Scrub Gate (`docs/ship/`, `xavier_os/ship/`):**
   - Eliminated all **45** pre-existing `HEAD` `scrub_check.sh` findings (plus 8 TensorRT version-string false positives) across `allowlist.txt` and 17 source/doc files without breaking tests (`test_stage_dla_candidate.sh` **267 passed, 0 failed**).
   - Bumped `xavier_os/ship/VERSION` to `0.2.0` and updated `docs/ship/*` + `xavier_os/ship/` for default kernel `7.3.6-xavier1-gpu` (`dla.dtb`), pure CUDA `12.6.85`, open-source NVML, Podman `6.2.1` + Docker CDI parity, isolated R36 Vulkan `1.3.251`, `xavier_lite`, `xavier-cve-watch.timer`, `200M` journald cap, and the **future CUDA 13 compatibility roadmap** (`volta-forever` + `nvdriver` limits).
   - Registered `own-xavier-nvml`, `own-xavier-lite`, `own-port-volta-forever`, and `own-port-nvdriver` as `SHIP-OK` in `xavier_os/ship/manifest/components.tsv` (`202` total rows: `24 SHIP-OK`, `163 FETCH-ONLY`, `12 DO-NOT-SHIP`, `3 UNKNOWN`).
   - Verified `make -C xavier_os ship-test` (`361 passed, 0 failed`), `bash xavier_os/ship/manifest/check_manifest.sh --summary --verify-lock` (`OK`), and `bash xavier_os/validate/tests/run_tests.sh --no-static` (`1996 passed, 0 failed`).

---

## 2. Deterministic Release Export Verification

After committing Tracks A/B/C and documentation updates cleanly on `main` (without pushing), two clean exports against `HEAD`:
- `xavier_os/ship/bin/xavier-os export --out /tmp/xos-v020-a --force`
- `xavier_os/ship/bin/xavier-os export --out /tmp/xos-v020-b --force`
both pass `scrub_check.sh` with **0 findings** and produce bit-identical release archives (`sha256` equality verified). See command log in `FEATURES.md` / session record.
