# 33 — GPU-composited Hyprland on the Xavier (GV11B through NVIDIA EGL)

Status: **PHASE 1 (off-board) and PHASE 2 G0, G1, G2 (board, after Main's BOARD GO) done; §11 holds the measurements.** An opt-in GPU-composited Hyprland session runs on the Xavier (direct scanout of NVIDIA's block-linear buffers); the default session is still the software one.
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
* Candidate package `aquamarine-xavier-gpu-0.16.0-1-aarch64.pkg.tar.xz` (388 672 B, sha256 `5b7c460c98742f6c09587949cd9b36fd9697163cf659e5958e1cbb832eeb3a6f`, built in the container with the unit tests as `check()`): files `/opt/xavier-gpu/lib/libaquamarine.so.0.16.0` + `.so.15` + the licence only. Installed on the board in Phase 2 (§11); stock `aquamarine 0.16.0-1` is untouched.

## 10. Open items for Main

* Counts in `docs/status/FEATURES.md` changed (D09 now WORKS-WITH-CAVEAT, D10 NOT-TESTED): sync CURRENT.md / AGENTS.md counts (see the table in FEATURES.md).
* ~~A human must look at the TV~~ done on 2026-11-13 ~15:37Z for 1080p60, see §12; still open there: 4K60 picture, input, longer soak.

## 11. PHASE 2 results (board, 2026-11-13 14:37-15:13Z, kernel 6.18.63-xavier3-gpu, evidence in `xavier_os/gpu-composite/evidence/2026-11-13/`)

Snapshots: `docs/research/state-snapshots/pre-gpu-composite-20261113.txt` and `post-gpu-composite-20261113.txt`. All CmaFree values are read after `sync; echo 1 > drop_caches` (Main's finding: clean page cache lands in the CMA pool); the wrapper, `metrics.sh` and `phase2.sh` do the same and log the cached MiB.

### 11.1 G0a probes (desktop running, no DRM master)

* `egl_probe`: NVIDIA EGL 1.5, GLES 3.2 NVIDIA 540.5.0 "NVIDIA Tegra Xavier (nvgpu)/integrated"; every `AQ_REQUIRED_PROCS` entry present; `eglDupNativeFenceFDANDROID` returns a real fd that signals; `eglWaitSyncKHR` on an imported fence OK. GBM backend `tegra`, bo XR24 flags SCANOUT|RENDERING gets modifier `0x3000000004fe013/14`; explicit LINEAR allocation works. EGL XR24 table: 24 renderable (kind 0xfe and compressed 0xdb) + LINEAR external-only. **Blocker 2 resolved differently from the guess:** NVIDIA's EGL device 0 reports `drm-file=/dev/dri/card0` (tegra-drm is card1) and `render-node=/dev/dri/renderD128`; the device-platform display on renderD128 and the GBM-platform display on renderD128 both initialise, on the card node the GBM-platform display fails (EGL_NO_DISPLAY). Consequence: aquamarine's and Hyprland's `EGL_DRM_DEVICE_FILE_EXT` match finds nothing; aquamarine needs our GBM-platform fallback (0001), Hyprland falls back by itself (§2.2) but needs `GBM_BACKENDS_PATH` in its own process.
* `dmabuf_probe` (the decisive result): **the display plane accepts XR24 modifiers LINEAR, NVIDIA kind 0, kind 0xfe (`0x3000000000fe010..15`, `0x3000000004fe010..15`)**, so patch 0402 is live; `AddFB2WithModifiers` of NVIDIA's own GBM bo (`0x3000000004fe014`) is **accepted** (T6 PASS). A GBM bo imports as a renderbuffer FBO, complete, `glClear` readback correct. **The GPU cannot render into a dumb LINEAR dma-buf** (renderbuffer FBO status 0x8cd6; LINEAR is external-only; it can only sample it through `GL_TEXTURE_EXTERNAL_OES`, T3 PASS, T2 `GL_TEXTURE_2D` fails): the GPU-copy path is dead, only a CPU readback can fill a KMS dumb buffer.
* `copy_bench` (synthetic 6 layer 9-tap blur frame; ms per frame, readback rows are the cost of the CPU copy only): 1920x1080: render 9.52 ms; readback to malloc 10.21 ms (775 MB/s); readback into the mmap'd dumb buffer 14.42 ms (549 MB/s); 5 % damage band 3.26 ms. 3840x2160: render 19.92 ms; readback to malloc 20.07 ms; into the dumb buffer 30.53 ms (1036 MB/s); damage band 9.19 ms. **Copy mode cannot hold 4K60 and is marginal at 1080p60** (render + 14.4 ms > 16.7 ms on a heavy frame). CmaFree unchanged, kernel log clean, temps 41-44 C.

### 11.2 G0b `kms_present direct` (SDDM stopped by the trap-guarded runner, restored)

Two GBM bos with a plane-accepted modifier (12 modifiers in the intersection), modeset to **3840x2160@60** and 181 frames of the animated 6-layer scene: **60.0 fps, 0 missed vblanks**, render 5.64 ms avg (p95 6.32), flip interval 16.67 ms, process CPU 32 % of one core, original CRTC state restored, kernel log clean, CmaFree back (-56 MiB during, 406 after). The display CRC debugfs was not available, so equality with a CPU-rendered frame was not machine-checked. The `cpu`/`gpu` kms modes were not run: §11.1 already shows them as dead or marginal.

### 11.3 G1 `aq_gpu_test` (patched libaquamarine alone, via seatd-launch)

(`LIBSEAT_BACKEND=builtin` does not exist in this libseat: the runner uses `seatd-launch`.) Aquamarine with patches 0001-0004: tegra driver detected, explicit device list, render-node GBM allocator, swapchain of 3 XR24 3840x2160 kind-0xfe buffers (`0x3000000004fe014`), the EGL device lookup fails as predicted and our GBM-platform fallback creates the renderer on renderD128 ("NVIDIA Tegra Xavier (nvgpu)"), the first frame is committed with a modeset (the plane takes the buffer). The test program's own GL then stopped after 1 frame (swapchain FBO incomplete: its EGL context was no longer current after aquamarine's commit; the program was fixed to re-make its context current each frame but not re-run, G2 supersedes it); the aquamarine side of the test was fine.

### 11.4 G2 Hyprland, opt-in session `omarchy-gpu`

Install: `pacman -U` of the candidate package (stock `aquamarine 0.16.0-1` recorded, untouched), our NVIDIA-only vendor JSON in `~/.local/share/xavier-gpu`, SDDM entry `/usr/share/wayland-sessions/omarchy-gpu.desktop` (the stock `omarchy.desktop` Exec wrapped by `/opt/xavier-gpu/session/xavier-gpu-session`), one-shot autologin override `/etc/sddm.conf.d/99-xavier-gpu-once.conf` (removed again).

* **Hyprland 0.57.2 bug found and worked around (no Hyprland patch):** with NVIDIA's 24 renderable + LINEAR + INVALID modifiers (26 > 16) `CHyprOpenGLImpl::initDRMFormats()` SEGVs at start: its modifier sort comparator returns true for every pair (not a strict weak ordering), libstdc++'s unguarded insertion sort runs off the array (core: `memchr` on the characters of a modifier name; gdb on the coredump). Workaround in the session env: `HYPRLAND_EGL_NO_MODIFIERS=1` (Hyprland advertises LINEAR + INVALID only) and `AQ_GBM_QUERY_MODIFIER=1` (our patch 0002 reads back the modifier NVIDIA picked, so `AddFB2WithModifiers` is right).
* **uwsm passes the wrapper's environment to the compositor unit** (and to every user unit of the session): `LD_LIBRARY_PATH`, `GBM_BACKENDS_PATH`, `HYPRLAND_EGL_NO_MODIFIERS`, `AQ_*`. The vendor-dir variables stay aquamarine-scoped, `GBM_BACKENDS_PATH` could not be scoped (Hyprland's own GBM fallback needs it), so it is session-global. Clients that call Mesa `gbm_create_device` on the tegra node would get NVIDIA's backend; none was seen failing, not systematically tested.
* **Result:** the session starts (about 25 s from `systemctl restart sddm`), Hyprland has `/dev/nvgpu/igpu0/ctrl`, `/dev/nvmap` and 3 nvgpu GV11B TSG channels open and maps `libEGL_nvidia`/`libnvidia-eglcore`/`libnvidia-glsi` (the software session has 0 nvgpu fds and llvmpipe); `hyprctl systeminfo`: "Explicit sync: supported" (EGL fence), GL 3.2, FP16 supported, backend drm; `grim` of the real output: 1080p, 203 816 colours. `[INFERENCE]` Hyprland's own EGL took its GBM-platform fallback (the device-file mismatch of §11.1 says so; its own log lines after config load are not written to `hyprland.log`).
* **Load comparison** (same script `scripts/anim_bench.sh`: workspace slide animation every 0.5 s with two `foot` windows, Hyprland 0.57 Lua `hyprctl eval`; the first two GPU lines in `anim_bench.txt` (1 % CPU) are INVALID, the old `hyprctl dispatch` syntax did nothing):

| session | mode | Hyprland CPU (% of one core) | whole machine (% of 8 cores) |
|---|---|---|---|
| software (llvmpipe) | 1080p60 | 89 | 20 |
| GPU, direct scanout | 1080p60 | 14 | 14 |
| software (llvmpipe) | 3840x2160@60 | **553** | **84** |
| GPU, direct scanout | 3840x2160@60 | **13** (30 s) / 13 (150 s) | **15** |

  The GV11B `load` node read max 47 % during the 150 s 4K run (it reads 0 between samples at light load). 150 s at 4K60 with animation: no crash, no kernel message (nvgpu/nvmap/host1x/tegra/drm/BUG/WARN/fault/smmu filter empty), temps 42-43 C, CmaFree 404 -> 376 MiB after dropping caches (the 4K buffers and two `foot` windows; not tracked further), 1080p restored by Lua `hl.monitor`.
