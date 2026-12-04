# 23 - `/dev/nvhost-ctrl` for the R36.5.2 userland on the mainline OOT stack (E3 blocker 1), off-board

Author: NvhostCtrl. Date 2026-11-12. **Off-board only**: no board access; everything below is static analysis of the R36.5.2 / R35 binaries and sources, a compile of the new module against the exact 6.18.63-gpu build tree on build-host, and a depmod/signature check of the resulting tarball. What only the board can show is marked [INFERENCE] or listed in section 9.
Inputs: 21 section R (E3 result), 13 (X1: R35 userland), 09 Addendum A, 16, 22 (the other E3 blocker, `fecs.bin` -40; not touched here). Deliverables: patch `xavier_os/kernel-mainline/patches/oot/0200-nvhost-ctrl-legacy-syncpt-node.patch` (in `series`), `xavier_os/gpu-open/nvhost-ctrl/` (design README, reference source, board test), new tarball `...-nvhost1.tar.zst` (section 7). Tags: [MEASURED] = observed on a file/binary/build, [INFERENCE] = not observed.

## 1. Verdict

CUDA error 801 in E3 has a precise cause: `libnvrm_host1x` (R36.5.2) selects its "NvHost" backend, which needs `/dev/nvhost-ctrl`, and **no module of the OOT set serves that node**. The symlink experiment from `/dev/nvhost-ctrl-gpu` could not have worked (that is nvgpu's own GPU ctrl node, a different ioctl family). The fix is a small, self-contained implementation of the legacy `NVHOST_IOCTL_CTRL_*` ABI on top of host1x syncpoints, added **to the existing `host1x-nvhost` module** (so the node exists as soon as nvgpu's dependency loads, no loader change). It compiles with the real 6.18.63-gpu Kbuild flags (`-Werror`), the signed module passes the merged `depmod -e -E` (0 messages), and the new tarball differs from the E3 one in exactly one file. It is **not** yet proven that CUDA then initialises: that needs the board, and the second E3 blocker (`fecs.bin` -40, report 22) must be removed in the same boot to get past GPU power-on.

## 2. Findings

### 2.1 Which backend `libnvrm_host1x` uses, and why it needs the node [MEASURED, static disassembly of the R36.5.2 libs]

`NvRmHost1xOpen` (`libnvrm_host1x.so` 0x90a4) keeps a global mode (0 = undecided, 1 = NvHost, 2 = DRM). When undecided, a probe (0x8ec0) does `opendir("/dev/dri")`, opens every entry whose name starts with `render` (`open("/dev/dri/%s", O_RDWR|O_CLOEXEC)`), issues `DRM_IOCTL_VERSION` (`0xc0406400`) and `strcmp`s the driver name with `"tegra"`.

* **Tegra DRM render node present: mode 2.** The library then uses `DRM_TEGRA_*` (channel open/close/map, syncpoint allocate/free/wait, submit: `0xc0186450`, `0xc0086451`, `0xc0106452`, `0xc0086460/61`, `0xc0206462`, `0xc0486454`) plus `/dev/host1x-fence` (ioctls `'X'`: `0xc0085810`, `0xc0105811`, `0xc0185805`, `0xc0105802`), which the OOT `host1x-fence` module already provides.
* **Otherwise mode 1** (0xb830): `NvRmMemMgrInit`, `malloc(4)`, `open("/dev/nvhost-ctrl", O_RDWR|O_CLOEXEC)` (path string at rodata 0xda58); failure returns NvError 2, which libcuda reports as 801.

The choice depends **only** on the DRM probe: not on the chip id, an environment variable or sysfs. The only `NVRM_*` strings in the libs are `NVRM_GPU_*` (libnvrm_gpu) and `NVRM_FORCE_GENERIC_SOC` (libnvrm_chip); there is no knob that selects `host1x-fence`. E3's strace shows exactly this sequence: `open("/dev/nvmap")` ok, `/dev/dri` ENOENT, `/dev/nvhost-ctrl` ENOENT (`docs/research/state-snapshots/post-e3-cuda-nvhost-20261112.txt` lines 469-473), then 801. R35 on the stock kernel does the same (`/dev/dri` ENOENT, then `/dev/nvhost-ctrl`; section 13 and the X1 traces): the R36 library still carries the whole legacy backend, and the stock kernel serves it from `drivers/video/tegra/host/host1x/host1x.c` (R35 kernel source on build-host `~/xavier-build/kernel/ks/kernel/nvidia/...`: `nvhost_ctrlctl` ~624-727, `nvhost_ctrlops` 729).

