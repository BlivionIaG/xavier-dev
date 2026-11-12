# 18. Omarchy on the NVMe Arch (L2 entry), 2026-11-12

Owner: OmarchyInstall. Inputs: reports 10 (full desktop), 15 (E2a display), 17 §11 (NVMe migration), ADR 0008-0011.

## Verdict

**Omarchy 4.5.0 (package `omarchy-desktop` 0.1.0-3, Hyprland 0.57.2) is installed on the NVMe Arch and runs on the TV.** Pick boot menu digit **3** (`arch-mainline-L2`); about a minute after the kernel starts, SDDM logs `user` straight into the Omarchy session on the LG TV (HDMI-A-1, **1920x1080@60**, see "4K" below): wallpaper, top bar, dock, notifications, Tokyo Night theme. Everything renders on the CPU (llvmpipe, no GPU acceleration exists on the mainline kernel). The default entry `primary` (stock kernel, CUDA, llama.cpp) never starts the display manager.

Verified: manual start over ssh (Hyprland, Quickshell shell, two terminals, btop, `grim` screenshots) and then two L2 boots from the NVMe root, the second one with SDDM autologin and no manual step. Evidence: `18-evidence/` (hyprctl output, journal excerpts, screenshot statistics, a downscaled screenshot of each stage).

Not verified (stated, not hidden): the full `remove` → `install` from-scratch cycle (the remove script was only dry-run); `omarchy-remote-vnc`/wayvnc (service not enabled, only the container test); Chromium and any GL client other than Quickshell and the Hyprland-internal ones; keyboard and mouse (the only input device on the board is `gpio-keys`); the rescue entry (menu digit 1) was **not booted** in this run; 4K as a daily mode.

## What was installed and how to remove it

`xavier_os/scripts/omarchy/` (all idempotent, `--dry-run`, header comment lists every mutation):

| Script | Purpose |
|---|---|
| `install_omarchy_desktop.sh` | preflight, snapshot, repo config, local repo, keyring, packages, overlay, user layer, record, `/boot` digest guard |
| `remove_omarchy_desktop.sh` | undo: packages added since the snapshot (`pacman -Rn`), overlay files, keys, `[omarchy]` block, local-repo entries, sysusers users, the four `/etc` files the scriptlet replaced; `--purge-user-layer` MOVES (never deletes) new `$HOME` paths into `~/omarchy-removed-<ts>/` |
| `run_hyprland_manual.sh` | start/stop/status of the session by hand over ssh on tty1 (transient `xavier-hyprland-manual.service`; stops `getty@tty1` for the duration and brings it back) |
| `capture_desktop_evidence.sh` | non-visual evidence: hyprctl, grim + pixel stats, load, temps, EMC, journals |
| `lock_omarchy_desktop.sh` | writes `xavier_os/lock/omarchy-desktop-pkglist.txt` |

Run on the board as root: `sudo bash install_omarchy_desktop.sh --pkg-dir <dir with omarchy-desktop-*.pkg.tar.xz and omarchy-jetson-platform-*.pkg.tar.xz> --autostart l2` (options: `--user`, `--monitor-mode`, `--sync yes|no`, `--no-user-layer`, `--dry-run`). Packages are built on build-host by `xavier_os/packages/omarchy-desktop/test/container/build.sh` (this run: 0.1.0-3, sha256 `a55ae283...cbf`, kept in `~/xavier-build/OmarchyInstall/out/` on build-host).

Result of the real install on the NVMe root (`primary`, first transaction before reboot): 903 packages installed (649 new relative to the pre-install list), from core 186, extra 658, omarchy 37, xavier-os 22 (`xavier_os/lock/omarchy-desktop-pkglist.txt`, no "foreign" package). Download about 1.9 GiB, installed size about 5.1 GiB. No kernel, nvidia or cuda package was touched; `/boot` (extlinux.conf, Image, initrd, `/boot/omarchy`) has the same digest before and after every run (`b2e6ecc8...abc91ca`).

### Every board-side mutation outside pacman's file payloads

