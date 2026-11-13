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
