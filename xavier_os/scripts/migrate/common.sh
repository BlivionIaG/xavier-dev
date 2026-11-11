#!/usr/bin/env bash
# common.sh - helpers shared by backup_ubuntu_rootfs.sh, migrate_nvme_to_arch.sh and verify_nvme_arch.sh (SOURCED, not run).
# Purpose: one definition of the board constants, the safety guards and the extlinux checks, so the backup and the migration can
#   never disagree about which device they may touch.
# Why: the Ubuntu exit (ADR 0011) erases the board's rootfs; every guard here exists to make "wrong disk", "wrong boot medium" and
#   "no verified backup" impossible to get past. Facts: AGENTS.md 0.0.1, ADR 0003/0006/0007, reports 07, 14, 17.
# Usage: `source "$(dirname "$0")/common.sh"` after `set -euo pipefail`; the caller sets PROG before sourcing.
# Owner: UbuntuExit (track G).
#
# TEST MODE (fixtures only): XAVIER_MIGRATE_TESTMODE=1 swaps the board facts for XAVIER_TEST_* variables and then ONLY accepts a loop
#   device as target; without it a loop device is refused and the target must be exactly /dev/nvme0n1p1. So a fixture run can never
#   touch a real disk and a real run can never be redirected to a fixture.

: "${PROG:=common.sh}"
TESTMODE=${XAVIER_MIGRATE_TESTMODE:-0}
STATE_DIR=${XAVIER_STATE_DIR:-/var/lib/xavier-migrate}
MNT=${XAVIER_MNT:-/mnt/xavier-nvme-app}

# ---- board facts (snapshots post-e1-20261111 / pre-e2-20261112; ADR 0006, 0007) ---------------------------------------------
BOARD_TARGET_DEV=/dev/nvme0n1p1
BOARD_TARGET_PARTUUID=a0000000-0000-4000-8000-000000000012     # NVMe APP, 464.5 GiB ext4
BOARD_KEY_PARTUUID=a0000000-0000-4000-8000-000000000011        # Kingston DataTraveler key, ext4 ARCH-ROOT
BOARD_IMAGE_SHA=29ba74872dfdf48df9443c2dc8aba3c22313b5381292f198fc2e79502e6711f8     # /boot/Image (stock 5.10.216-tegra)
BOARD_INITRD_SHA=b9001f2e659d0668adcd7c755604b314f4e83e97a28c562b53f008ecd403bd13    # /boot/initrd
BOARD_HOSTKEY_FP=<SSH_HOSTKEY_FP_2>                  # Arch ed25519 host key (the Ubuntu key differs)
BOARD_MIN_TARGET_BYTES=$((400 * 1024 ** 3))
STOCK_KVER=5.10.216-tegra
# ext4 features NVIDIA's UEFI Ext4Dxe and Linux 5.10 both accept (ADR 0007, report 08 1.2); orphan_file is compat (UEFI ignores it) = warning only
ALLOWED_FEATURES="has_journal ext_attr resize_inode dir_index filetype extent 64bit flex_bg sparse_super large_file huge_file dir_nlink extra_isize metadata_csum mmp quota project orphan_file"
FORBIDDEN_FEATURES="metadata_csum_seed inline_data ea_inode encrypt meta_bg casefold"

if [[ $TESTMODE == 1 ]]; then
  TARGET_DEV=${XAVIER_TARGET_DEV:?test mode needs XAVIER_TARGET_DEV=/dev/loopNpM}
  TARGET_PARTUUID=${XAVIER_TEST_TARGET_PARTUUID:-$BOARD_TARGET_PARTUUID}
  KEY_PARTUUID=${XAVIER_TEST_KEY_PARTUUID:-$BOARD_KEY_PARTUUID}
  IMAGE_SHA=${XAVIER_TEST_IMAGE_SHA:-$BOARD_IMAGE_SHA}
  INITRD_SHA=${XAVIER_TEST_INITRD_SHA:-$BOARD_INITRD_SHA}
  HOSTKEY_FP=${XAVIER_TEST_HOSTKEY_FP:-$BOARD_HOSTKEY_FP}
  MIN_TARGET_BYTES=${XAVIER_TEST_MIN_TARGET_BYTES:-$((256 * 1024 ** 2))}
  KEY_ROOT=${XAVIER_TEST_KEY_ROOT:?test mode needs XAVIER_TEST_KEY_ROOT=<dir mimicking the key rootfs>}
