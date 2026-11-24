# ONNX Runtime with the CUDA execution provider on Xavier (sm_72)

Goal: run an ONNX model on the GV11B through ONNX Runtime's CUDA EP on the mainline `6.18.63-xavier3-gpu`
kernel, from source, because no usable wheel exists for this board.

## Why there is no wheel

| option | result |
|---|---|
| `onnxruntime-gpu` from PyPI, aarch64 | The newest aarch64 wheel is 1.32.0 and links `libcublasLt.so.13`; CUDA 13 dropped sm_72. 1.29.0 is the same: its CUDA provider needs `libcublasLt.so.13`. |
| `onnxruntime-gpu` 1.18/1.19 from jetson-containers | Built for Orin (sm_87) against CUDA 12.x; no sm_72 fatbin, and the old wheels are not reproducible from here. |
| source from GitHub | `github.com/microsoft/onnxruntime` returns 404 since 2026-11-17 (the repository was removed from GitHub; the same 404 is seen from the board and from the workstation). |

So the source comes from Software Heritage: `swh:1:dir:edc8b6174f009f9919aed0a3920624688325275d`
(the archived `v1.22.0` tag tree, 2026-11-23 visit). `build.sh` fetches that flat tarball, checks its
SHA-256, applies one patch, and builds.

## The patch

`patches/0001-eigen-archive-sha1.patch` moves the Eigen download hash in `cmake/deps.txt` to the value the
current gitlab.com tarball for commit `1d8b82b0` actually hashes to. The content is identical: the gitlab
tarball and the github mirror tarball for the same commit extract to identical trees (`diff -r` clean,
1891 files); only the zip envelope changed. Without the patch the configure step stops with
"Each download failed!".

## Build

```bash
xavier_os/validate/ort/build.sh --prefix /opt/ort-1.22-cuda --jobs 4
```

What it does: fetch the SWH tarball, verify its SHA-256, extract, patch, run
`tools/ci_build/build.py --build_shared_lib --cuda_home /usr/local/cuda-12.6 --cudnn_home ...`, then
install under the prefix: `libonnxruntime.so.1.22.0` (+ soname links), `libonnxruntime_providers_cuda.so`,
`libonnxruntime_providers_shared.so`, the C/C++ headers, and `bin/t_ort_cuda` built against the install.
The CUDA host compiler is `/usr/bin/g++-12` (CUDA 12.6 refuses gcc 16); the system absl and re2 are excluded
from the CMake search so the bundled copies are used; `-lgcc` is appended to every C++ and CUDA link, because
Arch's g++-12 driver does not pull the outline-atomics helpers out of `libgcc.a` for the shared libraries
(without it the `libonnxruntime.so` link fails on `__aarch64_cas4_acq` and `libonnxruntime_providers_cuda.so`
loads with an undefined `__aarch64_swp4_sync`). Build directory default `/var/tmp/ort-build-1.22`. Measured on
the board: 6 h 35 min of `build.py` at `-j4` (the flash-attention and MoE templates dominate), 293 MB installed.

CUDA is a *shared* provider: `libonnxruntime_providers_cuda.so` is dlopen()ed when the provider is appended
and needs `libonnxruntime_providers_shared.so` beside it. `OrtApi::SessionOptionsAppendExecutionProvider` only
knows the EPs compiled into `libonnxruntime.so` itself (it rejects `CUDAExecutionProvider`); append CUDA through
`CreateCUDAProviderOptions` + `SessionOptionsAppendExecutionProvider_CUDA_V2`.

## Verify

```bash
xavier_os/validate/ort/verify.sh            # builds the model when absent, runs t_ort_cuda, exit 0 = PASS
```

`verify.sh` sets `LD_LIBRARY_PATH` to the install's `lib` and the CUDA 12.6 `lib64` (the binary carries an
rpath for the install only; `libcudnn.so.9`/`libcudart.so.12` still come from the CUDA environment), generates
`/var/tmp/ort-cuda-ep/ort-cuda-ep.onnx` when it is missing, and runs `t_ort_cuda`.

`t_ort_cuda` is the load-bearing check: it creates the session with
`session.disable_cpu_ep_fallback=1`, so every node must be assigned to the CUDA provider. It prints the
provider list, the CUDA-only session time, the CUDA device memory delta, and the max difference against the
CPU EP. `run_ort_cuda_ep.py` compares against a NumPy reference instead and needs Python bindings.

## Status

**PASS, 2026-11-24** (board, mainline L4 `6.18.63-xavier3-gpu`): `GetAvailableProviders` lists
`CUDAExecutionProvider CPUExecutionProvider`; the CUDA-only session (CPU fallback disabled) is created,
takes 251-279 MiB of device memory and agrees with the CPU EP to 2.98e-08 over 4 values.
Build and verification details: `docs/status/cuda.md` (ONNX Runtime row) and
`docs/research/omarchy-port/45-onnxruntime-cuda-source-20261124.txt`.
