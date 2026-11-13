# 30 - The 6.18.63 stabilization kernel `6.18.63-xavier2-gpu` (L5): what is built, how it was checked, the exact board test

Author: DisplayCuda. Date 2026-11-13. Scope rule (user): "lets stabilize 6.18 LTS first": no 7.x. **BUILD-ONLY task: the board was not touched and nothing was booted.** Tags: [MEASURED] = observed on build-host in this session, [INFERENCE] = not observed.
Inputs: reports 24 (E4), 25 sections 8-11, 27 (Docker), 28 (display max-spec, section 11 the CMA leak), ADR 0013/0014, `xavier_os/kernel-mainline/` (`MANIFEST.md` section 5e is the artifact table).

## 1. Verdict

* **Built and packaged**: kernel `6.18.63-xavier2-gpu` (gpu profile) and its matching OOT display set (nvgpu, nvmap, host1x, host1x-nvhost + patch 0200, tegra-drm, tegra_wmark, ... = the 14 modules the L4 label loads), signed with the existing key, `check-config` **497 requested symbols all landed**, OOT build **0 `error:` lines**, `depmod -e -E` of the display set **0 messages**. Artifacts on build-host `~/xavier-build/DockerKernel/work/out/6.18.63-gpu/`, sha256 in `MANIFEST.md` 5e and `results/6.18.63-xavier2-gpu/SHA256SUMS.*`.
* **What it adds over `-xavier1-gpu`** [MEASURED by `config-delta-xavier1-to-xavier2.txt`]: the 39 Docker/ufw netfilter symbols (report 27), BBR (`TCP_CONG_BBR=m`: fixes the "Couldn't write 'bbr'" boot log, SVC-05), ZRAM zstd backend, `CEC_TEGRA=m` (`/dev/cec0`), `CMA_DEBUGFS`/`CMA_SYSFS`; and in the OOT tegra-drm the display patches **0401** (TMDS mode filter), **0402** (kind-0xfe modifiers), **0403** (sRGB CMU LUT), **0405 (the CMA-leak fix)**, **0406** (`hdmi_tmds_termadj` module parameter, new). PSI was already on.
* **All four display patches compiled** against the new tree (0 errors, all applied with zero fuzz). Nothing had to be dropped. 0404 (ISO SMMU) is DTB-only: **the default DTB is byte-identical to xavier1's** (`5d730ef7...05b8`); the 0404 variant is a **separate artifact**, `tegra194-p2972-0000.l6-iso-smmu.dtb` (`ab670b32...81c9`), not staged by anything here.
* **Not done, deliberately**: the boot profile (L1/L2 are obsolete, L4 is DEFAULT), 7.x, any boot. **Nothing is proven on hardware**; 0405 in particular is a source-level fix whose first test is the L5 boot (section 5).
* **No ADR**: the policy is unchanged (report 27 section 3: a changed Image gets a new release string; `-xavier2-gpu` keeps `-xavier1-gpu` and its module tree as the rollback). ADR 0014's `VARIANT` collision check only concerns `-xavier1`. Naming note: the E2 `VARIANT=e2` boot kernel would be `6.18.63-xavier2` (boot profile, trees `*-boot-e2`): different release string and different dirs from `-xavier2-gpu`, no collision.

## 2. What was built, how

`WORK=~/xavier-build/DockerKernel/work KVER=6.18.63 PROFILE=gpu XAVIER_LOCALVERSION=-xavier2 CPUS=2 MEM=6g JOBS=3 SOURCE_DATE_EPOCH=1784246400 nice -n 19 ./build.sh all` (then `OOT_DISPLAY=1 ... ./build.sh oot` and `ootpackage`). `-xavier1*` trees and artifacts untouched (separate `WORK`, `src/` is a symlink to the shared source cache). Timings [MEASURED]: kernel 4333 s from scratch at 2 cpus, 178 s incremental when `33-display-spec` joined, OOT 651 s.

| change | where |
|---|---|
| 39 Docker/ufw symbols, `ZRAM_BACKEND_ZSTD`, `TCP_CONG_ADVANCED`+`TCP_CONG_BBR` | `fragments/20-systemd-arch.config` (commits `7106c03`, `b333fad`) |
| `CEC_TEGRA=m`, `CMA_DEBUGFS=y`, `CMA_SYSFS=y` | `fragments/33-display-spec.config` (copy of `display-spec/config/`, now in the gpu `PROFILE_FRAGS`) |
| OOT patches 0401, 0402, 0403, 0405 | `patches/oot/` (copies of `display-spec/patches/`; the display-spec originals stay as the reference; `series` lists each once) |
| OOT patch 0406 `hdmi_tmds_termadj` | `patches/oot/0406-...patch` (new): `/sys/module/tegra_drm/parameters/hdmi_tmds_termadj`, `-1` = the settings table (default, no change), `0..15` = SOR_PLL1 TMDS_TERMADJ at the next HDMI modeset: the 4K60 A/B (report 28 section 4) without a rebuild |
| per-symbol listing | `fragment-report.sh`, `container-build.sh config` writes `out/<tag>/fragment-symbols.tsv`; kept in `results/6.18.63-xavier2-gpu/` (496 ok, 1 promoted `USB_XHCI_TEGRA` m->y as in every build, 0 FAIL) |

