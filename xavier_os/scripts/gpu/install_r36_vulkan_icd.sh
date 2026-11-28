#!/usr/bin/env bash
set -euo pipefail

# Isolate R36.5.2 GL/Vulkan userspace under /opt/xavier-vulkan/r36 so Mesa/Hyprland/SDDM stay untouched.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NV_SRC_DEFAULT="/home/user/dsp-egl/usr/lib/aarch64-linux-gnu"
VULKAN_PREFIX="/opt/xavier-vulkan/r36"
ICD_DIR="/etc/vulkan/icd.d"
ICD_JSON="$ICD_DIR/nvidia_icd.json"
NVIDIA_LIBS=(
  "libGLX_nvidia.so.0"
  "libnvidia-glcore.so.540.5.0"
  "libnvidia-glvkspirv.so.540.5.0"
  "libnvidia-glsi.so.540.5.0"
  "libnvidia-eglcore.so.540.5.0"
)
TEGRA_EGL_LIBS=(
  "libEGL_nvidia.so.0"
  "libGLESv1_CM_nvidia.so.1"
  "libGLESv2_nvidia.so.2"
)

cmd="${1:-install}"
src_root="${2:-$NV_SRC_DEFAULT}"

case "$cmd" in
  install)
    [[ -d "$src_root/nvidia" && -d "$src_root/tegra-egl" ]] || {
      echo "missing R36 nvidia/tegra-egl dirs under: $src_root" >&2
      exit 2
    }
    command -v patchelf >/dev/null || { echo "patchelf is required" >&2; exit 2; }
    command -v gcc >/dev/null || { echo "gcc is required" >&2; exit 2; }
    [[ -f "$SCRIPT_DIR/xavier_vk_icd.c" ]] || { echo "missing $SCRIPT_DIR/xavier_vk_icd.c" >&2; exit 2; }

    install -d -m 0755 -o root -g root "$VULKAN_PREFIX" "$VULKAN_PREFIX/egl_vendor.d" "$ICD_DIR"
    for lib in "${NVIDIA_LIBS[@]}"; do
      install -m 0755 -o root -g root "$src_root/nvidia/$lib" "$VULKAN_PREFIX/$lib"
      patchelf --force-rpath --set-rpath '$ORIGIN:/usr/lib/aarch64-linux-gnu/nvidia' "$VULKAN_PREFIX/$lib"
    done
    for lib in "${TEGRA_EGL_LIBS[@]}"; do
      install -m 0755 -o root -g root "$src_root/tegra-egl/$lib" "$VULKAN_PREFIX/$lib"
      patchelf --force-rpath --set-rpath '$ORIGIN:/usr/lib/aarch64-linux-gnu/nvidia' "$VULKAN_PREFIX/$lib"
    done

    cat >"$VULKAN_PREFIX/egl_vendor.d/10_nvidia.json" <<EOF
{
    "file_format_version" : "1.0.0",
    "ICD" : {
        "library_path" : "$VULKAN_PREFIX/libEGL_nvidia.so.0"
    }
}
EOF
    chmod 0644 "$VULKAN_PREFIX/egl_vendor.d/10_nvidia.json"

    gcc -O2 -Wall -Wextra -Werror -shared -fPIC "$SCRIPT_DIR/xavier_vk_icd.c" \
      -DXAVIER_VK_DIR="\"$VULKAN_PREFIX\"" -Wl,-rpath,"$VULKAN_PREFIX:/usr/lib/aarch64-linux-gnu/nvidia" -Wl,--disable-new-dtags \
      -ldl -lpthread -o "$VULKAN_PREFIX/libxavier_vk_icd.so"
    chmod 0755 "$VULKAN_PREFIX/libxavier_vk_icd.so"

    cat >"$ICD_JSON" <<EOF
{
    "file_format_version" : "1.0.0",
    "ICD": {
        "library_path": "$VULKAN_PREFIX/libxavier_vk_icd.so",
        "api_version" : "1.3.251"
    }
}
EOF
    chmod 0644 "$ICD_JSON"
    sha256sum "$VULKAN_PREFIX"/libxavier_vk_icd.so "$VULKAN_PREFIX"/libGLX_nvidia.so.0 "$VULKAN_PREFIX"/libEGL_nvidia.so.0 "$ICD_JSON"
    ;;
  status)
    ls -la "$VULKAN_PREFIX" "$VULKAN_PREFIX/egl_vendor.d" "$ICD_JSON" 2>&1 || true
    [[ -f "$ICD_JSON" ]] && cat "$ICD_JSON" || true
    ;;
  uninstall)
    rm -f "$ICD_JSON"
    rm -rf "$VULKAN_PREFIX"
    ;;
  *)
    echo "usage: $0 [install [src_root]|status|uninstall]" >&2
    exit 2
    ;;
esac
