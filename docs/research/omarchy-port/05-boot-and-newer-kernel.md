# 05 — Boot chain and newer-kernel strategy for an Omarchy-style OS on the AGX Xavier

Date of research: 2026-11-11. Author: PortBootNewerKernel (read-only research; nothing was run on the board, nothing in the repo besides this file was touched).
Scope: (A) how to boot an Arch-style userland on the Xavier safely, with stock Ubuntu always bootable; (B) what to do about Linux 5.10 reaching EOL in December 2026 while keeping CUDA on GV11B (sm_72).

Conventions: `[INFERENCE]` = derived by me from code/docs, not observed on the board and not stated by a source. Repo rules respected: no board mutation, no reboot, no flashing. Every command below that changes state is a *proposal* that needs an ADR and a human present at the serial console (`build-host`, FT4232 `ttyUSB3`, 115200).

---

## 0. TL;DR

**Boot (A).** Keep NVIDIA's signed chain (MB1/MB2/BPMP/UEFI) and the stock `L4TLauncher` completely untouched. Boot Arch by adding **extra `LABEL` stanzas to `/boot/extlinux/extlinux.conf`** on the existing `APP` partition (kernel, initrd and DTB are read from `APP`; the Arch rootfs itself may live on any partition that Linux can mount — USB SSD first, then a new btrfs partition on the NVMe). `ubuntu` stays `DEFAULT` until Arch is proven. Do **not** make Limine or systemd-boot the primary loader (Limine cannot read ext4, a third-party loader loses UEFI's dynamic `${cbootargs}`, `efibootmgr` does not work on Xavier, and Omarchy's `limine-install` fallback path would overwrite `\EFI\BOOT\BOOTAA64.efi` = L4TLauncher). An optional Phase 2 swaps to NVIDIA's documented **GRUB mode** to get boot counting and snapshot menus. NVIDIA rootfs A/B (`ROOTFS_AB=1`) needs a reflash and halves `APP`; defer it.

**Kernel (B).** Ranking for "keep CUDA on sm_72":
1. **CIP 5.10 SLTS merged into NVIDIA's R35 5.10 tree** (DIY, 3–8 person-days first time; or buy RidgeRun's ready-made one) — the only option with an existing, validated proof on *this* SoC (RidgeRun: 5.10.254-cip72 on AGX Xavier, 32/32 tests incl. CUDA bandwidthTest).
2. **Stay on 5.10.216/R35.6.5 or JetPack 5.1.8** — zero effort, accumulating CVE debt (the kernel we run predates 5.10.272, which carries a fix flagged as critical).
3. **Forward-port the NVIDIA GPU stack (nvgpu/nvmap/host1x) to a mainline LTS (6.12/6.18)** — research project, 40–120+ person-days, only proven for Orin (GA10B), not Xavier.
4. **JP6 5.15 sources on Xavier** — dominated: NVIDIA does not support Xavier on JP6, and 5.15 reaches EOL the *same month* as 5.10.
5. **Mainline + nouveau GV11B** — dead end: no GV11B in nouveau, no firmware, and no CUDA anyway. Mainline *without* GPU is only useful as a headless/CPU test kernel.

**Smallest safe experiment**: §9 — read-only audit of partitions/UEFI variables on the board, then an `arch-usb` extlinux label that boots an Arch ARM rootfs from a USB stick using the *stock* kernel, initrd and DTB (default label unchanged, nothing but one added stanza written to the board).

---

## 1. Findings — Part A: boot

### 1.1 The boot chain we have (and must not break)

