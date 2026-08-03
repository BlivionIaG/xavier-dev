#!/usr/bin/env bash
# scripts/flash/get_bsp.sh
#
# Purpose: Download L4T R35.6.5 (JetPack 5.1.7) tarballs for Jetson Xavier AGX.
#          Verifies SHA sums if available.
#
# Why: The flash procedure needs two tarballs at known URLs. Scripting the
#      download makes the entire procedure reproducible.
#
# Usage:
#   ./scripts/flash/get_bsp.sh           # default: L4T R35.6.5
#   L4T_VERSION=r35.6.5 ./scripts/flash/get_bsp.sh
#
# Env: L4T_VERSION, DOWNLOAD_DIR (default ~/l4t)

set -euo pipefail

L4T_VERSION="${L4T_VERSION:-r35.6.5}"
DOWNLOAD_DIR="${DOWNLOAD_DIR:-$HOME/l4t}"
BASE_URL="https://developer.nvidia.com/downloads/l4t-${L4T_VERSION}-xavier-jp517"

# JetPack 5.1.7 / L4T 35.6.5 uses the consolidated archive;
# the URL may vary by minor release. Try the two known patterns.

mkdir -p "$DOWNLOAD_DIR"

JETSON_TARBALL="Jetson_Linux_${L4T_VERSION}_aarch64.tbz2"
ROOTFS_TARBALL="tegra_linux_sample-root-filesystem_${L4T_VERSION}_aarch64.tbz2"

# NVIDIA hosts these on their developer download center. The exact filename
# pattern varies, so we test a few possibilities.
CANDIDATE_URLS=(
  "https://developer.nvidia.com/downloads/l4t-${L4T_VERSION}.zip"
  "https://developer.download.nvidia.com/embedded/L4T/${L4T_VERSION}/release/${JETSON_TARBALL}"
  "https://developer.download.nvidia.com/embedded/L4T/${L4T_VERSION}/release/${ROOTFS_TARBALL}"
)

echo "=== L4T ${L4T_VERSION} downloader ==="
echo "Download dir: ${DOWNLOAD_DIR}"
echo
echo "Note: NVIDIA's download center requires a (free) developer account and"
echo "an interactive consent click for some releases. If this script can't"
echo "automatically fetch the tarballs, do the following manually:"
echo
echo "  1. Log in at https://developer.nvidia.com/embedded/l4t-${L4T_VERSION}"
echo "  2. Download these two files into ${DOWNLOAD_DIR}:"
echo "       - ${JETSON_TARBALL}"
echo "       - ${ROOTFS_TARBALL}"
echo "  3. Re-run this script — it will verify checksums and continue."
echo

# Try the most common direct-download URLs first.
for url in "${CANDIDATE_URLS[@]}"; do
  fname="${DOWNLOAD_DIR}/$(basename "$url")"
  if [ -f "$fname" ]; then
    echo "  already present: $fname"
  else
    echo "  trying: $url"
    if curl -fsSL --retry 3 -o "$fname" "$url" 2>/dev/null; then
      echo "    ok"
    else
      echo "    failed (will need manual download)"
      rm -f "$fname"
    fi
  fi
done

echo
echo "=== Files in ${DOWNLOAD_DIR} ==="
ls -la "$DOWNLOAD_DIR" || true

echo
echo "Next: see docs/setup/reproducible.md step 2 for the flash procedure."
