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
install `libonnxruntime.so.1.22.0` plus the C/C++ headers under the prefix. The CUDA host compiler is
`/usr/bin/g++-12` (CUDA 12.6 refuses gcc 16); the system absl and re2 are excluded from the CMake search so
the bundled copies are used. Build directory default `/var/tmp/ort-build-1.22`.

## Verify

```bash
# 1. C API: whole graph on the CUDA EP only (no CPU fallback), output vs the CPU EP
g++ -O2 -std=c++17 -I/opt/ort-1.22-cuda/include t_ort_cuda.cpp \
    -L/opt/ort-1.22-cuda/lib -lonnxruntime -lcudart -o t_ort_cuda
LD_LIBRARY_PATH=/opt/ort-1.22-cuda/lib:/usr/local/cuda-12.6/lib64 ./t_ort_cuda /var/tmp/ort-cuda-ep/ort-cuda-ep.onnx

# 2. Python bindings (optional; the C++ build above does not produce them)
python3 run_ort_cuda_ep.py
```

`t_ort_cuda` is the load-bearing check: it creates the session with
`session.disable_cpu_ep_fallback=1`, so every node must be assigned to the CUDA provider. It prints the
provider list, the CUDA-only session time, the CUDA device memory delta, and the max difference against the
CPU EP. `run_ort_cuda_ep.py` compares against a NumPy reference instead and needs Python bindings.

## Status

Build and verification results are recorded in `docs/status/cuda.md` (ONNX Runtime row) and
`docs/research/omarchy-port/45-onnxruntime-cuda-source-20261124.txt`.
