# ADR 0016: GPU-composited Hyprland as an opt-in session

Status: **Proposed** (2026-11-13). Becomes Accepted only when the Phase 2 ladder (report 33 §5, G0-G2) passes on the board with a screenshot, clean kernel log and CmaFree back to its baseline.

## Context

Hyprland 0.57.2 / aquamarine 0.16.0 render on the CPU (Mesa llvmpipe, about 95 % of all cores at 4K60) because Mesa has no GV11B driver. NVIDIA's R36.5.2 EGL/GLES stack runs on the board from a private dir (report 28) but cannot scan out directly without a modifier match, and its EGL device naming and the missing `DRM_CAP_SYNCOBJ_TIMELINE` raised doubts (report 28 §blockers). Report 33 traces the code and finds that aquamarine already carries a render-then-copy path (EVDI / multi-GPU) that can be reused, that Hyprland needs no patch, and that kernel patch 0402 is already in the OOT series.

## Decision (proposed)

1. Add GPU compositing as an **opt-in** second session (`omarchy-gpu` SDDM entry, wrapper `xavier-gpu-session`). The software-rendered session remains the default and the automatic fallback (kill-switch file, CmaFree < 256 MiB, missing pieces, two early exits).
2. Carry four small, env-gated patches against aquamarine 0.16.0 in `xavier_os/gpu-composite/patches/`, shipped as a separate package `aquamarine-xavier-gpu` under `/opt/xavier-gpu` (no `provides`, no replacement of the system library). Hyprland is not patched.
3. NVIDIA userland stays a private, non-redistributed tree; its EGL/GBM environment is scoped to aquamarine's own initialisation so clients keep the Mesa software stack.
4. Kernel patch 0410 (syncobj timeline) is a proposal for G3 only and is not added to the kernel series by this ADR.

## Consequences

* No change to the default boot, session, package pipeline or kernel until Phase 2 passes; promotion to the default session needs a new ADR revision and Main's decision.
* D06 stays BROKEN until proven; GL clients remain on llvmpipe (no egl-wayland in R36.5.2), so the gain is limited to compositor and shell rendering.
* Risk: Hyprland's own EGL device match against NVIDIA's `EGL_DRM_DEVICE_FILE_EXT` (report 33 §2.2) is untested and decides whether the session can start at all.

## Alternatives considered

* Patching Hyprland: unnecessary on the evidence read so far.
* New copy path in aquamarine: rejected, the existing mgpu blit already does GPU-then-CPU fallback.
* Replacing the system aquamarine: rejected (default session must keep working).
