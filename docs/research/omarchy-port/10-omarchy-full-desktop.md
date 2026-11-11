# 10 - Full Omarchy (Hyprland) on the AGX Xavier: mainline kernel, software rendering

Date: 2026-11-11. Author: OmarchyDesktop (no access to the board; commands ran on build-host in Arch Linux ARM aarch64 containers under qemu-user, plus public reads).
Markers: **[VERIFIED]** I ran it or read the primary source this session (command or URL given); **[INFERENCE]** my deduction, not observed; **[BOARD]** can only be settled on the Xavier.
Companion deliverable: `xavier_os/packages/omarchy-desktop/` (PKGBUILD, patches 0001-0010 over Omarchy v4.5.0, `test/`, `README.md`). Corrects and extends `04-display-and-desktop.md` §1.3-§1.4, `09-mainline-track.md` §4.

## 0. Verdict

Full Omarchy (Hyprland, Quickshell shell, SDDM, uwsm, the 560 `omarchy-*` commands) is **buildable and installable** on Arch Linux ARM aarch64 for the Xavier today, as software rendering on the CPU. It needs **Hyprland 0.57 or newer**, which Omarchy's stable repository does not carry. Whether it is *pleasant* on 8 Carmel cores is **[BOARD]**: nothing here measured a frame.

Four things in `04` and the first draft of the plan change:

1. `tegra-drm` has a render node. v7.3 `drivers/gpu/drm/tegra/drm.c` sets `DRIVER_MODESET|GEM|ATOMIC|RENDER|SYNCOBJ` and `.dumb_create` [VERIFIED, source]. Aquamarine and Hyprland then run with a DRM device and Mesa's `kms_swrast`/llvmpipe; no aquamarine-swrender patches are needed. (`09` §4 reaches the same conclusion.)
2. **Hyprland 0.56.2 is the wrong version.** It decides "software renderer" from the DRM driver *name*; `tegra` is not in its list, so it keeps the GPU synchronisation path that llvmpipe cannot satisfy (tearing and incomplete frames, as on Apple's `simpledrm`). Hyprland 0.57.0 asks the GL renderer instead (hyprwm/Hyprland#16343, merged 2026-09-27, <https://github.com/hyprwm/Hyprland/pull/16343>) [VERIFIED, PR text; the effect on tegra-drm is **[BOARD]**].
3. Omarchy's stable repository ships 0.56.2-7. Taking 0.57 needs a **repository-order change**, found by test (§3): Omarchy's stable repository and Arch Linux ARM's current state cannot be mixed. Patch 0009 gives the Jetson templates that list Arch Linux ARM first.
4. Omarchy 4.5 already ships a remote desktop for exactly this, `gliff` (Hyprland on both ends, over SSH, with a CPU H.264 tier), so the "headless-first, wayvnc" plan of `04` is now the second path (§6).

## 1. Method and dates

Every availability statement below comes from the repository databases, fetched 2026-11-11 about 16:17-16:55 UTC:

- Arch Linux ARM: `http://mirror.archlinuxarm.org/aarch64/{core,extra,alarm,aur}/*.db` (core 313, extra 13176, alarm 75, aur 12 packages).
- Omarchy: `https://pkgs.omarchy.org/{stable,edge}/aarch64/omarchy.db` (stable 219, edge 306).
- Omarchy's own mirrors of Arch Linux ARM, `https://arm-stable-mirror.omarchy.org/aarch64/extra/extra.db` (12992 packages) and `https://arm-mirror.omarchy.org/aarch64/extra/extra.db` (13176).
- The package list is what the patched tree prints: `omarchy-pkg-defaults aarch64-jetson` = **165 names** (x86_64: 162, plain aarch64: 164).
- Resolution runs: `pacman -Sp` and `pacman -U` inside `xavier-omarchy-clean` (Arch Linux ARM base pinned by digest, `linux/arm64` under qemu-user on build-host). Logs: `xavier_os/packages/omarchy-desktop/test/evidence/`.

## 2. Package availability

### 2.1 The 165-name Jetson list (+ the package's own depends = 181 names)

| Source (Jetson repository order) | Names | Notes |
|---|---|---|
| core | 14 | |
| extra | 132 | includes `hyprland` 0.57.2-1, `waybar`, `uwsm`, `sddm`, `mesa`, `wayvnc`, `chromium`, `firefox`, `alacritty`, `kitty`, `foot`, `tailscale`, `wf-recorder` |
| Omarchy stable, only there | 34 | `gliff`, `herdr`, `ttfx`, `owe`, `omarchy-nvim`, `omarchy-keyring`, `omarchy-speedtest`, `mise-bin`, `omasnap`, `localsend`, `obsidian`, `pinta`, `yay`, `ufw-docker`, `qemu-user-static-binfmt`, `dotnet-runtime` (as `dotnet-runtime-bin`), `omarchy-power-profiles-daemon`, ... |
| Names in both Omarchy and Arch Linux ARM | 3 | `aquamarine`, `hyprland`, `quickshell` (+ `hyprpm`, `cuda`, `nvidia-*` outside the list) |
| not in any repository | 1 | `omarchy-jetson-platform`: ours (`xavier_os/packages/omarchy/`) |

Query: names from `omarchy-pkg-defaults aarch64-jetson` and the `depends` of `omarchy-desktop`, first match across `core, extra, alarm, omarchy-stable`, resolving `%PROVIDES%` [VERIFIED, `/tmp` script over the `.db` files above].

### 2.2 Key versions (2026-11-11)

| Package | Arch Linux ARM `extra` | Omarchy stable / edge |
|---|---|---|
| hyprland | **0.57.2-1** (2026-11-09) | 0.56.2-7 / 0.57.1-2 |
| aquamarine | 0.16.0-1 (`libaquamarine.so=15`) | 0.15.1-1.3 (`=14`) / 0.16.0-1.1 |
| quickshell | 0.3.2-1 | **0.3.2.r7.g2b4501a-1** (master past 0.3.2; omacom/omarchy-pkgs#1208) |
| hypridle / hyprlock / hyprsunset | 0.1.8-2 / 0.9.7-2 / 0.4.0-3 (not in the base list: v4.5.0 locks and idles in its Quickshell shell) | |
| mesa, vulkan-swrast | 1:26.2.6-1 | |
| waybar, sddm, uwsm, xdg-desktop-portal-hyprland | 0.16.0-1, 0.21.0-7, 0.27.2-1, 1.5.0-1 | |
| wayvnc / freerdp / krdp | 0.10.2-1 / 2:3.32.2-1 / 6.8.2-1 | |
| gliff | | 0.4.2-1 (stable) |
| neovim | 0.12.6-1 (no `nvim` provide) | |

### 2.3 Not available on aarch64

`nvim` and `vi` (Omarchy builds `vi` for x86_64 only), `hyprland-qtutils`, `wayvncctl`, `wlvncc`, `xrdp`, `nomachine`, `rustdesk-bin`, `spotify`, `elephant`, `libva-mesa-driver`, `tigervnc-viewer` [VERIFIED, same queries]. The first two sit in the base list; patch 0006 lets a platform name such packages in `install/omarchy-<platform>-excluded.packages` (with the reason beside each), and adds `neovim` and `wf-recorder` for the Jetson. `omarchy-hyprland-titlebars` is excluded too: it depends on exactly `hyprland=0.56.2`.

Whether all 164 resolvable names plus the package's depends install in one transaction under the order of §3 is what `install-test.sh` checks (dry run of the whole list); §9a says what has run.

## 3. Repository order: a finding that changes the plan

Stock `pacman.conf` for aarch64 lists `[omarchy]` first, then Omarchy's mirror of Arch Linux ARM. The *stable* channel's mirror is an older snapshot: 2709 of 13176 `extra` packages differ from today's Arch Linux ARM (hyprland 0.56.2-4, aquamarine 0.15.1, mesa 26.2.5); the *edge* mirror is identical to Arch Linux ARM [VERIFIED, db diff]. Omarchy's repository is built to pair with its snapshot.

Mixing Omarchy-stable first with the **current** Arch Linux ARM state, which is what installing hyprland>=0.57 needs, fails at resolution (`t1a-omarchy-first-FAILED.log`): `libaquamarine.so=15-64` (needed by `hyprtoolkit`, `hyprland` 0.57) is not provided by Omarchy's aquamarine 0.15.1, which shadows Arch Linux ARM's; Omarchy's hyprland needs `libhyprgraphics.so=4-64`, Arch Linux ARM has `=5`. [VERIFIED]

Options considered:

| Option | Hyprland | Cost |
|---|---|---|
| A. Stock stable channel | 0.56.2 | No #16343: CPU-render sync fallback missing on tegra-drm [BOARD]. Smallest delta. |
| B. **Arch Linux ARM first (current mirror), Omarchy last** (patch 0009) | 0.57.2 | The Jetson follows Arch Linux ARM's rolling state for the Hyprland stack and Qt; Omarchy supplies the other 34 names. `quickshell>=0.3.2.r7` keeps Omarchy's build. |
| C. Edge channel | 0.57.1 | Edge installs `omarchy-dev`/`omarchy-settings-dev`, which `conflicts` with a replacement package [INFERENCE]; larger moving surface. |

B is implemented. Falling back to A means shipping the stock `default/pacman/aarch64` templates for the Jetson and dropping the versioned depends.

## 4. Hyprland software-rendering profile

**Path.** mainline `tegra-drm` card + render node → Aquamarine opens the node (`reopenDRMNode` falls back to the primary node when there is none, aquamarine v0.16.0) → GBM → Mesa: `kms_swrast_dri.so`, `tegra_dri.so` (the kmsro wrapper) and `swrast_dri.so` all resolve to `libdril_dri.so` in Mesa 26.2.6 for aarch64, with llvmpipe and softpipe in `libgallium` [VERIFIED, file listing in the container]. A DRM device is required even for headless sessions (no DRM node: "no allocator"; **[INFERENCE]**, not reproduced here: the container has no DRM and I may not `modprobe` on build-host).

**What Omarchy does.** v4.5.0 has only `vm-no-animations.sh`. The runtime probe landed on `quattro` after the tag (commit `cfd8106f`, PR #17035, 2026-11-04): `omarchy-hw-software-rendering` asks Mesa through EGL/GBM, `omarchy-hyprland-software-rendering` marks the session and reloads, `default/hypr/software-rendering.lua` turns animations, blur and shadows off. Patch 0005 is that commit, unmodified, on v4.5.0.

**Our defaults (patch 0007).** `install/user/hardware/jetson-software-rendering.sh` runs on a Jetson only and places the `no-animations` and `window-opaque` toggles and the `screensaver-off` flag at install time, so the first session needs no reload. Opaque windows matter more than usual: tegra GEM mmaps are write-combined (`drivers/gpu/drm/tegra/gem.c`, `pgprot_writecombine`), and llvmpipe blending *reads* the destination [INFERENCE: reads from WC memory are slow; measure on the board].

**Config validated** [VERIFIED, `test/evidence/t3-hyprland-config.log`]: `Hyprland --verify-config` on Hyprland 0.57.2-1 returns `config ok` for Omarchy's Lua config (all modules, the user layer, the toggles, and in a session flagged software-rendering); it rejects a broken file (exit 1). One module, `autostart`, cannot be loaded by the verifier (segfault; a minimal config and every other module load fine) [INFERENCE: it needs a live compositor].

**Quickshell.** Omarchy v4.5.0's shell is 138 QML files, about 9 using `ShaderEffect`/`MultiEffect`/`layer.enabled`. Quickshell renders through Qt's scene graph: with no GPU driver Qt uses its software or llvmpipe path [INFERENCE]. `QT_QUICK_BACKEND=software` is the fallback to test on the board.

**Fallbacks** if Hyprland refuses to start: `AQ_DRM_DEVICES=/dev/dri/card0`, `AQ_NO_MODIFIERS=1`, `LP_NUM_THREADS=<n>` to leave cores for CUDA. Terminal: foot (Omarchy's default, CPU-rendered), not ghostty (OpenGL). Screen capture: `omarchy-capture-screenrecording` falls back to `wf-recorder` (patch 0006 installs it); `gpu-screen-recorder` stays installed (the Apple precedent).

## 5. Scripts that assume NVIDIA, Intel or AMD

| Script | Assumption | On the Xavier |
|---|---|---|
| `install/hardware/nvidia.sh` | `lspci | grep -qi nvidia`, then DKMS driver + mkinitcpio hooks | **Misfires**: lspci prints "NVIDIA Corporation" for the Tegra194 PCIe root ports [INFERENCE: pciutils on the board]; both detectors read GPU class `0x03*` and say no, so it ends with "No compatible driver". Patch 0010 adds the Jetson branch (N1x precedent). |
| `install/hardware/vulkan.sh`, `intel/*.sh` | `lspci` VGA vendor match | No-op |
| `omarchy-hw-nvidia*`, `default/hypr/nvidia.lua` | PCI vendor 10de + class 0x03 | False on Jetson (GV11B is a platform device) |
| `omarchy-install-video-decode` | Snapdragon V4L2 | Not run; no hardware decode on mainline Xavier |
| `gpu-screen-recorder`, ttfx screensaver at 120 fps | GPU | Kept; the toggle in 0007 sets `screensaver-off` |
| `omarchy-powerprofiles-*` | `power-profiles-daemon` | The Jetson has nvpmodel, not ACPI profiles: preset does not enable it |
| 11 of 218 migrations | lspci/nvidia/intel | PCI-gated; no-ops |

The `aarch64-jetson` platform (patch 0001, omarchy-lite's) already supplies the detector (`omarchy-hw-aarch64-jetson`, device-tree compatible `nvidia,tegra194`), package list and boot hooks. The desktop edition adds 0005-0010 (table in `README.md`).

## 6. Remote and headless access

1. **gliff** (Omarchy base list, aarch64 0.4.2-1) [VERIFIED, DB + <https://github.com/omacom/gliff/blob/main/docs/hardware-quirks.md>]: Hyprland-to-Hyprland over SSH; `--headless` private screens; a CPU OpenH264 tier; `--capture shm` for KMS-only or no-render-node cases (Hyper-V, QEMU). Its docs record Hyprland 0.56.2 on llvmpipe working. Needs Hyprland on the client.
2. **`omarchy-remote-vnc`** (package-local; wayvnc 0.10.2): creates a headless output when no monitor is attached (the recipe of omacom/omarchy discussion #1284, via `hyprctl output create headless` and `hyprctl eval 'hl.monitor{...}'`, because `hyprctl keyword` is rejected under the Lua config) and serves it on a **private unix socket** in `XDG_RUNTIME_DIR`: reach it with `ssh -L 5900:/run/user/$UID/omarchy-vnc.sock`. TCP needs `setup-tcp` (TLS + password). wayvnc's unix-socket address is in its man page [VERIFIED]. Its logic is tested against stand-in `hyprctl`/`wayvnc` in `install-test.sh`; against a real Hyprland: **[BOARD]**.
3. **Sway pixman + wayvnc** (no DRM): the fallback if Hyprland cannot start (`test/container/t4-wayvnc-sway.sh`) [VERIFIED, `test/evidence/t4-wayvnc-sway.log`]: wayvnc 0.10.2 on Sway 1.12 headless/pixman listened on a unix socket in `XDG_RUNTIME_DIR` (the directory is 0700) and a bare RFB client completed the handshake (security type None), got ServerInit 1280x720 and one raw 3.6 MB framebuffer update. This proves wayvnc and the socket, not Hyprland.
4. SDDM autologin for a monitor-less machine: `/usr/share/omarchy/jetson/sddm-autologin.conf.example`; image builder installs it.

## 7. llvmpipe expectations (no measurement exists)

Known figures: a patched Aquamarine sustained 58-60 fps for a trivial `wl_shm` client on 4 x86 vCPUs (<https://github.com/timsonner/aquamarine-swrender>, via `04` §3); a Hyper-V guest with `vgem` got 3-13 fps (<https://github.com/hyprwm/aquamarine/issues/351>). Carmel is about a low-power x86 core (`04` §3, Phoronix 2019). [INFERENCE]: a 1080p ARGB frame is 8.3 MB; an idle or terminal-only desktop is damage-driven and cheap; full-frame animation, blur, video or a maximised webview costs several cores; CUDA/llama.cpp shares the same 8 cores and LPDDR4x, so cap llvmpipe with `LP_NUM_THREADS`. Targets for the board: idle < 5 % of one core, a typing terminal < 25 %, 1080p scroll in Chromium >= 30 fps, llama-bench tg128 within 10 % of 9.07 tok/s with the session idle.

## 8. Upstreaming plan

| Patch | Upstream? |
|---|---|
| 0005 software-rendering probe | already upstream (quattro, #17035); we carry it until the next release |
| 0001-0004 (aarch64-jetson, edition, guards, lite name) | PR series to omacom/omarchy when the platform has a measured board run |
| 0006 platform excluded lists | yes: generic, tested, `AGENTS.md` wants the reason beside the skip |
| 0007 Jetson session defaults | yes after 0001 (VM precedent) |
| 0008 package name | no: ours |
| 0009 repository order | discuss: it is a Jetson policy until stable carries Hyprland 0.57 |
| 0010 `nvidia.sh` Jetson branch | yes: N1x precedent |

Base: v4.5.0 (ac2690c); `quattro` is 460 commits ahead and 136 behind v4.5.0 (2026-11-11), so every patch is re-checked there before a PR.

## 9. Untested until run on the board

- tegra-drm KMS on the Xavier (HDMI/DP; the colour bug of `04`), card/render node presence, GBM allocation via `kms_swrast`, `DRM_IOCTL_MODE_CREATE_DUMB` denial on the render node (the QEMU case in gliff's docs).
- Hyprland 0.57.2 starting at all, the CPU-render detection, tearing, the write-combine blending cost, hardware cursor plane.
- Quickshell on llvmpipe; the SDDM Wayland greeter; theme intro videos (not packaged); owe/mpv wallpaper cost.
- Audio (`snd-hda-tegra`), nvpmodel mapping, bluetooth.
- Every frame-rate and CPU figure in §7.
- `omarchy update` and `omarchy-refresh-pacman` on the Jetson order (0009), channel switching.
- Real wayvnc against Hyprland; gliff against a macOS-less client.

## 9a. What the package is and what ran

`omarchy-desktop-0.1.0-1-aarch64.pkg.tar.xz` built with `makepkg --nodeps` in the ALARM builder container on build-host (82,492,520 bytes; patches 0001-0010 applied cleanly to the v4.5.0 archive; sources pinned by sha256 in the PKGBUILD; `omarchy-desktop.SRCINFO` beside it). Design points worth knowing:

- It `provides` `omarchy=4.5.0` and `omarchy-settings=4.5.0` and `conflicts` with the upstream pair and with `omarchy-lite`, so upstream's libalpm hooks (`Depends = omarchy`) keep their meaning; the four hooks are rewritten at package time to name `omarchy-desktop`.
- It ships every `omarchy-*` command, including the temporary passwordless-sudo helpers, together with the hook and boot-time `tmpfiles` rule that revoke the grants, and a scriptlet adapted from omarchy-pkgs' `omarchy-settings.install` for that lifecycle and the `/etc` files other packages own (`os-release`, `faillock`, `nsswitch`, `.bashrc`). It masks `NetworkManager-wait-online`.
- It leaves out Limine, mkinitcpio and plymouth payloads (the boot chain is L4TLauncher + extlinux, owned by `omarchy-jetson-platform`), the zswap rule (zram is configured instead) and the I/O-scheduler and USB-autosuspend rules. `/etc/docker/daemon.json` is reference only because the NVIDIA container runtime owns it. Theme intro videos (`omarchy-themes-intros`, 94 MB of video that mpv would decode on the CPU) are optional.
- The SDDM Wayland session file goes to `/usr/share/wayland-sessions/` rather than upstream's `/usr/local/share/`, which is not a package path.
- Services come from a preset (`80-omarchy-desktop.preset`); pacman never applies presets, so the image builder must run `systemctl preset-all`. `systemd-oomd` is enabled there and needs `CONFIG_PSI=y` in the mainline kernel config; power-profiles-daemon is deliberately not.

Checks that ran and passed [VERIFIED, `xavier_os/packages/omarchy-desktop/test/evidence/`]:

| Check | Result |
|---|---|
| `Hyprland --verify-config` (0.57.2-1), Omarchy Lua config, plain / Jetson toggles / flagged session | `config ok`, a broken file exits 1 (`t3-hyprland-config.log`) |
| wayvnc 0.10.2 on Sway headless+pixman, unix-socket listener, RFB handshake and first update | pass (`t4-wayvnc-sway.log`) |
| Resolution with Omarchy-stable first against current Arch Linux ARM | **fails**, the finding of §3 (`t1a-omarchy-first-FAILED.log`, `t1b-baseline-first.log`) |
| `quickshell>=0.3.2.r7` resolves to Omarchy's build under the Jetson order | `omarchy/quickshell-0.3.2.r7.g2b4501a-1` (`t1b-baseline-first.log`; this run was Omarchy-first, where it also resolves) |
| `omarchy-pkg-defaults aarch64-jetson` | 165 names, none of `nvim`, `vi`, `omarchy-hyprland-titlebars`; `neovim` and `wf-recorder` present |
| shellcheck on `omarchy-remote-vnc` (workstation) | clean |
| New test `package-name-test.sh` and the extended `nvidia-install-packages-test.sh` (workstation, bash 5) | pass |

The upstream `test/shell.d` suite on the patched tree and `install-test.sh` (installation with real dependency resolution, `pacman -Qkk`, hooks, units, preset, the dry run of the 165-name list under the Jetson order, `omarchy-remote-vnc` against stand-ins) are scripted in `test/run-validation.sh`; the state of that run is in the final report that accompanies this file, not here, because it was still executing when this report was written.

## 10. Next steps

1. Build `omarchy-desktop` into the image repo, install on the `arch-mainline` label of `09`, run `omarchy-remote-vnc status`.
2. Board experiments: §9, with the llama-bench baseline.
3. Open PRs 0006/0007/0010 against omacom/omarchy; track Omarchy stable's Hyprland bump (then 0009 can go).
