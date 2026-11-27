# 47 — Omarchy rolling update (191 packages), 2026-11-26

Board `xavier-board`, Jetson AGX Xavier 32 GB, kernel `6.18.63-xavier3-gpu`
(`arch-mainline-L4`, DEFAULT), `MODE_15W_DESKTOP`, user `user`. Update ran 2026-11-26
~23:30-23:57 UTC (`omarchy-update`); session verification 23:58-23:59 UTC.
Evidence: [`30-evidence/omarchy-update-20261126.log`](./30-evidence/omarchy-update-20261126.log).

## 1. Why

The user asked to update Omarchy (the board had not run a rolling update since the
2026-11-12 install; 74 packages were reported pending on 2026-11-24, then 191 after the
repo sync). The update is the standard `omarchy-update` path: prune, signing keys,
`pacman -Syu`, service reconfiguration, then its boot/desktop checks.

## 2. What changed

191 packages, 1112.2 MiB downloaded. Key versions after the update (`pacman -Q`):

| Package | Version |
|---|---|
| mesa | 1:26.3.1-3 |
| gtk4 | 1:4.24.2-1 |
| systemd | 262.2-1 |
| docker | 1:29.10.1-1 |
| hyprland | 0.57.2-2 |
| python | 3.14.10-1 |
| openssl | 4.1.0-1 |
| cmake | 4.5.1-1 |
| git | 2.56.1-1 |
| gdb | 18.1-2 |
| ffmpeg | 2:9.1-1 |

`pacman -Qu` now reports **0** pending packages. The `[omarchy]` repo was already up to
date (`omarchy-desktop` stays 0.1.0-5); the update pulled the Arch ARM rolling repos.

**Not changed:** the custom kernel `6.18.63-xavier3-gpu` and its modules. The
`linux-aarch64` package is not installed (the `omarchy-update` line "Linux kernel has
been updated" is the script's generic check; `pacman -Q linux-aarch64` errors). The
extlinux menu was re-checked by the update and all labels are intact (L4 kernel/FDT,
L4-prev, L5, `primary`, `arch-usb`). The GPU-session package
`aquamarine-xavier-gpu` 0.16.0-1 and the `omarchy-gpu` SDDM session are untouched.

## 3. Verification

The update ended with "reboot when ready" prompts. No reboot was needed for the
userland check: `systemctl restart sddm` was run instead, and the first attempt
succeeded (the known first-restart-after-GPU-session hazard did not trigger).

- SDDM active, `omarchy-gpu` session selected, Hyprland pid 36082 up.
- `hyprctl version`: Hyprland 0.57.2, commit `11cbc6c5` (same version, rebuilt by the
  rolling update).
- `hyprctl monitors`: `HDMI-A-1` 1920x1080@60, `XRGB8888`.
- Aquamarine log: `Renderer: NVIDIA Tegra Xavier (nvgpu)/integrated`, render node
  `/dev/dri/renderD128` — the GPU-composited session still works with the updated
  Mesa 26.3.1 / GTK 4.24.2 / systemd 262.2 libraries.
- `grim`: 1920x1080 screenshot, 213106 colours (the Omarchy desktop and the waybar).

The known EGL `eglQueryDmaBufModifiersEXT` errors for `GR32`/`BGR8` still appear in
the aquamarine log; the `HYPRLAND_EGL_NO_MODIFIERS=1` workaround remains in
`/opt/xavier-gpu/session/env.sh` and the session renders.

## 4. Not done

- No reboot after the update. The custom kernel and boot entries are unchanged, and the
  GPU session was verified by the SDDM restart; a reboot would additionally exercise the
  CUDA 12.6 selector unit from a clean boot (already open in ADR 0024).
- The 4K60 picture was not watched (unchanged known issue).
