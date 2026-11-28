# CUDA 12.6 full support on the Xavier — gap plan

Status: living plan, 2026-11-26. Baseline evidence: [report 37](../research/omarchy-port/37-cuda-126-native.md),
[validation queue](../status/cuda126-validation-queue.md), [FEATURES](../status/FEATURES.md) rows CU09-CU34,
[ADR 0018](../decisions/0018-native-cuda-126-side-by-side.md).

"Full support" here means: on the L4 boot (`arch-mainline-L4`, `6.18.63-xavier3-gpu`), the native CUDA 12.6.85
userspace on the R36.5.2 driver is installed reproducibly, every capability the T194 hardware and the R36 driver
actually expose is implemented and validated with retained evidence, and the remaining gaps are named NVIDIA or
hardware limits with evidence rather than untested claims. It does not mean "NVIDIA supports this configuration":
Xavier is outside NVIDIA's CUDA 12.x Jetson support matrix, so all of this is first-party work.

## Baseline already verified (2026-11-25)

| Area | State | Evidence |
|---|---|---|
| Toolkit | CUDA 12.6.85 native, cuBLAS 12.6.1.4 (12.6.4.1 fails on Xavier), cuDNN 9.10.2.21-1, NPP/nvJPEG, NVRTC, cuBLASLt, cuFFT, cuRAND, cuSPARSE, cuSOLVER, cuDLA, NVTX, CUPTI | report 37, ADR 0018 |
| Runtime/API | `cuda-extended` 12.6: **27 pass / 0 fail / 2 warn / 2 skip** (2026-11-24); CUDX-28..30 driver API, 2-D copy, graphs, VMM sharing, cuDNN set | [log](../research/omarchy-port/43-cuda-extended-126-20261124.log) |
| Portability | 13/13 runtime, 19/19 numerical libraries; VMM partial map unsupported; tools partially gated as the user (TOOL-16 needs root), all 16 TOOL checks pass as root with the packaged gdb launcher | queue §7, [replay 2026-11-26](../research/omarchy-port/30-evidence/cuda126-acceptance-20261126.txt) |
| Containers | CSV runtime + CDI; CUDA workloads pass in isolated and system daemons | queue §2, ADR 0020 |
| ONNX Runtime | 1.22.0 built from SWH archive + 5 patches; 639/719 valid models fully on CUDA; QLinearMatMul 440/440 byte-exact | [report 45](../research/omarchy-port/45-onnxruntime-cuda-source-20261124.txt) |
| OpenCV | 4.11.0 with CUDA 12.6 + cuDNN, contrib; dnn/CUDA checks pass | [report 42](../research/omarchy-port/42-opencv-cuda-126-20261124.txt) |
| PyTorch | private 2.x wheel: cuDNN conv/gradients, SDPA, NCCL same-GPU, cuFile compat mode pass | queue §7 |
| NCCL | 2.x same-GPU multi-rank, collectives, fault path pass; build reproducible | queue §7 |
| GDS | `xcufile` M1-M5 pass on the 64 KiB L5 kernel; default L4 has 4 KiB pages | [report 39](../research/omarchy-port/39-gds-port.md), ADR 0021/0022 |
| DLA | `nvhost-nvdla` on `arch-mainline-L4-dla` & `7.3.6-xavier1-gpu` L5 + `dla.dtb`; `cudlaDeviceGetCount` = 2; TRT 8.5.2 & **8.6.2 pure DLA `ForeignNode` Core 0/1 exact inference + `dla_irq_placement.py` `overall: EVIDENCE`** (`+34` IRQs/core) | [report 38](../research/omarchy-port/38-dla-driver.md), [report 50](../research/omarchy-port/50-7.3-full-parity-and-beyond.md) |
| **`7.3.6` L5 & L4 DEFAULT** | `7.3.6-xavier1-gpu` (`4 KiB` + DLA) promoted DEFAULT `L4` & `7.3.6-xavier4k-gpu` (`64 KiB` GDS) on `L5`: `run_acceptance` `default` `6/6` PASS, `extended` PASS, `ort` PASS, `opencv` PASS, `portability` INCOMPLETE (`t_runtime` 13/13 + `t_libraries` 19/19 PASS; VMM partial-map & unprivileged `ncu` skips), zero-env R36 Vulkan `1.3.251` compute (`65536/65536 bad=0`), Docker+Podman NVML/`nvidia-smi` CDI, `xavier_lite` HTTP+CUDA (`37/37` + `146` unit), `vllm-main` probed to `sm_75` PTX `tanh` floor | [report 50](../research/omarchy-port/50-7.3-full-parity-and-beyond.md), [report 53](../research/omarchy-port/53-optimize-omarchy-cuda126-kernel73.md) |
| cuDSS | independent 31-entry-point shim; NVIDIA 0.5 sample passes; 34 ABI checks | ADR 0023, [report 41](../research/omarchy-port/41-cudss-compat-first-sample-20261124.txt) |

