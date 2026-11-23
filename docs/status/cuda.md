# CUDA on the Xavier: status (first-class feature)

State 2026-11-13 (the per-check numbers below were measured 2026-11-12 on `-xavier1-gpu`; the DEFAULT is now `6.18.63-xavier3-gpu`, re-verified 2026-11-13: cuda-extended 23 pass + stress 5/5, llama-bench pp512 150.35 / tg128 8.81, report 30 §10-§11). The user needs CUDA; it works on the default boot entry (L4, mainline 6.18.63-xavier3-gpu + out-of-tree NVIDIA R36.5 GPU stack) and on the stock
`primary` entry. All "measured today" numbers come from the replayable suite `xavier_os/validate/cuda-extended/` run on the live board (L4, user `user`, no sudo) and are
stored verbatim in [`cuda-evidence/`](./cuda-evidence/). Rows without a cited check are `NOT-TESTED` or `[INFERENCE]`. Overview of every feature: [`FEATURES.md`](./FEATURES.md).

**CMA exhaustion incident (2026-11-12): fixed in `-xavier3-gpu` (2026-11-13).** At ~22:14 UTC the display CMA pool (512 MiB) was found at CmaFree ~7 MB and Hyprland could not allocate swapchains
(`drm: failed to allocate buffer of size 35651584`). The cause was display modesets, not CUDA (OOT patch 0405 + render-allowed `DRM_IOCTL_MODE_DESTROY_DUMB`, DISP-32 PASS, report 30 §10); CUDA's first context of a boot still keeps a constant ~37 MiB. History in section 8 and [`cuda-evidence/cma-exhaustion-20261112T2240Z.txt`](./cuda-evidence/cma-exhaustion-20261112T2240Z.txt).

## 1. Per boot entry

| Entry | Kernel | CUDA toolkit | Driver / runtime | cc | Wrapper | llama-bench Qwen3-8B Q4_K_M `-fa 1` pp512 / tg128 | GPU clock | Status |
|---|---|---|---|---|---|---|---|---|
| **L4** `arch-mainline-L4` (DEFAULT) | 6.18.63-xavier3-gpu (DEFAULT since 2026-11-13; the numbers in this row and in section 2 were measured 2026-11-12 on `-xavier1-gpu`; xavier3: llama-bench 150.35 / 8.81, cuda-extended 23 pass + stress 5/5, report 30 §10), OOT host1x/nvmap/nvgpu | 12.2.140 (`/usr/local/cuda-12.2`, host compiler g++-12) | **driver 12060** (R36.5.2 `libcuda.so.1.1`, 41.9 MB) / **runtime 12020**; `R36_CUDA_COMPAT=native` | 7.2, 8 SMs, 31120 MiB shared | `xavier-cuda-env` (**not** `cuda-12.2-env`: "double free" abort on L4) | **149.59 ± 1.13 / 8.77 ± 0.08** (xavier1 numbers: CUDX-20, 2026-11-12 22:34 UTC; = 100.2 % / 101.0 % of the L4 baseline 149.25 / 8.68 and 98.9 % / 96.7 % of the primary 151.22 / 9.07); earlier L4 runs 149.25 / 8.68 (R24 first boot), 149.39 / 8.81 (R25), 148.69 / 8.71 (autoload boot) | devfreq 318.75..675.75 MHz (cap), governor `nvhost_podgov`, EMC pinned 1331.2 MHz | WORKS: CUDX-01..24 = 23 PASS, 1 WARN (CUDX-04); CUDX-25 added later, not yet run |
| **primary** (stock, serial-menu only) | 5.10.216-tegra (R35.6.5) | 12.2.140 via `cuda-compat-12-2` 12.2.34086590 over the stock 11.4 driver | driver **12020** (11040 without the compat dir first in `LD_LIBRARY_PATH`) / runtime 12020 | 7.2, 8 SMs | `cuda-12.2-env` / `cuda12-env` | **151.22 / 9.07** (reference; run 3 times 151.12 / 9.04 in the install study) | MODE_15W_DESKTOP: 318.75..675.75 MHz (`jetson_clocks --show`), 4 cores, EMC 1331.2 | WORKS (2026-11-11/12, reports 06/17, `GPU-03..05` PASS); **CUDX suite NOT-TESTED here** (no boots allowed; thresholds in `thresholds.conf` are `[INFERENCE]` for the CUDX-specific values) |
| **rescue** `arch-usb` | 5.10.216-tegra from the USB key | same stack as primary `[INFERENCE]` | as primary | - | as primary | NOT-TESTED | as primary | NOT-TESTED (boots verified, CUDA never run from the key) |
| L1 / L2 | mainline boot profile, no nvgpu | toolkit installed, no GPU driver | `cuInit` **crashes** in every process (libcuda resolves to the compat lib, `NvRmGpuLibOpen` NULL call) | - | - | - | - | BROKEN by design (report 25 F1); use L4 |
| L3 (retired label) | 6.18.63-xavier1-gpu without display | 12.2 | R36.5.2 | 7.2 | - | 243.22 / 11.46 (report 21 E3b) **uncapped**: GPU devfreq was 114.75-1377 MHz, the 15 W cap did not exist yet; **not a baseline** | uncapped | historical |

