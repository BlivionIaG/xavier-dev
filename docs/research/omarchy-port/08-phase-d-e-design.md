# 08 - Phase D/E design: permanent Arch rootfs, boot-file ownership, stage-2 kernel, test plan (2026-11-11)

Author: PhaseDDesign (read-only: nothing touched on the board or build-host). Inputs: 00, 05, 06, 07, ADR 0003/0005/0006,
`post-phase-c-20261111.txt`, `xavier_os/{kernel,packages/omarchy}`, plus sources read for this report (NVIDIA `edk2-nvidia` tag
`r35.6.1`, cloned and grepped; edk2-platforms `Features/Ext4Pkg`; systemd `NEWS`/`README` on `main`). `[INFERENCE]` = not observed or sourced.
ADR numbers: `scripts/hacks/stage_fsfix_initramfs.sh` already cites `0007-ext4-csum-seed-uefi.md` (file does not exist yet), so this report
assumes **0007 = csum-seed finding, 0008 = APP shrink / ARCH partition, 0009 = stage-2 kernel** (ADR 0005 had 0007/0008).

## 0. Recommendation in one screen

1. **Permanent layout:** shrink `APP` (ext4, stays the only thing UEFI reads) to ~96 GiB and add a **btrfs `ARCH` partition (p16, ~368 GiB)** for the Arch rootfs. Do it **from the Phase C USB Arch** (APP unmounted, Arch e2fsprogs 1.47.4 native), not with the shutdown-initramfs trick, in four small reversible gates D0-D3 (section 2.3). Option (b) is the *means* of option (a); (c) loop/dir-in-APP and (d) USB-forever are rejected (section 2.1).
2. **Boot-file ownership:** Arch `/boot` is just a directory on btrfs. `omarchy-jetson-boot` mounts `APP` **on demand** at `/boot/l4t`, copies Image/initramfs/DTB into `APP:/boot/omarchy/<flavor>/`, rewrites the marked extlinux block, `sync`s and **unmounts** (UEFI's ext4 driver cannot replay a journal, 1.2). Our own mkinitcpio initramfs carries `xusb.bin` and `btrfs`.
3. **Stage-2 kernel:** needs a **distinct release string** (`5.10.216-tegra-arch1`) and a rebuild; same-release module dirs collide and a different config changes modversion CRCs. This **overrides 00 E1 and `kernel/README.md` ("uname stays 5.10.216-tegra")**. Add `BTRFS_FS=y`, `OVERLAY_FS=y` (listed in 00 E1, absent from `fragments/arch.config`).
4. **Not decided by the kernel:** the systemd "older than 5.14" warning. CIP/own 5.10 builds do not change it; only a pin/gate policy does (section 3.4).
5. **Before any repartition: one read-only board audit** (task 1) because we do not yet know which `APP` UEFI opens (1.3).

## 1. Facts that change the plan

| # | Fact | Source | Consequence |
|---|---|---|---|
| 1.1 | NVIDIA's UEFI includes edk2-platforms **Ext4Pkg** (`Platform/NVIDIA/Jetson/Jetson.dsc.inc:25 !include Features/Ext4Pkg/Ext4.dsc.inc`); `grep -ri btrfs` over the whole tag finds nothing. | `edk2-nvidia` r35.6.1 | UEFI can read ext4 (and FAT via `Fat.inf`) only: kernel, initrd, FDT, extlinux must sit on ext4 `APP` or a FAT ESP. Confirms 05 1.2. |
| 1.2 | Ext4Dxe is **read-only, has no journal replay** (no `Journal.c`; `INCOMPAT_RECOVER` only forces read-only: `[ext4] Needs journal recovery, mounting read-only`). Allowed incompat set: `64bit dirdata flex_bg filetype extents largedir mmp recover` (+`csum_seed` only in current upstream; NVIDIA's older copy logs `Unsupported features 2000`, serial log in forum 344359). Compat flags are ignored (`orphan_file` harmless), unknown ro_compat -> read-only, `metadata_csum` OK. | `Ext4Dxe/Superblock.c` (edk2-platforms master); forum 344359 | An APP that is mounted rw and killed uncleanly (journal not checkpointed) can show UEFI **stale** `extlinux.conf`/Image. Write boot files, `sync`, **unmount**, check `needs_recovery` absent. Any `mke2fs`/`tune2fs` from a newer e2fsprogs must be re-checked against this set. |
| 1.3 | L4TLauncher opens the GPT partition named exactly `APP` (or `A_APP/B_APP/APP_a/APP_b`) among the **siblings of the device it was loaded from** (`FindPartitionInfo`, `PARSE_HANDLE_DATABASE_PARENTS`). It does not open other names. | `L4TLauncher.c` r35.6.1 | Keep the name `APP` on p1 and never create a second one; `ARCH` (4 chars) is safe. **Open:** the board has an eMMC `mmcblk0p1` (28 GB, stale APP copy) and an NVMe vfat p11; which one L4TLauncher boots from (hence which APP it reads) is not proven (Phase C fixed both). Task 1 decides it. |
| 1.4 | Menu keys are `'0'..'0'+N-1`, N <= **10** labels (`MAX_EXTLINUX_OPTIONS`). | `L4TLauncher.c:1364`, `.h:52` | Entry 1 = second label. Label budget: `primary, arch-usb, omarchy, omarchy-prev, omarchy-s2, omarchy-s2-prev` = 6, **4 left for snapshot entries**. |
| 1.5 | `.sig` files are checked only when `IsSecureBootEnabled()`; otherwise `OpenAndReadUntrustedFileToBuffer`. | `L4TLauncher.c:~975-1000` | Our unsigned stage-2 Image needs no `.sig` while Secure Boot is off (05 1.7; Phase C booted unsigned Arch files). Verify `SecureBoot-8be4df61-...` efivar = 0 before Phase E (task 1). |
| 1.6 | Stock `/boot/initrd` `/init` mounts only `root=` device/UUID/PARTUUID on `/mnt`, ignores subvolumes, then `exec chroot . /sbin/init 2`; it carries `xusb.bin` (`EXTRA_FIRMWARE=""`). Stock kernel `BTRFS_FS=m`, `OVERLAY_FS=m`, `BLK_DEV_LOOP=m`; NVMe/USB/ext4 built in. | 07 s1; `kernel/reports/board-proc-config.txt` | Btrfs root **requires our own initramfs** (module + subvol + firmware). No initramfs-free path exists for btrfs on the stock kernel. |
| 1.7 | `/dev/console` follows the **last** `console=` (`tty0`); stock cmdline lists `ttyTCU0` first. | Main's finding, post-phase-c cmdline | An initramfs/emergency shell would appear on the display, not on build-host's serial. Arch labels from Phase D put `console=ttyTCU0,115200n8` **last** (deliberate deviation from "only root= differs"). |
| 1.8 | Phase C boot: 9.9 s kernel + 20.0 s userspace; systemd 262.1 warns baseline; journal also shows `BPF LSM hook not enabled` and `unit configures an IP firewall, but the local system does not support BPF/cgroup firewalling`. | `post-phase-c-20261111.txt` | Latter is fixed by stage-2 `CGROUP_BPF=y`; BPF LSM needs `BTF` (not in fragment). |

## 2. Question 1 - where the Arch rootfs lives

### 2.1 Options

| Option | Verdict | Why |
|---|---|---|
| **(a) new NVMe btrfs `ARCH` + small `APP` as UEFI payload disk** | **Choose** | Snapshots/rollback (Omarchy's value), native NVMe speed, UEFI never sees btrfs, rollback labels stay on APP. Needs (b). |
| (b) shrink APP offline | Means for (a) | Do it with APP **unmounted** from the USB Arch (2.3); the live-root trick is the fallback (2.4). |
| (c) rootfs as directory/loop image inside APP | Reject; keep only as fallback if D4 (shrink) is refused | Needs our own initramfs anyway (subdir switch_root or `loop`+`btrfs` modules, both `=m`); stock `/init` cannot do either; loop-btrfs double-caches and double-journals; ext4 dir has no snapshots; one fs corruption kills both OSes (R10). |
| (d) USB/other SSD permanently | Reject | Flash key writes 3-9 MB/s (07 s3), bulk-only not UAS; a missing key = `rootwait` forever -> 5-min watchdog -> retry budget burns; costs a port. A UAS SSD would be acceptable only if hardware appears. Phase C state stays as the **fallback label**. |

Sizing [INFERENCE, `df` first]: disk 465.8 GiB, APP 464.5 GiB, ~56 GB used. Target `APP` 96 GiB (used + ~70 %, Ubuntu + `/boot/omarchy/*`), `ARCH` p16 = the rest (~368 GiB): subvolumes `@ @home @log @pkg @snapshots @docker @models` (`@models` and `@docker` `compress=no`, excluded from snapshots). `mkfs.btrfs` must be explicit about features (`-O extref,skinny-metadata,no-holes,free-space-tree`) and proven by a test mount on the 5.10 kernel before copying: newer btrfs-progs defaults can be unmountable by 5.10, the same class of trap as `metadata_csum_seed` [INFERENCE: defaults not checked]. Partition type `8300` (not the aarch64-root GUID; no gpt-auto surprises).

### 2.2 Why from the USB Arch, not the live Ubuntu root

On Ubuntu p1 is the mounted root, so the table cannot be re-read and the fs cannot be shrunk online (ext4 cannot shrink online). From `arch-usb` p1 is simply not mounted: all tools are interactive (human at serial), and `partx -u` works. The 11-11 shutdown-initramfs trick is unattended, serial-only and proven only for tune2fs/e2fsck.

### 2.3 Plan D0-D3 (each gate: serial capture, cold power-cycle first, one attempt per cycle, Ubuntu `primary` untouched as DEFAULT)

- **D0 - own initramfs on the existing USB rootfs.** mkinitcpio (zstd; `FILES=(/usr/lib/firmware/nvidia/tegra194/xusb.bin)` [INFERENCE: path in `l4t-firmware`]; `MODULES=(btrfs)`; no `autodetect`; hooks `base udev modconf block filesystems fsck`) staged by `omarchy-jetson-boot` into `APP:/boot/omarchy/stock/` with label `omarchy-usb`, ext4 root, otherwise cmdline as arch-usb (+ console order 1.7). Exit = Phase C result through our initramfs.
- **D1 - backup (point of no return guard).** From `arch-usb`: `sudo mount -o ro /dev/nvme0n1p1 /mnt/app; rsync -aHAXx --numeric-ids -e ssh /mnt/app/ builder@192.0.2.50:xavier-build/backup/app-<date>/` (~56 GB, ~15-30 min on GbE) then a `rsync -aHAXxn --checksum` dry run must list nothing; also `sfdisk -d` and `sgdisk --backup` of `/dev/nvme0n1`, `dumpe2fs -h` and `sgdisk -i 1` to the repo snapshot. Check `df` on build-host first; never touch build-host's own nvme. Restore path if all else fails: flash playbook + rsync back (hours; board is never bricked, RCM+build-host stay, 00 R13).
- **D2a - shrink APP only.** `sudo e2fsck -fn` (rc 0) -> `e2fsck -f` -> `resize2fs -p /dev/nvme0n1p1 96G` (filesystem **first**) -> `e2fsck -fn` -> `dumpe2fs -h`: features must be a subset of {has_journal ext_attr resize_inode dir_index filetype extent 64bit flex_bg sparse_super large_file huge_file dir_nlink extra_isize metadata_csum}; clear `orphan_file`/`metadata_csum_seed` with `tune2fs -O ^...` if present (Ubuntu's e2fsprogs 1.45.5 refuses fs with orphan_file, observed 11-11). Then the table, computed from the *measured* block count, with assertions (`END_BYTES >= fs_bytes + 1 MiB`, start unchanged): `sgdisk -i 1` (record start, type GUID, unique GUID, attributes) then `sgdisk -d 1 -n 1:<START>:<END> -t 1:<TYPE> -c 1:APP -u 1:<UNIQUE> /dev/nvme0n1`; `sgdisk -v`; `partx -u /dev/nvme0n1` (reboot if busy); `resize2fs /dev/nvme0n1p1` (grow into the 1 MiB slack, safe); `e2fsck -fn`. **Exit:** cold power-cycle, menu -> `primary`: Ubuntu boots, `df -h /` shows the new size, slot A `00000000`.
- **D2b - add ARCH.** `sgdisk -n 16:0:0 -t 16:8300 -c 16:ARCH`, `mkfs.btrfs -L ARCH -O ...`, subvolumes, test mount; purely additive.
- **D3 - move Arch.** `rsync -aHAXx` USB root -> `@`, fstab by UUID, `omarchy-jetson-boot update`, labels `omarchy`, `omarchy-prev`; boot once, then Gate D tests (section 4). `DEFAULT` flip only after >= 10 consecutive good boots, by a human (D8).

### 2.4 Fallback: shutdown-initramfs (only if the USB route is unavailable)

Extend `stage_fsfix_initramfs.sh`'s staging with `sgdisk`, `partx`, `resize2fs`, `mkfs.btrfs` (libs resolved with the Arch loader as it already does). It runs after systemd-shutdown unmounted the root (245 leaves it ro at `/oldroot`; the script `umount -R`, proven 11-11). Rules: two runs, never one: run 1 = fsck + resize2fs + fsck, reboot, verify Ubuntu boots; run 2 = sgdisk + `partx -u`. A `TEST=1` dry mode prints every computed number and writes nothing. All output to `/dev/ttyTCU0` (the audit trail is the build-host log). Because no human can react, any non-zero rc stops *before* the next destructive command and does not reboot-loop.

### 2.5 Data-loss analysis

| Risk | L | Mitigation |
|---|---|---|
| Power loss during `resize2fs` shrink | L | Verified backup (D1); run only when stable; `e2fsck -f` afterwards; worst case = restore. |
| Partition end below fs end / wrong start | L-M | End computed from measured blocks with assert; start/type/GUID/name/attrs read before and compared after (`sfdisk -d` diff = only size). Filesystem is always shrunk **before** the table. |
| UEFI no longer finds APP | L | Name stays `APP` (1.3); Ubuntu boot checked at D2a before adding ARCH. |
| Stale or unreadable APP for UEFI (journal, features) | M | Section 1.2 rules; verify step in the tool. |
| Both OSes on one NVMe with 89 unsafe shutdowns | L | SMART clean (hardware-nvme.md); btrfs scrub; tests include a deliberate idle hard power-off. |
| Unattended failure leaves board unbootable | M | Ubuntu DEFAULT; recovery: RCM + flash (docs/setup/flash-playbook.md), UEFI-menu repair (ADR 0003). |

## 3. Questions 2 and 3

### 3.1 Boot-file ownership: changes to `omarchy-jetson-boot` (design only; owner OmarchyLayer)

Today the tool assumes `/boot` is the UEFI partition. Its `PAYLOAD_DIR` vs `PAYLOAD_UEFI_PATH` split already models "different view" - the missing pieces:

1. **APP on demand.** New `boot.conf` keys `APP_PARTUUID` (the stable `0622fda8-...`), `APP_MOUNT=/boot/l4t`. `ensure_app()` mounts `/dev/disk/by-partuuid/...` rw `noatime` only if not mounted, refuses unless PARTLABEL is `APP`, fstype ext4 and features are inside the Ext4Dxe-safe set (no `metadata_csum_seed`, no `inline_data/ea_inode/encrypt/meta_bg/casefold`); trap EXIT runs `sync -f` then `umount` (only if we mounted). `EXTLINUX=/boot/l4t/boot/extlinux/extlinux.conf`, `PAYLOAD_DIR=/boot/l4t/boot/omarchy`, `PAYLOAD_UEFI_PATH=/boot/omarchy`. `load_conf` already refuses `/boot/efi` and `/efi`; `/boot/l4t` is allowed. `lifecycle update-takeover` must protect the new paths too.
2. **verify additions:** after unmount `dumpe2fs -h $APP` has no `needs_recovery` (1.2); APP feature check; label count <= 10; each label's files exist as UEFI will see them.
3. **btrfs root.** `cmdline` template gains `@ROOTFSTYPE@` and `@ROOTFLAGS@` (replaces the hard-coded `rootfstype=ext4`): `root=UUID=<btrfs> rootfstype=btrfs rootflags=subvol=@`, derived from `findmnt -no UUID,FSTYPE,FSROOT /`. Console order per 1.7.
4. **Flavors.** `pick_kernel` takes `sort -V | tail`, which would silently make `5.10.216-tegra-arch1` the default once both module dirs exist. Replace by an explicit map in `boot.conf` (`FLAVOR_stock_KERNEL=5.10.216-tegra`, `FLAVOR_s2_KERNEL=5.10.216-tegra-arch1`) and per-flavor payload dirs `/boot/omarchy/{stock,s2}/{Image,kernel.dtb,initramfs.img}(.prev)`, labels `omarchy`, `omarchy-prev`, `omarchy-s2`, `omarchy-s2-prev`.
5. **Snapshot entries** (`omarchy-snap-N`, max 3): UEFI cannot read inside btrfs, so each entry gets its **own copy** of kernel+initramfs from that snapshot (an old snapshot booted with a newer Image has mismatched modules). ~65 MB per entry; overlay (`btrfs-overlayfs` hook) so the snapshot boots rw. `omarchy-prev` alone is not a rollback after a kernel bump (pacman deletes the old module dir): the pre-transaction snapshot is.
6. **Hooks already in the package:** `95-omarchy-jetson-boot.hook` (PostTransaction; triggers on `usr/lib/modules/*/vmlinuz`, `usr/lib/initcpio/*`, dtbs) stays; a pre-transaction snapshot hook (snap-pac) must run before it. `00-omarchy-jetson-guard.hook` already accepts packages from `xavier-os`, so `linux-xavier-l4t*` pass; it gains the systemd gate (3.4).
7. **Retry-counter service.** `nv-update-verifier.service` (l4t-init, `nvbootctrl verify`, ran at 373 ms CPU in Phase C) stays enabled and `verify` already checks it. Add an `ExecStartPre` health probe (root writable, `/dev/nvhost-gpu` present, `systemctl is-system-running` not `maintenance`) so a half-booted Arch does not reset the budget [INFERENCE: trade-off: a broken-but-verified system boot-loops instead of locking out; with Ubuntu DEFAULT that is acceptable].
8. **initramfs build**: `/etc/mkinitcpio.d/linux-xavier-l4t{,-s2}.preset`, `/etc/mkinitcpio.conf.d/xavier.conf`: `COMPRESSION=zstd` (`RD_ZSTD=y`), `FILES` xusb.bin, `MODULES=(btrfs overlay)` (drop once `=y` in stage-2), no `autodetect` (image built on build-host/qemu would pick the wrong modules). mkinitcpio output stays in the btrfs `/boot`; the tool copies it.

### 3.2 Phase E: installing the stage-2 kernel

Artifacts (MANIFEST.md, build-host `~/xavier-build/kernel/out/`): `boot-5.10.216-tegra-arch1.tar` (`0fb50389...`), `modules-5.10.216-tegra-arch1.tar.zst` (`1e8ea02b...`), Image `52137c3f...`, modules signed by `~/xavier-build/kernel/keys/signing_key.pem` (cert embedded in the Image; `MODULE_SIG_FORCE` off; **back the key up**).

**Release/module consistency (new finding).** Both flavors report `5.10.216-tegra` and install to `/usr/lib/modules/5.10.216-tegra`: one Arch rootfs booted by two Images would load the wrong set. `CONFIG_PSI`/`CGROUP_BPF`/nftables change struct layouts, so with `MODVERSIONS=y` symbol CRCs very likely differ (`nvgpu` -> `nvmap` -> core) [INFERENCE until step 1]. Plan:
1. Offline proof (KernelBuild, no board): compare `modprobe --dump-modversions <stock nvgpu.ko>` against the stage-2 build's `Module.symvers`; list mismatches.
2. Rebuild with `LOCALVERSION=-tegra-arch1` (`kernel.release` `5.10.216-tegra-arch1`; modules relink; reuse the same signing key; 15-45 min [INFERENCE]) plus `BTRFS_FS=y`, `OVERLAY_FS=y`. Rename artifacts `...-s2`; update `check-config.sh` invariant `LOCALVERSION` to expect the suffix. NVIDIA userland does not read `uname -r` [INFERENCE: grep the l4t units for `uname` in the audit].
3. Packages `linux-xavier-l4t` (stock repack) and `linux-xavier-l4t-s2` (own pkgbase, presets) co-install; each label boots its own Image + initramfs, `uname -r` selects the module dir. Rejected: a boot-time bind-mount of `/usr/lib/modules` chosen by a cmdline token (hacky; breaks mkinitcpio/kmod assumptions).
4. Extract modules with `tar --zstd --keep-directory-symlink -xf ... -C <root>` (Arch has `/lib -> usr/lib`; default GNU tar may replace the symlink), then `depmod -a <release>` inside the rootfs.

**E0 test on the USB rootfs, one variable at a time:** (i) verify the tar sha256, `Image` has `MZ` at 0 and `ARM\x64` at 56 (`check_image` in the tool); (ii) copy `/boot/Image.stage2` onto APP (stock files untouched); (iii) add the block with the kernel as the only difference from `arch-usb`:
```
LABEL arch-usb-s2
      MENU LABEL Arch Linux ARM (USB key, stage-2 kernel)
      LINUX /boot/Image.stage2
      INITRD /boot/initrd
      APPEND <identical to arch-usb>
```
(`apply_extlinux_label.sh add` needs `--label/--linux` options, or hand-write between its own markers, atomically); (iv) cold cycle, spam the 0-based key for the third entry (`2`) until `EFI stub: Booting Linux Kernel` shows; expect `Linux version 5.10.216-tegra-arch1 (xavier-os@build-host)` then login; (v) checks: `uname -r`, `zcat /proc/config.gz | grep -E 'PSI|CGROUP_BPF|BTRFS_FS'`, `lsmod | grep -E 'nvgpu|nvmap'`, `deviceQuery`, llama-bench within 5 % of 151.2/9.07 tok/s (Phase C), `journalctl -b -p warning` count vs stock (the IP-firewall/BPF warnings must be gone), `nv-update-verifier` ok, slot A `00000000`; then x10. Rollback: remove the block, `rm /boot/Image.stage2`, delete the module dir; the stock labels were never touched. Failure (no login in 150 s): cold cycle, back to `primary`; no second blind attempt.

**E1 final layout:** `omarchy-s2` label from the flavor map (3.1.4) with its own initramfs; promoted to default only after parity + x10 + 7 days uptime [INFERENCE threshold].

### 3.3 CIP 5.10 merge (E2) versus staying (cost from 05 s4)

| | Stay on NVIDIA 5.10.216 + our fragment (E1) | CIP merge (E2) |
|---|---|---|
| Effort | E1: artifacts exist; remaining rebuild + packaging + boot tests ~2-4 pd [INFERENCE] | 3-8 pd first (merge `v5.10.272-cip79` or stable 217..272 into OE4T `l4t-r35.6.4-base` + nvgpu `l4t-r35.6.x`), ~1 pd per bump (05 4.2) |
| Evidence | Phase C ran the stock kernel | RidgeRun `5.10.254-cip72` on AGX Xavier, 32/32 tests, NVMe not in their matrix (05 4.2) |
| Security | CVE debt after 5.10 EOL (Dec 2026), e.g. the PTP permission fix is only in >= 5.10.249 (systemd NEWS 260) | CIP SLTS to 2031 |
| Systemd | 5.10 | still 5.10: **no change** to 3.4 |

Recommendation: E1 first; E2 only after Gate D, and RidgeRun only if DIY exceeds 8 pd (D6).

### 3.4 systemd 262 on 5.10: what degrades, pinning policy

`systemd` README: kernel < 5.14 = "recommended baseline" missed, taint `old-kernel`, "most likely still function, upstream support limited"; < 5.10 unsupported (README, NEWS 260 raised baseline 5.4 -> 5.10, recommended 5.7 -> 5.14, 6.6 for full functionality). Concrete 5.10 gaps (README table): `cgroup.kill` and `MOUNT_ATTR_NOSYMFOLLOW`/`quotactl_fd` (5.14) -> fallbacks; idmapped mounts (5.12) -> `systemd-nsresourced`/idmapped container mounts unavailable; fanotify FID on tmpfs (5.13) -> **udev 263 falls back to inotify and a later release makes fanotify mandatory** (NEWS 263 "in spe": that is the first hard break); `epoll_pwait2` (5.11) fallback; PSI -> `systemd-oomd` and `MemoryPressure*` need stage-2 `PSI=y` (stock lacks it); `IPAddressAllow/Deny`, device filters need `CGROUP_BPF` (the observed journald warning); `RestrictFileSystems=` needs BPF LSM (observed). Headless dev use (sshd, networkd, resolved, docker) works as Phase C showed (`systemctl --failed` empty).
Policy: (1) stay unpinned with stage-2 closing PSI/BPF warnings; (2) mirror every installed `systemd`/`systemd-libs` package into the private `[xavier-os]` repo (ALARM keeps no archive); (3) extend the existing guard hook with `Target = systemd`: before a major bump the guard compares a tested list (`/etc/omarchy-jetson/systemd-tested`) and aborts unless acknowledged, after reading NEWS for "kernel baseline"/"fanotify"; (4) if a release raises the **minimum** above 5.10 or makes fanotify mandatory: `IgnorePkg = systemd systemd-libs systemd-sysvcompat` at the last good version from our mirror (accepts Arch partial-upgrade risk; libsystemd soname is stable [INFERENCE]).

## 4. Question 4 - Gate C/D test plan

Common rules (07 s4, ADR 0003): serial reader running before anything (`sudo sh -c 'cat /dev/ttyUSB3 >> $LOG' &`, one reader); **cold power-cycle** = remove DC power >= 10 s (`poweroff` + button is not shown to clear the scratch retry count [INFERENCE]); `systemctl reboot` is a **warm reset** and spends one retry decrement, which `nvbootctrl verify` restores; after any boot that may not reach verify (new initramfs/kernel/rootfs) the next action is a cold cycle, and at most one such boot per cycle. Menu digit = 0-based position of the label (`grep -n '^LABEL' extlinux.conf`).

**Reboot loop x10 (build-host; `ARCH='ssh -o HostKeyAlias=xavier-arch user@192.0.2.11'`, key digit `K`):**
```bash
LOG=~/xavier-build/serial/gate-loop-$(date -u +%Y%m%dT%H%M%SZ).log        # the reader appends here
for i in $(seq 1 10); do
  off=$(stat -c %s "$LOG"); t0=$(date +%s)
  $ARCH 'sudo systemctl reboot' || true
  until tail -c +$((off+1)) "$LOG" | grep -qE 'Booting Linux Kernel|Starting L4T initial'; do
    printf '%s' "$K" | sudo tee /dev/ttyUSB3 >/dev/null; sleep 0.2; (( $(date +%s)-t0 < 150 )) || break; done
  until tail -c +$((off+1)) "$LOG" | grep -q 'login: '; do sleep 1; (( $(date +%s)-t0 < 150 )) || break; done
  t1=$(date +%s); sleep 5
  echo "iter $i login_s=$((t1-t0))"; $ARCH 'grep -m1 ^NAME= /etc/os-release; uname -r; findmnt -no SOURCE,FSTYPE /;
    xxd -p /sys/firmware/efi/efivars/RootfsStatusSlotA-781e084c-a330-417c-b678-38e696380cb9;
    systemctl is-system-running; systemctl --failed --no-legend | wc -l;
    journalctl -b -u nv-update-verifier -o cat --no-pager | tail -2; sudo dmesg -l err,crit,alert,emerg | wc -l; lsmod | grep -c nvgpu'
done
```
**Pass (all 10):** `login:` within **120 s** of the reboot command (Phase C baseline ~30 s userspace + firmware + 3 s menu); OS is Arch (a missed key lands in Ubuntu = fail, abort); `RootfsStatusSlotA` = `0700000000000000` after every boot (efivar attr + `00000000`); `nv-update-verifier` exited 0 this boot; 0 failed units; `is-system-running` = `running`; no `BUG|Oops|Call trace|EXT4-fs error|BTRFS (error|warning)|nvme.*timeout` in dmesg; `nvgpu` loaded. Record min/mean/max login time; any iteration > 2x mean is investigated.

**Gate C remaining (on USB):** the loop above; `deviceQuery` + llama-bench x3 (done once: pp512 151.22 / tg128 9.07); **drill A** reboot, menu -> `primary` (Ubuntu), slot A `00000000`; **drill B** on a non-default label point `INITRD` at a missing file, select it once, record what L4TLauncher does (expected: `Unable to boot via extlinux`, falls to the `kernel` partition path, L2 in 05 2.3 [INFERENCE]), restore with `extlinux.conf.xavier-prev-*`, cold cycle; **drill C (paper)** ADR 0003 UEFI-menu repair, not executed.

**Gate D additions:** D2a/D3 exit criteria in 2.3; `sudo e2fsck -fn /dev/nvme0n1p1` rc 0 from Arch, `sgdisk -v`; `dumpe2fs -h /dev/nvme0n1p1 | grep -E 'features|state|needs_recovery'` clean after every tool run; btrfs: `findmnt /` shows `subvol=/@`, `btrfs scrub start -B /` zero errors, `btrfs device stats /` zeros; `omarchy-jetson-boot status` all ok; loop x10 on btrfs; `omarchy-prev` boot once after a deliberate initramfs rebuild; **snapshot drill:** `snapper -c root create -d pre`, break (`sudo mv /usr/lib/modules/$(uname -r)/kernel/drivers/gpu/nvgpu /root/`), reboot, pick `omarchy-snap-N`, confirm nvgpu loads, `snapper rollback`, reboot into default; one deliberate idle hard power-off then scrub; benchmark within 5 %; Ubuntu `primary` boots once more at the end.

## 5. Risks (new or changed)

| # | Risk | L | I | Mitigation |
|---|---|---|---|---|
| N1 | Wrong APP assumed (eMMC vs NVMe) | M | H | Task 1 before D1 |
| N2 | UEFI reads stale/ro APP (no journal replay; newer-mkfs features) | M | H | 1.2 rules, unmount + `needs_recovery` check, feature whitelist in tool |
| N3 | Initramfs failure with Arch default burns 3 retries -> lockout (ADR 0003) | M | H | Ubuntu DEFAULT until x10 + human flip; serial-last console; cold cycle between failing attempts |
| N4 | btrfs default features unmountable on 5.10 | L-M | M | explicit `-O`, test mount on the same kernel |
| N5 | Stock and stage-2 modules mismatch | M | M | release suffix, CRC diff |
| N6 | `sort -V` picks stage-2 as default | M | M | explicit flavor map |
| N7 | 10-label ceiling | L | M | budget table 1.4; verify check |
| N8 | Old snapshot + new Image = missing modules | M | M | per-snapshot kernel copies |
| N9 | systemd release breaks on 5.10 | M | M | 3.4 gate + mirror |
| N10 | `ssh` host-key / DHCP changes confuse the loop | L | L | HostKeyAlias, MAC client-id (07) |

## 6. First 12 tasks (in order)

1. **Main (board, read-only, no reboot):** audit: `sudo sgdisk -p /dev/nvme0n1` + `sfdisk -d`, `sgdisk -i 1`; `dumpe2fs -h` of `nvme0n1p1` and `mmcblk0p1` (features, `needs_recovery`); `df`, size of `/mnt/llm-models`; ESP location: decode `BootCurrent`/`Boot0001` device path (HD partition number/GUID) and `mount -o ro /dev/nvme0n1p11`; `SecureBoot-*` efivar; to settle 1.3 put a distinguishing `MENU TITLE` on the eMMC copy for the next cold boot.
2. **Main:** finish Gate C: x10 loop + drills A/B on the USB rootfs (section 4), snapshots, record in report 07.
3. **Main:** write ADR 0007 (csum-seed, 1.1-1.3), ADR 0008 (layout, sizes, D4 approval, backup location) and fix ADR numbering; commit the fsfix script.
4. **KernelBuild:** modversions CRC diff (stock `nvgpu.ko` vs stage-2 `Module.symvers`); rebuild stage-2 with `-tegra-arch1`, `BTRFS_FS=y`, `OVERLAY_FS=y`; refresh MANIFEST; back up the signing key.
5. **OmarchyLayer:** implement 3.1 (APP on demand, feature guard, `needs_recovery` verify, rootfs/rootflags templates, flavor map, label budget) with `boot-fixture-test.sh` fixtures (no board).
6. **RootfsPackager:** `linux-xavier-l4t` and `-s2` PKGBUILDs, presets, `xavier.conf` mkinitcpio config, initramfs content test on build-host (`lsinitcpio -l`: xusb.bin, btrfs.ko), health probe for the verify unit.
7. **UsbPrep/Main:** D0 on the USB rootfs (own initramfs through label `omarchy-usb`).
8. **Main:** D1 backup + metadata + verification (2.3).
9. **Main (approval D4):** D2a shrink, Ubuntu boot check, then D2b ARCH + btrfs test mount.
10. **RootfsPackager + Main:** D3 copy, fstab, labels, boot once, x10, drills (section 4).
11. **OmarchyLayer:** snapper + snap-pac + snapshot labels, systemd guard + mirror, `xavier-update`; Gate D drills.
12. **KernelBuild + Main:** E0 on USB or btrfs (`arch-usb-s2`/`omarchy-s2`), parity + x10; then decide E2 (CIP) vs RidgeRun with the 3.3 numbers.

## 7. Decisions needed (user)

D4 shrink + sizes (96 GiB APP / ~368 GiB ARCH) and build-host backup path; D8 DEFAULT-flip policy (>= 10 good boots, human over serial); D6 CIP DIY vs RidgeRun; stage-2 release suffix (overrides 00 E1); console order change (1.7).

## Sources

`docs/research/omarchy-port/{00,05,06,07}`, ADR 0003/0005/0006, `docs/research/state-snapshots/post-phase-c-20261111.txt`, `docs/research/hardware-nvme.md`, `xavier_os/kernel/{README,MANIFEST}.md`, `xavier_os/kernel/fragments/arch.config`, `xavier_os/packages/omarchy/omarchy-jetson-platform/{omarchy-jetson-boot,boot.conf,cmdline,95-*.hook,00-*.hook,lifecycle}`, `scripts/hacks/stage_fsfix_initramfs.sh`, `scripts/post-install/grow_rootfs.sh`.
NVIDIA edk2-nvidia r35.6.1 <https://github.com/NVIDIA/edk2-nvidia/tree/r35.6.1> (`Silicon/NVIDIA/Application/L4TLauncher/L4TLauncher.c|.h`, `Platform/NVIDIA/Jetson/Jetson.dsc.inc`); edk2-platforms Ext4Dxe <https://github.com/tianocore/edk2-platforms/tree/master/Features/Ext4Pkg/Ext4Dxe> (`Superblock.c`, `Ext4Disk.h`); NVIDIA forum <https://forums.developer.nvidia.com/t/bsp-35-6-2-l4tlauncher-does-not-find-extlinux-conf/344359>; systemd `README` and `NEWS` (CHANGES WITH 260 and 263) <https://github.com/systemd/systemd>.
