# 22 - nvgpu firmware `-40` (ELOOP) on 6.18: root cause, reproduction, fix

Scope: the first E3 boot (report 21) failed the first GV11B power-on with `loading /lib/firmware/gv11b/fecs.bin failed with error -40` on every
search path. Off-board only (the board was not touched): source analysis of the 6.18.63 tree and the OE4T nvgpu `3428d019`, plus an emulated
reproduction that boots the **real** `6.18.63-xavier1-gpu` Image (sha256 `7c7ab4aa...3166`, `MANIFEST.md` 5) under QEMU on build-host.
Tags: [MEASURED] observed in a run of this report, [SOURCE] read in the cited line, [INFERENCE] reasoned, not observed.

## 1. Verdict

**The files are fine and the blobs are not missing. `-40` is the kernel's symlink budget (`MAXSYMLINKS` = 40) running out.**
nvgpu powers the GPU on from inside `open("/dev/nvgpu/igpu0/ctrl")`. The firmware loader reads every blob with a *nested* path lookup, and a
nested lookup starts with the *outer* lookup's symlink counter and hands its count back to it. Each of the loader's search paths crosses the
`/lib -> usr/lib` symlink of the merged-/usr root once. The power-on loads ~5 blobs (each costing 8 symlink hops) before `fecs.bin`, so the 40
hops are spent just there; from then on every lookup returns `ELOOP`, existing or not. That is why `-40` also appears for paths that do not
exist (`updates/.../tegra19x/fecs.bin`): the counter is checked when `/lib` is followed, before the walk can say `ENOENT`.

**Fix (no rebuild, no package change):** make the loader's first search path a path that contains no symlink:
`firmware_class.path=/usr/lib/firmware` on the L3 cmdline, or, with the L3 label unchanged, `echo /usr/lib/firmware >
/sys/module/firmware_class/parameters/path` before the GPU stack is loaded. [MEASURED] in QEMU: the whole first-power-on sequence then
succeeds even when the outer lookup has already used 39 symlinks. Optional belt-and-braces: OOT patch `0100-fw-nvgpu-request-firmware-from-kworker.patch`
(section 6). Exact E3b change list: section 7.

## 2. The board signature (E3, `docs/research/state-snapshots/post-e3-dmesg-20261112.txt:894-904`)

```
[157.657765] gk20a 17000000.gpu: loading /lib/firmware/gv11b/fecs.bin failed with error -40            <- only the 4th gv11b path
[157.658050] gk20a 17000000.gpu: Direct firmware load for gv11b/fecs.bin failed with error -40
[157.658331] ... loading /lib/firmware/updates/6.18.63-xavier1-gpu/tegra19x/fecs.bin failed with error -40   <- all 4 tegra19x paths
[157.658634] ... /lib/firmware/updates/tegra19x/fecs.bin  [157.658914] ... /lib/firmware/6.18.63-xavier1-gpu/tegra19x/fecs.bin
[157.659193] ... /lib/firmware/tegra19x/fecs.bin          [157.659693] Direct firmware load for tegra19x/fecs.bin failed with error -40
[157.660017] nvgpu: ... nvgpu_gr_falcon_init_ctxsw_ucode:319  [ERR]  failed to load fecs ucode!!
```

Two facts that the "path / symlink layout" theories could not explain, and the counter explains both: (a) for `gv11b/fecs.bin` the first three
paths are silent (they are `ENOENT`, which the loader does not log, `main.c:555-562`) and only the **fourth** reports `-40`; (b) all four
`tegra19x` paths report `-40` although `tegra19x/` has no `fecs.bin` at all (deb listing: only `nvhost_nvdec040_ns.fw`, `nvhost_nvenc070.fw`,
`nvhost_nvjpg012.fw`; `ls -l /usr/lib/firmware/tegra19x` in `post-e3-boot-20261112.txt:219-236`). The state flips from "ENOENT" to "ELOOP"
in the middle of one `request_firmware()`: the counter crossed 40 between the 3rd and 4th lookup.

