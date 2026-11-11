#!/usr/bin/env bash
# apply_extlinux_label.sh - add / remove ONE extlinux label (arch-usb) and the Gate-C0 canary token on the
# board's Ubuntu extlinux.conf. Runs ON THE BOARD (Ubuntu), as root, with the USB key plugged in. It has
# never been run on the board when this file was written (docs/research/omarchy-port/07-phase-c-prep.md).
#
#   apply_extlinux_label.sh status                         what the file contains now (read only)
#   apply_extlinux_label.sh render --partuuid UUID         print the block that `add` would write (read only)
#   apply_extlinux_label.sh add    --partuuid UUID         add/refresh the marked block "xavier-arch-usb"
#   apply_extlinux_label.sh remove                         take that block out again
#   apply_extlinux_label.sh canary [--remove]              add/remove ` xavier_canary=1` on the DEFAULT (stock) label
#
# Options: --extlinux FILE   operate on FILE instead of /boot/extlinux/extlinux.conf (fixture tests, no root needed)
#          --dry-run         show a unified diff, write nothing
#          --no-device-check do not require /dev/disk/by-partuuid/UUID to exist (default for --extlinux/--dry-run)
#
# Guarantees (checked again on the written file; on failure the previous file is put back):
#   * DEFAULT and TIMEOUT lines are never touched; the stock label is never changed except by `canary`.
#   * the new label copies LINUX / INITRD / FDT / APPEND of the DEFAULT label token for token and replaces only
#     root=; a canary token is NOT copied. The cmdline of arch-usb therefore differs from stock only in root=.
#   * the block is delimited by `# BEGIN xavier-arch-usb` / `# END xavier-arch-usb` (own markers: it coexists with
#     omarchy-jetson-boot's `# BEGIN omarchy-jetson` block, which ignores and preserves it).
#   * backups next to the file: .xavier-orig (first state ever seen, kept) and .xavier-prev-<UTC timestamp>.
#   * atomic write (temp file in the same directory, sync, mv). Nothing else on the system is written.
set -euo pipefail

PROG=apply_extlinux_label.sh
EXTLINUX=${EXTLINUX:-/boot/extlinux/extlinux.conf}
LABEL_NAME=arch-usb
MENU_LABEL='Arch Linux ARM (USB key, stock kernel)'
BEGIN_PREFIX='# BEGIN xavier-arch-usb'
BEGIN="$BEGIN_PREFIX (managed by apply_extlinux_label.sh; undo with: apply_extlinux_label.sh remove)"
END_PREFIX='# END xavier-arch-usb'
CANARY='xavier_canary=1'
MAX_LABELS=10   # L4TLauncher honours at most 10 LABEL entries (edk2-nvidia L4TLauncher.h, as quoted by omarchy-jetson-boot)

die() { echo "$PROG: $*" >&2; exit 1; }
say() { echo "$PROG: $*"; }

