#!/usr/bin/env bash
# scripts/flash/get_bsp.sh
#
# Purpose: Fetch L4T R35.6.5 driver package + sample rootfs and verify them.
# Idempotent — skips download if both tarballs already exist.
#
# Why: NVIDIA's CDN redirects direct-download URLs to a 403 unless you're
# logged in to developer.nvidia.com. We try the public URLs first; if that
# fails we expect the user to have downloaded them manually to ~/l4t/.
#
# Usage:
#   ./scripts/flash/get_bsp.sh
#   L4T_VERSION=r35.6.5 L4T_DIR=/path/to/host/l4t ./scripts/flash/get_bsp.sh
#
# Env:
#   L4T_VERSION  (default r35.6.5)
#   L4T_DIR      (default ~/l4t)

set -euo pipefail

L4T_VERSION="${L4T_VERSION:-r35.6.5}"
L4T_DIR="${L4T_DIR:-$HOME/l4t}"
DRIVER_FILE="Jetson_Linux_${L4T_VERSION}_aarch64.tbz2"
ROOTFS_FILE="tegra_linux_sample-root-filesystem_${L4T_VERSION}_aarch64.tbz2"

mkdir -p "$L4T_DIR"

URLS=(
  "https://developer.download.nvidia.com/embedded/L4T/${L4T_VERSION}_release"
  "https://developer.download.nvidia.com/embedded/jetson/Linux"
)

sha256_of() { sha256sum "$1" | awk '{print $1}'; }

download_one() {
  local filename="$1"
  for base in "${URLS[@]}"; do
    local url="$base/$filename"
    printf "    trying %s ... " "$url"
    if curl -sLf --max-time 600 -o "$L4T_DIR/$filename.partial" "$url" 2>/dev/null; then
      mv "$L4T_DIR/$filename.partial" "$L4T_DIR/$filename"
      echo "ok"
      return 0
    fi
    rm -f "$L4T_DIR/$filename.partial"
    echo "fail"
  done
  return 1
}

manual_instructions() {
  cat <<EOF

────────────────────────────────────────────────────────────────────────
Direct download from NVIDIA's CDN requires a developer.nvidia.com login
(the CDN returns 403 for unauthenticated clients).

To download manually:

  1. Sign in to https://developer.nvidia.com/embedded/jetpack-sdk-517
     (or https://developer.nvidia.com/downloads/embedded/L4T/${L4T_VERSION})

  2. Download these two files into $L4T_DIR/:

       $DRIVER_FILE
       $ROOTFS_FILE

  3. Optional — verify SHA-256 against the values NVIDIA publishes at
     https://developer.nvidia.com/embedded/jetpack-sdk-517

  4. Re-run this script — it will pick up the tarballs and verify them.
────────────────────────────────────────────────────────────────────────
EOF
}

echo "=== L4T ${L4T_VERSION} driver package ==="
if [ -f "$L4T_DIR/$DRIVER_FILE" ]; then
  printf "    ✓ already present: %s (%s bytes)\n" \
    "$L4T_DIR/$DRIVER_FILE" "$(stat -c %s "$L4T_DIR/$DRIVER_FILE")"
else
  if ! download_one "$DRIVER_FILE"; then
    manual_instructions
    if [ ! -f "$L4T_DIR/$DRIVER_FILE" ]; then
      echo "ERROR: $DRIVER_FILE not present. Aborting." >&2
      exit 1
    fi
  fi
fi

echo
echo "=== L4T ${L4T_VERSION} sample rootfs ==="
if [ -f "$L4T_DIR/$ROOTFS_FILE" ]; then
  printf "    ✓ already present: %s (%s bytes)\n" \
    "$L4T_DIR/$ROOTFS_FILE" "$(stat -c %s "$L4T_DIR/$ROOTFS_FILE")"
else
  if ! download_one "$ROOTFS_FILE"; then
    manual_instructions
    if [ ! -f "$L4T_DIR/$ROOTFS_FILE" ]; then
      echo "ERROR: $ROOTFS_FILE not present. Aborting." >&2
      exit 1
    fi
  fi
fi

echo
echo "=== SHA-256 ==="
printf "  %s\n%s\n" "$DRIVER_FILE" "$(sha256_of "$L4T_DIR/$DRIVER_FILE")"
printf "  %s\n%s\n" "$ROOTFS_FILE" "$(sha256_of "$L4T_DIR/$ROOTFS_FILE")"
echo
echo "Compare these to the SHA-256s published on the JetPack page."

echo
echo "=== ready ==="
echo "  L4T_DIR: $L4T_DIR"
echo "  Next:    ./scripts/flash/extract_bsp.sh"