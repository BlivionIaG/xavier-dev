# Xavier feature matrix (single source of truth)

State as of **2026-11-13** (board `xavier-board`, Jetson AGX Xavier 32 GB, Arch Linux ARM + Omarchy on NVMe). One-page summary: [`CURRENT.md`](./CURRENT.md).
Default boot entry `arch-mainline-L4` = mainline **6.18.63-xavier3-gpu** + out-of-tree NVIDIA R36.5 GPU stack (display + CUDA + Hyprland on the LG TV, 1080p60); `arch-mainline-L4-prev` (menu key 5) = `-xavier2-gpu`
(xavier1 left the menu, files stay on disk); fallbacks `primary` (stock 5.10.216-tegra) and `arch-usb` (rescue key), all chosen from the serial menu only (ADR 0013, Accepted). `omarchy-desktop` 0.1.0-5 is deployed (report 31 §2).
Upstream plan: hybrid, private first (ADR 0015, Accepted-private-first; report 29). **The 12 h soak is IN PROGRESS (started 2026-11-13T12:16Z, result pending: no soak result is claimed anywhere in this file).**
User directive: stabilise 6.18 LTS first (no 7.x). **CUDA is a required feature** (details per library: [`cuda.md`](./cuda.md)).

## Counts (rows by status, 162 rows, 2026-11-23)

Counted with `grep -cE '^\| [A-Z]+[0-9]+ \|.*\| <STATUS> \|' docs/status/FEATURES.md` on the 19 numbered tables below (re-run it after any status change; no hand arithmetic).

| WORKS | WORKS-WITH-CAVEAT | BROKEN | NOT-TESTED | NOT-PLANNED | Total |
|---|---|---|---|---|---|
| 61 | 49 | 4 | 32 | 16 | 162 |

BROKEN rows: `D06` (software-only desktop), `X08` (5.10 security debt), `CU22` (CUDA on L1/L2, by design), `CU26` (`xavier_lite`). `CU11` (cuDNN/TensorRT) went BROKEN -> WORKS-WITH-CAVEAT on 2026-11-23: TensorRT 8.5.2 builds and runs a GPU engine and a DLA-requested conv engine with exact outputs; only TensorRT 10.x remains unusable on Xavier. `CU21` (in-session CMA loss) is WORKS-WITH-CAVEAT since the `-xavier3-gpu` promotion (2026-11-13: 0405 + render-allowed `DESTROY_DUMB`); `X03` (host firewall) went BROKEN -> WORKS-WITH-CAVEAT on 2026-11-13T16:02:41Z when ufw was enabled (report 34); `C06` (ufw) stays WORKS-WITH-CAVEAT until a reboot proves the persistence. `B11` (cold boot without the key) is WORKS-WITH-CAVEAT: PASSED 2026-11-13, only the eMMC stale copy remains.

**Top 10 to fix, by impact** (current priorities, 2026-11-13):

