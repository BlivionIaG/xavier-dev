# REPRODUCE: from a bare Jetson AGX Xavier to Omarchy on Arch Linux ARM

One page that answers "what do I run, where, how long does it take, when must a human touch the board, how do I go back". Decisions: ADR 0012.
Inventory, pins, gaps, reproducibility measurements: `docs/research/omarchy-port/20-reproducibility.md`. Lock files: `xavier_os/lock/`.
Everything below is driven from `xavier_os/` (`make help` lists the targets). **Nothing in the Makefile flashes, formats, wipes or reboots anything**: the
destructive steps are printed by `make flash-plan`, `make image-key` and `make nvme` and run by you.

## 0. Machines and prerequisites

| Role | Machine | Needs |
|---|---|---|
| builder | the build host (Fedora, x86_64, 8 cores, `<BUILD_USER>@<BUILD_HOST>`), any Linux x86_64 with docker works | docker, qemu-user binfmt for aarch64, GNU make and GNU tar, curl, zstd, rsync, 80 GB free (kernels: +40 GB). `make check-host` tests all of it. the build host had no `make`: `sudo dnf install make` (2 MiB, the only package added for this work) |
| editing host | the Mac | git, rsync, ssh; optional `pip install -r xavier_os/ansible/requirements.txt` for `make ansible-check` (ansible-core 2.19.11, ansible-lint 26.11.0). `make remote TARGET=<t>` runs a target on the builder |
| board | Jetson AGX Xavier, NVMe installed, `ssh <BOARD_HOST>` (`<BOARD_IP>`, user `<USER>`, key `<BOARD_KEY>`) | physical access for recovery mode, cold power-cycle, the serial menu |
| key | USB stick of 55-60 GiB plugged into the build host | `prepare_usb.sh` refuses any other disk |

The builder is a **shared production Docker host**: every recipe runs `nice -n 19`, caps itself at 4 CPUs (`--cpus 4`), writes only below `~/xavier-build/`,
never touches `nvme0n1`, `/dev/sdb` or `/dev/ttyUSB*`, and never stops containers it did not create. Do the same by hand.

Secrets stay out of git: the serial-console password (`~/xavier-build/usb/serial-password`), the kernel/module signing keys
(`~/xavier-build/{kernel,mainline}/keys/`) and the ssh public key you give the roles. Only hashes and fingerprints are committed.

## 1. The step list

`Where`: **H** = builder host, **B** = board, **P** = a person must be at the board. Durations are from this repository's recorded runs unless marked
`[estimate]`. Rollback: what undoes the step.

| # | Step | Where | Command | Time | Physical | Rollback |
|---|---|---|---|---|---|---|
| 1 | Check the builder | H | `make check-host` | 5 s | no | n/a |
| 2 | Fetch pinned inputs (NVIDIA debs, ALARM generic tarball, mise, omarchy source) | H | `make fetch` | about 5 min, 3.5 GB | no | delete `$XB/dl` |
| 3 | Mirror the exact ALARM packages of `packages-base.lock` (221 files, 323 MB) + pacman dbs | H | `make alarm-snapshot` | 1 min download, about 6 min dbs (qemu) | no | delete `$XB/alarm-snapshot` |
| 4 | Build all PKGBUILDs (l4t, l4t-r36, CUDA 12.2 + compat, gcc12, Omarchy layer) with `SOURCE_DATE_EPOCH` | H | `make packages` (`omarchy-desktop` separately: `build_packages.sh` with `LIVE_UPGRADE=1`, imagemagick is not in the snapshot) | see report 20 section 5 and 5.1 | no | `make clean` + delete `$XB/repo` |
| 5 | Assemble the rootfs tree and tarball from the pinned snapshot | H | `make rootfs` | see report 20 section 5 | no | `make clean` |
| 6 | Compare the lock with what was built | H | `make verify-lock ROOTFS=$XB/rootfs-tree` | 5 s | no | n/a |
| 7 | (optional) Kernels | H | `make kernel-stock`, `make kernel-stage2`, `make kernel-mainline KVER=6.18.63 PROFILE=boot` / `gpu` | about 45 / 45 / 28 / 63 min | no | artifacts are files, nothing is installed |
| 8 | Stock module tree for the key (no board needed) | H | `make stock-modules` | 10 s | no | n/a |
| 9 | **Flash the bare board** (only if the board has no L4T R35.6.5 yet) | H+B | `make flash-plan` prints it | 20-60 min | **yes**: NVMe, recovery mode, USB-C | `docs/setup/flash-playbook.md` section "Reverting" |
| 10 | Write the Arch USB key | H | `make image-key` prints it | 33 min first write (slow flash 3-9 MB/s) | key plugged in | reformat the key |
| 11 | Boot the key | B | extlinux label via `apply_extlinux_label.sh` (printed by `make image-key`) | 5 min | **yes**: cold power-cycle, serial menu digit | cold power-cycle, Ubuntu/stock stays DEFAULT |
| 12 | Migrate the NVMe to Arch (verified backup first) | B | `make nvme` prints it | 15-40 min backup + 10-25 min clone + 5-10 min fixup | **yes**: cold power-cycle after, menu digit | `migrate_nvme_to_arch.sh rollback --boot-only` / `--full` (restores Ubuntu from the backup) |
| 13 | Prove it: 10-boot loop, then flip DEFAULT | H+B | `reboot_loop.sh`, `verify_nvme_arch.sh --cuda`, `set-default primary` | 30 min | **yes** (serial/menu digit per reboot) | `set-default arch-usb` from the key |
| 14 | Configure declaratively | H | `cd xavier_os/ansible && ansible-playbook site.yml --check --diff`, then without `--check` | 2-5 min (Omarchy install: 10-25 min [estimate]) | no | each role is idempotent; `remove_omarchy_desktop.sh` reverses Omarchy |
| 15 | Validate | H+B | `make validate` (runs `xavier-validate --profile auto` on the board) | 1-2 min | no | read only |

