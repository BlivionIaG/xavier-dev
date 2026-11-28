# CUDA on the Xavier: status (first-class feature)

State 2026-11-28: **CUDA 12.6.85 is the default on R36 (`*-gpu`) boots, including the newly promoted DEFAULT `arch-mainline-L4` (`7.3.6-xavier1-gpu` + `dla.dtb`, [R51](../research/omarchy-port/51-7.3-default-podman-nvml.md)); `6.18.63-xavier3-gpu` is `arch-mainline-L4-prev` (menu 5), and 12.2.140 stays the default on the stock `primary` boot (ADR 0024)**. Post-flip evidence on the board: `check_default` 6/6, `cuda-extended` 28 pass / 0 fail / 1 warn / 2 skip (driver/runtime 12060, cuBLAS 120601, cuDNN 9.10.2), `cuda-portability` INCOMPLETE only on the known unprivileged-`ncu` and VMM partial-map gaps, llama.cpp b12282 built against 12.6: pp512 149.53 ± 0.48 / tg128 8.72 ± 0.06 on `6.18.63` and **149.30 ± 0.99 / 8.74 ± 0.06 on `7.3.6-xavier1-gpu`** ([R50](../research/omarchy-port/50-7.3-full-parity-and-beyond.md), [evidence](../research/omarchy-port/30-evidence/cuda126-default-flip-20261126.txt)). An open-source NVML implementation (`xavier_os/nvml/` -> `/usr/local/lib/libnvidia-ml.so.1`) now provides `0 MiB`-CMA GPU telemetry for Python/PyTorch and Podman CDI containers. The 12.2 per-check numbers below were measured 2026-11-12/13 on `-xavier1-gpu`/`-xavier3-gpu` and remain the 12.2 evidence. The user needs CUDA; it works on the default boot entry (`L4`, mainline `7.3.6-xavier1-gpu` + out-of-tree NVIDIA R36.5 GPU stack) and on the stock
`primary` entry. All "measured today" numbers come from the replayable suite `xavier_os/validate/cuda-extended/` run on the live board (L4, user `user`, no sudo) and are
stored verbatim in [`cuda-evidence/`](./cuda-evidence/). Rows without a cited check are `NOT-TESTED` or `[INFERENCE]`. Overview of every feature: [`FEATURES.md`](./FEATURES.md).

**CMA exhaustion incident (2026-11-12): fixed in `-xavier3-gpu` (2026-11-13).** At ~22:14 UTC the display CMA pool (512 MiB) was found at CmaFree ~7 MB and Hyprland could not allocate swapchains
(`drm: failed to allocate buffer of size 35651584`). The cause was display modesets, not CUDA (OOT patch 0405 + render-allowed `DRM_IOCTL_MODE_DESTROY_DUMB`, DISP-32 PASS, report 30 §10); CUDA's first context of a boot still keeps a constant ~37 MiB. History in section 8 and [`cuda-evidence/cma-exhaustion-20261112T2240Z.txt`](./cuda-evidence/cma-exhaustion-20261112T2240Z.txt).

## 1. Per boot entry

| Entry | Kernel | CUDA toolkit | Driver / runtime | cc | Wrapper | llama-bench Qwen3-8B Q4_K_M `-fa 1` pp512 / tg128 | GPU clock | Status |
|---|---|---|---|---|---|---|---|---|
| **L4** `arch-mainline-L4` (DEFAULT, `7.3.6`) | **`7.3.6-xavier1-gpu`** (`4 KiB` + `dla.dtb`, promoted DEFAULT 2026-11-28, [R51](../research/omarchy-port/51-7.3-default-podman-nvml.md); `6.18.63-xavier3-gpu` kept as `arch-mainline-L4-prev` menu 5) | 12.6.85 (`/usr/local/cuda-12.6`, host compiler `g++-12`) default (ADR 0024); 12.2.140 selectable (`--cuda 12.2`) | **driver 12060 / runtime 12060** (`libnvidia-ml.so.1` open-source ABI `12.540.5.0`) | 7.2, 8 SMs, 31119 MiB shared | `xavier-cuda-env` | **149.30 ± 0.99 / 8.74 ± 0.06** (`7.3.6`, 12.6 `aa75ff323`, 2026-11-28) | devfreq `318.75..675.75 MHz`, EMC `1331.2 MHz` | WORKS ([R50](../research/omarchy-port/50-7.3-full-parity-and-beyond.md), [R51](../research/omarchy-port/51-7.3-default-podman-nvml.md)): `check_default` `6/6`, `cuda-extended --stress` `28/0/1w/2s` (`CUDX-25` `0 MiB` drift), root `check_tools` `16/16`, ORT, OpenCV, PyTorch `2.14.1`, `cudss`, NCCL, DeepStream 7.0 + HW JPEG, TRT 8.6.2 DLA Core 0/1 `EVIDENCE`, open-source NVML + Podman GPU CDI PASS |
| **L5 (`7.3.6`, opt-in GDS)** `arch-mainline-L5` | `7.3.6-xavier4k-gpu` (`64 KiB` GDS) | 12.6.85 default (`12.2.140` escape; host `g++-12`) | **driver 12060 / runtime 12060** | 7.2, 8 SMs, 31119 MiB | `xavier-cuda-env` | `n/a` (subset verified via `run_acceptance`) | devfreq `318.75..675.75 MHz`, EMC `1331.2 MHz` | WORKS (2026-11-28, [R50](../research/omarchy-port/50-7.3-full-parity-and-beyond.md)): ORT (`5s`), OpenCV (`8s`), & **`64 KiB` GDS** (`xcufile` + `nvidia-fs 2.31.5`, `0.80 GiB/s`, `100` cycles `0 bad`, `4/4` acceptance) PASS |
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

## 2a. Re-run of the whole suite on the shipped DEFAULT (2026-11-23)

