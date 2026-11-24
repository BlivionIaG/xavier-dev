#!/usr/bin/env bash
# verify.sh - prove that the locally built ONNX Runtime runs the whole graph on the Xavier GPU (CUDA EP).
#
# Why: ONNX Runtime always appends the CPU EP, so a session that "works" may have run every node on the CPU. The
# check creates two sessions: CUDA-only (session.disable_cpu_ep_fallback=1, so session creation fails unless every
# node is assigned to CUDA) and CPU, then compares the outputs. Needs the install that build.sh produces.
#
# Usage: verify.sh [--prefix DIR] [--work DIR]
#   --prefix  install prefix created by build.sh (default /opt/ort-1.22-cuda)
#   --work    model directory; the ONNX model is generated there when absent (default /var/tmp/ort-cuda-ep)
# Exit: 0 PASS, 1 FAIL. Nothing on the system is modified outside --work.
# Owner: OrtCuda.
set -euo pipefail

PREFIX=${PREFIX:-/opt/ort-1.22-cuda}
WORK=${WORK:-/var/tmp/ort-cuda-ep}
CUDA_HOME=${CUDA_HOME:-/usr/local/cuda-12.6}
PYTHON=${PYTHON:-/var/tmp/ort-venv/bin/python}
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

while [ $# -gt 0 ]; do
  case "$1" in
    --prefix) PREFIX=$2; shift 2 ;;
    --work) WORK=$2; shift 2 ;;
    -h|--help) sed -n '2,16p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

[ -x "$PREFIX/bin/t_ort_cuda" ] || { echo "no $PREFIX/bin/t_ort_cuda (run build.sh first)" >&2; exit 1; }
MODEL=$WORK/ort-cuda-ep.onnx
if [ ! -r "$MODEL" ]; then
  [ -x "$PYTHON" ] || { echo "no python ($PYTHON) to generate $MODEL; pass PYTHON= or --work DIR with an existing model" >&2; exit 1; }
  "$PYTHON" "$HERE/run_ort_cuda_ep.py" --work "$WORK" --model-only >/dev/null
fi

export LD_LIBRARY_PATH="$PREFIX/lib:$CUDA_HOME/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec "$PREFIX/bin/t_ort_cuda" "$MODEL"
