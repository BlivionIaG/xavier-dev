# 06 - Phase A (CUDA in the Arch rootfs on the running board): status and findings, 2026-11-11

Author: RootfsPackager. **Phase A has NOT been run on the board**: the gating condition was never met
(BenchCuda122 was still running `llama-bench` on the board through the whole session and
`docs/research/benchmarks/llama-cpp-cuda122-20261111.md` did not exist). Nothing on the board was
changed except the small, removable `/srv/alarm` tree described below. There are therefore **no
measured on-board numbers** in this file; everything under "Phase A procedure" is untested design.

## What was done (off-board, on build-host, all under `~/xavier-build/rootfs/`)

| Item | State | Evidence |
|---|---|---|
| ALARM `ArchLinuxARM-aarch64-latest.tar.gz` downloaded and verified | done | md5 OK; gpg: good signature, ALARM Build System key `68B3537F39A313B3E574D06777193F152BDBE6A6`; sha256 `42a4eeaa038994ffd31fa173256ef2f0ef511358eeb41b9ea1f8626391b9b319` |
| NVIDIA L4T 35.6.5 debs (core, cuda, 3d-core, firmware, init, nvpmodel, nvfancontrol, tools, configs, xusb-firmware) | downloaded, sha256 == apt `Packages` index | `dl/urls.txt` |
| CUDA 12.2.2 debs (37 + config-common, same versions as the board's `dpkg -l`, `cuda-compat-12-2` 12.2.34086590-1) | downloaded, sha256 == index | `dl/urls.txt` |
| `xavier_os/packages/l4t/PKGBUILD` (split, 10 packages) | **built** (10 .pkg.tar.zst; rebuilt with the fixes below) | sizes: l4t-core 6.0 MB, l4t-cuda 3.7 MB, l4t-3d-core 33 MB, l4t-3d-core-gl 31 MB, l4t-firmware 1.7 MB, rest < 0.4 MB |
| `cuda/cuda-compat-12-2` | **built** (27.7 MB) | repo/ |
| `cuda/cuda-toolkit-12-2` (split, 9 packages) | **built** (runtime 43.5 MB, cublas 305.7 MB, math-libs 530 MB, nvcc 110.9 MB, dev 41.3 MB, cublas-dev 320 MB, math-libs-dev 582 MB, tools 23.7 MB, meta 19 kB) | repo/ (20 packages, `SHA256SUMS`, `xavier-os.db`) |
| `cuda/gcc12` PKGBUILD | written, **never built** (see below) | - |
| Install test in a fresh ALARM container (`verify_packages.sh`, without gcc12) | **passed** for install: l4t + CUDA pieces + nvcc install with no file conflicts once ALARM's `linux-firmware*` are removed; `pacman -Qkk` clean; ldconfig finds libcuda.so.1/libnvrm_gpu (tegra), libcudart/libcublas.so.12 | `verify.log` on build-host |
| Unresolved NEEDED in that test | `libEGL.so.1` for tegra camera/fnet libs (fixed in PKGBUILD source with `depends=libglvnd`, **not rebuilt**), `libnvcudla.so` (lives in the compat dir, expected) | - |
| nvcc 12.2 sm_72 compile with host gcc 16 + `-allow-unsupported-compiler` | **FAILED**: EDG front end cannot parse gcc 16 headers (`0.0bf16` literal, `_Float32/_Float64` undefined, 100 errors). So gcc12 is mandatory, not optional | `verify.log` |
| `build_rootfs.sh` run, rsync, nspawn, deviceQuery, llama-bench | **not done** | - |

### Defects found by the first install test and already fixed in the PKGBUILD (rebuild of `l4t` was in progress)
`pacman -S` of the first l4t build failed with file conflicts: (1) `/usr/sbin` is a symlink to `/usr/bin` on ALARM, so NVIDIA's
`/usr/sbin/*` must be installed under `/usr/bin` (fixed with `_sbin`, units updated); (2) ALARM's tarball ships `linux-firmware-nvidia`
and `linux-firmware-broadcom`, which own `nvidia/tegra194/*.bin` and `cypress/*` (fixed: `conflicts=` in `l4t-firmware`, and
`build_rootfs.sh` removes `linux-aarch64*`, `linux-firmware*`, `uboot-*` before installing our packages).
The rebuilt `l4t` packages (04:16-04:18 in `repo/`) contain these fixes and installed cleanly.

## Findings that change the plan

1. **No `gcc12` in ALARM** (`pacman -Ss ^gcc12` empty; core has gcc 16.1.1, glibc 2.43, systemd 262). nvcc 12.2 rejects host gcc > 12
   (`host_config.h:143`). I wrote `packages/cuda/gcc12/PKGBUILD` (gcc 12.5.0, C/C++, `--prefix=/opt/gcc12`, `/usr/bin/{gcc,g++}-12`). A
   qemu-user build on build-host was started and killed: the shared host (load 10-15) made `configure` alone take > 10 minutes; a native build on the
   board (8 cores, after BenchCuda122 is done) is the realistic route. It is untested against gcc 16 as bootstrap compiler (`-std=gnu17/gnu++17` pinned, libsanitizer disabled).
   There is **no** fallback: `-allow-unsupported-compiler` with gcc 16 fails in the headers (see table). Use gcc 12 (or at most 13 [INFERENCE]). The glibc >= 2.41 `rsqrt/sinpi/cospi` fix in `crt/math_functions.h` is therefore still unproven.
2. **The board has no `systemd-nspawn`** (`systemd-container` not installed; installing it would change the host outside `/srv/alarm`).
   Done instead, with no host change: `mkdir /srv/alarm/{root,host-tools,logs}` and `apt-get download systemd-container=245.4-4ubuntu3.24`
   (same version as the installed `systemd`) + `dpkg -x` into `/srv/alarm/host-tools`; `host-tools/usr/bin/systemd-nspawn --version` prints
   `systemd 245 (245.4-4ubuntu3.24)` and resolves `libsystemd-shared-245.so`. Not yet used to start a container. `scripts/alarm_enter.sh`
   supports `RUNNER=nspawn` (that binary) and `RUNNER=unshare` (private mount/pid namespace + chroot, default). The nspawn 245 filter lacks `clone3`
   (EPERM, glibc >= 2.34 does not fall back), hence `SYSTEMD_SECCOMP=0` in the script [INFERENCE, untested].
3. ALARM's makepkg defaults to `.pkg.tar.xz` (too slow for 3 GB under qemu); the build script sets zstd -3. makepkg under qemu-user costs
   about 1.5 min per split package for PKGBUILD parsing alone: the l4t build took ~16 min, the CUDA toolkit is well over an hour.
4. Fedora/SELinux denies bind mounts to containers: `--security-opt label=disable` is required (in the scripts).
5. ALARM tarball user `alarm` has uid 1000, so the builder user needs `userdel -r alarm` first (in `build_packages.sh image`).
6. `OmarchyLayer` agreed to drop its duplicate `nv-update-verifier.service` and `/etc/nv_boot_control.conf` and depend on `l4t-init`/`l4t-tools` (IRC, 2026-11-11).
7. Systemd 262 in the rootfs is far beyond what kernel 5.10 supports as init (report 03 §3.5): a real boot needs a pinned systemd; Phase A (no `--boot`) is unaffected.

## Board footprint (everything written on the board)
`/srv/alarm/{root (empty),host-tools (288 kB deb + extracted nspawn),logs}`, owned by `user`. Rollback: `sudo rm -rf /srv/alarm`.
Read-only probes only otherwise (`dpkg -l`, `/etc/nv_boot_control.conf` copy into `l4t-tools`, `ls /dev`, `pgrep`). Board `/dev` has `nvmap`, `nvgpu/igpu0/*`,
`nvhost-*`, `l3cache`, `dma_heap/system`; no `/dev/dri`, no `/dev/host1x*`. Models are in `/mnt/llm-models/*.gguf`; BenchCuda122's build is at
`/home/user/llama.cpp-cuda122/build-default/bin/llama-bench`.

## Procedure to finish (untested)
```bash
# on build-host (packages are already built; this is the re-run recipe)
export XB=~/xavier-build/rootfs; cd $XB
xavier_os/scripts/build_packages.sh build l4t cuda/cuda-toolkit-12-2   # if the running builds were stopped
XB=$XB xavier_os/scripts/verify_packages.sh                            # pacman -S whole stack, -Qkk, ldd, nvcc compile (gcc16 + -allow-unsupported-compiler)
OURS="l4t-jetson-cuda-runtime cuda-toolkit-12-2" xavier_os/scripts/build_rootfs.sh --force   # gcc12 is not in the repo yet
# from the Mac (needs `ssh-add ~/.ssh/<BOARD_KEY>`; agent forwarding to build-host verified to reach the board)
xavier_os/scripts/push_rootfs.sh          # refuses while llama-bench/cmake/nvcc/docker run are active on the board
# on the board
cp xavier_os/scripts/{alarm_enter.sh,phase_a_tests.sh} /srv/alarm/root/root/   # or scp
BASE=/srv/alarm /srv/alarm/root/root/alarm_enter.sh -- bash -lc /root/phase_a_tests.sh   # RUNNER=nspawn to use the extracted nspawn
```
`phase_a_tests.sh` checks (a) ctypes `cuInit` / `cuDriverGetVersion` (expect 12020 with compat, 11040 without), (b) nvcc, (c) `deviceQuery`
from NVIDIA/cuda-samples v12.2 at `-arch=sm_72` with `HOST_COMPILER=g++-12`, (d) 1M-float vector add. llama-bench comparison (host vs container,
same flags `-ngl 99 -p 512 -n 128`, same model, back to back, target within ~5%) is not scripted yet: bind-ro `/mnt/llm-models` and
`/home/user/llama.cpp-cuda122` via `BIND_RO="/mnt/llm-models:/models /home/user/llama.cpp-cuda122:/opt/llama.cpp-host"`.

## Leftovers on build-host (kept so the work can resume; remove with the commands below)
`~/xavier-build/rootfs/{dl (2.7 GB debs/tarball), repo, x, manifests}`, docker images `xavier-alarm-base` (3 GB) and `xavier-alarm-builder` (7.8 GB), and
no running containers.
Cleanup: `docker rmi xavier-alarm-builder xavier-alarm-base; rm -rf ~/xavier-build/rootfs`.
