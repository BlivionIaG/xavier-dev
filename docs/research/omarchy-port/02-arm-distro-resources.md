# 02 - ARM/aarch64 distro projects as bases for an Omarchy-style Xavier OS

Researched 2026-11-11 by agent `PortArmDistros`. Read-only web/GitHub research (`gh api`, `curl`, web search). Nothing was run
on the board and nothing was changed in the repo except this file. Claims not verified from a primary source are marked
[INFERENCE]. "Last activity" is the GitHub `pushed_at` / newest relevant commit seen on 2026-11-11.

Scope: rank the ARM distro projects and tooling we could build a Jetson AGX Xavier (Tegra194, GV11B sm_72) OS from, keeping
a working CUDA 12.x GPU stack. Board facts: `AGENTS.md` section 0.0; prior research: `docs/research/alternative-os.md`,
`docs/research/cuda-ceiling-and-volta-port.md`.

## 0. Bottom line

1. **Recommended base: Arch Linux ARM userland + NVIDIA's L4T 35.6.5 packages repackaged as pacman packages ("Track A").**
   Keep the flashed boot chain and the 5.10.216-tegra kernel (+ `nvgpu`/`nvmap`) exactly as they are; replace only the
   rootfs. Omarchy is itself Arch + Hyprland and upstream now builds for aarch64, and **two Jetson ports of exactly this shape
   already exist** (AGX Thor and AGX Orin; section 3.1). Nothing equivalent exists for Xavier, so this is a port of a pattern,
   not a lift-and-shift.
2. **Hedge / reference: NixOS `anduril/jetpack-nixos`.** It is the only *actively maintained, Xavier-specific* distro
   integration (JetPack 5 for AGX Xavier; commits 2026-11-10 and "Fix xavier regression" 2026-11-07). Lower effort to reach a
   booted, CUDA-capable system; wrong shape for "Omarchy".
3. **Source of truth for the packaging details: Yocto `OE4T/meta-tegra` (`scarthgap-l4t-r35.x` / `kirkstone`, R35.6.4).**
   Mine it for which `.so` comes from which deb, kernel recipe, CUDA/compat recipes, bootloader-update recipes; do not use as
   the OS.
4. **New since `alternative-os.md` (it should be amended): a second track exists - mainline Linux 6.18 + OE4T out-of-tree
   NVIDIA modules (patched to restore T194) + R36.5.2 userspace + CUDA 12.9 on AGX Xavier** ("Track B": CybrixSystems'
   Armbian fork and `AkosSeres/jetson-nixos`, Aug-Oct 2026). Both are AI-assisted, tiny (0 stars), and unreproduced by us, but
   they contradict three statements in our earlier docs (section 2). Track B changes the CUDA ceiling question and the
   "mainline = no CUDA" verdict; treat as a research spike, not a base.

## 1. Two tracks (rankings depend on which one a project serves)

