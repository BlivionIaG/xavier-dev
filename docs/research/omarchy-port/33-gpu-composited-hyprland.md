# 33 — GPU-composited Hyprland on the Xavier (GV11B through NVIDIA EGL)

Status: **PHASE 1 complete (off-board, zero board contact). PHASE 2 (board runs) not started: it waits for Main's "BOARD GO".**
Date: 2026-11-13. Author: GpuComposite. Scope: D06 (GPU-accelerated desktop), ADR 0016 (Proposed).

**What is verified, and what is not.** Verified in Phase 1: the source trace below (read from the exact versions installed on the board, aquamarine 0.16.0 / Hyprland 0.57.2 / hyprutils 0.14.3), that the patch series applies to pristine aquamarine v0.16.0 and reproduces the working tree byte for byte, the session wrapper's guard logic (`tests/session_test.sh`, 8 checks, ran on the dev host), and what the aarch64 container build of §8 reports. **Nothing that touches the GPU, EGL, KMS or the board has been run.** Every statement about runtime behaviour of NVIDIA EGL/GBM is from report 28's measurements or is labelled `[INFERENCE]`. Effort and odds in §6 are re-estimates from reading the code, not measurements.

## 1. Where we start

Hyprland 0.57.2 + aquamarine 0.16.0 render on Mesa llvmpipe (`MESA_LOADER_DRIVER_OVERRIDE=kms_swrast`, `/etc/xdg/uwsm/env.d/50-xavier-jetson`) because Mesa has no GV11B driver. At 4K60 that is ~95 % of all cores (reports 10/18). Report 28 measured that NVIDIA's R36.5.2 EGL 1.5 / GLES 3.2 stack ("NVIDIA Tegra Xavier (nvgpu)") runs from a private dir (`~/dsp-egl`) and that a dma-buf → EGLImage → texture → FBO path is `GL_FRAMEBUFFER_COMPLETE`. Three blockers were named: scanout modifiers do not intersect, EGL display creation fails on card1 (works on renderD128), `DRM_CAP_SYNCOBJ_TIMELINE = 0`.

## 2. Evidence trace (source-grounded; paths relative to the upstream trees at the installed versions)

### 2.1 How aquamarine renders and scans out (0.16.0)

| Fact | Where |
|---|---|
| Explicit device list: `AQ_DRM_DEVICES` is split on `:`, each entry `canonical()`-ised, so the stable `/dev/dri/by-path/platform-13e00000.host1x-card` link works and keeps simpledrm (card0 when the TV is on) out | `src/backend/drm/DRM.cpp:203-253` |
| Other switches that exist: `AQ_NO_MODIFIERS` (`:745`), `AQ_NO_ATOMIC` (`:751`), `AQ_MGPU_NO_EXPLICIT` (`:2453`, `:2709`), `AQ_FORCE_LINEAR_BLIT` (`src/allocator/GBM.cpp:143`), `AQ_NO_KMS_REQUIREMENT` (`src/backend/Session.cpp:~280`) | as listed |
| `primary` is non-null only for **secondary** GPUs; `shouldBlit() = primary && rendererRequired` | `DRM.cpp:858-860` |
| The single-GPU primary backend gets its renderer in `initMgpu()` / `onReady()` via `CDRMRenderer::attempt(backend, fd)` | `DRM.cpp:862-900`, `:1535-1560` |
| The allocator is a GBM device on `reopenDRMNode(fd)`, which first tries an **empty DRM lease** on the master fd (a primary-node fd) and only falls back to a render node if the lease fails with EINVAL/EOPNOTSUPP | `src/backend/Backend.cpp:330-347` |
| The renderer picks its EGL device by `eglQueryDevicesEXT` + `EGL_DRM_DEVICE_FILE_EXT` against `drmGetDevice()` nodes (`drmDeviceHasName`), else "no matching devices found" | `src/backend/drm/Renderer.cpp:172-270` |
| `loadGLProc()` `abort()`s when ANY of eglGetPlatformDisplayEXT, eglCreateImageKHR, eglDestroyImageKHR, eglQueryDmaBufFormatsEXT, eglQueryDmaBufModifiersEXT, glEGLImageTargetTexture2DOES, glEGLImageTargetRenderbufferStorageOES, eglDestroySyncKHR, eglWaitSyncKHR, eglCreateSyncKHR, eglDupNativeFenceFDANDROID, glReadnPixelsEXT (+ eglQueryDevicesEXT/eglQueryDeviceStringEXT for the device platform) is missing | `Renderer.cpp:125-132`, `:420-434` |
| `verifyDestinationDMABUF` compares the modifier against the EGL format table and rejects only `external && modifier != INVALID(0)`, i.e. a LINEAR (0) external-only entry **passes**. `blit()` tries a GPU render into the destination and, on failure, falls back to a CPU `glReadnPixelsEXT` copy that is sticky per buffer (`CDRMRendererBufferCPUOnlyAttachment`) | `Renderer.cpp:1186-1204`, `:1005-1100` |
| Dumb buffers carry modifier 0 = LINEAR (not INVALID) | `src/allocator/DRMDumb.cpp`, `SDMABUFAttrs` default |
| Buffer imported to KMS with `AddFB2WithModifiers` when the modifier is not INVALID, else `AddFB2` | `DRM.cpp:3470-3490` |
| GBM bug: after a modifier-less allocation `attrs.modifier` is left INVALID | `src/allocator/GBM.cpp:226` area |
| `commitCapabilities()` returns 0 when `cpuCopyFallback` is set (no async/queued commit with a CPU copy) | `DRM.cpp:3107-3118` |

