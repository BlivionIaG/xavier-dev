# 07 - Phase C preparation: Arch USB key, extlinux label, on-board procedure (2026-11-11)

Author: UsbPrep. Decision record: `docs/decisions/0006-arch-usb-boot-phase-c.md` (Accepted; the real run is in section 9 "Outcome 2026-11-11"). Inputs: reports 00, 03, 05, 06, ADR 0003.
`[INFERENCE]` = not observed on the board or on the key's hardware. **Nothing was changed on the board by the preparation** (sections 1-8, written before the run; only `ssh xavier` reads:
`cat`, `lsblk`, `blkid`, `dpkg -l`, `nvbootctrl dump-slots-info`, efivar `xxd`, `tar` of `/lib/modules`, `zcat /boot/initrd | cpio -t`,
and an extraction of the initrd into `/tmp/ird_ro` on the board, which is a tmpfs scratch directory).

## 1. What the read-only audit found (board `xavier-board`, kernel 5.10.216-tegra)

| Item | Observed |
|---|---|
| `/boot/extlinux/extlinux.conf` | `TIMEOUT 30`, `DEFAULT primary`, `MENU TITLE L4T boot options`, one `LABEL primary`: `LINUX /boot/Image`, `INITRD /boot/initrd`, no `FDT`, `APPEND ${cbootargs} root=/dev/nvme0n1p1 rw rootwait rootfstype=ext4 mminit_loglevel=4 console=ttyTCU0,115200n8 console=tty0 fbcon=map:0 net.ifnames=0 rootfstype=ext4 video=efifb:off` (fixture: `xavier_os/packages/omarchy/test/fixtures/extlinux.conf.stock`, identical) |
| `/proc/cmdline` | the same string minus `${cbootargs}` (UEFI added nothing visible), trailing blanks |
| root | `/dev/nvme0n1p1` ext4, PARTUUID `a0000000-0000-4000-8000-000000000012`, `/etc/fstab` has only `/dev/root / ext4 defaults 0 1` |
| NIC / console | `eth0` MAC `00:00:5e:00:53:01` (`net.ifnames=0`); other links `l4tbr0 rndis0 usb0 dummy0 docker0`; Ubuntu gettys: `serial-getty@ttyTCU0`, `serial-getty@ttyGS0`, `nvgetty` (ttyTHS0) |
| UEFI rootfs flag | `/sys/firmware/efi/efivars/RootfsStatusSlot{A,B}-781e084c-...` = `07 00 00 00 00 00 00 00` (attributes, value `00000000`) = normal. `nvbootctrl dump-slots-info` prints `slot: 0, status: normal`, `RootFS A/B is not enabled` (and three `open fail errno = 2` lines, harmless) |
| `/etc/nv_boot_control.conf` | `TEGRA_BOOT_STORAGE nvme0n1`, `TEGRA_EMMC_ONLY true`, `TNSPEC 2888-400-0004-L.0-1-2-jetson-xavier-` (same file as in package `l4t-tools`) |
| Ubuntu verify unit | `nv-l4t-bootloader-config.service` |
| L4T packages | `nvidia-l4t-{bootloader,core,init,initrd,kernel,kernel-dtbs,kernel-headers,display-kernel}` 35.6.5-20260701022834 / 5.10.216-tegra; `apt-mark showhold`: only `libnvidia-container-tools libnvidia-container1 nvidia-container-toolkit` |
| Modules | `/lib/modules/5.10.216-tegra`, 89 MB, 1106 `.ko`, uncompressed; `nvgpu.ko` under `kernel/drivers/gpu/nvgpu/`; `build` symlink dangling on Arch (harmless) |
| Stock `/boot/initrd` | gzip cpio, 10 MB, NVIDIA `/init` (bash). Contains `usr/lib/firmware/nvidia/tegra194/xusb.bin`, `lib/modules/5.10.216-tegra`, rtl8153 firmware |

### Findings that change the plan

1. **The label must keep `INITRD /boot/initrd`.** `CONFIG_EXTRA_FIRMWARE=""` and `USB_XHCI_TEGRA=y`: the xHCI firmware is only available from the initrd
   [INFERENCE: without it the key does not enumerate]. 00 section 3 and 03 section 1.5.2 said "no initrd"; that holds for NVMe, not for USB.