## 3. Root cause, with the source (6.18.63; 7.3.4 is identical, checked)

1. **Trigger inside `open()`** [SOURCE]: `gk20a_ctrl_dev_open()` (`nvgpu/drivers/gpu/nvgpu/os/linux/ioctl_ctrl.c:102`) does
   `if (!g->sw_ready) { err = gk20a_busy(g); ... }` (`:153-156`); `gk20a_busy` -> `pm_runtime_get_sync` ->
   `gk20a_pm_finalize_poweron` (`module.c:226,453`) -> `nvgpu_finalize_poweron` (init table `common/init/nvgpu_init.c:947-977`:
   `pmu_early_init` (3 blobs, `common/pmu/fw/fw.c:245-275`), `nvgpu_netlist_init_ctx_vars` (`NETA..NETD_img.bin` until the major matches,
   `common/netlist/netlist.c:574-640`), then `acr_construct_execute` -> `fecs.bin`, `gpccs.bin`, `fecs_sig.bin`, `gpccs_sig.bin`
   (`common/gr/gr_falcon.c:317,328`, `common/acr/acr_blob_construct.c:167`), `acr_ucode_prod.bin`). The open's `path_openat()`
   (`fs/namei.c:4117-4139`) calls `do_open()` -> `vfs_open()` -> `chrdev_open` -> nvgpu with `current->nameidata` still set.
2. **nvgpu asks for each blob up to three times** [SOURCE] (`os/linux/firmware.c:62-101`): `nvidia/gv11b/<f>` via `request_firmware_direct`
   (no warning), then `gv11b/<f>` via `request_firmware`, then (if still missing) `tegra19x/<f>`.
3. **The loader tries 4 absolute paths per request** (`drivers/base/firmware_loader/main.c:471-478`, loop `:514-570`):
   `fw_path_para` (empty unless `firmware_class.path=`), `/lib/firmware/updates/<UTS>`, `/lib/firmware/updates`, `/lib/firmware/<UTS>`,
   `/lib/firmware`. Each one is read with `kernel_read_file_from_path_initns()` (`fs/kernel_read_file.c:147-171`) = `file_open_root()` ->
   `do_file_open_root()` (`fs/namei.c:4173-4197`) -> `set_nameidata()`.
4. **The nested walk inherits and returns the counter** [SOURCE] (`fs/namei.c:660-694`): `__set_nameidata` does
   `p->total_link_count = old ? old->total_link_count : 0;` (`:671`) and `restore_nameidata` does
   `old->total_link_count = now->total_link_count;` (`:693`). So the symlinks followed by *all* nested lookups of one syscall add up.
5. **Each path crosses a symlink** [SOURCE]: `reserve_stack()` (`fs/namei.c:1878`) does `if (nd->total_link_count++ >= MAXSYMLINKS) return
   -ELOOP;` (`MAXSYMLINKS` = 40, `include/linux/namei.h:13`; `ELOOP` = 40, `uapi/asm-generic/errno.h:21`) every time a symlink is followed, and
   `/lib` is a symlink on Arch (`lib -> usr/lib`; `stage_mainline_e3.sh:149-150` insists on it). The check is in `pick_link()` (`:1904-1909`),
   before the next component is looked up, so a missing `updates/` directory does not stop it.
6. **Arithmetic**: one request tries 4 paths = **4 hops** [MEASURED, section 5]; one blob found in `gv11b/` costs 4 (the `nvidia/gv11b` miss) + 4 =
   **8 hops**. Before `fecs.bin` the power-on loads `gpmu_ucode_image`, `gpmu_ucode_desc`, `pmu_sig` and one `NETx_img` = 32 hops; `fecs.bin`
   then spends 7 more (4 `nvidia/gv11b` + 3 `gv11b` misses) and the 8th lookup, `/lib/firmware/gv11b/fecs.bin`, is the one that gets `-40` iff the
   outer count was 40 before it, i.e. the outer lookup already held 1 hop: **exactly the board pattern** (section 5, row 2). [INFERENCE] where that one
   extra hop comes from on the board (the path the opener used, or one more cached/uncached lookup); the exact value does not change the
   conclusion, the budget is gone within the first dozen requests either way.