else
  [[ -z ${XAVIER_TARGET_DEV:-} || ${XAVIER_TARGET_DEV} == "$BOARD_TARGET_DEV" ]] || { echo "$PROG: XAVIER_TARGET_DEV is only honoured in test mode" >&2; exit 1; }
  TARGET_DEV=$BOARD_TARGET_DEV TARGET_PARTUUID=$BOARD_TARGET_PARTUUID KEY_PARTUUID=$BOARD_KEY_PARTUUID
  IMAGE_SHA=$BOARD_IMAGE_SHA INITRD_SHA=$BOARD_INITRD_SHA HOSTKEY_FP=$BOARD_HOSTKEY_FP MIN_TARGET_BYTES=$BOARD_MIN_TARGET_BYTES
  KEY_ROOT=/
fi

# ---- output -----------------------------------------------------------------------------------------------------------------
LOG_FILE=
log_to() { LOG_FILE=$1; mkdir -p "$(dirname "$LOG_FILE")"; }
_emit() { printf '%s\n' "$*"; [[ -z $LOG_FILE ]] || printf '%s %s\n' "$(date -u +%FT%TZ)" "$*" >>"$LOG_FILE" 2>/dev/null || true; }
say() { _emit "$PROG: $*"; }
warn() { _emit "$PROG: WARNING: $*" >&2; }
die() { _emit "$PROG: ERROR: $*" >&2; exit 1; }
PASS_N=0 FAIL_N=0 WARN_N=0
pass() { PASS_N=$((PASS_N + 1)); _emit "PASS  $*"; }
fail() { FAIL_N=$((FAIL_N + 1)); _emit "FAIL  $*"; }
note() { WARN_N=$((WARN_N + 1)); _emit "WARN  $*"; }
DRY=0
act() { # act CMD...: run, or only print under --dry-run
  if ((DRY)); then _emit "DRY-RUN: $*"; else "$@"; fi
}
crash_point() { # test hook: XAVIER_TEST_CRASH_AFTER=<step> aborts right after that step (test mode only)
  [[ $TESTMODE == 1 && ${XAVIER_TEST_CRASH_AFTER:-} == "$1" ]] || return 0
  die "test crash injected after step '$1'"
}

# ---- simple key=value records (never `source`d) ------------------------------------------------------------------------------
rec_get() { awk -F= -v k="$2" '$1==k{sub(/^[^=]*=/,""); print; exit}' "$1"; }
latest_record() { # newest backup-*.verified in STATE_DIR
  local f
  f=$(find "$STATE_DIR" -maxdepth 1 -name 'backup-*.verified' -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -n1 | cut -d' ' -f2-)
  printf '%s' "$f"
}

# ---- environment probes (overridable in test mode only) ---------------------------------------------------------------------
root_source() { if [[ $TESTMODE == 1 ]]; then printf '%s' "${XAVIER_TEST_ROOT_SOURCE:-/dev/fixture-root}"; else findmnt -no SOURCE /; fi; }
root_partuuid() {
  if [[ $TESTMODE == 1 ]]; then printf '%s' "${XAVIER_TEST_ROOT_PARTUUID:-}"; return 0; fi
  local mm src
  mm=$(findmnt -no MAJ:MIN / 2>/dev/null || true)
  if [[ -n $mm && -e /dev/block/$mm ]]; then lsblk -dno PARTUUID "/dev/block/$mm" 2>/dev/null | tr 'A-F' 'a-f' | head -n1; return 0; fi
  src=$(findmnt -no SOURCE /); lsblk -dno PARTUUID "$src" 2>/dev/null | tr 'A-F' 'a-f' | head -n1
}
cmdline() { if [[ $TESTMODE == 1 ]]; then printf '%s' "${XAVIER_TEST_CMDLINE:-}"; else cat /proc/cmdline; fi; }
fs_uuid() { blkid -s UUID -o value "$1" 2>/dev/null; }
part_uuid() { blkid -s PARTUUID -o value "$1" 2>/dev/null | tr 'A-F' 'a-f'; }
fs_features() { dumpe2fs -h "$1" 2>/dev/null | sed -n 's/^Filesystem features: *//p'; }
fs_needs_recovery() { fs_features "$1" | tr ' ' '\n' | grep -qx needs_recovery; }
# identity of the filesystem state: a read-write mount moves "Last write time", the free block/inode counts and the mount count (a
# second-granular write time alone misses two writes in one second); a read-only mount and e2fsck -n leave all of them alone
# [INFERENCE for the board's 5.10 kernel: ext4_setup_super returns before touching the superblock on a read-only mount; checked on 6.x fixtures]
fs_fingerprint() {
  dumpe2fs -h "$1" 2>/dev/null | awk -F: '/^(Filesystem UUID|Last write time|Free blocks|Free inodes|Mount count|Filesystem state):/{
      gsub(/^[ \t]+/, "", $2); printf "%s=%s;", $1, $2 }' | sha256sum | cut -d' ' -f1
}