Baselines used by the suite (`thresholds.conf`): primary/rescue 151.22 / 9.07, L4 149.25 / 8.68, pass at >= 95 %.

## 2. Measured today on L4 (`cuda-evidence/run3-full-suite-final.*`, 23 PASS / 1 WARN / 0 FAIL, 225 s)

Board `xavier-board`, 6.18.63-xavier1-gpu (the then-DEFAULT kernel; the L4 row above and the numbers below are the 2026-11-12 `-xavier1-gpu` measurements, the DEFAULT is now `-xavier3-gpu`), Hyprland running, GPU capped, EMC pinned, temperature 41-47 C. Exact RESULT/INFO lines: [`run3-raw-program-outputs.txt`](./cuda-evidence/run3-raw-program-outputs.txt).

| Check | Result | Numbers |
|---|---|---|
| CUDX-01 nvcc | PASS | nvcc 12.2.140 (`cuda_12.2.r12.2/compiler.33191640_0`), all 14 programs build for sm_72, SASS present |
| CUDX-02 device | PASS | `Xavier` sm 7.2, 8 SMs, driver 12060, runtime 12020, integrated; 31120 MiB; 512 KiB L2; 48 KiB smem/block, 96 KiB/SM; bus 256 bit; unified addressing, managed memory, cooperative launch, memory pools, stream priorities, host native atomics = 1; **concurrentManagedAccess = 0, pageableMemoryAccess = 0, directManagedMemAccessFromHost = 0** |
| CUDX-03 streams | PASS | 4 streams, priority range 0..-5, events, `cudaStreamWaitEvent` verified |
| CUDX-04 managed memory | **WARN** | CPU<->GPU round trips and zero-copy PASS; `cudaMemPrefetchAsync` to GPU and to CPU return **error 101 (invalid device ordinal)**; `cudaMemAdvise` PreferredLocation **101**; ReadMostly and AccessedBy 0; GPU kernel after CPU touch 7.2-14 ms for 64 MiB |
| CUDX-05 graphs | PASS | 5-node captured graph x200 = 1005 us/launch vs 894 us/iteration with plain streams (graphs are *slower* for this tiny workload); explicit kernel-node graph x10 OK |
| CUDX-06 cooperative groups | PASS | `grid.sync()` over 64 blocks (8 SMs x 8 resident) |
| CUDX-07 NVRTC + driver API | PASS | NVRTC 12.2 -> sm_72 CUBIN (6344 B) and compute_72 PTX (4568 B, JIT by driver 12060), both loaded with `cuModuleLoadData` and verified |
| CUDX-08 tensor cores | PASS | fp16 WMMA 256^3 max_abs_diff 0; 80 HMMA instructions in SASS; naive 1024^3 kernel 0.23-0.33 TFLOPS |
| CUDX-09..12 | PASS | cuFFT 11.0.8 (1-D DFT diff 8.7e-5, round trips 1.4e-6 / 8.3e-7); cuRAND 10.3.3 (XORWOW, MRG32k3a, Philox, mean/var within 5 sigma of 16 Mi samples); cuSPARSE 12.1.2 (SpMV 3.6e-7, SpMM 1.4e-6); cuSOLVER 11.5.2 (LU 6.3e-6, Cholesky fp64 1.1e-14, SVD 7.6e-6) |
| CUDX-13 cuBLAS | PASS | 12.2.5.6 (`120205`): GemmEx fp16 tensor-op diff 0, Hgemm 0, strided-batched 0, cuBLASLt fp16 matmul diff 0 (1 algo); 1024^3 fp16 1.38-1.39 TFLOPS, fp32 SGEMM 0.33-0.56 TFLOPS (short runs, governor ramp: indicative only) |
| CUDX-14 compute-sanitizer 2023.2.2 | PASS | memcheck 0 errors on `t_streams`; planted OOB write found (2 errors: invalid `__global__` write + error 719). Each trapped kernel makes nvgpu log `gv11b_gr_intr_record_sm_error_state ... hww_global_esr 32` (a breakpoint/pause bit): expected, accounted by the suite |
| CUDX-15 tools | PASS | cuda-gdb (CUDA 12.2 release), nvdisasm, cuobjdump run; only the version command of cuda-gdb is exercised (no debug session) |
| CUDX-16 | PASS | cuDNN absent, TensorRT absent (expected state) |
| CUDX-17 tegrastats | PASS | RAM, per-core CPU, `GR3D_FREQ`, `AUX/CPU/GPU@C`; rails CPU/SOC/CV/VDDRQ/SYS5V report mW, **`GPU 0mW/0mW`** (no GPU rail mapping) |
| CUDX-18 multi-process | PASS | 2 processes x 15 s: 295 + 295 verified passes (a single process does ~40.7 passes/s: 1222 in 30 s) -> time-slicing with ~3 % total loss |
| CUDX-19 memory stress | PASS | 16.00 GiB cudaMalloc in 512 MiB chunks in 4.12 s, filled + verified 0 mismatches (0.32 s), peak RAM use 65.7 %, `cudaMemGetInfo` free 10661 MiB of 31120; MemAvailable after free 23164 vs 23100 before (earlier pilot with a warm nvmap pool: 21998 vs 25840 before, i.e. the pool retained ~3.8 GB) |
| CUDX-20 llama-bench | PASS | pp512 149.59 >= 141.79, tg128 8.77 >= 8.25 (95 % of 149.25 / 8.68) |
| CUDX-21 next to Hyprland | PASS (22:35) / **FAIL (22:51)** | 22:35: 30 s of verified CUDA load (1222 passes), Hyprland answered 18 probes (`hyprctl` + `grim`) in <= 221 ms, same PID. 22:51 after the warm reboot: 4 of 8 probes failed (max 5043 ms), see section 9 |
| CUDX-22 GPU cap | PASS | devfreq 318.75..675.75 MHz; highest sampled 675.75 MHz |
| CUDX-23 temperature | PASS | peak 46 C (ceiling 70), RAM peak 65 % |
| CUDX-24 kernel log | PASS (after the fix below) | 15 new lines (docker0/veth lines from another agent, drop_caches), none suspicious |
| CUDX-25 CMA drift | added after the incident; **not run as a judged check on the board**; the same data was taken per invocation (section 8): 0 MiB change for every check except the first CUDA context of the boot (-37 MiB, CUDX-02) | `post-reboot-cma-*` |

