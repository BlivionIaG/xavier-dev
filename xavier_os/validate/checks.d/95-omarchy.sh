# shellcheck shell=bash
# 95-omarchy.sh - OMA group: the Omarchy desktop on top of the base (omarchy-desktop package, report 10, packages/omarchy-desktop/README.md).
# Every check SKIPs while Omarchy is not installed (no /etc/omarchy-edition): the base checks above stand on their own.

_oma_installed() { have_path /etc/omarchy-edition || { na "Omarchy is not installed (no /etc/omarchy-edition)"; return 1; }; }
# _pkgver NAME: version of an installed package from the cached `pacman -Q`
_pkgver() { local l; _pkg_list l || return 1; printf '%s\n' "$l" | awk -v p="$1" '$1==p{print $2; exit}'; }
# _runas_user CMD...: run as the login user with a user-manager environment
_runas_user() {
  local u uid
  u=$(bl identity.user) uid=$(bl identity.uid)
  runuser -u "$u" -- env "HOME=/home/$u" "XDG_RUNTIME_DIR=/run/user/$uid" "$@"
}

chk_OMA_01() {
  local o v ed
  _oma_installed || return 0
  ed=$(rv /etc/omarchy-edition)
  [[ $ed == "$(bl omarchy.edition)" ]] && ok "edition $ed" || bad "edition '$ed' != $(bl omarchy.edition)"
  v=$(_pkgver omarchy-desktop) || return 0
  [[ -n $v ]] && ok "omarchy-desktop $v installed" || bad "package omarchy-desktop not installed"
  XV_ERR=0 xrun o omarchy-version
  case $? in
    127) bad "omarchy-version not found" ;;
    0) [[ -n $o ]] && ok "omarchy-version: $o" || bad "omarchy-version printed nothing" ;;
    *) bad "omarchy-version failed: $o" ;;
  esac
}

chk_OMA_02() {
  local v min
  _oma_installed || return 0
  min=$(blr omarchy.min_hyprland) || return 0
  v=$(_pkgver hyprland) || return 0
  [[ -n $v ]] || { bad "hyprland not installed"; return 0; }
  v=${v%%-*}; v=${v#*:}
  [[ $(printf '%s\n%s\n' "$min" "$v" | sort -V | head -n1) == "$min" ]] && ok "hyprland $v >= $min" || bad "hyprland $v < $min (0.56.x does not classify the tegra DRM driver as software rendering)"
}

chk_OMA_03() {
  local o
  _oma_installed || return 0
  need_root || return 0
  XV_TIMEOUT=60 xrun o _runas_user Hyprland --verify-config
  case $? in
    0) ok "Hyprland --verify-config ok" ;;
    127) na "Hyprland not installed" ;;
    *) bad "Hyprland --verify-config failed: $(printf '%s' "$o" | tail -3 | tr '\n' ' ')" ;;
  esac
}

chk_OMA_04() {
  local l p u o missing='' off='' units
  _oma_installed || return 0
  _pkg_list l || return 0
  for p in $(blr omarchy.packages); do printf '%s\n' "$l" | awk -v p="$p" '$1==p{f=1} END{exit !f}' || missing+="$p "; done
  [[ -z $missing ]] && ok "required Omarchy packages installed" || bad "missing packages: $missing"
  units=$(blr omarchy.units_enabled) || return 0
  for u in $units; do
    XV_ERR=0 xrun o systemctl is-enabled "$u"
    (($? == 127)) && { na "systemctl not available"; return 0; }
    [[ $o == enabled* ]] || off+="$u($o) "
  done
  [[ -z $off ]] && ok "required units enabled" || bad "units not enabled: $off"
}

chk_OMA_05() {
  _oma_installed || return 0
  [[ -x $R/usr/bin/omarchy-remote-vnc ]] && ok "omarchy-remote-vnc executable" || bad "/usr/bin/omarchy-remote-vnc missing or not executable"
  have_path /usr/lib/systemd/user/omarchy-remote-vnc.service && ok "omarchy-remote-vnc.service user unit" || bad "/usr/lib/systemd/user/omarchy-remote-vnc.service missing"
  local l
  _pkg_list l && { printf '%s\n' "$l" | awk '$1=="wayvnc"{f=1} END{exit !f}' && ok "wayvnc installed" || bad "wayvnc not installed"; }
}

chk_OMA_06() {
  local o
  _oma_installed || return 0
  need_root || return 0
  [[ -d $R/run/user/$(bl identity.uid) ]] || { na "no user manager running for $(bl identity.user) (not logged in)"; return 0; }
  XV_ERR=0 xrun o _runas_user systemctl --user --failed --no-legend --plain
  (($? == 127)) && { na "runuser not available"; return 0; }
  [[ -z $o ]] && ok "no failed user units" || bad "failed user units: $(printf '%s' "$o" | awk '{print $1}' | tr '\n' ' ')"
}

chk_OMA_07() {
  local t home miss=
  _oma_installed || return 0
  home=/home/$(bl identity.user)
  for t in $(bl omarchy.toggles); do have_path "$home/.local/state/omarchy/toggles/$t" || miss+="$t "; done
  [[ -z $miss ]] && ok "Jetson software-rendering toggles set" || bad "toggles missing: $miss(patch 0007 sets them at install time)"
}

chk_OMA_08() {
  local order r i=0 pos_o=0 pos_arm=0
  _oma_installed || return 0
  order=$(awk '/^\[/{gsub(/[][]/,""); if ($0 != "options") printf "%s ", $0}' "$R/etc/pacman.conf" 2>/dev/null)
  [[ $order == *xavier-os* ]] || bad "no [xavier-os] repository"
  for r in $order; do
    i=$((i + 1))
    case $r in
      core | extra | alarm | aur) pos_arm=$i ;;
      omarchy) pos_o=$i ;;
    esac
  done
  ((pos_arm > 0)) || bad "no Arch Linux ARM repository (core/extra/alarm/aur) in pacman.conf"
  [[ ${order%% *} == core || ${order%% *} == alarm ]] || bad "first repository is '${order%% *}', expected an Arch Linux ARM one (patch 0009)"
  ((pos_o == 0 || pos_o > pos_arm)) || bad "[omarchy] comes before an Arch Linux ARM repository (patch 0009: Omarchy last)"
  settle "repository order: $order"
}
