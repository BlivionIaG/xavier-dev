# 21 - E3 prep: everything ready for the first GPU-driver boot (`arch-mainline-L3`), off-board

Author: E3Prep. Date 2026-11-12. Sections 0-13 were written **off-board**; the board run (E3, GO from Main/the user) is section R below. Inputs: 16 (plan), 09 + Addendum A, 13 (X1), 14 (E1), 15 (E2), 17 section 11 (NVMe root), 18 (Omarchy on the NVMe), `xavier_os/kernel-mainline/MANIFEST.md`, ADRs 0008-0011.
Tags: [MEASURED] = observed (build-host or the board), [INFERENCE] = not observed. Rollback of a failed or unwanted L3 is a warm reboot into `primary` (section 8.8).

## R. E3 result (board run 2026-11-12, one boot, rolled back)

**Verdict: the `6.18.63-xavier1-gpu` image boots and the out-of-tree GPU stack loads and binds, but CUDA does NOT initialise: E3 fails L3-b/c/d.** Two concrete blockers, both found with evidence: (1) the R36.5.2 user-mode driver (`libnvrm_host1x`, loaded by `libcuda`) opens `/dev/nvhost-ctrl` right after `/dev/nvmap` and gives up with `CUDA 801 (NOT_SUPPORTED)` when it is missing; none of the 12 out-of-tree modules creates that node; (2) the first nvgpu power-on fails in the firmware read (`loading /lib/firmware/gv11b/fecs.bin failed with error -40` on every search path) so the GPU never powers up and no devfreq device appears. `nvidia.ko` (X2) does not change the outcome. Primary is back, byte-identical in behaviour (validation 103 pass / 0 fail after, 102 / 1 before). One boot only; no retry.

| Criterion | Result | Evidence |
|---|---|---|
| Boot of the never-booted gpu image (R1) | **PASS** | menu key `4` sent 13:11:19 (+27 s after the reboot command at 13:10:55), login prompt on the serial console within ~50 s of the key, ssh up, `systemctl is-system-running` = `running`, EMC pinned 1331.2 MHz (`bpmp .../emc/rate` 1331200000), `xavier-userland-select` chose `r36` (`libcuda`/`libnvrm_*` resolve to `.../nvidia/` first), SDDM inactive, no kernel Oops/BUG; taint 0 before the loads, `O` after (`post-e3-boot-*.txt`, `post-e3-serial-*.txt`); `nvfancontrol` aborted twice with SIGABRT (coredumpctl; not investigated) |
| L3-a modules load | **PASS** (one loader bug) | `host1x`, `host1x-fence`, `nvsciipc`, `nvmap`, `mc-utils`, `governor_pod_scaling`, `nvgpu devfreq_timer=delayed` all loaded, rc 0, no Oops. The loader passed `host1x-nvhost` to `modprobe` as a *parameter of host1x-fence* (`host1x_fence: unknown parameter 'host1x-nvhost' ignored`), so that module was not loaded until I did it by hand; **fixed** in `stage_mainline_e3.sh` and the fixture (separate `step host1x-fence` / `step host1x-nvhost`) |
| Device nodes | **PASS** | `/dev/nvmap` (10:259, video 0660), `/dev/host1x-fence`, `/dev/nvgpu/igpu0/{ctrl,as,tsg,channel,ctxsw,dbg,prof,...}` (video 0660 from the l4t-init rules), `/dev/nvhost-*-gpu` after `host1x-nvhost`; **absent: `/dev/nvhost-ctrl`** |
| nvgpu probe | **PARTIAL** | `17000000.gpu` bound to `gk20a`; `OF: /bus@0/gpu@17000000: Read of boolean property 'power-domains' with a value.`; `nvgpu_nvhost_syncpt_init ... syncpt_unit_base 60000000` OK; no Oops. The first power-on (triggered ~157 s, the run of `cuda_sanity` under strace) fails: `gk20a 17000000.gpu: loading /lib/firmware/{gv11b,updates/...,tegra19x}/fecs.bin failed with error -40` (every candidate path, including ones that do not exist, so the error is raised before the lookup, not by the blobs: `/lib/firmware/gv11b/fecs.bin` is a readable 528-byte file) -> `nvgpu_gr_falcon_init_ctxsw_ucode: failed to load fecs ucode!!` -> `nvgpu_acr_prepare_ucode_blob ... err=-2` -> `nvgpu_finalize_poweron: Failed initialization for: g->ops.acr.acr_construct_execute`. `/sys/class/devfreq` stays empty, `runtime_status` = `suspended` |
| Device sm_72 (L3-b), vector add, SGEMM (L3-c) | **FAIL** | `cuda_sanity`: `DEVICE FAIL err=801 count=0` as root and as `user` (library origin proved: `libcuda` from `/usr/lib/aarch64-linux-gnu/nvidia/libcuda.so.1`, R36.5.2) |
| llama-bench >= 95 % (L3-d) | **not run** | no CUDA device |
| X2: does libcuda need `nvidia.ko`? | **answered: no (not the missing piece)** | X2a (without) 801; X2b (with `nvidia.ko`: loads with `tegra-dce`, `tsecriscv`, major 195, creates `/dev/nvidiactl`, `/dev/nvidia0`) still 801 ("both fail": the kernel NVRM module is not what libcuda is missing). After the `nvidia` load the collector's listing no longer found `/dev/nvgpu/igpu0/*` (observed, not investigated) |
| Does the R36 userland need `/dev/nvhost-ctrl`? | **yes** | strace (`post-e3-cuda-strace-*.txt`, `/tmp/e3-strace.txt`): `openat(/dev/nvmap) = 3`, `openat(/dev/dri) = ENOENT`, `openat(/dev/nvhost-ctrl, O_RDWR) = -1 ENOENT`, exit 2; the process **never opens `/dev/nvgpu/igpu0/ctrl`**. Same with `host1x-nvhost` loaded. `strings` over all 12 OOT modules: no module has the literal `nvhost-ctrl`; `host1x-nvhost.ko` builds names as `nvhost-%s%s` with a `ctrl-` prefix (-> `nvhost-ctrl-gpu`, which exists), so the plain node would have to come from code that is not in this module set |

Rollback done (all verified): `e1_collect.sh --verify` on L3 (retry counter), warm reboot with no key into `primary` (5.10.216-tegra, `running`), `unconfig`, `unpkgs`, `unstage` (`/usr/lib/modules` back to `5.10.216-tegra` + `6.18.63-xavier1`), label removed (4 labels, DEFAULT `primary`), `nvbootctrl` slot A normal, `ldconfig -p` has `tegra/` only and no `00-xavier-userland.conf`, `/boot/omarchy/mainline-6.18.63` (L1/L2) hashes unchanged (`1f1a257d...`, `cb9ffc1d...`). **Left on the board on purpose: `strace` (installed with pacman for the evidence; it makes validation OMA-15 WARN "not in lock [strace]"; remove with `pacman -Rns strace` or add it to the package list), `/home/user/e3/` (staged copies, scripts, packages).** The E3 packages and scripts remain on build-host/in git, so the stage can be repeated without rebuilding.

Primary parity after the rollback [MEASURED]: `run_on_board.sh --profile primary --tag post-e3` = **103 pass, 0 fail, 14 warn, 3 skip** (before E3, `pre-e3`: 102 pass, 1 fail = SVC-04 "journal err" from an earlier Hyprland coredump, 14 warn; `post-stage`: 101 pass, 1 fail, 15 warn, the extra warn being OMA-15 "installed set differs" because the 7 new E3 packages were installed, as expected); the only warn that differs from `pre-e3` now is OMA-15 for `strace`. CUDA on primary (R35, stock kernel), `cuda-12.2-env ./llama-bench -m Qwen3-8B-Q4_K_M.gguf -fa 1 -p 512 -n 128 -r 2`: **pp512 151.23 +- 0.51, tg128 9.02 +- 0.01 tok/s** (reference 151.22 / 9.07: 100 % / 99.4 %), EMC 1331.2 MHz. Without `cuda-12.2-env` the same binary prints `ggml_cuda_init: failed to initialize CUDA: CUDA driver version is insufficient for CUDA runtime version` and silently falls back to the CPU (a 10-minute run at 365 % CPU: killed); that is the documented R35 pairing (the 12.2 compat dir comes from `cuda-12.2-env`), not an E3 effect.
Not done (hard rule: no retry after a CUDA failure): the `--bench`, `--soak` and decision-tree experiments (`NVRM_GPU_NVGPU_*` env knobs, compat 12.6/12.9 A/B) need a CUDA device that initialises. A `ln -s /dev/nvhost-ctrl-gpu /dev/nvhost-ctrl` probe was tried once and was **inconclusive** (the strace still showed ENOENT on the path; the firmware error above appeared in the same few hundred ms), so it says nothing about whether a node would be enough.