Tooling: `apply_extlinux_label.sh --target mainline-l5` (label `arch-mainline-L5`, same cmdline as L4, own kdir/krel, never DEFAULT), `stage_mainline_e4.sh --build xavier1|xavier2` (pins, dirs, tarball names per build; the xavier1 behaviour is the default and unchanged), `docker_check.sh`, `iptables_probe.sh`, `e4_collect.sh --stabilization [--docker]`.

## 3. What was verified (build-time and offline only)

* `check-config.sh`: 497 symbols landed; `kernelrelease` = `6.18.63-xavier2-gpu`; modules tarball contains `xt_MASQUERADE`, `ipt_REJECT`, `tcp_bbr`, `tegra_cec` and the rest of the report 27 set; every module signed (fixture check).
* OOT: patches applied zero-fuzz (`patches-oot.log`), `tegra-drm.ko` carries `parm=hdmi_tmds_termadj`, `parm=skip_engines`, vermagic `6.18.63-xavier2-gpu`, signer `Xavier mainline module signing`.
* Fixtures on build-host (loop-mounted ext4 rootfs fixture, no board): `test_e4_fixture.sh` **231/231** (was 197: +L5 label tests: L4 block and DEFAULT/TIMEOUT byte-identical, L5 last, cmdline identical to L4's, add/remove round trip exact; + xavier2 stage tests: stage next to xavier1 changes **nothing** of xavier1, the new module set is there, both trees signed, second stage writes nothing, `unstage --build xavier2` returns the fixture to the xavier1-only state, then to the original), `test_e3_fixture.sh` 157/157, `test_e2_fixture.sh` 75/75.
* NOT verified: any boot, `docker_check.sh`/`iptables_probe.sh`/`e4_collect.sh --stabilization` on a board (they pass `bash -n`; the probe rule shapes are the ones measured in report 27), the effect of 0401-0406 and the new config symbols at runtime.

## 4. Risks that the L5 boot must tell apart

* 0405 (CMA leak fix) removes a reference NVIDIA's code takes in `tegra_bo_pin()`; if something relied on it: use-after-free, symptom = oops in `tegra_bo_unpin`/`host1x_bo_unpin` (KASAN is off). Fallback patch is described in report 28 section 11 (drop the reference when the mapping enters the cache).
* 0402 and 0403 change what the display engine is told (modifier alias, a default sRGB LUT): a wrong picture (colours, tiling garbage) is the symptom; both are testable by eye on the TV and reversible by dropping the patch.
* 0401 only rejects modes (the 6 modes above 600 MHz): userspace sees fewer modes.
* The kernel is a new Image: the whole L4 test matrix applies again (CUDA at the GPU cap, nvhost-ctrl path, firmware path).

## 5. Exact board procedure for the L5 test boot (when Main hands the board over)

Rules: serial attached the whole time; one boot of L5 (one UEFI start); `primary`/L4 stays DEFAULT (`set_default_label.sh` is NOT used); no E1b/efi runtime tests; no loop on failure (ADR 0003: three failed UEFI starts lock out).

**A. Preconditions (workstation + board, read only)**
1. `ssh xavier 'uname -r'` = `6.18.63-xavier1-gpu` (L4 is the running DEFAULT); `sudo ~/rc/retry_counter_read.sh` prints `RETRY_COUNT_A=3` (anything else: stop, nothing is staged).
2. On build-host start the serial capture: `bash ~/xavier-build/e1_serial.sh start L5`.
3. `ssh xavier 'sudo xavier-gpu-cap status'` (record the L4 cap state for the comparison).

**B. Copy the artifacts (from build-host)**
```
A=~/xavier-build/DockerKernel/work/out/6.18.63-gpu
scp $A/xavier-mainline-gpu-{boot,modules,oot-modules-display}-6.18.63-xavier2-gpu.tar.zst xavier:/tmp/e4/      # (mkdir -p /tmp/e4 first)
scp xavier_os/scripts/usb/{stage_mainline_e4.sh,apply_extlinux_label.sh,e4_collect.sh,e3_collect.sh,docker_check.sh,iptables_probe.sh} xavier:/tmp/e4/
scp xavier_os/display-spec/tests/{cma_leak_repro.c,disp2x.sh} xavier:/tmp/e4/        # plus display-spec/{tools,catalogue-disp2x.tsv} next to them (disp2x.sh finds them one directory up)
```
Check the sha256 against `MANIFEST.md` 5e (the stage script refuses a wrong tarball by itself).

**C. Stage the files (board, root)**
```
cd /tmp/e4
sudo bash stage_mainline_e4.sh status --build xavier2                  # read only
sudo bash stage_mainline_e4.sh stage  --build xavier2 --dry-run        # prints every write
sudo bash stage_mainline_e4.sh stage  --build xavier2                  # /boot/omarchy/mainline-6.18.63-xavier2-gpu + /usr/lib/modules/6.18.63-xavier2-gpu
sudo bash stage_mainline_e4.sh status --build xavier2                  # expect every sha256 OK
```
`/boot/omarchy/mainline-6.18.63-gpu` and `/usr/lib/modules/6.18.63-xavier1-gpu` (L4) are not touched (fixture-proven). The `config` overlay (`xavier-gpu-load`, `xavier-dockerd`, ...) is the L4 one and applies unchanged (`ConditionKernelVersion=*-gpu`).

**D. Add the L5 label (last menu entry)**
```
sudo cp -a /boot/extlinux/extlinux.conf /root/extlinux.conf.pre-L5
grep -n 'APPEND' /boot/extlinux/extlinux.conf                                         # read the real L4 cmdline first (video=HDMI-A-1:e, cma=512M, ...)
sudo bash apply_extlinux_label.sh add --target mainline-l5 --partuuid a0000000-0000-4000-8000-000000000012 --extra-args 'video=HDMI-A-1:e'
diff <(sed -n '/BEGIN xavier-arch-mainline-L4/,/END xavier-arch-mainline-L4/p' /boot/extlinux/extlinux.conf | grep APPEND) \
     <(sed -n '/BEGIN xavier-arch-mainline-L5/,/END xavier-arch-mainline-L5/p' /boot/extlinux/extlinux.conf | grep APPEND) && echo same-cmdline
sudo bash apply_extlinux_label.sh status                                              # the L5 digit (the last entry) and DEFAULT unchanged
```
The `--extra-args` must reproduce whatever the board's L4 block has beyond the script default (the `diff` is the check; adjust and re-run `add`, it is idempotent).

**E. The one boot** (from the workstation, serial capture running)
```
bash xavier_os/scripts/usb/l4_cycle.sh --tag L5 --expect-kernel '6.18.63-xavier2-gpu' --evidence docs/research/omarchy-port/30-evidence/L5-boot --digit <L5 digit> --desktop --cuda --autoload
```
The guard inside refuses unless the counter reads 3. No ssh within ~10 min: STOP, save the serial log, write the state here, ask for a cold power cycle (primary/L4 is DEFAULT and recovers). Only one boot, whatever the result.

**F. After the boot, in this order (board; stop at the first oops)**
1. Health: `uname -r` = `6.18.63-xavier2-gpu`; `nv-update-verifier` ran and the counter is back at 3 (`l4_cycle.sh` checks); no `Oops`/`BUG`/`WARNING` in `dmesg`; `xavier-gpu-load` loaded the 14 modules; `/proc/pressure/memory` exists.
2. CUDA at the cap: `sudo bash e4_collect.sh --cuda --bench <Qwen3-8B-Q4_K_M.gguf>`: deviceQuery sm_72, SGEMM, llama-bench pp512/tg128 >= 95 % of the L4 numbers (149 / 8.7; stock reference 151.35 / 9.07), cap in effect (`xavier-gpu-cap status`).
3. Display: Hyprland on the TV at 1080p (as L4); `modetest -M tegra -c` lists no mode above 600 MHz (DISP-20 PASS, 0401); `/dev/cec0` exists (DISP-24, `CEC_TEGRA`); `bash disp2x.sh` read-only run (DISP-22/24/26 flip as predicted in the catalogue); eyeball the picture for 0402/0403 damage (grey ramp, colours).
4. **CMA leak (0405)**, with `CmaFree` guard >= 128 MiB: read `CmaFree` after boot (~444 MiB expected); `gcc -O1 -Wall -I/usr/include/libdrm cma_leak_repro.c -o cma_leak_repro -ldrm`; `cma_leak_repro gem`, `fb` (no master needed, drift ~0 on any kernel); then stop sddm and `cma_leak_repro scanout -n 4` (needs DRM master; drift <= 16 MiB with 0405, one buffer per round on the unpatched kernel), `systemctl start sddm`; then the Hyprland path: `bash disp2x.sh --only DISP-32 --with-modesets` (3 round trips 1080p60 <-> 720p60) and a 4-round **1080p <-> 4K** swap, `CmaFree` drift <= 16 MiB (unpatched L4 loses ~120 MiB per round trip: 1080p -> 4K30 -96 MiB, 4K60 -> 1080p -24 MiB, ...). A drift above that = the leak is still there: stop modesetting, record, do not loop.
5. Stabilization checks: `sudo bash e4_collect.sh --stabilization --docker`: config symbols, release, PSI, **BBR selectable** and `sysctl net.ipv4.tcp_congestion_control`, zram zstd, `iptables_probe.sh` (all 32 rule shapes ok; `set` optional), `docker_check.sh --expect-backend iptables` (hello-world, DNS, NAT egress, published port on 127.0.0.1 and the LAN address, build, compose; `xavier-dockerd` picks the iptables backend now that `xt_MASQUERADE` exists, `docker info` Firewall Backend).
6. Optional, TV only, after 4-5: the 4K60 A/B of report 28 section 4: `echo <0..15> | sudo tee /sys/module/tegra_drm/parameters/hdmi_tmds_termadj`, re-apply 3840x2160@60, read the sink SCDC counters (`display-spec/tools/scdc_ced.sh`), `echo -1` to restore. Not part of the pass criteria.
7. Evidence to `docs/research/omarchy-port/30-evidence/`; validation baselines (`kernel.release`, `modules_dirs`, cmdline) for the xavier2 kernel are BaseValidation's/Main's (`xavier_os/validate/`).

**G. Rollback** (any result): the next reboot returns to L4 (DEFAULT). To remove L5: `sudo bash apply_extlinux_label.sh remove --target mainline-l5` (the file returns byte-identical to the pre-L5 state, fixture-proven) and `sudo bash stage_mainline_e4.sh unstage --build xavier2` (refused while running that kernel unless `--force`; removes exactly the xavier2 files). The xavier1 files stay untouched. Finish with slot A `00000000`, `nvbootctrl verify`, and `xavier-validate` on the running DEFAULT as in the earlier rungs.

## 6. Open items

* Docker first boot / ufw rules / BBR / zram zstd are config-resolved and fixture-staged only; the L5 boot is their first runtime test.
* The boot profile is not rebuilt for `-xavier2`; if L1/L2 are ever needed again, that is a separate build (`PROFILE=boot`, same fragments minus the gpu ones).
* `ReproPipeline`/`lock/`: the new artifact hashes belong in the lock inputs (`MANIFEST.md` 5e is the source); `validate/` has no Docker, CMA-drift or `hdmi_tmds_termadj` check yet.
* 0402 is only useful together with the GPU-compositor experiment (report 28 section 8); 0403 does not add GAMMA_LUT/CTM properties (DISP-26 stays FAIL until that follow-up).
* The 4K60 marginal-link finding is not addressed here beyond the A/B knob (0406).

## 7. L5 test results (board, 2026-11-13) [MEASURED, evidence in `30-evidence/`]

One boot of `arch-mainline-L5` (menu digit 5, cmdline identical to L4: `diff`-verified), serial reader attached, `l4_cycle.sh` guard read counter 3 before the boot. Boot to ssh 54 s; K01 kernel `6.18.63-xavier2-gpu`, `nv-update-verifier` success, counter 3 after, no oops/BUG, Hyprland up at 1920x1080. The only FAIL of the cycle script (G01 AL06/AL10) was a stale board copy of `check_l4_autoload.sh` that assumed `card0` (tegra-drm is `card1` when the vendor GPU node enumerates first); the repo copy was already right, redeployed, and G01 is 13 PASS on the later boots.

| area | result | evidence |
|---|---|---|
| CmaFree baseline (desktop up) | 455040 kB (444 MiB); 417964 kB after the first GPU/CUDA open (a one-time -36 MiB that does not accumulate) | `L5-boot/`, `cudx-*.txt` |
| netfilter | `iptables_probe.sh` 31 ok / 0 FAIL / 1 skipped (`set`, optional); REJECT, comment, MASQUERADE work; BBR active (`bbr` in `tcp_available_congestion_control`), zram `[zstd]`, PSI, `/dev/cec0` | `iptables-probe.txt` |
| Docker (`xavier-dockerd`) | `docker_check.sh --expect-backend iptables` **10/10 PASS**: iptables backend, overlayfs, cgroup v2, hello-world, DNS, NAT, publish on 127.0.0.1 and the LAN address, build, compose. One harmless daemon warning ("Failed to delete conntrack state ... invalid argument") | `docker-check.txt` |
| ufw IPv4 | all 95 rules load in a throw-away netns (the board's ufw stays inactive) | `ufw-rules-netns.txt`, `ufw-init-netns.txt` |
| **ufw IPv6** | **FAILS**: `before6.rules` uses `-m rt --rt-type 0` (3 rules) and `-m hl --hl-eq 255` (22 rules); `CONFIG_IP6_NF_MATCH_RT` and `CONFIG_NETFILTER_XT_MATCH_HL` are unset. With those 25 lines dropped, IPv4+IPv6 load completely (95 + 128 rules), so nothing else is missing. Workaround today: `IPV6=no` in `/etc/default/ufw`. Fixed in xavier3 (section 8) | `ufw-v6-without-rt-hl.txt` |
| CMA leak, kernel side (0405) | `cma_leak_repro gem`/`fb` n=10 at 1080p: drift -7/+6 MiB; `scanout` n=6: -13 MiB (alternating +-7), no accumulation. **An sddm restart returns CmaFree to the baseline** (455072 kB); on xavier1 it freed nothing | `cma-repro-*.txt` |
| **DISP-32** (3 round trips 1080p<->720p) | **FAIL as expected: -106 MiB (444 -> 338), -105 MiB on a repeat, ~35 MiB per round trip = exactly the xavier1 number.** 1080p->4K30->1080p twice: 455 -> 357 -> 332 -> 235 -> 210 MiB, about -120 MiB per round trip; sddm restart returned 455072 kB | `disp32.txt`, `cma-after-disp32.txt`, `cma-4k-roundtrip.txt` |
| CUDA, `--no-stress` | 23 pass / 1 warn (CUDX-04 prefetch hints, pre-existing) / 1 skip; llama-bench Qwen3-8B Q4_K_M **pp512 150.58, tg128 8.74** (gate >= 141.79 / 8.25); GPU cap 318750000..675750000 Hz; CUDX-25 (CMA) PASS | `cudx-nostress.txt` |
| CUDA, stress | CUDX-19 16 GiB, 22-25 PASS, 0 oops lines | `cudx-stress.txt` |
| `hdmi_tmds_termadj` A/B at 4K60 | the parameter writes (-1, 0, 6, 12) and the 4K60 mode takes effect for every value; **no SCDC error counters could be compared**: the sink does not ACK i2c-5 address 0x54 on this boot (only 0x30/0x50 answer), so no value is shown better or worse. Default stays -1 | `termadj-ab.txt` |
| Validation tier 1 (`--profile mainline-l4`) | 105 pass / 4 fail / 12 warn. Fails: BOOT-11 (label L5 unknown), KERN-01 (baseline still named xavier1; both fixed by the promotion), SVC-03 (the nvgpu `sm err state` line planted by cuda-extended CUDX-14 on purpose), SVC-04 (`gkr-pam` lines from my sddm restarts). No regression attributable to the kernel | `benchmarks/validation/20261113T010848Z-*` |
| Validation tier 2 `--tier functional` (no reboots, default set) | **51 pass / 1 fail / 3 warn / 13 skip**. The fail is DSK-10 R01 (VNC handshake) which **passed twice when repeated by hand** (`vnc-rerun.txt`): flaky (wayvnc start timing after the preceding sweeps). CMA-02 PASS (408 -> 408 MiB), CUF-01 sm_72, THM-03 PASS, DKR-01..08 PASS | `benchmarks/validation/20261113T011139Z-*-functional.*` |

## 8. The remaining in-session CMA loss: root cause and the xavier3 fix choice [MEASURED + INFERENCE where marked]

0405 fixed the kernel half (pin reference in OOT `gem.c`): buffers come back when their client exits. What is left is **in-session**: every mode change of the live compositor keeps its old swapchain buffers (-35 MiB per 1080p<->720p round trip, -120 MiB per 1080p->4K30->1080p). Findings from `strace -f` of Hyprland and `/sys/kernel/debug/dma_buf/bufinfo` (23 buffers / 129 MiB alive, count 2, no userspace fd):

* Hyprland (aquamarine 0.16.0) renders with Mesa 26.2.6 llvmpipe through `kms_swrast` on **`/dev/dri/renderD128`**. For each swapchain buffer Mesa's sw winsys (`src/gallium/winsys/sw/kms-dri/kms_dri_sw_winsys.c`) imports the dma-buf with `DRM_IOCTL_PRIME_FD_TO_HANDLE` on the render fd, and `kms_sw_displaytarget_destroy()` later deletes the handle with **`DRM_IOCTL_MODE_DESTROY_DUMB`** unconditionally, also for imported handles.
* Kernel 6.18.63 `drivers/gpu/drm/drm_ioctl.c` lines 689-691: `MODE_CREATE_DUMB`, `MODE_MAP_DUMB` and `MODE_DESTROY_DUMB` carry flags `0`, **not `DRM_RENDER_ALLOW`**, so on the render node the destroy fails with **EACCES** (strace: 20 CREATE_DUMB, 20 PRIME_HANDLE_TO_FD, 40 DESTROY_DUMB of which **22 EACCES**, 20 GEM_CLOSE). The imported handle stays in the render file's prime table, which holds the dma-buf (and its CMA) until the compositor exits. `DRM_IOCTL_GEM_CLOSE` *is* render-allowed.
* This is **not a driver bug**: on any DRM driver the same Mesa/render-node combination leaks the imports (the CMA pool just makes it visible: 512 MiB, contiguous). It is why it reproduces identically on xavier1 and xavier2.

Options (Main's list) and the facts that decide:

| option | what | cost / risk | verdict |
|---|---|---|---|
| (a) kernel: `DRM_RENDER_ALLOW` on `DRM_IOCTL_MODE_DESTROY_DUMB` only | one flag in `drm_ioctl.c`; `drm_mode_destroy_dumb()` is just `drm_gem_handle_delete()` on a handle the caller's own file already holds, i.e. what the render-allowed GEM_CLOSE does. `CREATE_DUMB`/`MAP_DUMB` stay closed | Image rebuild (new release); a core DRM deviation, **not upstream**: Dongwon Kim's 2021 patch allowing CREATE *and* DESTROY on render nodes was rejected by Daniel Vetter ("dumb buffers are for kms scanout only ... allocate CMA memory"); Android carries the CREATE+DESTROY variant. Vetter's objection is allocation of scarce memory by render clients, which destroy-only does not touch | **chosen for xavier3**: lowest risk, ~1.5 h build at 2 cpus, no userspace change, no new attack surface beyond what GEM_CLOSE already is |
| (b) Mesa: `drmCloseBufferHandle()`/GEM_CLOSE in `kms_sw_displaytarget_destroy()` for imported handles | the correct upstream fix | Mesa aarch64 rebuild incl. LLVM = many hours under qemu-user on build-host, or an hour+ of all 8 board cores, plus a package that must track Arch's Mesa bumps | right long-term fix, to be sent upstream; not the stop-gap |
| (c) make aquamarine/Mesa use the card node | allocate/import on `card1` where DESTROY_DUMB is allowed | no such switch found in aquamarine 0.16.0 / Mesa 26.2.6 [INFERENCE: not exhaustively searched]; `GBM_BACKEND`/`MESA_LOADER_DRIVER_OVERRIDE` do not move the import to the card node | rejected |

Build `6.18.63-xavier3-gpu` (patch `kernel-mainline/patches/linux/6.18/xavier-0002-drm-allow-DESTROY_DUMB-on-render-nodes.patch`, listed in `series.gpu`; fragment `20-systemd-arch.config` + `CONFIG_IP6_NF_MATCH_RT=m`, `CONFIG_NETFILTER_XT_MATCH_HL=m`; default DTB unchanged) runs separately in `~/xavier-build/DockerKernel/work3/`; the artifact table and its test plan are MANIFEST section 5f once it lands. Acceptance on the board: DISP-32 PASS (drift <= 16 MiB), strace of Hyprland over a mode change shows 0 EACCES on `MODE_DESTROY_DUMB`, `cma_leak_repro` unchanged, ufw v6 rules load (`ufw-init start` in a netns), nothing else changed (DTB hash identical).

## 9. Promotion: xavier2 is `arch-mainline-L4`, xavier1 is `arch-mainline-L4-prev` (2026-11-13) [MEASURED]

Decision (Main): xavier2 is strictly better than xavier1 (same DTB and cmdline, kernel-side CMA leak fixed, Docker/ufw-v4/BBR/zstd/CEC), the two known defects (in-session leak DISP-32, ufw v6) are fixed in xavier3 and are not regressions. Done on the board:

1. `apply_extlinux_label.sh add --target mainline-l4 --kdir /boot/omarchy/mainline-6.18.63-xavier2-gpu --krel 6.18.63-xavier2-gpu --extra-args video=HDMI-A-1:e` rewrote the L4 block in place (DEFAULT and TIMEOUT untouched), `remove --target mainline-l5`, new target **`mainline-l4-prev`** (label `arch-mainline-L4-prev`, markers `xavier-arch-mainline-prev-L4`, which are deliberately not a prefix-extension of the L4 markers because block matching is by prefix) for the xavier1 files. Menu now: 0 primary, 1 arch-usb, 2 L1, 3 L2, **4 L4 = xavier2 [DEFAULT]**, **5 L4-prev = xavier1** (never DEFAULT). Backups `extlinux.conf.xavier-prev-20261113T013831Z/35Z/37Z`; `promotion-extlinux.txt`. Fixture: `test_e4_fixture.sh` 132 passed, 0 failed (incl. promote, add/remove L4-prev, byte-identical rollback to the pre-promotion file).
2. One serial-attached boot with menu key 4 (`L4promo`): 55 s to ssh, kernel `6.18.63-xavier2-gpu`, 0 check failures, G01 autoload 13 PASS, counter 3 after. Then **three unattended boots through DEFAULT** (no key): ssh in 55 / 57 / 61 s, 0 check failures each, counter 3 before and after each (`L4-promoted-boot*/`). Boot budget used in this task: 5 of 6 (L5, L4promo, 3 unattended).
3. After the boots: tier 1 `--profile mainline-l4` **109 pass / 0 fail / 12 warn / 1 skip** (the 12 warns are the baseline known-risk set: lockdown, sysctl hardening, rescue key absent, ...) and tier 2 `--tier functional` **52 pass / 0 fail / 3 warn / 13 skip** (`benchmarks/validation/20261113T0149*-L4-promoted*`, `...T0150*`). CmaFree 417964 kB at the end (455 MiB minus the one-time 36 MiB of the first CUDA open); `uname -r` `6.18.63-xavier2-gpu`; counter 3, `nvbootctrl verify` rc 0.
4. Baselines (`xavier_os/validate/`, with BaseValidation's fixtures): `mainline-l4.json` `kernel.release` and `kernel.modules_dirs` (xavier1, xavier1-gpu and xavier2-gpu trees all stay installed), `common.json` `boot.known_labels` += `arch-mainline-L4-prev`, `display.cma_leak_max_mib` 64 -> **16**, fixtures (xavier2 image/DTB files, the two L4 labels, modules tree), catalogue KERN-01 text; `tests/run_tests.sh` **1717 assertions passed, 0 failed**. Consequence of the 16 MiB budget: tier 2 with `--with-modesets` and DISP-32 report the in-session leak (-35 MiB per round trip) as FAIL until xavier3 is booted: this is the intended "known issue, exact numbers" state.
5. Rollback: boot menu digit 5 (`arch-mainline-L4-prev`, xavier1), or on a hang the usual power cycle + serial key (DEFAULT is now xavier2: a hang repeats until the key is pressed; the key `5` selects xavier1). To revert the label for good: `apply_extlinux_label.sh add --target mainline-l4 --partuuid ... --extra-args video=HDMI-A-1:e` (xavier1 defaults) and `remove --target mainline-l4-prev` (fixture-proven byte-identical to the pre-promotion file).

The L4-promotion stale-check lesson: the board copy of `check_l4_autoload.sh` is deployed by hand to `~/rc/`; it assumed `card0` and false-failed AL06/AL10 on the L5 boot. Redeployed from the repo before the promoted boots (13 PASS); nothing in the kernel was at fault.

## 10. xavier3: board test as L5 (2026-11-13) [MEASURED]

xavier3 = xavier2 + `DRM_IOCTL_MODE_DESTROY_DUMB` render-allowed (no more EACCES, so the Hyprland swapchain buffers are freed on every mode change) + `ip6t_rt`/`xt_hl` match modules (ufw IPv6 rules load). Hashes: MANIFEST 5f. Staged as `arch-mainline-L5` (menu 6) by `stage_mainline_e4.sh stage --build xavier3` (fixture 259/0 incl. xavier3 next to xavier1+xavier2; evidence `30-evidence/xavier3-stage.txt`), ONE serial-attached boot (`L5x3-boot/`: ssh in 54 s, check_fails=0, counter 3). All numbers under `30-evidence/x3-*`.

| acceptance item | result |
|---|---|
| DISP-32 (drift <= 16 MiB) | PASS, drift -1 MiB (-4 MiB on a second run and on the promoted boot) |
| 1080p -> 4K30 -> 1080p, x2, and -> 4K60 -> 1080p | CmaFree 4K30 329-332, 4K60 329, back at 1080p 400-401 MiB |
| EACCES on `DESTROY_DUMB` (strace of Hyprland over 4 mode changes) | **0** (DESTROY_DUMB 26 calls, 26 success; GEM_CLOSE 12) |
| ufw IPv4+IPv6 with the real `before6.rules` in a netns (ufw NOT enabled on the board) | `ufw-init` rc 0; v4 95 rules, v6 131 rules incl. 3 `-m rt` and 22 `-m hl`; 32 `ufw-*` + 31 `ufw6-*` chains; `iptables_probe.sh` 33 ok / 0 FAIL / 1 skipped (xt_set optional) |
| DTB sha | unchanged (`5d730ef7...05b8`) |
| `nvbootctrl verify` / counter | rc 0 / 3 |
| oops | none (soak, cuda-extended, validation) |
| Hyprland on the TV | 1920x1080@60, DPMS on |
| Docker | 10/10 PASS (iptables backend) |
| cuda-extended no-stress | 23 pass / 0 fail / 1 warn (CUDX-04, pre-existing) / 1 skip; pp512 150.35 (>= 141.79), tg128 8.81 (>= 8.25) |
| cuda-extended stress (CUDX-19,22,23,24,25) | 5 pass (16 GiB OK, GPU cap 318.75-675.75 MHz, 43 C, CmaFree back) |
| validation tier 1 `mainline-l4` | 105 pass / 4 FAIL / 12 warn on the L5 boot. The 4 FAILs are test-state artifacts, all gone on the promoted boot: BOOT-11 (label name L5 unknown), KERN-01 (baseline still named xavier2), SVC-03/04 (nvgpu `sm err state` lines planted by CUDX-14 and gkr-pam lines from my sddm restarts) |
| validation `--tier functional` (default set) | 49 pass / 3 FAIL: DSK-10 (R01 VNC handshake), SND-02/03 (HDMI sink had no monitor name after repeated sddm restarts); both pass again on the promoted boot except R01, see below |
| soak 20 min (5 idle, 5 x 8 CPU workers, 5 llama-bench GPU, 5 idle) | CmaFree flat 408 MiB for the whole run, tmax 41-55 C, 0 new dmesg lines (`x3-soak-20min.txt`). The GPU phase of that script was INVALID (llama-bench needs `LD_LIBRARY_PATH`; temps fell), so a real 6 min GPU soak was run (`x3-soak-gpu-6min.txt`): GPU 318-675 MHz, tmax 44-45.5 C, CmaFree 408 flat, pp512 149-151, 0 dmesg lines during the run |

Findings (none is a kernel regression):

1. **CUDX-21 failed twice on this boot** (grim probes 4/8). Cause: Omarchy's idle manager (screensaver at 150 s, lock at 5 min, then DPMS off): once the session is older than ~5 min and idle, `grim` hangs and the connector reads `connected disabled dpms=Off`; `dispatch dpms on` does not fix it. A bisect of CUDX-01..20, each followed by a grim check, showed none of them breaks grim. After `systemctl restart sddm` CUDX-21 passes (18 probes, max 293 ms). Rule: restart sddm and run time-sensitive grim checks within 5 min (`x3-cudx21-rerun.txt`, `x3-grim-sequence.txt`, `x3-grim-bisect.txt`).
2. Killing a llama-bench mid-kernel (end of the GPU soak) logs 6 nvgpu `nvgpu_tsg_unbind_channel ... unbind common failed, err=-11` / `tearing down TSG` lines. The GPU was healthy afterwards (CUDX-02/03/13/24 PASS, CmaFree 408). Not compared against xavier2.
3. After the 4K30 trip in a DISP-32 sequence CmaFree can sit one swapchain (~32 MiB) low (372 MiB at 1080p) until the next mode change; 6 further 1080p<->4K30 trips returned to 399-402 MiB with no accumulation (`x3-promoted-4k-trips.txt`). DISP-32 measures its own drift and passes.
4. DSK-10 R01 (VNC) failed in the in-suite run on the L5 and the promoted boots but `vnc2.sh` passes (1920x1080, twice, `x3-vnc-rerun.txt`): VNC full-frame capture works; the in-suite failure depends on the idle/DPMS state of the session (same class as finding 1; the xavier2 functional run passed 52/0 on a fresher session).

## 11. Promotion: xavier3 is `arch-mainline-L4`, xavier2 is `arch-mainline-L4-prev` (2026-11-13) [MEASURED]

1. `apply_extlinux_label.sh add --target mainline-l4 --kdir /boot/omarchy/mainline-6.18.63-xavier3-gpu --krel 6.18.63-xavier3-gpu --extra-args video=HDMI-A-1:e` rewrote the L4 block in place, `add --target mainline-l4-prev` with the xavier2 files rewrote the prev block in place, `remove --target mainline-l5`. DEFAULT stays `arch-mainline-L4`, TIMEOUT 30. Menu: 0 primary, 1 arch-usb, 2 L1, 3 L2, **4 L4 = xavier3 [DEFAULT]**, **5 L4-prev = xavier2**. xavier1 left the menu; its files and `/usr/lib/modules/6.18.63-xavier1-gpu` stay on disk until Main says. Backup `/root/extlinux.conf.pre-promo2`; `30-evidence/promotion2-extlinux.txt`. Fixture: `test_e4_fixture.sh` gained a second-promotion block (byte-identical rollback), 137/0 without the loop mount.
2. Boots (check_l4_boot + autoload + CUDA, counter guard 3 before each): serial-attached swap boot `L4x3-promo` (menu key 4: ssh 54 s, login seen, check_fails 0, counter 3), then 3 unattended DEFAULT boots `L4x3-u1/u2/u3` (ssh 56 / 56 / 61 s, login seen, check_fails 0, counter 3 each).
3. Validation on the promoted boot: tier 1 `mainline-l4` **109 pass / 0 fail / 12 warn**; `--tier functional` 51 pass / 1 FAIL (DSK-10 R01, finding 4) / 3 warn; DISP-32 PASS (`disp2x --only DISP-32 --with-modesets`, drift -4 MiB, `x3-promoted-disp32.txt`); `nvbootctrl verify` rc 0, counter 3. Baselines `mainline-l4.json` (kernel.release, modules_dirs) and the validate fixtures name xavier3.
4. Rollback: menu digit 5 (xavier2), or revert the label with `add --target mainline-l4 --kdir .../mainline-6.18.63-xavier2-gpu --krel 6.18.63-xavier2-gpu` and `remove --target mainline-l4-prev`.

Boots spent on this task: 5 (L5x3, promo, u1, u2, u3) of 6.