### 2.2 What Hyprland demands of the stack (0.57.2)

* Hyprland has **its own** EGL display in the compositor process: `CHyprOpenGLImpl::CHyprOpenGLImpl` takes the render node fd (`drmRenderNodeFD`) and calls `eglDeviceFromDRMFD()` (`src/render/OpenGL.cpp:243-290`, device platform, same `EGL_DRM_DEVICE_FILE_EXT` ↔ `drmGetDevice` match). Only when no device matches does it fall back to `gbm_create_device(openRenderNode(fd))` + the GBM platform (`OpenGL.cpp:340-364`) and `RASSERT`s if that fails too. **Consequence:** the NVIDIA EGL device's DRM file name must be one of card1/renderD128 of the tegra-drm device. If it is not, Hyprland would take the GBM fallback with the *system* Mesa libgbm (we scope the NVIDIA GBM backend to aquamarine only) and probably crash at start. G0.1 (`egl_probe`) answers this with the same match logic; the wrapper's crash-loop guard turns such a crash into a return to the software session.
* `eglDupNativeFenceFDANDROID` is `RASSERT`ed present (`OpenGL.cpp:314-318`); explicit sync is enabled only if the extension string has `EGL_ANDROID_native_fence_sync` (`:394-399`, fallback `glFinish`).
* The `wp_linux_drm_syncobj` protocol is advertised only when `DRM_CAP_SYNCOBJ_TIMELINE` is non-zero on the card or render node fd (`src/Compositor.cpp:362-385`). With the cap at 0 it is simply not offered, clients use implicit sync / `glFinish`: **blocker 3 does not prevent the compositor from running**, it only removes explicit sync for GL clients.
* HW cursor: `cursor:no_hardware_cursors` (default 2 = auto) and `cursor:use_cpu_buffer` (default 2) (`src/config/values/ConfigValues.cpp:698,721`; Omarchy 4.5 / Hyprland 0.57 use a **Lua** config: `hl.config({ cursor = {...} })`).

### 2.3 How NVIDIA R36.5.2 fits (report 28 measurements; not re-measured)

