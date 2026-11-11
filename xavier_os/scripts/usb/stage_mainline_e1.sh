#!/usr/bin/env bash
# stage_mainline_e1.sh - put the mainline E1 boot artifacts where L4TLauncher and the Arch key need them.
# Runs ON THE BOARD (Ubuntu), as root, with the USB key plugged in. Owner: E1Boot. Why: report 14 (rung E1); the Image and the
# DTB must live on the extlinux filesystem (NVMe APP), the modules must be in the key's /usr/lib/modules; nothing else is touched.
#
#   stage_mainline_e1.sh status                 read only: artifact hashes, staged files, key presence
#   stage_mainline_e1.sh stage  [--dir DIR]     verify sha256 of both tarballs in DIR (default /tmp/e1), then
#                                                 1. APP:   /boot/omarchy/mainline-6.18.63/{Image-6.18.63-xavier1,tegra194-p2972-0000.dtb}
#                                                           (new names; a different existing file is refused, an identical one is kept)
#                                                 2. key:   mount the ARCH-ROOT partition rw, extract lib/modules/6.18.63-xavier1 into
#                                                           <key>/usr/lib/modules/ (never replaces the /lib -> usr/lib symlink), check
#                                                           every module path of modules.dep, umount, fsck -fn the key
#   stage_mainline_e1.sh unstage                remove exactly what `stage` wrote (APP files + directory if empty, key modules dir)
# Options: --dir DIR  --replace (overwrite a staged modules dir whose modules.dep differs)  --no-fsck  --keep-mounted
#
# The sha256 below are the E1 artifacts of 2026-11-11 (build-host ~/xavier-build/mainline/out/6.18.63-boot/SHA256SUMS.kernel).
# Idempotent: a second `stage` changes nothing. Never touches extlinux.conf (apply_extlinux_label.sh does) or /boot/Image,
# /boot/initrd, UEFI variables, partitions or filesystem features.
set -euo pipefail

PROG=stage_mainline_e1.sh
KREL=6.18.63-xavier1
SHA_BOOT=ec93ef125b4eb41c8ef388ab56b6476a36e8964c4d83ffa18692f25ea322e0d9
SHA_MODS=81f974bc7c22f1f096a1d546d26dd8512779a96060ee0dd998e8474ab26f02a8
TAR_BOOT=xavier-mainline-boot-boot-$KREL.tar.zst
TAR_MODS=xavier-mainline-boot-modules-$KREL.tar.zst
KDIR=${KDIR:-/boot/omarchy/mainline-6.18.63}          # env overrides exist for loop-device tests only
KEY_PARTUUID=${KEY_PARTUUID:-a0000000-0000-4000-8000-000000000011}
MNT=${MNT:-/mnt/arch-key}
DIR=/tmp/e1 REPLACE=0 FSCK=1 KEEP=0

die() { echo "$PROG: $*" >&2; exit 1; }
say() { echo "$PROG: $*"; }

cmd=${1:-}
[[ -n $cmd ]] || { sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
shift
while (($#)); do
  case $1 in
    --dir) (($# >= 2)) || die "--dir needs a directory"; DIR=${2%/}; shift 2 ;;
    --replace) REPLACE=1; shift ;;
    --no-fsck) FSCK=0; shift ;;
    --keep-mounted) KEEP=1; shift ;;
    -h | --help) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done
((EUID == 0)) || [[ $cmd == status ]] || die "run as root (sudo)"

KEYDEV=/dev/disk/by-partuuid/$KEY_PARTUUID
WORK= MOUNTED=0
cleanup() {
  if ((MOUNTED && !KEEP)); then sync; umount "$MNT" 2>/dev/null && say "unmounted $MNT"; fi
  [[ -z $WORK ]] || rm -rf "$WORK"
}
trap cleanup EXIT

zstd_dc() { # $1 file -> stdout; Ubuntu 20.04 has no tar --zstd, and may lack zstd: fall back to the key's own (Arch) zstd
  if command -v zstd >/dev/null 2>&1; then zstd -dc "$1"
  elif ((MOUNTED)) && [[ -x $MNT/usr/bin/zstd ]]; then chroot "$MNT" /usr/bin/zstd -dc <"$1"
  else die "no zstd on the board and the key is not mounted yet (use the key's zstd, or send an uncompressed tar)"; fi
}

