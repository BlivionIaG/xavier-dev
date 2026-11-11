# Alternative operating systems for the AGX Xavier

Researched 2026-11-11 (read-only web research; nothing tried on the board). Claims marked
[INFERENCE] were not verified by a source.

**Summary:** only NVIDIA's own L4T 35.x line (JetPack 5) keeps CUDA working on Xavier. Every newer route
either loses the GPU or needs a boot-chain/DTB change that `AGENTS.md` section 6 forbids without an ADR.
For modern LLM inference: stay on JetPack 5 and use llama.cpp (CUDA 11.4 native; CUDA 12.2 via
`cuda-compat`, or a 22.04 userland container for 12.x). See `docs/research/cuda-ceiling-and-volta-port.md`.

## Verdicts on the two named candidates

- **Armbian: not viable.** No official Xavier support. The only Jetson image found is a community Nano build
  from 2019-2020 ([forum](https://forums.developer.nvidia.com/t/armbian-for-jetson-nano/75454)). [INFERENCE] no
  tegra194 entry in Armbian's device list (list not fetched). Any Armbian boot would be mainline kernel, which
  means no CUDA.
- **Omarchy: not a Jetson target.** Its aarch64 ISO covers Snapdragon X, DGX Spark/GB10, N1x laptops, Apple
  Silicon VMs and Raspberry Pi; no Jetson/Tegra family is listed
  ([discussion 15702](https://github.com/omacom/omarchy/discussions/15702),
  third-party [N1x news](https://omarchycentral.com/news/omarchy-adds-support-for-nvidia-n1x-laptops-with-one-aarch64-iso-for-every-arm-board)).
  It uses a UEFI/ACPI-oriented `linux-omarchy` kernel (7.3), while Xavier boots NVIDIA's L4T device-tree/UEFI
  chain. [INFERENCE] expect no GPU and probably no boot; untested.

### What actually blocks Armbian / Omarchy (and who uses them)

1. **No CUDA without NVIDIA's kernel.** Xavier's GPU (GV11B) is driven by NVIDIA's out-of-tree `nvgpu` module built
   for the L4T 5.10 kernel, and `libcuda` from L4T talks to it. A mainline kernel (what Armbian and Omarchy ship)
   has no CUDA path; nouveau GV11B work (Thierry Reding, 2019-2020) never established compute
   ([INFERENCE] on current status). Result: CPU-only inference on 8 Carmel cores, far slower than the GPU.
2. **Boot chain.** MB1/MB2/UEFI live in the board's QSPI/eMMC and come from NVIDIA's flash. A generic distro
   can only sit on top of it (UEFI/extlinux then loads its kernel + DTB). Upstream Linux does carry
   `tegra194-p2972-0000.dts` (the AGX Xavier devkit; [torvalds/linux](https://github.com/torvalds/linux/blob/master/arch/arm64/boot/dts/nvidia/tegra194-p2972-0000.dts)),
   so booting mainline is plausible, but nobody in my searches reported a current working Xavier image, and a
   changed boot flow needs an ADR (`AGENTS.md` section 6).
3. **No board support to inherit.** Armbian has no Xavier board config that I could find; someone would have to
   write and maintain it. Omarchy is a Hyprland desktop on Arch with no Tegra target and no Wayland GPU
   acceleration on a mainline Xavier; it adds nothing for headless LLM serving.
4. **Hybrid is the only CUDA-keeping variant:** L4T kernel 5.10 + `nvgpu` + a newer Debian/Ubuntu userland.
   This is what corupta's 22.04 containers already deliver without replacing the host OS, and the CUDA ceiling
   (12.2 safe / 12.4 hack) is set by the driver, not by the distro, so a new host OS would not raise it.

**Armbian users:** the Armbian forum's "Other families" board lists requests for Jetson **Nano** images (for
example "Anyone have Armbian 24.11 image for Jetson Nano?", 8 replies,
[forum](https://forum.armbian.com/forum/176-other-families)) and nothing for Xavier. I found no Armbian-on-Xavier
users in a quick search; absence of results is not proof there are none.

### Can we retrofit / port? Yes, as a rootfs swap, not as Armbian/Omarchy as shipped

Keep NVIDIA's boot chain, L4T 5.10 kernel, `nvgpu` and initrd exactly as flashed, and replace only the **userland**
(Debian 12 / Ubuntu 22.04-24.04 / Arch ARM rootfs) with NVIDIA's L4T userspace libraries (`libcuda`, `nvrm`, tegra
EGL, from the `nvidia-l4t-*` debs) dropped in. This does not touch the boot chain, so it fits `AGENTS.md` section 6.
Existing proof that non-Ubuntu rootfs on L4T kernels works: NixOS ([jetpack-nixos](https://github.com/anduril/jetpack-nixos)),
Yocto ([OE4T](https://github.com/OE4T/meta-tegra)), and corupta's 22.04 userland on JP5 (as containers).

- **Armbian:** its value is board configs and mainline kernel patches; neither applies. You could use its build
  system to produce a rootfs, but a plain `debootstrap` does the same. [INFERENCE: effort weeks, untested.]
- **Omarchy:** its Hyprland desktop needs Wayland GPU acceleration, which NVIDIA does not provide on R35 (X11-era
  Tegra display stack) [INFERENCE]; headless it is just Arch + dotfiles with no benefit for inference.
- **Hard parts:** `nvidia-l4t-*` package scripts assume Ubuntu 20.04 (force-install or unpack manually), keeping
  kernel modules in sync with the userland, and re-creating `nv-l4t-bootloader-config` so the UEFI retry counter
  (ADR 0003) is reset on every good boot, otherwise the board can drop into recovery again.
- **What it buys:** newer glibc/gcc/Python natively. It does **not** raise the CUDA ceiling (12.2 safe / 12.4
  hack), which is set by the driver. The same userland is available today in a container for far less risk.
- **Cheapest experiment:** `debootstrap` a Debian 12 or Ubuntu 22.04 arm64 rootfs into a directory on the NVMe
  and `systemd-nspawn` into it with `/usr/lib/aarch64-linux-gnu/tegra` and `/dev/nvhost-*` bound in; if
  `deviceQuery` and llama.cpp run there, a full rootfs swap is proven feasible without touching boot.

## Ranked table

| # | Candidate | Boots Xavier? | GPU / CUDA | Newer than stock? | Effort | Risk | Source |
|---|---|---|---|---|---|---|---|
| 1 | JetPack 5.1.7 / L4T R35.6.5 (current) | yes | CUDA 11.4; 12.2 via compat | baseline | none | low | repo research doc |
| 2 | JetPack 5.1.8 / L4T R35.7 (final JP5, 2026-10-30) | yes | same CUDA 11.4 stack | minor fixes only | low (apt upgrade path) | low | [JP 5.1.8](https://developer.nvidia.com/embedded/jetpack-sdk-518) |
| 3 | Ubuntu 22.04 userland in a container on the JP5 kernel (corupta) | yes (containers) | CUDA 12.2 verified, 12.4 practical max, 12.9 segfault | newer CUDA, PyTorch 2.7, glibc 2.35 | medium | medium | [corupta/jetson-containers-jp5](https://github.com/corupta/jetson-containers-jp5) |
| 4 | OE4T meta-tegra `kirkstone` / `scarthgap-l4t-r35.x` (Yocto) | yes (R35.6.4 lists AGX Xavier) | CUDA 11.4 | OS packaging only, same 5.10 kernel | high | medium | [meta-tegra](https://raw.githubusercontent.com/OE4T/meta-tegra/kirkstone/README.md), [OE4T docs](https://oe4t.github.io/master/print.html) |
| 5 | NixOS via anduril/jetpack-nixos (JP5 only for Xavier) | reportedly | CUDA 11.4 | no | high | medium | [jetpack-nixos](https://github.com/anduril/jetpack-nixos) |
| 6 | Mainline kernel on L4T rootfs | yes (2020, kernel 5.7-rc7, mainline DTB flash needed) | lost (no CUDA) | kernel only | high | high (boot chain) | [anastas.io](https://anastas.io/embedded/linux/2020/06/01/mainline-linux-xavier.html) |
| 7 | nouveau on mainline (GV11B) | only with mainline kernel | no CUDA; compute not established | kernel | high | high | [2019 series](https://lists.freedesktop.org/archives/dri-devel/2019-September/235533.html); merged status unverified |
| 8 | JetPack 6 / L4T 36 | no | n/a | n/a | n/a | n/a | [NVIDIA staff: Orin only](https://forums.developer.nvidia.com/t/excuse-me-when-will-jetpack-6-be-available-on-agx-xavier/275159) |
| 9 | Canonical Ubuntu for Jetson 22.04/24.04 | no (Orin only) | n/a | n/a | n/a | n/a | [release notes](https://canonical-ubuntu-for-jetson.readthedocs-hosted.com/latest/reference/release-notes/server-jammy/) |
| 10 | Armbian / Omarchy / Debian / Fedora / Arch ARM | no verified Xavier image | GPU lost | kernel/userland | high | high | see verdicts |

RidgeRun sells extended JP5 kernel maintenance after EOL
([EOL notice](https://forums.developer.nvidia.com/t/announcing-end-of-life-for-nvidia-jetpack-5-with-the-release-of-jetpack-5-1-8/387449));
scope and pricing not verified.

## Recommendation for "modern LLM inference on this board"

1. Stay on JetPack 5. Consider the 5.1.8 / R35.7 upgrade as a snapshot-wrapped apt step (do not reflash).
2. llama.cpp on the host CUDA stack. Published Xavier numbers
   ([dnewcome/jetson-llm](https://github.com/dnewcome/jetson-llm)): Qwen3-8B Q4_K_M about 13.7 tok/s,
   Qwen2.5-14B Q4_K_M about 7.6 tok/s; not reproduced by us.
3. Need CUDA 12.x or newer PyTorch: use `cuda-compat-12-2` on the host, or corupta's 22.04 container (12.4 max).
   Skip TensorRT-LLM and flash-attn (need glibc 2.35 or sm_80+).
4. Do not pursue OS replacements: they lose the GPU or require boot-chain changes the repo forbids.

Note: ADR 0002 says OE4T is "Orin only"; the OE4T branch table lists AGX Xavier on R35.6.4 (CUDA 11.4 stack).
