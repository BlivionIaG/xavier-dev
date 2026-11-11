# 03 — L4T kernel, userland, CUDA 12.x and boot chain for an Arch-ARM / Omarchy-style OS on AGX Xavier

Author: PortL4tKernelUserland · Date: 2026-11-11 · Scope: research only, nothing on the board was touched (no SSH, no git).
Everything below was measured on artefacts downloaded to a scratch dir on the host (35.6.5 debs from NVIDIA's apt pool, `public_sources.tbz2`, the CUDA `ubuntu2004/arm64` index, `.config` from the `nvidia-l4t-kernel-headers` deb). Items not backed by a fetched source are tagged `[INFERENCE]`.

Related repo docs: `docs/research/alternative-os.md`, `docs/research/cuda-ceiling-and-volta-port.md`, `docs/research/cuda-122-install-20261111.md`, `docs/decisions/0003-uefi-rootfs-status-unbootable.md`, `docs/decisions/0004-cuda-12.2-via-compat.md`.

---------------------------------------------------------------------------------------------------

## 0. TL;DR

1. **The cheapest viable path is "Arch ARM userland on NVIDIA's own 5.10.216-tegra kernel".** NVIDIA's stock kernel already has `BLK_DEV_NVME=y`, `EXT4_FS=y`, `PCIE_TEGRA194_HOST=y`, cgroups, namespaces, `USER_NS`, `BTRFS/OVERLAY/ZRAM` modules, `IKCONFIG_PROC`, `SECCOMP_FILTER`, `BPF_SYSCALL` and `DEVMEM=y` (stock `.config`, see §1.1.4). It can boot an Arch rootfs with **no initrd** and no kernel build. Gaps (no `PSI`, no `CGROUP_BPF`, no `NF_TABLES`, no `WIREGUARD`) only matter for systemd-oomd, nftables/firewalld/Docker-nft and WireGuard; they need a kernel rebuild (stage 2), which is a one-command job with NVIDIA's `nvbuild.sh` (§1.1.2).
2. **Userland = NVIDIA's `nvidia-l4t-*` debs extracted with `bsdtar` (no apt/dpkg), repackaged as `PKGBUILD`s.** Every NVIDIA userspace ELF needs only glibc ≤ 2.27 symbols (measured), so it runs on Arch's current glibc. The libs keep the Debian multiarch path `/usr/lib/aarch64-linux-gnu/tegra` + one `ld.so.conf.d` file.
3. **CUDA 12.2.2 comes from NVIDIA's `ubuntu2004/arm64` repo** (Jetson build; has 11.8 and 12.0–12.2 only), extracted the same way; the Jetson-specific `cuda-compat-12-2` (12.2.34086590-1) provides the 12.2 `libcuda`; it needs only `libnvrm_gpu`/`libnvrm_mem` from the stock L4T core package. Host compiler on Arch is a problem: CUDA 12.2 wants gcc ≤ 12 → package `gcc12` (Arch's own `cuda` PKGBUILD depends on `gcc12` too).
4. **Biggest risks are not CUDA but the boot chain (UEFI retry counter / DTB in a partition / BOOTIMG fallback) and Display** (display peer owns the latter). Rank list in §6.
5. **Effort:** 6–10 person-days to a reproducible "Arch rootfs, stock kernel, CUDA 12.2 `deviceQuery` passes, nvpmodel/fan/clock services running"; +4–8 days for an own kernel build with the Arch/Omarchy config delta; +3–6 days for packaging/CI. Details §5.

---------------------------------------------------------------------------------------------------

## 1. Findings

### 1.1 Kernel

#### 1.1.1 Sources and where they live (R35.6.5, tag `jetson_35.6.5`, 2026-07-30; newer `jetson_35.7.0`, 2026-11-04)

