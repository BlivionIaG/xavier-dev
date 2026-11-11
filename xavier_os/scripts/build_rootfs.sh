#!/usr/bin/env bash
# Assemble the Xavier Arch Linux ARM rootfs directory (no boot changes, no kernel):
#   ALARM generic aarch64 tarball -> keyring init/populate (offline) -> pacman -Syu -> our repo
#   (l4t-jetson-cuda-runtime, cuda-toolkit-12-2, gcc12, ...) -> optional Omarchy-lite hook ->
#   machine configuration (hostname, user, ssh key placeholder). NO secrets are written.
#
# Runs in an `xavier-alarm-builder` aarch64 container (docker + qemu-user on x86_64), as root, so file
# ownership is preserved in $OUT. Idempotent: a stamp of all inputs decides whether to rebuild; same
# inputs -> same rootfs (modulo package mirrors' newest versions: use FREEZE=1 to skip `pacman -Syu`).
#
#   build_rootfs.sh [--tar] [--force] [--out DIR]
#
# Env (defaults):
#   XB=$HOME/xavier-build/rootfs   work dir (dl/ + repo/ from build_packages.sh)
#   OUT=$XB/rootfs-tree            result directory (root-owned!)
#   HOSTNAME_=xavier-board    TARGET_USER=user   TIMEZONE=UTC   LOCALE=en_US.UTF-8
#   SSH_PUBKEY_FILE=               public key (.pub) for TARGET_USER; empty -> placeholder authorized_keys
#   SUDO_NOPASSWD=1                1: TARGET_USER may sudo without password (the account has no password)
#   EXTRA_PKGS="..."               additional ALARM packages;  OURS="..." overrides our repo package set
#   OMARCHY_HOOK=                  executable run inside the target chroot after package install
#                                  (OmarchyLayer's Omarchy-lite installer); gets TARGET_USER, HOSTNAME
#   KEEP_REPO=1                    copy the local repo to /var/lib/xavier-repo (pacman.conf points at it)
#   FREEZE=0                       1: skip `pacman -Syu` (use package versions as in the tarball)
#   CPUS=4 MEM=8g
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
XB=${XB:-$HOME/xavier-build/rootfs}
OUT=${OUT:-$XB/rootfs-tree}
HOSTNAME_=${HOSTNAME_:-xavier-board}
TARGET_USER=${TARGET_USER:-user}
TIMEZONE=${TIMEZONE:-UTC}
LOCALE=${LOCALE:-en_US.UTF-8}
SSH_PUBKEY_FILE=${SSH_PUBKEY_FILE:-}
SUDO_NOPASSWD=${SUDO_NOPASSWD:-1}
EXTRA_PKGS=${EXTRA_PKGS:-}
OMARCHY_HOOK=${OMARCHY_HOOK:-}
KEEP_REPO=${KEEP_REPO:-1}
FREEZE=${FREEZE:-0}
export HOSTNAME_ TARGET_USER TIMEZONE LOCALE SUDO_NOPASSWD EXTRA_PKGS KEEP_REPO FREEZE   # for `docker run -e NAME`
CPUS=${CPUS:-4}
MEM=${MEM:-8g}
BUILDER=${BUILDER:-xavier-alarm-builder}
DL=$XB/dl REPO=$XB/repo
tar_out=0 force=0

while [[ $# -gt 0 ]]; do
  case $1 in
    --tar) tar_out=1 ;;
    --force) force=1 ;;
    --out) OUT=$2; shift ;;
    -h|--help) sed -n '2,30p' "$0"; exit 0 ;;
    *) echo "unknown arg $1" >&2; exit 2 ;;
  esac
  shift
done

[[ -s $DL/ArchLinuxARM-aarch64-latest.tar.gz ]] || { echo "missing $DL/ArchLinuxARM-aarch64-latest.tar.gz (run build_packages.sh image)" >&2; exit 1; }
[[ -s $REPO/xavier-os.db.tar.zst ]] || { echo "missing local repo $REPO (run build_packages.sh build ...)" >&2; exit 1; }
[[ -z $SSH_PUBKEY_FILE || -s $SSH_PUBKEY_FILE ]] || { echo "SSH_PUBKEY_FILE not found" >&2; exit 1; }

# Package set: base is in the tarball. Our repo: L4T runtime meta + CUDA toolkit + host compiler.
# ALARM's own kernel/bootloader/firmware are removed (the L4T kernel + NVIDIA boot chain stay in charge).
OURS=${OURS:-"l4t-jetson-cuda-runtime cuda-toolkit-12-2 gcc12"}
BASE_EXTRA="sudo openssh nano vi htop nvme-cli zram-generator iproute2 less which man-db base-devel cmake ninja git python"
DROP_RE="^(linux-aarch64|linux-firmware|uboot-|firmware-raspberrypi)"