Why the other theories are out: the loader does not use `LOOKUP_NO_SYMLINKS`/`O_NOFOLLOW` (`kernel_read_file_from_path_initns` opens
`O_RDONLY`), the 15 blobs are regular files (`ls`, deb listing), `do_file_open_root`'s root-is-a-symlink `ELOOP` (`:4181-4182`) would fail the
three `ENOENT` paths too, no `nosymfollow` mount (`/dev/nvme0n1p1 ext4 rw,noatime`, `post-e3-20261112.txt:22-23`), and nvgpu/the series
patch nothing in `fs/` or the loader (`os/linux/firmware.c` is byte-identical to upstream OE4T, sha256 `67fd72db...b38d9`).

## 4. Why this was not seen before

* The failure needs all three of: power-on inside `open()` (the first open of the node finds `sw_ready` false, `gk20a_ctrl_dev_open:153`), a
  symlink on every loader path (merged-/usr, 1 hop per attempt) and enough blobs (8 hops each). [MEASURED] row 0 of section 5: the identical
  sequence on the identical rootfs, run from module init (`finit_module(fd)`: no path walk, `current->nameidata == NULL`), succeeds. Whether
  the stock 5.10 primary reaches the same limit was not examined.

## 5. Emulated reproduction (QEMU, real Image) [MEASURED]

Setup (build-host, `~/xavier-build/FwElooP/`, 2 CPUs, ~9 s per boot, nothing touched outside it): the **built `6.18.63-xavier1-gpu` Image** from
`xavier-mainline-gpu-boot-...tar.zst` on `qemu-system-aarch64 -M virt,gic-version=3 -cpu cortex-a72` (alpine container; the Image's config has
`VIRTIO_BLK/PCI`, `PL011`, `EXT4`), root = an ext4 image built with `mke2fs -d` that has the L3 layout: merged-/usr (`/lib -> usr/lib`),
`/usr/lib/firmware/{gv11b,tegra19x,nvidia}` copied with `cp -a` from the `nvidia-l4t-firmware 35.6.5` deb exactly as `packages/l4t/PKGBUILD:152-157`
does, a static aarch64 busybox, and a signed test module (`MODULE_SIG_FORCE=y` is set; signed with the build key, vermagic matches).
The module (appendix A) registers `/dev/fwtest`; its `open()` replays the GV11B power-on blob sequence **with nvgpu's own lookup order**
(`nvidia/gv11b` direct, `gv11b`, `tegra19x`) and prints the outer `nameidata.total_link_count` (offset 88 from `pahole -C nameidata vmlinux`)
around each request. Outer lookup depth is varied by opening the node through a chain of `k` symlinks.

| # | rootfs / loader | outer lookup already holds | result |
|---|---|---|---|
| 0 | stock layout, the same sequence x3 (30 blob requests) run from module init (`finit_module(fd)`: no path walk, `current->nameidata == NULL`, trace prints -1) | none | **all 30 OK**; the same x3 sequence from `open()` fails at the 6th blob (row 1) |
| 1 | stock layout, no fix | 0 hops | pmu x3, `NETA`, `fecs.bin` OK; **`gpccs.bin`: `loading /lib/firmware/updates/6.18.63-xavier1-gpu/gv11b/gpccs.bin failed with error -40`, then all 4 `gv11b` and all 4 `tegra19x` paths -40** |
| 2 | stock layout, no fix | 1 hop | pmu x3, `NETA` OK; **`fecs.bin`: only `loading /lib/firmware/gv11b/fecs.bin failed with error -40` + `Direct firmware load for gv11b/fecs.bin ... -40`, then 4x `tegra19x/fecs.bin -40`, `Direct ... tegra19x/fecs.bin -40`: the 7 board lines of section 2 (device name and timestamps aside)** |
| 3 | stock layout, no fix | 2, 3 hops | fails earlier (`fecs.bin`, 2nd `gv11b` path), same signature |
| 4 | `firmware_class.path=/usr/lib/firmware` on the cmdline | 0, 1, 5, 20, 38, 39 | **all OK** (sequence rc=0) |
| 5 | stock cmdline, `echo /usr/lib/firmware > /sys/module/firmware_class/parameters/path` before the open | 0, 1, 5, 38 | **all OK** |
| 6 | cmdline path **and** blobs also under `nvidia/gv11b/` (copy) | 0, 1, 5, 20 | **all OK** |
| 7 | stock layout, no path, blob requests bounced to a kworker (the OOT patch logic) | 0, 1, 5, 38 | **all OK** |
| 8 | control: `firmware_class.path=/nonexistent` | 0 | fails exactly like row 1 (so the fix is the symlink-free hit, not the parameter itself) |