Steps 1-8 and 14 (check mode) can run **while the board is busy**: they never touch it. Steps 9-13 are the physical ones.

## 2. Build everything (steps 1-8)

```bash
# on the build host (or: make remote TARGET=packages from the Mac, which rsyncs the tree and runs make there)
cd ~/xavier-build/<checkout>/xavier_os
make check-host
make fetch                       # = lock/fetch.sh --group build ; sha256 of every file is checked against lock/inputs.lock
make alarm-snapshot              # ALARM has no archive: the exact files of lock/packages-base.lock are mirrored while the mirror still serves them
make packages                    # incremental: one stamp per PKGBUILD directory, rebuilt when a file in it changes
make rootfs                      # $XB/rootfs-tree + $XB/rootfs-<BOARD_HOST>.tar.zst (+ .sha256), ALARM from the snapshot, not from the mirror
make verify-lock ROOTFS=$XB/rootfs-tree
```

Defaults: `BUILD_ROOT=~/xavier-build`, `XB=$BUILD_ROOT/rootfs`, `SOURCE_DATE_EPOCH` from `lock/SOURCE_DATE_EPOCH`. Override per run, e.g. a throw-away
workspace: `XB=~/xavier-build/scratch/xb make packages`. `make -n <target>` shows what would run; `make fetch DRY_RUN=1` lists what would be downloaded.

What is pinned and how strongly: `lock/inputs.lock` (every download with sha256, git revisions, docker image IDs, certificate fingerprints, each marked
`hashed | rev | observed | rolling`), `lock/packages-base.lock` (the 241 packages of the reference rootfs with file name and sha256), `lock/artifacts.lock`
(outputs and their determinism class). Each file has a "Gaps" section listing what cannot be pinned.

### Kernels (step 7)

```bash
make kernel-mainline KVER=6.18.63 PROFILE=boot     # E1/E2 kernel: Image + DTB tar and modules tar under $MAINLINE_WORK/out/6.18.63-boot/
make kernel-mainline KVER=6.18.63 PROFILE=gpu      # E3 kernel (release 6.18.63-xavier1-gpu at build time; as of 2026-11-13 the board runs -xavier3-gpu, built with XAVIER_LOCALVERSION=-xavier3, see kernel-mainline/MANIFEST.md 5f) + OOT nvgpu compute modules
make kernel-stage2                                  # 5.10.216 with tegra_defconfig + arch.config, signed
make kernel-stock                                   # rebuild of NVIDIA's stock tree (parity reference only, not shipped)
```

These are file targets: an existing artifact means "up to date" (delete it to force a rebuild; the recipes keep their own source/build trees below
`~/xavier-build/{kernel,mainline}`). A kernel is **not** installed by make: stage it with the Ansible role `xavier_boot` (`xavier_boot_kernels`, sha256-checked
against `lock/artifacts.lock` before extraction) or the older `stage_mainline_e1.sh`.

### New keys (module signing)

