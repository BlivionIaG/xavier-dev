# 14 - E1: first boot of the mainline kernel 6.18.63-xavier1 (2026-11-11)

Author: E1Boot. Rung E1 of `09-mainline-track.md` section 9 / `docs/projects/omarchy-xavier.md` gate L1: mainline kernel, Arch rootfs on the USB key, serial only, **no GPU driver**.
User approval (2026-11-11, via Main): **one** boot attempt of kernel 6.18.63-xavier1, boot only; Ubuntu stays `DEFAULT`; if it fails: roll back, report, no retry without Main.
`[INFERENCE]` = not observed on the board. **Status: sections 1-6 are the preparation (written off-board, before the run; their predictions are kept as written, section 7.3 corrects the `nv-update-verifier` one); section 7 holds the results of the run (PASS).**

## 1. Artifacts

Built on build-host (`~/xavier-build/mainline/out/6.18.63-boot/`, profile `boot`, recipe `xavier_os/kernel-mainline/`), sha256 verified on build-host and again after copying to the Mac (`/tmp/e1`); the board verifies them again (`stage_mainline_e1.sh`).

| File | sha256 |
|---|---|
| `xavier-mainline-boot-boot-6.18.63-xavier1.tar.zst` (15.6 MB) | `ec93ef125b4eb41c8ef388ab56b6476a36e8964c4d83ffa18692f25ea322e0d9` |
| `xavier-mainline-boot-modules-6.18.63-xavier1.tar.zst` (14.1 MB; 1233 members = 932 files, modules signed, `modules.dep` etc. already generated) | `81f974bc7c22f1f096a1d546d26dd8512779a96060ee0dd998e8474ab26f02a8` |
| member `boot/Image-6.18.63-xavier1` (48,069,120 B; `MZ` at 0, `ARM\x64` at 56) | `1f1a257d2e8d3e2326bf492d2fbb9ea4e72e41fcb9faddb7a56faf4285f32357` |
| member `boot/tegra194-p2972-0000.dtb` (padded: 193,767 B, totalsize 0x2f4e7, strings end 0x1f4e7 = 65,536 B free) | `cb9ffc1d3dbe313a6a5f1b3ff62fcdade8bcea6c288c8ca9e77a0eaa4264be2f` |
| member `boot/tegra194-p2972-0000.unpadded.dtb` (128,231 B; **not** for the board) | `40dd7f2945874aceaba135053032c141cae701923b67ea581a17eb89faf68cd0` |

Not committed: the module-signing key (private, build-host only). `CONFIG_MODULE_SIG_FORCE=y`: only modules from this build load.

## 2. Evidence from the kernel config (`config-6.18.63-xavier1`, 252,593 B)