The first full run [`run1-full-suite-before-klog-fix.*`](./cuda-evidence/run1-full-suite-before-klog-fix.tsv) had **CUDX-24 FAIL**: the nvgpu SM-error line triggered by the sanitizer's planted OOB kernel
appeared in the log window. Verified attribution (the line appears only in the window of the `t_oob` run, never during the clean `t_streams` run); the suite now accounts that window
(`run2-klogfix-CUDX-14-24.json`) and waits 2 s for journald before comparing logs. This was a suite defect, not a driver fault, but it shows that **every GPU exception of a user program is logged as `[ERR]` by nvgpu**.

## 3. Library and feature status

| Feature | Status | Where | Evidence / numbers | Notes, next step |
|---|---|---|---|---|
| nvcc 12.2 (sm_72) | WORKS | L4, primary | CUDX-01; GPU-08; `nvcc --version` 12.2.140 | needs host g++ <= 12 (`gcc12` package, `NVCC_APPEND_FLAGS=-ccbin /usr/bin/g++-12` via `xavier-cuda-env`); fragile against rolling Arch glibc/gcc |
| CUDA runtime API | WORKS | L4, primary | CUDX-02/03/05/19; run 3 | - |
| CUDA driver API | WORKS | L4 | CUDX-07 (`cuModuleLoadData`, `cuLaunchKernel`) | - |
| Streams, events, priorities | WORKS | L4 | CUDX-03 | - |
| Unified (managed) memory | WORKS-WITH-CAVEAT | L4 | CUDX-04 | prefetch/PreferredLocation return 101, no concurrent CPU/GPU access (`concurrentManagedAccess=0`): code must not rely on prefetch hints (llama.cpp does not) |
| cuBLAS | WORKS | L4, primary | CUDX-13, GPU-05; 190 sm_72 ELF members in `libcublas.so.12` | **only 12.2.5.6 has Volta SASS**; 12.6/12.9 cuBLAS give `ARCH_MISMATCH` (jetson-nixos table, report 16) |
| cuBLASLt | WORKS | L4 | CUDX-13 (fp16 matmul, 1 algo) | - |
| cuFFT | WORKS | L4 | CUDX-09 | 11.0.8.103 |
| cuRAND | WORKS | L4 | CUDX-10 | 10.3.3.141 |
| cuSPARSE | WORKS | L4 | CUDX-11 | 12.1.2.141 |
| cuSOLVER | WORKS | L4 | CUDX-12 | 11.5.2.141 (cuSOLVER Mg, cuSolverRF not tested) |
| NPP, nvJitLink, CUPTI, nvToolsExt | NOT-TESTED | L4 | libraries present in `/usr/local/cuda-12.2/lib64` (NPP 12.2.1.4, CUPTI 2023.2.2) | no test program |
| NVRTC | WORKS | L4 | CUDX-07 | 12.2.140; PTX JIT by the R36 driver works |
| cuDNN | BROKEN | L4, primary | CUDX-16: absent. Stock JetPack 5.1.7 ships cuDNN 8.6.0 **for CUDA 11.4 only**; NVIDIA has no cuDNN for CUDA 12 on JetPack 5 | blocks PyTorch/ONNX GPU convolutions; no candidate verified [INFERENCE: a cuDNN 8.9 / 9.x aarch64 build with sm_72 would have to be found and tested] |
| TensorRT | BROKEN | L4, primary | CUDX-16: absent. TRT 8.5.2 (JetPack) works only with CUDA 11.4; TRT 10 deprecates, 10.5 removes Volta | not planned; the 11.4 stack is not on the Arch rootfs |
| NVML / `nvidia-smi` | NOT-PLANNED | both | absent (checked); NVML does not exist on Tegra | use `tegrastats` (WORKS, CUDX-17); `jtop` absent |
| cuda-gdb | WORKS-WITH-CAVEAT | L4 | CUDX-15: runs (CUDA 12.2 release) | no real debug session was run |
| compute-sanitizer | WORKS | L4 | CUDX-14 (memcheck finds the planted OOB) | racecheck/synccheck/initcheck not run; each trapped kernel logs an nvgpu `[ERR]` line |
| Nsight Systems / Compute / nvprof | NOT-TESTED | both | `nsys`, `ncu`, `nvprof` ABSENT on L4 (stock JetPack lists Nsight 2022.x for 11.4) | would be needed to explain the ~3-4 % `fa=0` llama.cpp gap |
| CUDA graphs | WORKS | L4 | CUDX-05 | no speed-up on tiny graphs (1005 vs 894 us) |
| Cooperative groups | WORKS | L4 | CUDX-06 | `cudaLaunchCooperativeKernel` supported |
| Tensor cores (Volta HMMA) | WORKS | L4 | CUDX-08, CUDX-13 (1.4 TFLOPS fp16) | llama.cpp must not use `GGML_CUDA_FORCE_MMQ` (-40 % prompt speed on Volta) |
| PyTorch | NOT-TESTED | - | nothing run on the board for 12.2; JP5 index stops at 2.1.0a0/cp38; third parties built 2.7.1 on 12.2/12.4 | needs cuDNN (BROKEN above) |
| TensorRT-LLM | NOT-PLANNED | - | needs sm_80+ | - |
| vLLM | NOT-PLANNED | - | no NVML on Jetson, sm_80+ kernels, no aarch64 wheels; porting 1Cat-vLLM <= ~1.2x [INFERENCE] | use llama.cpp |
| `xavier_lite` (W4A16 paged-attention server) | BROKEN | host only | host-tested on CPU; `HAS_KERNELS` is always False (kernels do not exist) | its README Phase 1/3 statuses and 25-30 tok/s claims are stale/unsupported |
| llama.cpp (CUDA 12.2 native build, b12282 `aa75ff323`) | WORKS | L4, primary | CUDX-20; install study (6 models, 15 W) | see section 4 |
| ONNX Runtime | NOT-TESTED | - | no data anywhere | - |
| OpenCV with CUDA | NOT-TESTED | primary | JetPack lists OpenCV 4.5.4; CUDA build never verified; none on Arch | - |
| Docker GPU / nvidia-container-toolkit | NOT-TESTED | L4 | `nvidia-container-toolkit`, `nvidia-ctk`, `nvidia-container-cli` not installed, `/etc/docker` absent (checked 2026-11-12) | path in section 7 |
| CUDA inside containers | NOT-TESTED | L4 | on stock Ubuntu (2026-11-11) `docker run --runtime nvidia dustynv/llama_cpp:r35.4.1` worked (CUDA 11.4); never re-run on Arch; bind-mounting 12.2 into a container never tried | systemd-nspawn without the `/dev/nv*` nodes fails (`cuInit` = 100) |
| Docker GPU / nvidia-container-toolkit | WORKS-WITH-CAVEAT | L4 | System Docker 29.9.3 with CDI and CSV: standalone `--gpus all` and `device=0` plus explicit NVIDIA runtime verified with pinned Ubuntu ARM64; rollback passed | `runc` remains default; no board reboot or production-isolation proof; Docker access remains privileged |
| CUDA in the Omarchy session | WORKS | L4 | CUDX-21 (30 s load, Hyprland answers <= 221 ms), llama-bench with Hyprland running (CUDX-20) | desktop renders on CPU (llvmpipe): the GPU is free for CUDA |
| CUDA as unprivileged user | WORKS | L4 | whole suite ran as `user` (group `video`; `/dev/nvmap`, `/dev/nvhost-ctrl`, `/dev/nvgpu/igpu0/ctrl` are root:video 0660) | both libnvrm_host1x backends work (DRM `renderD128` + `/dev/host1x-fence`, and `/dev/nvhost-ctrl` patch 0200); R24 §1 |
| Multi-process sharing | WORKS | L4 | CUDX-18 (2 x 295 passes; 2 x 305 post-reboot) | time-sliced; CUDX-21 (session coexistence) PASSed once and FAILed once, see section 9 |
| 16 GiB allocation on the shared DRAM | WORKS | L4 | CUDX-19 PASS twice (run 3, and 22:51 post-reboot: 16.00 GiB in 4.17 s, 0 mismatches, peak RAM 66.5 %); CmaFree unchanged across the allocation (137212 kB at start, peak, after free) | did not touch CMA (section 8); the suite's 85 % RAM guard may stop larger targets; 20 GiB works only without a warm nvmap pool |
| CUDA 12.4 userland | NOT-TESTED | - | third-party only: JP6 compat inside an Ubuntu 22.04 container on R35.6.1 (corupta): deviceQuery PASS, D2D 110.6 GB/s, matrixMul 358 GFlop/s; works up to 12.5 | [`os-cuda.md`](../research/os-cuda.md) section 3, [`cuda-ceiling-and-volta-port.md`](../research/cuda-ceiling-and-volta-port.md) |
| CUDA 12.6 / 12.9 userland | WORKS-WITH-CAVEAT | L4 | the R36.5.2 libcuda reports 12.6 (driver 12060) and runs the 12.2 toolkit (CUDX-02); packages `cuda-compat-12-6` / `cuda-compat-12-9` exist (`R36_CUDA_COMPAT` = 12.6 or 12.9) but only `native` was measured; 12.6/12.8 on the stock R35 driver give error 803 and 12.9 segfaults (third party) | a 12.6+ **toolkit** (nvcc) is untested; its cuBLAS has no Volta SASS; 13.x cannot target sm_72 |
| MAXN / full GPU clock | NOT-TESTED | both | not approved by the user; stock MAXN reference 277 / 13.7 tok/s is third-party (dnewcome, CUDA 11.4) | needs an ADR |

