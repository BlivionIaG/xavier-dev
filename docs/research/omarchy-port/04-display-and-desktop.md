# 04 - Display stack and Wayland/Hyprland desktop on AGX Xavier

Date: 2026-11-11. Author: PortDisplayDesktop (read-only research, no SSH to the board, no git).
Scope: can an Omarchy-style Wayland/Hyprland desktop run on this AGX Xavier (L4T R35.6.5, kernel 5.10.216-tegra, GV11B), and how.
Convention: **[VERIFIED]** = I fetched/parsed the source this session (URL given). **[INFERENCE]** = reasoned, not observed.
Board facts come from `AGENTS.md` section 0.0 and `docs/setup/flash-playbook.md` section 6c (UEFI logo shows, then black; `tegradc ... failed head enable`).

## 0. Verdict (read this first)

| Target | Verdict | Why (one line) |
|---|---|---|
| Hyprland, GPU-accelerated, on the L4T 5.10 kernel + NVIDIA userland | **Not feasible** | Xavier has no standard KMS node (display goes through NVIDIA `nvdc`), NVIDIA's `libdrm` lacks `drmIsKMS`, GBM dmabufs are not render targets, R35 ships only a patched Weston 6.0. All of it is closed userland we cannot fix. |
| Hyprland, GPU-accelerated, on a mainline kernel | **Not feasible** | Mainline `nouveau` has no GV11B (no chipset entry, no DT match, no firmware). No 3D driver exists; also forfeits CUDA (`nvgpu`). |
| Hyprland, **software-rendered (llvmpipe)**, with a monitor | Feasible **only on a mainline kernel** (mainline `tegra-drm` lights HDMI/DP on Tegra194) | Loses CUDA unless a hybrid kernel is found. Contradicts the "keep CUDA" goal. |
| Hyprland, software-rendered, **headless + remote (wayvnc)**, on the L4T kernel | **Feasible, unproven; needs a DRM render node or Aquamarine patches** | No display hardware needed. CPU only (8 Carmel cores). Hyprland insists on a DRM fd for its GBM allocator. |
| Sway/wlroots-pixman headless + wayvnc on the L4T kernel | **Feasible (expected; [INFERENCE]: standard wlroots headless/pixman mode, not yet run on Xavier)** | No GL, no DRM. Best "Omarchy-lite" fallback. |
| GPU-accelerated desktop on a monitor on the L4T kernel | **X11 only** (NVIDIA `nvidia_drv.so`) or NVIDIA Weston 6.0 | The only NVIDIA-supported paths on Xavier. Monitor path is currently broken on this board (head0 enable timeout). |

Recommendation: do not spend effort on a GPU Hyprland on Xavier. Plan the OS as **headless-first**: SSH + tmux + Omarchy dotfiles, with an optional software-rendered remote session (Sway-pixman or Hyprland-llvmpipe + wayvnc). Treat the physical display as a separate low-priority bug (hypotheses in section 2).

## 1. Findings: the Xavier display stack

### 1.1 What the L4T 5.10 kernel does [VERIFIED]

