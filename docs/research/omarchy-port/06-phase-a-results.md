# 06 - Phase A (CUDA 12.2 in an Arch Linux ARM rootfs on the running L4T board): results, 2026-11-11

Author: RootfsPackager. **Phase A PASSED** (unshare+chroot runner): the unchanged L4T R35.6.5 / kernel 5.10.216-tegra board runs an Arch Linux ARM
userland (glibc 2.43, gcc-libs 16, Python 3.14) in a chroot with CUDA 12.2.2 + `cuda-compat-12-2` installed *from our own pacman packages*;
`cuInit` works, `cuDriverGetVersion` = 12020, `deviceQuery`, a vector add and a cuBLAS SGEMM were built **inside the rootfs** with packaged
`nvcc` + packaged gcc 12 at `-arch=sm_72`, and `llama-bench` (Qwen3-8B Q4_K_M) inside the rootfs matches the host within 0.3 %. No boot chain,
UEFI, extlinux, nvpmodel (still `MODE_15W_DESKTOP`), partition or the existing rootfs was touched. Writes on the board: `/srv/alarm` only.
Not achieved: `systemd-nspawn` (cuInit = 100, see failures), a real boot of the rootfs (not attempted, out of scope for Phase A).

## Inputs and artifacts (build-host: `~/xavier-build/rootfs/`)

