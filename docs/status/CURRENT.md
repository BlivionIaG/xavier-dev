# Where are we (dashboard, 2026-11-13)

One page. Details and every verified row: [`FEATURES.md`](./FEATURES.md) (single source of truth), [`cuda.md`](./cuda.md), [`REPLAY.md`](./REPLAY.md). Board `xavier-board`, Jetson AGX Xavier 32 GB,
`ssh xavier` (192.0.2.11). Arch Linux ARM + Omarchy on the NVMe; Ubuntu 20.04 retired (backup on build-host).

**Soak: a 12 h soak was LAUNCHED 2026-11-13T19:40:38Z (run `20261113T194038Z-6.18.63-xavier3-gpu-soak-g3pkg12h` on the board in `/var/tmp/xavier-soak/`, GPU session, right after the G3-package reboot of report 35; result pending, none claimed). Until it finishes: NO 12 h soak has completed.** The first run ABORTED at 81 min (2026-11-13T13:37Z; a file copy to a USB stick filled the CMA pool with page cache, not a leak; the tools now read CmaFree after `drop_caches`, report 31 §5c). A clean relaunch at 15:15Z was STOPPED by hand after about 20 minutes so the user could check the GPU session on the TV (run `20261113T151538Z-…-soak-12h2`, partial data only). **A 2 h soak in the GPU-composited session then PASSED** (15:45-17:45Z, run `20261113T154458Z-…-soak-gpu2h`, raw verdict PASS: 0 FATAL / 0 ERROR / 0 WARN, 22 cycles, no reboot, summary in `docs/research/benchmarks/soak/`, report 31 §5d). **That is 2 h, not the 12 h bar**: no 12 h result is claimed; a full 12 h run, the 5 warm reboots and the final validation are pending (report 31 §7). Keep the board free of large file copies while it runs.

**Soak perturbation (interim, read ~20:55Z, report 31 §5e):** the running 12 h soak is PERTURBED in hour 1: Chromium experiments ran on the board 20:10-20:43Z (13 bounded windows, report 33 §16), the soak was not paused, and two cuda-extended cycles (20:32Z, 20:40Z) failed `CUDX-25` ("CUDX-18 lost 22 / 29 MiB") inside those windows, so the raw verdict will contain 2 ERROR events. Attribution is by timing (correlation, mechanism not established). Steady CmaFree after drop_caches fell 406 -> 368 MiB during the experiments and has been flat since 20:44Z (cause of the 38 MiB open). Cycles from 20:45Z passed. Recommendation: treat the end result as an interim "~11 h clean after 20:43Z" and do not flip V06 on it; a clean 12 h rerun is proposed.

**GPU compositing (report 33): GPU-composited Hyprland runs in the opt-in SDDM session "Omarchy (GPU compositing, experimental)" with direct scanout (4K60 Hyprland 8-13 % of one core vs 553 % on llvmpipe). On 2026-11-13 the user checked the TV: the picture looks normal and the cursor is visible; a Logitech keyboard and mouse worked in it; a 2 h soak in this session passed (report 31 §5d). G3 on the board (report 33 §14): a plain Wayland GL client and Chromium (ANGLE; the GPU sandbox stays on with an opt-in preload shim, report 33 §16, not installed yet; otherwise `--disable-gpu-sandbox`) render on the GV11B; Xwayland GL clients still use llvmpipe; explicit sync (kernel patch 0410) hangs in NVIDIA EGL, so it is not shipped. These need two opt-in switches (`~/.local/share/xavier-gpu/modlimit`, `xwayland-glamor`). The 4K60 picture was not watched. The board is currently kept in this session by a one-shot SDDM override (`phase2.sh rollback` returns to the software session); the packaged default is still software-rendered.**

Row counts of the feature matrix (grep, `FEATURES.md`): WORKS 61, WORKS-WITH-CAVEAT 44, BROKEN 5, NOT-TESTED 36, NOT-PLANNED 16, total 162.

## Boot menu (extlinux, TIMEOUT 3.0 s; the digit is read from the serial console only)

