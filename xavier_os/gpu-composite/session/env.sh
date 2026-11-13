# shellcheck shell=bash
# Source me. Environment for the GPU-composited (NVIDIA EGL) Hyprland experiments. Nothing here is installed system-wide.
#
#   GPUC_NV_ROOT   user-owned tree holding the extracted NVIDIA R36.5.2 debs (nvidia-l4t-3d-core + nvidia-l4t-gbm), the
#                  board's ~/dsp-egl from report 28. NVIDIA's userland is not redistributable: it is never in git, setup is
#                  scripts/fetch-r36-gl.sh (recipe only).
#   GPUC_PREFIX    where the aquamarine-xavier-gpu package puts libaquamarine.so.15 (default /opt/xavier-gpu)
#   GPUC_STATE     generated, per-user state (the EGL vendor dir with one JSON that points into GPUC_NV_ROOT)
#
# Two flavours, because a compositor spawns children and the probes do not:
#   gpuc_env_probe     every variable global: for egl_probe/dmabuf_probe/copy_bench/kms_present/aq_gpu_test (own processes)
#   gpuc_env_session   LD_LIBRARY_PATH (the loader reads it once at process start, it cannot be scoped; every library in the
#                      private dirs has an NVIDIA-unique name, so children are unaffected) and the AQ_SCOPE_* variables, which
#                      the patched aquamarine applies with setenv() only while it initialises EGL/GBM and then removes again.
#                      A client therefore sees the stock Mesa EGL/GBM stack and the llvmpipe software GL it has today.

GPUC_NV_ROOT=${GPUC_NV_ROOT:-$HOME/dsp-egl}
GPUC_PREFIX=${GPUC_PREFIX:-/opt/xavier-gpu}
GPUC_STATE=${GPUC_STATE:-$HOME/.local/share/xavier-gpu}
GPUC_R=$GPUC_NV_ROOT/usr/lib/aarch64-linux-gnu
GPUC_VENDOR_DIR=$GPUC_STATE/egl_vendor.d
GPUC_PLATFORM_DIR=$GPUC_NV_ROOT/usr/share/egl/egl_external_platform.d
GPUC_GBM_DIR=$GPUC_R/gbm
# stable by-path link: the tegra-drm minor is card1 while the TV is connected (card0 = simpledrm), card0 otherwise
GPUC_DRM_DEVICE=${GPUC_DRM_DEVICE:-/dev/dri/by-path/platform-13e00000.host1x-card}
GPUC_CMA_MIN_MIB=${GPUC_CMA_MIN_MIB:-256}

GPUC_MEMINFO=${GPUC_MEMINFO:-/proc/meminfo}
gpuc_cma_free_mib() { awk '/^CmaFree:/ { printf "%d", $2 / 1024 }' "$GPUC_MEMINFO"; }

# 0 = safe to run a display experiment (ADR 0013: CmaFree >= 256 MiB)
gpuc_cma_ok() {
  local f
  f=$(gpuc_cma_free_mib)
  [[ -n $f ]] && ((f >= GPUC_CMA_MIN_MIB))
}

gpuc_nv_present() {
  [[ -f $GPUC_R/tegra-egl/libEGL_nvidia.so.0 && -f $GPUC_R/gbm/tegra_gbm.so && -f $GPUC_VENDOR_DIR/10_nvidia.json ]]
}

gpuc_env_probe() {
  export LD_LIBRARY_PATH="$GPUC_R/nvidia:$GPUC_R/tegra-egl${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
  export __EGL_VENDOR_LIBRARY_DIRS="$GPUC_VENDOR_DIR"
  export __EGL_EXTERNAL_PLATFORM_CONFIG_DIRS="$GPUC_PLATFORM_DIR"
  export GBM_BACKENDS_PATH="$GPUC_GBM_DIR"
}

gpuc_env_session() {
  export LD_LIBRARY_PATH="$GPUC_PREFIX/lib:$GPUC_R/nvidia:$GPUC_R/tegra-egl${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
  export AQ_SCOPE_EGL_VENDOR_DIRS="$GPUC_VENDOR_DIR"
  export AQ_SCOPE_EGL_PLATFORM_DIRS="$GPUC_PLATFORM_DIR"
  export AQ_SCOPE_GBM_BACKENDS_PATH="$GPUC_GBM_DIR"
  export AQ_DRM_DEVICES="$GPUC_DRM_DEVICE"
  export AQ_SCANOUT_COPY="${AQ_SCANOUT_COPY:-auto}"
  export XAVIER_GPU_SESSION=1
}
