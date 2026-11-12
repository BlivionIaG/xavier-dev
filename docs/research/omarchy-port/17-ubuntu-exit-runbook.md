# 17 - Ubuntu exit runbook: from Ubuntu 20.04 on the NVMe to Arch Linux ARM on the NVMe (track G, ADR 0011)

Author: UbuntuExit, 2026-11-12. Goal (user, repeated 2026-11-12): "move out of Ubuntu 20.04". Charter: success criterion **S8**, track **G**.
Decision and alternatives: `docs/decisions/0011-retire-ubuntu-2004.md`. Tooling: `xavier_os/scripts/migrate/` (`backup_ubuntu_rootfs.sh`, `migrate_nvme_to_arch.sh`, `verify_nvme_arch.sh`, `common.sh`, `test_migrate_fixture.sh`).

**State of this document: EXECUTED on the real board on 2026-11-12 (section 11). Ubuntu 20.04 is retired from the NVMe: `/dev/nvme0n1p1` now boots Arch Linux ARM by default, 11 of 11 boots passed, a verified 22.7 GB backup of Ubuntu is on build-host; the cold boot without the key and the eMMC copy are still open (section 9).** Everything in sections 2-8 was prepared and rehearsed first on loop-device fixtures on build-host (section 8, 158 checks, green after the real-run fixes too).

## 1. What happens, in one paragraph

