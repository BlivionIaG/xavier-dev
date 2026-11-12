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
| Are the inputs pinned? | 85 external inputs in `inputs.lock`: 64 `hashed` (sha256 verified by the build), 11 `rev` (git commit), 10 `observed` (hash recorded, producer not bound to it), 0 left `rolling`. The ALARM package set (241) is in `packages-base.lock` with sha256 and is mirrored privately (221 files, 323 MB). |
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
| G4 | package builds run `pacman -Syu` for makedepends from the live mirror | `.BUILDINFO` records the build environment, so packages built on different days may differ [INFERENCE: not measured; two builds on the same day were bit-identical, section 5] | build inside an image created from the snapshot (`ALARM_SNAPSHOT` for `build_packages.sh`), not done |
| G5 | `pacman-key --init` in the rootfs build creates a random local keyring | the rootfs tarball hash differs between two builds although the package set and files are identical | declared `content`-reproducible; compare with `make repro-check WHAT=rootfs` |
| G6 | the Omarchy dependency closure (installed on the board by `install_omarchy_desktop.sh`) is rolling ALARM + Omarchy repo content | not in `packages-base.lock`; two installs on different days can differ | after the install: `make lock-packages ROOTFS=<snapshot of the board root>`; requires the board (not done: busy) |
| G7 | signing keys exist once (build-host, mode 0600) | a new key changes every kernel and module hash | REPRODUCE.md "New keys"; back the keys up outside git |
| G8 | mainline kernel rows are `pinned`, not proven: no mainline kernel was built twice and compared | a surprise (e.g. a timestamp leak) would only show on the second build | `make kernel-mainline` twice into two work dirs and compare (about 1 h each): not run, see section 9 |
| G9 | GitHub archive tarball of omarchy (`/archive/<commit>.tar.gz`) | GitHub may re-generate archives with other bytes | cached copy on build-host; the PKGBUILD would verify and fail loudly |
| G10 | `usb`: the serial password and the host keys are random, generated once, kept in `~/xavier-build/usb` | a second key built from scratch has other identities (by design: secrets are not in git) | n/a |
| G11 | the two flash steps (BSP flash, UEFI) cannot be rebuilt by make | physical | REPRODUCE.md section 3 |
| G12 | Ansible roles cannot be tested against the real board while it is busy; services/hostname/GPU/Omarchy are outside the container test | check mode on the board is the first real test | run `ansible-playbook site.yml --check --diff` once the board is free |

## 5. Reproducibility measurements (build-host, 2026-11-12)

Both runs of `make repro-check` use the same builder image (`sha256:54a6471d3678`), the same epoch (1794441600), the same inputs, a fresh output directory each; `lock/repro-check.sh`.

| Artifact | Compared | Result | What breaks it |
|---|---|---|---|
| packages `cuda-compat-12-2`, `mise-bin`, `omarchy-jetson-platform` (built twice, ~5 min per run) | sha256 of the `.pkg.tar.zst` | **bit-identical 3/3** (`bb76f952...`, `4023e983...`, `b02258ff...`) | no SOURCE_DATE_EPOCH; another builder image or day (G3/G4, not measured). The other 18 packages were not rebuilt (section 9) |
| rootfs tarball (snapshot + epoch, ~8 min per run, 241 packages incl. `rsync`) | sha256 of the `.tar.zst` and a manifest (type/mode/owner/size/hash of 69530 entries) | **tarball differs (`f1a0e507...` vs `b7508dc2...`); 11 paths differ out of 69530, nothing else** | the random pacman keyring (`/etc/pacman.d/gnupg/*`, 8 paths), `/etc/nvme/hostid` (random), `/etc/ca-certificates/extracted/java-cacerts.jks` (keystore), `/var/cache/ldconfig/aux-cache`. Class `content`, not `bit` (G5) |
| stock module tar (`stock-modules.sh`) | `cmp` of two builds | **bit-identical** (`3f6988bf...`, 1106 modules) | none seen |
| stage-2 5.10.216 kernel (recipe README) | recorded by the recipe | Image/System.map/.config bit-identical on rebuild; not re-measured here | not NVIDIA's binary (384 KiB smaller) |
| mainline kernels 6.18.63 / 7.3.4 | not compared | `pinned` | G8 |

First rootfs run: `.xavier-rootfs-stamp` and `/etc/xavier-os-release` also differed (12 paths) because the stamp hashed the *paths* of its inputs. Fixed in `build_rootfs.sh`
(hashes only), re-run: 11 paths. That first run also showed the tree had 240 packages against 241 in `packages-base.lock`: `rsync` (the reference was built with `EXTRA_PKGS=rsync`) was
missing; it is now in `BASE_EXTRA`, the re-run tree has 69530 entries. [INFERENCE: the 241 names then equal the lock; the name comparison was done on the 240-package run only.]
The rebuilt rootfs was not compared with the reference tarball `64f23df5...` (built from the live mirror without epoch).

## 6. Ansible layer: what was verified

- `ansible-playbook --syntax-check` passes for all 7 playbooks; `ansible-lint` (production profile) reports 0 failures (ansible-core 2.19.11, ansible-lint 26.11.0, run on the Mac).
- **Container test (`ansible/test/container-test.sh`, ALARM aarch64 builder image under qemu, ansible-core 2.22 from pacman) has NOT passed yet.** It found and I fixed: the harness lacked the playbook argument and
  `xavier_os_dir`; check mode failed on the dangling symlink of the EMC unit (`force: true`); check mode failed in the label dry run when the kernel is not staged yet (treated as would-change).
  The last run (before the label fix was re-tested) stopped at `xavier_cuda`: `grep -q '^\[xavier-os\]' /etc/pacman.conf` exits 1 in check mode (needs `failed_when: rc > 1`). Open.
- Therefore idempotence (second apply = 0 changed), check-mode/apply equivalence and the roles' behaviour on services, GPU and Omarchy are **not demonstrated**. The board was not touched (G12).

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

- **The board was not touched** (busy with the Omarchy install). No `make validate`, no `ansible-playbook` against `xavier`, no `make flash-plan` execution on hardware, no `image-key`, no `nvme`.
- **No kernel was rebuilt.** Kernel rows in `artifacts.lock` are the hashes of existing artifacts (MANIFEST.md, `kernel/out/SHA256SUMS`). The stage-2 5.10.216 bit-identity is the recipe README's
  record, not re-measured here; the mainline kernels were never built twice (G8).
- **`make packages` was not run to completion for all 21 packages**, and the package A/B comparison covers three packages only (`cuda-compat-12-2`, `mise-bin`, `omarchy-jetson-platform`), not the
  whole set; `l4t` started building and was stopped to free the CPUs. The new SOURCE_DATE_EPOCH hashes of the other packages are therefore not recorded; their rows are the `reference` hashes.
- **Builds with a different builder image or on another day** were not tried (G3, G4): same-day, same-image reproducibility is what was measured.
- **Ansible against real services** (sshd, NetworkManager, GPU, Omarchy install, hostname) is outside the container test (G12).
- **The Omarchy dependency closure** is not locked (G6).
- **The Mac as builder**: the lock tools need bash >= 4, GNU tar/coreutils and docker with aarch64 binfmt; only build-host (Fedora, x86_64) was used. `make` was not installed on build-host and was added with `dnf install make` (2 MiB).
