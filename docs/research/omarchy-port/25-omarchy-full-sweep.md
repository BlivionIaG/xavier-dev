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
* `omarchy-desktop` 0.1.0-4 (patch 0012) was built on build-host (`~/xavier-build/OmarchyFull/out`, sha256 `43f26475...5f242f`; the container's upstream shell tests lua/rg-less failures are environmental) and **deployed on L4** (section 8)
  with `omarchy-jetson-platform` 0.1.0-2; the lock file `xavier_os/lock/omarchy-desktop-pkglist.txt` is **not yet refreshed** (the board hung before `lock_omarchy_desktop.sh` ran).
* `remove_omarchy_desktop.sh` changes were syntax-checked only (`bash -n`), not run. The fixtures/README reference updates for platform 0.1.0-2 and omarchy-version 0.1.0-4 are done (validate fixtures pass).

## 8. Second pass on L4 (`arch-mainline-L4`, 6.18.63-xavier1-gpu, OOT tegra-drm + nvgpu): desktop AND CUDA

Entered with the board already booted on L4 by DisplayCuda (report 24). `omarchy-desktop` **0.1.0-4** (patch 0012) and `omarchy-jetson-platform` **0.1.0-2** were
deployed with the install script on L4 (`--autostart l2 --sync no`); the run after the final script had 0 changes (keep-lines only, `/boot` digest unchanged).
Evidence: `25-evidence/l4-run2.tsv` (full sweep), `l4-lock.tsv`, `l4-logout2.tsv`, `l4-docker.tsv`, `l4-cuda-checks.txt`, `l4-thermal.txt`.

**New defect found and fixed while deploying (install script): `pacman -S --needed <165 names>` is a partial upgrade when the sync databases are newer than the system**
(`--sync no` after a database refresh): it pulled `openssl 4.1.0` and the transaction failed on `libcrypto.so=3`. Nothing was changed (pacman aborted before the
transaction), the fix installs only the names that are not installed (`install_missing`). The two own packages still use `--needed`.

| Item | Result on L4 |
|---|---|
| Session, shell layers, llvmpipe, idle load | PASS (3 % of 8 cores). Hyprland on `HDMI-A-1` forced by `video=HDMI-A-1:e` at 1024x768 (TV off, no EDID) |
| **Idle lock after 300 s** (nobody at the keyboard) | PASS: `lastEvent` 17:17:10, 5 min after the session start; the sweep unlocks through a temporary PAM stand-in |
| Key bindings K01-K25 with uinput (terminal, close, fullscreen, float, workspace, Chromium, nvim, btop, Nautilus, 13 menus/panels, Print, scale) | PASS; K11 (Super+K) opens its layer after ~6 s, the sweep waited 3 s (script fixed: polls 12 s); K23 power panel NA |
| Chromium (no ToS dialog), GPU process on `renderD128`, web app, TUI, nvim, mise, fastfetch, XWayland, mpv, portals, capture, clipboard, OCR, themes, notifications, VNC, audio, network, update analysis, fstrim, smartmontools, pacnew, zram | PASS / NA as in section 2 (A11 FAIL was a script bug: `grep -q` under `pipefail`; fixed) |
| `omarchy-update-boot` verification (F2) | **PASS now** with `omarchy-jetson-platform` 0.1.0-2 (U03) |
| Lock/unlock round trip, real PAM rejects a wrong password | PASS (L01-L03) |
| SDDM greeter after logout | PASS: greeter up 40 s after logout on L4 (B03; first run FAILed only because `pgrep -x` cannot match a 16-character name: script fixed) |
| **`owe-render` video wallpaper without the `OWE_*` variables** | PASS on L4: with `OWE_HWDEC`/`OWE_MPV_OPTIONS` unset in the user manager and `owed` restarted, 0 owe-render core dumps (on L2 it crashed 7 times): on L4 libcuda opens nvgpu. The variables stay exported (hwdec on a CPU renderer is pointless) |
| **CUDA inside the Omarchy session** (`e4_collect.sh --cuda --bench`, Hyprland idle, GPU cap 318.75..675.75 MHz) | **PASS: llama-bench Qwen3-8B Q4_K_M -fa 1 pp512 149.39 (98.8 % of 151.22), tg128 8.81 (97.1 % of 9.07)**; 14 collector checks PASS; DRM backend used; GPU max 675.75 MHz, GPU temp max 46.5 C, pwm-fan cooling state 1 of 3 |
| Docker (`--with-docker`) | FAIL, known kernel gap: `iptables ... RULE_INSERT failed` in POSTROUTING (no MASQUERADE target). Rootless podman does not cover Omarchy's Docker tooling (lazydocker, the docker menu) and was not tried |
| HDMI audio, 4K, TV EDID | not testable: the TV was off the whole time |
| `nvfancontrol.service` | **FAIL on L4**: SIGABRT `__stpcpy_chk` ("buffer overflow detected") right after reading `/etc/nvpower/libjetsonpower/jetsonpower_t194.conf`, 5 restarts, then failed (6 core dumps). It ran fine on one L2 boot. Fan control still works through the kernel's pwm-fan cooling device (cooling state 1/3 under load). Needs a look by the l4t-nvfancontrol owner; the `mainline-l4` baseline allows the failed unit |

### 8.1 Validation profile `mainline-l4` (xavier_os/validate, Main authorised the edit)

Added: profile id (lib.sh), detection (a `*-gpu` kernel with the `tegra_drm` modprobe blacklist on the cmdline is L4, L3 otherwise: the first version keyed on `video=HDMI-A-1`, which goes away when the TV is on), `baselines/mainline-l4.json` (cmdline measured on the board),
fixtures + test profile, OMA-03 comment/messages corrected (cause is `hl.timer`, not IPC binding), OMA-10 expects the new greeter split, OMA-11 accepts L4.
`tests/run_tests.sh --no-static`: **1469 assertions passed, 0 failed** (6 profiles; shellcheck not run locally). First board run: section 9.3 (it found five suite bugs, all fixed).

### 8.2 Retry-counter probe: what was learned, and the hang

* Result: **the probe was NOT run.** The three-boot order (L4, L4, primary) is unsafe as specified: the board was already one consecutive non-primary boot into L4 when handed over, so
  L4 (handover), L4 (a), then primary would make the primary boot the third start with no verify in between if the L4 verify does not reset the count (count 3 -> 0 =
  unbootable, recovery). Never leave a window where three consecutive starts depend on an unproven verify.
* **The counter cannot be read with `nvbootctrl`**: on primary `nvbootctrl -t rootfs dump-slots-info` says "RootFS A/B is not enabled" (the `retry_count` print belongs to the A/B path) and
  `nvbootctrl dump-slots-info` fails on missing variables. The count lives in a PMC scratch register: `strace nvbootctrl verify` on primary shows `/dev/mem` mmap'ed at physical **0xc390000** (4 KiB).
* **DANGER: reading the whole 4 KiB page 0xc390000 through `/dev/mem` HUNG THE BOARD** (primary, kernel 5.10.216-tegra; no ping, no serial output). Some registers of that block are not readable
  without a bus error/hang. Never scan that page; a single known register word is the most that can be tried, and only after the layout is known (`SR_RF`: magic 0xFACE, retry counts in bits 20-21 / 18-19 per report 03).
* Safe protocol proposed instead (counts the starts): (1) from primary, one L4 boot, then primary: with `nv-update-verifier` masked on the primary boot (so its auto-verify does not hide the count), the
  count read there is 2 when the L4 verify reset it and 1 when it did not (never 0); only then (2) two consecutive L4 boots, each verified, and back to primary. Reading the count needs the register
  address of `SR_RF` (not found: `nvbootctrl` computes it per chip).

### 8.3 State of the board after this pass

* Back on primary (5.10.216-tegra), `nv-update-verifier.service` unmasked and run by the unit itself at boot (journal 18:57:34), `nvbootctrl verify` rc 0 by hand, slot A `RootfsStatusSlotA` data `00000000`, both slots `normal`, `run_on_board.sh --profile primary`: see 9.4.
* `GPU_AUTOLOAD=yes` is set in `/etc/xavier/gpu.conf` and **was proven by a plain L4 boot** (section 9.1). The L4 label is still not the DEFAULT.

## 9. Final pass on L4 (DesktopFinish): autoload, validation, the remaining desktop items

Boots used in this pass: **1 L4 boot** (primary -> menu digit 4 -> L4 -> warm reboot without key -> primary), never two non-primary boots in a row, no `/dev/mem` access of any kind
(only `nvbootctrl` itself touched it, on primary and L4).
Evidence: `25-evidence/l4-1-autoload.tsv`, `l4-1-evidence.txt`, `l4-1-e4.txt`, `l4-1-nvfan.txt`, `l4-3-sweep.tsv`, `l4-1-{sc,fm,vo}.tsv`;
validation JSON/TXT in `docs/research/benchmarks/validation/` (`*mainline-l4.*`, `*mainline-l4-run2.*`, `*primary-post-df.*`).

### 9.1 GPU_AUTOLOAD boot: PASS (`xavier_os/scripts/omarchy/check_l4_autoload.sh`, 15 lines, 0 FAIL)

* Nothing was loaded by hand. Serial log: `Initialized tegra 1.0.99 for drm` at 22.35 s, login prompt at about 32 s. `xavier-gpu-load.service` ran 21.7..22.6 s (0.87 s), journal `GPU stack loaded` then `tegra-drm up with skip_engines=0`;
  host1x, host1x_fence, host1x_nvhost, nvmap, nvgpu, tegra_wmark, tegra_drm loaded; `/dev/dri/card0`, `renderD128`, `/dev/nvhost-ctrl`, `/dev/nvmap`, `/dev/nvgpu/igpu0/ctrl` present.
* **No SDDM/DRM race**: `systemd-analyze critical-chain sddm.service` is `sddm.service @11.576s <- xavier-gpu-load.service @10.683s +869ms` (userspace times), sddm started 22.60 s after kernel start (loader finished 22.58 s),
  NRestarts 0, Hyprland up 33 s after boot. The existing `Before=display-manager.service sddm.service` is enough: no drop-in was needed.
* Also on that boot: no failed system unit, no core dump, dmesg without oops/BUG/call trace/nvgpu or tegra-drm errors, taint 4096 (out-of-tree modules), `nv-update-verifier.service` ran at boot (414 ms; section 9.5).
* CUDA at the GPU cap (`e4_collect.sh --cuda --bench`): **34 PASS, 0 FAIL**; devfreq 318.75..675.75 MHz after the run; vector add, SGEMM (cuBLAS), unprivileged CUDA; llama-bench Qwen3-8B Q4_K_M -fa 1:
  **pp512 148.69 (98.3 % of 151.22), tg128 8.71 (96.0 % of 9.07)** with Hyprland running.
* The TV is **off**: `/sys/class/drm/card0-HDMI-A-1/status` reads `connected` only because `video=HDMI-A-1:e` forces it; `edid` is 0 bytes, the 5 modes (1024x768 first) are the kernel's defaults, Hyprland runs at 1024x768 (the 1920x1080 custom mode needs an EDID-less fallback).
  **Decision data for the label (not changed):** keep `video=HDMI-A-1:e` until a boot with the TV on shows `edid` > 0 bytes with the force removed; the force hides the hotplug state (no real `status`), so a TV that is on at boot but not detected cannot be told from one that is off.
  When the label changes, `baselines/mainline-l4.json` `kernel.cmdline_expect` must change with it (profile detection already ignores `video=`).

### 9.2 F9: `nvfancontrol` aborts on the `*-gpu` kernels, fixed in the package (`l4t-nvfancontrol` 35.6.5-2)

* Cause (gdb on the L4 core, objdump): `__stpcpy_chk` <- `libjetsonpower.so` <- `init_libjetsonpower` <- `main`. On `*-gpu` kernels `xavier-userland-select` puts the R36 userland first in ld.so, so the R35 daemon loads the **R36**
  `libjetsonpower.so`; its parser `strtok`s each line of the R35 `/etc/nvpower/libjetsonpower/jetsonpower_t194.conf` and `stpcpy`s the first token into a 64-byte stack buffer; the first line
  (`all:all:GPU:igpu0:CURR_FREQ:/sys/kernel/debug/clk/gpcclk/clk_rate`) is 65 characters: `*** buffer overflow detected ***`, SIGABRT, 5 restarts, unit failed (it also happened on the 13:11, 15:19, 17:10 boots).
  Reproduced on this boot (`25-evidence/l4-1-nvfan.txt`): `/usr/bin/nvfancontrol` under the R36 order exits 134. With the R35 lib dir first it runs but its inputs do not exist (`/sys/devices/platform/pwm-fan/hwmon/hwmon0`, `/sys/devices/platform/39c0000.tachometer` ENOENT).
* Fix = **deliberate disable on mainline**: `ConditionKernelVersion=!*xavier*` in the unit (the same glob as the SDDM drop-in); the unit is `inactive` (ConditionResult=no), not `failed`. Why not force the R35 lib: the daemon's inputs only exist on the
  NVIDIA kernel (zones `thermal_fan_est`, hwmon `pwm_tach`; mainline has `cpu-/gpu-/aux-thermal`, hwmon `pwmfan`, no tach driver) and the in-kernel pwm-fan cooling device already runs the fan (cooling state 0..1 of 3 at 41-46 C on L4; two controllers would fight over pwm1).
  Package rebuilt on build-host (all ten l4t packages are at pkgrel 2 because a split package has one pkgrel); installed on primary (unit active, ConditionResult=yes) and added to the board's local repo.
  Validation: PWR-05 on mainline profiles requires the pwm-fan cooling device and a non-failed unit; `mainline-l4` no longer allows the unit to fail and requires `xavier-gpu-load.service`.
* Follow-up for Main/ReproPipeline (not mine): `lock/artifacts.lock` still lists the l4t `35.6.5-1` rows and `packages-base.lock` (PKG-03 WARN) names `l4t-nvfancontrol 35.6.5-1`; rebuild all l4t at -2 (`build-host:~/xavier-build/DesktopFinish/l4t/xb/repo`) and run `make lock-artifacts`.
* Side effect of my own repro: the SIGABRT left one `coredumpctl` line (no core file, `ulimit -c 0`) at 18:35:41. It is the single S07/SVC-07 entry of that boot and part of SVC-04's five lines (the other four are the Docker start failures of D01).

### 9.3 Validation `--profile mainline-l4` on the board

* Run 1: 102 pass, **5 FAIL**, 14 warn. Four were suite bugs (all fixed with fixtures, `af1fd0b`): BOOT-08 (the root source of a kernel without initramfs is the pseudo device `/dev/root`: resolved through `/sys/dev/block/<maj:min>`),
  UEFI-04 (**`nvbootctrl dump-slots-info` exits 0 under `efi=noruntime` and prints `read variable BootChainFwCurrent failed`**: the check keys on the text, report 14's "fails" meant the text), KERN-02 (taint 4096 from the out-of-tree modules is allowed on L3/L4),
  DISP-06 (empty EDID of a forced connector with the TV off is a WARN); the fifth, SVC-04, also had two benign desktop lines (duplicate `org.fcitx.Fcitx5` D-Bus name; `gkr-pam: couldn't unlock the login keyring` under autologin), now allowlisted with reasons.
* Run 2 (same boot, after the fixes): **105 pass, 1 FAIL, 15 warn, 1 skip, 0 error**. The one FAIL is SVC-04 with five lines, all caused by this session: my `nvfancontrol` repro (1) and the failed Docker starts of D01 (4). It is classified, not a defect of the entry; a boot without those two actions has none of them.
  Remaining WARNs are the known ones (zram lzo-rle, lockdown none, no firewall, sysrq, kptr_restrict, NOPASSWD sudo, no mouse, no HDMI ELD because the TV is off, `/dev/host1x-fence` world-writable (SEC-07), PKG-03 above).
* Also found: the rescue stick `/dev/sda1` is auto-mounted read-write by `udiskie` in the Omarchy session (`/run/media/user/ARCH-ROOT`); harmless, noted.

### 9.4 Primary afterwards

Slot A `00000000`, slots 0/1 `normal`, `nvbootctrl verify` rc 0 (`Info: variable BootChainFwStatus is not found.` is normal), `nv-update-verifier.service` active from the boot itself,
`run_on_board.sh --profile primary` (`*primary-post-df.*`): **106 pass, 0 fail, 12 warn, 2 skip** (the same as the pre-L4 run, `*primary-pre-df2.*`).

### 9.5 Retry counter: observation only (the question is RetryCounter's)

On the L4 boot `nv-update-verifier.service` **ran** (`systemd-analyze blame`: 414 ms) because its condition is only the existence of `/sys/firmware/efi/efivars`, which exists but is empty under `efi=noruntime` (report 14 7.3); `nvbootctrl verify`
exits 0 there. Whether that resets the scratch-register retry count is still not observable (no allowed way to read it), so **DEFAULT=L4 is still not justified by evidence from this pass**.

### 9.6 Final sweep table, L4, CPU rendering (`25-evidence/l4-3-sweep.tsv`, full run `--with-lock --with-docker`: 136 results, 115 PASS, 14 NA, 1 SKIP, 6 FAIL, all FAILs classified)

| Area | Items | Result |
|---|---|---|
| Session, input, key bindings, apps, capture, themes, notifications, audio, network, lock, update flow, housekeeping, remote desktop | S, I, K, A, C, T, N, AU, NW, L, U, R, H | PASS (as before; S06 now passes without the nvfancontrol failure) |
| **Time/weather/reminders** | WR01-WR08 | PASS: time notification seen on the D-Bus `Notify` call; weather status from wttr.in (Nanterre by IP); weather panel opens/closes (layer `omarchy-keyboard-panel`); a 1-minute reminder is scheduled, listed by `show --json`, cleared, and a second one **really fires a notification 57 s later**; the reminder panel opens |
| **Screensaver** | SC01-SC07 | PASS in the full run: `omarchy-launch-screensaver force` opens `org.omarchy.screensaver` (foot, special workspace per monitor), `ttfx` runs (39 % of 8 cores on llvmpipe), pointer hidden, a key press dismisses it, the idle toggle flips. SC06 FAILed only through a script bug (`jq '.int // .bool'` drops `false`), fixed and PASS on rerun. Run alone, the screensaver sometimes exits at once because it loses focus (`omarchy-screensaver` quits when it is not the active window): SC02/SC04 then fail; run it in the full sweep |
| **Dictation (inventory)** | VO01-VO05 | PASS: backend `superwhisper` (1.3.0-1), adapter present, `superwhisper doctor` 33 OK with one WARNING (`cpu-dotprod`: Offline mode needs an ARMv8.2 dot-product CPU, use Cloud), Hyprland dictation bindings (Alt+Space, Alt_R push-to-talk) exist, `status` answers. **NA: no microphone** (only the APE card's `stereo-fallback` source): recording and transcription not exercised |
| **Files (Nautilus)** | FM01, FM03-FM05 | PASS: window in 3 s on CPU rendering, stays alive, no core dump, `inode/directory` handler, `gio trash` through gvfs. **FM02 FAIL, unresolved**: `omarchy-launch-nautilus-cwd` opened Files at Home when run beside a scripted `foot` (the scripted terminal may not be what `omarchy-cmd-terminal-cwd` reads); not retested with an interactive shell |
| **Omarchy menu sub-items** | OM01, OM03-OM08, OM10 | PASS: **all 73 submenus** open through `omarchy-menu summon <id>` (layer `omarchy-menu`; `apps` opens `omarchy-dock-apps`) and close; `hyprctl configerrors` empty; reversible leaves (bar background, bar position, window corners, window opacity, hide/show bar, window gaps) apply, read back and restore. OM02 FAILed (the `apps` grid is not closed by `omarchy-menu close`) and OM09 (nightlight state compared with `temperature` null vs 6500): both script bugs, fixed (ESC after each summon; compare `.enabled` only), not rerun |
| Docker | D01 | **FAIL, known**: `iptables ... RULE_INSERT failed` in POSTROUTING (no MASQUERADE target in the kernel); the kernel fragment fix is for the next kernel build |
| `nvfancontrol` | S07 (this boot) | the only core dump is my deliberate repro (section 9.2); the unit itself is inactive by condition |
| Not applicable here | I02, K23, T04, AU02, NW05, NW06, U04, B02, H05, X01-X05 | NA: no physical keyboard/mouse, no battery/power panel, no intro videos, no HDMI sink (TV off), no Wi-Fi/Bluetooth, no snapper, no plymouth/initramfs, zram zstd missing in the kernel, no backlight/suspend/fingerprint/hardware decode |
| Not run | B03/B04 (logout greeter) | passed on L4 earlier (`l4-logout2.tsv`); `--with-logout` ends the session and was not repeated |

### 9.7 Remove script

Tested by the sub-agent `DesktopFinish.RemoveTest` (commit `dbfde8a`) on an Arch Linux ARM aarch64 container on build-host (qemu, systemctl shim, no board access): baseline capture, `install --dry-run` (changes nothing), real install (exit 0, 874 packages, real `omarchy-provision-user`), `remove --dry-run` (changes nothing), real remove (exit 0, 713 packages removed, no warnings), `--purge-user-layer` (layer moved aside, `.ssh`/`.bash_history` kept), a tpm2-tss `.pacnew` fixture, and remove then install again (`pacman -Q` identical to the first install).
Post-remove state equals the baseline for unit-file states, `/etc` metadata, passwd/group, keyring fingerprints, the local repo listing, `.pacnew` files and `/etc/pacman.conf`; all 13 explicit checks pass.
Differences that cannot be undone are listed in the script header: 20 packages upgraded by the install's `pacman -Su` (openssl, systemd, ...) and their rewritten `/etc/ssl` and `ld.so.cache`, shadow-utils backup files, hook-generated caches under `/usr/share/{mime,icons,man}`, the kept `/var/lib/xavier-omarchy` snapshots, and `~/.local`/`~/.config` unless purged.
Nine defects of `remove_omarchy_desktop.sh` were found and fixed: `pacman-key --delete` failing on subkey fingerprints, `--dry-run` creating `/root/.gnupg`, `fstrim.timer` left enabled (undone only when the install log shows it created the symlink), the `NetworkManager-wait-online` mask left behind, dangling `/etc/fonts/conf.d` links and `/etc/nvme/hostid`/`hostnqn`, the blank line left in `pam_env.conf`, `xavier-os.*.tar.zst.old` backups left in the repo, the tpm2-tss `.pacnew` merge not undone (fixture-tested only), and nine spurious `groupdel` warnings.
No install-script defect was found; the install script still records no pre-install unit state (a `pre-units.txt` in its `snapshot()` would replace the log-based fstrim inference).
**Not testable in the container:** the `05-omarchy-passwordless-revoke` pre-transaction hook aborts under qemu-user (it reads `/proc/<parent>/exe`), so it was stubbed for the remove; `daemon-reload`/`start`/`stop` are shim no-ops and there is no `/boot`. The first board removal exercises those. Evidence and the result table: `25-evidence/remove-test/RESULT.md`.

## 10. Still to do

1. (9.5 is superseded by ADR 0013: L4 is DEFAULT since the counter was measured, report 26 section 10.)
2. TV on, EDID, modes, 1080p/4K, HDMI audio: **done, section 11**. Left for a person: listen to the HDMI test tone (11.2).
3. Rebuild all l4t packages at -2 into the repo, `make lock-artifacts`, and refresh `packages-base.lock` (PKG-03).
4. Rerun the sweep groups OM and FM after the script fixes (OM02, OM09, FM02), and `--with-logout` once.
5. Kernel: netfilter MASQUERADE (Docker), zram zstd.

## 11. TV on (LG TV SSCR2): EDID boot, HDMI audio, 4K, the label (DesktopFinish, 2026-11-12, L4 = DEFAULT)

Boots used: **1** (guarded `l4_cycle.sh`, DEFAULT label, no key, counter 3 before and after, serial log `desktopfinish-tv-boot1`; evidence `25-evidence/tv-boot1/`). No `/dev/mem` access of mine.

### 11.1 Why Hyprland was at 1024x768 with the TV on, and the fix

* The TV was plugged in while the session ran: the forced connector had been probed with the TV off (`edid` 0 bytes, 5 default modes), so Hyprland's mode list was the stale default one. Writing `detect` to `/sys/class/drm/card0-HDMI-A-1/status` re-reads the EDID (256 bytes, `LG TV SSCR2`, 3840x2160 first, 51 modes). That sysfs write is the documented way to pick up a TV plugged in after boot.
* The 1080p block of the install script **was in `monitors.lua`** (OMA-09 passed) but **did not take effect**: my own sweep item K25 (Super+/ scaler) makes Omarchy's `omarchy-hyprland-monitor-scaling` persist `hl.monitor({ output = "HDMI-A-1", mode = "preferred", scale = 1 })` into the file at 18:44, and a rule naming the output beats the block's wildcard rule (`output = ""`). Hyprland therefore used the TV's preferred 4K mode once an EDID existed (and 1024x768 while it had none).
* Fixes: the managed block now names `HDMI-A-1` as well as the wildcard (`install_omarchy_desktop.sh`, idempotent: the block is stripped and rewritten); OMA-09 now evaluates the **effective** rule (last rule for HDMI-A-1, else last wildcard) and fails when it differs from the managed mode (the old check only looked for the block); sweep K25 snapshots `monitors.lua` and restores it. Re-applied on the board and `hyprctl reload`: 1920x1080@60, idle CPU 3 %.
* Note: a user who scales with Super+/ now gets a scale that does not persist across reload (the block wins); the mode stays 1080p60.

### 11.2 Boot with the TV on, label unchanged (`video=HDMI-A-1:e` kept)

| Fact | Measured |
|---|---|
| connector | `connected`, `enabled`, **EDID 256 bytes at boot** (the force does not stop the probe), 51 modes, first 3840x2160 |
| Hyprland | 1920x1080@60 (managed block), scale 1, DPMS on; screenshot (`grim`) 1920x1080, **212 665 unique colours**, `25-evidence/tv-boot-1080p.png` |
| CPU at idle | 1080p60: **4 %** of 8 cores |
| DRM card index | **card1** (UEFI's GOP framebuffer becomes `simpledrm` card0 first, then `tegra` takes minor 1); card0 when the TV is off. Nothing broke (Hyprland, SDDM); `check_l4_autoload.sh` assumed card0 and is fixed (globs) |
| ELD | `/proc/asound/card0/eld#5.0`: **eld_valid 1**, `LG TV SSCR2`, HDMI, CEA-861D; the other three pins 0 (after a late plug without a modeset the ELD stayed 0, also after `detect` and a DPMS cycle) |
| PipeWire | five sinks: `Built-in Audio HDMI / DisplayPort 3 Output [LG TV SSCR2]` (`alsa_output.platform-3510000.hda.HiFi__HDMI3__sink`), three unnamed HDMI sinks, the stereo fallback (still the default sink, volume 0.40) |
| test tone | `pw-play --target ...HDMI3__sink` (440 Hz, 5 s, volume 0.3) exit 0, ALSA stream `pcm8p` **RUNNING**; `aplay -D plughw:0,3/7/8/9` each ran in real time (3.2 s for a 3 s file) |
| validation | `run_on_board.sh --profile mainline-l4` (`*mainline-l4-tv-boot.*`): **109 pass, 0 fail, 12 warn, 1 skip**; BOOT-02 PASS (DEFAULT L4), DISP-03/04/06 PASS, **AUD-02 PASS** (valid ELD), OMA-09 PASS |
| autoload | `l4_cycle.sh` flagged AL06/AL10 only because of the card0 assumption; `l4-tv-autoload.tsv` 0 FAIL after the fix |

**Needs a person:** whether the tone is *audible* cannot be measured (no loopback). Everything measurable says yes (valid ELD, TV sink, stream running). Listen with `pw-play --target alsa_output.platform-3510000.hda.HiFi__HDMI3__sink /tmp/tv-tone.wav` (or pick the LG sink in the Omarchy audio panel, Super+Ctrl+A); the **default sink is still the unnamed stereo fallback**, so desktop sound does not go to the TV until the user selects it.

### 11.3 4K

3840x2160@60 and @30 applied through `monitors.lua` + `hyprctl reload` (temporary, restored): both reported as the active mode, **idle CPU 3 %**, screenshot 3840x2160 with 44 168 unique colours. Report 10's 96 % of all cores was measured under animation/wallpaper load; the idle desktop does not show it. Interactive load at 4K was **not** measured, so 1080p60 stays the managed default (a person can try `--monitor-mode 3840x2160@30`).

### 11.4 Label decision: **keep `video=HDMI-A-1:e`, label untouched**

With the force kept, the EDID was read at boot with the TV present (256 bytes, native modes) and the desktop also exists with the TV off (earlier boots: 1024x768, edid 0). Dropping the force would lose the TV-off desktop and gives no gain. No label change, so `kernel.cmdline_expect` and fixtures are unchanged. Hotplug: not tested (no physical replug asked). The only known gap is a TV plugged in **after** boot: run `echo detect | sudo tee /sys/class/drm/card*-HDMI-A-1/status`, then `hyprctl reload` (and the ELD may stay invalid until a modeset). A udev/systemd trigger was not added: the forced connector produces no hotplug event, so there is nothing robust to hook.
