# The port layer — what "Xavier keeps running modern software" means here

The goal: a board whose vendor support has stopped should still run current software, through a **locally built, reproducibly validated layer** rather than a repository of hand edits. This file describes that layer for the Jetson AGX Xavier (`sm_72`, Tegra194), its current native CUDA 12.6.85 stack, and the future CUDA 13 / discrete PCIe compatibility ports.

## Scope of the layer

| Piece | What it is | Where | Rebuild command |
|---|---|---|---|
| Kernel (default + GDS L5) | mainline `7.3.6-xavier1-gpu` + `dla.dtb` (`arch-mainline-L4`), `6.18.63-xavier3-gpu` (`L4-prev`), `7.3.6-xavier4k-gpu` (`L5` 64 KiB GDS) + out-of-tree NVIDIA R36.5 GPU stack | `xavier_os/kernel-mainline/` | `KVER=7.3.6 PROFILE=gpu ./build.sh all && ./build.sh dla-dtb && OOT_DISPLAY=1 ./build.sh oot && ./build.sh ootpackage` |
| Toolkits | **Pure CUDA 12.6.85** natively on Tegra R36.5.2 UMD (`driver 12060`, `sm_72` GV11B; legacy CUDA 12.2.2 retired/uninstalled on L4) | `xavier_os/packages/cuda/` | `make -C xavier_os packages` |
| Open-source NVML / Vulkan | clean-room NVML (`libnvidia-ml.so.1`, `nvidia-smi`, ABI `12.540.5.0`, `0 MiB` CMA) & isolated R36 Vulkan `1.3.251` compute ICD | `xavier_os/nvml/`, `xavier_os/scripts/gpu/` | `make -C xavier_os/nvml test`, `install_r36_vulkan_icd.sh` |
| W4A16 LLM server | `xavier_lite` (`sm_72` AWQ GEMM + paged GQA FlashAttention, OpenAI HTTP API) | `xavier_lite/` | `pip install -e xavier_lite/` + `xavier_lite/kernels/` build |
| Python / ML stack | `sm_72` PyTorch CUDA 12.6 wheel, NCCL 2.30/2.27 build, ONNX Runtime 1.22.0 CUDA EP (Software Heritage archive) | `scripts/llm/`, `xavier_os/validate/ort/` | `build_pytorch_cuda126.sh`, `xavier_os/validate/ort/build.sh` |
| Media / vision | OpenCV 4.11 with CUDA + cuDNN 9.10.2 + contrib CUDA modules | `xavier_os/validate/opencv/` | the recipe in `docs/status/cuda126-validation-queue.md` §7 |
| Sparse direct solver | independent cuDSS 0.5-compatible library (`libcudss.so.0`, 31 entry points) | `xavier_os/cudss/` | `./build.sh` |
| GPU storage | open-source cuFile/GDS path (`xcufile` + `nvidia-fs` on 64 KiB L5) | `xavier_os/gds/xcufile/`, `kernel-mainline/build_nvfs_73.sh` | `make` in `xcufile` |
| CUDA 13 compatibility port | `volta-forever` shim (soname forwarding, PTX lowering, `sm_75` cubin translation, `LD_AUDIT` spoofing) | `xavier_os/ports/volta-forever/` | see `volta-forever` port README |
| ARM64 + internal `GV11B` `nvdriver` port | `QuixiAI/nvdriver` ARM64 dual-bus port: discrete PCIe eGPU + Tegra194 `GV11B` platform/sysmem HAL + live `gv11b_bridge/` compute runner (zero `libcuda`) | `xavier_os/ports/nvdriver/` | `build_check.sh` / `gv11b_bridge/run_live_gv11b.sh` |
| Validation | replayable suites: 139-check base suite, `cuda-extended`, `cudss` ABI test, kernel/desktop tiers | `xavier_os/validate/`, `xavier_os/cudss/tests/` | `run.sh`, `build.sh` |

## Current native stack vs future CUDA 13 compatibility path

