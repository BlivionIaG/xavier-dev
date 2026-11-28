#!/usr/bin/env bash
set -euo pipefail

# Live hardware verification runner for the GV11B nvdriver compute bridge.
# Intended to run on the Jetson AGX Xavier directly or via:
#   ssh xavier 'bash -s' < xavier_os/ports/nvdriver/gv11b_bridge/run_live_gv11b.sh
#   ssh xavier 'bash -s -- --rebuild' < xavier_os/ports/nvdriver/gv11b_bridge/run_live_gv11b.sh

INSTALL_DIR="/opt/nvdriver-gv11b"
RUNNER="${INSTALL_DIR}/bin/nvdriver-gv11b-runner"
UPSTREAM_URL="https://github.com/QuixiAI/nvdriver.git"
PINNED_COMMIT="4e77c1b9a13a581e73143428e0cca0369beca0b1"
SCRATCH="/tmp/nvdriver-gv11b-live"

REBUILD=0
RUNNER_ARGS=()

for arg in "$@"; do
    case "$arg" in
        --rebuild)
            REBUILD=1
            ;;
        -h|--help)
            cat <<'EOF'
Usage: run_live_gv11b.sh [--rebuild] [runner args...]

Options:
  --rebuild       Clone pinned QuixiAI/nvdriver into /tmp/nvdriver-gv11b-live,
                  compile release nvdriver-gv11b-runner, install to
                  /opt/nvdriver-gv11b/bin/nvdriver-gv11b-runner, and clean up.
  runner args     Forwarded to nvdriver-gv11b-runner (e.g. --gate1, --gate2,
                  --gate3, --usermode, --submit-ioctl).
EOF
            exit 0
            ;;
        *)
            RUNNER_ARGS+=("$arg")
            ;;
    esac
done

run_as_priv() {
    if [[ "$(id -u)" -eq 0 ]]; then
        "$@"
    elif command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
        sudo "$@"
    else
        "$@"
    fi
}

cleanup() {
    if [[ "$REBUILD" -eq 1 && -d "$SCRATCH" ]]; then
        rm -rf "$SCRATCH"
    fi
}
trap cleanup EXIT

find_bridge_src() {
    if [[ -n "${BRIDGE_SRC:-}" && -f "${BRIDGE_SRC}/Cargo.toml" ]]; then
        echo "$BRIDGE_SRC"
        return 0
    fi
    if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then
        local script_dir
        script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
        if [[ -f "${script_dir}/Cargo.toml" ]]; then
            echo "$script_dir"
            return 0
        fi
    fi
    if [[ -f "${PWD}/Cargo.toml" && -f "${PWD}/src/nvgpu_abi.rs" ]]; then
        echo "$PWD"
        return 0
    fi
    if [[ -f "${INSTALL_DIR}/src/Cargo.toml" ]]; then
        echo "${INSTALL_DIR}/src"
        return 0
    fi
    return 1
}