## Gap matrix

| # | Gap | Status | Blocker | Plan |
|---|---|---|---|---|
| G1 | 12.6 is the default on R36 (`*-gpu`) boots; 12.2 stays the `primary` default and the escape hatch (ADR 0024) | DONE 2026-11-26 | ADR 0024; board evidence in `30-evidence/cuda126-default-flip-20261126.txt` | Post-flip gate: `check_default` 6/6, extended 28 pass / 0 fail / 1 warn / 2 skip, llama.cpp b12282 built and benched against 12.6; rollback is a package operation or `--cuda 12.2`. |
| G2 | PyTorch reproducibility | PARTIAL | Three wheels exist (f311263d non-FA; a77af and 9a6a57 FA) and none is a controlled pair: the two FA builds differ in the FA glue source (`xavier_flash_torch.cu`/`.h`) and in the ccache launcher (plain `/usr/bin/ccache` vs guarded `ccache-launch`). Their `libc10.so` has an identical instruction stream (6066 differing instructions, 0 mnemonic changes; `.text` 820368 bytes, 2458 `.text` symbols at identical addresses), so the libc10 bytes differ only in address displacements; `libtorch_cuda.so` differs more (`.text` 52114448 vs 52075280 bytes) because the glue source changed. Byte reproducibility is not established; no same-source rebuild exists | P2: rebuild one source revision (the integration-5 tree) in the same directory with the same flags and ccache disabled; compare wheel and library hashes; keep the artifact and the recipe. Evidence: [wheel comparison](../research/omarchy-port/30-evidence/cuda126-pytorch-wheel-repro-20261126.txt). |
| G3 | FlashAttention integration | DONE | PyTorch glue integration 5 (backward staging rework; glue and TU files unchanged from integration 4): fp16 BHSD GQA/MQA, dropout RNG, CUDA graph, top-left non-square, head dim <=256; 84 integration checks pass on the temporary linked library and on the packaged wheel (byte-identical results) ([evidence](../research/omarchy-port/30-evidence/pytorch-flash-integration5-20261126.txt)) | P2: measured against the stock Sm70 kernels with paired timing; the FA path is slower for every measured prefill shape (0.37-0.83x) and for backward (0.51-1.03x); decode is parity. Remaining: varlen, fp32, arbitrary masks, bias, strided inputs without copies, torch.compile, performance tuning. |
| G4 | TensorRT 10.x | VENDOR LIMIT | TRT 10.3/10.4 cannot create a builder config on T194; JetPack 6/TRT 10 targets Orin; current TRT lists 8.0+ | P1: document the boundary and keep TRT 8.5.2 as the only Xavier TRT. Do not binary-patch. |
| G5 | DLA end-to-end | PARTIAL (IRQ placement PASS on `7.3.6` + TRT 8.6.2) | **`7.3.6-xavier1-gpu` + `dla.dtb` PASSED Core 0 & Core 1 `ForeignNode` exact inference + `dla_irq_placement.py` `EVIDENCE` (`+34` IRQs/core, `+3` runtime `enqueueV2`, 2026-11-28, [report 50](../research/omarchy-port/50-7.3-full-parity-and-beyond.md));** TRT 10.4 remains broken and direct `kDIRECT_IO` requires input reformatting fallback on GPU | P3: extend representative model coverage if needed; keep DLA DTB opt-in/tested. |
| G6 | Managed memory / UVM | PLATFORM LIMIT | `concurrentManagedAccess=0`; hints return 101; no UVM module in the mainline OOT stack | P1: document as unsupported; do not ship a shim. |
| G7 | VMM partial mapping | DRIVER LIMIT | `cuMemMap` on a partial allocation returns `CUDA_ERROR_NOT_SUPPORTED` | P1: document; whole-allocation aliasing and IPC already pass. |
| G8 | GPUDirect Storage on default L4 | PARTIAL | GDS requires 64 KiB pages; L4 is 4 KiB; only the L5 kernel has the GDS variant | P3: keep GDS as the opt-in L5 capability; do not change the default kernel. |
| G9 | nvJPEG hardware path | MAINLINE LIMIT | No `/dev/nvjpg` on the mainline stack; `nvjpegCreateEx(NVJPEG_BACKEND_HARDWARE)` returns 7 `ARCH_MISMATCH`, the default backend returns 0 ([probe](../research/omarchy-port/30-evidence/cuda126-nvjpeg-hw-20261125.txt)) | P1: documented; CPU/GPU path stays the supported path. |
| G10 | NPP raw error semantics | VENDOR LIMIT | Two stride-status cases return `NPP_SUCCESS` where docs say `NPP_STEP_ERROR`; resize precision undocumented | P1: keep the adapter (`npp_copy_checked.h`) and the raw results as evidence; do not suppress. |
| G11 | cuDSS coverage | PARTIAL | Shim covers 31 entry points, single-rank, host-bridged device pointers; Hermitian/complex/batches/hybrid/distributed `NOT_SUPPORTED` | P3: extend only against real consumer requirements; keep the vendor library out. |
| G12 | CUDA 12.9 | NOT-TESTED | 13.x drops sm_72; 12.9 support on Volta is not guaranteed | Out of scope for "12.6 full support"; a separate staging decision. |
| G13 | Coverage breadth | PARTIAL | 639/719 ORT models; 80 with CPU nodes; NPP/nvJPEG subsets; sanitizer modes; profiler metrics | P1/P2: extend the replay matrix; record each unsupported case. |
| G14 | Installer / fresh-board | PARTIAL | Isolated install and fresh-root package test pass; no end-to-end fresh-board install with the private artefacts | P4: run the installer on a disposable root and document the manual steps. |
| G15 | Ship / licensing | OPEN | NVIDIA-derived binaries stay local; single-board evidence; no public release | P4: follow `docs/ship/RELEASE-CHECKLIST.md`; keep the single-board caveat. |

