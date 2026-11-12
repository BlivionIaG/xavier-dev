# 20 - Reproducibility: inventory of every input and step, pins, gaps, measured determinism, and the monthly bump (track H, ADR 0012)

Author: ReproPipeline, 2026-11-12. Goal (user, 2026-11-12): "validate all the base things we need also, make it so the install setup is reproducible".
Decision: `docs/decisions/0012-reproducible-os-pipeline.md`. Step list for a human: `xavier_os/REPRODUCE.md`. Machine-readable state: `xavier_os/lock/{inputs,packages-base,artifacts}.lock`
(each has a "Gaps" section; `make verify-lock` checks them). Tools: `xavier_os/Makefile`, `xavier_os/lock/*.sh`, `xavier_os/ansible/`.

**Status of this document:** everything marked *measured* was run on build-host on 2026-11-12 (commands in section 5); the board was not touched (it was busy with the Omarchy install and
reboot tests of another agent). Claims not run are marked `[INFERENCE]` or listed in section 9.

## 1. Summary

| Question | Answer |
|---|---|
| Can the install be rebuilt from a clean checkout? | Yes up to the physical steps: `make fetch alarm-snapshot packages rootfs` on a Linux builder with docker (build-host) produces the package repo and the rootfs tarball from pinned inputs. The flash, the key, the NVMe migration and the boots stay manual (printed by `make flash-plan|image-key|nvme`, REPRODUCE.md). |
| Are the inputs pinned? | 90 external inputs in `inputs.lock`: 69 `hashed` (sha256 verified by the build), 11 `rev` (git commit), 10 `observed` (hash recorded, producer not bound to it), 0 left `rolling`. The ALARM package set (241) is in `packages-base.lock` with sha256 and is mirrored privately (221 files, 323 MB). |
| Are the outputs bit-for-bit reproducible? | See the table in section 5: packages (measured), stock module tar (measured), rootfs tarball (measured, with the exact list of what differs), stage-2 kernel Image (recorded by the recipe), mainline kernels (pinned, not compared). |
| What would break a rebuild tomorrow? | Section 4. In order of likelihood: the ALARM mirror dropping a file we depend on (mitigated: private snapshot), NVIDIA's CDN dropping a deb (no mitigation but the cache on build-host), a lost signing key (all kernel hashes change). |

## 2. Inventory: every input, step, and how it is pinned

Pin classes (as in `inputs.lock`): **hashed** = the build itself verifies a sha256; **rev** = git commit checked out exactly; **observed** = recorded from a real build but the producer is not bound to it
(a docker tag, a `latest` URL): drift is *detected* by `make verify-lock`, not *prevented*; **rolling** = no pin is possible (none left; ALARM moved from rolling to hashed + mirrored).

### 2.1 Inputs (what comes from outside)