The suite was re-run on L4 as it ships now (`6.18.63-xavier3-gpu`, 4 KiB pages, Hyprland on the TV, user `user`) after the
checks CUDX-28 (runtime API surface) and CUDX-29 (cuDNN layer set) were added. Raw results:
[`cuda-evidence/20261123T220712Z-...-cuda-extended.json`](./cuda-evidence/20261123T220712Z-6.18.63-xavier3-gpu-mainline-l4-cuda-extended.json)
and `.tsv`, written by `run.sh --profile mainline-l4 --out`.

| toolkit | result | notes |
|---|---|---|
| **12.2 (R35 default / R36 escape)** | **26 pass / 0 fail / 1 warn / 2 skip**, 285 s | the warn is CUDX-04 (iGPU prefetch/advise hints, platform behaviour); skips are CUDX-26/29 (no cuDNN in the 12.2 tree). pp512 **149.62** / tg128 **8.77**; CUDX-19 16 GiB stress; CUDX-21 Hyprland answered 20 probes (max 232 ms) under load; CUDX-25 CmaFree returned after all 27 tests. **2026-11-24 rerun after the glibc C23 header fix: 26 pass / 0 fail / 1 warn / 4 skip**, 259 s ([log](../research/omarchy-port/44-cuda-extended-122-20261124.log)); the extra skips are CUDX-20 (no model given) and CUDX-21 (TV blanked), as in the 12.6 run |
| **12.6 (default on R36 since 2026-11-26)** | **26 pass / 1 fail / 1 warn / 1 skip**, 288 s | raw result: `cuda-evidence/20261123T221201Z-...`; the fail is CUDX-21 and its root cause is the blanked output, not CUDA: 4 of 8 probes (every `grim` one) timed out while `hyprctl` answered in 73 ms, `hyprctl monitors` reported `dpmsStatus: 0` (idle blank), and `grim` hung at every format and output until the display was woken — after `systemctl restart sddm` it captured in 185 ms. CUDX-21 now wakes a blanked output (`hl.dsp.dpms("on")`) or SKIPs with that reason. pp512 **149.49** / tg128 **8.84**; cuDNN 9.10.2 passes CUDX-26/29; CUDX-02 reports driver 12060 = runtime 12060. **2026-11-24 rerun: 27 pass / 0 fail / 2 warn / 2 skip**, 278 s ([log](../research/omarchy-port/43-cuda-extended-126-20261124.log)): the warns are CUDX-01 (expected — nvcc is 12.6 and not the suite's default 12.2 release) and CUDX-04 (platform hints); the skips are CUDX-20 (no model given) and CUDX-21 (TV blanked at the time). It must be run with `CUDX_ENV_CMD=xavier-cuda-12.6-env`: setting only `CUDX_CUDA_HOME` leaves the suite using the `xavier-cuda-env` (12.2) wrapper for `nvcc` and the runtime, which produces a 12.2 run that merely links 12.6 libraries |
| **12.6 post-flip (2026-11-26)** | **28 pass / 0 fail / 1 warn / 2 skip**, 250 s | default `xavier-cuda-env` on L4 (ADR 0024): CUDX-01 nvcc 12.6 built 20 programs; CUDX-02 driver 12060 = runtime 12060; cuBLAS 120601, cuFFT 11206, cuRAND 10307, cuSPARSE 12504, cuSOLVER 11.6.4, cuDNN 9.10.2; warn CUDX-04 (platform hints); skips CUDX-20 (no model given) and CUDX-21 (TV DPMS off); CUDX-25 worst drop 0 MiB; llama.cpp b12282 built with this toolkit: pp512 149.53 / tg128 8.72 ([JSON](../research/omarchy-port/30-evidence/20261126T223633Z-6.18.63-xavier3-gpu-mainline-l4-cuda-extended.json), [TSV](../research/omarchy-port/30-evidence/20261126T223633Z-6.18.63-xavier3-gpu-mainline-l4-cuda-extended.tsv)) |

CUDX-28 passes on the shipped 12.2 stack: `cudaMemcpy2D`, `cudaMemsetAsync`, a texture object read by a kernel,
`cudaGraphExecUpdate` of a kernel parameter, four host threads with their own streams and a clean `cudaDeviceReset` +
re-init. CUDX-27 also passes on 4 KiB pages (VMM allocation shared by POSIX fd + interprocess event).
`CUDX-30` (driver API) passes on the same stack: two primary-context retains return one context, a second thread pushes it and
allocates, `cuMemAllocPitch` + `cuMemcpy2D` round trip, `cuMemsetD32Async`, `cuStreamWriteValue32`/`WaitValue32` ordering, an
explicit memory pool with an attribute round trip, and `cuGetProcAddress` resolves `cuMemAlloc` (driver API reports 12060).

The 2026-11-12 `CUDX-21` failure in the pre-promotion run (report 30 §9) has the same signature and the same explanation:
the session had blanked its output, and a screencopy probe cannot complete on a DPMS-off output. It was not a compositor
stall and not a CUDA side effect.

## 3. Library and feature status

| Feature | Status | Where | Evidence / numbers | Notes, next step |
|---|---|---|---|---|
| nvcc 12.2 (sm_72) | WORKS | L4, primary | CUDX-01; GPU-08; `nvcc --version` 12.2.140 | needs host g++ <= 12 (`gcc12` package, `NVCC_APPEND_FLAGS=-ccbin /usr/bin/g++-12` via `xavier-cuda-env`); fragile against rolling Arch glibc/gcc |
| CUDA runtime API | WORKS | L4, primary | CUDX-02/03/05/19; run 3 | - |
| CUDA driver API | WORKS | L4 | CUDX-07 (`cuModuleLoadData`, `cuLaunchKernel`) | - |
| Streams, events, priorities | WORKS | L4 | CUDX-03 | - |
| Unified (managed) memory | WORKS-WITH-CAVEAT | L4 | CUDX-04 | prefetch/PreferredLocation return 101, no concurrent CPU/GPU access (`concurrentManagedAccess=0`): code must not rely on prefetch hints (llama.cpp does not) |
| cuBLAS | WORKS | L4, primary | CUDX-13, GPU-05; 190 sm_72 ELF members in `libcublas.so.12` | Default is 12.2.5.6. Jetson 12.6.1.4 also has sm_72 and passed staged matmul tests; 12.6.4.1 fails on Xavier ([report](../research/omarchy-port/37-cuda-126-native.md)) |
| cuBLASLt | WORKS | L4 | CUDX-13 (fp16 matmul, 1 algo) | - |
| cuFFT | WORKS | L4 | CUDX-09 | 11.0.8.103 |
| cuRAND | WORKS | L4 | CUDX-10 | 10.3.3.141 |
| cuSPARSE | WORKS | L4 | CUDX-11 | 12.1.2.141 |
| cuSOLVER | WORKS | L4 | CUDX-12 | 11.5.2.141 (cuSOLVER Mg, cuSolverRF not tested) |
| NPP, nvJitLink, CUPTI, nvToolsExt | WORKS-WITH-CAVEAT | L4 | CUDA 12.6 NPP, nvJitLink, CUPTI and NVTX each passed focused checks ([report](../research/omarchy-port/37-cuda-126-native.md)) | Standalone CUPTI activity tracing required root and its sample's NVTX injection setting; Nsight Systems captured NVTX as an ordinary user. Broader APIs and the CUDA 12.2 copies are untested. nvJPEG: the default backend works, but the hardware decoder backend returns `ARCH_MISMATCH` because the mainline stack has no `/dev/nvjpg` ([probe](../research/omarchy-port/30-evidence/cuda126-nvjpeg-hw-20261125.txt)) |
| NVRTC | WORKS | L4 | CUDX-07 | 12.2.140; PTX JIT by the R36 driver works |
| cuDNN | WORKS-WITH-CAVEAT | L4 | Optional cuDNN 9.10.2 on CUDA 12.6: `CUDX-26` forward smoke and [PyTorch grouped training](../research/omarchy-port/30-evidence/cuda126-pytorch-cudnn-trace-fixed-20261121.txt) passed FP32/FP16 forward, input gradients and filter gradients with native backend traces | Absent from the default CUDA 12.2 environment; other shapes, APIs and performance unverified |
| TensorRT 10.3 / 10.4 | BROKEN | L4 | 10.3 (CUDA 12.5) and 10.4 (CUDA 12.6) fail to create a builder config on L4, GPU-only case included, with 0 and with 2 DLA cores reported | The aarch64 10.x userspace has no working T194 DLA SRAM entry; use the JetPack 5 8.5.2 baseline instead |
| TensorRT 8.5.2 (JetPack 5, CUDA 11.4) | WORKS-WITH-CAVEAT | L4-dla | GPU-only engine and a DLA-requested conv3x3+ReLU engine build, deserialize and run with exact outputs on every element (3 runs, negative control) | DLA placement unverified (three `Failed to deserialize DLA loadable` tactic warnings before the plan is built); legacy userspace, not CUDA 12.6 |
| NVML / `nvidia-smi` | WORKS-WITH-CAVEAT | L4 | open-source `xavier_os/nvml/` (`libnvidia-ml.so.1` + `/usr/local/bin/nvidia-smi` CLI, ABI `12.540.5.0`, 0 MiB CMA): `test_nvml` (1000-cycle `fd_delta=0`, `cma_delta_kb=0`), PyTorch FP16 matmul telemetry (`49%` util, `1126 mW`), `nvidia-smi` (`-L`, `-q`, `--query-gpu=...`, `1331 MHz` EMC via `/etc/xavier/emc-pin.conf`), and rootless/rootful bridged Podman `ubuntu:22.04` CDI PASS ([R51](../research/omarchy-port/51-7.3-default-podman-nvml.md), [R52](../research/omarchy-port/52-fix-broken-and-caveats.md)) | NVIDIA proprietary `nvidia-smi` binary absent on Tegra; discrete-GPU-only NVML APIs return `NOT_SUPPORTED` |
| cuda-gdb | WORKS-WITH-CAVEAT | L4 | CUDX-15: runs (CUDA 12.2 release) | no real debug session was run |
| compute-sanitizer | WORKS-WITH-CAVEAT | L4 | CUDX-14 memcheck finds the planted OOB; CUDA 12.6 racecheck and initcheck detected planted errors and cleared controls | `synccheck` not run; each trapped memcheck kernel logs an nvgpu `[ERR]` line |
| Nsight Systems / Compute / nvprof | WORKS-WITH-CAVEAT | L4 | Optional CUDA 12.6 Tegra Nsight Systems traced 12 WMMA kernels as an ordinary user; Nsight Compute profiled one kernel as root with clock/cache control disabled (`allow_all=1` does not bypass `ncu`'s direct `geteuid()==0` check, [R53](../research/omarchy-port/53-optimize-omarchy-cuda126-kernel73.md)) | `nvprof`, GUI and broader metrics remain untested |
| CUDA graphs | WORKS | L4 | CUDX-05 | no speed-up on tiny graphs (1005 vs 894 us) |
| Cooperative groups | WORKS | L4 | CUDX-06 | `cudaLaunchCooperativeKernel` supported |
| VMM aliases, remapping and cross-process sharing | WORKS-WITH-CAVEAT | L4 | CUDX-27 verified POSIX-fd sharing and IPC event synchronization on 12.2 and 12.6; [12.6 portability test](../research/omarchy-port/30-evidence/cuda126-vmm-partial-map-20261121.txt) verified full-allocation aliases, retain, permissions, slot remap and cleanup | Mapping only part of an allocation returned `CUDA_ERROR_NOT_SUPPORTED`; legacy IPC memory handles are distinct and unsupported |
| Tensor cores (Volta HMMA) | WORKS | L4 | CUDX-08, CUDX-13 (1.4 TFLOPS fp16) | llama.cpp must not use `GGML_CUDA_FORCE_MMQ` (-40 % prompt speed on Volta) |
| PyTorch | WORKS-WITH-CAVEAT | L4 | Official CUDA 12.6 aarch64 wheels lack `sm_72` kernels; the locally rebuilt private wheel passed [GPU integration checks](./cuda126-validation-queue.md#7-reusable-cuda-feature-coverage-and-129-comparison) | Private, incrementally linked wheel; a clean reproducible source build of the same artifact is not established |
| TensorRT-LLM | BLOCKED | - | requires `sm_80+` Ampere/Hopper MMA instructions absent on Xavier (`GV11B sm_72`) | hard ISA constraint (`CU35`); TensorRT 10.x builder also fails on T194 |
| vLLM | BROKEN | L4 | `vllm-main` configured with Python `3.14.10`, Torch `2.14.1`, `triton 3.9.0`, CUDA `12.6` (`CMAKE_RC=0`, `39/347` TUs built), then hit `ptxas` `.target sm_75` `tanh` wall in `gdn_prefill_conv.cu` ([R53](../research/omarchy-port/53-optimize-omarchy-cuda126-kernel73.md)) | Upstream `vllm-main` dropped `sm_72` & requires Turing+ `sm_75`; older `v0.8.5` gates Python `<= 3.12`/`torch 2.6`; use `xavier_lite` (`CU26`) for native `sm_72` serving |
| `xavier_lite` (W4A16 paged-attention server + `sm_72` CUDA kernels) | WORKS | L4 | Native `sm_72` `libxavier_lite_kernels.so` built cleanly (`HAS_KERNELS=True`), `awq_loader.py` nibble-shift fixed; `146` non-HTTP + `37` HTTP `test_server.py` PASS + live `uvicorn` `/health`, `/v1/models`, `/v1/chat/completions` + `awq_gemm.linear` on `cuda:0` PASS; AWQ GEMM **`19.03x` speedup** (`0.650 ms` vs `12.374 ms`), paged GQA `max_diff=0.000000`, `cma_delta_kb=0` ([R52](../research/omarchy-port/52-fix-broken-and-caveats.md), [R53](../research/omarchy-port/53-optimize-omarchy-cuda126-kernel73.md)) | Multi-GB real HF AWQ weight streaming benchmark remains open (HTTP test used mocked tiny config weights + live `cuda:0` kernels) |
| llama.cpp (CUDA 12.2 native build, b12282 `aa75ff323`) | WORKS | L4, primary | CUDX-20; install study (6 models, 15 W) | see section 4 |
| ONNX Runtime | WORKS-WITH-CAVEAT | L4 | 1.22.0 built from the Software Heritage archive with CUDA 12.6 + cuDNN 9.10.2 (`xavier_os/validate/ort/build.sh`, at `/opt/ort-1.22-cuda`): the CUDA-only session (CPU fallback disabled) runs the conv/relu/pool/matmul/softmax graph on the GPU from the C API (283 ms init, 436 ms run, 207 MiB device memory, 2.98e-08 vs the CPU EP) and from the CPython 3.14 wheel with the Python bindings (352 ms init, 412 ms run, 9.07e-09 vs NumPy); no PyPI wheel works (1.29.0/1.32.0 link `libcublasLt.so.13`, CUDA 13 dropped sm_72) and the upstream repository was removed from GitHub on 2026-11-17; pybind11 3.1.0 is patched in for CPython 3.14; coverage 2026-11-25 (fresh provider): 639 of the 719 valid ONNX models in the ORT test tree load with every node on CUDA (80 have 2197 CPU nodes: shape subgraphs, 16-bit QDQ, opset-8 DQ, QuantizeLinear/ai.onnx.ml gaps; int32 DQ + DQL + uint8 MMI flipped 30 models); squeezenet 35.5->7.5 ms, bart_tiny 1244.8->133.1 ms; TFBert's 1235 CPU shape nodes drop to 0 once its batch is frozen, and enable_cuda_graph=1 takes it from 28.9 to 6.33 ms; the C-API runner t_ort_model reproduces squeezenet 6.36x and the frozen TFBert 0.27x | TensorRT EP not built (no TensorRT installed; 10.4 cannot build on T194, the working 8.5.2 is CUDA 11.4); QLinearMatMul/MatMulInteger kernels added by patches 0005/0004; QLinearConv/QAttention/QGemm still absent (cuDNN int8 is only fast via engine 44), int32-bias DequantizeLinear patch 0003 verified (opset 10/13/19-21/axis, CUDA-only, exact; the earlier failure was the stale capi provider, build.sh fixed), DynamicQuantizeLinear/uint8 MatMulInteger now place and are 82/82 bit-exact (patch 0004; per-column zp rejected at Run, y_zero_point host sync) and QLinearMatMul is in patch 0005 (440/440 byte-exact, all 8 type combos, 1.8-2.2x the CPU EP at 64x768x768); uint16 QDQ and opset-8 DQ remain; IR <= 10, opset <= 22; dynamic shapes keep a CPU shape subgraph; ai.onnx.ml ops CPU-only; wheel cp314 only | [R45](../research/omarchy-port/45-onnxruntime-cuda-source-20261124.txt) |
| OpenCV with CUDA | WORKS-WITH-CAVEAT | L4 | OpenCV 4.11.0 built on the board against CUDA 12.6 + cuDNN 9.10.2 at `/opt/opencv-cuda-4.11` (sm_72, contrib CUDA modules); the check passes `cv::cuda::add` 0, GaussianBlur 2, `cv::cuda::resize` 1080p→540p 1, dnn CUDA backend vs CPU 4.5e-08 ([R42](../research/omarchy-port/42-opencv-cuda-126-20261124.txt)) | Not in the default 12.2 environment; the install carries a local fix for OpenCV 4.11's contrib CUDA resize (LINEAR/CUBIC downscaling returned nearest-neighbour samples) |
| Docker GPU / nvidia-container-toolkit | WORKS-WITH-CAVEAT | L4 | System Docker 29.9.3 with CDI and CSV: standalone `--gpus all`, `device=0`, & `--runtime=nvidia` PASS including post-reboot persistence on `7.3.6-xavier1-gpu` ([R52](../research/omarchy-port/52-fix-broken-and-caveats.md)); rollback passed | `runc` remains default; multi-tenant isolation unverified; Docker access remains privileged |
| CUDA inside containers | WORKS-WITH-CAVEAT | L4 | A network-isolated BusyBox OCI bundle ran a CUDA 12.6 vector kernel with NVIDIA's CSV-mode runtime on 2026-11-14 | Host `/usr` was mounted read-only; not a self-contained or production-ready image |
| CUDA in the Omarchy session | WORKS | L4 | CUDX-21 (30 s load, Hyprland answers <= 221 ms), llama-bench with Hyprland running (CUDX-20) | desktop renders on CPU (llvmpipe): the GPU is free for CUDA |
| CUDA as unprivileged user | WORKS | L4 | whole suite ran as `user` (group `video`; `/dev/nvmap`, `/dev/nvhost-ctrl`, `/dev/nvgpu/igpu0/ctrl` are root:video 0660) | both libnvrm_host1x backends work (DRM `renderD128` + `/dev/host1x-fence`, and `/dev/nvhost-ctrl` patch 0200); R24 §1 |
| Multi-process sharing | WORKS | L4 | CUDX-18 (2 x 295 passes; 2 x 305 post-reboot) | time-sliced; CUDX-21 (session coexistence) PASSed once and FAILed once, see section 9 |
| 16 GiB allocation on the shared DRAM | WORKS | L4 | CUDX-19 PASS twice (run 3, and 22:51 post-reboot: 16.00 GiB in 4.17 s, 0 mismatches, peak RAM 66.5 %); CmaFree unchanged across the allocation (137212 kB at start, peak, after free) | did not touch CMA (section 8); the suite's 85 % RAM guard may stop larger targets; 20 GiB works only without a warm nvmap pool |
| CUDA 12.4 userland | NOT-TESTED | - | third-party only: JP6 compat inside an Ubuntu 22.04 container on R35.6.1 (corupta): deviceQuery PASS, D2D 110.6 GB/s, matrixMul 358 GFlop/s; works up to 12.5 | [`os-cuda.md`](../research/os-cuda.md) section 3, [`cuda-ceiling-and-volta-port.md`](../research/cuda-ceiling-and-volta-port.md) |
| CUDA 12.6 / 12.9 userland | WORKS-WITH-CAVEAT | L4 | Native R36.5.2 libcuda reports driver 12060; installed opt-in CUDA 12.6 nvcc, runtime and selected libraries passed GPU tests ([report](../research/omarchy-port/37-cuda-126-native.md)). CUDA 12.9 remains untested | CUDA 12.6 library and API coverage is incomplete; managed-memory hints fail; 13.x cannot target sm_72 |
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

## 7. Containers: NVIDIA CSV mode and private Docker validation

On 2026-11-13, a network-isolated `busybox:latest` Docker container on L4 ran `deviceQuery` successfully (one Xavier, driver 12.6, runtime 12.2, sm_72) and a separately compiled 32-element CUDA vector kernel returned the expected values. Both used explicit `--device` mounts for `/dev/nvmap`, `/dev/nvhost-ctrl`, `/dev/nvgpu/igpu0/{ctrl,as,channel,tsg}`, `/dev/host1x-fence` and `/dev/dri/renderD128`; the host `/usr` and `/usr/lib` were mounted read-only.

On 2026-11-14, the signature-verified Arch Linux ARM NVIDIA Container Toolkit 1.20.1 and libnvidia-container 1.20.1 packages were extracted into temporary staging, not installed. An isolated NVIDIA runtime configuration in CSV mode injected those eight real device nodes into a network-isolated BusyBox OCI bundle; a CUDA 12.6 four-element vector kernel produced its expected result. The runtime's generated OCI specification contained the corresponding device nodes and cgroup rules. The workload used the host `/usr` read-only and explicitly selected the native R36 driver library path; staging was removed after the test. Calling `run` directly bypassed NVIDIA's `create` interception, and initially choosing the wrong driver library path failed; the passing test used the NVIDIA runtime's `create` and `start` commands.

On 2026-11-17 a separate Docker test used NVIDIA Container Toolkit 1.20.1 in CSV mode with a private, network-namespaced dockerd. `--runtime nvidia`, `--gpus all` and device 0 ran verified CUDA 12.6 workloads; five negative controls and measured host-state/cleanup checks passed. The earlier 2026-11-16 attempt removed host `docker0`; the later run used network-namespace safeguards. [Evidence](../research/omarchy-port/30-evidence/cuda126-docker-netns-20261117.txt). This is **not** a persistent system-daemon installation or production isolation proof: the kernel and Tegra ioctls are shared, and host-state comparisons have named limits. NVIDIA documents that CSV mode requires the NVIDIA runtime explicitly when using Docker's [`--gpus`](https://github.com/NVIDIA/nvidia-container-toolkit/blob/v1.20.1/cmd/nvidia-container-runtime/README.md#notes-on-using-the-docker-cli).

On 2026-11-20 system Docker gained the explicit NVIDIA CSV routes. On 2026-11-21 [system CDI activation, rollback and re-enable](../decisions/0020-opt-in-system-docker-cdi.md) passed. With `runc` still the default, a digest-pinned Ubuntu ARM64 image verified 1024 exact CUDA outputs on each of four routes: standalone `--gpus all` and `--gpus device=0`, `--runtime nvidia`, and `--runtime nvidia --gpus all`. No-request and invalid-device controls passed. The Ubuntu image and containers were removed. Board-reboot persistence, unprivileged access and production isolation remain unverified.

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
| cuBLAS architecture | Tested CUDA 12.6.4.1 Jetson build lacks `sm_72` and fails; 12.6.1.4 passes selected numerical checks |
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
ssh xavier 'cd ~/cuda-extended && ./run.sh --out ~/cuda-extended/out --tag board --bench /mnt/llm-models/Qwen3-8B-Q4_K_M.gguf --llama-bench ~/llama.cpp-cuda126/build/bin/llama-bench'
```
Off-board self-test: `xavier_os/validate/cuda-extended/tests/selftest.sh`. Interface and thresholds: [`README.md`](../../xavier_os/validate/cuda-extended/README.md).

## CUDA 12.6 (default on R36 since 2026-11-26)

On the L4 R36 userland, `xavier-cuda-env` selects the 12.6 toolkit, native R36 driver and isolated glibc 2.35 host headers by default since ADR 0024; `xavier-cuda-env --cuda 12.2` selects the 12.2 tree, and `xavier-cuda-12.6-env COMMAND ...` names the 12.6 toolkit explicitly. The optional cuDNN, nvJPEG and NVFatbin packages are also installed in the 12.6 tree; availability of an API is not a claim of full coverage. Do not distribute the NVIDIA-derived packages.

Full-support gap matrix and phases: [`docs/projects/cuda126-full-support.md`](../projects/cuda126-full-support.md). One-command acceptance gate: [`xavier_os/validate/cuda126/run_acceptance.sh`](../../xavier_os/validate/cuda126/run_acceptance.sh) (extended + portability + ONNX Runtime + OpenCV + GDS, one summary). Gate result 2026-11-25: extended PASS (27/0/1 warn/3 skip), portability INCOMPLETE (VMM partial-map skip + unprivileged `ncu`; `check_tools` 15/0/0/1), ORT and OpenCV PASS, GDS SKIP on L4 ([evidence](../research/omarchy-port/30-evidence/cuda126-acceptance-20261125.txt)). Post-flip 2026-11-26: `default` 6/6, extended 28 pass / 0 fail / 1 warn / 2 skip, portability INCOMPLETE on the same two known gaps (TOOL-14 passes with the packaged gdb), ORT and OpenCV PASS, GDS SKIP on L4 ([evidence](../research/omarchy-port/30-evidence/cuda126-default-flip-20261126.txt)).

glibc 2.43 on Arch declares the C23 `rsqrt`/`sinpi`/`cospi` family with `noexcept(true)`; both toolkit headers predate that, so every `.cu` that includes the two fails with "exception specification is incompatible". `xavier_os/validate/opencv/fix_cuda_glibc_mathhdr.sh <CUDA_INCLUDE_DIR>` applies an idempotent `__THROW`/`noexcept` fix to either tree. CUDA 12.6 got it in its installer; on 2026-11-24 the same fix was applied to `/usr/local/cuda-12.2/include` after an Arch upgrade made every 12.2 compile fail (12 declarations; [before](../research/state-snapshots/pre-cuda122-glibc-header-fix-20261124.txt) / [after](../research/state-snapshots/post-cuda122-glibc-header-fix-20261124.txt), CUDX-13 on 12.2 passes again).

```sh
# On the board; use a separate cache because cached binaries are not keyed by toolkit version.
export CUDX_CUDA_HOME=/usr/local/cuda-12.6 CUDX_ENV_CMD=xavier-cuda-12.6-env
export CUDX_EXPECT_NVCC_RELEASE=12.6
export CUDX_CACHE="$HOME/.cache/cudx-12.6"
./run.sh --profile mainline-l4 --only TOOLCHAIN,DEVICE,RUNTIME,LIBS,TOOLS,CONCURRENCY,SAFETY
```

The suite derives the runtime expectation from the selected toolkit (12.2 -> 12020, 12.6 -> 12060) and judges cuDNN/TensorRT
presence against `thresholds.conf` only for the default toolkit (derived from `xavier-cuda-env --print`: 12.6 on an R36 boot, 12.2 otherwise), so the CUDA 12.6 tree
needs no `EXPECT_RUNTIME`/`EXPECT_CUDNN` overrides; an explicit environment value still wins. It also fails a driver that
reports less than the selected runtime.

The opt-in recipes live under `xavier_os/packages/cuda/`: `cuda-host-headers-2-35`, `cuda-toolkit-12-6`, `cuda-toolkit-12-6-extra`, `cudnn-9-cuda-12-6`, `nsight-compute-12-6`, `nsight-systems-12-6` and `cuda-debugger-12-6`. Build and copy only the packages you want. Capture a board snapshot, run `scripts/post-install/install_cuda126.sh` with the headers and toolkit paths first and any optional package paths after them, then capture another snapshot. The tests below cover separate parts of the pipeline; they do not replace a fresh install on a clean Xavier.

On 2026-11-19 the installer was rerun on Xavier with the already-installed headers, toolkit and extra packages: pacman skipped all three as up to date and reported nothing to do ([output](../research/omarchy-port/30-evidence/cuda126-installer-idempotence-20261119.txt); snapshots [before](../research/state-snapshots/pre-cuda126-installer-idempotence-20261119.txt) / [after](../research/state-snapshots/post-cuda126-installer-idempotence-20261119.txt)). This checks the existing-install no-op path, not a fresh install or optional cuDNN/Nsight packages.

The same three packages also installed into a disposable Xavier filesystem root with the existing package database copied and their three entries removed. Pacman ran in a mount namespace with only that disposable directory writable; the installed `nvcc --version` reported 12.6.85 ([output and package hashes](../research/omarchy-port/30-evidence/cuda126-isolated-install-20261119.txt), snapshots [before](../research/state-snapshots/pre-cuda126-isolated-install-20261119.txt) / [after](../research/state-snapshots/post-cuda126-isolated-install-20261119.txt); reproducer `scripts/post-install/validate_cuda126_install_root.sh`). This checks a fresh transaction against copied host dependency metadata, not a clean-system dependency install, the remote installer wrapper's fresh-install path, or GPU execution from that root.

The isolated transaction was repeated with the fresh toolkit and host headers overlaid read-only into a private mount namespace. Under the build lock and thermal/RAM guard, its `nvcc` compiled the existing NVRTC test; both an `sm_72` cubin and `compute_72` PTX compiled, launched on Xavier and matched the test's expected values ([output](../research/omarchy-port/30-evidence/cuda126-isolated-install-gpu-retry-20261119.txt); snapshots [before](../research/state-snapshots/pre-cuda126-isolated-install-gpu-retry-20261119.txt) / [after](../research/state-snapshots/post-cuda126-isolated-install-gpu-retry-20261119.txt)). The first attempt stopped before compilation because `/tmp` was read-only; the validator now provides a private writable `/tmp`. The test still uses the host driver, host dependencies and copied package database, so it is not a clean-system installation or full installer-pipeline proof.

The [installer-flow run](../research/omarchy-port/30-evidence/cuda126-installer-flow-20261119.txt) additionally executed the actual `install_cuda126.sh` package checks and installation command in the disposable root, then repeated the guarded cubin and PTX GPU checks successfully. Its outer SSH connection was real; its inner SSH and sudo commands were simulated, and pacman was redirected to the isolated root. The host's package metadata and driver were still used, so this is not a clean-system or real remote-wrapper end-to-end test. Snapshots [before](../research/state-snapshots/pre-cuda126-installer-flow-20261119.txt) / [after](../research/state-snapshots/post-cuda126-installer-flow-20261119.txt).

The [expanded installer-flow run](../research/omarchy-port/30-evidence/cuda126-expanded-install-root-20261120.txt) added cuDNN 9.10.2 and Nsight Compute 2024.3.2.3 to the same disposable-root transaction. Freshly installed NVRTC produced and ran verified `sm_72` cubin and PTX, and cuDNN FP32/FP16 convolutions matched CPU results. Nsight's executable was present but was not run from that root. Snapshots [before](../research/state-snapshots/pre-cuda126-expanded-install-root-20261120.txt) / [after](../research/state-snapshots/post-cuda126-expanded-install-root-20261120.txt). The host dependency database and driver and simulated inner SSH remain limitations; this is not a pristine-system install.

The [six-package disposable-root run](../research/omarchy-port/30-evidence/cuda126-disposable-rollback-fixed-20261120.txt) additionally installed Nsight Systems, repeated the NVRTC and cuDNN GPU checks, then removed all six packages from that root without dependency overrides; the host installation was not removed. An [earlier five-package removal attempt](../research/omarchy-port/30-evidence/cuda126-disposable-rollback-20261120.txt) correctly refused because the copied host database still listed Nsight Systems as dependent on the toolkit. This is not proof of rollback on a real installed root.

The [live six-package installer rerun](../research/omarchy-port/30-evidence/cuda126-six-package-idempotence-20261120.txt) used the real SSH and sudo wrapper: pacman skipped all six packages, and the installed versions and default toolkit link were unchanged. This covers idempotence for the full package set, not a pristine installation. Snapshots [before](../research/state-snapshots/pre-cuda126-six-package-idempotence-20261120.txt) / [after](../research/state-snapshots/post-cuda126-six-package-idempotence-20261120.txt).

The [fresh Arch Linux ARM container test](../research/omarchy-port/30-evidence/cuda126-fresh-root-20261120.txt) started with none of those six packages installed and no copy of the Xavier package database. In a network-disabled container on build-host, pacman installed them with pinned GCC 12 and the pinned ALARM snapshot. `nvcc` 12.6.85 compiled a CUDA kernel to `sm_72` cubin, `cuobjdump` verified its architecture and function, and dependency-checked removal of the six packages left GCC 12 installed. This directly exercises package dependency resolution without the live board's package set; there was no GPU or R36 driver in that container.

Optional GPU debugging: `cuda-debugger-12-6` packages the SHA-256-pinned Jetson backend privately under `/opt/xavier-cuda-debugger/12.6/lib`. It adds `xavier-cuda-12.6-gdb`, not a system library search path. See the [rebuild and verification procedure](../../xavier_os/REPRODUCE.md#optional-cuda-126-gpu-debugger). Xavier's [installed-package test](../research/omarchy-port/30-evidence/cuda126-debugger-installed-20261120.txt) passed a real `sm_72` kernel breakpoint and verified block/thread focus and the kernel argument as an ordinary user. Core dumps and remote debugging were not tested.

The [seven-package disposable-root test](../research/omarchy-port/30-evidence/cuda126-seven-package-20261120.txt) now includes the debugger. The installer rejected swapped headers/toolkit inputs before installing anything. In the correct order it installed all seven packages, passed the NVRTC cubin and PTX GPU checks and cuDNN FP32/FP16 checks, and removed the packages without dependency overrides while leaving the host installation in place. An [earlier six-package run after debugger installation](../research/omarchy-port/30-evidence/cuda126-installer-order-20261120.txt) correctly refused to remove the toolkit while the copied database still listed the debugger as a dependent. Snapshots [before](../research/state-snapshots/pre-cuda126-seven-package-20261120.txt) / [after](../research/state-snapshots/post-cuda126-seven-package-20261120.txt).

The [live seven-package wrapper check](../research/omarchy-port/30-evidence/cuda126-live-seven-package-20261120.txt) rejected swapped required packages with exit 2 over real SSH. In the correct order pacman skipped all seven; the installed versions and default CUDA link were unchanged. Snapshots [before](../research/state-snapshots/pre-cuda126-live-seven-package-20261120.txt) / [after](../research/state-snapshots/post-cuda126-live-seven-package-20261120.txt).

The [exact-artifact replay](../research/omarchy-port/30-evidence/cuda126-rebuilt-gpu-20261120.txt) repeated the disposable-root test with the four byte-identical builder outputs from `xavier_os/lock/artifacts.lock` and the earlier Nsight packages. All four hashes matched on Xavier. The seven-package transaction, NVRTC cubin/PTX GPU results, cuDNN FP32/FP16 results and dependency-checked removal passed again. The running installation was not replaced. Snapshots [before](../research/state-snapshots/pre-cuda126-rebuilt-gpu-20261120.txt) / [after](../research/state-snapshots/post-cuda126-rebuilt-gpu-20261120.txt).

The [two rebuilt Nsight packages](../research/omarchy-port/30-evidence/cuda126-nsight-repro-20261121.txt) were also byte-identical across both builds. On Xavier, the [hash-verified extracted binaries](../research/omarchy-port/30-evidence/cuda126-nsight-rebuilt-profiler-20261121.txt) passed `TOOL-15` and `TOOL-16` without replacing the installed packages. Nsight Systems, as the ordinary user, recorded exactly five `axpy_k` launches and one `scale_k<4>` launch. Nsight Compute, as root with no clock or cache control, reported grid 8, block 128 and positive duration for each of the five `axpy_k` launches. This covers CLI profiling, not the GUI or unprivileged access to hardware counters. Snapshots [before](../research/state-snapshots/pre-nsight-rebuilt-profiler-20261121.txt) / [after](../research/state-snapshots/post-nsight-rebuilt-profiler-20261121.txt).

For a native inference smoke test, build the pinned benchmark on the board from the workstation, then supply an existing GGUF model:

```sh
XAVIER_HOST=xavier bash scripts/llm/build_llama_cuda126.sh
ssh xavier 'xavier-cuda-12.6-env /var/tmp/xavier-cuda126-stage/llama/build/bin/llama-bench -m /mnt/llm-models/Qwen3-8B-Q4_K_M.gguf -ngl 99 -fa 1 -p 128 -n 16 -r 1'
```

The measured single run and the GCC 12 link requirements are in [report 37](../research/omarchy-port/37-cuda-126-native.md); results under concurrent builds are not a performance baseline.

For the experimental NCCL source build and single-rank GPU smoke test, run `XAVIER_HOST=xavier bash scripts/llm/build_nccl_cuda126.sh`; the pinned 2.30.7 replay is `XAVIER_HOST=xavier NCCL_BUILD_MODE=canonical NCCL_DETACH=1 bash scripts/llm/build_nccl230_cuda126.sh`. Both keep the build on the board and verify AllReduce and CUDA graph replay with changing inputs. Multi-rank coverage comes from `scripts/llm/xavier_nccl/nccl_multirank_board.sh`; on this one board it is same-GPU only, and byte-identical library comparison additionally needs `scripts/llm/xavier_nccl/normalize_module_id.py` plus a relink (see `xavier_os/REPRODUCE.md`).

The optional Tegra Nsight Systems CLI is selected by the same environment. As the ordinary board user, capture a CUDA trace and report its GPU kernels:

```sh
xavier-cuda-12.6-env nsys profile --trace=cuda,nvtx --sample=none --cpuctxsw=none --output=/tmp/xavier-trace /path/to/cuda-program
xavier-cuda-12.6-env nsys stats --report cuda_gpu_kern_sum /tmp/xavier-trace.nsys-rep
```

This particular CUDA trace was verified without root. GUI and other tracing features remain untested.

**Builder note (glibc >= 2.41).** CUDA 12.6's `crt/math_functions.h` declares `rsqrt`, `rsqrtf`, `sinpi`,
`sinpif`, `cospi` and `cospif` without an exception specification, while current glibc declares the C23 versions
`noexcept(true)`; every `.cu` file that includes both fails with *"exception specification is incompatible with
that of previous function"*. `xavier_os/validate/opencv/fix_cuda_glibc_mathhdr.sh` adds `__THROW` to exactly
those six declarations (idempotent, `--check` mode, refuses to touch an already-patched header);
`scripts/post-install/install_cuda126.sh` applies it after installing the toolkit. This board has the fix
applied (2026-11-23) and OpenCV 4.11.0 with `-DWITH_CUDA=ON` then compiles its `.cu` sources.

## Evidence files ([`cuda-evidence/`](./cuda-evidence/))

`run3-full-suite-final.{log,json,tsv}` (23 PASS / 1 WARN) · `run3-raw-program-outputs.txt` (every program's RESULT/INFO lines, sanitizer output, llama-bench table, the expected nvgpu line) ·
`run1-full-suite-before-klog-fix.{log,json,tsv}` (the CUDX-24 FAIL) · `run2-klogfix-CUDX-14-24.json` · `l4-environment.txt` (versions, libs, nodes, devfreq, tegrastats, packages) ·
`cma-exhaustion-20261112T2240Z.txt` (CMA state, DRM framebuffers, nvmap pool, timeline).

Post-reboot CmaFree experiment (2026-11-12 22:46-22:52 UTC, one invocation per check): `post-reboot-cma-per-test-20261112T2246Z.txt` (CmaFree MiB before/after every check), `post-reboot-cma-per-test-logs.txt` (each run's console), `post-reboot-cma-summary.json` (per-check cma_free_before_kb/after_kb), `post-reboot-cma-json/` (JSON of CUDX-02, -19 and -21).