check_tarballs() {
  local f exp
  for f in "$TAR_BOOT:$SHA_BOOT" "$TAR_MODS:$SHA_MODS"; do
    exp=${f#*:}; f=${f%%:*}
    [[ -f $DIR/$f ]] || die "$DIR/$f missing (scp it from build-host ~/xavier-build/mainline/out/6.18.63-boot/)"
    [[ $(sha256sum "$DIR/$f" | cut -d' ' -f1) == "$exp" ]] || die "$DIR/$f: sha256 mismatch (expected $exp)"
    say "sha256 OK $f"
  done
}

wake_usb() { # a hot-plugged key is not seen until the xHCI root hubs are awake (07 section 9.5)
  local h
  for h in /sys/bus/usb/devices/usb1 /sys/bus/usb/devices/usb2; do
    [[ -w $h/power/control ]] && echo on >"$h/power/control" || true
  done
}

find_key() {
  local i
  [[ -e $KEYDEV ]] || wake_usb
  for i in $(seq 1 20); do [[ -e $KEYDEV ]] && break; sleep 1; done
  [[ -e $KEYDEV ]] || die "key $KEYDEV not found (not plugged in? dmesg | tail)"
  [[ $(blkid -o value -s TYPE "$KEYDEV") == ext4 && $(blkid -o value -s LABEL "$KEYDEV") == ARCH-ROOT ]] \
    || die "$KEYDEV is not the ext4 ARCH-ROOT partition"
}

mount_key() {
  local src
  find_key
  src=$(readlink -f "$KEYDEV")
  if findmnt -rn -S "$src" >/dev/null; then die "$src is already mounted: $(findmnt -rn -S "$src" -o TARGET | head -1)"; fi
  mkdir -p "$MNT"
  mount -o rw,noatime "$KEYDEV" "$MNT"
  MOUNTED=1
  [[ -f $MNT/etc/xavier-usb-release && -L $MNT/lib && -d $MNT/usr/lib/modules ]] \
    || die "the key's rootfs does not look like the Phase C Arch tree (no etc/xavier-usb-release, /lib symlink or usr/lib/modules)"
  say "key mounted rw on $MNT; usr/lib/modules: $(ls "$MNT/usr/lib/modules" | tr '\n' ' ')"
}

stage_app() {
  local d=$WORK/boot f src dst
  mkdir -p "$d"
  zstd_dc "$DIR/$TAR_BOOT" | tar -xf - -C "$d" "boot/Image-$KREL" boot/tegra194-p2972-0000.dtb
  mkdir -p "$KDIR"
  for f in "Image-$KREL" tegra194-p2972-0000.dtb; do
    src=$d/boot/$f
    dst=$KDIR/$f
    if [[ -e $dst ]]; then
      cmp -s "$src" "$dst" && { say "keep $dst (identical)"; continue; }
      die "$dst exists and differs: not overwriting"
    fi
    cp -- "$src" "$dst.part"
    sync "$dst.part" 2>/dev/null || sync
    mv -- "$dst.part" "$dst"
  done
  sync
  echo 3 >/proc/sys/vm/drop_caches   # make the read-back below come from the NVMe, not the page cache
  for f in "Image-$KREL" tegra194-p2972-0000.dtb; do
    cmp -s "$d/boot/$f" "$KDIR/$f" || die "read-back of $KDIR/$f differs from the tarball member"
  done
  chmod 0644 "$KDIR/Image-$KREL" "$KDIR/tegra194-p2972-0000.dtb"
  say "APP: $(sha256sum "$KDIR/Image-$KREL" "$KDIR/tegra194-p2972-0000.dtb" | tr '\n' ' ')"
}

stage_key() {
  local dest=$MNT/usr/lib/modules/$KREL new n_tar n_fs f bad=0 want
  ((MOUNTED)) || die "internal: key not mounted"
  zstd_dc "$DIR/$TAR_MODS" | tar -tf - >"$WORK/modules.list"
  want=$(zstd_dc "$DIR/$TAR_MODS" | tar -xOf - "lib/modules/$KREL/modules.dep" | sha256sum | cut -d' ' -f1)
  if [[ -d $dest ]]; then
    if [[ $(sha256sum "$dest/modules.dep" 2>/dev/null | cut -d' ' -f1) == "$want" ]]; then
      say "key already has $dest with the same modules.dep: keeping"
    elif ((REPLACE)); then
      say "--replace: removing $dest"; rm -rf -- "$dest"
    else die "$dest exists with a different modules.dep (--replace to overwrite)"; fi
  fi
  if [[ ! -d $dest ]]; then
    # strip "lib/": extracts into <key>/usr/lib/modules/<krel>; the /lib -> usr/lib symlink is never replaced
    zstd_dc "$DIR/$TAR_MODS" | tar -xpf - -C "$MNT/usr/lib" --strip-components=1 "lib/modules/$KREL"
    sync
  fi
  new=$(grep -vc '/$' "$WORK/modules.list" || true)
  n_tar=$new
  n_fs=$(find "$dest" ! -type d | wc -l)
  [[ $n_tar == "$n_fs" ]] || die "file count differs: tarball $n_tar, key $n_fs"
  while IFS= read -r f; do
    [[ -f $dest/${f%%:*} ]] || { echo "missing: ${f%%:*}"; bad=1; }
  done < <(cut -d: -f1 "$dest/modules.dep")
  ((bad == 0)) || die "modules.dep lists files that are not on the key"
  [[ -L $MNT/lib && $(readlink "$MNT/lib") == usr/lib ]] || die "the key's /lib symlink changed"
  say "key: $dest has $n_fs files, every modules.dep path exists; /lib -> usr/lib intact; other module dirs: $(ls "$MNT/usr/lib/modules" | tr '\n' ' ')"
}

finish_key() { # umount, then a read-only fsck of the key
  ((KEEP)) && return 0
  sync; umount "$MNT"; MOUNTED=0
  if ((FSCK)); then
    say "e2fsck -fn $KEYDEV (read only)"
    timeout 600 e2fsck -fn "$KEYDEV" || die "e2fsck reported problems on the key"
  fi
}

cmd_status() {
  local f
  echo "artifacts in $DIR:"
  for f in "$TAR_BOOT:$SHA_BOOT" "$TAR_MODS:$SHA_MODS"; do
    if [[ -f $DIR/${f%%:*} ]]; then
      echo "  ${f%%:*} sha256 $([[ $(sha256sum "$DIR/${f%%:*}" | cut -d' ' -f1) == "${f#*:}" ]] && echo OK || echo MISMATCH)"
    else echo "  ${f%%:*} absent"; fi
  done
  echo "APP $KDIR:"; ls -l "$KDIR" 2>/dev/null || echo "  absent"
  echo "key $KEYDEV: $([[ -e $KEYDEV ]] && echo present || echo absent)"
  echo "extlinux filesystem: $(findmnt -no SOURCE,FSTYPE / )"
}

cmd_stage() {
  check_tarballs
  WORK=$(mktemp -d /tmp/stage-e1.XXXXXX)
  mount_key        # first: a missing key must stop everything before APP changes; the key's zstd is the fallback decompressor
  stage_key
  stage_app
  finish_key
  say "done. Next: apply_extlinux_label.sh add --target mainline-l1 --partuuid $KEY_PARTUUID --dry-run, then without --dry-run"
}

cmd_unstage() {
  local f
  for f in "Image-$KREL" tegra194-p2972-0000.dtb; do rm -f -- "$KDIR/$f" "$KDIR/$f.part"; done
  rmdir "$KDIR" 2>/dev/null && say "removed $KDIR" || true
  mount_key
  rm -rf -- "${MNT:?}/usr/lib/modules/$KREL"
  sync
  say "removed $MNT/usr/lib/modules/$KREL; remaining: $(ls "$MNT/usr/lib/modules" | tr '\n' ' ')"
}

case $cmd in
  status) cmd_status ;;
  stage) cmd_stage ;;
  unstage) cmd_unstage ;;
  *) die "unknown command '$cmd' (status|stage|unstage)" ;;
esac
