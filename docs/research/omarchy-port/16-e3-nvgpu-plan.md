# 16 - E3 plan: mainline 6.18 + OOT nvgpu/nvmap/host1x + R36.5 userspace = CUDA on the AGX Xavier

Author: MainlineKernel (off-board; nothing here was run on the board). Date 2026-11-12. Inputs: reports 09 (+Addendum A), 13 (X1), 14 (E1 PASS), 15 (E2 prep); recipe `xavier_os/kernel-mainline/` (`MANIFEST.md` 5b, `patches/oot/README.md`).
Tags: [MEASURED] = observed in a build/log on build-host, [INFERENCE] = not observed. **One boot per approval, Ubuntu stays DEFAULT**, as for E1.

## 0. What E3 is

| | |
|---|---|
| Rung | E3 of 09 section 9 / gate L3: **GPU driver loads and CUDA runs on the mainline kernel**, serial + ssh only, no display (display = E3b/X4) |
| Label | `arch-mainline-L3` (new; E1's `arch-mainline-L1` and E2's `-L2` stay untouched) |
| Kernel | **gpu profile** `6.18.63-xavier1-gpu` (NOT the E1/E2 image, see section 1) |
| Kernel modules | `xavier-mainline-gpu-modules-...tar.zst` (in-tree, signed) + `xavier-mainline-gpu-oot-modules-...tar.zst` (12 OOT modules, signed, merged `modules.dep`) |
| Userspace | NVIDIA **R36.5.2** `nvidia-l4t-{core,cuda,3d-core}` (t234 feed) + `cuda-compat` + Jetson cuBLAS 12.2.5.6 + the R35.6 GV11B firmware (section 5); R35 userland stays on the stock/`arch-usb` label |
| Pass | `deviceQuery` reports `Xavier`, sm 7.2, `Result = PASS`; vectorAdd + SGEMM correct (section 8) |
| Budget | 1 warm reset into L3 + 1 warm reset back = 2 L4TLauncher starts (14 section 4: 3 available, `nv-update-verifier` runs `nvbootctrl verify` at every Arch boot, which succeeded under `efi=noruntime` in E1) |

## 1. Why the gpu-profile kernel and not E1's image [MEASURED unless noted]