## 4. Performance reference

* **llama-bench Qwen3-8B Q4_K_M `-fa 1 -p 512 -n 128 -r 3`** (15 W mode, EMC 1331.2 MHz, GPU <= 675.75 MHz): primary 151.22 / 9.07; L4 149.25 / 8.68 (first boot), 149.39 / 8.81, 148.69 / 8.71, 149.77 / 8.86 and 149.59 / 8.77 (this study, runs 1 and 3). L4 is within 1.1 % (pp) and 3.3 % (tg) of the stock reference, above the 95 % gate. tg is DRAM-clock limited (achieved ~48 GB/s of 85.2 GB/s theoretical at 1331.2 MHz).
* Other models (primary, 15 W, install study): tg128 fa=1 Llama-3.2-3B 19.05, Qwen3-8B 9.04, Qwen2.5-7B 9.14, Gemma-3-12B 5.77, Qwen2.5-14B 5.02 tok/s; pp512 355 / 151 / 158 / 93 / 79. CUDA 12.2 gives new-model support, not speed (vs 11.4: pp equal, tg -9 %..+7 %).
* `-DGGML_CUDA_FORCE_MMQ=ON` costs ~40 % prompt speed on Volta (Qwen3-8B pp 149.6 -> 88.0): do not enable.
* **Vulkan vs CUDA 12.2** (primary, stock Tegra Vulkan ICD 1.3.212, same llama.cpp commit): Qwen3-8B tg128 6.85 vs 9.07 (75.5 %), pp512 53.4 vs 150.9 (35 %); Qwen2.5-7B tg 79-82 %, pp 36 %; Llama-3.2-3B tg 81-85 %, pp 35 %; identical greedy text; no cooperative-matrix extension. Not run on L4. [`vulkan-vs-cuda-xavier-20261111.md`](../research/benchmarks/vulkan-vs-cuda-xavier-20261111.md)
* bandwidthTest (primary, 15 W): H2D 16.2, D2H 19.1, D2D 62.4 GB/s ([`cuda-122-install-20261111.md`](../research/cuda-122-install-20261111.md)). Not run on L4.
* This study on L4 (indicative, short runs): cuBLAS fp16 GEMM 1024^3 1.39 TFLOPS, fp32 0.33-0.56; 16 GiB cudaMalloc + fill in 4.1 s.
* llama-server smoke (primary, Qwen3-8B, 4 slots): 1 request 8.9 tok/s, 4 concurrent 18.9 tok/s aggregate (2.2x).

