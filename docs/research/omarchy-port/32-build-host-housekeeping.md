# 32 - build-host housekeeping inventory (read-only) and key backup proposal

Date 2026-11-13. Author: DocsRefresh. Host `builder@192.0.2.50` (build-host, Fedora 44, production Docker host). **Read-only**: `ls`, `du`, `find`, `docker images/ps/system df`, run with `nice -n 19`; nothing was deleted, stopped, moved or printed that is key material (only names, sizes, modes, and one boolean sha256 equality of a key file against its copies). The board was not touched. Every command in sections 5 and 6 is **proposed, NOT run**.
Tags: [MEASURED] = observed in this session, [INFERENCE] = reasoned, not observed.

## 1. Disk

`/` (fedora-root, 464 G): 217 G used, **248 G free** (47 %) [MEASURED]. `~/xavier-build` = **145 G**. There is no space pressure: cleanup below is optional hygiene, not an emergency. `~/l4t65` (the flash BSP, 24 G, `du` was denied inside the root-owned rootfs, so it is a lower bound) sits outside `xavier-build`.

## 2. `~/xavier-build/` size per directory [MEASURED]

| Directory | Size | What it is | Class |
|---|---|---|---|
| `mainline/` | 43 G (`tree` 42 G, `src` 837 M, `out` 123 M, `keys` 36 K, logs) | mainline 6.18.63/7.3.4 kernel build tree and artifacts; **`keys/` = the module-signing key** | `tree`: regenerable; `keys`: **irreplaceable** |
| `rootfs/` | 23 G (`rootfs-tree` 11 G root-owned, `rootfs-xavier-board.tar.zst` 7.0 G root-owned, `dl` 2.5 G, `repo` 2.0 G, `x` 225 M) | pipeline outputs (`make rootfs`, `make fetch`, `[xavier-os]` package repo) | regenerable (the NVIDIA-sourced downloads only while NVIDIA's CDN still serves them: R07 in FEATURES) |
| `ubuntu-backup/` | 22 G (`ubuntu2004-20261112.tar.zst` 22,672,425,476 B + manifest 46 MB + `.sha256` + `.verified`) | the only copy of the retired Ubuntu 20.04 rootfs | **irreplaceable until 2026-11-26** (ADR 0011) |
| `DockerKernel/` | 22 G (`work` 11 G = xavier2 build, `work3` 11 G = xavier3 build, logs, `p0406`, `km`) | Docker-kernel stabilization builds (report 30) | regenerable; `work3` = the build of the kernel that is DEFAULT now |
| `NvhostCtrl/` | 11 G (`work`) | report 23 build tree | regenerable, finished work |
| `DisplayCuda/` | 11 G (`work`; `work/keys` is a **symlink** to `mainline/keys`; `e3art` 30 M, `e4-bundle` 61 M) | E3/E4 builds | `work` regenerable; `e4-bundle`/`e3art` small artifacts |
| `nvknvgpu/` | 3.0 G (`mesa` 1.2 G, `mesa-verify` 1.2 G, `work` 612 M) | NVK/Mesa experiment (FEATURES G02-G04 NOT-TESTED/NOT-PLANNED) | regenerable (git clones) |
| `ReproPipeline/`, `ReproPipeline2/` | 2.4 G + 1.2 G (`alarm-snapshot` 323 M, `xb`, `deploy*`, `old`) | reproducibility builds (report 20) | regenerable; keep `alarm-snapshot` (pinned ALARM mirror) while the lock refers to it |
| `kernel/` | 2.3 G (`ks` 1.3 G, `src` 484 M, `toolchain` 374 M, `out` 116 M, **`keys` 12 K = stock-5.10 stage-2 signing key**) | stage-2 5.10 kernel recipe | `keys`: **irreplaceable**; rest regenerable |
| `E2Prep` 1.7 G, `e3prep` 1.2 G, `UpstreamStrategy` 1.5 G (`t7` 592 M, `t1` 278 M), `DesktopFinish` 522 M, `desktop` 495 M, `OmarchyFull` 461 M, `omarchy` 400 M, `OmarchyInstall` 252 M, `DisplaySpec` 242 M | ~7 G together | per-task scratch trees (container tests, srcdest caches, rebuilds) | regenerable |
| `usb/` | 86 M (`modules-5.10.216-tegra.tar` 90 MB, scripts, `hostkeys/` 6 files, `serial-password`, `serial-password.hash`, `key-report-*.txt`) | the USB rescue-key build inputs | **partly irreplaceable** (section 4) |
| `serial/` | 8.1 M | serial captures of every boot (evidence logs) | evidence: keep (small) |
| `FwElooP` 80 M, `RetryCounter` 9.8 M, `BaseValidation` 948 K, `UbuntuExit` 532 K, `Soak` 16 K, `nouveaugv11b` 632 K, `omarchy-install` 16 K, `e1_serial.sh`, `pick1.sh` | < 100 M | task scratch; **`e1_serial.sh` is the serial driver of the ADR 0013 recovery runbook** | `e1_serial.sh`: keep |

Also in `~` (outside `xavier-build`): `l4t65/` (24 G, BSP R35.6.5 + flashed sample rootfs, needed for the flash/UEFI-recovery route of ADR 0003), `uefi-backup/mmcblk0p39.bin` (128 KiB, 2026-11-10, a dump of the UEFI variable partition), `xavier-flash-scripts/` (32 K), `serial-ttyUSB*.log`/`xavier-*.log` (flash logs), `run_flash.sh`, `run_initrd.sh`, `serial_capture.sh`, `restart_cap.sh`, `stop_helpers.sh`.

## 3. Docker: what is ours [MEASURED]

`docker system df`: images 65 (53.0 GB, 29.4 GB reclaimable by Docker's own accounting, which counts everything unused including other projects), containers 34 (all running, none ours), volumes 133 (2.18 GB, **none named xavier\***), build cache 31 entries 9.16 GB (cannot be attributed to a project from the summary; `docker builder prune` would also hit build-host's own builds: do not use it blindly).

Ours (image, size as listed by `docker images`; layers are shared, so the sum overstates disk):

| Image | Size | Used by | Disposition |
|---|---|---|---|
| `xavier-alarm-builder:latest` | 7.8 GB | package builds (`make packages`, ADR 0012) | **keep** (rebuild = `make builder-image`, long) |
| `xavier-nvk-builder:trixie` | 5.07 GB | NVK/Mesa experiment (`nvknvgpu/`) | cleanup candidate (experiment parked) |
| `xavier-alarm-base:latest` | 3.03 GB | base of the builder | keep while the builder is kept |
| `xavier-omarchy-builder:latest` | 1.82 GB | `omarchy-desktop` build | keep |
| `xavier-mainline-build:ubuntu24.04` | 1.01 GB | mainline kernel build container | keep (next kernel bump) |
| `xavier-omarchy-clean:latest` | 921 MB | clean-install test | candidate |
| `xavier-kernel-build:l4t-r35.6.5` | 595 MB | stock 5.10 recipe | keep (parity rebuild) |
| `archlinux:latest` 572 MB, `menci/archlinuxarm:base` 894 MB | | base images pulled for our builders (shared with nothing of build-host's that I could see) | keep with the builders |

No container, no volume named `xavier-*`. The 11 dangling `<none>` images and the `lscr.io/linuxserver/*`, `forgejo`, `redis`, `build-host/cli`, `technitium`, `mb-*` containers belong to build-host's own services: **not ours, never touch**.

## 4. What is irreplaceable [MEASURED paths and modes; contents never read]

| Item | Path (build-host) | Mode / size | Backup anywhere? |
|---|---|---|---|
| Mainline module-signing key + cert (signs every module, certificate is embedded in every `-xavier*` kernel, K03) | `~/xavier-build/mainline/keys/modsign/xavier-module-signing.pem` (+ `.pem.crt`) | 0600, 5138 B | **No backup found.** Copies exist only inside build trees on the same disk: `DockerKernel/work/keys/modsign/`, `DockerKernel/work3/keys/modsign/`, `NvhostCtrl/work/keys/modsign/` (sha256 equal to the original: boolean check) and the symlink `DisplayCuda/work/keys`. **Those copies disappear with the work dirs and are not a backup.** |
| Stock 5.10 stage-2 kernel signing key | `~/xavier-build/kernel/keys/signing_key.pem` (+ `x509.genkey`) | 0600, 5305 B | **No backup found.** |
| GnuPG homedir for repo signing (Gate B, FEATURES R05) | `~/xavier-build/mainline/keys/gnupg/` | `pubring.kbx`, `trustdb.gpg`; **`private-keys-v1.d/` is empty (0 files)** | There is no repo-signing private key yet: Gate B has nothing to lose, but the key will be new and irreplaceable once made. |
| Ubuntu 20.04 backup | `~/xavier-build/ubuntu-backup/ubuntu2004-20261112/` | 22.67 GB, sha256 `80c0a505...5fa77`, `tar --compare` OK (`.verified`: 2026-11-12T09:33Z) | **Single copy**, on build-host only. ADR 0011: keep >= 14 days, i.e. **do not delete before 2026-11-26**. |
| Serial console password (the rescue key's console user) | `~/xavier-build/usb/serial-password` (+ `.hash`) | 0600, 21 B / 107 B | None (also referenced as "only on build-host" in AGENTS.md). |
| Board ssh host keys copy for the key image | `~/xavier-build/usb/hostkeys/` (6 files, dir 0700) | | The board's own keys live on its NVMe; this is a pre-image copy. |
| UEFI variable partition dump | `~/uefi-backup/mmcblk0p39.bin` | 128 KiB, 2026-11-10 | Single copy; useful for the `RootfsStatusSlotA` repair (ADR 0003). Tiny: back it up with the keys. |
| USB key image/scripts | `~/xavier-build/usb/` (`apply_extlinux_label.sh`, `omarchy-jetson-boot`, `modules-5.10.216-tegra.tar`, `boot.conf`, cmdline files) | 86 MB | Also in git (`xavier_os/scripts/usb/`) except the tar (regenerable: `make stock-modules`). |
| Serial driver | `~/xavier-build/e1_serial.sh` (+ `pick1.sh`) | 4 KB | The runbook depends on it; a copy would be in the report/ADR text only partially. Back it up with the keys. |
| Flash BSP | `~/l4t65/Linux_for_Tegra` | 24 G | Re-downloadable (`make fetch-bsp`, hashes in `lock/inputs.lock`) as long as NVIDIA serves it; keep until the flash route is retired. |
| Boot-evidence logs | `~/xavier-build/serial/*.log` | 8 MB | Partly copied into `docs/research/omarchy-port/*-evidence/`; keep. |

Consequence of losing the module-signing key [INFERENCE from report 14 §1 and REPRODUCE.md "New keys"]: the running kernels keep working, but no new module or kernel signed by a new key will load into them, and every artifact hash in `lock/artifacts.lock` changes after a rebuild.

## 5. Ranked cleanup proposal (NOT run; all optional, none urgent)

Sizes are from section 2. Run only with Main's go; every `rm` below is of regenerable data, **after** the key check in step 0.

0. **Precondition: back up the keys first (section 6).** Then verify the canonical keys exist and are untouched by listing only: `ls -l ~/xavier-build/mainline/keys/modsign/ ~/xavier-build/kernel/keys/`.
1. **`DockerKernel/work` (11 G)**, the superseded xavier2 build; xavier3 is DEFAULT and xavier2 is the `-prev` label (its modules/Image are on the board and in `lock/artifacts.lock`):
   `rm -rf ~/xavier-build/DockerKernel/work` (contains a **copy** of the signing key: fine to delete only after step 0; the canonical is `mainline/keys`).
2. **`NvhostCtrl/work` (11 G)**, finished report-23 tree (also holds a key copy): `rm -rf ~/xavier-build/NvhostCtrl/work`.
3. **`DisplayCuda/work` (11 G)**: `work/keys` is a **symlink to the canonical key directory**. `rm -rf ~/xavier-build/DisplayCuda/work` removes the link, not its target (GNU `rm` does not follow symlinks), but never write `work/keys/` with a trailing slash and never use `rm -rf work/*` + `keys/*` forms. Check first: `ls -ld ~/xavier-build/DisplayCuda/work/keys`.
4. **Docker, ours only** (names above; each command is exact and unrelated to `mb-*` images): `docker image rm xavier-nvk-builder:trixie xavier-omarchy-clean:latest` (about 6 GB of layers, shared layers stay). Nothing else.
5. **`nvknvgpu/` (3.0 G)** (experiment parked, git clones): `rm -rf ~/xavier-build/nvknvgpu/mesa ~/xavier-build/nvknvgpu/mesa-verify` (2.4 G; re-clone if NVK work resumes).
6. **Scratch task trees (~7 G)**: `E2Prep`, `e3prep`, `UpstreamStrategy/{t1,t7}`, `DesktopFinish/remove-test`, `desktop`, `OmarchyFull`, `OmarchyInstall` (their `srcdest` copies are the same 173 MB Omarchy source), `ReproPipeline2/old` after `UpstreamStrategy` and report 20 no longer need them: `du -sh` each, then `rm -rf` the named subdirectories.
7. **After the soak and 2026-11-26 only**: `mainline/tree` (42 G; regenerable by `make fetch-kernel` + the recipe, about 1 h to rebuild; keep until the xavier3 kernel is judged stable by the soak) and `rootfs/rootfs-tree` + `rootfs-xavier-board.tar.zst` (18 G, root-owned: `sudo` needed, regenerable by `make rootfs`; the tarball hash is referenced by the lock, so keep it if reproducibility proof is still wanted).
8. **Ubuntu backup (22 G): do not delete before 2026-11-26**, and before the eMMC stale copy is emptied make a **second copy elsewhere** (it is the only copy of the old system): e.g. `rsync -a --partial --inplace --progress builder@192.0.2.50:xavier-build/ubuntu-backup/ubuntu2004-20261112/ /Volumes/<external>/ubuntu2004-20261112/` then `sha256sum -c ubuntu2004-20261112.tar.zst.sha256` on the copy.

Potential recovery if steps 1-6 are done: about 11 + 11 + 11 + 6 + 2.4 + ~5 = ~46 G (of 248 G free); with step 7, +60 G. Not needed for space today.

## 6. Proposal: back up the keys (never into git)

Goal: an offline, encrypted, restore-tested copy of the two signing keys, the UEFI dump, the serial driver and the serial password, plus a second copy of the Ubuntu archive.

1. **Pick the medium**: an encrypted archive on the Mac (a different machine than build-host) **and** one offline copy (a USB stick kept away from the board). A password manager entry for the passphrase. Not in git, not in `docs/`, not on the board, not on the same disk as build-host.
2. **Create the archive on build-host** (`age` is not verified to be installed: `command -v age gpg` first; gpg shown, it is part of Fedora):
   ```sh
   cd ~/xavier-build && tar -cf - mainline/keys/modsign kernel/keys usb/serial-password usb/serial-password.hash e1_serial.sh ../uefi-backup \
     | gpg --symmetric --cipher-algo AES256 --pinentry-mode loopback -o ~/xavier-keys-$(date -u +%Y%m%d).tar.gpg
   ```
   (`--pinentry-mode loopback` prompts for the passphrase on the terminal; use `pty` for the prompt. Do not pass the passphrase on a command line.)
3. **Record only fingerprints in the repo** (this already exists for the certificate in `lock/inputs.lock` rows `modsign-*`): `sha256sum` of the encrypted archive may be stored in the report, never of the key files.
4. **Copy off build-host**: `scp builder@192.0.2.50:xavier-keys-<date>.tar.gpg ~/Backups/` on the Mac (note `~/Backups` already exists there with an unrelated archive), then to the offline stick; delete the build-host-side `.tar.gpg` only after both copies are verified (a copy next to the originals protects against deletion by mistake, not against disk loss).
5. **Restore test (mandatory)**: on the Mac, `gpg -d xavier-keys-<date>.tar.gpg | tar -tvf -` lists the members (names and sizes match section 4); extract into a temp directory and compare with `openssl x509 -in <cert> -noout -fingerprint -sha256` against the `lock/inputs.lock` `modsign-*` fingerprint (public data, safe to print). Delete the temp directory.
6. **Custody plan for Gate B**: when the repo-signing key is generated, put it in the same archive from day one; the planned YubiKey subkey (report 12 §6.6) replaces it later. Rotate by re-running step 2.

Open questions for the user (not assumed): where the offline copy lives, whether the passphrase goes into the existing password manager, and whether a second copy of the 22 G Ubuntu archive on an external disk is wanted before 2026-11-26.

## 7. What I did not check

* Whether anything else on build-host (cron, a Build-host app, a Docker volume) reads `~/xavier-build/`: `crontab -l` has no xavier entry; app mounts were not inspected. Delete nothing that a service could mount without asking Main.
* Which build-cache entries belong to our images (the buildx summary does not say).
* The contents of `mainline/keys/gnupg/` beyond file counts (`private-keys-v1.d` has 0 files).
* Root-owned trees (`rootfs-tree`, `l4t65/.../rootfs`) were measured only as far as `du` could read.

## 8. Key backup done (2026-11-13, user chose "copy to the Mac, outside the repo")
Decision (user, 2026-11-13): plain copy to the Mac, protected by FileVault (`fdesetup status`: On), no separate passphrase.
* Destination: `~/Backups/xavier-keys-20261113/` on the Mac, mode 700, files 600, never in git.
* Contents (14 files): the mainline module-signing key + certificate, the 5.10 stage-2 signing key + `x509.genkey`, the serial password and its hash, the 6 pre-image ssh host key files, `e1_serial.sh`, and `uefi-backup/mmcblk0p39.bin`.
* Verified: `sha256sum` of every file on build-host equals `shasum -a 256` of the copy (14 of 14 match; a `SHA256SUMS.build-host` and `SHA256SUMS.local` sit beside them). No key material was printed.
* Second copy on the rescue USB key (user, 2026-11-13: "usb key plugged, just backup here now"): the key (`ARCH-ROOT`, ext4, 57 G, 45 G free before) holds `/xavier-backup-20261113/` (root-only, mode 700). It contains the same 14 key files (sha256 equal to the Mac copy) and the Ubuntu archive `ubuntu2004-20261112.tar.zst` with its manifest, `.sha256` and `.verified` files. The archive was streamed from build-host (13:13:30Z to 13:48:25Z, about 12 MB/s) and checksummed in flight and again after a cache-dropped read-back from the key: both `80c0a50517e19ec29830e534722737134d493c73802aab10c0816bef4ff5fa77`, equal to the recorded hash (VERIFIED 13:51:19Z). Caveat: the signing keys and the serial password sit unencrypted on a removable stick; keep the stick physically safe or re-pack the keys under a passphrase.
* As of 2026-11-13: an off-site copy and a restore test of the keys remained open. The Ubuntu archive had copies on build-host and the USB key (two devices, the 2026-11-26 deletion condition for a second copy was met).

**2026-11-19 restore check:** `scripts/llm/verify_xavier_key_backup.sh` copied the Mac backup into a private temporary directory, verified all 14 files against the original build-host checksum manifest, and verified that both restored signing keys match their pinned public certificate fingerprints. The temporary directory was removed; no key or password contents were printed. [Output](30-evidence/private-key-restore-both-20261119.txt). A separate read-only check on build-host confirmed both signing keys still match the pinned certificates ([output](30-evidence/off-mac-signing-key-check-20261119.txt)). The removable backup was not mounted or reverified in this check; an independent off-site copy remains open. The [Linux kernel module signing documentation](https://docs.kernel.org/admin-guide/module-signing.html) describes the key/certificate dependency.
* Nothing was deleted on build-host: section 4 deletions stay behind their own go.