1. **Symbols**: `nvmap.ko` and `tsecriscv.ko` need `arch_invalidate_pmem` (`CONFIG_ARM64_PMEM`); the boot profile has `# CONFIG_ARM64_PMEM is not set`. `depmod -e -E <Module.symvers>` of boot kernel + OOT modules prints exactly those warnings (`xavier_os/kernel-mainline/results/oot-6.18.63-gpu/abi-oot-modules-vs-boot-profile-kernel.txt`); against the gpu kernel it prints nothing.
2. **Provider conflict**: boot has mainline `host1x`/`tegra-drm` as modules; the OOT `host1x.ko` is the same module name and the same DT node (`host1x@13e00000`). The gpu profile has `# CONFIG_TEGRA_HOST1X is not set`, `# CONFIG_DRM_TEGRA is not set` and keeps only the built-in `TEGRA_HOST1X_CONTEXT_BUS` (patch nixos-0003).
3. **Device tree**: nvmap and the NVRM node (`nvidia,carveouts-t19x`, `nvidia,tegra194-nvrm`) exist only in the gpu-series DTB (cybrix-0004/0005). Without the first node `nvmap` never probes.
4. **No CRC safety net**: `CONFIG_MODVERSIONS` is off, all `Module.symvers` CRCs are `0x00000000`; `vermagic` is identical for boot and gpu builds of the same version. If both kernels shared one release string they would share `/usr/lib/modules/<release>` on the key and a boot-profile module could load into the gpu kernel without any check. Therefore the gpu profile builds as release `<KVER>-xavier1-gpu` (E1's `6.18.63-xavier1` stays as it is on the key).

Other differences gpu vs boot (`fragments/30-gpu-oot.config`, `50-no-dgpu.config`): CMA 256 MB (`CONFIG_CMA_SIZE_MBYTES=256`; nvmap carveouts), devfreq governors built in, no amdgpu/radeon/nouveau, `FRAME_WARN=2048`. Everything E1/E2 proved (xHCI+built-in firmware, USB root, eth0 driver, NVMe, TCU console, hardening) is in this image too (same `00-boot/10-tegra194/20-systemd-arch/40-hardening` fragments) [MEASURED: `check-config` 452 symbols landed], but it has not booted: **E3 is also the first boot of this image**.

## 2. Artifacts (build-host `~/xavier-build/mainline/out/6.18.63-gpu/`)

| file | bytes | sha256 |
|---|---|---|
| `xavier-mainline-gpu-boot-6.18.63-xavier1-gpu.tar.zst` (`boot/Image-6.18.63-xavier1-gpu`, `boot/tegra194-p2972-0000.dtb` padded, `.unpadded.dtb`, `System.map`, `config`) | 15626973 | `a61151e89f1da5cdb4d605329148d61a06fc1b7f98a45e9be55e31741804ac86` |
| inside: `Image-6.18.63-xavier1-gpu` | 48069120 | `7c7ab4aa018523e45f04ba3cf2f8960d70f268954135b0729312cc6e1f0b3166` |
| inside: `tegra194-p2972-0000.dtb` (padded +64 KiB for L4TLauncher's FDT fix-ups) | 193950 | `5d730ef7045e235554778c29a3a60f4e7d4e01d909699e1dccd7140700d405b8` |
| `xavier-mainline-gpu-modules-6.18.63-xavier1-gpu.tar.zst` (in-tree modules, signed, `lib/modules/6.18.63-xavier1-gpu/`) | 13126897 | `c9b94d6ae410fa86c98f983518b384b9bb0585e2a13c63bdcf76587de9d0ea3e` |
| `xavier-mainline-gpu-oot-modules-6.18.63-xavier1-gpu.tar.zst` (**12 OOT compute modules**: governor_pod_scaling host1x host1x-fence host1x-nvhost mc-utils nvgpu nvhwpm nvidia nvmap nvsciipc tegra-dce tsecriscv; merged `modules.*`) | 1904430 | `66018604222274b28f4b20a7b351288fb8d5e945a54a1d2caa18ac20b232eb2a` |

Facts [MEASURED, `MANIFEST.md` 5/5b]: release `6.18.63-xavier1-gpu`; every module (kernel and OOT) signed by "Xavier mainline module signing" (key only on build-host, `MODULE_SIG` appended); vermagic `6.18.63-xavier1-gpu SMP preempt mod_unload aarch64`; `depmod -e -E` kernel+OOT Module.symvers: 0 messages; `check-config` 452 hardening/boot symbols landed. Tarball paths are `lib/modules/...` (extract with `tar -C <key>/usr`). The all-96-modules tarball (`...-oot-modules-all-...`, sha256 `2ed93bc0...98c7`) exists for reference and is NOT for the board (it contains tegra-drm/camera modules that autoload by DT compatible).
Canary: 7.3.4 gpu artifacts exist (`out/7.3.4-gpu`, release still `7.3.4-xavier1`, Image sha256 `ddd69d7a...99b9`) and the 12 OOT modules build against it with 6 own patches (`MANIFEST.md` 5c), but that kernel must be rebuilt as `-xavier1-gpu` and its OOT set packaged before it can be staged. Not required for E3.

## 3. Staging (off-board scripts first; Main runs them on the board, board steps need approval)

New script `xavier_os/scripts/usb/stage_mainline_e3.sh`, a copy of `stage_mainline_e1.sh` with these differences (do not edit E1's):

1. `KREL=6.18.63-xavier1-gpu`, tarballs and pinned sha256 as in section 2, `KDIR=/boot/omarchy/mainline-6.18.63-gpu`.
2. APP (`/dev/nvme0n1p1`, what L4TLauncher reads): `/boot/omarchy/mainline-6.18.63-gpu/Image-6.18.63-xavier1-gpu` and `tegra194-p2972-0000.dtb` (the **padded gpu DTB**, not E1's: sha256 in section 2). New names, nothing overwritten, read-back after `drop_caches`. Precondition from ADR 0007 unchanged (no `metadata_csum_seed` on APP).
3. Key rootfs (ARCH-ROOT), mounted rw from Ubuntu (xHCI root hubs forced awake as in E1): extract **in this order** with `tar --zstd -C <key>/usr -xf` (member paths are `lib/modules/...`): (a) the kernel modules tarball (creates `6.18.63-xavier1-gpu/`, in-tree modules + `modules.*`), (b) the OOT tarball over it (adds `updates/...` and **overwrites `modules.dep/.alias/.symbols/.softdep(.bin)`** with the merged set generated on build-host by `depmod` over both). No `depmod` on the board. Verify every path in `modules.dep` exists, `e2fsck -fn`, unmount.
4. **Neutralise autoload of the GPU stack on the key for this first boot**: write `<key>/etc/modules-load.d/nv.conf` as an empty file (the `l4t-init` package ships `/usr/lib/modules-load.d/nv.conf` = `nvmap nvgpu pwm-fan ina3221`; `/etc` wins; `modules-load` loads by name and ignores `modprobe.blacklist`). The DT also makes udev autoload `host1x`/`nvmap`/`nvgpu`/`nvidia` by alias; `modprobe.blacklist=host1x,nvmap,nvgpu,nvidia,host1x_nvhost,host1x_fence,tegra_dce` on the cmdline prevents that (blacklist applies to alias loads only, so section 6 loads by name). Marker line in the file, `unstage` removes exactly it.
5. **R36.5 userspace** goes to the key too, but only after section 5 produced the packages; the first boot (section 6, steps 1-4) needs none of it.
6. Never touches extlinux (the label script does), `/boot/Image`, `/boot/initrd`, UEFI variables.

`apply_extlinux_label.sh` gets a `mainline-l3` target (copy of `mainline-l1`, own markers `xavier-arch-mainline-L3`, own `remove`). Block:

```
LABEL arch-mainline-L3
      MENU LABEL Arch Linux ARM (USB key, mainline 6.18.63-xavier1-gpu, E3 GPU)
      LINUX /boot/omarchy/mainline-6.18.63-gpu/Image-6.18.63-xavier1-gpu
      FDT /boot/omarchy/mainline-6.18.63-gpu/tegra194-p2972-0000.dtb
      APPEND root=PARTUUID=a0000000-0000-4000-8000-000000000011 rw rootwait rootfstype=ext4 console=tty0 console=ttyTCU0,115200n8 net.ifnames=0 efi=noruntime loglevel=7 modprobe.blacklist=host1x,nvmap,nvgpu,nvidia,host1x_nvhost,host1x_fence,tegra_dce
```
Everything else as in E1 section 3 (no initrd: xHCI firmware is built in; `efi=noruntime`; no `panic=`; menu digit = 3 if L1 and L2 exist, read it from `apply_extlinux_label.sh status`). The key already carries E2's rootfs overlay (`stage_mainline_e1.sh config`: `10-eth0.link` MAC `00:00:5e:00:53:01`, `xavier-emc-pin`; report 15, E2a PASS), so the board keeps `.145`; no `cma=` is needed on the cmdline (the gpu config has `CMA_SIZE_MBYTES=256` built in).

## 4. Preconditions (all off-board, nothing started)

| # | item | state |
|---|---|---|
| P1 | gpu-profile kernel `-xavier1-gpu` + OOT compute set built, signed, ABI-checked | built, section 2 |
| P2 | R36.5.2 userspace repacked (section 5) | **not started** (`xavier_os/packages/l4t-r36`, 2-4 pd per 09 A.6) |
| P3 | `stage_mainline_e3.sh` + `apply_extlinux_label.sh --target mainline-l3` + fixture tests (as `test_e2_fixture.sh`) | not started |
| P4 | strace/`ioctl` histogram of the R36.5 `deviceQuery` is *not* needed (X1 closed, 13) | - |
| P5 | `CUDA_DISABLE_PTX_JIT=1` SGEMM + `deviceQuery` binaries on the key (CUDA 12.2 samples from `xavier_os/packages/cuda`) | exist for E-stock; rebuild against cuda-compat 12.x if needed |
| P6 | E2a results (report 15: PASS, display + MAC + EMC pin on the boot-profile kernel with mainline `host1x`/`tegra-drm`) | done; **important consequence**: the display-capable kernel is the *boot* profile and the CUDA-capable kernel is the *gpu* profile (OOT `host1x`, no `tegra-drm`). Until the OOT `tegra-drm`+`nvidia-drm` stack works (E3b/X4) the board has two labels: `arch-mainline-L2` (desktop, no CUDA) and `arch-mainline-L3` (CUDA, serial/ssh, no display) |

## 5. R36.5 userspace set (no blobs in git)

Principle (09 A.1, `xavier_os/packages/l4t` precedent): NVIDIA's licence forbids redistribution; the package is a **private repack built on build-host from NVIDIA's apt pool, sha256-pinned in the PKGBUILD, never published**; only the PKGBUILD and glue (units, `ld.so.conf.d`) go to git. NEVER repack `nvidia-l4t-bootloader`/`-kernel*` (they reflash).

Feeds (HTTP-probed 2026-11-11, 09 A.1; **t194 has no r36 feed**, so the t234 userspace is used on T194, as Armbian and jetson-nixos do):
`https://repo.download.nvidia.com/jetson/t234/dists/r36.5/main/binary-arm64/Packages.gz` and `.../common/dists/r36.5/...`; pool `https://repo.download.nvidia.com/jetson/t234/pool/main/n/nvidia-l4t-<name>/nvidia-l4t-<name>_36.5.2-20260716114719_arm64.deb`.

| Package (new PKGBUILD set `l4t-r36`, pkgver 36.5.2) | Source deb | Why |
|---|---|---|
| `l4t-r36-core` | `nvidia-l4t-core` 36.5.2-20260716114719 (sha256 `014265f2...cacfa4` per Packages.gz; pin the full value from the index at build time) | `libnvrm_{gpu,mem,host1x}`, `libnvos`, `libnvsocsys`, `libnvsciipc` (`/dev/nvgpu`, `/dev/nvmap`, `/dev/host1x-fence`) |
| `l4t-r36-cuda` | `nvidia-l4t-cuda` 36.5.2 (`88ea0b4e...ba5a`) | `libcuda.so.1` (CUDA 12.6 driver half) |
| `l4t-r36-3d-core` (CUDA subset like `l4t-3d-core` today) | `nvidia-l4t-3d-core` 36.5.2 | `libnvidia-ptxjitcompiler`, `libnvidia-nvvm`, `libnvidia-rmapi-tegra`, `libnvidia-rtcore` |
| (optional, E3b) `l4t-r36-gbm` | `nvidia-l4t-gbm` 36.5.2 | display allocator, not for E3 |
| `cuda-compat-12-9` (or `cuda-compat-12-6` from the `common` feed: `cuda-compat-12-6` 12.6.36890662-1) | CUDA redist `cuda_compat` 12.9.40580548 (<https://developer.download.nvidia.com/compute/cuda/redist/cuda_compat/linux-aarch64/cuda_compat-linux-aarch64-12.9.40580548-archive.tar.xz>, sha256 `c03fe18b...1c898` from `redistrib_12.9.1.json`) | UMD that applications pick through RUNPATH ahead of the system libcuda (jetson-nixos validated 12.6 and 12.9 on Xavier) |
| cuBLAS/cuBLASLt **12.2.5.6** Jetson | already in `xavier_os/packages/cuda` (CUDA 12.2 line) | the only Jetson cuBLAS with Volta SASS (12.6/12.9 give `ARCH_MISMATCH`, 09 A.3) |
| `l4t-firmware` (R35.6.5, existing package) | `nvidia-l4t-firmware` 35.6.5 | **GV11B firmware is taken from R35.6** (09 A.0, jetson-nixos `xavier-gv11b-firmware`): the existing `xavier_os/packages/l4t` `l4t-firmware` already installs `gv11b` + `tegra19x` into `/usr/lib/firmware` (PKGBUILD lines 154-156); nvgpu requests its blobs through `request_firmware` [INFERENCE: exact file names not checked off-board] |

Layout: R36 libs in `/usr/lib/aarch64-linux-gnu/nvidia/` (R35 uses `.../tegra/`, no collision, 09 A.1). Selection between the two userlands by `ld.so.conf.d` (`ldconfig`) written by a one-shot unit from `uname -r` (`*-xavier1-gpu` -> r36) [INFERENCE: design not tried]; the stock label keeps R35. The existing `l4t-*` units that assume the L4T kernel (`nvpmodel.service`, `nvpower.service`) stay disabled on mainline labels (E1: nvpmodel fails by design).
Device nodes/permissions: R36 udev rules from `nvidia-l4t-init` (`/dev/nvgpu/igpu0/*`, `/dev/nvmap`, `/dev/host1x-fence` group `video`); the user is in `video`. `/dev/nvidiactl`+`/dev/nvidia0` are only needed if X2 says libcuda wants them (section 9) and come from the NVRM `nvidia.ko` + `jetson-xavier-device-nodes`-style mknod unit (major 195, minors 255/0, jetson-nixos `pkgs/device-nodes.nix`).

## 6. Boot and load ladder (each step stops at the first unexpected result; nothing is retried without Main)

Step 0 (Ubuntu, off the critical path): `stage_mainline_e3.sh status|stage`, `apply_extlinux_label.sh add --target mainline-l3 --dry-run` then real, pre-snapshot as E1 section 5. Serial capture armed (`e1_serial.sh start e3`).
Step 1: warm reboot, menu digit for L3. Expected (same as E1 plus the new kernel): `Linux version 6.18.63-xavier1-gpu`, `Machine model: NVIDIA Jetson AGX Xavier Developer Kit`, console on ttyTCU0 ~1.1 s, `tegra-xusb` firmware timestamp, root mounted, login ~45 s. Same hang thresholds as E1 (no `Linux version` 90 s after the key, no login 180 s after the banner = stop, ask Main for a cold power-cycle). This step alone **boots an unproven image**: if it fails here the cause is the image/DTB, not the GPU stack. Log lines to compare with E1: `dmesg -l err,warn` (EQOS decode error, CQE recovery are the known ones), `lsmod` empty of nv*, `/proc/cmdline`.
Step 2 (load the display-less base, in this order; check `dmesg -w` on serial after every line):
```
sudo modprobe -v host1x            # OOT host1x (module alias of nvidia,tegra194-host1x), brings nothing else
sudo modprobe -v host1x-fence host1x-nvhost
sudo modprobe -v nvmap             # pulls nvsciipc; needs DT node nvidia,carveouts-t19x
sudo modprobe -v nvgpu             # pulls mc-utils; softdep governor_pod_scaling; module param: devfreq_timer=delayed (jetson-nixos)
```
jetson-nixos' boot-time order is `nvmap host1x host1x-nvhost host1x-fence nvgpu nvidia` with `options nvgpu devfreq_timer=delayed` (`modules/xavier.nix`); the manual order above equals it with `nvidia` last. **Do not load `nvidia` in this step.**
Step 3 (what must now exist): `ls -l /dev/nvmap /dev/host1x-fence /dev/nvgpu/igpu0/{ctrl,as,tsg,channel}` (names per R36 udev rules), `/sys/class/devfreq/17000000.gpu` (cat `cur_freq`, `available_frequencies`), `lsmod | grep -E 'nvgpu|nvmap|host1x'`, `cat /sys/kernel/debug/...` is optional.
Step 4 (userspace): `ldconfig -p | grep -E 'libcuda|libnvrm'` must show only `.../nvidia/` paths (R36); then the tests of section 8 in order: deviceQuery, vectorAdd, SGEMM, llama-bench. Stop at the first failure and collect (section 7).
Step 5 (rollback): `sudo systemctl reboot` (warm), no key pressed -> Ubuntu. Verify `RootfsStatusSlotA` 00000000, `/boot/Image`/`/boot/initrd` hashes as in E1 section 7.4. The L3 label stays (not DEFAULT).

## 7. Expected kernel log and what to collect

[INFERENCE] (nvgpu/nvmap print different strings per version; these are the events, not literal text; none was observed on mainline):
* `host1x`: `host1x 13e00000.host1x: ...` probe ok, `/dev/host1x-fence` (class `host1x-fence`), no `Failed to get ...clock/reset` (BPMP clocks/resets/powergates are mainline, built in).
* `nvmap`: carveout/`nvmap` init from `nvidia,carveouts-t19x`, `/dev/nvmap`; the CMA region must exist (`cma: Reserved 256 MiB`, `dmesg | grep -i cma` at boot); warnings about missing heaps are tolerated if `/dev/nvmap` appears.
* `nvgpu`: probe of `17000000.gpu` (compatible `nvidia,gv11b`), firmware loads (`gv11b/...`), GPU power-up through BPMP (`pg`/`gpcclk`), devfreq registration, then `/dev/nvgpu/igpu0/*`. A clean probe has no `Oops`, no `Call trace`, no `bpmp ... timed out`, no `nvgpu: ... failed`.
Collect (after every load step and at the end, kept on build-host/Mac, not committed unless small): `dmesg` full, `journalctl -b`, `lsmod`, `modinfo -F srcversion` of the 5 modules, `ls -lR /dev/nvgpu /dev/nvmap /dev/host1x-fence`, `cat /proc/devices | grep -E 'nvmap|nvgpu|host1x'`, `cat /sys/kernel/debug/clk/clk_summary | grep -iE 'gpc|nafll|pll'` (debugfs is on), `/sys/class/devfreq/*/`, `tegrastats` is NOT available on mainline (no `/sys/devices/...` L4T nodes), `uname -r`, `/proc/config.gz` diff vs the build config.

## 8. Pass criteria

| Level | Criterion |
|---|---|
| L3-a (load) | steps 2-3 complete, `lsmod` shows `nvgpu nvmap host1x host1x_nvhost host1x_fence nvsciipc mc_utils`, no taint other than `O` (out-of-tree, signed so no `E`), no Oops/WARN in `dmesg` since the load |
| L3-b (deviceQuery) | CUDA samples `deviceQuery` (cuda-compat 12.x UMD on R36.5.2 libs): prints `Detected 1 CUDA Capable device(s)`, `Device 0: "Xavier"`, `CUDA Capability Major/Minor version number: 7.2`, SMs 8, `Result = PASS`; mapped libs checked with `LD_DEBUG=libs` or `/proc/<pid>/maps`: libcuda from `nvidia/` or from compat, **not** the R35 `tegra/` copy |
| L3-c (compute) | vectorAdd `Test PASSED`; 32x32 SGEMM, all 1024 results correct with `CUDA_DISABLE_PTX_JIT=1` and cuBLAS 12.2.5.6 (jetson-nixos table: 12.6.4.1/12.9.1.4 fail with `ARCH_MISMATCH`, the path must show 12.2.5.6); `dmesg` has no new MMU/GPU fault lines after the runs |
| L3-d (performance, optional same boot) | `llama-bench` Qwen3-8B tg128: stock-kernel baseline 9.07 tok/s; **abort/fix if < 8.2 tok/s** (09 section 8); record the EMC rate (E1: 1600 MHz, no scaling; pin 2133 MHz as E2) and cpufreq so the comparison is fair |
| not required in E3 | display, `nvidia.ko`, containers, `nvbootctrl dump-slots-info` (unusable under `efi=noruntime`, E1 7.3) |

## 9. If it fails: decision tree

| Observation | Meaning (hypothesis) | Next action |
|---|---|---|
| Step 1 does not boot (L3 only) | new image/DTB, not the GPU stack | cold power-cycle (Main), serial capture; compare with E1 by `diff` of dmesg; `FDT`/size: gpu DTB is 193,950 B padded [MEASURED] |
| `modprobe host1x` fails: `Unknown symbol` / `Key was rejected by service` | wrong kernel (E1 image/modules) or unsigned module (`MODULE_SIG_FORCE=y`) | `uname -r` must be `-xavier1-gpu`; `modinfo -F signer` = `Xavier mainline module signing`; never `insmod` a rebuilt module without signing it (key is on build-host only) |
| `host1x` loads but no probe / `-EPROBE_DEFER` | missing supplier (BPMP clock/reset/powergate) or IOMMU context bus | `dmesg | grep -iE 'host1x|defer'`, `cat /sys/kernel/debug/devices_deferred`; check `CONFIG_TEGRA_HOST1X_CONTEXT_BUS=y` and symbol `host1x_context_device_bus_type` in `/proc/kallsyms` |
| `nvmap` loads, no `/dev/nvmap` | DT node absent: wrong DTB (E1's) | `ls /proc/device-tree/ | grep -i nvmap`, `cat /proc/device-tree/chosen/...` ; fix the FDT line |
| `nvgpu` probe fails with firmware errors | `gv11b` blobs missing in `/usr/lib/firmware` of the key | install R35.6 `l4t-firmware`; `dmesg | grep -i firmware` |
| `nvgpu` probe oopses / hangs the board | real driver/DT bug (the first time this stack runs on this DTB) | cold power-cycle; keep the oops; test with `devfreq_timer=delayed`, then with `nvgpu.debug...`; compare the DT `gpu@17000000` node (clocks/resets/power-domains/iommus/interrupts) between mainline `tegra194.dtsi` (6.18.63-gpu tree) and NVIDIA's downstream DTB the stock kernel uses (`/proc/device-tree` on Ubuntu: **read-only comparison, allowed**) [INFERENCE: the likeliest source of probe failures is DT property names the OOT driver expects (`nvidia,...` properties) that mainline's node lacks] |
| `/dev/nvgpu/igpu0/*` exist, `deviceQuery` says `no CUDA-capable device`/`cudaErrorInitializationError` | userspace/UMD mismatch or missing device nodes/permissions | `strace -f -e trace=openat,ioctl` (what is opened, first failing `ioctl`: compare with doc 13's ioctl list of 41 requests), `LD_DEBUG=libs`, `id` (video group); check R36 udev rules applied; then X2 |
| deviceQuery passes, SGEMM `ARCH_MISMATCH` | wrong cuBLAS on the path | `ldd`/`LD_DEBUG=libs`: must be 12.2.5.6 |
| 36.5.2 libs fail inside libcuda, kernel side clean | UMD/KMD pairing | try 36.4 userspace (Armbian's pairing) before giving up (09 A.7) |

## 10. X2: does libcuda need `nvidia.ko` (the NVRM-only module)?

Goal: settle 09 A.2 (P ~55-65% that plain host CUDA runs without it). Same boot as E3 (modules load by hand, so no extra reboot).
1. **X2a (without)**: steps 1-4 as above with `nvidia` never loaded and no `/dev/nvidiactl`: run `strace -f -ttt -e trace=openat,ioctl,access -s0 deviceQuery 2>&1 | tee x2a.txt`. Pass = L3-b/L3-c as written. Record whether `/dev/nvidiactl`, `/dev/nvidia0`, `/dev/nvidia-uvm` are opened and whether `ENOENT` on them is tolerated (R35.6.5 libcuda contains those strings and works without the module, 09 A.2).
2. If X2a fails with an open/ioctl error on `/dev/nvidiactl`: **X2b (with)**: `sudo modprobe -v nvidia` (module alias `of:...nvidia,tegra194-nvrm` matches the DT node of cybrix-0005; `char-major-195-*`), then create the nodes as jetson-nixos does (`mknod -m 0660 /dev/nvidiactl c 195 255; mknod -m 0660 /dev/nvidia0 c 195 0; chown root:video`; the major is read from `/proc/devices` entry `nvidia-frontend`, must be 195). Repeat deviceQuery. Collect `dmesg` from the `nvidia` load: the NVRM-only path is 9 T194 patches (cybrix-0006..0015, MANIFEST 5b); a probe error mentioning `NVRM`/`RmInitAdapter` is the evidence for "nvidia.ko path broken on T194".
3. Decision: X2a pass -> drop `nvidia.ko` from the default set (saves the 1-3 pd of nvdisplay drift on 7.x; compute set shrinks to 11 modules); X2a fail + X2b pass -> keep it, `nvidia` goes into `modules-load.d` after `nvgpu`, node-creation unit shipped; both fail -> kernel side is not the cause: go to the table in section 9, UMD row.
Note for 7.3: `nvidia.ko` builds on 7.3.4 only with patch 0006; if X2a passes the whole 6.19/7.x nvdisplay drift is irrelevant for CUDA.

## 11. Risks and mitigations

| Risk | Mitigation |
|---|---|
| Retry counter (E1 7.6): 2 starts per cycle, `verify` resets it via `/dev/mem` [INFERENCE: not observed] | cold power-cycle between independent tests; never loop reboots; Ubuntu verify after rollback |
| First nvgpu probe on mainline hangs the whole board (no watchdog after ExitBootServices) | load by hand over serial/ssh, one module at a time; dmesg follow on serial; cold power-cycle plan from Main |
| GPU power rail / BPMP mrq timeouts leave the SoC in a bad state until cold boot | cold power-cycle after any failed probe before the next attempt |
| Module signing: modules rebuilt elsewhere do not load | all OOT modules were built and signed with the same key in the same run; `MODULE_SIG_FORCE=0` or `module.sig_enforce=0` only for debugging (needs a rebuild/cmdline, documented in README) |
| ABI drift between the Image on APP and modules on the key (same release string) | releases differ per profile; stage script pins sha256 of the three tarballs and refuses mixed sets; `uname -r` check in step 2 |
| Userspace licence | private repack, never in git (section 5) |
| EMC 1600 MHz/no scaling lowers the llama-bench number | pin as in E2 before L3-d; compare with the Ubuntu number at the same EMC if < 8.2 |

## 12. Off-board work list before the GO (owner: Main to assign)

1. `l4t-r36` PKGBUILDs (+ sha256 pins from `Packages.gz` of the day) and a built, private repo/tarball; CUDA 12.2 samples/llama.cpp binaries already on the key.
2. `stage_mainline_e3.sh`, `apply_extlinux_label.sh --target mainline-l3`, fixture tests (loop-device key, as `test_e2_fixture.sh`).
3. Decide with Main whether the key's `modules-load.d` for L3 is empty (this plan) and who writes the final list after X2.
4. Optional, cheap: a DT diff note (mainline gpu/host1x nodes vs NVIDIA's downstream) from the Ubuntu `/proc/device-tree` (read-only) to pre-empt probe failures.
5. Optional: 7.3.4 gpu artifacts (compute set builds there too, `MANIFEST.md` 5c) as a second kernel after 6.18 proves the stack.