## Boundary notes (exact failures, not claims)

- **TensorRT 10.x (G4).** `createBuilderConfig()` returns `Internal Error (Add the maximum per-core SRAM size for
  the new device.)` on a GPU-only network, with 0 and with 2 DLA cores; the 10.4 userspace maps `sm_72` to `t194`
  and has no SRAM entry for it. JetPack 6 — the only JetPack that ships TensorRT 10 — targets Orin; the current
  TensorRT support matrix starts at compute capability 8.0, and Xavier is 7.2. The supported Xavier TensorRT is
  the JetPack 5 8.5.2 baseline (CUDA 11.4). Evidence: [report 37](../research/omarchy-port/37-cuda-126-native.md),
  [DLA-visible trace](../research/omarchy-port/30-evidence/cuda126-trt104-dla-visible-20261123.txt).
- **Managed memory (G6).** `concurrentManagedAccess=0`; `cudaMemPrefetchAsync`, GPU preferred-location and
  accessed-by return 101 from both runtime and driver; no `nvidia-uvm` module or `/dev/nvidia-uvm` in the mainline
  OOT stack. Evidence: [matrix](../research/omarchy-port/30-evidence/cuda126-memory-matrix-20261117.txt).
- **VMM partial mapping (G7).** Mapping one granule of a three-granule allocation returns
  `CUDA_ERROR_NOT_SUPPORTED`; whole-allocation mapping, aliases, remap and POSIX-fd sharing pass. Evidence:
  [partial map](../research/omarchy-port/30-evidence/cuda126-vmm-partial-map-20261121.txt).
- **nvJPEG hardware (G9).** `nvjpegCreateEx(NVJPEG_BACKEND_HARDWARE)` returns 7 `ARCH_MISMATCH`; the default
  backend returns 0; no `/dev/nvjpg`. Evidence: [probe](../research/omarchy-port/30-evidence/cuda126-nvjpeg-hw-20261125.txt).
- **NPP stride errors (G10).** Two raw `nppiCopy_8u_C3R_Ctx` invalid-stride cases return `NPP_SUCCESS` and modify
  the destination where the docs say `NPP_STEP_ERROR`; `nppiResize` has no documented pixel-centre mapping
  (`nppiResizeSqrPixel` does). The checked adapter rejects invalid strides before the call. Evidence:
  [independent stride controls](../research/omarchy-port/30-evidence/cuda126-npp-independent-20261119.txt),
  [square-pixel resize](../research/omarchy-port/30-evidence/cuda126-npp-square-pixel-20261121.txt).