Every kernel embeds the public certificate of its module-signing key and every module is signed with it; the keys are generated once and live only on
the build host (`~/xavier-build/mainline/keys/modsign/xavier-module-signing.pem`, `~/xavier-build/kernel/keys/signing_key.pem`, mode 0600, never in git).
If they are lost or you rebuild on another machine, `make kernel-mainline` runs `build.sh keygen` **and prints a NOTE**. What changes: the certificate
fingerprint (`lock/inputs.lock` rows `modsign-*`), **every Image and module hash** (all `kernel-*` rows of `lock/artifacts.lock`), the `SHA_BOOT`/`SHA_MODS`
defaults of `scripts/usb/stage_mainline_e1.sh` and `xavier_boot_kernels` in your vars. What does not change: sources, config, behaviour. Old kernels signed
with the old key keep working on the board (the key only matters when building and loading *new* modules into a kernel that embeds the old certificate:
modules of a new key do NOT load into an old kernel and vice versa, so always stage a kernel and its modules together). After a key change: run the
recipe's `check-config`, update the fingerprints and hashes in `lock/`, commit.

## 3. The board path (steps 9-13)

`make flash-plan`, `make image-key`, `make nvme` print the exact commands with this machine's paths. Summary and the traps they encode:

1. **Flash** (`docs/setup/flash-playbook.md`): BSP R35.6.5 + sample rootfs (`make fetch-bsp`, hashes in `lock/inputs.lock`), `patch_bsp_openssh10.sh` on hosts with OpenSSH >= 10,
   `MKE2FS_CONFIG` from `make_mke2fs_conf.sh` so the flashed filesystem has no `metadata_csum_seed` (ADR 0007: UEFI would ignore extlinux), NVMe flash **without**
   `--external-only`. Physical: recovery mode (`lsusb` shows 0955:7019).
2. **Key**: `make packages rootfs stock-modules`, then `prepare_usb.sh --device /dev/sdX --rootfs $XB/rootfs-tree` (plan), then `--yes`. `stock-modules`
   builds the 5.10.216 module tar from the BSP supplements, so **no running board is needed** (before this pipeline the tar was pulled from the running board by
   `pull_board_inputs.sh`; the two differ only in depmod products). Then on the board: `apply_extlinux_label.sh add`, `stage_mainline_e1.sh stage|config`.
3. **NVMe**: boot the key (physical), `backup_ubuntu_rootfs.sh` (a record is REQUIRED by the next script even for the freshly flashed sample rootfs, which is much
   smaller than the 22.7 GB backup of the old system), `migrate_nvme_to_arch.sh plan|preflight|stage-boot|wipe-and-extract|fixup|verify`. The filesystem is never recreated (ADR 0011):
   the NVMe root becomes a clone of the key's rootfs, so identity (hostname, host key, user, machine-id) is the key's.
4. **Prove**: 10 cold/warm boots (`reboot_loop.sh`), `verify_nvme_arch.sh --cuda`, then `set-default primary`.

Untested alternative [not exercised]: flashing the Arch tarball directly as the flash rootfs instead of Ubuntu's sample rootfs would skip steps 10-12; nobody has tried it
and the BSP's `apply_binaries.sh`/`nv_tegra` assumptions about the rootfs are Debian-shaped.

## 4. Declarative configuration (step 14)

`xavier_os/ansible/` is the Ansible layer for the Arch system (ADR 0012: separate tree from the Ubuntu-era `ansible/`). Roles, idempotent, `--check`-aware:
`xavier_base` (hostname, locale, user, sudoers, zram, base services; password ssh is left as it is, reported as WARN), `xavier_network` (networkd profile, `10-eth0.link` MAC pin,
EMC pin overlay, rendered by `stage_mainline_e1.sh print`), `xavier_boot` (mainline extlinux labels via `apply_extlinux_label.sh`, nv-update-verifier, optional kernel staging),
`xavier_cuda` (CUDA 12.2 compat stack from the local `[xavier-os]` repo), `xavier_omarchy` (`install_omarchy_desktop.sh`, previewed with `--dry-run` in check mode),
`xavier_validate` (ships and runs `xavier-validate`).

```bash
cd xavier_os/ansible
pip install -r requirements.txt            # ansible-core 2.19.11 + ansible-lint 26.11.0 (venv recommended)
printf 'xavier_authorized_keys:\n  - %s\n' "$(cat <BOARD_KEY>.pub)" > local.yml     # local.yml is not committed
ansible-playbook site.yml -e @local.yml --check --diff        # what would change
ansible-playbook site.yml -e @local.yml                       # converge
ansible-playbook site.yml -e @local.yml --tags cuda           # one role
```