1. `/etc/pacman.conf`: marked block `# BEGIN xavier-omarchy` appending `[omarchy] Server = https://pkgs.omarchy.org/stable/$arch` LAST (Arch Linux ARM first, patch 0009 order); first run backed the file up to `/var/lib/xavier-omarchy/pacman.conf.pre-omarchy`.
2. `/var/lib/xavier-repo`: `omarchy-desktop` and `omarchy-jetson-platform` copied in and `repo-add`ed (`[xavier-os]`), so the platform package's guard hook accepts them.
3. pacman keyring: `omarchy-keyring` installed, `pacman-key --populate omarchy` (two keys, removed again by the remove script).
4. `/etc/systemd/system-preset/00-xavier-omarchy.preset`: keeps `preset-all` from enabling NetworkManager, ufw, linux-modules-cleanup, power-profiles-daemon, docker.socket, cups, avahi, oomd.
5. `/etc/systemd/system/sddm.service.d/10-xavier-mainline.conf`: `ConditionKernelVersion=*xavier*` (SDDM only on the mainline kernel).
6. `/etc/xdg/uwsm/env.d/50-xavier-jetson`: `MESA_LOADER_DRIVER_OVERRIDE=kms_swrast` on `*xavier*` kernels.
7. `/etc/sddm.conf.d/20-xavier-greeter.conf`: the same variable for the greeter compositor.
8. `/etc/sddm.conf.d/20-xavier-autologin.conf` (only `--autostart l2`): `User=user`, `Session=omarchy`.
9. `systemctl enable sddm.service` (only `--autostart l2`, symlink `display-manager.service`); `systemctl mask linux-modules-cleanup.service`.
10. `$HOME` of `user`: `/etc/skel` seeded no-clobber; the empty `~/.bashrc` replaced by Omarchy's; `omarchy-provision-user --first-install` (Tokyo Night theme, Hyprland Lua config, the Jetson toggles: no animations, opaque windows, screensaver off); a marked block at the end of `~/.config/hypr/monitors.lua` for `--monitor-mode` (default `1920x1080@60`; `preferred` removes it). The remove script strips none of this unless `--purge-user-layer`.
11. State and log: `/var/lib/xavier-omarchy/` (pre-pacman-Q.txt, pre-pkglist.txt, pacman.conf.pre-omarchy, pre-etc/, pre-passwd.txt, pre-group.txt, pre-home.txt on a fresh run, files.manifest, installed.env, pkglist-after.txt, boot.sha256), `/var/log/xavier-omarchy-install.log`.
12. Side effects of the packages themselves that the scripts do not control: sysusers users and groups (`sddm`, `avahi`, `cups`, `polkitd`, `rtkit`, ...), `/etc/os-release` (`ID=omarchy`, `ID_LIKE=arch`), `/etc/nsswitch.conf`, `/etc/security/faillock.conf`, `/etc/sysctl.d/90-omarchy-*.conf` (BBR, arp_ignore, swappiness), a zram generator drop-in.

NOT done: no `nvpmodel`, no `jetson_clocks` (`MODE_15W_DESKTOP` unchanged), no UEFI variable, no partition, no bootloader; upstream's `install/config/*` and `install/login/*` system scripts (sshd, firewall, docker, snapper, locale) are skipped on purpose; NetworkManager stays disabled (systemd-networkd owns `eth0` and the MAC-pinned lease `.145`).

### Reproducibility checks that were run

- Second run of the install script, `--sync no`: **0 mutating lines** (`wrote`, `repo-add`, `upgrading`, `installing`, `Created symlink`), `pacman -Q | sort` hash identical to `pkglist-after.txt`, `files.manifest` identical, `/boot` digest unchanged (`18-evidence/install-idem.out`).
- Upgrade path: omarchy-desktop 0.1.0-1 → 0.1.0-3 by re-running the script with the new `--pkg-dir` and `--sync yes` (only that one package changed).
- Not run: remove → install from scratch (see Verdict). The first install used the first version of the script (it lacked the `pre-home.txt` snapshot, so `--purge-user-layer` falls back to "newer than the pre-install snapshot", never touching `.ssh`, `.gnupg`, `.bash_history`, `.nv`, `migrate`).

## What had to be fixed (all in the repo)