Counter trace of row 1 (excerpt; every full 4-path request = +4):

```
direct(nvidia/gv11b/gpmu_ucode_image.bin) = -2, outer total_link_count 0 -> 4     request(gv11b/gpmu_ucode_image.bin) = 0, 4 -> 8
... pmu_sig 16->24, NETA_img 24->32, direct(nvidia/gv11b/fecs.bin) = -2  32 -> 36, request(gv11b/fecs.bin) = 0  36 -> 40
direct(nvidia/gv11b/gpccs.bin) = -40, 40 -> 44    request(gv11b/gpccs.bin) = -40, 44 -> 48    request(tegra19x/gpccs.bin) = -40, 48 -> 52
```

Row 4/5 trace: the `request(gv11b/<f>)` of each blob is served from `/usr/lib/firmware/gv11b/<f>` (path 0, no symlink) and adds 0 hops; only the
silent `nvidia/gv11b` miss still walks `/lib` (+4, and past 40 it returns `-40`, which `nvgpu_request_firmware` ignores because that request is
`NO_WARN` and it falls through to `gv11b/`, `firmware.c:88-94`). In the run with a 38-symlink outer chain the counter ends at 78 and the sequence still passes.

## 6. Fixes

| | what | cost | verified |
|---|---|---|---|
| **A (recommended)** | `firmware_class.path=/usr/lib/firmware` (cmdline) and/or the same string written to `/sys/module/firmware_class/parameters/path` (`0644`, a trailing `\n` is stripped by the loader, `main.c:522-527`) before nvgpu is opened | one cmdline word / one `echo`, no rebuild, no package change; the blobs are already under `/usr/lib/firmware` (`PKGBUILD:152-157`) | rows 4, 5 |
| B | package `nvidia/gv11b/` copy (LICENCE text kept; blobs unmodified, Jetson licence 1.1(d)): `cp -a "$pkgdir/usr/lib/firmware/gv11b" "$pkgdir/usr/lib/firmware/nvidia/gv11b"` after the `for f in ...` loop of `package_l4t-firmware` | +0.76 MB, no benefit over A (A already needs 0 hops for the real hit); only removes the silent `nvidia/gv11b` misses | row 6, **not recommended** |
| C (defence in depth) | `patches/oot/0100-fw-nvgpu-request-firmware-from-kworker.patch`: `request_firmware[_direct]()` on `system_unbound_wq` (no outer lookup, count starts at 0 for each blob), synchronous. nvgpu then works on any rootfs layout | one nvgpu rebuild; **not in `series`** (append `nvgpu 0100-fw-nvgpu-request-firmware-from-kworker.patch`) | applies with zero fuzz on the pristine OE4T file; compiles with the exact kbuild command (`os/linux/.firmware.o.cmd` of the 6.18.63-gpu build, `-o` to a scratch dir; `nm`: `queue_work_on`, `wait_for_completion`, `request_firmware[_direct]`); logic = row 7. The real `nvgpu.ko` was **not** rebuilt or run |
| not done | change `/lib` to a real directory | breaks pacman's merged-/usr and `stage_mainline_e3.sh:149-150` | - |
| not done | kernel patch to reset `total_link_count` for nested loader lookups | [INFERENCE] the inheritance exists to bound recursive lookups through stacked filesystems, so changing `fs/namei.c` is riskier than A | - |