# ---- guards -----------------------------------------------------------------------------------------------------------------
tools_need() { local t miss=; for t in "$@"; do command -v "$t" >/dev/null 2>&1 || miss+=" $t"; done; [[ -z $miss ]] || die "missing tools:$miss"; }
guard_root_user() { [[ $EUID -eq 0 ]] || die "run as root (sudo)"; }
guard_target_device_kind() {
  if [[ $TESTMODE == 1 ]]; then
    [[ $TARGET_DEV =~ ^/dev/loop[0-9]+p[0-9]+$ ]] || die "test mode accepts only /dev/loopNpM as target, got $TARGET_DEV"
  else
    [[ $TARGET_DEV == "$BOARD_TARGET_DEV" ]] || die "target must be exactly $BOARD_TARGET_DEV"
    [[ $(readlink -f "$TARGET_DEV") != /dev/loop* ]] || die "refusing a loop device outside test mode"
  fi
  [[ -b $TARGET_DEV ]] || die "$TARGET_DEV is not a block device (the key-booted kernel must have found the NVMe)"
}
guard_booted_from_key() {
  local rs rp cl
  rs=$(root_source); rp=$(root_partuuid); cl=$(cmdline)
  [[ $rp == "$KEY_PARTUUID" ]] || die "not booted from the rescue key: the running root's PARTUUID is '${rp:-unknown}', expected $KEY_PARTUUID (boot label arch-usb, menu digit 1)"
  [[ $cl == *"root=PARTUUID=$KEY_PARTUUID"* ]] || die "/proc/cmdline does not carry root=PARTUUID=$KEY_PARTUUID (booted a different label?)"
  [[ $rs != "$TARGET_DEV" && $(readlink -f "$rs" 2>/dev/null || echo "$rs") != "$(readlink -f "$TARGET_DEV")" ]] || die "the running root ($rs) IS the target device"
  [[ $KEY_PARTUUID != "$TARGET_PARTUUID" ]] || die "internal error: key and target PARTUUID are equal"
  pass "booted from the rescue key (root PARTUUID $rp, root device $rs, not the target)"
}
guard_target_identity() {
  local pu bytes feats f bad=
  pu=$(part_uuid "$TARGET_DEV")
  [[ $pu == "$TARGET_PARTUUID" ]] || die "$TARGET_DEV PARTUUID is '${pu:-none}', expected $TARGET_PARTUUID"
  [[ $(blkid -s TYPE -o value "$TARGET_DEV") == ext4 ]] || die "$TARGET_DEV is not ext4"
  bytes=$(blockdev --getsize64 "$TARGET_DEV")
  ((bytes >= MIN_TARGET_BYTES)) || die "$TARGET_DEV is only $bytes bytes (< $MIN_TARGET_BYTES): not the 464 GiB APP"
  feats=$(fs_features "$TARGET_DEV")
  [[ -n $feats ]] || die "dumpe2fs found no superblock on $TARGET_DEV"
  for f in $FORBIDDEN_FEATURES; do [[ " $feats " != *" $f "* ]] || bad+=" $f"; done
  [[ -z $bad ]] || die "$TARGET_DEV has ext4 features UEFI's Ext4Dxe cannot read:$bad (ADR 0007: never mkfs/tune2fs them on; fix offline first)"
  pass "target $TARGET_DEV PARTUUID $pu, ext4, $bytes bytes, no forbidden feature [${feats}]"
  [[ " $feats " != *" orphan_file "* ]] || note "orphan_file is set (compat feature: UEFI ignores it, Linux 5.10 mounts the fs; use e2fsprogs >= 1.47 for fsck, ADR 0007)"
}
guard_target_unmounted() {
  local m
  m=$(findmnt -rn -S "$TARGET_DEV" -o TARGET 2>/dev/null || true)
  [[ -z $m ]] || die "$TARGET_DEV is mounted at: $(echo "$m" | tr '\n' ' ') (a previous run crashed? 'umount' it, nothing else may hold the target)"
  m=$(lsblk -rno MOUNTPOINTS "$TARGET_DEV" 2>/dev/null | grep -v '^$' || true)
  [[ -z $m ]] || die "$TARGET_DEV has mountpoints: $m"
  if [[ -d $MNT ]] && findmnt -rn -R "$MNT" >/dev/null 2>&1; then die "$MNT has something mounted on or below it: $(findmnt -rn -R "$MNT" -o TARGET,SOURCE | tr '\n' ';')"; fi
  pass "$TARGET_DEV is not mounted anywhere; nothing mounted on or below $MNT"
}
guard_not_busy() { # nothing else (pacman, rsync of an earlier run) is using the target or the key's package db
  [[ ! -e $KEY_ROOT/var/lib/pacman/db.lck ]] || die "pacman database lock present: finish or remove the lock first"
  pass "no pacman lock"
}