Next steps (not executed, for Main): (a) find the code that creates `/dev/nvhost-ctrl` for R36.5.2 libs on t194 (nvidia-oot sources: legacy `nvhost` ctrl node vs `host1x-nvhost`; the R36 table of codes the libs use is in section 4), or try the 36.4 userland (R2 mitigation); (b) find where `-40` comes from in the firmware read (every path fails, so look at the `request_firmware` call path/`firmware_class.path`, `/lib` -> `usr/lib` symlink handling, and whether nvgpu requests the file with a flag the 6.18 loader rejects); retry only after both are understood; (c) the next boot of this image can use `modprobe.blacklist` as is (the label design worked).

Evidence files (`docs/research/state-snapshots/`): `pre-e3-20261112.txt`, `post-e3-boot-*` (baseline before loads), `post-e3-cuda-*`, `post-e3-cuda-strace-*`, `post-e3-cuda-nvhost-*`, `post-e3-x2-*`, `post-e3-dmesg-*` (full dmesg + lsmod + nodes of the L3 boot), `post-e3-serial-*.txt` (serial console of the whole run), `post-e3-e1verify-*`, `post-e3-*.txt` (primary after the rollback); validation: `docs/research/benchmarks/validation/*pre-e3*`, `*post-stage*`, `*post-e3*`.

Script fixes made from this run (in `xavier_os/scripts/usb/`): loader module order (above); the collector's EMC check now allows 0.1 % (1331 MHz pin reads 1331.2 MHz, it was a false FAIL) and its Oops/WARN count is case sensitive (a userspace `Warning:` from the zram generator was a false FAIL).

## 0. Result

| What | State | Where |
|---|---|---|
| Kernel/modules/OOT artifacts of `6.18.63-xavier1-gpu` re-verified (sha256, member lists, merged `modules.dep`, module dependency graph, DT nodes) | done | section 2 |
| `mainline-l3` target of the label script (L1/L2 blocks byte-identical) | done, 155 + 75 fixture checks pass | `xavier_os/scripts/usb/apply_extlinux_label.sh` |
| Staging script (kernel, modules, packages, overlay; idempotent, reversible, `--dry-run`) | done, tested on a loop-mounted ext4 fixture with the real tarballs | `xavier_os/scripts/usb/stage_mainline_e3.sh` |
| R36.5.2 userland repack + selector + optional compat 12.6/12.9 (7 pacman packages, built on build-host) | done, installed/removed in an aarch64 container next to R35 | `xavier_os/packages/l4t-r36/` |
| Evidence collector for the board | done (`--dry-run` only; never ran on a GPU) | `xavier_os/scripts/usb/e3_collect.sh` |
| Fixture tests | `test_e3_fixture.sh` (new, 155 checks: payloads, loader with stubs, selector, label, loop-mounted stage/config round trips) and the existing `test_e2_fixture.sh` as L1/L2 regression (75) | `xavier_os/scripts/usb/` |
| Open items of plan 16 | resolved or turned into measured risks | sections 1, 4, 5, 10 |
| Primary entry | not changed: the R36 files are only under `.../nvidia/`, no `ld.so.conf.d` entry exists until a `*-gpu` boot, `ld.so.cache` is byte-identical before/after the package install (container) | section 5 |

## 1. What changed since plan 16, and corrections to it

Since plan 16 the root is the **NVMe Arch** (17 section 11, 18): `primary` (stock 5.10) boots it, there is no Ubuntu and no key to mount. Staging therefore runs **on the board, as root, from the booted primary** (plain paths: `/boot/omarchy/...`, `/usr/lib/modules/...`; `/boot/extlinux` and `/boot/omarchy` are on the NVMe APP, which is the running root). The L3 menu digit is **4** (0 primary [DEFAULT], 1 arch-usb, 2 L1, 3 L2; the label script prints the digits).

Corrections (each was checked, not assumed):