## 7. E3b change list (ready to run)

**Zero-edit route (the L3 label and staged overlay stay as they are; E3 left `GPU_AUTOLOAD=no`, the loader is run by hand):** boot L3, then over
ssh, **before** `xavier-gpu-load load` (and before anything opens `/dev/nvgpu/*`, e.g. `cuda_sanity`):

```bash
echo /usr/lib/firmware | sudo tee /sys/module/firmware_class/parameters/path     # then: cat it back, must print /usr/lib/firmware
sudo xavier-gpu-load load
dmesg | grep -iE "error -40|Direct firmware load|failed to load"                  # expected: nothing
```

Persistent version (edit three owner files, **not done here**; they belong to another agent) as a unified diff:

```diff
--- a/xavier_os/scripts/usb/apply_extlinux_label.sh     # line 69 (and add a bullet to the comment block above it, lines 62-68)
-MAINLINE_APPEND_L3='rw rootwait rootfstype=ext4 console=tty0 console=ttyTCU0,115200n8 net.ifnames=0 efi=noruntime loglevel=7 modprobe.blacklist=host1x,host1x_fence,host1x_nvhost,nvmap,nvgpu,nvhwpm,nvidia,tegra_dce,tsecriscv'
+MAINLINE_APPEND_L3='rw rootwait rootfstype=ext4 console=tty0 console=ttyTCU0,115200n8 net.ifnames=0 efi=noruntime loglevel=7 firmware_class.path=/usr/lib/firmware modprobe.blacklist=host1x,host1x_fence,host1x_nvhost,nvmap,nvgpu,nvhwpm,nvidia,tegra_dce,tsecriscv'
+#   firmware_class.path=/usr/lib/firmware  report 22: nvgpu powers on inside open(); the loader's nested lookups share one 40-symlink budget and
+#                                   every /lib/firmware/... candidate crosses the /lib -> usr/lib symlink. A symlink-free first path avoids it.

--- a/xavier_os/scripts/usb/stage_mainline_e3.sh        # gen_loader heredoc, do_load() (line 301), after "local i" (line 302); status) is line 337
 do_load() {
   local i
+  # report 22: search /usr/lib/firmware first (no symlink on the path): see the comment at the L3 cmdline in apply_extlinux_label.sh
+  [ -w /sys/module/firmware_class/parameters/path ] && echo /usr/lib/firmware > /sys/module/firmware_class/parameters/path
   step host1x
# and in `status)`: print it:   echo "firmware_class.path=[$(cat /sys/module/firmware_class/parameters/path 2>&1)]"

--- a/xavier_os/scripts/usb/e3_collect.sh               # next to the firmware dmesg line 95
+sh_ 'echo "firmware_class.path=[$(cat /sys/module/firmware_class/parameters/path 2>&1)]"; dmesg | grep -ciE "error -40|loading .* failed with error"'
# and extend the CHECK at line 145 with:  |loading .* failed with error
```

`test_e3_fixture.sh:220` matches the L3 cmdline with globs (`*efi=noruntime*`, `*modprobe.blacklist=...*`), so inserting the word before
`modprobe.blacklist` keeps it passing; re-run the fixtures after the edit. Primary/L1/L2 are untouched (the word is only in the L3 label; the
loader only acts on `*-gpu` kernels).

What E3b should see if A works: no `error -40` line; the power-on gets past `nvgpu_gr_falcon_init_ctxsw_ucode` into the ACR bootstrap. [INFERENCE] about
everything after that point: this report proves only the firmware read; ACR/HS boot, BPMP power gating and `devfreq` are untested.

## 8. GV11B firmware set (task 4)