# ---- mount helpers ----------------------------------------------------------------------------------------------------------
TARGET_MOUNTED=0
mount_target() { # $1 ro|rw (rw is forced to ro in dry-run)
  local mode=$1
  ((!DRY)) || mode=ro
  mkdir -p "$MNT"
  guard_target_unmounted
  if [[ $mode == rw ]] && fs_needs_recovery "$TARGET_DEV"; then
    die "$TARGET_DEV has an unreplayed journal (needs_recovery). Replay it deliberately first: e2fsck -fp $TARGET_DEV (e2fsprogs >= 1.47), then re-run"
  fi
  mount -o "noatime,$mode" "$TARGET_DEV" "$MNT"
  TARGET_MOUNTED=1
  [[ $(findmnt -no SOURCE "$MNT") == "$TARGET_DEV" || $(readlink -f "$(findmnt -no SOURCE "$MNT")") == "$(readlink -f "$TARGET_DEV")" ]] || { umount "$MNT"; TARGET_MOUNTED=0; die "mounted something else on $MNT"; }
  [[ $(findmnt -rn -R "$MNT" | wc -l) -eq 1 ]] || { umount "$MNT"; TARGET_MOUNTED=0; die "unexpected submounts under $MNT"; }
}
umount_target() {
  ((TARGET_MOUNTED)) || return 0
  sync
  umount "$MNT" || { sleep 2; umount "$MNT"; } || die "cannot unmount $MNT"
  TARGET_MOUNTED=0
  rmdir "$MNT" 2>/dev/null || true
  if fs_needs_recovery "$TARGET_DEV"; then die "after unmount $TARGET_DEV still needs journal recovery (UEFI cannot replay a journal)"; fi
}
cleanup_mounts() { # EXIT trap
  local rc=$?
  set +e
  if ((TARGET_MOUNTED)) && mountpoint -q "$MNT"; then sync; umount "$MNT" || { sleep 2; umount "$MNT"; }; TARGET_MOUNTED=0; fi
  return $rc
}