## 5. Memory and unified-memory behaviour

The Xavier GPU shares the 32 GB LPDDR4x with the CPU (`integrated=1`, 31120 MiB reported total, 256-bit bus). `cudaMalloc` is served by nvmap from a **page pool of 995 846 pages (3890 MB)** created at boot;
freed pages go back to the pool, so `MemAvailable` after a large free can be up to ~3.8 GB lower than before (pilot) or equal (run 3: 23164 vs 23100 MiB). Peak RAM during the 16 GiB test is 65-70 %.
Managed memory works for data but not for hints (CUDX-04). VMM is available to llama.cpp (`VMM: yes`).

## 6. GPU cap, power mode, thermal

* Cap: a udev rule runs `xavier-gpu-cap` when `/sys/class/devfreq/17000000.gpu` appears (first GPU open): min 114.75 -> 318.75 MHz, max 1377 -> 675.75 MHz (journal: 22:12:10 UTC today); governor `nvhost_podgov`; available steps 114.75 ... 1377 MHz. `status`: `GPU_CAP=yes`. Equal to the stock MODE_15W_DESKTOP limit, so L4 is comparable to `primary`.
* `cudaDevAttrClockRate` reports 1 377 000 kHz regardless of the cap; use devfreq `cur_freq` / `tegrastats GR3D_FREQ` for the real clock.
* There is no nvpmodel on mainline (the CPU runs 8 cores vs 4 on stock). **MAXN, `jetson_clocks` and clock changes are not approved** and the suite never touches them (CUDX-22 fails if the cap is missing).
* Thermal: idle 40.5-43 C, under llama-bench max 46.5 C (R25), peak 46-47 C during the whole suite; fan via the kernel `pwm-fan` cooling device (state 1 of 3). Suite ceiling: no test starts at >= 70 C, kill at 75 C.