if [[ "$REBUILD" -eq 1 ]]; then
    SRC_DIR="$(find_bridge_src)" || {
        echo "FAIL: cannot locate gv11b_bridge source (set BRIDGE_SRC or install ${INSTALL_DIR}/src)" >&2
        exit 1
    }
    echo "[rebuild] Using bridge source: ${SRC_DIR}"
    rm -rf "$SCRATCH"
    mkdir -p "$SCRATCH"

    UPSTREAM_SRC="${UPSTREAM_DIR:-${SCRATCH}/upstream}"
    if [[ -z "${UPSTREAM_DIR:-}" ]]; then
        echo "[rebuild] Cloning ${UPSTREAM_URL} at ${PINNED_COMMIT}..."
        git clone --quiet "$UPSTREAM_URL" "$UPSTREAM_SRC"
        git -C "$UPSTREAM_SRC" checkout --quiet "$PINNED_COMMIT"
        for p in 0001-arm64-pcie-xavier-support.patch 0002-tegra194-gv11b-igpu-platform.patch; do
            PATCH_CANDIDATE=""
            if [[ -f "${SRC_DIR}/../patches/${p}" ]]; then
                PATCH_CANDIDATE="${SRC_DIR}/../patches/${p}"
            elif [[ -f "${INSTALL_DIR}/patches/${p}" ]]; then
                PATCH_CANDIDATE="${INSTALL_DIR}/patches/${p}"
            elif [[ -f "${INSTALL_DIR}/${p}" ]]; then
                PATCH_CANDIDATE="${INSTALL_DIR}/${p}"
            fi
            if [[ -n "$PATCH_CANDIDATE" ]]; then
                echo "[rebuild] Applying $(basename "$PATCH_CANDIDATE")..."
                git -C "$UPSTREAM_SRC" apply "$PATCH_CANDIDATE"
            fi
        done
    fi

    BUILD_DIR="${SCRATCH}/gv11b_bridge"
    mkdir -p "${BUILD_DIR}/src"
    cp "${SRC_DIR}/Cargo.toml" "${BUILD_DIR}/Cargo.toml"
    cp "${SRC_DIR}/src/main.rs" "${SRC_DIR}/src/nvgpu_abi.rs" "${BUILD_DIR}/src/"
    sed -i "s|nv-rs-core = {.*|nv-rs-core = { path = \"${UPSTREAM_SRC}/src/nvidia\" }|" "${BUILD_DIR}/Cargo.toml"

    echo "[rebuild] Building release nvdriver-gv11b-runner..."
    (cd "$BUILD_DIR" && cargo build --release)

    echo "[rebuild] Installing binary to ${RUNNER}..."
    run_as_priv mkdir -p "${INSTALL_DIR}/bin" "${INSTALL_DIR}/src/src" "${INSTALL_DIR}/patches"
    run_as_priv install -m 0755 "${BUILD_DIR}/target/release/nvdriver-gv11b-runner" "$RUNNER"
    for p in 0001-arm64-pcie-xavier-support.patch 0002-tegra194-gv11b-igpu-platform.patch; do
        if [[ -f "${SRC_DIR}/../patches/${p}" ]]; then
            run_as_priv install -m 0644 "${SRC_DIR}/../patches/${p}" "${INSTALL_DIR}/patches/${p}"
        fi
    done
    if [[ "$SRC_DIR" != "${INSTALL_DIR}/src" ]]; then
        run_as_priv install -m 0644 "${SRC_DIR}/Cargo.toml" "${INSTALL_DIR}/src/Cargo.toml"
        run_as_priv install -m 0644 "${SRC_DIR}/src/main.rs" "${INSTALL_DIR}/src/src/main.rs"
        run_as_priv install -m 0644 "${SRC_DIR}/src/nvgpu_abi.rs" "${INSTALL_DIR}/src/src/nvgpu_abi.rs"
    fi
fi

if [[ ! -x "$RUNNER" ]]; then
    echo "FAIL: ${RUNNER} not found or not executable (pass --rebuild to build from source)" >&2
    exit 1
fi

echo "[check] Verifying zero libcuda/libcudart linkage on ${RUNNER}..."
LDD_OUT="$(ldd "$RUNNER")"
echo "$LDD_OUT"
if echo "$LDD_OUT" | grep -qE 'libcuda|libcudart'; then
    echo "FAIL: unexpected CUDA library linkage detected in ${RUNNER}" >&2
    exit 1
fi
echo "PASS  ldd check: zero libcuda/libcudart linkage"

DMESG_BEFORE=0
CAN_DMESG=0
if dmesg >/dev/null 2>&1; then
    CAN_DMESG=1
    DMESG_BEFORE="$(dmesg | wc -l)"
elif command -v sudo >/dev/null 2>&1 && sudo -n dmesg >/dev/null 2>&1; then
    CAN_DMESG=2
    DMESG_BEFORE="$(sudo -n dmesg | wc -l)"
fi

echo "[run] Executing ${RUNNER} ${RUNNER_ARGS[*]+"${RUNNER_ARGS[*]}"}..."
"$RUNNER" "${RUNNER_ARGS[@]+"${RUNNER_ARGS[@]}"}"

if [[ "$CAN_DMESG" -gt 0 ]]; then
    if [[ "$CAN_DMESG" -eq 1 ]]; then
        DMESG_NEW="$(dmesg | tail -n +"$((DMESG_BEFORE + 1))")"
    else
        DMESG_NEW="$(sudo -n dmesg | tail -n +"$((DMESG_BEFORE + 1))")"
    fi
    if echo "$DMESG_NEW" | grep -qE 'nvgpu:.*\[ERR\]|fe exception|hww_global_esr'; then
        echo "FAIL: new nvgpu error observed in dmesg:" >&2
        echo "$DMESG_NEW" >&2
        exit 1
    fi
    echo "PASS  dmesg check: zero new nvgpu errors"
else
    echo "INFO  dmesg check skipped (insufficient privileges)"
fi
