# The port layer — what "Xavier keeps running modern software" means here

The idea, borrowed from projects such as `volta-forever`: a board whose vendor support has stopped should still run
current software, through a **locally built, reproducibly validated layer** rather than a repository of hand edits.
This file describes that layer for the Jetson AGX Xavier (`sm_72`, Tegra194) and what it does and does not claim.

## Scope of the layer

| Piece | What it is | Where | Rebuild command |
|---|---|---|---|
| Kernel | mainline 6.18 LTS + the out-of-tree NVIDIA R36.5 GPU stack (`arch-mainline-L4`) | `xavier_os/kernel-mainline/` | `make -C xavier_os kernel-mainline-gpu` |
| Toolkits | CUDA 12.2 (R35/`primary` default) and native CUDA 12.6 (R36/`*-gpu` default since ADR 0024) | `scripts/post-install/install_cuda126.sh` | that script, on the board |
| Python stack | `sm_72` PyTorch CUDA 12.6 wheel, NCCL 2.30 build, ONNX Runtime findings | `scripts/llm/` | `build_pytorch_cuda126.sh`, `build_nccl230_cuda126.sh` |
| Media / vision | OpenCV 4.11 with CUDA + cuDNN + contrib CUDA modules | `xavier_os/validate/opencv/` | the recipe in `docs/status/cuda126-validation-queue.md` §7 |
| Sparse direct solver | independent cuDSS 0.5-compatible library (`libcudss.so.0`, 31 entry points) | `xavier_os/cudss/` | `./build.sh` |
| GPU storage | open-source cuFile/GDS path (`xcufile`) | `xavier_os/gds/xcufile/` | `make` in that directory |
| Validation | replayable suites: `cuda-extended` (31 checks), `cudss` ABI test, kernel/desktop tiers | `xavier_os/validate/`, `xavier_os/cudss/tests/` | `run.sh`, `build.sh` |

Every piece builds **on the board, from source or from pinned packages**, with the exact commands in the tables
above; compiled artefacts are `sm_72`-only (`cuobjdump -lelf` is part of the checks), and results are recorded with
source and binary hashes under `docs/research/`.

## The rules the layer follows

1. **No pretence.** A component either passes an independent reference (CPU or dense/host) or reports
   `NOT_SUPPORTED`/`SKIP`. There are no silent fallbacks and no "looks like it works".
2. **Narrow scope, stated.** E.g. the cuDSS-compatible library supports real CSR f32/f64, int32/int64 indices,
   SPD/SYMMETRIC/GENERAL on one GPU; Hermitian/complex, batches, hybrid memory and distributed are refused.
3. **Reproducible inputs.** Every report lists the source hashes and the build command; rebuilds are expected to be
   byte-identical where the toolchain allows it and functionally identical otherwise.
4. **Private first.** This tree is not published, nothing upstream-facing happens without an explicit decision, and
   NVIDIA binaries are used only as compatibility oracles — never redistributed.

## What a consumer does

```sh
# on the board, as the ordinary user
cd xavier_os/cudss && ./build.sh            # libcudss.so.0 + ABI test
export LD_LIBRARY_PATH=$PWD/build:$LD_LIBRARY_PATH
./my_program                                 # a program built against the cuDSS 0.5 header
```

For the desktop + CUDA stack the entry points are `xavier_os/ship/xavier-os` (`doctor`, `fetch`, `build`,
`install-onboard`, `validate`, `export`) and the tiered suites in `xavier_os/validate/`.

## Limits that must travel with the layer

- The cuDSS-compatible library is **our** implementation: correct against independent references on this board, not
  NVIDIA's numerics, and not performance-competitive (device data is bridged through the host in phase 1).
- Single board only: no independent-board validation, no multi-node.
- ONNX Runtime with the CUDA provider is not possible on this board today (no aarch64 CUDA-12 wheel; source repo
  unreachable in this environment); the reproducible check reports `SKIP`.
- TensorRT 10.3/10.4 staged builds fail on Xavier; CUDA 13 cannot load on the R36 driver.