2. **NVIDIA's `/init` semantics** (read from the cpio): accepts `root=PARTUUID=<[0-9a-f] GUID>`, `root=UUID=<...>`, `/dev/sd*`, `/dev/nvme*`, `/dev/mmcblk*`;
   retries `mount` 50 x 0.2 s (~10 s); mounts the root on `/mnt`; copies `/etc/resolv.conf` into the new root (harmless on Arch: the target is a
   symlink to a not-yet-existing runtime path); finally `exec chroot . /sbin/init 2`. On any failure: `process_bash_reboot` = 30 s window to press **ENTER**
   on `ttyTCU0` for a bash prompt, else `sysrq-b` reboot (warm reset = one retry-budget decrement). The Arch rootfs has `/sbin -> usr/bin`, `/usr/bin/init -> ../lib/systemd/systemd`.
3. **No `FDT` line:** the stock label has none (UEFI supplies the DTB). The 00 plan's `FDT /boot/dtb/kernel_tegra194-p2888-0001-p2822-0000.dtb` is dropped so the cmdline and DTB path
   stay exactly stock (differences from stock: `root=` only).
4. **ext4 features:** build-host's mke2fs 1.47.3 defaults include `orphan_file` (needs Linux >= 6.x) and `metadata_csum_seed`. `prepare_usb.sh` disables both and fails if the
   written filesystem has any feature outside the 5.10 whitelist.
5. **Held packages:** the five boot packages are not held yet (section 4, step 4).

## 2. Scripts (all under `xavier_os/scripts/usb/`)

| Script | Runs on | Purpose |
|---|---|---|
| `pull_board_inputs.sh` | Mac (read-only `ssh xavier`) | modules tar, `extlinux.conf`, `cmdline`, public key -> `~/xavier-build/usb/` on build-host |
| `prepare_usb.sh` | build-host (sudo) | guards (model `DataTraveler`, 55-60 GiB, USB, whole `/dev/sdX`, unmounted, not `/`), GPT + one ext4 `ARCH-ROOT`, rsync rootfs, modules + `depmod`, machine config, snippet, verification (fsck, file checks, sha256, qemu-user chroot smoke test); needs `--yes`; `--verify-only`; idempotent |
| `apply_extlinux_label.sh` | **board** (Ubuntu), root; `--extlinux FILE --dry-run` anywhere | `status` / `render` / `add --partuuid` / `remove` / `canary [--remove]` on `extlinux.conf`; backups `.xavier-orig` + `.xavier-prev-<ts>`; atomic write; re-verifies DEFAULT/TIMEOUT/labels, restores on failure |
| `arch-usb.extlinux.snippet` | (generated) | the exact block `add` writes for this key |

`apply_extlinux_label.sh` was exercised on fixtures only (build-host, bash 5; `render`, `add`, idempotent `add`, `canary` on/off, `remove` byte-identical to stock, bad PARTUUID, refusal paths, and
coexistence with `omarchy-jetson-boot remove`/`verify`). It has not touched the board. It is also copied into the key at `/usr/share/xavier-usb/`.

## 3. The key (run on build-host 2026-11-11)

Run: `prepare_usb.sh --device /dev/sdb --yes` on build-host (first run 33 min, dominated by the slow flash: 3-9 MB/s, write cache disabled), then a second `--yes` run: partition and filesystem KEPT, rsync transferred 1,136 bytes, all checks green, all key-file sha256 identical except `etc/xavier-usb-release` (timestamp). Logs: `~/xavier-build/usb/prepare-run{1,2}.log`, reports `~/xavier-build/usb/key-report-*.txt` (build-host). Key unmounted and synced afterwards.

