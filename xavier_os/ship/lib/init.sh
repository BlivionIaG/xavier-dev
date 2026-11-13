#!/usr/bin/env bash
# init.sh - `xavier-os init`: write the user's config template. SOURCED.
# Purpose: the only place where a user states their own values (board address, user name, ssh key, USB device, work area); every other command reads them.
# Why: the repository's scripts carry the authors' hosts, accounts and keys as defaults (docs/ship/DEVELOPER.md section 1); this file replaces all of them for the CLI.
# Owner: ShipInstaller.

help_init() {
  cat <<EOF
Usage: $XOS_PROG init [--force] [--dry-run]

Write a commented template to $XOS_CONFIG_FILE (override the path with --config FILE or XOS_CONFIG).
Refuses to overwrite an existing file unless --force. The file holds no secrets (no passwords, no private keys): only addresses, names and paths.
Precedence: environment variables > config file > built-in defaults. Edit the file, then run '$XOS_PROG doctor'.
EOF
}

init_template() {
  cat <<EOF
# xavier-os configuration (written by '$XOS_PROG init' $XOS_VERSION). KEY=VALUE, one per line; '#' comments; no quotes needed.
# Environment variables of the same name override this file. No secrets belong here.

# Where downloads, the package repo, the rootfs and kernel builds live. Needs ~120 GB free (80 GB without kernels).
#XOS_WORK=\$HOME/.local/share/xavier-os

# Identity of the system you are installing.
#XOS_HOSTNAME=xavier
#XOS_USER=xavier
# Public key (a .pub file) that is installed for that user. Without it you cannot log in over ssh.
#XOS_SSH_PUBKEY=/path/to/your-public-key.pub

# The board, as ssh reaches it: an alias from ~/.ssh/config or user@host. Needed by doctor (board part), install-onboard, validate.
#XOS_BOARD_HOST=
# Optional: private key and extra ssh options for the board (e.g. -o UserKnownHostsFile=...).
#XOS_SSH_KEY=
#XOS_SSH_OPTS=

# Flashing a bare board (flash-plan): where the NVIDIA BSP is extracted, and the BSP's board configuration name.
#XOS_L4T_DIR=\$HOME/.local/share/xavier-os/l4t
#XOS_BOARD_CONF=jetson-xavier

# The USB stick for the Arch bootstrap key (image): a WHOLE disk such as /dev/sdb. Its contents are destroyed. Leave empty until you are sure.
#XOS_USB_DEVICE=

# Kernel: 'build' = build your own with your own module-signing key (the only supported path); 'prebuilt' is gated and not available.
#XOS_KERNEL=build
#XOS_PROFILE=gpu

# Builder limits.
#XOS_MIN_FREE_GB=80
#XOS_CPUS=4
EOF
}

cmd_init() {
  local force=0
  while (($#)); do
    case $1 in
      -h | --help) help_init; return 0 ;;
      --force) force=1 ;;
      *) xos_usage_err "init: unknown argument $1" ;;
    esac
    shift
  done
  if ((DRY)); then
    printf '[dry-run] would write %s:\n' "$XOS_CONFIG_FILE"
    init_template | sed 's/^/    /'
    return 0
  fi
  if [[ -e $XOS_CONFIG_FILE && $force -eq 0 ]]; then
    xos_info "config exists: $XOS_CONFIG_FILE (left untouched; --force overwrites)"
    return 0
  fi
  mkdir -p "$(dirname "$XOS_CONFIG_FILE")"
  init_template >"$XOS_CONFIG_FILE"
  chmod 600 "$XOS_CONFIG_FILE"
  xos_info "wrote $XOS_CONFIG_FILE: edit it, then run '$XOS_PROG doctor'"
}