1. **16 section 3.4 (empty `/etc/modules-load.d/nv.conf`) would break `primary`.** Primary relies on `/usr/lib/modules-load.d/nv.conf` = `nvmap nvgpu pwm-fan ina3221` (R35 `l4t-init`); an empty `/etc` file of the same name masks it for every kernel. Not done. Instead the **L3 cmdline** carries `modprobe.blacklist=`, which both udev's libkmod (DT alias loads) and `systemd-modules-load` honour [MEASURED in the generated label; libkmod/modules-load behaviour: documented, not run on the board]; the stack is loaded by `xavier-gpu-load` (explicit `modprobe NAME` ignores the blacklist). Plan 16's "modules-load ignores `modprobe.blacklist`" is wrong for systemd-modules-load.
2. **No `options nvgpu devfreq_timer=delayed` in `/etc/modprobe.d`**: that file would also apply to the stock kernel whose nvgpu has no such parameter (primary's `modprobe nvgpu` would fail). The loader passes the argument on its own command line (`GPU_NVGPU_ARGS` in `/etc/xavier/gpu.conf`).
3. **`cuda-12.2-env` and `/etc/profile.d/cuda-12.2.sh` (package `cuda-runtime-12-2`) prepend `/usr/local/cuda-12.2/compat` unconditionally.** That compat `libcuda` is the R35 pairing; on L3 it would sit in front of the R36 `libnvrm_*`. New `xavier-cuda-env` (execs `cuda-12.2-env` on R35 boots, never uses the 12.2 compat on R36 boots) and a profile snippet that strips `/usr/local/cuda-*/compat` on R36 boots. The `cuda` packages are not mine and unchanged (flag for their owner, section 12).
4. **`ldconfig -p` will not show "only `nvidia/` paths" (16 section 6 step 4).** Both directories stay in the cache; the R36 one is listed first (measured, section 5). `e3_collect.sh` checks that the first entry of `libcuda.so.1`, `libnvrm_gpu.so`, `libnvrm_mem.so`, `libnvrm_host1x.so` is under `.../nvidia/`.
5. **`libnvidia-rmapi-tegra` is in `nvidia-l4t-core`**, not `-3d-core` (16 section 5 table); R36.5.2 `nvidia-l4t-core` carries the whole `nvidia/` library directory.
6. **GV11B firmware**: 16 left the file names open. The names nvgpu requests are built at runtime (`modinfo -F firmware nvgpu` is empty): `gv11b/{acr_ucode_*, gpmu_ucode*, pmu_bl, pmu_sig, fecs*, gpccs*, NET{A,B,C,D}_img.bin}` [MEASURED from the module strings]; all are in the existing `l4t-firmware` 35.6.5 (t194 feed) which E3 reuses. The R36.5.2 **t234** `nvidia-l4t-firmware` deb has no `gv11b`/`tegra19x` blobs (checked, sha256 `41ad327c...`), so it is not used.
7. **`deviceQuery` is not on the board** (it lived on Ubuntu). `e3_collect.sh --cuda` runs BaseValidation's `xavier_os/validate/data/cuda_sanity.cu` (device, vector add, cuBLAS SGEMM; built with `nvcc -arch=sm_72`, host compiler `g++-12`) instead; build it once on `primary` (the build is CPU only) with `run_on_board.sh --profile primary -- --only GPU-03` or let the collector build it from `/home/user/e3/cuda_sanity.cu`. Its `driver=` field will read 12060 (R36.5.2 libcuda is a CUDA 12.6 driver, [INFERENCE: 12.6 from the feed name]) or 12090 (compat 12.9), not the 12020 that BaseValidation's stock check expects.
8. **The L3 label's blacklist** lists all nine auto-loadable members of the OOT set (`host1x host1x_fence host1x_nvhost nvmap nvgpu nvhwpm nvidia tegra_dce tsecriscv`); 16 listed seven. `tegra_drm` is not listed: the gpu kernel has `# CONFIG_TEGRA_HOST1X is not set` and `# CONFIG_DRM_TEGRA is not set` [MEASURED in `config-6.18.63-xavier1-gpu`], so L3 is **headless**: no display, no SDDM.
9. **SDDM on L3**: `10-xavier-mainline.conf` (Omarchy, 18) lets SDDM run on every `*xavier*` kernel, which includes `-gpu`. The overlay adds `sddm.service.d/20-xavier-l3-nogpu.conf` with `ConditionKernelVersion=!*-gpu`. This changes the meaning of validate check OMA-11 ("SDDM active on mainline-l2/l3"): on L3 it must be *inactive* (flag, section 12).

## 2. Artifacts, modules, DT [MEASURED]

Build-host `~/xavier-build/mainline/out/6.18.63-gpu/`, release `6.18.63-xavier1-gpu`; copy extracted to `~/xavier-build/e3prep/work/art`.

| artifact | bytes | sha256 |
|---|---|---|
| `xavier-mainline-gpu-boot-6.18.63-xavier1-gpu.tar.zst` (`boot/Image-...`, `System.map-...`, `config-...`, `tegra194-p2972-0000.dtb` padded, `.unpadded.dtb`) | 15626973 | `a61151e89f1da5cdb4d605329148d61a06fc1b7f98a45e9be55e31741804ac86` |
| `Image-6.18.63-xavier1-gpu` | 48069120 | `7c7ab4aa018523e45f04ba3cf2f8960d70f268954135b0729312cc6e1f0b3166` |
| padded `tegra194-p2972-0000.dtb` | 193950 | `5d730ef7045e235554778c29a3a60f4e7d4e01d909699e1dccd7140700d405b8` |
| `xavier-mainline-gpu-modules-...tar.zst` (in-tree, 926 members) | 13126897 | `c9b94d6ae410fa86c98f983518b384b9bb0585e2a13c63bdcf76587de9d0ea3e` |
| `xavier-mainline-gpu-oot-modules-...tar.zst` (12 `.ko` + 8 `modules.*`, 20 members) | 1904430 | `66018604222274b28f4b20a7b351288fb8d5e945a54a1d2caa18ac20b232eb2a` |
| merged `modules.dep` (the OOT tarball's) | | `bce66e2db2c83cc3785e12300b579f09bcd741b52517b970413ffda57d95dcd0` |
| kernel-only `modules.dep` | | `ceb002726a73c8c16093af15c765ef9ba8bc046bacae003c3ba5f0650295ae45` |

The two module tarballs overlap in eight `modules.*` files (`alias(.bin)`, `dep(.bin)`, `devname`, `softdep`, `symbols(.bin)`): the union is **938 files**; extraction order is kernel tarball first, OOT tarball second with `--overwrite` (the stage script does exactly this, then checks `modules.dep` sha256, the 938-file count, that every path in `modules.dep` exists, that four OOT modules are present, `modinfo -b` vermagic, and that `/lib -> usr/lib` is intact; on failure it rolls back).

OOT set (`updates/`): `host1x`, `host1x-fence`, `host1x-nvhost`, `nvmap`, `nvgpu`, `nvhwpm`, `nvidia` (opensrc-disp, NVRM-only), `tegra-dce`, `tsecriscv`, `nvsciipc`, `mc-utils`, `governor_pod_scaling`.
Dependencies (merged `modules.dep`): `nvgpu` -> `mc-utils nvmap nvsciipc host1x` (softdep `governor_pod_scaling`); `host1x-fence`, `host1x-nvhost` -> `host1x`; `nvidia` -> `tegra-dce host1x-nvhost tsecriscv mc-utils host1x`.
Load order used by `xavier-gpu-load`: `host1x`; `host1x-fence host1x-nvhost`; `nvmap`; `nvgpu devfreq_timer=delayed`; `nvidia` last and only for X2.

Kernel config facts (`config-6.18.63-xavier1-gpu`): no in-tree host1x/tegra-drm (nothing to conflict with the OOT `host1x`), `CONFIG_CMA_SIZE_MBYTES=256` (so no `cma=`), `CONFIG_MODULE_SIG_FORCE=y` (only modules signed by the build-host-only key load), devfreq governors built in. nvgpu's udev classes: `nvidia-gpu-v2(-power)`, `nvidia-pci-gpu-v2(-power)`; host1x-fence has a devnode callback.

DT (the padded gpu DTB, `dtc -I dtb`): `gpu@17000000` compatible `nvidia,gv11b` (reg 0x17000000/0x18000000, interrupts stall/nonstall, clocks gpu/pwr/fuse, reset gpu, power-domain, 12 interconnect paths, `dma-coherent`); `nvmap { compatible = "nvidia,carveouts-t19x"; status = "okay"; }`; `nvidia-nvrm { compatible = "nvidia,tegra194-nvrm"; nvidia,disp-sw-soc-chip-id = <0x1940>; }`; `host1x` (`nvidia,tegra194-host1x`). Not checked (needs a read of the nvgpu probe path against these properties, and was done by nobody): whether every property the downstream-derived nvgpu probe reads exists in the mainline-style `gpu@17000000` node; this is the likeliest source of a probe failure (16 section 9).

## 3. The L3 label (`apply_extlinux_label.sh add --target mainline-l3`)

```
# BEGIN xavier-arch-mainline-L3 (managed by apply_extlinux_label.sh --target mainline-l3; undo with: apply_extlinux_label.sh --target mainline-l3 remove)
LABEL arch-mainline-L3
      MENU LABEL Arch Linux ARM (NVMe, mainline 6.18.63-xavier1-gpu, E3 GPU)
      LINUX /boot/omarchy/mainline-6.18.63-gpu/Image-6.18.63-xavier1-gpu
      FDT /boot/omarchy/mainline-6.18.63-gpu/tegra194-p2972-0000.dtb
      APPEND root=PARTUUID=a0000000-0000-4000-8000-000000000012 rw rootwait rootfstype=ext4 console=tty0 console=ttyTCU0,115200n8 net.ifnames=0 efi=noruntime loglevel=7 modprobe.blacklist=host1x,host1x_fence,host1x_nvhost,nvmap,nvgpu,nvhwpm,nvidia,tegra_dce,tsecriscv
# END xavier-arch-mainline-L3
```

(`root=PARTUUID` is the NVMe root, `docs/research/state-snapshots/post-ubuntu-exit-20261112.txt`; the script lowercases a given PARTUUID.) Each argument: `console=ttyTCU0` **last** (it becomes `/dev/console`, so systemd output reaches the serial capture); `efi=noruntime` (T194 UEFI runtime services fault in third-party ports, E1); no initrd (xHCI firmware is built in, and `CONFIG_BLK_DEV_NVME`, `CONFIG_PCIE_TEGRA194_HOST`, `CONFIG_PHY_TEGRA194_P2U`, `CONFIG_EXT4_FS`, `CONFIG_USB_XHCI_TEGRA` are `=y` [MEASURED in the config]); no `panic=` (a panic hangs for a cold power-cycle instead of spending warm-reset retries); no `cma=` (256 MB built in); `net.ifnames=0` keeps `eth0`; `loglevel=7` for the serial log; the blacklist stops udev/`modules-load` from autoloading the GPU stack so the first load is by hand over ssh, one module at a time.
Behaviour of the target: DEFAULT/TIMEOUT never touched; `add` checks (when run on the board without `--extlinux`) that `Image` has `MZ` at 0 and `ARM\x64` at 56, the padded DTB has free space for L4TLauncher's fix-ups and both files exist; the written file is re-verified and the previous one is restored on failure; at most 10 labels. **L1/L2 behaviour is byte-identical** (`test_e2_fixture.sh`: 75/75; L1/L2 blocks are an untouched prefix after adding L3 in `test_e3_fixture.sh`).

## 4. R36.5.2 userland against the OOT R36.5 kernel: what is and is not proven [MEASURED statically]

Method: ioctl request-code tables from the OOT headers (`nvgpu` 168 codes, `nvmap`/`nvhost` 78), a scan of the R36.5.2 libraries for the `movz/movk` pairs and raw words of those codes (`~/xavier-build/e3prep/work/an/`, built in the `xavier-mainline-build:ubuntu24.04` container).

* `libnvrm_gpu.so` of 36.5.2 uses **125 of the 168** R36.5 nvgpu request codes, including the two that changed size since R35: `NVGPU_GPU_IOCTL_OPEN_TSG 0xc0184709` (R35 `0xc0084709`) and `NVGPU_IOCTL_CHANNEL_SETUP_BIND 0xc0684880` (R35 `0xc0504880`). `libnvrm_mem.so` uses `NVMAP_IOC_ALLOC 0x40144e03` (R35 `0x40104e03`) and `NVMAP_IOC_QUERY_HEAP_PARAMS 0x80304e69` (R35 `0x80284e69`) plus 22 others. **None of the four R35 encodings occurs in any R36.5.2 library**, and the R36.5.2 encodings are exactly the ones in the OOT kernel headers. This is the evidence for 13's conclusion (R35 userland cannot run on the R36 KMD, so E3 uses R36 userland) and it confirms the pairing at the request-code level.
* All R36 libs need `GLIBC <= 2.34` (Arch has 2.43); `libnvrm_gpu` NEEDs `libnvtegrahv`, `libnvcudla` NEEDs `libnvdla_runtime` and libstdc++ (both packaged in core/system); `libcuda.so.1` has SONAME `libcuda.so.1`. R36.5.2's `libcuda.so.1.1` (sha256 `f53ca40c...`) differs from compat 12.6 (`3592b490...`, same size 41872560 B) and compat 12.9 (`2a57c6d3...`).
* **Not proven by this analysis**: struct layout equality (only request-code sizes), runtime behaviour, and whether the OOT tree (R36.5) and the 36.5.2 userland have identical semantics (fallback: 36.4 userland, 09 A.7).
* **Open static finding (risk R2, section 10)**: `libnvrm_host1x.so` still carries `NVHOST_IOCTL_CTRL_*`/`CHANNEL_*` codes and the strings `/dev/nvhost-ctrl` **and** `/dev/host1x-fence`. The OOT tree has no `nvhost-ctrl` node, and NVIDIA's own R36.5.2 `nvidia-l4t-init` `devices.csv` (the container-runtime CUDA device list) does not list `/dev/nvhost-ctrl` but lists `/dev/host1x-fence`, `/dev/nvmap`, `/dev/nvgpu/igpu0/*`, `/dev/nvidiactl`, `/dev/nvidia0`, `/dev/nvidia-modeset`. So the CUDA path is expected not to need `nvhost-ctrl`; only the board can tell. `e3_collect.sh --cuda` records the opens/ioctls (`strace`) and whether `/dev/nvhost-ctrl` or `/dev/nvidiactl` was ENOENT.
* `libcuda` strings include `/dev/nvidiactl`, `/dev/nvidia%d`, `/dev/nvidia-uvm` (X2 question: are they needed? R35.6.5's libcuda has the same strings and works without the module, 09 A.2).
* `libnvrm_gpu` environment knobs, for the decision tree only (do not set by default; `NVRM_GPU_PREVENT_USE` makes the library refuse to work): `NVRM_GPU_NVGPU_NO_BIG_PAGES`, `NVRM_GPU_NVGPU_NO_ALWAYS_IO_COHERENCY`, `NVRM_GPU_NVGPU_NO_FULL_COHERENCY`, `NVRM_GPU_NVGPU_DISABLE_WATCHDOG`, `NVRM_GPU_DEFAULT_DEVICE_INDEX`. `E3_ENV="NVRM_GPU_NVGPU_NO_BIG_PAGES=1" bash e3_collect.sh --cuda` passes them to every CUDA run.
* **udev/groups**: the R35 `l4t-init` `99-tegra-devices.rules` already on the NVMe root covers the R36 classes (`nvidia-gpu-v2*` and `nvmap`, `host1x` nodes: group `video` 0660; `DEVPATH=="/module/nvidia"` -> `mknod /dev/nvidiactl c 195 255`, `/dev/nvidia0`); R36's own rules only add `nvidia-pci-gpu-v2*`, v4l2 nvdec and removals. No new rules and no `cuda` group are needed; the loader creates the two nvidia nodes only if udev did not and `/proc/devices` shows major 195.

## 5. Two userlands on one rootfs: design, measurements, what `primary` sees

Layout: R35 stays in `/usr/lib/aarch64-linux-gnu/tegra/` (packages `l4t-*`); R36 goes to `/usr/lib/aarch64-linux-gnu/nvidia/` (packages `l4t-r36-*`). Nothing in R36 shadows an R35 path (not shipped on purpose: the deb's `tegra -> nvidia` symlink, `libcuda.so`/`libnvcucompat.so`/`libnvcudla.so` symlinks, `ld.so.conf.d/nvidia-tegra.conf`, `nv_tegra_release`, `nvphsd`, Debian python glue, cuda-utils, gbm, GL/EGL/Vulkan).

**Selection is made once per boot by `xavier-userland-select.service`** (oneshot, `DefaultDependencies=no`, `After=local-fs.target`, `Before=sysinit.target`; unit enabled in `sysinit.target.wants`):

* kernel release matches `R36_KERNEL_GLOB` (default `*-gpu`, `/etc/xavier/userland.conf`) or the cmdline says `xavier.userland=r36` -> link `/etc/ld.so.conf.d/00-xavier-userland.conf` -> `/usr/share/xavier/userland/r36.conf` (= `/usr/lib/aarch64-linux-gnu/nvidia`), `ldconfig` once;
* any other kernel (`5.10.216-tegra`, `6.18.63-xavier1` of L1/L2) -> the link is removed again, `ldconfig` only if the cache still contains the R36 entry; R35 as before; the selector reads `ldconfig -p`, nothing else, so `primary` sees **no change** on every boot;
* R36 wanted but `libnvrm_gpu.so` missing in the R36 dir -> stays r35; never fails the boot; leaves a foreign regular file at the link path alone; writes `/run/xavier/userland` (`r35|r36`) for `xavier-cuda-env` and the profile snippet; `--dry-run`, `status`, `print`, `--force r35|r36` for tests.
Test hooks are env variables (`XAVIER_ETC XAVIER_SHARE XAVIER_RUN XAVIER_R36_LIBDIR XAVIER_LDCONFIG XAVIER_UNAME_R XAVIER_CMDLINE`); the selector, `xavier-cuda-env` and profile-snippet checks are in `test_e3_fixture.sh`.

**Why a `00-` conf wins** [MEASURED, ALARM aarch64 container, glibc 2.43]: for the same soname in two directories, the directory listed first in `ld.so.conf` order comes first in `ldconfig -p` / the cache (not the alphabetically first path), so `00-xavier-userland.conf` (R36) precedes `nvidia-tegra.conf` (R35). Both stay in the cache; the second entry is the other generation. The container test (section 6) repeats this with the real packages and `ldd`.

**CUDA environment**: `xavier-cuda-env CMD` (R35: `exec cuda-12.2-env`; R36: CUDA 12.2 `lib64` + optional compat, **never** the 12.2 compat, cuBLAS stays 12.2.5.6); `/etc/profile.d/xavier-userland.sh` strips every `/usr/local/cuda-*/compat` entry from `LD_LIBRARY_PATH` of login shells on R36 boots (no-op on R35). `R36_CUDA_COMPAT=native|12.6|12.9` selects which libcuda the R36 boot uses: `native` = the R36.5.2 one in `nvidia/` (default; the one NVIDIA ships for this KMD), `12.6`/`12.9` = the compat packages (A/B experiments for the decision tree; jetson-nixos validated both on Xavier, 09 A).
Side effect to know: while the R36 state is active **every** process resolves `libnvrm_*` to `nvidia/`, including R35-built tools such as `nvpmodel` (NEEDs `libnvsocsys`) and `nvphsd` (`libnvphsd`); `nvpmodel.service`/`nvpower.service` are disabled on mainline anyway (E1).

## 6. Packages (built on build-host with `build_packages.sh`, `SOURCE_DATE_EPOCH=1784246400`)

Sources: NVIDIA apt pool `https://repo.download.nvidia.com/jetson/t234/pool/main/n/nvidia-l4t-<name>/..._36.5.2-20260716114719_arm64.deb` (release `r36.5`), `.../jetson/common/pool/main/c/cuda-compat/cuda-compat-12-6_12.6.36890662-1_arm64.deb`, CUDA redist `cuda_compat-linux-aarch64-12.9.40580548-archive.tar.xz` (the `redistrib_12.9.1.json` hash `c03fe18b...` matches).

| package file | bytes | sha256 |
|---|---|---|
| `l4t-r36-core-36.5.2-1-aarch64.pkg.tar.zst` | 3612964 | `807a00d47c94d10d20a373dd05a03d2f67d6f89d22ae3830760d953840c9d651` |
| `l4t-r36-cuda-36.5.2-1-aarch64.pkg.tar.zst` | 5879940 | `3d94a25314ca4ce3655074311e7cdfb81b10ba661d44c4a701a47f8a15f466a3` |
| `l4t-r36-3d-core-36.5.2-1-aarch64.pkg.tar.zst` | 51842678 | `81d189d7938846b6e83101c25f37f3f65b2a6dfb51e133839a8d766f2185414a` |
| `l4t-r36-jetson-cuda-runtime-36.5.2-1-aarch64.pkg.tar.zst` (meta) | 2992 | `1eed5b8116b70560c96b561a8eded033f35837c1a7cc83460d525b67c6f936ee` |
| `xavier-userland-select-1.0.0-1-aarch64.pkg.tar.zst` | 8991 | `8fc9e1a99397dc0463a5f8157f36b26eb8982f930c461a0ce2eb39ca927f2460` |
| `cuda-compat-12-6-12.6.36890662-1-aarch64.pkg.tar.zst` (optional) | 29816293 | `aa5faf6804f763701f6479b4bc79798146985f8d2b3cd39c64d5c91822ab378c` |
| `cuda-compat-12-9-12.9.40580548-1-aarch64.pkg.tar.zst` (optional) | 58050126 | `b4e7b9343dd5897969c036e0a35675adc2476319843a73fe29e2d6f58b6e3a25` |

Inputs (never in git): `nvidia-l4t-core` 3687912 B `014265f2ccf8b412f85b13ec9198cdac7c152fb4cf69d146dd0ae17303cacfa4`, `-cuda` 6661256 B `88ea0b4e4da52ad4c8f7c1a68dd4040871bcdb88ce5e90856182f6bfd84cba5a`, `-3d-core` 89326954 B `78944c0ca8a1f12f5bf890746f3920f7aed6d2e8fa883c996d7e4ebba6901996`, compat 12.6 deb 19697188 B `a5bc64122f78abd2e87cf4282803e40ccef3aae4362d1b8ae87914e2970adc4b`, compat 12.9 tar.xz 37422044 B `c03fe18b9d23881f068ac97b45001a47778f83d2361728427a3f92b551b1c898`. Also fetched, hashed and deliberately **not packaged**: `nvidia-l4t-gbm` (display, E4; `1247056c...`), `nvidia-l4t-init` (udev rules/devices.csv, read only; `55a16fc4...`), `nvidia-l4t-cuda-utils` (MPS; `809e6985...`), the t234 `nvidia-l4t-firmware` (no gv11b).
**Not bit-reproducible across rebuilds**: rebuilding the same PKGBUILDs with the same `SOURCE_DATE_EPOCH` gave the same hash for `xavier-userland-select` and both compat packages but different hashes for `l4t-r36-core/-cuda/-3d-core` (a PKGBUILD edit touched `core` and the meta on purpose; `-cuda` kept its size 5879940 but changed hash, `-3d-core` lost 1 byte) [MEASURED], cause not chased (`.BUILDINFO`/tar metadata of the extracted debs is the suspect). Consequence: the pins in `stage_mainline_e3.sh` `PKG_PINS` identify **these** package files; after any rebuild re-pin them (the script refuses a file with another hash).

**Container test** (`packages/l4t-r36/test/container-test.sh`; qemu aarch64 container `xavier-alarm-builder:latest`, ALARM mirror `pacman -Syu`, glibc 2.43, ~13 min, log `~/xavier-build/e3prep/logs/container-test.log` on build-host): **21 passed, 0 failed**.

* R35 `l4t-*` + `l4t-firmware` install, baseline: `libnvrm_gpu` resolves to `tegra/` only. R36 packages install next to it with **no file conflicts**; `pacman -Qk` clean for all packages; `tegra/` is still the real R35 directory.
* **Primary unchanged**: after the R36 install `ldconfig -p` and `/etc/ld.so.cache` are byte-identical to the baseline; there is no `00-xavier-userland.conf` on the stock state; `xavier-userland-select apply` with `uname -r = 5.10.216-tegra` is a no-op.
* On `6.18.63-xavier1-gpu` the selector makes `nvidia/` first in the cache and `ldd libcuda.so.1.1` resolves `libnvrm_gpu`/`libnvrm_mem` to `nvidia/`. Back on the stock kernel: no link, `ld.so.cache` byte-identical to the baseline again.
* `ldd` of all 63 non-symlink ELF files in `nvidia/` and in the two compat directories (the compat directories resolved through their own `LD_LIBRARY_PATH`, as `xavier-cuda-env` does): **no unresolved NEEDED** in the R36 state. (An earlier run listed `libnvcudla.so -> libnvcuextend.so`: that was the compat 12.9 copy `ldd`-ed without its directory on the path; the `expat` dependency of `l4t-r36-core` was added after `namcap` showed `libnvfnet` NEEDs `libexpat.so.1`.)
* `systemd-analyze verify --man=no` is silent for `xavier-userland-select.service` and `xavier-gpu-load.service`; `xavier-gpu-load auto` on a non-`-gpu` kernel prints "not a *-gpu kernel: nothing to do" and exits 0 (the overlay unit and loader are the ones `stage_mainline_e3.sh print unit|loader|conf` emit).
* Removal of the seven packages restores the R35 baseline (`/etc/ld.so.conf.d`, package list, no `nvidia/` dir).
* Sizes installed: core 9.55 MiB (43 ELF libs under `nvidia/` + 4 licence files), cuda 40.12 MiB (`libcuda.so`, `.1`, `.1.1`, `libnvcucompat.so`, `libnvcudla.so`), 3d-core 135.57 MiB (`ptxjitcompiler`, `nvvm`, `gpucomp`, `rtcore` 540.5.0), meta 0 B, `xavier-userland-select` 11.61 KiB, compat 12.6 104.96 MiB, compat 12.9 267.50 MiB. NVIDIA library version strings: `libnvidia-*.so.540.5.0` (R36.5.2 user-mode driver; `libcuda.so.1.1`).
* `namcap` (all 7): no `E:` on the L4T/selector packages (the meta carries `license=(Apache-2.0)` because it contains no NVIDIA file); the compat packages carry `E: ELF file outside a valid path` / non-standard directory (`/usr/local/cuda-*/compat`, the same layout as R35 `cuda-compat-12-2`) and all packages the "uninstalled dependency" warnings for sonames resolved inside the package set. Expected noise for proprietary L4T binaries.
* Documented side effect (also section 5): under the R36 state R35-built tools such as `nvpmodel` resolve `libnvsocsys` to `nvidia/`.

## 7. Scripts and tests

* `stage_mainline_e3.sh` (runs on the board as root): `status`, `stage` (APP files then modules; sha256-pinned; a differing existing file is refused, an identical one kept), `unstage` (refused while running that kernel unless `--force`), `pkgs [--compat none|12.6|12.9|both]` (verifies the pins, one `pacman -U --needed`), `unpkgs`, `config`/`unconfig`, `autoload on|off`, `nvidia on|off`, `print loader|unit|conf|sddm`, `--dry-run`, `--root DIR` (fixtures).
* **Overlay** (`config`, every file carries a marker; foreign files are never overwritten; no modprobe.d, no modules-load.d): `/usr/local/sbin/xavier-gpu-load` (`load|nvidia|unload|status|auto`; acts only on a `*-gpu` kernel; waits up to 30 s for `/dev/nvgpu/igpu0/ctrl` and `/dev/nvmap`; stops at the first failing `modprobe` with the last 60 `dmesg` lines), `xavier-gpu-load.service` (`ConditionKernelVersion=*-gpu`, `ConditionPathExists=/etc/xavier/gpu.conf`, enabled in `multi-user.target.wants`), `/etc/xavier/gpu.conf` (created once, user-editable: `GPU_AUTOLOAD=no GPU_NVIDIA=no GPU_NVGPU_ARGS="devfreq_timer=delayed" GPU_NVMAP_ARGS=""`), the SDDM drop-in. **`GPU_AUTOLOAD=no` for the first boot**: nothing loads until Main runs `xavier-gpu-load load` over ssh while the serial log runs; after the stack proves itself `stage_mainline_e3.sh autoload on`.
* `e3_collect.sh` (board, root): read-only snapshot + `CHECK` lines (kernel, cmdline, modules, taint decode, Oops/firmware/nvgpu errors, nodes and modes, devfreq, userland origin per library, cuBLAS version, firmware, EMC pin, SDDM) and, with flags, `--cuda` (cuda_sanity as root and as the unprivileged `video` user, `LD_DEBUG=libs` library-origin proof, `strace` summary of the first failing GPU ioctl/open), `--bench MODEL [--llama-bench P]` (pass pp512 >= 143.7 and tg128 >= 8.62 tok/s = 95 % of 151.22/9.07; < 8.2 = fix first), `--x2` (state-changing: loads `nvidia.ko` only if X2a failed or `--x2-both`), `--soak SECS [INT]`, `--dry-run` (the checklist is skipped, nothing runs). Result line: `RESULT n PASS, m FAIL`. Tested on build-host (a non-Jetson Fedora host, so the GPU checks FAIL there by design) with `bash -n`, `--dry-run`, a plain run, and `--cuda --x2 --bench --soak` driven by a fake `cuda_sanity` and a fake `llama-bench`: it runs to the `RESULT` line without aborting early under `set -euo pipefail` (several pipefail aborts, e.g. `ls missing-dir | wc -l`, were found and fixed that way). It has never run on a GPU.
* Tests (build-host, loop-mounted ext4, real tarballs; `~/xavier-build/e3prep/logs/`): `test_e3_fixture.sh` **155/155** (payload syntax, loader with stub `modprobe`/`lsmod`/dev tree: stock kernel does nothing, `GPU_AUTOLOAD=no` does nothing, order, stops at the first failure, `nvidia` last; selector with a fake `ldconfig`; xavier-cuda-env and the profile snippet; label `mainline-l3` file checks; stage/unstage/config/unconfig byte-identical round trips incl. mtime snapshots; a different Image is refused; `e2fsck -fn` clean; `--replace` repairs a damaged tree), and the existing `test_e2_fixture.sh` **75/75** (L1/L2 regression).

## 8. Ready-to-run procedure (needs the GO; one warm reset in, one back)

Variables: `M='ssh -i ~/.ssh/<ANSIBLE_KEY> builder@192.0.2.50'` (build-host), `B='ssh -o UserKnownHostsFile=/tmp/arch_hostkey -i ~/.ssh/<BOARD_KEY> user@192.0.2.11'` after `ssh-keyscan -t ed25519 192.0.2.11 > /tmp/arch_hostkey` (fingerprint must be `<SSH_HOSTKEY_FP_2>`). Persistent working dir on the board: `/home/user/e3` (survives the reboot; `/tmp` does not).

**8.1 Preflight (read only, no GO needed)**
```bash
$B 'uname -r; findmnt -no SOURCE,FSTYPE /; lsblk -no PARTUUID $(findmnt -no SOURCE /); systemctl is-system-running; df -h / /boot | tail -2'   # 5.10.216-tegra, /dev/nvme0n1p1, 0622fda8-..., running
$B 'sudo bash -s' < xavier_os/scripts/usb/e1_collect.sh > docs/research/state-snapshots/pre-e3-<date>.txt
xavier_os/validate/run_on_board.sh --profile primary --tag pre-e3          # BaseValidation suite on primary: the "primary unchanged" baseline
$M 'df -h ~ | tail -1; ls -l ~/xavier-build/mainline/out/6.18.63-gpu/*.tar.zst ~/xavier-build/e3prep/xb/repo/*.pkg.tar.zst'
```
**8.2 Copy to the board** (Mac as relay; ~190 MB): `rsync` the three tarballs from `~/xavier-build/mainline/out/6.18.63-gpu/` and the seven packages from `~/xavier-build/e3prep/xb/repo/` to `/tmp/e3-stage/` on the Mac, then to `user@192.0.2.11:/home/user/e3/` (packages in `e3/pkgs/`), plus `xavier_os/scripts/usb/{stage_mainline_e3.sh,apply_extlinux_label.sh,e3_collect.sh}` and `xavier_os/validate/data/cuda_sanity.cu`. The scripts verify every sha256 themselves.
**8.3 Stage (still on `primary`; nothing boots differently yet)**
```bash
$B 'cd e3 && sudo bash stage_mainline_e3.sh status --dir /home/user/e3'
$B 'cd e3 && sudo bash stage_mainline_e3.sh stage --dir /home/user/e3 --dry-run && sudo bash stage_mainline_e3.sh stage --dir /home/user/e3'   # 938 module files, Image + DTB under /boot/omarchy/mainline-6.18.63-gpu
$B 'cd e3 && sudo bash stage_mainline_e3.sh pkgs --pkgdir /home/user/e3/pkgs --dry-run && sudo bash stage_mainline_e3.sh pkgs --pkgdir /home/user/e3/pkgs'
$B 'cd e3 && sudo bash stage_mainline_e3.sh config --dry-run && sudo bash stage_mainline_e3.sh config'
$B 'ldconfig -p | grep -E "libnvrm_gpu|libcuda"; xavier-userland-select status; ls /etc/ld.so.conf.d | grep -c xavier-userland'  # tegra/ only, decision r35, 0
$B 'sudo systemctl daemon-reload; systemctl is-enabled xavier-userland-select xavier-gpu-load; cd /home/user/e3 && sudo bash e3_collect.sh --dry-run | head -5'
xavier_os/validate/run_on_board.sh --profile primary --tag post-stage       # must equal pre-e3: nothing changed on primary
```
Optional primary baseline of the CUDA program (R35 pairing, the same binary L3 will run): `run_on_board.sh --profile primary --tag cudabuild -- --only GPU-03,GPU-04,GPU-05` builds `cuda_sanity` once into `/var/tmp` (the collector finds it there).
**8.4 Label (dry-run first)**
```bash
$B 'cd e3 && sudo bash apply_extlinux_label.sh add --target mainline-l3 --partuuid a0000000-0000-4000-8000-000000000012 --dry-run'
$B 'cd e3 && sudo bash apply_extlinux_label.sh add --target mainline-l3 --partuuid a0000000-0000-4000-8000-000000000012 && sudo bash apply_extlinux_label.sh status'   # L3 = digit 4, DEFAULT still primary
```
**8.5 Boot** (GO). Serial first: `$M 'bash ~/xavier-build/e1_serial.sh start e3-mainline-gpu'; $M 'nohup bash ~/xavier-build/e1_serial.sh pick 4 400 >/dev/null 2>&1 &'; $B 'sync; sudo reboot'`; then `await "Press 0-" 150`, `await "Linux version 6.18.63-xavier1-gpu" 90`, `await "login:" 180`, `show 100`. Hang thresholds as in 14/15: no `Linux version` 90 s after the key, no log byte for 90 s, or no login 180 s after the banner = press nothing, **ask the user for a cold power-cycle** (DC off >= 10 s); never loop reboots (retry budget, 16 section 11). This step already **boots an image that has never booted** (the gpu profile): a failure here is the image/DTB, not the GPU stack.
**8.6 Load ladder** (ssh, serial log running; stop at the first unexpected line)
```bash
$B 'uname -r; cat /proc/cmdline; lsmod | grep -cE "^(nvgpu|nvmap|nvidia|nvhwpm|nvsciipc|host1x|mc_utils|tegra_dce|tsecriscv)"; cat /run/xavier/userland; ldconfig -p | grep -E "libcuda|libnvrm_gpu"; systemctl is-system-running; systemctl is-active sddm'   # -gpu, blacklist present, 0, r36, nvidia/ first, running, inactive
$B 'sudo bash e3/e3_collect.sh' > docs/research/state-snapshots/post-e3-boot-<date>.txt                  # read only: baseline before any module loads
$B 'sudo xavier-gpu-load load'                                                                         # host1x, host1x-fence host1x-nvhost, nvmap, nvgpu devfreq_timer=delayed
$B 'sudo bash e3/e3_collect.sh --cuda' > docs/research/state-snapshots/post-e3-cuda-<date>.txt           # L3-a/b/c checklist
$B 'sudo bash e3/e3_collect.sh --cuda --bench /mnt/llm-models/Qwen3-8B-Q4_K_M.gguf --llama-bench /home/user/ubuntu-backup/llama.cpp-cuda122/build-default/bin/llama-bench' > ...-bench.txt   # L3-d (EMC pin must be active)
$B 'sudo bash e3/e3_collect.sh --cuda --x2'                                                            # only if the first CUDA run fails, or to settle 09 A.2 (loads nvidia.ko)
```
Decision-tree experiments, one at a time: `E3_ENV="NVRM_GPU_NVGPU_NO_BIG_PAGES=1" ...`, then `NVRM_GPU_NVGPU_NO_ALWAYS_IO_COHERENCY=1`, `NVRM_GPU_NVGPU_DISABLE_WATCHDOG=1`; `/etc/xavier/userland.conf` `R36_CUDA_COMPAT=12.6` or `12.9` (re-login or `xavier-cuda-env`), pre-staged with `pkgs --compat both`.
**8.7 Close**: `e1_collect.sh --verify` once (resets the retry counter via `nvbootctrl verify`; E1 7.6); `$B 'sudo systemctl reboot'` (no key pressed: DEFAULT `primary`); verify `uname -r` = 5.10.216-tegra, `run_on_board.sh --profile primary --tag post-e3` equals the pre-e3 baseline, `ldconfig -p` has `tegra/` only and no `00-xavier-userland.conf`.
**8.8 Rollback / undo**: a failed or unwanted L3 never changes `primary`: a warm reboot without a key boots it. Full undo (all idempotent): `apply_extlinux_label.sh remove --target mainline-l3`, `stage_mainline_e3.sh unconfig`, `unpkgs`, `unstage` (refused on a `-gpu` kernel). The label can stay (not DEFAULT) after a pass.

## 9. Expected evidence, pass criteria, decision tree

[INFERENCE] expected on L3: `Linux version 6.18.63-xavier1-gpu`, `Machine model: NVIDIA Jetson AGX Xavier Developer Kit`, console ~1.1 s, login ~45 s, `cma: Reserved 256 MiB`, the E1 known lines (one EMEM decode error, one CQE recovery). After the ladder: `host1x 13e00000.host1x` probe, `/dev/host1x-fence`; `nvmap` carveouts and `/dev/nvmap`; `nvgpu 17000000.gpu` probe with `gv11b/...` firmware loads, devfreq registration, `/dev/nvgpu/igpu0/{ctrl,as,tsg,channel,...}`; no `Oops`, `Call trace`, `bpmp ... timed out`, `nvgpu: ... failed`. Taint only `P`/`O` (modules signed: no `E`).
Pass levels as 16 section 8 (L3-a load, L3-b device sm 7.2, L3-c vector add + SGEMM with cuBLAS 12.2.5.6, L3-d llama-bench >= 95 % with the EMC pin 1331 MHz active: pp512 >= 143.7, tg128 >= 8.62; abort/fix below tg 8.2); plus (new) R36 **library origin**: `libcuda` from `.../nvidia/` (or a compat dir) in `LD_DEBUG=libs`, and CUDA works as the unprivileged `video` user.
Additional rows for the decision tree of 16 section 9:

| Observation | Hypothesis | Next action |
|---|---|---|
| `cuInit` fails, strace shows `ENOENT` on `/dev/nvhost-ctrl` before anything else | the 36.5.2 `libnvrm_host1x` path wants the nvhost control node that the OOT tree does not create | check whether the failure is fatal (later opens proceed?); compare with the 36.4 userland (09 A.7); a kernel-side `nvhost-ctrl` node would be a new patch (not available) |
| `ioctl(... NVGPU_*/NVMAP_*) = -1 EINVAL/ENOTTY` for a code in the R36 table | UMD/KMD struct or version drift (36.5.2 vs OOT 36.5) | the request number is in the strace summary: look it up in `work/an/r36.5-nvgpu.tbl`; try 36.4 libs |
| ENOENT/EACCES on `/dev/nvidiactl`, `/dev/nvidia0` | X2: libcuda wants the NVRM module | `e3_collect.sh --cuda --x2` (loads `nvidia.ko`, creates the nodes, repeats the run) |
| `CUDA_ERROR_SYSTEM_DRIVER_MISMATCH`/`NOT_INITIALIZED` with `libcuda` from `nvidia/` | libcuda/KMD ABI | `R36_CUDA_COMPAT=12.6`, then `12.9` (A/B); `LD_DEBUG=libs` proves which one ran |
| deviceQuery-equivalent passes as root, fails as the user | node modes/group | `ls -l /dev/nvgpu/igpu0 /dev/nvmap`, `id`, udev (`udevadm test`), then rules in `99-tegra-devices.rules` |
| GPU runs but llama-bench < 8.2 tok/s | EMC/clocks or coherency knob | EMC pin check (collector prints it), `NVRM_GPU_NVGPU_NO_FULL_COHERENCY=1` and `..._NO_ALWAYS_IO_COHERENCY=1` experiments, devfreq governor/`devfreq_timer` |

## 10. Risks and what is still unverified

| # | Risk / unknown | Evidence status | Mitigation |
|---|---|---|---|
| R1 | The gpu image/DTB has **never booted**; step 8.5 tests it before any GPU code runs | [INFERENCE] (config checked, 452 symbols landed, E1/E2 pass on the sibling boot image) | cold power-cycle on hang; the label is not DEFAULT |
| R2 | R36.5.2 `libnvrm_host1x` lists `/dev/nvhost-ctrl`; the OOT tree has no such node | static (section 4) | strace summary in the collector; 36.4 userland as fallback |
| R3 | Struct-layout/semantic equality of 36.5.2 UMD and the OOT R36.5 KMD | request codes only | decision tree; compat A/B |
| R4 | `nvgpu` probe on mainline `gpu@17000000` (DT property expectations, BPMP/power-domain) hangs or oopses | DT nodes present (section 2), probe never run | load by hand over serial; `devfreq_timer=delayed`; cold power-cycle; keep the oops |
| R5 | `nvidia.ko` (NVRM-only, 9 T194 patches) may be needed (X2) or may misbehave | unknown (09 A.2: ~55-65 % plain CUDA works without it) | off by default; `--x2` only after a failed X2a or on purpose |
| R6 | Retry counter: two L4TLauncher starts per cycle; a hang forces a cold power-cycle (physical ask) | [INFERENCE] (E1 7.6) | one warm reset in, one back; `e1_collect.sh --verify` after |
| R7 | `pacman -U` of the R36 set on the board resolves dependencies against the sync db; the container is aarch64 ALARM under qemu, not the board's exact package set | container only | `pkgs --dry-run` first; `pacman -Qkk`; `unpkgs` removes cleanly (container) |
| R8 | The selector and loader units were checked with `systemd-analyze verify`-class tools and fixtures, not by a real boot | fixtures | first L3 boot; `systemctl status xavier-userland-select xavier-gpu-load` in the collector |
| R9 | While the R36 state is active, R35-built binaries that load `libnvsocsys`/`libnvphsd` get R36 libs | measured (`ldd`) | those services are disabled on mainline; `primary` never sees it |
| R10 | On a newer mirror `l4t-firmware` (declares `conflicts=linux-firmware-nvidia`) conflicts with the new `linux-firmware-nvidia 20261019-1` that `linux-firmware` pulls in | [MEASURED in the container after `pacman -Syu`] pre-existing, not caused by E3 | the board has no `linux-firmware`; do not `pacman -S linux-firmware`; flag for the pipeline owner |
| R11 | Module signing: only build-host's key; a rebuilt OOT module will not load | by design (`MODULE_SIG_FORCE=y`) | rebuild + re-sign on build-host |
| R12 | NVIDIA licence: repack is private, no blob in git | by design | section 11, README |

Not done and not claimed: any boot or GPU access; `systemd` unit start on the real kernel; a real `modprobe` of the signed modules (only `modinfo -b` vermagic and `modules.dep` consistency); `deviceQuery`/CUDA with R36 libs; `llama-bench` on L3; the DT-vs-driver property comparison of 16 section 12.4.

## 11. Proposed `xavier_os/lock/` entries (ReproPipeline owns `inputs.lock`; not edited here)

Add `l4t-r36/l4t-r36 l4t-r36/cuda-compat-12-6 l4t-r36/cuda-compat-12-9 l4t-r36/xavier-userland-select` to `dirs=(...)` of `gen-inputs.sh` (and to the Makefile `PKGDIRS` in the same order, after `l4t`), then `make lock-inputs`. Rows the generator produces for them [MEASURED with the real `emit()` on the PKGBUILDs, `size` filled from the cache] (TAB separated: `id kind version hash size url dest redistributable license pin where note`):
```
cuda-compat-12-6_12.6.36890662-1_arm64.deb	deb-nvidia	12.6.36890662	sha256:a5bc64122f78abd2e87cf4282803e40ccef3aae4362d1b8ae87914e2970adc4b	19697188	https://repo.download.nvidia.com/jetson/common/pool/main/c/cuda-compat/cuda-compat-12-6_12.6.36890662-1_arm64.deb	cuda-compat-12-6_12.6.36890662-1_arm64.deb	no	LicenseRef-NVIDIA-CUDA	hashed	fetch-nvidia	PKGBUILD l4t-r36/cuda-compat-12-6
cuda_compat-linux-aarch64-12.9.40580548-archive.tar.xz	deb-nvidia	12.9.40580548	sha256:c03fe18b9d23881f068ac97b45001a47778f83d2361728427a3f92b551b1c898	37422044	https://developer.download.nvidia.com/compute/cuda/redist/cuda_compat/linux-aarch64/cuda_compat-linux-aarch64-12.9.40580548-archive.tar.xz	cuda_compat-linux-aarch64-12.9.40580548-archive.tar.xz	no	LicenseRef-NVIDIA-CUDA	hashed	fetch-nvidia	PKGBUILD l4t-r36/cuda-compat-12-9
nvidia-l4t-3d-core_36.5.2-20260716114719_arm64.deb	deb-nvidia	36.5.2	sha256:78944c0ca8a1f12f5bf890746f3920f7aed6d2e8fa883c996d7e4ebba6901996	89326954	https://repo.download.nvidia.com/jetson/t234/pool/main/n/nvidia-l4t-3d-core/nvidia-l4t-3d-core_36.5.2-20260716114719_arm64.deb	nvidia-l4t-3d-core_36.5.2-20260716114719_arm64.deb	no	LicenseRef-NVIDIA-L4T	hashed	fetch-nvidia	PKGBUILD l4t-r36/l4t-r36
nvidia-l4t-core_36.5.2-20260716114719_arm64.deb	deb-nvidia	36.5.2	sha256:014265f2ccf8b412f85b13ec9198cdac7c152fb4cf69d146dd0ae17303cacfa4	3687912	https://repo.download.nvidia.com/jetson/t234/pool/main/n/nvidia-l4t-core/nvidia-l4t-core_36.5.2-20260716114719_arm64.deb	nvidia-l4t-core_36.5.2-20260716114719_arm64.deb	no	LicenseRef-NVIDIA-L4T	hashed	fetch-nvidia	PKGBUILD l4t-r36/l4t-r36
nvidia-l4t-cuda_36.5.2-20260716114719_arm64.deb	deb-nvidia	36.5.2	sha256:88ea0b4e4da52ad4c8f7c1a68dd4040871bcdb88ce5e90856182f6bfd84cba5a	6661256	https://repo.download.nvidia.com/jetson/t234/pool/main/n/nvidia-l4t-cuda/nvidia-l4t-cuda_36.5.2-20260716114719_arm64.deb	nvidia-l4t-cuda_36.5.2-20260716114719_arm64.deb	no	LicenseRef-NVIDIA-L4T	hashed	fetch-nvidia	PKGBUILD l4t-r36/l4t-r36
```
Manual rows (observed/rolling, not PKGBUILD sources; `where=fetch-nvidia`, `red=no`, `pin=rolling`): the apt indexes `https://repo.download.nvidia.com/jetson/t234/dists/r36.5/main/binary-arm64/Packages.gz` and `.../common/dists/r36.5/main/binary-arm64/Packages.gz` (they move; the debs above are what is pinned) and the optional, unpackaged `nvidia-l4t-gbm` (`1247056cd074855c46cec48f5f0734ba9c058bb7b4bd28b471ab0520114aa961`), `nvidia-l4t-init` (`55a16fc44bfe69198a9bf7309a5bca270e96f1cebbead7eb4e3b70a75e605f45`), `nvidia-l4t-cuda-utils` (`809e6985cf445ce5f119eb926694175a60d71bd7da3bc14d50745e4f1bd41cb4`), the t234 `nvidia-l4t-firmware_36.5.2-...` (`41ad327c9b40aa915b1dba40a6f7c2784aaeb9ea75e36ca736338e2721fb61fb`) and `redistrib_12.9.1.json` (`8335301010b0023ee1ff61eb11e2600ca62002d76780de4089011ad77e0c7630`). The three kernel tarballs of section 2 belong in `artifacts.lock` (kernel-mainline, build-host). The seven package files above are *outputs* (same class as the existing `l4t-*` packages): record them in `artifacts.lock` if ReproPipeline wants them, with the shas of section 6.
The new packages follow the same conventions as `l4t`/`cuda`: PKGBUILD in git, `source=` URL + `sha256sums`, `options=(!strip !debug ...)`, no blob committed, `LicenseRef-NVIDIA-*` licences, output stays on private build-host.

## 12. Flags for other owners

* **BaseValidation**: OMA-11 on `mainline-l3` must expect SDDM *inactive* (section 1.9); `GPU-02` (`/dev/nvhost-gpu`, `/dev/nvhost-ctrl-gpu`, `/dev/nvhost-as-gpu`) is the R35 node set and does not apply to R36; planned GPU-20..23 map to this report's checks: GPU-20 = `e3_collect.sh` L3-a, GPU-21 = nodes `nvmap host1x-fence nvgpu/igpu0/{ctrl,as,tsg,channel}`, GPU-22 = L3-b/c (`cuda_sanity`, `driver=` 12060 or 12090 not 12020), GPU-23 = L3-d.
* **`cuda` packages**: `cuda-12.2-env` and `/etc/profile.d/cuda-12.2.sh` prepend the 12.2 compat unconditionally; a kernel/userland gate there (or a hook that honours `/run/xavier/userland`) would make `xavier-cuda-env` unnecessary. Not changed by E3Prep.
* **ReproPipeline**: section 11; `build_packages.sh`'s `ONLY=` rewrite assumes a two-line `pkgname=(` array, which the split `l4t-r36` PKGBUILD does not use (`ONLY` is not needed for it).
* **Main**: the user's GO for 8.4-8.7; a physical cold power-cycle is needed only on a hang.

## 13. Files

`xavier_os/packages/l4t-r36/{README.md,l4t-r36/,cuda-compat-12-6/,cuda-compat-12-9/,xavier-userland-select/,test/container-test.sh}`, `xavier_os/scripts/usb/{stage_mainline_e3.sh,e3_collect.sh,test_e3_fixture.sh}` (new), `xavier_os/scripts/usb/apply_extlinux_label.sh` (`mainline-l3` target; L1/L2 unchanged), this report. Logs: build-host `~/xavier-build/e3prep/logs/` (`test_e3_fixture.log`, `test_e2_fixture.log`, `container-test.log`, `build-*.log`), analysis scripts `~/xavier-build/e3prep/work/an/`.