1. **Current native stack — Pure CUDA 12.6.85:** runs natively on Tegra R36.5.2 UMD (`driver 12060`, `sm_72` GV11B). All legacy `cuda-*-12-2` packages have been removed from the L4 rootfs (`4.2 GiB` freed), leaving a clean CUDA 12.6.85 `$PATH` and `LD_LIBRARY_PATH` (legacy CUDA 12.2.2 remains only as a stock `primary` fallback recipe).
2. **Future CUDA 13 compatibility path (`volta-forever`):** upstream NVIDIA CUDA 13.x drops Volta (`sm_70`/`sm_72`) entirely while Tegra R36 L4T UMD stays pinned at `12060`. The `volta-forever` Xavier port bridges future CUDA 13 workloads onto the native CUDA 12.6 stack via:
   - shared-library soname forwarding (`libcudart.so.13`, `libcublas.so.13`, `libcublasLt.so.12->13`, `libcufft.so.12`, etc. forwarded to `/usr/local/cuda-12.6/lib64`);
   - PTX `8.7+` / `sm_75+` lowering (such as `tanh.approx.f32`) down to `sm_72` / PTX `8.5`;
   - `sm_75` cubin SASS translation; and
   - `LD_AUDIT` driver and NVML version spoofing.
3. **Explicit boundaries & hardware escape hatch:** software translation cannot supply missing silicon units — there is **no native FP8, no TMAs, and no Ampere/Hopper+ hardware instructions** on GV11B (`sm_72`). For open Rust GPU driver control, the separate **`nvdriver` ARM64 port** supports both (a) discrete PCIe GPUs in the DevKit's PCIe x16 slot (`0001`), and (b) Xavier's internal `GV11B` (`0002` `VoltaIntegrated` sysmem MMU + `nvidia,gv11b` platform HAL + live `gv11b_bridge/` driving `nv_rs_core` compute directly over `/dev/nvgpu/igpu0/*` + `/dev/nvmap` with zero `libcuda.so.1`; standalone `.ko` swap still requires kernel headers/signing keys).

Every native piece builds **on the board, from source or from pinned packages**, with the exact commands in the tables above; compiled artefacts are `sm_72`-only (`cuobjdump -lelf` is part of the checks), and results are recorded with source and binary hashes under `docs/research/`.

## The rules the layer follows

1. **No pretence.** A component either passes an independent reference (CPU or dense/host) or reports `NOT_SUPPORTED`/`SKIP`. There are no silent fallbacks and no "looks like it works".
2. **Narrow scope, stated.** E.g. the cuDSS-compatible library supports real CSR f32/f64, int32/int64 indices, SPD/SYMMETRIC/GENERAL on one GPU; Hermitian/complex, batches, hybrid memory and distributed are refused.
3. **Reproducible inputs.** Every report lists the source hashes and the build command; rebuilds are expected to be byte-identical where the toolchain allows it and functionally identical otherwise.
4. **Private first.** This tree is not published, nothing upstream-facing happens without an explicit decision, and NVIDIA binaries are used only as compatibility oracles — never redistributed.

## What a consumer does

```sh
# on the board, as the ordinary user
cd xavier_os/cudss && ./build.sh            # libcudss.so.0 + ABI test
export LD_LIBRARY_PATH=$PWD/build:$LD_LIBRARY_PATH
./my_program                                 # a program built against the cuDSS 0.5 header
```

For the desktop + CUDA stack the entry points are `xavier_os/ship/xavier-os` (`doctor`, `fetch`, `build`, `install-onboard`, `validate`, `export`) and the tiered suites in `xavier_os/validate/`.

## Limits that must travel with the layer

- The cuDSS-compatible library is **our** implementation: correct against independent references on this board, not NVIDIA's numerics, and not performance-competitive (device data is bridged through the host in phase 1).
- Single board only: no independent-board validation, no multi-node.
- TensorRT 10.3/10.4 staged builds fail on T194; `volta-forever` cannot emulate FP8/TMA/Ampere+ instructions; `nvdriver` `gv11b_bridge/` executes `nv_rs_core` Volta compute live on internal `GV11B` over `nvgpu`/`nvmap`, while standalone `nvidia_rs.ko` Kbuild loading and discrete PCIe eGPUs remain untested without kernel headers/signing key/PCIe card.