| Item | sha256 / state |
|---|---|
| ALARM `ArchLinuxARM-aarch64-latest.tar.gz` (md5 OK, gpg good signature, key `68B3537F39A313B3E574D06777193F152BDBE6A6`) | `42a4eeaa038994ffd31fa173256ef2f0ef511358eeb41b9ea1f8626391b9b319` |
| L4T 35.6.5 debs and CUDA 12.2.2 debs (versions identical to the board's `dpkg -l`) | sha256 == apt `Packages` index (`dl/urls.txt`) |
| GCC 12.3.0 debs, Ubuntu jammy-updates `12.3.0-1ubuntu1~22.04.3` (6 debs) | sha256 == `Packages` index (hashes pinned in `packages/cuda/gcc12/PKGBUILD`) |
| Local pacman repo `xavier-os` (21 packages, zstd) | `repo/SHA256SUMS`, `repo/xavier-os.db`; per-package prefixes below |
| Rootfs tarball `rootfs-xavier-board.tar.zst` (7.4 GB; tree 11 GB incl. a 2.3 GB repo copy in `/var/lib/xavier-repo`) | `64f23df5f68c2aa122b843c45d41957411d2ff6871853964a9bce2dc6706f85b` |

Package sha256 (first 16 hex): cuda-compat `6ca80fa63dfda835`, cuda-runtime `0800e912a3988b76`, cuda-cublas `faaf66722bfcb6ed`, cuda-math-libs `a7ef82a646a084f7`,
cuda-nvcc `a9b1f8073a59bca8`, cuda-dev `2758350c0c75c60a`, cuda-cublas-dev `2481f82857eb7edb`, cuda-math-libs-dev `9747c5ba976d51a2`, cuda-tools `16eeb9edef2d03be`,
cuda-toolkit (meta) `a06e2ac774d85f32`, gcc12 `31cc65e4a1b3f487`, l4t-core `ec6002a49a8ab247`, l4t-cuda `f17504319811b358`, l4t-3d-core `941692358df93bca`,
l4t-3d-core-gl `a96c9a6559ca8104`, l4t-firmware `5e52df234b2cd441`, l4t-init `96f3404711d54499`, l4t-jetson-cuda-runtime `96f97cc230592084`,
l4t-nvfancontrol `47d2fbb53ebbb659`, l4t-nvpmodel `5e1df68de8afb96e`, l4t-tools `7608a222a25873ae`.

**Caveat on the deployed tree:** the rootfs pushed to the board was assembled *before* two last package fixes (`cuda-12.2-nvcc.sh` / `cuda-12.2-env`
now set `NVCC_APPEND_FLAGS`, see failures 2). I copied those two files from the repo into `/srv/alarm/root` by hand (`sudo install`); the rebuilt packages in
`repo/` contain exactly those files, but the tarball above and the deployed tree differ from `repo/` in that respect. Re-run `build_rootfs.sh --force` to get a tree that matches the repo.

## Measured results (board, `alarm_enter.sh`, RUNNER=unshare; log `/srv/alarm/logs/phase_a-run2.log`)

| Check | Result |
|---|---|
| (a) ctypes `cuInit(0)` + `cuDriverGetVersion` with compat first in `LD_LIBRARY_PATH` | `cuInit=0 cuDriverGetVersion=12020 devices=1 name=Xavier` **PASS** |
| (a') same with compat removed (stock L4T 11.4 libcuda) | `cuDriverGetVersion=11040`, `cuInit=0` PASS (control: proves the 12020 above comes from `cuda-compat-12-2`) |
| `/proc/self/maps` after `cuInit` | `libcuda.so.1.1` from `/usr/local/cuda-12.2/compat`, `libnvrm_{gpu,mem,host1x,chip}.so` from the rootfs's `/usr/lib/aarch64-linux-gnu/tegra` (our l4t packages, not the host's) |
| (c) `deviceQuery` (NVIDIA/cuda-samples v12.2, `SMS=72`, `HOST_COMPILER=g++-12`, built in the rootfs) | `Result = PASS` |
| (d) 1M-float vector add (`nvcc -arch=sm_72`, managed memory) | PASS |
| (e) `cuobjdump --list-elf libcublas.so.12` | 190 `sm_72` ELF members (cublas 12.2.5.6) PASS |
| (e') cuBLAS `Sgemm` 512x512 vs CPU reference (`nvcc -arch=sm_72 -lcublas`) | status 0, PASS (tolerance 1e-2) |
| (f) `llama-bench -ngl 99 -fa 0,1 -p 512 -n 128 -r 3 -t 4 -lm none` Qwen3-8B Q4_K_M, host-built binary `~/llama.cpp-cuda122/build-default` (`aa75ff323 (12282)`) bind-mounted read-only, run in the rootfs | see table below |

llama-bench vs the host numbers of `docs/research/benchmarks/llama-cpp-cuda122-20261111.md` (same binary, same flags, `MODE_15W_DESKTOP`, no MAXN):

| | rootfs (Arch, glibc 2.43) | host (report) | delta |
|---|---:|---:|---:|
| pp512, `-fa 0` | 149.86 ± 0.44 | 149.64 ± 0.93 | +0.1 % |
| tg128, `-fa 0` | 8.44 ± 0.01 | 8.45 ± 0.01 | -0.1 % |
| pp512, `-fa 1` | 151.41 ± 0.52 | 151.12 ± 1.19 | +0.2 % |
| tg128, `-fa 1` | 9.04 ± 0.00 | 9.04 ± 0.00 | 0 % |

All within the 5 % target. The binary was **reused from the host** (it is dynamically linked against the Ubuntu 20.04 libstdc++/glibc 2.31, which run fine on
Arch's newer glibc 2.43 / libstdc++ 16, and against `libcudart.so.12`/`libcublas.so.12` resolved from the *rootfs's* `/usr/local/cuda-12.2`); I did **not** rebuild
llama.cpp inside the rootfs (~50 min at `-j4` per the benchmark report). The in-rootfs `nvcc` + gcc 12 path is proven by deviceQuery/vadd/SGEMM instead.
Run back to back with the host numbers of the earlier report (not re-measured on the host in the same minute): [INFERENCE] the 0.3 % spread is noise.

Also verified: `findmnt | grep alarm` on the host is empty afterwards (private mount namespace), `nvpmodel -q` = `MODE_15W_DESKTOP`, no process left running.

## What it took (problems found and fixed; all fixes are in the repo)

1. **nvcc 12.2 vs Arch gcc 16: impossible, even with `-allow-unsupported-compiler`.** EDG cannot parse gcc 16 headers (`0.0bf16` literal, `_Float32`
   undefined, 100 errors; measured in a clean container). ALARM has no gcc12/13. Options evaluated: (a) build gcc 12.5 from source: `configure` alone took > 10 min
   under qemu on the loaded host and the build was abandoned, a native board build (1-2 h) was the plan; (b) **repack Ubuntu jammy's GCC 12.3.0 arm64 debs** as pacman package `gcc12`
   (chosen: ready in minutes, binaries need only glibc >= 2.35, gmp/mpfr/mpc/isl/zstd sonames that Arch has, Debian multiarch paths that cannot collide with Arch's
   `/usr/lib/gcc/aarch64-unknown-linux-gnu/16`; `libstdc++.so`/`libgcc_s.so` dev symlinks are repointed to Arch's runtime). It works: deviceQuery, vadd, SGEMM compile with it.
2. **`NVCC_CCBIN` is not read by nvcc** (measured: it ran plain `gcc` and died at `host_config.h:143`). Fix: `NVCC_APPEND_FLAGS="-ccbin /usr/bin/g++-12"` in `/etc/profile.d/cuda-12.2-nvcc.sh` and `cuda-12.2-env`.
   Non-login processes (systemd units, ssh commands, cron) must go through `cuda-12.2-env` or set it themselves.
3. **glibc 2.43 `bits/math-vector.h` vs nvcc (EDG):** typedefs of ACLE builtin types (`__Float32x4_t`, `__SVFloat32_t`, ...) are "undefined" for EDG even when it emulates gcc 12.
   Fix in `cuda-nvcc-12-2`: `include/xavier-shim/bits/math-vector.h` (only the empty libmvec stubs) placed first in `nvcc.profile` `INCLUDES`. Verified indirectly: with the shim in place, deviceQuery/vadd/SGEMM compile.
   The earlier planned `sed` for glibc >= 2.41 `rsqrt/sinpi/cospi noexcept` in `crt/math_functions.h` is part of the same package (those compiles include `math_functions.h`).
4. **`l4t-firmware` vs ALARM `linux-firmware-nvidia/-broadcom`** (same file names): declared `conflicts`; `build_rootfs.sh` removes `linux-firmware*`/`linux-aarch64*` with `pacman -Rdd` first
   (the L4T kernel and NVIDIA firmware stay in charge). `libEGL.so.1` was NEEDED by tegra camera libs: `l4t-core` now depends on `libglvnd`. `libnvcudla.so` is in the compat dir (expected, not a bug).
5. Build-script bugs fixed on the way: `pacman -R` does not accept `--noprogressbar`; env variables must be exported for `docker run -e NAME`; the local repo must be `file:///repo` while assembling and rewritten to
   `/var/lib/xavier-repo` afterwards; new `ONLY=` option in `build_packages.sh` to rebuild single split packages.
6. Install test in a fresh ALARM container (`verify_packages.sh`): whole stack installs without file conflicts, `pacman -Qkk` clean, `ldconfig` finds libcuda/libnvrm (tegra) and libcudart/libcublas.
7. ALARM kernel/firmware/mkinitcpio hooks complain about missing `/proc` in the build container (`ERROR: /proc must be mounted!`); harmless, the kernel package is dropped anyway.
8. **Repo name is `xavier-os`** everywhere (pacman.conf section, db file); OmarchyLayer adapts its guard.
9. `l4t-init` keeps `nv-update-verifier.service` and `l4t-tools` ships `/etc/nv_boot_control.conf` (AGX Xavier devkit, NVMe boot) as agreed with OmarchyLayer, who dropped its duplicates.
   The unit is conditioned on not-container, `/etc/nv_boot_control.conf` and efivars.

## Failures / not done (honest list)

* **`systemd-nspawn` runner does not give CUDA access:** with the host's own systemd 245 `systemd-nspawn` (extracted to `/srv/alarm/host-tools`, `--register=no` because the host has no machined)
  the container starts and `cuDriverGetVersion` returns 12020 but **`cuInit` returns 100 (CUDA_ERROR_NO_DEVICE)**: the `/dev/nv*` nodes are bind-mounted and visible, but the container's device cgroup
  (`devices.list`) only allows the default devices (`c 1:3`, `1:5`, `1:7`, ...). `--property=DevicePolicy=auto` cannot be applied without registration. [INFERENCE] fix = explicit `DeviceAllow` via a transient
  scope or a cgroup-less runner. The default `RUNNER=unshare` (private mount/pid/uts/ipc namespaces + chroot, no cgroup change) is what passed everything above.
* `nvbootctrl dump-slots-info` inside the chroot fails (`can not open /dev/mem`, ESP mount fails): by design `/dev/mem` is not bound, the ESP is not available in the chroot. It was not run with extra privileges.
  The nv-update-verifier unit therefore stays disabled in containers. A real boot of the Arch rootfs (systemd 262 vs kernel 5.10, report 03 §3.5) is **not** covered by Phase A.
* llama.cpp was not rebuilt inside the rootfs (host binary reused, see above). No MAXN runs (user instruction). `deviceQuery` output was not archived beyond `Result = PASS` in the board log.
* The deployed tree vs `repo/` differ in two files (see caveat above).

## Board footprint
`/srv/alarm/{root (11 GB),host-tools,logs,alarm_enter.sh,phase_a_tests.sh}` owned by `user`; `root/root/phase_a/` holds the cuda-samples clone and test binaries. Read-only probes otherwise.
Rollback: `sudo rm -rf /srv/alarm`.

## Reproduce
```bash
export XB=~/xavier-build/rootfs; cd $XB                                  # on build-host
xavier_os/scripts/build_packages.sh image && xavier_os/scripts/build_packages.sh build l4t cuda/cuda-compat-12-2 cuda/cuda-toolkit-12-2 cuda/gcc12
XB=$XB xavier_os/scripts/verify_packages.sh
EXTRA_PKGS="base-devel git python cmake rsync" sudo -E xavier_os/scripts/build_rootfs.sh --tar
xavier_os/scripts/push_rootfs.sh                                          # from the Mac, `ssh-add ~/.ssh/<BOARD_KEY>`; refuses while the board is busy
# on the board
scp xavier_os/scripts/{alarm_enter.sh,phase_a_tests.sh} xavier:/srv/alarm/; sudo cp /srv/alarm/phase_a_tests.sh /srv/alarm/root/root/
cd /srv/alarm; BIND_RO="/mnt/llm-models:/models /home/user/llama.cpp-cuda122:/opt/llama.cpp-host" ./alarm_enter.sh -- bash -lc /root/phase_a_tests.sh
```

## Leftovers on build-host
`~/xavier-build/rootfs/{dl, repo, rootfs-tree (11 GB, root-owned), rootfs-*.tar.zst (7.4 GB), x, manifests}`, docker images `xavier-alarm-base` (3 GB) and `xavier-alarm-builder` (7.8 GB); no running containers.
Cleanup: `docker rmi xavier-alarm-builder xavier-alarm-base; sudo rm -rf ~/xavier-build/rootfs`.