* The GPU session is NOT the default: after the runs the one-shot autologin override was removed, SDDM restarted into the stock session and verified with a `grim` screenshot (203 730 colours, 1080p, 0 nvgpu fds). `omarchy-gpu` stays selectable in the greeter; the kill switch is `phase2.sh rollback`.

### 11.5 Hazards seen

* After a GPU session the **first** `systemctl restart sddm` twice ended with "Auth: sddm-helper exited with 1" (no session, no greeter); a second restart fixed it (a lingering user manager session `363 ... manager`). `g2-select` + restart therefore needs a check and a retry; the runner now waits for Hyprland and restarts again if absent.
* The wrapper's crash-loop guard (2 sessions < 45 s) never triggered a software fallback in these runs because the two early crashes were caught and fixed in between; the fallback logic itself was only tested hardware-free.

### 11.6 Not verified (honest list)

* **Scanout pixels:** `grim` copies the compositor's buffer (the same memory the plane scans), the DC CRC debugfs file was absent: whether the TV shows the block-linear image without tiling artefacts is **not machine-verified**. A human looking at the TV in the GPU session is the check; the 60 fps / 0 missed vblank / accepted modeset results say the display controller consumes the buffers.
* Hardware cursor (cursor plane takes 64x64 AR24 only; whether NVIDIA's cursor bo lands on it) and cursor sync in direct mode: not checked; Hyprland falls back to a software cursor by itself if the plane rejects the buffer.
* GL clients on the GPU and explicit sync (G3): not attempted: needs kernel patch 0410 (a module change, outside Main's GO) and NVIDIA clients without egl-wayland. All clients stay llvmpipe.
* Soak: 150 s at 4K60 only, no multi-hour run of the GPU session.

### 11.7 Re-estimate after measurement

Compositor-only GPU rendering was done in one board session with direct scanout (no copy), against the Phase-1 estimate of 2-3 board-days at ~65 %: the largest costs were two Hyprland/aquamarine integration bugs (the EGL device naming and the sort UB), not the GPU stack. What remains of "D06" is clients: G3 stays 2-4+ weeks at ~25 % (unchanged, not measured).

## 12. TV verdict and live state (2026-11-13 ~15:37Z, docs-only update by GpuComposite from Main's relay; no board access)

Facts in `xavier_os/gpu-composite/evidence/2026-11-13/tv-check.md`.

* **Human check at the TV, GPU session** (`phase2.sh g2-select on` + `systemctl restart sddm`; this time the first restart worked, §11.5): the picture "looks normal", no tiling, stripes or flicker reported; the cursor is "visible" (software or hardware cursor not distinguished). **No mouse or keyboard was plugged in, so cursor movement and any input in the GPU session were NOT tested.** This closes the 1080p60 part of §11.6 "scanout pixels"; it is a visual impression, not a pixel comparison.
* Board at that time: Hyprland pid 259740 with 8 nvgpu fds; `XAVIER_GPU_SESSION=1 AQ_SCANOUT_COPY=off HYPRLAND_EGL_NO_MODIFIERS=1 AQ_GBM_QUERY_MODIFIER=1`; `grim` 203 824 colours; CmaFree 404 MiB after `drop_caches`; 42 C; kernel log clean; Hyprland idle 1 % of one core.
* **4K60 in the live GPU session** (`hl.monitor` eval, 45 s `anim_bench`, back to 1080p60): Hyprland 8 % of one core, machine 15 % of all cores, GPU load avg 0.0 % max 3.3 %; CmaFree 404 -> 314 (4K) -> 384 MiB after returning to 1080p60 (about 20 MiB stay held, the known 4K swapchain caveat of `CU21`); kernel log clean. **The user did not watch that minute: 4K60 picture stability is unjudged.**
* **The board stays in the GPU session at the user's choice.** `/etc/sddm.conf.d/99-xavier-gpu-once.conf` is still in place, so any SDDM start or reboot lands in the GPU session (the crash-loop guard of the wrapper still falls back to software after two early exits, off-board tested only). Rollback: `phase2.sh rollback`, or `phase2.sh g2-select off` + `systemctl restart sddm`. The packaged/default session is unchanged, so D06 stays BROKEN (clients are llvmpipe).
* Unrelated: the USB rescue key was unmounted and detached by Main.
* **Still open:** longer soak in the GPU session; a human look at 4K60; keyboard/mouse input and the cursor plane (64x64 AR24 linear) in the GPU session; G3 (GL clients, explicit sync, kernel patch 0410: a module change that needs a separate user GO); the first-`restart sddm` `sddm-helper exited with 1` (retry only, cause not found).

## 13. G3 PHASE-1 (off-board, 2026-11-13, USER GO for G3: GL clients on the GV11B; no board contact, a 2 h soak in the GPU session was running and not disturbed)

Scope of the GO: kernel patch 0410 (a tegra-drm module change, runtime swap, no reboot), private packages next to the default ones, client side work (egl-wayland, Xwayland glamor, Chromium). Any reboot still needs Main's GO. Everything below is read from sources / packages / built on build-host (`~/xavier-build/GpuComposite`, nice 19, 2 CPUs); nothing was run on the board.

### 13.1 The open question "R36.5.2 has no egl-wayland": WRONG for the apt feed, right for our extraction

* `nvidia-l4t-wayland_36.5.2-20260716114719_arm64.deb` (50 404 B, sha256 `08157f1deb2400fc776dd87e8c81344848e83ddd769158bdd8a4972075a86ca4`, feed `repo.download.nvidia.com/jetson/t234 r36.5`) ships `usr/lib/aarch64-linux-gnu/nvidia/libnvidia-egl-wayland.so.1.1.11` and `egl_external_platform.d/nvidia_wayland.json`. `nvidia-l4t-3d-core` **depends on it**; report 28's `~/dsp-egl` and `scripts/fetch-r36-gl.sh` only extracted the 3d-core and gbm payloads, that is why the board tree has no egl-wayland. The same feed has `nvidia-l4t-libwayland-{client0,server0,egl1,cursor0}` (NVIDIA builds of libwayland 1.22) and `nvidia-l4t-weston`. Downloaded and unpacked on build-host in `dl-r36/`; **not** in git (NVIDIA licence), recipe only: add `nvidia-l4t-wayland` to the debs of `fetch-r36-gl.sh`.
* What the shipped 1.1.11 library does, from its strings (`readelf`/`strings`, not run): protocols `zwp_linux_dmabuf_v1` + `zwp_linux_dmabuf_feedback_v1` + `zwp_linux_buffer_params_v1`, `wp_presentation`, and the EGLStream ones `wl_eglstream_display/controller`; EGL calls `eglStreamImageConsumerConnectNV`, `eglStreamAcquireImageNV`, `eglExportDMABUFImageMESA`, `eglCreateStreamKHR`; the platform extensions it exports are `EGL_KHR_platform_wayland`, `EGL_EXT_platform_wayland`, `EGL_EXT_present_opaque`, `EGL_WL_bind_wayland_display`. **No syncobj symbol**: no explicit sync in 1.1.11. Upstream source (github NVIDIA/egl-wayland, tags up to 1.1.24, read locally): the dmabuf path ("Enable dmabuf path, don't require EGLStream", 2021) presents without any compositor EGLStream support: the client creates a **local** EGLStream with an **EGLImage consumer**, acquires the image, exports it with `eglExportDMABUFImageMESA` and hands it to the compositor via `zwp_linux_buffer_params_v1`. Aquamarine/Hyprland implement no `wl_eglstream*`, so this is the only usable path, and **every EGL extension it needs is in the R36.5.2 driver** (`egl_probe` list of §11.1: `EGL_NV_stream_consumer_eglimage`, `EGL_KHR_stream*`, `EGL_NV_stream_fifo_synchronous`, `EGL_NV_stream_sync`, `EGL_MESA_image_dma_buf_export`, `EGL_EXT_device_drm_render_node`, `EGL_ANDROID_native_fence_sync`).
* Newer, open (MIT) builds from the Arch Linux ARM `extra` repo, fetched by `build.sh g3` into `out/g3/pkgs` (never installed): `egl-wayland 4:1.1.24-1` (sha256 `0abd7781365148f764311b0ccd9bc20d7c6208aca77f25813b08a07e467f49ce`; linux-dmabuf v6, feedback, **`wp_linux_drm_syncobj`**: `drmSyncobj*` in its imports), `egl-wayland2 1.0.2-1` (sha256 `276f73c9…`), `egl-x11 1.0.6-1` (`fd60f33c…`), `egl-gbm 1.1.4-1` (`e261c491…`). **egl-wayland2 and egl-x11 call the driver interface `eglPlatform{Alloc,Free,Import,Export}ColorBufferNVX`, `eglPlatformGetVersionNVX`: `libnvidia-eglcore.so.540.5.0` has 0 matches for `eglPlatform.*NVX`** (3d-core 36.5.2 unpacked and grepped), so they are expected to fail on this driver and EGL-on-X11 through `egl-x11` is not a path; confirmed only when C0 runs `wl2`.
* **Hyprland side of the present** (Hyprland 0.57.2 source on build-host): `LinuxDMABUF.cpp:200` accepts a client buffer when the format has `!mod || mod == bufferMod`, i.e. **any modifier is accepted when LINEAR is advertised** (it is, also with `HYPRLAND_EGL_NO_MODIFIERS=1`); the client's kind-0xfe buffer is then imported through `eglCreateImage` with its modifier, the path `dmabuf_probe` proved for NVIDIA GBM bos (§11.1). **Risk**: egl-wayland passes the compositor's advertised modifier list **for that format** into `eglStreamImageConsumerConnectNV(numModifiers, modifiers)` (`wayland-eglsurface.c:1768-1862`); with `HYPRLAND_EGL_NO_MODIFIERS` that list is `{LINEAR, INVALID}` and NVIDIA cannot render into LINEAR. If the driver does not fall back to its own layout for `INVALID`, C0 fails there. The fix is the upstream bug itself: **`patches/hyprland/0001-initdrmformats-sort-strict-weak-ordering.patch`** (applies to Hyprland 0.57.2 with zero fuzz, dry run done in the builder), which lets Hyprland advertise all 26 modifiers without the crash of §11.4. Device matching is fine: egl-wayland stats both `EGL_DRM_DEVICE_FILE_EXT` (card0, wrong) and `EGL_DRM_RENDER_NODE_FILE_EXT` (renderD128), and Hyprland's feedback main device is the render node.

### 13.2 Built off-board (build-host, `~/xavier-build/GpuComposite`, all under `out/`)

| artifact | what | sha256 | status |
|---|---|---|---|
| `out/g3/bin/wl_egl_client` | C0 client `tests/wl_egl_client.c`: xdg-shell toplevel + `wl_egl_window` + GLES2, `EGL_PLATFORM_WAYLAND_EXT`, three pure R/G/B bars + moving white line (glClear + scissor), GL readback check, prints the compositor globals (`linux-dmabuf`, `drm_syncobj`, `eglstream`), `GL_RENDERER`, swap times, frame callbacks | `855d01fb49f4b1203ca2733c40ed781b93ce33c2573672fc4d8d5cbef3d7e8a6` | compiles in the aarch64 builder, never run |
| `out/g3/bin/drm_caps` | `tests/drm_caps.c`: DRM caps + syncobj create / timeline signal / wait / sync_file export / eventfd on card1 and renderD128 | `2fc2487b7e10f46ff474199f6ed79203889b353e79eb1a1b2556ebc807aba082` | compiles, never run |
| `out/g3/egl-platform/{egl-wayland,egl-wayland2,egl-x11,egl-gbm}` | unpacked Arch packages (libs + JSON), `scripts/container-g3.sh` | see 13.1 | private staging |
| `out/k0410/tegra-drm.ko` | OOT `tegra-drm.ko` of `6.18.63-xavier3-gpu` + patch 0410 (`scripts/build-0410.sh`, `container-0410.sh`; private copy of the DockerKernel trees under `k0410/tree`, DockerKernel untouched; only `drm.o` recompiled and relinked, signed with the build's module key, vermagic `6.18.63-xavier3-gpu SMP preempt mod_unload aarch64`) | `5ff62e95e347eb20af2b35202670fe644dab9ef1d1d4eb4268880068d29ffdae` | **differs from the deployed module (`2fec2ac2…`) in exactly one data word of `.data`: `driver_features` `0x3b` -> `0x7b` (bit 6 = `DRIVER_SYNCOBJ_TIMELINE`)**; same undefined-symbol set; build id and signature differ as expected; never loaded |
| `out/hypr/Hyprland` | Hyprland 0.57.2 + patch `patches/hyprland/0001` (modifier sort), binary only, stock prefix `/usr`, `scripts/container-hypr.sh` in the image `xavier-gpucomposite-builder:hypr` | (qemu build, 1120 steps, hours: result in `logs/hypr-build.log`, hash in `out/hypr/SHA256SUMS`) | started 2026-11-13, not finished when this section was written |

### 13.3 Kernel patch 0410: what it does and does not do

* `DRM_CAP_SYNCOBJ_TIMELINE` is `drm_core_check_feature(dev, DRIVER_SYNCOBJ_TIMELINE)` (`drm_ioctl.c:253` in the 6.18.63 tree); the OOT `tegra-drm` has `DRIVER_SYNCOBJ` only (`drm.c:910`), so the cap reads 0 and Hyprland's `ProtocolManager.cpp:251` skips `wp_linux_drm_syncobj_manager_v1` (it needs `explicitSyncSupported()` = `EGL_ANDROID_native_fence_sync`, true today, AND the cap on the KMS or the render fd). The timeline ioctls are DRM core; the flag is the only change. `drm_caps` shows the cap and, when it is 1, whether signal / wait / export / eventfd work on both nodes.
* **What it cannot give**: a client's acquire point is a `dma_fence` that nvgpu has to produce; the driver offers `EGL_ANDROID_native_fence_sync` (a native fence fd per `eglCreateSync`, measured valid in §11.1), so explicit sync is possible **only through egl-wayland 1.1.24** (the shipped 1.1.11 has no syncobj code). Without it the shipped path synchronises by itself: `EGL_NV_stream_fifo_synchronous` + `eglStreamAcquireImageNV` returns a frame only after the GPU finished it (stream semantic, `[INFERENCE]` from the egl-wayland source, to be shown by the C0 colour check; nvgpu does not attach fences to the exported dmabuf, which is why Hyprland itself `glFinish()`es for NVIDIA). So explicit sync is an optimisation and a correctness backstop, not a prerequisite for C0.
* Module swap (`phase3.sh k0410 on|off`, stops SDDM): `systemctl stop sddm`, `rmmod tegra_drm`, `insmod ~/gpuc/g3/kmod/tegra-drm.ko`, `systemctl start sddm`; `off` = `rmmod` + `modprobe tegra-drm` (the stock file under `/lib/modules` is never replaced); a reboot also returns to stock. Risk: a `tegra_drm` unload/reload with a connected HDMI display was never done on this kernel (CMA, host1x client re-probe, SOR/HDMI state). Guard: CmaFree after drop_caches, filtered `dmesg`, grim colours; on a hang: stop and ask Main for a cold power cycle.

### 13.4 PHASE 3 ladder, commands, gates (board runner `scripts/phase3.sh`, same `m_begin/m_end` guards as phase 2)

Stage first (rsync build-host `out/g3` to the board `~/gpuc/g3/`, `out/k0410/tegra-drm.ko` to `~/gpuc/g3/kmod/`, `nvidia-l4t-wayland` unpacked into `~/dsp-egl`), then `phase3.sh preflight` and `phase3.sh g3-stage` (writes per-variant EGL external-platform JSON dirs under `~/.local/share/xavier-gpu/egl_platform.d`, absolute paths, nothing system-wide). All runs happen inside the live GPU session; each ends with a grim screenshot; the software session stays the packaged default.

| gate | command | pass criterion | if it fails |
|---|---|---|---|
| **C0.0** | `phase3.sh c0 shipped 20` | `[PASS] client renders on the GPU: NVIDIA Tegra Xavier`, GL readback bars R/G/B, `frame callbacks > 0`, grim crop of the client window has pure R,G,B bar centres, GPU load > 0 while it runs, no new Hyprland crash report | read `c0-shipped.client.txt` (EGL error), then C0.1 |
| C0.1 | `phase3.sh c0 arch 20`, then `c0 wl2 20` | same; `wl2` is expected to fail (no NVX interface) | modifier problem (`eglStreamImageConsumerConnectNV` fails or a LINEAR image): install the patched Hyprland (`out/hypr/Hyprland` to `/opt/xavier-gpu/bin`, PATH in the wrapper, drop `HYPRLAND_EGL_NO_MODIFIERS`) and repeat C0.0/C0.1 |
| C0.2 | `phase3.sh c0 none 20` | negative control: without an external platform the Wayland display is refused | none |
| **C1** | `phase3.sh c1 gl`, then `c1 es` | Xwayland starts as a client of the GPU session with glamor on NVIDIA EGL (log lines `glamor`/`EGL`), an X11 window shows in grim | glamor stays off (it is off today): C1 closes as NOT-PLANNED with the log. `[INFERENCE]` X11 GL clients stay on Mesa llvmpipe (GLX over DRI3 picks the Mesa driver for the `tegra` kernel driver, `libGLX_nvidia` needs the NVIDIA X server module) |
| **C2** | `phase3.sh c2 chrome://gpu` | the gpu-process has nvgpu fds and `libEGL_nvidia` mapped; the OCR (and by eye, the PNG) of chrome://gpu shows "Hardware accelerated" for Canvas / Compositing / Rasterization | try `--use-angle=gles` / `--use-gl=egl`, Chromium's own GBM allocator on the NVIDIA backend; else software (the 4K60 llvmpipe cost stays) |
| **C3.0** | `phase3.sh k0410 on`, `phase3.sh c3` | `drm_caps`: `DRM_CAP_SYNCOBJ_TIMELINE = 1` on card1 and renderD128 and every syncobj ioctl PASS; `hyprctl systeminfo` explicit sync; client line `compositor globals: ... drm_syncobj=yes` | `phase3.sh k0410 off` (a failed insmod puts the stock module back) |
| C3.1 | `phase3.sh c0 arch 20` after C3.0 | egl-wayland 1.1.24 takes the explicit-sync path, picture and frame rate unchanged, no `wp_linux_drm_syncobj` protocol error | stay on the shipped library without syncobj; C3 = the cap works, no client uses it |

**Odds (re-estimated from the sources above; `[INFERENCE]`, nothing measured):** C0 a plain Wayland EGL client on the GPU in the GPU session **~55 %** (extensions and protocol path exist in the shipped library; the open risks are the modifier negotiation and NVIDIA's stream image allocation on a render node whose EGL device claims `card0`); **~85 %** if a working patched Hyprland removes the modifier problem. C1 glamor **~30 %**, GL X11 clients on the GPU **< 10 %**. C2 Chromium **~25 %** given C0 (its own GBM/dmabuf allocator and the GPU-process sandbox are further unknowns). C3 cap flip **~85 %** (one flag, but the first `tegra_drm` unload/reload on this kernel), end-to-end explicit sync with a client **~30 %**. Time: C0 + C3.0 in one board session (hours); C1/C2 one to three more; the old "2-4+ weeks at ~25 %" for all of G3 becomes **about 1 week for C0/C3 and 2 weeks for C0..C2, ~35 % that all of them work**.

### 13.5 Making the GPU session the default: what would change (NOT done, not authorised)

* `/etc/sddm.conf.d/20-xavier-autologin.conf` `Session=omarchy` -> `omarchy-gpu` (the board's one-shot `99-xavier-gpu-once.conf` already does exactly that), or the `omarchy-desktop` package installs `omarchy-gpu.desktop` and sets it; the stock `omarchy.desktop` stays as the fallback entry.
* The wrapper `/opt/xavier-gpu/session/xavier-gpu-session` already falls back to the software session after 2 early exits (< 45 s), honours `/etc/xavier-gpu/disable` and `~/.local/state/xavier-gpu/disable`, and refuses when CmaFree read after `drop_caches` is below 256 MiB; it needs `sudo -n` for the cache drop (user `user` has NOPASSWD; a package must state it).
* The GPU environment is **session-global** (`LD_LIBRARY_PATH` with the NVIDIA dirs, `GBM_BACKENDS_PATH`, `HYPRLAND_EGL_NO_MODIFIERS`, `AQ_*`, exported through uwsm to every user unit): the patched Hyprland of 13.2 removes the modifier variable; `GBM_BACKENDS_PATH` stays until Hyprland matches the EGL device by render node (aquamarine patch 0001 does it for aquamarine; Hyprland's `eglDeviceFromDRMFD` is upstream code).
* Packaging: `aquamarine-xavier-gpu` + `hyprland-xavier-gpu` (binary only, `/opt/xavier-gpu/bin`) + a package with the session files; the NVIDIA tree stays a private, non-redistributable repack like the CUDA ones (ADR 0012). A default switch needs a new ADR revision, a 12 h soak in the GPU session and Main's decision; D06 stays BROKEN until clients work.

### 13.6 Commands run in this phase (all on build-host, none on the board)

`curl` of five `nvidia-l4t-*wayland*` debs, `build.sh g3`, `build-0410.sh prep|build|verify`, `build-image-hypr.sh`, `build.sh hypr` (running), `patch --dry-run` of the Hyprland patch in the builder. Logs: `logs/{k0410-build,g3-build,hypr-image,hypr-build}.log`, `out/k0410/{build.log,install.log,SHA256SUMS}`.

## 14. G3 on the board (2026-11-13 17:51-18:50Z, BOARD GO from Main): C0 PASS, C1 partial, C2 PASS, C3 cap PASS / explicit sync does not work

Evidence: `xavier_os/gpu-composite/evidence/2026-11-13/g3/` (client outputs, metrics, CDP dump, screenshots, `c3-drm_caps-0410.txt`); snapshots `docs/research/state-snapshots/{pre,post}-gpu-g3-20261113.txt`. Odds from §13.4 were estimates; below are measurements. No reboot; the user's session was the GPU session throughout (restarted through SDDM several times, each first restart hit the known `sddm-helper exited with 1`, the retry worked).

### 14.1 C0: a plain wl_egl client renders on the GV11B through the GPU-composited Hyprland: PASS

* `wl_egl_client` (tests/, ours): `GL_RENDERER="NVIDIA Tegra Xavier (nvgpu)/integrated"`, GLES 3.2 NVIDIA 540.5.0; `grim` of the client window, bars at 1/4 height: **255,0,0 / 0,255,0 / 0,0,255 exactly**; 900 frames, 43-51 fps, `eglSwapBuffers` 19-22 ms, 900/900 compositor frame callbacks, GPU load avg 184-210/1000 (idle 0); Hyprland pid unchanged; kernel log clean.
* The client works through NVIDIA's own `libnvidia-egl-wayland.so.1.1.11` (found in the R36.5.2 apt feed, §13) or through egl-wayland 1.1.24 built from source with our patches; the dmabuf modifier chosen is block-linear when the compositor advertises it. `egl-wayland2` and `egl-x11` do not load (no `eglPlatform*NVX` in the driver: `platform_wayland=NO`, EGL X11 `eglInitialize failed`), as predicted.
* Four things had to be solved, none needs a kernel change:
  1. **`eglGetPlatformDisplay` returned EGL_NO_DISPLAY** for both egl-wayland builds. Cause (strace + source): egl-wayland `stat()`s `EGL_DRM_DEVICE_FILE_EXT`, which NVIDIA's EGL reports as `/dev/dri/card0`, while tegra-drm was `card1` after boot (simpledrm owned minor 0). With a `card0` node the shipped library works. Fix for our build: `patches/egl-platform/0003` (use the render node's dev_t when the card node does not exist). Measured with `/dev/dri/card0` hidden: patched PASS, shipped FAIL. (After any tegra_drm reload the device is `card0` again, §14.4.)
  2. **The client window was black** (pixels 0,0,0, GPU load 190, callbacks 900). WAYLAND_DEBUG: egl-wayland sent `modifier 0 (LINEAR), stride 7680`. Hyprland deliberately omits external-only modifiers from its list (`OpenGL.cpp:~507`), NVIDIA marks LINEAR external-only, `HYPRLAND_EGL_NO_MODIFIERS=1` leaves only {LINEAR, INVALID}, so clients got a LINEAR buffer that Hyprland samples as GL_TEXTURE_2D. Fix: advertise the block-linear modifiers. The Hyprland sort bug (>16 modifiers) prevents that, so `session/modlimit-shim.c` (LD_PRELOAD into Hyprland, wraps `eglGetProcAddress("eglQueryDmaBufModifiersEXT")`, drops the compressed kind-0xdb entries and cuts the list to 15) is the working fix; opt-in with `touch ~/.local/share/xavier-gpu/modlimit` (env.sh then drops `HYPRLAND_EGL_NO_MODIFIERS`). The Hyprland sort patch (`patches/hyprland/0001`) remains the proper fix; its build on build-host was at 835/1120 steps when this was written and is not needed for any result here.
  3. egl-wayland 1.1.24 with explicit sync hangs, see 14.3.
  4. The first `k0410 off` left the board without DRM for a moment (rmmod "in use", §14.4): the session wrapper's crash-loop guard turned the session into the software fallback (as designed); `rm ~/.local/state/xavier-gpu/failcount` + `restart sddm` brought the GPU session back.

### 14.2 C1 Xwayland glamor: Xwayland runs on the GV11B; X11 GL clients do not

* Stock Xwayland: `xwayland glamor: failed to setup GBM backend, falling back to sw accel`. Reason: libglvnd has no EGL platform for GBM with the NVIDIA GBM device: `libnvidia-egl-gbm` rejects every backend whose name is not `nvidia` (R36 says `tegra`). `patches/egl-platform/0001` (egl-gbm 1.1.4, accept `tegra`) fixes that: Xwayland then reports `GLX: Initialized glamor GL provider` with 2 nvgpu fds. `session/Xwayland-gpu` (installed as `/opt/xavier-gpu/bin/Xwayland`, PATH prepended only when `touch ~/.local/share/xavier-gpu/xwayland-glamor`) starts Hyprland's own Xwayland that way; pid 418375 is running like that now, xeyes and glxgears display correctly through it (`evidence/g3/x11-xeyes-glxgears-glamor-xwayland.png`).
* X11 GL clients stay on the CPU: `glxinfo` = `llvmpipe` (Mesa GLX tries DRI3 driver `tegra`: `failed to load driver: tegra`), `es2_info`/`eglinfo` on EGL X11: `eglGetDisplay`/`eglInitialize failed` (no EGL X11 platform, 14.1). So D06's X11 part is **not** fixed: only Xwayland's own acceleration (2D compositing, dmabuf Present) moved to the GPU; no measurement of its benefit was taken.

### 14.3 C2 Chromium 156: GPU compositing and WebGL on the GV11B: PASS (with one flag)

* `phase3.sh c2` + `tests/cdp_gpu_info.mjs` (DevTools `SystemInfo.getInfo`): `gl_renderer: ANGLE (NVIDIA Corporation, NVIDIA Tegra Xavier (nvgpu)/integrated, OpenGL ES 3.2 NVIDIA 540.5.0)`, `gpu_compositing: enabled`, `2d_canvas: enabled`, `rasterization: enabled_force` (we pass `--enable-gpu-rasterization`), `webgl: enabled`, `webgpu: enabled`, `video_decode/encode: disabled_software`, Vulkan off. GPU process: 2 nvgpu fds, `libEGL_nvidia` mapped. The window composites correctly (Google start page screenshot).
* Required flags: `--ozone-platform=wayland --use-gl=angle --use-angle=gles-egl --disable-gpu-sandbox`. **Without `--disable-gpu-sandbox`** the GPU process logs `Can't initialize nvrm channel` and `eglCreateSync failed 0x3003`. *(Correction, §16: the cause was inferred here as "the sandbox blocks NVIDIA's nvhost/nvmap channel setup"; it is not that. Measured: the sandbox refuses `open("/dev/dri")`, which NVIDIA's libnvrm_host1x repeats after the sandbox starts, and Chromium does not fall back to software: compositing and WebGL stay on the GPU. §16 keeps the sandbox ON with an opt-in preload shim.)* Not measured: frame rate or GPU load of a WebGL page, video decode (NVDEC through Chromium).

### 14.4 C3: the 0410 module and explicit sync

* **C3.0 PASS.** Runtime swap without reboot works, but **only after releasing three things** that make `rmmod tegra_drm` say "in use" with no /dev/dri user (found by trial, sequence now in `phase3.sh tegra_drm_quiesce`): fbcon on `tegradrmfb`, then `echo drm > /sys/bus/host1x/drivers/drm/unbind`, then ALL `tegra-sor` devices, then the `tegra-dpaux` devices (unbinding dpaux first blocks `i2c_del_adapter` in D state until the sor lets go; it completed once the sor was unbound). refcnt then 0, rmmod + insmod OK. With the 0410 module: `DRM_CAP_SYNCOBJ_TIMELINE = 1` on card and renderD128; syncobj create/signal/wait/export sync_file/EVENTFD all PASS; Hyprland advertised `wp_linux_drm_syncobj_manager_v1`; Chromium and the shipped egl-wayland kept working. The reload also renumbers the device to `card0` (minor 0 is free), stock module included, which hides blocker 14.1.1. The stock module was put back later with the same sequence (`k0410 off`: refcnt was still 2 until the dpaux devices were unbound too; the script now does that).
* **C3.1 explicit sync does not work on this driver.** egl-wayland 1.1.24 detects support (its probe passes) and binds the syncobj manager, creates 6 timelines, then the main thread spins at 100 % of one core with no syscall inside `eglQueryStreamConsumerEventNV` (libEGL_nvidia 540.5.0) from `wlEglHandleImageStreamEvents`, in the first `eglSwapBuffers`; no result with a finite or zero timeout either. With `__NV_DISABLE_EXPLICIT_SYNC=1` (now the default of our patch `0002`, opt in with `EGL_WAYLAND_EXPLICIT_SYNC=1`) the same library runs at 45-51 fps. Consequence: the kernel patch 0410 gives nothing a client can use on R36.5.2; **recommendation: do not add 0410 to the kernel series** (the module build and runbook stay as a documented option). The shipped 1.1.11 never used syncobj. Not tested: Mesa clients with syncobj (they are llvmpipe).

### 14.5 Artifacts (our code only; NVIDIA binaries stay private on the board)

* `patches/egl-platform/0001` (egl-gbm: accept `tegra`), `0002` (egl-wayland: explicit sync opt-in), `0003` (egl-wayland: tolerate missing card node); `scripts/container-eglplat.sh` + `build.sh eglplat` build both libraries from the upstream tags (egl-gbm 1.1.4, egl-wayland 1.1.24; MIT). Built sha256: egl-gbm `56951261c413e4b07690636256f2f74d5c958ebbb7d01bee72e2ff7a02846d26`, egl-wayland `8d3c5bf3f84a877a1477eaef13860cf6257661a906b031dca191d0c2fbb47283` (patched 0002+0003); `libgpuc-modlimit.so` `54675ea54b4883c6c40a4b61c0c2cf462c5ed6313f2c37d79330c29930c4cb5c`.
* `session/modlimit-shim.c`, `session/Xwayland-gpu`, `session/env.sh` (two opt-in switches), `scripts/phase3.sh` (c0/c1/c2/k0410/c3, quiesce), `tests/cdp_gpu_info.mjs`, `tests/{wl_egl_client,drm_caps}.c`.

### 14.6 State left on the board

GPU session running (stock tegra_drm, card0, kernel unchanged, no reboot, `99-xavier-gpu-once.conf` untouched, packaged default session unchanged). Opt-in switches ON: `~/.local/share/xavier-gpu/{modlimit,xwayland-glamor}` (+ `/opt/xavier-gpu/{lib/libgpuc-modlimit.so,bin/Xwayland,session/env.sh}`); remove the two files and restart sddm to return to the Phase 2 session. 'Stay awake' was switched on during the tests and **switched off again**. Private files: `~/gpuc/g3`, `~/dsp-egl` (+ egl-wayland), `~/.local/share/xavier-gpu/egl_platform.d/*`. Untested and open: a soak with the shim + Xwayland glamor, 4K60 with GL clients, GPU benefit of Xwayland glamor, Chromium WebGL/video load, Hyprland-patch build result (build-host, 835/1120).

## 15. Packaging of the G3 pieces (2026-11-14, off-board; nothing here has been installed on the board)

Goal: after a reboot the board lands in a documented, reproducible state with nothing that depends on a hand-placed file. The software-rendered session stays the default; everything below is opt-in.

### 15.1 Packages (`xavier_os/packages/gpu-session/`)

| Package | Contents | Source pin (sha256) | Package sha256 (built twice, identical) |
|---|---|---|---|
| `egl-wayland-xavier` 1.1.24-1 | `libnvidia-egl-wayland.so.1.1.24` (upstream + patches 0002 explicit sync opt-in, 0003 no `card0` requirement), JSON in `/usr/share/xavier-gpu/egl_platform.d/{wayland,wayland+gbm}/` | `4297ebcbe1476347519971c41be648e748aee0e2fdbff4a84bd3b52ef665dcab` (NVIDIA/egl-wayland tag 1.1.24) | `6445f4f16d6d9313c3d25f4651d7a833591cab143f9852053cad025030da53b2` |
| `egl-gbm-xavier` 1.1.4-1 | `libnvidia-egl-gbm.so.1.1.3` (upstream meson names it 1.1.3; patch 0001 accepts the `tegra` GBM backend), JSON `wayland+gbm/15_nvidia_gbm.json` | `9738d7961550a67f2fcca5923374d1869ac214e00e96da6393b7206e3ef293e0` (NVIDIA/egl-gbm tag 1.1.4) | `a746b259606fe22724899ae5c7d58e54b90f72ac33a90b1e862667cc14ed1fbb` |
| `xavier-gpu-session` 0.1.0-1 | `/opt/xavier-gpu/{session/*, lib/libgpuc-modlimit.so, bin/Xwayland (wrapper), bin/chromium-gpu}`, `/usr/share/xavier-gpu/chromium/{gpu-session.conf,NO-GPU-SANDBOX.conf}`, `.INSTALL` hook that writes the `omarchy-gpu` SDDM entry | local files (shim source `b6356bde90b0e3c386709f584fa139bb3fac344f74eb82253c15ff59303af746`) | `cf43df427b05e259409e42a3244f423241e01ca4165538aa2f2dddee8ef710e7` |
| `hyprland-xavier-gpu` 0.57.2-1 | **PKGBUILD only**: Hyprland + `0001-initdrmformats-sort-strict-weak-ordering.patch`; not in `PKGS`, not in the lock, not built as a package | `34dbec0738ab88c8228caf89385662688ab1601ea58fbe5c60a6b6ab383db46d` | not built |

The three built packages are in `inputs.lock` (`generated:pkgbuild` rows for the two upstream tarballs) and `artifacts.lock` (`pkg-*` rows, class `bit`). `aquamarine-xavier-gpu` (already on the board) is unchanged and still built by `gpu-composite/scripts/build.sh pkg`.

**Reproducibility check.** `lock/repro-check.sh packages` on the build host (two fresh builds, same epoch 1794441600, same builder image): 3 identical, 0 different, report `~/xavier-build/GpuComposite/out/pkgs-gpu-session/report-packages.txt`. **Caveat, different from the other packages:** the pinned ALARM snapshot is not on the build host, and `meson`, `eglexternalplatform` and `wayland-protocols` are not in `lock/packages-base.lock` (they would not be in a snapshot either). The builder for these three is therefore a derived image (`xavier-alarm-builder` + live `pacman -Syu` + those makedepends, committed once as `xavier-gpusession-builder`, image id `sha256:a138c10259df…`); both runs used that one image, so the identity holds for that toolchain, not for the snapshot toolchain. `make packages PKGS=gpu-session/...` with `SNAPSHOT=1` will fail on the missing makedepends until they are added to the snapshot (a decision for the pipeline owner).

**2026-11-19 initial dependency recovery.** The retained `xavier-gpusession-builder` image on build-host (`sha256:a138c10259dff555260227ff97354d0c23fc67c20f407dbd3df69c917bfafceb`) contains cached [Meson](https://mesonbuild.com/), [EGL External Platform](https://github.com/NVIDIA/eglexternalplatform) and [Wayland protocols](https://gitlab.freedesktop.org/wayland/wayland-protocols) package files and detached signatures. The three exact files were copied to `~/xavier-backups/gpu-session-dependencies-20261119/` on the Mac, and their SHA-256 hashes checked against `xavier_os/lock/gpu-session-recovered-deps.lock`. A comparison of the image's 228 installed package versions with `packages-base.lock` found 181 matching, 27 different and 20 absent. Adding only these three to the old base lock would **not** reproduce the builder; the full package archive recovery is described below, and a clean rebuild remains open.

`pacman-key --verify` inside the retained image accepted all three detached signatures against that image's keyring (Arch Linux ARM Build System key `68B3537F39A313B3E574D06777193F152BDBE6A6`); this is not an independent audit of the keyring. The retained [Arch Linux ARM package policy](https://archlinuxarm.org/about/package-signing) describes package signing.

The retained builder's local pacman database and sync databases supplied exact-version metadata for all 228 installed packages. `xavier_os/scripts/omarchy/capture_gpu_builder_lock.py` recorded their filenames, versions, repository SHA-256 values and compressed sizes in `xavier_os/lock/gpu-session-builder-packages.lock`. All 228 archives and detached signatures were then preserved in `~/xavier-backups/gpu-session-builder-snapshot-20261119/` on the Mac: 150 from the retained builder cache, 78 from the rolling mirror. `verify_gpu_builder_snapshot.py` checked every size and SHA-256 against the lock and every signature against Arch Linux ARM Build System key `68B3537F39A313B3E574D06777193F152BDBE6A6`, exported from the builder's keyring and checked against the [published fingerprint](https://archlinuxarm.org/about/package-signing). The `snapshot/` subdirectory follows `alarm-snapshot.sh`'s repository layout; its `--check` passed 228/228. This preserves the package inputs, not proof that uncached archive bytes were those originally installed or that the snapshot can reproduce the image; the source of key material was the retained builder, and an independent clean rebuild remains untested.

The signed package snapshot is also on build-host at `~/xavier-build/gpu-session-snapshot-20261119/`, with `core` and `extra` databases generated by `alarm-snapshot.sh --dbs`; the generated databases were copied back to the Mac snapshot. In a `--network none` container, pacman synchronized the local databases and fetched/verified Meson, EGL External Platform and Wayland protocols at the locked versions ([output](30-evidence/gpu-session-offline-mirror-20261119.txt)). No packages were installed and no GPU-session rebuild was run. This separate snapshot can be selected as `ALARM_SNAPSHOT`; it does not change the old base snapshot automatically.

An offline test installed all 228 locked package versions into an empty disposable root and matched the resulting package database to the lock; Python 3.14.10 and Meson 1.12.1 executed in that root ([output](30-evidence/gpu-session-offline-root-20261119.txt)). Install scriptlets were intentionally skipped, and a post-transaction initcpio hook reported `/proc must be mounted`; although pacman exited zero, this is **not** a clean system-image reconstruction or proof of reproducible package builds. No PyTorch or GPU-session package was rebuilt.

The same preserved image was exported to the private Mac backup `~/xavier-backups/gpu-session-dependencies-20261119/gpu-session-builder.tar.zst` (2.8 GiB; SHA-256 `72eb4dc2adb3f144c1220c531676cc8b53da1c7cc8e6eb8c0c71096cdecf6687`). The compressed stream passed `zstd -t`; its OCI index names the original image digest and its four uncompressed layer digests match `docker image inspect` on build-host. This preserves an image, not an independently reconstructed snapshot; image restoration and a rebuild from pinned package inputs have not been tested.

### 15.2 The `/dev/dri/card0` question

tegra-drm is `card1` after a boot because simpledrm owns minor 0 (the board shows `card0` only after the module-reload trick of `phase3.sh tegra_drm_quiesce`, which is not persistent). NVIDIA's EGL names `/dev/dri/card0`. Options weighed: (a) a phantom `card0` node by tmpfiles (hack, misleads every other DRM user), (b) keeping simpledrm from binding (a boot-line change, needs a boot, touches the default path), (c) the module-reload sequence at boot (not robust, touches the display), (d) **the patched egl-wayland (0003)**: `stat(card0)` failing falls back to the render node's device number. (d) is the chosen fix: it needs no boot or kernel change and the default session never loads the library.

### 15.3 What the switches do (all off until the file exists in `~/.local/share/xavier-gpu/`)

| Switch file | Effect |
|---|---|
| `modlimit` | the GPU session preloads `libgpuc-modlimit.so` into Hyprland (cuts NVIDIA's modifier list to 15 entries; GL client windows are not black) |
| `xwayland-glamor` | Hyprland finds `/opt/xavier-gpu/bin/Xwayland`: glamor on NVIDIA EGL through `egl-gbm-xavier` (variant `wayland+gbm`) |
| `chromium-gpu` | `chromium-gpu` runs Chromium with NVIDIA EGL and the safe flags of `gpu-session.conf` |
| `chromium-no-gpu-sandbox` | **security trade-off**: `chromium-gpu` also passes `--disable-gpu-sandbox` (`NO-GPU-SANDBOX.conf`). Without it, with the sandbox ON, every `eglCreateSync` fails (`Can't initialize nvrm channel`; §16 measured, Chromium does not fall back to software). With it the GPU process, which handles untrusted web content, runs unsandboxed. Not created by any package. **Prefer `chromium-gpu-sandbox` (below, §16)** |
| `chromium-gpu-sandbox` | (0.1.0-2, §16) with `chromium-gpu`: `chromium-gpu` preloads `/opt/xavier-gpu/lib/libgpuc-fdbroker.so` into Chromium so the GPU sandbox stays **ON** and the nvrm channel works. If both sandbox switches exist this one wins (the wrapper says so on stderr and does not pass `--disable-gpu-sandbox`). Not created by any package |

The packaged EGL JSON never goes to glvnd's system directory (`/usr/share/egl/egl_external_platform.d` stays empty of NVIDIA entries): `env.sh` points `__EGL_EXTERNAL_PLATFORM_CONFIG_DIRS` at `/usr/share/xavier-gpu/egl_platform.d/<variant>` for one process only. The NVIDIA userland tree (`~/dsp-egl`, `setup-private-dirs.sh --check`) stays a private, non-redistributable prerequisite and is not packaged.

### 15.4 Hyprland: shim or patched package?

The qemu build of the patched Hyprland binary on the build host was at step 884 of 1120 when this was written (about 1.5 steps per minute while the host is busy), so it is unfinished and nothing depends on it. **Recommendation: keep the shim (`modlimit`) as the shipped opt-in mechanism and keep `hyprland-xavier-gpu` as a ready PKGBUILD.** Reasons: the shim is 60 lines and already measured (G3), while a forked compositor package has to follow every Arch Linux ARM `hyprland` update (rebuild of about 1100 steps under qemu, roughly ten hours, plus the aquamarine ABI), and the right end state is the upstream fix (`hyprwm/Hyprland`, not yet submitted). Neither is a default.

### 15.5 Kernel patch 0410

Not in the kernel series. The explicit-sync path hangs in NVIDIA's EGL (C3.1), so the evidence (`evidence/2026-11-13/g3/`) and `phase3.sh k0410` stay in the research tree only.

### 15.6 Board install commands (run by Main after the BOARD GO; not run by the author)

The three files are on the build host in `~/xavier-build/GpuComposite/out/pkgs-gpu-session/` (with `SHA256SUMS`). Copy them to the board (`scp` from build-host through your workstation or directly), then on the board:

```
cd <dir with the three packages>
sha256sum -c SHA256SUMS                      # a746b259…1fbb egl-gbm-xavier, 6445f4f1…53b2 egl-wayland-xavier, cf43df42…10e7 xavier-gpu-session
sudo pacman -U ./egl-wayland-xavier-1.1.24-1-aarch64.pkg.tar.zst ./egl-gbm-xavier-1.1.4-1-aarch64.pkg.tar.zst ./xavier-gpu-session-0.1.0-1-aarch64.pkg.tar.zst
```

`xavier-gpu-session` owns the files that were hand-placed on the board earlier: `/opt/xavier-gpu/{lib/libgpuc-modlimit.so,bin/Xwayland,session/env.sh,session/xavier-gpu-session}` (and `/usr/share/wayland-sessions/omarchy-gpu.desktop` is rewritten by its hook). pacman refuses to overwrite untracked files, so run this once before the `pacman -U` above: `sudo rm -f /opt/xavier-gpu/lib/libgpuc-modlimit.so /opt/xavier-gpu/bin/Xwayland /opt/xavier-gpu/session/env.sh /opt/xavier-gpu/session/xavier-gpu-session`; if pacman still reports "exists in filesystem", remove exactly the files it names. The hook runs `/opt/xavier-gpu/session/install-session.sh --apply` (it needs `aquamarine-xavier-gpu`, already installed). The default session and SDDM autologin are not touched. Then, for the user who runs the GPU session:

```
mkdir -p ~/.local/share/xavier-gpu
touch ~/.local/share/xavier-gpu/modlimit ~/.local/share/xavier-gpu/xwayland-glamor
# optional: touch ~/.local/share/xavier-gpu/chromium-gpu
# optional (0.1.0-2, 16.7): touch ~/.local/share/xavier-gpu/chromium-gpu-sandbox      # keeps Chromium's GPU sandbox ON
# optional, security trade-off (see 15.3): touch ~/.local/share/xavier-gpu/chromium-no-gpu-sandbox
/opt/xavier-gpu/session/setup-private-dirs.sh --check     # NVIDIA userland tree present?
```

Boot discipline (ADR 0013) applies to the reboot itself. After it, `omarchy-gpu` appears as a second SDDM session; the default stays the software session. Expected checks after the reboot: `ls -l /dev/dri` (tegra-drm is `card1`; the patched egl-wayland must still work: `wl_egl_client` from `phase3.sh c0`), `ls /usr/share/egl/egl_external_platform.d/` shows no NVIDIA entry, and `CmaFree >= 256 MiB` after `drop_caches` before starting the GPU session. Removal: `sudo pacman -Rns xavier-gpu-session egl-gbm-xavier egl-wayland-xavier` (the `pre_remove` hook deletes the session entry).

## 16. Chromium with its GPU sandbox ON on the GV11B (2026-11-13, board + build host)

Question: how can Chromium's GPU process, which handles untrusted web content, stay sandboxed on the NVIDIA R36.5.2 userland, without `--disable-gpu-sandbox` and without `--no-sandbox`? Answer, measured: an opt-in `LD_PRELOAD` shim (`libgpuc-fdbroker.so`, in `xavier-gpu-session` 0.1.0-2) that serves the three device opens the sandbox refuses. With it: `Seccomp: 2` in the GPU process, zero `Can't initialize nvrm channel` errors, ANGLE on the GV11B. Rebuilding Chromium is not needed and the stock Arch ARM binary (156.0.8078.79) is unchanged. Evidence: `xavier_os/gpu-composite/evidence/2026-11-13/chromium-sandbox/` (excluded from exports); tools: `gpu-composite/scripts/chromium_sandbox_probe.sh`, `strace_gpu_summary.py`, `fdbroker_unit_test.sh`, `tests/fdbroker_test.c`, `tests/chromium_wrapper_test.sh`.

### 16.1 What was measured (and one correction to §14.3)

Method: `chromium_sandbox_probe.sh` starts ONE Chromium in the live GPU session (throw-away profile in `/tmp`, killed and removed on exit), loads a WebGL2 page (clear-colour readback plus a 5 s animation loop), reads `SystemInfo.getInfo` over CDP, and records `/proc/<gpu>/{status,ns,fd,maps}`. For the syscall view the whole browser runs under `strace -f -ttt -y` (`--gpu-launcher` cannot be used: the GPU process is forked from the unsandboxed zygote, `GpuProcessHost::GetZygote` returns `GetUnsandboxedZygote()`, and is not exec'd, so a launcher wrapper mangles argv).

| fact | sandbox ON, no shim | sandbox ON + shim | `--disable-gpu-sandbox` |
|---|---|---|---|
| GPU process `Seccomp` / `NoNewPrivs` | 2 / 1 | 2 / 1 | 0 / 1 |
| Chromium log | `Activated seccomp-bpf sandbox for process type: gpu-process` | same | none |
| `Can't initialize nvrm channel` / `eglCreateSync failed 0x3003` (45 s page with animation) | 243 / 486 lines (6 / 12 in a 60 s strace run) | **0 / 0** | 0 / 0 |
| CDP `gl_renderer` | ANGLE (NVIDIA Tegra Xavier (nvgpu)/integrated, OpenGL ES 3.2 NVIDIA 540.5.0) | same | same |
| `gpu_compositing`, `webgl`, `2d_canvas`, `rasterization` | enabled, enabled, enabled, enabled_force | same | same |
| WebGL2 `readPixels` of clear (1,0,0.5) | 255,0,127,255 | 255,0,127,255 | 255,0,127,255 |
| animation loop fps (one 5 s sample each) | 48.1 | 46.6 | 54.5 |
| post-sandbox `openat("/dev/dri")` trapped (strace, 60 s) | 12 | 0 | n/a (no filter) |

* **Correction.** §14.3 stated that without `--disable-gpu-sandbox` Chromium falls back to software and that the sandbox blocks nvhost/nvmap. Neither was measured: the GPU process comes up on the GPU either way (compositing, WebGL, ANGLE renderer above); it only keeps failing every `eglCreateSync`. What that costs is **not measured** [INFERENCE: GPU fence sync, hence implicit-sync/`sync_file` export of frames, is unavailable; the fps samples above are single 5 s runs, 46-55 fps, and do not separate the modes]. It is an unclean state, not a working configuration, and it was not explored further.
* **Why it fails.** EGL initialisation happens BEFORE the sandbox starts (`GpuInit::InitializeAndStartSandbox` runs GL init, then `PreSandboxStartup`/`EnsureSandboxInitialized`; `gpu_sandbox_start_early` is off on desktop Linux), so `/dev/nvmap`, `/dev/nvgpu/igpu0/{ctrl,power}`, `nvhost-gv11b`, `nvgpu-gv11b-tsg` and six `renderD128` fds are already open when the filter is installed (`gpu-proc.txt`). After it, NVIDIA's libnvrm_host1x repeats, once per channel (that is, per `eglCreateSync`): `opendir("/dev/dri")` → `open("/dev/dri/renderD128")` → `DRM_IOCTL_VERSION` → `open("/dev/host1x-fence")` → ioctl. The `--disable-gpu-sandbox` trace shows that sequence 8x (8 `/dev/dri`, 9 `renderD128`, 12 `host1x-fence` opens, no errors). With the sandbox on, the first step is trapped (the seccomp filter raises SIGSYS for `openat`; the in-process broker client answers EACCES without any IPC: `fast_check_in_client`; strace prints the trap result as a bogus errno) 12 times, which correlates one to one with the 6 error pairs. So the denied objects are **`/dev/dri` (directory), `/dev/dri/renderD128` and `/dev/host1x-fence`**, not nvmap or nvhost. Other denied opens, identical in every sandboxed run and harmless here: `/proc/stat`, `/sys/devices/system/cpu/*/{online,cache,topology}`, `/dev/urandom`, `stat ~/.nv/GLCache` (NVIDIA's shader cache; [INFERENCE] the GPU then compiles without its disk cache).
* No namespace isolation exists for this process: its pid, mnt, net, user, ipc, uts and cgroup namespaces are the host's (`gpu-proc.txt`, `NSpid` has one entry). `CapEff` is 0.

### 16.2 Source reading (Chromium tag 156.0.8078.79, `chromium.googlesource.com`; only source facts were used)

* `content/common/gpu_pre_sandbox_hook_linux.cc`: the GPU broker's file allowlist is compiled in (`FilePermissionsForGpu`). On desktop Linux (not ChromeOS) it contains `/etc/drirc`, the Vulkan ICD JSON files and `AddStandardGpuPermissions`: `/dev/shm/` (temporary), `/dev/dri/card0..9` (read-write), `/dev/nvidiactl`, `/dev/nvidia0..9`, `/dev/nvidia-modeset`, `/proc/driver/nvidia/params`, `libvk_swiftshader.so`. `/dev/dri` (directory) and `/dev/dri/renderD*` are added only in the ChromeOS branch (`AddDrmGpuPermissions`). `/dev/host1x-fence` is nowhere. The broker commands allowed for the GPU are access, open and stat. The Tegra paths are not in the list either, which is why they have to be opened before the sandbox. `use_nvidia_specific_policies` is only consulted on ChromeOS.
* `sandbox/policy/linux/bpf_gpu_policy_linux.cc`: `ioctl` is allowed without argument filtering, `mmap`/`mprotect` follow the baseline policy, `memfd_create` is restricted; open/openat/access/stat are routed to the broker (`SIGSYS` handler plus `BrokerClient`). `sandbox_linux.cc` and `gpu_main.cc`: a namespace (user/pid/net) sandbox for the GPU process is a `TODO` in this version, and the GPU is seccomp-bpf plus broker only.
* Consequences for the options: **(b) a Chromium flag/policy that adds paths is impossible** (the allowlist is compiled in; no switch reads it), `--gpu-sandbox-start-early` would make it worse (every device open then happens after the filter).

### 16.3 Design: the helper fd server (candidate a2), and why not the others

`libgpuc-fdbroker.so` (source `fdbroker-shim.c`, 411 lines with comments) interposes `open`, `open64`, `openat`, `openat64`, the `_FORTIFY_SOURCE` `__open*_2`/`__openat*_2` variants and `opendir`. It acts only when the process's `/proc/self/cmdline` contains `--type=gpu-process` (Chromium rewrites the zygote-forked process's argv after the fork, so the check is repeated until it matches); everywhere else (browser, renderers, a plain `chromium --version`) it is inert and the sandbox decides.

* The table has exactly three entries: `/dev/dri` (`O_RDONLY|O_DIRECTORY`), `/dev/dri/renderD128` (`O_RDWR`), `/dev/host1x-fence` (`O_RDWR`). Path must match exactly (no traversal, trailing slash, `O_CREAT`, `O_TRUNC`, `O_PATH`, other access modes; `dirfd` must be `AT_FDCWD`); anything else, any error and a missing helper fall through to the real libc function, which the sandbox then refuses (fail closed).
* The first matching open happens before the sandbox (EGL init). There the shim forks a helper with a raw `clone` (before the filter exists). The helper closes every fd except its socket, names itself `gpuc-fdbroker`, sets `PR_SET_DUMPABLE 0`, `PR_SET_NO_NEW_PRIVS` and its own seccomp filter (only `recvmsg`, `sendmsg`, `openat`, `close`, `exit_group`, `rt_sigreturn`), and loops: receive `{magic, table index, flags}` on a `SOCK_SEQPACKET` socketpair, `openat` the table entry itself, return the fd with `SCM_RIGHTS`. The client never sends a path. The helper exits on socket EOF, i.e. with the GPU process.
* Every call yields a **fresh open file description**. That is why the helper beats the alternative **(a1) pre-open and `dup` replay** (rejected): `/dev/dri` directory offsets and the `drm_file`/host1x-fence state would be shared between channels, which NVIDIA's code does not expect.
* **(c) render-node-only or `card1` rewrite** (rejected): the nvrm channel needs the `/dev/dri` directory, `renderD128` and `host1x-fence`; `card1` is the primary node (wider ioctl surface) and neither the directory nor the fence node is allowlisted either. **(b)** rejected above. **Chromium rebuild/patch** rejected by the task (hours to days under qemu, plus a fork to maintain). **`--disable-gpu-sandbox`** stays what it was: a separate explicit opt-in.
* The shim is mapped into the GPU process although `LD_PRELOAD` is not in its environment any more (Chromium scrubs it; the process is zygote-forked): measured in `gpu-proc.txt` (`libgpuc-fdbroker.so` in maps).

### 16.4 Residual attack surface (honest statement)

With the shim the GPU process is **not** equivalent to a sandbox that has no device access. It remains:

* **Kernel driver surface.** The process holds `/dev/nvmap`, `/dev/nvgpu/igpu0/ctrl`, `nvhost-gv11b`, `nvhost-17000000.gpu`, `nvgpu-gv11b-tsg`, `renderD128` (tegra-drm) and `host1x-fence`, and the GPU seccomp policy allows **any `ioctl` on them** (no argument filter). A compromised GPU process can attack the nvmap/nvgpu/tegra-drm/host1x kernel ioctl handlers directly, and through them the kernel. That surface exists identically in the ChromeOS and desktop NVIDIA GPU sandboxes; the sandbox cannot shrink it, it only removes everything else. No measurement of these drivers' hardening was done.
* **The helper.** A compromised GPU process can ask the unsandboxed (same uid) helper for the three nodes, repeatedly. That grants nothing the process did not already have (all three nodes are as accessible to it as the fds it holds; they are the ChromeOS broker's list plus the fence node). The helper reads 12-byte requests only, is non-dumpable (`/proc/<helper>/maps` unreadable), `CapEff 0`, `NoNewPrivs 1`, `Seccomp 2` (all measured). Its `openat` is not argument-filtered at the syscall level (seccomp cannot read paths), so a memory-corruption bug in the 12-byte parser would hand an attacker an unsandboxed same-uid process with `openat`, `sendmsg`, `recvmsg`: file-read through a passed fd, not exec. Killing the helper only makes later opens fail closed (the NVIDIA lib then logs the nvrm error again).
* **What the sandbox still blocks** (policy reading plus the traced denials): file opens, `stat` and `access` outside the broker allowlist (the traces show `/proc/stat`, `/sys/devices/system/cpu/*`, `/dev/urandom`, `~/.nv/GLCache` refused even with the shim), `execve`, `ptrace` and the other syscalls the baseline policy kills or traps. Socket creation and network are blocked by the baseline policy; **[INFERENCE] from the source, not re-measured on the board.** The GPU process does not have a mount/pid/net namespace in any mode (above), so the broker allowlist is the only file barrier.
* Not covered: the browser and renderers are unchanged and as sandboxed as before; the zygote is unsandboxed by design.

Net effect compared to `--disable-gpu-sandbox`: seccomp-bpf and the file broker are back (a GPU-process compromise no longer has the user's whole home, `~/.ssh`, the network and exec), at the price of the kernel driver and helper surface above.

### 16.5 Tests

* Unit (`fdbroker_unit_test.sh`, 34 checks, ALL PASS on build-host x86_64 and on the board aarch64, real kernel seccomp): builds the shim with test paths and with the production gate; under a model sandbox (seccomp denying every `open`/`openat`) it checks serving, fresh descriptions, and the negatives: `/etc/passwd`, `/etc/shadow`, traversal, trailing slash, `O_CREAT|O_TRUNC`, `O_PATH`, wrong access mode, a non-`AT_FDCWD` dirfd, forged helper requests (bad magic, bad index, bad flags: the node is never created or truncated), helper `Seccomp 2`/`NoNewPrivs 1`, helper exits with the client, gate closed means the shim is inert and nothing is served, and no test hook is exported by the production build (symbols: `__open64_2 __open_2 __openat64_2 __openat_2 open open64 openat openat64 opendir`).
* `chromium_wrapper_test.sh` (19 checks, no hardware): no switch means plain; `chromium-gpu` never passes `--disable-gpu-sandbox`; `chromium-gpu-sandbox` preloads the shim and keeps an existing `LD_PRELOAD` behind it; `chromium-no-gpu-sandbox` alone still passes the flag; both switches: the sandboxed mode wins and the wrapper says so; shim file missing: warning, sandbox stays ON; sandbox switches without `chromium-gpu`: nothing happens.
* Board (§16.6): the live GPU process, as above.

### 16.6 Board experiments (soak accounting) and result

All on the board under the running soak (load ~1.0; no stop, no reboot, no SDDM/Hyprland restart, no package, module, ufw, nvpmodel or boot change). Each is one Chromium under a throw-away `/tmp` profile, removed afterwards; after the last run no chromium or `gpuc-fdbroker` process, no `/tmp/gpuc-*`, no `/tmp/org.chromium.Chromium.*` was left (checked). A Chromium window flashed on the user's display during each run. UTC, 2026-11-13:

| window | run |
|---|---|
| 20:10:24-20:11:14 | sandbox ON, `--gpu-launcher` strace (failed: argv mangled; effectively sandbox ON only) |
| 20:12:02-20:13:02 | sandbox ON, whole-browser strace (the measured cause) |
| 20:14:24-20:15:29 | `--disable-gpu-sandbox`, whole-browser strace (reference) |
| 20:27:42-20:28:33, 20:28:47-20:29:10, 20:29:38-20:30:28, 20:30:48-about 20:31:50 | shim development (board-built debug `.so` in `/tmp`, four iterations; the last end not recorded) |
| 20:32:03-20:33:04 | sandbox ON + board-built shim, strace |
| 20:40:30-20:40:53 | sandbox ON + **package-built** shim |
| 20:40:53-20:41:17 | sandbox ON, no shim |
| 20:41:17-20:41:40 | `--disable-gpu-sandbox` |
| 20:42:00-20:42:06 | `fdbroker_unit_test.sh` on the board (gcc, under a second of CPU) |
| 20:42:06-20:43:11 | sandbox ON + package-built shim, strace |

Total Chromium run time about 9.5 min (the ≤3 min per run and ≤30 min limits held); the earliest `/tmp` staging and a sub-second on-board `gcc` compile fall inside the same hour.

**Result with the package-built shim** (`libgpuc-fdbroker.so`, sha256 `c62b0e5c…7494`, copied by hand into `/tmp`, nothing installed): GPU process `Seccomp: 2`, `Seccomp_filters: 1`, `NoNewPrivs: 1`, `CapEff: 0`; 0 `Can't initialize nvrm channel`, 0 `eglCreateSync`; CDP `gl_renderer` ANGLE (NVIDIA Tegra Xavier (nvgpu)), `gpu_compositing`, `2d_canvas`, `webgl` enabled, `rasterization enabled_force`; WebGL2 clear colour reads back 255,0,127,255; the strace shows the helper (pid, `Seccomp 2`) served 8 directory opens and 23 `O_RDWR` opens after the sandbox, `host1x-fence` ioctls and 22 `sync_file` ioctls succeed, and the only remaining denials are the harmless list above; helper gone after teardown. Not measured: sustained WebGL load, video decode, fps differences (single samples only), a screenshot of the page (the readback above is the colour check), and whether a real exploit attempt from a compromised GPU process can reach the helper (the forged-request unit tests are the evidence).

### 16.7 Packaging, hashes, install

`xavier-gpu-session` 0.1.0-2 (`pkgrel` 2): adds `/opt/xavier-gpu/lib/libgpuc-fdbroker.so`, the new `chromium-gpu` wrapper, reworded `NO-GPU-SANDBOX.conf`/`.install` text. The new switch file `~/.local/share/xavier-gpu/chromium-gpu-sandbox` (default OFF; with `chromium-gpu` it sets `LD_PRELOAD=/opt/xavier-gpu/lib/libgpuc-fdbroker.so` for Chromium only, never for the session; if `chromium-no-gpu-sandbox` also exists the sandboxed mode wins and the wrapper prints why; if the `.so` is missing it warns and runs sandbox ON without the shim, never off).

Build on build-host (`~/xavier-build/ChromiumSandbox/`, derived builder image `xavier-gpusession-builder`, 1 CPU, `nice -n 19`, epoch 1794441600, `lock/repro-check.sh packages`, two fresh builds): **IDENTICAL**, `xavier-gpu-session-0.1.0-2-aarch64.pkg.tar.zst` sha256 `f767038633f7da85020ecd35b10801594ffa99448316e1b150395303fdfcb915`, 21111 bytes; `libgpuc-fdbroker.so` `c62b0e5cf455c046f5cfedbb5276118c93b6cf4af06cb4d57d0df7856f637494`, `fdbroker-shim.c` `f4d3acc091af957942d6c2b20f25876821e8496169ee37fe8130305471e41af5`. Lock row `pkg-xavier-gpu-session-0.1.0-2-aarch64` (class `bit`) added to `artifacts.lock`; the 0.1.0-1 row stays (that version is what the board runs); no other row changed. The package and `SHA256SUMS` are in `~/xavier-build/ChromiumSandbox/out/pkgs-gpu-session/`.

Install, at the reboot window Main chooses (the board already has 0.1.0-1 from the R35 install, so this is a plain upgrade, no `rm -f`, no reboot needed for the package itself; do not run it during the soak):

```
# on the board, after copying the package (21 KB) from build-host
cd <dir>; sha256sum -c SHA256SUMS            # f7670386…b915
sudo pacman -U ./xavier-gpu-session-0.1.0-2-aarch64.pkg.tar.zst
touch ~/.local/share/xavier-gpu/chromium-gpu ~/.local/share/xavier-gpu/chromium-gpu-sandbox
/opt/xavier-gpu/bin/chromium-gpu            # sandbox ON; chrome://gpu: ANGLE NVIDIA Tegra Xavier, no 'nvrm channel' in the log
# never create chromium-no-gpu-sandbox for this; if the shim misbehaves: rm ~/.local/share/xavier-gpu/chromium-gpu-sandbox
```

The package 0.1.0-2 and installed wrapper were tested on the board at 21:55:52–21:56:15Z: NVIDIA ANGLE, WebGL2 readback 255,0,127,255, GPU process `Seccomp: 2` and `NoNewPrivs: 1`, no nvrm channel or eglCreateSync errors. The two opt-in switch files were temporary and removed afterward. A sustained workload with the sandbox shim remains untested; see report 36 and its evidence.