stamp=$( { sha256sum "$DL/ArchLinuxARM-aarch64-latest.tar.gz" "$REPO/SHA256SUMS" "$0" ${OMARCHY_HOOK:+"$OMARCHY_HOOK"} ${SSH_PUBKEY_FILE:+"$SSH_PUBKEY_FILE"}
          echo "$HOSTNAME_ $TARGET_USER $TIMEZONE $LOCALE $SUDO_NOPASSWD $EXTRA_PKGS $KEEP_REPO $FREEZE"; } | sha256sum | cut -d' ' -f1)
if [[ $force = 0 && -f $OUT/.xavier-rootfs-stamp && $(cat "$OUT/.xavier-rootfs-stamp") = "$stamp" ]]; then
  echo "rootfs $OUT is up to date (stamp ${stamp:0:12}); --force to rebuild"
  exit 0
fi

mkdir -p "$OUT"
hook_mount=()
[[ -z $OMARCHY_HOOK ]] || hook_mount=(-v "$(readlink -f "$OMARCHY_HOOK"):/hook:ro")
key_mount=()
[[ -z $SSH_PUBKEY_FILE ]] || key_mount=(-v "$(readlink -f "$SSH_PUBKEY_FILE"):/ssh_pubkey:ro")

echo "== assembling $OUT (stamp ${stamp:0:12})"
nice -n 19 docker run --rm --platform linux/arm64 --security-opt label=disable --cpus "$CPUS" --memory "$MEM" \
  -v "$OUT:/target" -v "$DL:/dl:ro" -v "$REPO:/repo:ro" "${hook_mount[@]}" "${key_mount[@]}" \
  -e HOSTNAME_ -e TARGET_USER -e TIMEZONE -e LOCALE -e SUDO_NOPASSWD -e EXTRA_PKGS -e KEEP_REPO -e FREEZE \
  -e OURS="$OURS" -e BASE_EXTRA="$BASE_EXTRA" -e DROP_RE="$DROP_RE" -e STAMP="$stamp" \
  "$BUILDER:latest" bash -euo pipefail -c '
T=/target
# ---- 1. fresh tree from the verified ALARM tarball -------------------------------------------------
find "$T" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
bsdtar -xpf /dl/ArchLinuxARM-aarch64-latest.tar.gz -C "$T" --numeric-owner

# ---- 2. pacman against the target tree ------------------------------------------------------------
# no Landlock/seccomp sandbox under qemu-user
sed -i "s/^#DisableSandboxFilesystem/DisableSandboxFilesystem/;s/^#DisableSandboxSyscalls/DisableSandboxSyscalls/" "$T/etc/pacman.conf"
mkdir -p "$T/var/lib/xavier-repo"
srv=file:///repo      # container mount while assembling; rewritten to the in-image copy below when KEEP_REPO=1
grep -q "^\[xavier-os\]" "$T/etc/pacman.conf" || printf "\n[xavier-os]\nSigLevel = Optional TrustAll\nServer = %s\n" "$srv" >> "$T/etc/pacman.conf"

# keyring: offline init + populate of the target keyring from the keyrings shipped in the target
rm -rf "$T/etc/pacman.d/gnupg"
pacman-key --gpgdir "$T/etc/pacman.d/gnupg" --init >/dev/null 2>&1
pacman-key --gpgdir "$T/etc/pacman.d/gnupg" --populate archlinuxarm     # keyring files come from the builder (same ALARM release)

# Builder container has no mirror for the target arch dir; use the builder resolv.conf for network
install -Dm644 /etc/resolv.conf "$T/etc/resolv.conf" || true
pm() { pacman --root "$T" --dbpath "$T/var/lib/pacman" --cachedir "$T/var/cache/pacman/pkg" \
        --config "$T/etc/pacman.conf" --gpgdir "$T/etc/pacman.d/gnupg" --noconfirm "$@"; }
if [[ $FREEZE != 1 ]]; then pm -Syu; else pm -Sy; fi
# remove ALARM kernel/bootloader/firmware packages (the L4T kernel + NVIDIA firmware stay in charge)
drop=$(pm -Qq | grep -E "$DROP_RE" || true)
[[ -z $drop ]] || pm -Rdd $drop
pm -S --needed $BASE_EXTRA $EXTRA_PKGS
pm -S --needed $OURS
if [[ $KEEP_REPO = 1 ]]; then
  cp -a /repo/. "$T/var/lib/xavier-repo/"; sed -i "s#^Server = file:///repo\$#Server = file:///var/lib/xavier-repo#" "$T/etc/pacman.conf"
fi
pm -Scc <<<"y
y" >/dev/null 2>&1 || true