| # | Finding | Fix |
|---|---|---|
| 1 | The 165-name Jetson package list resolves `quickshell` to Arch Linux ARM's 0.3.2-1, so `omarchy-desktop`'s `quickshell>=0.3.2.r7` cannot be met | the script pins `omarchy/quickshell` in the transaction |
| 2 | `omarchy-remote-vnc` built its `wayvnc`/`grim` arguments before detecting a physical monitor, so with a TV attached it captured the nonexistent `VNC-1` (found by the container test, 42/43) | args built after the output is chosen; PKGBUILD pkgrel 2 |
| 3 | Two container-test defects: test 1 treated locally installed names as repo names, test 2 failed on `/tmp/stub.log` (`protected_regular`) | `install-test.sh` fixed; the evidence log in the repo was truncated, re-run into `~/xavier-build/OmarchyInstall/install-test*.log` |
| 4 | Hyprland aborts on the tegra-drm device: Mesa's EGL picks the `tegra` gallium driver, which has no GPU ("DRI2: failed to create screen") | `MESA_LOADER_DRIVER_OVERRIDE=kms_swrast` through uwsm `env.d` (llvmpipe into KMS dumb buffers) |
| 5 | With that override Quickshell crash-loops: its clients get the render node and `kms_swrast` cannot create dumb buffers there (`DRM_IOCTL_MODE_CREATE_DUMB failed: Permission denied`). `LIBGL_ALWAYS_SOFTWARE=1` fixes clients but breaks Hyprland itself (Mesa then lists only the software EGL device: "no matching devices found") | patch 0011 (pkgrel 3): on `aarch64-jetson`, `hl.env("LIBGL_ALWAYS_SOFTWARE", "1")` at `hyprland.start`, registered before autostart so Hyprland's own renderer exists and its children get the variable |
| 6 | omarchy's update guard blocks `pacman -Syu` once omarchy-desktop is installed | the script sets `OMARCHY_ALLOW_DIRECT_PACMAN=1` for its own transactions |
| 7 | `linux-modules-cleanup.service` (pulled in by `kernel-modules-hook`) deletes `/usr/lib/modules/<kernel>` trees the running kernel does not own, i.e. the other kernel's modules | masked by the script; preset keeps it off |
| 8 | A transient session unit on tty1 dies at once: `getty@tty1` is hung up by the session's tty takeover and then hangs the session up | `run_hyprland_manual.sh` stops the getty and restarts it in `ExecStopPost` |
| 9 | After `repo-add` the board's own copy of the `[xavier-os]` db is stale, so `--sync no` skipped the upgrade ("nothing to do") | the script refreshes the databases whenever it changed the local repo |
| 10 | `/etc/os-release` becomes `ID=omarchy` (`ID_LIKE=arch`): `xavier_os/scripts/migrate/verify_nvme_arch.sh` line 74 accepts only `ID=arch|archarm` and would report "not an Arch system" (same for any validate check that reads `ID`) | **not changed here (another agent's file); needs `ID_LIKE=arch` accepted** |

Upstream-PR candidates: #5 (software renderer env on a KMS-only device: Hyprland/aquamarine could select the software EGL device without a DRM node), #2 (not upstream: our patch), `omarchy-version-channel` on the Jetson mirror (prints `edge / stable`, or `unknown / stable` with the board's Arch Linux ARM mirror: cosmetic).

The upstream shell tests run during `build.sh` (non-blocking) still show four failures, not analysed: `pacman-templates` ("aarch64-jetson stable: omarchy-version-channel names it": the Jetson mirror is classified `edge`), `platform-packages` ("aarch64-apple leaves out aarch64-jetson's wf-recorder"), `hyprland-software-rendering` ("required command is available: lua": no `lua` in the builder image), `region-pacman` ("incomplete profile fails on the missing fragment"). None of them affects the board.

## Evidence (all in `18-evidence/`)

- Boot of L2 from the NVMe root: `Omarchy 6.18.63-xavier1 (ttyTCU0)` on the serial console, `eth0` 192.0.2.11, `xavier-emc-pin` "EMC pinned at 1331200000 Hz", `/dev/dri/card1` + `renderD128`, HDMI-A-1 connected, `systemctl is-system-running` = running, 0 failed units (both boots), 8 cores online.
- `hyprctl version`: Hyprland 0.57.2 (aquamarine 0.16.0); renderer line `llvmpipe (LLVM 23.1.4, 128 bits)`; `omarchy-hyprland-software-rendering` logged "Hyprland renders on the CPU ... animations, blur and shadows are off".
- `hyprctl monitors`: `HDMI-A-1`, LG TV SSCR2 (4K preferred mode `3840x2160@60`, current mode as configured), scale 1, DPMS on, `XRGB8888`. `hyprctl layers`: `omarchy-background`, `omarchy-bar`, `omarchy-dock`, `omarchy-notifications` (pid of the shell).
- `grim` screenshot, autostart boot: 1920x1080, 460674 colours, mean 0.373, sd 0.202 (not a black frame). 4K screenshots earlier: 3840x2160, 754440 colours, mean 0.387, 8.5 MB PNG.
- Load, 10 s samples: **1080p@60, idle desktop: 3 % of all 8 cores** (Hyprland 2 % of one core), 46-50 °C, EMC still 1331.2 MHz. **3840x2160@60 with the same session: 96 % of all cores for minutes** (Hyprland 593 %, Quickshell 166 % of one core; load average 12), at an earlier 4K session 100 % of one core for Hyprland with btop and two terminals. 4K on llvmpipe is not usable as a daily mode, hence the `--monitor-mode` default `1920x1080@60` (the TV scales it).
- The first screenshot of a freshly started session is black except the bar: the 4K wallpaper takes about a minute to appear (`session-evidence-early-wallpaper-not-yet-loaded.txt`).
- Known log noise that is expected here: Quickshell "Network will not work. Could not find an available backend" (no NetworkManager, by design) and the "Setup Wi-Fi" notification, bluez missing, `owed` "shell not up yet" during startup, `mise WARN ... no versions found` (offline shims).

## Board state at the end, `primary` and CUDA

After the L2 autostart boot the board was rebooted with no menu key: DEFAULT `primary` (unchanged, `extlinux.conf` untouched) booted the NVMe Arch on `5.10.216-tegra`. SDDM is `inactive` there (the `ConditionKernelVersion` guard), `is-system-running` = running, 0 failed units, `nvpmodel -q` = `MODE_15W_DESKTOP` (never changed), slot A `RootfsStatusSlotA` = `00000000` (efivar `0700000000000000`), `nvbootctrl verify` exit 0, `nv-update-verifier` exit 0, `nvgpu`/`nvmap` loaded.

`sudo env LD_LIBRARY_PATH=<llama.cpp build-default>/bin LLAMA_BENCH=... bash ~/migrate/verify_nvme_arch.sh --cuda --bench /mnt/llm-models/Qwen3-8B-Q4_K_M.gguf` after the install: **33 pass, 1 fail**. `deviceQuery` PASS (CUDA 12.2, sm_72), **llama-bench Qwen3-8B Q4_K_M pp512 151.35 / tg128 9.07 tok/s**, within 5 % of the Phase C numbers (151.22 / 9.07), so Omarchy did not disturb CUDA or llama.cpp. The one failure is `FAIL not an Arch system`: the verifier's `ID=arch|archarm` check meets `ID=omarchy` (finding #10); nothing else is wrong.

The rescue entry (menu digit 1, `arch-usb`) was not booted in this run: **not tested**. The key root has no Omarchy (nothing was written to it).

## What is next

1. GPU acceleration does not exist on the mainline kernel (ADR 0008/0010): E3 is the out-of-tree `nvgpu` + CUDA on mainline; until then the desktop is CPU-rendered, so keep it at 1080p and keep `LP_NUM_THREADS` unset only while CUDA is not running on the same board.
2. Remote desktop: enable `omarchy-remote-vnc` and test the wayvnc handshake from build-host (a headless-like workflow); the vnc fix is in pkgrel 2+.
3. Run the remove → install cycle once on the NVMe root (or a clone) and diff `xavier_os/lock/omarchy-desktop-pkglist.txt`.
4. Plug in a keyboard and mouse and test input; Chromium on llvmpipe.
5. Teach `verify_nvme_arch.sh` and `xavier-validate` that `ID=omarchy` with `ID_LIKE=arch` is the Arch install now (finding #10).
