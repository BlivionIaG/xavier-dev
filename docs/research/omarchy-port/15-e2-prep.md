# 15 - E2 preparation: display, network identity, EMC on mainline 6.18.63 (2026-11-11)

**Verdict (plain language):** E2a PASSED on the first and only boot. The Xavier booted mainline 6.18.63 with the display driver enabled; the TV on HDMI (LG TV SSCR2) was detected and driven at 3840x2160 60 Hz with the console on it (nobody looked at the screen: the proof is the kernel's own connector, EDID and mode-set state, not a visual check); eth0 came back with the real MAC and the same IP 192.0.2.11; the RAM clock was pinned at 1331 MHz and held for a 10-minute soak with no new kernel errors; a render node `/dev/dri/renderD128` exists; no SMMU/display DMA fault; the board was returned to Ubuntu (default) healthy.

Author: E2Prep. Rung E2 of `09-mainline-track.md` section 9 / `docs/projects/omarchy-xavier.md` gate L2, direction of ADR 0009 (boot ladder; "MAC fix before E2, EMC pin before E5").
**Status: sections 0-13 are the preparation (written off-board, before the run; their predictions are kept as written, section 14.5 lists the corrections); section 14 holds the results of the E2a run (PASS).** Everything in sections 0-13 that was not exercised on build-host/fixtures is `[INFERENCE]`.
E2 needed its own approval: **one boot, Ubuntu stays `DEFAULT`**, serial capture mandatory, same abort policy as report 14 section 4/5 and ADR 0009. Approved by Main/the user for E2a (no E2b).

## 0. Summary and the decisions Main has to take

| Topic | Result |
|---|---|
| **Kernel for E2** | **E2a (recommended): no new kernel.** Same `Image-6.18.63-xavier1` + same padded DTB + same modules as E1; only the cmdline (new label `arch-mainline-L2`) and a rootfs overlay on the key change. The display DT is already complete and the display/HDA drivers are already `=m` in the E1 config (section 4). One variable changes: the display modules load. E2b (optional) = `-xavier2` with a MAC patch, section 3.3 |
| **Display** | No DT patch needed: a `VARIANT=e2` DTB is byte-identical to E1's. E2 = autoload `host1x` + `tegra-drm` (drop the blacklist), `cma=256M` for the contiguous scanout buffers. HDMI (sor2/dpaux2/ddc/hpd) matches the stock L4T DT; no IOMMU for display on 6.18 (section 4.3) |
| **MAC** | `etc/systemd/network/10-eth0.link` (`MACAddress=00:00:5e:00:53:01`, matched by platform path) + a networkd drop-in with the same MAC as a path-independent fallback, both written by `stage_mainline_e1.sh config`. Kernel patch `xavier-0001-...` (reads `/chosen/nvidia,ether-mac`) is the E2b alternative, compile-tested |
| **EMC** | The E1 message "OPP tables missing from DT, EMC frequency scaling disabled" is **not** the EMC driver: it is `tegra194-cpufreq` (section 2.1). The EMC stays at the rate BPMP booted it (1600 MHz). Pin it at runtime through `/sys/kernel/debug/emc/{min,max}_rate` with `xavier-emc-pin.service`; default **cap = 1331.2 MHz = the stock `MODE_15W_DESKTOP` EMC cap** (the benchmark baseline's rate). No MAXN, no nvpmodel change |
| **E1 findings** | tegra-mc EQOS `EMEM address decode error`: a stale latched fault from UEFI's still-running EQOS DMA, expect exactly one; mmc0 CQE recovery: a once-at-probe eMMC event on the bootloader-only eMMC; ignore both for E2 but count them (section 5) |
| **Tooling** | `stage_mainline_e1.sh config\|unconfig\|print`, `apply_extlinux_label.sh --target mainline-l2`, `e2_collect.sh`, `test_e2_fixture.sh` (75 checks pass on build-host; the 50 that need no mount also pass under Ubuntu 20.04's bash 5.0) |

Decisions needed (Main): (1) GO for one E2a boot; (2) **a monitor must be plugged into the devkit HDMI port** for the HDMI criteria (without HPD the connector reads `disconnected`; the fallback is the forced-enable cmdline of section 9); (3) EMC pin value: default 1331 (parity with the Ubuntu benchmark mode), alternatives 1600 (what E1 saw) or `off`; (4) whether E2b (rebuild, ~28 min) is wanted at all; (5) the board is free (the benchmark agent finished: a reboot kills its run).

## 1. What was verified off-board

| Check | Result |
|---|---|
| patch `xavier-0001` applies after the 10 `series.boot` patches (6.18.63) | zero fuzz |
| `dwmac-dwc-qos-eth.o` compile (`./build.sh objects`, `VARIANT=e2 XAVIER_LOCALVERSION=-xavier2`) | no warnings; the object contains `nvidia,ether-mac`; ~1 min incl. `modules_prepare` (14 s) |
| `check-config.sh` | 429 requested symbols checked, all landed |
| `config-6.18.63-xavier2` vs `-xavier1` | differs only in `CONFIG_LOCALVERSION` |
| E2 DTB build | unpadded sha256 `40dd7f29...` = E1's; so E2's DTB = E1's padded `cb9ffc1d...`; `dtc` parses it (only the known pcie duplicate-unit-address warnings); header totalsize 193,767, free 65,536 B |
| `stage_mainline_e1.sh config/unconfig`, `xavier-emc-pin`, `apply_extlinux_label.sh` L2 | `test_e2_fixture.sh` on a loop-mounted ext4 fixture: 75 passed, 0 failed; the non-loop part (50 checks) also passes on Ubuntu 20.04 (bash 5.0.17, the board's userland) |
| `shellcheck` | only the SC1007/SC2012 style notes the E1 scripts already had |
| **Not done** | the 7.3.4 apply of the patch (build-host has no `patch`); a full `-xavier2` build; any boot; HPD/EDID/audio/EMC debugfs on the real board; udev's `ID_PATH` of eth0 |

## 2. EMC

### 2.1 The E1 message is the CPU-frequency driver

`OPP tables missing from DT, EMC frequency scaling disabled` (x4 in E1) is printed by `drivers/cpufreq/tegra194-cpufreq.c:533` in `tegra194_cpufreq_init` when it cannot build a CPU OPP table (the T194 CPU nodes have no `operating-points-v2`). Consequences: no CPU-frequency-driven interconnect/EMC bandwidth votes; nothing about the EMC rate. Four messages = four cluster policies. It is informational and stays.

### 2.2 What sets the rate, and how to pin it

* There is **no EMC governor on mainline**: the rate stays where BPMP/UEFI left it (E1: `/sys/kernel/debug/bpmp/debug/clk/emc/rate` = 1,600,000,000; `max_rate` 2,133,000,000; `min_rate` 204,000,000; `mrq_rate_locked` 0).
* `drivers/memory/tegra/tegra186-emc.c` (plus the series' `cybrix-0009` interconnect floor) creates `/sys/kernel/debug/emc/{available_rates,min_rate,max_rate}` **only if BPMP answers `MRQ_EMC_DVFS_LATENCY`**; writes go through `clk_set_min_rate`/`clk_set_max_rate` on the BPMP `emc` clock and must be a rate of the DVFS table. Whether the directory exists on this board is `[INFERENCE: E1 did not list /sys/kernel/debug/emc]`.
* Rate table [INFERENCE from the stock nvpmodel caps]: 204 / 408 / 665.6 / 800 / 1065.6 / 1331.2 / 1600 / 1866 / 2133 MHz.
* Stock caps (`nvpmodel_t194.conf`, L4T r35.6.5): 1065.6 (ID 1, 10 W), **1331.2 (ID 2 15 W and ID 7 `MODE_15W_DESKTOP`)**, 1600 (IDs 3-6, 30 W), 0 = unlimited (MAXN). The Ubuntu benchmark baseline (`docs/research/benchmarks/llama-cpp-cuda122-20261111.md`) ran at 1331 MHz with 4 cores.
* Mainline boots at **1600 MHz, above that mode**. **Decision: cap, do not raise** (`1331`). MAXN / 2133 MHz is not approved (power and thermals are not characterised on mainline), so `max` exists in the tool but is documented as not approved.
* Cost/risk of the cap: display ISO bandwidth is tiny (1080p60 XRGB ~0.5 GB/s, 4K60 ~2 GB/s, against ~85 GB/s at 1331 MHz [INFERENCE: 256-bit LPDDR4x]); the series' EQOS ICC floor (~625 MHz) is below the pin; a lower rate also lowers heat. If a driver's ICC floor exceeded the pin, `clk_set_min_rate` would raise `min` above the pinned `max` and the kernel would log `icc_set_bw` errors: watch `dmesg` for `icc`/`emc` lines after pinning.

### 2.3 Mechanism shipped

`xavier-emc-pin` (script, `/usr/local/sbin`), `xavier-emc-pin.service` (oneshot, enabled by symlink, `ConditionKernelVersion=*xavier*`, `After=sys-kernel-debug.mount`, waits up to 45 s for debugfs), `/etc/xavier/emc-pin.conf` (user-editable, created once):

```
EMC_PIN_MHZ=1331        # 1331 | 1600 | max | off | any MHz within 1.5 % of a table entry
EMC_FALLBACK_BPMP=0     # 1 = if /sys/kernel/debug/emc is missing, use the stock jetson_clocks route
```
Algorithm (`emc` mode): widen `min_rate`/`max_rate` to the table ends, then set lower-rate: `max` first then `min`; higher: `min` first then `max` (a min above the old max is never written), then read the BPMP `rate` back (up to 2 s) and exit 1 if it differs. `off` widens the range again (the rate stays where it is). `status` never fails. `ExecStop` = `off`.
Fallback (`bpmp` mode, **opt-in**): `mrq_rate_locked=1` and write `rate` as the stock `jetson_clocks` does on T194. It bypasses the clk framework and the ICC floors, and the lock makes the kernel's own `clk_set_min_rate()` fail later, so it is off by default; if `/sys/kernel/debug/emc` is missing the unit fails with a clear message and the operator may flip the switch live in the booted system (`systemctl restart xavier-emc-pin`).
Tested on a simulated debugfs (a background loop clamps the BPMP rate to `[min,max]`): pin down, up, `max`, nearest-match (1066 -> 1065.6), refusal of 1500 and `abc`, `off`, comment parsing, missing directory (refuse), BPMP route lock/unlock.

**Rejected: DT `assigned-clock-rates` on the EMC node.** `drivers/base/platform.c:1367` makes a failing `of_clk_set_defaults()` fail the probe: a rate BPMP refuses would defer every interconnect consumer (eqos, usb, pcie, hda, display) on the first display boot, and it cannot be undone without a new DTB.

## 3. Network identity (DHCP lease 192.0.2.11)

### 3.1 Why the MAC is random
UEFI puts the MAC only in `/chosen/nvidia,ether-mac` (a string, `00:00:5e:00:53:01`); the ethernet node has no `local-mac-address`. NVIDIA's own drivers parse the string with `sscanf("%x:%x:...")` (L4T `kernel/nvidia/drivers/net/ethernet/nvidia/eqos/init.c eqos_get_mac_address_dtb()`, `nvethernet/ether_linux.c`); mainline stmmac ignores it. `tegra_eqos_probe` resets the EQOS (clearing the MAC registers), `stmmac_check_ether_addr` then ends in `eth_hw_addr_random`. E1 saw `7a:24:53:88:95:e6`, then networkd's persistent-random `00:00:5e:00:53:02`. The key's `20-wired.network` (Match `Name=eth0 en*`, `DHCP=ipv4`, `ClientIdentifier=mac`) makes the router's by-MAC reservation the lease.

### 3.2 Primary fix (E2a): systemd on the key
`stage_mainline_e1.sh config` writes
* `etc/systemd/network/10-eth0.link`: `[Match] Path=platform-2490000.ethernet` / `[Link] MACAddress=00:00:5e:00:53:01`. **Not** `Driver=`: udev matches `ID_NET_DRIVER` (the ethtool name, e.g. `st_gmac`), not `dwc-eth-dwmac`. The `ID_PATH` value is `[INFERENCE]` (platform device `2490000.ethernet`, as in the dmesg line of E1); it is checked on the board with `udevadm info /sys/class/net/eth0 | grep ID_PATH` (`e2_collect.sh` prints it);
* `etc/systemd/network/20-wired.network.d/10-xavier-mac.conf` (`[Link] MACAddress=`): networkd sets the same MAC itself if the `.link` did not match (kernel name `eth0` because of `net.ifnames=0`);
both are harmless on the stock-kernel label `arch-usb` (the same MAC the NVIDIA driver uses). `--mac` overrides (validated: lower-case, unicast, non-zero).

### 3.3 E2b alternative: kernel patch
`patches/linux/6.18/xavier-0001-net-stmmac-dwc-qos-take-the-MAC-from-chosen-nvidia-ether-mac.patch` (`series.boot-e2`): `tegra_eqos_chosen_mac()` reads the string `/chosen/nvidia,ether-mac` when `res->mac` is zero (`sscanf %hhx:`, `is_valid_ether_addr`, logs `MAC address <mac> from /chosen/nvidia,ether-mac`). Verified: applies, compiles, no warnings. Build: `VARIANT=e2 XAVIER_LOCALVERSION=-xavier2 KVER=6.18.63 PROFILE=boot ./build.sh all` (~28 min at 4 cpus [INFERENCE from E1], new tarballs, new sha256 and KREL: the stage script takes `KREL`/`SHA_BOOT`/`SHA_MODS` from the environment). It costs a second variable (a new kernel) in the display rung, and the `.link` already fixes the symptom, so it is **not** part of E2a; it matters from E3 on (no userspace dependence, works with other rootfs).

## 4. Display

### 4.1 DT: already complete (stock vs mainline, evidence)
`tegra194-p2972-0000.dts` (mainline 6.18) enables `display-hub@15200000`, dpaux 155c/155d/155e, sor0/sor1 (DP), **sor2 (HDMI)** with `hdmi-supply = <&vdd_hdmi>`, `nvidia,ddc-i2c-bus = <&ddc>` (`i2c@31c0000`, dpaux2) and `nvidia,hpd-gpio = <&gpio TEGRA194_MAIN_GPIO(M, 2) GPIO_ACTIVE_LOW>`, plus `cec@3960000` and `hda@3510000`; sor3/dpaux3 are disabled. The stock L4T DTB (`tegra194-p2888-0001-p2822-0000.dtb`, decompiled): same HPD GPIO (98 = M2), `nvidia,out-flags = <0x02>` (HOTPLUG_LOW: raw-low = connected, i.e. ACTIVE_LOW, and mainline `output.c` treats the logical value != 0 as connected), same DDC bus, same HDMI 5 V regulator GPIO. **No HDMI DT patch is needed**; E2's DTB is E1's.

### 4.2 Config: already complete
`TEGRA_HOST1X=m`, `DRM_TEGRA=m`, `SND_HDA_TEGRA=m`, `SND_HDA_CODEC_HDMI_TEGRA=m`, `DRM_FBDEV_EMULATION=y`, `FB_DEVICE=y`, `FRAMEBUFFER_CONSOLE=y`, `DRM_SIMPLEDRM=y` (fragment `32-mainline-display`). Modules autoload from OF aliases (`host1x` for `nvidia,tegra194-host1x`; `tegra_drm` for the vic/nvdec/display nodes; `tegra-drm.ko` depends on host1x, `drm_display_helper`, cec, `drm_dp_aux_bus`), signed with the key (`MODULE_SIG_FORCE=y`): no `modprobe` by hand. `CEC_TEGRA` is not set (not needed); `DYNAMIC_DEBUG` is not set; `nouveau=m` exists but nothing in E2 loads it (no GPU DT binding on 6.18 boot profile [INFERENCE]).

### 4.3 What will differ from a PC: memory and firmware
* **No display IOMMU on 6.18.** The DC nodes have no `iommus`, and the ISO SMMU (`iommu@10000000`) is `status = "disabled"`; Linux 7.3 adds `smmu_iso` plus `iommus = <&smmu_iso TEGRA194_SID_NVDISPLAY>`; stock L4T uses `iommus = <&smmu 0x09>`. Without a host1x IOMMU domain tegra-drm allocates GEM buffers with `dma_alloc_wc` (physically contiguous from CMA). `CONFIG_CMA_SIZE_MBYTES=32` would not hold a 4K XRGB fbdev (~33 MB), hence **`cma=256M` on L2** (32 GB RAM). Whether the display engine's DMA works with the ISO SMMU left as UEFI configured it is `[INFERENCE]` and the main technical risk of E2.
* VIC/NVDEC firmware is requested at runtime-resume (`vic_runtime_resume`), not at DRM bind, and only `nvidia/tegra194/xusb.bin` is built in: expect firmware warnings at the first use of VIC (not at bind). Not needed for display.
* tegra-drm only registers once **all** subdevices of the host1x client list probed (display-hub, dc, sor, dpaux, vic, nvdec); a missing one (clock/power domain/BPMP) leaves it waiting: `/sys/kernel/debug/devices_deferred` names it (failure ladder).
* UEFI passed no framebuffer in E1 (`display init failed`, no `/dev/fb*`): until `tegra-drm` binds the screen stays blank; the console on HDMI (`console=tty0`, fbcon) appears at the drm bind (~10 s into boot). The serial console is unchanged.

### 4.4 Contingencies (documented, not shipped)
* DC DMA faults (`arm-smmu`/`DECERR` lines, a black screen with a clean bind): second attempt with `arm_smmu.disable_bypass=0`, or backport the 7.3 `smmu_iso` + `iommus` change to the 6.18 DTS (an E2c patch, needs its own build and approval).
* HPD low/EDID empty although a monitor is plugged: `video=HDMI-A-1:1920x1080@60e` (force-enable with the built-in 1080p60 mode).
* 4K: HDMI 2.0 (>340 MHz clocks, scrambling) may fall back to 4K30 [INFERENCE]; E2 passes with 1080p.
* HDA ELD empty although video works: check `hda` clocks/`hdmi` audio routing in `dmesg | grep -i hda` and `/proc/asound/card*/eld#*`.

## 5. The two E1 findings

**`tegra-mc 2c00000.memory-controller: eqosw: write @0x7535f000: EMEM address decode error` (0.33 s).** `tegra_mc_probe` (`drivers/memory/tegra/mc.c`) unmasks `MC_INTMASK` (T194 intmask has `MC_INT_DECERR_EMEM`) before `devm_request_irq`; `tegra30_mc_handle_irq` prints once per status bit (ratelimited). The address is below the 2 GB DRAM base (0x80000000), so it is a stale error latched from UEFI's EQOS DMA that kept running (UEFI's network stack) until `tegra_eqos_probe` resets the EQOS ~8 s later. Assessment: **ignore**; pass criterion = at most one occurrence (`e2_collect.sh` counts it). Several occurrences or any `eqosr/eqosw` error after ~10 s would be a real DMA bug (E3+ stmmac patches).
**`mmc0: running CQE recovery` (8.4 s).** `drivers/mmc/core/core.c:553`, `pr_warn` in `mmc_cqe_recovery()` (stop transmission + discarding the queue); `sdmmc4` (`mmc@3460000`, `supports-cqe` at `tegra194.dtsi:1195`) holds only the bootloader/ESP and Arch never mounts it. Assessment: **ignore** for E2; revisit if it recurs or eMMC I/O errors appear; the optional DT knob `/delete-property/ supports-cqe;` is not applied (one more DTB change in an otherwise DTB-neutral rung).

## 6. The exact E2a delta

| Item | E1 (L1) | E2a (L2) |
|---|---|---|
| `Image` | `Image-6.18.63-xavier1`, sha256 `1f1a257d2e8d3e2326bf492d2fbb9ea4e72e41fcb9faddb7a56faf4285f32357` | **same file** (no re-staging) |
| DTB | padded, sha256 `cb9ffc1d3dbe313a6a5f1b3ff62fcdade8bcea6c288c8ca9e77a0eaa4264be2f` | **same file**; a rebuilt E2 DTB is identical (unpadded `40dd7f29...bd0`) |
| modules | `<key>/usr/lib/modules/6.18.63-xavier1` | same; `host1x`, `tegra-drm`, `snd_hda_tegra`, `snd_hda_codec_hdmi` etc. now autoload |
| extlinux | label `arch-mainline-L1` | + label `arch-mainline-L2` (block markers `# BEGIN/END xavier-arch-mainline-L2`), L1 kept; menu digits `0 primary [DEFAULT]`, `1 arch-usb`, `2 L1`, **`3 L2`** (4 labels, the limit is 10) |
| cmdline | `... console=tty0 console=ttyTCU0,115200n8 net.ifnames=0 efi=noruntime loglevel=7 modprobe.blacklist=tegra_drm,host1x` | the same **without the blacklist, plus `cma=256M`** |
| key rootfs | nothing | overlay of `stage_mainline_e1.sh config` (below) |
| APP / UEFI / partitions | - | untouched |

L2 block (`apply_extlinux_label.sh render --target mainline-l2`):
```
LABEL arch-mainline-L2
      MENU LABEL Arch Linux ARM (USB key, mainline 6.18.63-xavier1, E2 display)
      LINUX /boot/omarchy/mainline-6.18.63/Image-6.18.63-xavier1
      FDT /boot/omarchy/mainline-6.18.63/tegra194-p2972-0000.dtb
      APPEND root=PARTUUID=a0000000-0000-4000-8000-000000000011 rw rootwait rootfstype=ext4 console=tty0 console=ttyTCU0,115200n8 net.ifnames=0 efi=noruntime loglevel=7 cma=256M
```
Unchanged on purpose: `efi=noruntime` (E1b is a separate approval), no `panic=` (hang + cold power-cycle is the conservative path, report 14 section 4), no `earlycon`. `add --target mainline-l2` refuses (verify step) an L2 whose APPEND still blacklists `tegra_drm` unless `--extra-args` carries it (the fallback of section 9).

Key overlay (all files carry the marker `managed by stage_mainline_e1.sh config`; atomic, idempotent; a same-named file without the marker is refused; `unconfig` removes exactly these; verified on the loop fixture incl. byte-identical restore):

| File on the key | Purpose |
|---|---|
| `etc/systemd/network/10-eth0.link` | MAC pin (section 3.2) |
| `etc/systemd/network/20-wired.network.d/10-xavier-mac.conf` | same MAC, networkd fallback |
| `usr/local/sbin/xavier-emc-pin` (0755) | EMC pin tool (section 2.3) |
| `etc/systemd/system/xavier-emc-pin.service` + `multi-user.target.wants/` symlink | runs it at boot on `*xavier*` kernels only |
| `etc/xavier/emc-pin.conf` | `EMC_PIN_MHZ=1331`, created once, never refreshed (except `--replace`) |
| `etc/systemd/system/nvpmodel.service.d/10-xavier-mainline.conf` | `ConditionKernelVersion=!*xavier*`: the stock-5.10 unit that failed in E1 is skipped on the mainline labels (the stock label is unaffected); only if the unit exists. `modules-load.d/nv.conf` is NOT touched (it belongs to the stock label) |

## 7. Expected dmesg / journal (patterns `[INFERENCE]`; the E1 baseline is report 14 section 7)

In order, after the E1 lines (serial and `dmesg`):
1. `host1x 13e00000.host1x: ...` / `tegra-drm`-related probe lines for display-hub, `tegra-dc`, `tegra-sor 15b40000.sor`(HDMI), `tegra-dpaux`, `tegra-vic`, `tegra-nvdec`; no `deferred probe pending` for `31c0000.i2c` any more (the E1 line disappears).
2. `[drm] Initialized tegra 1.0.0 ... minor 0` and, once HPD/EDID are read, the fbdev line `fb0: tegradrmfb frame buffer device` / `Console: switching to colour frame buffer device ...` (mode of the monitor, e.g. 240x67 at 1080p).
3. HDA: `tegra-hda 3510000.hda` card with HDMI PCMs (E1 already had the card without a monitor), then ELD lines/`/proc/asound/card*/eld#*` appear once a monitor is connected.
4. `tegra-vic`/`nvdec` `Direct firmware load ... failed` only at first use (not expected at bind).
5. `dwc-eth-dwmac 2490000.ethernet`: on E2a the probe line still shows a random MAC (`7a:24:...`, before udev runs); then `10-eth0.link` sets `00:00:5e:00:53:01` and `addr_assign_type` becomes `3` (set by userspace). On E2b the probe line itself prints `device MAC address 00:00:5e:00:53:01` (and `MAC address ... from /chosen/nvidia,ether-mac`), type 0. `net.ifnames=0` keeps the name `eth0`.
6. `xavier-emc-pin: EMC pinned at 1331200000 Hz (range min=1331200000 max=1331200000)` in `journalctl -u xavier-emc-pin`.
7. Same as E1 and acceptable: one `EMEM address decode error` (0.33 s), one `mmc0: running CQE recovery`, `regulatory.db`, `bpf-restrict-fs`, `zram_generator`, `nv-update-verifier` URL, `sync_state() pending` lines, `Running at unlisted initial frequency`, `OPP tables missing` x4. **Gone:** `nvpmodel.service` failed (so `is-system-running` may be `running`, not `degraded` [INFERENCE: if nothing else fails]).
8. New and not acceptable: `arm-smmu` faults, `DECERR`/`EMEM` lines after 1 s, `drm`/`tegra-dc` `timeout`/`flip_done`, `icc_set_bw` errors, any `BUG`/`Oops`/`Call trace`.

## 8. Pass criteria (E2a)

Automatic ones are lines of `e2_collect.sh` ("CHECK ... PASS/FAIL"); the soak = `--soak 600 30`.

| # | Criterion | How |
|---|---|---|
| 1 | Boots to the serial login, ssh works with the Arch host key `<SSH_HOSTKEY_FP_2>` | serial `login:`; `ssh-keyscan` fingerprint check |
| 2 | the tegra DRM card node (`card1` here: `by-path/platform-13e00000.host1x-card`; `card0` is simpledrm until tegra-drm replaces it) exists; a render node is informational (**`renderD128` exists**, section 14) | CHECK `dri tegra card` / `dri render node` |
| 3 | `host1x` and `tegra_drm` loaded, `devices_deferred` empty of display devices | `lsmod`, CHECK |
| 4 | HDMI connector `connected`, EDID read (modes listed) and a **mode set**: the monitor shows the console (fbcon) and then a `modetest` test pattern | CHECK `connector connected`/`HDMI mode list`/`fb0`; operator confirms the picture; `modetest -M tegra -s <connector>:1920x1080` |
| 5 | HDMI audio: an HDA card, ELD valid once the monitor is connected | CHECK `audio cards`; `aplay -l`, `eld#*` |
| 6 | `eth0` MAC `00:00:5e:00:53:01` and IPv4 **192.0.2.11**, 1 Gbps | CHECK `eth0 MAC`/`eth0 IPv4`, `ethtool` |
| 7 | EMC pinned: BPMP `rate` = 1331200000 and `min_rate` = `max_rate` = 1331200000 in `/sys/kernel/debug/emc`, unchanged for 10 min | CHECK `EMC rate`, soak |
| 8 | 10 min stability: no new `err`/`warn`, no EMC/connector/eth0 change, `systemctl --failed` empty (apart from known cosmetics), temps sane | `--soak 600 30` -> `SOAK RESULT: stable` |
| 9 | The two E1 findings do not worsen: <= 1 `EMEM address decode error`, <= 1 CQE recovery | CHECKs |
| 10 | `nvbootctrl verify` exit 0 on the way out; back on Ubuntu: slot A `00000000`, `/boot/Image` `29ba7487...`, `/boot/initrd` `b9001f2e...` unchanged | `e1_collect.sh --verify`; Ubuntu-side snapshot |

Partial results are reported as such: e.g. 1-3, 6, 7 PASS and 4 FAIL (blank screen) is a legitimate E2 result that decides the contingency, not a reason to retry.

## 9. Failure ladder

| Observation | Meaning | Action |
|---|---|---|
| Hang/silence after the kernel banner, or hang when tegra-drm binds | display driver crash/stall | cold power-cycle (Main), Ubuntu default; report the serial log; second attempt (own approval): L2 with `--extra-args 'modprobe.blacklist=tegra_drm,host1x'` and `modprobe host1x; modprobe tegra-drm` by hand over serial |
| Boot fine, no `/dev/dri` | `tegra-drm` waiting for a subdevice | `cat /sys/kernel/debug/devices_deferred`, `dmesg \| grep -iE 'tegra-drm\|host1x\|deferred'`, `lsmod`; report |
| `/dev/dri/card0`, connector `disconnected` | no monitor/HPD polarity/5 V supply | check the cable, `cat /sys/class/drm/*/status`, `gpioget`/`/sys/kernel/debug/gpio` line M2; fallback cmdline `video=HDMI-A-1:1920x1080@60e` (own approval) |
| Connected, modes empty | DDC/EDID read fails (i2c@31c0000, dpaux2) | `dmesg \| grep -i ddc\|edid`; `video=...e` |
| Mode set works, picture black/garbled, or SMMU/DECERR lines | display DMA vs the unconfigured ISO SMMU (section 4.3) | `arm_smmu.disable_bypass=0` or the 7.3 `smmu_iso` backport (E2c) |
| fbdev allocation failure (`cma`/`-ENOMEM`) | 4K XRGB too large | `cma=` bigger, or 1080p (`video=...`) |
| MAC still random / IP != .145 | `.link` did not match (`ID_PATH`) | the networkd drop-in should have set it; compare `udevadm info` / `networkctl`; if both failed, set `ip link set eth0 address` by hand over serial and report the `ID_PATH`; E2b patch is the structural fix |
| `xavier-emc-pin.service` failed: `/sys/kernel/debug/emc did not appear` | BPMP lacks `MRQ_EMC_DVFS_LATENCY` | `EMC_FALLBACK_BPMP=1` in `/etc/xavier/emc-pin.conf` + `systemctl restart xavier-emc-pin` (opt-in route, section 2.3); report |
| EMC reads 1600 although pinned | write refused/clamped | `journalctl -u xavier-emc-pin`, `xavier-emc-pin status`, `clk_summary` |
| ssh unreachable but serial works | network identity | serial `ip -br a`, `networkctl`, section 3 |
| `systemctl --failed` shows `xavier-emc-pin` | see above | the criteria 6/8 still evaluated |

## 10. Abort and rollback

Abort criteria (stop, restore Ubuntu, report; **no second boot without a new approval**): the same as report 14 section 5 (any hash change of `/boot/Image`/`/boot/initrd`; `RootfsStatusSlotA != 00000000` on Ubuntu; stage/label verification failure; no serial capture; first hang or failed boot; Ubuntu not default), plus: the screen or the board behaves in a way that risks hardware (smoke, sustained temperature above the ones of E1 +20 C), and **MAXN/nvpmodel/EMC values above 1600 MHz were not applied**.
Rollback: warm `systemctl reboot` from Arch with no key pressed -> default Ubuntu (the `pick` watcher is one-shot); a hang -> Main's cold power-cycle (clears the retry scratch count). Everything is undoable on the board without the key:
```bash
sudo bash /tmp/e2/apply_extlinux_label.sh remove --target mainline-l2    # drops only the L2 block; L1/arch-usb/primary byte-identical
sudo bash /tmp/e2/stage_mainline_e1.sh unconfig                          # removes exactly the 6 overlay files + symlink (key mounted rw, fsck -fn)
sudo bash /tmp/e2/stage_mainline_e1.sh unstage                           # E1 files too (APP dir + key modules), only if the whole mainline track is abandoned
```
The overlay is harmless to leave (every file is conditional on `*xavier*` kernels or equal to what the stock path does) and the L2 label is inert while Ubuntu is default.

## 11. Ready-to-run command list (needs Main's GO; one boot)

Notation as in report 14: `M='ssh -i ~/.ssh/<ANSIBLE_KEY> builder@192.0.2.50'`, `B=xavier`, `P=a0000000-0000-4000-8000-000000000011`, repo scripts `xavier_os/scripts/usb/`. `/tmp/e1` on the board does not survive the E1 reboot cycle: scripts go to `/tmp/e2`. The E1 files on APP, the key's modules and the L1 label are still in place (re-verified in step 0).

**0. Preflight (read only)**
```bash
ssh $B 'uname -r; systemctl is-system-running; sudo nvbootctrl dump-slots-info; sudo xxd /sys/firmware/efi/efivars/RootfsStatusSlotA-781e084c-a330-417c-b678-38e696380cb9;
        sha256sum /boot/Image /boot/initrd /boot/omarchy/mainline-6.18.63/*; lsblk -o NAME,TRAN,LABEL,PARTUUID | grep -E "sd|nvme0n1p1 "; pgrep -af "llama|vulkan" || echo no-benchmark-running'
# expected: 5.10.216-tegra, running, slots normal, 00000000, /boot/Image 29ba7487..., /boot/initrd b9001f2e..., Image 1f1a257d..., DTB cb9ffc1d..., key present, nothing running
XAVIER_HOST=xavier ./scripts/probe/probe.sh docs/research/state-snapshots/pre-e2-20261111.txt; ssh $B 'echo "=== e2 extras ==="; cat /proc/cmdline; sha256sum /boot/extlinux/extlinux.conf; cat /boot/extlinux/extlinux.conf' >> docs/research/state-snapshots/pre-e2-20261111.txt
```
**1. Copy, overlay, label** (Ubuntu stays DEFAULT)
```bash
ssh $B 'mkdir -p /tmp/e2' && scp xavier_os/scripts/usb/{stage_mainline_e1.sh,apply_extlinux_label.sh,e1_collect.sh,e2_collect.sh} $B:/tmp/e2/
ssh $B 'sudo bash /tmp/e2/stage_mainline_e1.sh status'                       # E1 files + key modules present
ssh $B 'sudo bash /tmp/e2/stage_mainline_e1.sh config'                       # 6 files + symlink, "overlay verified", fsck -fn clean (second run: all "keep")
ssh $B "sudo bash /tmp/e2/apply_extlinux_label.sh add --target mainline-l2 --partuuid $P --dry-run"    # diff = the L2 block only
ssh $B "sudo bash /tmp/e2/apply_extlinux_label.sh add --target mainline-l2 --partuuid $P && sudo bash /tmp/e2/apply_extlinux_label.sh status --target mainline-l2 && sync"   # L2 = digit 3
```
**2. Serial** (new log, one-shot watcher for digit 3)
```bash
$M 'bash ~/xavier-build/e1_serial.sh start e2-mainline'
$M 'nohup bash ~/xavier-build/e1_serial.sh pick 3 400 >/dev/null 2>&1 &'
```
**3. Boot**
```bash
ssh $B 'sync; sudo reboot'
$M 'bash ~/xavier-build/e1_serial.sh await "Press 0-" 150'; $M 'cat ~/xavier-build/serial/pick.out'            # "sent 3 ..."
$M 'bash ~/xavier-build/e1_serial.sh await "Linux version 6.18.63-xavier1" 90'
$M 'bash ~/xavier-build/e1_serial.sh await "Initialized tegra|tegra-drm|fb0" 120' || true                       # informational (patterns [INFERENCE])
$M 'bash ~/xavier-build/e1_serial.sh await "login:" 180'; $M 'bash ~/xavier-build/e1_serial.sh show 100'
```
Thresholds as in report 14: no `Linux version` within 90 s of the key, no log byte for 90 s, or no login 180 s after the banner = hang: press nothing, ask Main for a cold power-cycle. The monitor should show the console shortly before the login.
**4. Arch checks**
```bash
ssh-keyscan -t ed25519 192.0.2.11 > /tmp/arch_hostkey; ssh-keygen -lf /tmp/arch_hostkey                    # <SSH_HOSTKEY_FP_2>
A='ssh -o UserKnownHostsFile=/tmp/arch_hostkey -o ServerAliveInterval=15 -i ~/.ssh/<BOARD_KEY> user@192.0.2.11'
$A 'sudo bash -s' < xavier_os/scripts/usb/e2_collect.sh > docs/research/state-snapshots/post-e2-20261111.txt    # the CHECK lines at the end
$A 'sudo pacman -S --needed --noconfirm libdrm alsa-utils'                                                      # only on the key; modetest/aplay [INFERENCE: modetest ships in libdrm]
$A 'sudo timeout 15 modetest -M tegra -s "$(modetest -M tegra -c | awk "\$3==\"connected\"{print \$1; exit}")":1920x1080'   # operator: SMPTE bars on the monitor
$A 'sudo bash -s' < xavier_os/scripts/usb/e2_collect.sh >> docs/research/state-snapshots/post-e2-20261111.txt   # again after modetest (display state)
$A 'sudo xavier-emc-pin status; sudo xavier-emc-pin set 1600; sudo xavier-emc-pin set 1331'                    # live toggle inside the stock cap range; never above 1600
$A 'sudo bash -s -- --soak 600 30' < xavier_os/scripts/usb/e2_collect.sh | tee -a docs/research/state-snapshots/post-e2-20261111.txt   # 10 min
$A 'sudo bash -s -- --verify' < xavier_os/scripts/usb/e1_collect.sh | sed -n '/nvbootctrl verify/,$p' >> docs/research/state-snapshots/post-e2-20261111.txt   # once
$A 'sudo dmesg' > /tmp/e2-dmesg.txt; $A 'sudo journalctl -b --no-pager' > /tmp/e2-journal.txt                  # kept out of git
```
**5. Rollback and post-state**
```bash
$A 'sudo systemctl reboot'                                                                                       # warm, no key pressed: default Ubuntu
ssh $B 'uname -r; sudo xxd /sys/firmware/efi/efivars/RootfsStatusSlotA-781e084c-a330-417c-b678-38e696380cb9; sudo nvbootctrl dump-slots-info; sha256sum /boot/Image /boot/initrd; cat /proc/cmdline; sudo bash /tmp/e2/apply_extlinux_label.sh status'
# labels L1/L2 stay (not DEFAULT) unless Main says otherwise; undo commands: section 10
```
Retry-counter budget as in report 14 section 4: two L4TLauncher starts (Ubuntu -> L2, Arch -> Ubuntu); a hang costs one start and a cold cycle.

## 12. Optional E2b (only if Main wants the patch in the kernel)
```bash
M 'cd ~/xavier-build/mainline/tool && VARIANT=e2 XAVIER_LOCALVERSION=-xavier2 KVER=6.18.63 PROFILE=boot nice -n 19 ./build.sh all'    # ~28 min at 4 cpus [INFERENCE]
# then: new tarballs (names ...-boot-6.18.63-xavier2...), new sha256 -> KREL=6.18.63-xavier2 SHA_BOOT=... SHA_MODS=... stage_mainline_e1.sh stage;
# apply_extlinux_label.sh add --target mainline-l2 --krel 6.18.63-xavier2 (the Image name follows); the 7.3.4 apply of the patch is untested.
```
It changes the kernel (a second variable), so run it after a clean E2a, not instead of it.

## 13. Open points and `[INFERENCE]` list (written before the run; section 14 says which were resolved)
* `/sys/kernel/debug/emc` exists on this board (BPMP `MRQ_EMC_DVFS_LATENCY`), and its table; ICC floors vs the pin.
* `ID_PATH` of eth0 = `platform-2490000.ethernet` (the networkd drop-in covers it).
* Display DMA with the ISO SMMU disabled; all tegra-drm subdevices probe; no render node; first-use VIC/NVDEC firmware warnings; 4K behaviour.
* Dmesg patterns in section 7; `modetest` in `libdrm`; `is-system-running` becomes `running`.
* The 7.3.4 apply of `xavier-0001`; cost of the `-xavier2` build.
* Whether Arch's `nvbootctrl verify` restores the retry scratch count (report 14 section 7.6, still open).

## 14. Results of the E2a run (2026-11-11 23:16-23:35 UTC board clock; snapshots dated 20261112 by Main's request)

**Outcome: PASS, first and only attempt.** Approved by Main/the user (GO for E2a, one boot, a monitor plugged into HDMI). Nobody watched the screen (the user was asleep): the HDMI evidence is the kernel's own connector/EDID/CRTC state read from sysfs and `modetest`, not a visual check. No retry, no hang, no cold power-cycle. Evidence: `docs/research/state-snapshots/pre-e2-20261112.txt` (probe + extras, Ubuntu before), `post-e2-20261112.txt` (Arch-side `e2_collect.sh`, extras, live EMC toggle, 10-minute soak, `nvbootctrl verify`, Ubuntu after rollback). Full serial capture on build-host `~/xavier-build/serial/e2-mainline-20261111T231645Z.log`; the full `dmesg` (905 lines) and `journalctl -b` stay out of git (build-host `~/xavier-build/E2Prep/e2-run/`).

### 14.1 What was done (section 11, as written; deviations noted)
1. Preflight: Ubuntu 5.10.216-tegra, `degraded` only because of `fwupd-refresh.service` (pre-existing, unrelated), `MODE_15W_DESKTOP`, slots `normal`/`normal`, `RootfsStatusSlotA` `07 00 00 00 | 00 00 00 00`, `/boot/Image` `29ba7487...`, `/boot/initrd` `b9001f2e...`, E1 `Image` `1f1a257d...` and DTB `cb9ffc1d...` in place, key present, nothing running; pre snapshot written.
2. `stage_mainline_e1.sh config`: 6 files + symlink written, "overlay verified", `e2fsck -fn` clean (only the old "extent tree could be narrower" hint). `apply_extlinux_label.sh add --target mainline-l2`: the dry-run diff was the L2 block only; real add; menu `0 primary [DEFAULT]`, `1 arch-usb`, `2 L1`, `3 L2`.
3. New serial log `e2-mainline`, one-shot `pick 3`; `sudo reboot` (23:16:51); the picker sent `3` at 23:17:27 (39 s later); `login:` at kernel time 42 s; ssh worked at once, host key `<SSH_HOSTKEY_FP_2>`.
4. Deviation: `modetest` needed `libcairo` and `aplay` was missing, so `sudo pacman -S --needed --noconfirm cairo alsa-utils` was run **on the key** (it has network; this is a change of the key's package set that `unconfig` does not revert; `libdrm`'s `modetest` was already there).
5. Collection (`e2_collect.sh`), modesets with `modetest`, live EMC toggle, `--soak 600 30`, `e1_collect.sh --verify` (once), dmesg/journal saved; then `systemctl reboot` from Arch (23:33:13, no key pressed): Ubuntu answered ssh at 192.0.2.11 at 23:34:55.

### 14.2 Pass criteria (section 8)
| # | Result |
|---|---|
| 1 boot + ssh | **PASS**: serial login ~42 s after the kernel start, ssh with the Arch host key; `is-system-running` = **`running`**, `systemctl --failed` empty (E1: `degraded` because of `nvpmodel`: the drop-in skipped it, as predicted) |
| 2 DRM nodes | **PASS, but not as predicted**: `/dev/dri/card1` (the tegra card, `by-path/platform-13e00000.host1x-card`) and **`/dev/dri/renderD128`** (`...-render`) exist; there is **no `card0`**. UEFI did hand over a framebuffer this time: `simpledrm` took minor 0 at 3.77 s (`fb0: simpledrmdrmfb`, 240x67 console = 1080p), `tegra-drm` replaced it at 27.6 s (`[drm] Initialized tegra 1.0.0 for drm on minor 1`, `fb0: tegradrmfb frame buffer device`, console 480x135 = 4K). E1 saw no framebuffer, most likely because no monitor was attached then [INFERENCE]. The render node is the tegra display/host1x one (not the GPU) |
| 3 modules | **PASS**: `host1x`, `tegra_drm` loaded by alias; `/sys/kernel/debug/devices_deferred` empty (the E1 `31c0000.i2c ... pinmux-off` line is still logged at 20.7 s, before the bind, and resolved at the bind); no VIC/NVDEC firmware message appeared |
| 4 HDMI | **PASS (state evidence)**: `card1-HDMI-A-1` `status=connected`, `enabled`, `dpms=On`, EDID 256 bytes (sha256 `e9d9004b...`; manufacturer LG, **"LG TV SSCR2"**, a TV), 48 modes, preferred **3840x2160 @ 60.00 Hz (594 MHz pixel clock)**; CRTC 39 active at 3840x2160 with fbcon's framebuffer (`fb0 tegradrmfb 3840,2160`, 32 bpp). `modetest -M tegra -s 67:1920x1080@XR24` and `-s 67:3840x2160-60@XR24`, each held 8 s: accepted, **no dmesg line**, fbcon's mode restored afterwards. DP-1/DP-2 `disconnected` (nothing plugged). 4K120 modes are listed by the EDID (1188 MHz clock); not tried. Whether the picture is correct on the screen is **not observed** |
| 5 audio | **PASS (enumeration)**: `card0 HDA` (4 HDMI PCMs) and `card1 APE`; ELD valid on PCM 8 with `monitor_name LG TV SSCR2`, `support_ai 1`; no sound was played |
| 6 network | **PASS**: `eth0` `00:00:5e:00:53:01`, `addr_assign_type 3`, **192.0.2.11/24**, `networkctl`: Link File `/etc/systemd/network/10-eth0.link`, Network File `20-wired.network` + the drop-in (redundant, harmless). `udevadm`: `ID_PATH=platform-2490000.ethernet` (the prediction held), `ID_NET_LINK_FILE=10-eth0.link`, `ID_NET_DRIVER=st_gmac`. The probe line still printed a random MAC (`00:00:5e:00:53:03`, 8.1 s) as expected for E2a; udev replaced it |
| 7 EMC | **PASS**: `/sys/kernel/debug/emc` **exists** (table 204 / 408 / 665.6 / 800 / 1065.6 / 1331.2 / 1600 / 1866 / 2133 MHz = the predicted one); `xavier-emc-pin.service` finished at 23:17:58 (before the login), `EMC pinned at 1331200000 Hz (range min=1331200000 max=1331200000)`, BPMP `rate` 1331200000; **mechanism: the debugfs `min_rate`/`max_rate` route; the BPMP fallback was not needed or enabled**. Live toggle: 1600 -> 1065.6 -> 1331.2 MHz, each read back exactly, eth0 and HDMI unaffected, no `icc` lines. `mrq_rate_locked` stayed 0 |
| 8 soak | **PASS**: `--soak 600 30`: 20 samples, EMC 1331200000 constant, 1 connector connected, MAC and carrier unchanged, max temperature 45.5-46 C, **no new kernel `err`/`warn` line**: `SOAK RESULT: stable for 600s` |
| 9 E1 findings | **PASS**: 1 `EMEM address decode error` (0.34 s, `eqosw @0x7535f000`, identical to E1), 1 `mmc0: running CQE recovery` (8.6 s) |
| 10 verify / rollback | **PASS**: `nvbootctrl verify` rc 0 (`Info: variable BootChainFwStatus is not found.`; `dump-slots-info` fails under `efi=noruntime` as in E1). Ubuntu after the warm reboot: `5.10.216-tegra`, **192.0.2.11**, `running`, slots `normal`/`normal`, `RootfsStatusSlotA/B` `07 00 00 00 | 00 00 00 00`, `/boot/Image` `29ba7487...` and `/boot/initrd` `b9001f2e...` unchanged, `nv-l4t-bootloader-config` exit 0, `MODE_15W_DESKTOP`, `DEFAULT primary`, `TIMEOUT 30`, labels `primary`, `arch-usb`, `arch-mainline-L1`, `arch-mainline-L2` kept |

### 14.3 Questions asked by Main
* **eth0 back on 192.0.2.11?** Yes, from the first DHCP exchange, with the real MAC, by the `.link` file (E2b's kernel patch is not needed for this).
* **EMC achieved, which mechanism?** 1331.2 MHz via `/sys/kernel/debug/emc/{min,max}_rate` written by `xavier-emc-pin` (clk_set_min/max_rate on the BPMP clock); stable for 10 minutes and across the live toggle; not MAXN, not above the 1600 MHz boot rate.
* **HDMI result?** Connected, EDID read, 4K60 mode set and fbcon console active, two extra modesets accepted; visual confirmation missing.
* **Render node?** Yes, `/dev/dri/renderD128` (tegra display/host1x render node, section 14.2 row 2).
* **SMMU / display DMA faults?** None: no `arm-smmu`, `DECERR`, `flip_done`, `underflow`, `icc` or `Call trace` line in the whole `dmesg` after the E1-known EMEM one; `CmaTotal 262144 kB`, `CmaFree 217060 kB` after boot: ~45 MB of CMA is in use, consistent with the ~33 MB 4K fbdev buffer being a contiguous CMA allocation (section 4.3) [INFERENCE for the attribution]. `13e00000.host1x` was put into an iommu group of the main SMMU at 3.64 s; the display engine itself worked with the ISO SMMU left disabled.
* **Contingency needed?** **None**: no `arm_smmu.disable_bypass=0`, no 7.3 `smmu_iso` backport (E2c), no `video=...e`, no `cma=` change. The section 4.4 list stays as a reference only.
* **Soak?** Stable, section 14.2 row 8.

### 14.4 Warnings and errors of this boot (all of `dmesg -l err,warn`: 2 + 7)
Identical to E1 section 7.5 minus the gone ones: `EMEM address decode error` (err), `bpf-restrict-fs` (err), `mmc0: running CQE recovery`, `rdinit=/init` (normal without initramfs), `nv-update-verifier.service:3` Invalid URL x2, `31c0000.i2c deferred probe pending` (resolved at the bind), `zram_generator zstd`, `regulatory.db`. Not present any more: `nvpmodel.service` failure. New and unexpected: none.

### 14.5 Deviations from the predictions of sections 4-8 and follow-ups
* The tegra DRM card is `card1`, not `card0` (simpledrm held minor 0 first), and tegra-drm **does** expose `renderD128`. `e2_collect.sh` now looks the card up by `by-path/platform-13e00000.host1x-card` (the run used the old check, which printed `FAIL dri card0` and `INFO renderD128`; the snapshot keeps that output).
* UEFI provided a simple framebuffer when a monitor is attached (E1: none), so the screen shows a UEFI console from 3.8 s and tegra-drm takes over at ~27 s.
* The key now carries `cairo` and `alsa-utils` (and dependencies) installed with pacman for `modetest`/`aplay`.
* Still open: visual confirmation of the picture; HDMI audio playback; 4K120 modes; ICC floors vs lower pins were only exercised down to 1065.6 MHz (no error); `-xavier2`/E2b was not built (Main: do not); VIC/NVDEC runtime firmware (first use); the 7.3.4 apply of `xavier-0001`; whether Arch's `nvbootctrl verify` restores the retry scratch count (report 14 section 7.6).
* Retry budget: two L4TLauncher starts (Ubuntu -> L2, Arch -> Ubuntu), no cold cycle.
