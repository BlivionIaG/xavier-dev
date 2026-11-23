#!/usr/bin/env bash
# run_opencv_cuda_check.sh - build and run the OpenCV CUDA check (cv::cuda + dnn CUDA backend) against an installed
# CUDA-enabled OpenCV, e.g. the 4.11.0 build in /opt/opencv-cuda-4.11 (-DWITH_CUDA=ON -DWITH_CUDNN=ON -DCUDA_ARCH_BIN=7.2).
#
# Why: "OpenCV works" on a Jetson means the cv::cuda kernels and the dnn CUDA backend agree with the CPU, not that a
#      CUDA-enabled library links. Evidence and the build recipe: docs/status/cuda126-validation-queue.md section 7.
# Usage: run_opencv_cuda_check.sh [MODEL.onnx]; OPENCV_PREFIX / CXX / PYTHON override the defaults.
# Exit: 0 PASS, 1 a mismatch, 3 the OpenCV build has no CUDA.
# Owner: OrtCuda.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
PREFIX=${OPENCV_PREFIX:-/opt/opencv-cuda-4.11}
CXX=${CXX:-/usr/bin/g++-12}
PY=${PYTHON:-/var/tmp/ort-venv/bin/python}
MODEL=${1:-${MODEL:-/var/tmp/ort-cuda-ep/ort-cuda-ep.onnx}}
CUDA_HOME=${CUDX_CUDA_HOME:-/usr/local/cuda-12.6}

export PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
[[ -f $PREFIX/lib/pkgconfig/opencv4.pc ]] || { echo "SETUP no opencv4.pc under $PREFIX (set OPENCV_PREFIX)" >&2; exit 2; }
echo "opencv $(pkg-config --modversion opencv4) from $PREFIX"

if [[ ! -f $MODEL ]]; then
	[[ -x $PY ]] || { echo "SETUP $MODEL missing and no python at $PY to write it" >&2; exit 2; }
	"$PY" "$HERE/../ort/run_ort_cuda_ep.py" --model-only >/dev/null
fi
echo "model $MODEL"

BIN=$(mktemp -d)/t_opencv_cuda
# shellcheck disable=SC2046  # pkg-config output is a flag list
"$CXX" -O2 -std=c++17 "$HERE/t_opencv_cuda.cpp" -o "$BIN" $(pkg-config --cflags --libs opencv4)
LD_LIBRARY_PATH="$PREFIX/lib:$CUDA_HOME/lib64:${LD_LIBRARY_PATH:-}" "$BIN" "$MODEL"