Requested names [SOURCE] + [MEASURED] `strings nvgpu.ko` (the 12-module compute set, `modinfo -F firmware` is empty because the names are built at
run time) versus the 15 files of `gv11b/` in `nvidia-l4t-firmware 35.6.5` (`l4t-firmware` package; present on the L3 root: 15 files,
`post-e3-boot-20261112.txt:219-236`):

| blob | requested at | in package |
|---|---|---|
| `gpmu_ucode_image.bin`, `gpmu_ucode_desc.bin` | `common/pmu/fw/fw.c:41-42,255,263` (`pmu_early_init`) | yes |
| `pmu_sig.bin` | `fw.c:43,273` (only when `NVGPU_SEC_PRIVSECURITY`) | yes |
| `NETA_img.bin` .. `NETD_img.bin` (first whose major matches the hardware) | `common/netlist/netlist.c:604`, `include/nvgpu/netlist_defs.h:29-32` | yes, all four |
| `fecs.bin`, `gpccs.bin` | `common/gr/gr_falcon.c:317,328`, `hal/gr/falcon/gr_falcon_gm20b_fusa.c:55-56` | yes |
| `fecs_sig.bin`, `gpccs_sig.bin` | `common/acr/acr_blob_construct.c:167` (`NVGPU_GPUID_GV11B`), `:316` | yes |
| `acr_ucode_prod.bin` / `acr_ucode_dbg.bin` (by `is_debug_mode_enabled`) | `common/acr/acr_sw_gv11b.c:186-188`, `acr_bootstrap.c:251` | yes, both |
| `pmu_bl.bin` | macro `HSBIN_ACR_BL_UCODE_IMAGE` (`acr_priv.h:76`) is not referenced by any `.c` and the string is not in `nvgpu.ko` | present, unused on GV11B |
| `gpmu_ucode.bin` | not requested | present, unused |
| `gpu2cde.bin` (CDE, `os/linux/cde.c:1342`, `CONFIG_NVGPU_SUPPORT_CDE := y` in `Makefile.linux.configs:62`) | only when a CDE (compute-decompress) feature is used, not by CUDA | **not shipped by NVIDIA in any L4T deb** (not in the 35.6.5 listing); a one-line warning at most, [INFERENCE] harmless |
| `sec2_*`, `mem_unlock*`, `acr_ahesasc_*`, `acr_asb_*`, `*_pkc_sig*`, `gsp*`, `nvhost_nvenc072.fw`, `tu104/`, `ga100/`, `pub*.bin` | GA10B/TU104/GV100/GA100 paths | not needed on GV11B |

**Nothing is missing from the package for the first power-on.** (The R36.5.2 t234 firmware deb has no gv11b blobs, checked in report 21 section 2 item 6, so
the R35.6.5 set stays the source.) `nvidia/tegra194/*` in the same deb are relative symlinks (`../../tegra19x/...`, depth 2) and resolve; they are
not used by nvgpu.

## 9. Risks and what was not proven

* The reproduction uses nvgpu's names, order and lookup logic, not the real `nvgpu.ko` (it needs the SoC). The count at which the board fails
  (fecs 4th path) needs one extra hop that the emulation reproduces with a 1-symlink outer path; whether the board's outer lookup really holds it
  is [INFERENCE]. The fix does not depend on that value (rows 4-5 hold with 39 hops used).
* After the firmware read is fixed, the next stages (ACR HS bootstrap with the R35 blobs against the R36.5.2 nvgpu, PMU, clocks via BPMP) are
  unexercised; a second failure there is possible and independent of this report.
* This does not address the other E3 blocker (`/dev/nvhost-ctrl` missing for the R36.5.2 libs; report 21).
* `firmware_class.path` is a plain loader parameter shared by all drivers on that boot; with it set the loader still falls through to the
  `/lib/firmware...` candidates for blobs absent from `/usr/lib/firmware`, so nothing that worked before stops working; those fall-through lookups
  can themselves hit `-40` if the outer budget is exhausted, which only matters for blobs that live nowhere but a symlinked path (none here).
