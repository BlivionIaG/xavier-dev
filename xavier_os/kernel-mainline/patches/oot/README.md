# Out-of-tree NVIDIA GPU patch sets (Track B, Xavier on mainline)

Target tree: **OE4T `nvidia-kernel-oot` superproject** `3428d01926de97ca8b0f25fe6edd9c76e19472a1`
(branch `wip-r36.5-6.18`; NVIDIA Jetson Linux **R36.5** OOT sources with community Linux 6.11..6.18 compatibility), *not* the
R35.6.5 `public_sources.tbz2`. Reason: the R35 nvgpu/nvhost stack is 5.10-only (≈79k lines of nvhost); Track B ports the R36
tree (which no longer ships T194 support) back to GV11B. Evidence: `docs/research/omarchy-port/09-mainline-track.md` §3.
Submodule gitlinks (verified by `fetch.sh`, printed by `git submodule status`):

| path | repo | rev |
|---|---|---|
| `nvidia-oot` | OE4T/linux-nv-oot | `ccf7646c57462776fe1093af6643c54653f59861` |
| `nvgpu` | OE4T/linux-nvgpu | `d530a48d64f9ad3020d9f3307f53e8dde8e3fba1` |
| `nvdisplay` | OE4T/nv-kernel-display-driver | `f48baa7a63e596a239e18be2dfae300aaf74d55b` |
| `hwpm` | OE4T/linux-hwpm | `4d8a6998760d85f98637dbf61597bfbb88158206` |
| `nvethernetrm` | OE4T/nvethernetrm | `22e582e01d1c9c258ac56873f1aa0822acb695f3` |
| `kernel-devicetree` | OE4T/kernel-devicetree | `19952c8e25702e9de23500c3b1fb351bf4380446` |
| `hardware/nvidia/t23x/nv-public` | OE4T/t23x-public-dts | `ed1b0f6b113bb050c8cda1ccb411a163f8e2799f` |
| `hardware/nvidia/tegra/nv-public` | OE4T/tegra-public-dts | `8ba5d53ef1e1753f9f2a5b1f7b7b5fc5039de68e` |

## Licences

NVIDIA OOT sources are **GPL-2.0-only** (kernel modules; some files MIT/BSD-3-Clause, see per-file SPDX headers; the
`nvdisplay` tree is MIT/GPL-2.0, `third-party/COPYING.nvdisplay`). The patches below keep their original authorship and
licence (GPL-2.0-only unless the patch header says otherwise). `third-party/LICENSE.jetson-nixos` is the GPLv2 text shipped by
jetson-nixos; `NOTICE.*` carry its attribution notes. No NVIDIA binaries (libcuda, firmware) are in this repository.

## Origin of the vendored sets (all byte-identical to upstream unless noted)

| prefix in `third-party/` | origin | what |
|---|---|---|
| `cybrix-0006..0020` | <https://github.com/CybrixSystems/armbian-build> commit `b673d05018528b6735408bd777f4e3bf33d5becf`, `extensions/jetson-l4t/files/dkms/` (also vendored by jetson-nixos `patches/armbian/nvidia-oot/`; compared: identical) | restore Xavier (T194/GV11B) in the R36.5 tree |
| `nixos-oot-*`, `nixos-nvgpu-*` | <https://github.com/AkosSeres/jetson-nixos> HEAD `5c52fee368f63e165e7536fc41394654c9eaf0b8`, `patches/nvidia-oot`, `patches/nvgpu` (AI-assisted author, see its README) | provider ownership, watchdog syscore API, two nvgpu fixes |
| `nv-nvmap-*`, `nv-nvgpu-*` | NVIDIA gitlab commits listed in `nv-r36.5.2-manifest.json` (R36.5.2 security backports, vendored by jetson-nixos `patches/nvidia-r36.5.2/`) | bounds/arithmetic checks |

`series` is the application order (identical to jetson-nixos `pkgs/nvidia-oot.nix`: superproject patches first, then the nvmap and
nvgpu security patches *inside their submodule directories*, zero fuzz). Version-specific drift fixes live in
`patches/oot/<MAJOR.MINOR>/` with their own `series` and are applied afterwards.

## What every patch does