| Group | Items | Pin | Where it is verified | Fixed or found |
|---|---|---|---|---|
| L4T BSP + sample rootfs (flash) | `jetson_linux_r35.6.5_aarch64.tbz2`, `tegra_linux_sample-root-filesystem_r35.6.5_aarch64.tbz2` | hashed (sha256 from `get_bsp.sh`) | `make fetch-bsp`, `get_bsp.sh` | rows added; the BSP tbz2 files were deleted from build-host (only the extracted tree is left): `make fetch-bsp` re-downloads and verifies |
| NVIDIA kernel sources | `public_sources.tbz2` (5.10.216 + OOT for R35) | hashed | kernel `fetch.sh` (same hash) | cross-checked by `verify-lock` |
| Cross toolchain | Bootlin `aarch64--glibc--stable-2020.08-1` | hashed | kernel `fetch.sh` | idem |
| NVIDIA userland debs | 10 `nvidia-l4t-*` (R35.6.5) | hashed | makepkg `sha256sums` + `make fetch` | rows are *generated* from the PKGBUILDs (`gen-inputs.sh`) and compared by `verify-lock` |
| CUDA 12.2 debs | 38 `cuda-*`, `libcu*`, `libnpp*`, `libnvjitlink*`, `cuda-compat-12-2` | hashed | idem | idem |
| Ubuntu 22.04 gcc-12 debs (host compiler for nvcc) | 6 debs | hashed | idem | `gcc-12.5.0.tar.xz` on build-host is unused (recorded as `source-unused`) |
| Omarchy layer | `omarchy-ac2690c.tar.gz` (GitHub archive of a commit), `mise-v2026.11.5-linux-arm64.tar.xz` | hashed | makepkg + `make fetch` | GitHub archives are not promised byte-stable (gap 6 of inputs.lock) |
| ALARM generic tarball | `ArchLinuxARM-aarch64-latest.tar.gz` (Last-Modified 2026-08-05, 829367415 B) | observed (URL is a moving `latest`; on 2026-11-12 it still served the file of sha256 `42a4eeaa...`) | `make fetch` verifies the sha256 and fails when it moves | **found**: the base of every rootfs was not pinned. Fixed as far as possible, see 2.3 |
| ALARM packages | 221 from `core`/`extra` (+20 of ours) | hashed per file in `packages-base.lock` | `alarm-snapshot.sh --check`; `build_rootfs.sh` with `ALARM_SNAPSHOT` | **fixed**: snapshot of the exact files (section 3) |
| Mainline kernel sources | `linux-6.18.63.tar.xz`, `linux-7.3.4.tar.xz` | hashed (+ PGP verified by the recipe) | `kernel-mainline/fetch.sh` | cross-checked |
| OOT drivers (R36.5 for mainline) | OE4T `nvidia-kernel-oot` `3428d019...` + 8 submodule revisions | rev | `kernel-mainline/fetch.sh` | rows added |
| Patch origins | CybrixSystems/armbian-build `b673d050`, AkosSeres/jetson-nixos `5c52fee3` | rev | patch files are vendored in the repo | rows added |
| XUSB firmware | linux-firmware `bdeb9f0f` `nvidia/tegra194/xusb.bin` | hashed | recipe `fetch.sh` (`XUSB_FW_SHA256`) | cross-checked |
| Docker bases | `ubuntu:20.04`, `ubuntu:24.04` (tags), `menci/archlinuxarm` (digest) | tags observed, digest hashed | n/a | gap: tags move |
| Built docker images | `xavier-alarm-builder`, `xavier-kernel-build:l4t-r35.6.5`, `xavier-mainline-build:ubuntu24.04`, `xavier-omarchy-builder` | observed (image ID) | `verify-lock` compares the local ID | gap: the Dockerfiles install unpinned apt/pacman packages |
| Signing certificates | stock-5.10 modsign `14:B5:02:3E...`, mainline modsign `69:2C:67:CD...` | fingerprint (public) | `inputs.lock` | the private keys stay on build-host, never in git |
| Tools on the controller | ansible-core 2.19.11 (+ ansible-lint 26.11.0) | version | `xavier_os/ansible/requirements.txt` | pinned now; the old `ansible/` already pinned core |

### 2.2 Steps (what the pipeline does) and what each depends on

| # | Step | Input(s) | Output | Wrapper | Deterministic by construction? |
|---|---|---|---|---|---|
| 1 | fetch | `inputs.lock` | `$XB/dl` | `make fetch` (`lock/fetch.sh`) | yes: sha256 verified, wrong file removed, resumable |
| 2 | ALARM snapshot | `packages-base.lock`, mirror | `$XB/alarm-snapshot/aarch64/{core,extra}` + dbs | `make alarm-snapshot` | yes while the mirror serves the files |
| 3 | builder image | ALARM generic tarball | `xavier-alarm-builder` | `build_packages.sh image` | no (unpinned `pacman -Syu` inside the image build): `observed` |
| 4 | packages | `dl/`, PKGBUILDs, builder | `$XB/repo` | `make packages` (`build_packages.sh`) | see section 5 |
| 5 | rootfs | snapshot, repo, ALARM tarball | tree + tar.zst | `make rootfs` (`build_rootfs.sh`) | see section 5 |
| 6 | stock module tar | BSP supplements | `modules-5.10.216-tegra.tar` | `make stock-modules` | yes (measured) |
| 7 | kernels | kernel sources, keys, builder images | tars | `make kernel-*` | see section 5 |
| 8 | flash (physical) | BSP | board | `make flash-plan` | n/a |
| 9 | key (physical) | tree, modules tar | USB key | `make image-key` | partly: random serial password, random host keys (kept in `~/xavier-build/usb`) |
| 10 | NVMe migration (physical) | key, backup | NVMe | `make nvme` | clone of the key's root |
| 11 | configuration | the repo | the board | `ansible-playbook site.yml` | idempotent (container-tested) |
| 12 | validation | the board | PASS/FAIL | `make validate` | read only |

