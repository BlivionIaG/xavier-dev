# ONNX Runtime with the CUDA execution provider on Xavier (sm_72)

Goal: run an ONNX model on the GV11B through ONNX Runtime's CUDA EP on the mainline `6.18.63-xavier3-gpu`
kernel, from source, because no usable wheel exists for this board. The build produces both the C/C++ library
and a CPython 3.14 wheel with the Python bindings.

## Why there is no usable wheel

| option | result |
|---|---|
| `onnxruntime-gpu` from PyPI, aarch64 | The newest aarch64 wheel is 1.32.0 and links `libcublasLt.so.13`; CUDA 13 dropped sm_72. 1.29.0 is the same: its CUDA provider needs `libcublasLt.so.13`. |
| `onnxruntime-gpu` 1.18/1.19 from jetson-containers | Built for Orin (sm_87) against CUDA 12.x; no sm_72 fatbin, and the old wheels are not reproducible from here. |
| source from GitHub | `github.com/microsoft/onnxruntime` returns 404 since 2026-11-17 (the repository was removed from GitHub; the same 404 is seen from the board and from the workstation). |

So the source comes from Software Heritage: `swh:1:dir:edc8b6174f009f9919aed0a3920624688325275d`
(the archived `v1.22.0` tag tree, 2026-11-23 visit). `build.sh` fetches that flat tarball, checks its
SHA-256, applies the patches, and builds.

## The patches

`patches/0001-eigen-archive-sha1.patch` moves the Eigen download hash in `cmake/deps.txt` to the value the
current gitlab.com tarball for commit `1d8b82b0` actually hashes to. The content is identical: the gitlab
tarball and the github mirror tarball for the same commit extract to identical trees (`diff -r` clean,
1891 files); only the zip envelope changed. Without the patch the configure step stops with
"Each download failed!".

`patches/0002-pybind11-3.patch` moves the pybind11 pin from 2.13.6 to v3.1.0. ONNX Runtime 1.22's pin stops at
CPython 3.13 and this board runs 3.14.9, so the Python extension cannot be built against it. The patch changes
only the header-only binding library; the C++ core is unchanged.

## Build

```bash
xavier_os/validate/ort/build.sh --prefix /opt/ort-1.22-cuda --jobs 4 --venv /var/tmp/ort-venv
```

What it does: fetch the SWH tarball, verify its SHA-256, extract, apply both patches, run
`tools/ci_build/build.py --build_shared_lib --cuda_home /usr/local/cuda-12.6 --cudnn_home ... --enable_pybind
--build_wheel`, then install under the prefix: `libonnxruntime.so.1.22.0` (+ soname links),
`libonnxruntime_providers_cuda.so`, `libonnxruntime_providers_shared.so`, the C/C++ headers,
`bin/t_ort_cuda` built against the install, and the wheel in `wheels/`. With `--venv` it also uninstalls any
`onnxruntime`/`onnxruntime-gpu` from that venv and pip-installs the built wheel.

The CUDA host compiler is `/usr/bin/g++-12` (CUDA 12.6 refuses gcc 16); the system absl and re2 are excluded
from the CMake search so the bundled copies are used; `-lgcc` is appended to every C++ and CUDA link, because
Arch's g++-12 driver does not pull the outline-atomics helpers out of `libgcc.a` for the shared libraries
(without it the `libonnxruntime.so` link fails on `__aarch64_cas4_acq` and `libonnxruntime_providers_cuda.so`
loads with an undefined `__aarch64_swp4_sync`). Source tree default `/var/tmp/ort-src`, build directory
`/var/tmp/ort-build`; a source tree whose patches match is reused and the build directory is incremental
(`--clean` starts over). The install prefix must be writable by the invoking user: the script stops early with
the `install -d` command to run when it is not (the board's `/opt/ort-1.22-cuda` was chowned to `user`).

Measured on the board: 6 h 35 min for the C-API-only build and 7 h 15 min for the wheel build (the pybind
switch changes compile definitions, so the core objects recompile), both at `-j4` in `MODE_15W_DESKTOP`
(the flash-attention and MoE templates dominate). The wheel is 184 MB and bundles the CUDA provider
(`libonnxruntime_providers_cuda.so` is 283 MB unpacked).

CUDA is a *shared* provider: `libonnxruntime_providers_cuda.so` is dlopen()ed when the provider is appended
and needs `libonnxruntime_providers_shared.so` beside it. `OrtApi::SessionOptionsAppendExecutionProvider` only
knows the EPs compiled into `libonnxruntime.so` itself (it rejects `CUDAExecutionProvider`); append CUDA through
`CreateCUDAProviderOptions` + `SessionOptionsAppendExecutionProvider_CUDA_V2`.

## Verify

```bash
xavier_os/validate/ort/verify.sh            # model when absent, C-API check, Python bindings check; exit 0 = PASS
```

`verify.sh` sets `LD_LIBRARY_PATH` to the install's `lib` and the CUDA 12.6 `lib64` (the binary carries an
rpath for the install only; `libcudnn.so.9`/`libcudart.so.12` still come from the CUDA environment), generates
`/var/tmp/ort-cuda-ep/ort-cuda-ep.onnx` when it is missing, and runs `t_ort_cuda`. When the venv interpreter
has this build's wheel (`onnxruntime 1.22.0`), it also runs `run_ort_cuda_ep.py`, which compares against a
NumPy reference.