## 7. Containers: manual GPU access works; NVIDIA runtime NOT-TESTED

On 2026-11-13, a network-isolated `busybox:latest` container on L4 ran `deviceQuery` successfully (one Xavier, driver 12.6, runtime 12.2, sm_72) and a separately compiled 32-element CUDA vector kernel returned the expected values. Both used explicit `--device` mounts for `/dev/nvmap`, `/dev/nvhost-ctrl`, `/dev/nvgpu/igpu0/{ctrl,as,channel,tsg}`, `/dev/host1x-fence` and `/dev/dri/renderD128`; the host `/usr` and `/usr/lib` were mounted read-only, with the host NVIDIA and CUDA libraries on `LD_LIBRARY_PATH`. This proves manual device passthrough, not a self-contained image or production-ready container isolation.

The NVIDIA Container Toolkit, `--runtime nvidia` and `--gpus` remain untested; no Docker daemon configuration was changed. The broad host-library mounts and exposed device ioctls are security and portability caveats; do not treat this smoke test as a recommended deployment recipe.

Security note: the nodes are `root:video 0660` (`/dev/host1x-fence` is 0666, `renderD128` 0666); joining the `docker` group is root-equivalent (SEC-08).

## 8. Open problem: CMA exhaustion (2026-11-12) and the new check CUDX-25

