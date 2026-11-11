# MANIFEST — mainline kernel track (built on build-host, 2026-11-11, nothing installed or booted)

Builder: build-host (x86_64 Fedora 44, 8 cores), docker image `xavier-mainline-build:ubuntu24.04` (Ubuntu 24.04, aarch64-linux-gnu-gcc 13.3,
pahole 1.25), container `--cpus 4 --memory 8g`, `-j6`. Everything under `~/xavier-build/mainline/` on build-host
(`out/<KVER>-<profile>/` holds the artifacts and the raw logs quoted below). Recipe: `README.md`; pins: `versions.env`.

## 1. Kernel versions (kernel.org `releases.json`, checked 2026-11-11)

| line | version | released | role | tarball sha256 (verified: PGP detached sig by Greg KH `647F 2865 4894 E3BD 4571 99BE 38DB BDC8 6092 693E` over the .tar **and** `sha256sums.asc`) |
|---|---|---|---|---|
| stable (latest) | **7.3.4** | 2026-11-10 | canary (`KVER_CANARY`); 7.2.15 is already EOL | `b11b6df8295e8e991ff040b71aaa4994a8b55caa23b6b092907f195b5840fd1f` |
| longterm (newest) | **6.18.63** | 2026-11-10 | production (`DEFAULT_KVER`) | `81764a545072d160748beff4d9de2e7d95aa9f16e8261110288f067a2cc61d71` |

## 2. Per-version results (patches, OOT, blockers) — see §5 for timings/hashes

RESULTS_TABLE_PLACEHOLDER

## 3. Out-of-tree sources pinned

OE4T `nvidia-kernel-oot` `3428d01926de97ca8b0f25fe6edd9c76e19472a1` (branch `wip-r36.5-6.18`; submodule gitlinks in `patches/oot/README.md`).
Third-party patch origins: CybrixSystems/armbian-build `b673d05018528b6735408bd777f4e3bf33d5becf`, AkosSeres/jetson-nixos `5c52fee368f63e165e7536fc41394654c9eaf0b8`.
NVIDIA R35.6.5 `public_sources.tbz2` was **not** used for the OOT part (5.10-only nvhost; documented dead end, research 09 §3 / `patches/oot/README.md`).
XUSB firmware embedded in the Image: linux-firmware `bdeb9f0f93f18d10b281217e66e81838527ce55a` `nvidia/tegra194/xusb.bin` sha256 `adcba419d22f453a7d79ba3df302e452aa24f917dce02cefd033de2e5fa54885`.
Module-signing cert fingerprint (public; key stays on build-host `~/xavier-build/mainline/keys/modsign/`, 0600): `sha256 69:2C:67:CD:6E:5A:DD:19:BA:6F:EF:BA:87:DE:06:38:DC:C4:10:9E:3E:A3:5B:2C:E1:49:CE:A5:97:C4:55:D2`.

## 4. Hardening symbols (check-config.sh output per build)

HARDENING_PLACEHOLDER

## 5. Artifacts (sha256), timings, disk

ARTIFACTS_PLACEHOLDER

## 6. UAPI comparison for the userland-compatibility question (R35.6.5 vs R36.5 vs R39.2.1)

UAPI_PLACEHOLDER

## 7. R39.2.1 nvgpu trial rebase (time-boxed)

R39_PLACEHOLDER

## 8. Drift log (fixes written by us)

DRIFT_PLACEHOLDER
