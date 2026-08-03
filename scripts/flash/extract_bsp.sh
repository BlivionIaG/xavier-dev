#!/usr/bin/env bash
# scripts/flash/extract_bsp.sh
#
# Purpose: Extract L4T driver + sample rootfs, run apply_binaries.sh, and
#          stage the Linux_for_Tegra/ tree ready for l4t_initrd_flash.sh.
# Idempotent — skips if Linux_for_Tegra/ already extracted.
#
# Usage:
#   ./scripts/flash/extract_bsp.sh
#   L4T_DIR=/path/to/l4t ./scripts/flash/extract_bsp.sh

set -euo pipefail

L4T_VERSION="${L4T_VERSION:-r35.6.5}"
L4T_DIR="${L4T_DIR:-$HOME/l4t}"
WORK="${WORK:-$L4T_DIR/Linux_for_Tegra}"
DRIVER_FILE="$L4T_DIR/Jetson_Linux_${L4T_VERSION}_aarch64.tbz2"
ROOTFS_FILE="$L4T_DIR/tegra_linux_sample-root-filesystem_${L4T_VERSION}_aarch64.tbz2"

echo "=== L4T ${L4T_VERSION} extract ==="

# Pre-flight
for f in "$DRIVER_FILE" "$ROOTFS_FILE"; do
  if [ ! -f "$f" ]; then
    echo "ERROR: $f not found." >&2
    echo "Run ./scripts/flash/get_bsp.sh first." >&2
    exit 1
  fi
done

# Extract driver package
if [ -d "$WORK/rootfs" ]; then
  echo "  ✓ $WORK already extracted"
else
  echo "  extracting $DRIVER_FILE"
  cd "$L4T_DIR"
  tar xpf "$(basename "$DRIVER_FILE")"
  echo "  extracting $ROOTFS_FILE → $WORK/rootfs/"
  sudo tar xpf "$(basename "$ROOTFS_FILE")" -C "$WORK/rootfs/"
fi

# Apply NVIDIA's user-space binaries (qemu cross-arch install)
echo "  running apply_binaries.sh (qemu cross-arch)"
cd "$WORK"
sudo ./apply_binaries.sh

# Default user
if [ -x ./tools/l4t_create_default_user.sh ]; then
  echo
  echo "=== create default user ==="
  echo "  user: user (override with --user <name> or env DEFAULT_USER)"
  DEFAULT_USER="${DEFAULT_USER:-user}"
  if [ -n "${DEFAULT_PASSWORD:-}" ]; then
    sudo ./tools/l4t_create_default_user.sh -u "$DEFAULT_USER" -p "$DEFAULT_PASSWORD"
  else
    sudo ./tools/l4t_create_default_user.sh -u "$DEFAULT_USER" -a
    echo "  ⚠ user created with NOPASSWD sudo (passwordless). Set DEFAULT_PASSWORD before re-running for prod."
  fi
fi

# Default APP partition size — bump to 64 GiB so rootfs + LLM models fit.
# (L4T default is 16 GiB which is too tight.)
if [ -f "$WORK/flash_l4t_external.xml" ]; then
  echo
  echo "=== APP partition size in flash_l4t_external.xml ==="
  if grep -q '<size>' "$WORK/flash_l4t_external.xml"; then
    sed -i 's|<size>.*</size>|<size>64GiB</size>|' "$WORK/flash_l4t_external.xml"
    grep '<size>' "$WORK/flash_l4t_external.xml" || true
  fi
fi

echo
echo "=== ready ==="
echo "  $WORK/ — extracted + apply_binaries + user created"
echo "  Next:"
echo "    ./scripts/flash/flash_xavier.sh --nvme   # flash rootfs to NVMe"
echo "    ./scripts/flash/flash_xavier.sh --emmc   # flash rootfs to eMMC"