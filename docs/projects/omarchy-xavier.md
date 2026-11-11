# Project: Omarchy (latest stable) on the Jetson AGX Xavier

Status: active (charter written 2026-11-11). Decision records: ADR 0005 (approach), 0006 (USB boot), 0007 (ext4/UEFI).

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

## Tracks
| Track | What | Owner dir / doc | State |
|---|---|---|---|
| A Boot + base | Arch Linux ARM + L4T userland + CUDA 12.2 packages, boots on stock 5.10 | `xavier_os/packages/{l4t,cuda}`, `xavier_os/scripts`, report 06/07 | **done (Phase C passed)** |
| B Mainline kernel | newest stable kernel, config, DTB, boot via L4TLauncher + extlinux `FDT` | `xavier_os/kernel-mainline/` | building |
| C GPU port | forward-port NVIDIA nvgpu/nvmap/nvhost OOT modules (R35.6.5 sources) to the new kernel; keep `libcuda`/compat userland | `xavier_os/kernel-mainline/patches/oot/` | building |
| D Omarchy | omarchy-lite done; full desktop edition (Hyprland, llvmpipe) | `xavier_os/packages/omarchy*`, report 10 | researching |
| E Storage/boot layout | permanent rootfs on NVMe (btrfs `ARCH`), boot files on APP, kernel update hooks | report 08 | designed |
| F Release | repo signing, reproducible image, docs, upstream PRs (Omarchy platform, kernel patches) | - | later |

## Gates and ladder for the mainline kernel (stop at the first failure, fall back to the stock-kernel Arch entry)
1. L1 boots to an Arch shell from USB, serial only, no GPU module.
2. L2 + display KMS (tegra-drm) and ethernet/NVMe.
3. L3 + out-of-tree `nvgpu`/`nvmap` loaded.
4. L4 `deviceQuery` on CUDA 12.2 (compat) works.
5. L5 `llama-bench` parity.
6. L6 Omarchy desktop (software rendering) + remote session.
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
sandboxed GPU device nodes, signed repo, CVE tracking (report 12). Reports in flight: 09 mainline, 10 desktop, 11 open GPU stack, 12 security posture.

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