Boot the board from the Arch USB key (label `arch-usb`, so `/dev/nvme0n1p1` is not mounted). Stream a **verified backup** of the Ubuntu rootfs to build-host (sha256 on both sides plus `tar --compare` against the read-only source). Stage the boot payload and a trial `extlinux.conf` (DEFAULT stays the key). Erase everything on APP except the boot payload (the entire `/boot`, 142 MB), the models and a moved copy of Ubuntu's home, and clone the key's rootfs into it with `rsync`. **The filesystem is never recreated**: same UUID, same PARTUUID, same features (no `mkfs`, no `tune2fs`; UEFI's Ext4Dxe keeps reading it, ADR 0007). Fix up `fstab`/identity, verify, boot the NVMe once from the menu (`primary`), run the post-boot checklist, 10 reboots, then flip `DEFAULT` to `primary`. The key stays as rescue. Rollback exists after every step.

```
 Mac ──ssh -A──▶ board (booted from the key, APP unmounted)             build-host
                   backup_ubuntu_rootfs.sh ── tar|zstd|ssh ───────────▶ ~/xavier-build/backup/<name>/
                   migrate_nvme_to_arch.sh  preflight → stage-boot → wipe-and-extract → fixup → verify
                   reboot, serial menu digit 0 (primary = NVMe Arch) ◀── ~/xavier-build/e1_serial.sh pick 0
                   verify_nvme_arch.sh, 10x reboot loop, set-default primary
```

## 2. Go / no-go checklist (every line must be YES before step 8; owner in brackets)

| # | Item | Who | Note |
|---|---|---|---|
| G1 | E2 (or any other boot test) is finished and the board is free; nobody else holds `/dev/ttyUSB3` | Main | the serial reader is single-user |
| G2 | The USB key is plugged in and bootable (`arch-usb` booted within the last day) | operator | it is both the tool host and the rescue medium |
| G3 | build-host has >= 120 GB free (`df -h ~`) and `~/xavier-build/backup/` is writable | operator | expected archive 15-25 GB compressed, 322 GB were free on 2026-11-12 |
| G4 | The user accepts that **`/mnt/llm-models` (29 GB) stays in place and is NOT in the backup** (re-downloadable), and that Ubuntu's `/home/user` is moved to `/home/user/ubuntu-backup`, not deleted | **user** | `--include-models` adds the models to the archive (about +29 GB on build-host) |
| G5 | The user accepts that Ubuntu is gone after step 10 unless `rollback --full` is run (it restores from the archive in about 20-40 min [INFERENCE]) | **user** | the irreversible point is deleting the archive, which no script does |
| G6 | The user can answer a physical request within the window (cold power-cycle after a hang; one optional key-unplug drill) | **user** | none is needed on the happy path |
| G7 | The tooling self-test on build-host is green on the day (step 0) | operator | 158 checks, about 45 s |
| G8 | Steps 3-7 passed (backup verified twice, restore rehearsal on build-host, preflight green) | operator | step 8 is the point of no return for the cheap rollback |
| G9 | A second copy of the archive is wanted? (build-host is the only copy) | **user** | optional `rsync` to another host; not scripted |
| G10 | The user agrees that the eMMC stale Ubuntu copy (`mmcblk0p1`) is **not touched** now and is reduced to a boot-only mirror in step 17 after 14 days | **user** | ADR 0011 decision 6 |

## 3. Cast and names

- `MIBI='ssh -i ~/.ssh/<ANSIBLE_KEY> builder@192.0.2.50'` (shell variable used below for "run this on build-host"); all heavy work there under `nice -n 19`, at most 4 CPUs, in `~/xavier-build/UbuntuExit/` (tooling copy) and `~/xavier-build/backup/` (archives).
- `ARCH='ssh -o HostKeyAlias=xavier-arch user@192.0.2.11'` (the Arch host key `<SSH_HOSTKEY_FP_2>` is the same before and after the migration, so this alias keeps working; the Ubuntu key differs).
- Serial: build-host `~/xavier-build/e1_serial.sh start NAME | pick DIGIT [SECS] | await REGEX [SECS] | show [N] | stop` (115200 8N1 on `/dev/ttyUSB3`, `ttyTCU0`). The serial password is never printed.
- extlinux menu digits are 0-based (`grep -n '^LABEL' /boot/extlinux/extlinux.conf`). Today: `0 primary` (Ubuntu), `1 arch-usb`, `2 arch-mainline-L1`, `3 arch-mainline-L2`. After step 9 `primary` is the NVMe Arch.
- State on the key: `/var/lib/xavier-migrate/` (backup record, `stage-boot.done`, `boot-payload.tar`, `boot-payload.sha256`); it lives on the key, not on APP.
- Tool env: `XAVIER_STATE_DIR`, `XAVIER_MNT` (default `/mnt/xavier-nvme-app`), `BACKUP_DEST_HOST` (default `builder@192.0.2.50`), `BACKUP_DEST_DIR` (default `xavier-build/backup`), `BACKUP_SSH_OPTS`. The scripts run on the board; `XAVIER_HOST` (stale default `user@192.0.2.10`, use `XAVIER_HOST=xavier` per AGENTS.md) matters only for the repo's host-side helpers.

## 4. The sequence at a glance

| Step | Where | What | Time [INFERENCE unless measured] | Abort if | Undo |
|---|---|---|---|---|---|
| 0 | build-host | tooling self-test | 45 s (measured) | any FAIL | none needed |
| 1 | board | reboot into the key (`pick 1`) | 3 min | no login in 150 s: cold cycle (physical ask) | none |
| 2 | Mac to key | copy scripts, check tools, agent | 2 min | a tool missing, no agent | none |
| 3 | key | `backup ... --dry-run` | 2 min | guards red | none |
| 4 | key to build-host | **backup** (`tar|zstd|ssh`, sha256, `tar --compare`) | 15-40 min (40 GB read; 1 GbE caps the compressed stream at about 110 MB/s) | pipeline rc != 0, sha mismatch, compare differs | delete the partial archive on build-host |
| 5 | build-host | independent re-verification | 5-10 min | any mismatch | repeat step 4 |
| 6 | build-host | restore rehearsal into a scratch directory | 20-40 min, 45 GB scratch | extraction error, missing files | repeat step 4 |
| 7 | key | `preflight --recheck-remote`, `plan` | 5 min | any FAIL | none |
| 8 | key | **GO/NO-GO** (section 2) | - | any NO | - |
| 9 | key | `stage-boot` (payload copy on the key, trial extlinux) | 2 min | any FAIL | `rollback --boot-only` |
| 10 | key | `wipe-and-extract` (**destructive**, resumable) | 10-25 min | any FAIL, rsync error | re-run (resume) or `rollback --full` |
| 11 | key | `fixup`, `verify --deep` | 5-10 min | any FAIL | re-run `fixup`; `rollback --full` |
| 12 | board | first NVMe boot: reboot, menu digit `0` | 3 min | no login in 150 s: cold cycle, digit `1` (key), diagnose | `rollback --boot-only`/`--full` from the key |
| 13 | NVMe Arch | `verify_nvme_arch.sh --cuda --bench` | 5 min | any FAIL | go to the key (digit 1) |
| 14 | build-host to NVMe Arch | reboot loop x10 | 25-30 min | any iteration fails | go to the key |
| 15 | NVMe Arch | `set-default primary`, reboot without pressing | 5 min | no login | key (digit 1), `set-default arch-usb` |
| 16 | optional | key unplugged cold boot (physical) | 5 min | no login | re-plug key, cold cycle |
| 17 | NVMe Arch | after 14 days: eMMC copy to a boot-only mirror, cleanups, S8 snapshot | 20 min | - | restore from backup |

Total happy path from step 1 to step 15: about 1.5-3 h, mostly unattended copy time.

## 5. Steps with commands and expected output

Expected-output excerpts below are from the fixture runs (section 8); on the board the sizes, hashes and UUIDs differ and the timings are what we want to learn.

### Step 0 - tooling self-test (build-host, no board)
```bash
rsync -a --relative scripts/flash/make_mke2fs_conf.sh xavier_os/scripts/usb/apply_extlinux_label.sh xavier_os/scripts/migrate/ \
  -e 'ssh -i ~/.ssh/<ANSIBLE_KEY>' builder@192.0.2.50:xavier-build/UbuntuExit/repo/        # from the repo root
$MIBI 'df -h ~ | tail -1; cd ~/xavier-build/UbuntuExit/repo && nice -n 19 sudo bash xavier_os/scripts/migrate/test_migrate_fixture.sh | tail -3'
```
Expected: `RESULT: 158 passed, 0 failed`. The test touches only a loop device it creates and a directory under `/var/tmp`; it never touches `nvme0n1`, `/dev/sdb` or `/dev/ttyUSB*`.

### Step 1 - boot into the key
```bash
$MIBI '~/xavier-build/e1_serial.sh start ubuntu-exit-1'            # one reader, fresh log
$MIBI '~/xavier-build/e1_serial.sh show 5'                           # the reader is running (arch-usb is digit 1 in today's label order, section 3)
ssh xavier 'sudo reboot'                                           # from whatever is running; or press the board button / cold cycle
$MIBI '~/xavier-build/e1_serial.sh pick 1 300'                     # sends 1 inside L4TLauncher's 3 s window
$MIBI '~/xavier-build/e1_serial.sh await "login: " 150'
```
Expected: `login:` within about 60 s of the menu key. Confirm: `$ARCH 'findmnt -no SOURCE,FSTYPE /; grep -o "root=[^ ]*" /proc/cmdline'` -> `/dev/sda1 ext4` and `root=PARTUUID=a0000000-0000-4000-8000-000000000011`. **Abort** if it is not the key. A missed key lands in Ubuntu: just reboot again.
Physical ask P1 (optional, recommended once): cold power-cycle (DC off >= 10 s) before this step to start with a full UEFI retry budget; the verify service restores it after every good boot, so it is not needed between steps.

### Step 2 - scripts, tools, agent (Mac)
```bash
ssh-add ~/.ssh/<ANSIBLE_KEY>                                  # the board holds no key to build-host; the agent is forwarded
scp -o HostKeyAlias=xavier-arch -r xavier_os/scripts/migrate user@192.0.2.11:migrate    # -> /home/user/migrate (persistent; it is cloned into the NVMe rootfs with the home directory)
ssh -A -o HostKeyAlias=xavier-arch user@192.0.2.11
# on the key:
sudo --preserve-env=SSH_AUTH_SOCK ssh -o BatchMode=yes builder@192.0.2.50 'echo agent-ok; df -h ~ | tail -1'
for t in tar zstd rsync e2fsck dumpe2fs ssh ssh-keygen sha256sum findmnt blkid lsblk xxd awk cmp; do command -v $t >/dev/null || echo MISSING $t; done
lsblk -o NAME,SIZE,FSTYPE,PARTUUID,MOUNTPOINTS /dev/nvme0n1 | head -4     # nvme0n1p1 must have NO mountpoint
```
Expected: `agent-ok` and a free-space line; no `MISSING`; `nvme0n1p1 ... a0000000-0000-4000-8000-000000000012` unmounted. **Abort** on a missing tool (`pacman -S` it from the key; zstd/rsync/tar are in the rootfs tarball's tool list [verified from the tarball's `usr/bin` listing on 2026-11-12]) or when agent forwarding does not survive `sudo` [INFERENCE: untested as root on the key].