| Question | Config | Verdict |
|---|---|---|
| xHCI + firmware without initrd | `USB_XHCI_HCD=y`, `USB_XHCI_PLATFORM=y`, `USB_XHCI_TEGRA=y` (check log: "wanted =m, resolved =y"), `EXTRA_FIRMWARE="nvidia/tegra194/xusb.bin"`, `EXTRA_FIRMWARE_DIR=/work/src/firmware`; the string `nvidia/tegra194/xusb.bin` occurs once in the Image (grepped) | firmware is inside the Image |
| xHCI dependencies built in | `PHY_TEGRA_XUSB=y`, `TEGRA_BPMP=y`, `CLK_TEGRA_BPMP=y`, `RESET_TEGRA_BPMP=y`, `SOC_TEGRA_POWERGATE_BPMP=y`, `TEGRA_HSP_MBOX=y`, `MAILBOX=y`, `TEGRA_IVC=y`, `REGULATOR_FIXED_VOLTAGE=y`, `USB_ROLE_SWITCH=y` (UCSI/CCG typec are `=m`, only needed for the USB-C port) | ok |
| USB storage + ext4 + GPT root | `USB_STORAGE=y`, `USB_UAS=y`, `SCSI=y`, `BLK_DEV_SD=y`, `EXT4_FS=y`, `EFI_PARTITION=y`, `DEVTMPFS=y` + `DEVTMPFS_MOUNT=y` | `root=PARTUUID=` works without initramfs |
| NVMe | `PCIE_TEGRA194_HOST=y`, `PHY_TEGRA194_P2U=y`, `BLK_DEV_NVME=y` | built in |
| serial console | `SERIAL_TEGRA_TCU=y`, `SERIAL_TEGRA_TCU_CONSOLE=y`; DT `aliases serial0 = &tcu`, `chosen stdout-path = "serial0:115200n8"` (`tegra194-p2888.dtsi:22,27`) | ttyTCU0 |
| early console | `drivers/tty/serial/tegra-tcu.c` has no `OF_EARLYCON_DECLARE`/earlycon; `EFI_EARLYCON=y` is for efifb, not serial | **no `earlycon` on the cmdline**: it would print nothing and `earlycon=efifb` needs a GOP framebuffer. Console output starts when ttyTCU0 registers; the log buffer is replayed to it |
| ethernet | `STMMAC_ETH=y`, `DWMAC_DWC_QOS_ETH=y`, `MARVELL_PHY=y` | eth0 built in |
| cmdline | `CMDLINE=""`, `EFI_STUB=y`, `EFI_GENERIC_STUB=y` | cmdline = extlinux APPEND (EFI LoadOptions) |
| EFI | `EFI=y`, `EFI_RUNTIME_WRAPPERS=y`, `EFIVAR_FS=y` | `efi=noruntime` is a pure cmdline switch |
| `nvbootctrl` | `DEVMEM=y`, `STRICT_DEVMEM=y`, `IO_STRICT_DEVMEM` unset; `nvbootctrl` strings: `/dev/mem`, `/sys/firmware/efi/efivars`, `/EFI/NVDA/Variables`, `RootfsStatusSlot{A,B}`, `RootfsRetryCountMax` | needs `/dev/mem` and (probably) efivars |
| reboot | `ARM_PSCI_FW=y` (PSCI SYSTEM_RESET, the same path as the stock kernel's `reboot`) | `reboot` should work |
| tools | `IKCONFIG_PROC=y`, `DEBUG_FS=y`, `MAGIC_SYSRQ=y`, `PSTORE=y` | `/proc/config.gz`, clk summary |
| display | `DRM_SIMPLEDRM=y`, `SYSFB_SIMPLEFB=y`, `FB_EFI=y`, `FRAMEBUFFER_CONSOLE=y`; `TEGRA_HOST1X=m`, `DRM_TEGRA=m`, `SND_HDA_TEGRA=m` | only simpledrm/efifb are built in |

Rootfs (key, `~/xavier-build/rootfs/rootfs-tree` = what `prepare_usb.sh` wrote): `/lib -> usr/lib` (GNU tar would replace the symlink: the stage script extracts with `-C usr/lib --strip-components=1`), networkd units `Match Name=en* eth*` / `eth*` (DHCP) so `net.ifnames=0` gives `eth0`, `nv-update-verifier.service` has `ConditionPathExists=/sys/firmware/efi/efivars` (**with `efi=noruntime` it will be skipped**), `modules-load.d/nv.conf` lists `nvmap nvgpu pwm-fan ina3221` (`nvmap`/`nvgpu` do not exist in this kernel: expect `systemd-modules-load.service` to report failures; not a boot problem).

## 3. Decisions (each with its reason)

**Label `arch-mainline-L1`** (written by `apply_extlinux_label.sh add --target mainline-l1`, markers `# BEGIN/END xavier-arch-mainline-L1`, appended after `arch-usb`):
```
LABEL arch-mainline-L1
      MENU LABEL Arch Linux ARM (USB key, mainline 6.18.63-xavier1, E1)
      LINUX /boot/omarchy/mainline-6.18.63/Image-6.18.63-xavier1
      FDT /boot/omarchy/mainline-6.18.63/tegra194-p2972-0000.dtb
      APPEND root=PARTUUID=a0000000-0000-4000-8000-000000000011 rw rootwait rootfstype=ext4 console=tty0 console=ttyTCU0,115200n8 net.ifnames=0 efi=noruntime loglevel=7 modprobe.blacklist=tegra_drm,host1x
```
Menu: `0 primary [DEFAULT]`, `1 arch-usb`, `2 arch-mainline-L1` (`Press 0-2 within 3.0 s`; the 0-based digits are confirmed by Phase C, report 07 section 9.2). Every existing line (DEFAULT, TIMEOUT, `primary`, `arch-usb`) stays byte for byte (the script re-verifies after writing and restores on failure; tested on fixtures: add, idempotent add, remove of one or both blocks gives back the previous/stock file byte-identically).

| Choice | Decision | Evidence / reason |
|---|---|---|
| `INITRD` | **none** | Section 2: xHCI+firmware, USB mass storage, SCSI disk, GPT, ext4 are built in; `root=PARTUUID=` and `rootwait` are handled by the kernel. Phase C needed the stock initrd only because the 5.10 config has `EXTRA_FIRMWARE=""` (07 section 1, finding 1). Dropping it also removes NVIDIA's `/init` failure path (`process_bash_reboot`, a 30 s ENTER window and then `sysrq-b` = a warm reset that spends retries) and the `chroot . /sbin/init` start: systemd runs as a normal PID 1 on the real root |
| `FDT` | padded p2972 DTB | mainline DT is incompatible with NVIDIA's DTB (09 section 2.1); 64 KiB of free space is mandatory (UEFI applies overlays); `add` refuses a DTB with < 32 KiB free inside `totalsize` and an `Image` without `MZ`/`ARM\x64` |
| `${cbootargs}` | **dropped** | Phase C: UEFI added nothing visible (`/proc/cmdline` = stock minus `${cbootargs}`); one less unknown on a first boot. The label shares nothing with `primary`'s APPEND |
| `root=` | `PARTUUID=a0000000-0000-4000-8000-000000000011` rw rootwait rootfstype=ext4 | the key from Phase C (`rootwait` covers slow USB enumeration; a missing key = wait forever, see failure ladder) |
| `console=` | `tty0` then `ttyTCU0,115200n8` | `/dev/console` is the **last** one (07 section 9.5, 08 1.7): systemd status text and an emergency shell now reach the serial capture. Phase C had `ttyTCU0` first. `115200n8` parses as in Phase C (the TCU ignores the options) |
| `earlycon` | not set | no TCU early console exists (section 2) |
| `efi=noruntime` | set | third-party ports (Armbian/Cybrix, jetson-nixos) boot T194 only with it (09 section 2.1: runtime services fault after ExitBootServices, [INFERENCE] for our UEFI). With one boot per approval the proven combination wins. **Consequence:** no efivarfs, so `nv-update-verifier.service` is skipped by its condition and the E1 boot cannot run `nvbootctrl verify` by itself (section 4). Testing runtime services is a separate step (E1b, needs its own approval) |
| `modprobe.blacklist=tegra_drm,host1x` | set | E1 is serial-only: no display driver autoloads (`DRM_TEGRA`/`TEGRA_HOST1X` are modules). simpledrm/efifb remain; `modprobe tegra-drm` stays possible by hand for E2 observations |
| `loglevel=7` | set | a first boot: show everything on serial (default 4 hides info lines such as xHCI/USB/MMC probing) |
| `net.ifnames=0` | kept from the stock cmdline | the key's networkd units match `eth*`/`en*`; identical to Phase C |
| `panic=` | **not set** (kernel default = hang forever) | see section 4: a panic reset would be an extra warm reset (retry decrement) and I cannot show it is harmless to the counter, so the safest choice is a hang that a cold power-cycle (which clears the counter) resolves. If Main wants it later: `add --extra-args panic=30` |
| `mminit_loglevel`, `fbcon=map:0`, `video=efifb:off` | dropped | 5.10-specific/NVIDIA stock options; `video=efifb:off` would also disable the only display path left |

**Modules on the key:** mounted rw on Ubuntu (xHCI root hubs forced awake first, `echo on > /sys/bus/usb/devices/usb{1,2}/power/control`), `lib/modules/6.18.63-xavier1` extracted into `<key>/usr/lib/modules/` beside `5.10.216-tegra` (kernel release strings differ, so nothing collides; the stock label keeps working). The tarball already contains `modules.dep/.alias/.symbols(.bin)`, so no `depmod` is needed (the script verifies that every path in `modules.dep` exists; if one fails, run `depmod -b <mnt> 6.18.63-xavier1` on the board, a write to the key only). Ubuntu 20.04's `tar` 1.30 has no `--zstd`: the script uses `zstd` if installed, else the key's own `/usr/bin/zstd` via `chroot`. `e2fsck -fn` on the key afterwards.

**Where the files go:** APP (`/dev/nvme0n1p1`, the filesystem L4TLauncher reads) `/boot/omarchy/mainline-6.18.63/{Image-6.18.63-xavier1,tegra194-p2972-0000.dtb}`: new names, nothing existing overwritten (a different existing file aborts), read-back compared after `drop_caches`. `/boot/Image`, `/boot/initrd`, the `primary` and `arch-usb` labels are not touched. Precondition (ADR 0007): `dumpe2fs -h /dev/nvme0n1p1` must not list `metadata_csum_seed`; creating two files with the running kernel does not change features.

## 4. Retry counter: what can happen and why the cmdline has no `panic=`

Facts (ADR 0003, report 05 section 1.2): `ValidateRootfsStatus` runs at **every** L4TLauncher start and decrements a retry count (`RootfsRetryCountMax=3`) kept in a scratch register that survives warm reset but not a power cycle; at 0 it persists `RootfsStatusSlotA=0xFF` (unbootable, recovery, serial-only repair). `nvbootctrl verify` (Ubuntu: `nv-l4t-bootloader-config`; Arch: `nv-update-verifier`) restores it. The UEFI 5-minute watchdog is armed before `StartImage` (05); after the kernel's EFI stub calls ExitBootServices it no longer applies [INFERENCE: standard UEFI behaviour, not observed], so a hung kernel does not reset by itself.

Planned sequence and budget (starting from a healthy Ubuntu whose `nv-l4t-bootloader-config` has run, i.e. count at max):

| Step | L4TLauncher starts | Count after (max 3) |
|---|---|---|
| Ubuntu `sudo reboot` (warm) | start 1 -> E1 label | 2 |
| E1 boots; `nv-update-verifier` is **skipped** (`efi=noruntime`); I run `nvbootctrl verify` by hand to see whether `/dev/mem` + missing efivars is enough | | 2 (or restored to 3 if it works) |
| back to Ubuntu: `sudo reboot` from Arch (warm) | start 2 -> default Ubuntu; Ubuntu verify runs | 1, then restored |

So the plan spends 2 of 3 decrements and ends with Ubuntu's verify. A **hang** (no panic=) costs only start 1; recovery = Main's cold power-cycle (clears the scratch count) -> start 1 again -> default Ubuntu. With `panic=30` a panic would add one unattended warm reset (start 2 -> default Ubuntu, still fine), but a failed/looping reset path could not be excluded and I cannot show that a warm reset never locks out; the cold-cycle hang is the conservative choice. If L4TLauncher fails to read the label files it falls back to the `kernel` partition path = the stock kernel [observed in Phase C for an unreadable `extlinux.conf`, otherwise INFERENCE] and Ubuntu comes up.
Counter observation: after each step record `nvbootctrl dump-slots-info` (prints status per slot; whether it also prints `retry_count` is to be seen) and `RootfsStatusSlotA` (`07 00 00 00 00 00 00 00` + `00000000` = normal) from `efivarfs` on Ubuntu; plus a read-only listing of the variable store (`dd if=/dev/mmcblk0p39` + `scripts/hacks/uefi_vars_dump.py`) before and after. No variable is written by us.

## 5. Exact procedure (GO sequence; every step stops at the first unexpected result)

Notation: `M='ssh -i ~/.ssh/<ANSIBLE_KEY> builder@192.0.2.50'` (build-host), `B=xavier` (board, Mac ssh alias), `D=~/xavier-build/mainline/out/6.18.63-boot`, `P=a0000000-0000-4000-8000-000000000011`. Repo scripts used: `xavier_os/scripts/usb/{stage_mainline_e1.sh,apply_extlinux_label.sh,e1_serial.sh,e1_collect.sh}`.

**0. Preflight (read only, then pre-snapshot)**
```bash
$M "cd $D && sha256sum -c SHA256SUMS.kernel"                                  # both OK
ssh $B 'uname -r; sudo nvbootctrl dump-slots-info; sudo xxd /sys/firmware/efi/efivars/RootfsStatusSlotA-781e084c-a330-417c-b678-38e696380cb9;
        systemctl is-system-running; lsblk -o NAME,SIZE,TRAN,FSTYPE,LABEL,PARTUUID | grep -E "sd|nvme0n1p1 "; df -h /boot | tail -1;
        sudo dumpe2fs -h /dev/nvme0n1p1 2>/dev/null | grep -i features'          # normal; running; key as sd*; no metadata_csum_seed
XAVIER_HOST=xavier ./scripts/probe/probe.sh docs/research/state-snapshots/pre-e1-20261111.txt
ssh $B 'echo; echo "=== e1 extras ==="; cat /proc/cmdline; sudo nvbootctrl dump-slots-info; for s in A B; do sudo xxd /sys/firmware/efi/efivars/RootfsStatusSlot$s-781e084c-a330-417c-b678-38e696380cb9; done;
        sha256sum /boot/Image /boot/initrd /boot/extlinux/extlinux.conf; cat /boot/extlinux/extlinux.conf' >> docs/research/state-snapshots/pre-e1-20261111.txt
# expected: /boot/Image 29ba7487..., /boot/initrd b9001f2e...; abort on any difference
ssh $B 'sudo dd if=/dev/mmcblk0p39 bs=512 2>/dev/null' > /tmp/p39-pre-e1.bin                      # read-only, 128 KiB variable store
python3 scripts/hacks/uefi_vars_dump.py /tmp/p39-pre-e1.bin | grep -E "Rootfs|Retry|L4TDefault|KernelCommandLine|VarErrorFlag" >> docs/research/state-snapshots/pre-e1-20261111.txt
```
**1. Copy and stage** (Mac holds verified copies in `/tmp/e1`; otherwise `scp` from build-host)
```bash
ssh $B 'mkdir -p /tmp/e1' && scp /tmp/e1/xavier-mainline-boot-*.tar.zst xavier_os/scripts/usb/{stage_mainline_e1.sh,apply_extlinux_label.sh,e1_collect.sh} $B:/tmp/e1/
ssh $B 'sudo bash /tmp/e1/stage_mainline_e1.sh stage --dir /tmp/e1'      # sha256 OK x2, key mounted, modules, APP files, fsck -fn clean (may exceed 60 s: slow flash)
```
**2. Label** (Ubuntu stays DEFAULT)
```bash
ssh $B "sudo bash /tmp/e1/apply_extlinux_label.sh status"                                               # menu digits; arch-usb = 1
ssh $B "sudo bash /tmp/e1/apply_extlinux_label.sh add --target mainline-l1 --partuuid $P --dry-run"     # diff = the block of section 3 only
ssh $B "sudo bash /tmp/e1/apply_extlinux_label.sh add --target mainline-l1 --partuuid $P && sudo bash /tmp/e1/apply_extlinux_label.sh status && sync"   # L1 = digit 2
```
**3. Serial** (new log, old reader stopped, watcher armed before the reboot)
```bash
scp -i ~/.ssh/<ANSIBLE_KEY> xavier_os/scripts/usb/e1_serial.sh builder@192.0.2.50:xavier-build/e1_serial.sh
$M 'bash ~/xavier-build/e1_serial.sh start e1-mainline'                                                   # prints the log path
$M 'nohup bash ~/xavier-build/e1_serial.sh pick 2 400 >/dev/null 2>&1 &'                                  # one-shot: presses 2 at the NEXT "Press 0-" line
```
**4. Boot** (the only warm reset from a healthy Ubuntu that is approved for the first step)
```bash
ssh $B 'sync; sudo reboot'
$M 'bash ~/xavier-build/e1_serial.sh await "Press 0-" 150'; $M 'cat ~/xavier-build/serial/pick.out'      # "sent 2 ..."
$M 'bash ~/xavier-build/e1_serial.sh await "Linux version 6.18.63-xavier1" 90'
$M 'bash ~/xavier-build/e1_serial.sh await "login:" 180'; $M 'bash ~/xavier-build/e1_serial.sh show 80'
```
Watch for (in order): L4TLauncher menu `Press 0-2`; `Failed to open` / `Attempting Kernel Boot` (= label not used: stock kernel boots, Ubuntu comes up); EFI stub lines; `Booting Linux on physical CPU 0x0`; `Linux version 6.18.63-xavier1`; `Machine model: ...`/DT; console takeover (`ttyTCU0`); `xhci-hcd`/`usb-storage`/`sd 0:0:0:0`; `EXT4-fs (sda1): mounted`; `VFS: Mounted root`; `systemd[...]`; `login:`.
Thresholds: no `Linux version` within 90 s of the menu key, or no log byte for 90 s after it, or no login 180 s after the kernel banner = treat as hang (do **not** press anything; stop and ask Main for a cold power-cycle).
**5. Arch checks** (only if it logs in)
```bash
ssh-keyscan -t ed25519 192.0.2.11 > /tmp/arch_hostkey; ssh-keygen -lf /tmp/arch_hostkey      # must equal <SSH_HOSTKEY_FP_2> (the Ubuntu key differs)
A='ssh -o UserKnownHostsFile=/tmp/arch_hostkey -i ~/.ssh/<BOARD_KEY> user@192.0.2.11'
$A 'sudo bash -s' < xavier_os/scripts/usb/e1_collect.sh > docs/research/state-snapshots/post-e1-20261111.txt
$A 'sudo bash -s -- --verify' < xavier_os/scripts/usb/e1_collect.sh | sed -n '/nvbootctrl verify/,$p' >> docs/research/state-snapshots/post-e1-20261111.txt   # once
$A 'sudo dmesg' > /tmp/e1-dmesg.txt; $A 'sudo journalctl -b --no-pager' > /tmp/e1-journal.txt     # full logs stay out of git (kept on the Mac/build-host)
```
If the IP differs (random MAC: mainline `addr_assign_type`), take it from the serial login (`ip -br a`, password only from build-host `~/xavier-build/usb/serial-password`, never printed) or `arp`.
**6. Rollback (default entry)**
```bash
$A 'sudo systemctl reboot'          # warm; no key pressed -> default Ubuntu after the 3 s menu (the watcher was one-shot; confirm no `pick` process: ps -eo args | grep "[e]1_serial.sh pick")
ssh $B 'sudo xxd /sys/firmware/efi/efivars/RootfsStatusSlotA-781e084c-a330-417c-b678-38e696380cb9; sudo nvbootctrl dump-slots-info; sha256sum /boot/Image /boot/initrd; cat /proc/cmdline; sudo bash /tmp/e1/apply_extlinux_label.sh status'
# label kept (not DEFAULT) unless Main says otherwise; undo: sudo bash /tmp/e1/apply_extlinux_label.sh remove --target mainline-l1 ; stage_mainline_e1.sh unstage
# post-e1 snapshot: probe.sh from Ubuntu appended to post-e1-20261111.txt
```
Abort criteria (stop, restore Ubuntu, report; **no second boot attempt**): any hash change of `/boot/Image`/`/boot/initrd`; `RootfsStatusSlotA != 00000000` on Ubuntu; stage/label verification failure; no serial capture; first hang or failed boot; Ubuntu not default.

## 6. Failure ladder for this run

| Observation | Meaning | Action |
|---|---|---|
| Menu shows only `Press 0-1` after the label was added | extlinux not re-read or the block is wrong | stop before any key; `status`; ADR 0007 feature check |
| `Failed to open ...Image-6.18.63-xavier1` / `Attempting Kernel Boot`, Ubuntu boots | L4TLauncher could not use the label (path, ext4 feature, size) | Ubuntu is up: read the serial lines, fix the path, report |
| EFI stub error (`invalid FDT header`, `Failed to ...`), returns to menu/firmware | DTB padding/handover | cold power-cycle (Main), report; do not retry |
| Silence after `ExitBootServices` | kernel hang before the TCU console (no early console exists) | cold power-cycle (Main), report |
| xHCI/USB errors, `rootwait` loops, no root | key not enumerated (firmware, SMMU, port) | cold power-cycle (Main), report with the xHCI lines |
| Panic | no `panic=` set: hangs | cold power-cycle (Main), report the oops from the capture |
| Login works, `eth0` has a random MAC/IP | UEFI did not pass the MAC through `FDT` | continue over serial/other IP, record (E2 item) |
| `systemctl --failed`: `systemd-modules-load` (nvmap/nvgpu missing), `nv-update-verifier` skipped | expected | record |

## 7. Results

**Outcome: PASS.** Mainline 6.18.63-xavier1 booted from the USB key to a serial login and a working ssh session on the first and only attempt; nothing hung; the board was returned to Ubuntu (default) with slot A `00000000` and unchanged `/boot/Image`/`/boot/initrd`. Evidence: `docs/research/state-snapshots/pre-e1-20261111.txt`, `post-e1-20261111.txt` (Arch-side `e1_collect.sh` dump + Ubuntu-side state after rollback); the full serial capture is on build-host `~/xavier-build/serial/e1-mainline-20261111T221607Z.log` (not committed; the full `dmesg`/`journalctl -b` were kept on the Mac under `/tmp`, not committed). Times are UTC.

### 7.1 What was done (as in section 5; deviations noted)

1. Preflight: both tarball sha256 OK on build-host; board Ubuntu 5.10.216-tegra, `running`, slot A `00000000`, `MODE_15W_DESKTOP`, `/boot/Image` `29ba7487...`, `/boot/initrd` `b9001f2e...`, `dumpe2fs` of APP without `metadata_csum_seed`; pre-snapshot with probe.sh + extras + a read-only `dd` of `mmcblk0p39` (variable store listing).
2. `stage_mainline_e1.sh stage` (22:15, 48 s): sha256 OK x2; key mounted rw, 932 module files, every `modules.dep` path present, `/lib -> usr/lib` intact, key unmounted, `e2fsck -fn` exit 0 (only the hint "Inode 655401 extent tree could be narrower"); APP files `/boot/omarchy/mainline-6.18.63/Image-6.18.63-xavier1` (`1f1a257d...`) and `tegra194-p2972-0000.dtb` (`cb9ffc1d...`) read back identical.
3. `apply_extlinux_label.sh add --target mainline-l1` (dry-run first, diff = the block only; backup `extlinux.conf.xavier-prev-20261111T221605Z`). Menu digits `0 primary [DEFAULT]`, `1 arch-usb`, `2 arch-mainline-L1`.
4. New serial log (old reader stopped), one-shot watcher `pick 2`, `sudo reboot` (warm, from healthy Ubuntu, 22:16:07). The watcher sent `2` at 22:16:47 (40 s after the reboot command, immediately after the menu line). No cold power-cycle was needed at any point.
5. Login prompt about 45 s after the key (`systemd-analyze`: 13.4 s kernel + 27.0 s userspace). Over ssh the IP was **192.0.2.74**, not `.145` (random MAC, section 7.3): found via serial login (`ip -br a`; password only read from build-host's file by a script, never printed). ssh host key `<SSH_HOSTKEY_FP_2>` matched. `e1_collect.sh` ran read-only; then `nvbootctrl verify` by hand once.
6. Rollback: serial session `exit`, `systemctl reboot` from Arch (warm), no key pressed; default Ubuntu came up (22:21). `arch-mainline-L1` and its files kept, `DEFAULT primary` unchanged.

### 7.2 Serial excerpts (trimmed; the capture continues a UEFI boot log before these lines)

```
L4TLauncher: Attempting Direct Boot
L4T boot options
0: primary kernel
1: Arch Linux ARM (USB key, stock kernel)
2: Arch Linux ARM (USB key, mainline 6.18.63-xavier1, E1)
Press 0-2 to boot selection within 3.0 seconds.
Press any other key to boot default (Option: 0)
[    0.000000] Booting Linux on physical CPU 0x0000000000 [0x4e0f0040]
[    0.000000] Linux version 6.18.63-xavier1 (xavier@build-host) (aarch64-linux-gnu-gcc ... 13.3.0 ...) #1 SMP PREEMPT Wed Nov 11 16:16:31 UTC 2026
[    0.000000] Machine model: NVIDIA Jetson AGX Xavier Developer Kit
[    0.013884] EFI runtime services will be disabled.
[    1.094456] printk: legacy console [ttyTCU0] enabled
[    8.015232] dwc-eth-dwmac 2490000.ethernet: device MAC address 7a:24:53:88:95:e6
[   10.466787] tegra-xusb 3610000.usb: Firmware timestamp: 2024-04-10 14:55:13 UTC
[   11.214603] usb 2-4: new SuperSpeed USB device number 2 using tegra-xusb
[   12.442432]  sda: sda1
[   12.830425] EXT4-fs (sda1): mounted filesystem 6c2351f5-... r/w with ordered data mode.
[   12.831783] VFS: Mounted root (ext4 filesystem) on device 8:1.
[   13.018582] Run /sbin/init as init process
[   15.654820] systemd[1]: systemd 262.1-1-arch running in system mode ...
[   39.261693] dwc-eth-dwmac 2490000.ethernet eth0: Link is Up - 1Gbps/Full - flow control off
[FAILED] Failed to start NVIDIA nvpmodel (apply the default power mode from /etc/nvpmodel.conf).
[  OK  ] Finished Mark this boot as good (n...e UEFI RootfsStatus retry counter).
Arch Linux ARM 6.18.63-xavier1 (ttyTCU0)
xavier-board login:
```

No `Failed to open` / `Attempting Kernel Boot` line followed the menu: L4TLauncher loaded `LINUX`, the padded `FDT` and booted without an initrd. The FDT was used (`Machine model` and `compatible = nvidia,p2972-0000 nvidia,tegra194` come from the mainline DTB); `/proc/device-tree/chosen` also carries UEFI's `nvidia,ether-mac`, `nvidia,sku`, `linux,uefi-*`.

### 7.3 Pass/fail per item (answers asked by Main)

| Item | Result |
|---|---|
| Boots to serial login (ttyTCU0) | **PASS**: `Arch Linux ARM 6.18.63-xavier1 (ttyTCU0)` login prompt; console takeover at 1.09 s; systemd 262.1 on 6.18 (no old-kernel warning), `tainted` = 0, no `BUG`/`Oops`/`Call trace` (the "3" in the snapshot's case-insensitive grep are false positives; a case-sensitive grep finds nothing). `systemctl is-system-running` = `degraded`, one failed unit: `nvpmodel.service` (no nvpmodel interface on mainline, 09 section 2.2; expected) |
| No initrd | **PASS**: xHCI firmware loaded from the built-in blob (`tegra-xusb: Firmware timestamp 2024-04-10`), key enumerated, root mounted by `PARTUUID`; `check access for rdinit=/init failed: -2, ignoring` is the normal no-initramfs line |
| **eth0** | **UP**, driver `dwc-eth-dwmac` (`/sys/bus/platform/drivers/dwc-eth-dwmac`, DWMAC4/5 ID 0x50, 4 RX queues), PHY Marvell 88E1510, `rgmii-id`, link **1 Gbps/Full**, DHCP lease 192.0.2.74/24 + IPv6 SLAAC, no RX/TX errors (56 RX drops of 1075 packets at ~40 s uptime). **MAC problem:** the stmmac probe printed a random MAC `7a:24:53:88:95:e6`; mainline ignores UEFI's `chosen/nvidia,ether-mac` (= `00:00:5e:00:53:01`, the real one, shown on Ubuntu) and has no `local-mac-address`; systemd-networkd then set a persistent-random `00:00:5e:00:53:02` (`addr_assign_type` 3). Consequence: DHCP lease `.74`, not the reserved `.145`. Fix for E2: a `.link` file `MACAddress=00:00:5e:00:53:01` on the key, or a DT/driver patch reading `nvidia,ether-mac`. `ethtool` is not installed on the key (add to the package set) |
| **NVMe** | **PRESENT**: `nvme0n1` KIOXIA EXCERIA G2 (`<NVME_SERIAL>`, fw ECFA17.1), 15 partitions incl. `nvme0n1p1` APP (not mounted by Arch), PCIe C5 `0000:01:00.0` link **Gen3 x4** (`LnkSta 8GT/s x4`), 8/0/0 queues |
| **USB** | **OK**: `tegra-xusb 3610000.usb`, xHCI 1.1, USB 3.1 host; the key (DataTraveler 3.0 `0951:1666`) on bus 2 at 5 Gbps, root hubs `1d6b:0002`/`1d6b:0003`; `tegra_xudc`, `ucsi_ccg`/`typec_ucsi` modules loaded (USB-C), no USB errors |
| **PCIe links** | C5 (`14180000`, NVMe) Gen3 x4 up; C1 (`14100000`) Gen2 x1 up with a **Marvell 88SE9171 SATA controller** (`1b4b:9171`, the devkit SATA connector; not further exercised); C3 (`14140000`) `Device not found` (nothing in that slot, normal); AER enabled on all root ports |
| **EMC rate** | **1600 MHz** (`/sys/kernel/debug/bpmp/debug/clk/emc/rate` 1600000000, `max_rate` 2133000000, `min_rate` 204000000, `mrq_rate_locked` 0); `OPP tables missing from DT, EMC frequency scaling disabled` x4. As predicted in 09 section 2.4: EMC stays at the boot rate; for E5 pin 2133 MHz (Armbian `pin-emc-max.sh`/0009 patch) and compare with Ubuntu's 1331 MHz `MODE_15W_DESKTOP` |
| cpufreq | 8 cores online (stock `MODE_15W_DESKTOP` has 4), `schedutil`, max 2265.6 MHz (`tegra194-cpufreq`); idle clocks 192 MHz..1.5 GHz. Benchmarks must restrict cores/clocks to compare with 9.07 tok/s |
| thermal / fan | zones `cpu-thermal`, `gpu-thermal`, `aux-thermal` (43-43.5 C idle); hwmon `pwmfan`, 2x `ina3221`, `tmp451` (+ UCSI power supplies); `nvfancontrol` unit started |
| display (E2 item) | no `/dev/dri`, no `/dev/fb*`: UEFI passed no usable framebuffer (serial log shows the early `display init failed`) and `tegra_drm`/`host1x` were blacklisted; `31c0000.i2c` waits for the host1x dpaux pinmux (deferred, expected). Needs E2 (`modprobe tegra-drm`) |
| audio | HDA (`tegra-hda`, 4 HDMI/DP PCM inputs) and APE (`tegra-ape`, Tegra210 mixer/ADMAIF, `snd_soc_rt5659`) cards registered |
| watchdog | `/dev/watchdog`, `/dev/watchdog0` exist (driver identity not exposed); not exercised |
| RTC | `rtc0` max77686-rtc, `rtc1` max77620-rtc registered |
| modules | everything autoloaded was signed and loaded (`MODULE_SIG_FORCE=y`); `systemd-modules-load`: `Failed to find module 'nvmap'`/`'nvgpu'` (expected, no GPU driver yet) |
| **`nvbootctrl` under `efi=noruntime`** | `/sys/firmware/efi/efivars` exists but is **empty** (`EFI runtime services will be disabled`). `nv-update-verifier.service` therefore **was not skipped** (its condition is only the directory) and ran `nvbootctrl verify`: exit **0**, message `Info: variable BootChainFwStatus is not found.`; a manual second run: exit 0 as well. But `nvbootctrl get-current-slot` / `dump-slots-info` / `-t rootfs dump-slots-info` **fail** (`read variable BootChainFwCurrent failed`, `RootfsRedundancyLevel failed`): no variable can be read. So `verify` succeeds without UEFI variables [INFERENCE: it resets the scratch-register retry count via `/dev/mem` (`DEVMEM=y`, `/dev/mem` present); not observed, the counter itself cannot be read] and the slot status cannot be inspected from this kernel. This corrects the section 3/4 expectation that the unit would be skipped |

### 7.4 Slot counters before / after

* Before (Ubuntu, 22:14): `slot: 0 status: normal`, `slot: 1 status: normal`; `RootfsStatusSlotA`/`B` = `07 00 00 00 | 00 00 00 00`.
* After the rollback boot (Ubuntu, 22:21): identical (`normal`/`normal`, `RootfsStatusSlotA` `00000000`); `nv-l4t-bootloader-config.service` exited 0 (22:21:13).
* Variable store (`mmcblk0p39`, 128 KiB, read-only dd): before and after differ only in `MTC` (0x26 -> 0x28, a memory-training counter, +2 for two boots) and `PlatformConfigData`; `RootfsStatusSlotA/B`, `L4TDefaultBootMode`, `VarErrorFlag` unchanged. The budget spent was 2 L4TLauncher starts (E1 entry, Ubuntu); the retry counter itself is not observable (scratch register), so "stayed above 0" is shown only by the unchanged status and the normal Ubuntu boot. Arch ran `nvbootctrl verify` successfully during E1 (above).
* Unchanged: `/boot/Image` `29ba7487...`, `/boot/initrd` `b9001f2e...`, DEFAULT/TIMEOUT, labels `primary` and `arch-usb` (the extlinux file hash changed only by the appended block: `3329a0c1...` -> `e9f4273d...`).

### 7.5 Warnings and errors in the kernel log (all of `dmesg -l err,warn`)

| Message | Assessment |
|---|---|
| `tegra-mc ...: eqosw: write @0x7535f000: EMEM address decode error` (0.33 s) | UEFI left the EQOS DMA engine running (its network stack); the memory controller faults a stale descriptor write before the driver binds [INFERENCE]. One-off, early, harmless so far; watch for it under the stmmac patches in E3+ |
| `mmc0: running CQE recovery` (8.4 s) | eMMC command-queue recovery once at probe; the eMMC only holds the bootloader/ESP. Look at `sdhci-tegra` CQE only if eMMC I/O errors appear |
| `platform 31c0000.i2c: deferred probe pending: wait for supplier .../dpaux@155e0000/pinmux-off` | host1x/display modules blacklisted; goes away with E2 |
| `faux_driver regulatory: Direct firmware load for regulatory.db failed` | `wireless-regdb` missing on the key, cosmetic |
| `systemd: bpf-restrict-fs: Failed to link 'restrict_filesystems' LSM BPF program` | BPF LSM not enabled in `lsm=`; cosmetic |
| `zram_generator: algorithm "zstd" not recognised` | zstd zram backend missing in this config; zram fell back to its default (swap exists, 15.5 GB). Check `ZRAM_BACKEND_ZSTD`/`CRYPTO_ZSTD` in the fragment |
| `nv-update-verifier.service:3: Invalid URL` | known cosmetic bug of the `l4t` package unit (07 section 3) |
| `hwmon: temp1_input not attached to any thermal zone`, `tegra186-emc ... sync_state() pending` | DT/driver notes, no action |

### 7.6 Retry-counter behaviour (key risk from report 09)

The feared lockout did not occur: with `efi=noruntime` the UEFI variables are unreachable from the kernel, yet `nvbootctrl verify` (via `nv-update-verifier`) exits 0, and the following Ubuntu boot (own `nv-l4t-bootloader-config`) is normal with slot A `00000000`. Two L4TLauncher starts were spent in total, one warm reset each (Ubuntu -> E1 and Arch -> Ubuntu). What remains unknown: whether Arch's verify really restores the scratch count (needs a test that reads it, or a deliberate third consecutive Arch boot, out of scope: one attempt only), and whether runtime services work without `efi=noruntime` (E1b). The cmdline without `panic=` was never exercised (no panic).

### 7.7 Issues and E2 plan

Issues to carry: (1) MAC (fix on the key or in the DT before E2: `.link` file or patch for `nvidia,ether-mac`); (2) EMC at 1600 MHz, no scaling; (3) `nvbootctrl dump-slots-info` unusable under `efi=noruntime`; (4) `zram` zstd, `ethtool` and `wireless-regdb` missing on the key; (5) `nvpmodel.service` fails (mask it on mainline labels; it is a stock-5.10 unit); (6) the key's `modules-load.d/nv.conf` lists `nvmap`/`nvgpu`, harmless until E3.

E2 (needs its own approval, one boot per approval, Ubuntu stays DEFAULT): same label without the display blacklist (new label `arch-mainline-L2` via a target variant or `--extra-args`, or `modprobe tegra-drm host1x` by hand on L1 after a cold cycle); expected: `/dev/dri`, `modetest`, EDID on HDMI, colour check, `kmscube` on llvmpipe. E1b (separate approval): drop `efi=noruntime` once to learn whether runtime services work; if they fault the boot may hang (cold power-cycle). Then the 5-boot loop of 09 section 9 E1 with cold cycles, the MAC fix and EMC pinning, before E3 (OOT stack, `gpu` profile).