| Item | Value |
|---|---|
| Device | `/dev/sdb` Kingston DataTraveler 3.0, serial `E0D55EA57424E78139391B03`, USB, 57.8 GiB (62,008,590,336 B); previously EFI + IGNITION vfat (wiped, user-approved) |
| GPT | one partition, start 2048, 57.7 GiB, type 8300, name `ARCH-ROOT`, disk GUID `a0000000-0000-4000-8000-000000000014` |
| **PARTUUID** | **`a0000000-0000-4000-8000-000000000011`** (extlinux: `root=PARTUUID=a0000000-0000-4000-8000-000000000011`) |
| Filesystem | ext4 label `ARCH-ROOT`, UUID `a0000000-0000-4000-8000-000000000013`; features `has_journal ext_attr resize_inode dir_index filetype extent 64bit flex_bg sparse_super large_file huge_file dir_nlink extra_isize metadata_csum` (no `orphan_file`); `e2fsck -fn` CLEAN; 11 G used / 46 G free |
| Rootfs | `rootfs-tree` stamp `dae71a46e0b374ce...` (ALARM tarball sha256 `42a4eeaa...`, L4T 35.6.5, CUDA 12.2.2; 241 packages, systemd 262.1-1) |
| Modules | `modules-5.10.216-tegra.tar` sha256 `8cd908d9731aef9a017bc25d98287d80a829fa4bbb58fd4a8976789b1dc462a3`, `depmod` run; `modprobe --show-depends nvgpu` resolves `nvmap.ko` + `nvgpu.ko`; vermagic `5.10.216-tegra SMP preempt mod_unload modversions aarch64` |
| ssh host key | ed25519 `<SSH_HOSTKEY_FP_2>` (persistent in build-host `~/xavier-build/usb/hostkeys`) |
| Login | `user` uid 1000, key `~/.ssh/<BOARD_KEY>.pub` (`<SSH_HOSTKEY_FP_1>`), sudo NOPASSWD, root locked; serial-console password for `user` only in build-host `~/xavier-build/usb/serial-password` (mode 600) |
| Enabled units | `sshd`, `systemd-networkd`, `systemd-resolved`, `systemd-timesyncd`, `serial-getty@ttyTCU0`, `nv-update-verifier` (= `nvbootctrl verify`); `systemd-firstboot` masked, fixed machine-id |
| Chroot smoke (qemu-user) | `sshd -t` OK; `sudo -l -U user` NOPASSWD ALL; `nvbootctrl` links only libc; `systemd-analyze verify` only warns `nv-update-verifier.service:3: Invalid URL` (the `Documentation=` line of the `l4t` package unit, cosmetic, owner RootfsPackager) |

sha256 (key, run 1): `etc/hostname f7c0ee7f...`, `etc/fstab f2653de5...`, `etc/machine-id 8646cb0a...`, `etc/systemd/network/20-wired.network 84b2e22e...`, `etc/sudoers.d/10-user 313bfb20...`,
`etc/ssh/ssh_host_ed25519_key.pub 37a6337e...`, `home/user/.ssh/authorized_keys a333a928...`, `etc/nv_boot_control.conf 8f79b4e7...`, `usr/bin/nvbootctrl 521a2584...`,
`usr/lib/modules/5.10.216-tegra/modules.dep cb3f4e77...`, `.../nvgpu.ko 9109f3f9...`, `usr/share/xavier-usb/arch-usb.extlinux.snippet c7c6754c...` (= `xavier_os/scripts/usb/arch-usb.extlinux.snippet`),
`usr/share/xavier-usb/apply_extlinux_label.sh dc6920b4...`, `usr/lib/systemd/systemd 8215c10b...` (full 64-hex lines in the build-host reports).

Not tested (needs the board): that Linux 5.10 mounts the filesystem, USB enumeration, the initrd handoff, `nvbootctrl verify` on Arch, systemd 262 on 5.10. The Gate-C steps below test them one at a time.

## 4. On-board procedure (operator: the user + the next agent). Ubuntu stays DEFAULT throughout.

Rules: serial capture running before every boot step; **cold power-cycle** (full power off, not reset) between any two attempts; stop at the first
unexpected result (section 7); one change at a time, snapshot before/after (AGENTS 3.3). `BOARD=xavier`, `BUILD-HOST=builder@192.0.2.50` (`-i ~/.ssh/<ANSIBLE_KEY>`).

### Step 0 - physical, minimal
1. On build-host: confirm nothing mounts the key (`lsblk /dev/sdb`). Unplug the key. Plug it into a USB-A host port of the Xavier (any host port where Ubuntu enumerates it;
   [INFERENCE] avoid the USB-C port used for recovery/flash).
2. Re-plug the micro-USB debug cable between the Xavier and build-host (data cable, board powered): build-host should show `/dev/ttyUSB0..3` (FT4232; console = `ttyUSB3`).
   Nothing else is moved.