| Stage | Where | Mutable by us? | Source |
|---|---|---|---|
| BootROM → MB1 → MB2 → BPMP/SPE/TOS firmware | eMMC boot partitions (AGX Xavier keeps boot firmware and `esp` on internal eMMC, and requires it there) | No (signed, flash-only) | [Flashing support, r35.6.5](https://docs.nvidia.com/jetson/archives/r35.6.5/DeveloperGuide/SD/FlashingSupport.html) |
| UEFI (edk2-nvidia) incl. DTB selection/overlays, `cbootargs` assembly | same | No | [edk2-nvidia r35.6.1](https://github.com/NVIDIA/edk2-nvidia/tree/r35.6.1) (the `r35.6.5` tag was not found on GitHub; r35.6.0/r35.6.1 exist, so behaviour below is from r35.6.1 and may differ slightly from the board's R35.6.5) |
| `L4TLauncher.efi` (`\EFI\BOOT\BOOTAA64.efi` on the eMMC ESP) | eMMC ESP | **Not touched** | `Silicon/NVIDIA/Application/L4TLauncher/L4TLauncher.c` @ r35.6.1 |
| `extlinux.conf`, kernel `Image`, `initrd`, DTB | `APP` = `/dev/nvme0n1p1` (ext4, 458 GB) at `/boot/…` | **Yes — this is our lever** | AGENTS.md §0.0; ADR 0003 |
| UEFI variable store | eMMC `mmcblk0p39` (`uefi_variables`) and runtime-variable files on the eMMC ESP (`EFI/NVDA/Variables/<Name>-781e084c-a330-417c-b678-38e696380cb9`) | Only via the recovery/UEFI-menu paths in ADR 0003 | [NVIDIA forum 250254](https://forums.developer.nvidia.com/t/setting-uefi-variables-using-the-defaultvariabledxe-only-works-if-esp-is-on-emmc-but-not-on-an-nvme-drive/250254) (2023: runtime variables supported only with an eMMC ESP) |

`BootOrderNvme.dtbo` (our flash) pins `DefaultBootPriority = "nvme"` (locked). The stock default is `usb,nvme,emmc,sd,ufs`, so **"plug a rescue USB and it boots first" does NOT work on this board**; a USB rescue medium must be chosen from the UEFI Boot Manager over serial (ADR 0003 context; `alternative-os.md`).

### 1.2 L4TLauncher decision logic (r35.6.1 source)

Boot mode is the UEFI variable `L4TDefaultBootMode` (our board: `1`, direct/extlinux — the default in `L4TConfiguration.dts`). Documented values: 0 = GRUB, 1 = extlinux/direct, 2 = `boot.img` from the `kernel` partition, 3 = recovery ([UEFI adaptation r35.6.5](https://docs.nvidia.com/jetson/archives/r35.6.5/DeveloperGuide/SD/Bootloader/UEFI.html)). An EFI load-option string can force `bootmode=direct|grub|bootimg|recovery` and `bootchain=0|1` (`L4TLauncher.h`).

```mermaid
flowchart TD
    A[UEFI loads L4TLauncher from eMMC ESP] --> B[ValidateRootfsStatus<br/>decrement slot-A retry count]
    B -->|count exhausted -> SlotA=UNBOOTABLE persisted| R[Recovery kernel<br/>serial UEFI menu needed]
    B -->|ok| C{L4TDefaultBootMode}
    C -->|1 direct/extlinux| D[Read APP:/boot/extlinux/extlinux.conf]
    C -->|0 GRUB| G[LoadImage EFI/BOOT/grubaa64.efi<br/>write EFI/BOOT/boot.cfg with cbootargs]
    C -->|2 bootimg| K[kernel + kernel-dtb partitions]
    D --> M[Menu: TIMEOUT/10 s, keypress 0..N over serial]
    M --> L[gBS->LoadImage LINUX = any EFI PE<br/>kernel EFI stub, UKI or GRUB]
    D -->|parse/load fails| K
    G -->|LoadImage or UpdateBootConfig fails| D
    G -->|StartImage returns error| X[no fallback: boot fails]
    L --> W[5 min UEFI watchdog armed, StartImage]
    G --> W
    K -->|fails and rootfs valid| Z[ResetCold]
```

Facts behind the diagram (all from `L4TLauncher.c`, `L4TRootfsValidation.c`, `L4TConfiguration.dts` at tag r35.6.1: <https://github.com/NVIDIA/edk2-nvidia/tree/r35.6.1>):

- **Rootfs lookup**: partition named `APP` (`APP_b` for slot B) among GPT siblings of the device L4TLauncher runs from; `extlinux.conf` is read from `boot\extlinux\extlinux.conf` *on that partition*. UEFI has an ext4 driver but **no btrfs driver** → kernel, initrd and FDT must sit on `APP` (ext4) or on a FAT ESP. [Partition lookup and file reading read directly from the source; btrfs absence: no btrfs DXE in the tree — `[INFERENCE]` from the absence of a driver in the repo listing.]
- **extlinux keys handled**: `LINUX`, `INITRD`, `FDT`, `APPEND`, `DEFAULT`, `TIMEOUT`, `MENU`. Menu title "L4T boot options", shown on serial; waits `TIMEOUT/10` seconds for a keypress. `LINUX` goes through `gBS->LoadImage`, so *any* arm64 EFI PE binary works (Image with EFI stub, UKI, GRUB).
- **Watchdog**: 5-minute UEFI watchdog is armed before `StartImage` on both extlinux and GRUB paths → a hung kernel eventually triggers a reset.
- **Retry counter (ADR 0003 mechanics)**: `RootfsRedundancyLevel=0` (BOOT_ONLY), `RootfsRetryCountMax=3`. `ValidateRootfsStatus` runs on **every** L4TLauncher invocation, decrements the count held in a scratch register that survives warm reset but not power cycle; at 0 it persists `RootfsStatusSlotA=UNBOOTABLE` and boots recovery. `nv-l4t-bootloader-config.service` (→ `nvbootctrl verify`) resets it on each good boot. Consequences for us:
  - Any Arch image **must run the same verify step** (`nvbootctrl verify`, binary from the L4T `nvidia-l4t-*` debs `[INFERENCE: exact package — check with dpkg -S $(which nvbootctrl) on Ubuntu]`) or three warm resets will make the board unbootable (exactly the 0xFF incident).
  - If a stage-2 loader chain-loads L4TLauncher again, that costs **one more decrement per boot** `[INFERENCE from code reading; not run]`.
- **cbootargs**: `${cbootargs}` is computed by UEFI (platform args, carveouts, profiler values) and substituted by L4TLauncher into `APPEND` in extlinux mode and exported as `set cbootargs=…` in `EFI\BOOT\boot.cfg` in GRUB mode. A third-party loader started outside L4TLauncher never sees it. Verify what the board actually passes: `cat /proc/cmdline`.

### 1.3 DTB handling

- Selection order (UEFI doc + `DxeDtPlatformDtbKernelLoaderLib.c` @ r35.6.1): (1) `FDT` key in the extlinux label; (2) DTB in the `kernel-dtb` partition; (3) UEFI's own DTB. Overlays are applied by UEFI per board config (`ids`, `odm-data`, `fuse-info`, `sw-modules`), and the final DTB is installed in the EFI configuration table, so **any EFI binary UEFI starts inherits it**.
- Stock label uses `FDT /boot/dtb/kernel_tegra194-p2888-0001-p2822-0000.dtb` (pattern also shown in RidgeRun's install page: <https://developer.ridgerun.com/wiki/index.php/NVIDIA_Jetson_Xavier_Long-Term_Kernel_Support/Build_and_Installation_Instructions/Installation_Instructions>).
- `EqosDeviceDxe` patches the MAC address into the config-table DTB. If an `FDT` file overrides it (e.g. a mainline `tegra194-p2972-0000.dtb`), the NIC may come up with a random MAC `[INFERENCE]`.
- A 2020 mainline boot of this exact board needed `DTB_FILE=tegra194-p2972-0000.dtb` flashed into `kernel-dtb` (CBoot era) ([anastas.io](https://anastas.io/embedded/linux/2020/06/01/mainline-linux-xavier.html)); with UEFI R35 the `FDT` key replaces that reflash `[INFERENCE]`.
- systemd-stub (UKI) can embed `.dtb`/`.dtbauto` sections that replace the DTB in the config table ([systemd-stub(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd-stub.html)).

### 1.4 Can UEFI chain systemd-boot / Limine / GRUB?

| Loader | Works on Xavier? | Evidence / caveat |
|---|---|---|
| **GRUB-EFI arm64** via `L4TDefaultBootMode=0` | **Yes, documented by NVIDIA.** `grub-efi-arm64-bin`, `grub-install --target=arm64-efi --efi-directory=/opt/nvidia/esp --bootloader-id=Ubuntu`; back up `EFI/BOOT/BOOTAA64.efi` as `Backup_BOOTAA64.efi`; `/etc/grub.d/40_custom` uses `linux /boot/Image ${CMD_LINE}`; `cbootargs` arrives via `boot.cfg`. | [UEFI adaptation r35.6.5](https://docs.nvidia.com/jetson/archives/r35.6.5/DeveloperGuide/SD/Bootloader/UEFI.html). Requires changing `L4TDefaultBootMode` (UEFI variable → ADR) and writing to the ESP (eMMC). |
| **UKI / EFI-stub kernel as `LINUX`** | **Yes, mechanically.** L4TLauncher `LoadImage`s whatever `LINUX` names. systemd-stub accepts a command line passed as load options *unless* Secure Boot is enabled and the UKI has `.cmdline`, so with Secure Boot off the `${cbootargs}`+`root=…` string from `APPEND` overrides the embedded one ([systemd-stub(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd-stub.html)). Whether L4TLauncher hands `APPEND` over as LoadOptions to a non-kernel PE is `[INFERENCE]` — test. | `ukify`/`mkinitcpio -U` on aarch64 use `/usr/lib/systemd/boot/efi/linuxaa64.efi.stub`. |
| **systemd-boot** (`systemd-bootaa64.efi`) as stage 2 | Technically loadable as `LINUX`; boot counting works ([AUTOMATIC_BOOT_ASSESSMENT](https://systemd.io/AUTOMATIC_BOOT_ASSESSMENT/), `+N` suffix, `systemd-bless-boot`). But needs the ESP-with-BLS layout and an ESP it can write; our only writable FAT ESP is eMMC; `bootctl install` would try efivars/`efibootmgr` paths that don't work here. `[INFERENCE]` | Not recommended as *primary*. |
| **Limine** (Omarchy's choice) | **Only as a chain-loaded stage-2, and awkward.** Limine supports aarch64 UEFI but reads only FAT12/16/32 and ISO9660; protocols `linux` (with `dtb_path`) and `efi` (chainload, takes `cmdline`) ([limine README](https://github.com/limine-bootloader/limine)). Kernel/initrd would have to live on a FAT partition, and Omarchy's `limine-snapper-sync` expects `/boot` = ESP. | `limine-install` with `ENABLE_LIMINE_FALLBACK=yes` writes `\EFI\BOOT\BOOTAA64.efi` — **that is L4TLauncher's path** → would replace it and bypass UEFI-side rootfs validation / cbootargs. Must be disabled. |
| **NVIDIA experimental mainline UEFI/ACPI firmware** | Rejected. v1.1.0 (L4T 32.4.4 base, 2021), mainline-only, replaces boot firmware (reflash), no GOP, no runtime `SetVariable`/`SetTime` on AGX Xavier, PCIe/NVMe off by default in ACPI. | [NVIDIA readme](https://developer.nvidia.com/downloads/nvidia-uefiacpi-experimental-firmware-jetson-agx-xavier-and-jetson-xavier-nx-uefi-readme). Stale, breaks the CUDA kernel stack. |

### 1.5 Omarchy's own boot stack (what we are porting from)

From `basecamp/omarchy` `install/login/limine-snapper.sh`: Limine config at `/boot/limine.conf`, ESP mounted at `/boot` (FAT); packages `limine-snapper-sync` and `limine-mkinitcpio-hook`; `/etc/default/limine` sets `ENABLE_UKI` and `ENABLE_LIMINE_FALLBACK`; mkinitcpio hooks `base udev plymouth keyboard autodetect microcode modconf kms keymap consolefont block encrypt filesystems fsck btrfs-overlayfs`; Snapper config for `/` only; `efibootmgr` calls are best-effort; pacman hooks `80-limine-efi-deploy.hook`, `90-mkinitcpio-install.hook` (<https://github.com/basecamp/omarchy>). The valuable *behaviours* are: UKI per kernel, btrfs snapshot rollback entries in the boot menu, `/boot` kept consistent by pacman hooks. All three can be reproduced with extlinux/GRUB (below); only the Limine binary itself must go.

### 1.6 A/B rootfs (NVIDIA's own mechanism)

`ROOTFS_AB=1 ROOTFS_RETRY_COUNT_MAX=3 ./flash.sh …` creates `APP`/`APP_b`, links slot B to boot chain B, fails over after 3 failed boots, falls to recovery when both slots are unbootable; `nvbootctrl -t rootfs set-active-boot-slot 1` switches; use UUIDs in `root=`; `ROOTFSSIZE` is halved per slot ([Rootfs doc r35.6.5](https://docs.nvidia.com/jetson/archives/r35.6.5/DeveloperGuide/SD/RootFileSystem.html)). It also needs the locked `RootfsRedundancyLevel` variable set through a DTBO at flash time. This is a *whole-rootfs* A/B (Ubuntu in A, Arch in B would work in principle) but costs a full reflash, a halved partition and a larger blast radius → **deferred** (see §3).

### 1.7 Secure Boot

Boot chain uses NVIDIA's test key (RidgeRun's Xavier boot log: "WARNING: Test Key is used"; <https://developer.ridgerun.com/wiki/index.php/NVIDIA_Jetson_Xavier_Long-Term_Kernel_Support>) and `IsSecureBootEnabled` is false → unsigned EFI apps (GRUB, UKI, Limine) load. Do **not** burn fuses (irreversible) ([Secure Boot doc](https://docs.nvidia.com/jetson/archives/r35.4.1/DeveloperGuide/text/SD/Security/SecureBoot.html)). Omarchy's optional Secure-Boot/sbctl step is out of scope.

---

## 2. Recommended boot design — "L4T-anchored dual boot"

### 2.1 Design principles / invariants

1. **Nothing in the signed chain, ESP, UEFI variables or `L4TDefaultBootMode` changes in Phases 0–1.** Only files on `APP` and a new partition change.
2. Stock Ubuntu entry `primary` (renamed label `ubuntu` is optional) stays byte-for-byte available; Arch is *additional*.
3. Arch's kernel/initrd/DTB live under `APP:/boot/arch/…` (ext4, readable by UEFI). The Arch rootfs lives elsewhere (USB SSD → new NVMe btrfs partition), so UEFI never needs a btrfs driver.
4. `extlinux.conf` is rewritten **atomically** (temp file → `sync` → `mv`) by exactly one tool (`xavier-l4t-boot`), with a marked block `# BEGIN xavier-arch … # END xavier-arch`, and keeps `arch-prev` + `ubuntu`.
5. Every Arch boot path runs `nvbootctrl verify` (systemd unit) once the system is demonstrably healthy.
6. `DEFAULT` flips to Arch only after N consecutive good boots, by a human, over serial.

### 2.2 Layout

```
eMMC (untouched)          NVMe KIOXIA 500 GB (GPT; names verified by audit first)
  MB1/MB2/BPMP/UEFI        p1  APP   ext4  (shrunk in Phase 1 to ~64–100 GB; hosts Ubuntu AND /boot/arch + extlinux.conf)
  ESP: L4TLauncher         pN  ARCH  btrfs (@, @home, @snapshots, @log …)  <- Arch rootfs (Phase 1)
  uefi_variables           (Phase 0: Arch rootfs on a USB SSD/stick instead of pN)
```

Phase 0 needs no repartition. Phase 1 needs one offline shrink of the 458 GB ext4 `APP` (backup first, e.g. `dd`/`rsync` to build-host) — treat it as the single risky step and gate it behind an ADR.

### 2.3 Boot flow and rollback ladder

```mermaid
flowchart LR
    P[Power on] --> U[UEFI + L4TLauncher<br/>unchanged]
    U --> X{extlinux menu on serial<br/>TIMEOUT 30 = 3 s}
    X -->|default| UB[ubuntu: stock Image+initrd+FDT<br/>root=/dev/nvme0n1p1]
    X -->|key 1| AR[arch: /boot/arch/Image-tegra + initramfs<br/>root=UUID=ARCH btrfs subvol=@]
    X -->|key 2| AP[arch-prev: previous kernel+initrd<br/>same rootfs]
    X -->|key 3| AS[arch-snap: snapshot subvol<br/>e.g. @snapshots/N/snapshot]
    AR --> V[arch boots to multi-user.target]
    V --> NV[xavier-nvbootctrl-verify.service<br/>nvbootctrl verify -> resets retry count]
    UB --> NV2[nv-l4t-bootloader-config.service<br/>unchanged]
```

| Level | Failure | How you recover | Needs flashing? | Needs serial? |
|---|---|---|---|---|
| L0 | Arch rootfs broken, kernel starts | Reboot; pick `ubuntu` (or `arch-prev` / `arch-snap`) in the 3-second menu; or `DEFAULT ubuntu` (still the default in phases 0–1) | No | Only to pick a non-default |
| L1 | New Arch kernel/initrd bad | `arch-prev` label (previous generation kept by the hook) | No | Yes if Arch is default |
| L2 | Bad `extlinux.conf` (syntax, missing file) | L4TLauncher falls back to `kernel`/`kernel-dtb` partitions (BOOTIMG mode) `[INFERENCE: those partitions are populated and bootable on this board — verify read-only]`; else `ResetCold` | No | No |
| L3 | Hang/panic before userspace or Arch never runs `nvbootctrl verify` | 5-minute watchdog → reset; after 3 warm resets slot A = UNBOOTABLE → recovery kernel. **A cold power-cycle clears the scratch count** (ADR 0003). Fix: serial UEFI menu → ESC → Device Manager → NVIDIA Configuration → L4T Configuration → *OS chain A status = Normal*, *L4T Boot Mode = ExtLinux* (or from the recovery shell write `RootfsStatusSlotA` via efivarfs) | No | **Yes** |
| L4 | Stage-2 loader (Phase 2 GRUB) present but crashes | L4TLauncher has no fallback when `StartImage(grub)` returns an error → UEFI menu → boot a rescue USB from the Boot Manager, restore `Backup_BOOTAA64.efi`/set `L4TDefaultBootMode` back | No | **Yes** (and a pre-tested rescue USB — gate for Phase 2) |
| L5 | Everything lost | RCM + `flash.sh` from build-host per `docs/setup/flash-playbook.md` | Yes | Yes |

**Guarantee, stated precisely**: in Phases 0 and 1, any failure of Arch userland, kernel, initrd or rootfs is recoverable to Ubuntu *without recovery mode/flashing* (L0–L3); L3 needs the serial console and, if three warm resets happened, the UEFI-menu fix from ADR 0003. What is **not** guaranteed: a corrupted `APP` filesystem (shared `/boot`) — hence snapshot/backup of `APP` before Phase 1, and Arch never writes anything on `APP` except under `/boot/arch/` and the marked block in `extlinux.conf`.

Hazard to check: Ubuntu-side apt upgrades (`nvidia-l4t-init`, `nvidia-l4t-kernel`, `nvidia-l4t-bootloader`) may rewrite `/boot/extlinux/extlinux.conf`, `/boot/Image` and — for `nvidia-l4t-bootloader` — stage a UEFI *capsule update* ([update mechanism docs](https://docs.nvidia.com/jetson/archives/r35.6.5/DeveloperGuide/SD/SoftwarePackagesAndTheUpdateMechanism.html)). `[INFERENCE]` Keep `apt-mark hold nvidia-l4t-bootloader nvidia-l4t-kernel nvidia-l4t-init` on Ubuntu and have `xavier-l4t-boot check` re-assert the marked block at Arch boot. Moving to JetPack 5.1.8 changes this, ADR first.

### 2.4 Phase 2 (optional): GRUB mode for boot counting and snapshot menus

`L4TDefaultBootMode=0`, `grubaa64.efi` on the eMMC ESP, `grub.cfg` reading ext4/btrfs (GRUB has a btrfs driver), `grub-btrfs` for snapshot entries, `grub-reboot`/`save_env` for one-shot trials. Boot counting must account for the retry budget: with `RootfsRetryCountMax=3` and L4TLauncher's decrement per run, keep tries ≤ 2 and never chain-load L4TLauncher from GRUB (that doubles the decrement `[INFERENCE]`). Gates: rescue USB tested (L4 row), ADR for `L4TDefaultBootMode`, ESP backup of `EFI/BOOT/BOOTAA64.efi`. This phase buys only boot counting; evaluate after Phase 1 whether extlinux + serial menu is enough.

### 2.5 Keeping kernel + initrd current (pacman / mkinitcpio)

Package `linux-xavier-l4t` (our PKGBUILD; repack NVIDIA's `nvidia-l4t-kernel`/`-dtbs`/`-headers` debs, or later our CIP build; precedent: [scaredyfish/arch-linux-jetson-nano](https://github.com/scaredyfish/arch-linux-jetson-nano), PKGBUILDs for `nvidia-l4t-core/-tools/-init/-firmware/-kernel`, last pushed 2023-01-15, Nano-era, 11 stars — pattern only):

```
/usr/lib/modules/5.10.216-tegra/{vmlinuz (=arm64 Image), modules.*, kernel/…, build -> headers}
/usr/lib/modules/5.10.216-tegra/pkgbase            # contains: linux-xavier-l4t
/usr/share/dtbs/tegra194-p2888-0001-p2822-0000.dtb # or kernel_tegra194-…dtb as in stock
/etc/mkinitcpio.d/linux-xavier-l4t.preset
```

Preset (`default_image` under the bind-mounted `/boot`, which is `APP:/boot/arch`):

```
ALL_config="/etc/mkinitcpio.conf"
ALL_kver="/boot/vmlinuz-linux-xavier-l4t"
PRESETS=('default')
default_image="/boot/initramfs-linux-xavier-l4t.img"
```

`/etc/fstab` on Arch: `UUID=<APP> /mnt/l4t ext4 noatime 0 2` and `/mnt/l4t/boot/arch /boot none bind 0 0`. Arch's stock `90-mkinitcpio-install.hook` copies `vmlinuz` to `/boot/vmlinuz-<pkgbase>` and builds the initramfs; ours adds the extlinux step:

```
# /usr/share/libalpm/hooks/95-xavier-l4t-boot.hook
[Trigger]
Operation = Install
Operation = Upgrade
Operation = Remove
Type = Path
Target = usr/lib/modules/*/vmlinuz
Target = usr/lib/initcpio/*
[Action]
Description = Regenerating L4TLauncher extlinux entries (xavier-l4t-boot)
When = PostTransaction
Depends = mkinitcpio
Exec = /usr/bin/xavier-l4t-boot update
```

`xavier-l4t-boot update` (shell, ~80 lines `[INFERENCE: effort]`): (1) rotate `Image-tegra` → `Image-tegra.prev`, `initramfs…img` → `….prev`; (2) render `LABEL arch` / `LABEL arch-prev` with `FDT`, `INITRD`, `APPEND ${cbootargs} root=UUID=… rootflags=subvol=@ rw rootwait console=ttyTCU0,115200 …` — **copy the real stock APPEND from `/proc/cmdline` of the Ubuntu boot, change only `root=`**; (3) keep Ubuntu's `primary` stanza verbatim; (4) write to `extlinux.conf.new`, `sync`, `mv`; (5) refuse to run if the kernel/initrd files it names are missing or zero-length.

Initramfs requirements (NVIDIA/R35 specifics): in R35.6.4's `arch/arm64/configs/defconfig` (NVIDIA tree mirrored by [OE4T/linux-tegra-5.10 `l4t-r35.6.4-base`](https://github.com/OE4T/linux-tegra-5.10/blob/l4t-r35.6.4-base/arch/arm64/configs/defconfig)) `CONFIG_BLK_DEV_NVME=y`, `CONFIG_VFAT_FS=y`, `CONFIG_USB_XHCI_TEGRA=y`, `CONFIG_MMC_SDHCI_TEGRA=y`, `CONFIG_DM_CRYPT=y`, but **`CONFIG_BTRFS_FS=m`, `CONFIG_OVERLAY_FS=m`, `CONFIG_BLK_DEV_LOOP=m`**. So an Arch btrfs root needs `MODULES=(btrfs)` (and `overlay` for Omarchy's `btrfs-overlayfs` hook) in `mkinitcpio.conf`, or our own kernel build flips them to `=y`. Also check on the board (`zcat /proc/config.gz`) where `pcie-tegra194`, `phy-tegra194-p2u`, `uas`/`usb_storage` land (built-in vs module); the stock Ubuntu initrd's content (`lsinitramfs /boot/initrd`) is the reference for what NVMe-at-boot needs `[INFERENCE]`. USB-boot (Phase 0) additionally needs `usb_storage`/`uas` and, if xhci is loaded from the initrd, the Tegra USB firmware (linux-firmware ships `nvidia/tegra194/xusb.bin`; [WHENCE](https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/tree/WHENCE)). Use the `block`+`filesystems` hooks, not `autodetect`, for the first image (autodetect drops modules for hardware not present when the image is built, e.g. the USB stick).

Also required in Arch userland: `xavier-nvbootctrl-verify.service` (`After=multi-user.target`, `ExecStart=/usr/sbin/nvbootctrl verify`, `Type=oneshot`) mirroring `nv-l4t-bootloader-config`; **never** install/upgrade the NVIDIA bootloader/capsule packages from Arch.

UKI variant (closer to Omarchy): `mkinitcpio -U` with `/etc/mkinitcpio.d/*.preset` `default_uki="/boot/arch/arch-linux.efi"` and extlinux `LINUX /boot/arch/arch-linux.efi`; leaves `.cmdline` empty so `APPEND` can supply `${cbootargs}`. Worth a one-boot test (§9) but not required.

---

## 3. Boot options compared

| # | Option | Rollback without recovery mode | Reflash/UEFI-var change | Keeps `cbootargs` | Effort (person-days) | Verdict |
|---|---|---|---|---|---|---|
| B0 | Extra extlinux labels, Arch rootfs on USB (stock kernel) | Yes (L0–L3) | None | Yes | 1–2 | **Do first** |
| B1 | Extra extlinux labels, Arch rootfs on NVMe btrfs, `linux-xavier-l4t` + hooks + verify unit | Yes (L0–L3) | None; one offline partition shrink | Yes | 4–8 | **Target design** |
| B2 | GRUB mode (`L4TDefaultBootMode=0`) with boot counting/grub-btrfs | Partial (L4 needs serial+USB) | UEFI var + ESP file | Via `boot.cfg` | 3–6 (+1 for rescue USB) | Optional, later |
| B3 | NVIDIA rootfs A/B (`ROOTFS_AB=1`) | Yes, automatic after 3 fails | **Full reflash**, halves `APP` | Yes | 3–5 + high risk | Defer |
| B4 | Limine/systemd-boot primary (Omarchy as-is) | Menu-based | Overwrites L4TLauncher path / efibootmgr unusable | No | 5–10, high risk | Reject |
| B5 | NVIDIA experimental mainline UEFI/ACPI firmware | n/a | Replaces firmware | n/a | n/a | Reject |

All effort figures are `[INFERENCE]`: one engineer fluent in Arch and L4T, excluding desktop work.

---

## 4. Findings — Part B: getting off a dying 5.10

### 4.1 Situation (as of 2026-11-11)

- Board kernel: `5.10.216-tegra` (R35.6.5, AGENTS.md §0.0). Upstream 5.10 and 5.15 EOL **December 2026** (month projected); next LTS: 6.1 and 6.6 → Dec 2027, 6.12 and 6.18 → Dec 2028. A fix for CVE-2026-98432 landed in 5.10.272 — our 216 predates it ([endoflife.ai, 2026-09-18](https://endoflife.ai/article-linux-kernel-510-515-eol)).
- NVIDIA JetPack 5 EOL Q3 2026; NVIDIA points users to RidgeRun ([forum 357726, 2026-01-16](https://forums.developer.nvidia.com/t/jetpack-5-upcoming-end-of-life-notice/357726)). JetPack 5.1.8 / L4T 35.7 is the last JP5 and supports AGX Xavier, kernel 5.10 ([JetPack 5.1.8](https://developer.nvidia.com/embedded/jetpack-sdk-518)). Exact kernel sublevel of R35.7 — not verified.
- NVIDIA supports only Orin on JetPack 6 ([forum 275159](https://forums.developer.nvidia.com/t/excuse-me-when-will-jetpack-6-be-available-on-agx-xavier/275159)).
- CIP: `linux-5.10.y` SLTS supported until 2031 ([CIP blog, 2026-08-06](https://cip-project.org/blog/2026/08/06/a-decade-of-stability-10-years-of-the-cip-kernel-wg)); public repo `https://gitlab.com/cip-project/cip-kernel/linux-cip.git`, tags up to `v5.10.272-cip79` verified with `git ls-remote`.

### 4.2 Option 3 — CIP 5.10 (rank 1)

- **RidgeRun "NVIDIA Jetson Xavier Long-Term Kernel Support"** ([overview](https://developer.ridgerun.com/wiki/index.php/NVIDIA_Jetson_Xavier_Long-Term_Kernel_Support), pages modified 2026-10-23): CIP-based `5.10.254-cip72-tegra` on JetPack 5.1.6; validation 32/32 PASS on AGX Xavier and Xavier NX — GPU detection and CUDA 11.4 bandwidthTest, codecs, camera, nvethernet, USB, PCIe, rootfs A/B, Docker ([GPU status](https://developer.ridgerun.com/wiki/index.php/NVIDIA_Jetson_Xavier_Long-Term_Kernel_Support/Functional_Components/GPU_Status), [release history](https://developer.ridgerun.com/wiki/index.php/NVIDIA_Jetson_Xavier_Long-Term_Kernel_Support/Release_History) lists cip72 validated, cip73/74 pending). Install pattern is *exactly* our B0/B1 mechanism: extra extlinux `LABEL cip`, `LINUX /boot/Image.cip`, `FDT /boot/dtb/kernel_tegra194-p2888-0001-p2822-0000.dtb`, `INITRD /boot/initrd`, modules in `/lib/modules/5.10.254-cip72-tegra` ([installation](https://developer.ridgerun.com/wiki/index.php/NVIDIA_Jetson_Xavier_Long-Term_Kernel_Support/Build_and_Installation_Instructions/Installation_Instructions)). Build uses a private sources repo (`xavier_r35.6.4_sources`, `fetch_kernel.sh`, `build-env.sh`, `build config|all|install`) ([build](https://developer.ridgerun.com/wiki/index.php/NVIDIA_Jetson_Xavier_Long-Term_Kernel_Support/Build_and_Installation_Instructions/Build_Instructions)). Paid: package plus a mandatory 3-month half-subscription (20 h/week); price unpublished ([pricing](https://developer.ridgerun.com/wiki/index.php/NVIDIA_Jetson_Xavier_Long-Term_Kernel_Support/Pricing_and_Engagement_Process)). Not covered: NVIDIA proprietary components; secure boot, OTA, DLA/PVA/NVMe/WiFi not validated ([known gaps](https://developer.ridgerun.com/wiki/index.php/NVIDIA_Jetson_Xavier_Long-Term_Kernel_Support/Functional_Components/Known_Gaps), [risks](https://developer.ridgerun.com/wiki/index.php/NVIDIA_Jetson_Xavier_Long-Term_Kernel_Support/Risks,_assumptions,_and_customer_responsibilities)). NVMe is "not validated" — relevant because we boot from NVMe.
- **DIY equivalent**: NVIDIA's R35 kernel is GPL and mirrored by OE4T: `OE4T/linux-tegra-5.10`, branches `l4t-r35.6.4-base` and `oe4t-patches-l4t-r35.6.4` (Makefile SUBLEVEL=216, last push 2026-02-05). nvhost and nvmap are in-tree (`nvidia/drivers/video/tegra/{host,nvmap}`); `nvgpu` is the separate GPL repo `OE4T/linux-nvgpu` (`l4t/l4t-r35.6.x` branches). Merge CIP's `linux-5.10.y` (or plain stable 5.10.217…272, ~56 point releases) into the NVIDIA tree, resolve conflicts, rebuild kernel + OOT modules with NVIDIA's toolchain ([kernel customization](https://docs.nvidia.com/jetson/archives/r35.6.5/DeveloperGuide/SD/Kernel/KernelCustomization.html)), install as an extra extlinux label. Closed userland (libcuda, EGL, TensorRT) and the nvgpu ABI are untouched because the NVIDIA-specific subtree stays at its R35 content — this is also the reason RidgeRun's CUDA test passes `[INFERENCE: that is how their merge works; their sources are private]`. Effort `[INFERENCE]`: 3–8 person-days for the first merge + module build + CUDA smoke, ~1 day per CIP tag afterwards (CIP tags come ~every few weeks).
- Risk: merge conflicts in NVIDIA-patched core files (BPMP/tegra drivers, `drivers/of`, arm64 mm); NVMe boot/suspend paths not covered by RidgeRun's matrix; no NVIDIA support for the result.

### 4.3 Option 4 — stay on 5.10 (rank 2)

Zero effort. We ship `5.10.216` while upstream stable is at `5.10.272` and the CIP SLTS exists. Acceptable as the *interim state during the Arch port* (LAN-only board, services not exposed, serial/SSH only); not acceptable as the end state past Dec 2026 for a daily-driver desktop. JetPack 5.1.8 may refresh 5.10 a little; its kernel sublevel was not verified.

### 4.4 Option 1 — NVIDIA JP6 5.15 sources / nvgpu forward-port

Two distinct sub-options:

**(1a) R36 (5.15, "kernel-jammy") on Xavier.** Not supported by NVIDIA (forum 275159). The R36.5 nvgpu tree *still contains* GV11B (`OE4T/linux-nvgpu` branch `l4t/l4t-r36.5`, pushed 2026-03-05: `drivers/gpu/nvgpu/Makefile.linux.configs` has `CONFIG_NVGPU_SUPPORT_GV11B := y`; `hal/init/hal_gv11b.c`; `os/linux/platform_gv11b_tegra.c`; `module.c` compat `"nvidia,gv11b"`), and `linux-nv-oot` R36.5 still has `nvcsi-t194.c`, `pva` and nvmap `carveouts-t19x`; but the nvhost core was replaced by host1x-next. Nothing found (searches 2026-11-11: "gv11b nvgpu kernel 6.x port Xavier", "Xavier mainline GPU CUDA", Talos/Armbian Xavier) shows anyone running R36 nvgpu on Xavier. Unknowns `[INFERENCE]`: R36 public DT sources may not include t194 (probe of `OE4T/tegra-public-dts` `l4t/l4t-r36.5` for `nvidia/soc/t19x/...` paths returned 404 — layout may differ, unverified); R36 userspace/UAPI mismatches the R35 libcuda 11.4/12.2-compat we run; there is no R36 userland for Xavier. And the 5.15 line is EOL in **December 2026 too** ([endoflife.ai](https://endoflife.ai/article-linux-kernel-510-515-eol)) → almost no lifetime gain. Rank 4.

**(1b) Forward-port the GPU stack to mainline LTS.** The only proof that NVIDIA's OOT GPU stack runs on a mainline kernel with working CUDA is for **Orin (GA10B)**: [schwankner/talos-jetson-orin](https://github.com/schwankner/talos-jetson-orin) (pushed 2026-11-04) runs Talos kernel 6.18.57 + OE4T R36.5 OOT modules (`host1x.ko`, `host1x_fence.ko`, `host1x_nvhost.ko`, `tegra_drm.ko`, `nvhwpm.ko`, `nvmap.ko`, `mc_utils.ko`, `nvgpu.ko`) + JetPack r36.5 libcuda, at 84–97 % of native JetPack 6.2 throughput on Orin NX; it states Xavier is unsupported. Maintainers confirm 60+ backports on top of R36.5 sources are needed for 6.18 ([OE4T/meta-tegra#2196](https://github.com/OE4T/meta-tegra/issues/2196), 2026-05-01); OE4T `tegra-demo-distro` master uses linux-yocto 6.18; BYOK doc: [R36.3](https://docs.nvidia.com/jetson/archives/r36.3/DeveloperGuide/SD/Kernel/BringYourOwnKernel.html), [OE4T discussion #1593](https://github.com/orgs/OE4T/discussions/1593). Mainline *does* give us the base: `tegra194-p2972-0000.dts` is maintained (commits 2026-07-31, 2026-09-11; `tegra194.dtsi` 2026-10-02; [v7.4 Tegra PR, 2026-10-03](https://lists.infradead.org/pipermail/linux-arm-kernel/2026-October/1183052.html)), NVIDIA's CI boots it on stable 6.18 (28/28 boots, 158/158 tests; [Jon Hunter, 2026-05-21](https://lkml.iu.edu/hypermail/linux/kernel/2605.2/10593.html)), upstream has `pcie-tegra194`, `tegra194-cpufreq`, `dwmac-tegra`/eqos, `xusb-tegra186`, `tegra186-emc` (file presence verified in torvalds/linux master), `linux-firmware` has `nvidia/tegra194/{xusb,vic,nvenc}.bin`, and mainline `tegra194.dtsi` already defines `gpu@17000000` with `compatible = "nvidia,gv11b"` ([2020 patch](https://lists.infradead.org/pipermail/linux-arm-kernel/2020-July/586083.html)). Missing for Xavier: GV11B glue against mainline BPMP/clock/reset APIs, nvmap/host1x ABI on t194, R35- vs R36-userland UAPI match, NVDEC/NVENC/DLA/PVA stacks. R35 has no `nvidia-oot` split (nvhost/nvmap in-tree), so porting the *R35* GPU code to 6.x (keeping the existing libcuda ABI) is heavier than the Orin/R36 recipe. Effort `[INFERENCE]`: 40–120+ person-days (extra 20–40 if libcuda UAPI mismatches), high risk, no upstream path.

### 4.5 Option 2 — mainline 6.x/7.x + nouveau GV11B (rank 5)

nouveau cannot drive GV11B: `nvkm/engine/device/base.c` has only chipset `0x13b` (GP10B) for Tegra, `nouveau_platform.c` lists only gk20a/gm20b/gp10b, linux-firmware `WHENCE` has no `nvidia/gv11b` entry (only gm20b/gp10b), and the 2019 Reding series was *preparatory* for GV11B ([dri-devel](https://lists.freedesktop.org/archives/dri-devel/2019-September/235533.html), [Phoronix](https://www.phoronix.com/news/NVIDIA-Nouveau-GV11B-Volta-Xav)); Oct 2026 nouveau Tegra work concerns GM20B ([thread](https://www.mail-archive.com/nouveau@lists.freedesktop.org/msg54458.html)). Even if it worked there is no CUDA on nouveau. **Mainline without GPU** (headless CPU kernel for tests, or "Linux-only" mode): needs the mainline DTB via `FDT /boot/dtb/tegra194-p2972-0000.dtb` (the 2020 article flashed `kernel-dtb`; with UEFI R35 `FDT` suffices `[INFERENCE]`), a defconfig plus eqos ethernet (`CONFIG_STMMAC_PLATFORM`, `CONFIG_DWMAC_DWC_QOS_ETH`/tegra) and NVMe/PCIe, 5–15 person-days `[INFERENCE]`, risks: MAC address, eMMC/UFS carveouts, display (the board already has a `tegradc … failed head enable` issue), power/thermal tables. A cheap, no-regret *boot-test* of the toolchain, but not a CUDA path.

### 4.6 Ranking table

| Rank | Option | Keeps CUDA sm_72? | Effort (person-days) | Risk | Evidence | Verdict |
|---|---|---|---|---|---|---|
| 1 | CIP 5.10.y merged into R35 NVIDIA tree (DIY; or RidgeRun paid) | Yes (proven by RidgeRun cip72, CUDA 11.4 bandwidthTest on AGX Xavier) | DIY 3–8 first, ~1/update; RidgeRun = paid, price unpublished | Medium: merge conflicts, NVMe not in RidgeRun matrix | RidgeRun wiki (2026-10-23), CIP tags, CIP blog | **Adopt after Arch boots on stock kernel** |
| 2 | Stay on 5.10.216 / JP 5.1.8 | Yes | 0 | Rising (CVE debt after Dec 2026) | endoflife.ai, forum 357726 | **Interim baseline** |
| 3 | Forward-port NVIDIA GPU stack to mainline 6.12/6.18 | Unknown (only Orin proven) | 40–120+ | High | talos-jetson-orin (2026-11-04), meta-tegra#2196, upstream t194 DT | Research track, only if EOL pressure + appetite |
| 4 | JP6 5.15 (R36) on Xavier | Unknown | 40–120 | High + EOL same month | forum 275159, OE4T r36.5 nvgpu | Reject |
| 5 | Mainline + nouveau GV11B | **No** | n/a (blocked) | Dead end | nouveau sources, WHENCE | Reject; mainline-no-GPU only as a test kernel |

### 4.7 Recommended kernel strategy

1. Now: Arch userland on the **stock 5.10.216** (the package `linux-xavier-l4t` repacks NVIDIA debs); don't couple "new OS" with "new kernel".
2. Once B1 works: build `v5.10.272-cip79` (or later) + R35 nvgpu/OOT modules as a second extlinux label (`arch-cip`) following RidgeRun's "second boot label" pattern; compare with the CUDA 12.2 smoke tests; promote to default when equal. Consider RidgeRun only if the merge exceeds ~8 person-days.
3. Revisit (1b) only if mainline userspace/security becomes a hard requirement; keep a watch on OE4T nvgpu/meta-tegra (maintainers are already carrying GA10B on 6.18).

---

## 5. What can be reused as-is

- NVIDIA's signed boot chain, UEFI, L4TLauncher, `kernel`/`kernel-dtb` fallback partitions, existing flash (BootOrderNvme.dtbo) and recovery tooling on build-host.
- extlinux multi-label mechanism and the serial menu (L4TLauncher); GRUB mode documented by NVIDIA (Phase 2).
- Stock kernel/initrd/DTB (`/boot/Image`, `/boot/initrd`, `/boot/dtb/kernel_tegra194-p2888-0001-p2822-0000.dtb`) as the Phase-0 kernel; stock `nv-l4t-bootloader-config` service content as the model for the Arch verify unit.
- Arch's `mkinitcpio` + `90-mkinitcpio-install.hook` + presets; Omarchy's hook list, Snapper config, `btrfs-overlayfs` mkinitcpio hook (once `btrfs`/`overlay` modules are in the initramfs).
- `xavier` repo ADR 0003 recovery procedure; CUDA 12.2 compat install (ADR 0004) unaffected by boot design.
- OE4T `linux-tegra-5.10`, `linux-nvgpu`, CIP `linux-cip` and RidgeRun's documented layout for the CIP kernel.
- Reference PKGBUILD patterns: [scaredyfish/arch-linux-jetson-nano](https://github.com/scaredyfish/arch-linux-jetson-nano) (repacking `nvidia-l4t-*` debs, 2023, Nano-era).

## 6. What must be ported / built

1. `linux-xavier-l4t` PKGBUILD + mkinitcpio preset + `xavier-l4t-boot` tool + pacman hook + `xavier-nvbootctrl-verify.service` (+ `linux-xavier-l4t-headers`, DTB package).
2. Arch rootfs bring-up with L4T userland pieces needed for CUDA (separate reports cover that); initramfs with `btrfs`/`overlay`/USB storage modules.
3. Offline repartition runbook (shrink ext4 `APP`, create btrfs partition) with image backup and an ADR.
4. Rescue USB tested through the UEFI Boot Manager (needed before any Phase 2).
5. CIP merge + build scripts (kernel + `nvgpu` + OOT modules, with `Image`, DTBs, modules tarball and pacman package) for the kernel track.
6. Serial-console runbook (menu key presses, UEFI-menu fix) — mostly exists in ADR 0003.

## 7. Effort estimate (person-days, ranges, `[INFERENCE]` unless sourced)

| Work item | Person-days |
|---|---|
| Read-only audit of board partitions/UEFI vars/initrd (§9 step 0) | 0.25–0.5 |
| B0: Arch rootfs on USB + extlinux label with stock kernel | 1–2 |
| B1: PKGBUILD + preset + hook + verify unit + btrfs partition + Snapper | 4–8 |
| Rescue USB via UEFI Boot Manager | 0.5–1.5 |
| B2: GRUB mode + boot counting + grub-btrfs | 3–6 |
| B3: NVIDIA rootfs A/B reflash | 3–5 (+ high risk) |
| Kernel: DIY CIP merge, first | 3–8 |
| Kernel: each later CIP bump | ~1 |
| Kernel: mainline headless (no GPU) | 5–15 |
| Kernel: GPU stack forward-port to 6.x | 40–120+ (+20–40 if UAPI mismatch) |
| **Recommended path (B0 + B1 + CIP DIY)** | **≈ 9–20** |

## 8. Risks / blockers

- **Retry-counter lockout** if Arch ever fails to run `nvbootctrl verify` for three warm resets → UNBOOTABLE → recovery kernel → serial-only UEFI fix (ADR 0003). Mitigate: default stays Ubuntu; cold power-cycle between experiments.
- **Shared `APP` partition**: Ubuntu apt may rewrite `extlinux.conf`/capsule-update the bootloader; a corrupted `APP` loses both OSes; the Phase-1 shrink is the one irreversible-ish step.
- **Serial dependence**: no HDMI/DP (`tegradc … failed head enable`), so every menu choice and UEFI-menu repair needs `build-host`.
- **UEFI ext4-only**: no btrfs for kernel/initrd; Omarchy's `/boot`-on-ESP layout (Limine + snapshot entries) cannot be reproduced literally.
- **cbootargs/DTB divergence** if any third-party loader or UKI embeds its own cmdline/DTB; test `cat /proc/cmdline` equivalence between stock and Arch boots.
- **No btrfs/overlay in NVIDIA's built-in kernel config** (modules): initramfs must carry them.
- **Unverified on board**: `kernel`/`kernel-dtb` partitions populated and bootable; NVMe partition table; whether an ESP exists on NVMe; effect of unsigned PE as `LINUX`; L4TLauncher→LoadOptions for UKIs; recovery-kernel shell availability; exact location of `nvbootctrl`.
- **Kernel track**: CIP merge may break NVMe/PCIe/BPMP; RidgeRun doesn't validate NVMe; mainline GPU path lacks any Xavier precedent; 5.10 EOL date is "December 2026" projected, month-granular; CVE-2026-98432 applicability to our config not assessed.
- NVIDIA has stopped publishing newer L4T for Xavier (JP5 EOL Q3 2026, forum 357726); only the community (OE4T, CIP, RidgeRun) maintains it.

## 9. Recommended next experiment (smallest safe)

**Step 0 — read-only audit (no state change; run via Main with `XAVIER_HOST=xavier`):**

```bash
ssh "$XAVIER_HOST" '
uname -r; cat /proc/cmdline
lsblk -o NAME,SIZE,PARTLABEL,PARTTYPENAME,FSTYPE,UUID,MOUNTPOINT
sudo efibootmgr -v 2>&1 | head -40            # read only
cat /boot/extlinux/extlinux.conf; ls -la /boot /boot/dtb /boot/extlinux
sudo lsinitramfs /boot/initrd | grep -Ei "nvme|btrfs|overlay|usb|uas|tegra|pcie|firmware" | head -60
zcat /proc/config.gz | grep -E "CONFIG_(BLK_DEV_NVME|PCIE_TEGRA194|PHY_TEGRA194|BTRFS_FS|OVERLAY_FS|USB_UAS|USB_STORAGE|EFI_STUB|EXT4_FS)="
for v in L4TDefaultBootMode RootfsRetryCountMax RootfsRedundancyLevel RootfsStatusSlotA BootChainFwCurrent; do
  f=/sys/firmware/efi/efivars/$v-781e084c-a330-417c-b678-38e696380cb9; [ -e $f ] && { echo $v; sudo xxd $f; }; done
sudo nvbootctrl dump-slots-info; sudo nvbootctrl -t rootfs dump-slots-info
systemctl cat nv-l4t-bootloader-config.service l4t-rootfs-validation-config.service
sudo file -s /dev/disk/by-partlabel/kernel /dev/disk/by-partlabel/kernel-dtb 2>&1
dpkg -S "$(command -v nvbootctrl)"
'
```

Outputs answer: is there a second ESP, are `kernel`/`kernel-dtb` valid (L2 fallback), is btrfs/PCIe built-in, where `nvbootctrl` comes from, what the real `APPEND` is.

**Step 1 — Phase 0 (needs an ADR + human at serial; adds one stanza, changes nothing else):**

On the Mac/build-host, prepare a USB stick/SSD: GPT, one ext4 partition, label `ARCHROOT`; extract `http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz` as root (`bsdtar -xpf`). Copy `/lib/modules/$(uname -r)` from Ubuntu into `usr/lib/modules/` of the stick, plus the Tegra firmware dirs; `systemd-nspawn -D /mnt/archroot` once to run `pacman-key --init && pacman-key --populate archlinuxarm`, `pacman -S mkinitcpio` and build an initramfs with hooks `base udev block filesystems fsck` (no `autodetect`) and modules `usb_storage uas` into `APP:/boot/arch/initramfs-usb.img`. On the Ubuntu side:

```bash
sudo cp -a /boot/extlinux/extlinux.conf /boot/extlinux/extlinux.conf.stock   # stays on APP as an untouched backup
# append to extlinux.conf (copy the REAL APPEND from the existing 'primary' label, change only root=):
#   LABEL arch-usb
#         MENU LABEL arch (USB, stock kernel)
#         LINUX /boot/Image
#         INITRD /boot/arch/initramfs-usb.img
#         FDT /boot/dtb/kernel_tegra194-p2888-0001-p2822-0000.dtb
#         APPEND ${cbootargs} <stock args> root=PARTUUID=<usb-part> rw rootwait
# keep: DEFAULT primary ; TIMEOUT 30
```

Write the file with temp+`mv`; do not touch UEFI variables, ESP or other labels. Power-cycle with serial attached (build-host `ttyUSB3`, 115200), press `1` in the 3-second menu.

Pass criteria: login on serial; `uname -r` equals Ubuntu's; `diff <(tr ' ' '\n' </proc/cmdline|sort) <(…stock…)` differs only in `root=`; `systemctl start xavier-nvbootctrl-verify.service` succeeds and `RootfsStatusSlotA` remains 0 with the retry count back at 3; `reboot` and then a normal power-cycle boot to Ubuntu (default) works. Revert = delete the stanza from `extlinux.conf` (or `cp extlinux.conf.stock`) and unplug the USB device.

**Step 2 (kernel track, off-board build, no boot needed yet):** on build-host build `v5.10.272-cip79` merged into `OE4T/linux-tegra-5.10 l4t-r35.6.4-base` + `OE4T/linux-nvgpu l4t/l4t-r35.6.1` using NVIDIA's toolchain; produce `Image.cip`, DTBs, modules; verify compile cleanliness and `modinfo` vermagic. Install later as `LABEL cip` using the same Phase-0 procedure.

---

## 10. Sources (all accessed 2026-11-11 unless stated)

- NVIDIA: [UEFI adaptation r35.6.5](https://docs.nvidia.com/jetson/archives/r35.6.5/DeveloperGuide/SD/Bootloader/UEFI.html); [Flashing support r35.6.5](https://docs.nvidia.com/jetson/archives/r35.6.5/DeveloperGuide/SD/FlashingSupport.html); [Root filesystem r35.6.5](https://docs.nvidia.com/jetson/archives/r35.6.5/DeveloperGuide/SD/RootFileSystem.html); [Kernel customization r35.6.5](https://docs.nvidia.com/jetson/archives/r35.6.5/DeveloperGuide/SD/Kernel/KernelCustomization.html); [Secure Boot r35.4.1](https://docs.nvidia.com/jetson/archives/r35.4.1/DeveloperGuide/text/SD/Security/SecureBoot.html); [BYOK r36.3](https://docs.nvidia.com/jetson/archives/r36.3/DeveloperGuide/SD/Kernel/BringYourOwnKernel.html); [edk2-nvidia r35.6.1](https://github.com/NVIDIA/edk2-nvidia/tree/r35.6.1) (`L4TLauncher.c`, `L4TRootfsValidation.c`, `L4TConfiguration.dts`, `DxeDtPlatformDtbKernelLoaderLib.c`); [experimental UEFI/ACPI readme (2021)](https://developer.nvidia.com/downloads/nvidia-uefiacpi-experimental-firmware-jetson-agx-xavier-and-jetson-xavier-nx-uefi-readme); [JetPack 5.1.8](https://developer.nvidia.com/embedded/jetpack-sdk-518); forums [357726](https://forums.developer.nvidia.com/t/jetpack-5-upcoming-end-of-life-notice/357726) (2026-01-16), [275159](https://forums.developer.nvidia.com/t/excuse-me-when-will-jetpack-6-be-available-on-agx-xavier/275159), [250254](https://forums.developer.nvidia.com/t/setting-uefi-variables-using-the-defaultvariabledxe-only-works-if-esp-is-on-emmc-but-not-on-an-nvme-drive/250254).
- Kernel/EOL: [endoflife.ai (2026-09-18)](https://endoflife.ai/article-linux-kernel-510-515-eol); [CIP blog (2026-08-06)](https://cip-project.org/blog/2026/08/06/a-decade-of-stability-10-years-of-the-cip-kernel-wg); `https://gitlab.com/cip-project/cip-kernel/linux-cip.git` (tag `v5.10.272-cip79`).
- RidgeRun wiki (modified 2026-10-23): [overview](https://developer.ridgerun.com/wiki/index.php/NVIDIA_Jetson_Xavier_Long-Term_Kernel_Support), [release history](https://developer.ridgerun.com/wiki/index.php/NVIDIA_Jetson_Xavier_Long-Term_Kernel_Support/Release_History), [build](https://developer.ridgerun.com/wiki/index.php/NVIDIA_Jetson_Xavier_Long-Term_Kernel_Support/Build_and_Installation_Instructions/Build_Instructions), [install](https://developer.ridgerun.com/wiki/index.php/NVIDIA_Jetson_Xavier_Long-Term_Kernel_Support/Build_and_Installation_Instructions/Installation_Instructions), [GPU status](https://developer.ridgerun.com/wiki/index.php/NVIDIA_Jetson_Xavier_Long-Term_Kernel_Support/Functional_Components/GPU_Status), [known gaps](https://developer.ridgerun.com/wiki/index.php/NVIDIA_Jetson_Xavier_Long-Term_Kernel_Support/Functional_Components/Known_Gaps), [risks](https://developer.ridgerun.com/wiki/index.php/NVIDIA_Jetson_Xavier_Long-Term_Kernel_Support/Risks,_assumptions,_and_customer_responsibilities), [pricing](https://developer.ridgerun.com/wiki/index.php/NVIDIA_Jetson_Xavier_Long-Term_Kernel_Support/Pricing_and_Engagement_Process).
- OE4T: [linux-tegra-5.10](https://github.com/OE4T/linux-tegra-5.10) (last push 2026-02-05), `OE4T/linux-nvgpu` (`l4t/l4t-r36.5`, 2026-03-05), `OE4T/linux-nv-oot`, [meta-tegra#2196](https://github.com/OE4T/meta-tegra/issues/2196), [discussion #1593](https://github.com/orgs/OE4T/discussions/1593).
- Community: [schwankner/talos-jetson-orin](https://github.com/schwankner/talos-jetson-orin) (2026-11-04); [n3x Orin kernel-6 analysis](https://github.com/kyosaku-kai/n3x/blob/main/docs/jetson-orin-nano-kernel6-analysis-revised.md) (Feb 2026); [scaredyfish/arch-linux-jetson-nano](https://github.com/scaredyfish/arch-linux-jetson-nano) (2023-01-15); [anastas.io mainline Xavier (2020)](https://anastas.io/embedded/linux/2020/06/01/mainline-linux-xavier.html).
- Mainline: [Tegra PR for v7.4-rc1](https://lists.infradead.org/pipermail/linux-arm-kernel/2026-October/1183052.html); [NVIDIA CI report 6.18.32-rc1](https://lkml.iu.edu/hypermail/linux/kernel/2605.2/10593.html); [Tegra194 GPU DT patch 2020](https://lists.infradead.org/pipermail/linux-arm-kernel/2020-July/586083.html); [nouveau GV11B prep 2019](https://lists.freedesktop.org/archives/dri-devel/2019-September/235533.html); [Phoronix](https://www.phoronix.com/news/NVIDIA-Nouveau-GV11B-Volta-Xav); [nouveau Tegra thread 2026-10](https://www.mail-archive.com/nouveau@lists.freedesktop.org/msg54458.html); [linux-firmware WHENCE](https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/tree/WHENCE).
- Bootloaders: [Limine](https://github.com/limine-bootloader/limine); [systemd automatic boot assessment](https://systemd.io/AUTOMATIC_BOOT_ASSESSMENT/); [systemd-stub(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd-stub.html); [basecamp/omarchy](https://github.com/basecamp/omarchy) (`install/login/limine-snapper.sh`).
- Repo: `docs/decisions/0003-uefi-rootfs-status-unbootable.md`, `0004-cuda-12.2-via-compat.md`, `docs/research/alternative-os.md`, `docs/setup/flash-playbook.md` §6c, `AGENTS.md` §0.0.