# ---- 3. machine configuration (no secrets) ---------------------------------------------------------
echo "$HOSTNAME_" > "$T/etc/hostname"
cat > "$T/etc/hosts" <<EOF
127.0.0.1 localhost
::1       localhost
127.0.1.1 $HOSTNAME_
EOF
ln -sf "/usr/share/zoneinfo/$TIMEZONE" "$T/etc/localtime"
sed -i "s/^#\($LOCALE\)/\1/" "$T/etc/locale.gen"; echo "LANG=$LOCALE" > "$T/etc/locale.conf"
chroot "$T" locale-gen >/dev/null 2>&1 || true
: > "$T/etc/machine-id"                                  # first boot / nspawn generates it
cat > "$T/etc/fstab" <<EOF
# <device>  <mount>  <type>  <options>  <dump> <pass>
# Phase A (nspawn) needs none. For a real boot set the rootfs partition here, e.g.
# PARTUUID=<uuid>  /  ext4  defaults,noatime  0 1
EOF
# ALARM defaults: user alarm/alarm and root/root are insecure -> remove / lock
chroot "$T" userdel -r alarm 2>/dev/null || true
chroot "$T" passwd -l root >/dev/null 2>&1 || true
chroot "$T" groupadd -f debug; chroot "$T" groupadd -f crypto; chroot "$T" groupadd -f trusty; chroot "$T" groupadd -f gpio
chroot "$T" useradd -m -u 1000 -s /bin/bash -G wheel,video,render,debug,gpio "$TARGET_USER" 2>/dev/null || true
chroot "$T" passwd -l "$TARGET_USER" >/dev/null 2>&1 || true        # key-only login
install -dm700 -o 1000 -g 1000 "$T/home/$TARGET_USER/.ssh"
if [[ -s /ssh_pubkey ]]; then
  install -m600 -o 1000 -g 1000 /ssh_pubkey "$T/home/$TARGET_USER/.ssh/authorized_keys"
else
  printf "# PLACEHOLDER: paste the public key(s) for %s here (ssh-ed25519 AAAA... comment), or rebuild with SSH_PUBKEY_FILE=\n" "$TARGET_USER" \
    > "$T/home/$TARGET_USER/.ssh/authorized_keys"
  chown 1000:1000 "$T/home/$TARGET_USER/.ssh/authorized_keys"; chmod 600 "$T/home/$TARGET_USER/.ssh/authorized_keys"
fi
if [[ $SUDO_NOPASSWD = 1 ]]; then echo "$TARGET_USER ALL=(ALL:ALL) NOPASSWD: ALL" > "$T/etc/sudoers.d/10-$TARGET_USER"
else echo "%wheel ALL=(ALL:ALL) ALL" > "$T/etc/sudoers.d/10-wheel"; fi
chmod 440 "$T"/etc/sudoers.d/10-*
install -d "$T/etc/ssh/sshd_config.d"
cat > "$T/etc/ssh/sshd_config.d/10-xavier.conf" <<EOF
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
EOF
cat > "$T/etc/systemd/network/20-wired.network" <<EOF
[Match]
Name=en* eth*
[Network]
DHCP=yes
EOF
cat > "$T/etc/systemd/zram-generator.conf" <<EOF
[zram0]
zram-size = ram / 2
compression-algorithm = zstd
EOF
# enable offline (no systemd running in the container): symlinks only
en() { systemctl --root="$T" enable "$@" >/dev/null; }
en systemd-networkd.service systemd-resolved.service sshd.service systemd-timesyncd.service
en serial-getty@ttyTCU0.service || true
ln -sf ../run/systemd/resolve/stub-resolv.conf "$T/etc/resolv.conf"

# ---- 4. optional Omarchy-lite layer ------------------------------------------------------------------
if [[ -x /hook ]]; then
  echo "== OMARCHY_HOOK"
  mount -t proc proc "$T/proc" 2>/dev/null || true
  install -Dm755 /hook "$T/root/omarchy-hook"
  chroot "$T" env TARGET_USER="$TARGET_USER" HOSTNAME_="$HOSTNAME_" /root/omarchy-hook
  rm -f "$T/root/omarchy-hook"; umount "$T/proc" 2>/dev/null || true
fi

# ---- 5. provenance -----------------------------------------------------------------------------------
{
  echo "XAVIER_OS_BUILD=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "XAVIER_OS_STAMP=$STAMP"
  echo "ALARM_TARBALL_SHA256=$(sha256sum /dl/ArchLinuxARM-aarch64-latest.tar.gz | cut -d" " -f1)"
  echo "L4T=35.6.5 CUDA=12.2.2"
} > "$T/etc/xavier-os-release"
pm -Q | sort > "$T/etc/xavier-os-packages.txt"
echo "$STAMP" > "$T/.xavier-rootfs-stamp"
du -sh "$T" | cut -f1
'
echo "== rootfs ready: $OUT ($(sudo -n du -sh "$OUT" 2>/dev/null | cut -f1))"

if [[ $tar_out = 1 ]]; then
  echo "== tar"
  sudo -n tar --numeric-owner -C "$OUT" -cf - . | zstd -T2 -3 > "$XB/rootfs-${HOSTNAME_}.tar.zst"
  (cd "$XB" && sha256sum "rootfs-${HOSTNAME_}.tar.zst" | tee "rootfs-${HOSTNAME_}.tar.zst.sha256")
fi
