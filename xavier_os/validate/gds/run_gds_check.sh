#!/usr/bin/env bash
# run_gds_check.sh - on-board GDS end-to-end check: cuFile O_DIRECT read into GPU memory, byte-compared,
# with a kprobe on nvfs_dma_map_sg_attrs as the only acceptable proof that the NVMe request went through nvfs.
#
# Why: libcufile silently falls back to a POSIX bounce buffer. A correct copy proves nothing about the data
#      path; the kprobe can only fire when an nvme request carried the DMA ops into nvidia-fs
#      (docs/research/omarchy-port/39-gds-port.md section 6, xavier_os/validate/gds/README.md).
#
# Usage (on the board, needs sudo for kprobe/tracefs):
#   ./run_gds_check.sh [FILE] [--expect-krel 6.18.63-xavier4k-gpu]
# Runs as the invoking user for the probe itself; sudo only for tracefs and module load.
# Prereqs: nvidia-fs.ko + nvidia-p2p.ko installed for the running kernel, libcufile from the cufile-repro
# stage, /var/tmp/gds/cufile_gds_probe built (README has the exact g++ line).
# Exit: 0 PASS (data identical AND kprobe > 0), 2 setup, 3 data path worked but kprobe 0 (POSIX fallback), 4 probe failed.
# Owner: GdsPort.
set -euo pipefail

TR=/sys/kernel/tracing
PROBE=${PROBE:-/var/tmp/gds/cufile_gds_probe}
FILE=${FILE:-/var/tmp/gds-test.bin}
EXPECT=

while (($#)); do
	case $1 in
	--expect-krel) EXPECT=${2:?}; shift 2 ;;
	-h | --help) sed -n '2,18p' "$0"; exit 0 ;;
	*) FILE=$1; shift ;;
	esac
done

krel=$(uname -r)
echo "kernel $krel"
[[ $EXPECT && $krel == "$EXPECT" ]] || { [[ $EXPECT ]] && { echo "expected kernel $EXPECT" >&2; exit 2; }; }

[[ -x $PROBE ]] || { echo "probe $PROBE missing (build it, see README)" >&2; exit 2; }
[[ -f $FILE ]] || { echo "test file $FILE missing (head -c 8388608 /dev/urandom > $FILE)" >&2; exit 2; }
grep -qw nvfs_dma_map_sg_attrs /proc/kallsyms || { echo "nvfs not loaded" >&2; exit 2; }

sudo sh -c "echo 'p:nvfsmap nvfs_dma_map_sg_attrs' > $TR/kprobe_events"
trap 'sudo sh -c "echo 0 > $TR/events/kprobes/nvfsmap/enable" 2>/dev/null; sudo sh -c "echo \"-:nvfsmap\" >> $TR/kprobe_events" 2>/dev/null' EXIT
sudo sh -c "echo 1 > $TR/events/kprobes/nvfsmap/enable; echo > $TR/trace"

set +e
timeout 150 "$PROBE" "$FILE"
rc=$?
set -e

hits=$(sudo sh -c "grep -c nvfs_dma_map_sg_attrs $TR/trace" || true); hits=${hits:-0}
echo "kprobe nvfs_dma_map_sg_attrs hits: $hits"

if ((rc != 0)); then
	echo "FAIL probe rc=$rc" >&2
	exit 4
fi
if ((hits == 0)); then
	echo "FAIL cuFile read the data but no NVMe request reached nvfs (POSIX fallback, not GDS)" >&2
	exit 3
fi
echo "PASS GDS: data identical and $hits nvme request(s) went through nvfs"