### Step 3 - backup dry run (key)
```bash
sudo --preserve-env=SSH_AUTH_SOCK bash ~/migrate/backup_ubuntu_rootfs.sh backup --dry-run
```
Expected (fixture): guards PASS (booted from the key, target PARTUUID/ext4/no forbidden feature, not mounted), `source: Ubuntu_20.04.6_LTS fs UUID ..., used N GiB, excluded [mnt/llm-models] 29 GiB`, the remote free space line, and `DRY-RUN: would run: tar --create --numeric-owner --xattrs --xattrs-include=* --acls --one-file-system --format=posix --exclude=./mnt/llm-models -C /mnt/xavier-nvme-app -f - . | zstd -T0 -3 | tee >(sha256sum) | ssh builder@192.0.2.50 'cat > ...partial'`. Nothing is written (verified by a filesystem hash in the test).

### Step 4 - the backup (key to build-host) - the long step
```bash
sudo --preserve-env=SSH_AUTH_SOCK bash ~/migrate/backup_ubuntu_rootfs.sh backup --name ubuntu2004-$(date -u +%Y%m%d)
```
What it does: read-only mount of APP; manifest of the source (`find` count); `tar | zstd | tee(sha256) | ssh "cat > .partial"`; remote `sha256sum` equals the local stream sha256; `mv .partial` to the final name; the archive is read back from build-host and `tar --compare`d against the read-only source; member count == source object count; only then `backup-<name>.verified` is written (also copied next to the archive). Expected tail:
```
backup_ubuntu_rootfs.sh: stored 61890851 bytes, sha256 3fce2e3e... identical on both sides
backup_ubuntu_rootfs.sh: tar --compare: OK, 370 members == 370 source objects (0 s)
backup_ubuntu_rootfs.sh: == BACKUP VERIFIED
backup_ubuntu_rootfs.sh: archive  : builder@192.0.2.50:xavier-build/backup/<name>/<name>.tar.zst
backup_ubuntu_rootfs.sh: fs UUID  : <UUID>  (migrate_nvme_to_arch.sh wipe-and-extract needs: --confirm <UUID>)
```
(fixture numbers). **Abort** on any `ERROR`: no record is written, so `migrate` refuses. `pipeline failed` leaves `.partial` on build-host (delete it). The record binds to the filesystem UUID and to a write-time fingerprint of APP: if APP is mounted read-write by anything afterwards, the migration refuses and a new backup is needed. Keep `--name` stable (a re-run with the same name refuses to overwrite).
Time budget [INFERENCE]: about 40 GB read from the NVMe, `zstd -3` multi-threaded, about 20 GB compressed over 1 GbE, then the same again for the read-back compare: 15-40 min. Record the real numbers in the post snapshot.