- Display is NVIDIA's out-of-tree **nvdisplay / `tegradc`** driver, not mainline `tegra-drm`. DT compatible `nvidia,tegra194-dc` (heads `15200000/15210000/15220000/15230000`, SORs `15b00000...`) in `nvidia/drivers/video/tegra/dc/dc.c`; source linked from [OE4T/linux-tegra-5.10 #15](https://github.com/OE4T/linux-tegra-5.10/issues/15) (opened 2024-06-14; repo last pushed 2026-02-05).
- Userspace talks to it via `/dev/tegra_dc_ctrl` and NVIDIA's `libdrm_nvdc.so`, installed as `/usr/lib/aarch64-linux-gnu/tegra/libdrm.so.2` (same issue, comment by madisongh 2024-06-14; and [NVIDIA forum 123797](https://forums.developer.nvidia.com/t/libdrm-nvdc-32-4-2-breaks-atomic-modesetting-non-tegra-clients/123797), 2020).
- `tegra-udrm` is a **dummy/proxy DRM driver**: "Kernel DRM support for user mode DRM driver on NVIDIA Tegra Soc", `DRIVER_MODESET` absent, `libdrm_nvdc` does the modeset work ([forum 161558](https://forums.developer.nvidia.com/t/jetson-xavier-nx-tegra-udrm-driver-driver-modeset-feature/161558), 2020-12; NVIDIA staff DaneLLL 2020-12-16: the sample "does not work with X11 or Wayland being enabled"). NVIDIA's own launch script picks `tegra-udrm` for tegra210/186/194 and `nvidia-drm` for Orin (`/usr/bin/nvstart-weston.sh`, parsed from `nvidia-l4t-weston_35.6.5-20260701022834_arm64.deb` in `https://repo.download.nvidia.com/jetson/t194/dists/r35.6/`).
- `nvidia-drm` is **not** used on Xavier (Orin only). Weston doc: "For Jetson AGX Xavier or Xavier NX start the Tegra dummy DRM driver: `sudo modprobe tegra-udrm modeset=1`" ([R35.6.1 Weston page](https://docs.nvidia.com/jetson/archives/r35.6.1/DeveloperGuide/SD/WindowingSystems/WestonWayland.html)).
- Kernel `5.10.216-tegra`, display/GPU/nvmap modules are GPL; the **userland EGL/GL/GBM/X driver is closed** (below).

### 1.2 NVIDIA userland packages (R35.6.5, t194 repo) [VERIFIED by unpacking the debs]

Repo: `https://repo.download.nvidia.com/jetson/t194/dists/r35.6/main/binary-arm64/Packages.gz` (35.6.5-20260701022834).

| Package | Content relevant to us |
|---|---|
| `nvidia-l4t-3d-core` (65.5 MB) | `usr/lib/xorg/modules/drivers/nvidia_drv.so` (4.2 MB), `.../extensions/libglxserver_nvidia.so`, `tegra/libnvidia-eglcore.so.35.6.5` (27 MB), `tegra-egl/libEGL_nvidia.so.0`, `libGLESv2_nvidia.so.2`, `libGLX_nvidia.so.0`, Vulkan ICD `/etc/vulkan/icd.d/nvidia_icd.json`, glvnd vendor `10_nvidia.json`. Depends on `nvidia-l4t-wayland`, `-x11`, `-libvulkan`, `-firmware`, `-init`. |
| `nvidia-l4t-x11` | `/etc/X11/xorg.conf` (Driver "nvidia", `AllowEmptyInitialConfiguration`), `xorg.conf.d/tegra-drm-outputclass.conf` (`MatchDriver "tegra"` -> `nvidia`), `xorg.conf.t194_ref` (`AutoAddGPU false`), `nvidia-xconfig`. |
| `nvidia-l4t-gbm` | `tegra/libnvidia-allocator.so.1` (NVGBM) symlinked as `gbm/tegra_gbm.so`, `gbm/tegra-udrm_gbm.so`, `gbm/nvidia-drm_gbm.so`; `libnvidia-egl-gbm.so`; `egl_external_platform.d/nvidia_gbm.json`. |
| `nvidia-l4t-wayland` (47 KB) | `tegra/libnvidia-egl-wayland.so` (56 KB), `egl_external_platform.d/nvidia_wayland.json`. |
| `nvidia-l4t-weston` (1.5 MB) | Weston **6.0** (`libweston-6.so.0`), `drm-backend.so`, `gl-renderer.so`, `desktop-shell.so`, `ivi-shell.so`, `weston-simple-egl`, `weston-simple-dmabuf-egldevice`, `/usr/include/libdrm/nvidia/tegra_drm.h`. |
| `nvidia-l4t-firmware` | `/lib/firmware/gv11b/{acr_ucode_prod.bin,fecs.bin,gpccs.bin,gpmu_ucode*.bin,pmu_bl.bin,NET?_img.bin}` (used by `nvgpu`; absent from upstream linux-firmware). |
| `nvidia-l4t-graphics-demos`, `-libvulkan`, `-vulkan-sc*`, `-display-kernel` (meta, depends on `nvidia-l4t-kernel`) | Vulkan 1.3 is advertised for L4T ([R35.6.5 page](https://developer.nvidia.com/embedded/jetson-linux-r3565)). |

NVIDIA: "The current release of Jetson Linux supports Weston 6.0" ([R35.6.1 doc](https://docs.nvidia.com/jetson/archives/r35.6.1/DeveloperGuide/SD/WindowingSystems/WestonWayland.html)), compositing via NVGBM (`EGL_KHR_platform_gbm`) or, with `--use-egldevice`, EGLStreams. NVIDIA submitted a Mesa MR to load an alternate GBM backend ([mesa MR 9902](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/9902)); that is why Mesa's `libgbm` loads `tegra-udrm_gbm.so` -> NVIDIA's allocator.

### 1.3 Why wlroots/Aquamarine compositors (Sway, Hyprland) do not run on it

Evidence, newest first:

1. [NVIDIA forum 354817](https://forums.developer.nvidia.com/t/eglimage-created-from-gbm-dmabuf-cannot-be-attached-to-an-opengl-es-framebuffer-on-jetson-gl-framebuffer-incomplete-attachment/354817) (2025-12-16, closed 2026-05-06, Orin, JP6): GBM buffer -> dmabuf -> `EGLImage` -> GL texture -> FBO attachment returns `GL_FRAMEBUFFER_INCOMPLETE_ATTACHMENT`. This is exactly the pipeline Sway/wlroots/KWin/Hyprland use for rendering. Reporters (Sway users, 2025-12-18) are blocked; NVIDIA's answer (DaneLLL 2026-03-02): "If your use-case is different from the samples, it is not supported." meta-tegra user 2026-01-13: `weston-simple-dmabuf-egl` -> `FBO creation failed`. Only `weston-simple-dmabuf-egldevice` (EGLStream) works. This thread is Orin/JP6; **Xavier R35 is older, not newer** [INFERENCE: no evidence it is better].
2. [OE4T/meta-tegra #1209](https://github.com/OE4T/meta-tegra/issues/1209) (opened 2023-03-23, closed 2026-03-17; **AGX Xavier**, L4T R32.7): phoc (wlroots) fails with `undefined symbol: drmIsKMS` because NVIDIA's `libdrm_nvdc` lacks it; after patching that out: `[render/allocator/gbm.c:183] PRIME export not supported`, "Could not create allocator". Maintainer kekiefer: "the current impediment is that NVIDIA's libdrm doesn't have a new enough API to support wlroots"; GBM "feels within reach but we're not there yet"; use a 35.x branch for best GBM. No later success is reported.
3. [NVIDIA forum 333346](https://forums.developer.nvidia.com/t/gbm-device-create-fails/333346) (2025-05-15, Xavier NX, R35.5.0): `gbm_create_device()` on the `drmOpen("drm-nvdc")` fd returns 0; "there is no /dev/dri device"; NVIDIA: "may not be compatible", use the multimedia sample.
4. [forum 263826](https://forums.developer.nvidia.com/t/weston-desktop-issues/263826) (2023-08, Xavier NX, R35.3.1): stock Weston 9 build on L4T: `libEGL warning: MESA-LOADER: failed to open tegra-udrm`, `tegra_gbm_bo_create: DRM_IOCTL_TEGRA_GEM_CREATE failed`. NVIDIA: stick to the documented environment.
5. NVIDIA `nvstart-weston.sh` flow is the only supported Wayland path: modprobe `tegra-udrm modeset=1`, weston-launch, Weston 6.0.1 patched downstream ([forum 291819](https://forums.developer.nvidia.com/t/can-not-enable-wayland-on-jp-6-0-ga/291819): `no drm device found` when the module is missing; manual steps work and give "a very basic desktop, not GNOME").
6. No report found of Hyprland, Sway or any wlroots compositor running on Xavier/Orin with GPU acceleration. Searches ("Hyprland Jetson", "sway Xavier", "wlroots Jetson") only returned items 1-2 above. Absence is not proof.

Aquamarine (Hyprland's backend) needs the same primitives: a DRM fd from which it builds a GBM allocator, `reopenDRMNode`, and dmabuf render targets ([aquamarine `src/backend/Backend.cpp`](https://github.com/hyprwm/aquamarine/blob/main/src/backend/Backend.cpp), lines ~160-180: "Failed to create an allocator (reopenDRMNode failed)", "Cannot open backend: no allocator available"). Hyprland always requests the headless backend as mandatory and the DRM backend if available ([`src/Compositor.cpp`](https://github.com/hyprwm/Hyprland/blob/main/src/Compositor.cpp) ~lines 315-325), so even headless Hyprland needs a DRM render node.

Nested option (Hyprland as a Wayland client of NVIDIA Weston): same dmabuf-render-target requirement -> expected to fail [INFERENCE]. meta-tegra #1209 tried `WLR_BACKENDS=wayland phoc` and got the same allocator error.

### 1.4 Mainline `tegra-drm` for Tegra194 (display only)

- Initial Tegra194 display support landed in Linux 4.20/4.21; HDMI enabled on the AGX Xavier devkit DT ([Phoronix 2018-11-24](https://www.phoronix.com/news/NVIDIA-Tegra194-421-Display)). **Current master DT** `arch/arm64/boot/dts/nvidia/tegra194-p2972-0000.dts` has `display-hub@15200000`, `dpaux@155c0000/155d0000/155e0000`, `sor@15b00000` (DP0), `sor@15b40000` (DP1), `sor@15b80000` (HDMI, DDC bus + HPD GPIO M2) all `status = "okay"` [VERIFIED from raw.githubusercontent.com, 2026-11-11].
- Mainline `drivers/gpu/drm/tegra` is still maintained: commits dated 2026-07-30 .. 2026-11-06 (GitHub API on torvalds/linux). 2025-11/2026-01 dri-devel thread ([Enable cmu for Tegra186 and Tegra194](https://lists.freedesktop.org/archives/dri-devel/2025-November/534696.html), [Jan 2026 follow-up](http://www.mail-archive.com/dri-devel@lists.freedesktop.org/msg585515.html)): nvdisplay works on Tegra186/194 over HDMI and DisplayPort on 6.14-6.17 but colours are too dark without a CMU/sRGB table (patch not merged as of Jan 2026). So: modeset works, with a known cosmetic bug.
- Real-world Xavier AGX on mainline: Manjaro ARM, mainline kernel, experimental UEFI, Xorg `modeset` driver on `/dev/dri/card0`, falling back to llvmpipe, Mesa `tegra_dri.so` present ([mesa-dev, 2021-07-05](http://www.mail-archive.com/mesa-dev@lists.freedesktop.org/msg223965.html)). Old but it shows the design: KMS display + CPU rendering.
- mainline `tegra-drm` has **no render node** on t194: a KMS-only card. Hyprland on KMS-only hardware needs `modprobe vgem` for a render node (see Hyper-V case in [aquamarine #351](https://github.com/hyprwm/aquamarine/issues/351), 2026-08-06) or the `kms_swrast` path [INFERENCE].
- Mixing mainline `tegra-drm` into the L4T 5.10 kernel (to get standard KMS while keeping `nvgpu`): both want host1x (`nvhost` vs mainline `host1x`); `nvgpu` uses `nvhost` for syncpoints. A 2020 attempt to enable `CONFIG_DRM_TEGRA` on L4T failed to build ([forum 161558](https://forums.developer.nvidia.com/t/jetson-xavier-nx-tegra-udrm-driver-driver-modeset-feature/161558) post 4). Treat as research, not a plan [INFERENCE].

### 1.5 Mesa / GPU drivers for GV11B [VERIFIED]

- Mainline `nouveau`: `nvkm/engine/device/base.c` chipset list has GP10B (0x13b) and GV100 (0x140), **no GV11B**. `nouveau_platform.c` matches only `nvidia,gk20a`, `nvidia,gm20b`, `nvidia,gp10b`. The DT binding `nvidia,gk20a.yaml` and `tegra194.dtsi` do list `nvidia,gv11b` (`gpu@17000000`), so the node exists and nothing binds it.
- Upstream firmware: `linux-firmware/nvidia/` has `gk20a gm20b gp10b gv100 tegra194 ...` but **no `gv11b`**; NVIDIA ships those blobs only in `nvidia-l4t-firmware`. 2019 bring-up was announced and never completed ([Phoronix 2019-09-17](https://www.phoronix.com/news/NVIDIA-Nouveau-GV11B-Volta-Xav), prep patches by Thierry Reding; "don't expect the open-source support to be particularly useful").
- **NVK correction:** current Mesa docs say NVK supports "Kepler and later GPUs up to and including Ada, plus consumer Blackwell"; OpenGL via Zink is default only for Turing+ ([docs.mesa3d.org/drivers/nvk](https://docs.mesa3d.org/drivers/nvk.html), Mesa 26.2 era). The premise "Turing+ only" is outdated. It does not help: NVK needs a kernel `nouveau` that drives the GPU, and none drives GV11B. NVK lists `NVK_DEBUG=coherent` "applies to Tegra devices" (GM20B/GP10B).
- Mesa Gallium `tegra` = renderonly/kmsro scanout wrapper for `tegra-drm`; no Tegra194 3D. Software rendering = `llvmpipe`.
- X11 Mesa: `glamor` refuses llvmpipe ("Refusing to try glamor on llvmpipe"), so an X11 desktop on mainline Xavier is CPU-composited too.

### 1.6 X11 as fallback [VERIFIED]

NVIDIA's supported desktop: `nvidia_drv.so` + GLX on GPU, started with `sudo -b X -ac -noreset -nolisten tcp` ([R35.6.1 X doc](https://docs.nvidia.com/jetson/archives/r35.6.1/DeveloperGuide/SD/WindowingSystems/XWindowSystem.html)); `AllowEmptyInitialConfiguration` lets X start with no monitor, but then you get the NVIDIA logo only ([forum 264784](https://forums.developer.nvidia.com/t/headless-configurations-with-remote-opengl-accelerated-desktop-jetson-xavier/264784), Xavier NX 2023-08). Recipes: HDMI dummy plug (recommended by forum regulars and [ProventusNova 2026-04](https://proventusnova.com/blog/jetson-remote-desktop-nomachine-vnc-headless-setup)); `nvidia-xconfig --custom-edid=HDMI-0:/path.bin` (NVIDIA doc); the Orin recipe `ConnectedMonitor`+`CustomEDID` ([Stereolabs](https://docs.stereolabs.com/docs/development/zed-sdk/linux/work-with-nvidia-jetson/virtual-display-headless-mode), Orin only, not verified on Xavier). Xvfb/Xdummy desktops get llvmpipe, not the GPU; VirtualGL cost 1500 -> 40 fps in one report (forum 264784, may have been software GL).

**ABI trap for an Arch userland [VERIFIED numbers, [INFERENCE] conclusion]:** `nvidia_drv.so` is built for the Ubuntu 20.04 X server (xorg-server 1.20.x = video ABI 24.1, [xf86Module.h 1.20.14](https://gitlab.freedesktop.org/xorg/xserver/-/raw/xorg-server-1.20.14/hw/xfree86/common/xf86Module.h)). Arch Linux ARM ships xorg-server 21.1.26-1 = ABI 25.2 ([xf86Module.h 21.1.13](https://gitlab.freedesktop.org/xorg/xserver/-/raw/xorg-server-21.1.13/hw/xfree86/common/xf86Module.h)). The Xorg loader rejects a module with a different major ABI. So an Arch rootfs needs a source-built xorg-server 1.20.x alongside, or the L4T desktop stays in a container/chroot.

## 2. Known issue on THIS board: `tegradc 15200000.display: dc_poll_register 0x41: timeout ... tegra_nvdisp_head_enable, failed head enable`

What the message is: `15200000` is **head0**. On AGX Xavier head0 -> `sor2` -> **HDMI**, head1 -> `sor0` (DP), head2 -> `sor1` (DP) ([NVIDIA R35.6.0 Xavier display doc](https://docs.nvidia.com/jetson/archives/r35.6.0/DeveloperGuide/SD/Kernel/DisplayConfigurationAndBringUp/XavierDisplayconfig.html)). The kernel unblanks the head, then polls display-controller state `0x41` and gives up: "timeout waiting for postcomp init state to promote", "timeout waiting for win assignments to promote", "failed head enable". The head never reaches scanout, so the monitor stays black while the OS is fine.

Matching threads (all `dc_poll_register 0x41`):

| Thread | Board / L4T | Outcome |
|---|---|---|
| [311697](https://forums.developer.nvidia.com/t/agx-xavier-hdmi-working-abnormally-dc-poll-register-0x41-timeout/311697) (2024-10-30) | AGX Xavier R35.6.0, HDMI, sporadic; also `hdmi: edid read failed`, `using fallback edid`, `tegra_edid_read_block(0) returned err -121` | NVIDIA staff WayneWWW: apply the "bypass seamless display" DT patch. |
| [325720](https://forums.developer.nvidia.com/t/agx-xavier-hdmi-working-abnormally-dc-poll-register-0x41-timeout/325720) (2025-03-03) | same user, patch applied 2024-11-10, still reproduces ~1 per 3-4 months; reset restores display | No resolution; unanswered by NVIDIA after patch. |
| [323609](https://forums.developer.nvidia.com/t/display-issue-after-updating-to-l4t-35-6-0/323609) (2025-02-13) | Aetina Xavier NX, 35.4.1 fine, **35.6.0 broken** with a 1024x600 panel plugged at boot | Hot-plug **after boot works**. Disable-seamless + power-domain patch did **not** help for the OP. **Fix: swap `nvidia,dc-connector` between head0/head1 (sor0<->sor1) in `tegra194-p3509-disp.dtsi`** ([post 13, 2025-03-03](https://forums.developer.nvidia.com/t/display-issue-after-updating-to-l4t-35-6-0/323609/13)). Log also shows `hdmi: invalid prod list prod_list_hdmi_board`, `tmds_range_read failed`. |
| [352804](https://forums.developer.nvidia.com/t/the-nx-system-does-not-display-output-from-r35-5-0-to-r35-6-2/352804) (2025-11-27) | Xavier NX custom board, **R35.5.0-35.6.2 broken, R35.4.1 and earlier fine** | Hot-plug sometimes; fixed by the same head0/head1 `dc-connector` swap (post 6, 2025-11-28). |
| [367314](https://forums.developer.nvidia.com/t/cannot-reach-ubuntu-gui-with-jetpack-5-1-5/367314) (2026-04-21) | Xavier NX, JP5.1.2 fine, **5.1.5/5.1.6 only UEFI screen** | Same log flood; poster planned the swap. |

Documented mechanism ([NVIDIA doc, "Limitations with Seamless Display"](https://docs.nvidia.com/jetson/archives/r35.6.0/DeveloperGuide/SD/Kernel/DisplayConfigurationAndBringUp/XavierDisplayconfig.html)): bootloader (UEFI) initialises the display for the splash on **head0 only** ("splash will show up only on the monitor connected to first head (head0). On AGX/NX HDMI is mapped to head0"). Seamless on head0 has "a known issue of boot failure with crash in kernel, reproduction rate very low". Workarounds in the doc: (1) `disable-seamless = <1>` on the four display nodes in `tegra194-soc-base.dtsi` ("has been in the BSP by default since release 35.5.1"), (2) make `disp`, `dispb`, `dispc` power domains `GENPD_FLAG_ALWAYS_ON` (patch to `drivers/soc/tegra/powergate-bpmp.c`, not in the BSP), (3) swap the head0/head1 connector mapping so a DP SOR owns head0.

Observation worth recording: the regressions in 352804 and 323609 start **exactly at R35.5.x / 35.6.x**, the releases that made `disable-seamless` default [INFERENCE: causal link not proven, but the timing matches]. Our board runs R35.6.5.

### Hypotheses for this board, ranked

| # | Hypothesis | Evidence | Cheap test (no boot-chain change) |
|---|---|---|---|
| H1 | HDMI on head0 fails to be enabled by the kernel after the UEFI handoff / with `disable-seamless` (R35.5+ regression). | 323609, 352804, 367314 (swap fixed 2 of 3); our log names head0; flash-playbook 6c: "UEFI logo, then black". | Plug a monitor into the **USB-C DP-alt port (head1/head2)** on the running board and watch `dmesg -w`. If DP lights up while HDMI fails, H1 confirmed. |
| H2 | HDMI DDC/EDID read fails (cable/adapter/KVM), leading to fallback EDID and bad mode. | 311697: `edid read failed`, `-121`; 323609: `can't get adapter for ddc bus 3`. | `dmesg | grep -E 'hdmi:|edid|extcon'` during a hot-plug cycle; try another cable/monitor, or a known-good dummy plug. |
| H3 | Display power-domain race (genpd `disp*`). | NVIDIA's own patch #2; mixed reports. | Not testable without a kernel change; low priority. |
| H4 | Monitor-specific fbcon pixel-clock bug (8 monitors listed). | NVIDIA doc section 1; staff said the `nv-enable-hard-coded-kernel-boot-display-mode.sh` is "not related" in 323609. | Check monitor model against the doc list. Low. |
| H5 | `efifb` handoff / `video=efifb:off`. | **Disproved as a mechanism**: the L4T kernel registers its own `tegradc ... fb registered` fbdev (323609 log); there is no efifb in play. [INFERENCE: not seen in our kernel config.] | Skip. |
| H6 | "No monitor at boot" | The reverse: failure happens **with** a monitor at boot; hot-plug after boot worked for one user (323609 post 4). | Boot without a monitor, plug in later (requires a reboot: not allowed by repo rules, so rely on the live hot-plug test H1 instead). |

Fixes in order of invasiveness: DP instead of HDMI (free), dummy plug or EDID (cheap), DT head/SOR swap in `tegra194-p2822-disp.dtsi` (AGX; example diff in NVIDIA doc) = needs a DTB/kernel deploy and an ADR (it touches the boot chain; ADR 0003 lesson), genpd patch = kernel rebuild.

Impact on the project: a black monitor does not block the OS; for a headless Omarchy-lite the display bug is irrelevant. It only matters for a physical X11 desktop.

## 3. Headless and remote alternatives

| Option | GPU? | Works on L4T Xavier? | CPU/other cost | Notes |
|---|---|---|---|---|
| **SSH + tmux + Omarchy CLI parts** | n/a | Yes | ~0 | Everything non-Hyprland in Omarchy (shell, nvim, tmux, git tooling). Delivers most of the dev value. |
| **Sway headless + `wayvnc`** (`WLR_BACKENDS=headless WLR_RENDERER=pixman`) | No | Very likely: no DRM, no GL ([wayvnc README](https://github.com/any1/wayvnc): "The Wayland session may be a headless one") | pixman is single-thread CPU compositing | Arch ARM packages `sway`, `wayvnc` 0.10.2-1 exist (https://archlinuxarm.org/packages/aarch64/wayvnc, built 2026-10-02). |
| **Hyprland headless + llvmpipe + `wayvnc`** | No | Needs a DRM fd for Aquamarine's GBM allocator (see 1.3). Works headless in a VM with patches or `vgem` | llvmpipe uses all cores; one report: delivered only 3-13 fps at 1080p with low CPU in Hyper-V ([aquamarine #351](https://github.com/hyprwm/aquamarine/issues/351), open, 2026-08-06); patched build measured 58-60 fps for a trivial `wl_shm` client ([timsonner/aquamarine-swrender](https://github.com/timsonner/aquamarine-swrender), Hyprland 0.56.2 + Aquamarine 0.15.1, unmerged patches) | Omarchy's own recipe: `hyprctl output create headless VNC-1; hyprctl keyword monitor "VNC-1,1920x1080@60,auto,1"; wayvnc -o VNC-1 0.0.0.0 5900` ([omarchy discussion #1284](https://github.com/omacom/omarchy/discussions/1284), 2025-08-29; users report workspace-switch glitches with a physical monitor present). Arch ARM has `hyprland` 0.57.2-1 (built 2026-11-09), `aquamarine` 0.16.0-1 (built 2026-11-02). Whether 0.57/0.16 already contains the swrender fix is unverified. |
| **Weston headless / NVIDIA Weston 6.0** | Weston-NVIDIA: yes (NVGBM GL) | Yes, documented | low | No tiling; not Omarchy-like. Useful as a GPU-compositor sanity check (`weston-simple-egl`). |
| **Xvnc/TigerVNC + i3/bspwm/xfce** | llvmpipe | Yes | CPU | Proven pattern, many Jetson guides ([ProventusNova](https://proventusnova.com/blog/jetson-remote-desktop-nomachine-vnc-headless-setup)). |
| **NoMachine ARM64 .deb** | via X11 + dummy plug | Yes | low | Recommended by Jetson integrators; needs an X session (Xorg nvidia DDX) which needs a "display" -> dummy plug. |
| **Sunshine/Moonlight** | encode only | Questionable | Sunshine encoders: NVENC (desktop), VAAPI, software x264. I found **no** Jetson V4L2 (`nvv4l2`) path in Sunshine. | Not recommended. |
| **Selkies/pixelflux** | **Jetson V4L2 encoder (H.264/H.265/AV1)** per README | Unverified on Xavier (written against JetPack libs) | encode offloaded to the Tegra encoder | Captures Wayland hosts via `ext-image-copy-capture-v1`/`zwlr-screencopy-v1`; the only hardware-encode remote-desktop stack I found that names Jetson ([pixelflux](https://github.com/selkies-project/pixelflux), mirror of selkies `crates/pixelflux`). |

Hardware encode exists on this SoC: AGX Xavier (32 GB) lists "2x 4K60 (H.265/H.264), 12x 1080p60" encode and the L4T firmware ships `nvhost_nvenc070.fw` ([NVIDIA Jetson AGX Xavier page](https://www.nvidia.com/en-us/autonomous-machines/embedded-systems/jetson-agx-xavier/); parsed `nvidia-l4t-firmware`). So `gst-launch ... nvv4l2h264enc` can offload H.264/H.265, which wayvnc cannot use (wayvnc encodes on the CPU with its own codecs) [INFERENCE for wayvnc].

CPU cost on 8 Carmel cores: no Xavier llvmpipe/Hyprland benchmark exists that I could find. Carmel is competitive with low-power x86 on threaded work: it ranked first in Golang and x264 and beat a Celeron J3455 on SciMark ([Phoronix Carmel review, 2019-02-09](https://www.phoronix.com/review/nvidia-xavier-carmel/3)). llvmpipe on such a CPU is "fine for desktop, not for gaming" (long-standing Phoronix verdict, [2012](https://www.phoronix.com/news/MTA0MjU)). **[INFERENCE, to be measured]:** a damage-driven 1080p terminal/tmux/neovim workload under Sway-pixman or Hyprland-llvmpipe with blur/shadows/animations off should use well under one core; full-screen animation or video will use several. Competing with CUDA inference for the same 8 cores and the same 137 GB/s LPDDR4x bus is the real risk: it must be benchmarked with llama.cpp running (tokens/s drop).

## 4. What can be reused as-is

- NVIDIA userland for X11 + GL on GPU: `nvidia-l4t-3d-core`, `-x11`, `-gbm`, `-wayland`, `-weston` (all arm64 debs at the t194 repo above). Display/GL via NVIDIA's closed stack is the only GPU-accelerated graphics path on Xavier.
- Documented NVIDIA recipes: Weston manual launch, `nvidia-xconfig --custom-edid`, display DT swap diffs (R35.6.x docs).
- Mainline `tegra-drm` + DT nodes for AGX p2972 (if a mainline-kernel variant ever happens): already enabled upstream.
- Arch Linux ARM aarch64 packages: `hyprland` 0.57.2-1, `aquamarine` 0.16.0-1, `sway`, `wayvnc` 0.10.2-1, `mesa` 26.2.6-1, `xorg-server` 21.1.26-1 (https://archlinuxarm.org/packages/aarch64/).
- Omarchy's WayVNC recipe (discussion #1284).
- NVIDIA's `/lib/firmware/gv11b` blobs (for `nvgpu`, which we keep anyway).
- OE4T meta-tegra (pushed 2026-11-11) and jetpack-nixos (pushed 2026-11-10) as references for packaging the L4T graphics stack on non-Ubuntu userlands; neither ships a wlroots compositor solution (#1209 closed with no fix).

## 5. What must be ported or built (and effort)

Effort in person-days (pd), 1 pd = one focused engineer-day. Ranges are [INFERENCE] unless a source is named.

| Item | Needed for | Effort | Confidence |
|---|---|---|---|
| Diagnose/fix HDMI head0 (H1/H2 tests, then optional DT swap or genpd patch with ADR) | physical monitor on L4T | 1-3 pd tests; +3-6 pd if DTB/kernel deploy + recovery rehearsal | medium |
| Software-rendered remote desktop on L4T kernel (Sway-pixman + wayvnc), Arch rootfs/chroot | Omarchy-lite remote | 1-3 pd | high |
| Same with Hyprland-llvmpipe (rebase swrender patches, or get a render node via `vgem` if the kernel allows) | Hyprland UX remotely | 3-8 pd; blocked on patch rebase risk | medium |
| X11 + GPU GL desktop in an Arch userland (source-build xorg-server 1.20.x for ABI 24.1, wire `nvidia_drv.so`, dummy plug/EDID, tiling WM i3/bspwm replacing Hyprland) | monitor or NoMachine with GPU GL | 5-10 pd | medium |
| NVIDIA-Weston-6.0-based desktop (no tiling) | monitor, GPU GL | 2-4 pd | medium |
| New Aquamarine/wlroots backend for NVIDIA `nvdc` + EGLStreams (no dmabuf render targets, no `drmIsKMS`) | GPU Hyprland/Sway on L4T | 40-100 pd, research-grade, may be infeasible: Hyprland's renderer assumes dmabuf-renderable GBM buffers (354817) | low |
| Mainline-kernel variant: Hyprland on `tegra-drm` HDMI/DP + llvmpipe (CMU patch, `vgem`) | monitor Hyprland, no CUDA | 5-10 pd on top of the kernel bring-up owned by another report | medium |
| GV11B nouveau support (chipset, ACR/PMU/FECS/GPCCS firmware loading, MMU, GR) + Mesa NVK/Zink | GPU Hyprland on mainline | 250+ pd (12+ person-months), open-ended; also blocked on redistributable GV11B firmware and still gives no CUDA | low |
| Hybrid kernel: mainline `tegra-drm` + `nvgpu` on one host1x | standard KMS + CUDA | 20-40 pd research (host1x/nvhost conflict), uncertain | very low |

## 6. Risks and blockers

1. **Closed userland** (`libnvidia-eglcore`, `nvidia_drv.so`, `libdrm_nvdc`, NVGBM) defines what graphics can do; NVIDIA scoped Jetson Wayland to Weston samples ("not supported" otherwise, forum 354817). No fix is in our hands.
2. **ABI/glibc mismatch** of Ubuntu-20.04-built L4T libs inside an Arch userland (glibc, Xorg ABI 24.1 vs 25.2). Shared with the userland-port report.
3. **Display DT/kernel changes touch the boot chain** (DTB, kernel): repo rules + ADR 0003 (UEFI retry counter) require an ADR and a recovery plan.
4. **Resource contention:** a software desktop competes with CUDA/llama.cpp for CPU cores and LPDDR4x bandwidth.
5. **Aquamarine/Hyprland drift:** swrender patches target Hyprland 0.56.2/Aquamarine 0.15.1; Arch ARM ships 0.57.2/0.16.0 (verify). Hyprland needs gcc 15, wayland-protocols/wayland 1.25 in that repo's build notes (building from source on a 8-core Carmel would take ~hours: their 4-vCPU x86 VM needed ~862 s with JOBS=2 [timsonner build table]).
6. Mainline display has a colour/CMU bug (patch pending) [dri-devel 2025-11/2026-01].
7. Unknown: which physical port/monitor was used when the board stayed black; `dmesg` capture of EDID lines is missing from the repo.

## 7. Recommended next experiments (ordered; none changes boot chain, kernel, modules, nvpmodel, rootfs)

All of Exp 0 is read-only. Exp 1-2 install only into a new directory (`/srv/alarm`) and run in `systemd-nspawn`; delete it afterwards. Nothing writes to `/boot`, `/etc/nv*`, modules or UEFI vars. **Ask Main before any `modprobe` or `sudo X`.**

### Exp 0 - capture display facts (read-only, ~10 min)
```
dmesg -T | grep -E 'tegradc|nvdisp|hdmi|dp:|edid|extcon|fb registered' | tail -n 120
grep -H . /sys/class/extcon/*/name /sys/class/extcon/*/state 2>/dev/null
ls -l /dev/dri /dev/tegra_dc_* /dev/nvhost-* /dev/nvmap 2>&1 | head -30
lsmod | grep -E 'tegra_udrm|nvgpu|nvmap|tegradc|nvhost|host1x'
find /proc/device-tree -name 'disable-seamless' -o -name 'nvidia,dc-connector' | head
dtc -I fs -O dts /proc/device-tree 2>/dev/null | grep -B3 -A8 'nvidia,dc-connector'   # apt: device-tree-compiler
dpkg -l nvidia-l4t-3d-core nvidia-l4t-x11 nvidia-l4t-wayland nvidia-l4t-gbm nvidia-l4t-weston xserver-xorg-core libdrm2 2>&1 | grep -E '^(ii|dpkg)'
systemctl is-active gdm3 lightdm
cat /sys/class/graphics/fb0/name /sys/class/graphics/fb0/virtual_size 2>&1
```
Decisions: `disable-seamless` present? Which SOR is head0? Is `tegra_udrm` loaded? Does `/dev/dri` exist? (If `/dev/dri` is absent, Hyprland headless needs the swrender patches or `vgem`.)

### Exp 0b - live hot-plug test (no reboot, no mutation)
Run `dmesg -w` over SSH; plug the monitor into **USB-C DP-alt** (head1/2) and then HDMI (head0). Record: `hdmi: edid read failed`, `plugged`, `failed head enable`, and whether the picture appears. Confirms/refutes H1/H2 (section 2). A known-good HDMI dummy plug is a cheap hardware control.

### Exp 1 - software Wayland desktop headless (userland only, 0.5-1 day)
```
sudo apt install -y systemd-container libarchive-tools          # Ubuntu 20.04 on the board
curl -LO http://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz
sudo mkdir -p /srv/alarm && sudo bsdtar -xpf ArchLinuxARM-aarch64-latest.tar.gz -C /srv/alarm
sudo systemd-nspawn -D /srv/alarm                                 # shell, not --boot
# inside:
pacman-key --init && pacman-key --populate archlinuxarm
sed -i 's/^CheckSpace/#CheckSpace/' /etc/pacman.conf
pacman -Syu --noconfirm sway wayvnc foot tmux grim mesa mesa-utils hyprland pciutils
mkdir -m700 /tmp/xdg; export XDG_RUNTIME_DIR=/tmp/xdg
# 1a: wlroots, no GL, no DRM
WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 sway &
sleep 3; WAYLAND_DISPLAY=wayland-1 wayvnc 0.0.0.0 5900 &
WAYLAND_DISPLAY=wayland-1 foot &
# connect a VNC client to <board>:5900; measure: mpstat -P ALL 1 60, pidstat -p $(pgrep sway),$(pgrep wayvnc) 1 60
```
Then 1b: `LIBGL_ALWAYS_SOFTWARE=1 GALLIUM_DRIVER=llvmpipe Hyprland` plus Omarchy's `hyprctl output create headless VNC-1` recipe; expect "no allocator"/"no drm device" without a render node -> then either apply [aquamarine-swrender](https://github.com/timsonner/aquamarine-swrender) patches (build in the container) or stop. Record fps with `scripts/measure-fps.sh` from that repo, CPU per core, and **llama.cpp tokens/s with and without the session running**.

### Exp 2 - GPU check of the stock NVIDIA graphics stack (userland only, optional)
Inside L4T (not Arch): `weston-simple-egl`-class tests need `modprobe tegra-udrm` + a display, so skip until approved. Cheap alternatives that need no module and no display: `eglinfo` (`mesa-utils-extra`) with `EGL_PLATFORM=device`, and `vulkaninfo | grep -E 'VK_EXT_image_drm_format_modifier|VK_KHR_external_memory_fd|VK_EXT_external_memory_dma_buf|VK_EXT_queue_family_foreign'` to learn whether wlroots' Vulkan renderer could even apply (needs those extensions).

### Exp 3 - X11 + GPU GL (needs Main approval; display attached)
`sudo -b X -ac -noreset -nolisten tcp :9` with a dummy plug or DP monitor, then `DISPLAY=:9 glxinfo -B` should report NVIDIA, not llvmpipe. Only after Exp 0b shows a head that enables.

### Stop conditions
- Exp 1a fails -> no headless Wayland path; fall back to Xvnc + i3 or just SSH/tmux.
- 1a works but CPU > ~2 cores for idle desktop or llama.cpp tokens/s drops > 10% with the session open -> keep the desktop optional, not default.
- Do not invest in GPU Hyprland on Xavier unless NVIDIA changes the dmabuf-FBO behaviour (re-check forum 354817 and R35.6.x/R36 release notes yearly).

## 8. Source list (all fetched 2026-11-11 unless noted)

NVIDIA docs: [Weston R35.6.1](https://docs.nvidia.com/jetson/archives/r35.6.1/DeveloperGuide/SD/WindowingSystems/WestonWayland.html), [X Window R35.6.1](https://docs.nvidia.com/jetson/archives/r35.6.1/DeveloperGuide/SD/WindowingSystems/XWindowSystem.html), [Xavier display R35.6.0](https://docs.nvidia.com/jetson/archives/r35.6.0/DeveloperGuide/SD/Kernel/DisplayConfigurationAndBringUp/XavierDisplayconfig.html), [Jetson Linux 35.6.5](https://developer.nvidia.com/embedded/jetson-linux-r3565), [AGX Xavier specs](https://www.nvidia.com/en-us/autonomous-machines/embedded-systems/jetson-agx-xavier/). Forum threads: 311697, 325720, 323609, 352804, 367314, 354817, 333346, 263826, 291819, 161558, 123797, 264784, 263892 (all forums.developer.nvidia.com/t/<id>). GitHub: OE4T/meta-tegra#1209, OE4T/linux-tegra-5.10#15, hyprwm/aquamarine#351, timsonner/aquamarine-swrender, omacom/omarchy#1284, any1/wayvnc, selkies-project/pixelflux. Kernel/Mesa: torvalds/linux `tegra194-p2972-0000.dts`, `tegra194.dtsi`, `nouveau_platform.c`, `nvkm/engine/device/base.c`, `nvidia,gk20a.yaml`; kernel-firmware `nvidia/` dir listing; [Mesa NVK](https://docs.mesa3d.org/drivers/nvk.html); dri-devel Nov 2025 / Jan 2026 CMU thread; [mesa-dev 2021 Xavier](http://www.mail-archive.com/mesa-dev@lists.freedesktop.org/msg223965.html); Phoronix 2018/2019 articles. Debs unpacked: `nvidia-l4t-{x11,gbm,wayland,weston,3d-core,firmware}` 35.6.5-20260701022834.

Project activity (GitHub `pushed_at`, checked 2026-11-11): OE4T/meta-tegra 2026-11-11, anduril/jetpack-nixos 2026-11-10, OE4T/linux-tegra-5.10 2026-02-05; Arch ARM `hyprland` build 2026-11-09. torvalds/linux `drivers/gpu/drm/tegra` commits through 2026-11-06.