cmd=${1:-}
[[ -n $cmd ]] || { sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
shift
PARTUUID= DRY=0 DEVCHECK=1 REMOVE=0 CUSTOM=0
while (($#)); do
  case $1 in
    --partuuid) (($# >= 2)) || die "--partuuid needs a value"; PARTUUID=${2,,}; shift 2 ;;
    --extlinux) (($# >= 2)) || die "--extlinux needs a file"; EXTLINUX=$2; CUSTOM=1; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    --no-device-check) DEVCHECK=0; shift ;;
    --remove) REMOVE=1; shift ;;
    -h | --help) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done
((CUSTOM == 0 && DRY == 0)) || DEVCHECK=0

trim() { local s=$1; s=${s#"${s%%[![:space:]]*}"}; s=${s%"${s##*[![:space:]]}"}; printf '%s' "$s"; }

# --- parse -------------------------------------------------------------------------------------------
lines=() base_lines=() block_present=0
load() {
  [[ -f $EXTLINUX ]] || die "$EXTLINUX does not exist"
  mapfile -t lines <"$EXTLINUX"
  base_lines=() block_present=0
  local in=0 line
  for line in "${lines[@]}"; do
    if [[ $line == "$BEGIN_PREFIX"* ]]; then
      if ((in)); then die "$EXTLINUX: nested '$BEGIN_PREFIX' markers"; fi
      in=1; block_present=1; continue
    fi
    if [[ $line == "$END_PREFIX"* ]]; then
      if ((!in)); then die "$EXTLINUX: '$END_PREFIX' without a begin marker"; fi
      in=0; continue
    fi
    if ((!in)); then base_lines+=("$line"); fi
  done
  if ((in)); then die "$EXTLINUX: '$BEGIN_PREFIX' has no end marker (hand-edited?). Fix by hand."; fi
}

d_default= d_timeout= lab_names=() lab_linux=() lab_initrd=() lab_fdt=() lab_append=() lab_append_line=()
parse() { # of base_lines
  d_default= d_timeout= lab_names=() lab_linux=() lab_initrd=() lab_fdt=() lab_append=() lab_append_line=()
  local i=-1 n line rest
  for n in "${!base_lines[@]}"; do
    line=$(trim "${base_lines[n]%%#*}")
    [[ -n $line ]] || continue
    case $line in
      DEFAULT | DEFAULT\ *) d_default=$(trim "${line#DEFAULT}") ;;
      TIMEOUT | TIMEOUT\ *) d_timeout=$(trim "${line#TIMEOUT}") ;;
      LABEL\ *)
        i=$((i + 1)); lab_names[i]=$(trim "${line#LABEL}")
        lab_linux[i]= lab_initrd[i]= lab_fdt[i]= lab_append[i]= lab_append_line[i]=
        ;;
      LINUX\ *) if ((i >= 0)); then lab_linux[i]=$(trim "${line#LINUX}"); fi ;;
      INITRD\ *) if ((i >= 0)); then lab_initrd[i]=$(trim "${line#INITRD}"); fi ;;
      FDT\ *) if ((i >= 0)); then lab_fdt[i]=$(trim "${line#FDT}"); fi ;;
      APPEND\ *) if ((i >= 0)); then rest=$(trim "${line#APPEND}"); lab_append[i]=$rest; lab_append_line[i]=$n; fi ;;
    esac
  done
}

default_index() { # prints the index of the DEFAULT label or fails
  local i
  [[ -n $d_default ]] || die "$EXTLINUX has no DEFAULT line"
  for i in "${!lab_names[@]}"; do
    if [[ ${lab_names[i]} == "$d_default" ]]; then printf '%s' "$i"; return 0; fi
  done
  die "DEFAULT '$d_default' matches no LABEL in $EXTLINUX"
}

# stock append minus canary, with root= replaced
make_append() { # $1 stock append, $2 partuuid
  local tok out= seen=0
  for tok in $1; do   # intentional word splitting; no globbing of ${cbootargs} (no wildcard chars)
    [[ $tok != "$CANARY" ]] || continue
    if [[ $tok == root=* ]]; then
      if ((!seen)); then out+="${out:+ }root=PARTUUID=$2"; seen=1; fi
      continue
    fi
    out+="${out:+ }$tok"
  done
  ((seen)) || out+="${out:+ }root=PARTUUID=$2"
  printf '%s' "$out"
}

