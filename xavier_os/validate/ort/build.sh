#!/usr/bin/env bash
# build.sh - build ONNX Runtime 1.22.0 with the CUDA execution provider for the Xavier (sm_72).
#
# Why: microsoft/onnxruntime was removed from GitHub on 2026-11-17 and the only aarch64 wheel on PyPI
# (onnxruntime-gpu 1.32.0) is built against CUDA 13, which dropped sm_72. The source tarball is fetched
# from Software Heritage instead (same tree, flat tarball cooked from the SWH vault), one patch moves the
# Eigen download hash to the value the current Eigen tarball hashes to, and the rest is a plain build.py run.
#
# Usage: build.sh [--prefix DIR] [--jobs N] [--clean] [--source DIR]
#   --prefix  install prefix for libonnxruntime + headers (default /opt/ort-1.22-cuda)
#   --jobs    parallel jobs (default 4; the board runs MODE_15W_DESKTOP)
#   --clean   remove the build directory first
#   --source  reuse an extracted source tree instead of downloading
# Owner: OrtCuda.
set -euo pipefail

PREFIX=/opt/ort-1.22-cuda
JOBS=4
CLEAN=0
SRC=""
SWH_URL="https://archive.softwareheritage.org/api/1/vault/flat/swh:1:dir:edc8b6174f009f9919aed0a3920624688325275d/raw/"
TARBALL_SHA256=0ba3e50e32556b28009671ee1cc8779f9ab03e4801e13733cf859d3dc321e214
ORT_VERSION=1.22.0
CUDA_HOME=${CUDA_HOME:-/usr/local/cuda-12.6}
HOST_CXX=${HOST_CXX:-/usr/bin/g++-12}
WORK=${WORK:-/var/tmp/ort-build-1.22}

while [ $# -gt 0 ]; do
  case "$1" in
    --prefix) PREFIX=$2; shift 2 ;;
    --jobs) JOBS=$2; shift 2 ;;
    --clean) CLEAN=1; shift ;;
    --source) SRC=$2; shift 2 ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

log() { printf '%s %s\n' "$(date -u +%H:%M:%SZ)" "$*"; }

if [ -z "$SRC" ]; then
  SRC=$WORK/src
  mkdir -p "$WORK"
  if [ ! -f "$WORK/ort-$ORT_VERSION.tar.gz" ]; then
    log "downloading the Software Heritage flat tarball"
    curl -fLsS -o "$WORK/ort-$ORT_VERSION.tar.gz" "$SWH_URL"
  fi
  echo "$TARBALL_SHA256  $WORK/ort-$ORT_VERSION.tar.gz" | sha256sum -c -
  rm -rf "$SRC"
  mkdir -p "$SRC"
  tar -xzf "$WORK/ort-$ORT_VERSION.tar.gz" -C "$SRC" --strip-components=1
  log "applying the Eigen hash patch"
  patch -p1 -d "$SRC" < "$(dirname "$0")/patches/0001-eigen-archive-sha1.patch"
fi

[ "$CLEAN" = 1 ] && rm -rf "$WORK/build"
BUILD=$WORK/build

export CC=/usr/bin/gcc-12
export CXX=$HOST_CXX
export CUDAHOSTCXX=$HOST_CXX
export CUDACXX=$CUDA_HOME/bin/nvcc

log "configuring and building with $JOBS jobs"
cd "$SRC"
python3 tools/ci_build/build.py \
  --build_dir "$BUILD" \
  --config Release \
  --parallel "$JOBS" \
  --build_shared_lib \
  --skip_submodule_sync \
  --cuda_home "$CUDA_HOME" \
  --cudnn_home "$CUDA_HOME" \
  --cmake_extra_defines CMAKE_DISABLE_FIND_PACKAGE_absl=TRUE CMAKE_DISABLE_FIND_PACKAGE_re2=TRUE \
  --update --build

LIB=$(find "$BUILD" -name 'libonnxruntime.so.1.22.0' | head -1)
[ -n "$LIB" ] || { echo "build finished but libonnxruntime.so.1.22.0 was not found" >&2; exit 1; }

log "installing to $PREFIX"
install -d "$PREFIX/lib" "$PREFIX/include"
install -m 0644 "$LIB" "$PREFIX/lib/"
ln -sf libonnxruntime.so.1.22.0 "$PREFIX/lib/libonnxruntime.so.1"
ln -sf libonnxruntime.so.1 "$PREFIX/lib/libonnxruntime.so"
install -m 0644 "$SRC/include/onnxruntime/core/session/onnxruntime_c_api.h" "$PREFIX/include/"
install -m 0644 "$SRC/include/onnxruntime/core/session/onnxruntime_cxx_api.h" "$PREFIX/include/"
install -m 0644 "$SRC/include/onnxruntime/core/session/onnxruntime_float16.h" "$PREFIX/include/"
install -m 0644 "$SRC/include/onnxruntime/core/session/onnxruntime_cxx_inline.h" "$PREFIX/include/"
install -m 0644 "$SRC/include/onnxruntime/core/session/onnxruntime_session_options_config_keys.h" "$PREFIX/include/"
install -m 0644 "$SRC/include/onnxruntime/core/providers/cuda/cuda_provider_options.h" "$PREFIX/include/"
log "done: $PREFIX/lib/libonnxruntime.so.1.22.0"