| patch | dir | effect |
|---|---|---|
| cybrix-0006 mc-utils | root | nvgpu's `mc-utils` learns tegra194 (memory controller helper nvgpu depends on) |
| cybrix-0007 nv-platform display compat | root (nvdisplay) | add the T194 compatible to nvdisplay's platform match |
| cybrix-0008..0012 | nvdisplay generated HAL | enable T194/T19X HIDREV, HalVarIdx, rmconfig flags, `IsT194/IsT19X`, HAL registration so `nvidia.ko` (NVRM) can bind |
| cybrix-0013/0014 | nvdisplay | "NVRM only" GPU object for T194, name/address width |
| cybrix-0015 | nvdisplay | NVRM-only probe path (no display engine) for T194 |
| cybrix-0016 host1x-fence | nvidia-oot | add `nvidia,tegra194-host1x` to `host1x-fence` module alias table |
| cybrix-0017 mttcan | nvidia-oot | CAN `clk_set_parent` failure non-fatal on T194 (built only with the full, non-headless tree) |
| cybrix-0018/0019 | nvdisplay | conftest: `pci_resize_resource` signature, require `crypto_akcipher_verify` for LKCA (6.18 API drift) |
| cybrix-0020 tegra-fbdev | nvidia-oot | fbdev emulation for fb_info preallocated by fb-helper (6.18 API drift) |
| nixos-oot-0001 | nvidia-oot | `NV_OOT_BPMP_SKIP_BUILD=y` omits OOT `tegra_bpmp.ko` (hypervisor transport; name collides with mainline built-in); keep `ivc_ext`; host1x firewall define |
| nixos-oot-0002 | nvidia-oot | `NV_OOT_HEADLESS=y` omits camera/audio/SPI/VSE/SE provider subtrees |
| nixos-oot-0003 | nvidia-oot | watchdog-tegra adapts to the `struct syscore` context API (Linux ≥ 6.18.52) via conftest |
| nixos-nvgpu-0001/0002 | nvgpu | free-path mismatch in failed system-memory DMA allocations; usermode-mapping retry loop reset |
| nv-nvmap-0001..0003 | nvidia-oot | NVIDIA bug 6355805: invalid-handle deref, unchecked ranges in `GET_FD_FOR_RANGE_FROM_LIST` |
| nv-nvgpu-0001..0008 | nvgpu | NVIDIA bug 6355239: checked arithmetic (safe add/mul/sub helpers) in GV11B debug regs, AS alloc, remap, CE, PRAMIN/LTC. Keep all eight (later ones use earlier helpers) |

## Kernel-side companion patches (`../linux/<MAJOR.MINOR>/`)

Needed by the OOT build or by the Xavier hardware; `series.gpu` (full) and `series.boot` (EQOS/EMC/fan only, no GPU nodes).

| patch | what |
|---|---|
| cybrix-0004 nvmap carveouts, 0005 nvidia-nvrm node | DT nodes the OOT nvmap/nvidia drivers bind to (gpu profile only) |
| cybrix-0006/0007 | thermal-zone names for vendor userspace, enable the Tj zone (gpu only) |
| cybrix-0008, 0012 | EQOS AXI outstanding limits, multi-queue DT |
| cybrix-0009, 0010 | EMC clock floor from interconnect requests on T186/T194; EQOS requests ICC bandwidth (EMC otherwise stays at the boot frequency and EQOS RX stalls) |
| cybrix-0011 (author Sam Edwards) | stmmac RX buffer-exhaustion recovery (6.18.57 refresh by jetson-nixos) |
| nixos-0001 | arm64 defconfig tegra-drm off (6.18 only; redundant because our fragments set it; absent in 7.3) |
| nixos-0002 | active fan trips (25/60/75 C) so the kernel drives the pwm-fan |
| nixos-0003 | `TEGRA_HOST1X_CONTEXT_BUS` selectable without in-tree host1x (gpu only) |
| nixos-0004..0007 | stmmac/EQOS TX ring/coalescing, PBL and FIFO depths copied from nvethernet; reset IRQ window fix |

## Our own changes (API drift and rebases)

Filled in per kernel series; see the "Drift log" in `../../MANIFEST.md` and the `<MAJOR.MINOR>/` subdirectories here.