* GBM backend `tegra` allocates XR24 SCANOUT|RENDERING with modifier `0x3000000004fe014` (block-linear, kind 0xfe). EGL renderable XR24 modifiers are kind 0xfe `0x3000000000fe010..15`, `0x3000000004fe010..15` and compressed kind 0xdb `0x3000000008db010..15`, `0x300000000cdb010..15`; **LINEAR is external-only** in the EGL table.
* Planes (pre-0402 measurement): LINEAR + `NVIDIA_16BX2_BLOCK(0..5)` (kind 0) only; cursor planes 64x64 AR24.
* **New finding from reading the series:** `xavier_os/kernel-mainline/patches/oot/series` already contains **0402** (kind-0xfe block-linear modifiers, report 28's proposed patch) and 0405 (CMA leak fix), 0406 (HDMI termadj). So `xavier3` may already advertise the kind-0xfe modifier on the planes, in which case blocker 1 is not a blocker for **direct scanout** of NVIDIA's own bo. `[INFERENCE]` until `dmabuf_probe` prints the plane `IN_FORMATS` and T6 (`AddFB2`) result.
* Stack facts: no `libnvidia-egl-wayland`, no EGL wayland platform in R36.5.2; EGL exts include `EGL_ANDROID_native_fence_sync`, `EGL_KHR_fence_sync/wait_sync`, `EGL_EXT_image_dma_buf_import(+_modifiers)`, `EGL_IMG_context_priority`; GL has `GL_OES_EGL_image(_external)`, `GL_EXT_read_format_bgra`, `GL_EXT_robustness`. The string "EGL_ANDROID_native_fence_sync EGLSyncs not supported" exists in the library, so whether `eglDupNativeFenceFDANDROID` returns a real fd is a G0 question (`egl_probe` tests it).
* NVIDIA libs have no RUNPATH: `LD_LIBRARY_PATH` must be set at process start. All their file names are unique vs system libs, so children inheriting it is benign.
* Mesa with `LIBGL_ALWAYS_SOFTWARE` lists only its software device (that is the existing "no matching devices found" seen by aquamarine) which confirms EGL device enumeration is aggregated across glvnd vendors: a private vendor dir holding **only** NVIDIA's JSON gives the compositor NVIDIA devices only.

## 3. The three blockers, re-analysed

1. **Scanout modifiers.** Two routes. (A) *Direct:* render-node GBM allocation of a kind-0xfe bo, `AddFB2WithModifiers` on the plane. Possible only if 0402 is live in `xavier3` (series says yes) and tegra-drm takes the NVIDIA-allocated bo (T6). Test first, stock aquamarine + render-node GBM. (B) *Scanout copy (guaranteed path):* render into render-only NVIDIA GBM buffers, copy into KMS **dumb LINEAR** buffers, scan those out. Upstream already has this machinery for EVDI/multi-GPU (`blit()`: GPU render into the linear dumb buffer if EGL can import it, else CPU readback). Patch 0001 extends it to a primary Tegra backend.
2. **EGL on card1 vs renderD128.** Patch 0003 makes the allocator use the render node (skips the lease); patch 0001 adds the GBM-platform EGL fallback in `initMgpu`/`onReady`; Hyprland already has its own device-then-GBM fallback (§2.2). The open risk is Hyprland's own device match (above).
3. **Syncobj timeline = 0.** Not fatal (§2.2). Scanout copy waits for the copy on the CPU (poll on the copy fence), so KMS never needs a GPU fence. Optional kernel patch 0410 (`DRIVER_SYNCOBJ_TIMELINE` in tegra-drm `driver_features`; the OOT submit code uses `drm_syncobj_find_fence/find/replace_fence` only) is a **proposal, not in the kernel series**, needed only for explicit sync of GL clients (G3).

## 4. What was built in Phase 1 (`xavier_os/gpu-composite/`)

All behaviour is env-gated; with no variable set aquamarine behaves exactly like upstream.

* `patches/aquamarine/0001-…scanout-copy-mode.patch`: `AQ_BACKEND_GPU_DRIVER_TEGRA` (`driverFromName("tegra")`), `CDRMBackend::scanoutCopy()`, `shouldBlit()` extended, dumb allocator for the copy target (output **and** cursor swapchains), CPU poll on the copy fence, `commitCapabilities` 0 in copy mode, EGL GBM-platform fallback, `AQ_SCANOUT_COPY=off|auto|cpu|gpu`, `AQ_COPY_STATS=1` (one DEBUG line per 120 copies with avg/max ms), unit test `tests/ScanoutCopy.cpp`.
* `0002`: render-only GBM swapchain (`renderOnlyModifiers(RENDERABLE, format)`, no scanout flag) and `AQ_GBM_QUERY_MODIFIER` (fixes the INVALID-after-modifierless-alloc bug). `0003`: allocate from the render node (`AQ_GBM_RENDER_NODE`, implied by copy mode). `0004`: `AQ_SCOPE_EGL_VENDOR_DIRS`, `AQ_SCOPE_EGL_PLATFORM_DIRS`, `AQ_SCOPE_GBM_BACKENDS_PATH` applied with an RAII `CScopedEnv` only around aquamarine's own EGL/GBM init, so NVIDIA's vendor environment never reaches Xwayland or Mesa clients.
* `pkgbuilds/aquamarine-xavier-gpu`: candidate package, prefix `/opt/xavier-gpu`, ships only `libaquamarine.so.15*` + licence, no `provides`/headers, so `pacman` never replaces `/usr/lib/libaquamarine`. The repo's package pipeline is untouched.
* `tests/`: `egl_probe` (G0.1), `copy_bench` (G0.2), `dmabuf_probe` (G0.3), `kms_present` (G0.4), `aq_gpu_test` (G1, aquamarine-only compositor), `session_test.sh`.
* `session/`: `env.sh`, `setup-private-dirs.sh` (writes our own NVIDIA-only `egl_vendor.d/10_nvidia.json` with an absolute path), `xavier-gpu-session` (wrapper with guards + crash-loop fallback), `install-session.sh` (extra SDDM entry `omarchy-gpu`, dry-run by default). `scripts/`: `build*.sh` (build-host container), `fetch-r36-gl.sh` (recipe to extract the R36.5.2 debs into a private tree, no NVIDIA bytes in git), `metrics.sh`, `phase2.sh`.
* **Hyprland is not patched.**

## 5. Experiment ladder with decision gates

| Rung | What | Needs | Pass criterion | If it fails |
|---|---|---|---|---|
| **G0.1** `egl_probe` | EGL/GBM requirements of aquamarine+Hyprland; device names; native fence export; modifier/external-only table; renderD vs card | board, no DRM master, desktop may run | all `AQ_REQUIRED_PROCS` present; a device whose DRM file is card1 or renderD128 (Hyprland match); a real fd from `eglDupNativeFenceFDANDROID` | no device match → stop: Hyprland would crash (needs a Hyprland patch or a global `GBM_BACKENDS_PATH`, new decision). Fence export unsupported → Hyprland falls back to `glFinish`, acceptable |
| **G0.2** `copy_bench` | render + GPU copy / CPU copy cost at 1080p and 4K, damage 5 % | same | numbers R / C1..C4 recorded; 4K copy < 8 ms or GPU copy path works | CPU copy too slow at 4K → 1080p only for the GPU session |
| **G0.3** `dmabuf_probe` | import dumb LINEAR / heap / GBM bo as EGLImage, render into it, `AddFB2` | same | T4/T5 on the dumb LINEAR dmabuf pass (= GPU copy path); T6 on a kind-0xfe bo (= direct scanout path A) | T4 fails on LINEAR → CPU copy only; T6 fails → no path A |
| **G0.4** `kms_present` | present cpu / gpu / direct on the real HDMI output, optional DC CRC | DRM master: **stops SDDM**, trap restarts it | grim/CRC of the output equals the pattern for the chosen path, clean dmesg, CmaFree back | pick the working path or stop |
| **G1** `aq_gpu_test` | patched libaquamarine alone drives a moving frame on the output | seat (builtin/seatd), SDDM stopped | picture on screen, `scanout copy stats` lines, no `EGL` errors | fix patches off-board |
| **G2** Hyprland opt-in session | `omarchy-gpu` SDDM entry, direct scanout first (stock aquamarine + render-node GBM), then `AQ_SCANOUT_COPY=auto/cpu` | G0+G1 green, Main's GO for installs | grim shows the desktop, `GL_RENDERER` of the compositor is the NVIDIA device, cursor correct, frame time + CPU% better than llvmpipe | wrapper falls back to the software session after 2 early exits |
| **G3** GL clients | default stays Mesa llvmpipe for clients; try NVIDIA clients only through GBM/EGL device paths (no egl-wayland in R36.5.2), explicit sync with 0410 | G2 stable | a GL client renders on the GPU and is composited | clients stay software (still a gain: compositor + shell off the CPU) |
| **G4** 4K60 | cost vs llvmpipe's 95 %; damage-limited copy | G2 | 4K60 with CPU well below llvmpipe, SCDC margin unchanged | stay 1080p |

Hardware cursor in copy mode is rendered by Hyprland into the cursor swapchain and copied without a fence. `[INFERENCE]` a cross-context ordering risk (stale cursor image). G2 therefore starts with `cursor { no_hardware_cursors = 1 }` for the GPU session only (a Lua snippet guarded by `XAVIER_GPU_SESSION`), then tries hardware cursors.

## 6. Re-estimates (from the code, not measurements)

Previous guesses (report 28): compositor-only GPU rendering 3-5 days at ~55 %; GL clients + explicit sync 2-4+ weeks at ~25 %.

* **Compositor on the GPU with scanout copy:** most of the machinery already exists in aquamarine (EVDI blit/CPU copy); the new code is ~670 lines of patch incl. tests, and Hyprland needs no patch. The remaining unknowns are all runtime: Hyprland's EGL device match (§2.2), NVIDIA importing a LINEAR dumb dmabuf as a render target (G0.3 T4), the copy cost. Re-estimate: **~2-3 board-days (G0 half day, G1 half day, G2 1-2 days), odds ~65 % that a stable GPU-composited desktop (cursor included) exists by the end of G2**. The odds that it is **faster than llvmpipe at 1080p60** are higher than at 4K60 `[INFERENCE]`: a CPU readback of 33 MB/frame at 4K60 is ~2 GB/s of uncached CMA traffic; G0.2 measures it.
* **Direct scanout (path A):** a bonus if 0402 is live and T6 passes (~50 %); it removes the copy entirely.
* **GL clients on the GPU + explicit sync:** unchanged, **2-4+ weeks, ~25 %** (no egl-wayland; every client needs NVIDIA EGL via GBM/device platform; 0410 untested).
* Not claimed: any speed-up. D06 stays BROKEN until G2 passes on the board.

## 7. PHASE 2 commands (NOT RUN; start only after "BOARD GO"; every one is read-only except where marked)

Artifacts are on build-host in `~/xavier-build/GpuComposite/out/{probes,pkg,aquamarine-xavier-gpu}`. Copy to the board with rsync to `~/gpuc/probes`, `~/gpuc/pkg` and the repo's `xavier_os/gpu-composite` to `~/gpuc/repo`; private NVIDIA tree = report 28's `~/dsp-egl` (already on the board).

```
ssh xavier
cd ~/gpuc/repo && bash scripts/phase2.sh preflight          # kernel xavier*-gpu, CmaFree >= 256 MiB, soak not running, nodes, sessions
bash scripts/phase2.sh g0-probes                            # G0.1-G0.3, desktop keeps running, results in ~/gpuc-runs/<ts>/
# decision gate on egl_probe.txt / dmabuf_probe.txt, then (STOPS SDDM, restarts it via trap):
bash scripts/phase2.sh g0-kms direct      # or gpu / cpu, per the gate
bash scripts/phase2.sh g1-aq auto 600     # needs /opt/xavier-gpu (g2-install) or an unpacked copy via GPUC_PREFIX
# system change, own explicit go:
bash scripts/phase2.sh g2-install         # pacman -U aquamarine-xavier-gpu (/opt/xavier-gpu only) + SDDM entry omarchy-gpu
bash scripts/phase2.sh g2-select on       # one-shot autologin into the GPU session; apply: sudo systemctl restart sddm
bash scripts/phase2.sh g2-collect copy-auto   # in the GPU session: 60 s metrics, grim screenshot, copy stats
bash scripts/phase2.sh rollback           # kill switch + remove autologin override
```

Per experiment `metrics.sh` records CmaFree before/after, SoC temperatures, kernel log since the start filtered for nvgpu/nvmap/host1x/tegra/drm/BUG/WARN/Oops/SError/fault/smmu/CMA, whole-machine and compositor CPU%, GPU load when the kernel exposes it, a `grim` screenshot of the real output with its colour count, and the `scanout copy stats` frame-time lines.

## 8. Safety plan

* No `/dev/mem`, no MAXN, no nvpmodel/jetson_clocks, no reboots; any boot needs Main's GO (ADR 0013).
* Every display run is guarded by CmaFree >= 256 MiB before and flagged after (the xavier3 CMA leak is fixed; a regression shows in `CmaFree_after`).
* **The software session stays the default.** The GPU session is a separate SDDM entry; `g2-select on` is a one-shot autologin override in `/etc/sddm.conf.d/99-xavier-gpu-once.conf`; `xavier-gpu-session` falls back to the unmodified software environment on: kill-switch file, low CMA, missing library/NVIDIA tree, or two sessions ending within 45 s. `rollback` sets the kill switch and removes the override with no reboot.
* `g0-kms`/`g1-aq` stop SDDM and restart it from a trap, success or failure.
* NVIDIA blobs are never in git; only recipes and patches of ours.

## 9. Phase 1 build results (build-host, aarch64 under qemu, nothing installed, nothing run)

Built on build-host (`~/xavier-build/GpuComposite/`, Docker `--platform linux/arm64`, image `xavier-gpucomposite-builder` with the board's exact aquamarine 0.16.0 / hyprutils 0.14.3 / libdrm 2.4.134 / mesa 26.2.6, `nice -n 19`, 2 CPUs, 245 GB free). **Compile and hardware-free unit tests only; no probe was ever executed.** (The "container build of §8" in the verification paragraph above means this section.)

* Patched aquamarine 0.16.0 (patches 0001-0004) compiles; the unit tests `scanoutCopy` (new), `output`, `attachments` print `UNIT TESTS: PASS`. `libaquamarine.so.0.16.0` (1 736 416 B, sha256 `883f229f405df527c3fe6691789d4de72eb6f2120060a548674f3ce5131652c4`, SONAME `libaquamarine.so.15`, NEEDED libEGL/libGLESv2/libgbm/libdrm/libhyprutils.so.13/...) is in `out/aquamarine-xavier-gpu/opt/xavier-gpu/lib/`.
* The five G0/G1 programs compiled (`out/probes/`: `egl_probe`, `dmabuf_probe`, `copy_bench`, `kms_present`, `aq_gpu_test`). The first build attempts found two real defects, fixed in the patches: a wrong `CDRMRenderer::attempt` overload in the GBM-platform fallback of 0001, and the cursor swapchain not using the dumb allocator in copy mode.
* **Build-environment finding:** GCC 16.1.1 `cc1plus` under qemu-user segfaults on `src/backend/drm/DRM.cpp` at every -O level, also for pristine upstream aquamarine (not our patches); a 1 GiB guest stack (`QEMU_STACK_SIZE=1073741824`, set in `scripts/build.sh`) lets it compile.
* Candidate package `aquamarine-xavier-gpu` (`build.sh pkg`, qemu, no ccache hits): **still compiling when this report was committed, so no package file or checksum is claimed here.** Result: `~/xavier-build/GpuComposite/logs/pkg1.log`, file in `out/pkg/`. Not installed anywhere.

## 10. Open items for Main

* Counts in `docs/status/FEATURES.md` change (two NOT-TESTED rows added): sync CURRENT.md / AGENTS.md counts.
* Phase 2 needs: BOARD GO after the soak (about 2026-11-14T00:20Z), and an explicit go for `g2-install` (system change) and for stopping SDDM in `g0-kms`/`g1-aq`.
