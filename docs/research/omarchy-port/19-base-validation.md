# 19 - Base-system validation suite: what must be true before and after Omarchy

Author: BaseValidation, 2026-11-12. Goal (user, 2026-11-12): "validate all the base things we need also, make it so the install setup is reproducible".
Scope: the **base** the Omarchy desktop stands on (boot chain, bootloader/UEFI slots, kernel, identity, network, NVMe, power/thermal, GPU/CUDA, display,
audio, USB, services, packages, security posture, and Omarchy itself). Reproducibility of the *install* is report 18 / ADR 0012 (ReproPipeline,
OmarchyInstall); this report is the gate that says whether what they produce is healthy, and the tool that proves it again after every change.
Code: `xavier_os/validate/` (README there). Commits: see `git log -- xavier_os/validate docs/research/omarchy-port/19-base-validation.md`.

**State of this document:** suite written, shellchecked and fixture-tested (section 5: 5 profiles, 1173 assertions green on macOS, Ubuntu 20.04 and Arch
containers). **Not yet run on the board** - the first board run is section 9 (Run log), filled after Main releases the board.

## 1. Why a suite and not a checklist in prose

Every earlier report ended with a hand-run list of commands and a prose verdict (`verify_nvme_arch.sh` for the migration, `phase_a_tests.sh` for CUDA,
section 7.7 of report 14 for the mainline entries). Each is right for its moment and none can be rerun after the next change. The suite turns the
union of them into **one catalogue of 131 checks** (126 executable, 5 `planned` for E3/E4/E5), each with an ID, a severity, a procedure and a pass
criterion, and runs all of them in seconds (plus a one-time CUDA build for GPU-03..05, and ~3 min more with `--bench` for the llama-bench regression check).

| rule | reason |
| --- | --- |
| read-only; writes only `/tmp`, `/var/tmp` (CUDA binary cache) | the board is single-copy hardware; `nvbootctrl verify` is **never** called (on stock it writes the UEFI retry-counter variable), UEFI-01 judges the unit `nv-update-verifier.service` instead |
| plain bash + coreutils + awk (mawk ok), no jq/python | the board must not need extra packages to be validated; the baseline files are flat JSON parsed with awk |
| profile per boot entry (`primary`, `rescue`, `mainline-l1/l2/l3`) with auto-detection | the entries legitimately differ (stock has nvgpu and 4 cores, mainline has DRM and 8 cores, the key has another root): one catalogue, per-profile applicability and baselines |
| expected values live in `baselines/*.json` with a `_comment` citing the snapshot/report they came from | a change of the base is a one-line, reviewable diff; no magic numbers in code |
| known-benign log noise is an **allowlist with a max count and a reason**, not a grep -v | "1 EMEM decode error" is accepted, "2" is a finding (SVC-03) |
| accepted risks are WARN, never FAIL and never silent | the user declined ssh hardening (2026-11-11) and granted NOPASSWD sudo (2026-08-05): SEC-05/SEC-11 record them as WARN, a FAIL there would train everyone to ignore the exit code |
| exit 0/1/2 = no FAIL / a FAIL / a check crashed | a crashed check (ERROR) is not allowed to look like a pass: the runner detects an aborted check, a missing function and a check that recorded nothing |

Severity: **blocker** rows report FAIL (exit 1), **warn** rows report WARN (exit 0, or 1 with `--strict`). A check may downgrade itself to WARN for a
known accepted deviation (e.g. KERN-11 lockdown `none`), never upgrade.

## 2. Profiles

| profile | boot entry | kernel | notes |
| --- | --- | --- | --- |
| `primary` | `primary` (default) | stock 5.10.216-tegra | CUDA 12.2 compat, nvgpu, 4 cores (MODE_15W_DESKTOP), `root=/dev/nvme0n1p1` |
| `rescue` | `arch-usb` | stock 5.10.216-tegra | USB key rootfs (PARTUUID `9d816ae7-...`); the NVMe boot tree is read from `$XAVIER_APP_ROOT` (default `/mnt/xavier-nvme-app`), BOOT checks SKIP without it |
| `mainline-l1` | `arch-mainline-L1` | 6.18.63-xavier1 | boot only, `modprobe.blacklist=tegra_drm,host1x` |
| `mainline-l2` | `arch-mainline-L2` | 6.18.63-xavier1 | display/audio/USB, `cma=256M`, EMC pinned to 1331 MHz |
| `mainline-l3` | (planned, E3) | 6.18.63-xavier1-gpu | OOT nvgpu; the GPU-20..23 rows are `planned` and always SKIP until E3/E4/E5 land |

