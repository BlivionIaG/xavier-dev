# Project: Omarchy (latest stable) on the Jetson AGX Xavier

Status: active (charter written 2026-11-11; status refreshed 2026-11-11 after E1). Decision records: ADR 0005 (approach), 0006 (USB boot), 0007 (ext4/UEFI), 0008 (mainline 6.18 LTS + OOT nvgpu), 0009 (mainline boot ladder and method), 0010 (native open GPU stack).

## Objective (user, 2026-11-11)
Port the latest stable Omarchy to the AGX Xavier (Tegra194, GV11B, sm_72). Run a **newer kernel that we build**
(latest stable mainline). Port whatever is needed to keep **CUDA 12.x working** on it. Reaching that is the project;
the NVIDIA 5.10 stock-kernel path is only the known-good fallback and comparison baseline.

## Success criteria (all measured on the board, evidence in `docs/research/state-snapshots/`)

| # | Criterion | Evidence |
|---|---|---|
| S1 | Mainline kernel we built boots Arch from storage on the Xavier, Ubuntu remains a fallback entry | serial log, `uname -r`, `nvbootctrl verify` ran, `RootfsStatusSlotA` stays `00000000` |
| S2 | NVMe, USB, ethernet, HDMI/DP display (KMS) work on it | dmesg, `lsblk`, `ip`, `modetest` |
| S3 | CUDA 12.x works: `deviceQuery` sm_72, cuBLAS SGEMM, llama.cpp `llama-bench` within ~5% of the 5.10 numbers (Qwen3-8B Q4_K_M, `-fa 1`: pp512 ~151, tg128 ~9.0 tok/s in MODE_15W_DESKTOP) | `llama-bench` log |
| S4 | Omarchy (latest stable, 4.5.x at charter time) installs from our `xavier-os` pacman repo and runs: full desktop edition (Hyprland, software rendering) with a headless/remote fallback | `omarchy-version`, session log, screenshots |
| S5 | Reboot loop x10 + 24 h soak with no lockout and no CUDA fault | loop script output |
| S6 | Updates (`omarchy update` / pacman) keep kernel + modules + boot files consistent, with rollback | update drill |
| S7 | Fewer vulnerabilities than the stock stack: monthly kernel stable bumps, hardened kernel fragment, sandboxed GPU device nodes, signed repo, CVE tracking (report 12) | security report 12 + audit run |
| S8 | Ubuntu 20.04 removed from the board: Arch Linux ARM boots from the internal NVMe (APP) by itself, the USB key is a rescue medium only, no Ubuntu rootfs left on any board storage | `verify_nvme_arch.sh` output in `post-ubuntu-exit-20261112.txt`, `nvbootctrl`/slot A `00000000`, reboot loop x10, `dumpe2fs -h` (no `metadata_csum_seed`), backup record on build-host; eMMC stale APP copy emptied (ADR 0011, report 17). **Status 2026-11-13: NVMe part met (11/11 warm boots) and the key-unplugged COLD boot PASSED (2026-11-13 ~00:30 UTC: board powered off, rescue key removed, powered on with the Power button; `L4TLauncher: Attempting Direct Boot` with no menu key, DEFAULT arch-mainline-L4, root `/dev/nvme0n1p1`, key PARTUUID absent, Hyprland up, verifier Result=success, EDID 256 B, CmaFree 455 MiB, 0 oops). NOT fully met until the eMMC stale copy is emptied (own go, after the 14-day backup soak, i.e. not before 2026-11-26).** Lesson: after `systemctl poweroff` the AGX Xavier is in soft-off and replugging the barrel plug does NOT power it on: press the POWER button (not FORCE RECOVERY). |

**Status of S1-S7 as of 2026-11-13 (evidence, no new claims):** S1 met (E1 2026-11-11, report 14; Ubuntu itself is retired, S8). S2 met (NVMe, USB, eth0, HDMI KMS on the TV: reports 15, 24, 25 §11, FEATURES D01). S3 met on L4 (cuda-extended 23 pass, llama-bench pp512 150.35 / tg128 8.81 on `-xavier3-gpu`, report 30 §10, `docs/status/cuda.md`). S4 met (omarchy-desktop 0.1.0-5 on the board, Hyprland on llvmpipe, reports 18/25/31). S5 partly: the x10 reboot loops passed (reports 26, 30), the **12 h soak is in progress since 2026-11-13T12:16Z, no result yet**. S6 not met (update drill not run, FEATURES M02/O13). S7 partly (hardened fragment landed, ufw rules load but ufw is not enabled, repo unsigned, FEATURES X-rows). Dashboard: `docs/status/CURRENT.md`.

