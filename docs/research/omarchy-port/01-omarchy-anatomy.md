# 01 - Omarchy anatomy, its aarch64 port, and what it takes to run an Omarchy-style OS on the AGX Xavier

Date: 2026-11-11. Author: PortOmarchyAnatomy (read-only research; no SSH to the board; no git).
Convention: **[VERIFIED]** = I fetched or parsed the source this session (URL or file path given). **[INFERENCE]** = reasoned, not observed.
"quattro @ 2026-11-11" means the `quattro` branch of `omacom/omarchy` as downloaded via the GitHub tarball API on 2026-11-11 (tip commit at the end of the session: `7a9a1e9309`, committed 2026-11-10 23:55 UTC). `omarchy-pkgs` tip `94a574face` (2026-11-11), `omarchy-iso` tip `4aebef1bab` (2026-11-10).
Board facts are from `AGENTS.md` section 0.0 and `docs/research/alternative-os.md`.

## 0. Verdict (read this first)

1. **Omarchy 4.x is Arch Linux ARM + one Omarchy package repo + one Omarchy kernel + a runtime of ~590 bash commands.** On aarch64 it is *not* a different distro: the aarch64 pacman config is `[omarchy]` (own repo) + ALARM's `[core]`, `[extra]`, `[alarm]` (mirrored over HTTPS at `arm-mirror.omarchy.org`) - no archboot, no Asahi base except on Apple Silicon ([`default/pacman/aarch64/pacman-stable.conf`](https://github.com/omacom/omarchy/blob/quattro/default/pacman/aarch64/pacman-stable.conf)). [VERIFIED]
2. **The headless half is portable today; the desktop half is not.** Of the 164 uncommented names in `install/omarchy-base.packages` (quattro @ 2026-11-11), every one resolves on aarch64 except `nvim`, `vi` (recipe exists, not in the aarch64 repo DB at probe time) - and `omarchy-x86_64-only.packages` is empty. About 50 are the dev/CLI set (all available; table 6.3). About 112 are desktop packages (81 ALARM + 31 Omarchy-built); they are also available, but their *use* on Xavier is blocked by the display/GPU stack, not by packaging (see `04-display-and-desktop.md`: GPU Hyprland on L4T 5.10 judged not feasible). The split is my own classification. [VERIFIED availability; verdict from sibling report]
3. **Nothing in Omarchy knows about Tegra/Jetson.** `omarchy-hw-platform` would call a Xavier plain `aarch64` (the device tree says `nvidia,tegra194`, which the detector ignores), the NVIDIA installer leaf (`install/hardware/nvidia.sh`) would no-op (it only knows PCIe GPUs of class 0x03 with device ID >= 0x1340), and the Limine+UKI boot chain cannot be the first-stage loader without touching the board's ESP/boot chain, which `AGENTS.md` section 6 forbids without an ADR. [VERIFIED code; Xavier behaviour INFERENCE]
4. **There is a clean extension point built for exactly this case**: a new platform name `aarch64-<family>` plus a boot package behind `omarchy-lifecycle-dispatch` (Apple Silicon is the worked example: `omarchy-mac-boot` + `omarchy-mac`). Registration is *code in the dispatcher*, so it needs a fork or an upstream PR. [VERIFIED: `docs/lifecycle-dispatch.md`]
5. **CUDA does not come with any of it.** Omarchy's `cuda` recipe and ALARM's `cuda` are both 13.4.x (SBSA installer); CUDA 13 removed offline compilation for sm_70/72/75-below, i.e. Volta/Xavier ([NVIDIA blog, 2025-08-04](https://developer.nvidia.com/blog/navigating-gpu-architecture-support-a-guide-for-nvidia-cuda-developers)). `nvidia-utils`/`nvidia-open-dkms` (615.78.08) are for PCIe GPUs; the open kernel modules support Turing and later only ([README](https://github.com/NVIDIA/open-gpu-kernel-modules/blob/main/README.md)). The Xavier GPU stack stays `nvgpu` + L4T userland + CUDA 12.2, which we package ourselves. [VERIFIED]
6. **Recommended product: "Omarchy-lite" = Omarchy's headless dev environment on an Arch Linux ARM userland, running on the unchanged L4T 5.10 kernel and unchanged NVIDIA boot chain**, booted through the existing extlinux path. Full Hyprland desktop: defer (blocked by display/GPU, not by Omarchy).
   Effort: 12-20 person-days for the Omarchy-side work, plus kernel/userland/CUDA packaging owned by the sibling reports (section 8).
7. **First experiment** (section 10): ALARM rootfs in a directory on the NVMe, `systemd-nspawn` with the Tegra libraries and `/dev/nvhost-*` bound in, install the Omarchy-lite package set, run `deviceQuery` and `llama-bench` against CUDA 12.2. No boot-chain change, fully reversible.

---

## 1. Findings: what Omarchy is

### 1.1 Provenance, activity, versions [VERIFIED]

| Item | Value | Source |
|---|---|---|
| Canonical repo | `omacom/omarchy` (the old `basecamp/omarchy` URL resolves to it) | `gh api repos/basecamp/omarchy` -> `full_name: omacom/omarchy` |
| Default branch | `quattro` (the v4 line). `master` still holds the legacy v3.8.5 `git clone ~/.local/share/omarchy && ./install.sh` layout. | `gh api repos/omacom/omarchy/branches`; `master/version` = `3.8.5`; `quattro/version` = `4.0.0.alpha` (package pin is `v4.5.0`) |
| Latest release | `v4.5.0`, published 2026-11-05 (`v4.5.0-rc3` 2026-11-02, `rc2` 2026-10-27) | `gh api repos/omacom/omarchy/releases` |
| Stars / forks | 46,744 / 6,028 (2026-11-11) | repo API |
| Last push | 2026-11-10 23:55 UTC | repo API |
| License | MIT | `LICENSE` |
| Installer | `omacom/omarchy-iso` (default branch `quattro`, last push 2026-11-10) | repo API |
| Package recipes | `omacom/omarchy-pkgs` (`master`, last push 2026-11-11), 286 recipe directories, published to `https://pkgs.omarchy.org/<channel>/<arch>` | repo API; `ls pkgbuilds` |
| Apple add-ons | `omacom/omarchy-mac-pkgs` (last push 2026-11-09), `omarchy-mac-installer` (2026-11-06), [asahi-alarm](https://github.com/asahi-alarm/asahi-alarm) (last push 2026-09-21) | repo APIs |
| Community derivatives | `sytelus/womarchy` (Omarchy on WSL2, pushed 2026-10-01), `henrysipp/omarchy-nix` (NixOS port, last push 2025-11-13 - stale), `aorumbayev/deckarchy` (Steam Deck, last push 2025-08-19) | repo APIs; [manual/49-omarchy-on.md](https://github.com/omacom/omarchy/blob/quattro/manual/49-omarchy-on.md) |

Cadence: release candidates days apart, 247 migration scripts, hundreds of branches. Anything we fork moves fast.

### 1.2 Layered architecture [VERIFIED]

| Layer | What it is | Where |
|---|---|---|
| L0 installer | archiso live image (GRUB on aarch64), Python orchestrator, a **pre-built btrfs root image** written to the target with `zstdcat \| dd`-style `omarchy-image-write`, Limine + UKI, LUKS | `omacom/omarchy-iso` README, `builder/build-root-image.sh` |
| L1 runtime | `omarchy` + `omarchy-settings` packages: `bin/` (590 files), `install/`, `config/`, `default/`, `themes/` (23), `migrations/` (247), `shell/` (139 QML files), `manual/`, `docs/` | [`docs/file-layout.md`](https://github.com/omacom/omarchy/blob/quattro/docs/file-layout.md) |
| L2 package repos | `[omarchy]` at `https://pkgs.omarchy.org/{edge,rc,stable}/{x86_64,aarch64}`; promoted edge -> rc -> stable; signed with key `40DFB630FF42BCFFB047046CF0134EE680CAC571` (`omarchy-keyring`) | `omarchy-pkgs/README.md`, `manual/48-security.md` |
| L3 base distro | Arch (x86_64) / **Arch Linux ARM** (aarch64) | `default/pacman/*` |
| L4 kernel | `linux-omarchy` (Arch kernel recipe + BORE/ADIOS schedulers + ~200 patches; 7.3 on aarch64), per-family extras | `omarchy-pkgs/pkgbuilds/linux-omarchy-aarch64` |
| L5 boot | Limine + UKI (mkinitcpio) + `limine-snapper-sync`; Apple uses m1n1 + U-Boot/GRUB from `omarchy-mac-boot` | `etc/limine-entry-tool.d/`, `docs/lifecycle-dispatch.md` |
| L6 desktop | Hyprland (Lua config), **Quickshell-based "Omarchy shell"** (bar, panels, menus, lock: plugins under `shell/`), uwsm, SDDM, hyprlock/hypridle/hyprsunset, PipeWire | `shell/README.md`, `default/hypr/`, `omarchy` PKGBUILD depends |
| L7 dev environment | bash + starship + zoxide + fzf + eza + bat; mise (lazy tools incl. coding-agent CLIs); Docker (+ ufw-docker); Neovim (`omarchy-nvim`, LazyVim-based); tmux; lazygit/lazydocker/btop; themes via `colors.toml` + templates | `default/bash/`, `config/`, `etc/mise/conf.d/*.toml`, `default/themed/*.tpl` |

Waybar, Walker, Mako and SwayOSD of v3.8.5 (`master/install/omarchy-base.packages`) are gone from the v4 base list; Quickshell replaces them (`quattro/install/omarchy-base.packages`). [VERIFIED by diffing the two lists]

### 1.3 Repo layout of `omacom/omarchy` quattro (what each tree is for) [VERIFIED]

| Path | Purpose | Portable to a headless Jetson? |
|---|---|---|
| `bin/omarchy`, `bin/omarchy-*` (590) | The `omarchy <group> <verb>` router and commands. Metadata (`# omarchy:summary=...`) in the first 80 lines drives help (`AGENTS.md`). | ~362 of 590 reference nothing desktop-ish by a crude grep (`hyprctl\|omarchy-shell\|uwsm\|wl-copy\|notification-send\|swayosd\|wpctl\|pactl\|brightnessctl\|hypr\|gtk\|grim\|slurp ...`); 228 do. [heuristic] |
| `install/omarchy-*.packages` | Package lists composed by `omarchy-pkg-defaults`: `base` + `aarch64` + one of `aarch64-{apple,qualcomm,n1x,gb10}` | Yes (mechanism); lists need a Jetson file |
| `install/config/`, `install/login/`, `install/post-install/` | Root-owned system setup leaves run by `omarchy-apply-system` | ~9 of 13 `config` leaves reusable with edits |
| `install/hardware/` (65 files) | Per-vendor quirks gated by predicates (`asus` 12, `intel` 7, `qualcomm` 8, `lenovo` 4, `apple` 4, `gb10` 2, `nvidia` 1, ...) | Skip all; add `jetson/` |
| `install/user/`, `install/provisioning/` | Per-user finalize, first-boot owner/LUKS provisioning, deferred hardware steps | Reusable pattern |
| `config/` (208 KB) | Defaults seeded to `/etc/skel/.config` (alacritty, btop, foot, ghostty, git, hypr, kitty, lazygit, tmux, starship, ...) | Terminal-side parts yes |
| `default/` (11 MB) | System defaults: `bash/`, `hypr/*.lua`, `themed/*.tpl`, `pacman/`, `limine/`, `snapper/`, `systemd/`, `udev/`, `libalpm/hooks/`, `sddm/`, `plymouth/`, `uwsm/` | `bash`, `themed`, `pacman`, `snapper`, `systemd`, `libalpm` yes |
| `etc/` | Drop-ins shipped by `omarchy-settings` (sysctl, sudoers, NetworkManager, docker `daemon.json`, mise, mkinitcpio, limine-entry-tool, ...) | Mostly yes |
| `themes/` (23 themes, 161 MB with backgrounds; `tokyo-night` alone 7.2 MB) | `colors.toml` + overrides + wallpapers/intros | Keep `colors.toml` + `neovim.lua`; **strip `backgrounds/`** |
| `migrations/` (247) | Timestamp-named per-user migrations run by `omarchy-migrate` after pacman | Reusable; some are desktop-only |
| `shell/` (139 QML) | The Quickshell desktop | No |
| `manual/`, `docs/`, `agents/skills/`, `plans/`, `test/`, `oligarchy-tests/` | End-user manual; reference; contributor guides; plans (including `plans/server.md`); tests | Read-only value |

### 1.4 How installation works (v4) [VERIFIED]

1. **ISO** (`omarchy-<ver>-x86.iso` / `-aarch64.iso` from `iso.omarchy.org` since 4.5.0; nightly edge ISOs at `nightly.omarchy.org/edge/latest.json` and `nightly.omarchy.org/edge-aarch64/latest.json`, both HTTP 200 on 2026-11-11). Live env boots with GRUB (UEFI) on aarch64; a Snapdragon-only UKI carries device trees ([ISO README, "aarch64"](https://github.com/omacom/omarchy-iso/blob/quattro/README.md)).
2. **Root image**: `builder/build-root-image.sh` pacstraps the invariant ~900-package set once into a btrfs image (`compress-force=zstd:15`, one subvolume `omarchy-root`, renamed `@` at install), packs it as 256 KiB zstd frames with a seek table; the installer decodes on all cores straight onto the target partition, gives it a new fsid, grows it. Per-machine deltas (audio firmware, a kernel the image lacks) are pacstrapped after.
3. **Chroot setup**: `omarchy apply system --install-user <u> --first-install` (root) runs `install/config/all.sh`, `omarchy-apply-hardware`, `install/login/all.sh`, `install/post-install/all.sh`; then `omarchy-provision-user` as the user. Deferred-provisioning installs create the user at first boot (`omarchy-provision-owner.service`) and re-key LUKS from a staged key to the owner's password.
4. **Image builds for other hardware**: the builder writes `/var/lib/omarchy/image/target` (`format=1`, `platform=<name>`) *before* `omarchy-apply-system`; hardware leaves are queued in `deferred-steps` and run by `omarchy-provision-hardware.service` on first boot of the real machine (`install/helpers/image-target.sh`, `docs/file-layout.md`). **This is the mechanism we would reuse for a Jetson image built on another host.**
5. **Legacy v3 path** (`boot.sh` on `master`): curl-install onto an existing *vanilla* Arch with a guard that required x86_64, limine, btrfs, no secure boot (`install/preflight/guard.sh` on `master`). v4 dropped the guard; the contract is "install packages, then `omarchy apply system`". An RPi 5 community guide used the v3 path with `OMARCHY_BARE=true` and the guard stripped, on Manjaro ARM ([discussion 642](https://github.com/omacom/omarchy/discussions/642), Aug 2025, marked "to be revised"). That is a precedent for "Omarchy scripts on a non-Omarchy ARM rootfs", not a supported path.

### 1.5 Update mechanism [VERIFIED: `docs/update-process.md`]

- Everything Omarchy ships is a pacman package. `omarchy update` = lock, free-space check (10 GiB), one sudo authorization + keepalive, prune pacman cache, **snapper snapshot**, system packages (`pacman -Syu --overwrite '/usr/share/omarchy/*'` through the hidden `omarchy-update-pacman` wrapper under `systemd-run --scope`), per-user **migrations** (`~/.local/state/omarchy/migrations/<file>`), orphan removal, service restarts, `mise up`, AUR packages, `omarchy-update-boot` (lifecycle op `update-verify`), reboot prompt.
- A **raw-pacman guard** (`/usr/share/libalpm/hooks/00-omarchy-update-guard.hook`) aborts a bare `pacman -Syu`; bypass with `sudo env OMARCHY_ALLOW_DIRECT_PACMAN=1 pacman -Syu`.
- Channels: `stable`, `rc`, `edge` (+ `dev` = a git checkout linked via `omarchy-dev-link`). `omarchy-channel-set` swaps `/etc/pacman.conf` + mirrorlist templates from `default/pacman/[<platform>/]pacman-<channel>.conf`. A package moves edge -> rc -> stable by promotion.
- Only the update path touches the desktop in one place: `omarchy-update` line 115 calls `omarchy-shell -q omarchy.system-update clear`, and `omarchy-update-restart` has three Hyprland/shell references; the other 11 update-chain scripts I grepped (`-system-pkgs`, `-boot`, `-keyring`, `migrate`, `snapshot`, ...) have none. [VERIFIED by grep; patching needed ~2 files]

### 1.6 Boot, snapshots, secure boot, LUKS [VERIFIED]

- **Limine + UKI**: `limine-entry-tool` (via `limine-mkinitcpio-hook`) builds a UKI onto `ESP_PATH=/boot` (`etc/limine-entry-tool.d/omarchy-{defaults,uki}.conf`: `ENABLE_UKI=yes`, `CUSTOM_UKI_NAME=omarchy`, `SNAPSHOT_FORMAT_CHOICE=5`, `MAX_SNAPSHOT_ENTRIES=6`, `BOOT_ORDER="linux-t2, linux-omarchy, linux-omarchy-*, *, *fallback, Snapshots"`). mkinitcpio hooks on every non-Apple machine: `base udev plymouth keyboard autodetect microcode modconf kms keymap consolefont block encrypt filesystems fsck btrfs-overlayfs` (`etc/mkinitcpio.conf.d/00-omarchy-hooks.conf`), compression forced to zstd because **ALARM's mkinitcpio defaults to gzip** (`omarchy_compression.conf`).
- **Snapshots**: `snapper` config `root` (`default/snapper/root`, `NUMBER_LIMIT="5"`), snapshot on every `omarchy update`, `limine-snapper-sync` lists them in the Limine menu, restore with `limine-snapper-restore` (btrfs only; manual 47).
- **Secure boot**: not supported today - the installer README says "Turn off Secure Boot". A design for consumer Secure Boot (Microsoft shim + MOK + signed UKI) exists as a plan only ([`omarchy-iso/plans/consumer-secure-boot.md`](https://github.com/omacom/omarchy-iso/blob/quattro/plans/consumer-secure-boot.md)). Irrelevant to Jetson (NVIDIA's own fuse-based secure boot is a different system).
- **LUKS**: full-disk encryption on by default (`encrypt` hook, calibrated in `orchestrator/luks_calibration.py`), staged-key unlock until owner setup re-keys; `omarchy-drive-password` changes the passphrase. Direct Boot (`omarchy-setup-direct-boot`) adds an EFI entry via efibootmgr to skip Limine.
- **Known firmware-specific boot quirk (relevant precedent)**: on DGX Spark, the NVIDIA UEFI zeroes memory Limine frees before starting a UKI, giving ~20 s black screen; Omarchy disables the UKI there (`install/hardware/nvidia/dgx-spark-boot.sh`, [Limine #673](https://github.com/Limine-Bootloader/Limine/issues/673), [NVIDIA forum 384487](https://forums.developer.nvidia.com/t/uefi-firmware-clears-freed-memory-adding-20-seconds-to-boots-with-limine/384487)). A second precedent: the `kms` hook is stripped on NVIDIA-only display machines, which hides the LUKS prompt (discussion 12850, comment 27 Oct 2026).

### 1.7 Dev environment pieces that matter for "Omarchy-lite" [VERIFIED]

- **bash**: `/etc/skel/.bashrc` sources `default/bash/{envs,shell,aliases,functions,init,inputrc,completions}`; `init` activates mise, starship, zoxide, fzf key bindings; `envs` puts mise shims and `~/.local/bin` on PATH for non-interactive/SSH shells (`default/bash/env-bootstrap`).
- **mise**: `etc/mise/conf.d/{omarchy,omarchy-tools,omarchy-agent-accounts}.toml` declare *lazy* tools (node, uv, gh, claude, codex, opencode, pi, playwright, ...); the `http:` backends list `linux_arm64` URLs (`devin`, `kiro-cli`), so aarch64 is a first-class target. `mise-bin` 2026.11.5 is in the Omarchy aarch64 repo (ALARM has no `mise`).
- **Docker**: `docker`, `docker-buildx`, `docker-compose`, `lazydocker`; **the install user is deliberately not in the docker group** (`install/config/docker.sh`: group membership = passwordless root); `docker.socket` enabled in `enable-services.sh`; `ufw-docker` patches the firewall (`install/config/firewall.sh`).
- **Neovim**: `omarchy-nvim` is `arch=(any)`, depends `neovim>=0.9.0 git`, seeds `/etc/skel/.config/nvim` from LazyVim `starter`.
- **tmux**: `config/tmux/tmux.conf` (prefix `C-Space`, vi mode, M-Enter splits, theme from `omarchy-theme-set-tmux`).
- **Themes**: `omarchy theme set <name>` stages `~/.local/state/omarchy/current/next-theme` from `themes/<name>/colors.toml`, renders `default/themed/*.tpl` (alacritty, btop, foot, ghostty, kitty, helix, neovim, vscode, hyprland, shell, ... ), then retints on-screen apps (`omarchy-restart-terminal`, `-theme-set-foot`, `-theme-set-tmux`, `-restart-btop`, `-restart-opencode`, `-restart-helix`, `-theme-set-hunk`) and "other" apps (gnome, qt, browser, vscode, slack, keyboard, fcitx5, ...). A failed retint never changes the exit status (`docs/theming.md`). Terminal-side targets work headless; the `omarchy-shell`/Hyprland reload parts need guards.
- `plans/server.md` (Revision 1) in the upstream repo is a *plan* for exactly our "Omarchy-lite": "a second edition built from this same repo... no Hyprland, no Quickshell, boots to a getty, SSH primary, `install/omarchy-server.packages` a hand-curated subset of base, `omarchy-edition` predicates, one update pipeline". It is not implemented in quattro @ 2026-11-11 (no `omarchy-edition` command, no `omarchy-server.packages`). [VERIFIED absence by `ls bin install`]

### 1.8 `omarchy` vs `omarchy-settings`: why a headless install cannot just `pacman -S omarchy` [VERIFIED: `omarchy-pkgs/pkgbuilds/omarchy/PKGBUILD`, `omarchy-settings/PKGBUILD`]

- `omarchy` hard-depends on `omarchy-keyring`, `omarchy-themes-intros`, `omarchy-settings=<same ver>`, **`hyprland`, `quickshell`, `uwsm`, `sddm`, `xdg-desktop-portal-hyprland`, `wireplumber`, `pipewire`, `gnome-keyring`**, `gum`, `jq`, `git`, `perl`, `omarchy-speedtest`, `fakeroot`, `pacman-contrib`, `ttf-jetbrains-mono-nerd-basic`. For aarch64 it adds `networkmanager`; the x86_64 boot stack (`limine`, `limine-mkinitcpio-hook`, `limine-snapper-sync`, `snapper`) is a *x86_64-only* depends array - aarch64 machines get Limine from the ISO instead.
- `omarchy-settings` depends only on `bash curl gum sudo hicolor-icon-theme plymouth` and ships `/etc/skel/**`, `/etc` drop-ins, branding, snapper/limine/mkinitcpio config. It is the cheap, headless-friendly half.
- Both build from one pinned commit and **support `OMARCHY_SRC=/path/to/checkout makepkg`** (PKGBUILD `prepare()`), so a trimmed `omarchy`-derivative with desktop depends removed is a PKGBUILD edit, not a source fork.

---

## 2. Findings: how Omarchy handles aarch64

### 2.1 The platform model [VERIFIED: `AGENTS.md` "Platforms" in quattro]

| Platform name | Hardware | Boot / kernel | GPU stack |
|---|---|---|---|
| `x86` | every x86_64 | Limine + UKI, `linux-omarchy` | Mesa / NVIDIA open (Turing+) / 580xx legacy |
| `aarch64` | "every ARM machine without a family of its own (Raspberry Pis and ARM VMs today)" | `linux-omarchy` (the only kernel an aarch64 ISO is built on); Limine + UKI; zram-generator | Mesa |
| `aarch64-apple` | Apple Silicon (installed from macOS, not USB) | `omarchy-mac-boot`: m1n1 + U-Boot/GRUB; ALARM kernel layout | `mesa-aurora`, `vulkan-asahi`, `linux-aurora` |
| `aarch64-qualcomm` | Snapdragon X laptops | Limine + UKI **with a device tree** picked by systemd-stub from SMBIOS (`systemd-ukify`, `linux-omarchy-dtbs`, `install/hardware/qualcomm/dtb-uki.sh`) | `vulkan-freedreno` |
| `aarch64-n1x` | NVIDIA N1x laptops (ACPI, no DT) | `linux-omarchy` + NVIDIA SAUCE patches 1000-1099; `efi_reclaim_reserved`; `console=tty0 acpi=nospcr` | `linux-omarchy-nvidia-open` + `nvidia-utils` |
| `aarch64-gb10` | DGX Spark, ASUS Ascent GX10 (ACPI, PCI `10de:2e12`) | `linux-omarchy-nvidia-open` + `nvidia-utils` + `nvidia-container-toolkit` + `rdma-core` + `nsight-*`; UKI disabled on Spark; sleep disabled | NVIDIA open driver |

Rules from `AGENTS.md`: new family only "once it needs code of its own"; names are exactly `aarch64-<family>`; "boot chains Omarchy can't drive generically: a platform package behind `omarchy-lifecycle-dispatch`"; "the default is to get it fixed upstream... leave the gap visible meanwhile". Feature code must ask `omarchy-hw-*` helpers, never read `uname -m` or the device tree itself.

### 2.2 Base distro, repos, mirrors [VERIFIED]

`default/pacman/aarch64/pacman-{edge,rc,stable}.conf` (quattro @ 2026-11-11):

```
[options]  Architecture = auto   SigLevel = Required DatabaseOptional   ParallelDownloads = 5  ...
[omarchy]  Server = https://pkgs.omarchy.org/<channel>/$arch      # first, so Omarchy builds win
[core]     Include = /etc/pacman.d/mirrorlist    # arm-<channel>-mirror.omarchy.org/$arch/$repo
[extra]    Include = /etc/pacman.d/mirrorlist
[alarm]    Include = /etc/pacman.d/mirrorlist
```

- The mirror comment: "Omarchy's mirror of Arch Linux ARM, over HTTPS **since the repository databases are unsigned**. It keeps Arch Linux ARM's `$arch/$repo` layout." Channels: `arm-mirror.omarchy.org` (edge), `arm-rc-mirror`, `arm-stable-mirror`. ISO build config adds `[aur]` (ALARM's tiny `aur` repo) in `iso/configs/pacman-online-aarch64-*.conf`, and a `[platform]` repo = a local package bundle (`--package-dir`, `file:///packages`, `SigLevel = Optional TrustAll`) that takes precedence - a built-in way to inject pinned/test packages for a platform.
- Apple adds `[asahi-alarm] Server = https://github.com/asahi-alarm/asahi-alarm/releases/download/aarch64` ahead of core. There is **no use of archboot** anywhere in `omarchy`, `omarchy-iso`, or `omarchy-pkgs` (grep, 0 hits). Asahi is only the Apple path.
- There is **no multilib** on aarch64 (nothing 32-bit; `lib32-nvidia-*` are x86_64-only).
- ALARM itself: volunteer-run; `archlinuxarm/PKGBUILDs` last push 2026-11-10 23:37 UTC; `core/linux-aarch64` last commit 2026-11-10 (7.3.3). DB mtimes on `mirror.archlinuxarm.org` are not exposed (HEAD returns no `Last-Modified`); newest build date seen in `extra` for `cuda` = 2026-10-13. [VERIFIED]
- Probed 2026-11-11: `https://pkgs.omarchy.org/{stable,rc,edge}/aarch64/omarchy.db` all HTTP 200 with 219 / 219 / 306 package entries; `omarchy-4.5.0-3`, `omarchy-settings-4.5.0-3`, `mise-bin-2026.11.5-1`, `limine-snapper-sync-1.32.1-2`, `linux-omarchy-7.3-3.1` (stable) vs `7.3-47` (edge), `linux-aarch64-pkgbase-shim-1-4`. The 17-Oct-2026 ARM thread said "edge only"; by 4.5.0 (2026-11-05) the stable channel carries aarch64 too ([discussion 15702](https://github.com/omacom/omarchy/discussions/15702) vs the DBs).

### 2.3 Kernel [VERIFIED: `omarchy-pkgs/pkgbuilds/linux-omarchy-aarch64/`]

- One kernel for every ARM family: `linux-omarchy` 7.3 (pkgrel counts N1x revisions), built from `kernel.org` source + the signed Omarchy patch set (BORE, ADIOS, ~200 hardware/quirk patches incl. Snapdragon DTs 2790-2831 and NVIDIA's N1x SAUCE 1000-1099) with `config.aarch64` (15,434 lines). The same recipe builds `linux-omarchy-headers` and **`linux-omarchy-nvidia-open`** (NVIDIA open modules 615.78.08 prebuilt, so no DKMS on kernel updates).
- `config.aarch64` is a "universal" ARM64 config: `ARCH_TEGRA=y`, `EFI_STUB=y`, `ACPI=y`, 4K pages, `ARM_SMMU{,_V3}=y`, `BTRFS_FS=y`, `TEGRA_BPMP=y`, `ARM_TEGRA194_CPUFREQ=m`, `PCIE_TEGRA194{,_HOST}=m`, `USB_XHCI_TEGRA=m`, `MMC_SDHCI_TEGRA=m`, `PHY_TEGRA_XUSB=m`, `TEGRA_HOST1X=m`, `DRM_TEGRA=m` (+ `_STAGING=y`), `SERIAL_TEGRA_TCU{,_CONSOLE}=y`, `MFD/REGULATOR_MAX77620`, **`DRM_NOUVEAU` not set**. So Omarchy's own kernel plausibly *boots* a Tegra194 board (mainline DT) but has no GPU path: no nouveau, no nvgpu. [Config lines VERIFIED; boot claim INFERENCE]
- ALARM's own `linux-aarch64` (7.3.3, core) has `ARCH_TEGRA=y` too but `PCIE_TEGRA194_HOST` unset, so NVMe on a Xavier needs a different config there ([config](https://github.com/archlinuxarm/PKGBUILDs/blob/master/core/linux-aarch64/config)). [VERIFIED]
- **`linux-aarch64-pkgbase-shim`** (omarchy-pkgs): ALARM kernels do not ship `usr/lib/modules/<ver>/{pkgbase,vmlinuz}` which mkinitcpio and Limine hooks need; the shim writes them from a libalpm hook. This is the pattern for packaging *our* L4T kernel as a pacman package.
- ISO live boot: "Every other machine boots the kernel directly" (GRUB), Snapdragon gets the DT-carrying UKI.

### 2.4 Firmware [VERIFIED]

- Generic: Arch `linux-firmware*` split packages (ALARM has `linux-firmware-{amd,atheros,broadcom,intel,mediatek,nvidia,qcom,...}` 20261019-1). Per-machine firmware lives in Omarchy recipes (≈59 of 286 recipes are `*-firmware`/`*-audio`/touchpad/haptics packages: Dell, ASUS, HP, Lenovo, Microsoft, Samsung, Acer laptops) and is installed *by that model's hardware leaf*, not in the default set. Snapdragon needs vendor-signed blobs copied off the Windows partition (`qcom-firmware-extract`).
- GPU firmware for GB10/N1x is loaded by the NVIDIA open driver from `linux-firmware-nvidia` (GSP). **Xavier needs none of these**: the GV11B `gv11b/*.bin` blobs come from NVIDIA's `nvidia-l4t-firmware` deb, not `linux-firmware` ([04-display-and-desktop.md section 1.2](04-display-and-desktop.md)). [cross-ref]

### 2.5 Device tree vs ACPI [VERIFIED]

- Omarchy distinguishes by *platform detector*, not by feature code: `omarchy-hw-platform` reads `/proc/device-tree/compatible` tokens (`apple,*`, `qcom,*`) and ACPI/PCI IDs (`NVDA0200`, `10de:2e06` -> N1x; `10de:2e12` -> GB10) and prints one of six names; an unknown vendor on aarch64 prints `aarch64`. N1x/GB10/Spark boot with **ACPI and no DT**; Snapdragon gets DTs via UKI; Apple/m1n1 hands over a DT.
- A Jetson Xavier today boots **device tree** under NVIDIA's L4T kernel (`DTB` from `FDT` in `/boot/extlinux/extlinux.conf`, else from the A/B kernel-dtb partition, else UEFI's own; [NVIDIA UEFI Adaptation r35.6.1](https://docs.nvidia.com/jetson/archives/r35.6.1/DeveloperGuide/SD/Bootloader/UEFI.html)). NVIDIA's *experimental* mainline-oriented UEFI for Xavier (R32.4.4) can switch DT/ACPI but states "intended for use with the mainline Linux kernel. It is not currently compatible with the L4T kernel" ([UEFI_Readme](https://developer.nvidia.com/w/embedded/L4T/UEFI_Readme.html)). Not our configuration (board runs R35.6.5 UEFI).
- Limine itself supports aarch64 UEFI and `global_dtb` / per-entry `dtb_path` ([CONFIG.md](https://github.com/Limine-Bootloader/Limine/blob/trunk/CONFIG.md); Limine tip pushed 2026-11-10), so Limine *could* carry a Tegra DTB - but only if it were the first-stage OS loader on the ESP (see 3.2).

### 2.6 Lessons from the ARM families (what works and where it hurt) [VERIFIED]

- Platform packages (`omarchy-mac`, `omarchy-mac-boot`) live in `omarchy-mac-pkgs`, are built by recipes in `omarchy-pkgs`, contracts: `install DESTDIR`, `test/all`, version; "if Omarchy needs a new place for a platform to plug in... it belongs upstream in omacom/omarchy" ([omarchy-mac-pkgs README](https://github.com/omacom/omarchy-mac-pkgs)). **This is the template for a `omarchy-jetson-boot` + `omarchy-jetson` pair.**
- DGX Spark community port: preview ISO 2026-09-23, USB/idle-reset fixes arrived as kernel packages (`linux-omarchy 7.2.8-13`, `-22`), CUDA/Ollama/Nsight/Workbench shipped as Omarchy packages, **Arch Linux ARM PRs were needed for audio, RDMA, Bluetooth, PKCS#8** (`archlinuxarm/PKGBUILDs` #2227-#2230), NVIDIA DP fix carried as a patch (`omarchy-pkgs` #601). Sleep/wake does not work. ([discussion 12850](https://github.com/omacom/omarchy/discussions/12850))
- Raspberry Pi 5: no supported path; Aug 2025 guide used Manjaro ARM + v3 `install-bare`; reports Chromium on ALARM unstable, `hyprlock` crashing ([discussion 642](https://github.com/omacom/omarchy/discussions/642)). "Omarchy treats them as plain ARM computers" in 2026 ([discussion 15702](https://github.com/omacom/omarchy/discussions/15702)).
- Everything above assumes **mainline-derived kernel + PCIe or platform GPU with an open driver**. Jetson Xavier is the opposite: vendor 5.10 kernel + closed userland GPU stack.

---

## 3. Findings: what breaks on a Jetson AGX Xavier

### 3.1 Assumption table [mixed; each row marked]

| Omarchy assumption | Where | On Xavier | Fix class |
|---|---|---|---|
| Platform detector knows the SoC | `bin/omarchy-hw-platform` | A Xavier's `compatible` is `nvidia,p2972-0000` / `nvidia,tegra194` -> platform `aarch64` (generic). [INFERENCE from code; board DT string not read this session] | New `aarch64-jetson` platform (detector + `omarchy-pkg-defaults` + image-target regex + pacman template dir + docs/tests) |
| NVIDIA GPU = PCI GPU (class 0x03, ID >= 0x1340) with open/580xx driver | `install/hardware/nvidia.sh`, `omarchy-hw-nvidia-gsp`, `-without-gsp` | GV11B is an on-SoC platform device (`nvgpu`), not a PCI display device -> both detectors fail -> script prints "No compatible driver for your NVIDIA GPU" and exits 0. Harmless no-op. [VERIFIED code] | Add a `jetson` hardware leaf instead |
| `nvidia-utils`, `nvidia-open-dkms`, `cuda`, `opencl-nvidia`, `nvidia-container-toolkit` from ALARM/Omarchy | `omarchy-aarch64-gb10.packages`, ALARM `extra` | All target discrete/PCIe NVIDIA or SBSA; open driver Turing+; CUDA 13.4.x no sm_72. **Do not install on Xavier.** | Provide `nvidia-l4t-*`, CUDA 12.2 ourselves |
| Limine + UKI first-stage | `omarchy` x86 depends, ISO, `limine-entry-tool` | Xavier boot: MB1/MB2 -> UEFI (edk2-nvidia) -> L4TLauncher (`BOOTAA64.efi` on the ESP) -> `/boot/extlinux/extlinux.conf` on the rootfs. Replacing `BOOTAA64.efi` with Limine/GRUB is documented by NVIDIA for GRUB ([UEFI Adaptation, "Grub support"](https://docs.nvidia.com/jetson/archives/r35.6.1/DeveloperGuide/SD/Bootloader/UEFI.html)) but changes the boot chain -> needs an ADR; L4TLauncher also enforces the `RootfsStatusSlot*` A/B state that bit us (ADR 0003). | Keep extlinux; write entries from a platform boot package |
| btrfs root + snapshot boot | `default/snapper`, `limine-snapper-sync`, `btrfs-overlayfs` mkinitcpio hook | UEFI's L4TLauncher reads `/boot/extlinux/extlinux.conf` "in rootfs"; whether edk2-nvidia can read btrfs is not documented in what I found. [INFERENCE: keep `/boot` on ext4/FAT; btrfs for `/` only, if the L4T kernel has `CONFIG_BTRFS_FS` - unverified, needs `zcat /proc/config.gz` on the board] | Separate ext4 `/boot` partition or ext4 root; custom snapshot-to-extlinux sync |
| Kernel >= 6.x | systemd 262 / glibc 2.43 / Mesa / docker 29 in ALARM | L4T is 5.10.216. systemd's README: "Kernel versions below 5.10 ... not supported at all"; below 5.14 ("recommended baseline") "have significant gaps... taint flag 'old-kernel'... upstream support and testing are limited" ([systemd README](https://github.com/systemd/systemd/blob/main/README)). Arch glibc is built `--enable-kernel=4.4` ([Arch glibc PKGBUILD](https://gitlab.archlinux.org/archlinux/packaging/packages/glibc/-/blob/main/PKGBUILD)). 5.10.216 clears the hard floor. [VERIFIED docs; behaviour INFERENCE] | Accept the taint; test `systemd-oomd` (PSI), cgroup v2, `zram`, nftables on this kernel |
| Kernel modules built against `linux-omarchy` | `linux-omarchy-nvidia-open`, DKMS | Out-of-tree `nvgpu`/`nvmap`/`tegra-udrm` come with the L4T kernel tree (GPL); userland `libcuda`, EGL, TensorRT closed. | Package `linux-tegra-l4t` + modules as one pacman package |
| UEFI/ACPI power management, suspend | `install/hardware/gb10`, `n1x` | Not applicable; Xavier is headless server-like. | none |
| mkinitcpio `kms` + plymouth + LUKS prompt on the GPU | `omarchy_hooks.conf` | No KMS display on this board (`tegradc ... failed head enable`); plymouth prompt would be invisible. Use serial console + SSH unlock or no LUKS. | Platform hooks |
| Hyprland: DRM fd + GBM allocator + EGL `EGL_EXT_image_dma_buf_import` + GLES >= 3.0 | aquamarine/Hyprland | See 3.3 | defer |
| Desktop-only depends of `omarchy` | PKGBUILD | `hyprland`, `quickshell`, `uwsm`, `sddm`, `xdg-desktop-portal-hyprland`, PipeWire, gnome-keyring | Trim in a derivative PKGBUILD |
| 10 GiB free-space threshold | `omarchy-update-requires-free-space` | Fine (458 GB root); bypass `OMARCHY_UPDATE_FORCE=1` | none |
| ALARM `mkinitcpio` defaults to gzip; initramfs `zstd` needs `CONFIG_RD_ZSTD` | `omarchy_compression.conf` | Must check L4T kernel has `RD_ZSTD`; else keep gzip. [INFERENCE] | config check |

### 3.2 Boot-chain constraint in one paragraph

AGENTS.md section 6 and ADR 0003 forbid changing the boot chain without an ADR; NVIDIA's chain on this board is fixed firmware (MB1/MB2/UEFI/BPMP in QSPI/eMMC) -> L4TLauncher -> extlinux. The only change that respects it is to **keep L4TLauncher and write `/boot/extlinux/extlinux.conf` entries** (kernel `Image`, `INITRD`, `FDT`, `APPEND`) that point at the new rootfs, and to keep the `nv-l4t-bootloader-config` boot-success reset running. Omarchy's `omarchy-update-boot` already has the right hook (`update-verify`) to refuse a "finished" update when the entry is broken.

### 3.3 Hyprland requirements vs Xavier [VERIFIED requirements; Xavier verdict from sibling report]

Requirements (from the [womarchy aquamarine research](https://github.com/sytelus/womarchy/blob/main/docs/research/02-hyprland-aquamarine.md), 2026-09-30, aquamarine 0.15.1 / Hyprland 0.56.2; ALARM now ships hyprland 0.57.2 + aquamarine 0.16.0):

1. A backend with a **DRM fd** (aquamarine builds its GBM allocator only from that; headless backend has none) - without it `CBackend::start` aborts "Cannot open backend: no allocator available".
2. GBM device with PRIME export; output buffers are **dmabufs imported as EGLImage -> renderbuffer** (`EGL_EXT_image_dma_buf_import`); DRM backend also needs `DRM_CAP_PRIME`, `CRTC_IN_VBLANK_EVENT`, `TIMESTAMP_MONOTONIC`, universal planes (`AQ_NO_ATOMIC`, `AQ_NO_KMS_REQUIREMENT` exist).
3. EGL with `EGL_KHR_no_config_context`, surfaceless make-current; GLES 3.0+ (3.2 preferred); optional explicit sync.
4. No software mode in Hyprland itself, but with a DRM node + Mesa llvmpipe it renders on the CPU; Omarchy detects that (`omarchy-hw-software-rendering`, `default/hypr/software-rendering.lua`) and drops animations/blur/shadows.

Xavier: NVIDIA R35 has **no standard KMS node** (`tegra-udrm` dummy DRM + `libdrm_nvdc`), NVGBM buffers are not valid render targets for wlroots-style stacks, and the only NVIDIA-supported Wayland path is a patched Weston 6.0 ([R35.6.1 Weston page](https://docs.nvidia.com/jetson/archives/r35.6.1/DeveloperGuide/SD/WindowingSystems/WestonWayland.html): "The current release of Jetson Linux supports Weston 6.0"; [OE4T Wayland notes](https://github.com/OE4T/meta-tegra/blob/master/docs/Wayland-Weston-support-on-Jetson-platforms.md)). A software-rendered Hyprland needs a DRM render node (vgem/vkms) or aquamarine patches ([womarchy report, approach (c)] ~300-450 LOC). Full detail and verdict: `04-display-and-desktop.md`.

---

## 4. What can be reused as-is

| Reusable asset | Why it is safe | Where |
|---|---|---|
| The `omarchy-*` helper contract (`omarchy-pkg-add/-missing/-present/-drop`, `omarchy-cmd-*`, `omarchy-hw-*`) | Pure bash over pacman; arch-independent | `bin/` |
| `omarchy update` + migrations + channel/version/refresh/snapshot/theme commands | Headless-safe except 2 call sites (see 1.5) | `bin/omarchy-update*`, `omarchy-migrate`, `omarchy-channel-set`, `omarchy-theme-set-templates`, `omarchy-refresh-config` |
| `omarchy-settings` payload | Depends only on bash/curl/gum/sudo/hicolor/plymouth; `/etc` drop-ins (sysctl, sudoers timeout, NetworkManager, resolved, docker `daemon.json`, mise, ssh keepalive, zram), `/etc/skel` dotfiles | `omarchy-pkgs/pkgbuilds/omarchy-settings` |
| Dev-environment configs | bash chain (`default/bash`), tmux, btop, git, lazygit, starship, fastfetch, `etc/mise/conf.d/*` | `config/`, `default/bash`, `etc/` |
| `omarchy-nvim` | `arch=(any)` | omarchy-pkgs |
| Theme engine: `colors.toml` + `default/themed/*.tpl` + `omarchy-theme-set-templates` | Data-driven; works for btop/neovim/tmux/terminals | `themes/`, `default/themed/` |
| Snapper + btrfs retention model, snapshot-per-update | Generic btrfs/snapper (needs btrfs root) | `default/snapper/root`, `install/config/snapper.sh` |
| Docker/ufw/ufw-docker config; "no docker group" security posture | Generic | `install/config/{docker,firewall}.sh` |
| Image-build machinery: pacstrap -> btrfs image -> first-boot deferred hardware (`/var/lib/omarchy/image/target`) | Platform-name-driven; lets us build the rootfs on a fast host or QEMU | `iso/builder/build-root-image.sh`, `install/helpers/image-target.sh` |
| Lifecycle-dispatch extension point + Apple precedent | Documented contract (`docs/lifecycle-dispatch.md`) | omarchy + omarchy-mac-pkgs |
| `[platform]` local-bundle repo trick in ISO pacman configs | Precedence for our packages without publishing | `iso/configs/pacman-online-aarch64-*.conf` |
| Omarchy aarch64 repo packages that are pure userland | e.g. `mise-bin`, `omarchy-nvim`, `yay`, `ufw-docker`, `tobi-try`, `limine*`, `linux-aarch64-pkgbase-shim`, `dotnet-runtime-bin`, `qemu-user-static` | `pkgs.omarchy.org/{stable,edge}/aarch64` |
| ALARM binary repos (`core`, `extra`, `alarm`) | Same arch, rolling, broad (13,176 packages in `extra`, 313 in `core`) | `mirror.archlinuxarm.org/aarch64` or Omarchy's HTTPS mirror |
| Contribution/process rules | atomic commits, `[VERIFIED]` style tests | `AGENTS.md` |

## 5. What must be ported / built

1. **Platform registration** (`aarch64-jetson`): detector token `nvidia,tegra194` (and `nvidia,tegra234` if ever wanted) in `bin/omarchy-hw-platform`; `omarchy-pkg-defaults` case; image-manifest regex (`install/helpers/image-target.sh`, detector, defaults - three copies); `default/pacman/aarch64-jetson/` templates; `omarchy-hw-aarch64-jetson` predicate; tests. Upstream-first per AGENTS.md; otherwise a maintained fork/patch series.
2. **`omarchy-jetson-boot` package** (modelled on `omarchy-mac-boot`) implementing lifecycle ops: `setup-boot` (write `/boot/extlinux/extlinux.conf`, keep `nv-l4t-bootloader-config` enabled), `update-verify` (entry files exist, initrd newer than kernel, `RootfsStatusSlot*` not 0xFF via efivarfs read, boot-config service ran), `update-takeover`; provisioning/factory-reset ops only if we adopt that flow.
3. **Kernel package** `linux-tegra-l4t`: NVIDIA's `5.10.216-tegra` kernel tree (public; [OE4T/linux-tegra-5.10](https://github.com/OE4T/linux-tegra-5.10), last push 2026-02-05 per sibling report) + out-of-tree `nvgpu`/`nvmap`/`tegra-udrm`, `/boot/Image`, DTB, modules, headers; mkinitcpio preset; `pkgbase` file (as `linux-aarch64-pkgbase-shim` does). Owned by the L4T-kernel report.
4. **L4T userland packages**: `nvidia-l4t-core/cuda/3d-core/firmware/...` repacked from NVIDIA's t194 `.deb`s into Arch packages with explicit file lists (no Ubuntu maintainer scripts). Owned by the L4T-userland report.
5. **CUDA 12.2 package** (`cuda-12.2` or `/opt/cuda-12.2`): repack of NVIDIA's `cuda-toolkit-12-2` + `cuda-compat-12-2` (what Ansible installed on the board, 2.3 GB). Pin `IgnorePkg = cuda cudnn nvidia-utils nvidia-open-dkms opencl-nvidia` so a `pacman -Syu` cannot pull 13.x. Modelled on Omarchy's `cuda` PKGBUILD (`source_aarch64=cuda_<ver>_linux_sbsa.run`, `options=(!strip !debug staticlibs)`) - but source must be the Jetson-compatible archive, not SBSA. [INFERENCE: whether the SBSA 12.2 runfile is usable on Tegra without the Jetson-specific bits; the board's apt repo path `cuda-ubuntu2004-arm64.list` is the proven source.]
6. **Docker + NVIDIA runtime in CSV mode** (Tegra mounts files from host CSV lists): `nvidia-container-toolkit` 1.20.1 + `libnvidia-container` 1.20.1 are in ALARM `extra`; the toolkit's runtime has a documented **CSV mode** ([README](https://github.com/NVIDIA/nvidia-container-toolkit/blob/main/cmd/nvidia-container-runtime/README.md)). Needs `/etc/nvidia-container-runtime/host-files-for-container.d/*.csv` from the L4T packages, `runtime: nvidia` in `/etc/docker/daemon.json` (careful: `omarchy-settings` ships and `backup=()`-protects that file). [INFERENCE: ALARM's build includes Tegra/CSV support; the board currently uses NVIDIA's JP5 1.11.0~rc.1 toolkit and the repo holds it.]
7. **Own pacman repo** (`[xavier-alarm]`, like `[asahi-alarm]`): signed packages for 3-5, hosted as GitHub release assets; placed *before* `[core]` in the Jetson pacman template; `HoldPkg`/`IgnorePkg` for L4T-coupled packages.
8. **Omarchy-lite packaging**: derivative `omarchy` PKGBUILD (desktop depends removed; `OMARCHY_SRC` build) + `omarchy-lite` package set file `install/omarchy-aarch64-jetson.packages`; trimmed `install/config/enable-services.sh` (drop cups, sddm, power-profiles-daemon, bluetooth); guards on `omarchy-update` line 115 and `omarchy-update-restart`; strip `themes/*/backgrounds`.
9. **Snapshot rollback without Limine**: either (a) minimal: `snapper rollback` + one static extlinux entry; or (b) an `extlinux-snapper-sync` modelled on `limine-snapper-sync` (btrfs subvolume entries + `btrfs-overlayfs` hook), ~150-300 LOC. Patch `omarchy-snapshot restore` (currently hard-wired to `sudo limine-snapper-restore`) to resolve through the platform.
10. **Verification harness for kernel 5.10 vs Arch userland** (systemd taint, cgroup v2, PSI, nftables, zram, overlayfs, btrfs/dm-crypt availability).

---

## 6. The porting plan: Omarchy-lite first, desktop later

### 6.1 Definitions

**Omarchy-lite** = Omarchy's terminal experience and update pipeline on a headless machine:
- Included: bash + starship + zoxide + fzf + eza + bat + fd + ripgrep + tldr + btop + fastfetch + gum; mise (+ lazy tools: node, uv, gh, coding agents); git/gh/lazygit; Docker (+buildx/compose/lazydocker, ufw-docker, no docker group); Neovim (`omarchy-nvim`); tmux; `omarchy` CLI subset (update, pkg, migrate, refresh, channel, version, snapshot, theme set for terminal targets, hw); `omarchy-settings` drop-ins; snapper snapshots; ufw; zram-generator; NetworkManager + sshd.
- Excluded: hyprland, quickshell, sddm, uwsm, portals, PipeWire/WirePlumber, plymouth (no usable display), browsers, GUI apps, printing, bluetooth, fcitx5, web apps, Limine.
- Aligns with upstream's own `plans/server.md` ("Omarchy Server"): when that edition lands, our derivative should shrink to the Jetson platform package.

**Full Hyprland desktop** = the above plus L6. Blocked by display/GPU (section 3.3); only possible as software-rendered/remote, and optional.

### 6.2 Phases

| Phase | Deliverable | Boot chain touched? |
|---|---|---|
| P0 | Experiment E0 (section 10): ALARM rootfs + Omarchy-lite packages in `systemd-nspawn` on the stock board; CUDA 12.2 + llama.cpp verified from inside | No |
| P1 | Jetson platform in an Omarchy fork (`aarch64-jetson`) + trimmed `omarchy` derivative + package list + pacman template + tests (run on x86 host fixtures: Omarchy has `OMARCHY_PROC_ROOT` fixtures for the detector) | No |
| P2 | Rootfs image build (pacstrap on host or on the Xavier) with `/var/lib/omarchy/image/target platform=aarch64-jetson`; own repo `[xavier-alarm]`; L4T kernel/userland/CUDA packages | No (rootfs on a spare NVMe partition) |
| P3 | `omarchy-jetson-boot`: extlinux entry generation + `update-verify`; add an **additional** extlinux `LABEL` booting the new rootfs while the stock JetPack entry stays default; dual-root fallback | Edits `/boot/extlinux/extlinux.conf` only (ADR required under AGENTS.md section 6) |
| P4 | Snapshot rollback (static entry or `extlinux-snapper-sync`), `omarchy update` end-to-end on-board, migration policy for the fork | Same |
| P5 (optional) | Software-rendered remote desktop (Sway-pixman or Hyprland llvmpipe + wayvnc), only after `04-display-and-desktop.md` experiments | No |

### 6.3 Package availability: Omarchy-lite set (aarch64) [VERIFIED against ALARM DBs and Omarchy aarch64 DBs, 2026-11-11]

Source of truth: `http://mirror.archlinuxarm.org/aarch64/{core,extra,alarm,aur}/*.db` (ALARM) and `https://pkgs.omarchy.org/{stable,edge}/aarch64/omarchy.db` (Omarchy). "ALARM `extra` x" = present with that version.

| Package | aarch64 source |
|---|---|
| `avahi` | ALARM `extra` 1:0.9rc5-2 |
| `base-devel` | ALARM `core` 1-2 |
| `bash-completion` | ALARM `extra` 2.18.0-1 |
| `bat` | ALARM `extra` 0.26.1-3 |
| `btop` | ALARM `extra` 1.4.7-1 |
| `docker` | ALARM `extra` 1:29.9.3-1 |
| `docker-buildx` | ALARM `extra` 0.38.2-1 |
| `docker-compose` | ALARM `extra` 5.7.0-1 |
| `dosfstools` | ALARM `core` 4.2-5 |
| `exfatprogs` | ALARM `extra` 1.4.3-1 |
| `expac` | ALARM `extra` 10-13 |
| `eza` | ALARM `extra` 0.23.5-2 |
| `fakeroot` | ALARM `core` 2:1.37.2-1 |
| `fastfetch` | ALARM `extra` 2.71.0-1 |
| `fd` | ALARM `extra` 10.5.0-3 |
| `fzf` | ALARM `extra` 0.74.5-1 |
| `git` | ALARM `extra` 2.56.0-1 |
| `github-cli` | ALARM `extra` 2.103.3-1 |
| `gum` | ALARM `extra` 2.0.2-1 |
| `inetutils` | ALARM `core` 2.8-1 |
| `inotify-tools` | ALARM `extra` 4.26.275-1 |
| `inxi` | ALARM `extra` 3.3.41.1-2 |
| `jq` | ALARM `extra` 1.8.2-1 |
| `lazydocker` | ALARM `extra` 0.25.2-1 |
| `lazygit` | ALARM `extra` 0.66.3-1 |
| `less` | ALARM `core` 1:710-1 |
| `libyaml` | ALARM `extra` 0.2.5-3 |
| `lua51`, `luarocks` | ALARM `extra` 5.1.5-13 / 3.13.0-5 |
| `man-db` | ALARM `core` 2.13.1-2 |
| `neovim` | ALARM `extra` 0.12.6-1 |
| `networkmanager` | ALARM `extra` 1.58.1-3 |
| `nss-mdns` | ALARM `extra` 0.15.1-3 |
| `openssh` | ALARM `core` 10.6p1-2 |
| `pacman-contrib` | ALARM `extra` 1.13.1-1 |
| `perl` | ALARM `core` 5.44.0-1 |
| `plocate` | ALARM `extra` 1.1.25-1 |
| `ripgrep` | ALARM `extra` 15.2.0-1 |
| `ruby` | ALARM `extra` 3.4.12-1 |
| `snapper` | ALARM `extra` 0.13.2-1 |
| `starship` | ALARM `extra` 1.27.0-1 |
| `sudo` | ALARM `core` 1.9.17.p2-6 |
| `tldr` | ALARM `extra` 3.4.4-1 |
| `tmux` | ALARM `extra` 3.8-1 |
| `tree-sitter-cli` | ALARM `extra` 0.26.9-1 |
| `ufw` | ALARM `extra` 0.36.2-7 |
| `unzip` | ALARM `extra` 6.0-23 |
| `usage` | ALARM `extra` 7.3.0-1 (mise dependency) |
| `whois` | ALARM `extra` 5.6.6-1 |
| `zoxide` | ALARM `extra` 0.10.0-1 |
| `zram-generator` | ALARM `extra` 1.2.1-1 |
| `btrfs-progs`, `e2fsprogs`, `mkinitcpio`, `systemd`, `pacman`, `archlinuxarm-keyring`, `base` | ALARM `core` (7.3-1, 1.47.4-1, 42.2-1, 262.1-1, 7.1.0.r9, 20240419-2, 3-3) |
| `nvme-cli`, `htop`, `ncdu`, `tailscale` (optional) | ALARM `extra` 3.2-1 / 3.5.3-1 / 2.9.2-1 / 1.104.5-1 |
| `nodejs`, `npm`, `python`, `uv`, `go`, `rust`, `clang`, `llvm`, `cmake`, `ninja`, `ccache`, `gcc` (build tooling) | ALARM `extra`/`core`: 26.13.0-1, 12.2.2-1, 3.14.9-1, 0.13.7-1, 2:1.27.3-1, 1:1.99.1-1.1, 23.1.4-1.1, 23.1.4-1.1, 4.4.5-1, 1.13.2-3, 4.14.1-1, 16.1.1 |
| `mise-bin` | **Omarchy repo only** - stable & edge 2026.11.5-1 (ALARM has no `mise`) |
| `omarchy-nvim` | **Omarchy repo** - 2026.9.21-5 |
| `ufw-docker` | **Omarchy repo** - 251123-2 |
| `tobi-try`, `yay` | **Omarchy repo** - 1.10.1-3 / stable 13.0.1-1, edge 13.1.0-1 |
| `omarchy`, `omarchy-settings` | **Omarchy repo** - 4.5.0-3 (stable and edge); `omarchy-keyring` 20251027-1; `omarchy-speedtest` 0.2.1-1; `omarchy-themes-intros` (desktop videos; skip) |
| `limine`, `limine-mkinitcpio-hook`, `limine-snapper-sync` | ALARM `extra` 12.9.6-1 / **Omarchy** 1.40.0-2 / **Omarchy** 1.32.1-2 - available, but not used on Jetson (extlinux stays) |
| `linux-aarch64-pkgbase-shim` | **Omarchy** 1-4 (pattern for our kernel package) |
| `nvim`, `vi` (names in `omarchy-base.packages`) | **UNRESOLVED**: no package/provider named `nvim` in ALARM or Omarchy aarch64 DBs; `vi` has an Omarchy recipe (`arch` includes aarch64) but is not in the aarch64 DB at probe time. Flag for upstream; use `neovim` + ALARM `vim`/`vi` alternatives. [cause INFERENCE] |
| `dotnet-runtime` | not in ALARM; provided by Omarchy `dotnet-runtime-bin` 10.0.404-1 (`provides=dotnet-runtime=10.0.15`); desktop-set, skip |

GPU / CUDA / container set (flag, do not install blindly):

| Package | aarch64 source | Status for Xavier |
|---|---|---|
| `cuda` | ALARM `extra` 13.4.3-1 (SBSA); Omarchy repo 13.4.2-1 | **Unusable for sm_72** (CUDA 13 dropped Volta offline compilation). Carry CUDA 12.2 ourselves. |
| `cudnn`, `cudnn-frontend` | ALARM `extra` 9.28.1.4-1 / 1.32.1-1 | Built for 13.x; do not use |
| `nvidia-utils`, `nvidia-open-dkms`, `opencl-nvidia` | ALARM `extra` 615.78.08-1 | PCIe GPUs only; **do not install** |
| `nvidia-container-toolkit`, `libnvidia-container` | ALARM `extra` 1.20.1-1 | Usable in CSV mode with L4T CSV lists [INFERENCE] |
| `ollama`, `ollama-cuda`, `ollama-vulkan` | Omarchy repo (edge) 0.35.0-1 | Built against CUDA 13.x [INFERENCE]; not for Xavier; build llama.cpp ourselves |
| `podman`, `crun` | ALARM `extra` 6.1.4-1 / 1.30.1-1 | Alternative to Docker |
| `linux-aarch64` (7.3.3), `linux-aarch64-rc`, `linux-rpi*`, ... | ALARM `core` | Mainline-based; **no CUDA path** (no nouveau/nvgpu); not for this project |

### 6.4 Package availability: full-desktop set (112 more names from `omarchy-base.packages`, quattro @ 2026-11-11)

All resolve on aarch64. 81 come from ALARM, 31 are Omarchy-built (aarch64 recipes exist). Notable entries:

- Core Wayland: `hyprland` ALARM 0.57.2-1 (Omarchy repo also carries 0.56.2-7 stable / 0.57.1-2 edge and wins by pacman order), `hyprland-guiutils` 0.2.2-6, `hyprpicker` 0.4.8-1, `hyprsunset` 0.4.0-3, `quickshell` ALARM 0.3.2-1 (Omarchy 0.3.2.r7 builds also), `uwsm` 0.27.2-1, `sddm` 0.21.0-7, `xdg-desktop-portal-hyprland` 1.5.0-1, `xdg-desktop-portal-gtk` 1.15.3-2, `qt6-*` 6.12.0, `wireplumber` 0.5.18-1, `plymouth` 26.134.222-3, `grim`/`slurp`/`wl-clipboard`/`wtype`, `foot` 1.28.0-2, `chromium` 156.0.8078.79-1, `mpv`, `imv`, `ffmpeg` 9.0.2, `gpu-screen-recorder` 6.1.7-1.
- **Omarchy-built (aarch64) only**: `aether`, `asdcontrol`, `cliamp`, `disktree-bin`, `folio`, `gliff`, `herdr`, `hype`, `hyprland-preview-share-picker`, `localsend`, `monologue`, `obsidian`, `omacalc`, `omacut`, `omawrite`, `omarchy-hyprland-titlebars`, `omarchy-power-profiles-daemon` (stock `power-profiles-daemon` has no `cppc_cpufreq` driver on ARM laptops), `omarchy-screensaver`, `omasnap`, `owe`, `pinta`, `plain`, `qtengine`, `qemu-user-static-binfmt`, `signed`, `superwhisper-bin`, `ttf-ia-writer`, `ttf-jetbrains-mono-nerd-basic`, `tzupdate`, `yaru-icon-theme`, `ttfx`.
- Packages with no aarch64 build: **none** in the base list (`install/omarchy-x86_64-only.packages` is an empty list of comments in quattro @ 2026-11-11). Known aarch64 gaps live outside the default set: OBS Studio (documented in `N1X.md`: "has no aarch64 build"), Steam (needs `omarchy-steam-fex`/`box64`/FEX emulation), proprietary x86 binaries.

---

## 7. Effort estimate (person-days; one engineer fluent in Arch packaging, bash, and this board)

Scope notes: "Omarchy-side" = work in this report's scope. "Platform" = sibling reports' scope (kernel/userland/CUDA/boot); shown for context, not owned here. Ranges include debugging on the real board (the board cannot be reflashed or rebooted freely under repo rules).

| # | Work item | Days | Notes |
|---|---|---|---|
| 1 | E0 experiment: ALARM rootfs in nspawn + Omarchy-lite + CUDA 12.2 + llama.cpp | 1-2 | decides everything below |
| 2 | Omarchy-lite packaging: trimmed `omarchy` derivative, `omarchy-lite` package list, enable-services trim, backgrounds strip, guards in `omarchy-update`/`-restart`, theme-set headless path | 3-5 | `OMARCHY_SRC` build path exists |
| 3 | `aarch64-jetson` platform: detector, pkg-defaults, image-target regex, pacman templates, `omarchy-hw-aarch64-jetson`, fixture tests | 2-4 | upstream PR optional; fork cost below |
| 4 | `omarchy-jetson-boot` (extlinux generation, `update-verify`, bootloader-config service guard, ADR) | 3-6 | highest risk item (UEFI/L4TLauncher) |
| 5 | Snapshot rollback (static entry: 1 d; extlinux-snapper-sync: 3-5 d) | 1-5 | |
| 6 | Docker with NVIDIA CSV runtime on Arch userland; llama.cpp container smoke | 2-4 | |
| 7 | Own repo `[xavier-alarm]` + signing + CI (native arm64 runner or the Xavier itself) | 2-4 | |
| 8 | Image build + first-boot deferred-hardware flow on a spare partition; dual-boot label | 2-4 | |
| | **Omarchy-side subtotal** | **16-34** (core path 12-20 if snapshots = static entry, no desktop, upstream PR skipped) | |
| 9 | Platform: L4T kernel package + modules + initrd integration | 3-6 | sibling report |
| 10 | Platform: L4T userland repack + firmware | 3-6 | sibling report |
| 11 | Platform: CUDA 12.2 repack/compat + `IgnorePkg` guard | 2-3 | sibling report |
| | **End-to-end Omarchy-lite on Xavier** | **~24-49**, realistic **~25-35** | |
| 12 | Software-rendered remote desktop (Sway-pixman/Hyprland llvmpipe + wayvnc) | 5-10 | optional, after `04` |
| 13 | GPU-accelerated Hyprland on L4T | not estimable | judged not feasible (`04`) |
| 14 | Ongoing: rebase/merge fork against Omarchy (weekly rc/stable, 247 migrations) | 0.5-1 per month | [INFERENCE from cadence]; eliminated if upstream accepts `aarch64-jetson` + `omarchy-server` |

Confidence: medium-low on rows 4-5 (UEFI behaviour unseen), medium on the rest.

## 8. Risks and blockers

1. **Boot chain (hard blocker class).** Any Limine/GRUB first-stage change needs an ADR (`AGENTS.md` section 6); a wrong ESP/extlinux edit can recreate the 2026-11-10 recovery loop (ADR 0003). Mitigation: only append an extlinux `LABEL`, keep stock default, test via the serial console on `build-host`, keep `nv-l4t-bootloader-config` running; never reboot without an explicit plan from Main.
2. **No upstream seat for Jetson.** `AGENTS.md` says a platform is added "only once it needs code of its own" and prefers upstream fixes; registration is code in the dispatcher and detector. Expect to carry a patch series, or negotiate an upstream `aarch64-jetson`. Fork drift risk is real (247 migrations; ~weekly releases).
3. **Headless edition not upstream yet.** `omarchy` hard-depends on Hyprland/Quickshell/SDDM/uwsm; `plans/server.md` is a plan. Our derivative PKGBUILD must track every dependency change. [VERIFIED]
4. **Kernel 5.10 under systemd 262 + glibc 2.43 + Docker 29.** Supported only at the "minimum baseline" with the `old-kernel` taint; BPF/cgroup/PSI/nftables/overlayfs/btrfs/dm-crypt/zram features of the L4T config are unverified. [VERIFIED docs; kernel config INFERENCE - needs `zcat /proc/config.gz`]
5. **CUDA ceiling.** Rolling ALARM `cuda` is 13.x (no Volta). A bare `pacman -Syu` can pull CUDA 13 / `nvidia-utils` and break nothing visibly until a build fails; also Python ML wheels for sm_72 are built for Ubuntu 20.04 Python 3.8-3.10 while ALARM has Python 3.14. Mitigation: `IgnorePkg`, own repo, `uv` Python pins, containers (corupta images) for ML. [INFERENCE for wheels]
6. **ALARM single point.** Volunteer-run; Omarchy shields itself with a staged HTTPS mirror (`arm-{edge,rc,stable}-mirror.omarchy.org`); using ALARM directly means unsigned DBs over HTTP (`mirror.archlinuxarm.org` served over plain HTTP in my probes). Recommend using Omarchy's HTTPS mirror or our own mirror + pinned DB snapshots. [VERIFIED comment; mirror choice INFERENCE]
7. **Chromium/Hyprland on ARM are the usual breakage** (RPi 5 reports: unstable Chromium, `hyprlock` crashes) - irrelevant for Omarchy-lite, relevant if the desktop is ever attempted.
8. **Branding/licence.** Code is MIT; the name/logo are branding (`logo.txt`, wordmark, `omarchy-` command prefix). A distributed derivative should rename. No trademark text found in the repo; [INFERENCE] check before public release.
9. **Secrets/keys.** Adding `[omarchy]` means trusting key `40DFB630FF42BCFFB047046CF0134EE680CAC571`; adding `[xavier-alarm]` means managing our own signing key (never commit it; AGENTS.md "no secrets").
10. **Scope creep.** Omarchy's value is the Hyprland desktop; the headless subset is generic Arch dotfiles + a nice update tool. Be honest in the decision record: the benefit is the update/snapshot/migration pipeline and curated defaults, not a desktop.

## 9. Recommendation

- Build **Omarchy-lite on Arch Linux ARM userland over the L4T 5.10 kernel**, via the lifecycle-dispatch platform mechanism, keeping extlinux/L4TLauncher. Treat Hyprland as out of scope until `04-display-and-desktop.md` experiments succeed.
- Before investing in a fork, **offer upstream** an `aarch64-jetson` platform and track `plans/server.md`; the Spark precedent shows the maintainers accept NVIDIA-specific hardware leaves, ARM packages and ALARM PRs.
- Do not use Omarchy's ISO or Limine on this board.

## 10. Recommended first experiment (E0)

Goal: prove the two riskiest assumptions with zero boot-chain change: (a) CUDA 12.2 + llama.cpp run from inside an Arch Linux ARM userland (glibc 2.43, gcc 16) on the L4T kernel; (b) Omarchy-lite packages and the headless `omarchy` commands work there. Reversible: delete `/srv/alarm`.

Run on the board (needs Main's approval since it writes to the NVMe; it does not touch nvpmodel, clocks, boot chain, kernel modules, or reboot):

```bash
# 0. read-only preflight (record in docs/research/state-snapshots/)
zcat /proc/config.gz | grep -E '^CONFIG_(BTRFS_FS|PSI|CGROUPS|CGROUP_BPF|NF_TABLES|NFT_|ZRAM|OVERLAY_FS|DM_CRYPT|RD_ZSTD|USER_NS|SECCOMP|BPF_SYSCALL)='
df -h /srv /; ls /dev/nvhost-* /dev/nvmap /dev/nvgpu 2>/dev/null; dpkg -l systemd-container libarchive-tools 2>/dev/null | tail -2

# 1. ALARM generic rootfs into a directory on the NVMe (ext4)
sudo mkdir -p /srv/alarm/root && cd /srv/alarm
curl -LO http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz        # 302 to a mirror, probed 2026-11-11
curl -LO http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz.md5 && md5sum -c ArchLinuxARM-aarch64-latest.tar.gz.md5   # [INFERENCE: .md5 name; verify on the mirror listing]
sudo bsdtar -xpf ArchLinuxARM-aarch64-latest.tar.gz -C root

# 2. enter with the Tegra libraries and GPU nodes bound (adjust device list to the preflight output)
sudo systemd-nspawn -D /srv/alarm/root --machine=alarm \
  --bind-ro=/usr/lib/aarch64-linux-gnu/tegra --bind-ro=/usr/local/cuda-12.2 \
  --bind=/dev/nvmap --bind=/dev/nvhost-ctrl --bind=/dev/nvhost-ctrl-gpu --bind=/dev/nvhost-gpu \
  --bind=/dev/nvhost-as-gpu --bind=/dev/nvhost-tsg --bind=/dev/nvhost-prof-gpu \
  --bind=/home/<user>/llama.cpp:/opt/llama.cpp \
  --property='DeviceAllow=char-nvmap rw' --property='DeviceAllow=char-nvhost-* rw'   # nspawn device-cgroup syntax varies; if the GPU is invisible, drop to --capability=all and bind /dev entirely for the test only

# 3. inside: keys, repos (Omarchy HTTPS mirror form, from default/pacman/aarch64/pacman-stable.conf)
pacman-key --init && pacman-key --populate archlinuxarm
pacman-key --recv-keys 40DFB630FF42BCFFB047046CF0134EE680CAC571 --keyserver keys.openpgp.org
pacman-key --lsign-key 40DFB630FF42BCFFB047046CF0134EE680CAC571
# /etc/pacman.conf: [omarchy] Server = https://pkgs.omarchy.org/stable/$arch   (first), then core/extra/alarm from
#   Server = https://arm-stable-mirror.omarchy.org/$arch/$repo     ; SigLevel = Required DatabaseOptional
pacman -Syu --needed base-devel git gum jq fakeroot pacman-contrib openssh sudo \
  omarchy-keyring mise-bin omarchy-nvim neovim tmux starship fzf zoxide eza bat fd ripgrep btop \
  fastfetch lazygit lazydocker github-cli man-db inxi usage tree-sitter-cli ufw
# the runtime without the desktop: satisfy the desktop depends virtually instead of installing them
pacman -S omarchy-settings omarchy \
  --assume-installed hyprland=0.57.2 --assume-installed quickshell=0.3.2 --assume-installed uwsm=0.27.2 \
  --assume-installed sddm=0.21.0 --assume-installed xdg-desktop-portal-hyprland=1.5.0 \
  --assume-installed wireplumber=0.5.18 --assume-installed pipewire=1:1.6.10 --assume-installed gnome-keyring=1:51.1
#   [INFERENCE: pacman accepts --assume-installed name=version for these deps; if a versioned dep is rejected, build `omarchy` with OMARCHY_SRC and edit depends=()]

# 4. headless smoke tests (record pass/fail per command)
useradd -m -G wheel e0 ; su - e0 -c 'omarchy version; omarchy pkg --help; omarchy theme list; omarchy theme set tokyo-night; mise use -g node@lts && node -v; nvim --headless +q; tmux new -d && tmux kill-server'

# 5. CUDA 12.2 + llama.cpp from inside the Arch userland (library path mirrors `cuda12-env`)
export PATH=/usr/local/cuda-12.2/bin:$PATH LD_LIBRARY_PATH=/usr/local/cuda-12.2/compat:/usr/local/cuda-12.2/lib64:/usr/lib/aarch64-linux-gnu/tegra
ldd /opt/llama.cpp/build/bin/llama-bench | grep -E 'not found|cuda|nv'
/opt/llama.cpp/build/bin/llama-bench -m /opt/llama.cpp/models/<model>.gguf -ngl 99 -p 512 -n 128
```

Pass criteria: (1) preflight shows which kernel features exist (record `BTRFS_FS`, `PSI`, `CGROUP`, `NF_TABLES`, `RD_ZSTD`); (2) `ldd` has no `not found`; `cuInit` succeeds and `llama-bench` reports GPU offload; tok/s within ~5% of the host run from `BenchCuda122`'s results; (3) `omarchy version`, `theme set`, `pkg`, `migrate --pending`, `mise`, `nvim`, `tmux` run, with the list of failing desktop-coupled retints recorded verbatim (that list *is* the guard backlog for work item 2).
Fail branches: glibc/loader issues -> add `--bind-ro` for the matching `libstdc++`/`libz` copies from the host or rebuild llama.cpp inside Arch against CUDA 12.2; GPU invisible in nspawn -> retry with `--capability=all` + full `/dev` bind, then fall back to `chroot` + `mount --rbind`. Output of this experiment feeds the go/no-go for P1.

## 11. Sources (all fetched 2026-11-11 unless noted)

- Omarchy repo (quattro): https://github.com/omacom/omarchy - `AGENTS.md`, `docs/{file-layout,update-process,lifecycle-dispatch,theming}.md`, `plans/server.md`, `install/**`, `default/pacman/**`, `etc/**`, `bin/omarchy-hw-platform`, `bin/omarchy-pkg-defaults`, `manual/{18,47,48,49}.md`
- Omarchy packages: https://github.com/omacom/omarchy-pkgs - `README.md`, `pkgbuilds/{omarchy,omarchy-settings,linux-omarchy-aarch64,linux-aarch64-pkgbase-shim,cuda,nvidia-utils,dotnet-core-bin,qemu-user-static}/`
- Omarchy ISO: https://github.com/omacom/omarchy-iso - `README.md`, `N1X.md`, `builder/build-root-image.sh`, `plans/consumer-secure-boot.md`, `configs/pacman-online-aarch64-*.conf`
- Omarchy Mac: https://github.com/omacom/omarchy-mac-pkgs ; Asahi ALARM: https://github.com/asahi-alarm/asahi-alarm
- ARM discussions: https://github.com/omacom/omarchy/discussions/15702 (2026-10-17, updated 2026-10-21), /12850 (DGX Spark, 2026-09-21), /642 (RPi 5, 2025-08-11)
- Arch Linux ARM: https://github.com/archlinuxarm/PKGBUILDs ; repo DBs http://mirror.archlinuxarm.org/aarch64/{core,extra,alarm,aur}/ ; rootfs http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz
- Omarchy repo DBs: https://pkgs.omarchy.org/{stable,rc,edge}/aarch64/omarchy.db ; https://nightly.omarchy.org/{edge,edge-aarch64}/latest.json
- NVIDIA: [UEFI Adaptation r35.6.1](https://docs.nvidia.com/jetson/archives/r35.6.1/DeveloperGuide/SD/Bootloader/UEFI.html), [Weston r35.6.1](https://docs.nvidia.com/jetson/archives/r35.6.1/DeveloperGuide/SD/WindowingSystems/WestonWayland.html), [UEFI_Readme (R32.4.4, mainline)](https://developer.nvidia.com/w/embedded/L4T/UEFI_Readme.html), [GPU architecture support blog 2025-08-04](https://developer.nvidia.com/blog/navigating-gpu-architecture-support-a-guide-for-nvidia-cuda-developers), [open-gpu-kernel-modules README](https://github.com/NVIDIA/open-gpu-kernel-modules/blob/main/README.md) (pushed 2026-11-05), [nvidia-container-runtime README](https://github.com/NVIDIA/nvidia-container-toolkit/blob/main/cmd/nvidia-container-runtime/README.md)
- Hyprland: [womarchy aquamarine research](https://github.com/sytelus/womarchy/blob/main/docs/research/02-hyprland-aquamarine.md) ; [OE4T Wayland notes](https://github.com/OE4T/meta-tegra/blob/master/docs/Wayland-Weston-support-on-Jetson-platforms.md) ; [jetpack-nixos](https://github.com/anduril/jetpack-nixos) (`gpuDriver = "nvgpu"` for JP5 in `mk-overlay.nix`)
- Platform tools: [systemd README requirements](https://github.com/systemd/systemd/blob/main/README), [Arch glibc PKGBUILD](https://gitlab.archlinux.org/archlinux/packaging/packages/glibc/-/blob/main/PKGBUILD), [Limine CONFIG.md](https://github.com/Limine-Bootloader/Limine/blob/trunk/CONFIG.md), [Limine #673](https://github.com/Limine-Bootloader/Limine/issues/673)
- Repo docs consulted: `AGENTS.md` section 0.0 and 6, `docs/research/{alternative-os,cuda-122-install-20261111}.md`, `docs/decisions/0003-uefi-rootfs-status-unbootable.md`, `docs/research/omarchy-port/04-display-and-desktop.md`
