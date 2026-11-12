# 24 - Display + CUDA on one mainline kernel (E4: OOT tegra-drm on the OOT host1x, `arch-mainline-L4`)

Author: DisplayCuda. Date 2026-11-12. Status: **Phase 1 (off-board) and Phase 2 first boot done: the combined stack works on the first L4 boot** (the board stays on that boot for the OmarchyFull sweep; the rollback to `primary` and its validation are done by OmarchyFull, so they are not recorded here).
Inputs: AGENTS.md 0.0.1, 09 (+Addendum A), 15 (E2: HDMI on the in-tree stack), 16, 21 (E3/E3b), 22 (firmware ELOOP), 23 (`/dev/nvhost-ctrl`), ADRs 0008-0012.
Tags: [MEASURED] = observed on a file/binary/build/fixture in this session, [INFERENCE] = not observed (only the board can show it).

## 1. Verdict

* **E4 PASSED on the first boot of `arch-mainline-L4` (kernel `6.18.63-xavier1-gpu`, no kernel rebuild): HDMI/DRM, a running Omarchy/Hyprland session and CUDA on one kernel.** Stack loaded by hand over ssh (`GPU_AUTOLOAD=no`): the OOT `tegra-drm` binds on the OOT host1x at `skip_engines=0` (every engine; the fallback levels were not needed), `/dev/dri/card0` + `renderD128` with driver `tegra` 1.0.99, `fb0` `tegradrmfb`, HDMI-A-1 modeset, Hyprland 0.57.2 on `card0` with the omarchy shell (bar, dock, background layers; screenshot 1024x768, 141856 colours, sd 0.175). The TV was **off** for the whole session, so the connector was forced with `video=HDMI-A-1:e` (test only; mode 1024x768, no EDID): a real EDID mode on a powered TV is still untested.
* **Backend question of report 23 answered by measurement: both libnvrm_host1x backends work with CUDA.** With a world-openable render node the library takes the DRM backend (strace: `open(/dev/dri/renderD128)`, `DRM_IOCTL_VERSION`, `/dev/host1x-fence` + `CREATE_POLLFD`; no `/dev/nvhost-ctrl`): deviceQuery sm_72, vector add and cuBLAS SGEMM PASS as root **and** as `user` (the `user` DRM-backend proof is in `24-evidence/e4-collect_drm2.txt`), and llama-bench Qwen3-8B Q4_K_M `-fa 1` (run as root, so on the DRM backend) reaches **pp512 149.25 / tg128 8.68** with the GPU cap in effect (98.7% / 95.7% of the stock 15W figures 151.22 / 9.07; thresholds 143.7 / 8.62). With the render node root-only (`xavier-nvrm-backend nvhost`) a user process falls back to `/dev/nvhost-ctrl` (strace: `open(renderD128) = EACCES`, then `/dev/nvhost-ctrl`) and also passes the sanity run (`e4-collect_nvhost.txt`; root keeps using the DRM backend, section 3.4). The default stays the DRM backend; no hiding is needed.
* **GPU cap works as designed**: the udev rule started `xavier-gpu-cap` at the devfreq `add` of `17000000.gpu` during the first CUDA open (`max_freq 1377000000 -> 675750000, min_freq 114750000 -> 318750000`, governor `nvhost_podgov`, cur 318750000 after the cap); EMC 1331.2 MHz (E2 pin), GPU temperature about 43 C, 0 oops/BUG lines, taint 4096 (OOT signed modules).
* **Two defects found on the board and fixed in the repo** (both in `stage_mainline_e4.sh`/`e4_collect.sh`, see section 6.2): `xavier-nvrm-backend drm` must re-apply the udev rules with `--action=add` (a `change` event leaves the node `root:root 0600`), and the collector's cap check must wait for the first GPU open.
* **Not yet done / open**: the second boot with `GPU_AUTOLOAD=yes` (the unit is staged and gated; the manual load is exactly what the unit runs), the TV powered on at its real EDID mode, `OWE_HWDEC=no` re-test (libmpv/owe-render loads libcuda: OmarchyFull), and the `xavier_os/validate` `mainline-l4` profile (not written: Main's last instruction was to stay up and hand over; the board facts for it are in section 6).
* **Phase 1 results** (before the board): the OOT display set (`...-oot-modules-display-...tar.zst`, sha256 `48dd6e34...a509`, 14 modules, 0 build errors, signed, `depmod -e -E` 0 messages), patches 0300 `skip_engines` and 0301 rate-table guard (defensive: neither was needed on the board), `xavier-userland-select` 1.1.0, `stage_mainline_e4.sh`, `e4_collect.sh`, `apply_extlinux_label.sh --target mainline-l4`, `test_e4_fixture.sh` (172/172 on build-host; E3 fixture 157/157, E2 fixture 75/75).

## 2. What exists (artifacts and sha256)

| item | where | sha256 |
|---|---|---|
| kernel Image `6.18.63-xavier1-gpu` (reused from E3; the config differs only in `CONFIG_LOCALVERSION`) | boot tarball `xavier-mainline-gpu-boot-6.18.63-xavier1-gpu.tar.zst` | tarball `a61151e8...ac86`, Image `7c7ab4aa...3166`, padded DTB `5d730ef7...05b8` |
| kernel modules | `xavier-mainline-gpu-modules-6.18.63-xavier1-gpu.tar.zst` | `c9b94d6a...ea3e` |
| **OOT display set** (new) | `~/xavier-build/DisplayCuda/work/out/6.18.63-gpu/xavier-mainline-gpu-oot-modules-display-6.18.63-xavier1-gpu.tar.zst` (build-host) | `48dd6e34e39a55f02bb2eaad14af8ba08d8ad4c6c099e02fef4818fb76dda509` (2046406 B); merged `modules.dep` `0523b787...236b8` |
| `xavier-userland-select` 1.1.0-1 (new; GPU cap) | `~/xavier-build/DisplayCuda/xb/repo/` (build-host) | `0e7a905224f98ba3b2eb72019905f2e8d57ac291144bef25588b72cb36fb4ab1` |
| R36.5.2 packages core/cuda/3d-core/runtime, cuda-compat-12-6/12-9 | `~/xavier-build/e3prep/xb/repo/` (unchanged from E3) | pins in `stage_mainline_e4.sh` |
| OOT patches | `kernel-mainline/patches/oot/0300-...`, `0301-...` (+ README section, MANIFEST 5d, `results/oot-6.18.63-gpu-display/`) | - |

Why no kernel rebuild [MEASURED: `config-6.18.63-xavier1-gpu`]: it already has `DRM=y`, `DRM_KMS_HELPER=y`, `DRM_DISPLAY_HELPER=m`, `DRM_DISPLAY_DP_AUX_BUS=m`, `CEC_CORE=m`, `DRM_FBDEV_EMULATION=y`, `FRAMEBUFFER_CONSOLE=y`, `SND_HDA_TEGRA=m`, `DEVFREQ_GOV_USERSPACE=y`, CMA 256 MiB; only the in-tree `DRM_TEGRA`/`TEGRA_HOST1X` are off, which is the point (the OOT host1x must own the hardware). The display DT (display-hub, dpaux, sor0/1/2, hda, HDMI ddc/hpd/supply) is in the E1 DTB = the E3 DTB (report 15). Display set = compute set (with `host1x-nvhost` carrying 0200) + `tegra-drm.ko` (730220 B; depends `drm_display_helper,host1x,cec,drm_dp_aux_bus,nvhwpm`, softdep `pre: tegra_wmark`) + `tegra_wmark.ko`.

## 3. The libnvrm_host1x backend question (E3 risk, report 23 section 9)

### 3.1 Selection rule [MEASURED: disassembly of R36.5.2 `libnvrm_host1x.so`; `strings` over all R36 libs: only this library names `/dev/dri`]

Probe at 0x8ec0: `opendir("/dev/dri")`; for each entry starting with `render`: `open(O_RDWR|O_CLOEXEC)`, `DRM_IOCTL_VERSION` (`0xc0406400`, name length 6), `strcmp(name, "tegra")`. Match: DRM backend (mode 2); otherwise (no directory, no node, `open` fails, other driver name): NvHost backend (mode 1, `/dev/nvhost-ctrl`). The mode is cached for the process lifetime. No environment variable, chip id or sysfs file takes part. Consequence: the choice of backend is entirely "can this process open a render node whose driver is `tegra`".

### 3.2 DRM-mode ioctls vs the OOT tegra-drm/host1x-fence uapi [MEASURED: probe program compiled against the OOT headers, compared with the `movk`-built request codes of the library]

| request (library) | code | OOT uapi | equal |
|---|---|---|---|
| `DRM_TEGRA_CHANNEL_OPEN` | `0xc0186450` | `DRM_IOCTL_TEGRA_CHANNEL_OPEN` | yes |
| `..._CHANNEL_CLOSE` / `MAP` / `UNMAP` / `SUBMIT` | `0xc0086451` / `0xc0106452` / `0xc0086453` / `0xc0486454` | same names | yes |
| `..._SYNCPOINT_ALLOCATE` / `FREE` / `WAIT` | `0xc0086460` / `0xc0086461` / `0xc0206462` | same names | yes |
| host1x-fence `CREATE_FENCE` / `FENCE_EXTRACT` / `CREATE_POLLFD` / `TRIGGER_POLLFD` | `0xc0105802` / `0xc0185805` / `0xc0085810` / `0xc0105811` | OOT `host1x-fence` | yes |
| `DRM_IOCTL_PRIME_FD_TO_HANDLE` / `GEM_CLOSE` | `0xc00c642e` / `0x40086409` | core DRM | yes |

The CUDA path touches only `NvRmHost1xOpen/Close/GetDefaultOpenAttrs/WaiterAllocate/WaiterFree/SyncpointWait` (through `libnvrm_sync` and `libnvrm_stream`). In DRM mode the wait is `sub_ae64`: `DRM_TEGRA_SYNCPOINT_WAIT` (`0xc0206462`) plus `/dev/host1x-fence`. OOT source [MEASURED, `nvidia-oot/drivers/gpu/drm/tegra/uapi.c`]: `tegra_drm_ioctl_syncpoint_wait` rejects non-zero padding, resolves the id with `host1x_syncpt_get_by_id_noref(host1x, args->id)` (no ownership test, so it works for syncpoints that nvgpu allocated), then `host1x_syncpt_wait_ts`; `DRM_RENDER_ALLOW` is set on the Tegra ioctls and `DRIVER_RENDER` in `driver_features`; the driver name is `tegra` (`DRIVER_NAME`). `/dev/host1x-fence` has devnode mode 0666 (OOT `host1x-fence/dev.c`), so no udev rule is needed there.

### 3.3 Precedent

Report 09: on Orin without an OOT render node `cuInit` returns 801 (forum 370627); the Talos 6.18.24 + OE4T OOT stack reaches 97% of JetPack with `tegra-drm` built from the same OOT tree; Cybrix patch 0005: "On Xavier, nvidia.ko serves as NVRM only; display is handled by tegra-drm.ko". NVIDIA's own R36 stack on Orin takes the DRM path.

### 3.4 Decision matrix (which backend CUDA uses, how to change it)

| option | mechanism | cost / risk | decision |
|---|---|---|---|
| **A. DRM backend (default)**: render node visible, ordinary udev (`root:render 0666` + logind ACL) | nothing to do | needs the OOT `tegra-drm` to bind (`skip_engines` level whatever works); DRM syncpoint wait is bit-compatible but untested with nvgpu [INFERENCE] | **default**, tested first on the board only if the nvhost path already passed (order, section 6) |
| **B. NvHost backend**: render node root-only, no `uaccess` | `xavier-nvrm-backend nvhost` = `/etc/udev/rules.d/71-xavier-nvrm-backend.rules` (`SUBSYSTEM=="drm", KERNEL=="renderD*", GROUP="root", MODE="0600", TAG-="uaccess"`), `udevadm trigger`; revert with `xavier-nvrm-backend drm` | the user session also loses the render node: harmless with llvmpipe/`kms_swrast` and Wayland shm (compositor keeps `/dev/dri/card*`); proven path of E3b (patch 0200) | **fallback switch**; also the answer if A hangs or returns 801 |
| C. unshare/bind-mount `/dev/dri` per CUDA process | wrapper | invasive, every CUDA user needs the wrapper | rejected |
| D. drop `DRIVER_RENDER` in tegra-drm | patch | removes the render node for everybody; deviates from NVIDIA's own R36 behaviour | rejected |
| E. module parameter to disable the render node | patch | same as D, more code | rejected |

Caveat of option B [MEASURED: `xavier-nvrm-backend status` logic and the permission model; INFERENCE: not run on the board]: the rule makes the render node `root:root 0600`, and root bypasses file permissions, so a CUDA process **run as root still picks the DRM backend** whenever a `tegra` render node exists. The rule therefore switches only the processes of ordinary users (the user's CUDA/llama jobs, which is the goal); it cannot force the NvHost backend for root. Phase 2 runs the nvhost-backend proof as `user` with strace showing which node was opened (`e4_collect.sh --cuda` does that); `xavier-nvrm-backend status` prints the prediction for the calling user.

## 4. OOT tegra-drm on T194: what could go wrong (and what the patches do)

[MEASURED: source of the OE4T tree; INFERENCE for run time behaviour]

* The `host1x` device of `tegra-drm` registers only after **every** client the DT lists has registered. The DTB lists `nvdec@15140000`, `nvdec@15480000`, `vic@15340000`, `nvjpg@15380000`, `nvenc@154c0000`, `nvenc@15a80000`; the OOT driver additionally has NVENC, NVJPG, OFA and a virtual engine (not in-tree), and VIC/NVDEC probe code that the in-tree driver does not have: `clk_set_rate(ULONG_MAX)`, `devm_of_icc_get`, devfreq with the `tegra_wmark` governor, `host1x_actmon_register`. One engine that fails to probe hides `/dev/dri` entirely, silently.
* The engines build an OPP table with `while (rate <= max_rate) { dev_pm_opp_add(...); rate += margin; }` from three `clk_round_rate()` values; a negative errno (huge unsigned) or `margin == 0` never terminates. **0301** rejects those with `-EINVAL`; **0300** adds the read-only parameter `skip_engines` (0 all, 1 without NVENC/NVJPG/OFA/virtual engine, 2 display only).
* `tegra_drm` returns `-ENODEV` under `nomodeset` (`drm_firmware_drivers_only`): not on our cmdline. Without an IOMMU the display allocates contiguous `dma_alloc_wc` memory from CMA: the L4 cmdline has `cma=512M`.
* The OOT display code differs from the in-tree one only by conftest shims (E2 proved the in-tree path on the same DTB: HDMI 4K/1080p).
* Not touched: the `nvidia-drm`/`nvidia-modeset` modules (the display engine of T194 is driven by `tegra-drm` as in Cybrix's design; `nvidia.ko` stays NVRM-only).

## 5. The pieces (what each file does)

| file | what |
|---|---|
| `kernel-mainline/patches/oot/0300-...`, `0301-...`, `series` | the two patches above (zero fuzz; `README.md` section, MANIFEST 5d) |
| `kernel-mainline/container-build.sh`, `build.sh` | `OOT_DISPLAY=1`: `ootpackage` also writes the display tarball (merged `modules.*`, ABI check) |
| `packages/l4t-r36/xavier-userland-select/` | 1.1.0: `xavier-gpu-cap` (+ unit, udev rule, `gpu-cap.conf`) |
| `scripts/usb/stage_mainline_e4.sh` | stage/unstage the boot files + kernel modules + display set; `pkgs`/`unpkgs` (R36 userland incl. select 1.1.0); `config`/`unconfig` (loader `xavier-gpu-load`, unit, `/etc/xavier/gpu.conf`, `xavier-nvrm-backend`); `autoload on|off`, `display on|off`; takes over an E3 overlay (removes the E3 headless sddm drop-in: L4 keeps the display manager) |
| `xavier-gpu-load` (E4 loader) | GPU stack (host1x, host1x-fence, host1x-nvhost, nvmap, nvgpu `devfreq_timer=delayed`) with `firmware_class.path=/usr/lib/firmware`, then `tegra_wmark` + `tegra-drm`; waits `GPU_DRM_WAIT` s for `/dev/dri/renderD*`; unload and retry with `skip_engines=1`, then `2` (`GPU_DRM_LEVELS`); exit 3 when no level binds (CUDA still works through `/dev/nvhost-ctrl`) |
| `scripts/usb/apply_extlinux_label.sh --target mainline-l4` | `arch-mainline-L4`: L3 cmdline + `tegra_drm` in `modprobe.blacklist` (no autoload before the loader) + `cma=512M`; `efi=noruntime`, `firmware_class.path=/usr/lib/firmware`, console `tty0` + `ttyTCU0`; same Image/DTB/module dir as L3 |
| `scripts/usb/e4_collect.sh` | read-only evidence: DRM nodes, a python3 `DRM_IOCTL_VERSION` probe like libnvrm_host1x's, HDMI connector status/modes, cap status, oops count; `--cuda [--bench]` adds the strace backend proof (taken as root **and** as the video user, because root opens a render node whatever its mode) and runs `e3_collect.sh --cuda [--bench]`; `--backend drm|nvhost` switches temporarily |
| `scripts/usb/test_e4_fixture.sh` | 172 checks (loader with stubs and fallback levels, backend helper, label L4 incl. L1-L3 byte-identical, GPU cap test, loop-mounted stage/config/unstage round trips with the real tarballs incl. E3 take-over, e2fsck) |

L3 and L4 share one kernel release and one module directory: the display module directory makes L3's autoload load `tegra-drm`, so only one of the two is staged at a time; L4 is the target, L3 comes back only as the fallback.

## 6. Phase 2 procedure (board; only after Main's `BOARD: yours`)

Boot budget: three attempts (L4 manual load, L4 autoload, primary rollback); one boot per label iteration; `primary` stays DEFAULT; E1b untouched.

1. Copy `xavier-mainline-gpu-boot-...`, `-modules-...`, `-oot-modules-display-...`, the five R36/select packages and the scripts (`stage_mainline_e4.sh`, `e4_collect.sh`, `e3_collect.sh`, `apply_extlinux_label.sh`) to `/tmp/e4` on the board (`/tmp` is a tmpfs: it is gone after a reboot); `stage_mainline_e4.sh stage|pkgs|config` (`--dry-run` first); `apply_extlinux_label.sh add --target mainline-l4 --partuuid a0000000-0000-4000-8000-000000000012` (the NVMe `APP`; `9d816ae7-...` is the USB key; `--dry-run` first; a second `add` is a no-op).
2. One boot of `arch-mainline-L4` via `e1_serial.sh` (menu digit 4 or 5 depending on whether L3 is staged; `apply_extlinux_label.sh status` prints it). No ssh within ~10 min: stop, save the serial log, ask for a cold power cycle (primary recovers).
3. `sudo /usr/local/sbin/xavier-gpu-load load` by hand; `e4_collect.sh` (DRM nodes, `tegra-drm-level`, HDMI connector); the cap status; `dmesg` of tegra-drm/host1x.
4. CUDA with the NvHost backend first (`xavier-nvrm-backend nvhost`; the proven path), `e4_collect.sh --cuda --bench`: deviceQuery, vector add, SGEMM, llama-bench against the 15W figures from the stock board (pp512 151.22 / tg128 9.07: pass at >= 95%, i.e. pp >= 143.7, tg >= 8.62), temperature, GPU/EMC clocks. Then `xavier-nvrm-backend drm` and the same, with strace showing `/dev/dri/renderD*` and `/dev/host1x-fence` instead of `/dev/nvhost-ctrl`.
5. Hyprland by hand with `scripts/omarchy/run_hyprland_manual.sh` (1080p, CPU rendering) and `capture_desktop_evidence.sh`.
6. Fix what breaks in the repo; if the second boot is needed (`GPU_AUTOLOAD=yes` proof), use it for that only.
7. Add a `mainline-l4` profile row to `xavier_os/validate`, run `mainline-l3`/`mainline-l4`; roll back to `primary` (slot A `00000000`, `nvbootctrl verify`, `run_on_board.sh --profile primary`); unstage.

Pass criteria for the headline: `/dev/dri/renderD*` with driver `tegra`, HDMI connector connected and a mode set, deviceQuery sm_72 + SGEMM + llama-bench >= 95% of 15W with the cap, Hyprland session on the TV, desktop and CUDA at the same time.

### 6.1 What happened on the board (2026-11-12, one boot of `arch-mainline-L4`)

| step | result |
|---|---|
| stage / pkgs / config on `primary` (nothing booted yet) | `stage` (Image, DTB, merged module tree, merged `modules.dep` `0523b787...`), `pkgs` (R36 core/cuda/3d-core/runtime + select 1.1.0; the selector picks r35 on `primary`, r36 on `*-gpu`), `config` (loader, backend helper, `/etc/xavier/gpu.conf`, unit enabled); label added with `--extra-args video=HDMI-A-1:e` (the TV was off; see 6.2) |
| boot (`e1_serial.sh pick 4`, one warm reboot from `primary`, serial log `e4-boot1-20261112T170949Z.log` on build-host) | kernel `6.18.63-xavier1-gpu` up, ssh alive, `xavier-gpu-load` loaded nothing (AUTOLOAD=no) |
| `xavier-gpu-load gpu` | host1x, host1x-fence, host1x-nvhost, nvmap (+nvsciipc), nvgpu (+governor_pod_scaling) loaded (dmesg t=85 s); `/dev/nvhost-ctrl`, `/dev/nvmap`, `/dev/nvgpu/igpu0/*` present |
| `xavier-gpu-load display` | `tegra-drm` at **level 0** (`skip_engines=0`): `failed to register host1x actmon: -19` for vic, nvdec x2, nvenc x2, nvjpg (non-fatal), `[drm] forcing HDMI-A-1 connector on`, `Initialized tegra 1.0.99 for drm on minor 0`, `fb0: tegradrmfb` (t=90 s); `/dev/dri/card0`, `renderD128`, `by-path/platform-13e00000.host1x-{card,render}` |
| Hyprland | SDDM autologin (`sddm` 450, `sddm-helper` 644 -> `uwsm start ... Hyprland`) started Hyprland 0.57.2 (pid 769) and quickshell (pid 845) for `user` on `HDMI-A-1` 1024x768@60, aquamarine `drm` backend, layers background/bar/dock/notifications (`e4-desktop_l4.txt`); screenshot `e4-desktop-l4.png` 141856 colours. `run_hyprland_manual.sh` was not needed. |
| `e4_collect.sh` (before CUDA) | L4-a..d PASS (kernel, cmdline, tegra_drm level 0, render node driver `tegra` 1.0.99, HDMI-A-1 enabled 1024x768, nodes incl. nvhost-ctrl + host1x-fence), L4-f 0 oops, taint 4096; L4-e (cap) FAILed only because the devfreq node did not exist yet (fixed, 6.2) |
| CUDA, both backends, root and `user` | see section 1; `nvhost_ctrl_test -v` 14 PASS / 0 FAIL |
| GPU cap | `xavier-gpu-cap[3398]: max_freq 1377000000 -> 675750000, min_freq 114750000 -> 318750000` at 17:12:17, governor `nvhost_podgov`, started by the udev rule at the devfreq add of the first CUDA open |

Evidence files: `24-evidence/e4-collect1.txt` (display only, before CUDA), `e4-collect_nvhost.txt` (nvhost backend run incl. the e3 checks), `e4-collect_drm.txt` (llama-bench), `e4-collect_drm2.txt` (DRM backend as root and `user`, cap after CUDA), `e4-desktop_l4.txt` + `e4-desktop-l4.png` (`capture_desktop_evidence.sh`), `e4-dmesg-boot1.txt` (whole dmesg).

### 6.2 Defects found, and what was fixed

* `xavier-nvrm-backend drm` (rule removed + `udevadm trigger --action=change`) left `renderD128` `root:root 0600`: **a change event does not re-apply the owner/mode of an existing node**; `--action=add` does (measured). Fixed in `stage_mainline_e4.sh` (helper re-deployed with `config --replace`).
* `e4_collect.sh`: the L4-e cap check ran before the first GPU open (devfreq node absent) and FAILed: now INFO there and re-checked after the CUDA runs; the strace ioctl counters now match strace's `_IOC(dir, type, nr, size)` decoding (the earlier hex patterns counted 0).
* TV: **off for the whole session**: the connector is only `connected` because of `video=HDMI-A-1:e` on the L4 cmdline (1024x768 fallback modes without EDID). The label on the board still carries that argument; replace it when the TV is on (`apply_extlinux_label.sh remove --target mainline-l4`, then `add` without `--extra-args`).

### 6.3 Other work done for Main/OmarchyFull in the same task

* `omarchy-jetson-boot verify` no longer fails on the xavier mainline labels (`LINUX` under `/boot/omarchy/mainline-*/` need no `${cbootargs}`; other entries still do): `packages/omarchy/omarchy-jetson-platform/omarchy-jetson-boot`, `boot-fixture-test.sh` 61/61 (2 new checks), package `omarchy-jetson-platform` **0.1.0-2** built on build-host (`~/xavier-build/DisplayCuda/xb/repo/`, sha256 `282ba03aca4b9fc98774bbfad0e8d01af5e04744321e41b05ce75cd0455d9bd1`; **not installed on the board**; the locks `xavier_os/lock/omarchy-desktop-pkglist.txt` and the omarchy README still say 0.1.0-1).
* Kernel fragment additions for the NEXT kernel build only (not built, not in any kernel): `CONFIG_NETFILTER_XT_TARGET_MASQUERADE=m`, `CONFIG_NETFILTER_XT_MATCH_COMMENT=m` (Docker) and `CONFIG_ZRAM_BACKEND_ZSTD=y` in `fragments/20-systemd-arch.config`.

## 7. Fallback if the combined stack fails

Record the exact failure (dmesg, which `skip_engines` level, which ioctl). Then the two-label arrangement of the pre-E4 state stays available: L2 (desktop, no CUDA) and L3 (CUDA, headless). An `xavier-switch` helper for a one-shot DEFAULT swap with automatic restore would conflict with "primary stays DEFAULT" and is **not** implemented; it needs Main's/the user's approval.

## 8. Lock proposals (for ReproPipeline; `xavier_os/lock/` is not mine)

* `artifacts.lock` rows: the display tarball (sha256 `48dd6e34...a509`, 2046406 B, built by `kernel-mainline` `OOT_DISPLAY=1 ootpackage`, redistributable: kernel modules built from GPL sources, the key never leaves build-host) and `xavier-userland-select-1.1.0-1-aarch64.pkg.tar.zst` (sha256 `0e7a9052...4ab1`, redistributable, `SOURCE_DATE_EPOCH=1784246400`).
* The E3 compute tarball is **not** part of L4's inputs; the E3 pins stay as they are for L3.
* `omarchy-jetson-platform-0.1.0-2-aarch64.pkg.tar.zst` (sha256 `282ba03aca4b9fc98774bbfad0e8d01af5e04744321e41b05ce75cd0455d9bd1`) replaces 0.1.0-1 in the omarchy package list only when adopted (section 6.3).

## 9. Open items

* Boot 2 with `GPU_AUTOLOAD=yes` (`stage_mainline_e4.sh autoload on`): not run; after any reboot of L4 the stack must be loaded with `sudo /usr/local/sbin/xavier-gpu-load load` (SDDM's session picks the DRM device up on the hotplug, as measured).
* TV powered on at its real EDID mode (and 1080p vs 4K choice); then drop `video=HDMI-A-1:e` from the label.
* `OWE_HWDEC=no` re-test on L4 (OmarchyFull); `xavier_os/validate` `mainline-l4` profile (touchpoints: `lib.sh` profiles + `ml2` alias, `xavier-validate` profile detection (`*-gpu` + `modprobe.blacklist` without `tegra_drm` = l4), `checks.d/95-omarchy.sh:164`, `tests/{run_tests.sh,fixtures.sh}`, `baselines/`, `catalogue.tsv` BOOT-16/GPU-20..23); not written.
* Install `omarchy-jetson-platform` 0.1.0-2 and update the 0.1.0-1 references (lock, validate fixtures, omarchy README) when it is adopted.
* The DRM backend only probes the render node (`card*` is not needed by CUDA): confirmed by strace.