### Step 1 - serial capture on build-host (before anything else)
Neither `picocom`, `screen`, `minicom` nor `pyserial` is installed on build-host, `builder` is not in `dialout` (so `sudo`). Installing a terminal program on that production docker host is the
operator's call; the commands below need only coreutils [INFERENCE: not run, no cable attached while this was written]:
```bash
ssh -i ~/.ssh/<ANSIBLE_KEY> builder@192.0.2.50
ls -l /dev/ttyUSB*                                                   # expect ttyUSB0..3
LOG=~/xavier-build/serial/phase-c-$(date -u +%Y%m%dT%H%M%SZ).log
sudo stty -F /dev/ttyUSB3 115200 cs8 -parenb -cstopb -crtscts -ixon -ixoff raw -echo   # 115200 8N1, no flow control
sudo nohup sh -c "cat /dev/ttyUSB3 >> $LOG" >/dev/null 2>&1 &          # background capture; exactly one reader
tail -f "$LOG"                                                         # watch; Ctrl-C only stops tail
# send keys to the board (any process may write the tty while the reader holds it open):
printf '2' | sudo tee /dev/ttyUSB3 >/dev/null
# poor man's interactive terminal (line mode: a line is sent at Enter):
#   sudo bash -c 'cat /dev/ttyUSB3 & trap "kill %1" EXIT; cat >/dev/ttyUSB3'     # Ctrl-D to leave
```
(`picocom -b 115200 /dev/ttyUSB3 --logfile "$LOG"` is the comfortable equivalent if installed.) Keep each capture file; name it in the snapshot/ADR.

### Step 2 - snapshot, pre-flight with Ubuntu running (no persistent change)
```bash
XAVIER_HOST=xavier ./scripts/probe/probe.sh docs/research/state-snapshots/pre-phase-c-$(date +%Y%m%d).txt
ssh xavier 'lsblk -o NAME,SIZE,MODEL,TRAN,FSTYPE,LABEL,PARTUUID | grep -E "sd|NAME"; dmesg | grep -iE "usb-storage|uas|sd[a-z]:" | tail'
ssh xavier 'sudo mkdir -p /mnt/arch-probe && sudo mount -o ro /dev/disk/by-partuuid/a0000000-0000-4000-8000-000000000011 /mnt/arch-probe \
  && ls /mnt/arch-probe /mnt/arch-probe/usr/lib/modules && cat /mnt/arch-probe/etc/xavier-usb-release \
  && sudo umount /mnt/arch-probe && sudo rmdir /mnt/arch-probe'
```
The read-only mount proves that the stock 5.10 kernel mounts the filesystem (feature set), that the port works and that the device node by PARTUUID exists. Abort if the key is not listed
or the mount fails (`dmesg`).

### Step 3 - record the baseline
```bash
ssh xavier 'xxd /sys/firmware/efi/efivars/RootfsStatusSlotA-781e084c-a330-417c-b678-38e696380cb9; sudo nvbootctrl dump-slots-info; cat /proc/cmdline; sha256sum /boot/Image /boot/initrd /boot/extlinux/extlinux.conf'
```
Expected `07000000 00000000` and the three hashes unchanged at every later step.

### Step 4 - hold the five boot packages (board change #1, reversible)
```bash
ssh xavier 'sudo apt-mark hold nvidia-l4t-bootloader nvidia-l4t-kernel nvidia-l4t-init nvidia-l4t-initrd nvidia-l4t-kernel-dtbs && apt-mark showhold'
# optional, same reason (kernel-matched): nvidia-l4t-display-kernel nvidia-l4t-kernel-headers. Undo: sudo apt-mark unhold <names>
```

### Step 5 - Gate C0 canary (board change #2, reversible)
```bash
scp xavier_os/scripts/usb/apply_extlinux_label.sh xavier:/tmp/                                   # run it from /tmp, nothing installed
ssh xavier 'sudo bash /tmp/apply_extlinux_label.sh canary --dry-run; sudo bash /tmp/apply_extlinux_label.sh canary; sudo bash /tmp/apply_extlinux_label.sh status'
# cold power-cycle (serial capture running); Ubuntu boots as usual (default)
ssh xavier 'grep -o xavier_canary=1 /proc/cmdline; xxd /sys/firmware/efi/efivars/RootfsStatusSlotA-781e084c-a330-417c-b678-38e696380cb9'
```
Pass: `xavier_canary=1` is in `/proc/cmdline` and slot A is still `00000000`. **If the token is absent: extlinux is bypassed, STOP (G2)**,
run `sudo bash /tmp/apply_extlinux_label.sh canary --remove`. On pass: `... canary --remove` (no reboot needed; the next boot is the C0-clean one).