* Facts (journal, UTC, kernel t0 21:43:54): first CUDA process of the boot at 22:12:10 (`xavier-gpu-cap`); a drm.debug atomic-modeset storm from another activity began 22:12:03; first `drm: failed to allocate buffer of size 35651584` (a 4K XRGB dumb buffer) from Hyprland at 22:14:20; 734 such lines by 22:36; Hyprland restarted at 22:16:43 and again at 22:35:59; at 22:36 `CmaTotal` 524288 kB, `CmaFree` 7068-7100 kB, 256 CMA pageblocks with ~1.7k free pages in zone DMA, nvmap page pool full and no `/dev/nvmap` holder, 5 DRM framebuffers (3840x2160 and 1152x864) still registered. An SDDM restart did not free CMA.
* My CUDA runs overlapped this window: a pilot series 22:12-22:22 (incl. one 16 GiB stress), the suite at 22:24-22:28 (16 GiB stress ~22:26) and 22:31-22:35 (16 GiB stress ~22:33). **CmaFree was not recorded before 22:36, so CUDA/nvmap cannot be convicted or cleared.** cudaMalloc uses the nvmap page pool, not a CMA allocation, by every observation so far, but pinned pages in a movable CMA area would also block a contiguous allocation `[INFERENCE]`.
* Response: `run.sh` now records `CmaFree` before and after every check (kB in the notes and the JSON fields `cma_free_before_kb` / `cma_free_after_kb`) and the new blocker **CUDX-25** fails if a check does not return CmaFree to within 16 MiB (`CMA_DRIFT_MIB`; the first judged check of a run gets a one-time 64 MiB, see below); `t_memstress` logs CmaFree at start, at peak and after free; CUDX-24 flags `drm failed to allocate buffer`. The selftest covers the logic.
* **Experiment after Main's warm reboot (2026-11-12 22:46-22:52 UTC, L4, CmaFree 170 MiB at the start: ReplayTests' display bisect had already taken ~275 MiB of the 444 MiB present at boot).** ReplayTests' finding (their measurement, relayed): every modeset to a *different* size permanently leaks the swapchain buffers (1080p -> 4K30: -96 MiB, 4K -> 1080p: -24 MiB, -> 720p: -11 MiB; same-size modeset, dpms, config reload, `grim`: 0), a kernel-side leak. My run: 24 checks, **one invocation per check**, CmaFree read around each (`cuda-evidence/post-reboot-cma-per-test-20261112T2246Z.txt`, `post-reboot-cma-summary.json`), the 16 GiB stress last, abort rule < 128 MiB (never reached: minimum 133 MiB):
  * **CUDX-02 (the first CUDA context of the boot): 170 -> 133 MiB, -37 MiB, not returned after the process exited.**
  * Every other check: delta 0 MiB. That includes compiling 14 programs (CUDX-01), all later CUDA contexts, cuBLAS/cuFFT/cuSOLVER, compute-sanitizer, two concurrent processes, llama-bench with the 4.7 GB model, and **the 16 GiB stress (CUDX-19): CmaFree 137212 kB at start, at peak and after free, `MemAvailable` 23091 MiB -> 10418 MiB at peak -> 22946 MiB**.
  * Reading: ordinary CUDA work and large `cudaMalloc` did not consume CMA; display modesets leak (ReplayTests: ~96 MiB for one 4K change) and by themselves suffice to exhaust 444 MiB, consistent with the incident (modeset storm began 22:12:03, before my first GPU open at 22:12:10). **Not proven:** the original incident's cause (no CmaFree record existed before 22:36), and *what* took the 37 MiB at the first CUDA open (one sample; Hyprland or another process could have contributed). To settle it: reboot, read CmaFree, run only `run.sh --only CUDX-02` with nothing else on the board, read again.
  * Consequence for CUDX-25: a plain per-check limit of 16 MiB would fail the first run after every boot, so the first judged check of a run gets `CMA_FIRST_OPEN_MIB`=64 MiB once (shown as an info line); a leak in that first check smaller than 64 MiB would be hidden. **CUDX-25 as a single judged check was not run on the board** (the per-check numbers above are the same measurement taken from outside, one invocation per check).
* Caveat of the criterion: page cache of large files can take free CMA pages and trigger a false CUDX-25 FAIL (not observed: CUDX-13/20 showed delta 0); CUDX-01 (compilation) is excluded as a precaution.
* **Update 2026-11-13 (page cache did happen):** the 12 h soak's cuda-extended run c15 failed `CUDX-25` ("lost 29/122/32 MiB") while a 22.7 GB file copy was filling the page cache; the same copy took CmaFree to 39 MiB and aborted the soak (report 31 §5c). Measured: 14 GB of file I/O = CmaFree 402 -> 12 MiB in 5 s, `drop_caches` restored it. `run.sh` now reads CmaFree before and after every check after `sync; drop_caches 1` (sudo -n when not root); a drift that survives the drop still fails `CUDX-25`. Selftest 204 assertions. Not yet re-run on the board.