| Item | URL / path |
|---|---|
| Public source bundle (198 MB) | `https://developer.download.nvidia.com/embedded/L4T/r35_Release_v6.5/sources/public_sources.tbz2` (linked from https://developer.nvidia.com/embedded/jetson-linux-r3565) |
| Kernel tree inside it | `Linux_for_Tegra/source/public/kernel_src.tbz2` (171 MB) → unpacks to `hardware/`, `kernel/{kernel-5.10,nvgpu,nvidia,nvethernetrm}`, `nvbuild.sh`, `nvcommon_build.sh` |
| Display driver (Orin only) | `.../public/nvidia_kernel_display_driver_source.tbz2` → `nvdisplay/kernel-open/` (`nvidia.ko`, `nvidia-modeset.ko`, `nvidia-drm.ko`) |
| Git (per-repo) | `gitlab.com/nvidia/nv-tegra/` (`linux-5.10`, `tegra/kernel-src/nv-kernel-display-driver`), synced by `./source_sync.sh -k -t jetson_35.6.5` (doc: https://docs.nvidia.com/jetson/archives/r35.6.5/DeveloperGuide/SD/WorkingWithSources.html) |
| Single-repo community fork | https://github.com/OE4T/linux-tegra-5.10 branches `oe4t-patches-l4t-r35.6.4` (last commit 2026-02-05), `...r35.6.1` — no 35.6.5 branch seen |

**Correction to the task framing:** `kernel_oot_modules_src.tbz2` / `nvidia-oot` is an **R36** (JetPack 6) concept. In R35 there is no separate OOT-modules tarball: `nvgpu` (`kernel/nvgpu`) and the Tegra drivers (`kernel/nvidia`: `nvmap`, `nvhost`, `tegra-udrm`, `nvethernet`, …) are **kernel "overlays"** — `kernel/kernel-5.10/kernel-overlays.txt` lists `nvidia nvlink nvgpu`, and the top-level `Makefile` (lines 8–34, 283) adds `../nvidia`, `../nvgpu` to `VPATH` and exports `srctree.<overlay>`. They are built by the normal `modules` target. DTS come from the sibling `hardware/nvidia/{platform,soc}/t19x|tegra` tree (`arch/arm64/boot/dts/Makefile` line 50 prefixes `hardware/nvidia/`). So the three sibling dirs `kernel/`, `hardware/` and `nvbuild.sh` must stay in the layout NVIDIA ships.

The nvdisplay modules (`nvidia-l4t-display-kernel` deb: `extra/opensrc-disp/nvidia{,-modeset,-drm}.ko`) are an Orin (t234) display stack; NVIDIA's own doc says the black-screen fix is not needed on Xavier, and Xavier's display is the in-kernel `CONFIG_TEGRA_DC=y` + `tegra-udrm.ko`. Xavier therefore does **not** need that tarball (display details → peer `PortDisplayDesktop`).

#### 1.1.2 Cross/native build recipe (verified from `nvbuild.sh` / `nvcommon_build.sh` in the 35.6.5 tarball)

`nvbuild.sh` does exactly: `make -C kernel/kernel-5.10 ARCH=arm64 LOCALVERSION=-tegra CROSS_COMPILE=… O=<out> tegra_defconfig` then `Image`, `dtbs`, `modules` (each `-j$(nproc)`). `nvcommon_build.sh` sets `IS_CROSS_COMPILATION=1` only when `uname -m` matches x86 (then needs `CROSS_COMPILE_AARCH64_PATH` pointing to NVIDIA's Bootlin gcc 9.3 toolchain `aarch64-buildroot-linux-gnu-`); on an aarch64 host it uses the native gcc.

NVIDIA's stock kernel was built with **`gcc (Ubuntu 9.3.0-17ubuntu1~20.04) 9.3.0`, binutils 2.34** (`CONFIG_CC_VERSION_TEXT` in the `.config` shipped in the headers deb). Arch's gcc is 14/15 `[INFERENCE]`; a 5.10 tree with gcc ≥ 13 is untested here and NVIDIA's out-of-tree `nvgpu` may carry `-Werror`. **Recommended: build inside an `ubuntu:20.04` arm64 container** (native aarch64 on the Apple-silicon Mac or on the Xavier itself; gives the identical gcc 9.3). Build in a Linux filesystem (volume), not a bind mount of case-insensitive APFS (the kernel tree has case-colliding filenames; extraction onto APFS happened to succeed here but builds should not run there `[INFERENCE]`).

```bash
# --- on an aarch64 Linux (Ubuntu 20.04 container: docker run --platform linux/arm64 -it ubuntu:20.04) ---
apt-get update && apt-get install -y build-essential bc bison flex libssl-dev libelf-dev kmod cpio rsync python3 xz-utils curl lbzip2 device-tree-compiler
mkdir -p /build && cd /build
curl -LO https://developer.download.nvidia.com/embedded/L4T/r35_Release_v6.5/sources/public_sources.tbz2
tar xf public_sources.tbz2
mkdir ks && tar xf Linux_for_Tegra/source/public/kernel_src.tbz2 -C ks && cd ks   # hardware/ kernel/ nvbuild.sh
# (x86 host instead: export CROSS_COMPILE_AARCH64_PATH=<Bootlin aarch64 gcc-9.3 toolchain> — toolchain link is on the R35.6.5 page above)

# stage-1 (unmodified NVIDIA config):
./nvbuild.sh -o /build/ks/kernel_out

# stage-2 (our delta): configure, merge fragment, rebuild
make -C kernel/kernel-5.10 ARCH=arm64 LOCALVERSION=-tegra O=/build/ks/kernel_out tegra_defconfig
kernel/kernel-5.10/scripts/kconfig/merge_config.sh -m -O kernel_out kernel_out/.config /build/omarchy-xavier.cfg
make -C kernel/kernel-5.10 ARCH=arm64 LOCALVERSION=-tegra O=/build/ks/kernel_out olddefconfig
make -C kernel/kernel-5.10 ARCH=arm64 LOCALVERSION=-tegra O=/build/ks/kernel_out -j$(nproc) Image dtbs modules

# install into a staging dir
make -C kernel/kernel-5.10 ARCH=arm64 LOCALVERSION=-tegra O=/build/ks/kernel_out \
     INSTALL_MOD_PATH=/build/stage modules_install        # -> stage/lib/modules/5.10.216-tegra/...
install -D kernel_out/arch/arm64/boot/Image /build/stage/boot/Image
install -D kernel_out/arch/arm64/boot/dts/nvidia/tegra194-p2888-0001-p2822-0000.dtb /build/stage/boot/
```

`LOCALVERSION=-tegra` and `CONFIG_LOCALVERSION=""` must be preserved so `uname -r` stays `5.10.216-tegra` (NVIDIA modules, `nvidia-l4t-*` postinsts and `modules-load.d` all assume it). Cross-check recipe: https://developer.ridgerun.com/wiki/index.php/NVIDIA_Jetson_Orin_NX/Jetpack_5.X/Kernel_Compile/Building and https://docs.nvidia.com/jetson/archives/r35.6.5/DeveloperGuide/SD/Kernel/KernelCustomization.html. Known R35 gotcha from `source_sync.sh` readers: `nvethernetrm` must be present at `kernel/nvidia/drivers/net/ethernet/nvidia/nvethernet/nvethernetrm` when using git sync (in the tarball it is shipped as `kernel/nvethernetrm`; I did not confirm whether a symlink is required `[INFERENCE]` — check on first build).

Build time and output sizes: `[INFERENCE]` 20–40 min at `-j8+`; stock `Image` is 33.85 MB, `/lib/modules/5.10.216-tegra` = 1103 `.ko` files.

#### 1.1.3 What NVIDIA's prebuilt kernel debs contain (35.6.5, measured)

| Deb (from `https://repo.download.nvidia.com/jetson/t194/pool/main/n/…/`) | Size | Contents that matter |
|---|---|---|
| `nvidia-l4t-kernel_5.10.216-tegra-35.6.5-20260701022834_arm64.deb` | 118 MB | `/boot/Image`, `/boot/Image.t19x` (33.85 MB) + `.sig`, `/lib/modules/5.10.216-tegra/` (1103 `.ko`, incl. `kernel/drivers/gpu/nvgpu/nvgpu.ko`, `kernel/drivers/video/tegra/nvmap/nvmap.ko`, `kernel/drivers/gpu/drm/tegra_udrm/tegra-udrm.ko`, `kernel/drivers/nv-p2p/nvidia-p2p.ko`, `zram`, `btrfs`, `overlay`), `/opt/ota_package/t19x/kernel_only_payload` (51 MB). **postinst** runs `depmod`, `nv-update-extlinux generic -p video=efifb:off`, copies `Image.t19x`→`Image` and **writes the `kernel`/`kernel-dtb` partitions** with `nv_bootloader_payload_updater` (needs `/etc/nv_boot_control.conf`) — do **not** run it on the board |
| `nvidia-l4t-kernel-dtbs_…` | 581 KB | `/boot/tegra194-p2888-0001-p2822-0000.dtb` (+`-maxn.dtb`, `.sig`, camera/hdr40/csi overlays `.dtbo`) |
| `nvidia-l4t-kernel-headers_…` | 16.7 MB | `/usr/src/linux-headers-5.10.216-tegra-ubuntu20.04_aarch64/kernel-5.10/{.config,Module.symvers,…}` — **the exact build `.config`** (8546 lines), usable as base for our fragment and for out-of-tree module builds |
| `nvidia-l4t-display-kernel_…` | 1 MB | Orin display modules (skip on Xavier) |
| `nvidia-l4t-initrd_…` | ~10 MB | `/boot/initrd`, `/boot/initrd.t19x` (+`.sig`) |
| `nvidia-l4t-xusb-firmware_…` | — | `/lib/firmware/nvidia/tegra194/xusb.bin` |

Built-in vs module (from `modules.builtin`/`modules.dep` in the deb): `nvhost`, `nvhost-pva`, `nvhost-nvdla`, `dc_common`, `nvethernet`, `xhci-tegra`, `pcie-tegra194`, `cvnas` are **built in**; `nvgpu` (depends on `nvmap`), `nvmap`, `tegra-udrm`, `zram`, `btrfs`, `overlay`, `pwm-fan`, `ina3221` are **modules**. `/etc/modules-load.d/nv.conf` from `nvidia-l4t-configs` loads exactly `nvmap`, `nvgpu`, `pwm-fan`, `ina3221`; `modprobe.d/tegra-udrm.conf` is shipped alongside.

#### 1.1.4 Stock `.config` facts relevant to an Arch rootfs (extracted from the headers deb)

Already **on** (so Arch userland works as-is): `CGROUPS/MEMCG/CPUSETS/CGROUP_PIDS/CGROUP_DEVICE/CGROUP_FREEZER/CGROUP_SCHED/CGROUP_CPUACCT/CGROUP_HUGETLB/BLK_CGROUP/CFS_BANDWIDTH`, all namespaces incl. `USER_NS`, `SECCOMP_FILTER`, `BPF_SYSCALL`, `BPF_JIT`, `FHANDLE`, `AUTOFS(4)_FS`, `INOTIFY_USER`, `IO_URING`, `SQUASHFS(XZ)`, `EXT4/VFAT/EXFAT/NTFS`, `FUSE_FS=m`, `BTRFS_FS=m`, `OVERLAY_FS=m`, `ZRAM=m`, `TMPFS_POSIX_ACL/XATTR`, `SECURITY_SELINUX/YAMA`, `IKCONFIG_PROC`, `KEXEC`, `EFI/EFI_STUB/EFIVAR_FS`, `BLK_DEV_NVME=y`, `PCIE_TEGRA194_HOST=y`, `DM_CRYPT/DM_VERITY`, `RD_ZSTD/RD_XZ/RD_GZIP/RD_LZ4`, `PREEMPT=y`, `HZ_250`, `ARM64_4K_PAGES`, `DEVMEM=y`, `STRICT_DEVMEM=y` with **`IO_STRICT_DEVMEM` unset** (needed by `nvbootctrl`, see §1.5), `DEBUG_FS=y` (needed by `jetson_clocks`/`tegrastats`/nvpower: `/sys/kernel/debug/bpmp/debug/clk/*`), `TEGRA_BPMP`, `PWM_TEGRA_TACHOMETER`, `SENSORS_PWM_FAN=m`, `SENSORS_INA3221=m`, `TEGRA_BPMP_THERMAL=m`, `CPU_FREQ_GOV_SCHEDUTIL`, `I2C_CHARDEV`, `EFI_ARMSTUB_DTB_LOADER`, `FB_EFI`, `FRAMEBUFFER_CONSOLE`, `USB_CONFIGFS`, `DRM`, `DRM_FBDEV_EMULATION`, `DRM_TEGRA_UDRM=m`, `TEGRA_DC=y`.

Currently **off / absent** and relevant to Arch/Omarchy:

| Option | Why it matters on Arch/Omarchy | Stage-2 fragment |
|---|---|---|
| `PSI` | systemd-oomd, `earlyoom` PSI mode, some Wayland compositors/launchers | `CONFIG_PSI=y` |
| `CGROUP_BPF` | systemd IP accounting/filtering, `SocketBind*`, `IPAddressAllow=`; currently silently degraded | `CONFIG_CGROUP_BPF=y` |
| `NF_TABLES` (+ `NFT_*`) | Arch `iptables` is `iptables-nft`; `nftables`, `firewalld`, Docker/Podman nft backends | `CONFIG_NF_TABLES=m` + `NFT_CT NFT_NAT NFT_MASQ NFT_COMPAT NFT_LOG NFT_LIMIT NFT_REJECT NF_TABLES_INET NF_TABLES_IPV4 NF_TABLES_IPV6` `=m` |
| `WIREGUARD` | Omarchy ships WireGuard/Tailscale tooling | `CONFIG_WIREGUARD=m` |
| `NET_SCH_FQ_CODEL`, `TCP_CONG_BBR` | sane qdisc defaults of `systemd` sysctl | `=m`/`y` |
| `USERFAULTFD` | QEMU post-copy, some JITs/sandboxes | `=y` |
| `SQUASHFS_ZSTD`, `EROFS_FS`, `XFS_FS`, `F2FS_FS` | AppImage/Flatpak (`erofs`/`squashfs-zstd`), optional FS choices | optional `=m/y` |
| `SCHED_AUTOGROUP` | desktop responsiveness | `=y` (optional) |
| `SECURITY_APPARMOR` | not needed on Arch | leave off |
| `MODULE_COMPRESS_*` | Arch compresses modules with zstd; **only possible in kernels ≥ 5.13** (not a 5.10 option) `[INFERENCE]` | n/a |
| `DRM_SIMPLEDRM` / `SYSFB_SIMPLEFB` | not present in 5.10 (arrived ≥ 5.14) `[INFERENCE]` — display peer's concern | — |

Module signing: `MODULE_SIG=y`, `MODULE_SIG_ALL=y`, `MODULE_SIG_SHA512`, **`MODULE_SIG_FORCE` off**, `MODULE_SIG_KEY="certs/signing_key.pem"` (ephemeral per build), `SYSTEM_TRUSTED_KEYS=""`, `LSM="lockdown,yama,loadpin,safesetid,integrity,selinux,bpf"` with `SECURITY_LOCKDOWN_LSM` unset. Because `FORCE` is off, unsigned/foreign modules load (with a taint) — nothing to do for a stock-kernel stage. For a rebuild: either (a) keep the ephemeral key (then rebuild every module, incl. `nvgpu`, from the same tree/config; **NVIDIA's prebuilt `.ko` will not load into a rebuilt kernel — vermagic/modversions CRC mismatch** `[INFERENCE]`, confirm on first run), (b) pin a persistent key via `CONFIG_MODULE_SIG_KEY`/`CONFIG_SYSTEM_TRUSTED_KEYS` so DKMS-built modules keep working, or (c) disable signing like OE4T (`recipes-kernel/linux/linux-tegra-5.10/disable-module-signing.cfg` in https://github.com/OE4T/meta-tegra, last push to `master` 2026-11-05, `kirkstone` 2026-02-21). OE4T's other kernel fragments in the same dir: `disable-fw-user-helper.cfg`, `localversion_auto.cfg`, `spiflash.cfg`, `systemd.cfg`.

#### 1.1.5 Kernel command line

Stock (flash-time) cmdline for p2972-0000 on NVMe, from `p2972-0000.conf.common` + `flash.sh` in the local BSP R35.6.1 (`~/l4t-work/bsp/Linux_for_Tegra`): `root=/dev/nvme0n1p1 rw rootwait rootfstype=ext4 mminit_loglevel=4 console=ttyTCU0,115200n8 console=tty0 fbcon=map:0 net.ifnames=0 video=efifb:off nospectre_bhb`. L4TLauncher substitutes `${cbootargs}` in extlinux `APPEND` with the UEFI-built args (bootloader-appended `bl_prof_dataptr`, `sdhci_tegra.en_boot_part_access`, etc.).

For Arch: keep `console=ttyTCU0,115200n8` (the serial console on the FT4232 micro-USB), add `systemd.unified_cgroup_hierarchy=1` (default in systemd ≥ 256), `rootfstype=ext4`, and optionally `fw_devlink=permissive`, `audit=0`, `loglevel=4`. `net.ifnames=0` can be dropped (Arch uses predictable names; keep if the existing network config depends on `eth0`). Keep `video=efifb:off` and `nospectre_bhb` unless the display peer finds otherwise.

#### 1.1.6 DTB and extlinux

Per NVIDIA's UEFI doc (https://docs.nvidia.com/jetson/archives/r35.6.5/DeveloperGuide/SD/Bootloader/UEFI.html): DTB source order for Xavier = `FDT` tag in `extlinux.conf` → else the **`kernel-dtb` partition** on the boot device → else UEFI's embedded DTB. The stock `extlinux.conf` has no `FDT` line, so the DTB comes from the `kernel-dtb` partition (flashed with `DTB_FILE=tegra194-p2888-0001-p2822-0000.dtb`). **A custom DTB or DT overlay for a rebuilt kernel needs an explicit `FDT /boot/….dtb` line (in extlinux) or a partition rewrite.** `INITRD` and `FDT` are the only extlinux keys of interest besides `LINUX`/`APPEND`/`DEFAULT`/`TIMEOUT`; `OVERLAYS` is also supported by L4TLauncher `[INFERENCE: not re-verified in 35.6.5]`.

#### 1.1.7 initrd

NVIDIA ships `/boot/initrd` (`nvidia-l4t-initrd`, ~10 MB cpio). Because `nvme`, `ext4` and the Tegra PCIe host are built-in, **no initrd is required for `root=/dev/nvme0n1p1` ext4** `[INFERENCE: stock `.config` shows BLK_DEV_NVME=y, EXT4_FS=y, PCIE_TEGRA194_HOST=y; verify with a serial log]`. A mkinitcpio/dracut image becomes necessary for LUKS, btrfs root (module), or a systemd-initrd flow; it must be a plain cpio the UEFI stub can load (`INITRD /boot/initramfs-linux.img`), kernel-version-matched to `5.10.216-tegra` (`mkinitcpio -k 5.10.216-tegra -g …`), and `RD_ZSTD/RD_XZ/RD_GZIP` are all enabled so the default zstd mkinitcpio compression works.

### 1.2 Userland: `nvidia-l4t-*` debs

#### 1.2.1 Where they come from, packaging format

- Canonical feed: `https://repo.download.nvidia.com/jetson/t194/dists/r35.6/main/binary-arm64/Packages.gz` (Release dated 2026-09-17) and `…/jetson/common/dists/r35.6/main/binary-arm64/Packages.gz`. Pool path `pool/main/n/nvidia-l4t-<name>/nvidia-l4t-<name>_35.6.5-20260701022834_arm64.deb` (`nvidia-l4t-kernel*` use version `5.10.216-tegra-35.6.5-20260701022834`).
- Debs are `ar` archives with **`data.tar.zst`**. Extraction without dpkg/apt: `bsdtar -xOf X.deb data.tar.zst | bsdtar -xf - -C ROOT` (works in Arch via `libarchive`; needs `zstd`). `dpkg-deb -x` needs dpkg ≥ 1.21.18 for zstd.
- The same feed is what OE4T (`classes/l4t_deb_pkgfeed.bbclass`: `L4T_DEB_FEED_BASE = https://repo.download.nvidia.com/jetson`, URIs `<feed>/<soc>/pool/main/<first-letter>/<name>/<deb>`) and jetpack-nixos (`pkgs/buildFromDebs.nix` → `dpkg-deb -x` + `autoPatchelfHook`) consume.

#### 1.2.2 Package → what it installs → what to do on Arch

| Package (35.6.5) | Size | What's inside (measured) | Action |
|---|---|---|---|
| `nvidia-l4t-core` | 6 MB | `/usr/lib/aarch64-linux-gnu/tegra/`: `libnvrm_{gpu,mem,host1x,chip,stream,surface,sync}.so`, `libnvos.so`, `libnvsocsys.so`, `libnvsciipc.so`, `libnvphs*.so`, `libjetsonpower.so`, `libnvdla_{compiler,runtime}.so`, `libnvidia-tls.so.35.6.5`, `libsensors*`, NVIDIA's `libdrm.so.2`; `/etc/ld.so.conf.d/nvidia-tegra.conf` (`/usr/lib/aarch64-linux-gnu/tegra`); `/etc/nv_tegra_release`; `/usr/sbin/nvphsd`; `pylibjetsonpower` | **Extract all.** The Debian `preinst` (checks `/proc/device-tree/compatible` for `tegra194/234`, refuses rootfs A/B, `modprobe mtdblock`) is dropped; replace by PKGBUILD logic |
| `nvidia-l4t-cuda` | 4 MB | `tegra/libcuda.so.1.1` (23 MB, soname `libcuda.so.1`), `tegra/libnvcucompat.so`, symlinks `libcuda.so`, `libcuda.so.1`; multiarch-level symlinks `/usr/lib/aarch64-linux-gnu/{libcuda.so,libnvcucompat.so}` → `tegra/…` | **Extract.** Stock CUDA 11.4 driver half |
| `nvidia-l4t-3d-core` | 64 MB | `libnvidia-ptxjitcompiler.so.35.6.5`, `libnvidia-nvvm.so.35.6.5` (**needed by CUDA, not in `-cuda`**), `libGLX_nvidia.so.0`, `libnvidia-eglcore/glcore/rmapi-tegra/rtcore`, `tegra-egl/{libEGL_nvidia.so.0,libGLESv1_CM_nvidia.so.1,libGLESv2_nvidia.so.2}`, xorg `nvidia_drv.so`+`libglxserver_nvidia.so`, `nvidia_icd.json`, `/usr/share/glvnd/egl_vendor.d/10_nvidia.json`; postinst writes `tegra-egl/ld.so.conf` + `ldconfig` | **Extract; CUDA subset is mandatory** (`ptxjit`, `nvvm`, `rmapi-tegra`, `tls`); EGL/GLX parts are display-peer scope. Do **not** put `tegra-egl` on the global ld path if Mesa is installed (collides with `libEGL`/`libGLESv2` names) `[INFERENCE]` |
| `nvidia-l4t-firmware` | 2.5 MB | `/lib/firmware/gv11b/*` (acr, fecs, gpccs, gpmu, pmu, NET*), `nvhost_nvdla010.fw`, `tegra19x/nvhost_{nvdec040_ns,nvenc070,nvjpg012}.fw`, `nvpva_010.fw`, `nvhost_vic042.fw`, wifi/BT fw, `brcm_patchram_plus`, `nvwifibt.service` | **Extract (required for `nvgpu`)** |
| `nvidia-l4t-tools` | 1.3 MB | `/usr/bin/{jetson_clocks,tegrastats,nvsciipc_init}`, `/usr/sbin/{nvbootctrl,nv_bootloader_payload_updater,nv_update_engine,nv-update-extlinux,nv_get_dram_info,nvimp_util,nv_part_update,gen_luks.sh,nv_fuse_read.sh}`, `/etc/nvpower/libjetsonpower/jetsonpower_t194.conf`, private `libnl-3.so.200`; Depends `libssl1.1`, `libnl-genl-3-200`, `libnl-route-3-200` | **Extract.** `libssl1.1` is **not on Arch** (OpenSSL 3) → `nvbootctrl`/updater binaries need `openssl-1.1` (AUR/legacy pkg) or private copy; `jetson_clocks` is a bash script; `tegrastats` is self-contained `[INFERENCE: `ldd` check required]` |
| `nvidia-l4t-nvpmodel` | 46 KB | `/usr/sbin/nvpmodel`, `/etc/nvpmodel/nvpmodel_t194.conf` (+ variants), `/etc/systemd/nvpmodel.sh`, `/etc/systemd/system/nvpmodel.service` | **Extract**; rewrite unit (§1.4) |
| `nvidia-l4t-nvfancontrol` | 35 KB | `/usr/sbin/nvfancontrol`, `/etc/nvpower/nvfancontrol/nvfancontrol_p2888.conf`, `nvfancontrol.service` | **Extract**; rewrite unit |
| `nvidia-l4t-init` | 101 KB | 15 units in `/etc/systemd/system/` (`nv`, `nvfb`, `nv-late-init`, `nv_nvsciipc_init`, `nvcpupowerfix`, `nvfb-udev`, `nvgetty`, `nvmemwarning`, `nvphs`, `nvpower`, `nvramoopsconfig`, `nvrtc-sync-boot/shutdown`, `nvs-service`, `nvzramconfig`) + scripts `/etc/systemd/nv*.sh`; `/opt/nvidia/l4t-bootloader-config/`, `/opt/nvidia/l4t-rootfs-validation-config/`, `/opt/nvidia/l4t-usb-device-mode/` (16 MB `filesystem.img`); udev rules (`99-tegra-devices.rules`, …); `modprobe.d` denylists; `sysctl.d/60-nvsciipc.conf`, `90-tegra-settings.conf`; `/etc/nvidia-container-runtime/host-files-for-container.d/l4t.csv`; `/etc/nvsciipc.cfg`, `/etc/nvphsd*.conf` | **Pick, don't blindly extract** (§1.4). Its postinst (pre-install only) writes `/etc/fstab`, `/etc/hosts`, creates groups `trusty`,`crypto` — skip |
| `nvidia-l4t-configs` | 1.4 MB | `/etc/modules-load.d/nv.conf` (`nvmap nvgpu pwm-fan ina3221`), `modprobe.d/tegra-udrm.conf`, `nvfb-early.service`, `nvweston.service`, gdm/apt/resolved systemd overrides, Ubuntu desktop autostart | Take `modules-load.d/nv.conf`; **skip** the Ubuntu-isms |
| `nvidia-l4t-nvsci`, `-multimedia(-utils)`, `-pva`, `-wayland`, `-gbm`, `-x11`, `-libvulkan` | small | NvSci, NVMM/V4L2 userland, DLA/PVA, EGL platform glue | Optional; only if the display/multimedia path is wanted |
| `nvidia-l4t-bootloader` | 237 MB | UEFI/MB2/BPMP capsules + `nv-l4t-bootloader-config.sh` payload | **NEVER install** (would reflash boot firmware; AGENTS.md forbids) |

`libcuda`'s `DT_NEEDED`: `libnvrm_gpu.so`, `libnvrm_mem.so`, `libnvrm_sync.so`, `libnvrm_host1x.so` + libc/libm/libdl/librt/libpthread (pyelftools). The rm libs need `libnvos`, `libnvsocsys`, `libnvrm_chip`, `libnvsciipc`. **No RPATH/RUNPATH anywhere**; `libnvos.so` hard-codes `/etc/tegra_config.txt`; `libnvrm_gpu.so` opens `/dev/nvgpu`, `/dev/l3cache`; `libnvrm_mem.so` opens `/dev/nvmap`; `libnvrm_host1x.so` opens `/dev/nvhost-*`, `/dev/dri/by-path/platform-13e00000.host1x-card`; `libnvsocsys` reads `/sys/devices/soc0/*` and `/sys/module/tegra_fuse/parameters/*`; `nvpmodel` uses `/etc/nvpmodel.conf` (symlink), `/var/lib/nvpmodel/{status,conf_file_path}`, `/sys/devices/platform/gpu.0/golden_img_status`; `nvfancontrol` uses `/etc/nvfancontrol.conf` (symlink), `/var/lib/nvfancontrol`, `/var/lock/nvf.lock`; `jetson_clocks` uses `/sys/kernel/debug/bpmp/debug/clk/emc/*`, `/sys/devices/platform/pwm-fan*/hwmon/hwmon*/pwm*`, `/sys/class/devfreq/*`, `/sys/devices/platform/gpu.0/railgate_enable`.

Minimum set that makes CUDA initialise on a non-Ubuntu rootfs: **`libnvrm_{gpu,mem,sync,host1x,chip}`, `libnvos`, `libnvsocsys`, `libnvsciipc` (from `-core`), `libcuda.so.1.1` + `libnvcucompat.so` (from `-cuda`), `libnvidia-ptxjitcompiler.so.35.6.5`, `libnvidia-nvvm.so.35.6.5`, `libnvidia-rmapi-tegra.so.35.6.5`, `libnvidia-tls.so.35.6.5` (from `-3d-core`/`-core`; last two `[INFERENCE]`), `/lib/firmware/gv11b/*` (from `-firmware`), kernel modules `nvmap`+`nvgpu` loaded, udev rules giving group `video`/`debug` access to `/dev/nvhost-*`,`/dev/nvmap`.** This matches jetpack-nixos' approach (`pkgs/l4t/l4t-cuda.nix`: cuda + 3d-core ptxjit/nvvm + `patchelf --add-needed libnvcucompat.so`, because `libcuda` loads `libnvcucompat` lazily; and `libnvos`' `NvOsLibraryLoad` is the `dlopen` path for EGL/GLES libs so RUNPATH must come from `libnvos`) and OE4T's `tegra-libraries-cuda_35.6.4.bb` (installs `libcuda.so.1.1`, `libnvidia-ptxjitcompiler.so.<ver>`, `libnvidia-nvvm.so.<ver>`, `libnvcucompat.so.<ver>`).

Udev: the stock rules (`/etc/udev/rules.d/99-tegra-devices.rules`) set `KERNEL=="nvhost*" GROUP="video" MODE="0660"`, `nvmap`/`ion`/`dma_heap system*`/`host1x` → group `video`, `nvhost-{ctxsw,dbg,prof*}-gpu` + `tegra-soc-hwpm` → group `debug`, `knvrm`/`knvmap` → root. On Arch the login user **must be in `video`** (and `debug` for profiling, `render` for DRM). `sysctl 90-tegra-settings.conf` is only `kernel.sysrq = 1`.

#### 1.2.3 ld.so config and glibc compatibility (measured)

- `/etc/ld.so.conf.d/nvidia-tegra.conf` = `/usr/lib/aarch64-linux-gnu/tegra`. Arch's glibc `ld.so.conf` includes `/etc/ld.so.conf.d/*.conf` `[INFERENCE: verify on image]`. Keep the Debian multiarch dir name (hard-coded in NVIDIA's unit files `LD_LIBRARY_PATH=…/aarch64-linux-gnu/tegra`) — Arch's `/lib` → `/usr/lib` merge makes `/lib/ld-linux-aarch64.so.1` (the hard-coded interpreter) resolve correctly.
- Highest `GLIBC_` version referenced (pyelftools on the extracted files): **2.17** for `libcuda`, `libnvos`, `libnvrm_*` (2.25 for `libnvrm_host1x`), ptxjit, nvvm, and the 12.2 compat `libcuda.so.1.1`/`libnvidia-ptxjitcompiler.so`; **2.27 + GLIBCXX_3.4.26** for `libnvdla_runtime`. All forward-compatible.
- They link the legacy `libpthread.so.0`, `libdl.so.2`, `librt.so.1`. glibc 2.34 merged those into `libc` and keeps empty compat shared objects: "Applications which have been linked against glibc 2.33 or earlier continue to load the corresponding shared objects (which are now empty)" (https://raw.githubusercontent.com/bminor/glibc/release/2.34/master/NEWS). So current Arch glibc loads these libraries. **Remaining caveat:** the NEWS itself warns that merged symbols can take "unexpected code paths" — a runtime concern, not a loader one.
- `nvidia-l4t-tools` and some others need `libssl.so.1.1` and `libnl-*` — check with `ldd` in a chroot.

#### 1.2.4 How `apply_binaries.sh` builds NVIDIA's sample rootfs (BSP R35.6.1 read locally)

`apply_binaries.sh` → copies `bootloader/extlinux.conf` to `rootfs/boot/extlinux/`; runs `nv_tegra/nv-apply-debs.sh -r rootfs`, which copies the debs to `/opt/nvidia/l4t-packages/{userspace,kernel,bootloader,standalone}`, copies `/etc/nv_boot_control.conf` (from `bootloader/t186ref/cfg/`) and `qemu-aarch64-static` into the rootfs, then `chroot … dpkg -i --path-include="/usr/share/doc/*"` (`nvidia-l4t-core` first, with flag `.nv-l4t-disable-boot-fw-update-in-preinstall` so postinsts don't flash), skipping `dgpu-config`, `dgpu-apt-source`, `factory-service`; then `nv_apply_kernel_files.sh` (installs `Image` + `dtb/*.dtb*` into `/boot`) and `nv_customize_rootfs.sh` (Ubuntu tweaks, `gpio` group etc.). A `--target-overlay` mode extracts `nv_tegra/{nvidia_drivers,nv_tools,config,weston,graphics_demos}.tbz2` + `kernel_supplements.tbz2` + `kernel_headers.tbz2` with plain `tar` (no dpkg). **For Arch the overlay (tarball) mode is the closest analogue**; but the tarballs are R35.6.1 in the local BSP, so prefer the 35.6.5 debs.

#### 1.2.5 How OE4T and jetpack-nixos repackage

- **OE4T `meta-tegra`** (`kirkstone` branch tracks 35.6.4; `master` 2026-11-05 is the active one — whether `master` has R35 recipes is `[INFERENCE: unchecked]`): `recipes-bsp/tegra-binaries/tegra-libraries-{core,cuda,eglcore,glescore,glxcore,gbm-backend,vulkan,winsys,nvsci,multimedia*,pva,camera,omx}_35.6.4.bb` (one recipe per lib group; `tegra-debian-libraries-common.inc` installs flat into `${libdir}` and `RRECOMMENDS = kernel-module-nvgpu`), `tegra-configs` (udev rules, `nvstartup`=`nv.sh`, `l4t.csv`), `tegra-redundant-boot-base` (nvbootctrl and the updater, extracted from `nvidia-l4t-tools`), `tegra-nvpmodel(-base)`, `tegra-nvfancontrol`, `tegra-nvphs`, `tegra-nvpower`, `tegra-nvs-service`, `tegra-nvsciipc`, `tegra-nvstartup`, `tegra-firmware`, `tegra-tools`, `tegra-flashvars`, `tegra-nv-boot-control-config_35.6.4.bb` (generates `/etc/nv_boot_control.conf` from a template with `OTABOOTDEV=/dev/mmcblk0boot0`, `OTAGPTDEV=/dev/mmcblk0boot1`), `recipes-bsp/uefi/l4t-launcher-extlinux.bb` (L4TLauncher + `extlinux.conf` generation via `classes/l4t-extlinux-config.bbclass`). CUDA host-compiler shim is a bbclass: `classes/cuda-gcc.bbclass`, `classes/cuda.bbclass`; `cuda-compat-11-8_11.8.31339915-1.bb`. OE4T states Xavier support through R35.6.x and CUDA 11.4 (see `docs/research/alternative-os.md`). Replaces `nv-l4t-bootloader-config` with **`nv_update_verifier.service`** (`ExecStart=/usr/sbin/nvbootctrl verify`, `After=nvstartup.service`). `nvpmodel.service` there is oneshot `ExecStart=/usr/sbin/nvpmodel -f /etc/nvpmodel.conf`, `Requires/After=nvstartup.service nvpower.service`.
- **jetpack-nixos** (https://github.com/anduril/jetpack-nixos, `master` last updated 2026-11-10): `pkgs/l4t/default.nix` lists `l4t-3d-core, camera, core, cuda, firmware, gbm, gstreamer, init, multimedia, nvfancontrol, nvpmodel, nvsci, pva, tools, wayland` (+`l4t-cupva`, `l4t-xusb-firmware` for `l4tOlder "36"`), built with `pkgs/buildFromDebs.nix` (`dpkg` + `autoPatchelfHook`); also `pkgs/kernels`, `pkgs/uefi-firmware`, `pkgs/cuda-packages-11-4`, `pkgs/ota-utils`, `pkgs/optee`, `modules/`; keeps r35 (`r35-bsp.patch`). Xavier support `[INFERENCE: it advertises Xavier AGX/NX on JP5; not independently confirmed in this session]`.
- Common pattern in both: **take debs verbatim, patch only (a) `ld.so` search/RUNPATH (b) `libnvcucompat` NEEDED (c) service units**.

### 1.3 CUDA 12.x on a non-Ubuntu rootfs

#### 1.3.1 Repos (fetched index, 2026-11-11)

| Repo | Indexed packages | CUDA toolkits | `cuda-compat-12-2` | cuDNN / TRT |
|---|---|---|---|---|
| `https://developer.download.nvidia.com/compute/cuda/repos/ubuntu2004/arm64/` (**Jetson**, JetPack-compatible) | 867 | **11.8, 12.0, 12.1, 12.2 only** (no 12.3+) | **`12.2.34086590-1`** (Aug 2023), `12.2.33777445-1`, `12.2.33189084-1` | `libcudnn9-cuda-12` 9.7–9.9 only; **no `libcudnn8`, no `libnvinfer`/TensorRT** |
| `…/ubuntu2004/sbsa/` (Grace / generic ARM server, NVIDIA data-centre driver) | 6914 | 11.2 → 12.9 | `535.xx` data-centre compat (not Tegra) | `libcudnn8 8.9.7.29-1+cuda12.2`, `libcudnn9-cuda-12`, `libnvinfer8 8.6.1.6-1+cuda12.0`, `tensorrt 8.6.1.6-1+cuda12.0` |
| `…/ubuntu2204/arm64/` | — (from repo docs) | 12.4–12.9 | per `docs/research/cuda-ceiling-and-volta-port.md` | — |

`cuda-compat-12-2_12.2.34086590-1_arm64.deb` (18.8 MB, `data.tar.xz`) contains only `/usr/local/cuda-12.2/compat/{libcuda.so.1.1 (29.5 MB), libcudadebugger.so.1, libnvcudla.so, libnvidia-nvvm.so, libnvidia-ptxjitcompiler.so}` + symlinks (`libcuda.so.1`, `libcuda.so`, `libnvidia-nvvm.so.4`, `libnvidia-ptxjitcompiler.so.1`). Its `libcuda.so.1.1` needs just `libnvrm_gpu.so`, `libnvrm_mem.so` (+glibc ≤ 2.17) → **the stock L4T `core` libs are enough**; this is the mechanism already proven on the board (driver version 12020 with compat first in `LD_LIBRARY_PATH`, 11040 without; ADR 0004). **Use the `arm64` (Jetson) repo, not `sbsa`**: `sbsa` compat/driver libs are for PCIe GPUs, not Tegra's `nvgpu`/`nvmap` interface `[INFERENCE]`. Note the `sbsa` repo is however the only place with cuDNN 8.9.x (`+cuda12.2`) and TensorRT 8.6.1; whether those sbsa user-space `.so` include `sm_72` kernels is `[INFERENCE: unknown; cuDNN 8.9 supports Volta in general, check with `cuobjdump --list-elf`]`. cuDNN 9.x dropped Volta-era Jetson targets? `[INFERENCE]` — verify.

The CUDA ceiling (from repo docs): 12.2 safe; 12.4 unofficial via JP6 compat in a 22.04 container; ≥12.5 broken; 13 impossible for sm_72 (Volta removed). See `docs/research/cuda-ceiling-and-volta-port.md`.

#### 1.3.2 Extracting CUDA debs on Arch (no apt)

All CUDA debs are plain: `ar` with `data.tar.xz` (or `.zst`) rooted at `usr/local/cuda-12.2/…`, `usr/share/doc/…`. Extraction is `bsdtar`. Dependencies are metadata only (`cuda-toolkit-12-2` → `cuda-compiler/libraries/libraries-dev/tools/documentation-12-2`; `cuda-nvcc-12-2` → `cuda-cudart-dev, cuda-nvvm, cuda-crt`, `build-essential`). Resolve by parsing the Packages index; on a host with network, simplest is the already-proven path on the board: `apt-get install --download-only` / `apt-get download` into a scratch dir on an Ubuntu 20.04 arm64 container, then `bsdtar` the debs into the `$pkgdir` (53 packages, 2.3 GB per `docs/research/cuda-122-install-20261111.md`).

Resolve + download without apt (Python sketch, tested only up to the index parse):

```bash
base=https://developer.download.nvidia.com/compute/cuda/repos/ubuntu2004/arm64
curl -sO $base/Packages.gz       # Filename: ./cuda-nvcc-12-2_12.2.140-1_arm64.deb  (relative to $base)
# pick versions per the 12.2.2 meta-package: cuda-toolkit-12-2 12.2.2-1 pins cuda-compiler >= 12.2.2 etc.
for d in cuda-nvcc-12-2_12.2.140-1 cuda-cudart-12-2_12.2.140-1 cuda-cudart-dev-12-2_… ; do curl -LO $base/${d}_arm64.deb; done
for d in *.deb; do bsdtar -xOf $d 'data.tar.*' | bsdtar -xf - -C pkgroot; done
```

**PKGBUILD pattern** (one split PKGBUILD generates `cuda-tegra-12.2` + `cuda-compat-tegra-12.2`; `options=(!strip !debug staticlibs)`, `arch=(aarch64)`, `license=(custom:NVIDIA)`):

```bash
pkgname=cuda-tegra-12.2
pkgver=12.2.2
pkgrel=1
arch=(aarch64)
depends=(l4t-core l4t-cuda gcc12)          # gcc12 = Arch host compiler for nvcc (see §1.3.3)
makedepends=(libarchive zstd xz)
options=(!strip !debug staticlibs)
_b=https://developer.download.nvidia.com/compute/cuda/repos/ubuntu2004/arm64
source=("$_b/cuda-nvcc-12-2_12.2.140-1_arm64.deb" "$_b/cuda-cudart-12-2_12.2.140-1_arm64.deb" ... "cuda-12.2.sh" "cuda-12.2.conf")
sha256sums=(...)  # taken from the Packages index SHA256 field
noextract=(*.deb)
package() {
  for d in "${srcdir}"/*.deb; do bsdtar -xOf "$d" 'data.tar.*' | bsdtar -xf - -C "$pkgdir" --exclude='./usr/share/doc'; done
  # cuda-12.2 -> versioned prefix stays under /opt/cuda-12.2 or /usr/local/cuda-12.2 (keeps NVIDIA's absolute RPATHs/pkg-config intact)
  install -Dm644 cuda-12.2.conf "$pkgdir/etc/ld.so.conf.d/cuda-12-2.conf"       # /usr/local/cuda-12.2/targets/aarch64-linux/lib
  install -Dm755 cuda-12.2.sh   "$pkgdir/etc/profile.d/cuda-12.2.sh"            # PATH, NVCC_CCBIN=/usr/bin/g++-12  (do NOT add compat to global ld path)
}
```

Notes: (1) **do not put `/usr/local/cuda-12.2/compat` on the global `ld.so.conf`** — that would shadow the L4T `libcuda` for every process, including those compiled for 11.4 (e.g. TensorRT 8.5.2/cuDNN 8.6.0 stock JetPack libs), and ADR 0004 explicitly made 12.2 opt-in (`cuda12-env`, `use-cuda-12.2`); replicate with a wrapper that prepends the compat dir to `LD_LIBRARY_PATH`. (2) `cuda-compat-12-2` only works while the **kernel driver is 35.x** (it's a user-mode forward-compat package); a kernel upgrade to 5.15/6.x is incompatible `[INFERENCE]`. (3) Arch's `pacman` has no multi-version CUDA support; `/usr/local/cuda-12.2` coexistence with `/usr/local/cuda` symlink handled by `cuda-12.2.sh`.

#### 1.3.3 Host compiler (gcc shim)

nvcc 12.2 requires a supported host compiler; CUDA 12.2 supports up to **gcc 12.x** `[INFERENCE: from the CUDA 12.2 Installation Guide, not re-fetched; consistent with Arch's own `cuda` PKGBUILD depending on `gcc12`]`. Arch (and Arch Linux ARM) ship gcc 14/15, so install `gcc12` (Arch Linux ARM ships it in `extra`, `[INFERENCE]` verify with `pacman -Ss gcc12`) and either pass `-ccbin /usr/bin/g++-12` / set `NVCC_CCBIN=/usr/bin/g++-12`, or add a `cuda-gcc` wrapper like OE4T's `classes/cuda-gcc.bbclass` does. Arch's `cuda` package (https://github.com/archlinux/svntogit-community `packages/cuda/trunk/PKGBUILD`, x86_64 only, 12.1.1) is the reference: `depends=('opencl-nvidia' 'nvidia-utils' 'python' 'gcc12')`, ships `cuda.sh` (PATH/profile) and `cuda.conf` (ld.so) plus `.pc` files — copy the layout, replace the NVIDIA-runfile source with the Jetson debs, drop `nvidia-utils`/`opencl-nvidia` (they conflict with the L4T libs). Also set `-allow-unsupported-compiler` as a last resort `[INFERENCE]`. llama.cpp/PyTorch builds typically want `-DCMAKE_CUDA_HOST_COMPILER=/usr/bin/g++-12` `[INFERENCE]`.

#### 1.3.4 cuDNN / TensorRT

Stock Xavier JP 5.1.x debs in the `common` feed: `libcudnn8 8.6.0.166-1+cuda11.4`, `libnvinfer8 8.5.2-1+cuda11.4`, `cuda-toolkit-11-4`, `cuda-compat-11-4 11.4.31478197-1`, `libnvvpi2 2.4.8`, `libopencv 4.5.4`. These are tied to CUDA 11.4 and run as before under the stock libcuda (11.4 path). For 12.2: cuDNN 8.9.x is only in the `sbsa` repo (see above), cuDNN 9.x in `arm64`; **no TensorRT built for CUDA 12 on JP5** (TRT 8.6.1 `+cuda12.0` exists only in `sbsa`). So an Arch image should plan: llama.cpp (cuBLAS, no cuDNN) on 12.2; PyTorch/TensorRT workloads stay on 11.4 libs (keep `cuda-toolkit-11-4` + `libnvinfer8` in a second prefix).

### 1.4 Power, thermal, fan, clock daemons; Jetson tools on non-Ubuntu

What actually has to run at boot (read from the extracted 35.6.5 packages):

| Unit / script (source pkg) | What it does | Needed on Arch? |
|---|---|---|
| `nv.service` → `/etc/systemd/nv.sh` (`-init`) | sysctl `kernel.unprivileged_bpf_disabled=1`; chmod `/sys/power/state`; kdump handling; `xorg.conf.t194_ref` symlink; mounts bpmp debugfs; `dpkg`/`libegl-mesa0` version probing to disable Mesa EGL vendor JSON; adds `gdm`/`lightdm` to `video` group | **No** (Ubuntu-isms use `dpkg --print-architecture`, `dpkg -s`) — replace by a 5-line unit: ensure debugfs is mounted + `sysctl` |
| `nvpower.service` → `/etc/systemd/nvpower.sh` (`After=systemd-modules-load.service`) | selects per-board config, creates **`/etc/nvpmodel.conf` and `/etc/nvfancontrol.conf` symlinks**, sets cpufreq governors, VIC devfreq params, tmp451 thermal limits (`temp1_min/max/crit`, `temp2_*`), BPMP clock locks | **Yes** — needed before `nvpmodel` and `nvfancontrol` (script is plain bash + `bc`; add `bc` to deps) |
| `nvpmodel.service` → `/etc/systemd/nvpmodel.sh` | runs `nvpmodel -f /etc/nvpmodel.conf` only when kernel < 5.11 (true for 5.10); `Requires=nv.service nvpower.service`, `Before=graphical.target gdm3 lightdm network.target`; `Environment=LD_LIBRARY_PATH=…/aarch64-linux-gnu/tegra` | **Yes**; rewrite ordering |
| `nvfancontrol.service` | `ExecStart=/usr/sbin/nvfancontrol` (Type=simple, restart on failure) `After=nvfb-early.service nvpower.service`; reads `/etc/nvfancontrol.conf` | **Yes**; drop the `nvfb-early` ordering (unit lives in `nvidia-l4t-configs`) |
| `nvzramconfig.service` | `modprobe zram`; per-CPU zram swap of (RAM/2/N); `swapon -p 5` | Replace with Arch's `zram-generator` (kernel has `ZRAM=m`) |
| `nvphs.service` (`nvphsd`) | Power-hint service for GPU/CPU load-based scaling used by multimedia | Optional |
| `nvs-service.service` | NVS sensors service | Optional / skip |
| `nvfb.service`, `nvfb-udev`, `nvgetty`, `nvmemwarning`, `nvramoopsconfig`, `nv-late-init`, `nvcpupowerfix`, `nvrtc-sync-*`, `nv_nvsciipc_init` | first-boot/ramoops/serial getty/RTC sync/nvsciipc (`/etc/nvsciipc.cfg`) helpers | Mostly skip; `nvgetty` replaced by `serial-getty@ttyTCU0`; `nv_nvsciipc_init` only if NvSci is used |
| `nv-l4t-bootloader-config.service` (`/opt/nvidia/l4t-bootloader-config/`) | runs `nv-l4t-bootloader-config.sh -v` → `nvbootctrl verify` (reset UEFI retry counter) | **Replace** with OE4T-style minimal unit (§1.5) |
| `l4t-rootfs-validation-config.service` | reboots only if the optional `/usr/sbin/user_rootfs_validation.sh` fails | Skip (no such script) |
| `nv-l4t-usb-device-mode{,-runtime}.service` | USB device-mode (RNDIS/mass-storage of 16 MB `filesystem.img`) for flashing | Optional; skip |
| `jtop`/`jetson-stats` (https://github.com/rbonghi/jetson_stats, PyPI `jetson-stats`) | monitors via `/sys`, `/proc/device-tree`, `/etc/nv_tegra_release`, `tegrastats`, `nvpmodel`, `jetson_clocks`; ships `jtop.service` | **`[INFERENCE]`**: pure-Python, works on non-Ubuntu given `/etc/nv_tegra_release` (from `-core`), `/usr/bin/tegrastats`, `nvpmodel`, `jetson_clocks`; needs a venv/AUR-style package (pip installs against system python are blocked by PEP 668 on Arch) |

`tegrastats` reads BPMP debugfs paths (`/sys/kernel/debug/bpmp/debug/clk/*`) and `/sys/devices/…` nodes and needs `DEBUG_FS=y` (on in stock). `jetson_clocks` (bash) writes to `/sys/class/devfreq/*`, pwm-fan hwmon, `/sys/kernel/debug/bpmp/debug/clk/emc/*`; repo AGENTS.md forbids invoking it on the board — but it ships unchanged.

**Drop-in replacement for the three vital units (proposed, not tested):**

```ini
# /etc/systemd/system/nvpower.service
[Unit]
Description=NVIDIA power setup
After=systemd-modules-load.service
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/etc/systemd/nvpower.sh
[Install]
WantedBy=multi-user.target

# /etc/systemd/system/nvpmodel.service
[Unit]
Description=nvpmodel
After=nvpower.service sys-kernel-debug.mount
Requires=nvpower.service
Before=network.target display-manager.service
[Service]
Type=oneshot
RemainAfterExit=yes
Environment=LD_LIBRARY_PATH=/usr/lib/aarch64-linux-gnu/tegra
ExecStart=/usr/sbin/nvpmodel -f /etc/nvpmodel.conf
[Install]
WantedBy=multi-user.target

# /etc/systemd/system/nvfancontrol.service: NVIDIA's unit minus After=nvfb-early.service, keep After=nvpower.service

# /etc/systemd/system/nv-update-verifier.service (OE4T pattern)
[Unit]
Description=Mark boot good (reset UEFI rootfs retry counter)
After=multi-user.target
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/sbin/nvbootctrl verify
[Install]
WantedBy=multi-user.target
```

(Proposed, not tested; derived from the stock units read from the 35.6.5 debs and OE4T's `nv_update_verifier.service`.)

### 1.5 Boot flow, ESP, `L4TDefaultBootMode`, retry counter

Verified against `edk2-nvidia` `r35.6.4` `Silicon/NVIDIA/Application/L4TLauncher/L4TLauncher.c` and `L4TRootfsValidation.c` (https://github.com/NVIDIA/edk2-nvidia; `main` last commit 2026-10-29) and the UEFI doc above.

1. **Firmware chain stays NVIDIA's**: BootROM → MB1/MB2/BPMP/TZ → UEFI (`edk2-nvidia`) all from QSPI/eMMC; none of it is touched by a distro port.
2. UEFI runs **`L4TLauncher.efi` from the ESP** (the `esp` partition, 64 MB, "EFI system partition with L4T Launcher" in `tools/kernel_flash/flash_l4t_t194_nvme.xml`; layout `kernel`, `kernel-dtb`, `reserved_for_chain_A_user`, `kernel_b`, `kernel-dtb_b`, `recovery`, `esp`, `esp_alt`, `UDA`, `APP` = rootfs `nvme0n1p1`). So on the NVMe disk the rootfs is p1 but the ESP/kernel partitions are further up — this was inferred from the flash XML; read-only check on the board would be `sgdisk -p /dev/nvme0n1` (not run).
3. **`L4TDefaultBootMode`** UEFI variable (GUID `781e084c-a330-417c-b678-38e696380cb9`): `0` GRUB, **`1` DIRECT (kernel+DTB from the rootfs via `/boot/extlinux/extlinux.conf`; default in `L4TConfiguration.dtbo`)**, `2` BOOTIMG (kernel+DTB from `kernel`/`kernel-dtb` partitions), `3` recovery. Flow in code: GRUB (falls back to DIRECT if `grub.efi` missing) → DIRECT (**on any failure `BootMode = BOOTIMG`**) → BOOTIMG → RECOVERY. `FindPartitionInfo` locates `APP` on **the same disk as the loaded L4TLauncher image**.
4. `ProcessBootParams` calls `ValidateRootfsStatus` first: `RootfsStatusSlotA = 0xFF` ("unbootable") forces **recovery** — exactly ADR 0003. The scratch register `SR_RF` (magic `0xFACE`; retry counts in bits 20–21 / 18–19), UEFI vars `RootfsStatusSlotA/B`, `RootfsRetryCountMax`, `BootChainFwNext/Status`. Every boot decrements the retry counter; **userspace must run `nvbootctrl verify`** once the OS is up (via `nv-l4t-bootloader-config.sh -v` on Ubuntu) to reset it. If the OS never runs it, after `RootfsRetryCountMax` boots slot A becomes unbootable → recovery. **This is the single most critical unit to carry over.**
5. `nvbootctrl` (`/usr/sbin/nvbootctrl`, from `nvidia-l4t-tools`): per `strings`, uses `/dev/mem` for scratch registers, `/etc/nv_boot_control.conf` (`TEGRA_CHIPID`, `COMPATIBLE_SPEC`, `TNSPEC`, `OTABOOTDEV/OTAGPTDEV`; `/etc/nv_boot_control.conf` is shipped by the BSP, OE4T generates it from `tegra-nv-boot-control-config`) and `/sys/firmware/efi/efivars` → keep `CONFIG_DEVMEM=y`, `CONFIG_EFIVAR_FS`, and **`IO_STRICT_DEVMEM=n`** (stock: unset). The `nv-l4t-bootloader-config.sh` wrapper itself (28 KB bash) needs `dpkg`, `lsblk`, `partx`, TNSPEC handling: not portable to Arch without `dpkg` → call `nvbootctrl verify` directly (what OE4T does).
6. Kernel selection after DIRECT success: `extlinux.conf` (`TIMEOUT 30`, `DEFAULT primary`, `LINUX /boot/Image`, `INITRD /boot/initrd`, `APPEND ${cbootargs} root=… `), `FDT` optional (§1.1.6). Observed oddity [INFERENCE]: if the board boots with `root=/dev/nvme0n1p1` independent of the extlinux entries, it may have fallen back to BOOTIMG (cmdline baked into the `kernel` partition `boot.img` at flash time) — **updating `/boot/Image` would not change the kernel in that case**; `nvidia-l4t-kernel`'s postinst is what writes those partitions. A serial log ("Attempting Direct Boot" vs "Attempting Kernel Boot") disambiguates; the research on this belongs to peer `PortBootNewerKernel`.
7. GRUB route (mode 0): replace `/EFI/BOOT/BOOTAA64.efi` on the ESP with `grubaa64.efi` and manage entries with `efibootmgr` (documented in the UEFI doc). Gives Arch-native boot-entry tooling (`grub-mkconfig`, `systemd-boot` is not shipped for UEFI-ARM? `[INFERENCE: systemd-boot works on aarch64 UEFI]`) but **loses the L4TLauncher rootfs-validation integration** — L4TLauncher is where `ValidateRootfsStatus` runs, GRUB still gets booted *by* L4TLauncher (mode 0) so validation still occurs `[INFERENCE]`.

---------------------------------------------------------------------------------------------------

## 2. What can be reused as-is

- NVIDIA firmware chain (MB1/MB2/UEFI/BPMP/TZ), `L4TLauncher.efi`, the existing `esp`/`kernel`/`kernel-dtb` partitions and the flashed DTB.
- **Kernel**: `nvidia-l4t-kernel` 35.6.5 `Image` + `/lib/modules/5.10.216-tegra` + `nvidia-l4t-kernel-dtbs` as-is (extract, don't `dpkg -i`; do not run its postinst).
- **Userland binaries/libs**: `nvidia-l4t-core`, `-cuda`, `-firmware`, the CUDA part of `-3d-core`, `-tools` (`tegrastats`, `jetson_clocks`, `nvbootctrl`), `-nvpmodel`, `-nvfancontrol`, configs for `nvpmodel_t194.conf`, `nvfancontrol_p2888.conf`, `jetsonpower_t194.conf`, `modules-load.d/nv.conf`, `99-tegra-devices.rules` (all measured to need only glibc ≤ 2.27).
- CUDA 12.2.2 + `cuda-compat-12-2` from `ubuntu2004/arm64` as plain archives (already proven on the board).
- OE4T's unit pattern for `nv_update_verifier`, `nvpmodel`, `nvfancontrol`; jetpack-nixos' patch list for `libnvcucompat` NEEDED + RUNPATH reasoning.
- `.config` from the headers deb as the kernel baseline; NVIDIA's `nvbuild.sh` for stage-2.

## 3. What must be ported / built

1. **Arch/ALARM rootfs assembly** (`ArchLinuxARM-aarch64-latest.tar.gz` base; Arch Linux ARM's own `linux-aarch64` kernel/u-boot packages must be **replaced**, not installed): 35.6.5 `PKGBUILD`s `l4t-core`, `l4t-cuda`, `l4t-firmware`, `l4t-3d-core` (CUDA subset), `l4t-tools`, `l4t-nvpmodel`, `l4t-nvfancontrol`, `l4t-init-units` (hand-written, §1.4), `l4t-kernel` (+ `l4t-kernel-modules`, `l4t-dtbs`), `cuda-tegra-12.2`, `cuda-compat-tegra-12.2`, `gcc12` dependency, optional `openssl-1.1` for `nvbootctrl`.
2. systemd units listed in §1.4 (`nvpower`, `nvpmodel`, `nvfancontrol`, `nv-update-verifier`, `nvzram → zram-generator`), `serial-getty@ttyTCU0`, `/etc/nv_boot_control.conf` (template from OE4T `tegra-nv-boot-control-config`, values from the board's own file — **read-only copy from the BSP at `~/l4t-work/bsp/Linux_for_Tegra/bootloader/t186ref/cfg/` or from the board**), `/etc/udev/rules.d/99-tegra-devices.rules`, `modules-load.d/nv.conf`, groups `video`, `debug`, `gpio`, `crypto`, `trusty`.
3. **Stage-2 kernel**: Ubuntu-20.04-container build with fragment `omarchy-xavier.cfg` (PSI, CGROUP_BPF, NF_TABLES set, WIREGUARD, FQ_CODEL, BBR, USERFAULTFD, optional EROFS/XFS/F2FS/SQUASHFS_ZSTD, signing policy), `FDT` line handling, headers package (`linux-headers` for DKMS-style out-of-tree modules: from `kernel_headers.tbz2`/build tree).
4. Packaging-time conflict handling with Arch's own `nvidia-utils`, `libglvnd`, `mesa` (L4T libs ship `libGLESv2_nvidia`, `libEGL_nvidia`, NVIDIA's own `libdrm.so.2` in the *tegra* dir which must **not** shadow Arch's `libdrm.so.2`: ensure `tegra/` is not a global ld.so path ahead of `/usr/lib` — `ld.so.conf.d` entries are searched after `LD_LIBRARY_PATH`/ld cache order = by order in conf; set `/etc/ld.so.conf.d/zz-nvidia-tegra.conf` or install `libdrm.so.2` out of the tegra dir `[INFERENCE]`).
5. systemd/Arch rolling vs 5.10: systemd's NEWS (v259) states the baseline "Linux kernel >= 5.10 (recommended >= 5.14)" is **planned to be raised to that in v260** (https://raw.githubusercontent.com/systemd/systemd/main/NEWS) — 5.10 is exactly at the floor; plan a pinned `systemd` or a newer kernel (see peer report `01-boot-newer-kernel`).
6. Release engineering: automated fetching of debs by sha256 from the `Packages` index (they cannot be redistributed, §6 R7), a `build-image.sh` that assembles the rootfs on the Mac in a container, writes it to the NVMe via the existing flash playbook (`docs/setup/flash-playbook.md` §6c; **requires Main's approval; not performed here**).

---------------------------------------------------------------------------------------------------

## 4. Bill of materials

### 4.1 Kernel build recipe (summary)

| Step | Command / source |
|---|---|
| Sources | `public_sources.tbz2` (35.6.5) → `kernel_src.tbz2` → `ks/{hardware,kernel,nvbuild.sh}` |
| Toolchain | Ubuntu 20.04 arm64 container (gcc 9.3.0 = NVIDIA's) — or x86 + Bootlin gcc 9.3 (`CROSS_COMPILE_AARCH64_PATH`) |
| Config | `tegra_defconfig` (= arm64 `defconfig`, 1397 lines) → stock `.config` in headers deb is identical in effect; stage 2 adds `omarchy-xavier.cfg` via `merge_config.sh` |
| Build | `./nvbuild.sh -o $PWD/kernel_out` (stage 1) / `make … Image dtbs modules` (stage 2) |
| Install | `modules_install INSTALL_MOD_PATH=stage`, `Image`, `arch/arm64/boot/dts/nvidia/tegra194-p2888-0001-p2822-0000.dtb` |
| Boot files | `/boot/Image`, `/boot/tegra194-p2888-0001-p2822-0000.dtb`, optional `/boot/initramfs-…`; `extlinux.conf` with `LINUX /boot/Image`, `FDT /boot/….dtb`, `APPEND root=/dev/nvme0n1p1 rw rootwait rootfstype=ext4 console=ttyTCU0,115200n8 console=tty0 fbcon=map:0 video=efifb:off nospectre_bhb` |
| Version lock | `LOCALVERSION=-tegra` ⇒ `uname -r = 5.10.216-tegra`; rebuild `nvgpu`/`nvmap` from the same tree if the config changes |

### 4.2 NVIDIA debs to extract (all `35.6.5-20260701022834`, feed `repo.download.nvidia.com/jetson/t194`, except where noted)

| Required for CUDA | Package | Take |
|---|---|---|
| yes | `nvidia-l4t-core` | everything except maintainer scripts |
| yes | `nvidia-l4t-cuda` | everything |
| yes | `nvidia-l4t-3d-core` | `libnvidia-ptxjitcompiler.so.35.6.5`, `libnvidia-nvvm.so.35.6.5`, `libnvidia-rmapi-tegra.so.35.6.5` (+ `libnvidia-tls`, `libnvidia-rtcore/glcore/eglcore` only for GL) |
| yes | `nvidia-l4t-firmware` | `/lib/firmware/gv11b/*`, `nvhost_*`, `nvpva_010.fw` |
| yes | `nvidia-l4t-kernel`, `-kernel-dtbs` (stage 1) | `Image`, `lib/modules/5.10.216-tegra`, `*.dtb` |
| yes | `nvidia-l4t-xusb-firmware` | `xusb.bin` (USB on Xavier) |
| yes (ops) | `nvidia-l4t-tools` | `nvbootctrl`, `tegrastats`, `jetson_clocks`, `nv_*` helpers, `libnl-3.so.200`, `jetsonpower_t194.conf` |
| yes (ops) | `nvidia-l4t-nvpmodel`, `nvidia-l4t-nvfancontrol` | binaries + conf; **rewrite units** |
| partial | `nvidia-l4t-init` | `99-tegra-devices.rules`, `modprobe.d/*`, `sysctl.d/*`, `nvpower.sh`, `nvpmodel.sh`, `nvphs*` (optional), `l4t.csv`; **skip** the rest |
| partial | `nvidia-l4t-configs` | `modules-load.d/nv.conf`, `modprobe.d/tegra-udrm.conf` only |
| optional | `nvidia-l4t-nvsci`, `-multimedia`, `-multimedia-utils`, `-pva`, `-wayland`, `-gbm`, `-x11`, `-libvulkan` | display/multimedia |
| **never** | `nvidia-l4t-bootloader`, `-kernel` postinst, `-display-kernel` (Orin only) | |
| CUDA 12.2 | `ubuntu2004/arm64`: `cuda-toolkit-12-2 12.2.2-1` and its closure (53 pkgs, 2.3 GB) + `cuda-compat-12-2 12.2.34086590-1` | extract to `/usr/local/cuda-12.2` |
| CUDA 11.4 compat (keep) | `common` feed: `cuda-toolkit-11-4`, `libcudnn8 8.6.0.166-1+cuda11.4`, `libnvinfer8 8.5.2-1+cuda11.4`, `cuda-compat-11-4` | for TRT/cuDNN workloads |

Extraction one-liner: `for f in *.deb; do bsdtar -xOf "$f" 'data.tar.*' | bsdtar -xf - -C ROOT; done` (debs use `data.tar.zst`/`.xz`).

### 4.3 systemd units / files to carry over

Ported: `nvpower.service`+`nvpower.sh`, `nvpmodel.service`+`nvpmodel.sh`, `nvfancontrol.service`, a new `nv-update-verifier.service` (`nvbootctrl verify`), `modules-load.d/nv.conf`, `99-tegra-devices.rules`, `/etc/ld.so.conf.d/nvidia-tegra.conf`, `/etc/nv_tegra_release`, `/etc/nv_boot_control.conf`, `/etc/nvpmodel*` + `/etc/nvpower/*`, `zram-generator` (replaces `nvzramconfig`), `serial-getty@ttyTCU0`. Not carried: `nv.service`/`nv.sh`, `nvfb*`, `nv-l4t-bootloader-config*`, `l4t-rootfs-validation-config`, `nvgetty`, `nvweston`, gdm/apt overrides.

---------------------------------------------------------------------------------------------------

## 5. Effort estimate (person-days; one engineer, board access only via approved steps)

| Work package | Days |
|---|---|
| WP1 Arch rootfs from ALARM tarball + `l4t-*` PKGBUILDs (core/cuda/firmware/3d-core subset/tools/nvpmodel/nvfancontrol) + udev/ld.so/groups | 2–3 |
| WP2 CUDA 12.2 PKGBUILD(s) (53 debs closure, `cuda-compat`, `gcc12`, env wrapper, CMake/nvcc smoke test, llama.cpp build) | 1.5–3 |
| WP3 systemd units + `nvbootctrl verify` flow + `/etc/nv_boot_control.conf` + `nvpower` port; test on chroot/nspawn | 1.5–3 |
| WP4 boot integration on the board using stock kernel (extlinux, no initrd/with mkinitcpio, serial log analysis, BOOTIMG-vs-DIRECT proof) | 1–3 |
| **Subtotal — Arch rootfs + stock kernel + CUDA 12.2** | **6–12** (typical 8–10) |
| WP5 stage-2 kernel (container build, config fragment, module vermagic/signing, DTB/FDT line, verify `nvgpu`/`nvmap` load, regression of CUDA/nvpmodel) | 4–8 |
| WP6 build automation/CI (deb fetch+sha256 verify, image assembly, reproducible build) | 3–6 |
| WP7 cuDNN/TensorRT strategy for CUDA 12.2 (test sbsa `libcudnn8 8.9.7+cuda12.2` on sm_72; keep 11.4 libs) | 1–3 |
| **Total to a maintainable image** | **14–29** |

(Display/Hyprland work is **not** included here; see `04-display-and-desktop.md`.)

---------------------------------------------------------------------------------------------------

## 6. Risks / blockers (ranked)

1. **Boot chain / UEFI state** (critical): retry counter not reset ⇒ slot A `0xFF` ⇒ forced recovery (ADR 0003 failure repeats); `kernel-dtb` partition vs `FDT` line; BOOTIMG fallback masks extlinux errors; any mistake can require re-flash via recovery. Mitigation: ship `nv-update-verifier.service` first, test with serial console (FT4232), keep a known-good extlinux entry, never run `nvidia-l4t-bootloader` or `nvidia-l4t-kernel` postinsts.
2. **Version lockstep + EOL**: kernel module ABI, `libnvrm_*`, `libcuda` compat and firmware must stay at R35.6.x; JetPack 5 is on its last releases (35.7.0 tag exists 2026-11-04). A kernel newer than 5.10 is not possible with NVIDIA's `nvgpu` (see peer `01-boot-newer-kernel`). systemd's planned floor is exactly 5.10 (v260) — new Arch rolling will outgrow this kernel.
3. **Display / Wayland acceleration**: `tegradc ... failed head enable` on this board, Hyprland needs DRM/KMS + GBM/EGL; `DRM_TEGRA` is off, display via `tegra-udrm` + NVIDIA EGL; no `simpledrm` in 5.10 (peer `04-display-and-desktop`).
4. **CUDA ceiling / toolchain**: 12.2 (arm64 repo) is the end of the line for sm_72 without hacks; Arch gcc 14/15 ≠ nvcc 12.2 (needs `gcc12`); cuDNN/TensorRT for 12.x lacks a Jetson-JP5 build (only sbsa 8.9/8.6; sm_72 coverage unverified); stock libs tied to 11.4 prevent a single-CUDA image.
5. **NVIDIA service scripts are Ubuntu-centric** (`dpkg`, `libegl-mesa0`, `gdm`, `nv-oem-config`): porting risk is medium but mechanical; `nvbootctrl` needs `libssl.so.1.1` (Arch has OpenSSL 3).
6. **`/dev/mem` and `STRICT_DEVMEM`**: stage-2 kernel must keep `DEVMEM=y` and `IO_STRICT_DEVMEM` unset or `nvbootctrl verify` silently fails (then risk 1 occurs 3–N boots later).
7. **Licensing/redistribution**: L4T debs are `LicenseRef-NvidiaProprietary` (see `nvidia-l4t-display-kernel` copyright header); cannot publish an image containing them — build scripts must fetch from NVIDIA at build time. Kernel is GPL (source drops are public).
8. **Kernel rebuild hazards**: modules built by NVIDIA won't load into a rebuilt kernel; gcc 9.3 container required; `nvethernetrm`/overlay layout; `MODULE_SIG` key persistence.
9. **initrd/mkinitcpio**: only needed for LUKS/btrfs-root; plain ext4 NVMe boot needs none; mkinitcpio hooks must not assume `ukify`/UEFI `bootctl` paths.
10. **Namespace/glibc surprises**: legacy `libpthread/libdl` stubs fine per glibc NEWS; `libnvdla_runtime` needs GLIBCXX_3.4.26 (fine with Arch libstdc++).

---------------------------------------------------------------------------------------------------

## 7. Recommended next experiment (zero boot-chain risk, ~1 day)

**"CUDA 12.2 on an Arch aarch64 rootfs in `systemd-nspawn`, stock kernel and stock host OS untouched":**

1. On the Mac (container) or a scratch dir, build `rootfs-arch/` from `http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz`; `pacman -S gcc12 libarchive zstd bc`.
2. Fetch 35.6.5 debs (`core`, `cuda`, `3d-core`, `firmware`, `tools`, `nvpmodel`, `nvfancontrol`) from `https://repo.download.nvidia.com/jetson/t194/pool/main/n/…`; extract with `bsdtar` into `rootfs-arch/`; write `/etc/ld.so.conf.d/nvidia-tegra.conf` (`/usr/lib/aarch64-linux-gnu/tegra`) and run `ldconfig -r rootfs-arch`.
3. Extract CUDA 12.2.2 + `cuda-compat-12-2` into `rootfs-arch/usr/local/cuda-12.2`.
4. Copy the rootfs to the board's scratch space (or a second NVMe/USB partition — **needs Main's approval; AGENTS.md forbids rootfs mutation without an ADR**) and run:
   `sudo systemd-nspawn -D rootfs-arch --bind=/dev/nvmap --bind=/dev/nvhost-ctrl --bind=/dev/nvhost-gpu --bind=/dev/nvhost-ctrl-gpu --bind=/dev/nvhost-as-gpu --bind=/dev/nvhost-prof-gpu --bind=/dev/nvhost-ctxsw-gpu --bind=/dev/nvhost-dbg-gpu --bind=/dev/nvhost-sched-gpu --bind=/dev/nvhost-tsg-gpu --bind=/dev/nvgpu --bind=/dev/host1x-fence --bind=/dev/l3cache  --bind=/sys/devices/soc0 --bind=/sys/module/tegra_fuse -- env LD_LIBRARY_PATH=/usr/local/cuda-12.2/compat:/usr/lib/aarch64-linux-gnu/tegra /usr/local/cuda-12.2/extras/demo_suite/deviceQuery`
   (`--bind` list is from the `/dev/*` strings measured in `libnvrm_gpu`, `libnvrm_mem`, `libnvrm_host1x`; adjust with `ls /dev/nvhost-* /dev/nvgpu* ` in the host).
5. Pass criteria: `deviceQuery` reports `Xavier` 7.2, `cuDriverGetVersion` 12020, then build/run llama.cpp with `-DCMAKE_CUDA_HOST_COMPILER=/usr/bin/g++-12 -DCMAKE_CUDA_ARCHITECTURES=72`.
6. If it passes, this *is* the Arch userland proof (glibc, ld.so, udev groups, gcc12) independent of the boot chain; only then run the stock-kernel boot experiment (WP4) with serial console attached.

---------------------------------------------------------------------------------------------------

## 8. Sources (all fetched/read in this session unless tagged `[INFERENCE]`)

- NVIDIA Jetson Linux R35.6.5: https://developer.nvidia.com/embedded/jetson-linux-r3565 ; sources bundle `https://developer.download.nvidia.com/embedded/L4T/r35_Release_v6.5/sources/public_sources.tbz2` (fetched, 198,362,256 B)
- NVIDIA docs R35.6.5: https://docs.nvidia.com/jetson/archives/r35.6.5/DeveloperGuide/SD/WorkingWithSources.html , …/SD/Kernel/KernelCustomization.html , …/SD/Bootloader/UEFI.html
- NVIDIA apt feeds (Packages indexes fetched, Release 2026-09-17): https://repo.download.nvidia.com/jetson/t194/dists/r35.6/main/binary-arm64/Packages.gz , https://repo.download.nvidia.com/jetson/common/dists/r35.6/main/binary-arm64/Packages.gz
- NVIDIA CUDA repos (fetched indexes): https://developer.download.nvidia.com/compute/cuda/repos/ubuntu2004/arm64/Packages.gz , https://developer.download.nvidia.com/compute/cuda/repos/ubuntu2004/sbsa/Packages.gz ; `cuda-compat-12-2_12.2.34086590-1_arm64.deb` (fetched & listed)
- edk2-nvidia (last commit 2026-10-29): https://github.com/NVIDIA/edk2-nvidia — `L4TLauncher.c`, `L4TRootfsValidation.c` (`r35.6.4`)
- OE4T meta-tegra (`master` 2026-11-05, `kirkstone` 2026-02-21): https://github.com/OE4T/meta-tegra ; kernel fork (2026-02-05): https://github.com/OE4T/linux-tegra-5.10
- jetpack-nixos (`master` 2026-11-10): https://github.com/anduril/jetpack-nixos
- RidgeRun kernel build: https://developer.ridgerun.com/wiki/index.php/NVIDIA_Jetson_Orin_NX/Jetpack_5.X/Kernel_Compile/Building
- glibc 2.34 NEWS: https://raw.githubusercontent.com/bminor/glibc/release/2.34/master/NEWS
- systemd NEWS (v259, "kernel ≥ 5.10 planned in v260"): https://raw.githubusercontent.com/systemd/systemd/main/NEWS
- Arch `cuda` PKGBUILD (12.1.1, gcc12 dep): https://github.com/archlinux/svntogit-community/tree/packages/cuda/trunk
- jetson-stats: https://github.com/rbonghi/jetson_stats
- Local: `~/l4t-work/bsp/Linux_for_Tegra` (R35.6.1: `apply_binaries.sh`, `nv_tegra/nv-apply-debs.sh`, `bootloader/extlinux.conf`, `p2972-0000.conf.common`, `tools/kernel_flash/flash_l4t_t194_nvme.xml`, `source_sync.sh`)
