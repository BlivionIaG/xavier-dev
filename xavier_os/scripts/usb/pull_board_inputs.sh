#!/usr/bin/env bash
# pull_board_inputs.sh - READ-ONLY pull of the board inputs prepare_usb.sh needs, to the build host:
#   * /lib/modules/5.10.216-tegra (the stock kernel's signed modules; the Arch rootfs needs them for udev/modprobe)
#   * /boot/extlinux/extlinux.conf (reference for the arch-usb snippet) and /proc/cmdline (for the record)
#   * the login user's public key
# Run on the operator machine that has `ssh xavier` and the build host key. Writes ONLY on the build host
# ($STATE, default ~/xavier-build/usb). The board gets `tar`/`cat` reads, nothing else.
#   pull_board_inputs.sh
# Env: BOARD (ssh alias, default xavier), BUILD_HOST (default builder@192.0.2.50), BUILD_KEY
#      (default ~/.ssh/<ANSIBLE_KEY>), PUBKEY (default ~/.ssh/<BOARD_KEY>.pub), KVER (5.10.216-tegra)
set -euo pipefail
BOARD=${BOARD:-xavier}
BUILD_HOST=${BUILD_HOST:-builder@192.0.2.50}
BUILD_KEY=${BUILD_KEY:-$HOME/.ssh/<ANSIBLE_KEY>}
PUBKEY=${PUBKEY:-$HOME/.ssh/<BOARD_KEY>.pub}
KVER=${KVER:-5.10.216-tegra}
bh() { ssh -i "$BUILD_KEY" "$BUILD_HOST" "$@"; }

[[ -s $PUBKEY ]] || { echo "public key $PUBKEY not found" >&2; exit 1; }
bh 'mkdir -p ~/xavier-build/usb ~/xavier-build/serial'
echo "kernel on the board: $(ssh "$BOARD" uname -r) (expect $KVER)"
[[ $(ssh "$BOARD" uname -r) == "$KVER" ]] || { echo "board runs another kernel than $KVER; modules would not match" >&2; exit 1; }
ssh "$BOARD" "tar --numeric-owner -C /lib/modules -cf - $KVER" | bh "cat > ~/xavier-build/usb/modules-$KVER.tar && sha256sum ~/xavier-build/usb/modules-$KVER.tar"
ssh "$BOARD" 'cat /boot/extlinux/extlinux.conf' | bh 'cat > ~/xavier-build/usb/extlinux.conf.board'
ssh "$BOARD" 'cat /proc/cmdline' | bh 'cat > ~/xavier-build/usb/cmdline.board'
bh 'cat > ~/xavier-build/usb/id_board_key.pub' <"$PUBKEY"
bh 'ls -la ~/xavier-build/usb'