### Step 6 - add the label (board change #3, reversible), observe, do not select yet
```bash
ssh xavier 'sudo bash /tmp/apply_extlinux_label.sh render --partuuid a0000000-0000-4000-8000-000000000011'     # must equal xavier_os/scripts/usb/arch-usb.extlinux.snippet
ssh xavier 'sudo bash /tmp/apply_extlinux_label.sh add --partuuid a0000000-0000-4000-8000-000000000011 --dry-run'
ssh xavier 'sudo bash /tmp/apply_extlinux_label.sh add --partuuid a0000000-0000-4000-8000-000000000011; cat /boot/extlinux/extlinux.conf'
```
Cold power-cycle and **do nothing**: after 3 s (`TIMEOUT 30`) the DEFAULT, Ubuntu, boots. Read the capture log: the extlinux menu now lists two entries; note the key that selects
`Arch Linux ARM (USB key, stock kernel)` (L4TLauncher reads a digit key; the numbering base (0 or 1) is [INFERENCE] until this log is read).
Confirm Ubuntu is healthy and slot A is `00000000`.

### Step 7 - boot Arch (cold power-cycle, serial attached)
Start the spam loop immediately after applying power (the menu timeout is 3 s; `N` = the digit read in step 6):
```bash
for i in $(seq 1 100); do printf 'N' | sudo tee /dev/ttyUSB3 >/dev/null; sleep 0.2; done
```
Expected capture, in order [INFERENCE for the exact wording]: L4T boot options menu -> `Starting L4T initial RAM disk`, `Root device found: PARTUUID=<...>`, `Rootfs mounted over PARTUUID=...`,
`Switching from initrd to actual rootfs` -> kernel/systemd boot messages -> `xavier-board login:` on `ttyTCU0`.
If instead `ERROR: PARTUUID=... mount fail...` or `process_bash_reboot` text appears: **press ENTER within 30 s** to get the initrd shell (avoids the `sysrq-b` warm reset),
run `blkid; ls /dev/sd*; dmesg | tail -50`, then abort (section 7).

