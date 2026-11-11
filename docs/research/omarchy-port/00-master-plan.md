# 00 — Master plan: Omarchy-style OS on the Jetson AGX Xavier

Date: 2026-11-11. Author: MasterPlanner. Synthesis of reports 01–05 (`docs/research/omarchy-port/`); no board access used for the synthesis. Decision record: `docs/decisions/0005-omarchy-style-os-on-l4t-kernel.md` (Accepted 2026-11-11). `[INFERENCE]` = not observed or sourced. "Board" = `ssh xavier`; "build-host" = build host.

**Status (2026-11-11):** Phase A **PASSED** (`06-phase-a-results.md`, within 0.3 % of host CUDA 12.2 llama-bench). Phase C first attempt **PASSED** on the board (Arch from a USB key built from the assembled Gate-B rootfs tree, stock 5.10.216-tegra, extlinux label `arch-usb`, `nvbootctrl verify` ok, CUDA 12.2 bare metal, llama-bench Qwen3-8B Q4_K_M `-fa 1` pp512 151.22 / tg128 9.07 vs 151.12 / 9.04; ADR 0006 and ADR 0005 Accepted). Gate C is not closed (x10 reboot loop, formal rollback drill, DEFAULT flip open); no Gate B closure (identical rebuilds, signed repo) or Phase D-F work is recorded. Corrections from the board: Phase C needs `INITRD /boot/initrd` (xHCI firmware `xusb.bin` only lives there; the "no initrd" text of conflict 4 and of the Phase C block below is superseded) and no `FDT` line (stock has none); extlinux was ignored until the ext4 feature was fixed (conflict 5, ADR 0007).

## 1. Architecture decision

**Target:** Arch Linux ARM userland + Omarchy-lite (headless dev environment, update pipeline, snapshots) on NVIDIA's unchanged boot chain and 5.10-tegra kernel, with L4T 35.6.5 userland and CUDA 12.2 repackaged as pacman packages (reports 01, 02, 03 §0).

| Stays NVIDIA (never touched without a new ADR) | We own |
|---|---|
| MB1/MB2/BPMP/UEFI, `L4TLauncher` on the eMMC ESP, UEFI variables, `kernel`/`kernel-dtb` partitions, `BootOrderNvme.dtbo` | Arch rootfs, `[xavier]` signed pacman repo, `build-rootfs.sh` |
| Kernel family 5.10.216-tegra, `nvgpu`/`nvmap`/`tegra-udrm` (GPL, same tree) | `linux-xavier-l4t` (repack of NVIDIA kernel debs, later our build), mkinitcpio preset, `xavier-l4t-boot`, `xavier-nvbootctrl-verify.service` |
| Closed userland: `libcuda`, `libnvrm_*`, ptxjit/nvvm, GV11B firmware, `nvbootctrl` | `l4t-*` PKGBUILDs (extract debs; no Ubuntu maintainer scripts), `cuda-tegra-12.2` + compat, gcc12 host compiler, units (`nvpower`, `nvpmodel`, `nvfancontrol`) |
| Ubuntu 20.04 rootfs on `APP` (kept as fallback, shrunk in Phase D) | Omarchy-lite derivative + `aarch64-jetson` platform (`xavier_os/packages/omarchy/`), optional CIP-5.10 merge (`xavier_os/kernel/`) |

Boot: **only add extlinux `LABEL`s** to `/boot/extlinux/extlinux.conf` on `APP` (ext4; UEFI has no btrfs driver, so kernel/initrd/DTB stay on `APP:/boot/arch/`, rootfs may be anywhere). `DEFAULT` stays Ubuntu until proven (report 05 §2). No Limine/GRUB/systemd-boot as primary loader. CUDA ceiling stays **12.2** (driver-bound; 12.4 only via container hack). GPU Hyprland: not feasible (04); desktop = optional software-rendered Sway/wayvnc.

## 2. Conflicts between reports — resolved