`xavier-validate --profile auto` reads `/proc/sys/kernel/osrelease` and `/proc/cmdline`: `5.10.*` is `primary` (or `rescue` when the root is the key's PARTUUID),
`6.*-gpu` is `mainline-l3`, other `6.*` is L1 when `tegra_drm` is blacklisted and L2 otherwise.

## 3. The checklist

Generated from `xavier_os/validate/catalogue.tsv` by `xavier-validate --list --md --profile all` (the catalogue is the source of truth; this table is a copy at the
commit of this report). Groups: BOOT (extlinux, artifacts, roots, rescue), UEFI (slots, retry counter, runtime services), KERN (release, taint, config,
modules, boot time), IDENT (hostname, host key, user, time, locale), NET, STOR, PWR, GPU, DISP, AUD, USB, SVC, PKG, SEC, OMA.

| ID | Profiles | Sev | Kind | What | How to test | Pass criterion |
|---|---|---|---|---|---|---|
| BOOT-01 | all | blocker | file | extlinux.conf is structurally valid | `parse /boot/extlinux/extlinux.conf (on the rescue key: the APP mounted at $XAVIER_APP_ROOT)` | one DEFAULT; 1..10 unique labels; DEFAULT names a label; every LINUX/INITRD/FDT file exists |
| BOOT-02 | all | blocker | file | DEFAULT boot label is primary | `ext_default of extlinux.conf` | DEFAULT == baseline boot.default (primary) |
| BOOT-03 | all | blocker | file | expected boot labels present and in menu order | `label list of extlinux.conf` | primary, arch-usb, arch-mainline-L1, arch-mainline-L2 present in that order; extra labels are noted |
| BOOT-04 | all | blocker | file | stock Image and initrd are hash-stable | `sha256sum /boot/Image /boot/initrd` | equal to baseline boot.stock_image_sha256 / boot.stock_initrd_sha256 (29ba7487.. / b9001f2e..) |
| BOOT-05 | all | blocker | file | mainline 6.18.63 Image and padded DTB are hash-stable | `sha256sum of /boot/omarchy/mainline-6.18.63/{Image-6.18.63-xavier1,tegra194-p2972-0000.dtb}` | equal to baseline boot.mainline_image_sha256 / boot.mainline_dtb_sha256 (1f1a257d.. / cb9ffc1d..) |
| BOOT-06 | all | blocker | file | boot labels have the right features | `per-label LINUX/INITRD/FDT/APPEND of extlinux.conf` | stock labels: INITRD (xusb.bin), no FDT; mainline: FDT, no INITRD, efi=noruntime, ttyTCU0, net.ifnames=0; L1 blacklists tegra_drm,host1x; L2 does not and has cma=256M |
| BOOT-07 | all | blocker | file | label roots point at the right partition | `root= of each APPEND` | arch-usb -> key PARTUUID 9d816ae7..; primary -> /dev/nvme0n1p1 or APP PARTUUID 0622fda8..; mainline labels -> APP PARTUUID |
| BOOT-08 | all | blocker | file | running root is the expected device | `/proc/self/mountinfo + /dev/disk/by-partuuid` | NVMe APP (nvme0n1p1, PARTUUID 0622fda8..) on primary and mainline; the key (PARTUUID 9d816ae7..) on rescue |
| BOOT-09 | all | blocker | cmd | ext4 of the APP has no UEFI-hostile feature | `dumpe2fs -h /dev/nvme0n1p1` | none of metadata_csum_seed inline_data ea_inode encrypt meta_bg casefold (ADR 0007); orphan_file is noted only |
| BOOT-10 | nvme | blocker | file | fstab mounts / by the APP filesystem UUID | `/etc/fstab` | root entry UUID == baseline boot.fs_uuid (d04122f3..), ext4, no mmcblk or Ubuntu entry |
| BOOT-11 | all | blocker | file | no stale labels or device references | `extlinux.conf, /etc/fstab, /dev/disk/by-*` | no root=LABEL=, /dev/mmcblk or ubuntu in extlinux; labels known; every fstab UUID=/LABEL=/PARTUUID= resolves |
| BOOT-12 | all | warn | file | rescue key is plugged in | `/dev/disk/by-partuuid/9d816ae7..` | the key's PARTUUID node exists |
| BOOT-13 | all | blocker | file | migration stamp present and no Ubuntu remnants | `/etc/xavier-nvme-release (rescue: /etc/xavier-usb-release), etc/apt var/lib/dpkg usr/bin/apt ...` | stamp FS_UUID matches; none of the Ubuntu paths exist |
| BOOT-14 | all | warn | file | menu timing | `TIMEOUT and MENU TITLE of extlinux.conf` | TIMEOUT == baseline boot.timeout (30 = 3 s) and a MENU TITLE exists |
| BOOT-15 | all | blocker | file | module trees of every bootable kernel are installed | `/usr/lib/modules/<release>/modules.dep` | present for every release in baseline kernel.modules_dirs (5.10.216-tegra, 6.18.63-xavier1) |
| BOOT-16 | mainline-l3 | warn | planned | gpu kernel 6.18.63-xavier1-gpu staged with label arch-mainline-L3 | `extlinux.conf + /boot/omarchy/mainline-6.18.63-gpu` | planned for E3: Image/DTB hashes and label present |
| UEFI-01 | all | blocker | cmd | nv-update-verifier (nvbootctrl verify) ran this boot and succeeded | `systemctl show nv-update-verifier.service` | ActiveState=active, Result=success, ExecMainStatus=0 (also under efi=noruntime, report 14) |
| UEFI-02 | stock | blocker | file | UEFI RootfsStatusSlotA is 00000000 (bootable) | `od of /sys/firmware/efi/efivars/RootfsStatusSlotA-781e084c-...` | bytes 07 00 00 00 00 00 00 00 (ADR 0003: 0xFF would force the recovery boot) |
| UEFI-03 | stock | blocker | cmd | nvbootctrl slots are normal | `nvbootctrl dump-slots-info` | current slot A, slot 0 status normal, exit 0 |
| UEFI-04 | ml | blocker | cmd | efi=noruntime behaves as documented on mainline | `nvbootctrl dump-slots-info, /sys/firmware/efi/efivars` | efi=noruntime on the cmdline, efivars empty, dump-slots-info exits non-zero (BootChainFwCurrent unreadable): expected, report 14 7.3 |
| UEFI-05 | all | blocker | cmd | retry-counter service is installed and enabled | `/etc/nv_boot_control.conf, systemctl is-enabled nv-update-verifier.service` | conf present with TNSPEC, unit enabled |
| UEFI-06 | all | warn | cmd | the verifier did not need restarts | `systemctl show -p NRestarts nv-update-verifier.service` | NRestarts=0 |
| KERN-01 | all | blocker | file | running kernel release is the expected one for the entry | `/proc/sys/kernel/osrelease` | == baseline kernel.release (5.10.216-tegra; 6.18.63-xavier1; 6.18.63-xavier1-gpu) |
| KERN-02 | all | blocker | file | kernel is not tainted | `/proc/sys/kernel/tainted` | value & ~kernel.taint_allowed_mask == 0 (0 on mainline, report 14) |
| KERN-03 | all | blocker | cmd | no oops, BUG, call trace or panic in the kernel log | `dmesg` | no BUG: / Oops / Call trace: / Unable to handle kernel / Kernel panic / RIP: / rcu stall lines |
| KERN-04 | all | blocker | file | kernel cmdline is the expected one | `/proc/cmdline` | every token of baseline kernel.cmdline_expect present, none of kernel.cmdline_forbid |
| KERN-05 | ml | blocker | cmd | modules are signed and signature enforcement is on | `/sys/module/module/parameters/sig_enforce, modinfo -F signer` | sig_enforce=Y; sampled modules signed by "Xavier mainline module signing" |
| KERN-06 | all | blocker | file | cgroup v2 (unified hierarchy) is mounted with the controllers systemd needs | `/sys/fs/cgroup/cgroup.controllers, mountinfo` | cgroup2 on /sys/fs/cgroup with cpu memory io pids |
| KERN-07 | all | warn | file | BPF available | `/proc/sys/net/core/bpf_jit_enable, /sys/kernel/btf/vmlinux, /sys/fs/bpf` | JIT sysctl present; on mainline also BTF and bpffs (stock 5.10 lacks BPF LSM and cgroup firewalling: known) |
| KERN-08 | all | warn | file | PSI (pressure stall information) is enabled | `/proc/pressure/{cpu,memory,io}` | all three exist (systemd-oomd needs them) |
| KERN-09 | all | warn | file | zram with zstd | `/sys/block/zram0/comp_algorithm, /proc/swaps` | zstd selected and zram0 is swap (known gap on 6.18: report 14 7.7 item 4) |
| KERN-10 | all | blocker | file | namespaces available (browser sandbox, podman, systemd units) | `/proc/self/ns/*, /proc/sys/user/max_user_namespaces` | user mnt net pid uts ipc cgroup exist and max_user_namespaces > 0 |
| KERN-11 | ml | warn | file | kernel lockdown state is recorded | `/sys/kernel/security/lockdown` | integrity or confidentiality active; "none" is stage 0 of report 12 6.3 and a WARN |
| KERN-12 | all | warn | cmd | boot time is sane | `systemd-analyze` | boot finished and kernel+userspace <= baseline boot.startup_max_s (90 s; measured 20-40 s) |
| KERN-13 | all | blocker | cmd | it is the AGX Xavier devkit on aarch64 | `/proc/device-tree/model, /proc/device-tree/compatible, uname -m` | model == baseline dt.model, compatible has nvidia,tegra194, aarch64 |
| IDENT-01 | all | blocker | file | hostname | `/etc/hostname, /proc/sys/kernel/hostname` | == xavier-board |
| IDENT-02 | all | blocker | file | it is Arch Linux ARM | `/etc/os-release` | ID=archarm (ID_LIKE=arch) |
| IDENT-03 | all | blocker | file | login user and sudo | `/etc/passwd, /home/user/.ssh/authorized_keys, /etc/sudoers.d` | user uid 1000, authorized_keys non-empty, a sudoers.d file names user |
| IDENT-04 | all | blocker | cmd | ssh host key is the original one | `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` | fingerprint <SSH_HOSTKEY_FP_2> |
| IDENT-05 | all | blocker | file | machine-id is initialised and stable | `/etc/machine-id` | 32 hex characters, == baseline identity.machine_id (a change is a WARN) |
| IDENT-06 | all | blocker | cmd | sshd is running and listening | `systemctl is-active sshd.service, ss -H -ltn` | active and a listener on port 22 |
| IDENT-07 | all | warn | cmd | time is synchronised | `timedatectl show, date +%s` | NTPSynchronized=yes and the clock is after 2026-01-01 |
| IDENT-08 | all | warn | cmd | locale and timezone | `/etc/locale.conf, locale -a, /etc/localtime` | LANG set and generated; /etc/localtime exists |
| IDENT-09 | all | blocker | file | no default accounts or passwords | `/etc/passwd, /etc/shadow` | no alarm user; root password locked or empty field with no hash |
| NET-01 | all | blocker | file | eth0 is up with carrier | `/sys/class/net/eth0/{operstate,carrier}` | operstate up, carrier 1 |
| NET-02 | all | blocker | file | eth0 negotiated 1 Gbps full duplex | `/sys/class/net/eth0/{speed,duplex}` | speed 1000, duplex full |
| NET-03 | all | blocker | file | eth0 has the board MAC | `/sys/class/net/eth0/{address,addr_assign_type}` | 00:00:5e:00:53:01 and assign type in baseline net.addr_assign_type (mainline: 3 set by udev, not 1 random) |
| NET-04 | all | blocker | cmd | eth0 has the reserved IPv4 address | `ip -4 -o addr show dev eth0` | 192.0.2.11 |
| NET-05 | all | blocker | cmd | default route via eth0 and the gateway answers | `ip -4 route show default, ping -c1 gateway` | default via a gateway on dev eth0; ping succeeds (skipped without ping) |
| NET-06 | all | blocker | cmd | DNS resolves | `/etc/resolv.conf, getent hosts archlinuxarm.org` | a nameserver is configured; the name resolves (WARN when offline) |
| NET-07 | all | warn | file | USB device-mode bridges do not take the default route | `/sys/class/net/{l4tbr0,usb0,rndis0}, ip route` | l4tbr0/usb0/rndis0 may exist (not packaged on Arch) but never carry the default route |
| NET-08 | all | warn | cmd | no unexpected network listeners | `ss -H -ltnup against allowlists/listeners.allow` | every listener matches the allowlist (baseline: sshd 22, resolved 5355/53, networkd 68, avahi 5353, cups 631 lo) |
| STOR-01 | all | blocker | file | NVMe present on PCIe Gen3 x4 | `/sys/class/nvme/nvme0/model, /sys/bus/pci/devices/0000:01:00.0/current_link_*` | model contains KIOXIA, link 8.0 GT/s PCIe, width 4 |
| STOR-02 | all | blocker | cmd | NVMe SMART log is healthy | `nvme smart-log /dev/nvme0` | critical_warning 0, media_errors 0, spare >= threshold, percentage_used < nvme.pct_used_warn, temperature < thermal.idle_max_c |
| STOR-03 | all | warn | cmd | smartctl overall health | `smartctl -H /dev/nvme0` | PASSED |
| STOR-04 | all | blocker | cmd | APP filesystem state is clean without recorded errors | `dumpe2fs -h /dev/nvme0n1p1` | state clean, no "FS Error count" |
| STOR-05 | all | blocker | cmd | free space on / | `df -P -k /` | >= storage.root_min_free_gib_warn (20 GiB) passes; below it WARN; below storage.root_min_free_gib_fail (5 GiB) FAIL |
| STOR-06 | nvme | warn | file | LLM model store is present | `/mnt/llm-models` | directory exists and holds at least one .gguf |
| STOR-07 | all | warn | cmd | periodic TRIM | `systemctl is-enabled fstrim.timer` | enabled |
| STOR-08 | all | blocker | file | root filesystem is ext4 and read-write | `/proc/self/mountinfo` | / is ext4 with rw |
| STOR-09 | all | warn | file | USB key detection | `/sys/bus/usb/devices/*/{idVendor,idProduct}, /dev/disk/by-label/ARCH-ROOT` | 0951:1666 enumerated and the ARCH-ROOT label exists |
| STOR-10 | all | blocker | cmd | no filesystem or block-layer errors in the kernel log | `dmesg` | no EXT4-fs error/warning, I/O error, blk_update_request, nvme timeout/controller-down lines |
| PWR-01 | stock | blocker | cmd | nvpmodel mode is MODE_15W_DESKTOP (id 7) | `nvpmodel -q, /etc/nvpmodel.conf` | NV Power Mode: MODE_15W_DESKTOP and id 7; no MAXN |
| PWR-02 | all | blocker | file | EMC (DRAM) rate is the expected one | `/sys/kernel/debug/bpmp/debug/clk/emc/rate` | in baseline emc.rate_hz (1331200000; L1 may still be at 1600000000) |
| PWR-03 | ml | blocker | file | EMC pin is active on mainline | `xavier-emc-pin.service, /sys/kernel/debug/emc/{min_rate,max_rate}, /etc/xavier/emc-pin.conf` | service active; min_rate == max_rate == emc.rate_hz; EMC_PIN_MHZ=1331 |
| PWR-04 | all | blocker | file | thermal zones are below the idle limit | `/sys/class/thermal/thermal_zone*/temp` | every zone < baseline thermal.idle_max_c (70 C) and at least one zone exists |
| PWR-05 | all | warn | file | fan controller present | `/sys/class/hwmon/*/name, nvfancontrol.service` | a pwmfan hwmon exists; on stock nvfancontrol.service is active |
| PWR-06 | all | warn | file | cpufreq governor and online cores | `/sys/devices/system/cpu/{online,cpu*/cpufreq/scaling_governor}` | online == baseline cpu.online (0-3 stock MODE_15W_DESKTOP, 0-7 mainline); governor schedutil on every online core |
| PWR-07 | all | blocker | cmd | no throttling, over-current or critical-temperature messages | `dmesg` | no throttl / thermal shutdown / critical temp / OC alarm lines |
| PWR-08 | stock | warn | cmd | GPU clock limit of the power mode | `jetson_clocks --show` | GPU MaxFreq == baseline gpu.max_hz (675750000 in MODE_15W_DESKTOP) |
| GPU-01 | stock | blocker | file | nvgpu and nvmap are loaded | `/proc/modules` | both modules present |
| GPU-02 | stock | blocker | file | GPU device nodes exist | `/dev/nvmap /dev/nvhost-gpu /dev/nvhost-ctrl-gpu /dev/nvhost-as-gpu /dev/nvgpu/igpu0/ctrl` | all exist |
| GPU-03 | stock | blocker | bench | CUDA 12.2 on sm_72 through the compat libcuda | `deviceQuery (or the built-in cuda_sanity.cu) under cuda-12.2-env` | device sm 7.2, driver and runtime version 12.2 (12020), Result = PASS |
| GPU-04 | stock | blocker | bench | tiny CUDA vector add | `data/cuda_sanity.cu compiled with nvcc -arch=sm_72` | 1M floats added, 0 mismatches |
| GPU-05 | stock | blocker | bench | cuBLAS 12.2.5.6 has sm_72 code and SGEMM works | `cuobjdump --list-elf libcublas.so.12, data/cuda_sanity.cu` | version 12.2.5.6, >0 sm_72 ELF members, SGEMM 512x512 max_abs_diff < 1e-2 |
| GPU-06 | stock | blocker | bench | llama-bench Qwen3-8B Q4_K_M -fa 1 within 5 % of the baseline | `llama-bench -m MODEL -fa 1 -p 512 -n 128 -r 3 (needs --bench MODEL)` | pp512 >= 151.22*0.95 and tg128 >= 9.07*0.95 tok/s (MODE_15W_DESKTOP) |
| GPU-07 | stock | blocker | cmd | no GPU fault or Xid-like errors in the kernel log | `dmesg` | no NVRM Xid, nvgpu mmu fault / sched error / fifo error, nvmap error lines |
| GPU-08 | stock | warn | cmd | CUDA 12.2 toolkit is the packaged one | `/usr/local/cuda-12.2/bin/nvcc --version` | release 12.2, V12.2.140 |
| GPU-20 | mainline-l3 | blocker | planned | out-of-tree nvgpu/nvmap/host1x load on 6.18.63-xavier1-gpu | `/proc/modules, dmesg` | planned for E3: modules loaded, no probe errors |
| GPU-21 | mainline-l3 | blocker | planned | /dev/nvgpu/igpu0/* and /dev/nvmap exist | `device nodes` | planned for E3 |
| GPU-22 | mainline-l3 | blocker | planned | deviceQuery sm_72 with the R36 userspace set | `deviceQuery` | planned for E4 |
| GPU-23 | mainline-l3 | blocker | planned | llama-bench within 5 % of 151.22 / 9.07 on mainline | `llama-bench` | planned for E5 (needs the EMC pin and matched clocks) |
| DISP-01 | ml2 | blocker | file | tegra_drm and host1x are loaded | `/proc/modules, /proc/cmdline` | both loaded and not blacklisted |
| DISP-02 | ml2 | blocker | file | DRM nodes exist (by-path, the card index may be 0 or 1) | `/dev/dri/by-path/*, /dev/dri/card*, /dev/dri/renderD*` | a -card and a -render by-path link and the nodes |
| DISP-03 | ml2 | blocker | file | HDMI connector is connected | `/sys/class/drm/card*-HDMI-A-*/status` | connected (needs a display on the devkit HDMI port) |
| DISP-04 | ml2 | blocker | file | HDMI mode list | `/sys/class/drm/card*-HDMI-A-*/modes` | at least one WxH mode; first mode == baseline display.first_mode is noted |
| DISP-05 | ml2 | warn | cmd | modetest lists the tegra device | `modetest -M tegra` | a connected connector with modes (SKIP without libdrm's modetest) |
| DISP-06 | ml2 | blocker | file | EDID read from the monitor | `/sys/class/drm/card*-HDMI-A-*/edid` | >= 128 bytes and the 00 ff ff ff ff ff ff 00 header |
| DISP-07 | ml2 | blocker | file | fbcon on the tegra DRM framebuffer | `/dev/fb0, /sys/class/graphics/fb0/name, dmesg` | fb0 name tegradrmfb and "Console: switching to colour frame buffer device" |
| DISP-08 | ml2 | warn | cmd | no display or SMMU faults in the kernel log | `dmesg` | no tegradc/drm/host1x errors, no arm-smmu faults |
| AUD-01 | all | warn | file | HDA and APE sound cards enumerate | `/proc/asound/cards` | tegra-hda and tegra-ape present |
| AUD-02 | ml2 | warn | file | HDMI audio ELD is valid when HDMI is connected | `/proc/asound/card*/eld#*, connector status` | an ELD with eld_valid 1 (SKIP when HDMI is not connected) |
| AUD-03 | all | warn | cmd | ALSA playback devices listed | `aplay -l` | at least one card listed (SKIP without alsa-utils) |
| USB-01 | all | blocker | file | xHCI root hubs present | `/sys/bus/usb/devices/usb{1,2}/{idVendor,product,speed}` | usb1 (480) and usb2 (>=5000) are xHCI Host Controllers (1d6b) |
| USB-02 | all | warn | file | keyboard and mouse present | `/proc/bus/input/devices` | a kbd handler and a mouse handler |
| USB-03 | all | warn | file | USB device mode (UDC) | `/sys/class/udc/*, /proc/modules` | a UDC is registered (tegra-xudc) |
| USB-04 | all | warn | cmd | no USB enumeration errors in the kernel log | `dmesg` | no "unable to enumerate", "device descriptor read error", xhci died lines |
| SVC-01 | all | blocker | cmd | no failed system units except the documented ones | `systemctl --failed --no-legend --plain` | empty; on mainline nvpmodel.service is allowed (known, report 14 7.7 item 5) |
| SVC-02 | all | blocker | cmd | system state is running | `systemctl is-system-running` | running; degraded only when every failed unit is allowlisted |
| SVC-03 | all | blocker | cmd | kernel error budget | `dmesg -l err,crit,alert,emerg + allowlists/journal.allow` | no error line outside the allowlist (eqosw EMEM decode x1, ...) |
| SVC-04 | all | blocker | cmd | journal error budget | `journalctl -b -p err + allowlists/journal.allow` | no error line outside the allowlist |
| SVC-05 | all | warn | cmd | journal warning budget | `journalctl -b -p warning + allowlists/journal.allow` | no warning outside the allowlist (CQE recovery x1, zram zstd, regulatory.db, ...) |
| SVC-06 | all | blocker | cmd | required base units are active | `systemctl is-active over baseline services.active` | sshd, resolved, timesyncd, nv-update-verifier, serial-getty@ttyTCU0 and a network manager (alternatives with \|) |
| SVC-07 | all | warn | cmd | no core dumps this boot | `coredumpctl list -b` | none |
| PKG-01 | all | blocker | cmd | our packages verify clean | `pacman -Qkk <installed packages of baseline packages.ours>` | no altered or missing files outside /etc backup files |
| PKG-02 | all | blocker | cmd | pacman database is consistent | `pacman -Dk` | exit 0 |
| PKG-03 | all | warn | file | installed list matches the lock file | `pacman -Q vs xavier_os/lock/*.lock\|*.txt (name version[TAB...])` | same names and versions (SKIP when no lock file is found) |
| PKG-04 | all | blocker | cmd | repository signing is configured and the keyring is populated | `/etc/pacman.conf, pacman-key --list-keys` | every non-local repo has SigLevel Required (or the default); only the local xavier-os repo may be Optional TrustAll; keyring has keys |
| PKG-05 | all | warn | file | no unexpected held or ignored packages | `/etc/pacman.conf HoldPkg IgnorePkg IgnoreGroup` | every entry is in baseline packages.ignore_expected |
| PKG-06 | all | warn | cmd | pending update count | `pacman -Qu` | count <= baseline packages.updates_max (count noted; partial upgrades are forbidden: update fully or not at all) |
| PKG-07 | all | warn | file | no pacman lock, no unmerged .pacnew | `/var/lib/pacman/db.lck, /etc/**.pacnew` | none |
| PKG-08 | all | blocker | cmd | forbidden packages are not installed | `pacman -Q against baseline packages.forbidden` | none of nvidia-l4t-bootloader, nvidia-l4t-kernel, linux-aarch64, the cuda metapackage |
| SEC-01 | all | warn | file | kernel.kptr_restrict hardened | `/proc/sys/kernel/kptr_restrict` | >= 1 (report 12 6.2 wants 2) |
| SEC-02 | all | warn | file | kernel.dmesg_restrict set | `/proc/sys/kernel/dmesg_restrict` | 1 |
| SEC-03 | all | warn | file | unprivileged BPF disabled | `/proc/sys/kernel/unprivileged_bpf_disabled` | >= 1 (2 wanted) |
| SEC-04 | all | warn | file | user namespaces policy recorded | `/proc/sys/user/max_user_namespaces` | > 0 (browser sandbox, podman); 0 is a WARN |
| SEC-05 | all | warn | cmd | ssh authentication hardening | `sshd -T` | passwordauthentication no and permitrootlogin not yes; "yes" is the accepted known risk (user declined hardening 2026-11-11): WARN, never FAIL |
| SEC-06 | all | warn | cmd | a firewall is active | `ufw status, nft list ruleset` | ufw active or a non-empty nftables ruleset |
| SEC-07 | all | warn | file | world-writable device nodes | `find /dev -perm -0002 against allowlists/world-writable-dev.allow` | only the standard pseudo devices; accepted-risk entries (GPU nodes, report 12 6.1) are listed as WARN |
| SEC-08 | all | warn | cmd | group membership of user | `id -nG user` | video present (DRM/GPU access); docker absent (root equivalent) |
| SEC-09 | all | warn | file | CVE-watch hooks present | `/usr/bin/arch-audit, xavier-security-update.timer, /etc/pacman.d/hooks/*cve*` | at least one hook exists (report 12 6.5/6.6; not yet implemented: expect WARN) |
| SEC-10 | all | warn | file | other hardening sysctls | `/proc/sys/{kernel/yama/ptrace_scope,kernel/sysrq,kernel/perf_event_paranoid,fs/protected_*}, /etc/sysctl.d/90-xavier-hardening.conf` | ptrace_scope >= 1, sysrq != 1, perf_event_paranoid >= 2, protected_symlinks/hardlinks 1, the sysctl.d file exists |
| SEC-11 | all | warn | file | passwordless sudo is a recorded accepted risk | `/etc/sudoers.d` | NOPASSWD for user is reported as WARN (user grant 2026-08-05) |
| OMA-01 | all | blocker | cmd | Omarchy is installed with the expected edition | `omarchy-version, /etc/omarchy-edition, pacman -Q omarchy-desktop` | omarchy-version prints a version, edition desktop, package installed (SKIP when Omarchy is not installed) |
| OMA-02 | all | blocker | cmd | Hyprland >= 0.57.0 | `pacman -Q hyprland` | version >= 0.57.0 (software rendering detection for tegra, hyprwm/Hyprland#16343) |
| OMA-03 | all | blocker | cmd | Hyprland configuration verifies | `runuser -u user -- Hyprland --verify-config` | exit 0 / config ok |
| OMA-04 | all | blocker | cmd | required packages and units | `pacman -Q, systemctl is-enabled over baseline omarchy.packages / omarchy.units_enabled` | every package installed, every unit enabled |
| OMA-05 | all | warn | file | remote-desktop path present | `/usr/bin/omarchy-remote-vnc, /usr/lib/systemd/user/omarchy-remote-vnc.service, wayvnc` | script executable, user unit present, wayvnc installed |
| OMA-06 | all | blocker | cmd | no failed user units | `systemctl --user --failed (as user)` | empty (SKIP when user has no running user manager) |
| OMA-07 | all | warn | file | Jetson software-rendering defaults applied | `~user/.local/state/omarchy/toggles` | no-animations and window-opaque toggles exist (patch 0007) |
| OMA-08 | all | warn | file | pacman repository order | `/etc/pacman.conf` | Arch Linux ARM repos first, xavier-os present, omarchy last (patch 0009) |

## 4. How to run

```sh
# on the board (needs root for dmesg, journal, nvme, debugfs, sudoers, efivars; without root those checks SKIP and say so)
sudo xavier_os/validate/xavier-validate                                  # profile auto-detected, text report, exit 0/1/2
sudo xavier_os/validate/xavier-validate --profile primary --json /tmp/v.json --bench /mnt/llm-models/Qwen3-8B-Q4_K_M.gguf   # + llama-bench regression (LLAMA_BENCH=path)
xavier_os/validate/xavier-validate --list --profile mainline-l2          # what applies to a profile

# from the workstation (the normal way; read-only on the board, copies itself to /tmp and removes itself)
xavier_os/validate/run_on_board.sh --profile primary                     # result -> docs/research/benchmarks/validation/<UTC>-<kernel>-<profile>.{json,txt}
xavier_os/validate/run_on_board.sh --host xavier --profile mainline-l2 --tag after-omarchy

# before touching the board: the fixture tests, locally and in containers (build-host)
xavier_os/validate/tests/run_tests.sh
xavier_os/validate/tests/container_test.sh --image ubuntu:20.04 --image archlinux:latest      # nice -n 19, --cpus 2
```

Output is one line per check, `STATUS ID detail`, and a JSON document (`schema 1`: summary counts, per-check status/detail/notes, host, kernel, boot id, UTC date)
that later runs can be diffed against. Flags and exit codes: `xavier_os/validate/README.md`.

## 5. Fixture test evidence (no hardware)

`tests/fixtures.sh` builds, per profile, a **golden tree** of a healthy board (values from `post-ubuntu-exit-20261112.txt`, `post-e2-20261112.txt`, reports
14/15/17) under a scratch directory; the runner reads it through `XAVIER_VALIDATE_ROOT` and answers commands from `cmds/<key>.out` files. A `mutate ID`
function then breaks exactly one thing per check. `tests/run_tests.sh` asserts: static (bash -n, shellcheck, catalogue well-formed, every ID has a function and
every function an ID), golden = all PASS (SKIP only for planned rows and the opt-in GPU-06), every mutation is detected as FAIL or WARN by `--only ID`, and
runner behaviour (exit codes, `--strict`, `--only` errors, `--skip`, a crashing check = ERROR/exit 2, a silent check = ERROR, JSON validity and counts, auto
profile detection for all 5 profiles, baseline override, GPU-06 pass and slow-fail, `--no-gpu`, "Omarchy not installed" = 8x SKIP).

| run | result |
| --- | --- |
| macOS (bash 5.3, BSD userland, mawk-compatible awk subset), 5 profiles | **1173 assertions, 0 failed**; golden: primary 112 pass + 1 skip, rescue 110 + 1, mainline-l1 105, mainline-l2 114, mainline-l3 114 + 5 planned skips |
| mutations detected | **555** (profile, check) pairs, each: golden PASS -> mutated FAIL/WARN; 125 of 131 IDs have a failing fixture |
| IDs without a mutation in the matrix | BOOT-16 and GPU-20..23 (`planned`, never executed) and GPU-06 (covered by the dedicated `--bench` pass/fail test) |
| ubuntu:20.04 container on build-host (mawk, bash 5.0.17, shellcheck 0.7), `--cpus 2`, `nice -n 19` | **1173 assertions, 0 failed** (identical to macOS) |
| ubuntu:24.04 container on build-host (mawk, bash 5.2.21) | **1173 assertions, 0 failed** |
| archlinux:latest container on build-host (gawk, bash 5.3.20) | **1173 assertions, 0 failed** (the board's userland: Arch Linux ARM, gawk, bash 5) |

Defects the tests found in the suite itself before any board run (all fixed): a variable-name collision between `xcache` and `xrun` that silently
emptied every cached command (about a dozen checks), checks that returned the status of their last `[[ ... ]] &&` as "crashed", a `local` shadowing a nameref in the
CUDA sanity cache, PKG-04 treating `DatabaseOptional` (the Arch default `SigLevel = Required DatabaseOptional`) as a weak signature policy, bash strings that
cannot hold the NULs of the device-tree files (a fixture bug), and a one-line baseline override that the flat-JSON parser (one key per line) ignores.

### What the fixture tests cannot prove (board-only)

The golden trees encode what the snapshots *say* the board looks like, so they prove the **logic** of each check (it detects the breakage it is named for, it
does not cry wolf on the healthy state) but not that the **real board** produces the same files and command output. These must be confirmed by the first
board run (section 9). Expected results are taken from the existing evidence:

| check(s) | what only hardware can show | expected on the real board (source) |
| --- | --- | --- |
| BOOT-04/05 | artifact hashes | stock Image `29ba7487...`, initrd `b9001f2e...`; mainline Image `1f1a257d...`, padded DTB `cb9ffc1d...` (MANIFEST.md, report 17 s.11) |
| BOOT-07..11 | real mountinfo / by-partuuid / fstab | stock `root=/dev/nvme0n1p1`; mainline `PARTUUID=a0000000-0000-4000-8000-000000000012`; fs UUID `a0000000-0000-4000-8000-000000000010`; key PARTUUID `9d816ae7-...` (report 17) |
| BOOT-09/STOR-04 | `dumpe2fs -h` of the mounted fs | features without `metadata_csum_seed`, state clean; `needs_recovery` on a mounted fs is normal and not judged (migration `verify_nvme_arch.sh`) |
| UEFI-01..06 | `nv-update-verifier` result, `nvbootctrl`, efivars | stock: unit `Result=success`, slot A `RootfsStatusSlotA` bytes `07 00 00 00 00 00 00 00`, `Current bootloader slot: A`, both slots `normal`; mainline: `nvbootctrl dump-slots-info` fails (expected under `efi=noruntime`), efivars empty (ADR 0003/0009, report 14) |
| KERN-01..13 | release, taint value, config probes, dmesg, boot time | taint and boot time are **unmeasured** on stock (calibrate, section 8); mainline L2: one `eqosw EMEM decode error`, one `mmc0: running CQE recovery` are the whole error budget (post-e2 snapshot) |
| IDENT-04/05 | host key, machine-id | host key `<SSH_HOSTKEY_FP_2>`, hostname `xavier-board`, user `user` uid 1000 (report 17) |
| NET-01..08 | link, MAC, DHCP lease, listeners | `eth0` up 1000 Mb/s full, MAC `00:00:5e:00:53:01`, `192.0.2.11/24`, listeners 22, 5355, 53 (lo), udp 68 (`ss -ltnup` in the snapshots) |
| STOR-01..03 | NVMe link and SMART | KIOXIA EXCERIA G2, PCIe `8.0 GT/s` x4, 89 unsafe shutdowns at the migration (the counter only rises; the check reports it, it does not judge it) |
| PWR-01..08 | live clocks, thermals, nvpmodel | `MODE_15W_DESKTOP` id 7, EMC `1331200000`, zones ~44-46 C idle, 4 online cores stock / 8 mainline, governor `schedutil`, GPU `MaxFreq=675750000`; mainline `xavier-emc-pin.service` active with min=max=1331200000 and `EMC_PIN_MHZ=1331` |
| GPU-01..05 | nvgpu/nvmap, device nodes, a real CUDA 12.2 vector add and cuBLAS SGEMM at sm_72 through the compat libcuda | `Xavier sm 7.2, driver 12020, runtime 12020`; cuBLAS `12.2.5.6` (report 06/17); the suite builds `data/cuda_sanity.cu` with `cuda-12.2-env nvcc` (~1 min once) |
| GPU-06 | the llama-bench regression gate | Qwen3-8B Q4_K_M `-fa 1`: pp512 151.22, tg128 9.07 tok/s +-5 % (151.37 / 9.07 after the exit, report 17) |
| DISP-01..08, AUD-01..03 | DRM nodes, HDMI sink, EDID, fbcon, ELD (mainline L2/L3 only) | `card1`+`renderD128` (index varies, so by-path), HDMI-A-1 connected, 256-byte EDID, first mode 3840x2160 (LG TV SSCR2), fb0 `tegradrmfb`, `tegra-hda` + `tegra-ape` cards, ELD valid |
| USB-01..04 | xHCI roots, input devices, UDC | usb1 480 / usb2 10000, key `0951:1666` DataTraveler 3.0 |
| SVC-01..07 | failed units, journal/dmesg budgets against the allowlist | stock: none failed; mainline: `nvpmodel.service` failed (known, report 14 7.7 item 5); `nv-update-verifier` "Invalid URL" Documentation warning x8 is allowlisted noise |
| PKG-01..08 | pacman db, signatures, lock file | PKG-03 compares with `xavier_os/lock/*.lock` once ReproPipeline's `mkpkglock.py` has produced one (SKIP until then); the `[xavier-os]` repo carries `SigLevel = Optional TrustAll` (the only repo allowed to) |
| SEC-01..11 | live sysctls, sshd, firewall, `/dev` modes, sudoers | **expected WARNs**: password auth / root login as configured, no firewall, no CVE hook (report 12 not yet implemented), NOPASSWD sudo (accepted), world-writable GPU nodes (accepted, report 12 6.1) |
| OMA-01..08 | the installed desktop (Hyprland >= 0.57.0, `--verify-config`, user units, repo order) | depends on report 18's install; all 8 SKIP while `/etc/omarchy-edition` is absent |

## 6. Per-boot timer (not installed)

`systemd/xavier-validate.service` (+ `.timer`, `OnBootSec=3min`) runs `xavier-validate --profile auto --no-gpu` once after every boot and keeps
`/var/log/xavier-validate/<boot-id>.{json,txt}`. `SuccessExitStatus=1` so a validation FAIL does not make the unit itself failed (SVC-01 would then flag the
validator). Both files are disabled by default, **not installed on the board**, and not referenced by any other unit; install/undo commands are in the
service header. Ansible is the canonical deployment path (AGENTS.md): when the base is declared stable, a role should copy `xavier_os/validate/` to
`/usr/local/lib/xavier-validate/` and enable the timer; until then it is a manual, reversible step.

## 7. Relation to reproducibility (report 18, ADR 0012)

The suite is the *acceptance test* of a reproduced install: after `build_rootfs`/the Ansible play has produced a board, `run_on_board.sh --profile primary`
must exit 0 with only the documented WARNs. The baselines pin the facts the build is supposed to reproduce (package set via `packages.ours`/`packages.forbidden`,
repo signing, `xavier-os` first-class repo order, services, kernel cmdline per boot entry, artifact hashes), and PKG-03 compares the installed package set with
the package lock ReproPipeline produces, so a drifting install fails a check instead of a human memory.

## 8. Unmeasured assumptions to calibrate on the first board run

Not guessed into a PASS: each is either skipped when absent or carries a baseline that the first run replaces with the measured value (and the change is a
reviewed diff of `baselines/*.json`, with the snapshot cited).

1. KERN-02 taint value on the stock kernel: `kernel.taint_allowed_mask` is 0 (any taint fails, right for mainline, report 14); a 5.10 kernel with out-of-tree NVIDIA modules may legitimately report a non-zero value - the first run decides, the mask then records the measured value with its source.
2. NET-03 `addr_assign_type` on stock: the baseline accepts `0 3` (permanent or set by udev) and only `3` on mainline; `1` (random) is the failure it exists for (report 15 section 3). Which value stock really shows is unmeasured.
3. KERN-09/KERN-08: zram `zstd` and PSI on the stock 5.10 kernel (known gap on 6.18 for zstd: report 14 7.7 item 4).
4. SVC-03..05: real stock dmesg/journal noise against `allowlists/journal.allow`; any line outside the list is a finding (add a rule with a reason, or fix the cause).
5. GPU-07 regex false positives on real `nvgpu` log lines; PWR-05 service names (`nvfancontrol`) on this Arch build; STOR-09 when the key is absent.
6. KERN-12 boot-time limit (no measured value for the Arch NVMe boot yet).

## 9. Run log

First board run: **pending** (the board is in use by OmarchyInstall; run after Main's go). Template, one block per run:

```
### Run N - <UTC date> - profile <p> - kernel <uname -r> - suite commit <sha>
command: xavier_os/validate/run_on_board.sh --profile <p> [--bench ...]
result file: docs/research/benchmarks/validation/<file>.json
summary: <pass> pass, <fail> fail, <warn> warn, <skip> skip, <error> error     exit: <0|1|2>
| ID | status | detail | disposition (fix / baseline updated / accepted risk) |
issues found: ...
```