### Step 5 - independent re-verification (build-host, not from the board)
```bash
$MIBI 'cd ~/xavier-build/backup/<name> && ls -l && cat <name>.verified | grep -E "^(ARCHIVE_SHA256|ARCHIVE_BYTES|COMPARE|SOURCE_OBJECTS|EXCLUDES|FS_UUID)=" \
  && nice -n 19 sha256sum -c <name>.tar.zst.sha256 && nice -n 19 zstd -tq <name>.tar.zst && echo ZSTD-OK \
  && nice -n 19 sh -c "zstd -dc <name>.tar.zst | tar -t | wc -l"'
```
Expected: `<name>.tar.zst: OK`, `ZSTD-OK`, member count >= `SOURCE_OBJECTS`. (The script's `verify` does the sha256 on the remote side again: `sudo --preserve-env=SSH_AUTH_SOCK bash ~/migrate/backup_ubuntu_rootfs.sh verify`.)

### Step 6 - restore rehearsal on build-host (recommended, no board)
```bash
$MIBI 'mkdir -p ~/xavier-build/UbuntuExit/restore-test && cd ~/xavier-build/UbuntuExit/restore-test && df -h . | tail -1 \
  && nice -n 19 sh -c "zstd -dc ~/xavier-build/backup/<name>/<name>.tar.zst | sudo tar -x --numeric-owner --xattrs --xattrs-include=\"*\" --acls -p -C ." \
  && head -3 etc/os-release && ls usr/bin/apt etc/lsb-release && sudo getfacl -p etc 2>&1 | head -3'
$MIBI 'sudo rm -rf ~/xavier-build/UbuntuExit/restore-test'          # frees 45 GB again
```
Expected: `Ubuntu 20.04` in `os-release`; extraction without errors. This proves the archive is a complete, extractable Ubuntu 20.04 root (the same pipeline `rollback --full` uses). It cannot prove the board boots it after a restore: only the fixtures and the stage-boot payload copy cover that.

### Step 7 - preflight and plan (key; read-only)
```bash
sudo --preserve-env=SSH_AUTH_SOCK bash ~/migrate/migrate_nvme_to_arch.sh preflight --recheck-remote
sudo bash ~/migrate/migrate_nvme_to_arch.sh plan
```
Expected tail of `preflight`: `PASS booted from the rescue key`, `PASS target ... no forbidden feature [...]`, `WARN orphan_file is set (compat feature ...)` (expected on the real APP), `PASS backup record ...: COMPARE=OK, fs UUID matches, target unchanged since`, `PASS remote archive re-verified`, `PASS source ...: Arch, host key SHA256:AV5qCNd8..., user user, stock modules, nv-update-verifier, keyring`, `PASS target phase: ubuntu`, `PASS target is Ubuntu 20.04`, `PASS /boot/Image and /boot/initrd are the known stock 5.10.216-tegra files`, `PASS extlinux.conf valid ... 4 labels (or 3 if E2 has not staged L2)`, `== preflight: N pass, 0 fail`. `plan` prints the filesystem UUID to pass as `--confirm`, the sizes, the list of kept paths and the extlinux diff (only `DEFAULT` and the mainline labels' root PARTUUID/menu text change). **Abort** on any FAIL; every guard message names the fix (examples in section 8).

### Step 8 - GO / NO-GO (section 2). Decide here.

### Step 9 - stage-boot (key)
```bash
sudo bash ~/migrate/migrate_nvme_to_arch.sh stage-boot --dry-run
sudo bash ~/migrate/migrate_nvme_to_arch.sh stage-boot --yes
```
Effects: `extlinux.conf.ubuntu-premigrate` copy on APP; `boot-payload.tar` (+ sha256 manifest) on the key; `extlinux.conf` becomes `DEFAULT arch-usb`, mainline labels point at the NVMe PARTUUID with `(NVMe,` in the menu text, `primary` and `arch-usb` blocks byte-identical to before; written atomically (temp file, `cmp`, rename, `sync`, `extlinux.conf.migrate-prev-<ts>` kept). The payload copy is made once and never overwritten by a re-run. Expected: `stage-boot done: DEFAULT is now arch-usb (the key), mainline labels point at the NVMe ...`. Undo: `rollback --boot-only --yes` (restores payload and the pre-stage file from the key's copy).

### Step 10 - wipe-and-extract (key) - DESTRUCTIVE
```bash
sudo bash ~/migrate/migrate_nvme_to_arch.sh wipe-and-extract --dry-run          # lists every rm and the rsync; changes nothing
sudo bash ~/migrate/migrate_nvme_to_arch.sh wipe-and-extract --yes --confirm <UUID printed by plan>
```
Order of operations: all guards; phase marker `/.xavier-migrate-state` = `wiping`; Ubuntu's `/home/user` moved to `/home/user/ubuntu-backup`; remove every top-level entry except `mnt/llm-models`, `boot` (all of it), `lost+found`, the marker and the moved home; `rsync -aHAX --numeric-ids -x` of the key's rootfs (excluding `proc sys dev run tmp mnt/* boot/* var/cache/pacman/pkg var/tmp journal gpg sockets`); marker `extracted`. Interrupted anywhere (power loss, ssh drop): run the same command again, it resumes (`wiping` re-wipes what remains, `extracted` re-syncs); a completed migration is never wiped again without `--redo`. The boot payload is never removed, so a reboot after an interruption still reaches the menu and the key. Expected tail: `PASS clone complete; phase is now 'extracted'`, then `next: fixup --yes, then verify`. Measured on the board: erase under 45 s, clone of 8.6 GB 2.5 min. In `--dry-run` the clone's `rsync -n` reports rc 23 ("could not make way for new symlink usr/sbin"): nothing was erased, so the old Ubuntu directories block the Arch symlinks; this is expected and only a WARNING in dry-run.

### Step 11 - fixup and verify (key)
```bash
sudo bash ~/migrate/migrate_nvme_to_arch.sh fixup --yes
sudo bash ~/migrate/migrate_nvme_to_arch.sh verify --deep
```
`fixup` writes `fstab` (`UUID=<APP UUID> / ext4 ...`), checks/keeps the key's identity (hostname, machine-id, host keys `SHA256:AV5qCNd8...`, user uid 1000 + `authorized_keys` + shadow hash, sudoers), confirms modules for `5.10.216-tegra` and `6.18.63-xavier1`, that `nv-update-verifier.service` is enabled, writes `/etc/xavier-nvme-release` (with the archive sha256 and name) and removes `/etc/xavier-usb-release`, copies the backup record into `/var/lib/xavier-migrate/` of the new rootfs. Idempotent (a second run changes no file; tested). `verify --deep` also runs `e2fsck -fn`, checks no Ubuntu remnants, no `metadata_csum_seed`, a clean journal, and does an `rsync -c` dry run key -> NVMe. Expected: `== verify: 33 pass, 0 fail, 1 warn` (the warn is `orphan_file`). **Abort** on any FAIL; `rollback --full` returns Ubuntu.

### Step 12 - first NVMe boot (board)
```bash
$ARCH 'sudo systemctl reboot'                              # still the key; DEFAULT is arch-usb
$MIBI '~/xavier-build/e1_serial.sh start nvme-first-1; ~/xavier-build/e1_serial.sh pick 0 300'    # 0 = primary = the NVMe Arch
$MIBI '~/xavier-build/e1_serial.sh await "login: " 150'
$ARCH 'findmnt -no SOURCE,FSTYPE /; lsblk -no PARTUUID $(findmnt -no SOURCE /); ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub'
```
The key must stay plugged in (DEFAULT is `arch-usb` during the trial; with the key absent that label waits for the root device forever and warm-resets, burning the retry budget; the cure is the serial menu digit `0`). Expected: `login:` in about 60 s; `/dev/nvme0n1p1 ext4`; PARTUUID `0622fda8-...`; host key `SHA256:AV5qCNd8...` (no ssh warning on the alias `xavier-arch`). **Abort** if there is no login within 150 s: physical ask P2 = cold power-cycle (DC off >= 10 s), at the menu press `1` (the key), then `sudo bash ~/migrate/migrate_nvme_to_arch.sh verify` and read the serial log (`e1_serial.sh show 200`); roll back with `rollback --boot-only` (restores the stock payload and the pre-stage `extlinux.conf`) or `rollback --full`.

### Step 13 - post-boot checklist (NVMe Arch)
```bash
sudo bash ~/migrate/verify_nvme_arch.sh --cuda --bench /mnt/llm-models/<Qwen3-8B-Q4_K_M>.gguf | tee /tmp/post-nvme.txt
```
(`~/migrate` came along in the cloned home directory; the models are in `/mnt/llm-models`, kept in place.) Checks: root PARTUUID == NVMe APP and `rw`, cmdline `root=`, `fstab` UUID == running root UUID, no `metadata_csum_seed` and no forbidden features, identity (hostname, host key, user, `authorized_keys`, sudoers, machine-id, sshd active, MAC), `/boot/Image` and `/boot/initrd` sha256, extlinux validity and label roots, no Ubuntu remnants, `nv-update-verifier` ran this boot and exited 0, `RootfsStatusSlotA = 0700000000000000` (efivar), `nvbootctrl` slot 0 normal, `nvgpu`/`nvmap` loaded and `/dev/nvhost-gpu`, `is-system-running`, no failed units, dmesg without `EXT4-fs error|BUG|Oops|Call trace|blk_update_request|I/O error|nvme timeout`, rescue key present. `--cuda`: `deviceQuery` PASS and a 7.2 device (CUDA 12.2 compat environment). `--bench`: llama-bench pp512/tg128 within 5 % of the Phase C numbers 151.22 / 9.07 tok/s (MODE_15W_DESKTOP; no `nvpmodel` change is made). Expected last line: `== verify_nvme_arch: N pass, 0 fail, 0 warn`. Save the output as `docs/research/state-snapshots/post-nvme-<date>.txt` (it contains no secret). The static mode used by the fixtures (`--static --root DIR`) ran 18 checks, 18 pass.

### Step 14 - reboot loop x10 (build-host, against the NVMe Arch)
Run from a workstation that can ssh to the board and to build-host (it only reboots the board; serial is touched only through `e1_serial.sh` on build-host, never directly). Start the single serial reader first (`~/xavier-build/e1_serial.sh start nvme-loop`).
```bash
xavier_os/scripts/migrate/reboot_loop.sh --count 10 --digit 0     # DEFAULT is still arch-usb: press 0 (the NVMe) on every boot
xavier_os/scripts/migrate/reboot_loop.sh --count 1 --digit ''     # after step 15: no key press, DEFAULT boots the NVMe
```
(`ARCH_SSH` / `BUILD-HOST_SSH` / `LOGIN_MAX_S` env vars adjust the transports; `--dry-run` prints the plan.) Each boot: `e1_serial.sh pick` presses the menu digit, `await 'login: '` measures the serial login, then the script waits for ssh with a new boot id and checks root, slot A, verifier, `is-system-running`, failed units, dmesg and nvgpu. Pass for all 10 (report 08): `login:` within 120 s; root is `/dev/nvme0n1p1`; slot A `0700000000000000`; verify service exit 0; 0 failed units; `running`; no EXT4/NVMe errors; `nvgpu` loaded. The first failure stops the loop: go to the key (digit 1), investigate, no further reboots into the NVMe until understood. Run on the real board: 10/10 PASS (section 11).

### Step 15 - promote DEFAULT (NVMe Arch)
```bash
sudo bash ~/migrate/migrate_nvme_to_arch.sh set-default primary --yes
sudo systemctl reboot       # no key press: L4TLauncher boots DEFAULT after TIMEOUT 30 (3 s)
```
Only a system that booted from the NVMe may do this (the script refuses from the key unless `XAVIER_FORCE_PROMOTE_FROM_KEY=1`). Expected: `DEFAULT is now 'primary' (menu digit 0)`; only the `DEFAULT` line of `extlinux.conf` changes (tested). After the reboot: `verify_nvme_arch.sh` again, `DEFAULT is primary (the NVMe Arch): final layout`. Undo from the key or the NVMe: `set-default arch-usb --yes`.
Mainline: `arch-mainline-L1/L2` now boot the NVMe root; to try them from here use `pick 2` / `pick 3` (the ladder stays under ADR 0009; L2 is E2's approval, not this runbook's).

### Step 16 - key unplugged drill (optional, physical ask P3)
Unplug the key, cold power-cycle, nothing pressed. Expected: login on the NVMe Arch within about 60 s, `verify_nvme_arch.sh` passes with `WARN the rescue key is NOT plugged in` as the only warning. This proves "the NVMe boots alone"; re-plug the key afterwards (it stays the rescue medium).

### Step 17 - closing S8 (after 14 days of stable NVMe use; needs its own go from the user)
1. Keep the backup (`~/xavier-build/backup/<name>/`) at least 14 more days; deletion is manual, never scripted.
2. **eMMC stale copy** (`/dev/mmcblk0p1`, PARTUUID `531f40e9-...`; ADR 0011 decision 6), from the NVMe Arch, read-only first:
```bash
sudo mkdir -p /mnt/emmc-app && sudo mount -o ro /dev/mmcblk0p1 /mnt/emmc-app
head -3 /mnt/emmc-app/etc/os-release; du -sh --one-file-system /mnt/emmc-app; sudo dumpe2fs -h /dev/mmcblk0p1 | grep -i features
sudo tar --format=posix --numeric-owner --xattrs --acls -C /mnt/emmc-app -cf - etc boot/extlinux | zstd -3 | ssh builder@192.0.2.50 "cat > ~/xavier-build/backup/emmc-app-etc-$(date -u +%Y%m%d).tar.zst"
sudo umount /mnt/emmc-app; sudo mount /dev/mmcblk0p1 /mnt/emmc-app
sudo find /mnt/emmc-app -mindepth 1 -maxdepth 1 ! -name boot ! -name lost+found -exec rm -rf --one-file-system {} +
sudo rsync -aHAX --numeric-ids --delete /boot/ /mnt/emmc-app/boot/ && sync && sudo umount /mnt/emmc-app && sudo e2fsck -fn /dev/mmcblk0p1
```
No `mkfs`/`tune2fs` (same UEFI feature rule). Result: if UEFI ever reads this APP it finds the same menu and `root=/dev/nvme0n1p1`, never an Ubuntu. **Not run, not scripted, [INFERENCE] about the read order**; do it only with the user's go.
3. Optional: delete `/home/user/ubuntu-backup` and the unused models when no longer wanted.
4. Final snapshot `docs/research/state-snapshots/post-ubuntu-exit-<date>.txt` (`lsblk`, `dumpe2fs -h`, `verify_nvme_arch.sh`, `nvbootctrl dump-slots-info`, the loop log summary); tick S8 in the charter and update track G.

## 6. Rollback and recovery matrix

| Situation | What it means | Action |
|---|---|---|
| Any guard FAIL in steps 3-11 | nothing written yet (or resumable) | read the message, fix, re-run; guards are read-only |
| Backup pipeline fails / sha or compare mismatch | no record written | delete `.partial`, re-run; migration stays blocked |
| `stage-boot` done, change of mind | boot files copied, trial extlinux | `rollback --boot-only --yes` restores payload and pre-stage `extlinux.conf` byte-identically (tested) |
| Interrupted `wipe-and-extract` | marker `wiping`/`extracted`, payload intact | re-run the same command (resume); or `rollback --full` |
| Verify FAIL after clone | content wrong | `fixup` again; else `rollback --full --yes --confirm <UUID>` (restores Ubuntu from build-host, re-verifies by `tar --compare`, byte-identical on fixtures) |
| First NVMe boot hangs | kernel/initrd cannot mount root, or UEFI/extlinux issue | cold power-cycle (P2), menu `1` (key), diagnose from the key; `rollback` as needed. The stock `Image`/`initrd` on APP are unchanged, so `arch-usb` boots as before |
| UEFI shows no menu / falls to `kernel` partition | extlinux unreadable (feature or journal problem) | physical recovery per ADR 0003 (UEFI menu, boot the key); then `dumpe2fs -h` and `e2fsck -fn` from the key; this is the failure the script tries hardest to prevent (no mkfs, clean unmount, atomic file) |
| Key lost or broken during the trial | DEFAULT `arch-usb` waits | serial menu digit `0` boots the NVMe; or flip with `set-default primary` once booted from the NVMe |
| Wanted: Ubuntu back | any time before the archive is deleted | key: `rollback --full --yes --confirm <UUID>`; ~20-40 min [INFERENCE]; boot payload stays in place during the restore (a power loss mid-restore still leaves a valid `extlinux.conf`) |
| Backup record says "written after the backup" | something mounted APP read-write (booting Ubuntu counts) | take a new backup; the guard exists so the archive always matches what is wiped |

## 7. Guards (summary; each tested negative is in section 8)

root; running from the key (PARTUUID and `root=PARTUUID=` in `/proc/cmdline`); the root device is not the target; target is exactly `/dev/nvme0n1p1` with PARTUUID `0622fda8-...`, ext4, >= 400 GiB (real APP 458 GB), no `metadata_csum_seed` (or other forbidden feature); target not mounted anywhere and nothing mounted on or below the mountpoint; no pacman lock; a backup record with `COMPARE=OK` for **this** filesystem UUID whose fingerprint (UUID, last write time, free blocks/inodes, mount count) says APP was not written since; `--yes`, and `--confirm <UUID>` for wipe/rollback; the source (the key) is Arch with the expected host key, user uid 1000, `authorized_keys`, stock modules, `nv-update-verifier`, keyring; boot files are the known stock 5.10.216-tegra (`Image` sha256 `29ba7487...`, `initrd` `b9001f2e...`); `extlinux.conf` valid with the `arch-usb` rescue label; the journal clean (no `needs_recovery`); phase marker consistent. In test mode only `/dev/loopNpM` is accepted as target; in production only `/dev/nvme0n1p1`: a fixture can never touch a real disk and the other way round.

## 8. Recorded test output (fixtures on build-host, 2026-11-12)

Command: `cd ~/xavier-build/UbuntuExit/repo && nice -n 19 sudo bash xavier_os/scripts/migrate/test_migrate_fixture.sh` (copies of the repo scripts; fixture = 2 GiB sparse GPT image, partition 1 `APP` with the board's PARTUUID, ext4 built with `scripts/flash/make_mke2fs_conf.sh` + `orphan_file` like the real APP, an Ubuntu-20.04-like tree with xattrs/ACLs/hard links/fifo/device node/sparse file/odd names/setuid, the real `extlinux.conf` of the board (4 labels), kept models, and an Arch "key root" directory with host key, modules, units). Three consecutive runs: **`RESULT: 158 passed, 0 failed`** each (about 45 s per run, no loop device or mount left behind). Four worlds:

- **A happy path + rollback** (backup with xattr/ACL/default ACL/capability/setuid checks; preflight; stage-boot dry-run changes nothing, real run, idempotent re-run; `extlinux.conf` label order/DEFAULT/blocks byte-identical/mainline roots re-pointed, parsed by the repo's own `apply_extlinux_label.sh status`; wipe-and-extract dry-run changes nothing, kept models byte-identical, Ubuntu home moved, the entire `/boot` survived, machine state not cloned; resume; fixup idempotent (second run changes no file); `verify --deep`; `verify_nvme_arch.sh --static` 18 pass and a FAIL on an Ubuntu-looking tree; `set-default` refused from the key, accepted from a simulated NVMe root, only `DEFAULT` changes; `rollback --boot-only`; `rollback --full` and the restored tree compared against a block-level copy of the pristine image with `rsync -aHAXnc` (content, owner, mode, xattr, ACL, links): **no difference**; special files, `e2fsck -fn`, no `metadata_csum_seed`; then the whole migration a second time).
- **B guards:** production mode refuses an `XAVIER_TARGET_DEV` override and a non-key host; test mode refuses non-loop targets; `COMPARE=SKIPPED` record refused; root device == target; wrong key PARTUUID; cmdline without the key root; wrong target PARTUUID; target too small; target mounted elsewhere; a subtree mounted below the mountpoint; other ssh host key; missing `nv-update-verifier`; pacman lock; unexpected stock `Image`; **target written after the backup refused by preflight and stage-boot (nothing changed)**; a flipped byte in the archive detected by `verify` and by `rollback --full` **before** anything is wiped (filesystem hash unchanged); target neither Ubuntu nor a migration refused; wipe without `--yes`, without `--confirm`, with a wrong UUID, without stage-boot, without a record.
- **C interruption:** crash injected after the marker and after the wipe (Ubuntu gone, payload + models + old home survive, nothing left mounted), preflight in that state phase-aware, resume finishes, fixup + `verify --deep`; `rollback --full` from the finished state and from a crashed half-wiped dirty state: restored tree byte-identical again.
- **D:** an ext4 with `metadata_csum_seed` is refused by backup and preflight.

Excerpts of the verbose run (`VERBOSE=1`; fixture sizes, so `0 s` timings are meaningless):
```
ok   backup (tar | zstd | remote, sha256, tar --compare)
     | backup_ubuntu_rootfs.sh: stored 61890851 bytes, sha256 3fce2e3e79d7... identical on both sides
     | backup_ubuntu_rootfs.sh: tar --compare: OK, 370 members == 370 source objects (0 s)
     | backup_ubuntu_rootfs.sh: == BACKUP VERIFIED
ok   preflight passes     (... PASS backup record ...: COMPARE=OK, fs UUID matches, target unchanged since ... == preflight: 16 pass, 0 fail, 1 warn)
ok   wipe-and-extract --yes --confirm UUID
     | migrate_nvme_to_arch.sh: == wiping (kept: mnt/llm-models boot lost+found .xavier-migrate-state home/ubuntu-20.04-user)
     | PASS  clone complete; phase is now 'extracted'
ok   fixup --yes          (== fixup: 25 pass, 0 fail)
ok   verify --deep        (== verify: 33 pass, 0 fail, 1 warn; deep compare: the NVMe equals the key except fstab, release stamp, kept data, boot payload)
ok   rollback --full --yes --confirm UUID   (PASS restore compares equal to the archive)
ok   RESTORED TREE IS BYTE-IDENTICAL to the pre-migration copy (rsync -aHAXnc: content, owner, mode, xattr, ACL, links)
== verify_nvme_arch: 18 pass, 0 fail, 0 warn            (static mode on the migrated fixture)
```
Bugs the fixtures caught and that are fixed (so they are not a surprise on the board): `tar --acls` needs `--format=posix`; a stdout-polluted phase peek; a one-second-granular fingerprint that missed a write (now UUID, write time, free blocks/inodes, mount count); a re-run of `stage-boot` that would have overwritten the payload copy with the already-staged files (now kept once, `boot-payload.ok`); `rollback --full` left tool by-products in `/boot/extlinux` (now removed before the extraction, so the directory mtimes restored by tar stay exact) and no longer deletes the boot payload while restoring (a power loss mid-restore keeps a valid `extlinux.conf`).

## 9. What was verified on the real board, and what stays unverified

Resolved by the real run (2026-11-12, section 11):
1. A read-only mount of APP under the key's 5.10.216-tegra does **not** change the fingerprint (state clean, free blocks/inodes, mount count 6, write time 1970 before and after).
2. All tools exist and run on the key (tar 1.35, zstd 1.5.7, rsync 3.5.2, e2fsck 1.47.4).
3. ssh agent forwarding survives `sudo --preserve-env=SSH_AUTH_SOCK`; the production transport path (tar | zstd | ssh build-host) worked.
4. Real sizes and times: archive 22.7 GB (351 167 objects, 42 GB of data before compression), stream 495 s, read-back compare 436 s; wipe under 45 s; clone 8.6 GB 2.5 min; 10 reboots 58 s each.
5. UEFI/L4TLauncher read the `extlinux.conf` the script wrote: the menu showed the four labels, digit `0` and DEFAULT both booted the NVMe.
6. The stock Image and the NVIDIA initrd boot the cloned root on `/dev/nvme0n1p1` (10/10 plus 1 default boot).
9. The `verify_nvme_arch.sh` dynamic checks ran on the board (3 verifier bugs found and fixed on the way: root PARTUUID lookup, a dmesg pattern matching the harmless "Shutdown timeout set to 10 seconds", the llama-bench table parser; final run 33 pass, 0 fail).
10. The reboot loop ran (rewritten as `reboot_loop.sh`, serial only through `e1_serial.sh`).

**Still unverified** (all [INFERENCE] or simply not done):
- **Cold boot without the key** (step 16, needs a physical unplug and a cold power-cycle): not done. Every NVMe boot in this run was a warm reset (`systemctl reboot`) with the key plugged in.
- **Mainline `arch-mainline-L1/L2` booting the NVMe root:** the labels are re-pointed and their files verified present, but none was booted from the NVMe (E2's test ladder owns that; ADR 0009).
- **Which APP L4TLauncher reads** (NVMe vs eMMC): still inferred. The eMMC copy of APP (`/dev/mmcblk0p1`, stale Ubuntu 20.04) is **untouched**; step 17 (boot-only mirror) is not done and needs its own go after the 14-day soak.
- **Restore rehearsal of the archive** (step 6): not run; the archive was proven by sha256 on both sides, `zstd -t`, `tar -t` (351 167 members) and `tar --compare` against the live source, and `rollback --full` was proven on fixtures only. A real restore onto the board was never exercised.
- **Soak:** one afternoon of use, 11 boots. The 14-day retention of the backup (build-host `~/xavier-build/ubuntu-backup/ubuntu2004-20261112/`) is the safety net; deletion stays manual.
- The CUDA parity run used the Ubuntu-built `llama-bench` and `deviceQuery` that live in Ubuntu's old home (`/home/user/ubuntu-backup/...`, 3.8 GB, kept on purpose): they must be rebuilt or moved before that home is deleted.

## 10. Files

`xavier_os/scripts/migrate/{common.sh,backup_ubuntu_rootfs.sh,migrate_nvme_to_arch.sh,verify_nvme_arch.sh,reboot_loop.sh,test_migrate_fixture.sh}`; ADR 0011; charter S8 + track G; snapshots `pre-ubuntu-exit-20261112.txt` and `post-ubuntu-exit-20261112.txt`. Nothing under `xavier_os/scripts/usb/`, the kernel build or other agents' files was changed.

## 11. Real run on the board, 2026-11-12 (UbuntuExit; user approval relayed by Main: "do the migration")

Times are board clock (CET on build-host, UTC in the board logs). Evidence: `docs/research/state-snapshots/pre-ubuntu-exit-20261112.txt` and `post-ubuntu-exit-20261112.txt`.

| Step | Result |
|---|---|
| Pre-snapshot on Ubuntu | APP UUID `d04122f3-...`, 70 GB used, `/boot` 142 MB, extlinux 4 labels, `Image`/`initrd` sha256 = the constants, host key of Ubuntu differs from Arch |
| Board into the key | Ubuntu reboot, serial `pick 1`: key booted, `/dev/sda1`, host key `SHA256:AV5qCNd8...`, 192.0.2.11 |
| Backup (`backup_ubuntu_rootfs.sh backup --name ubuntu2004-20261112`) | **VERIFIED**: 22 672 425 476 bytes, sha256 `80c0a505...5fa77` identical on both sides, `tar --compare` OK 351 167 members == 351 167 source objects; excludes `mnt/llm-models` (28 728 MiB); stream 495 s, compare 436 s |
| Independent check on build-host | `sha256sum -c` OK, `zstd -tq` OK, `tar -t` 351 167 members |
| `preflight` / `plan` | 15 pass, 0 fail, 1 warn (`orphan_file`, expected) |
| `stage-boot` | 13 pass; DEFAULT `arch-usb`, L1/L2 re-pointed to the NVMe PARTUUID; payload tar 147 947 520 bytes (the entire `/boot`) |
| `wipe-and-extract --yes --confirm d04122f3-...` | 10 pass; 20 top-level entries removed in under 45 s; clone 74 357 files, 8.9 GB, 2.5 min |
| `fixup --yes` | 25 pass, 0 fail (host key `AV5qCNd8...` preserved, fstab by UUID) |
| `verify --deep` | all structural checks pass (`e2fsck -fn` clean, no `metadata_csum_seed`, journal clean); the deep compare listed only live-state noise of the running key (an ssh agent socket, `/proc` and `/sys` directory modes, `lastlog2.db`, the timesync clock) and later only the freshly copied script itself: excludes added, see Findings |
| First NVMe boot (reboot, `pick 0`) | `/dev/nvme0n1p1`, `root=/dev/nvme0n1p1`, kernel 5.10.216-tegra, host key unchanged, `Startup finished in 8.4 s (kernel) + 11.5 s (userspace)` |
| `verify_nvme_arch.sh --cuda --bench` | final **33 pass, 0 fail, 0 warn**; slot A `0700000000000000`; `nv-update-verifier` exit 0; nvgpu + nvmap; deviceQuery sm_72 CUDA 12.2/12.2; llama-bench Qwen3-8B Q4_K_M `-fa 1`: pp512 151.37-151.62 / tg128 9.07-9.08 tok/s vs 151.22 / 9.07 (Phase C key) |
| Reboot loop x10 (`reboot_loop.sh --count 10 --digit 0`) | **10/10 PASS**: serial login 45-48 s after the reboot command, root `/dev/nvme0n1p1`, slot A `0700000000000000`, verifier `Result=success ExecMainStatus=0`, `running`, 0 failed units, 0 EXT4/NVMe errors, nvgpu loaded |
| `set-default primary --yes` (from the NVMe) + reboot with no key press | DEFAULT `primary`; login after 50 s, same checks **PASS** |

**Resulting state:** `/dev/nvme0n1p1` is Arch Linux ARM (hostname `xavier-board`, same host key, user), DEFAULT boots it; `arch-usb` (digit 1) is the rescue label; `arch-mainline-L1/L2` (digits 2/3) point at the NVMe root. Ubuntu 20.04 is gone from the NVMe and recoverable from the build-host archive. `/mnt/llm-models` (29 GB) and `/home/user/ubuntu-backup` (3.8 GB) kept.

Findings fixed in the scripts during the run (none touched the board's data): (1) `BOOT_KEEP` is the entire `/boot` (real directory has `.t19x`/`.sig` siblings and loose DTBs); (2) `wipe-and-extract --dry-run` ended with rc 23 because the dry-run rsync cannot create Arch symlinks over still-present Ubuntu directories: now a WARNING in dry-run only; (3) `verify --deep` ignores live-state noise of the running key; (4) `verify_nvme_arch.sh`: root PARTUUID lookup via `blkid`, the dmesg pattern no longer matches `nvme nvme0: Shutdown timeout set to 10 seconds`, the llama-bench table parser (trailing `|`); (5) the step 14 snippet wrote to `/dev/ttyUSB3` directly, replaced by `reboot_loop.sh`, which goes through `e1_serial.sh pick` and `await`.

Needed for a re-run of the NVMe CUDA check: `sudo env LD_LIBRARY_PATH=<build>/bin LLAMA_BENCH=<build>/bin/llama-bench PATH=$PATH:<deviceQuery dir> bash ~/migrate/verify_nvme_arch.sh --cuda --bench /mnt/llm-models/Qwen3-8B-Q4_K_M.gguf` (the verifier does not set `LD_LIBRARY_PATH` for the bench binary's own `.so` files).