### 2.2 Why the symlink experiment proved nothing

`/dev/nvhost-ctrl-gpu` (510:2) is created by nvgpu for its **own** GPU control device (legacy name pattern `nvhost-%s-gpu`, nvgpu `os/linux/ioctl.c:194,212-215`; ioctl magic `'G'`). The userland's ctrl ioctls are magic `'H'`. Through the symlink every request would have returned `ENOTTY`/`EINVAL`, and `GET_CHARACTERISTICS` failing makes `libnvrm_host1x` return error `0x3000f` (0x6cb8-0x6cd0). So the experiment could only be "inconclusive".

### 2.3 What the OOT tree does and does not contain

* `host1x-nvhost` (`nvidia-oot/drivers/gpu/host1x-nvhost/nvhost.c`, 969 lines) is a helper **library**: its `module_platform_driver(nvhost_driver)` (line 968) has an empty probe; it exports the `nvhost_*` helper symbols that nvgpu, nvidia.ko and the camera/DLA modules link against.
* `nvhost_client_device_init()` creates the `nvhost-ctrl-<dev>` / `nvhost-<dev>` nodes (with `pdata->ctrl_ops`), but is only called by the camera/ISP/NVCSI/capture/nvdla drivers, which the deployed headless module subset leaves out. None of the 12 E3 modules contains the string `nvhost-ctrl` [MEASURED, 21 section R]. The later xavier3 OOT build did compile and sign `nvhost-nvdla.ko`; it was not included in the deployed subset ([report 37](37-cuda-126-native.md)).
* The uapi header `nvidia-oot/include/uapi/linux/nvhost_ioctl.h` (536 lines) is there (only nvdla uses it), so the ABI is exactly defined.

### 2.4 The ioctls actually issued by the R36.5.2 libs on the ctrl node [MEASURED: every `movk`-built request code in `libnvrm_host1x.so`, decoded against the header; confirmed by the compile-time asserts of the test tool]

| code | request | where it matters |
|---|---|---|
| `0xc010480e` | `GET_CHARACTERISTICS` (32-byte buffer) | lazy `NvRmHost1xOpen` (0x6c20-0x6cb4); failure = error `0x3000f`. R35 trace: once |
| `0x80084810` | `POLL_FD_CREATE` | waiter allocation. R35 trace: several |
| `0x40104811` | `POLL_FD_TRIGGER_EVENT` | arm a threshold on a waiter fd |
| `0xc0204809` | `SYNCPT_WAITMEX` | blocking wait. R35 trace: many; some return `-1 EAGAIN` on timeout |
| `0xc0084801` | `SYNCPT_READ` | (0x6360) |
| `0x40044802` | `SYNCPT_INCR` | |
| `0xc018480b` / `0xc020480a` | `SYNC_FENCE_CREATE` (64-bit / `NVHOST32` layout) | |
| `0xc0104813` | `SYNC_FILE_EXTRACT` | |
| `0xc0104812` | `ALLOC_SYNCPT` | |
| `0xc008480f` | `CHECK_MODULE_SUPPORT` | |
| `0xc0184814` | `GET_SYNCPT_DMABUF_FD` | |
| `0xc0104806` / `0x400c4803` | `SYNCPT_WAITEX` / `SYNCPT_WAIT` | a second wait routine (0x70f0) that calls `NvRmChipGetPlatform` first; [INFERENCE] simulation/other platforms |

