# volta-forever port for Jetson AGX Xavier (`aarch64`, `sm_72`)

Reproducible source port of [`BlivionIaG/volta-forever`](https://github.com/BlivionIaG/volta-forever)
(pinned commit `e9cb537609fcc820ab04196db0f3ea4cf46de735`) for NVIDIA Jetson AGX Xavier
(`aarch64`, GV11B `sm_72`, Tegra R36 driver `12060`, CUDA `12.6.85`).

## What the patch changes

`patches/0001-aarch64-xavier-sm72-cuda126.patch` keeps `x86_64` behavior intact and adds
`aarch64` / `sm_72` / CUDA 12.6 support across the workspace:

- **`crates/vf-proxy`**:
  - Extracts and selects the 644-symbol Tegra R36 export table (`symbols/libcuda-540.5.0-r36-aarch64.txt`) on `aarch64`, gating `x86_64`-only `cuCtxSynchronize_v2` and `cuCtxGetDevice_v2`.
  - Adds AAPCS64 naked pass-through and atomic-counting trampolines in `build.rs` touching only `x16`/`x17` (saving `x9` transiently in `counted_*` and preserving `x0`–`x8`, `v0`–`v7`, `x30`, and `sp`).
  - Adds AAPCS64 `noting_caller!` and caller-passing `naked_asm!` wrappers in `src/hooks.rs`, and uses `config().policy.device_sm` instead of hardcoded `(7, 0)` in capability hooks, `fit.rs`, and `lazy.rs`.
  - Adds `/usr/lib/aarch64-linux-gnu/nvidia` and `/usr/lib/aarch64-linux-gnu` to `REAL_LIBCUDA_PATHS` on `aarch64`, queries `cuDriverGetVersion` (`12060 -> ptx_max=(8,5)`, `12020 -> (8,2)`, `13000 -> (9,0)`), and defaults runtime `device_sm` to `72` on `aarch64`.
- **`crates/vf-sass` & `crates/vf-adapt`**:
  - Adds `target_sm` (`70` default, `72` on Xavier) to `vf_sass::translate::Options` so translated cubins are tagged with `EF_CUDA_SM72` (`0x48` low byte) — empirically required on Tegra R36 `nvgpu` (which rejects `sm_70` `e_flags` with `CUDA_ERROR_INVALID_SOURCE = 300`, while executing `sm_70` SASS cleanly once tagged `72`).
  - Updates `vf_adapt::Policy` (`runs`, `lower_ptx`, `translatable`, `adapt_cubin`, `Policy::cuda_12_6()`).
- **`crates/vf-audit`**:
  - Matches physical compute capability `(7, 0) | (7, 2)` in `nvml_device_get_cuda_compute_capability` for compatibility with `/usr/local/lib/libnvidia-ml.so.1` on Xavier under `LA_SYMB_NOPLTENTER | LA_SYMB_NOPLTEXIT`.
- **`crates/vf-fwdgen`**:
  - Adds AAPCS64 forwarding assembly in `common.S`, `bf16_variant.S`, `emit.rs`, and `bf16.rs`.
  - Adds `cudart` (`libcudart.so.13 -> libcudart.so.12`) and `cudnn` (`libcudnn.so.9 -> libcudnn.so.9`) specs in `libs.rs`, plus optional `--new` self-forward mode in `main.rs` / `verify.rs` for generating CUDA 13 -> `/usr/local/cuda-12.6/lib64` forwarders (`libcudart.so.12`, `libcublas.so.12`, `libcublasLt.so.12`, `libcufft.so.11`, `libcurand.so.10`, `libcusolver.so.11`, `libcusparse.so.12`, `libnvrtc.so.12`, `libcudnn.so.9`).
  - Fixes `elf.rs` `.dynsym` parsing to skip `STB_LOCAL` / unnamed section entries emitted by modern GNU `ld` on `aarch64`, and fixes the `reads_the_system_libc` test path.
- **`crates/vf-jitlink`, `crates/vf-cli`, `scripts/`**:
  - Defaults `vf-jitlink`, `vf-translate`, and `vf-ptxas` to `sm_72` / CUDA 12.6 (`/usr/local/cuda-12.6`) on `aarch64`.
  - Updates `scripts/build.sh`, `scripts/build-forwarders.sh`, and `scripts/vf` (`find_cuda12` + `vf doctor` Xavier recognition + installing `dist/bin/vf`).

## Build, verify, and install on `<BOARD_HOST>`

On the Xavier board (with Rust and CUDA 12.6 installed):

```bash
# Build, run workspace unit tests, and run live sm_72 smoke tests:
bash xavier_os/ports/volta-forever/build_and_test.sh

# Build, test, and install to /opt/volta-forever + /usr/local/bin/vf:
bash xavier_os/ports/volta-forever/build_and_test.sh --install

# Run standalone live verification against /opt/volta-forever (or VF_DIST=...):
bash xavier_os/ports/volta-forever/test_xavier_sm72.sh
```

## Licensing

Upstream `volta-forever` is licensed under Apache-2.0 (`LICENSE`), with `crates/vf-tables`
licensed under LGPL-2.1-only (`crates/vf-tables/LICENSE`). See `NOTICE` for full attribution
preserved verbatim from upstream.