# ---- extlinux.conf ---------------------------------------------------------------------------------------------------------
# Rewrites the trial layout out of the current file: DEFAULT <label>; in every arch-mainline-L<n> block root=PARTUUID=<key> becomes
# <target> and "(USB key," becomes "(NVMe,". Every other byte (primary, arch-usb, markers, TIMEOUT, MENU TITLE) is copied as is.
extlinux_render_trial() { # $1 in $2 default-label $3 key-partuuid $4 target-partuuid
  awk -v dflt="$2" -v key="$3" -v tgt="$4" '
    /^[ \t]*DEFAULT[ \t]/ { print "DEFAULT " dflt; next }
    /^[ \t]*LABEL[ \t]/ { lab = $2 }
    lab ~ /^arch-mainline-L[0-9]+$/ && (/^[ \t]*APPEND[ \t]/ || /^[ \t]*MENU[ \t]+LABEL[ \t]/) {
      gsub("root=PARTUUID=" key, "root=PARTUUID=" tgt); gsub(/\(USB key,/, "(NVMe,")
    }
    { print }' "$1"
}
extlinux_set_default() { awk -v dflt="$2" '/^[ \t]*DEFAULT[ \t]/ { print "DEFAULT " dflt; next } { print }' "$1"; }
extlinux_default() { awk '/^[ \t]*DEFAULT[ \t]/{print $2; exit}' "$1"; }
extlinux_labels() { awk '/^[ \t]*LABEL[ \t]/{print $2}' "$1"; }
# Structural check of what L4TLauncher will read: DEFAULT names a label, 1..10 labels, unique names, every label has LINUX, every
# LINUX/INITRD/FDT exists below $2 (the mounted APP), every APPEND has root=. Prints the menu (digits are 0-based, label order).
extlinux_validate() { # $1 file $2 root-dir-of-APP ; returns 1 on any problem (prints each)
  local f=$1 root=$2 rc=0 dflt n i k v lab
  [[ -s $f ]] || { fail "extlinux.conf $f missing or empty"; return 1; }
  dflt=$(extlinux_default "$f")
  mapfile -t _labs < <(extlinux_labels "$f")
  n=${#_labs[@]}
  ((n >= 1 && n <= 10)) || { fail "extlinux.conf has $n labels (L4TLauncher honours 1..10)"; rc=1; }
  [[ $(printf '%s\n' "${_labs[@]}" | sort | uniq -d | wc -l) -eq 0 ]] || { fail "duplicate LABEL names"; rc=1; }
  printf '%s\n' "${_labs[@]}" | grep -qx -- "$dflt" || { fail "DEFAULT '$dflt' matches no label"; rc=1; }
  [[ $(grep -c '^[ \t]*DEFAULT[ \t]' "$f") -eq 1 ]] || { fail "extlinux.conf must have exactly one DEFAULT line"; rc=1; }
  while IFS=$'\t' read -r lab k v; do
    case $k in
      LINUX | INITRD | FDT)
        if [[ -f $root$v ]]; then :; else fail "label $lab: $k $v does not exist on the APP"; rc=1; fi ;;
      APPEND) [[ $v == *root=* ]] || { fail "label $lab: APPEND has no root="; rc=1; } ;;
    esac
  done < <(awk '
    /^[ \t]*LABEL[ \t]/ { lab = $2; hasl[lab] = 0 }
    /^[ \t]*(LINUX|INITRD|FDT|APPEND)[ \t]/ { k = $1; v = $0; sub(/^[ \t]*[A-Z]+[ \t]+/, "", v); sub(/[ \t]+$/, "", v); print lab "\t" k "\t" v }' "$f")
  for lab in "${_labs[@]}"; do
    awk -v l="$lab" '/^[ \t]*LABEL[ \t]/{c=($2==l)} c&&/^[ \t]*LINUX[ \t]/{f=1} END{exit !f}' "$f" || { fail "label $lab has no LINUX line"; rc=1; }
  done
  ((rc)) || pass "extlinux.conf valid: DEFAULT=$dflt, $n labels: $(for i in "${!_labs[@]}"; do printf '%s=%s ' "$i" "${_labs[i]}"; done)"
  return $rc
}
# atomic replace in the same directory (UEFI must never see a half-written file) with a timestamped backup of the previous file
atomic_install() { # $1 new-file $2 dest
  local new=$1 dest=$2 tmp ts
  ts=$(date -u +%Y%m%dT%H%M%SZ)
  [[ ! -f $dest ]] || cp -p -- "$dest" "$dest.migrate-prev-$ts"   # not .xavier-prev-: that name belongs to apply_extlinux_label.sh
  tmp=$dest.new.$$
  cp -- "$new" "$tmp"; sync "$tmp" 2>/dev/null || sync
  mv -f -- "$tmp" "$dest"; sync
}