| | **Track A: L4T-kernel hybrid** | **Track B: mainline + OOT NVIDIA** |
|---|---|---|
| Kernel | NVIDIA L4T 5.10.216-tegra (what the board runs) | mainline 6.18.x LTS + patches |
| GPU modules | in-tree `nvgpu`/`nvmap` of the L4T kernel | OE4T `nvidia-kernel-oot` R36.5 + 15 T194-restoring patches (`nvgpu`, `nvmap`, host1x, HAL tables) built out of tree |
| Userspace | `nvidia-l4t-*` 35.6.5 debs (libcuda 11.4 native; 12.2 via `cuda-compat-12-2`, already installed here) | `nvidia-l4t-*` 36.5.2 libs + `cuda_compat` 12.9 + Jetson cuBLAS 12.2.5.6 (only payload with sm_72 code) |
| Boot chain | unchanged: UEFI -> L4TLauncher -> extlinux (`AGENTS.md` section 6 compliant) | UEFI -> GRUB/EFI or extlinux with a mainline DTB; `efi=noruntime`; needs an ADR |
| CUDA reached | 12.2 (compat) - 12.4 (corupta) | 12.9 (author's claim, SGEMM + container smoke) |
| Display | R35 Tegra stack (HDMI fails on this board: `tegradc ... failed head enable`) | `drm/tegra` mainline works for scanout; no GPU rendering without OOT display |
| Evidence level | production (stock) + Thor/Orin ports | 2 repos, 1-2 boards, AI-written, unreproduced |

## 2. Corrections / updates to `docs/research/alternative-os.md`

| Earlier statement | What I found now |
|---|---|
| "Armbian: not viable ... only Jetson image is a community Nano build from 2019-2020" | Armbian upstream now ships **Jetson Nano** images (Debian 13 / Ubuntu 26.04, kernel 6.18.57, built 2026-10-21, mainline + nouveau, board maintained by `amazingfate`): [armbian.com/boards/jetson-nano](https://armbian.com/boards/jetson-nano); upstream commits 2026-10-21 "uefi-arm64-dt: add current 6.18 LTS ... enable Tegra", PR [#11034](https://github.com/armbian/build/pull/11034). **Xavier** is not in upstream; it exists only in a fork (section 3.3). |
| "No CUDA without NVIDIA's kernel ... mainline has no CUDA path" | Two repos claim mainline 6.18 + OOT `nvgpu` gives CUDA on AGX Xavier, with the same patch lineage (Cybrix -> Akos): [CybrixSystems/armbian-build @ b673d05](https://github.com/CybrixSystems/armbian-build/commit/b673d05018528b6735408bd777f4e3bf33d5becf) (2026-08-11), [AkosSeres/jetson-nixos](https://github.com/AkosSeres/jetson-nixos) (2026-10-24; boots on 2 boards, 68 h soak on one). They agree mainline *itself* has no GV11B driver: nothing binds `nvidia,gv11b`, nouveau stops at gp10b. [INFERENCE] The two are not independent evidence. |
| "CUDA ceiling is 12.2 safe / 12.4 hack, set by the driver" | True for the R35 driver (Track A). Track B uses the R36.5.2 UMD via `cuda_compat` 12.9.40580548, and records `cublasCreate` -> `ARCH_MISMATCH` for stock Jetson cuBLAS 12.6/12.9 (only sm_87/sm_101 cubins), fixed by pinning Jetson cuBLAS **12.2.5.6** ([validation.md](https://github.com/AkosSeres/jetson-nixos/blob/main/docs/validation.md)). **This matters for llama.cpp**, which uses cuBLAS unless built MMQ-only. |
| "Fedora/Debian/Arch ARM: no verified Xavier image" | Fedora ran on Xavier in 2021 via NVIDIA UEFI + mainline kernel but with no accelerated GPU ([nullr0ute, 2021-12](https://nullr0ute.com/2021/12/fedora-on-nvidia-jetson-xavier)). Arch Linux ARM + L4T on Thor and Orin is verified by community ports (3.1). |
| "Omarchy: not a Jetson target ... Arch + dotfiles with no benefit" | Upstream Omarchy 4 builds for aarch64; community Jetson ports exist for AGX Thor and AGX Orin (3.1). Whether Hyprland renders on R35/Xavier is a display question for `PortDisplayDesktop`, not answered here. |

## 3. Candidates

### 3.1 Arch Linux ARM (ALARM) - rank 1 as the *userland/packaging base*

**Project facts**
- Site/policy: [archlinuxarm.org](https://archlinuxarm.org), downloads page [about/downloads](https://archlinuxarm.org/about/downloads)
  (copyright 2009-2026). Rolling; generic AArch64 tarball
  `http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz` (HTTP 302 observed 2026-11-11) is explicitly "base
  userspace + mainline kernel for developers who set up boot themselves"
  ([platforms/armv8/generic](https://archlinuxarm.org/platforms/armv8/generic)). Extract with `bsdtar -xpf ... -C mnt` as
  root; then `pacman-key --init && pacman-key --populate archlinuxarm`. Package repos `core`, `extra`, `alarm`, `aur` under
  `http://mirror.archlinuxarm.org/aarch64/<repo>` (listing fetched 2026-11-11: `hyprland-0.57.2`, `docker-29.9.3`,
  `nvidia-container-toolkit-1.20.1`, `linux-aarch64-rc-7.4.rc2`; ~26k entries in `extra`).
- Build infra: the real build farm is private. Public pieces:
  [archlinuxarm/PKGBUILDs](https://github.com/archlinuxarm/PKGBUILDs) (1,046 stars; pushed 2026-11-10T23:37Z, same-day
  commits by Kevin Mihelich on firefox/go/pnpm, and by `graysky`/`bakamoe` on kernel configs) with custom PKGBUILD variables
  `buildarch` (bitmask; 8 = AArch64 only), `highmem`, `noautobuild`; and `alarm/devtools-alarm` (8 patches to Arch's
  `devtools`: `makechrootpkg` cache-dir, distcc, keep-mirrorlist, ARM `arch-nspawn` fix). Packages are signed by the build
  system with one key (`68B3537F39A313B3E574D06777193F152BDBE6A6`); db files are unsigned
  ([package-signing](https://archlinuxarm.org/about/package-signing)).
- Kernel packages: `core/linux-aarch64` and `core/linux-aarch64-rc` (PKGBUILD + `config` + `linux.preset` + `.install` +
  small DT patches; targets RK3399/RK3568/RPi5/Qualcomm). **No Tegra, Jetson or `linux-tegra` package, and no L4T package in
  ALARM or the AUR**: AUR RPC name/desc search for `l4t`, `nvidia-l4t`, `jetson` returned only `tegratop` (TUI monitor,
  2025-01-31) and `wendy` (CLI), 2026-11-11.
- Health: single long-time maintainer (Kevin Mihelich, GitHub company "Arch Linux ARM") plus a few kernel-config
  contributors; very active but a bus-factor-1 build farm. The official forum thread "Jetson Nano?" (2020-12 / 2021-03, locked)
  has one answer: download L4T, unpack the ALARM rootfs into `Linux_for_Tegra/rootfs`, delete `/boot/Image`, flash
  ([forum](https://archlinuxarm.org/forum/viewtopic.php?f=8&t=15008)).
- **Gotcha:** ALARM's `extra/cuda` is 13.4.3 (listing 2026-11-11). CUDA 13 removed offline compilation and library support
  for Maxwell/Pascal/Volta ([CUDA 13.0 notes](https://docs.nvidia.com/cuda/archive/13.0.0/cuda-toolkit-release-notes/index.html)),
  so ALARM's `cuda` cannot target sm_72; our own `cuda-12.2.x` package (from the NVIDIA aarch64 redist/deb we already
  installed) is mandatory. [INFERENCE] ALARM's `cuda` is the SBSA toolkit.

**Jetson precedents on Arch ARM (the reason it ranks first)**

| Project | Target | Last push | What it is | Relevance |
|---|---|---|---|---|
| [raytone-lab/Omarchy-Thor-T5000](https://github.com/raytone-lab/Omarchy-Thor-T5000) (MIT, 1 star) | AGX Thor, L4T R39.2.1, kernel 6.8.12-tegra | 2026-09-28 | Omarchy 4.0.4 on ALARM, NVIDIA kernel/modules/firmware/userspace repackaged from `.deb` to PKGBUILDs, GRUB `--removable --no-nvram` from USB or L4TLauncher `extlinux` entry for NVMe dual boot; CUDA 13.2, Docker CDI, Ollama; 4 attended slices done 2026-09-24..27; review trail in `docs/DECISIONS.md` | Closest analogue. Same method we would use on R35. Boot hygiene (read-only efivarfs, no UEFI-var writes, deadman reboot timer) parallels our ADR 0003 lesson. |
| [Babbletrax/omarchy-jetson](https://github.com/Babbletrax/omarchy-jetson) | AGX Orin 64 GB, JetPack 7.2.1 | 2026-10-27 | "Thin Jetson layer over upstream Omarchy 4" on ALARM; `linux-jetson` pacman kernel; `IgnorePkg = linux-aarch64 linux-aarch64-headers`; DP display; power modes; snapshot/rollback | Shows the thin-layer pattern and that Hyprland/UWSM works on an NVIDIA GBM/EGL stack (Orin/Thor, R39). |
| [jdvmi00/omarchy-spark](https://github.com/jdvmi00/omarchy-spark) | DGX Spark (GB10) | 2026-09-07 | Native ALARM + Omarchy, CUDA, Docker | Desktop layer the Thor port follows. |
| [alexisraitano-myffu/omarchy-arm](https://github.com/alexisraitano-myffu/omarchy-arm) | generic aarch64 | 2026-10-30 | `install.sh` that layers Omarchy onto a *running* ALARM system; README says upstream `quattro` now supports aarch64 natively | Install-onto-running-system path avoids needing an ISO/bootloader story (useful: we keep L4TLauncher). |
| [theSkele/arch-jetson-nano](https://github.com/theSkele/arch-jetson-nano) (29 stars; fork of `aroxu/arch-nano`, 2021-05-28) | Nano, L4T R32.7.3 | 2025-12-03 | Patches NVIDIA's `apply_binaries.sh` (`--keep-directory-symlink` for Arch's merged-/usr symlinks), `nv_customize_rootfs.sh`, flashes ALARM rootfs with `flash.sh` | Documents what breaks when NVIDIA's apply_binaries meets an Arch rootfs (merged `/usr` symlinks, `/boot/Image`). |
| [salivo/jetson-nano-archlinux-packages](https://github.com/salivo/jetson-nano-archlinux-packages) | Nano | 2025-07-25 | One PKGBUILD per `nvidia-l4t-*` deb (`core`, `cuda`, `3d-core`, `kernel`, `init`, `firmware`, `tools` ...), plus `extlinux.conf`, `linux-aarch64-nvidia-l4t.preset`, `tegra-xusb.mkinitcpio.hook` | R32-era but the closest published per-deb PKGBUILD set; `nvidia-l4t-kernel` shows the extlinux + mkinitcpio preset approach. |
| [Nags016/jetson-agx-xavier-setup](https://github.com/Nags016/jetson-agx-xavier-setup) | AGX Xavier, flashed **from** an Arch host | 2026-08-28 | Despite the name, only a flashing guide for Ubuntu L4T R35.5.0 from an Arch x86 host (OpenSSH DSA patch, PATH fix) | NOT an Arch-on-Xavier port. Useful only if we ever need to flash from an Arch workstation. |

**What can be reused as-is**
- ALARM generic aarch64 rootfs tarball + `pacman` repos for everything above the kernel (glibc/gcc/systemd/Hyprland/Docker/
  nvidia-container-toolkit) - current, newer than Ubuntu 20.04's glibc 2.31 / gcc 9.
- Upstream Omarchy 4 `omacom/omarchy` (46.7k stars, pushed 2026-11-10) as the desktop layer, with the Thor/Orin ports'
  "hash-gated overrides" technique (`packages/raytone-thor-omarchy/overrides/*` + `WATCHED.sha256`) to keep tracking upstream.
- The deb->pacman repack tooling and manifests from the Thor port; the per-deb PKGBUILD skeletons from salivo.
- NVIDIA's own repack tooling: `nvdebrepack.sh` in `Linux_for_Tegra/tools/Debian/` and `nv_repackager.sh`
  ([Jetson Linux dev guide](https://docs.nvidia.com/jetson/archives/r35.6.1/DeveloperGuide/SD/SoftwarePackagesAndTheUpdateMechanism.html)).

**What must be built/ported (Track A, R35.6.5)**
1. A private pacman repo `[xavier]` with signed packages: `l4t-core`, `l4t-cuda` (libcuda + ptxjit + nvvm; **must carry
   `libnvcucompat.so`**, see 3.2), `l4t-3d-core`, `l4t-firmware`, `l4t-init` (units `nv.service`, `nvpower.service`,
   udev `99-tegra-devices.rules`-class files, container CSVs), `l4t-tools` (`nvbootctrl`), `linux-tegra` (kernel `Image`,
   `.dtb`, modules from `nvidia-l4t-kernel`/`-dtbs`/`-initrd`) and our own `cuda-12.2`. Source of truth for versions: the
   NVIDIA apt repo `https://repo.download.nvidia.com/jetson/t194/dists/r35.6` (I listed it 2026-11-11: **35.6.5-20260701022834**
   is current; dozens of `nvidia-l4t-*` packages, kernel `5.10.216-tegra-35.6.x`).
2. Adapt `l4t_manifest.py` "prohibited path" rules for R35: drop `/opt/ota_package/**` (the 243 MB `nvidia-l4t-bootloader`
   deb is all capsule/BUP payloads: `t19x/TEGRA_BL.Cap`, `bl_only_payload`), `nv-update-extlinux`, `nv_bootloader_payload_updater`,
   `nv_update_engine`, anything that writes QSPI/eMMC boot partitions. Merge `/lib`,`/sbin` into `/usr`.
3. **Bootloader-state service.** `nv-l4t-bootloader-config.service` is in `nvidia-l4t-init`
   (`/opt/nvidia/l4t-bootloader-config/nv-l4t-bootloader-config.{sh,service}`; read from the 35.6.5 deb 2026-11-11). Its
   `-v` run: writes `/etc/nv_boot_control.conf` (board name table maps `p2972`, `p2822-0000+p2888-0001/0004` to
   `jetson-agx-xavier-devkit`; eMMC-only board list includes it), writes ESP/compat-spec EFI variables through
   `/sys/firmware/efi/efivars` (with `chattr -i`), runs `auto_update_qspi` (reads as a no-op for AGX Xavier; only NX/Orin
   Nano 0005 branches act - [INFERENCE] from lines 496-530, not executed), and ends with `nvbootctrl verify`. OE4T replaces the
   whole thing with just `nvbootctrl verify` (`nv_update_verifier.service`, `After=nvstartup.service`); OE4T master also has a
   `tegra-nv-boot-control-config` recipe (not checked on the R35 branch). Our port must ship `/etc/nv_boot_control.conf` + a unit running `nvbootctrl verify`
   every good boot (ADR 0003), without the QSPI/capsule payloads.
4. Boot: **no new boot chain.** Add an extlinux entry on the existing L4TLauncher menu (Thor port slice 4 does this: kernel
   and initramfs loaded from the JetPack partition, Arch root on its own partition, `docs/evidence/slice4`); the
   `/boot/extlinux/extlinux.conf` for NVMe root is already what the board uses. `mkinitcpio` needs `nvme`, `pcie-tegra194`,
   `phy-tegra194-p2u` (module list from the Armbian Xavier board, 3.3), and a `tegra-xusb` firmware hook (salivo).
5. Omarchy layer: upstream `quattro` aarch64 + hash-gated Xavier overrides (nvidia installer, snapper, pacman conf).
   Display/Wayland on R35 is the open blocker (other agent).

**Effort (Track A, person-days; basis: Thor port did gate0 -> NVMe dual boot in 4 calendar days with heavy tool assistance,
but on a platform whose repack work had no R35 differences)**

| Milestone | Days |
|---|---|
| M1 chroot proof: Arch rootfs dir + L4T pacman packages + `deviceQuery`/llama.cpp via `systemd-nspawn` | 1-3 |
| M2 R35 repack tooling + manifests (adapt `l4t_repack.py`, `l4t_manifest.py`) and PKGBUILD set | 3-5 |
| M3 private signed repo, `cuda-12.2` + `cuda-compat` packaging, `IgnorePkg` policy | 2-3 |
| M4 bootable Arch root on its own NVMe partition via extlinux, initramfs, `nvbootctrl verify` unit, serial-console-only | 3-6 |
| M5 Omarchy layer (headless/CLI first) | 3-6 |
| M6 desktop/GPU display on R35 | unknown, 3-15+ (blocked on display research) |
| **Total headless + Omarchy CLI/theme layer** | **12-23** |
| **With working Hyprland** | **15-40** |

**Risks:** ALARM single maintainer (mitigate with local mirror/snapshots of `core`/`extra`); R35 userspace is glibc 2.31-era
binaries on a glibc 2.4x system (the Thor/Orin R39 stack targets 22.04/24.04; [INFERENCE] R35 libs are fine on newer glibc
because Nixos/Yocto run them on newer glibc, not verified on Arch); `nvidia-l4t-*` postinst scripts assume Ubuntu - repack
instead of installing; kernel module ABI is tied to 5.10.216-tegra (never upgrade kernel/userland separately; Thor port
proves with `dpkg-query -S`/`modinfo -F vermagic`); our ADR 0003 hazard (never write UEFI vars from the foreign root).

**Top 3 reusable assets**
1. `raytone-lab/Omarchy-Thor-T5000`: `scripts/l4t_repack.py` + `scripts/l4t_manifest.py` (deb -> Arch layout, prohibited-path
   list) and `packages/raytone-thor-linux/PKGBUILD` (kernel deb -> `/usr/lib/modules/$_kver/vmlinuz`, `pkgbase`, depmod override).
2. `raytone-lab/Omarchy-Thor-T5000`: `scripts/install-thor-root.sh`, `scripts/lib/thor-chroot.sh`, `scripts/install-thor-boot.sh`
   (guarded dry-run-by-default installers; staged -> publish boot entries; read-only efivarfs; deadman timer), and
   `packages/raytone-thor-omarchy/overrides/` + `WATCHED.sha256` (upstream-tracking technique).
3. `salivo/jetson-nano-archlinux-packages/nvidia-l4t-kernel/{PKGBUILD,extlinux.conf,linux-aarch64-nvidia-l4t.preset,tegra-xusb.mkinitcpio.hook}`
   and `archlinuxarm/PKGBUILDs/core/linux-aarch64/{PKGBUILD,config,linux.preset}` as the kernel-package template.

### 3.2 NixOS / `anduril/jetpack-nixos` - rank 2 (hedge + the best Xavier-specific reference)

- [anduril/jetpack-nixos](https://github.com/anduril/jetpack-nixos): MIT, 489 stars, 153 forks, pushed **2026-11-10**; commits
  "Merge #591 ssloboda/fix-xavier-regression" (2026-11-07) and "Fix xavier regression" (2026-10-22); CI for 25.11 and unstable;
  README table: **Xavier AGX supported on JetPack 5 only** (Nano/TX2/TX1 not supported). Healthy corporate-backed maintenance.
- How it assembles L4T (read from the repo):
  - **Kernel** `pkgs/kernels/r35/default.nix`: version `5.10.216`, `defconfig = "tegra_defconfig"`; fetches NVIDIA's separate git
    repos (`kernel/kernel-5.10`, `kernel/nvidia`, `kernel/nvgpu` -> `nvidia/nvgpu`, `hardware/nvidia/{soc/t19x,platform/t19x/*}`)
    and **merges them into one tree**, then applies `oe4t-patches.mbox` (the OE4T monolithic-tree patches) plus a handful of local
    patches (`0001-Update-conftest...`, `0003-Lower-priority-of-tegra-se-crypto`, QSPI timeouts, nvethernet PHC fixes, ...). Forces `USB_XHCI_TEGRA=y`. Removes
    broken IMX camera overlay DTS.
  - **Userspace** `pkgs/buildFromDebs.nix` unpacks the NVIDIA `.deb` with `dpkg`, `autoPatchelfHook` + `autoAddDriverRunpath`;
    `pkgs/l4t/l4t-{core,cuda,3d-core,firmware,init,tools,nvpmodel,nvfancontrol,...}.nix` are one thin recipe per deb.
    `l4t-cuda.nix` pulls `libnvidia-ptxjitcompiler.so.<ver>` out of the `3d-core` deb into the cuda package (same thing OE4T
    does) and runs `patchelf --add-needed libnvcucompat.so` on `libcuda.so` (libcuda depends on `libnvcucompat.so` at runtime).
  - **Board** `modules/devices.nix`: partition-template overrides (`t186ref` for JP5), keeps the **ESP on eMMC for Xavier AGX**
    (needed for UEFI variable updates), nvfancontrol config `nvfancontrol_p2888.conf`; `modules/uefi-boot-order.dts`,
    `modules/capsule-updates.nix`.
  - **README warnings that match our lessons:** Xavier AGX stores UEFI variables on an eMMC `uefi_variables` partition, so
    **runtime EFI variables cannot be modified from Linux** and bootloaders cannot create boot entries; reorder boot manually in
    firmware. fbcon mapping for the devkit: `fbcon=map:0/1/2` = front USB-C / rear USB-C / HDMI.
- CUDA: `cuda-packages-11-4-extension.nix`, `pkgs/cuda-extensions/*` (CUDA 11.4 aarch64 from Jetson debs; VPI). No 12.2 compat
  recipe upstream, but the Track B fork shows `cuda_compat` wiring (see 3.3).
- Related Xavier forks: [a-yyg/nixos-jetson](https://github.com/a-yyg/nixos-jetson) (devkit config, 2024-06-27, stale);
  [AkosSeres/jetson-nixos](https://github.com/AkosSeres/jetson-nixos) (Track B, 2026-10-24).
- **Reuse as-is:** the whole JP5 module for a booting, containerised CUDA-11.4 Xavier on NixOS; flashing scripts
  (`device-pkgs/flash-script.nix`) are x86-only and **must not be used** (AGENTS.md: never reflash).
- **Port:** to get CUDA 12.2 add a `cuda-compat-12-2` derivation (`cuda_compat` redist tarball + `libnvcucompat` wiring);
  Omarchy is not Nix-native, so only the desktop *choice* (Hyprland, themes) would be reproduced by hand.
- **Effort:** headless NixOS on the NVMe via `nixos-install` with `hardware.nvidia-jetpack.som = "xavier-agx"`: 3-7 pd
  (Nix learning curve is the variance); Omarchy-like desktop in Nix: 8-20 pd extra.
- **Risks:** 59 open issues; sole-vendor (Anduril) dependency; Xavier is "JP5 EOL" (EOL notice linked in `alternative-os.md`);
  Nix store size vs 500 GB NVMe is fine.
- **Top 3 assets:** `pkgs/kernels/r35/default.nix` (+ `oe4t-patches.mbox`): how to turn NVIDIA's split repos into one buildable
  tree; `pkgs/buildFromDebs.nix` + `pkgs/l4t/l4t-cuda.nix`: libcuda/ptxjit/nvcucompat packaging; `modules/devices.nix` +
  `modules/uefi-boot-order.dts`: Xavier-specific eMMC/ESP/UEFI-variable handling.

### 3.3 Armbian - rank 3 (framework useful for Track B; not a Xavier distro)

- [armbian/build](https://github.com/armbian/build): 5,526 stars, pushed **2026-11-10**, very active, commercially backed
  (Armbian Imager, releases 26.8.x). Debian/Ubuntu only (images listed: Debian 13 trixie, Ubuntu 26.04 resolute).
- **Format of what we would write** ([adding a board](https://docs.armbian.com/build-framework/adding-a-board/)):
  `config/boards/<board>.<status>` (`.conf` standard / `.csc` community / `.wip` / `.eos`) with `BOARD_NAME`, `BOARDFAMILY`,
  `BOARD_MAINTAINER`, `KERNEL_TARGET`, `BOOT_FDT_FILE`, `SERIALCON`, `GRUB_CMDLINE_LINUX_DEFAULT`, hook functions;
  `config/sources/families/<family>.conf` for kernel source/branch (`KERNELSOURCE`, `KERNELBRANCH`, `KERNELPATCHDIR`,
  `LINUXCONFIG`); kernel patches in `patch/kernel/archive/<family>-<ver>/`; config fragments in `config/kernel/`;
  site-local overrides in `userpatches/`; `extensions/*.sh` with hook names like `extension_finish_config__*`,
  `post_install_kernel_debs__*`, `post_family_tweaks__*`, `custom_kernel_config__*` (all visible in
  `extensions/nvidia.sh`, `config/sources/families/uefi-arm64-dt.conf`). Build with
  `./compile.sh build BOARD=... BRANCH=current RELEASE=... ENABLE_EXTENSIONS=...`, produces `.img.xz`; rootfs from
  debootstrap/mmdebstrap with a cache.
- **Jetson history:** Nano `legacy` (NVIDIA 4.9 kernel) was **given up**:
  [`f860106a` 2023-04-30 "give up on this legacy and remove it"](https://github.com/armbian/build/commit/f860106a), issue
  [#5117 "Can't build kernel-jetson-nano-legacy"](https://github.com/armbian/build/issues/5117). Board demoted 2026-02-04
  (#9353), then re-landed 2026-10-21 on mainline: family `uefi-arm64-dt` (UEFI + device-tree, GRUB, stubble UKI with a
  `machdb` that currently lists **only** `nvidia,p3450-0000` = Nano), mainline 6.18/7.3, Mesa-from-backports pin and mutter-on-
  nouveau udev rule for Tegra210. No tegra194/Xavier entry in upstream; no upstream issue/PR mentions Xavier (GitHub issue
  search, 2026-11-11). **L4T 5.10 kernel is not used anywhere in upstream Armbian today.**
- **Xavier exists only downstream:** [CybrixSystems/armbian-build](https://github.com/CybrixSystems/armbian-build), commit
  `b673d05018528b6735408bd777f4e3bf33d5becf` (2026-08-11, "extensions: add jetson-l4t first-boot installer", fork of
  armbian/build, 0 stars, default branch stale at 2023, work on a branch):
  - `config/boards/jetson-agx-xavier.wip`: UEFI (already flashed) -> GRUB EFI -> mainline kernel; `efi=noruntime
    console=ttyTCU0,115200n8 console=tty1`; `BOOT_FDT_FILE="nvidia/tegra194-p2972-0000.dtb"`; `MODULES_INITRD="nvme nvme_core
    pcie-tegra194 phy-tegra194-p2u"`; a ~100-line `custom_kernel_config__` ported from OE4T's `tegra*.cfg` fragments (CMA 256
    MB for nvgpu comptags, `DEVFREQ_GOV_USERSPACE` built-in, `DRM_TEGRA=m`, `xhci-tegra` as module, stmmac EQOS + Marvell PHY
    built-in, `MEMORY`/`TEGRA_MC` for EMC scaling, `FRAME_WARN=2048` because NVIDIA's OOT builds `-Werror`).
  - `extensions/jetson-l4t/` installs the NVIDIA stack **at first boot** (licence + `/proc/device-tree/compatible` check in the
    debs): `jetson-l4t.sh`, `files/jetson-l4t-firstboot.service`, `files/l4t/install-l4t.sh`, `files/dkms/install-dkms.sh` +
    `files/dkms/0006..0020-*.patch` (restore T194 in OE4T `nvidia-oot` r36.5), `files/graphics/*` (GBM/EGL),
    `files/perf-tuning/{eth-tune,fan-curve,pin-emc-max}.*`. **Commit message admits the first-boot path has not had a clean
    full-image validation run.** GV11B firmware comes from L4T 35.6.2 (not present in 36.x).
  - `patch/kernel/archive/uefi-arm64-6.18/0004..0012-*.patch`: nvmap carveouts and an NVRM node in `tegra194.dtsi`, thermal-zone
    renames, EMC/ICC floor patches, stmmac RX-stall fix, EQOS multi-queue (vendored byte-for-byte into
    `AkosSeres/jetson-nixos/patches/armbian/`).
- **Reuse as-is:** nothing for Track A. For Track B: the kernel config list, DT patches and OOT patches (GPL/MIT, licences
  preserved) are directly liftable; Armbian's chroot/rootfs machinery is replaceable by plain `mmdebstrap`/`pacstrap`.
- **Port:** the whole Track B validation (boot via L4TLauncher instead of GRUB, `efi=noruntime` vs our UEFI var retry counter,
  NVMe root, nvmap carveout DT), plus a path from Armbian's Debian/Ubuntu to Arch if we want Omarchy.
- **Effort:** use Armbian as image builder for a Debian/Ubuntu Xavier mainline image: 10-20 pd to a first-boot-validated
  CUDA image (3 of 4 risk items are unsolved upstream); do **not** upstream-track.
- **Risks:** forks are AI-assisted and tiny; boot flow differs from the board's (needs ADR: AGENTS.md section 6); mainline has
  no GPU display acceleration; Mesa/nouveau work in `uefi-arm64-dt.conf` is for Tegra210 only.
- **Top 3 assets:** Cybrix `config/boards/jetson-agx-xavier.wip`; `extensions/jetson-l4t/files/dkms/*.patch` +
  `install-dkms.sh`; `patch/kernel/archive/uefi-arm64-6.18/0004-0012`. Upstream references:
  `config/sources/families/uefi-arm64-dt.conf`, `extensions/nvidia.sh` (hook pattern).

### 3.4 Yocto / OE4T `meta-tegra` - rank 4 (authoritative recipes; not an Omarchy-shaped OS)

- [OE4T/meta-tegra](https://github.com/OE4T/meta-tegra): 585 stars, pushed **2026-11-11T00:37Z** (master = R39.2.1/JetPack
  7.2.1; **no Xavier on master**). Xavier lives on **`scarthgap-l4t-r35.x`** (last commit 2026-02-05, "update from 35.6.2 to
  35.6.4") and **`kirkstone`** (2026-02-21, same bump). README on the branch: R35.6.4 / JetPack 5.1.6; boards: Jetson AGX Xavier
  devkit, Xavier NX, AGX Orin, Orin NX/Nano; community: AGX Xavier Industrial. Machine confs
  `conf/machine/jetson-agx-xavier-devkit.conf`, `jetson-agx-xavier-industrial.conf`. Maintained by the community behind madison.systems (build server in README badge);
  [docs](https://oe4t.github.io), [tegra-demo-distro](https://github.com/OE4T/tegra-demo-distro) (pushed 2026-11-08; has a
  `scarthgap-l4t-r35.x` branch). Supporting repos: [OE4T/linux-tegra-5.10](https://github.com/OE4T/linux-tegra-5.10)
  (branch `oe4t-patches-l4t-r35.6.4`, pushed 2026-02-05) and [OE4T/linux-nvgpu](https://github.com/OE4T/linux-nvgpu).
  **Gap:** board is on R35.6.5 and NVIDIA's apt has 35.6.5 (2026-07-01); OE4T's R35 branches stop at 35.6.4 (2026-02) -> either
  accept 35.6.4 sources or bump yourself. Final JP5 is 35.7 (2026-10-30; per `alternative-os.md`).
- Contains: R35 CUDA 11.4 recipes (`recipes-devtools/cuda/cuda-*_11.4.*.bb`) **and CUDA 11.8 + `cuda-compat-11-8_11.8.31339915-1.bb`
  + `cuda-compatibility-workarounds_1.0.bb`** (the compat-package pattern for JP5, cf. our `cuda-compat-12-2`);
  `classes-recipe/cuda-gcc.bbclass` (gcc 10 host compiler for nvcc 11.4);
  `recipes-bsp/tegra-binaries/tegra-libraries-cuda_35.6.4.bb` (`libcuda.so.1.1`, `libnvidia-ptxjitcompiler`, `libnvidia-nvvm` from
  `nvidia-l4t-cuda` + `-3d-core`; `libnvcucompat.so.<ver>` installed beside for Docker passthrough; `RRECOMMENDS
  kernel-module-nvgpu`); `tegra-redundant-boot-base_35.6.4.bb` (installs `nvbootctrl`, `nv_bootloader_payload_updater`,
  `nv_update_engine`, `/opt/ota_package`); `tegra-redundant-boot_35.6.4.bb` + `nv_update_verifier.service`
  (`ExecStart=/usr/sbin/nvbootctrl verify`); `recipes-kernel/linux/linux-tegra_5.10.bb` (5.10.216, `tegra_defconfig`,
  `disable-module-signing.cfg`, `disable-fw-user-helper.cfg`, `spiflash.cfg`).
- **Reuse as-is:** the kernel sources branch (`OE4T/linux-tegra-5.10:oe4t-patches-l4t-r35.6.4`) is a monolithic 5.10.216 tree we
  could build ourselves (`make tegra_defconfig`, native on the Xavier or cross) if we ever need to rebuild/patch the kernel
  (NVIDIA GPL sources otherwise ship as separate repos in `public_sources.tbz2`).
- **Port:** use as a reference table; do not adopt BitBake for an Arch-like rolling OS.
- **Effort:** reference-only 0.5-1 pd; own Yocto image (`tegra-demo-distro` with `MACHINE=jetson-agx-xavier-devkit`): 10-20 pd,
  mostly build-host setup and 100+ GB builds on x86 (macOS host here -> need a Linux builder).
- **Risks:** R35.6.4 vs 35.6.5 skew; Yocto gives an appliance, not a dev workstation; BitBake learning curve; ADR 0002's
  "OE4T is Orin only" note is wrong for R35 (`alternative-os.md` already corrects it).
- **Top 3 assets:** `recipes-bsp/tegra-binaries/tegra-libraries-cuda_35.6.4.bb` (+ `tegra-debian-libraries-common.inc`);
  `recipes-bsp/tegra-binaries/tegra-redundant-boot*` (`nv_update_verifier.service`); `recipes-devtools/cuda/cuda-compat-11-8_*.bb`
  and `cuda-compatibility-workarounds_1.0.bb`.

### 3.5 Ubuntu 22.04/24.04 userland (corupta, Canonical) - rank 5 for CUDA userspace, not a base OS

- [corupta/jetson-containers-jp5](https://github.com/corupta/jetson-containers-jp5): fork of
  [dusty-nv/jetson-containers](https://github.com/dusty-nv/jetson-containers) (4,900 stars, pushed 2026-11-02), **last push
  2025-06-23** (stale 4.5 months), 0 stars, single author. README: base JetPack 5 / CUDA 12.2 / cuDNN 9.10 / Python 3.12 on
  Ubuntu 20.04; PyTorch 2.7, Triton 3.2 built; Ubuntu 22.04 variant `l4t-jetpack/r35.6.1-22.04/Dockerfile` =
  `do-release-upgrade -f DistUpgradeViewNonInteractive` inside `corupta/l4t-jetpack:r35.6.1` then re-add
  `deb https://repo.download.nvidia.com/jetson/common r35.6 main`; **CUDA 12.2 samples pass on 22.04, 12.5 "winner", 12.9 builds
  but segfaults**; TensorRT-LLM / NCCL need glibc 2.35 (reason for 22.04).
- **Canonical Ubuntu for Jetson 22.04/24.04:** Orin only ([release notes](https://canonical-ubuntu-for-jetson.readthedocs-hosted.com/latest/reference/release-notes/server-jammy/)); no Xavier.
- **Reuse:** the container build recipes (`packages/cuda/cuda/{Dockerfile,install.sh,config.py}`) to produce CUDA 12.x userspace
  trees on top of the R35 driver, and the in-place `do-release-upgrade` trick if we want an Ubuntu 22.04 **rootfs** (not
  container) as a lower-risk rootfs swap than Arch.
- **Effort:** 22.04 rootfs by `do-release-upgrade` of the existing system into a second partition/dir: 3-6 pd (no new packaging;
  kernel/modules unchanged since `nvidia-l4t-*` debs install). Omarchy would still require an Arch userland (Docker-only /
  `systemd-nspawn`).
- **Top 3 assets:** `l4t-jetpack/r35.6.1-22.04/Dockerfile`; `packages/cuda/cuda/{install.sh,config.py}`; the repo's CUDA
  samples test scripts (`packages/cuda/cuda/test-samples.sh`).

### 3.6 Debian 12/13 (debootstrap/mmdebstrap) - rank 6

- Debian 13 trixie is a current Armbian Jetson rootfs ([armbian.com/boards/jetson-nano](https://armbian.com/boards/jetson-nano)).
  `mmdebstrap` + `qemu-user-static`/native build is the standard route ([jetson-debianizer](https://github.com/Yarpii/jetson-debianizer),
  MIT, pushed 2026-08-27, 0 stars, 30 commits: Typer CLI that runs `mmdebstrap` then NVIDIA's `apply_binaries.sh`; configs only for
  `jetson-nano.yaml`, `jetson-xavier-nx.yaml`; its docs list "L4T 35.3.1 latest" and Phase 9 "tests (next)" next to "v1.0.0 stable" -
  [INFERENCE] LLM-generated and unvalidated; low trust).
- NVIDIA's debs are Ubuntu-tested only ("only verified with the root filesystem shipped in this release",
  [dev guide](https://docs.nvidia.com/jetson/archives/r35.6.1/DeveloperGuide/SD/SoftwarePackagesAndTheUpdateMechanism.html));
  `nvidia-l4t-core`'s preinst/`Pre-Depends` gate everything, `nvidia-l4t-kernel` Pre-Depends `nvidia-l4t-core (>> 35.6-0), (<< 35.7-0)`.
  Debian can use `dpkg -x` repack (same as Thor port) rather than `apt install`.
- **Effort:** minimal Debian 13 rootfs + repacked L4T: 4-8 pd; same hard parts as Arch, minus Omarchy compatibility.
- **Top assets:** `mmdebstrap` itself; NVIDIA `Linux_for_Tegra/tools/Debian/nvdebrepack.sh`; Armbian's rootfs/chroot hooks.

### 3.7 Fedora aarch64 - rank 8

- [Fedora Tegra wiki](https://fedoraproject.org/wiki/Architectures/ARM/Tegra); Peter Robinson (Red Hat) worked with NVIDIA on
  UEFI/ACPI for Xavier: AGX Xavier boots stock Fedora aarch64 images in DT or ACPI mode on NVIDIA's UEFI-min firmware, **no GPU
  acceleration** ([blog, 2021-12](https://nullr0ute.com/2021/12/fedora-on-nvidia-jetson-xavier)); needed L4T R32.7.6 for flashing,
  firmware different from our JP5 UEFI. Fedora kernels are 7.2.x today (rpmfind, 2026-11). Fedora's kernel has no `nvgpu`.
- Assets: nothing for CUDA; `dracut-config-generic` trick for easy DT/ACPI switching. Effort: only useful as a mainline sanity
  check; CUDA through Track B-style OOT build: 12-25 pd. Not recommended.

### 3.8 openSUSE / SLE - rank 7 (instructive packaging model, Orin only)

- SUSE's Stefan Dirsch publishes [SLE-15-SP6 on Jetson AGX Orin / Orin NX/Nano](https://sndirsch.github.io/nvidia/2024/05/07/nvidia-jetson.html)
  (updated 2026-10-29): stock SLE kernel + **KMP (kernel module package) of NVIDIA OOT modules** at
  `https://drivers.suse.com/nvidia/Jetson/NVIDIA_JetPack_6.2.2/sle-15-sp6-aarch64/1.0/` and a userspace repo
  `https://repo.download.nvidia.com/jetson/sle15-sp6/jp6.2.2/` (`nvidia-jetpack-all`), i.e. **NVIDIA publishes an RPM repo for
  SUSE** (JP6 only). Describes the `nv_repackager.sh --convert-all` deb->tarball path and the exact `nvidia-l4t-init` file list a
  non-Ubuntu root needs (`etc/systemd/{nv,nvpower}.sh`, `99-tegra-devices.rules`, container CSVs).
- No Xavier (JP6 dropped Xavier). Effort: n/a for Xavier; reuse the repackaging checklist. Top asset: the `nvidia-l4t-init` file list
  and `nv_repackager.sh` usage from that post.

### 3.9 Gentoo / Alpine / Void / postmarketOS / Buildroot - ranks 9-11 (no Xavier story)

- **Gentoo:** [wiki "NVIDIA Jetson TX2"](https://wiki.gentoo.org/wiki/NVIDIA_Jetson_TX2) (stage3 aarch64 + L4T flashing; page
  date not checked); [em-winterschon/SysOps__Buildroot_Jetson_Gentoo](https://github.com/em-winterschon/SysOps__Buildroot_Jetson_Gentoo)
  (pushed 2026-01-24, README is one line, Orin/Thor). GitHub search for Gentoo/overlay + Jetson/L4T/Xavier found no ebuild
  overlay. Reuse: crossdev + overlay structure only. Effort 15-30 pd, no benefit.
- **Alpine:** [diodeinc/helm-jetson-alpine-public](https://github.com/diodeinc/helm-jetson-alpine-public) (pushed 2026-09-17,
  1 star): Alpine 3.24 + Jetson Linux R39.2 kernel/modules/firmware for Orin NX/Nano on the Diode Helm carrier; "CUDA and
  NVIDIA's glibc graphics/compute stack are intentionally not part of the base OS" ([INFERENCE] musl cannot host closed glibc
  `libcuda`); builds from macOS with `apko`, RCM bootkit (`t234-bootkit`), guarded NVMe/QSPI installers. Explicitly *not* Xavier
  NX/Nano. Reuse: its macOS-native tooling idea (our dev host is macOS), `apko` rootfs generation. Not a base.
- **Void / postmarketOS:** no Jetson/Tegra port found (searched 2026-11-11: GitHub and web). [INFERENCE] they would behave as
  mainline-only distros (Track B) and add nothing over Arch/Debian.
- **Ubuntu "Canonical for Jetson":** Orin only (see 3.5).

## 4. Ranked table (base-OS candidates for an Omarchy-style Xavier OS that keeps CUDA 12.x)

Effort is person-days to a *booting, headless, CUDA-capable* system from our current state; add Omarchy/desktop as noted.

| # | Candidate | Track | Last activity | Maintainer health | Xavier / Tegra story | Concrete liftable assets | Effort (pd) | Fit for Omarchy-style + CUDA 12.x |
|---|---|---|---|---|---|---|---|---|
| 1 | **Arch Linux ARM + repacked L4T 35.6.5 (+ Omarchy upstream aarch64)** | A | ALARM PKGBUILDs 2026-11-10; Omarchy 2026-11-10; Thor/Orin ports 2026-09/10 | ALARM single maintainer but daily commits; Omarchy 46.7k stars | Thor & Orin Arch+L4T ports verified; Xavier: no port, Nano old, Arch-host flash guide only | `l4t_repack.py`/`l4t_manifest.py`, PKGBUILDs, installer/boot scripts, overrides pattern | 12-23 (headless+CLI); 15-40 w/ Hyprland | **High** (Arch is Omarchy's base; keeps boot chain; CUDA 12.2 via compat or own pkg; 13.x impossible: Volta dropped) |
| 2 | NixOS `anduril/jetpack-nixos` | A | 2026-11-10 | Company-backed, CI, 59 open issues | **Xavier AGX supported on JP5**, Xavier regression fixed 2026-11-07 | kernel r35 derivation, `buildFromDebs`, `l4t-cuda.nix`, `devices.nix` | 3-7 (+8-20 for Hyprland desktop) | Medium (not Omarchy; reproducible; CUDA 11.4 native, 12.2 needs compat recipe) |
| 3 | Armbian (build framework) + Cybrix Xavier fork | B (mainline+OOT) | upstream 2026-11-10; Xavier fork 2026-08-11 | Upstream large; Xavier fork one author, AI-assisted | Upstream Nano via mainline (2026-10-21); Xavier `.wip` board only downstream, "first-boot path not validated" | board config (kernel cfg list), `extensions/jetson-l4t`, DT/OOT patch series | 10-20 | Low-medium (Debian/Ubuntu, GPU only via OOT; CUDA 12.9 claimed; boot-chain ADR) |
| 4 | Yocto OE4T `meta-tegra` R35 | A | master 2026-11-11; R35 branches 2026-02-05/21 | Active, but R35 frozen at 35.6.4 | **Official** AGX Xavier devkit/industrial on `scarthgap-l4t-r35.x`/`kirkstone` | kernel tree+recipe, cuda/compat recipes, boot-control recipes | 10-20 own image; 0.5-1 as reference | Low as OS; **highest as reference** |
| 5 | Ubuntu 22.04 userland (corupta; `do-release-upgrade`) | A | corupta 2025-06-23; dusty-nv 2026-11-02 | single author, stale | Runs on JP5 kernel as container; CUDA 12.2 verified; no host OS | Dockerfiles, CUDA install scripts, release-upgrade recipe | 3-6 (rootfs), 1-2 (containers) | Medium (rootfs swap not Omarchy; fastest route to newer glibc/CUDA) |
| 6 | Debian 12/13 (mmdebstrap) | A or B | n/a (jetson-debianizer 2026-08-27) | Debian solid; Jetson tooling is single-author and unvalidated | No Xavier port found | `mmdebstrap`, NVIDIA `nvdebrepack.sh`, Armbian hooks | 4-8 | Low-medium |
| 7 | openSUSE / SLE | B-ish | blog 2026-10-29 | SUSE engineer + NVIDIA RPM repo | Orin (JP6) only | `nv_repackager.sh` flow, `nvidia-l4t-init` file list, KMP model | n/a for Xavier | Low |
| 8 | Fedora aarch64 | B | kernel 7.2.x (2026-11) | Red Hat-backed | Xavier boots (2021), no GPU | none for CUDA | 12-25 | Low |
| 9 | Gentoo | A/B | em-winterschon 2026-01-24 | none | TX2 wiki; Orin/Thor stub | crossdev layout only | 15-30 | Low |
| 10 | Alpine | - | diodeinc 2026-09-17 | single vendor | Orin NX/Nano only, no CUDA by design | `apko` macOS build, RCM bootkit | n/a | Low (musl) |
| 11 | Void / postmarketOS | - | - | - | none found | none | n/a | none |

## 5. Recommended base and why

**Arch Linux ARM userland on the unchanged L4T 5.10.216 kernel and boot chain, with NVIDIA's L4T 35.6.5 debs repackaged as
pacman packages (Track A), layered with upstream Omarchy 4 aarch64; keep NixOS jetpack-nixos as the fallback; track the mainline
Track B as a time-boxed research spike.**

Why:
1. It is the only path where **Omarchy is the OS**: Omarchy's installer is Arch/ALARM-native and upstream builds for aarch64
   (alexisraitano-myffu README; Thor/Orin ports consume upstream `omarchy` + `omarchy-settings` untouched).
2. **A proven method on two Jetson generations** (Thor R39, Orin R39) with shipped repack scripts, per-deb PKGBUILDs, and an
   extlinux-entry installer; we adapt it to R35.6.5 debs that are simpler (no OpenRM, no display-kernel debs).
3. **No boot-chain change** - satisfies `AGENTS.md` section 6, reuses the L4TLauncher/extlinux we have, only needs the
   `nvbootctrl verify` unit (ADR 0003).
4. Gains newer glibc/gcc/Python/Docker/Hyprland immediately (ALARM `extra` has Hyprland 0.57.2, Docker 29.9.3,
   nvidia-container-toolkit 1.20.1) and **ALARM's own `cuda` is 13.4.3 which cannot target sm_72**, so we ship our own
   `cuda-12.2` - a contained, understood packaging task.
5. Failure is cheap: the rootfs lives on its own partition/directory; the stock JetPack root stays one extlinux entry away.

Why not the others: Armbian/Fedora/Debian only help Track B (no benefit without the OOT work, boot-chain change, AI-written
unvalidated forks); Yocto yields an appliance image and R35 stops at 35.6.4; NixOS is solid for Xavier but not Omarchy-shaped.

What Track A does **not** give: a CUDA ceiling above 12.2-12.4 (driver-bound), and a working Hyprland on R35 is unproven
(Thor/Orin ports rely on R39's GBM/EGL; Xavier R35 display also fails on this board: `tegradc ... failed head enable`).

## 6. Risks and blockers (consolidated)

1. **Display on R35/Xavier is unproven** - gate for any desktop (`PortDisplayDesktop`).
2. R35 userspace on a much newer glibc: [INFERENCE] fine (libs are mostly C, NixOS/Yocto use newer toolchains) but untested on
   Arch; `libcuda` needs `libnvcucompat.so` and `libnvidia-ptxjitcompiler` from the `3d-core` deb at runtime.
3. UEFI-variable hazard from foreign roots (ADR 0003, jetpack-nixos README: Xavier AGX keeps UEFI vars on eMMC and Linux cannot
   change them at runtime). The stock `nv-l4t-bootloader-config.sh` writes EFI variables via efivars; our unit must run only
   `nvbootctrl verify` (+ a static `/etc/nv_boot_control.conf`), and efivarfs should be read-only elsewhere (Thor port technique).
4. **Kernel/userland coupling:** pin `linux-tegra` with `IgnorePkg`, never let `linux-aarch64` land (Orin port technique).
5. ALARM bus-factor-1 and no Jetson interest upstream -> mirror what we depend on; do not expect ALARM to build any `l4t` package.
6. R35 EOL (JP 5.1.8 final 2026-10-30; RidgeRun commercial extension only) -> no security fixes beyond that; OE4T R35 branches
   stop at 35.6.4.
7. Redistribution: NVIDIA SLA forbids shipping L4T binaries in images (Cybrix/Armbian reasoning; Thor port downloads debs at
   build time and checks sha256 from `manifests/`). Our private repo must hold only our scripts/metadata, or be private.
8. Track B claims are unreproduced AI-assisted work; do not rely on CUDA 12.9 until reproduced on our board. If reproduced it
   would reopen the "CUDA ceiling" ADR **and** require the cuBLAS 12.2.5.6 workaround for llama.cpp.

## 7. Recommended next experiment (cheapest decisive; needs Main's approval since it writes files on the board's NVMe)

"Arch chroot proof" - no reboot, no boot chain, no rootfs/kernel changes, deletable by `rm -rf`:

1. On the Mac/any x86 builder: download from `https://repo.download.nvidia.com/jetson/t194/dists/r35.6` the 35.6.5 debs
   `nvidia-l4t-{core,cuda,3d-core,firmware,init,tools}` (pool paths `pool/main/n/<pkg>/<pkg>_35.6.5-20260701022834_arm64.deb`) and
   the common repo equivalents; verify SHA256 from `Packages.gz`. Adapt the Thor repo's `scripts/l4t_repack.py` +
   `l4t_manifest.py` for R35 (drop `/opt/ota_package`, `nv-update-extlinux`, `nv_bootloader_payload_updater`, `nv_update_engine`,
   `/opt/nvidia/l4t-bootloader-config/*`), build `l4t-core`, `l4t-cuda` (+ `libnvcucompat.so`), `l4t-3d-core` as `.pkg.tar.zst`.
2. On the Xavier: `mkdir /mnt/nvme/arch-root && bsdtar -xpf ArchLinuxARM-aarch64-latest.tar.gz -C /mnt/nvme/arch-root`
   (from `http://os.archlinuxarm.org/os/`), `pacman -U` the packages inside it (`systemd-nspawn -D ...` / `arch-chroot`), copy
   in the already-installed CUDA 12.2.2 tree (do not touch the host's) or its package.
3. Start it with `systemd-nspawn -D /mnt/nvme/arch-root --bind=/dev/nvhost-ctrl
   --bind=/dev/nvhost-ctrl-gpu --bind=/dev/nvhost-gpu --bind=/dev/nvhost-as-gpu --bind=/dev/nvhost-tsg --bind=/dev/nvmap
   ... ` (do NOT bind the host's `/usr/lib/aarch64-linux-gnu/tegra`; device list from `/etc/nvidia-container-runtime/host-files-for-container.d/l4t.csv` in the `nvidia-l4t-init` deb; the csv name is from the 35.6.5 payload listing),
   run `deviceQuery` (expect `Xavier`, `7.2`, driver 12020 with compat) and `llama-bench` on a small Q4 model.
   **Pass:** both run inside Arch with the L4T userspace from our packages (not host paths), tok/s within ~5% of host numbers.
   **Fail signals:** missing `libnvcucompat.so`/`libnvrm_*.so`, device-node permission errors, `cublasCreate` failures.
4. Read-only check on the board that decides the boot-service design: `systemctl cat nv-l4t-bootloader-config`,
   `cat /etc/nv_boot_control.conf`, `nvbootctrl dump-slots-info` (not executed by me; Main/other agent).
5. Gate: if step 3 passes, proceed to M3-M4 above; if it fails, the stock-userland hedge (NixOS or Ubuntu 22.04 rootfs) is the fallback.

Parallel, time-boxed (2 pd): reproduce Track B claim *off-board*: `nix build github:AkosSeres/jetson-nixos#sources` and
`#checks.x86_64-linux.kernel-contract` on a Linux builder to confirm the patches apply and the config contract holds; no
board contact.

## 8. Sources (all fetched 2026-11-11 unless dated)

- Arch Linux ARM: https://archlinuxarm.org/about/downloads ; https://archlinuxarm.org/platforms/armv8/generic ;
  https://archlinuxarm.org/about/package-signing ; https://archlinuxarm.org/forum/viewtopic.php?f=8&t=15008 ;
  https://github.com/archlinuxarm/PKGBUILDs ; http://mirror.archlinuxarm.org/aarch64/extra/
- Jetson on Arch: https://github.com/raytone-lab/Omarchy-Thor-T5000 ; https://github.com/Babbletrax/omarchy-jetson ;
  https://github.com/jdvmi00/omarchy-spark ; https://github.com/alexisraitano-myffu/omarchy-arm ;
  https://github.com/theSkele/arch-jetson-nano ; https://github.com/salivo/jetson-nano-archlinux-packages ;
  https://github.com/Nags016/jetson-agx-xavier-setup ; https://github.com/omacom/omarchy
- NixOS: https://github.com/anduril/jetpack-nixos ; https://github.com/AkosSeres/jetson-nixos ; https://github.com/a-yyg/nixos-jetson
- Armbian: https://github.com/armbian/build ; https://docs.armbian.com/build-framework/adding-a-board/ ;
  https://armbian.com/boards/jetson-nano ; https://github.com/armbian/build/pull/11034 ; https://github.com/armbian/build/issues/5117 ;
  https://github.com/CybrixSystems/armbian-build/commit/b673d05018528b6735408bd777f4e3bf33d5becf
- Yocto: https://github.com/OE4T/meta-tegra (branches `scarthgap-l4t-r35.x`, `kirkstone`) ; https://github.com/OE4T/linux-tegra-5.10 ;
  https://github.com/OE4T/tegra-demo-distro ; https://oe4t.github.io
- Ubuntu/containers: https://github.com/corupta/jetson-containers-jp5 ; https://github.com/dusty-nv/jetson-containers ;
  https://canonical-ubuntu-for-jetson.readthedocs-hosted.com/latest/reference/release-notes/server-jammy/
- Debian: https://github.com/Yarpii/jetson-debianizer
- Fedora: https://fedoraproject.org/wiki/Architectures/ARM/Tegra ; https://nullr0ute.com/2021/12/fedora-on-nvidia-jetson-xavier
- SUSE: https://sndirsch.github.io/nvidia/2024/05/07/nvidia-jetson.html
- Gentoo/Alpine: https://wiki.gentoo.org/wiki/NVIDIA_Jetson_TX2 ; https://github.com/em-winterschon/SysOps__Buildroot_Jetson_Gentoo ;
  https://github.com/diodeinc/helm-jetson-alpine-public
- NVIDIA: https://repo.download.nvidia.com/jetson/t194/dists/r35.6/main/binary-arm64/Packages.gz (35.6.5-20260701022834) ;
  https://docs.nvidia.com/jetson/archives/r35.6.1/DeveloperGuide/SD/SoftwarePackagesAndTheUpdateMechanism.html ;
  https://docs.nvidia.com/cuda/archive/13.0.0/cuda-toolkit-release-notes/index.html
- Inspected locally (not committed): `nvidia-l4t-init_35.6.5`, `nvidia-l4t-tools_35.6.5`, `nvidia-l4t-core_35.6.5`,
  `nvidia-l4t-bootloader_35.6.5` payload listings and the `nv-l4t-bootloader-config.sh` script from the t194 repo; downloads deleted.