The library also issues channel-fd requests (clock rate `0xc0084809`/`0x4008480a`, `SET_TIMEOUT 0x4004480b`, `SET_ERROR_NOTIFIER 0xc018486f`, `REGISTER_BUFFER 0xc0104820`, `ATTACH_SYNCPT 0xc008481f`, `MODULE_REGRDWR 0xc020481b`, ...). They go to per-engine `/dev/nvhost-<engine>` channel nodes opened by `NvRmHost1xChannelOpen`; nothing in the E3/R35 CUDA traces opens one, and the imports show why: `libnvrm_sync` imports only `NvRmHost1xOpen/Close/GetDefaultOpenAttrs/WaiterAllocate/WaiterFree/SyncpointWait`, i.e. the CUDA path touches the **ctrl** fd only (R35 open order: `/dev/dri` ENOENT, ctrl open, soc0 sysfs reads, nvgpu ctrl probe, second ctrl open, `GET_CHARACTERISTICS`, `POLL_FD_CREATE`, then `WAITMEX`). R35 also showed the node is a hard dependency (13: forcing the open to fail makes every CUDA call return 801).

### 2.5 The R35 reference and the OOT host1x API

Legacy semantics were taken from `host1x.c` of the R35 kernel: syncpoint read/incr/waitex/waitmex (156-235), sync_fence_create (237), characteristics (383-410, set at 1099-1108), poll_fd (470-570), sync_file_extract (572); `GET_VERSION` returns 2; timeouts return `-EAGAIN`; WAITMEX reports `NVHOST_CLOCK_MONOTONIC` (1). T194 legacy: 704 syncpoints, 32 mlocks (`hardware_t194.h:31-32`); the mainline/OOT host1x07 here has 1024 syncpoints (shim `0x60000000`, size `0x400000`, page `0x1000`), so `num_syncpts` is taken from the live host1x.

Everything needed exists in the OOT host1x (6.18, `nvidia-oot/drivers/gpu/host1x/`): `host1x_syncpt_{alloc,id,incr,wait_ts,read,read_max,get_by_id,get_by_id_noref,put}` (`syncpt.c`; `wait_ts` returns `-EAGAIN` on timeout), `host1x_fence_{create,extract,cancel}` (`fence.c`), header `include/linux/host1x-next.h`. `host1x-fence/dev.c` already implements the DRM-mode kernel side of the same job (fence fd create/extract, poll fd create/trigger); the new code's poll-fd and extract paths are ported from it.

## 3. Design (details in `xavier_os/gpu-open/nvhost-ctrl/README.md`)