Both checks create the session with `session.disable_cpu_ep_fallback=1`, so every node must be assigned to the
CUDA provider; a session that silently fell back to CPU would not be created. They print the provider list,
the CUDA-only session time, the CUDA device memory delta, and the max difference against the CPU EP/NumPy.

## Status

**PASS, 2026-11-24/25** (board, mainline L4 `6.18.63-xavier3-gpu`):
- C API: `GetAvailableProviders` lists `CUDAExecutionProvider CPUExecutionProvider`; the CUDA-only session
  (CPU fallback disabled) takes 207-261 MiB of device memory, init 283 ms, run 436 ms, and agrees with the
  CPU EP to 2.98e-08 over 4 values.
- Python bindings: `onnxruntime 1.22.0` from the wheel, providers `CUDAExecutionProvider
  CPUExecutionProvider`; CUDA session init 352 ms, run 412 ms; 9.07e-09 vs the NumPy reference and 1.49e-08
  vs the CPU EP. `verify.sh` exit 0.

Build and verification details: `docs/status/cuda.md` (ONNX Runtime row) and
`docs/research/omarchy-port/45-onnxruntime-cuda-source-20261124.txt`.

## Full-graph support

`verify.sh` proves the built-in graph. For an arbitrary model, freeze its dimensions and run it:

```bash
PY=/var/tmp/ort-venv/bin/python       # needs numpy, onnx, onnxruntime; sympy + coloredlogs for the tools
"$PY" xavier_os/validate/ort/freeze_shapes.py --model in.onnx --output out.onnx --check
"$PY" xavier_os/validate/ort/run_ort_model.py --model out.onnx
# or both through verify.sh (built-in C-API + bindings checks, then the model)
xavier_os/validate/ort/verify.sh --model out.onnx
```

The Python helpers check their imports and stop with the venv hint if they are run with another interpreter;
`verify.sh` invokes them with `$PYTHON`. `freeze_shapes.py` also re-stamps the model to IR version 10 (ORT 1.22's
maximum) and refuses opset > 22 with the `onnx.version_converter` command to run.

Measured on the board (2026-11-25): of the 807 `.onnx` files in the ORT source tree, 88 are invalid fixtures; of
the 719 valid models **609 (84.7%) load with every node on the CUDA EP**, and the other 110 load with CPU nodes
(2316 nodes, zero missing kernels). 53% of those CPU nodes are TFBertForQuestionAnswering's shape subgraph
(1235 nodes); freezing its dynamic batch to 1 takes it to **0 CPU nodes**.

| model | nodes | CPU nodes | CPU | CUDA | speedup | max abs diff |
|---|---|---|---|---|---|---|
| squeezenet | 66 | 0 | 35.5 ms | 7.5 ms | 4.8x | 2.2e-07 |
| bart_tiny | 537 | 0 | 1244.8 ms | 133.1 ms | 9.4x | 1.95e-03 (rel 1.0e-07) |
| coreml ResNet50 QDQ | 237 | 56 | 511.4 ms | 275.2 ms | 1.86x | (string outputs) |
| TFBert-QA, batch 1, seq 7 | 3836 | 1235 | 11.1 ms | 34.7 ms | 0.32x | 1.5e-08 |
| TFBert-QA frozen to batch 1 | 3836 | 0 | 7.4 ms | 26.8 ms | 0.28x | 1.5e-08 |

The BERT row is launch-bound (7 tokens); full-graph placement and speed are different questions.

## Not done / limits

- **IR/opset ceiling**: IR <= 10 and opset <= 22 (ONNX 1.17). onnx 1.23.2 writes IR 14; set `model.ir_version = 10`
  (`freeze_shapes.py` does) and convert opset > 22 with `onnx.version_converter`. Newer ORT (1.23+) needs a new
  source snapshot and a rebuild.
- **No fused int8 kernels**: the CUDA EP has no QLinearConv/QLinearMatMul/QAttention/QGemm, so QDQ models dequantize
  and run the float kernels; there is no int8 speedup. int32-bias DequantizeLinear is not registered on CUDA.
- **TensorRT EP**: not built — no TensorRT is installed, TensorRT 10.4 cannot create a builder config on T194
  (CU11), and the working 8.5.2 is a CUDA 11.4 JetPack 5 build that does not match this CUDA 12.6 ORT.
- **Dynamic shapes** keep their shape subgraph on the CPU by design; freeze them for full-CUDA placement.
- **ai.onnx.ml ops** (TreeEnsemble*, ZipMap, LabelEncoder, ...) have no CUDA kernels upstream.
- The wheel is cp314 only; another interpreter needs a rebuild. onnxruntime-extensions and ORT Training are not built.
