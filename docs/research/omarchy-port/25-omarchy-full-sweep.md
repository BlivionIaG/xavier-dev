# 25. Omarchy full sweep on the Xavier desktop (L2, CPU rendering) - PARTIAL

Date: 2026-11-12. Author: OmarchyFull. Status: **partial**. The board was released to the combined display+CUDA track (L4)
before the sweep finished. Everything below is measured on `arch-mainline-L2` (6.18.63-xavier1, boot menu digit 3, `omarchy-desktop`
0.1.0-3 + the install-script changes of this report, Hyprland 0.57.2, Mesa llvmpipe). Items that need L4 or the TV are listed at the end.

Board state at the end: back on `primary` (see the last section).

## 1. Method

* One boot of L2 (serial log on build-host `~/xavier-build/serial/omarchy-full-l2-20261112T162810Z.log`, system running, 0 failed units).
* Input is **real**: `ydotool` over `/dev/uinput` (the board has only `gpio-keys`; no USB keyboard/mouse is attached). `wtype`
  modifier chords do NOT trigger Hyprland binds (finding F8), so every key item uses uinput.
* The reproducible half is `xavier_os/scripts/omarchy/sweep_desktop.sh` (TSV `id / PASS|FAIL|NA|SKIP / note`; options `--with-lock`,
  `--with-logout`, `--with-docker`). It was written from the manual runs below and only its `S` group was executed on the board before the
  release (S01-S09: 8 PASS; S07 FAIL is correct there because this boot's sweep runs left core dumps, see F1/F5). Run the whole script on L4.
* The TV was OFF during the whole session: no HPD/EDID, `HDMI-A-1` read `disconnected`; it was forced with
  `echo on > /sys/class/drm/card0-HDMI-A-1/status` (runtime only). Hyprland then used 1920x1080@60 (1024x768 after a greeter restart).

## 2. Sweep table

Legend: PASS measured; FAIL = defect (fix status in column); NA = hardware/feature absent, reason given.

### 2.1 Session, input, key bindings

| Item | Result | Evidence / note |
|---|---|---|
| Hyprland 0.57.2 session via SDDM autologin | PASS | session class user/tty1, 0 failed units, `hyprctl configerrors` empty |
| Shell layers (`omarchy-background/-bar/-dock/-notifications`) | PASS | `hyprctl layers`; `25-evidence/boot.jpg` |
| Renderer | PASS | `llvmpipe (LLVM 23.1.4, 128 bits)`, idle load 2-3 % of 8 cores |
| Real keyboard events: Super+Return, Super+W, Super+F, Super+T, Super+2/1 | PASS | uinput |
| Ctrl+Alt+Del (close all), Super+Shift+Return (Chromium), +N (nvim), +T (btop), +F (Nautilus) | PASS | windows appear/close |
| Menus: Super+Space, Super+K, Super+Alt+Space, Super+Escape, Super+Ctrl+C/O/H/T/E/V/A/N/D, Print (`omasnap`) | PASS | layer mapped each time; `25-evidence/menu.png`, `print.jpg` |
| Super+Ctrl+P power panel | NA | no battery / power-profiles-daemon: panel does not exist |
| Super+/ and Super+Alt+/ scale cycle | PASS | 1 -> 1.333 -> 1 (on the forced no-EDID connector it also dropped the mode to 1024x768: test artefact, mode restored with `hl.monitor`) |
| Media keys (volume up/down/mute) | PASS | `wpctl` 0.40 -> 0.45 -> 0.40, mute toggled |
| Physical keyboard/mouse | NA | none attached; USB HID is built in (`USB_HID=y`, `HID_GENERIC=y`, `XHCI_TEGRA=y`) but untested with a device |
| Super+Ctrl+R, Super+Shift+Alt+, | not fully verified | probe hung; in the sweep script (N02); rerun |

### 2.2 Applications, capture, themes

| Item | Result | Evidence / note |
|---|---|---|
| Chromium 156 on llvmpipe | PASS | `25-evidence/chromium1.png` |
| Chromium first-run "Additional Terms of Service" dialog | FAIL -> fixed | `install/config/browser-policy` + theme-system were never run (we skip upstream's install tree): the install script now runs the subset (`upstream_config`); a fresh profile opens straight to `about:blank` (verified) |
| Keyring / libsecret under autologin | PASS | `secret-tool store/lookup` works, no prompt, `Default_keyring.keyring` exists (journal still logs `gkr-pam: couldn't unlock the login keyring`, harmless) |
| Web app install + launch (`omarchy-webapp-install/-launch`), TUI install | PASS | window class `chrome-example.org__-Default`; an unreachable icon URL says "Failed to download icon" (expected) |
| nvim 0.12.6, fastfetch, mise 2026.11.6, `omarchy-pkg-add sl` / `-drop` | PASS | reverted |
| XWayland | PASS | Chromium with `--ozone-platform=x11`: `xwayland=true`. Xwayland logs "EGL setup failed, disabling glamor" (software X11 only) |
| xdg-desktop-portal (ScreenCast, Screenshot, Settings, FileChooser) | PASS | `busctl introspect` |
| Fonts | PASS | JetBrainsMono Nerd default monospace, Noto Color Emoji |
| Screenshot (`omarchy-capture-screenshot fullscreen save`) | PASS | PNG written |
| Screen recording | PASS | wf-recorder fallback (CPU h264): 1920x1080, ~59 frames |
| Clipboard (wl-copy/paste, Super+Ctrl+V layer) | PASS | |
| Themes (Nord, Catppuccin Latte, Tokyo Night): `omarchy-theme-set`, `-bg-next` | PASS | ~2 s each, 0 config errors |
| Video wallpaper (owe-render) | FAIL -> fixed (env, live) | SIGSEGV x3. Root cause section 4; `25-evidence/vidbg.png` is the working wallpaper after the fix |
| Weather/time notices, reminders, screensaver launch, dictation (superwhisper runs), Nautilus items, `omarchy-menu` sub-items | NOT SWEPT | |
| Docker TUI, Spotify, Signal, 1Password launchers | NA / on demand | not in the Jetson package set; `lazydocker`, `signal-desktop`, `1password` exist for aarch64 and install on first launch; there is no Spotify package for aarch64 |

### 2.3 Lock, idle, notifications, remote, audio, network

| Item | Result | Evidence / note |
|---|---|---|
| Lock screen | FAIL -> fixed | "missing-pam": `/etc/pam.d/omarchy-lock-password` absent (upstream `install/config/lockscreen-pam`); now written by the install script. Real PAM prompts and rejects a wrong password (`Failed to authenticate`, `25-evidence/lock-wrong.png`); lock/unlock round trip verified with a temporary `pam_permit` stand-in (`lock.png`), real file restored and `cmp`-verified |
| Idle monitor | PASS (config only) | screensaver 150 s, lock 300 s; the timeouts were not waited out; the machine has no physical input to wake it, left at upstream defaults |
| Notifications (`omarchy-notification-send`, `notify-send`, history, silencing) | PASS | `25-evidence/notif.jpg` |
| First-run "Setup Wi-Fi" toast | FAIL -> patch 0012 | `nm-online` fails because NetworkManager is disabled (networkd owns eth0), so the toast fires and later prompts are held. Patch written (`0012-first-run-network-without-networkmanager`, pkgrel 4, **built on build-host but not redeployed**, see section 7) |
| VNC (`omarchy-remote-vnc enable`) | PASS | wayvnc on a unix socket; RFB 3.8 handshake + one 1920x1080 framebuffer update (8 294 400 bytes, non-black) through ssh -L from build-host; disabled again |
| Audio daemons, default sink | PASS | PipeWire/WirePlumber/pipewire-pulse; `pw-play` tone to `alsa_output.platform-sound.stereo-fallback` |
| HDMI audio (TV) | NOT TESTABLE | TV off: ELD invalid, HDMI profile "available: no". Needs the TV on (L4 session) |
| Networking | PASS | networkd, eth0 `192.0.2.11`, MAC-pinned; `omarchy-network-status`: ethernet eth0 |
| Quickshell network panel (Super+Ctrl+N) | NA (limited) | "Network will not work. Could not find an available backend": needs NetworkManager. Kept networkd on purpose |
| Wi-Fi, Bluetooth, brightness, suspend, webcam, fingerprint, printing | NA | no hardware (bluez/cups absent or disabled by preset) |

### 2.4 Update flow, boot, hygiene (the named open items)

| Item | Result | Evidence / note |
|---|---|---|
| `omarchy-update` (analysis only; no upgrade run) | see F2/F3 | pacman dry run on a COPY of the db: **72 packages** (core 27, extra 43, omarchy 2: gliff 0.4.3, superwhisper-bin 1.3.1; systemd 262.2, openssl 4.1.0, python 3.14.10, pipewire/wireplumber 1.6.11/0.5.19, qt6-base 6.12.0, xwayland, ffmpeg, git, pacman). No kernel, linux-firmware, l4t, hyprland or cuda package in it |
| `omarchy-snapshot create` | NA | exits 1 "No Snapper configs found" (ext4); the update continues |
| `omarchy-update-boot` verification | FAIL (not mine) | F2 below |
| Plymouth splash | NA | no initramfs under L4TLauncher+extlinux |
| SDDM greeter after logout | FAIL -> fixed | F4; install script fixed and redeployed, greeter alive 25 s+ (`25-evidence/greeter.png`, 1024x768 because no EDID) |
| `Hyprland --verify-config` segfault | root-caused, upstream | F5; `upstream/hyprland-verify-config-timer-segv.md` |
| `owe-render` SIGSEGV | fixed | F1 |
| `fstrim.timer` | FIXED | enabled by the install script (next run Mon 00:07) |
| `smartmontools` | FIXED | installed (`EXTRA_PACKAGES`), `smartctl -H /dev/nvme0` PASSED, 51 C, 0 % used |
| `.pacnew` under `/etc/tpm2-tss/fapi-profiles` | FIXED | merged only when the old file's sha256 is in `PACNEW_STALE_SHA256`; old copies kept in `/var/lib/xavier-omarchy/pacnew-old/`; none left |
| `strace` left installed | DECIDED | kept on purpose (declared debug tool, `EXTRA_PACKAGES`, with `ydotool`) |
| `linux-modules-cleanup.service` | verified | masked on the board (`systemctl is-enabled` = masked); script keeps it masked |
| zram zstd | FINDING | **mainline L2 runs `lzo-rle`**: `CONFIG_ZRAM_BACKEND_ZSTD` is not set (only `FORCE_LZO`), zram-generator asks for zstd and silently gets the default. Kernel fragment change for the kernel owner. Stock was not re-measured |
| Docker | FAIL (kernel) | F6 |

## 3. Findings

* **F1 owe-render SIGSEGV (fixed).** Video wallpaper -> libmpv -> `cuda` hwdec interop -> `dlopen(/usr/local/cuda-12.2/compat/libcuda.so.1)` ->
  `libnvcucompat` -> `NvRmGpuLibOpen` in L4T `libnvrm_gpu.so` -> NULL call (no nvgpu on mainline L2). `OWE_HWDEC=no` alone does not avoid it
  (the interop still probes CUDA); `OWE_HWDEC=no` + `OWE_MPV_OPTIONS=gpu-hwdec-interop=no` does. The install script now exports both in
  `/etc/xdg/uwsm/env.d/50-xavier-jetson` on `*xavier*` kernels. Wider: **any process that calls `cuInit` on L2 crashes** (the ld.so config
  resolves `libcuda.so.1` to the compat library). For Main/L4: on L4 nvgpu exists, so the crash goes away and hwdec may even work.
* **F2 `omarchy-jetson-boot verify` fails on the L1/L2 labels (Main/platform package).** It prints `FAIL arch-mainline-L1/L2: APPEND lacks ${cbootargs}` (exit 1), so
  `omarchy update` would end "The update is not finished". Fix in `omarchy-jetson-platform` (lines ~242 and ~531 of `omarchy-jetson-boot`): exempt labels whose
  LINUX is under `/boot/omarchy/mainline-*/` (they deliberately carry their own APPEND). The same will apply to L3/L4.
* **F3 `omarchy-update` guard:** `OMARCHY_ALLOW_DIRECT_PACMAN=1` bypasses the guard; the install script's `--sync yes` is a full `pacman -Su` and was never run in this sweep.
* **F4 SDDM greeter dies after every logout (fixed).** `sddm-greeter-qt6` SIGSEGV in `dri2_query_image` (swapBuffers) because
  `GreeterEnvironment=MESA_LOADER_DRIVER_OVERRIDE=kms_swrast` reaches the Qt client too. Fix: `GreeterEnvironment=LIBGL_ALWAYS_SOFTWARE=1` and a `[Wayland] CompositorCommand=env -u LIBGL_ALWAYS_SOFTWARE MESA_LOADER_DRIVER_OVERRIDE=kms_swrast start-hyprland -- --config /usr/share/sddm/hyprland.lua`.
  Residual: the greeter's Hyprland still logs a `hyprland-update-screen` SIGSEGV (same client-under-override issue; harmless, upstream candidate).
* **F5 `Hyprland --verify-config` exit 139.** Any config calling `hl.timer` crashes at teardown (`cleanTimers()` -> `removeTimer` with a null event loop; `--verify-config`
  never creates `g_pEventLoopManager`). It is architecture independent, hyprwm/Hyprland#16591, unfixed on main; a real session is unaffected. **The comment in
  `xavier_os/validate/checks.d/95-omarchy.sh` (OMA-03: "SIGSEGVs ... while binding its IPC socket") is wrong** - the cause is `hl.timer` + null event loop; the logic itself
  (grep "Regular config at", no Lua error) is fine. Also the bogus `hl.env: second argument must be a string` comes from `OMARCHY_PATH`/`HYPRLAND_INSTANCE_SIGNATURE` unset
  outside a session: OMA-03 should export both. Draft for a human to post (AI-policy of upstream): `xavier_os/packages/omarchy-desktop/upstream/hyprland-verify-config-timer-segv.md`.
* **F6 Docker does not start on L2.** dockerd: `iptables ... RULE_INSERT failed`, "Extension MASQUERADE revision 0 not supported": kernel lacks
  `CONFIG_NETFILTER_XT_TARGET_MASQUERADE` (and `NETFILTER_XT_MATCH_COMMENT`; check `IP_NF_NAT`/`IP_NF_TARGET_MASQUERADE`). Fragment `kernel-mainline/fragments/20-systemd-arch.config` (kernel owner). Re-test on L4 with `sweep_desktop.sh --with-docker`.
* **F7 L2 noise.** `nvfancontrol` crash loop seen on earlier L2 boots (running on this boot); `nvmap`/`nvgpu` `modules-load` errors; `NvRmMemInitNvmap failed` from L4T libs; `ID=omarchy` vs the validators (report 18 #10).
* **F8 wtype modifier chords do not trigger Hyprland binds**, ydotool/uinput does (upstream/Hyprland virtual-keyboard behaviour, not investigated further).

## 4. Upstream-PR candidates

| Candidate | Target | State |
|---|---|---|
| `--verify-config` segfault with `hl.timer` | hyprwm/Hyprland (#16591; omacom/omarchy#16695, #16150) | draft in `upstream/hyprland-verify-config-timer-segv.md` (needs a human to post) |
| First-run network check without NetworkManager | omacom/omarchy | patch 0012 |
| owe: guard the `cuda` hwdec interop when libcuda cannot open a device (and `OWE_MPV_OPTIONS` default for non-NVIDIA-GPU hosts) | owe | not filed |
| SDDM greeter env split (Qt greeter vs compositor) | omarchy (sddm config) | write-up above |
| `hyprland-update-screen` under `kms_swrast` override | Hyprland | not filed |
| Software-render env for KMS-only devices | omarchy | not filed |

## 5. What CPU rendering cannot do

* 4K as a daily mode (report 18: 4K = ~96 % of all cores): 1080p is the default. Animations stay on but cost CPU.
* Hardware video decode (VA-API/NVDEC), GPU Chromium compositing, a Xwayland with glamor.
* Video wallpaper at full frame rate without burning cores (owe works, but is CPU decoding).

## 6. Needs which entry

| Item | L2 | L4 (desktop + CUDA) |
|---|---|---|
| Everything marked PASS above | done | re-run `sweep_desktop.sh` (all groups) once |
| HDMI audio through the TV, 4K/EDID modes, TV on with real HPD | needs TV on | needs TV on |
| Idle-lock timeout wait, greeter after logout (`--with-logout`), lock (`--with-lock`) | scripted, not yet run in full | run |
| Docker (`--with-docker`) | needs kernel fix F6 | needs kernel fix F6 |
| Video wallpaper with the CUDA userland present, hwdec | works with the env fix | **must be re-tested: libcuda now opens nvgpu; check the env fix is still needed** |
| Chromium/mpv GPU paths, CUDA + desktop together | n.a. | L4 only |
| Physical USB keyboard/mouse | needs a device | needs a device |
| `omarchy update` end to end | blocked by F2 | blocked by F2 |

## 7. Packaging state and what is not done

* Repo changes (uncommitted before this wrap-up, committed at the end of it, owned paths only): `install_omarchy_desktop.sh` (EXTRA_PACKAGES smartmontools/strace/ydotool,
  fstrim.timer, `.pacnew` merge, `upstream_config` subset, `OWE_*` env, greeter split), `remove_omarchy_desktop.sh` (undo of the new files), `sweep_desktop.sh`,
  patch `0012` + PKGBUILD pkgrel 4 + README, the upstream note, this report and `25-evidence/`.
* The install-script changes are **deployed and run on the board** (`--autostart l2 --sync no`). Second-run idempotence ("0 wrote") was shown for the greeter-only
  re-run (1 write, the intended change); a full "second run = 0 changes" proof after the final script is **not yet recorded** and must be repeated on L4.
* `omarchy-desktop` 0.1.0-4 (patch 0012) build was in flight on build-host (`~/xavier-build/OmarchyFull/out`) at the wrap-up. The board still has 0.1.0-3 in `/var/lib/xavier-repo`; the
  lock file `xavier_os/lock/omarchy-desktop-pkglist.txt` was **not refreshed** (refresh with `lock_omarchy_desktop.sh` after the 0.1.0-4 redeploy).
* `remove_omarchy_desktop.sh` changes were syntax-checked only (`bash -n`), not run.