* A misc device `nvhost-ctrl` (`MISC_DYNAMIC_MINOR`, 0660) in `host1x-nvhost`; udev's existing `KERNEL=="nvhost*"` rule gives `root:video`. `host1x-nvhost` is loaded by `xavier-gpu-load` as its own step and is a dependency of nvgpu/nvidia, so the node appears with no loader change.
* host1x is found like the other OOT helpers do: `of_find_matching_node` (`nvidia,tegra194-host1x` / `tegra234`) -> `of_find_device_by_node` -> `platform_get_drvdata`. `open()` returns `-EAGAIN` until `device_is_bound()` (host1x sets its drvdata at `dev.c:889` but builds the syncpoint table only at `dev.c:951`, so drvdata alone is not a ready signal).
* `nvhost_ctrl_ioctl` switches on the whole command word (so a wrong size or magic is `-ENOTTY`), copies at most 32 bytes (the largest argument, WAITMEX) in and out, and serves the families of section 2.4 on `host1x_syncpt_*`/`host1x_fence_*`. Unsupported: `MODULE_MUTEX`, `MODULE_REGRDWR` (both layouts), `SYNC_FENCE_SET_NAME`, `GET_SYNCPT_DMABUF_FD` -> `-EOPNOTSUPP`.
* `ALLOC_SYNCPT` = `host1x_syncpt_alloc(CLIENT_MANAGED)` + an anon-inode fd whose release does `host1x_syncpt_put`; `SYNCPT_INCR` is only allowed on such syncpoints (deliberate hardening; the legacy driver incremented any). Reads and waits work on any syncpoint below `nb_pts` (nvgpu's included, which is the point).
* Registration failure is non-fatal (`pr_warn`): the exported helpers of `host1x-nvhost` must keep working for nvgpu.
* Changes to existing files (patch `0200`): `nvhost.c` replaces `module_platform_driver()` by explicit `module_init/exit` (a module has one init), `Makefile` adds `nvhost_ctrl.o`, new private header with the two prototypes (`-Wmissing-prototypes -Werror` build). Deviations from the legacy driver are listed in the README (INCR restriction, `O_CLOEXEC` fds, characteristics `flags` = 0: the three flag bits are exposed by internal getters of the library only and the CUDA-reachable imports do not include them [MEASURED, dynamic symbols]).

### Route A (not taken): steer the library to its DRM backend

If a tegra DRM render node existed the library would use `host1x-fence` and the DRM syncpoint ioctls and never open `/dev/nvhost-ctrl`. The OOT `tegra-drm.ko` builds (render capable, `drm.c:908`; not in the compute tarball; the gpu kernel has `# CONFIG_DRM_TEGRA is not set`), but its `tegra_host1x_driver` binds only after **all** DT sub-devices are present and probed (nvdec, vic, nvjpg, nvenc, the display hub with four DCs, dpaux in `p2972.dts`): that is the E3b display bring-up, a much larger and riskier change, and it would also need the DRM-mode ioctls (`DRM_TEGRA_SYNCPOINT_*`) to behave. Documented as the fallback if route B shows an unexpected incompatibility.

## 4. Patch

`xavier_os/kernel-mainline/patches/oot/0200-nvhost-ctrl-legacy-syncpt-node.patch`, line `nvidia-oot 0200-nvhost-ctrl-legacy-syncpt-node.patch` appended to `patches/oot/series` (after `nv-nvgpu-0008`). Touches only `nvidia-oot/drivers/gpu/host1x-nvhost/{Makefile,nvhost.c}` (+ the two new files `nvhost_ctrl.c` ~810 lines and `nvhost_ctrl.h`). [MEASURED] applies with `patch -p1 -F0` on the pristine OE4T `3428d019` files and reproduces the build-tree files byte for byte. Not tried on the 7.3 series (`patches/oot/7.3/`); [INFERENCE] the code uses no API that 7.x removed that I know of, but `dma_fence_array_create`/`sync_file_create` and the host1x-next calls are unverified there.

## 5. Compile evidence [MEASURED, build-host, `nice -n 19`, 2 CPUs, `~/xavier-build/NvhostCtrl/work`]

* Build tree: reflink copy of the E3 6.18.63-gpu kernel build tree + OOT tree; `build.sh oot` (OOT_REUSE=1, exact flags of E3: `-Werror`, `CONFIG_MEDIA_SUPPORT=`, ...) recompiled only `nvhost.o nvhost_ctrl.o` and relinked `host1x-nvhost.ko` (no warnings from the new code; the pre-existing `missing MODULE_DESCRIPTION` modpost warning is the only one). Exit 0 on the first compile of the source, again after the `device_is_bound` change.
* `ootpackage`: 96 modules installed and signed ("Xavier mainline module signing", `MODULE_SIG_FORCE` key of the E3 build); `oot-depmod.txt` is **empty**: `depmod -e -E` (kernel `Module.symvers` + the merged OOT `all.symvers`, compute set) = rc 0, 0 messages. `host1x-nvhost` still depends only on `host1x` (`modules.dep` byte-identical to E3: sha256 `bce66e2db2c83cc3785e12300b579f09bcd741b52517b970413ffda57d95dcd0`, the value pinned as `SHA_DEP`).
* New `host1x-nvhost.ko` (66316 B, old 47460 B): `strings` shows `nvhost-ctrl`, `nvhost-event-poll-fd`, `nvhost-syncpt` and `host1x-nvhost: cannot register /dev/nvhost-ctrl: %d`; the E3 module has 0 occurrences of `nvhost-ctrl`. `modinfo`: vermagic `6.18.63-xavier1-gpu SMP preempt mod_unload aarch64`, signer `Xavier mainline module signing`, depends `host1x`.
* Compared with the E3 OOT tarball: same 20 files; **only** `updates/drivers/gpu/host1x-nvhost/host1x-nvhost.ko` differs (every other module is byte-identical, i.e. the build is deterministic).

Not exercised (no hardware): the module has never run; runtime behaviour of the syncpoint paths is covered by the board test below.

## 6. Test tool

`xavier_os/gpu-open/nvhost-ctrl/test/nvhost_ctrl_test.c` (+ `build_test.sh`): static aarch64, no kernel headers. Compile-time asserts pin the request codes and the 32-byte characteristics struct to the values found in the R36.5.2 library (all pass: it compiled with `-Wall -Wextra -Werror`). It allocates its own client-managed syncpoint, so it never touches nvgpu's syncpoints, and checks: open (twice), `GET_VERSION` == 2, `GET_CHARACTERISTICS` (full, short buffer, size 0), `CHECK_MODULE_SUPPORT`, `ALLOC_SYNCPT` (+ bad flags), `READ`/`READ_MAX` (+ invalid ids), `INCR` x3, `WAIT/WAITEX/WAITMEX` on a reached value (clock id and time stamp plausibility), timeout (`-EAGAIN`, ~60 ms), a blocked wait woken by a later increment, `POLL_FD_CREATE/TRIGGER_EVENT` (no event before, event after, immediate event, pending trigger torn down on close, bad arguments), `SYNC_FENCE_CREATE` (64-bit single point, 32-bit two-point array) + `SYNC_FILE_EXTRACT` round trip + signalling, negative cases (`-ENOTTY`, `-EOPNOTSUPP`), and freeing the syncpoint. `-m` prints a request-code matrix of the library codes with errno. Binary built on build-host: sha256 `a2e833164ffd777cd7bf0ef8bf4ff5c60151b1e586014a74fc4ea583ddbe2412` (static ELF aarch64, 788368 B). Run on build-host under the host kernel it only reports the expected `FAIL open: ENOENT` (smoke check of the harness).

## 7. Artifacts (build-host `~/xavier-build/NvhostCtrl/out/`, not in git; E3 artifacts in `~/xavier-build/mainline/out/6.18.63-gpu/` untouched)

| file | sha256 |
|---|---|
| `xavier-mainline-gpu-oot-modules-6.18.63-xavier1-gpu-nvhost1.tar.zst` (1909568 B; the compute set the stage script extracts) | `99708b89fed776d3a8927ac03296096d3626c2ec8198c66f9782f24722c9d97f` |
| `xavier-mainline-gpu-oot-modules-all-6.18.63-xavier1-gpu-nvhost1.tar.zst` (2635488 B; full set, reference only) | `8f2891c050bd567aa9aa933c0f01a1a937a701e0a9e36c73de67dc4f52b52c34` |
| `nvhost_ctrl_test` (static aarch64) | `a2e833164ffd777cd7bf0ef8bf4ff5c60151b1e586014a74fc4ea583ddbe2412` |
| E3 `xavier-mainline-gpu-oot-modules-6.18.63-xavier1-gpu.tar.zst` (for comparison) | `66018604222274b28f4b20a7b351288fb8d5e945a54a1d2caa18ac20b232eb2a` |

## 8. E3b delta (what changes relative to the E3 run)

1. **Artifact**: scp `xavier-mainline-gpu-oot-modules-6.18.63-xavier1-gpu-nvhost1.tar.zst` (and `nvhost_ctrl_test`) from `~/xavier-build/NvhostCtrl/out/` to `/tmp/e3/` on the board. Kernel image, DTB, `modules` tarball, R36 userland packages: unchanged.
2. **`xavier_os/scripts/usb/stage_mainline_e3.sh`** (not edited by this task):
   * `SHA_OOT` default (line 45) -> `99708b89fed776d3a8927ac03296096d3626c2ec8198c66f9782f24722c9d97f`;
   * `TAR_OOT` (line 51) -> `xavier-mainline-gpu-oot-modules-$KREL-nvhost1.tar.zst` (a different name so the E3 file is never overwritten in `/tmp/e3`; the extraction at line 172 uses `$TAR_OOT` only);
   * `SHA_DEP` unchanged (modules.dep identical), the 938-file union count unchanged (same file set), the stale-modules check at lines 183-188 unaffected;
   * optional: in the loader (`xavier-gpu-load`, line ~300-312) add `$DEVD/nvhost-ctrl` to `nodes()` and to the 30 s wait (`[ -c $DEVD/nvhost-ctrl ]`), so a missing node is reported at load time instead of at the CUDA run;
   * `SHA_OOT`/`TAR_OOT` are used by the artifact check (lines 107-111), the module extraction (152, 165, 172) and `status` (500-501); no other place names the tarball.
3. **`e3_collect.sh`** line 151: the `/dev/nvhost-ctrl` row is `INFO`; make it a pass/fail row and run `nvhost_ctrl_test -v` and `nvhost_ctrl_test -m` right after the module load (before CUDA), saving the output. Keep the strace of the CUDA run (watch for the first `ioctl` on the ctrl fd that returns an error, and for `GET_SYNCPT_DMABUF_FD`/`MODULE_REGRDWR`/`MODULE_MUTEX`).
4. **Same boot, other blocker**: nvgpu power-on still fails with `fecs.bin` -40 unless report 22's fix is applied (`firmware_class.path=/usr/lib/firmware`, or the optional patch `0100`). CUDA needs both fixes before it can be judged; `nvhost_ctrl_test` does not depend on GPU power-on, so it validates the node on its own. Apply both for E3b.
5. **Procedure** on the board after `xavier-gpu-load load`: `ls -l /dev/nvhost-ctrl` (expect `crw-rw---- root video`), `nvhost_ctrl_test -v` (14 PASS expected), `nvhost_ctrl_test -m`, then the CUDA test; collect `dmesg | grep -i nvhost` (the module logs `cannot register /dev/nvhost-ctrl: <err>` if the misc registration failed).

## 9. Risks and unknowns

1. **Not run on hardware.** The first execution is E3b. The ioctl codes and layouts are checked against the library at compile time, the semantics against the legacy source and the R35 traces, not against a running system.
2. **Semantic gaps that CUDA might hit** (all return `-EOPNOTSUPP`, so they would show up in the strace): `GET_SYNCPT_DMABUF_FD` (the library issues it for `NvRmHost1xSyncpointCreateFullDmaBufFd`/GPU-visible syncpoint shim mapping; whether the CUDA init path needs it is [INFERENCE] no, since E3-era R35 traces never issued it), `MODULE_MUTEX`/`REGRDWR`, `SYNC_FENCE_SET_NAME`.
3. `GET_CHARACTERISTICS` values (flags 0, `num_mlocks` 32, `num_syncpts` 1024, `syncpts_base` 0/limit = `nb_pts`). The legacy driver reported `syncpts_base/limit` from `info.pts_base/pts_limit`; no consumer of those fields is reachable from CUDA (imports), but a difference from the real T194 pool (e.g. a base > 0) could matter to nvgpu's own use; nvgpu does not read it from this node.
4. **Waits on nvgpu syncpoints** rely on the GPU incrementing syncpoints through the shim and host1x taking the interrupt; if the OOT nvgpu increments through a path host1x does not see (no threshold interrupt), a blocking `WAITMEX` would time out with `-EAGAIN` instead of waking. `host1x_syncpt_wait_ts` polls the hardware value for 50 us and then waits for the interrupt; timeouts are bounded by the caller's timeout.
5. `SYNCPT_INCR` restricted to allocated syncpoints: if the library increments a syncpoint it did not allocate through `ALLOC_SYNCPT`, it gets `-EINVAL` (R35 traces never show `INCR`).
6. Host1x unbind (sysfs) while a ctrl fd is open is not guarded (same as the other helpers); module unload is protected by the file owner reference.
7. The 7.3 series is untested with this patch; the patch is in the shared `series`, so a 7.3 rebuild would apply it too (revisit if the 7.3 build is resumed).
8. `-ELOOP` firmware (report 22) and anything after GPU power-on (ACR/FECS, channel setup) are independent of this change.
