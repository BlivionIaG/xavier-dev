#!/usr/bin/env bash
# Copy the assembled rootfs from the build host (root-owned tree, so `sudo rsync`) to the board under
# /srv/alarm/root with ONE rsync, using the operator's forwarded ssh agent (the build host holds no
# board key). Run on the operator machine (Mac) that has the board's key in its ssh-agent
# (`ssh-add ~/.ssh/<BOARD_KEY>`). Writes only below $DEST on the board.
#
#   push_rootfs.sh            gate check, then rsync
#   GATE=0 push_rootfs.sh     skip the "board is idle" gate (only if the owner of the running jobs agrees)
# Env: BUILD_HOST (default builder@192.0.2.50), BUILD_KEY (default ~/.ssh/<ANSIBLE_KEY>),
#      TREE (default ~/xavier-build/rootfs/rootfs-tree on the build host), BOARD (default xavier = ssh alias),
#      BOARD_ADDR (default user@192.0.2.11, as seen from the build host), DEST (default /srv/alarm/root)
set -euo pipefail
BUILD_HOST=${BUILD_HOST:-builder@192.0.2.50}
BUILD_KEY=${BUILD_KEY:-$HOME/.ssh/<ANSIBLE_KEY>}
TREE=${TREE:-xavier-build/rootfs/rootfs-tree}
BOARD=${BOARD:-xavier}
BOARD_ADDR=${BOARD_ADDR:-user@192.0.2.11}
DEST=${DEST:-/srv/alarm/root}
GATE=${GATE:-1}

if [[ $GATE = 1 ]]; then
  busy=$(ssh "$BOARD" 'pgrep -af "llama-bench|llama-server|cmake|nvcc|cc1plus|docker run" | grep -v pgrep || true')
  [[ -z $busy ]] || { echo "board busy, not copying:"; echo "$busy" | cut -c1-140; exit 3; }
fi
ssh "$BOARD" "sudo mkdir -p '$DEST' && df -h /srv | tail -1"
ssh -A -i "$BUILD_KEY" "$BUILD_HOST" "
  sudo env SSH_AUTH_SOCK=\$SSH_AUTH_SOCK rsync -aHAX --numeric-ids --info=stats2,progress2 --exclude=/.xavier-rootfs-stamp \
    -e 'ssh -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/tmp/kh_rootfs_push' \
    --rsync-path='sudo nice -n 19 ionice -c3 rsync' \
    '$TREE/' '$BOARD_ADDR:$DEST/'"
ssh "$BOARD" "sudo du -sh '$DEST' | tail -1"
