# Licences, redistribution and the NVIDIA acceptance step

Status: audit of 2026-11-13. Owner: ShipLicense. **This is an engineering audit of licence texts, not legal advice**; anything marked `[INFERENCE]` is a reading of a text or of repository evidence that a lawyer has not confirmed. Nothing was published, pushed or sent anywhere.

The machine-readable version of this document is `xavier_os/ship/manifest/components.tsv` (140 rows: id, name, version, licence, source URL, sha256, delivery, verdict, notes), checked by `xavier_os/ship/manifest/check_manifest.sh` (self-test: 19 checks pass; `--verify-lock` cross-checks every hashed pin of `xavier_os/lock/inputs.lock`: pass). The privacy side of an export is `SCRUB.md`.

## 1. The rule in one paragraph

We ship **our own work** (scripts, recipes, patch series, kernel configuration fragments, the validation suite, documentation) under Apache-2.0 (or the licence of the code a patch modifies). Everything that comes from **NVIDIA** is fetched by the user from NVIDIA's own servers, after the user has read and accepted NVIDIA's terms on their own machine, using our pinned URLs and sha256; no NVIDIA-derived byte is in anything we hand out, and the packages and images the user builds from those bytes stay on the user's machine. Everything else (Arch Linux ARM packages, Omarchy's repository, kernel.org sources, toolchains, models) is fetched from its original publisher and is not redistributed by us.

## 2. Verdicts