* The OOT patch runs a blocking request on `system_unbound_wq` from a context that may hold nvgpu locks (`g->power_lock` during power-on): the work
  item touches no nvgpu state and takes no nvgpu lock, but it was not run against the real driver.

## Appendix A - reproducer (kept on build-host: `~/xavier-build/FwElooP/`)

Build the module against the stock build tree (container `xavier-mainline-build:ubuntu24.04`, `-v ~/xavier-build/mainline/tree:/m/tree:ro`):
`make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -C /m/tree/linux-6.18.63-gpu O=/m/tree/build-6.18.63-gpu M=/w modules`, then sign with
`/m/tree/build-6.18.63-gpu/scripts/sign-file sha512 <key.pem> <key.crt> fwtest.ko`. Root: `mke2fs -t ext4 -d <rootdir> -E root_owner=0:0 root.ext4 128M`
with `lib -> usr/lib`, `usr/lib/firmware/{gv11b,tegra19x,nvidia}` from the deb, `usr/bin/busybox` (static aarch64, `apk --arch aarch64 add
busybox-static`), `/init`, `/fwtest.ko`. Boot: `qemu-system-aarch64 -M virt,gic-version=3 -cpu cortex-a72 -smp 2 -m 1024 -nographic -no-reboot -kernel
Image-6.18.63-xavier1-gpu -drive file=root.ext4,format=raw,if=none,id=d0 -device virtio-blk-pci,drive=d0 -append 'root=/dev/vda rw rootwait
rootfstype=ext4 console=ttyAMA0 loglevel=7 init=/init [firmware_class.path=/usr/lib/firmware]'`. `/init` mounts proc/sys/devtmpfs, optionally
writes `/sys/module/firmware_class/parameters/path`, `insmod /fwtest.ko [mode=1]`, then for each k builds `/dev/l1 -> /dev/fwtest`, `/dev/l(i+1) -> /dev/l(i)`
and runs `cat /dev/lk`, printing the `fwtest`/`firmware` lines of `dmesg`.

`fwtest.c` (module parameters `seq=`, `chip=`, `soc=`, `mode=0|1`, `repeat=`, `initrun=0|1`):