## 9. Failures and caveats kept on record

| Item | Detail |
|---|---|
| CUDX-04 managed-memory hints | `cudaMemPrefetchAsync` and `cudaMemAdvise(PreferredLocation)` return 101 on L4 (WARN, not hidden) |
| `cuda-12.2-env` on L4 | aborts with "double free"; always use `xavier-cuda-env` (R26 §10.2) |
| CUDX-24 false FAIL in run 1 | sanitizer trap logged by nvgpu; fixed in the suite, see section 2 |
| CUDX-21 FAIL at 22:51 UTC | single-test run after the warm reboot (CmaFree 133 MiB): 4 of 8 `hyprctl`/`grim` probes failed, max latency 5043 ms (the 5 s probe timeout) while the CUDA load itself passed; the same check passed at 22:35 (18 probes, <= 221 ms) on the pre-reboot session. **Cause not established**: Hyprland after ReplayTests' repeated modesets, or concurrent board activity; CmaFree did not move during the test and no `drm failed to allocate buffer` line appeared (CUDX-24 PASS, 0 new lines) |
| L1/L2 | any `cuInit` crashes |
| cuBLAS >= 12.4 | no Volta SASS (ARCH_MISMATCH) |
| cuDNN / TensorRT | absent |
| cuDNN / TensorRT | cuDNN 9.10.2 passes tested FP32/FP16 grouped convolution and gradients; TensorRT 10.3/10.4 cannot create a builder config on L4. TensorRT 8.5.2 (CUDA 11.4) builds and runs GPU and DLA-requested engines with exact outputs; DLA placement unverified |
| `tegrastats` power | `GPU 0mW/0mW` |
| nvfancontrol | disabled on mainline (R35 daemon aborts); fan by kernel cooling device |
| `GGML_CUDA_NO_VMM` | env var is a no-op in this llama.cpp (compile-time CMake option) |
| Pilot-only data | the first pilot runs (22:12-22:22) were not archived verbatim; the final numbers above come from runs 1 and 3 |
| Another agent | `docker0`/`veth` and `drop_caches` kernel lines in the final run belong to a parallel board user, not to the suite |
| Stale docs | `llm-inference.md` "CUDA 12.6 baked in" is wrong; `os-cuda.md` (2026-08-03) says 12.x is a "research curiosity": superseded by the 12.2 install study and by L4 |

## 10. Replay

```sh
# on the workstation: copy, run on the board as user, fetch results, clean up
COPYFILE_DISABLE=1 tar --exclude tests -cf - -C xavier_os/validate cuda-extended | ssh xavier 'tar -C ~ -xf -'
ssh xavier 'cd ~/cuda-extended && ./run.sh --out ~/cuda-extended/out --tag board --bench /mnt/llm-models/Qwen3-8B-Q4_K_M.gguf --llama-bench ~/llama.cpp-cuda122/build-default/bin/llama-bench'
```
Off-board self-test: `xavier_os/validate/cuda-extended/tests/selftest.sh`. Interface and thresholds: [`README.md`](../../xavier_os/validate/cuda-extended/README.md).

## Evidence files ([`cuda-evidence/`](./cuda-evidence/))

`run3-full-suite-final.{log,json,tsv}` (23 PASS / 1 WARN) · `run3-raw-program-outputs.txt` (every program's RESULT/INFO lines, sanitizer output, llama-bench table, the expected nvgpu line) ·
`run1-full-suite-before-klog-fix.{log,json,tsv}` (the CUDX-24 FAIL) · `run2-klogfix-CUDX-14-24.json` · `l4-environment.txt` (versions, libs, nodes, devfreq, tegrastats, packages) ·
`cma-exhaustion-20261112T2240Z.txt` (CMA state, DRM framebuffers, nvmap pool, timeline).

Post-reboot CmaFree experiment (2026-11-12 22:46-22:52 UTC, one invocation per check): `post-reboot-cma-per-test-20261112T2246Z.txt` (CmaFree MiB before/after every check), `post-reboot-cma-per-test-logs.txt` (each run's console), `post-reboot-cma-summary.json` (per-check cma_free_before_kb/after_kb), `post-reboot-cma-json/` (JSON of CUDX-02, -19 and -21).