| Verdict | Meaning | Rows |
|---|---|---:|
| SHIP-OK | may be in an export / release: our files, patches under their upstream licence, or GPL binaries accompanied by a source offer | 20 |
| FETCH-ONLY | we carry only the URL and the pin; the user fetches from the publisher (for NVIDIA files after accepting NVIDIA's terms) | 105 |
| DO-NOT-SHIP | must never be in an export or release: NVIDIA-derived built packages, rootfs and key images, signing keys, operator secrets, private evidence, locally built Docker images, models with research-only terms | 12 |
| UNKNOWN | needs a legal answer or a rebuild before it may ship; the row says what resolves it | 3 |

Delivery column values: `ship`, `fetch-nvidia`, `fetch-mirror`, `fetch-registry`, `build`, `metadata`, `not-delivered`, `user-fetch-optional`, `display-only`.

## 3. Component groups

| Group | Licence | Verdict | Where the bytes come from | Notes |
|---|---|---|---|---|
| Repository scripts, Ansible layer, lock tooling, validation suite, PKGBUILDs, units, docs | Apache-2.0 (`LICENSE`) | SHIP-OK | this repository, after `SCRUB.md` rewrites | the `LICENSE` copyright line names the maintainer's login handle; the owner decides what name to use `[OWNER DECISION]` |
| Kernel patch series (`kernel-mainline/patches/linux`), our OOT patches, `gpu-open/nvhost-ctrl`, display-spec kernel patches | GPL-2.0-only (OOT hunks follow the target file: MIT in nvgpu/nvdisplay) | SHIP-OK | this repository | keep third-party NOTICE files with the patches |
| Third-party kernel patches (Cybrix `armbian-build`, jetson-nixos, NVIDIA R36.5.2 public GitLab backports) | GPL-2.0-only, MIT (nvgpu targets) | SHIP-OK | this repository, origin pinned by git revision | keep `NOTICE.cybrix`, `LICENSE.jetson-nixos`, `NOTICE.nv-r36.5.2`, `COPYING.nvdisplay` and the manifest; author and Signed-off-by lines are preserved |
| Omarchy patch queue 0001-0012 and `omarchy-desktop` recipe | MIT (derivative of Omarchy, "Copyright (c) David Heinemeier Hansson") plus Apache-2.0 for our additions | SHIP-OK | this repository | MIT notice must accompany the patches (section 5.2) |
| `gpu-composite` aquamarine/Hyprland patches | BSD-3-Clause (upstream) | SHIP-OK | this repository | keep upstream copyright; do not use upstream names to endorse |
| `gpu-session` packages: `egl-wayland-xavier` (egl-wayland 1.1.24 + our patches 0002/0003), `egl-gbm-xavier` (egl-gbm 1.1.4 + 0001), `xavier-gpu-session` (session scripts, `libgpuc-modlimit.so`, `libgpuc-fdbroker.so` (our own shim, no third-party code), `chromium-gpu`), PKGBUILD-only `hyprland-xavier-gpu` | MIT (the two NVIDIA-authored EGL external-platform libraries are MIT upstream; no NVIDIA binary inside), Hyprland BSD-3-Clause | SHIP-OK (sources fetched from `github.com/NVIDIA/*` at pinned tags, sha256 in `lock/inputs.lock`) | this repository + upstream tarballs | NVIDIA's R36.5.2 EGL/GLES userland that these libraries talk to stays a private, per-user tree and is never packaged (FETCH-ONLY, NVIDIA Driver License Agreement); keep upstream COPYING files (the packages install them) |
| Linux 6.18.63 (and 7.3.4 canary) source | GPL-2.0-only WITH Linux-syscall-note | FETCH-ONLY | cdn.kernel.org, sha256 pinned | |
| OOT NVIDIA sources (OE4T mirror of Jetson Linux R35.6.5 `nvidia-oot`, `nvgpu`, `nvdisplay`, `hwpm`, `nvethernetrm`, devicetree) | per file: nvidia-oot GPL-2.0-only (some BSD-3/MIT), nvgpu MIT text + GPL-2.0-only files, nvdisplay MIT (dual MIT/GPL-2.0 as a module), hwpm MIT + GPL-2.0-only, nvethernetrm MIT, DTS GPL-2.0 | FETCH-ONLY | GitHub OE4T repositories, git revisions pinned | SPDX/permission-text survey of the tree used for the build: no prebuilt NVIDIA blob inside (the display driver's `nv-kernel.o_binary` is built from source locally) `[INFERENCE: one tree inspected on the build host]` |
| NVIDIA Jetson Linux R35.6.5 BSP, sample rootfs, `public_sources.tbz2` | NVIDIA Driver License Agreement; the sources tarball is mixed (GPL kernel + NVIDIA licences) | FETCH-ONLY | NVIDIA | flash and (optionally) stock-kernel rebuild only |
| `nvidia-l4t-*` debs R35.6.5 (core, cuda, 3d-core, firmware, init, nvpmodel, nvfancontrol, tools, configs, xusb-firmware) and R36.5.2 (core, cuda, 3d-core, gbm, wayland) | NVIDIA Driver License Agreement | FETCH-ONLY | NVIDIA apt feeds `repo.download.nvidia.com/jetson/{t194,t234}` | the deb itself ships the agreement text |
| CUDA 12.2 toolkit debs (cudart, cublas, cufft, curand, cusolver, cusparse, npp, nvrtc, nvvm, cupti, nvtx, nvcc, cuobjdump, nvdisasm, nvprune, cuxxfilt, sanitizer, gdb, cccl, crt, nvjitlink, cudla ...) and `cuda-compat` 12.2/12.6/12.9 | NVIDIA CUDA EULA 12.2.2 | FETCH-ONLY | NVIDIA | section 4.3 explains why repackaged copies must not be shared |
| `xusb.bin` (`nvidia/tegra194`, linux-firmware commit `bdeb9f0f`) | LICENCE.nvidia | FETCH-ONLY | linux-firmware (NVIDIA branch on GitHub), sha256 pinned | embedded into the `-gpu` kernel Image: see 5.4 |
| Ubuntu 22.04 gcc-12 debs (CUDA 12.2 host compiler) | GPL-3.0-or-later with GCC runtime exception | FETCH-ONLY | ports.ubuntu.com, sha256 pinned | |
| Arch Linux ARM packages (241 in `packages-base.lock`), Omarchy package repo (37 packages), Hyprland, aquamarine, quickshell, mesa, docker, chromium ... (923 names in `omarchy-desktop-pkglist.txt`) | per package (Hyprland and aquamarine BSD-3-Clause, quickshell LGPL-3.0, mesa MIT AND BSD-3-Clause AND SGI-B-2.0, docker Apache-2.0, chromium BSD-3-Clause, glibc GPL-2.0-or-later AND LGPL-2.1-or-later, systemd LGPL-2.1-or-later ...) | FETCH-ONLY | the user's pacman, from Arch Linux ARM and Omarchy mirrors | never redistributed by us; Omarchy's repo set includes proprietary apps (e.g. `obsidian`, `superwhisper-bin`) under their own terms `[INFERENCE: not verified]`; `make alarm-snapshot` copies old pinned files only into the user's own build cache |
| Docker base images (`ubuntu`, a third-party Arch Linux ARM image) | mixed | FETCH-ONLY | Docker Hub by digest | |
| Locally built Docker images, rootfs tarball, bootstrap USB key, package repo, NVMe system | contain NVIDIA binaries and GPL packages | DO-NOT-SHIP | built on the user's machine | never uploaded |
| Mainline kernel Image + DTBs (boot tarball) | GPL-2.0-only; contains `xusb.bin` | UNKNOWN | built by the user (default) | 5.4 |
| Module tarballs of a kernel build | GPL-2.0-only / MIT | SHIP-OK in principle | built by the user (default) | signed with the builder's key; useless to another board |
| Module-signing private keys, operator ssh keys, serial password file | n/a | DO-NOT-SHIP | n/a | never exported, never printed |
| Models for benchmarks (Qwen3-8B, Qwen2.5-7B/14B-Instruct: Apache-2.0; gemma-3-12b-it: Gemma terms; Llama-3.2-3B: Llama 3.2 licence; Qwen2.5-Coder-3B: research licence; Llama-2-7b-chat: Llama 2 licence) | various | FETCH-ONLY / DO-NOT-SHIP | Hugging Face, by the user | we never ship or mirror a model (section 5.6) |
| `xavier_lite`, `scripts/llm`, `scripts/post-install`, root `ansible/` | Apache-2.0 `[INFERENCE: not audited]` | UNKNOWN | this repository | not part of the Arch/Omarchy path; ShipDesign decides scope; resolve by auditing dependencies and running the scrub |
| llama.cpp (benchmark build) | MIT `[INFERENCE: licence text not re-fetched]` | FETCH-ONLY | GitHub; the role defaults to the unpinned `master`: pin it (benchmark commit `aa75ff32`) | |

NVIDIA-delivered rows in the manifest: 59 (delivery `fetch-nvidia`, including the three licence documents shown to the user). `inputs.lock` marks 57 rows `redistributable=no`; every one of them has a manifest row and none is SHIP-OK (enforced by `check_manifest.sh --verify-lock`).

## 4. NVIDIA: what the fetcher must present, and what we never do

### 4.1 The terms in play (all verified reachable on 2026-11-13)

| Document | URL | Covers |
|---|---|---|
| NVIDIA Driver License Agreement (Jetson Linux R35.6.5, version of February 25, 2025) | https://developer.download.nvidia.com/embedded/L4T/r35_Release_v6.5/release/Tegra_Software_License_Agreement-Tegra-Linux.txt | BSP, sample rootfs, `nvidia-l4t-*` 35.6.5 debs |
| same agreement for R36 | https://developer.download.nvidia.com/embedded/L4T/r36_Release_v5.0/release/Tegra_Software_License_Agreement-Tegra-Linux.txt | `nvidia-l4t-*` 36.5.2 debs |
| NVIDIA Software License Agreement and CUDA Supplement, CUDA 12.2.2 | https://docs.nvidia.com/cuda/archive/12.2.2/eula/index.html | CUDA debs, `cuda-compat` |
| LICENCE.nvidia (License For Customer Use of NVIDIA Software) | https://raw.githubusercontent.com/NVIDIA/linux-firmware/main/LICENCE.nvidia | `xusb.bin`, firmware in linux-firmware |
| Release page (for orientation, not a licence) | https://developer.nvidia.com/embedded/jetson-linux-r3565 | |

Contacts printed in those documents: `driver-licensing@nvidia.com` (Driver License), `nvidia-compute-license-questions@nvidia.com` and `oss-requests@nvidia.com` (CUDA; Attachment B third-party/GPL source offer, e.g. cuda-gdb).

### 4.2 Clauses that drive the design (as read; not legal advice)

- Driver License s.1.1(d): redistribution of the SOFTWARE is permitted only for use with OSI-licensed kernels, with binaries unmodified and the agreement given to each recipient; s.2.1: use on NVIDIA platforms only (firmware only on NVIDIA platforms); s.2.2/2.3: no reverse engineering, no derivative works of the binaries; s.2.4: modified headers must not be distributed; s.2.7: no sublicensing or distribution except as granted. **We do not rely on s.1.1(d)**: it would require every recipient to receive the agreement and unmodified binaries, our packages modify headers at build time (the CUDA `math_functions.h` edit in the l4t PKGBUILDs), and the userland combination used with the mainline kernel is outside what NVIDIA documents. Using it would be a legal decision `[UNKNOWN: ask NVIDIA at the contact above]`.
- CUDA EULA: the Jetson exception lets a developer distribute the Jetson SDK only "in its entirety, as provided by NVIDIA, without separation of components"; our split repackaging into pacman packages does not qualify. Attachment A lists the libraries that may be shipped **inside an application with material additional functionality** (cudart, cublas, cufft, curand, cusolver, cusparse, npp, nvrtc, nvvm, cupti, nvtx and a few others); developer tools (nvcc, cuobjdump, nvdisasm, nvprune, cuxxfilt, sanitizer, cuda-gdb) are not listed and are for the licensee's own use; the driver libraries (`libcuda`, `libnvidia-ptxjitcompiler`) may be distributed only inside Docker/NGC containers. Which row falls where is in the `notes` column of each manifest row.
- Consequence: **the user's machine fetches, builds and keeps.** Whatever the user builds (`xavier-userland-select`, `l4t-*`, `cuda-*` pacman packages, the rootfs tarball, the USB key, the installed system) contains NVIDIA bytes and stays local: manifest rows `built-l4t-cuda-packages`, `built-rootfs-tarball`, `nvidia-l4t-stock-dsp-egl-tree` are DO-NOT-SHIP.

### 4.3 What the fetcher (`xavier-os fetch`) must present before it downloads a byte from an NVIDIA host

The acceptance is the user's, on their machine; the project never receives it. Required behaviour (the installer's implementation, `xavier_os/ship/lib/fetch.sh`, already has the interactive `I ACCEPT` phrase and the `--accept-nvidia-eula` flag, exit 3 on refusal, and an acknowledgement file inside the cache; read there for the exact flow, not exercised on hardware `[UNTESTED]`):

1. Before the first NVIDIA download, print: that the files come from NVIDIA, are covered by NVIDIA's terms and are not part of this project; the names and URLs of the documents in 4.1 that apply to the selected download group (R35 agreement for the BSP and 35.6.5 debs, R36 agreement when 36.5.2 debs are selected, CUDA EULA when CUDA debs are selected, LICENCE.nvidia when `xusb.bin` is selected); and the three consequences: use only on NVIDIA Jetson hardware, do not re-share the downloaded files or anything built from them, do not remove the licence text that the debs carry.
2. Require an explicit act (typed phrase or `--accept-nvidia-eula`); a non-interactive run without the flag fails closed and downloads nothing from NVIDIA hosts.
3. Record locally, never transmit: UTC time, local user name, how (interactive or flag), the list of licence URLs shown, and the sha256 of the pin file (`inputs.lock` or `components.tsv`) the consent covered. A change of the pin file, or a new document in the list, invalidates the old record.
4. Verify every download against the pinned sha256 before it is used; on mismatch stop and keep the file out of the cache.
5. Never mirror: the fetcher must not offer a "cache server", upload, or copy of downloaded NVIDIA files to any location other than the user's cache directory.

### 4.4 Documents the user should keep

The debs carry the agreement (`/usr/share/doc/nvidia-tegra/Tegra_Software_License_Agreement-Tegra-Linux.txt.gz` in `nvidia-l4t-core`, with a Debian-format `copyright` file whose licence is "NVIDIA EULA"). No separate copy of NVIDIA's text is included in this repository (it is a living document at the URLs above).

## 5. Obligations for what we do ship

### 5.1 Apache-2.0 (our files)

`LICENSE` stays in the root of any export. There is **no `NOTICE` file** in the repository today; Apache-2.0 s.4(d) only requires carrying one that exists. Because we carry third-party notices (5.2 to 5.5), the recommended practice is a root `NOTICE` that lists them (not created by this audit: the owner of the repository root decides) `[RECOMMENDATION]`. Fix the copyright holder line first (section 3).

### 5.2 MIT (Omarchy derivative)

Every copy of the Omarchy patch queue or of files derived from Omarchy must carry the upstream notice:

```
MIT License
Copyright (c) David Heinemeier Hansson
(permission notice of https://github.com/omacom/omarchy/blob/ac2690cd7be4f47e4a255f5e2e78d904d436b068/LICENSE)
```

and that licence text must travel with the patch directory (the text was fetched at the pinned commit on 2026-11-13). "Omarchy" is a registered mark (USPTO Reg. 8250209, owner Omacom Foundation, ADR 0015; no naming policy is published; the foundation lists `foundation@omarchy.org`): no export, image or archive may be named Omarchy, and the README must state that the project is not affiliated with or endorsed by Omacom/Omarchy. The text of that line is ShipDesign's.

### 5.3 BSD-3-Clause (aquamarine/Hyprland patches) and LGPL/MIT mentions

Keep the upstream copyright and the three BSD conditions with the patches; do not use the upstream project names to endorse. quickshell (LGPL-3.0) and the other packages are installed by the user's pacman and are not redistributed by us, so no LGPL relinking or source duty arises for the project `[INFERENCE: holds as long as no image or package of them is distributed]`.

### 5.4 GPL-2.0 kernel binaries (only if a prebuilt kernel is ever shipped)

The default of ADR 0017 D2 is that **every user builds their own kernel**: then no binary is distributed and no source offer is needed; the patches are GPL-2.0-only text and travel with their notices. If a prebuilt Image or module tarball is added later (gated, ADR 0017 D6), all of the following are mandatory:

- Corresponding source for the exact build: the pinned kernel tarball (URL and sha256 in the manifest), our patch series, the configuration fragments and `versions.env`, the OOT git revisions (manifest rows `nvidia-kernel-oot` and its sub-repositories), the build scripts. GPL-2.0 s.3: ship it with the binary or give a written offer valid for at least three years.
- Template for the written offer (fill in the placeholders; do not use a person's name in this repository): "This kernel and these modules are licensed under the GNU GPL v2 (some modules under MIT). The complete corresponding source is available from `<DISTRIBUTOR NAME>` at `<CONTACT OR URL>` for at least three years after the date of this release, on request, for a charge no higher than the cost of the medium."
- The licence texts (GPL-2.0, MIT of nvgpu/nvdisplay/hwpm/nvethernetrm) and per-file notices stay in the source and the notices are not stripped from the binaries' accompanying documentation.
- **The Image embeds `xusb.bin`** (`USB_BUILTIN_FW`, `CONFIG_EXTRA_FIRMWARE`). LICENCE.nvidia 2.1.2 allows redistribution for OSI-licensed operating systems only if the binary is unmodified and the licence text is provided. Whether a blob linked into a GPL Image satisfies that is not answered by the text: manifest rows `kernel-image-boot-tar` and `kernel-image-raw` are **UNKNOWN**. Resolve by: (a) legal review; (b) rebuilding with `USB_BUILTIN_FW=0` and letting the user fetch `xusb.bin` separately `[UNTESTED: whether NVMe boot still works without the built-in blob]`; (c) keeping the build-your-own default.
- Module signatures: GPL-2.0 has no anti-lock-down clause `[INFERENCE]`, but a prebuilt kernel signed by one key makes that key the root of trust for every user; ADR 0017 keeps the signing key private and unshared. Private keys are DO-NOT-SHIP.

### 5.5 Patches carried from third parties

Cybrix (armbian-build), jetson-nixos and the NVIDIA R36.5.2 backports are GPL-2.0-only (nvgpu targets MIT). Their notice files (`NOTICE.cybrix`, `LICENSE.jetson-nixos`, `NOTICE.nv-r36.5.2`, `COPYING.nvdisplay`) must stay beside the patches; the NVIDIA backports are the source diffs as downloaded from NVIDIA's public GitLab with author and Signed-off-by preserved and contain no proprietary binary.

### 5.6 Models and benchmark data

We never ship, mirror or recommend-by-download any model file. Licences as reported by the Hugging Face API on 2026-11-13 (the licence in each model repository governs): Qwen3-8B, Qwen2.5-7B-Instruct, Qwen2.5-14B-Instruct and gemma-4-12B-it-qat-q4_0-gguf Apache-2.0; gemma-3-12b-it Gemma Terms of Use (gated); Llama-3.2-3B-Instruct Llama 3.2 Community License (gated; attribution and naming duties apply to anyone redistributing); Llama-2-7b-chat Llama 2 Community License (gated); Qwen2.5-Coder-3B-Instruct a Qwen research licence ("other"). Benchmark result files under `docs/research/` are excluded from exports.

### 5.7 Names

"NVIDIA", "Jetson", "Xavier", "CUDA", "Tegra" are NVIDIA marks; "Arch Linux ARM", "Hyprland", "Omarchy" belong to their owners. Use them only to describe compatibility, with a non-affiliation statement; do not name an image or archive after them.

## 6. Open points (what resolves each)

| Point | Status | Resolution |
|---|---|---|
| Image with built-in `xusb.bin` may be shipped? | UNKNOWN | legal review, or `USB_BUILTIN_FW=0` rebuild `[UNTESTED]`, or stay build-your-own |
| Driver License s.1.1(d) as a basis to ship NVIDIA userland | not used | ask `driver-licensing@nvidia.com`; until answered, fetch-only |
| `xavier_lite`, `scripts/llm`, `scripts/post-install`, root `ansible/` | UNKNOWN (not audited) | ShipDesign scope decision, then audit dependencies and scrub |
| Copyright holder line in `LICENSE`, root `NOTICE`, project URL in two PKGBUILDs | owner decision | owner names the holder; add `NOTICE` |
| `nvidia-l4t-gbm`, `nvidia-l4t-wayland` 36.5.2 pins, `imagemagick` pin | now in `inputs.lock` (gbm/wayland hashes from NVIDIA's apt index, whose hash matches the signed `InRelease`; imagemagick from the Arch Linux ARM mirror database) | none; the debs are fetch-only like every other NVIDIA row |
| llama.cpp, cuda-samples, ansible-lint, ansible-core | unpinned or PyPI `==` only | pin by commit/hash before shipping a benchmark path |
| Omarchy proprietary default apps, per-package licences of the 923 names | `[INFERENCE]` | check `omarchy-pkg-defaults` against the user's own legal appetite; we only list names |

## 7. Evidence and what was not checked

Verified this session by reading the primary texts: the Omarchy MIT licence at the pinned commit; the licence files of Hyprland, aquamarine and quickshell; the Driver License at both URLs; the CUDA 12.2.2 EULA sections 1.1.2, 1.2, 2.2, 2.3, 2.6 and Attachments A and B; `LICENCE.nvidia` and the linux-firmware `WHENCE` entry for `xusb.bin` (pinned sha256 in the manifest); the `copyright` file of `nvidia-l4t-core` 35.6.5 on the build host; Arch package licence fields through the public Arch package search and the installed package database; the SPDX/permission-text survey of the OOT tree (a `grep -m1` per file). Hugging Face licence fields via the public API.

Not checked: any text not fetched (llama.cpp, ansible-lint, cuda-samples, mise licence files), the per-package licences of the 923 package names, files inside NVIDIA debs beyond `copyright`, trademark registrations other than the one cited in ADR 0015, and anything on a second board or a second user's machine `[UNTESTED]`. No shipped flow was run on real hardware for this audit; the fetcher flow in 4.3 is described from reading its source and was not executed by this audit `[UNTESTED]`.