render_block() { # needs parse() done on base_lines
  local di stock_append
  [[ $PARTUUID =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] \
    || die "--partuuid must be a lowercase GUID (NVIDIA's initrd only accepts [0-9a-f] in root=PARTUUID=...): '$PARTUUID'"
  di=$(default_index)
  [[ ${lab_names[di]} != "$LABEL_NAME" ]] || die "DEFAULT is already $LABEL_NAME: refusing"
  [[ -n ${lab_linux[di]} ]] || die "the DEFAULT label '${lab_names[di]}' has no LINUX line"
  [[ -n ${lab_append[di]} ]] || die "the DEFAULT label '${lab_names[di]}' has no APPEND line"
  stock_append=${lab_append[di]}
  [[ $stock_append == *'${cbootargs}'* ]] || die "stock APPEND has no \${cbootargs}: unexpected layout, not guessing"
  printf '%s\n' "$BEGIN"
  printf 'LABEL %s\n' "$LABEL_NAME"
  printf '      MENU LABEL %s\n' "$MENU_LABEL"
  printf '      LINUX %s\n' "${lab_linux[di]}"
  [[ -z ${lab_fdt[di]} ]] || printf '      FDT %s\n' "${lab_fdt[di]}"
  [[ -z ${lab_initrd[di]} ]] || printf '      INITRD %s\n' "${lab_initrd[di]}"
  printf '      APPEND %s\n' "$(make_append "$stock_append" "$PARTUUID")"
  printf '%s\n' "$END_PREFIX"
}

# --- write -------------------------------------------------------------------------------------------
require_root() { ((CUSTOM || DRY || EUID == 0)) || die "run as root (sudo), or use --dry-run / --extlinux FILE"; }

# commit FILE_CONTENT_PATH: diff / backup / atomic replace / verify
commit() { # $1 temp file holding the new content, $2 verifier function name
  local new=$1 verifier=$2 ts bak tmp
  if cmp -s "$EXTLINUX" "$new"; then say "no change: $EXTLINUX already up to date"; return 0; fi
  if ((DRY)); then say "dry run, would change $EXTLINUX:"; diff -u "$EXTLINUX" "$new" || true; return 0; fi
  require_root
  ts=$(date -u +%Y%m%dT%H%M%SZ)
  [[ -e $EXTLINUX.xavier-orig ]] || cp -p -- "$EXTLINUX" "$EXTLINUX.xavier-orig"
  bak=$EXTLINUX.xavier-prev-$ts
  cp -p -- "$EXTLINUX" "$bak"
  tmp=$(mktemp "$EXTLINUX.tmp.XXXXXX")
  cat "$new" >"$tmp"
  chmod --reference="$EXTLINUX" "$tmp" 2>/dev/null || chmod 644 "$tmp"
  sync "$tmp" 2>/dev/null || sync
  mv -f -- "$tmp" "$EXTLINUX"
  sync
  if ! "$verifier"; then
    cp -p -- "$bak" "$EXTLINUX.restore.$$" && mv -f -- "$EXTLINUX.restore.$$" "$EXTLINUX" && sync
    die "verification of the written file FAILED; the previous content was restored (backup $bak)"
  fi
  say "wrote $EXTLINUX (backups: $EXTLINUX.xavier-orig = first state seen, $bak = before this change)"
}

# verification state captured before the change
pre_default= pre_timeout= pre_labels= pre_count=0
snapshot_pre() { load; parse; pre_default=$d_default; pre_timeout=$d_timeout; pre_labels=${lab_names[*]}; pre_count=${#lab_names[@]}; }

verify_add() {
  load; parse
  local fail=0 i found=-1 root_ok=0
  [[ $d_default == "$pre_default" ]] || { echo "FAIL DEFAULT changed ('$pre_default' -> '$d_default')"; fail=1; }
  [[ $d_timeout == "$pre_timeout" ]] || { echo "FAIL TIMEOUT changed ('$pre_timeout' -> '$d_timeout')"; fail=1; }
  ((${#lab_names[@]} == pre_count)) || { echo "FAIL base labels changed"; fail=1; }
  # parse the whole file (block included) the way L4TLauncher sees it
  local save=("${base_lines[@]}")
  base_lines=("${lines[@]}"); parse
  for i in "${!lab_names[@]}"; do [[ ${lab_names[i]} == "$LABEL_NAME" ]] && found=$i; done
  ((found >= 0)) || { echo "FAIL label $LABEL_NAME missing after write"; fail=1; }
  if ((found >= 0)); then
    [[ ${lab_append[found]} == *"root=PARTUUID=$PARTUUID"* ]] && root_ok=1
    ((root_ok)) || { echo "FAIL arch-usb APPEND has no root=PARTUUID=$PARTUUID"; fail=1; }
    [[ ${lab_append[found]} == *'${cbootargs}'* ]] || { echo "FAIL arch-usb APPEND lacks \${cbootargs}"; fail=1; }
    [[ ${lab_append[found]} != *"$CANARY"* ]] || { echo "FAIL arch-usb APPEND carries the canary"; fail=1; }
  fi
  ((${#lab_names[@]} <= MAX_LABELS)) || { echo "FAIL more than $MAX_LABELS labels: L4TLauncher ignores the rest"; fail=1; }
  base_lines=("${save[@]}"); parse
  return $fail
}

verify_remove() {
  load; parse
  [[ $d_default == "$pre_default" && $d_timeout == "$pre_timeout" ]] || { echo "FAIL DEFAULT/TIMEOUT changed"; return 1; }
  ((block_present == 0)) || { echo "FAIL block still present"; return 1; }
  return 0
}

verify_canary() {
  load; parse
  [[ $d_default == "$pre_default" && $d_timeout == "$pre_timeout" ]] || { echo "FAIL DEFAULT/TIMEOUT changed"; return 1; }
  [[ ${lab_names[*]} == "$pre_labels" ]] || { echo "FAIL labels changed"; return 1; }
  return 0
}

NEW=$(mktemp)
trap 'rm -f "$NEW"' EXIT

# --- commands ----------------------------------------------------------------------------------------
cmd_status() {
  load; parse
  local i
  echo "file:      $EXTLINUX"
  echo "DEFAULT:   $d_default"
  echo "TIMEOUT:   $d_timeout (x 0.1 s)"
  echo "labels:    ${lab_names[*]} (+ $LABEL_NAME block: $([[ $block_present = 1 ]] && echo present || echo absent))"
  for i in "${!lab_names[@]}"; do
    if [[ ${lab_append[i]} == *"$CANARY"* ]]; then echo "canary:    present on label ${lab_names[i]}"; fi
  done
  if ((block_present)); then
    echo "--- block"; local in=0 line
    for line in "${lines[@]}"; do
      [[ $line == "$BEGIN_PREFIX"* ]] && in=1
      ((!in)) || echo "$line"
      [[ $line == "$END_PREFIX"* ]] && in=0
    done
  fi
}

cmd_render() { load; parse; [[ -n $PARTUUID ]] || die "render needs --partuuid"; render_block; }

cmd_add() {
  [[ -n $PARTUUID ]] || die "add needs --partuuid UUID (lowercase; printed by prepare_usb.sh)"
  if ((DEVCHECK)) && [[ ! -e /dev/disk/by-partuuid/$PARTUUID ]]; then
    die "/dev/disk/by-partuuid/$PARTUUID does not exist: the key is not plugged in or has another PARTUUID (--no-device-check overrides)"
  fi
  snapshot_pre
  ((${#lab_names[@]} < MAX_LABELS)) || die "already $MAX_LABELS labels"
  local block content
  block=$(render_block)
  content=$(printf '%s\n' "${base_lines[@]}")   # command substitution drops trailing blank lines
  printf '%s\n\n%s\n' "$content" "$block" >"$NEW"
  commit "$NEW" verify_add
}

cmd_remove() {
  snapshot_pre
  if ((!block_present)); then say "no $LABEL_NAME block in $EXTLINUX: nothing to do"; return 0; fi
  ((${#lab_names[@]} >= 1)) || die "removing the block would leave no LABEL: refusing"
  local content
  content=$(printf '%s\n' "${base_lines[@]}")
  printf '%s\n' "$content" >"$NEW"
  commit "$NEW" verify_remove
}

cmd_canary() {
  snapshot_pre
  local di n line out base_i=0 in=0
  di=$(default_index)
  n=${lab_append_line[di]:-}
  [[ -n $n ]] || die "the DEFAULT label has no APPEND line"
  line=${base_lines[n]}
  if ((REMOVE)); then
    out=${line// $CANARY/}
  elif [[ " $line " == *" $CANARY "* ]]; then
    out=$line
  else
    out="$line $CANARY"
  fi
  # rebuild the full file: replace that one base line, keep a foreign/our block where it is
  : >"$NEW"
  for line in "${lines[@]}"; do
    if [[ $line == "$BEGIN_PREFIX"* ]]; then in=1; fi
    if ((in)); then
      printf '%s\n' "$line" >>"$NEW"
      if [[ $line == "$END_PREFIX"* ]]; then in=0; fi
      continue
    fi
    if ((base_i == n)); then printf '%s\n' "$out" >>"$NEW"; else printf '%s\n' "$line" >>"$NEW"; fi
    base_i=$((base_i + 1))
  done
  commit "$NEW" verify_canary
}

case $cmd in
  status) cmd_status ;;
  render) cmd_render ;;
  add) cmd_add ;;
  remove) cmd_remove ;;
  canary) cmd_canary ;;
  *) die "unknown command '$cmd' (status|render|add|remove|canary)" ;;
esac