## Phases and acceptance

### P1 — evidence and boundaries (no boots, no kernel changes)

1. Re-run the 12.6 acceptance set and keep one index: `cuda-extended` (12.6), `cuda-portability`, ORT, OpenCV,
   PyTorch smoke, NCCL quick, GDS check on L5. Acceptance: every suite's result is linked from this document.
   The gate is [`xavier_os/validate/cuda126/run_acceptance.sh`](../../xavier_os/validate/cuda126/run_acceptance.sh);
   `extended` and `opencv`/`ort` pass, `portability` is INCOMPLETE only on the known VMM partial-map skip and the
   unprivileged `ncu` check, `gds` is skipped by design on L4. TOOL-14 needs the packaged debugger launcher:
   `CUDX_CUDA_GDB=$(command -v xavier-cuda-12.6-gdb)` (the plain toolkit binary cannot find its backend).
   Result and logs: [acceptance evidence](../research/omarchy-port/30-evidence/cuda126-acceptance-20261125.txt).
   Replayed 2026-11-26 with no regression: extended 27/0/1w/3s, portability INCOMPLETE, ORT and OpenCV PASS,
   GDS SKIP on L4 ([replay evidence](../research/omarchy-port/30-evidence/cuda126-acceptance-20261126.txt)).
   The portability suite run as root with `CUDX_CUDA_GDB=/usr/bin/xavier-cuda-12.6-gdb` passes all 16 TOOL
   checks (TOOL-14 needs the launcher's debugger backend; TOOL-16 needs root), leaving only the VMM
   partial-map skip as the incompleteness.
2. Write the boundary notes for G4, G6, G7, G9, G10 with the exact error text and the vendor documentation link.
   Acceptance: each row in FEATURES/cuda.md points to a retained log, not a claim.
3. Extend the replay matrix where a cheap gap exists (sanitizer modes, NPP/nvJPEG subsets, ORT model coverage).
   Acceptance: new results are recorded as PASS/FAIL/SKIP with counts.

### P2 — framework reproducibility

1. PyTorch: clean rebuild from the pinned inputs; compare the wheel and `libtorch_cuda.so` hashes; keep the
   artifact and the recipe. Acceptance: two independent builds match or the differences are explained.
2. FlashAttention: the PyTorch integration is finished (integration 4); dropout/GQA/backward and the top-left
   non-square/head-dim-256 cases pass 84 integration checks on the temporary library and on the packaged wheel.
   The benchmark against the stock Sm70 kernels is measured with paired timing: slower for every measured
   prefill shape and for backward, decode parity. Acceptance: consumer-visible correctness and a measured
   comparison, not a standalone microbenchmark. Performance tuning is a separate follow-up; varlen/fp32/
   arbitrary masks remain unsupported.
3. ONNX Runtime: keep the patch series reproducible; extend coverage only where a consumer needs it.

### P3 — hardware-dependent ports

1. DLA: verify placement (inspector or kprobe) and run representative models; keep the experimental label.
2. GDS: keep the 64 KiB L5 path as the opt-in GDS capability; validate the write path and error recovery.
3. cuDSS: extend only against real consumer requirements; keep the vendor library out.

### P4 — productization

1. Decide the default posture (G1) with an ADR; keep the 12.2 default until P1/P2 are green.
2. Run the installer end-to-end on a disposable root; document the manual steps and the rollback.
3. Ship: licensing, single-board evidence, no proprietary binaries.

## Decisions needed

- **D1 — default toolkit.** **Done 2026-11-26: 12.6 is the default on R36 boots (ADR 0024).** 12.2 stays the
  `primary` default and the `--cuda 12.2` escape; the flip changed the default for llama.cpp, Docker builds and scripts,
  so it was gated on the acceptance set plus a llama.cpp build/benchmark against 12.6.
- **D2 — TensorRT.** Accept TRT 8.5.2 as the only supported TensorRT on Xavier and document TRT 10.x as a vendor
  limit (recommended).
- **D3 — GDS.** Keep GDS as the opt-in 64 KiB L5 capability, not a default-L4 feature (recommended).
- **D4 — DLA.** Keep the DLA label experimental until placement and representative-model validation pass
  (recommended).

## Out of scope

- CUDA 13.x (sm_72 dropped), TensorRT 10.x on T194, cuSPARSELt (SM 8.0+), NVML (Jetson), vLLM/TensorRT-LLM.
- Multi-board and multi-node claims; single-board evidence only.