### 2.3 What was wrong and what was fixed

| Finding | Fix | Verified |
|---|---|---|
| ALARM base unpinned, no archive anywhere | `packages-base.lock` (241 rows from the reference rootfs's pacman sync DBs, by `mkpkglock.py`), `alarm-snapshot.sh`, `build_rootfs.sh ALARM_SNAPSHOT=` | 221/221 files fetched, sha256 checked; the rootfs build from the snapshot ran (section 5) |
| wall-clock in packages, `INSTALLDATE`, pacman log, provenance, unsorted tar | `SOURCE_DATE_EPOCH` threaded through `build_packages.sh`/`build_rootfs.sh`; sorted, clamped tar | section 5 |
| `pkgrel` not bumped when `cuda-nvcc-12-2` / `cuda-runtime-12-2` were rebuilt with the same version (`12.2.2-1`) after the reference tarball | noted in `artifacts.lock` (class `reference`); not changed: bumping `pkgrel` is the PKGBUILD owner's call and would change what the board has installed | n/a |
| stock modules needed a running board | `lock/stock-modules.sh` from the BSP supplements | built twice, identical (sha256 `3f6988bf...`, 1106 modules); every `.ko` equal to the board-pulled tar |
| `make fetch` had one transient failure on first use | `curl --retry 4 --retry-all-errors`; the next `make fetch` repaired it (the run is idempotent) | re-ran: 57/57 verified |
| build-host had no `make` | `sudo dnf install make`; documented prerequisite, `make check-host` reports it | n/a |
| `gen-inputs.sh` PKGBUILD cross-check | `verify-lock` regenerates the block and compares | PASS |

## 3. The ALARM probe (why a snapshot, 2026-11-12)

- `http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz`: still the file of 2026-08-05 (829367415 B, sha256 `42a4eeaa...`, md5 `23eec863...`).
- `https://tardis.tiny-vps.com/aarm/repos/YYYY/MM/DD/`: the date tree serves its index page for 2026; **no usable dated archive**. `mirror.archlinuxarm.org` serves only the newest file of each package.
- All 221 package files of the reference rootfs were still downloadable on 2026-11-12 (`alarm-snapshot.sh`: 0 gone, 323 MB, each verified against `packages-base.lock`). The reference rootfs was built from the live mirror on 2026-11-11, so the window
  between "built" and "mirrored" was one day. A package that ALARM updates later disappears from the mirror: after that date the snapshot (on build-host, not in git) is the only copy.
- Consequence: pin by file (done), keep a private copy (done on build-host), and re-lock monthly (section 7). The residual risk (build-host disk loss) is a gap, not a solution: copy `~/xavier-build/rootfs/alarm-snapshot` to a second host if that matters.

## 4. Gaps (what is NOT reproducible or NOT pinned; also in the lock files)

| # | Gap | Effect | Closing it |
|---|---|---|---|
| G1 | ALARM has no archive; the snapshot lives only on build-host | a lost build-host disk loses the exact base | copy the snapshot to a second host; re-lock monthly |
| G2 | NVIDIA CDN files have no retention promise and are not redistributable | a removed deb cannot be re-fetched | keep `$XB/dl` on build-host; never publish it |
| G3 | builder images (`xavier-alarm-builder`, kernel builders) are pinned by ID only; the Dockerfiles use unpinned tags and unpinned apt/pacman | a rebuilt image has other compilers/tools and may change kernel/package bytes | `FROM image@sha256:...` and a dated package source in the Dockerfiles (owners: packages/kernel recipes); not changed here |
| G4 | package builds ran `pacman -S` for makedepends from the live mirror | **observed on 2026-11-12**: a `l4t` build failed at 13:44 because the mirror had moved (openssl 4.1.0) while it had worked at 12:15; `.BUILDINFO` also records the build environment [INFERENCE: other-day byte differences not measured] | **closed for builds that set `ALARM_SNAPSHOT`** (`make packages` with `SNAPSHOT=1`, the default): the builder's pacman reads the pinned snapshot; the builder image itself is still pinned by ID only (G3) |
| G5 | `pacman-key --init` in the rootfs build creates a random local keyring | the rootfs tarball hash differs between two builds although the package set and files are identical | declared `content`-reproducible; compare with `make repro-check WHAT=rootfs` |
| G6 | the Omarchy dependency closure (installed on the board by `install_omarchy_desktop.sh`) is rolling ALARM + Omarchy repo content | not in `packages-base.lock`; two installs on different days can differ | after the install: `make lock-packages ROOTFS=<snapshot of the board root>`; requires the board (not done: busy) |
| G7 | signing keys exist once (build-host, mode 0600) | a new key changes every kernel and module hash | REPRODUCE.md "New keys"; back the keys up outside git |
| G8 | mainline kernel rows are `pinned`, not proven: no mainline kernel was built twice and compared | a surprise (e.g. a timestamp leak) would only show on the second build | `make kernel-mainline` twice into two work dirs and compare (about 1 h each): not run, see section 9 |
| G9 | GitHub archive tarball of omarchy (`/archive/<commit>.tar.gz`) | GitHub may re-generate archives with other bytes | cached copy on build-host; the PKGBUILD would verify and fail loudly |
| G10 | `usb`: the serial password and the host keys are random, generated once, kept in `~/xavier-build/usb` | a second key built from scratch has other identities (by design: secrets are not in git) | n/a |
| G11 | the two flash steps (BSP flash, UEFI) cannot be rebuilt by make | physical | REPRODUCE.md section 3 |
| G12 | Ansible roles cannot be tested against the real board while it is busy; services/hostname/GPU/Omarchy are outside the container test | check mode on the board is the first real test | run `ansible-playbook site.yml --check --diff` once the board is free |
| G13 | `omarchy-desktop` needs `imagemagick` at build time (icon thumbnails); it is not in the ALARM snapshot (that holds the rootfs set only) | the package can only be built with `LIVE_UPGRADE=1` against the live mirror; its 36 icon PNGs depend on the imagemagick version, so another day gives other bytes (measured against the installed build) | add imagemagick and its closure to the snapshot lock, or ship the icons pre-rendered; not done |

## 5. Reproducibility measurements (build-host, 2026-11-12)

Both runs of `make repro-check` use the same builder image (`sha256:54a6471d3678`), the same epoch (1794441600), the same inputs, a fresh output directory each; `lock/repro-check.sh`.

| Artifact | Compared | Result | What breaks it |
|---|---|---|---|
| **all 21 `xavier-os` packages** + `mise-bin` + `omarchy-jetson-platform`: `cuda-compat-12-2` (1), `l4t` (10) + `gcc12` (1), `cuda-toolkit-12-2` (9), plus the two omarchy ones; each PKGBUILD built twice | sha256 of every `.pkg.tar.zst` | **bit-identical 23/23**, 0 different (printed by `repro-check`: 3 + 11 + 9). 16-hex prefixes: compat `bb76f952`, mise-bin `4023e983`, omarchy-jetson-platform `b02258ff`; l4t-core `86057d25`, l4t-cuda `1745b17d`, l4t-firmware `c98bc693`, l4t-init `55324255`, l4t-jetson-cuda-runtime `a7b0b3f3`, l4t-nvfancontrol `06e17602`, l4t-nvpmodel `d9606ad6`, l4t-tools `15de7c13`; cublas `9aec023b`, cublas-dev `763a32d1`, cuda-dev `78f68850`, math-libs `fc31f44d`, math-libs-dev `d99c2067`, nvcc `bc6a63ee`, runtime `7d84461c`, toolkit `eac28d7a`, tools `7c22d942` (l4t-3d-core, l4t-3d-core-gl and gcc12 were also identical but their rows were not captured) | no SOURCE_DATE_EPOCH; another builder image or day (G3/G4, not measured). Timing: compat+mise-bin+platform ~5 min per run; l4t+gcc12 25 min for both runs (3 CPUs); cuda-toolkit 39 min for both runs |
| rootfs tarball (snapshot + epoch, ~8 min per run, 241 packages incl. `rsync`) | sha256 of the `.tar.zst` and a manifest (type/mode/owner/size/hash of 69530 entries) | **tarball differs (`f1a0e507...` vs `b7508dc2...`); 11 paths differ out of 69530, nothing else** | the random pacman keyring (`/etc/pacman.d/gnupg/*`, 8 paths), `/etc/nvme/hostid` (random), `/etc/ca-certificates/extracted/java-cacerts.jks` (keystore), `/var/cache/ldconfig/aux-cache`. Class `content`, not `bit` (G5) |
| rootfs package set vs `packages-base.lock` | `name-version` of every `var/lib/pacman/local` entry of a freshly built tree vs the lock; `make verify-lock --rootfs` | **identical: 241 = 241, empty diff; `verify-lock --rootfs`: PASS "installed package set equals packages-base.lock"** | n/a |
| stock module tar (`stock-modules.sh`) | `cmp` of two builds | **bit-identical** (`3f6988bf...`, 1106 modules) | none seen |
| stage-2 5.10.216 kernel (recipe README) | recorded by the recipe | Image/System.map/.config bit-identical on rebuild; not re-measured here | not NVIDIA's binary (384 KiB smaller) |
| mainline kernels 6.18.63 / 7.3.4 | not compared | `pinned` | G8 |

Findings during the measurements (all fixed):

- First rootfs run: `.xavier-rootfs-stamp` and `/etc/xavier-os-release` also differed (12 paths) because the stamp hashed the *paths* of its inputs. Fixed in `build_rootfs.sh` (hashes only); re-run: 11 paths.
- That first run's tree had 240 packages against 241 in the lock: `rsync` was missing (the reference was built with `EXTRA_PKGS=rsync`); it is now in `BASE_EXTRA`; the final tree's set equals the lock (row above).
- **G4 happened:** at 13:44 a build of `l4t` against the live mirror failed in the builder: `pacman -S` of its makedepends was refused because the mirror had moved to `openssl 4.1.0` ("breaks libcrypto.so=3-64 required by pacman, sudo, curl, ..."),
  while the same step had worked at 12:15 the same day. `build_packages.sh` now takes `ALARM_SNAPSHOT` (the builder's pacman reads the pinned snapshot, not the mirror); the 11 + 9 package builds above ran that way. The first three
  packages (compat, mise-bin, platform) were built against the live mirror before it moved and were not re-built with the snapshot.

### 5.1 Second round (2026-11-13): the packages that changed after the lock, rebuilt, compared, deployed

Sources changed since `1b16333`: `l4t` (pkgrel 2: `nvfancontrol.service` gets `ConditionKernelVersion=!*xavier*`), `omarchy-jetson-platform` (0.1.0-2), `omarchy-desktop` (0.1.0-4), plus the `l4t-r36` PKGBUILDs (`xavier-userland-select` 1.1.0, `l4t-r36-*`, `cuda-compat-12-6/-12-9`) that were never in the pipeline list. The unchanged `cuda/*`, `gcc12`, `mise-bin` were not rebuilt (their sources have no diff since round 1).

| What | Result |
|---|---|
| 18 package files in 6 PKGBUILD dirs (`l4t` 10, `omarchy-jetson-platform`, `l4t-r36/l4t-r36` 4, `xavier-userland-select`, `cuda-compat-12-6`, `cuda-compat-12-9`), built twice from the snapshot, 4 CPUs, 49 min for both runs | **bit-identical 18/18** (`l4t-core` `0c5650d8`, `l4t-nvfancontrol` `987a37ee`, `l4t-init` `a16b01a2`, `l4t-cuda` `35167293`, `l4t-3d-core` `aab87b55`, `l4t-firmware` `fab856cb`, `l4t-nvpmodel` `d7dec4a9`, `l4t-tools` `bb3b3039`, `l4t-jetson-cuda-runtime` `d059c081`, `l4t-3d-core-gl` `b458369d`, platform `47a196c6`, `l4t-r36-core` `5bd0004d`, `-cuda` `4c37d9dd`, `-3d-core` `668b260c`, `-jetson-cuda-runtime` `137fa9f1`, `xavier-userland-select` `0b1869b5`, compat-12-6 `624e2f0e`, compat-12-9 `f8351a2c`) |
| the same `l4t` -2 files vs an independent build of another agent (DesktopFinish, own XB) | **10/10 byte-identical** |
| `omarchy-desktop` 0.1.0-4 built twice (needs `imagemagick`, which is not in the snapshot: `LIVE_UPGRADE=1`, 19 min for both runs) | **bit-identical** (`a0811b8d`) on the same day; **but not the same bytes as the installed OmarchyInstall build**: 36 icon PNGs under `usr/share/icons/hicolor/256x256/apps/` differ (another imagemagick), every other path is content-identical (`lock/pkg-content-diff.sh`) |
| content of the rebuilt packages vs what is installed (`pkg-content-diff.sh`, ignores mtime/owner/`.BUILDINFO`) | `l4t` -1 -> -2: identical for the 9 packages other than `nvfancontrol`; `l4t-r36-*`, `cuda-compat-12-6/-12-9`, `omarchy-jetson-platform`, `xavier-userland-select`: identical to the builds that are installed |

Findings (fixed): `omarchy-desktop/*.patch` are symlinks into `../omarchy/omarchy-lite` and the container copy kept them dangling (`cp -aL` now); the snapshot lacks makedepends that are not in the rootfs set (`imagemagick`): `build_packages.sh` has `LIVE_UPGRADE=1` (no snapshot, `pacman -Syu`) for that one PKGBUILD and the result is marked as same-day only (G13); the `l4t-r36` debs were never in `inputs.lock` (5 rows added, `gen-inputs.sh`/`Makefile` list them now).

Deployed to the running board (kernel `6.18.63-xavier1-gpu`, no reboot), through the route the install script uses: `install -m 644` into `/var/lib/xavier-repo`, `repo-add`, `SHA256SUMS`, the repo db copied to `/var/lib/pacman/sync/xavier-os.db` (what `-Sy` does for this `file://` repo; **no** `-Sy`/`-Syu` of core/extra), then `pacman -U` of the eight installed l4t packages (-1 -> -2). Copied into the repo but **not** reinstalled (identical content): `l4t-nvfancontrol` (same sha as installed), `omarchy-jetson-platform`, the `l4t-r36-*` set, `xavier-userland-select`, `l4t-3d-core-gl`, `cuda-compat-12-6/-12-9`. **Not deployed**: `omarchy-desktop` (the installed OmarchyInstall xz build stays; the repo keeps that file; the new zst differs only in the 36 PNGs), and nothing of kernel/linux/hyprland/cuda. After: `pacman -Qk` of our 23 packages clean (`PKG-01`), `systemctl --failed` empty, `nvfancontrol` inactive with `ConditionResult=no` (not failed), `docker run hello-world` works, `pacman -Dk` clean.
On stock `5.10.216-tegra` the condition `!*xavier*` is true (the release string has no `xavier`; shell glob check only: the board was not booted to primary). `run_on_board.sh --profile mainline-l4`: 106 pass, 2 FAIL, 13 warn: `PKG-01/-03/-04/-05/-07/-08` and `OMA-15` PASS. The two FAIL (`SVC-03`, `SVC-04`) are nvgpu `sm err state` lines and a `cuda_sanity` core dump from other agents' CUDA replay runs at 22:49 and 23:11-23:13 UTC; the deployment was at 23:30 UTC and no error line follows it. The full-profile run of 21:13 UTC on the previous boot had 0 FAIL. Off-board: `tests/run_tests.sh --no-static` 1680 assertions, 0 failed.

## 6. Ansible layer: what was verified

- `ansible-playbook --syntax-check` passes for all 7 playbooks; `ansible-lint` (production profile) reports 0 failures (ansible-core 2.19.11, ansible-lint 26.11.0, run on the Mac) [re-run after the last role edits: same result].
- **Container test (`ansible/test/container-test.sh`) PASSES** (exit 0, "all assertions held"; ALARM aarch64 builder image under qemu, 2 CPUs, python 3.14.10, **ansible-core 2.19.11 = the pin of `requirements.txt`, installed into a venv** (the test reads the pin from the file); the other tools are rolling ALARM). Recap lines of the final run:

```
check run 1 : xavier-ct : ok=46 changed=20 unreachable=0 failed=0 skipped=14 rescued=0 ignored=0
apply 1     : xavier-ct : ok=52 changed=24 unreachable=0 failed=0 skipped=8  rescued=0 ignored=0
apply 2     : xavier-ct : ok=48 changed=0  unreachable=0 failed=0 skipped=10 rescued=0 ignored=0
check run 2 : xavier-ct : ok=46 changed=0  unreachable=0 failed=0 skipped=12 rescued=0 ignored=0
```

- **Check mode vs apply:** the test compares the set of tasks reported `changed` by check run 1 (20 tasks) with those changed by apply 1 (24). Every task that check mode predicted changed in apply (assertion held, no false prediction).
  Four tasks changed in apply without being predicted: `Generate locales` (handler), `Apply the label blocks`, `Image and DTB` and `Kernel modules` staging, because those depend on files that check mode has not created yet
  (the tasks are deliberately skipped or treated as would-change in check mode). Check mode therefore under-reports on a bare system; after an apply it reports no drift (check run 2: changed=0).
- Also asserted: the overlay written by Ansible is byte-identical (content and mode, plus the enable symlink) to `stage_mainline_e1.sh config --root` (6 files + symlink); the extlinux fixture gets the L1/L2 labels with `DEFAULT primary`
  and `TIMEOUT` untouched; the real mainline artifacts are staged with the Image sha256 equal to MANIFEST (`1f1a257d...`).
- **Bugs the test found and that were fixed** (each was a failure of an earlier run): harness missing the playbook and `xavier_os_dir`; check mode failed on the dangling EMC-unit symlink (`force: true`); the label dry run failed
  in check mode before the kernel is staged (now would-change); the `[xavier-os]` repo `grep` returned rc 1 in check mode (`failed_when: rc > 1`, fatal for rc 1 only when the run would install); `/etc/hostname` and `/etc/hosts` are docker
  bind mounts (`unsafe_writes` only when `xavier_in_container`); UID 1000 is taken in the builder image (the test uses 1500); the by-partuuid device check (`--no-device-check` only in the container);
  and **`apply_extlinux_label.sh add` was not idempotent for a block that is not the last one** (it re-appended the block, so `mainline-l1` moved behind `mainline-l2` on every run); it now replaces an existing managed block where it stands
  (scratch test: l1+l2 add, both dry-runs "no change", changing then restoring `--extra-args` gives back the identical file).
- **Audit of the roles for read-only probes in check mode:** every `command`/`shell` task has `changed_when`, `failed_when` and/or `check_mode: false`, or is skipped in check mode: `pacman -Q` (base, cuda; `check_mode: false`), `sshd -T`, the repo `grep`
  (fixed), the `ld.so` `grep -r` (rc 0 = fail, rc 1 = pass; rc 2 is not treated as failure), the label dry run, the network renderer, the Omarchy preview, validate (skipped in check mode), the label apply and the Omarchy install
  (skipped in check mode). Not changed: the `locale-gen` handler (`changed_when: true`).
- Not demonstrated: everything listed under "does not cover" in section 9 (G12).


## 7. Monthly bump procedure (kernel and ALARM)

1. **Pick the epoch.** Set `xavier_os/lock/SOURCE_DATE_EPOCH` to 00:00 UTC of the day you start (`date -u -d 'today 00:00' +%s`).
2. **ALARM.** On build-host: `cd xavier_os && make rootfs SNAPSHOT=0` (live mirror, today's packages; this is the one step that moves the world) → `make lock-packages ROOTFS=$XB/rootfs-tree` (rewrites
   `lock/packages-base.lock`; review the diff: versions that moved, dropped packages) → `make alarm-snapshot` (mirrors the new file set; run it the same day: old files vanish) → `make rootfs`
   (now from the snapshot) → `make verify-lock ROOTFS=$XB/rootfs-tree` → `make repro-check WHAT=packages`.
3. **Kernel (mainline line).** Look at kernel.org `releases.json` for the new longterm point release. Edit `kernel-mainline/versions.env` (`DEFAULT_KVER`, tarball sha256 from the PGP-verified
   `sha256sums.asc`), `make kernel-mainline KVER=<new> PROFILE=boot` (28 min) and `PROFILE=gpu` (63 min + OOT); the patches must still apply (`series.*`): rebase them if not (report 14/16). Update the kernel rows of
   `lock/inputs.lock` (tarball) and `lock/artifacts.lock` (artifact hashes), `make lock-inputs`, `make verify-lock`. **Do not** replace the `primary` entry: add a label with
   `xavier_boot_labels`/`xavier_boot_kernels`, boot-test it on the board (serial menu), run `make validate` for that profile, and only then make it the default for `mainline` use.
4. **Stock 5.10 line** changes only with a new L4T release: new BSP hashes (`get_bsp.sh`), new debs (`scripts/pkg_index.py` + PKGBUILD `sha256sums`), `make lock-inputs`.
5. **Keys**: do not rotate on a bump. If rotated: REPRODUCE.md "New keys".
6. **Commit** the lock files, versions and docs atomically (one commit per concern). The commit body names the `repro-check` result.
7. **After the bump:** `ansible-playbook site.yml --check --diff` on the board, then `make validate`.

## 8. How to read the three lock files

- `inputs.lock`: `id kind version hash size url dest redistributable license pin where note` (12 TSV columns, header comment explains each). `make fetch` downloads every row with `sha256:` + URL.
- `packages-base.lock`: `name version repo filename sha256 csize reason installed_size` (the pacman database of the reference rootfs, `mkpkglock.py`); `xavier-os` rows are ours (hash in `artifacts.lock`).
- `artifacts.lock`: `id kind sha256 size file determinism built_with where note`.

## 9. Not exercised (explicit)

- **The board was not touched in the first round** (it was busy). In the second round (2026-11-13, section 5.1) it was: package files copied, the local repo updated and eight packages upgraded with `pacman -U`; read-only checks and `run_on_board.sh --profile mainline-l4` ran on it. Still not run: `ansible-playbook` against `xavier`, `make flash-plan` on hardware, `image-key`, `nvme`, any reboot.
- **No kernel was rebuilt.** Kernel rows in `artifacts.lock` are the hashes of existing artifacts (MANIFEST.md, `kernel/out/SHA256SUMS`). The stage-2 5.10.216 bit-identity is the recipe README's
  record, not re-measured here; the mainline kernels were never built twice (G8).
- **Builder image and day were not varied.** All A/B comparisons use one builder image on one day (2026-11-12); a rebuild with another image or a later day is G3/G4 and was not measured.
- **Full hashes of the SOURCE_DATE_EPOCH-built packages are not in `artifacts.lock`** (the work directories of `make repro-check` are removed after the comparison; this report keeps 16-hex prefixes). The `reference` rows
  hold the 2026-11-11 hashes. `make packages && make lock-artifacts CLASS=bit` records them.
- **The rebuilt rootfs was not compared with the reference tarball `64f23df5...`** (built 2026-11-11 from the live mirror, without an epoch); only its package set was (section 5).
- **The container test does not cover** (G12): systemd units and `systemctl`, the running hostname, `nv-update-verifier`, the GPU/CUDA install (`xavier_cuda_install_missing: false`: the role only reports), the Omarchy install,
  `xavier-validate`, the real by-partuuid device check, and check-mode prediction of locale generation and kernel staging (section 6).
- **Ansible was not run against `xavier`.**
- **The Omarchy dependency closure is not locked** (G6).
- **Environment:** the lock tools need bash >= 4, GNU tar/coreutils and docker with aarch64 binfmt; only build-host (Fedora, x86_64) was used. `make` was not installed on build-host and was added with `dnf install make` (2 MiB).