Variables: board facts in `group_vars/all.yml`; role knobs in `roles/*/defaults/main.yml` (each commented). `make ansible-check` = syntax check of every playbook + ansible-lint;
`make ansible-test` = the container test below.

### Testing the roles without the board

`ansible/test/container-test.sh` (on the builder; `CT_CPUS=2` limits the container, default 1; ~30-45 min under qemu) starts an aarch64 Arch container from the same builder image, installs the ansible-core pinned in `ansible/requirements.txt` into a venv (the other tools are rolling ALARM), and runs `site.yml` with
`-c local`: check mode, apply, apply again (must change nothing), check again (must report no drift); it also proves the network overlay equals `stage_mainline_e1.sh config --root`
byte for byte, applies the mainline extlinux labels to a fixture `extlinux.conf`, and stages the real mainline kernel artifacts. **Not covered by the container**: systemd units (hostname,
enabling services, `nv-update-verifier`), the GPU, the real Omarchy install and `xavier-validate` (needs the board). These run only on the board, in check mode first.

## 5. Validate (step 15)

`make validate` copies `xavier_os/validate/` (owner: BaseValidation) to the board and runs `xavier-validate --profile auto` as root; it is read only. Run it after every
kernel, package or rootfs change; the JSON result of the Ansible role is kept in `/var/lib/xavier-os/validate/last.json`.

### Deploy rebuilt packages to a running board (no reboot)

Used 2026-11-13 for the `l4t` pkgrel 2 set (report 20 section 5.1). It is the route `scripts/omarchy/install_omarchy_desktop.sh` (`local_repo()`) already uses: the board pulls from `file:///var/lib/xavier-repo`, there is no other repo.

```bash
# builder: only files whose sha256 matches lock/artifacts.lock; copy them to the board
# board (sudo):
install -m 644 <pkg>.pkg.tar.zst /var/lib/xavier-repo/
(cd /var/lib/xavier-repo && repo-add -q xavier-os.db.tar.zst <pkgs> \
  && { sha256sum -- *.pkg.tar.*; sha256sum -- xavier-os.db.tar.zst xavier-os.files.tar.zst; } > SHA256SUMS && chmod 644 *)
install -m 644 /var/lib/xavier-repo/xavier-os.db.tar.zst /var/lib/pacman/sync/xavier-os.db   # refresh only this db: no -Sy, so core/extra stay as they are
pacman -U --noconfirm --needed /var/lib/xavier-repo/<pkg>.pkg.tar.zst ...                     # only the xavier-os packages whose content changed
```

Never `pacman -Syu` (full or partial) and never touch kernel, `linux`, hyprland or cuda packages this way. Compare content first with `lock/pkg-content-diff.sh <installed-build> <new-build>` (ignores mtime and owner): a pkgrel bump with identical content only needs the repo and `packages-base.lock` updated. Then `make validate` and `pacman -Qk <our packages>`.
Not done by this route: `omarchy-desktop` (built with `LIVE_UPGRADE=1`, report 20 G13) and anything that needs a reboot.

## 6. Monthly bump (kernel and ALARM)

See report 20 section 7 for the full procedure; in short: (1) kernel: change `KVER` pins in `kernel-mainline/versions.env`, fetch + hash, rebuild with the same key, `lock-inputs`, update `artifacts.lock`, boot-test on a spare label, never replace `primary`; (2) ALARM: re-run
`make lock-packages ROOTFS=<new tree>` after a `make rootfs SNAPSHOT=0` (live mirror), then `make alarm-snapshot` for the new lock; bump `lock/SOURCE_DATE_EPOCH`; (3) `make repro-check WHAT=packages`.

## 7. Rollback summary

| You did | Undo |
|---|---|
| any `make` target on the builder | `make clean`, delete the work dirs; nothing on the board changed |
| wrote the key | reformat it; the board still boots stock/Ubuntu by default |
| added extlinux labels | `apply_extlinux_label.sh remove [--target T]` (marker-delimited, backups next to the file) |
| migrated the NVMe | `migrate_nvme_to_arch.sh rollback --boot-only` or `--full` from the key |
| ran an Ansible role | re-run with the previous variables; `remove_omarchy_desktop.sh`; `stage_mainline_e1.sh unconfig` for the overlay; backups `*.xavier-orig` next to extlinux |
| staged a kernel | delete `/boot/omarchy/mainline-<KVER>` and `/usr/lib/modules/<krel>` (nothing else references them) and the label |
| deployed rebuilt packages to the board | `sudo pacman -U /var/lib/xavier-repo/<old-file>` (the previous files stay in the repo directory; the l4t -1 files are still there); never `-Syu` |