### Step 8 - verify Arch (ssh or serial login; serial serial-pw-file: <SERIAL_PW_FILE> on build-host)
Find the IP (DHCP, `ClientIdentifier=mac`, normally the board's usual `192.0.2.11`) and compare the ssh host key with the fingerprint in section 3 before trusting it.
```bash
ssh user@192.0.2.11 '
uname -r                                      # 5.10.216-tegra
cat /proc/cmdline                             # equals stock except root=PARTUUID=<...> (and no xavier_canary)
findmnt -no SOURCE,FSTYPE,OPTIONS /           # /dev/sda1 ext4 rw
lsmod | grep -E "nvgpu|nvmap"; ls /dev/nvhost-gpu /dev/nvmap
systemctl --failed; systemctl status nv-update-verifier --no-pager
xxd /sys/firmware/efi/efivars/RootfsStatusSlotA-781e084c-a330-417c-b678-38e696380cb9    # 07000000 00000000
sudo nvbootctrl dump-slots-info
systemd-analyze; journalctl -b -p warning --no-pager | head -60'
```
Pass: login works; kernel is `5.10.216-tegra`; cmdline differs only in `root=`; `nv-update-verifier.service` exited 0 (`nvbootctrl verify` ran) and `RootfsStatusSlotA` is `00000000`;
no `systemd` crash/emergency target. Record the capture file, `journalctl -b`, `systemctl --failed`, and `dmesg | grep -i -E "taint|old kernel|cgroup|bpf"` in the post-snapshot
(`docs/research/state-snapshots/post-phase-c-<date>.txt`) and as an appendix to this report. CUDA tests (`deviceQuery`, llama-bench) and the x10 reboot loop belong to Gate C, not to this step.

### Step 9 - back to Ubuntu
`sudo systemctl reboot` from Arch (warm reset: budget decrement, reset again by `nvbootctrl verify` in Ubuntu) or a cold power-cycle: the default entry is Ubuntu. Verify
`xxd` of slot A, `cat /proc/cmdline` (stock), and `sha256sum /boot/Image /boot/initrd` equal to step 3.

## 5. Rollback ladder

| Level | Situation | Action |
|---|---|---|
| R0 | Arch misbehaves but boots | reboot / power-cycle; the default is Ubuntu. No serial needed |
| R1 | `arch-usb` hangs or loops | the UEFI 5-minute watchdog resets (warm reset, spends budget): **cold power-cycle** instead; Ubuntu boots by default; unplug the key if you like |
| R2 | label should go away | `ssh xavier 'sudo bash /tmp/apply_extlinux_label.sh remove'` (byte-identical to the stock file if the canary is off), or `sudo cp -p /boot/extlinux/extlinux.conf.xavier-orig /boot/extlinux/extlinux.conf`; `sync` |
| R3 | hold should go away | `sudo apt-mark unhold nvidia-l4t-bootloader nvidia-l4t-kernel nvidia-l4t-init nvidia-l4t-initrd nvidia-l4t-kernel-dtbs` |
| R4 | board shows logo, then nothing; serial shows recovery boot | `RootfsStatusSlotA = 0xFF` (ADR 0003). With serial: UEFI menu (Esc at power-on) -> Device Manager -> NVIDIA Configuration -> L4T Configuration -> *OS chain A status* = Normal (and *L4T Boot Mode* = ExtLinux) [INFERENCE: path from report 05 2.3]. Without UEFI menu access: flash-initrd route of ADR 0003 (`scripts/hacks/uefi_vars_dump.py --set RootfsStatusSlotA=00000000`, backup `docs/research/state-snapshots/uefi_variables-mmcblk0p39-pre-fix-20261110.bin`). This is the paper drill of Gate C; counts toward G3 if it happens twice |
| R5 | `extlinux.conf` unreadable/corrupt | L4TLauncher falls back to the `kernel` partition boot path [INFERENCE, report 05 2.3 L2]; restore from `.xavier-prev-*` / `.xavier-orig` |

## 6. Why the budget matters in this procedure
`ValidateRootfsStatus` runs on **every** L4TLauncher start and decrements a retry counter that survives warm reset but not a power cycle (ADR 0003, report 05 1.2); 3 consecutive
boots (of any entry) without `nvbootctrl verify` mark slot A unbootable. Ubuntu resets it through `nv-l4t-bootloader-config`, Arch through `nv-update-verifier.service`. So: never chain failed
Arch attempts with warm resets, power-cycle in between, and read the slot value after each boot.

## 7. Abort criteria (stop, restore Ubuntu, write down what the capture shows)
- Canary absent after step 5 (G2). Any change in `sha256sum /boot/Image /boot/initrd` that we did not make. `RootfsStatusSlotA != 00000000` at any check.
- The key does not appear in `lsblk` or the read-only mount fails under Ubuntu (step 2).
- No serial capture / no `ttyUSB3` (do not boot anything without it).
- First failed or hung `arch-usb` boot (no login within 120 s, initrd mount error, kernel panic, systemd emergency mode): cold power-cycle, return to Ubuntu, analyse; **no second blind attempt**.
- `nv-update-verifier` fails or never runs on Arch (the lockout path). Do not continue to the reboot loop.
- Two RootfsStatus lockouts (G3), or any step needing UEFI-menu repair more than once.

## 8. Open risks [INFERENCE, to be settled by the first attempt]
1. NVIDIA's `exec chroot . /sbin/init 2` + systemd 262 (ALARM rolling) on 5.10 (floor); fallback: pin an older `systemd` in `IgnorePkg` (report 03 3.5), or a mkinitcpio-built initramfs that carries `xusb.bin` and a standard `switch_root`.
2. The initrd's 10 s window for a slow USB flash key (a Kingston DataTraveler 3.0 is bulk-only, not UAS). Fallback: a faster SSD in a UAS enclosure (master plan D3), or `rootdelay` handled in a custom initramfs.
3. `nvbootctrl verify` from Arch needs `/dev/mem` (`DEVMEM=y`, `IO_STRICT_DEVMEM` unset in the stock config) and efivarfs; the unit's `ConditionPathExists=/sys/firmware/efi/efivars` guards it.
4. `nvgpu`/`nvmap` autoload comes from `usr/lib/modules-load.d/nv.conf` (package `l4t-*`, `nvmap nvgpu pwm-fan ina3221` on Ubuntu); `systemd-modules-load` must find the copied modules.
5. DHCP lease: Ubuntu's NetworkManager profile "Wired connection 1" (`eth0`, `192.0.2.11/24`, gateway `192.0.2.1`) has no `ipv4.dhcp-client-id` set (NM's default is the MAC [INFERENCE]); the Arch side sends `ClientIdentifier=mac` to get the same lease. If the address differs, find it from the capture (`ip -br a` on the serial console) or `arp`.
6. A newer `nvidia-l4t-kernel` on Ubuntu (apt) changes `/boot/Image`; the key's `/usr/lib/modules/5.10.216-tegra` would no longer match (hence the hold).

## 9. Outcome 2026-11-11 (real run; supersedes the `[INFERENCE]` marks above where stated)

Evidence: `docs/research/state-snapshots/pre-phase-c-20261111.txt`, `post-phase-c-20261111.txt`; serial capture on build-host `~/xavier-build/serial/phase-c-20261111T153104Z.log` (started 15:31:04Z, taken with `stty` + `cat`
as in step 1; not committed); ADR 0006 (Accepted, Outcome), ADR 0007 (root-cause finding and fix). The serial password for `user` stays in build-host `~/xavier-build/usb/serial-password` (never committed).
**Phase C passed on the first attempt that got past Gate C0**: Arch Linux ARM booted from the USB key on the stock 5.10.216-tegra kernel via the extlinux label `arch-usb`. Ubuntu stays `DEFAULT`.