| Key | Label | Kernel | Use |
|---|---|---|---|
| 0 | `primary` | stock 5.10.216-tegra | serial-menu fallback (stock kernel, NVMe Arch root) |
| 1 | `arch-usb` | stock 5.10.216-tegra | rescue: boots the USB key (root `/dev/sda1`) |
| 2 / 3 | `arch-mainline-L1` / `-L2` | mainline `6.18.63-xavier1` (no GPU) | historical rungs, kept for rollback; CUDA does not work there |
| **4** | **`arch-mainline-L4` = DEFAULT** | **`6.18.63-xavier3-gpu`** | **the desktop: Hyprland on the TV, CUDA, Docker; a plain power-on lands here** |
| 5 | `arch-mainline-L4-prev` | `6.18.63-xavier2-gpu` | previous L4 kernel for rollback, never DEFAULT |

`6.18.63-xavier1-gpu` is off the menu (its files stay on disk). Only `xavier_os/scripts/usb/set_default_label.sh` may change DEFAULT (ADR 0013). A hanging L4 hangs every boot (no fallback label).

## Versions

| Component | Version | Source |
|---|---|---|
| Kernel (DEFAULT) | 6.18.63-xavier3-gpu (LTS, OOT host1x/nvmap/nvgpu/tegra-drm, 0401-0406 incl. 0405 CMA-leak fix + render-allowed `DESTROY_DUMB`) | report 30 §10-§11, FEATURES K08 |
| Stock kernel / firmware | 5.10.216-tegra, JetPack 5.1.7 / L4T R35.6.5 UEFI | AGENTS.md §0.0 |
| Omarchy | 4.5.0 base, package `omarchy-desktop` 0.1.0-5 deployed 2026-11-13 (0.1.0-4 kept for rollback) | report 31 §2 |
| Hyprland | 0.57.2 (CPU rendering, Mesa llvmpipe, LLVM 23.1.4; Mesa version not recorded in the repo) | FEATURES D06, O01 |
| CUDA | toolkit 12.2.140 (nvcc sm_72); L4 driver 12060 (R36.5.2 libcuda) / runtime 12020; cuBLAS 12.2.5.6; no cuDNN/TensorRT | `cuda.md` |
| nvgpu stack | NVIDIA R36.5.2 userland + out-of-tree host1x/nvmap/nvgpu/tegra-drm, loaded at boot by `xavier-gpu-load.service` (GPU cap 318.75..675.75 MHz, EMC 1331.2 MHz) | FEATURES K01, P02, P03 |
| Docker | 29.9.3 (containerd 2.4.2, runc 1.5.2, compose 5.7.0), **iptables backend**; the `xavier-dockerd` nftables wrapper only for kernels without `xt_MASQUERADE` | FEATURES C01 |
| Firewall | **ufw ACTIVE since 2026-11-13T16:02:41Z** (`enable_ufw.sh apply`, report 34): default deny incoming, `22/tcp` allowed first (IPv4 + IPv6), Omarchy's LocalSend + docker-dns rules, ufw-docker block (RFC1918 sources trusted, public blocked); enabled for boot, **reboot persistence not yet exercised** | FEATURES C06, X03 |
| Display | LG TV SSCR2, EDID read, **1080p60 default**; 4K60 applies but is marginal (SCDC errors, `termadj` A/B inconclusive); 4K30 clean | FEATURES D01, D03 |
| llama.cpp (CUDA 12.2) | Qwen3-8B Q4_K_M pp512 150.35 / tg128 8.81 on xavier3 | report 30 §10 |

## What works (evidence-backed)

* Plain power-on and cold boot without the key (S8 PASSED 2026-11-13); 3 unattended DEFAULT boots + 1 serial-attached boot on xavier3 (ssh 54-61 s, retry counter 3).
* Omarchy/Hyprland session on the TV (SDDM autologin), CMA leak fixed (DISP-32 PASS), CUDA (cuda-extended 23 pass + stress 5/5), Docker 10/10, BBR, zram zstd, `/dev/cec0`, VNC handshake.
* Reproducible package/rootfs builds (identical rebuilds, report 20). Validation: tier 1 `mainline-l4` 109 pass / 0 fail on xavier2 and xavier3; tier 2 functional 52 pass / 0 fail on xavier2, 51 pass / 1 fail on xavier3 (`DSK-10` R01 VNC timing flake; the test was fixed afterwards, report 31 §3).

## Known issues