| # | Conflict | Evidence | Resolution |
|---|---|---|---|
| 1 | **Track B** (02: CybrixSystems/armbian-build, AkosSeres/jetson-nixos: mainline 6.18 + patched OOT NVIDIA modules, CUDA 12.9 on AGX Xavier) vs 05 ("only Orin proven", 40–120 pd) and the 12.2/12.4 ceiling | Read `AkosSeres/jetson-nixos` README + `docs/validation.md`: 6.18.57 + OE4T OOT r36.5 + T194 patches + R36.5.2 libs + `cuda_compat` 12.9; 2 AGX Xavier boards, 68 h soak, SGEMM host+container pass. But "almost fully AI written", 0 stars, headless-only (**no display/TensorRT/cuDNN**), NixOS, no llama.cpp evidence, unreproduced by us. | Both true: 12.2 is the ceiling for **Track A**; 05's "only Orin" is outdated (it missed this repo). Track B = optional **Phase G spike**, off-board first, never the base; it replaces kernel *and* R35 libs, so shares no `l4t-*` package. |
| 2 | cuBLAS: "only 12.2.5.6 has sm_72" | `validation.md`: Jetson cuBLAS 12.6.4.1/12.9.1.4 → `ARCH_MISMATCH`; 12.2.5.6 has native sm_72; earlier 12.2.x untested. `ubuntu2004/arm64` index has libcublas-12-2 12.2.1.16/4.5/5.6 (5.6 sha256 `79bed879…`). | Only ≥12.4 Jetson cuBLAS is proven broken. Track A: **pin `libcublas-12-2=12.2.5.6-1`**, gate on `cuobjdump --list-elf` + SGEMM; BenchCuda122's default-vs-MMQ builds add llama.cpp evidence. |
| 3 | `nvbootctrl` needs libssl1.1 (02, 03) | Downloaded `nvidia-l4t-tools_35.6.5` (sha256 `53ff93df…`), parsed ELF `DT_NEEDED`: `nvbootctrl` = `libc.so.6` only; libssl1.1 is a package `Depends` for `nv_macsec_wpa_supplicant`. It opens `/dev/mem`, `/etc/nv_boot_control.conf`, `/sys/firmware/efi/efivars`. | **No openssl-1.1.** `l4t-tools` ships `nvbootctrl`, `tegrastats`, `jetson_clocks` only; drop macsec, updater, `nv-update-extlinux`, OTA payloads. |
| 4 | Initrd: 03 "none needed" vs 05 "initramfs with usb modules" | Board `/proc/config.gz` (`xavier_os/kernel/reports/board-proc-config.txt`): NVMe, `PCIE_TEGRA194`, `PHY_TEGRA194_P2U`, `EXT4_FS`, `USB_XHCI_TEGRA`, `USB_STORAGE`, `USB_UAS` `=y`; `BTRFS_FS`, `OVERLAY_FS`, `ZRAM` `=m`; `RD_ZSTD=y`, `DEVMEM=y`, `IO_STRICT_DEVMEM` unset; `PSI`, `CGROUP_BPF`, `NF_TABLES`, `WIREGUARD` off; `IP_NF_IPTABLES=m`. | Phase C (ext4 on USB): **no initrd**. Phase D (btrfs): initramfs with `btrfs`(+`overlay`) until Phase E sets them `=y`. |
| 5 | Boot flow: extlinux (DIRECT) or `kernel` partition (BOOTIMG)? Both produce `root=/dev/nvme0n1p1` with the stock cmdline. The 2026-11-10 "edited extlinux never ran" symptom was first attributed to `RootfsStatusSlotA=0xFF` (ADR 0003). | Gate C0 canary (2026-11-11): token absent; serial showed `L4TLauncher: Attempting Direct Boot`, `Failed to open boot\extlinux\extlinux.conf: Not Found`, `Attempting Kernel Boot`. After the offline ext4 fix the token reached `/proc/cmdline`. | **Resolved: extlinux is read (Direct Boot) when UEFI can mount `APP`.** Before 2026-11-11 UEFI could not (ext4 `metadata_csum_seed`, NVIDIA's Ext4Dxe rejects it: `[ext4] Unsupported features 2000`), and L4TLauncher fell back to the `kernel` partition. Not BOOTIMG mode, so G2 did not need a `kernel`-partition write. `0xFF` explained the earlier black screen only. ADR 0007, report 07 "Outcome". |
| 6 | Phase-A mechanism: 04 `apt install systemd-container`; 01/03 nspawn with host `tegra` libs bound | Safety rule: board writes only under `/srv/alarm`; the test must prove **our packages** carry the libs. | `/srv/alarm/root` built on build-host; `unshare -m` + `chroot` + rbind `/dev,/proc,/sys`; never bind host `/usr/lib/aarch64-linux-gnu/tegra` or `/usr/local/cuda-12.2`. |

## 3. Phases, entry/exit, gates

Board work is gated by **G0**: `ssh xavier 'pgrep -af "llama-bench|llama-server|cmake|nvcc|cc1plus|docker run"'` empty for 5 consecutive minutes **and** `docs/research/benchmarks/llama-cpp-cuda122-20261111.md` exists. Until then only off-board work (build-host: `nice -n 19`, docker `--cpus 4 --memory 8g`, `/home/builder/xavier-build/<agent>/`). Every board-changing step: state snapshot pair in `docs/research/state-snapshots/` (AGENTS §3.3).

**Phase A — chroot in a directory on the running Ubuntu host (no boot change).**
Entry: G0, approval D1. Owner: RootfsPackager (rootfs, scripts) + Main (board runs).
```
# build-host: build rootfs dir (ALARM tarball + l4t-* + cuda-tegra-12.2 + gcc12), tar.xz
xavier_os/scripts/fetch-nvidia-debs.sh && xavier_os/scripts/build-rootfs.sh --stage a --out rootfs-a.tar.xz
ssh build-host 'cat xavier-build/rootfspackager/rootfs-a.tar.xz' | ssh xavier 'sudo mkdir -p /srv/alarm && sudo tar -xJpf - -C /srv/alarm'   # tarball also carries alarm-chroot.sh
ssh xavier 'sudo /srv/alarm/alarm-chroot.sh /srv/alarm/root -- /usr/local/cuda-12.2/extras/demo_suite/deviceQuery'
```
Exit: `deviceQuery` reports Xavier cc 7.2, driver 12020; libs resolve under chroot `/usr/lib/aarch64-linux-gnu/tegra` (`/proc/<pid>/maps`); cuBLAS SGEMM (12.2.5.6) passes; `nvbootctrl dump-slots-info` (read-only) works; `llama-bench` (same model/flags as the benchmark report, built in chroot with `nice -n 19`, `-j4`) within **5 %** of the host CUDA 12.2 numbers; afterwards `findmnt | grep alarm` empty, host untouched. Rollback: `sudo rm -rf /srv/alarm`. **Gate A** = pass → B; fail after 2 pd → G1.

**Phase B — packages, signed repo, reproducible rootfs script.** Entry: Gate A. Owners: RootfsPackager (`xavier_os/packages/{l4t,cuda}`, `xavier_os/scripts/`), KernelBuild (`linux-xavier-l4t` inputs), OmarchyLayer (`omarchy-lite`).
Deliver: PKGBUILDs `l4t-core l4t-cuda l4t-3d-core(CUDA subset) l4t-firmware l4t-tools l4t-nvpmodel l4t-nvfancontrol l4t-init-units cuda-tegra-12.2 cuda-compat-tegra-12.2 linux-xavier-l4t xavier-l4t-boot`; units `nvpower`, `nvpmodel`, `nvfancontrol`, `xavier-nvbootctrl-verify` (03 §1.4); `[xavier]` repo (`repo-add --sign`, public key in `xavier_os/keys/`, private key off-git, D10); `IgnorePkg = cuda cudnn nvidia-utils nvidia-open-dkms opencl-nvidia linux-aarch64 linux-aarch64-headers ollama-cuda` (ALARM `cuda` is 13.4.3, no sm_72); lockfile `xavier_os/manifests/rootfs-<date>.lock` (ALARM rolling, DBs unsigned: HTTPS mirror, pinned versions); NVIDIA debs fetched at build time by sha256 from `Packages.gz` (SLA: private repo, no blobs in git).
Exit: two consecutive `build-rootfs.sh` runs give identical package lists and file manifests; `namcap` + `pacman -Qkk` clean; **Phase-A tests re-pass on the built tarball**. **Gate B.**
**ext4 feature gate (ADR 0007), applies to Phase B:** the rootfs image/build must never put `metadata_csum_seed` on a filesystem UEFI reads (`APP`; the USB-key rootfs is Linux-mounted and already feature-restricted). `xavier-l4t-boot` (renderer/`check`) should refuse to rewrite `extlinux.conf` when `dumpe2fs -h` of `APP` lists it; `scripts/flash/check_ext4_uefi_features.sh` is the reference check. Flash hosts with mke2fs >= 1.47 enable the feature by default (`docs/setup/flash-playbook.md` §6d).

**Phase C — boot the Arch rootfs from USB on the stock kernel via an added extlinux label.**
Entry: Gate B; ADR 0006 (accepted); user approval D2/D3; serial capture running on build-host (`/dev/ttyUSB3`, 115200); state snapshots before/after; USB SSD (UAS, ≥64 GB) with rootfs; rollback ladder from report 05 §2.3; **gate C0** (item 5 above). Owner: Main (operator) + RootfsPackager (`xavier-l4t-boot`).
```
# on Ubuntu: atomic edit (temp file, sync, mv); keep DEFAULT primary, TIMEOUT 30; copy real APPEND from the primary label
sudo cp -a /boot/extlinux/extlinux.conf /boot/extlinux/extlinux.conf.stock
LABEL arch-usb
      MENU LABEL Arch (USB rootfs, stock kernel)
      LINUX /boot/Image
      FDT /boot/dtb/kernel_tegra194-p2888-0001-p2822-0000.dtb
      APPEND ${cbootargs} <stock args> root=PARTUUID=<usb> rw rootwait rootfstype=ext4
# no INITRD (USB/UAS/NVMe/ext4 are built in). Hold on Ubuntu: apt-mark hold nvidia-l4t-{bootloader,kernel,init,initrd,kernel-dtbs}
```
Cold power-cycle (never warm reset: it spends the retry budget), press the label key over serial. Exit: login on serial; `uname -r`=`5.10.216-tegra`; cmdline differs from stock only in `root=`; `nvgpu`+`nvmap` loaded; `deviceQuery` + llama-bench ±5 %; `nvbootctrl verify` leaves `RootfsStatusSlotA=00000000`; **reboot loop ×10** from Arch (`systemctl reboot`, serial log each), all at login ≤120 s; rollback drill: pick `ubuntu` in the menu, then `cp extlinux.conf.stock` and unplug USB. **Gate C.** (ADR 0003 UEFI-menu repair is a paper drill only.)

**Phase D — move to an NVMe btrfs partition (offline shrink of `APP`).**
Entry: Gate C; approval D4; verified full backup of `APP` to build-host (`df` there first; never touch build-host's own `nvme0n1`). Owner: Main + RootfsPackager.
Steps: `sgdisk -p /dev/nvme0n1` (confirm `APP` last; keep GPT name `APP`, type GUID, PARTUUID); boot the Phase-C USB Arch; `e2fsck -f` → `resize2fs` to used+30 % (≤120 GB) → recreate p1 with the same start/PARTUUID/name → new partition pN btrfs (`@ @home @snapshots @log`, zstd) → `rsync -aHAX` rootfs; initramfs with `btrfs`(+`overlay`); label `arch` (`rootflags=subvol=@`), `arch-prev`, `arch-snap`; hook `95-xavier-l4t-boot`; `snapper` for `/`. Exit: `e2fsck -fn` on `APP` clean, Ubuntu still boots once from the menu, **reboot loop ×10 on NVMe btrfs**, snapshot→break→`arch-snap` rollback drill, `btrfs scrub` clean, benchmark ±5 %. `DEFAULT` flips to Arch only after ≥10 consecutive good boots, by a human over serial (D8). **Gate D.**
**ext4 feature gate (ADR 0007), applies to Phase D and every `APP` change:** `dumpe2fs -h /dev/nvme0n1p1 | grep -i features` must not list `metadata_csum_seed` (UEFI cannot mount it, L4TLauncher then silently boots the `kernel` partition and ignores extlinux). Check before and after `e2fsck`/`resize2fs`/recreating p1; use e2fsprogs >= 1.47 (the filesystem also has `orphan_file`, which stock 1.45.5 `e2fsck`/`tune2fs` refuse) and `scripts/hacks/stage_fsfix_initramfs.sh` if the feature ever reappears. A canary token missing after a cold boot = look here first.

**Phase E — stage-2 kernel; optional CIP-5.10 merge.** Entry: Gate D. Owner: KernelBuild (`xavier_os/kernel/`). E1: NVIDIA 5.10.216 + fragment (`PSI`, `CGROUP_BPF`, `NF_TABLES`+NFT_*, `WIREGUARD`, `USERFAULTFD`, `BTRFS_FS=y`, `OVERLAY_FS=y`; keep `DEVMEM`, `IO_STRICT_DEVMEM` off, `LOCALVERSION=-tegra`) built on build-host with NVIDIA's Bootlin gcc 9.3 cross-toolchain (board config was built with the same Buildroot 2020.08 gcc 9.3) as extra label `arch-k2`; rebuild `nvgpu`/`nvmap` from the same tree (NVIDIA modules will not load into a rebuilt kernel, 03 §1.1.4 [INFERENCE]). E2 (optional): merge `v5.10.272-cip79` into OE4T `l4t-r35.6.4-base` (+`linux-nvgpu l4t-r35.6.x`), 3–8 pd. Exit: same CUDA/llama parity, NVMe/USB/Ethernet/fan OK, ×10 reboots, stock-kernel label kept. **Gate E.**

**Phase F — Omarchy-lite polish, remote desktop, update pipeline.** Entry: Gate D (E may run in parallel). Owner: OmarchyLayer (`xavier_os/packages/omarchy/`). Deliver: `omarchy-lite` list (01 §6.1), guards at `omarchy-update` line ~115 and `omarchy-update-restart`, `aarch64-jetson` platform + `omarchy-jetson-boot` lifecycle package (extlinux generation, `update-verify`), Docker with NVIDIA CSV runtime, `xavier-update` = snapshot → `pacman -Syu` → `xavier-l4t-boot update` → verify → reboot prompt; Sway-pixman + wayvnc (04 Exp 1a) as optional unit; HDMI head0 live hot-plug test (04 Exp 0b, no reboot). Exit: `omarchy update` end-to-end on board with rollback; desktop stays optional if idle CPU >2 cores or llama tok/s drops >10 % (04). **Gate F.** **Phase G (off-plan, D11):** reproduce Track B off-board (`nix build …#sources`, `#checks…kernel-contract`, 2 pd); no board contact before Gate E.

## 4. Effort (person-days, one engineer; reports 01 §7, 03 §5, 05 §7 reconciled)

| Phase | Low | High | Basis |
|---|---|---|---|
| A chroot proof | 2 | 3 | 01 E0 1–2 |
| B packages, repo, script | 7 | 12 | 03 WP1–3,6 (8–15) less A overlap |
| C USB boot, verify unit, ×10 | 3 | 5 | 05 B0 1–2; 03 WP4 1–3 |
| D btrfs, shrink, snapper | 3 | 6 | 05 B1 4–8 less C overlap |
| E stage-2 kernel (CIP optional) | 3 (+3) | 6 (+8) | 03 WP5 4–8; 05 §7 |
| F Omarchy-lite, update, remote desktop | 10 | 18 | 01 rows 2,3,5,6,8; 04 Exp 1 (Hyprland +3–8) |
| **Total** | **28 (31 w/ CIP)** | **50 (58 w/ CIP)** | A–D+F-lite ≈ 25–44 vs 01's "realistic 25–35" |

Calendar, 1 person (5 productive days/week, ~30 % lost to G0, approvals, serial sessions): **≈ 8–15 weeks** (A–D 4–7, E+F 4–8).

## 5. Risk register

| # | Risk | L | I | Mitigation |
|---|---|---|---|---|
| R1 | UEFI `RootfsStatusSlotA=0xFF` lockout (ADR 0003): Arch never runs `nvbootctrl verify` | M | H | `xavier-nvbootctrl-verify.service` first package; Ubuntu `DEFAULT` until ×10; cold power-cycle between experiments; serial capture; backups `uefi_variables-mmcblk0p39-pre-fix-20261110.bin`; ADR 0003 repair path |
| R2 | Ubuntu apt rewrites `extlinux.conf`/stages bootloader capsule | M | H | `apt-mark hold` the five `nvidia-l4t-*` boot pkgs; `xavier-l4t-boot check` re-asserts the marked block; never install `nvidia-l4t-bootloader` |
| R3 | extlinux bypassed (BOOTIMG) | L–M | H | Gate C0 canary; stop G2 |
| R4 | JetPack 5 EOL (JP 5.1.8 final), no NVIDIA fixes | H | M | pin 35.6.5; OE4T/CIP/RidgeRun as source; decision D6/D9 on R35.7 |
| R5 | NVIDIA scripts Ubuntu-specific (`dpkg`, `gdm`, `nv-l4t-bootloader-config.sh`) | H | L–M | extract debs, never run postinsts, hand-written units; call `nvbootctrl verify` directly (OE4T pattern) |
| R6 | cuBLAS/cuDNN/TensorRT gaps for 12.2 (cuDNN9 arm64 sm_72 unverified; no TRT for CUDA 12 on JP5) | H | M | pin cuBLAS 12.2.5.6; llama.cpp (cuBLAS/MMQ) is the target workload; keep CUDA 11.4 prefix for TRT/cuDNN8; WP7 test sbsa cuDNN 8.9 |
| R7 | Display: no usable KMS/GBM path; HDMI head0 timeout | H | L (headless) | headless-first; Sway-pixman/wayvnc; DP/dummy-plug tests; no GPU Hyprland (04) |
| R8 | Kernel CVE debt after Dec 2026 EOL of 5.10 | H | M | LAN-only, no exposed services; Phase E1/E2; legacy xtables available (`IP_NF_IPTABLES=m`) until `NF_TABLES` lands |
| R9 | systemd/glibc/Docker vs 5.10 (systemd floor 5.10; `old-kernel` taint; no PSI/BPF cgroup) | M | M | test matrix §6; pin `systemd` in `IgnorePkg` if a release breaks; E1 fragment |
| R10 | Shared `APP`: shrink corrupts both OSes | L | H | full backup + `e2fsck` + one step per gate; Ubuntu label retained |
| R11 | ALARM single maintainer, DBs unsigned, rolling breaks | M | M | lockfile, HTTPS mirror, local package cache on build-host |
| R12 | Omarchy fork drift (247 migrations, weekly rc) | H | M | thin derivative (`OMARCHY_SRC`), hash-gated overrides (Thor pattern), offer upstream (D7) |
| R13 | NVIDIA SLA on redistribution; serial/build-host is the only recovery path | L–M | M | build-time fetch, private repo, scripts-only in git; verify `ttyUSB3` capture before every boot step |

## 6. Test matrix and acceptance

| Test | A | B | C | D | E | F |
|---|---|---|---|---|---|---|
| `deviceQuery`: Xavier, cc 7.2, `cuDriverGetVersion`=12020 (compat first in `LD_LIBRARY_PATH`) | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |
| cuBLAS SGEMM smoke; `cuobjdump --list-elf` of `libcublas.so.12` shows sm_72 | ✔ | ✔ | | | ✔ | ✔ |
| `llama-bench` pp512/tg128 vs `docs/research/benchmarks/llama-cpp-cuda122-20261111.md` (±5 %, 3 reps, same model/flags/nvpmodel) | ✔ | | ✔ | ✔ | ✔ | ✔ |
| `nvbootctrl verify` → slot A `00000000`, retry count restored (`nvbootctrl -t rootfs dump-slots-info`) | – | unit test in rootfs | ✔ | ✔ | ✔ | ✔ |
| Reboot loop ×10 with serial capture, login ≤120 s each | – | – | ✔ | ✔ | ✔ | ✔ |
| Rollback drill (menu → `ubuntu`; `extlinux.conf.stock`; `arch-snap`/`snapper rollback`) | – | – | ✔ | ✔ | ✔ | ✔ |
| Cmdline diff vs stock only `root=`(+`rootflags`) | – | – | ✔ | ✔ | ✔ | |
| Package hygiene (`namcap`, `pacman -Qkk`, identical rebuild manifests) | | ✔ | | | | ✔ |
| Kernel features: cgroup v2, zram, btrfs, overlay, nft/PSI (E), systemd taint recorded | | | ✔ | ✔ | ✔ | ✔ |
| `omarchy version/update/pkg/theme set`, tmux, nvim, mise, Docker `--runtime nvidia` | | | | | | ✔ |
| Host Ubuntu unchanged (`findmnt`, `dpkg --audit`, snapshot diff) | ✔ | | ✔ | ✔ | | |

## 7. Decisions needed from the user

- **D1** Approve writing ~15–25 GB under `/srv/alarm` and the Phase A board runs after G0.
- **D2** Approve Phase C: one added extlinux label, `apt-mark hold` of five `nvidia-l4t-*` packages, one-token canary on the stock label, cold power-cycles with serial attached (+ ADR 0006). Optional: `apt install systemd-container`.
- **D3** USB SSD (UAS, ≥64 GB) available, and build-host `ttyUSB3` capture usable?
- **D4** Approve shrinking `APP` (offline) + backup location with free space on build-host.
- **D5** Power mode: keep the flashed `nvpmodel` ID 7 MODE_15W_DESKTOP (our units never change it) vs MAXN for benchmarks only — explicit approval each time.
- **D6** CIP 5.10: DIY (3–8 pd, default) vs RidgeRun paid kernel (trigger: DIY >8 pd or NVMe/PCIe regressions).
- **D7** Omarchy: upstream `aarch64-jetson` PR vs private fork; rename the derivative (branding).
- **D8** Policy for flipping `DEFAULT` to Arch (proposed ≥10 consecutive good boots, human over serial).
- **D9** Move to JetPack 5.1.8/R35.7 packaging at Phase E, or stay on 35.6.5.
- **D10** Repo hosting (proposed: rsync to `/var/lib/xavier-repo` on the board, `file://`) and signing-key custody (off-git, on build-host).
- **D11** Run the Track B spike (2 pd, off-board)?
- **D12** Remote desktop appetite (Sway-pixman only vs also Hyprland-llvmpipe).

## 8. Go / no-go: when to stop and stay on stock JetPack

- **G1** Phase A: `deviceQuery` or CUDA init fails, or llama-bench <90 % of host after 2 pd of debugging → stop; fallback = Ubuntu 22.04 rootfs/containers (02 §3.5).
- **G2** Gate C0 shows extlinux is bypassed (BOOTIMG) or an added label never takes effect → stop (fixing needs `kernel`-partition writes, outside the rules without a new ADR).
- **G3** Any second RootfsStatus lockout, or one that needs UEFI-menu repair more than once → stop.
- **G4** Reboot loop <10/10 or benchmark regression >5 % that cannot be traced to userland → stop at the last passed gate.
- **G5** Cumulative effort at Gate D >40 pd, or A–D calendar >10 weeks → re-decide with the user.
- **G6** Stage-2 kernel cannot reach CUDA parity → keep stock kernel, accept R8, firewall LAN.
- **Success** = Gate D + Gate F on Omarchy-lite with Ubuntu retained as fallback label.

## 9. First 10 concrete tasks (in order)

1. **Main:** get D1–D4 answers; confirm serial capture on build-host (`ls /dev/ttyUSB*`, `stty -F /dev/ttyUSB3 115200`) without touching the board.
2. **RootfsPackager:** `xavier_os/scripts/fetch-nvidia-debs.sh` + `xavier_os/packages/l4t/manifest-35.6.5.txt`: download debs listed in 03 §4.2, verify sha256 against `Packages.gz`, plus the CUDA 12.2.2 closure with `libcublas-12-2=12.2.5.6-1` and `cuda-compat-12-2_12.2.34086590-1` (build-host, nice 19).
3. **RootfsPackager:** PKGBUILDs `l4t-core l4t-cuda l4t-3d-core l4t-firmware l4t-tools(no macsec) cuda-tegra-12.2 cuda-compat-tegra-12.2`; build with docker `--platform linux/arm64` (`DisableSandbox` for pacman under qemu).
4. **RootfsPackager:** `l4t-init-units` (`nvpower`, `nvpmodel`, `nvfancontrol`, `xavier-nvbootctrl-verify`, modules-load, udev) + `build-rootfs.sh --stage a` + `alarm-chroot.sh`.
5. **KernelBuild (parallel, off-board):** reproduce 5.10.216 with Bootlin gcc 9.3 on build-host; diff against `board-proc-config.txt`; write `xavier_os/kernel/fragments/omarchy-xavier.cfg` (§3 Phase E).
6. **OmarchyLayer (parallel, off-board):** E0 headless smoke in docker arm64: `omarchy-settings` + trimmed `omarchy` (`--assume-installed` desktop deps), record the guard backlog.
7. **Main (after G0):** pre-snapshot, run Phase A on the board, post-snapshot, record Gate A in `docs/research/omarchy-port/06-phase-a-results.md`.
8. **Main:** read-only boot audit (05 §9 step 0 + `L4TDefaultBootMode` + `kernel` partition cmdline); write ADR 0006 (Phase C) with the C0 canary.
9. **RootfsPackager:** `xavier-l4t-boot` renderer + `95-xavier-l4t-boot.hook`, tested on fixture copies of `extlinux.conf` (no board writes); then Phase B repo signing and the two-build identity check.
10. **Main:** with D2/D3 approved, prepare the USB SSD from the Gate-B tarball and run Phase C (serial attached, cold power-cycle).

Sources: reports 01–05 (URLs there); `docs/decisions/0003`, `0004`; `AGENTS.md` §0.0, §6; `xavier_os/kernel/reports/board-proc-config.txt`; <https://github.com/AkosSeres/jetson-nixos> (README, `docs/validation.md`); `https://repo.download.nvidia.com/jetson/t194/dists/r35.6/main/binary-arm64/Packages.gz` and `.../pool/main/n/nvidia-l4t-tools/nvidia-l4t-tools_35.6.5-20260701022834_arm64.deb`; `https://developer.download.nvidia.com/compute/cuda/repos/ubuntu2004/arm64/Packages.gz`.

## 10. Status 2026-11-11

This plan (reports 01-05) assumed NVIDIA's 5.10 kernel throughout and treated mainline 6.18 as an off-board spike (Phase G). Later work changed that; where this document disagrees with the items below, the items below win.

- **Done on the board:** Phase A (`06-phase-a-results.md`), Phase C (ADR 0006, `07-phase-c-prep.md`; Gate C remainder open), the ext4/UEFI finding (ADR 0007), and **E1, the first boot of the mainline kernel `6.18.63-xavier1`** from the USB key without an initrd (`14-e1-mainline-boot.md`, ADR 0009). Ubuntu is still `DEFAULT` (D8 open) and is retiring (charter direction update 3).
- **Direction:** mainline 6.18 LTS + out-of-tree nvgpu (OE4T R36.5) + R36 userland is the kernel path; stock 5.10 is the fallback only; the R35-userland shim on R36 is NO-GO (ADR 0008, reports 09, 12, 13). The end state is an open GPU stack (ADR 0010, report 11). Master-plan Phase E (stage-2 kernel) and the "no initrd for USB is wrong" correction in 07 are superseded for the mainline kernel by the built-in xHCI firmware (ADR 0009).
- **Where to read:** 09 mainline track (feasibility, ladder E1-E6, abort criteria, userspace pairing addendum), 10 full Omarchy desktop (Hyprland, software rendering, package set), 11 open GPU stack (NVK over nvgpu, nouveau GV11B, open libcuda subset; effort tables), 12 security posture (CVE counts: 6,142 affecting 5.10.216, 110 open on 6.18.63, 4 on 7.3.4; hardening plan), 13 board probe X1 (R35 ioctl surface, shim estimate ~18 pd, NO-GO; read-only security baseline), 14 E1 mainline boot (PASS, issues carried), 15 E2 preparation (in progress). Charter and milestone status: `docs/projects/omarchy-xavier.md`; board-facing summary: `AGENTS.md` section 0.0.1.
- **Next:** E2 (display KMS on the mainline `tegra-drm`, after fixing the MAC), then E1b (runtime services without `efi=noruntime`), the EMC pin and the 5-boot loop, then E3 (out-of-tree `nvgpu`). One boot per approval, serial capture, cold power cycle between failed attempts (ADR 0009).