## Tracks
| Track | What | Owner dir / doc | State |
|---|---|---|---|
| A Boot + base | Arch Linux ARM + L4T userland + CUDA 12.2 packages, boots on stock 5.10 | `xavier_os/packages/{l4t,cuda}`, `xavier_os/scripts`, report 06/07 | **done (Phase C passed)**; Gate C remainder done as of 2026-11-13: x10 loops and the DEFAULT flip (ADR 0013); a formal rollback drill of the physical power-cycle path is still open |
| B Mainline kernel | newest stable kernel, config, DTB, boot via L4TLauncher + extlinux `FDT` | `xavier_os/kernel-mainline/` | **done for 6.18 as of 2026-11-13**: E1 2026-11-11, display+CUDA `gpu` profile `-xavier1`..`-xavier3`; DEFAULT = `6.18.63-xavier3-gpu` (reports 14, 24, 30; ADR 0009, 0013); open: E1b runtime services, MAC patch not in the build |
| C GPU port | out-of-tree `nvgpu`/`nvmap`/`host1x` from OE4T R36.5 (`wip-r36.5-6.18`) on 6.18 + R36 userland; R35 forward-port and the R35-userland shim rejected (ADR 0008, reports 09 section 3.4 and 13) | `xavier_os/kernel-mainline/patches/oot/` | **working as of 2026-11-13**: OOT nvgpu/nvmap/host1x/tegra-drm with R36.5.2 userland run on the board, CUDA sm_72 PASS (reports 24, 30); GPU-accelerated desktop (open render stack) not started |
| D Omarchy | omarchy-lite done; full desktop edition (Hyprland, llvmpipe) | `xavier_os/packages/omarchy*`, report 10 | **installed and running as of 2026-11-13**: omarchy-desktop 0.1.0-5, Hyprland 0.57.2 on llvmpipe, SDDM autologin (reports 18, 25, 31); upstream plan hybrid, private first (ADR 0015, report 29) |
| E Storage/boot layout | permanent rootfs on NVMe (btrfs `ARCH`), boot files on APP, kernel update hooks | report 08 | superseded in practice: the Arch root runs on the NVMe `APP` ext4 (track G); btrfs/APP shrink not started (as of 2026-11-13) |
| F Release | repo signing, reproducible image, docs, upstream PRs (Omarchy platform, kernel patches) | - | in progress as of 2026-11-13: identical rebuilds measured (report 20), Gate B (signed repo) open, upstream PR patches prepared privately (`docs/upstream/prs/`, nothing sent) |
| G Ubuntu exit | verified backup of the Ubuntu rootfs to build-host, in-place replacement of APP's contents by the Arch rootfs (keeps the filesystem, UEFI-safe), rollback, post-boot verifier, eMMC stale copy retired | `xavier_os/scripts/migrate/`, ADR 0011, report 17 | **executed 2026-11-12**: backup verified (22.7 GB), APP replaced, NVMe Arch boots by DEFAULT, verifier 33/0, reboot loop 10/10 + default boot (report 17 section 11); cold boot without the key **PASSED 2026-11-13**; **open:** eMMC stale copy (own go after the 14-day soak, not before 2026-11-26) |

## Gates and ladder for the mainline kernel (stop at the first failure, fall back to the stock-kernel Arch entry)
1. L1 boots to an Arch shell from USB, serial only, no GPU module. **PASSED 2026-11-11** (`6.18.63-xavier1`, label `arch-mainline-L1`, report 14).
2. L2 + display KMS (tegra-drm) and ethernet/NVMe. Ethernet 1 Gbps and NVMe Gen3 x4 already seen on L1; **display KMS: next (E2), needs approval**; MAC fix first.
3. L3 + out-of-tree `nvgpu`/`nvmap` loaded. Not started.
4. L4 `deviceQuery` on CUDA 12.2 (compat) works. Not started.
5. L5 `llama-bench` parity. Not started (EMC pin and matched clocks required).
6. L6 Omarchy desktop (software rendering) + remote session. Not started.
Each rung gets its own extlinux label (`arch-mainline-L<n>`), Ubuntu stays `DEFAULT`, serial capture on, cold power-cycle between failed attempts (ADR 0003, 0006).

## Constraints (from AGENTS.md)
No `nvpmodel`/`jetson_clocks`/partition/bootloader change without an ADR and snapshots. MAXN needs separate explicit approval. Never wipe the Ubuntu rootfs without a backup. Keep the UEFI retry-counter service on every OS (`nvbootctrl verify`).

## Open decisions
D4 APP shrink (needs backup on build-host first); D6 CIP vs paid kernel is moot on this path; D7 Omarchy upstream PR vs fork; D9 JetPack 5.1.8 packaging; D12 remote-desktop appetite.

## Direction update (user, 2026-11-11, later)
"If we have to build or port an open-source CUDA layer/driver so be it, or do the necessary modifications to support.
Goal is to be up to date with fewer vulnerabilities." So the project has two layers:

| Layer | Strategy |
|---|---|
| Kernel GPU driver (`nvgpu`, GPL v2) | forward-port NVIDIA's R35.6.5 source to the newest stable kernel (Track C) and keep it current |
| CUDA userland (`libcuda`, `ptxas` closed) | M0 keep the closed L4T/CUDA 12.2 userland behind compat and sandbox it; M2/M3 research an open replacement (Mesa NVK/NAK Vulkan + Rusticl OpenCL; nouveau/nvkmd GV11B support). An open CUDA-API layer for NVIDIA GPUs does not exist and is research-scale (report 11) |

Security goal (S7): fewer vulnerabilities than the stock stack: monthly kernel stable bumps, hardened kernel fragment,
sandboxed GPU device nodes, signed repo, CVE tracking (report 12). Reports (`docs/research/omarchy-port/`): 09 mainline track, 10 full Omarchy desktop, 11 open GPU stack, 12 security posture, 13 board probe X1 (R35 ioctl surface, shim NO-GO, security baseline), 14 E1 mainline boot (PASS), 15 E2 preparation (in progress).

## Direction update 2 (user, 2026-11-11): "We can port everything and make it natively support"
The end state is native, open, upstream-quality support for the Xavier: mainline kernel, open GPU driver, open userland, no
dependence on closed NVIDIA libraries. The closed-userland path (M0) stays only as the bridge that gives a working Omarchy early.

| Milestone | Deliverable | Notes / evidence needed |
|---|---|---|
| M0 | Mainline 6.18 LTS + out-of-tree nvgpu (R36.5/R39.2.1) + R36 closed userland: CUDA 12.x + Omarchy (software rendering) | tracks B/C/D, gates L1-L6 |
| M1 | Hardening + sandboxing of the closed pieces, signed repo, CVE pipeline | report 12 |
| M2 | Mesa NVK/NAK Vulkan compute on GV11B over the existing nvgpu kernel UAPI (`nvkmd_nvgpu`), llama.cpp Vulkan | report 11 E0-E3; testable on the stock kernel first |
| M3 | Mainline nouveau GV11B support (kernel): render node, secboot with L4T gv11b firmware, tegra-drm renderonly: GPU-accelerated Wayland/Hyprland | 120-300 pd (report 11) |
| M4 | Open CUDA driver-API subset (`libcuda`) over NVK/nvgpu launching nvcc-built sm_72 cubins; llama.cpp CUDA backend runs | 65-140 pd beyond M2; PTX JIT and cuBLAS out of scope initially |
| M5 | Upstream: kernel patches (nouveau, tegra194 DTS fixes), Mesa MRs, Omarchy platform PRs | maintained by us |

Workstreams started: `xavier_os/gpu-open/nouveau-gv11b/` (M3) and `xavier_os/gpu-open/nvk-nvgpu/` (M2).

Status 2026-11-11: M0 in progress (E1 passed; E2-E5 open); M1 designed (report 12, `40-hardening.config` in the kernel fragments, nothing deployed on the board); M2 series 1 compiled and mock-tested, nothing run on hardware (`xavier_os/gpu-open/nvk-nvgpu/STATUS.md`); M3 W1 patches compile on 6.18.63 and 7.3.4, nothing run on hardware (`xavier_os/gpu-open/nouveau-gv11b/STATUS.md`); M4, M5 not started. Effort: M2 110-140 pd, M3 130-260 pd, M4 65-140 pd (ADR 0010).

## Direction update 3 (user, 2026-11-11): "Ubuntu 20.04 is too old for me too"
Ubuntu 20.04 (EOL standard support May 2025, ESM only) is not a target OS for the user. It is retired as the daily system and kept
only as the fallback while the replacement is unproven. Consequences:
- Arch (ALARM userland, already booting on the stock 5.10 kernel from USB, Phase C) becomes the primary userland. The stock-kernel
  Arch label is the interim daily driver; the mainline label (E1+) replaces it as it passes the ladder.
- Retirement trigger for the Ubuntu rootfs: Arch on the NVMe `APP` with `/boot` (extlinux, Image, initrd, DTB) kept on ext4 without
  `metadata_csum_seed` (ADR 0007), a verified rollback entry, and the Ubuntu rootfs backed up to build-host first (never wiped without a backup).
- Ubuntu remains required only for: the flash/recovery tooling host side (`l4t_initrd_flash.sh` runs on the host, not on the board) and
  the R35 userland comparison baseline, which can run in a chroot or container on Arch.
- This replaces the earlier D4 plan (shrink `APP` to ~96 GiB and add an `ARCH` partition): the simpler option is to replace the
  rootfs content of `APP` in place. Needs a user decision (asked 2026-11-11).