### 9.1 Sequence of events

1. Pre-snapshot (`pre-phase-c-20261111.txt`), `apt-mark hold nvidia-l4t-{bootloader,kernel,init,initrd,kernel-dtbs}` (step 4), canary `xavier_canary=1` on the stock label (step 5), cold power-cycle with serial capture.
2. **Gate C0 failed:** the token was not in `/proc/cmdline` and the serial log showed that L4TLauncher never read extlinux (excerpt 9.2). By the letter of step 5 / G2 this is "extlinux bypassed, STOP". The canary was removed again.
3. **Diagnosis.** The report-05/ADR 0003 explanation (RootfsStatusSlotA 0xFF) did not apply (slot A was `00000000`). The NVIDIA forum thread
   <https://forums.developer.nvidia.com/t/bsp-35-6-2-l4tlauncher-does-not-find-extlinux-conf/344359> describes the same three log lines and the cause: UEFI Ext4Dxe cannot mount ext4 with `metadata_csum_seed`
   (incompat 0x2000; UEFI debug log `[ext4] Unsupported features 2000`). The flash host's mke2fs (Fedora 44, 1.47.x) enables that feature (and `orphan_file`) by default. Both `/dev/nvme0n1p1` (`APP`, live root)
   and `/dev/mmcblk0p1` (eMMC leftover `APP` copy) had it. Because L4TLauncher fell back to the `kernel` partition, the board had been booting with the boot.img cmdline all along, which equals the stock extlinux
   cmdline, so the failure was invisible; this is also why every earlier "extlinux edit never worked" observation (2026-11-10) is explained by two causes, not one.
4. **Fix attempt on the live board.** Stock `tune2fs` 1.45.5 and `e2fsck` 1.45.5 refuse these filesystems (`orphan_file` = `FEATURE_C12`) and a mounted root cannot be changed anyway. Solution: Arch e2fsprogs 1.47.4 from
   `/srv/alarm/root`, staged in `/run/initramfs`, run by systemd-shutdown on `systemctl reboot` (`scripts/hacks/stage_fsfix_initramfs.sh`, subcommands `stage`, `test`, `clean`). Ubuntu's systemd 245 leaves the old root
   mounted read-only at `/oldroot`, so the script umounts it itself; then per device `e2fsck -fp`, `tune2fs -O ^metadata_csum_seed`, `e2fsck -fp`, sysrq reboot. Applied to both APP copies. The eMMC `extlinux.conf`
   was also touched during the canary work (backups `*.xavier-orig`, `*.xavier-prev-*`).
5. After the fix and a cold power-cycle: UEFI read extlinux (the canary token reached `/proc/cmdline`) and the L4T boot menu appeared (excerpt 9.2). Canary removed, `arch-usb` block added
   (`apply_extlinux_label.sh add --partuuid a0000000-0000-4000-8000-000000000011`, step 6; Ubuntu `DEFAULT primary` unchanged).
6. Cold power-cycle, **entry 1 (`arch-usb`) selected by a digit sent over the serial console** inside the 3.0 s window. Arch booted; results in 9.4 and in ADR 0006.
7. Return to Ubuntu: default entry; `/boot/Image` and `/boot/initrd` hashes unchanged; post-snapshot taken from the Arch side (`post-phase-c-20261111.txt`).

### 9.2 Serial excerpts (verbatim lines from the capture; timestamps and surrounding UEFI noise omitted)

Before the fix (every boot, extlinux ignored):
```
L4TLauncher: Attempting Direct Boot
Failed to open boot\extlinux\extlinux.conf: Not Found
L4TLauncher: Attempting Kernel Boot
```
After the fix (menu, two labels, 3 s timeout = `TIMEOUT 30`):
```
Press 0-1 within 3.0 s
```
The title line of the menu is the `MENU TITLE L4T boot options` of the file; entry 1 is `arch-usb` (`MENU LABEL Arch Linux ARM (USB key, stock kernel)`), so numbering is 0-based and entry 0 is the DEFAULT Ubuntu `primary` [INFERENCE for 0].

### 9.3 What differed from the plan (sections 1-8 above, master plan section 3)