1. ~~Audio audibility (`A02`)~~: **confirmed by the user 2026-11-13 ("audio works")**. Remaining audio items: the default sink is chosen by hand (HDMI3 sink, 71 % volume), the ELD is invalid when the TV is off or plugged late, analog output and microphone are untested (`A03`).
2. **USB keyboard/mouse in the default software session and at SDDM/lock** (`I01`): a Logitech wireless receiver was verified 2026-11-13 in the GPU-composited session (keyboard 90 events, mouse 1288 events, cursor moved); wired keyboard, SDDM/lock-screen typing and the software session are not exercised.
3. ~~ufw enable decision~~ (`C06`/`X03`): **ufw ACTIVE since 2026-11-13T16:02:41Z** (Omarchy's defaults + `22/tcp` allowed first, v4 + v6; fresh ssh, Docker and DHCP verified, report 34). Remaining: the reboot that proves the persistence (`systemctl is-enabled ufw`, ssh up), and the user's choice about ufw-docker's RFC1918 trust (LAN hosts reach published container ports; `ufw-docker allow` is only needed for public sources).
4. **GPU-composited Hyprland** (`D06`): the desktop renders on the CPU (llvmpipe), the GPU is idle for it (open render stack is a long-term item).
5. **4K60 margin** (`D03`): 3840x2160@60 applies but the link is marginal (SCDC character errors on channel 1, report 28 §4); the `hdmi_tmds_termadj` A/B was inconclusive (the sink did not ACK i2c 0x54, report 30 §7). 1080p60 stays the default.
6. **Soak result** (`V06`): the 12 h soak is running (since 2026-11-13T12:16Z); the result, 5 warm reboots through DEFAULT and the final tier 1 + tier 2 are pending and not claimed.
7. **Unattended hotplug** (`D04`/`MAN-03`): a real HDMI/USB replug was never done; the TV-off/late-on cases leave an invalid ELD or a forced connector.
8. **eMMC stale Ubuntu copy after 2026-11-26** (`B11`/`M05`): own go after the 14-day backup soak, not before 2026-11-26.
9. **GPU-in-container CUDA** (`C04`): system Docker passes plain `--gpus` and explicit NVIDIA-runtime routes. Board-reboot persistence and full CUDA library support remain open.
10. **Signed repo, Gate B** (`R05`/`K10`): the `[xavier-os]` repo is not signed (`SigLevel` Optional) and the mainline kernel/OOT sets were built once, not twice.

Fixed since the last list (kept for the record): `CU21` CMA leak (0405 + `DESTROY_DUMB` render-allow, DISP-32 PASS, 26 `DESTROY_DUMB` / 0 EACCES); Docker runs on the iptables backend on `-xavier2/3-gpu` (the `xavier-dockerd` nftables-backend wrapper is kept only for kernels without `xt_MASQUERADE`); cold boot without the key (`B11`).

**Selected untested items:** `V06` 12 h soak result / update drill / security audit (no full soak completed yet); `I01` typing at the lock screen/SDDM, a wired keyboard and the software session (a wireless receiver works in the GPU session); `D04` real hotplug; ONNX Runtime and OpenCV CUDA (`CU24`); `CU27` alternative CUDA compatibility drivers; `O13` `omarchy-update` end to end; `M03` weekly security-update timer; `S04` NVMe throughput on mainline; `D07` hardware video decode/encode (also `P05`/`CU18` MAXN: not approved; `B09` hang recovery never needed).

## How to read / how to update

* One row = one feature. **Status** is one of: `WORKS` (done, evidence cited), `WORKS-WITH-CAVEAT` (works, a named limitation or known defect remains), `BROKEN`
  (does not work or is an open defect/risk), `NOT-TESTED` (no evidence either way, or planned and not built), `NOT-PLANNED` (deliberately out of scope, no hardware, or superseded).
* **Where**: `primary` = stock 5.10.216-tegra, `L4` = default mainline entry, `L2` = display-only mainline (no CUDA, label still in the menu), `rescue` = `arch-usb`, `both` = primary and L4.
* **How tested** names the check id (`BOOT-04`, `CUDX-13`, `AL13`, `S06` ...), report section, date and the numbers. Check ids come from
  `xavier_os/validate/catalogue.tsv` (139 ids), `xavier_os/validate/cuda-extended/catalogue.tsv` (`CUDX-01..25`, replay: [`README`](../../xavier_os/validate/cuda-extended/README.md)),
  the desktop sweep (`sweep_desktop.sh` ids such as `S06`, `K11`) and the per-boot checks (`check_l4_*.sh`, `AL01..AL15`, `G1..G4`).
* Every statement without a measurement is marked `[INFERENCE]` or the row is `NOT-TESTED`. A stale document never overrides a newer one: order of authority is
  report 26/27 + ADR 0013 > report 25 > report 24 > 21-23 > older (see "Stale or contradicted documents" at the end).
* **Rule: a status changes only with a cited check or report** (a validation JSON, a report section, or a file in [`cuda-evidence/`](./cuda-evidence/)). Update the row, its date
  and the counts above in the same commit; keep failures as failures. New checks get new ids; old ids never change meaning.
* Replay: `xavier_os/validate/run_on_board.sh` (139 base checks, newest results in `docs/research/benchmarks/validation/`) and `xavier_os/validate/cuda-extended/run.sh` (CUDA).

Newest validation runs used here: L4 TV-on boot [`20261112T211343Z`][VAL-L4] = 109 pass / 0 fail / 12 warn / 1 skip; primary [`20261112T185945Z`][VAL-PRI] = 106 pass / 0 fail / 12 warn / 2 skip;
L4 G4 default boot `20261112T202104Z` = 106 / 1 (BOOT-02, baseline was stale, since fixed) / 14 / 1. CUDA suite on L4 today: [`cuda-evidence/`](./cuda-evidence/).
Catalogue note: the `GPU-*` rows are `stock` only (never selected on L4) and `BOOT-16`, `GPU-20..23` are `planned` rows for the retired L3 label; the L4 CUDA gate is `check_l4_boot.sh` + `CUDX-*`.

## 1. Boot & firmware (incl. base identity)

| ID | Feature | Status | Where | How tested | Known problems / next step | Evidence |
|---|---|---|---|---|---|---|
| B01 | Unattended boot into L4 (DEFAULT label, 3.0 s menu, no key) | WORKS | L4 | G4: 6/6 unattended boots, desktop 136036-136043 colours, CUDA PASS, 0 failed units, ssh 54-61 s; G3: 10/10 warm reboots; R35 (2026-11-13): one more guarded DEFAULT warm reboot with the G3 packages installed, ssh 61 s, counter 3 before/after, 0 failed units, desktop 213 136 colours, CUDA PASS; `BOOT-02` PASS (TV-boot run); `KERN-12` 22.49 s (limit 90) | A hanging/panicking L4 hangs every boot: recovery = cold power cycle + build-host serial key `0` (see B09) | [R26 §10.4-10.5][R26], [ADR 0013][ADR13], [VAL-L4] |
| B02 | extlinux menu: 6 labels (`primary`, `arch-usb`, L1, L2, L4, `arch-mainline-L4-prev`), TIMEOUT 30, DEFAULT L4 | WORKS | both | `BOOT-01` `BOOT-03` `BOOT-06` `BOOT-07` `BOOT-14` PASS; `set_default_label.sh` restore round trip byte-identical; 10-label limit of L4TLauncher documented; L4 block now `-xavier3-gpu`, `-prev` = xavier2 (menu key 5, never DEFAULT) | `set_default_label.sh` is the only tool that may change DEFAULT; L4TLauncher has no fallback to a next label | [R26 §10.3, §2.4][R26], [ADR 0013][ADR13], [R30 §11][R30] |
| B03 | `primary` stock 5.10.216-tegra (serial-menu fallback) | WORKS | primary | G1 S4 + G2 return, run `20261112T185945Z` 106 pass / 0 fail; `BOOT-04` stock Image/initrd hash-stable (29ba7487../b9001f2e..) | Only selectable with the build-host serial key within 3.0 s | [R26 §10.3][R26], [VAL-PRI] |
| B04 | `arch-usb` rescue key (kernel 5.10.216, root `/dev/sda1`) | WORKS | rescue | G2: digit 1 boots, verifier rc 0, counter 3, ssh 51 s; `BOOT-07` `BOOT-08` `BOOT-12` `STOR-09` | Key must stay plugged for the `BOOT-12` check; udiskie mounts it RW in the session (harmless) | [R26 §10.3][R26], [ADR 0006][ADR06] |
| B05 | Mainline L1 (boot profile, no GPU, serial) and L2 (boot profile + display, no CUDA) labels | WORKS-WITH-CAVEAT | L2 | Booted E1 (2026-11-11 22:16, 13.4 s kernel + 27 s userspace, `tainted`=0) and E2a (10 criteria PASS, 10-min soak); `BOOT-03` `BOOT-06` list them | Labels kept for rollback but not booted since L4 became DEFAULT; on L2 any `cuInit` crashes (no nvgpu) | [R14][R14], [R15][R15], [R25 §3 F1][R25] |
| B06 | L3 label (`arch-mainline-L3`, gpu kernel before display) | NOT-PLANNED | - | `BOOT-16` and `GPU-20..23` are `planned` rows that never ran; L3 and L4 share `/boot/omarchy/mainline-6.18.63-gpu/`, only L4 label exists | Superseded by L4 (ADR 0013); catalogue rows are stale: owner BaseValidation/Main | [R24 §5][R24], [R26 §10.5][R26] |
| B07 | Boot-chain retry counter (`SR_RF` 0x0C39041C) and `nvbootctrl verify` | WORKS | both | `UEFI-01` `UEFI-05` `UEFI-06` PASS; measured counter 2 before / 3 after `verify` on L4; 22/22 `l4_cycle.sh` guards read 3; fixture 66 + 26 checks | Counter is unreadable by any supported interface (Option R `retry_counter_read.sh` is the workaround); four unverified starts lock the board; R35.6.5 firmware identity with public tags is `[INFERENCE]` | [R26 §0-§6, §10.1-10.2][R26], [ADR 0013][ADR13] |
| B08 | `efi=noruntime` behaviour on mainline (efivars empty, `nvbootctrl dump-slots-info` cannot read slots) | WORKS-WITH-CAVEAT | L4 | `UEFI-04` PASS; `nv-update-verifier` still runs (414 ms) and exits 0; `UEFI-02` `UEFI-03` are stock-only (PASS on primary) | Slot status cannot be inspected from mainline; UEFI runtime services without `efi=noruntime` (E1b) never tested (B10) | [R14 §7.3][R14], [R26 §4.2][R26] |
| B09 | Hang recovery: cold power cycle + UEFI menu repair (ESC, Device Manager, NVIDIA Configuration, OS chain A status = Normal) | NOT-TESTED | L4 | Never needed (0 hangs in 22 boots of the G1-G4 budget); needs a person at the barrel plug | Single point of failure by design (ADR 0013); kexec trampoline (Option D) not built | [ADR 0013][ADR13], [R26 §9.3, §10.3][R26] |
| B10 | UEFI runtime services without `efi=noruntime` (E1b) and efivar access from mainline | NOT-TESTED | L4 | Needs a separate approval; may hang | Consequence today: efivarfs empty on mainline | [R14 §7.6][R14] |
| B11 | Cold boot of the NVMe Arch without the USB key; S8 retirement of the stale eMMC Ubuntu `APP` copy | WORKS-WITH-CAVEAT | L4 | Cold boot without the key PASSED 2026-11-13 (`L4TLauncher: Attempting Direct Boot`, no menu key, root `/dev/nvme0n1p1`, key PARTUUID absent, Hyprland up, `nv-update-verifier` success, CmaFree 455 MiB); a soft `poweroff` leaves the board in soft-off: replug does not power it on, press POWER | eMMC `/dev/mmcblk0p1` still carries the old Ubuntu + edited extlinux (own go after the 14-day backup soak, not before 2026-11-26); which APP UEFI reads is `[INFERENCE]` NVMe | [ADR 0011][ADR11], [ADR 0013][ADR13] |
| B12 | Root on NVMe `APP` (ext4, PARTUUID 0622fda8.., UEFI-safe features), fstab, no stale labels | WORKS | both | `BOOT-08` `BOOT-09` `BOOT-10` `BOOT-11` `BOOT-13` PASS (L4 and primary) | `orphan_file` feature present: stock 5.10 does not process it (use e2fsprogs >= 1.47 for fsck, ADR 0007) | [VAL-L4], [ADR 0007][ADR07] |
| B13 | Boot images hash-stable and module trees installed | WORKS | both | `BOOT-04` `BOOT-05` `BOOT-15` PASS | The L4 baseline (`kernel.release`, `modules_dirs`, label list incl. `arch-mainline-L4-prev`) follows the promoted `-xavier2-gpu` kernel | [VAL-L4] |
| B14 | Boot without initramfs (L4TLauncher + extlinux, root driver built in); Plymouth | NOT-PLANNED | both | `B02` sweep item NA | Design decision | [R25 §2.4][R25] |
| B15 | `/dev/mem` access limited to `nvbootctrl` (one 32-bit word); reading the whole page 0xc390000 **hung the board** once (primary) | WORKS-WITH-CAVEAT | primary | R25 §8.2 incident; `retry_counter_read.sh` strace: 1 `openat`, 1 `mmap` 4096 @0xc390000, no read/write | NEVER scan that page; only `nvbootctrl` may touch it | [R25 §8.2][R25], [R26 §3.1][R26] |
| B16 | GPU firmware blobs (gv11b, 15 files from `l4t-firmware` 35.6.5) | WORKS | L4 | 0 load failures on every L4 boot; `firmware_class.path=/usr/lib/firmware` | Redistribution licence is `[INFERENCE]` (private repack only, never published) | [R24 §2][R24], [R11 §1.3][R11] |
| B17 | UEFI Secure Boot / fuse burning | NOT-TESTED | - | `SecureBoot=0 SetupMode=1`; Secure Boot planned 3-5 pd, fuses rejected (irreversible) | Planned after module signing + lockdown | [R12 §3.2][R12] |
| B18 | Base identity: hostname, Arch ARM os-release, user `user` + sudoers, ssh host key, machine-id, sshd, time sync, locale | WORKS | both | `IDENT-01` `IDENT-02` `IDENT-03` `IDENT-04` `IDENT-05` `IDENT-06` `IDENT-07` `IDENT-08` `IDENT-09`, `KERN-13` PASS in both newest runs | `ID=omarchy` vs validators handled by the check (report 18 #10) | [VAL-L4], [VAL-PRI] |
| B19 | Base system health: failed units, journal/kernel error budgets, core dumps | WORKS-WITH-CAVEAT | both | `SVC-01` `SVC-02` `SVC-03` `SVC-04` `SVC-06` `SVC-07` PASS; `SVC-05` WARN: 10 unknown journal warnings on L4 (`systemd-sysctl: Couldn't write 'bbr'` ...), 2 on primary (zram `crypto-zstd`) | `tcp_bbr` not available on L4 (`[INFERENCE]` from the message); 4 known journal errors per L4 boot (eqosw EMEM decode, gkr-pam, bpf-restrict-fs, duplicate fcitx name) | [VAL-L4], [R26 §10.4][R26] |

## 2. Kernel

| ID | Feature | Status | Where | How tested | Known problems / next step | Evidence |
|---|---|---|---|---|---|---|
| K01 | Mainline 6.18.63 (LTS, EOL Dec 2028), DEFAULT = `-xavier3-gpu`, with OOT host1x/nvmap/nvgpu/tegra-drm | WORKS | L4 | `KERN-01` `KERN-02` `KERN-03` `KERN-04` `KERN-13` PASS; taint 4096 (OOT signed modules) accepted; 0 oops/BUG on every L4 boot (xavier1 measured 2026-11-12, xavier3 2026-11-13, see K08) | Single maintainer of 60+ carried NVIDIA patches (R11 R9); R39.2.1 nvgpu rebase is the exit route (not done) | [R24 §1][R24], [R26 §10.4][R26], [R30 §11][R30] |
| K02 | Stock 5.10.216-tegra | WORKS-WITH-CAVEAT | primary | `KERN-01` PASS, run 106 pass; PSI off (`KERN-08` WARN) | 5.10 EOL projected Dec 2026; 6,142 CVEs affect it (X09) | [VAL-PRI], [R12][R12] |
| K03 | Module signing enforced (`MODULE_SIG_FORCE`), OOT set signed | WORKS | L4 | `KERN-05` PASS (sig_enforce=Y, signer "Xavier mainline module signing") | Signing key exists once, on build-host: rebuilds elsewhere will not load | [R14 §1][R14], [VAL-L4] |
| K04 | cgroup v2, namespaces, BPF/BTF, PSI | WORKS | L4 | `KERN-06` `KERN-07` `KERN-08` `KERN-10` PASS on L4 | PSI is off on 5.10 (`KERN-08` WARN, systemd-oomd cannot work there) | [VAL-L4], [VAL-PRI] |
| K05 | zram with zstd | WORKS | L4 | `/sys/block/zram0/comp_algorithm` = `[zstd]` on the `-xavier2-gpu` L5 boot (2026-11-13); PSI present | primary stays `lzo-rle` | [R30 §7][R30] |
| K06 | Kernel lockdown | WORKS-WITH-CAVEAT | L4 | `KERN-11` WARN: lockdown = none | `lockdown=integrity` blocked until `nvbootctrl` no longer needs `/dev/mem` (plan: 2-3 pd root-only driver) | [R12 §3.2][R12] |
| K07 | Kernel log noise: `tegra-mc eqosw EMEM address decode error` (1x/boot), `bpf-restrict-fs` link failure, `mmc0 CQE recovery` (1x), `regulatory.db` missing | WORKS-WITH-CAVEAT | L4 | `SVC-03` `SVC-04` allowlisted; identical in all G3/G4 boots | Unexplained but constant; EQOS stale DMA from UEFI is `[INFERENCE]` | [R14 §7.5][R14], [R26 §10.4][R26] |
| K08 | Kernel `6.18.63-xavier3-gpu`: Docker/iptables symbols (39) + `ip6t_rt`/`xt_hl`, BBR, ZRAM zstd, CEC, CMA debugfs, OOT display set with 0401-0406 (0405 CMA-leak fix) and `DESTROY_DUMB` render-allowed | WORKS | L4 | Booted 2026-11-13 as L5, then **promoted to `arch-mainline-L4`** (DEFAULT): tier 1 109 pass / 0 fail, tier 2 51 pass / 1 fail (DSK-10 R01 VNC, idle-state flake, `vnc2.sh` passes), DISP-32 PASS, Docker 10/10, cuda-extended 23/0 + stress 5/5, llama-bench 150.35 / 8.81, 20 min soak clean, 1 serial-attached + 3 unattended DEFAULT boots (ssh in 54-61 s, counter 3 after each). `-xavier2-gpu` is `arch-mainline-L4-prev` (never DEFAULT); xavier1 left the menu, files stay on disk | MAC patch xavier-0001 is NOT in this build (MAC still pinned by `10-eth0.link`); Omarchy's idle lock (5 min) breaks `grim`-based checks until `systemctl restart sddm` | [R30 §10, §11][R30] |
| K09 | Kernel 7.x (7.3.4 canary artifacts exist) | NOT-PLANNED | - | User directive 2026-11-12: stabilise 6.18 first | `DEFAULT_KVER=7.3.4` in `versions.env` was flagged for re-decision | [R12 §0][R12] |
| K10 | Mainline kernel image reproducibility (build twice) | NOT-TESTED | build-host | Only the stock 5.10 stage-2 recipe was rebuilt bit-identically | See P03 | [R20][R20] |

## 3. CPU, power, thermal

| ID | Feature | Status | Where | How tested | Known problems / next step | Evidence |
|---|---|---|---|---|---|---|
| P01 | CPU: 8 Carmel cores online, `schedutil`, max 2265.6 MHz | WORKS | L4 | `PWR-06` PASS (0-7 on mainline; stock MODE_15W_DESKTOP has 4 cores 0-3) | 8 vs 4 cores: CPU benchmarks are not comparable between entries | [R14 §7.3][R14], [VAL-L4] |
| P02 | EMC (DRAM) pinned at 1331.2 MHz (`xavier-emc-pin.service`) | WORKS | L4 | `PWR-02` `PWR-03` PASS; 10-min soak stable; live toggle 1600 -> 1065.6 -> 1331.2 read back exactly | No EMC scaling on mainline (CPU OPP tables missing from DT); 2133 MHz/MAXN not approved; ICC floors exercised only down to 1065.6 MHz | [R15 §14.2][R15] |
| P03 | GPU clock cap 318.75..675.75 MHz (udev rule -> `xavier-gpu-cap` at first GPU open) | WORKS | L4 | Evidence: `xavier-gpu-cap status` GPU_CAP=yes (2026-11-12, see `cuda-evidence/`); `CUDX-22` | Cap is a limit vs stock 1377 MHz; devfreq node `17000000.gpu` appears only after the first GPU open | [R24 §1][R24], [`cuda.md`](./cuda.md) |
| P04 | nvpmodel power modes | WORKS-WITH-CAVEAT | primary | `PWR-01` `PWR-08` PASS on primary (MODE_15W_DESKTOP, GPU max 675750000) | No nvpmodel interface on mainline (`nvpmodel.service` fails, tolerated by `SVC-01`); MAXN/jetson_clocks never approved | [VAL-PRI], [R14 §7.3][R14] |
| P05 | MAXN / max clocks | NOT-TESTED | both | Not approved by the user | Stock MAXN reference 277/13.7 tok/s is research only | [R11 §2.3][R11] |
| P06 | Thermal zones and fan | WORKS | L4 | `PWR-04` `PWR-05` `PWR-07` PASS (3 zones < 70 C, pwm-fan cooling device); under llama-bench max 46.5 C, fan state 1 of 3; `CUDX-23` | `nvfancontrol` disabled on `*xavier*` kernels (R35 daemon aborted `__stpcpy_chk`), fan via kernel cooling device, no tach readout; sustained worst-case thermal soak (S5, 24 h) not run | [R25 §8, §9.2][R25] |
| P07 | `tegrastats` as the GPU monitor (no nvidia-smi/NVML on Tegra) | WORKS | L4 | `CUDX-17` PASS 2026-11-12: prints RAM, CPU per core, `GR3D_FREQ`, `AUX/CPU/GPU@C`; report 16 predicted it would be unavailable on mainline: refuted | Power rails read `GPU 0mW/0mW` (no INA3221 mapping), see `cuda-evidence/` | [`cuda.md`](./cuda.md) |
| P08 | RTC (max77686, max77620) | WORKS | L4 | Registered (E1) | Watchdog `/dev/watchdog*` exists but is not exercised | [R14 §7.3][R14] |
| P09 | Suspend / hibernate / lid | NOT-PLANNED | both | `X02` NA (no suspend support on the devkit under this kernel) | - | [R25 §2.3][R25] |

## 4. Storage

| ID | Feature | Status | Where | How tested | Known problems / next step | Evidence |
|---|---|---|---|---|---|---|
| S01 | NVMe KIOXIA EXCERIA G2 500 GB, PCIe Gen3 x4 | WORKS | both | `STOR-01` `STOR-02` PASS (critical_warning 0, media_errors 0, used 0 %, 49 C), `STOR-03` smartctl PASSED, `STOR-04` fs clean, `STOR-08` ext4 rw | 90 unsafe shutdowns (89 at migration, +1; from earlier hard power-offs `[INFERENCE]`): re-check if it keeps rising | [VAL-L4], [HWNVME] |
| S02 | Free space, TRIM, LLM model store | WORKS | both | `STOR-05` 387.7 GiB free, `STOR-07` fstrim.timer enabled, `STOR-06` 6 `.gguf` files in `/mnt/llm-models` (L4) | - | [VAL-L4] |
| S03 | No filesystem/block errors in the kernel log | WORKS | both | `STOR-10` PASS | - | [VAL-L4] |
| S04 | NVMe throughput on mainline | NOT-TESTED | L4 | Enumeration and link only; no I/O benchmark on 6.18 | - | [R14 §7.3][R14] |
| S05 | SATA (Marvell 88SE9171 on PCIe C1) | NOT-TESTED | L4 | Enumerates only | Never exercised | [R14 §7.3][R14] |
| S06 | eMMC | NOT-TESTED | both | Holds bootloader/ESP and the stale Ubuntu APP copy; CQE recovery once at probe | S8 step in ADR 0011 | [ADR 0011][ADR11] |
| S07 | Backup restore (Ubuntu archive on build-host) | NOT-TESTED | - | A restore from the archive was never performed (kept >= 14 days) | - | [ADR 0011][ADR11] |
| S08 | USB key detection and `ARCH-ROOT` label | WORKS | both | `STOR-09` PASS | - | [VAL-L4] |

## 5. Network

| ID | Feature | Status | Where | How tested | Known problems / next step | Evidence |
|---|---|---|---|---|---|---|
| N01 | eth0 (dwmac, Marvell 88E1510) 1 Gbps full duplex, DHCP 192.0.2.11, default route, DNS | WORKS | both | `NET-01` `NET-02` `NET-04` `NET-05` `NET-06` PASS; ssh reachable 54-61 s after every reboot | Only link up and DHCP; throughput not benchmarked | [VAL-L4], [R26 §10.3][R26] |
| N02 | Board MAC 00:00:5e:00:53:01 | WORKS-WITH-CAVEAT | both | `NET-03` PASS (assign type 3) | Mainline ignores the DT MAC; held by `10-eth0.link` in userspace; kernel patch xavier-0001 only in the unbuilt `-xavier2` | [R15 §3][R15] |
| N03 | Listener allowlist | WORKS | both | `NET-08` PASS (6 listeners) | - | [VAL-L4] |
| N04 | USB device-mode networking (`l4tbr0`, 198.51.100.0/24) | NOT-TESTED | both | `NET-07` `USB-03` PASS (UDC 3550000.usb registered), no function ever used | Not packaged on Arch | [R13 §5.2][R13] |
| N05 | Wi-Fi / Bluetooth | NOT-PLANNED | both | `NW05` `NW06` NA: no hardware | - | [R25 §2.3][R25] |
| N06 | NetworkManager panel (Omarchy Super+Ctrl+N) | NOT-PLANNED | both | `NW05` NA; networkd owns eth0 on purpose; first-run Wi-Fi toast patched (patch 0012) | - | [R25 §7][R25] |

## 6. Display

| ID | Feature | Status | Where | How tested | Known problems / next step | Evidence |
|---|---|---|---|---|---|---|
| D01 | HDMI scanout on the LG TV SSCR2 via OOT tegra-drm (1920x1080@60 managed default) | WORKS | L4 | `DISP-01` `DISP-02` `DISP-03` `DISP-04` `DISP-05` `DISP-06` `DISP-07` `DISP-08` PASS (EDID 256 B, 51 modes); TV-on boot screenshot 212 665 colours, idle CPU 4 % | tegra DRM is `card1` with the TV on, `card0` with it off (scripts must glob); `video=HDMI-A-1:e` force kept; no human visual confirmation recorded `[INFERENCE: grim screenshots only]` | [R25 §11][R25], [VAL-L4] |
| D02 | TV-off desktop (forced connector, 1024x768) | WORKS-WITH-CAVEAT | L4 | Autoload boot 2026-11-12; EDID 0 B (`DISP-06` WARN then) | Hides real hotplug state | [R25 §9.1][R25] |
| D03 | 4K (3840x2160@60/@30) | WORKS-WITH-CAVEAT | L4 | Applied temporarily: active mode, idle CPU 3 %, 44 168 colours. `-xavier2-gpu` 2026-11-13: 1080p->4K30->1080p twice and 3840x2160@60 reached 4 times (`hyprctl monitors` shows the mode); `hdmi_tmds_termadj` -1/0/6/12 all accepted, A/B inconclusive (sink does not ACK i2c 0x54 on that boot); `-xavier3-gpu`: 4K30 and 4K60 round trips return CmaFree | **4K60 is marginal** (SCDC: channel 1 ~67 errors/s, report 28 §4); 4K30 is clean; interactive load at 4K not measured; CPU rendering at 4K was 96 % of all cores under animation (report 10/18); 1080p60 stays default; the CMA retention of every 4K round trip is fixed on `-xavier3-gpu` (CU21) | [R25 §11.3][R25], [R28 §4][R28], [R30 §7][R30] |
| D04 | Hotplug after boot | WORKS-WITH-CAVEAT | L4 | `echo detect \| sudo tee .../status` then `hyprctl reload` re-read EDID (256 B, 51 modes) | A real replug was never done; ELD may stay invalid without a modeset | [R25 §11][R25] |
| D05 | DisplayPort, 4K120, HDMI CEC | NOT-TESTED | L4 | DP-1/DP-2 disconnected; 4K120 modes listed only | - | [R15 §14.5][R15] |
| D06 | GPU-accelerated desktop (GV11B render via Mesa/EGL, Chromium GPU compositing) | BROKEN | L4 | Default session: CPU llvmpipe (LLVM 23.1.4); `renderD128` is the tegra display node, not the GPU; Xwayland glamor disabled. Report 33 PHASE 2 (2026-11-13): the compositor alone now renders on the GV11B in the opt-in session `omarchy-gpu` (`D09`: Hyprland 13 % of one core vs 553 % under llvmpipe at 3840x2160@60); clients (Chromium, GL apps, Xwayland) are still llvmpipe (`D10`) | The packaged default session is still the CPU one (the board is temporarily kept in the GPU session by a one-shot SDDM override at the user's choice, R33 §12) and no client uses the GPU, so the row stays BROKEN; the open Mesa stack stays a > 12 month item (R11 M2/M3) | [R11 §4][R11], [R25 §5][R25], [R33 §11-12][R33] |
| D07 | HW video decode/encode (NVDEC/NVENC/NVJPG/VIC) | NOT-TESTED | L4 | Engines bind (`skip_engines=0`); 2026-11-19 probe found no `/dev/video*`, and `/dev/v4l2-nvenc` has `/dev/null`'s major/minor and fails a V4L2 capability query | The `l4t-init` udev rule creates that null-equivalent node; generic ffmpeg V4L2 wrappers exist, but no hardware codec run has been established | [R24 §6.1][R24], [interface probe](../research/omarchy-port/30-evidence/hardware-video-interface-20261119.txt) |
| D08 | SDDM greeter / autologin into Omarchy | WORKS | L4 | `OMA-11` `B03` PASS (greeter 40 s, Hyprland up 33 s); no SDDM/DRM race (critical chain checked) | Greeter Hyprland logs a harmless `hyprland-update-screen` SIGSEGV | [R25 §3 F4, §9.1][R25] |
| D09 | GPU-composited Hyprland, opt-in session (aquamarine-xavier-gpu patches 0001-0004, NVIDIA R36.5.2 EGL, direct scanout of NVIDIA block-linear GBM buffers) | WORKS-WITH-CAVEAT | L4 | PHASE 2 on the board (R33 §11): `egl_probe`/`dmabuf_probe` G0a (plane accepts kind-0xfe modifiers, `AddFB2WithModifiers` of NVIDIA's GBM bo accepted); `kms_present direct` 3840x2160 60.0 fps, 0 missed vblanks; real Hyprland 0.57.2 session `omarchy-gpu` renders through NVIDIA EGL (nvgpu fds open, 3 TSG channels, no llvmpipe), `grim` 1080p 203 816 colours; `scripts/anim_bench.sh` Hyprland CPU 14 % (1080p) / 13 % (4K60, 150 s) of one core vs 89 % / 553 % in the llvmpipe session; kernel log clean, temps 43 C, CmaFree 404 -> 376 MiB after drop_caches. **Human TV check (R33 §12, 2026-11-13 ~15:37Z, 1080p60): the picture "looks normal" (no tiling, stripes or flicker reported), cursor "visible".** Live 4K60 test in that session (45 s anim_bench): Hyprland 8 % of one core, machine 15 %, kernel log clean, CmaFree 404 -> 314 (4K) -> 384 MiB back at 1080p60. **2 h soak in this session (2026-11-13 15:45:06Z-17:45:12Z, 7207 s, `soak.sh`, raw verdict PASS): Hyprland pid 259740 in all 122 samples, 22 cycles of llama-bench + cuda-extended + docker + 128 MiB download, hourly 1080p->720p->1080p modesets, idle lock engaged, 0 FATAL / 0 ERROR / 0 WARN, 29 NOTE (the expected nvgpu `sm err state` of CUDX-14), hottest zone 54.9 C, CmaFree after drop_caches 385-389 then 352 flat (one 37 MiB step at the first modeset, not a leak, R31 §5d)** | Opt-in only: the packaged default stays llvmpipe (the board is kept in the GPU session at the user's choice through the one-shot override `99-xavier-gpu-once.conf`; rollback `phase2.sh rollback`). Worked around, not fixed: Hyprland 0.57.2 `initDRMFormats` sort UB (>16 modifiers) via `HYPRLAND_EGL_NO_MODIFIERS=1` + `AQ_GBM_QUERY_MODIFIER=1`; `GBM_BACKENDS_PATH` is session-global. **Still missing:** a 12 h soak in the GPU session (the 2 h run above is the longest so far; it includes no reboot), a human judgement of the 4K60 picture (the user did not watch that minute), keyboard/mouse input and the cursor plane in the GPU session (no input device was plugged in; software vs hardware cursor not distinguished), G3 (`D10`); the first `restart sddm` after a GPU session twice failed (`sddm-helper exited with 1`, a second restart fixed it; once the first restart worked). **R35 (2026-11-13): the three packages (`xavier-gpu-session`, `egl-wayland-xavier`, `egl-gbm-xavier`) are installed on the board (the four hand-placed `/opt/xavier-gpu` files and the stale `egl_platform.d` experiment dirs removed) and one guarded warm reboot landed in the GPU session by itself (Hyprland pid 685 with `XAVIER_GPU_SESSION=1` + the modlimit shim, sddm never restarted, tier 1 108 pass / 0 fail incl. SVC-04 0 lines and no core dumps, CmaFree 406 MiB after drop_caches).** Note: `99-xavier-gpu-once.conf` is not consumed by anything, so every boot is a GPU-session boot until the file is removed. A 12 h soak (run `20261113T194038Z-...-soak-g3pkg12h`, launched 2026-11-13T19:40Z) runs in this session, result pending | [R33 §11-12, §15][R33], [R31 §5d][R31], [ADR16][ADR16] |
| D10 | GL clients on the GPU (Wayland EGL, Chromium, Xwayland glamor) / explicit sync (`wp_linux_drm_syncobj`) in the opt-in GPU session | WORKS-WITH-CAVEAT | L4 | G3 on the board (R33 §14, 2026-11-13, no reboot): **C0 PASS** plain `wl_egl_client` through NVIDIA's shipped `libnvidia-egl-wayland.so.1.1.11` (it IS in the R36.5.2 apt feed) or our patched egl-wayland 1.1.24: GL_RENDERER `NVIDIA Tegra Xavier (nvgpu)`, `grim` bars exactly 255,0,0/0,255,0/0,0,255, 43-51 fps, 900/900 frame callbacks, GPU load 184-210/1000. **C2 PASS** Chromium 156 (ANGLE gles-egl): `gl_renderer` NVIDIA Tegra Xavier, `gpu_compositing`/`2d_canvas`/`webgl` enabled (CDP `SystemInfo.getInfo`). **C1 partial**: Xwayland glamor runs on NVIDIA EGL/GBM with a patched egl-gbm (xeyes/glxgears display), but X11 GL clients stay llvmpipe (GLX = Mesa, no EGL X11 platform). **C3.0 PASS** kernel 0410 module swapped at runtime: `DRM_CAP_SYNCOBJ_TIMELINE=1`, syncobj ioctls PASS, Hyprland advertises `wp_linux_drm_syncobj_manager_v1`; **C3.1 FAIL** egl-wayland 1.1.24 + explicit sync spins in `eglQueryStreamConsumerEventNV` (driver 540.5.0), client hangs | Needs three opt-in pieces, none in the packaged default: (1) patched egl-wayland/egl-gbm (`patches/egl-platform/0001-0003`, built from MIT source), (2) `modlimit-shim` or the Hyprland sort patch (else the client window is black: LINEAR external-only), (3) Chromium: its GPU sandbox can stay ON with the opt-in fd-broker shim `libgpuc-fdbroker.so` (switch `chromium-gpu-sandbox`, `xavier-gpu-session` 0.1.0-2 built bit-identical x2, NOT installed yet; R33 §16, board-measured with a hand-copied `.so`: GPU process `Seccomp: 2`, 0 `Can't initialize nvrm channel`, ANGLE NVIDIA Tegra Xavier, WebGL readback OK; residual: nvmap/nvgpu/tegra-drm ioctl surface stays open to the GPU process, helper process, no namespace sandbox); without the shim only `--disable-gpu-sandbox` (a security trade-off) avoids the nvrm errors, although Chromium does not fall back to software. 0410 gives nothing usable (explicit sync hangs) and is **not recommended for the series**. Not tested: soak with these pieces, 4K60 with GL clients, WebGL/video load, Xwayland glamor benefit. D06 (software GL for clients in the default session) unchanged. **R35 (2026-11-13): pieces (1)-(3) are packaged and installed (`egl-wayland-xavier`, `egl-gbm-xavier`, `xavier-gpu-session`; switch files `modlimit` and `xwayland-glamor` touched, `chromium-gpu` and `chromium-no-gpu-sandbox` not created). After the warm reboot `phase3.sh c0 wayland` with the PACKAGED library PASSES: `GL_RENDERER NVIDIA Tegra Xavier (nvgpu)`, grim bars 255,0,0/0,255,0/0,0,255, 1199 frame callbacks, 49.6 fps, GPU load 198/1000 avg; tegra-drm is `card1` and there is no `card0` (the patched egl-wayland works without it, no hand `mknod`). C2 (Chromium) and C1 (Xwayland glamor) not repeated with the packages (no `chromium-gpu` file; not requested).** Still to do: C2 with the packaged libraries | [R33 §13-15][R33] |

## 7. Desktop (Omarchy 4.5.0 base, package `omarchy-desktop` 0.1.0-5 deployed 2026-11-13 (-4 kept for rollback), Hyprland 0.57.2)

| ID | Feature | Status | Where | How tested | Known problems / next step | Evidence |
|---|---|---|---|---|---|---|
| O01 | Omarchy installed, Hyprland session, shell (bar, dock, notifications) | WORKS | L4 | `OMA-01` `OMA-02` `OMA-06` `OMA-16` PASS (`OMA-06` = no failed user units); sweep L4 final run: 136 results = 115 PASS, 14 NA, 1 SKIP, 6 FAIL (all classified) | Software rendering only (D06); Hyprland idle 3 % of 8 cores at 1080p | [R25 §9.6][R25], [VAL-L4] |
| O02 | Omarchy install/lock reproducibility on the board | WORKS | L4 | `OMA-04` `OMA-15` PASS: 911 installed packages equal the lock, config sha256 locked; rerun of the install script = 0 changes | `lock/` refresh for platform 0.1.0-2/-4 owned by ReproPipeline | [R25 §7-8][R25], [VAL-L4] |
| O03 | Jetson defaults: software-render env, monitor block, repo order, quickshell, modules-cleanup mask | WORKS | L4 | `OMA-07` `OMA-08` `OMA-09` `OMA-10` `OMA-12` `OMA-13` `OMA-14` PASS | Patches 0007-0012 are upstream-PR candidates, none filed | [R25 §4, §7][R25] |
| O04 | Hyprland config verification (`--verify-config`) | WORKS-WITH-CAVEAT | both | `OMA-03` SKIP (opt-in): exits 139 whenever the config uses `hl.timer` (upstream hyprwm/Hyprland#16591); real session unaffected | Draft upstream report exists, a human must post it | [R25 §3 F5][R25] |
| O05 | Real input path (ydotool/uinput): shortcuts, menus, Chromium, Nautilus, terminals, btop | WORKS | L4 | Sweep K01-K25, 73 Omarchy menu sub-items open/close, reversible settings apply and restore | `OM02` `OM09` were script bugs (fixed, not rerun); `wtype` modifier chords do not trigger binds (F8, not investigated) | [R25 §2.1, §9.6][R25] |
| O06 | Chromium 156 (llvmpipe), web apps, TUIs, nvim, portals, clipboard, fonts, OCR | WORKS | L4 | `chromium1.png`, sweep groups C/A/H | No GPU compositing; Spotify has no aarch64 package | [R25 §2.2][R25] |
| O07 | Screenshot and screen recording, themes, video wallpaper | WORKS | L4 | `omarchy-capture-screenshot`, wf-recorder (CPU h264 1080p); Nord/Catppuccin/Tokyo Night ~2 s each; `owe-render` works without OWE_* vars on L4 | No HW encode; 94 MB intro videos package not installed | [R25 §2.2, §8][R25] |
| O08 | Lock screen with real PAM, idle lock | WORKS | L4 | `L01`-`L03` PASS; idle lock fired after 300 s | Unlock test used a temporary pam_permit stand-in (restored, cmp-verified) | [R25 §2.3, §8][R25] |
| O09 | Time/weather/reminders, notifications | WORKS | L4 | `WR01`-`WR08` PASS (reminder fired after 57 s) | Weather needs internet (wttr.in) | [R25 §9.6][R25] |
| O10 | Screensaver | WORKS-WITH-CAVEAT | L4 | `SC01` `SC05` `SC07` PASS; `SC06` FAIL was a script bug (fixed, PASS on rerun) | Standalone it sometimes exits at once; CPU cost reported as 4 % and 39 % of 8 cores in different runs (unreconciled) | [R25 §9.6][R25] |
| O11 | Dictation (superwhisper) | WORKS-WITH-CAVEAT | L4 | `VO01`-`VO05` inventory PASS | No microphone: recording/transcription NOT-TESTED; offline mode needs ARMv8.2 dot-product CPU (`superwhisper doctor` WARN) | [R25 §9.6][R25] |
| O12 | Nautilus file manager | WORKS-WITH-CAVEAT | L4 | `FM01` `FM03` `FM04` `FM05` PASS; `FM02` FAIL: `omarchy-launch-nautilus-cwd` opens Home beside a scripted foot | Unresolved: retest with an interactive shell | [R25 §9.6, §10.4][R25] |
| O13 | `omarchy-update` / `pacman -Syu` end to end | NOT-TESTED | L4 | Dry run on a db copy: 72 packages (no kernel/firmware/l4t/cuda in the set); never executed; `PKG-06` counts pending updates | Partial-upgrade guard `OMARCHY_ALLOW_DIRECT_PACMAN`; update drill S6 not run | [R25 §2.4][R25] |
| O14 | `remove_omarchy_desktop.sh` | NOT-TESTED | L4 | Passed in an Arch ARM aarch64 container on build-host (13/13 checks, 9 defects fixed) but never on the board | Hook `05-omarchy-passwordless-revoke` aborts under qemu-user (stubbed) | [R25 §9.7][R25] |
| O15 | Snapshots (snapper/Limine), power panel, brightness, fingerprint, printing | NOT-PLANNED | both | `X01`-`X05` `K23` NA: ext4, no battery, no hardware | - | [R25 §9.6][R25] |
| O16 | Docker TUI launcher (`omarchy-launch-docker-tui`) | NOT-TESTED | L4 | Needs a polkit agent; `lazydocker` itself renders against the daemon | See C03 | [R27 §5][R27] |

## 8. Audio

| ID | Feature | Status | Where | How tested | Known problems / next step | Evidence |
|---|---|---|---|---|---|---|
| A01 | HDA (tegra-hda) + APE sound cards enumerate | WORKS | both | `AUD-01` `AUD-03` PASS | - | [VAL-L4] |
| A02 | HDMI audio to the TV: valid ELD, PipeWire HDMI sink, tone playback | WORKS-WITH-CAVEAT | L4 | `AUD-02` PASS (`LG TV SSCR2`); `pw-play --target ...HDMI3__sink` 440 Hz 5 s exit 0, ALSA stream RUNNING; **user confirmed audible sound from the TV on 2026-11-13 ("audio works")**; board read 2026-11-13 ~16:00Z: default sink is `alsa_output.platform-3510000.hda.HiFi__HDMI3__sink` (hw:HDA,8) at volume 0.71 | Default sink was selected by hand (not by a package default); ELD invalid when the TV is off or plugged late; what the user played is not recorded; analog output and microphone untested (`A03`) | [R25 §11.2][R25] |
| A03 | Analog (rt5659 / APE) output and microphone | NOT-TESTED | L4 | Only the APE stereo-fallback sink exists; no microphone (`VO04` NA) | - | [R25 §9.6][R25] |

## 9. Input

| ID | Feature | Status | Where | How tested | Known problems / next step | Evidence |
|---|---|---|---|---|---|---|
| I01 | Physical USB keyboard and mouse | WORKS-WITH-CAVEAT | L4 | 2026-11-13 ~16:00Z, user plugged a Logitech USB Receiver (046D:C52B, Unifying: keyboard + mouse + consumer/system control, `hid-generic`, enumerated on `tegra-xusb` bus 1-4, event5/event6); raw evdev capture while the user typed: keyboard 2160 B = 90 events in 12 s; mouse 30912 B = 1288 events in 20 s; `hyprctl cursorpos` changed 1158,417 -> 980,664 -> 1178,223 in the running GPU-composited session; the user reports both "work" | Tested only in the GPU-composited session (D09) and only with this one wireless receiver (no wired keyboard, no typing into an app was read back, no click-through checked by Main); the software session, the lock screen password entry and SDDM text entry are not exercised with a real keyboard; `libinput` CLI is not installed on the board | [R25 §2.1][R25], this session (report 33 §12) |
| I02 | Synthetic input (uinput/ydotool) | WORKS | L4 | Whole sweep K/M/S groups | Test tool, not a feature for users | [R25 §2.1][R25] |
| I03 | Touch, webcam, FIDO2, Bluetooth HID | NOT-PLANNED | both | `X03` NA: no hardware | - | [R25 §9.6][R25] |

## 10. USB

| ID | Feature | Status | Where | How tested | Known problems / next step | Evidence |
|---|---|---|---|---|---|---|
| U01 | xHCI host (480 / 5 Gbps), USB storage (rescue key) | WORKS | both | `USB-01` `USB-04` PASS; key at 5 Gbps | - | [VAL-L4] |
| U02 | USB device mode (tegra-xudc) and USB-C role switching | NOT-TESTED | both | `USB-03` PASS only proves a UDC is registered | No gadget/function ever configured on mainline | [R14 §7.3][R14] |

## 11. Containers

| ID | Feature | Status | Where | How tested | Known problems / next step | Evidence |
|---|---|---|---|---|---|---|
| C01 | Docker 29.9.3 (containerd 2.4.2, runc 1.5.2, compose 5.7.0, buildx 0.38.2) via `xavier-dockerd` + **iptables (legacy xtables) backend** on `-xavier2-gpu` and `-xavier3-gpu` (the wrapper's nftables backend is kept only for kernels without `xt_MASQUERADE`, e.g. `-xavier1-gpu`) | WORKS | L4 | `docker_check.sh --expect-backend iptables` 10/10 PASS 2026-11-13 on xavier2 and again on xavier3 (hello-world, DNS, NAT egress, published port on 127.0.0.1 and LAN, build, compose, overlayfs, cgroup v2); functional DKR-01..08 PASS | Needs `net.ipv4.ip_forward=1` (set by the wrapper); daemon warns "Failed to delete conntrack state ... invalid argument" (harmless, cause not investigated) | [R30 §7, §10][R30], [R27 §1, §5][R27] |
| C02 | Docker after a reboot (docker.socket activation, ip_forward, desktop/GPU unaffected) | WORKS | L4 | Functional tier (DKR-01..08) PASS on the first boot of `-xavier2-gpu` and again after the promotion; 3 unattended reboots followed by a clean tier 1 | No Docker check in `xavier_os/validate` tier 1 yet (V05) | [R30 §7, §9][R30] |
| C03 | Sudoless docker (`docker` group) | NOT-TESTED | L4 | User decision pending: group is root-equivalent (`SEC-08` expects it absent) | - | [R27 §5][R27] |
| C04 | GPU / CUDA in containers (nvidia-container-toolkit, `--runtime nvidia`, `--gpus`) | NOT-TESTED | L4 | Manual device passthrough in a network-isolated BusyBox container: CUDA deviceQuery PASS and a 32-element CUDA vector kernel PASS on 2026-11-13; host `/usr` and `/usr/lib` mounted read-only | NVIDIA Container Toolkit and `--gpus` remain untested; broad host mounts and exposed driver ioctls are not a production deployment | [`cuda.md` §7](./cuda.md), [R27 §6][R27] |
| C04 | GPU / CUDA in containers (nvidia-container-toolkit, `--runtime nvidia`, `--gpus`) | WORKS-WITH-CAVEAT | L4 | 2026-11-21: CUDA 12.6 on system Docker with digest-pinned Ubuntu ARM64: standalone `--gpus all` and `device=0`, both explicit NVIDIA-runtime routes, no-request and invalid-device controls. Verified rollback to CSV and re-enabled CDI; `runc` remains default | Privileged Docker access on one board; GPU exclusivity, board reboot and production isolation unverified; Tegra ioctls and kernel shared | [ADR 0020](../decisions/0020-opt-in-system-docker-cdi.md) |
| C05 | `daemon.json` log limits / dns / bip (Omarchy reference) | NOT-TESTED | L4 | Not applied: container logs grow unbounded | Package should own the file | [R27 §6][R27] |
| C06 | ufw / host firewall | WORKS | L4 | `iptables_probe.sh` 33 ok / 0 FAIL / 1 skipped on `-xavier3-gpu` (comment, multiport, recent, REJECT, limit, MASQUERADE, ip6 rt/hl work); ufw's real rules load in a throw-away netns (v4 95 rules, v6 131 rules, `30-evidence/x3-ufw-real-rules-netns.txt`). **ACTIVE since 2026-11-13T16:02:41Z** via `enable_ufw.sh apply` (Omarchy's `firewall.sh` + `ufw allow 22/tcp comment xavier-ssh` first, guard timer armed then cancelled): 17 checks pass (fresh ssh over IPv4 and IPv6, build-host TCP/22 banner, unused port DROPs, 53317 passes, DHCP renew refreshes the lease, RA refreshes the default route, Docker DNS + egress, a public-source client is blocked from a published port until `ufw-docker allow` and blocked again after the delete); `SEC-06` PASS; `docker_check.sh` 10/10; the rollback was run live once (0 rule diff vs the pre-state snapshot) | **Persistence across a reboot VERIFIED 2026-11-13 (R35, one guarded warm reboot, DEFAULT label, ssh up in 61 s, no console needed): `ufw.service` started by itself and is active, the same 22/tcp (v4+v6) `xavier-ssh`, 53317 and two `allow-docker-dns` rules, 11 DOCKER-USER rules, `enable_ufw.sh status` fresh ssh OK + unused port DROP, `docker_check.sh --expect-backend iptables` 10/10, tier 1 SEC-06 PASS.** Notes: (`ufw.service` enabled, `Before=sysinit.target`, drop-in `ConditionKernelVersion=*xavier*` skips it on the stock kernel); ufw-docker's default DOCKER-USER block trusts RFC1918 sources (LAN hosts reach published ports, public sources do not); `ufw disable` leaves chains and FORWARD ACCEPT behind (`enable_ufw.sh rollback` cleans); the installer's firewall step (`install_omarchy_desktop.sh --firewall auto`) is not run on the board yet | [R34][R34], [R30 §10][R30] |
| C07 | Podman / iptables-legacy | NOT-PLANNED | - | Rejected in R27, podman never tried | - | [R27 §3][R27] |
| C08 | Docker on `primary` (5.10) | NOT-TESTED | primary | The Ubuntu-era daemon had `default-runtime: nvidia`; nothing re-measured on Arch | - | [R13 §5.2][R13] |

## 12. Security & hardening

| ID | Feature | Status | Where | How tested | Known problems / next step | Evidence |
|---|---|---|---|---|---|---|
| X01 | Sysctl hardening (`kptr_restrict`, `dmesg_restrict`, `unprivileged_bpf_disabled`, sysrq, perf, ptrace, protected links, user namespaces) | WORKS-WITH-CAVEAT | both | `SEC-01` `SEC-10` WARN on L4 (kptr_restrict=0, sysrq=1, no `90-xavier-hardening.conf`); `SEC-02` `SEC-03` PASS on L4, `SEC-03` WARN on primary; `SEC-04` (user-namespace policy recorded) PASS on both | File `/etc/sysctl.d/90-xavier-hardening.conf` planned (P0-2 in report 12 §8) | [R12 §6.2][R12], [VAL-L4] |
| X02 | ssh authentication | WORKS-WITH-CAVEAT | both | `SEC-05` WARN: password authentication on = accepted risk (user declined hardening 2026-11-11) | Plan: drop-in `50-xavier.conf` | [R12 §6.4][R12] |
| X03 | Host firewall | WORKS-WITH-CAVEAT | L4 | ufw active since 2026-11-13T16:02:41Z, default deny incoming / allow outgoing, `22/tcp` (IPv4 + IPv6, `xavier-ssh`), LocalSend 53317 and Omarchy's two `allow-docker-dns` rules; `SEC-06` PASS (active, 22/tcp allowed; flagged WARN if inactive, and when active without the ssh rule); fresh ssh over v4/v6 after the enable, an unused port times out; Docker egress works, ufw-docker's DOCKER-USER block active; **still active with the same rules after the warm reboot of 2026-11-13 (R35)** | Persistence across a reboot verified 2026-11-13 (C06, R35); published container ports stay reachable from RFC1918 LAN clients (ufw-docker default), blocked for public sources, `ufw-docker allow NAME PORT` opens one; `primary` (5.10) has no firewall (the kernel cannot load ufw's rules; the install step skips it); ssh password auth stays (X02) | [R34][R34] |
| X04 | Device-node exposure | WORKS-WITH-CAVEAT | L4 | `SEC-07` WARN: `/dev/host1x-fence` 0666 (OOT devnode), `vhost-*`; GPU nodes root:video 0660. `/dev/v4l2-nvenc`, also flagged, has the null device's major/minor | Plan: `cuda` group + DeviceAllow | [R24 §3.2][R24], [R12 §6.1][R12], [video probe](../research/omarchy-port/30-evidence/hardware-video-interface-20261119.txt) |
| X05 | Privilege model | WORKS-WITH-CAVEAT | both | `SEC-08` `SEC-11` : NOPASSWD sudo for `user` (accepted, user grant 2026-08-05); `video` group present | - | [VAL-L4] |
| X06 | CVE watch (arch-audit, security-update timer, KEV matching) | NOT-TESTED | both | `SEC-09` WARN: not implemented | Planned P0-5/P1-1 | [R12 §6.5][R12] |
| X07 | Mitigations and CPU hardening (KPTI/spectre on Carmel, init_on_alloc, KFENCE) | NOT-TESTED | L4 | `fragments/40-hardening.config` landed per R16 (check-config 452 symbols) but runtime state not measured; whether 6.18 forces KPTI on Carmel is unchecked | - | [R16 §1][R16], [R13 §5.1][R13] |
| X08 | Security debt of 5.10.216 | BROKEN | primary | 6,142 CVEs affect it, 2,059 never fixed, 9 CISA KEV (computed from vulns.git 2026-11-11) | Cannot be caught up; use L4 by default | [R12 §2.1][R12] |
| X09 | Security of 6.18.63 + OOT NVIDIA code | WORKS-WITH-CAVEAT | L4 | 110 open CVEs on 6.18.63 (computed, only 44 of the 6,142 still affect it) | NVIDIA nvmap/nvgpu/nvhost CVE-parity audit and ioctl fuzz (5-8 pd) not done; CUDA 12.2 never receives fixes | [R12 §2.2, §3.1][R12] |
| X10 | Module signing / lockdown / Secure Boot chain | WORKS-WITH-CAVEAT | L4 | `KERN-05` PASS; `KERN-11` WARN none; Secure Boot off | See K06, B17 | [R12 §3][R12] |

## 13. Packaging & reproducibility

| ID | Feature | Status | Where | How tested | Known problems / next step | Evidence |
|---|---|---|---|---|---|---|
| R01 | Package database health, signing, forbidden packages, held packages, locks on disk | WORKS | both | `PKG-01` `PKG-02` `PKG-04` `PKG-05` `PKG-07` `PKG-08` PASS | - | [VAL-L4] |
| R02 | Reference rootfs lock equals installed set | WORKS-WITH-CAVEAT | both | `PKG-03` WARN: `l4t-nvfancontrol` installed 35.6.5-2 vs lock -1; `PKG-06` counts pending updates | ReproPipeline is rebuilding the l4t `-2` packages and locks | [R25 §9.2][R25] |
| R03 | Source pins and package builds | WORKS | build-host | `make fetch` 57/57 pins verified; 23/23 packages built twice bit-identical | `l4t-r36` packages (core/cuda/3d-core) are not bit-reproducible | [R20][R20] |
| R04 | Rootfs tarball | WORKS-WITH-CAVEAT | build-host | Two builds: 11 of 69,530 paths differ (random keyring, hostid, java cacerts, ldconfig cache): content-reproducible, not bit | Documented class `content` | [R20][R20] |
| R05 | Mainline kernel/modules/OOT sets reproducible and signed | NOT-TESTED | build-host | Built once; not built twice; signing key held once | Key custody (YubiKey subkey) planned | [R20][R20], [R12 §6.6][R12] |
| R06 | Ansible/provisioning container test | WORKS-WITH-CAVEAT | build-host | Passes; does not cover systemd units, hostname, GPU/CUDA install, Omarchy install | - | [ADR 0012][ADR12] |
| R07 | Private l4t/CUDA repacks (never published) | WORKS-WITH-CAVEAT | build-host | sha256-pinned from NVIDIA apt; NVIDIA CDN has no retention, licence forbids redistribution | Single fragile upstreams (ALARM, NVIDIA CDN) | [ADR 0012][ADR12] |

## 14. Validation suite

| ID | Feature | Status | Where | How tested | Known problems / next step | Evidence |
|---|---|---|---|---|---|---|
| V01 | `xavier-validate` base catalogue (139 ids, 6 profiles) | WORKS | both | Fixture run: 1681 assertions passed, 0 failed (`tests/run_tests.sh --no-static`, 2026-11-13, incl. SEC-06's ssh-allow-rule check); real runs: L4 109/0/12/1, primary 106/0/12/2 | `GPU-*` rows are stock-only, `GPU-06` is opt-in; `BOOT-16`/`GPU-20..23` are stale `planned` rows | [R25 §8.1][R25], [VAL-L4], [VAL-PRI] |
| V02 | CUDA extended suite `CUDX-01..25` (new) | WORKS-WITH-CAVEAT | both | Off-board `tests/selftest.sh` 201 assertions held, 0 failed; board 2026-11-12 `CUDX-01..24`: run 3 = 23 PASS / 1 WARN (`CUDX-04`) / 0 FAIL; post-reboot per-check run = 22 PASS / 1 WARN / 1 FAIL (`CUDX-21`): [`cuda-evidence/`](./cuda-evidence/) | `CUDX-25` not run as a judged check on the board; first run on `primary` not done (no boots allowed); `ReplayTests` wires it into `run_on_board.sh` / Makefile | [README](../../xavier_os/validate/cuda-extended/README.md) |
| V03 | Per-boot guards (`check_l4_boot.sh`, `check_l4_autoload.sh` AL01-AL15) | WORKS | L4 | 22/22 guards read counter 3; autoload 13 PASS / 0 FAIL on every boot | - | [R26 §10.1][R26] |
| V04 | Desktop sweep (`sweep_desktop.sh`) | WORKS-WITH-CAVEAT | L4 | 136 results: 115 PASS, 14 NA, 1 SKIP, 6 FAIL (classified: script bugs fixed except FM02) | `FM02` open; `OM02` `OM09` fixed, not rerun | [R25 §9.6][R25] |
| V05 | Docker check in the validation suite | NOT-TESTED | L4 | Not implemented | Owner BaseValidation (R27 §6) | [R27 §6][R27] |
| V06 | S5 soak, S6 update drill, S7 security audit | NOT-TESTED | L4 | `soak.sh` written and live-tested for 10 min (report 31 §5). **The first 12 h soak ABORTED** (started 2026-11-13T12:16Z, aborted 13:37:30Z at 4839 s of 43200 s, `CmaFree 39 MiB < 128 MiB` from page cache of a 22.7 GB file copy, not a leak; the 81 minutes before were clean; data in `/var/tmp/xavier-soak/` on the board). The abort rule is now page-cache aware (off-board tested only). **A 2 h soak in the GPU-composited session PASSED** (`20261113T154458Z-6.18.63-xavier3-gpu-soak-gpu2h`, 15:45:06Z-17:45:12Z, 7207 s, raw verdict PASS, 0 FATAL / 0 ERROR / 0 WARN, 29 NOTE, 122 samples, 22 cycles, no reboot; summary files in `docs/research/benchmarks/soak/`, report 31 §5d). **That is 2 h, not the 12 h bar:** the 12 h soak (S5), the 5 warm reboots and the final validation are pending and not claimed. **A second 12 h soak is RUNNING** (`20261113T194038Z-6.18.63-xavier3-gpu-soak-g3pkg12h`, from 19:40:38Z, ends ~07:40Z) **and is PERTURBED in hour 1**: Chromium experiments ran on the board 20:10-20:43Z (13 bounded windows, report 33 §16) and 2 cuda-extended cycles (20:32Z, 20:40Z) failed `CUDX-25` ("CUDX-18 lost 22 / 29 MiB") inside those windows, so its raw verdict will carry 2 ERRORs; steady CmaFree went 406 -> 368 MiB and stayed flat; attribution is by timing only; cycles from 20:45Z passed (interim reading ~20:55Z, report 31 §5e) | Needed before calling the OS "stable"; this row changes only after a cited 12 h soak summary; a clean 12 h rerun is recommended over adjudicating the perturbed run (R31 §5e) | [R31 §5c-7][R31], [Charter][CHARTER] |

**`CmaFree` wording (V02, V06, `CU21`, `CMA-01/02`, `DSP-11`, `DISP-32`, `CUDX-25`):** a raw `CmaFree` reading depends on the page cache (clean movable pages live in the CMA pool: 14 GB of file I/O took 402 -> 12 MiB in 5 s and `drop_caches` gave it back; modesets still worked at 28 MiB). Use the value read after `sync; drop_caches 1`. The tools read it that way since 2026-11-13 (off-board tested, not re-run on the board); the first 12 h soak aborted at 4839 s because of this effect, not a leak ([R31 §5c][R31]).

## 15. Upgrades & maintenance

| ID | Feature | Status | Where | How tested | Known problems / next step | Evidence |
|---|---|---|---|---|---|---|
| M01 | Rollback by serial menu (primary / arch-usb) | WORKS | both | G2: arch-usb and return to primary, counter 3; restore of DEFAULT byte-identical | Needs build-host serial key | [R26 §10.3][R26] |
| M02 | Kernel update procedure (`xavier-l4t-boot update`, arch + arch-prev labels) | NOT-TESTED | L4 | Planned in report 12 §6.5; not built | - | [R12 §6.5][R12] |
| M03 | Weekly `xavier-security-update.timer` with snapper snapshot | NOT-TESTED | L4 | Not implemented; ext4 has no snapshots (`omarchy-snapshot create` exits 1) | - | [R12 §6.5][R12], [R25][R25] |
| M04 | Firmware: R35.7 / JetPack 5.1.8 | NOT-TESTED | primary | Board runs R35.6.5; sublevel content unverified | ADR on flashing R35.7 pending | [R12 §2.2][R12] |
| M05 | Ubuntu retirement (S8) | WORKS-WITH-CAVEAT | - | See B11: cold boot without the key passed 2026-11-13; eMMC copy still to empty | - | [ADR 0011][ADR11] |

## 16. Open GPU stack research (nothing run on hardware unless stated)

| ID | Feature | Status | Where | How tested | Known problems / next step | Evidence |
|---|---|---|---|---|---|---|
| G01 | Vulkan on the stock Tegra ICD (llama.cpp Vulkan vs CUDA 12.2) | WORKS-WITH-CAVEAT | primary | E0 2026-11-11: Qwen3-8B Q4_K_M tg128 6.85 vs 9.07 tok/s (75.5 %), pp512 53.4 vs 150.9 (35 %); output identical to CUDA | No cooperative matrix; not run on L4 | [BENCH-VK], [R11 §2.3][R11] |
| G02 | NVK (Mesa) over nvgpu (`nvkmd_nvgpu`) | NOT-TESTED | - | Mock only; M2b 25-45 pd | Tegra marked not conformant upstream | [R11 §2][R11], [ADR 0010][ADR10] |
| G03 | nouveau GV11B | NOT-PLANNED | - | Patches compile on 6.18.63/7.3.4 only; 120-300 pd, no firmware licence answer | Does not fit 12 months | [R11 §1][R11] |
| G04 | Open CUDA layer (cubin shim on NVK, M4) | NOT-PLANNED | - | Not started; 65-140 pd | PyTorch/cuBLAS/cuDNN not feasible | [R11 §3][R11] |
| G05 | NVIDIA open-gpu-kernel-modules / Nova | NOT-PLANNED | - | Turing+ only (needs GSP) | - | [R11 §1.4][R11] |
| G06 | R35 libcuda on an R36 nvgpu | NOT-PLANNED | - | NO-GO analysis (four ioctl sizes change); superseded by the R36.5.2 userland that works on L4 | - | [R13 §4][R13] |

## 17. Remote desktop & remote access

| ID | Feature | Status | Where | How tested | Known problems / next step | Evidence |
|---|---|---|---|---|---|---|
| RD01 | ssh | WORKS | both | `IDENT-06` PASS | Password auth on (X02) | [VAL-L4] |
| RD02 | VNC (`omarchy-remote-vnc`, wayvnc on a unix socket) | WORKS-WITH-CAVEAT | L4 | RFB 3.8 handshake + one 1920x1080 framebuffer update on L4 (`DSK-10` `R01` PASS; also with the session idle-locked and DPMS off, `soak/vnc_probe.sh` 4/4); the earlier `R01` flake was a fixed 8 s sleep + single try in the test, now a 40 s retry | wayvnc answers 1.5-3 s after `enable` returns; no interactive client test | [R31 §3][R31], [R25 §2.3][R25] |
| RD03 | RDP / Sunshine / other remote-display | NOT-TESTED | L4 | Not evaluated | - | - |

## 18. Gaming and other features (not planned)

| ID | Feature | Status | Where | How tested | Known problems / next step | Evidence |
|---|---|---|---|---|---|---|
| Z01 | Steam / Proton / GPU-accelerated games | NOT-PLANNED | - | No GPU render stack (D06); aarch64 | - | [R11 §4][R11] |
| Z02 | Camera (argus/V4L2 capture), DLA, PVA, OFA | NOT-TESTED | - | Nodes never exercised | Not needed for the stated goals | [R13 §4][R13] |
| Z02 | Camera (argus/V4L2 capture), DLA, PVA, OFA | WORKS-WITH-CAVEAT | L4-dla | `nvhost-nvdla` (OOT, signed) exposes `/dev/nvhost-ctrl-nvdla0/1` on the `arch-mainline-L4-dla` label (experimental DTB, menu 6, never DEFAULT); udev autoloads it; `cudlaDeviceGetCount` = 2 (report 38). TensorRT 8.5.2 builds and infers a DLA-requested conv engine with exact outputs (placement unverified; CU11) | DLA placement is unverified; TensorRT 10.4 still cannot build any engine on Xavier; camera/PVA/OFA untested | [R38](../research/omarchy-port/38-dla-driver.md), [R37 §TensorRT](../research/omarchy-port/37-cuda-126-native.md) |
| Z03 | Spotify, Signal, 1Password launchers | NOT-PLANNED | - | Spotify has no aarch64 package; lazydocker/Signal/1Password install on first launch (not run) | - | [R25 §2.2][R25] |

## 19. CUDA / GPU compute (required feature; per-library detail in [`cuda.md`](./cuda.md))

| ID | Feature | Status | Where | How tested | Known problems / next step | Evidence |
|---|---|---|---|---|---|---|
| CU01 | CUDA 12.2.140 toolkit: `nvcc` for sm_72 (host g++-12) | WORKS | both | `CUDX-01` PASS (14 programs build, SASS present), `GPU-08`; 2026-11-12 | Rolling Arch gcc/glibc can break the host-compiler pin; first build 35-90 s per program (cache with `CUDX_CACHE`) | [cuda.md §3](./cuda.md), `cuda-evidence/run3-*` |
| CU02 | Driver + runtime + device properties (R36.5.2 libcuda driver 12060, runtime 12020, `Xavier` sm 7.2, 8 SMs, 31120 MiB) | WORKS | L4 | `CUDX-02` PASS; primary reports driver 12020 via `cuda-compat-12-2` (`GPU-03` PASS) | Use `xavier-cuda-env`, not `cuda-12.2-env` ("double free" abort, R26 §10.2); `sm_khz` reports 1377000 kHz regardless of the cap | [cuda.md §1-2](./cuda.md), [R26][R26] |
| CU03 | Streams, events, priorities | WORKS | L4 | `CUDX-03` PASS | - | `cuda-evidence/run3-*` |
| CU04 | Unified (managed) memory | WORKS-WITH-CAVEAT | L4 | `CUDX-04` WARN: `cudaMemPrefetchAsync` and `cudaMemAdvise(PreferredLocation)` return error 101; `concurrentManagedAccess=0` | Data movement works, hints do not; code must not rely on prefetch | [cuda.md §2-3](./cuda.md) |
| CU05 | CUDA graphs | WORKS | L4 | `CUDX-05` PASS (1005 us/launch vs 894 us plain streams) | No benefit on tiny graphs | `cuda-evidence/run3-*` |
| CU06 | Cooperative groups (grid sync) | WORKS | L4 | `CUDX-06` PASS | - | `cuda-evidence/run3-*` |
| CU07 | NVRTC + driver API (cubin and PTX JIT) | WORKS | L4 | `CUDX-07` PASS | - | `cuda-evidence/run3-*` |
| CU08 | Volta tensor cores (HMMA, WMMA) | WORKS | L4 | `CUDX-08` PASS (80 HMMA in SASS); fp16 cuBLAS 1.39 TFLOPS (`CUDX-13`) | Do not build llama.cpp with `GGML_CUDA_FORCE_MMQ` (-40 % pp) | [cuda.md §4](./cuda.md) |
| CU09 | cuBLAS / cuBLASLt 12.2.5.6 | WORKS | L4 | `CUDX-13` PASS (GemmEx/Hgemm/batched/Lt diff 0), `GPU-05` primary | Only 12.2.5.6 has Volta SASS (190 sm_72 members); >= 12.4 ARCH_MISMATCH | [cuda.md §3](./cuda.md) |
| CU10 | cuFFT 11.0.8, cuRAND 10.3.3, cuSPARSE 12.1.2, cuSOLVER 11.5.2 | WORKS | L4 | `CUDX-09` `CUDX-10` `CUDX-11` `CUDX-12` PASS | CUDA 12.6 NPP exercises found stride-error and bilinear-comparison failures; CUPTI and NVTX are outside this row's coverage | `cuda-evidence/run3-*`, [CUDA 12.6 validation](./cuda126-validation-queue.md#7-reusable-cuda-feature-coverage-and-129-comparison) |
| CU11 | cuDNN and TensorRT | BROKEN | both | `CUDX-16` PASS = absent; stock cuDNN 8.6 / TRT 8.5.2 are CUDA 11.4 only | Blocks GPU PyTorch/ONNX convolutions; no CUDA-12 cuDNN for JetPack 5 | [cuda.md §3](./cuda.md) |
| CU11 | cuDNN and TensorRT | WORKS-WITH-CAVEAT | both | Optional CUDA 12.6 cuDNN 9.10.2 passes `CUDX-26` and PyTorch FP32/FP16 grouped convolution and both gradients on L4. TensorRT 8.5.2 (JetPack 5, CUDA 11.4) builds and runs a GPU engine and, with the DLA driver loaded, a DLA-requested conv engine with exact outputs on every element (2026-11-23) | TensorRT 10.3/10.4 cannot create a builder config on Xavier (no T194 entry; unchanged with the DLA driver live and 2 DLA cores reported); DLA placement unverified (loadable-tactic deserialize warnings); the working build is the legacy 8.5.2, not 12.6 | [R37 §TensorRT](../research/omarchy-port/37-cuda-126-native.md), [CUDA status](./cuda.md) |
| CU12 | compute-sanitizer / cuda-gdb / cuobjdump / nvdisasm | WORKS-WITH-CAVEAT | L4 | CUDA 12.6 tools passed kernel disassembly and sanitizer checks; `xavier-cuda-12.6-gdb` reached a real `sm_72` breakpoint with the optional packaged backend | Private backend package, selected only by its launcher; synccheck tested only with a valid-barrier control | [tool output](../research/omarchy-port/30-evidence/cuda126-portability-imaging-20261119.txt), [installed debugger test](../research/omarchy-port/30-evidence/cuda126-debugger-installed-20261120.txt) |
| CU13 | Nsight Systems / Compute / nvprof | NOT-TESTED | L4 | Binaries absent on L4 | Needed to explain the small `fa=0` llama.cpp gap | [cuda.md §3](./cuda.md) |
| CU13 | Nsight Systems / Compute / nvprof | WORKS-WITH-CAVEAT | L4 | Rebuilt CUDA 12.6 Nsight Systems recorded the expected kernels; rebuilt Nsight Compute CLI verified launch sizes and positive durations as root | Unprivileged Nsight Compute reports insufficient privileges; nvprof, GUI and broader profiling remain untested | [Rebuilt profiler test](../research/omarchy-port/30-evidence/cuda126-nsight-rebuilt-profiler-20261121.txt), [CUDA status](./cuda.md#cuda-126-opt-in) |
| CU14 | `tegrastats` as the GPU monitor (no NVML / `nvidia-smi`) | WORKS-WITH-CAVEAT | L4 | `CUDX-17` PASS: GR3D_FREQ, temps, rails | `GPU 0mW/0mW` (no GPU rail mapping); `nvidia-smi`/NVML are NOT-PLANNED (do not exist on Tegra) | `cuda-evidence/run3-*` |
| CU15 | Multi-process GPU sharing and CUDA next to the Hyprland session | WORKS-WITH-CAVEAT | L4 | `CUDX-18` 2 x 295 (2 x 305) verified passes; `CUDX-21` PASS at 22:35 (18 probes <= 221 ms) but **FAIL at 22:51** after the warm reboot (4 of 8 probes failed, max 5043 ms) | Time-sliced; the CUDX-21 failure's cause is not established (Hyprland after repeated modesets, or concurrent board use) | `cuda-evidence/run3-*`, `post-reboot-cma-per-test-logs.txt` |
| CU16 | 16 GiB device memory stress on the shared DRAM | WORKS | L4 | `CUDX-19` PASS twice (16.00 GiB in 4.12 s / 4.17 s, 0 mismatches, peak 65.7 % / 66.5 % RAM); CmaFree 137212 kB at start, at peak and after free | Does not touch CMA (measured); never run it concurrently with display modesets on a starved pool | [cuda.md §5, §8](./cuda.md) |
| CU17 | llama.cpp CUDA 12.2 (Qwen3-8B Q4_K_M) | WORKS | both | `CUDX-20` PASS: L4 pp512 149.59 / tg128 8.77 (gate 141.79 / 8.25); primary 151.22 / 9.07 | L4 is 1.1 % / 3.3 % below primary | [cuda.md §4](./cuda.md), `GPU-05` |
| CU18 | GPU frequency cap = stock MODE_15W_DESKTOP (318.75..675.75 MHz, EMC 1331.2) | WORKS | L4 | `CUDX-22` PASS; udev rule fires at the first GPU open | MAXN / `jetson_clocks` / nvpmodel not approved: `NOT-TESTED`; CUDA reports the max clock regardless | [cuda.md §6](./cuda.md), [R24][R24] |
| CU19 | Temperature under CUDA load | WORKS | L4 | `CUDX-23` PASS: peak 46 C (ceiling 70) | Fan via kernel `pwm-fan`; no 24 h soak (V06) | `cuda-evidence/run3-*` |
| CU20 | Kernel log clean during CUDA work | WORKS-WITH-CAVEAT | L4 | `CUDX-24` PASS after fixing a suite false positive (run 1 FAIL: sanitizer-trap `nvgpu [ERR] sm err state`) | Any GPU exception of a user program is logged as `[ERR]` | `cuda-evidence/run1-*`, `run2-*` |
| CU21 | **CMA exhaustion: CmaFree 7 MB of 512 MB, Hyprland `CREATE_DUMB` ENOMEM (2026-11-12 22:14 UTC)**; fixed in `-xavier3-gpu` | WORKS-WITH-CAVEAT | L4 | `-xavier1-gpu`: every modeset leaked the swapchain buffers; `-xavier2-gpu`: client buffers returned on exit but Mesa kms_swrast's `DRM_IOCTL_MODE_DESTROY_DUMB` on `renderD128` got EACCES (-35 MiB per 1080p<->720p trip). **`-xavier3-gpu` (2026-11-13, measured):** `xavier-0002` makes DESTROY_DUMB render-allowed: strace of Hyprland over 4 mode changes 26 DESTROY_DUMB, **0 EACCES**; DISP-32 PASS (drift -1/-4 MiB); 1080p->4K30->1080p x2 and ->4K60 return CmaFree (4K30 ~330, back 400-402 MiB); CUDA first open still costs a constant ~37 MiB; `display.cma_leak_max_mib` stays 16 | One swapchain (~32 MiB) can stay held after a trip until the next mode change (no accumulation over 6 more trips); CUDA one-time cost | [R30 §10][R30], `30-evidence/x3-*`, [cuda.md §8](./cuda.md) |
| CU22 | CUDA on L1/L2 (mainline profile without nvgpu) | BROKEN | L2 | Every `cuInit` crashes (report 25 F1) | By design; L4 is the CUDA entry | [R25][R25] |
| CU23 | CUDA on `primary` with the CUDX suite | NOT-TESTED | primary | Suite never run there (no boots allowed); `GPU-03..05`, llama-bench 151.22 / 9.07 pass | Thresholds for primary are `[INFERENCE]` | [cuda.md §1](./cuda.md) |
| CU24 | PyTorch, ONNX Runtime, OpenCV CUDA | WORKS-WITH-CAVEAT | L4 | Private sm_72 PyTorch CUDA 12.6 wheel passed GPU integration and same-GPU two-process NCCL tests | ONNX Runtime and OpenCV CUDA untested; PyTorch package depends on the board environment and is not cleared for redistribution | [CUDA validation queue](./cuda126-validation-queue.md), [PyTorch GPU evidence](../research/omarchy-port/30-evidence/pytorch-private-wheel-gpu-20261119.txt) |
| CU25 | vLLM, TensorRT-LLM | NOT-PLANNED | - | sm_80+ / NVML needed | Use llama.cpp | [cuda.md §3](./cuda.md) |
| CU26 | `xavier_lite` W4A16 paged-attention server | BROKEN | host | Host-tested; `HAS_KERNELS` is always False | Its README claims are unsupported | [cuda.md §3](./cuda.md) |
| CU27 | CUDA 12.4+ toolkit / userland (`R36_CUDA_COMPAT` = 12.6 or 12.9) | NOT-TESTED | - | Only `native` measured; 12.6 libcuda reports driver 12060 and runs the 12.2 toolkit | cuBLAS >= 12.4 has no Volta SASS; 13.x cannot target sm_72 | [cuda.md §3](./cuda.md) |
| CU28 | Stock GPU catalogue ids `GPU-01`..`GPU-08`, `GPU-20`..`GPU-23` | WORKS-WITH-CAVEAT | primary | `GPU-01` `GPU-02` `GPU-03` `GPU-04` `GPU-05` `GPU-07` `GPU-08` PASS on primary (`20261112T185945Z`; `GPU-08` = nvcc V12.2.140; `GPU-05` notes `cuobjdump` missing there); `GPU-06` opt-in, SKIP; `GPU-20` `GPU-21` `GPU-22` `GPU-23` are stale `planned` rows of the retired L3 label | Not selected on L4: `CUDX-*` and `check_l4_boot.sh` cover L4 | [VAL-PRI] |

## Stale or contradicted documents (do not trust over the rows above)

* `docs/projects/omarchy-xavier.md` charter status block (2026-11-11): says L3-L6 not started and Ubuntu DEFAULT; superseded by ADR 0011 and ADR 0013.
* ADR 0002 and the modern-stack plan: "`nvidia.ko` hardcodes CUDA 11.4 / OE4T has no Xavier support" is refuted (ADR 0002 errata, ADR 0004, ADR 0008); `xavier-modern-stack.md` status line still says "Phase 1 in progress".
* `docs/research/llm-inference.md`: "CUDA 12.6 baked in" for the primary image is wrong (toolkit is 12.2.140; only the R36.5.2 libcuda reports 12.6).
* `xavier_lite` README Phase 1/3 and its performance claims: host-tested only, `HAS_KERNELS` is always False, the kernels do not exist (see `cuda.md`).
* `docs/setup/runbook`-style docs still describing r35.6.1 reflash / Ubuntu / JetPack 4.3 fallback (reverting sections) are obsolete.
* Report 14 predicted `nv-update-verifier` would be skipped under `efi=noruntime` (it runs) and report 15 predicted `card0` (actual `card1` with the TV on); report 12 says the stock cmdline has `nospectre_bhb` (report 13 measured it has not); report 16 predicted `tegrastats` is unavailable on mainline (it works, `CUDX-17`).
* ADR 0005 header and ADR 0009 ladder text still say Ubuntu stays DEFAULT / only L1 executed.

[VAL-L4]: ../research/benchmarks/validation/20261112T211343Z-6.18.63-xavier1-gpu-mainline-l4-tv-boot.json
[VAL-PRI]: ../research/benchmarks/validation/20261112T185945Z-5.10.216-tegra-primary-post-df.json
[BENCH-VK]: ../research/benchmarks/vulkan-vs-cuda-xavier-20261111.md
[HWNVME]: ../research/hardware-nvme.md
[CHARTER]: ../projects/omarchy-xavier.md
[R11]: ../research/omarchy-port/11-open-gpu-stack.md
[R12]: ../research/omarchy-port/12-security-posture.md
[R13]: ../research/omarchy-port/13-board-probe-x1.md
[R14]: ../research/omarchy-port/14-e1-mainline-boot.md
[R15]: ../research/omarchy-port/15-e2-prep.md
[R16]: ../research/omarchy-port/16-e3-nvgpu-plan.md
[R20]: ../research/omarchy-port/20-reproducibility.md
[R24]: ../research/omarchy-port/24-display-plus-cuda.md
[R25]: ../research/omarchy-port/25-omarchy-full-sweep.md
[R26]: ../research/omarchy-port/26-retry-counter.md
[R27]: ../research/omarchy-port/27-docker-kernel.md
[R30]: ../research/omarchy-port/30-stabilization-kernel.md
[R31]: ../research/omarchy-port/31-soak-and-stability.md
[R34]: ../research/omarchy-port/34-ufw-enable.md
[ADR06]: ../decisions/0006-arch-usb-boot-phase-c.md
[ADR07]: ../decisions/0007-ext4-csum-seed-uefi.md
[ADR10]: ../decisions/0010-native-open-gpu-stack.md
[ADR11]: ../decisions/0011-retire-ubuntu-2004.md
[ADR12]: ../decisions/0012-reproducible-os-pipeline.md
[ADR13]: ../decisions/0013-default-boot-entry-policy.md
[R28]: ../research/omarchy-port/28-display-max-spec.md
[R33]: ../research/omarchy-port/33-gpu-composited-hyprland.md
[ADR16]: ../decisions/0016-gpu-composited-desktop.md
