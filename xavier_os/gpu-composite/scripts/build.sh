#!/bin/sh
# Host-side wrapper, runs on build-host from ~/xavier-build/GpuComposite (the only directory it touches).
# Production Docker host rules: nice 19, at most 2 CPUs, one throw-away container, no other container is touched.
#   sh gpu-composite/scripts/build.sh          # source build: out/aquamarine-xavier-gpu, out/probes, unit tests
#   sh gpu-composite/scripts/build.sh pkg      # makepkg of pkgbuilds/aquamarine-xavier-gpu -> out/pkg/*.pkg.tar.zst (NOT installed anywhere)
set -eu
cd "$HOME/xavier-build/GpuComposite"
df -h . | tail -1
case "${1:-build}" in
  build) script=container-build.sh ;;
  pkg) script=container-makepkg.sh ;;
  *) echo "usage: build.sh [build|pkg]" >&2; exit 2 ;;
esac
# QEMU_STACK_SIZE: under qemu-user the default guest stack makes GCC 16 cc1plus segfault on aquamarine's DRM.cpp (pristine v0.16.0 too,
# every -O level); a 1 GiB guest stack fixes it (measured 2026-11-13).
exec nice -n 19 docker run --rm --platform linux/arm64 --security-opt label=disable --cpus 2 \
  --user "$(id -u):$(id -g)" -e HOME=/tmp -e W=/w -e QEMU_STACK_SIZE=1073741824 -v "$PWD:/w:Z" \
  xavier-gpucomposite-builder:latest bash "/w/gpu-composite/scripts/$script"