| Plan said | Reality |
|---|---|
| Master plan Phase C label: no `INITRD` (USB/NVMe built in), `FDT` line | The stock `INITRD /boot/initrd` stays in the label (the xHCI firmware `nvidia/tegra194/xusb.bin` exists only in that initrd, `CONFIG_EXTRA_FIRMWARE=""`); no `FDT` line (finding 1 and 3 of section 1 were right, the boot confirmed finding 1) |
| Gate C0: canary absent means extlinux is bypassed (BOOTIMG mode), STOP (G2) | It was absent, but the cause was an unreadable filesystem (ext4 `metadata_csum_seed`), not BOOTIMG mode: extlinux works (`Attempting Direct Boot`) once UEFI can mount `APP`. Fixed without any `kernel`-partition write |
| Step 6: digit numbering is [INFERENCE] | `Press 0-1 within 3.0 s`; `arch-usb` is entry 1; L4TLauncher reads the digit from the serial console (`ttyTCU0`), not from USB or HDMI input |
| R5: unreadable `extlinux.conf` falls back to the `kernel` partition [INFERENCE] | Observed (excerpt 9.2) |
| ADR 0003 / 00 item 5: "extlinux never ran" = `RootfsStatusSlotA 0xFF` | Only the black-screen period (2026-08..11-10) was 0xFF; afterwards extlinux was ignored because of the ext4 feature. Two independent causes |
| Finding 4 (host mke2fs 1.47.3 features), prepared key without `orphan_file`/`metadata_csum_seed` | Correct for the key, but the same default had silently hit the board's own `APP` partitions |
| Step 2: read-only mount of the key under Ubuntu with the key hot-plugged | Needs the xHCI root hubs forced awake (next section) |

### 9.4 Results on the board (from the post-snapshot and ADR 0006)

`uname -r` 5.10.216-tegra; cmdline = stock with only `root=PARTUUID=9d816ae7-...`; `/` = `/dev/sda1 ext4 rw,noatime`; `nvgpu` + `nvmap` loaded; systemd 262.1-1-arch (warns about the 5.14 baseline kernel; no failed units; 9.9 s kernel + 20.0 s userspace);
`nv-update-verifier.service` exited 0 (`nvbootctrl verify`), `RootfsStatusSlotA` = `00000000`; CUDA 12.2 via compat on bare metal (`cuDriverGetVersion` 12020, `deviceQuery` sm_72 OK);
`llama-bench` Qwen3-8B Q4_K_M `-fa 1`: pp512 151.22 / tg128 9.07 tok/s vs Ubuntu host 151.12 / 9.04 (`MODE_15W_DESKTOP`). The snapshot's `nv-update-verifier` date (2026-10-18) is the wrong early system clock (real date 2026-11-11), not an error.

### 9.5 Operational notes learned

- **xHCI runtime PM / hot-plug:** on the running Ubuntu host the USB-A port does not detect a hot-plugged key until the xHCI root hubs are kept awake:
  `echo on | sudo tee /sys/bus/usb/devices/usb1/power/control /sys/bus/usb/devices/usb2/power/control` (not persistent). Not needed when the key is already present at boot (the L4TLauncher + initrd path found it). [Mechanism (runtime autosuspend of the root hubs) is an inference from the effect.]
- **`/dev/console` is not the serial port:** `/dev/console` maps to the LAST `console=` argument (`tty0`, the display); the serial console is `ttyTCU0`. Anything that must be seen on serial (the fsfix shutdown script, one-shot units) has to open `/dev/ttyTCU0` explicitly.
- **Serial menu input:** L4TLauncher selects menu items by a digit typed on the serial console. Spam the digit for the whole 3 s window after power-on (step 7 loop), then stop sending.
- **Clock:** the Arch boot's early system clock was wrong (the snapshot shows 2026-10-18 for units started at boot; the real date was 2026-11-11), so early journal timestamps and "since ... 3 weeks ago" lines are meaningless. Cause not investigated (RTC/`systemd-timesyncd` ordering) [INFERENCE].
- **Do not trust "extlinux bypassed" before checking the filesystem:** `dumpe2fs -h <APP> | grep -i features` must not list `metadata_csum_seed` (ADR 0007, `scripts/flash/check_ext4_uefi_features.sh`).

### 9.6 Still open

Gate C proper: reboot loop x10 from Arch, formal rollback drill, `DEFAULT` flip policy (D8). Phase D inherits two constraints: own initramfs must carry `xusb.bin` while booting from USB, and the ext4 feature gate for `APP` (master plan Phase D).