```c
// SPDX-License-Identifier: GPL-2.0
// Off-board reproducer for the nvgpu firmware -40 (ELOOP).
// /dev/fwtest: open() replays the GV11B first power-on firmware sequence the way nvgpu does it
// (nvgpu_request_firmware(): nvidia/<chip>/ direct, then <chip>/, then <soc>/), i.e. request_firmware()
// called from inside f_op->open(), exactly like gk20a_ctrl_dev_open() -> gk20a_busy() -> poweron.
// mode=0: direct call (what nvgpu does today); mode=1: the call is bounced to a kworker (candidate OOT fix).
#include <linux/module.h>
#include <linux/platform_device.h>
#include <linux/firmware.h>
#include <linux/miscdevice.h>
#include <linux/workqueue.h>
#include <linux/completion.h>
#include <linux/fs.h>

static char *seq = "gpmu_ucode_image.bin,gpmu_ucode_desc.bin,pmu_sig.bin,NETA_img.bin,fecs.bin,gpccs.bin,fecs_sig.bin,gpccs_sig.bin,acr_ucode_prod.bin,pmu_bl.bin";
module_param(seq, charp, 0444);
static char *chip = "gv11b";
module_param(chip, charp, 0444);
static char *soc = "tegra19x";
module_param(soc, charp, 0444);
static int mode;
module_param(mode, int, 0444);
static int repeat = 1;
module_param(repeat, int, 0444);
static int initrun;
module_param(initrun, int, 0444);

static struct platform_device *pdev;

/* current->nameidata->total_link_count: struct nameidata is private to fs/namei.c; offset 88 is from
 * `pahole -C nameidata vmlinux` of the 6.18.63-xavier1-gpu build (diagnostic only). */
static int tlc(void)
{
	void *nd = current->nameidata;

	return nd ? *(int *)(nd + 88) : -1;
}

static const struct firmware *do_req(const char *prefix, const char *name, bool direct, int *err)
{
	const struct firmware *fw = NULL;
	char path[128];
	int before = tlc();

	snprintf(path, sizeof(path), "%s/%s", prefix, name);
	*err = direct ? request_firmware_direct(&fw, path, &pdev->dev)
		      : request_firmware(&fw, path, &pdev->dev);
	pr_info("fwtest:    %s(%s) = %d, outer total_link_count %d -> %d\n",
		direct ? "direct" : "request", path, *err, before, tlc());
	return *err ? NULL : fw;
}

/* same decision tree as nvgpu_request_firmware() in os/linux/firmware.c */
static int nvgpu_like_request(const char *name)
{
	const struct firmware *fw;
	char pre[64];
	int e1, e2, e3 = 0;

	snprintf(pre, sizeof(pre), "nvidia/%s", chip);
	fw = do_req(pre, name, true, &e1);
	if (!fw)
		fw = do_req(chip, name, false, &e2);
	else
		e2 = 0;
	if (!fw && !(e1 == 0))
		fw = do_req(soc, name, false, &e3);
	if (fw) {
		pr_info("fwtest: %-22s OK (%zu B) via %s\n", name, fw->size,
			e1 == 0 ? "nvidia/<chip>/" : e2 == 0 ? "<chip>/" : "<soc>/");
		release_firmware(fw);
		return 0;
	}
	pr_info("fwtest: %-22s FAIL nvidia/%s=%d %s=%d %s=%d\n", name, chip, e1, chip, e2, soc, e3);
	return e3 ? e3 : e2;
}

static int run_seq(void)
{
	char *dup = kstrdup(seq, GFP_KERNEL), *p = dup, *tok;
	int r, rc = 0, i;

	for (i = 0; i < repeat; i++) {
		p = dup;
		strcpy(dup, seq);
		while ((tok = strsep(&p, ",")) && *tok) {
			r = nvgpu_like_request(tok);
			if (r) {
				rc = r;
				goto out;
			}
		}
	}
out:
	kfree(dup);
	return rc;
}

struct job { struct work_struct w; struct completion done; int rc; };
static void job_fn(struct work_struct *w)
{
	struct job *j = container_of(w, struct job, w);

	j->rc = run_seq();
	complete(&j->done);
}

static int fwtest_open(struct inode *inode, struct file *filp)
{
	int rc;

	if (mode == 1) {
		struct job j;

		INIT_WORK_ONSTACK(&j.w, job_fn);
		init_completion(&j.done);
		schedule_work(&j.w);
		wait_for_completion(&j.done);
		destroy_work_on_stack(&j.w);
		rc = j.rc;
	} else {
		rc = run_seq();
	}
	pr_info("fwtest: sequence rc=%d (mode=%d)\n", rc, mode);
	return rc;
}

static const struct file_operations fwtest_fops = { .owner = THIS_MODULE, .open = fwtest_open };
static struct miscdevice mdev = { .minor = MISC_DYNAMIC_MINOR, .name = "fwtest", .fops = &fwtest_fops };

static int __init fwtest_init(void)
{
	int ret;

	pdev = platform_device_register_simple("fwtest", -1, NULL, 0);
	if (IS_ERR(pdev))
		return PTR_ERR(pdev);
	ret = misc_register(&mdev);
	if (ret) {
		platform_device_unregister(pdev);
		return ret;
	}
	if (initrun)	/* finit_module(): no path walk is active, current->nameidata is NULL */
		pr_info("fwtest: init-time sequence rc=%d (outer total_link_count %d)\n", run_seq(), tlc());
	return 0;
}

static void __exit fwtest_exit(void)
{
	misc_deregister(&mdev);
	platform_device_unregister(pdev);
}
module_init(fwtest_init);
module_exit(fwtest_exit);
MODULE_DESCRIPTION("nvgpu firmware ELOOP reproducer");
MODULE_LICENSE("GPL");
```