* Desktop renders on the CPU (no GPU compositing, `D06`); 4K60 marginal; no cuDNN/TensorRT (PyTorch/ONNX GPU blocked); no GPU in containers (`C04`).
* Host firewall: ufw is active (2026-11-13); published container ports stay reachable from the LAN (ufw-docker default trusts RFC1918), the stock `primary` kernel has none; ssh password auth on and the `user` password sits in `AGENTS.md` (accepted risk, SECURITY NOTE there).
* After a soft `poweroff` the board is in soft-off: replugging the barrel plug does not power it on, press POWER (never FORCE RECOVERY).
* Stale Ubuntu copy still on the eMMC (not before 2026-11-26); repo not signed (Gate B open).

## What needs the user

1. **USB keyboard/mouse**: verified 2026-11-13 with a Logitech wireless receiver in the GPU session (keyboard and mouse events, cursor moves, `I01`); still to try: typing the lock-screen password, SDDM, a wired keyboard, the default software session (`MAN-05`).
2. **Audio**: confirmed audible on the TV by the user 2026-11-13 ("audio works"; default sink HDMI3, volume 0.71, chosen by hand). Still open: making the HDMI sink the default automatically, and the analog output and microphone (`A03`).
3. **TV hotplug**: unplug/replug the HDMI cable and a USB device (`MAN-03`); also judge the picture (`MAN-02`).
4. ~~ufw decision~~: **done 2026-11-13** (report 34). Left: prove the persistence on the next reboot (`ssh xavier 'systemctl is-enabled ufw; sudo ufw status | head -12'`, `enable_ufw.sh status`; if ssh is down use the build-host console and `sudo ufw --force disable`).
5. **Rescue key**: plugging the USB key back in is optional (cold boot works without it; the `BOOT-12` check wants it present).
6. Go for the eMMC stale-copy cleanup after 2026-11-26; go before any extra reboot drill.

## Replay validation (workstation, over `ssh xavier`; do not run during the soak)

```sh
make -C xavier_os validate            # tier 1 state checks, 1-2 min, read-only
make -C xavier_os validate-functional # tier 2 functional, ~22 min
make -C xavier_os validate-cuda       # CUDA device + extended suite, ~3-4 min
make -C xavier_os validate-all        # tier 1 + tier 2, ~25 min
make -C xavier_os validate-test       # off-board self-test on fixtures, no board
# opt-ins: DEEP=1 (lock/logout, 16 GiB CUDA stress), MODESETS=1 (4K/720p switches), REBOOTS=N (needs a GO + serial reader)
```

Soak tool: `xavier_os/validate/soak/soak.sh launch|status|stop|summarize` (report 31 §5, §7). Full map of features to test ids: [`REPLAY.md`](./REPLAY.md).

## Recovery

* Runbook: [ADR 0013](../decisions/0013-default-boot-entry-policy.md) "Recovery runbook". No ping/ssh within ~10 min of power-on = a hang. **Never press reset repeatedly** (4 starts without `nvbootctrl verify` lock the board, ADR 0003).
* Steps: arm the serial key on build-host (`e1_serial.sh pick 0 400`, digit 0 = `primary`, 1 = `arch-usb`), physical cold power cycle (barrel plug out/in), then on primary `set_default_label.sh restore`. After a soft-off press the POWER button.
* Lockout (`RootfsStatusSlotA = 0xFF`): UEFI menu (ESC, Device Manager, NVIDIA Configuration, OS chain A status = Normal) or the ADR 0003 route. Needs build-host's serial: a standing dependency.
* Kernel rollback without a hang: menu key 5 (xavier2) or 0 / 1.

## Open decisions

* ufw: whether LAN hosts should also need `ufw-docker allow` for published ports (`ufw-docker install --docker-subnets`; the Omarchy default trusts RFC1918); eMMC stale copy cleanup (after 2026-11-26); sudoless docker group (`C03`); `user` password rotation / sshd hardening (declined for now).
* Upstream plan: hybrid, private first (ADR 0015, `docs/decisions/0015-omarchy-fork-and-upstream.md`, status Accepted-private-first, report 29): nothing is public.
* GPU-composited desktop, 4K60 margin (cable/port or 4:2:0), PyTorch/cuDNN route, GPU-in-container CUDA, signed repo (Gate B), MAXN (not approved), E1b runtime services without `efi=noruntime`.
* Calling the OS "stable" waits for the 12 h soak result.
