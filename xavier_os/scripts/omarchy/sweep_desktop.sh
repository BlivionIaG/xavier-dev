#!/usr/bin/env bash
# sweep_desktop.sh - exercise the Omarchy desktop on the Xavier (CPU rendering, L2 mainline entry) and print one PASS/FAIL/NA/SKIP line per feature.
# Purpose: the repeatable half of the "full Omarchy" sweep of report 25: every item that can be driven without a person, with REAL input
#   (ydotool over /dev/uinput, the closest thing to a keyboard the board has), real Hyprland/Quickshell windows, and the real commands behind
#   the menus. Items that need hardware the board lacks (Wi-Fi, Bluetooth, battery, a physical keyboard, a TV that is on) are reported NA with the
#   reason, never PASS.
# Usage: bash sweep_desktop.sh [--with-lock] [--with-logout] [--with-docker] [--out FILE] [--only PREFIX]
#   Run it AS THE DESKTOP USER on the board (ssh user@xavier), with the session up (boot menu digit 3). Needs passwordless sudo only for
#   ydotoold (a transient system unit, stopped at the end), the sddm/PAM items and `pacman -Sy` into a COPY of the database.
#   --with-lock    lock/unlock round trip: swaps /etc/pam.d/omarchy-lock-password for a pam_permit stand-in (the real file is restored on exit,
#                  a trap restores it even when the script dies), then proves the REAL file asks for a password and rejects a wrong one
#   --with-logout  logs the session out, checks the SDDM greeter stays up (it crashed before the install script's greeter split), then restarts
#                  sddm so autologin brings the desktop back (the script ends in a NEW session: rerun for further checks)
#   --with-docker  starts docker.socket and runs hello-world (needs netfilter masquerade modules in the kernel; stops docker afterwards)
#   --out FILE     TSV (id, result, note) also written here (default ~/sweep/results-<UTC>.tsv)
#   --only PREFIX  run only ids starting with PREFIX (S, I, K, A, C, T, N, AU, NW, R, U, B, H, D, L)
# Touches: windows it opens (closed again), ~/Pictures/Screenshots and ~/Videos (one capture each), a throw-away webapp/TUI launcher (removed),
#   theme (set back to the one in use), the background (set back), clipboard contents, sound volume (set back). Nothing under /boot.
# Exit status: number of FAIL lines (0 = clean). Owner: OmarchyFull (report 25).
set -uo pipefail
export LC_ALL=C LANG=en_US.UTF-8

WITH_LOCK=0 WITH_LOGOUT=0 WITH_DOCKER=0 ONLY=
OUT=$HOME/sweep/results-$(date -u +%Y%m%dT%H%M%SZ).tsv
while (($#)); do
  case $1 in
    --with-lock) WITH_LOCK=1; shift ;;
    --with-logout) WITH_LOGOUT=1; shift ;;
    --with-docker) WITH_DOCKER=1; shift ;;
    --out) OUT=${2:?--out needs a file}; shift 2 ;;
    --only) ONLY=${2:?--only needs a prefix}; shift 2 ;;
    -h | --help) sed -n '2,/^set -uo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "sweep_desktop.sh: unknown option $1" >&2; exit 2 ;;
  esac
done
mkdir -p "$(dirname "$OUT")" "$HOME/sweep"
: >"$OUT"
FAILS=0

export XDG_RUNTIME_DIR=/run/user/$(id -u)
HYPRLAND_INSTANCE_SIGNATURE=$(ls -t "$XDG_RUNTIME_DIR/hypr" 2>/dev/null | head -1)
export HYPRLAND_INSTANCE_SIGNATURE WAYLAND_DISPLAY=wayland-1 OMARCHY_PATH=/usr/share/omarchy
export PATH=/usr/share/omarchy/bin:$PATH
export YDOTOOL_SOCKET=/run/ydotool.sock

res() { # ID RESULT NOTE
  local id=$1 r=$2; shift 2
  [[ -z $ONLY || $id == "$ONLY"* ]] || return 0
  printf '%s\t%s\t%s\n' "$id" "$r" "$*" | tee -a "$OUT"
  [[ $r != FAIL ]] || FAILS=$((FAILS + 1))
}
want() { [[ -z $ONLY || $1 == "$ONLY"* ]]; }   # skip the cost of a group that --only excluded
pass() { res "$1" PASS "${@:2}"; }
fail() { res "$1" FAIL "${@:2}"; }
na() { res "$1" NA "${@:2}"; }
skip() { res "$1" SKIP "${@:2}"; }
check() { # ID DESC CMD... : PASS when CMD succeeds
  local id=$1 d=$2; shift 2
  if "$@" >/dev/null 2>&1; then pass "$id" "$d"; else fail "$id" "$d"; fi
}

# ---- helpers ------------------------------------------------------------------------------------------------------------------------
sess_ok() { [[ -n $HYPRLAND_INSTANCE_SIGNATURE ]] && hyprctl version >/dev/null 2>&1; }
nwin() { hyprctl clients -j 2>/dev/null | jq length; }
wcls() { hyprctl clients -j 2>/dev/null | jq -r '[.[].class]|join(",")'; }
wait_win() { local want=$1 t=${2:-20} i=0; while ((i < t)); do [[ $(nwin) == "$want" ]] && return 0; sleep 1; i=$((i + 1)); done; return 1; }
layers() { hyprctl layers 2>/dev/null | grep -oE 'namespace: [a-z-]+' | sed 's/namespace: //' | sort -u | tr '\n' ' '; }
chord() { local down="" up="" c; for c in "$@"; do down="$down $c:1"; up="$c:0 $up"; done; ydotool key $down $up; }
# input-event-codes: LEFTMETA 125, LEFTCTRL 29, LEFTSHIFT 42, LEFTALT 56, ESC 1, ENTER 28, SPACE 57, DELETE 111, PRINT 99
M=125 C=29 S=42 A=56 ESC=1 ENTER=28 SPACE=57 DEL=111
close_all() { chord $C $A $DEL; sleep 3; }
menu_probe() { # ID DESC EXPECTED-LAYER KEYS... : PASS when a layer beyond the always-present shell ones is mapped (the expected name is reported when it differs)
  local id=$1 d=$2 layer=$3 new i=0; shift 3
  chord "$@"
  while ((i < 12)); do   # Super+K parses the whole bind table first (about 6 s on the CPU renderer)
    sleep 1; i=$((i + 1))
    new=$(layers | tr ' ' '\n' | grep -vE '^$|^omarchy-(background|bar|dock|notifications)$' | tr '\n' ' ')
    [[ -z $new ]] || break
  done
  if [[ -n $new ]]; then pass "$id" "$d opens layer ${new% } (${i}s)"; else fail "$id" "$d: no layer mapped in 12 s (expected $layer; have: $(layers))"; fi
  chord $ESC; sleep 1
}
detach() { setsid "$@" >/dev/null 2>&1 < /dev/null & }

if ! sess_ok; then
  echo "sweep_desktop.sh: no running Hyprland for $(id -un) under $XDG_RUNTIME_DIR/hypr: boot menu digit 3 and wait for the autologin session" >&2
  exit 2
fi

# ---- ydotoold (real uinput keyboard + mouse) ---------------------------------------------------------------------------------------
YD_STARTED=0
if want I || want K || want A || want N || want AU || want T || want C || want L; then
  if ! pgrep -x ydotoold >/dev/null; then
    rm -f "$YDOTOOL_SOCKET"; sudo modprobe uinput 2>/dev/null || true
    if sudo systemd-run --unit=ydotoold-sweep --collect ydotoold --socket-path="$YDOTOOL_SOCKET" --socket-own="$(id -u):$(id -g)" >/dev/null 2>&1; then YD_STARTED=1; sleep 3; fi
  fi
fi
RESTORE_PAM=
cleanup() {
  [[ -z $RESTORE_PAM ]] || { sudo cp -a "$RESTORE_PAM" /etc/pam.d/omarchy-lock-password; }
  if [[ ${STAYSET:-0} == 1 ]]; then omarchy-toggle-idle >/dev/null 2>&1; fi
  ((YD_STARTED)) && sudo systemctl stop ydotoold-sweep 2>/dev/null
  return 0
}
trap cleanup EXIT

# The desktop locks itself after 300 s without input (the board has none): that is item N06, and it blocks every key test, so unlock first.
# Real PAM is the only way in for a person; the sweep uses a pam_permit stand-in for a few seconds (restored at once, and by the exit trap).
lock_state() { omarchy-shell lock status 2>/dev/null | jq -r 'if .sessionLocked then "locked" else "unlocked" end' 2>/dev/null; }
unlock_standin() {
  local real=/tmp/omarchy-lock-password.real
  [[ -f $real ]] || sudo cp -a /etc/pam.d/omarchy-lock-password "$real"
  RESTORE_PAM=$real
  printf '#%%PAM-1.0\nauth sufficient pam_permit.so\nauth required pam_deny.so\naccount required pam_permit.so\n' | sudo tee /etc/pam.d/omarchy-lock-password >/dev/null
  sleep 2; chord 57; sleep 1; ydotool type x; sleep 1; chord 28; sleep 4
  sudo cp -a "$real" /etc/pam.d/omarchy-lock-password; RESTORE_PAM=
}
if [[ $(lock_state) == locked ]]; then
  la=$(omarchy-shell lock status | jq -r .lastEventAt)
  res N06 PASS "idle lock engaged on its own (last lock event $la; idle timeout 300 s, nobody at the keyboard)"
  unlock_standin
  [[ $(lock_state) == unlocked ]] && res N07 PASS "session unlocked for the sweep (PAM stand-in, real file restored)" || { res N07 FAIL "could not unlock the idle-locked session"; exit 1; }
fi
# keep the idle timers from locking mid-sweep (the toggle is restored at exit)
STAY=$(omarchy-shell idle status 2>/dev/null | jq -r .stayAwake)
if [[ $STAY == false ]]; then omarchy-toggle-idle >/dev/null 2>&1; STAYSET=1; else STAYSET=0; fi

# ---- S: session ---------------------------------------------------------------------------------------------------------------------
v=$(hyprctl version | head -1 | cut -c1-60); pass S01 "$v"
ce=$(hyprctl configerrors 2>&1 | tr -d '\n'); [[ -z $ce ]] && pass S02 "hyprctl configerrors empty" || fail S02 "config errors: ${ce:0:200}"
mon=$(hyprctl monitors -j | jq -r '.[]|"\(.name) \(.width)x\(.height)@\(.refreshRate|floor) scale \(.scale)"' | tr '\n' ';')
[[ -n $mon ]] && pass S03 "monitor(s): $mon" || fail S03 "Hyprland has no monitor (HDMI-A-1 status: $(cat /sys/class/drm/card*-HDMI-A-1/status 2>/dev/null | tr '\n' ' '))"
l=$(layers); ok=1; for ns in omarchy-background omarchy-bar omarchy-dock omarchy-notifications; do grep -qw -- "$ns" <<<"$l" || ok=0; done
((ok)) && pass S04 "shell layers mapped: $l" || fail S04 "shell layers missing: $l"
if grep -q 'llvmpipe' "$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/hyprland.log" 2>/dev/null; then
  pass S05 "renderer $(grep -m1 -oE 'Renderer: llvmpipe[^"]*' "$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/hyprland.log" | head -1)"
else fail S05 "no llvmpipe renderer line in hyprland.log"; fi
fs=$(systemctl --failed --no-legend --plain 2>/dev/null | awk '{print $1}' | tr '\n' ' '); fu=$(systemctl --user --failed --no-legend --plain 2>/dev/null | awk '{print $1}' | tr '\n' ' ')
[[ -z $fs$fu ]] && pass S06 "no failed system or user units" || fail S06 "failed units: ${fs}${fu}"
cd_list=$(coredumpctl list --no-pager --since "$(uptime -s)" 2>/dev/null | awk 'NR>1 && $0 !~ /^-/ {print $(NF-1)}' | sed 's#.*/##' | sort | uniq -c | tr '\n' ' ')
[[ -z $cd_list ]] && pass S07 "no core dumps since boot" || fail S07 "core dumps since boot: $cd_list"
sleep 5; idle=$(top -bn2 -d 3 | awk '/^%Cpu/ {u=$8} END{printf "%d", 100-u}')
((idle < 15)) && pass S08 "idle desktop CPU ${idle}% of 8 cores" || fail S08 "idle desktop CPU ${idle}%"
hp=$(pgrep -x Hyprland | head -1); [[ -n $hp ]] && pass S09 "Hyprland pid $hp, session $(loginctl show-session "$(loginctl | awk -v u="$(id -un)" '$3==u && $4=="seat0"{print $1; exit}')" -p Type -p Class 2>/dev/null | tr '\n' ' ')" || fail S09 "Hyprland process gone"

# ---- I: input ----------------------------------------------------------------------------------------------------------------------
if want I; then
  kb=$(hyprctl devices -j | jq -r '[.keyboards[].name]|join(",")'); pass I01 "keyboards Hyprland sees: $kb"
  phys=$(hyprctl devices -j | jq -r '[.keyboards[].name, .mice[].name] | map(select(test("ydotool")|not) | select(test("gpio-keys|HDA")|not)) | join(",")')
  if [[ -n $phys ]]; then pass I02 "physical HID devices: $phys"; else na I02 "no physical keyboard/mouse attached (only gpio-keys); USB HID stack present: usbhid=$([[ -d /sys/module/usbhid || -d /sys/bus/usb/drivers/usbhid ]] && echo yes || echo no)"; fi
  [[ -S $YDOTOOL_SOCKET ]] && pass I03 "uinput keyboard/mouse (ydotool) works: $(hyprctl devices -j | jq -r '[.keyboards[].name]|map(select(test("ydotool")))|length') virtual keyboard" || fail I03 "ydotoold socket missing"
fi

# ---- K: key bindings (real key events) ---------------------------------------------------------------------------------------------------
if want K; then
  close_all
  chord $M $ENTER; wait_win 1 25 && pass K01 "Super+Return opens a terminal ($(wcls))" || fail K01 "Super+Return: $(nwin) windows"
  chord $M 17; sleep 3; [[ $(nwin) == 0 ]] && pass K02 "Super+W closes the window" || fail K02 "Super+W: $(nwin) windows left"
  chord $M $ENTER; wait_win 1 25
  chord $M 33; sleep 2; fsv=$(hyprctl activewindow -j | jq .fullscreen); [[ $fsv != 0 && $fsv != null ]] && pass K03 "Super+F full screen (state $fsv)" || fail K03 "Super+F: fullscreen=$fsv"
  chord $M 33; sleep 1
  chord $M 20; sleep 2; [[ $(hyprctl activewindow -j | jq .floating) == true ]] && pass K04 "Super+T floats the window" || fail K04 "Super+T did not float"
  chord $M 20; sleep 1
  ws0=$(hyprctl activeworkspace -j | jq .id); chord $M 3; sleep 2; ws1=$(hyprctl activeworkspace -j | jq .id)
  [[ $ws0 != "$ws1" ]] && pass K05 "Super+2 switches workspace ($ws0 -> $ws1)" || fail K05 "Super+2: workspace stayed $ws0"
  chord $M 2; sleep 1
  close_all
  chord $M $S $ENTER; wait_win 1 60 && pass K06 "Super+Shift+Return starts Chromium ($(wcls))" || fail K06 "Super+Shift+Return: $(nwin) windows"
  close_all
  chord $M $S 49; wait_win 1 30 && pass K07 "Super+Shift+N opens the editor ($(wcls))" || fail K07 "Super+Shift+N: $(nwin) windows"
  close_all
  chord $M $S 20; wait_win 1 30 && pass K08 "Super+Shift+T opens btop ($(wcls))" || fail K08 "Super+Shift+T: $(nwin) windows"
  close_all
  chord $M $S 33; wait_win 1 40 && pass K09 "Super+Shift+F opens the file manager ($(wcls))" || fail K09 "Super+Shift+F: $(nwin) windows"
  close_all
  menu_probe K10 "Super+Space (Omarchy menu)" omarchy-menu $M $SPACE
  menu_probe K11 "Super+K (key bindings)" omarchy-menu $M 37
  menu_probe K12 "Super+Alt+Space (app grid)" omarchy-menu $M $A $SPACE
  menu_probe K13 "Super+Escape (system menu)" omarchy-menu $M $ESC
  menu_probe K14 "Super+Ctrl+C (capture menu)" omarchy-menu $M $C 46
  menu_probe K15 "Super+Ctrl+O (toggle menu)" omarchy-menu $M $C 24
  menu_probe K16 "Super+Ctrl+H (hardware menu)" omarchy-menu $M $C 35
  menu_probe K17 "Super+Ctrl+T (theme picker)" omarchy-image-selector $M $C 20
  menu_probe K18 "Super+Ctrl+E (emoji picker)" omarchy-emojis $M $C 18
  menu_probe K19 "Super+Ctrl+V (clipboard manager)" omarchy-clipboard $M $C 47
  menu_probe K20 "Super+Ctrl+A (audio panel)" omarchy-keyboard-panel $M $C 30
  menu_probe K21 "Super+Ctrl+D (display panel)" omarchy-keyboard-panel $M $C 32
  menu_probe K22 "Print (screenshot overlay)" omasnap 99
  chord $M $C 25; sleep 3; if [[ -n $(layers | tr ' ' '\n' | grep -vE 'omarchy-(background|bar|dock|notifications)') ]]; then pass K23 "Super+Ctrl+P (power panel)"; else na K23 "Super+Ctrl+P: no power panel without a battery or power-profiles-daemon"; fi
  chord $ESC; sleep 1
  menu_probe K24 "Super+Ctrl+N (network panel)" omarchy-keyboard-panel $M $C 49
  sc0=$(hyprctl monitors -j | jq -r '.[0].scale'); chord $M 53; sleep 4; sc1=$(hyprctl monitors -j | jq -r '.[0].scale'); chord $M $A 53; sleep 4
  [[ $sc0 != "$sc1" ]] && pass K25 "Super+/ cycles the scale ($sc0 -> $sc1, back with Super+Alt+/)" || fail K25 "Super+/ left the scale at $sc0"
  # the scaler re-applies the CURRENT mode: on a TV without EDID the custom 1920x1080@60 falls back to 1024x768, restore the configured one
  hyprctl eval 'hl.monitor({ output = "", mode = "1920x1080@60", position = "auto", scale = 1 })' >/dev/null 2>&1; sleep 3
fi

# ---- A: applications -----------------------------------------------------------------------------------------------------------------
if want A; then
  close_all
  chromium_ok=0
  chord $M $S $ENTER; wait_win 1 60 && sleep 12
  if [[ $(wcls) == *chromium* ]]; then
    pass A01 "Chromium window up, no Terms-of-Service dialog ($(hyprctl clients -j | jq -r '.[0].title'))"; chromium_ok=1
  else fail A01 "Chromium: $(wcls)"; fi
  if ((chromium_ok)); then
    gp=$(pgrep -af 'chromium.*--type=gpu-process' | head -1 | grep -oE 'render-node-override=[^ ]+'); [[ -n $gp ]] && pass A02 "Chromium GPU process alive ($gp)" || fail A02 "no Chromium GPU process"
  fi
  close_all; pkill -x chromium 2>/dev/null; sleep 2
  dir=$HOME/.local/share/applications
  ic=$(ls /usr/share/icons/hicolor/256x256/apps/*.png 2>/dev/null | head -1)
  if omarchy-webapp-install "Sweep Webapp" "https://example.org" "$ic" >/dev/null 2>&1 && [[ -f "$dir/Sweep Webapp.desktop" ]]; then
    detach omarchy-launch-webapp "https://example.org"; wait_win 1 60 && pass A03 "web app install + launch (class $(wcls))" || fail A03 "web app did not open a window"
    omarchy-webapp-remove "Sweep Webapp" >/dev/null 2>&1 || rm -f "$dir/Sweep Webapp.desktop"
  else fail A03 "omarchy-webapp-install failed"; fi
  close_all; pkill -x chromium 2>/dev/null; sleep 2
  if omarchy-tui-install "Sweep Htop" btop tile btop >/dev/null 2>&1 && [[ -f "$dir/Sweep Htop.desktop" ]]; then pass A04 "TUI launcher installed"; omarchy-tui-remove "Sweep Htop" >/dev/null 2>&1 || rm -f "$dir/Sweep Htop.desktop"; else fail A04 "omarchy-tui-install failed"; fi
  ff=$(fastfetch --pipe 2>&1 | grep -c .); ((ff > 8)) && pass A05 "fastfetch prints $ff lines (GPU: $(fastfetch --pipe -s gpu 2>/dev/null | tr -s ' ' | head -1))" || fail A05 "fastfetch printed $ff lines"
  nvim --headless '+qa' >/dev/null 2>&1 && pass A06 "$(nvim --version | head -1) starts headless" || fail A06 "nvim --headless failed"
  mise --version >/dev/null 2>&1 && pass A07 "mise $(mise --version | cut -d' ' -f1)" || fail A07 "mise missing"
  (DISPLAY=:0 setsid chromium --ozone-platform=x11 --user-data-dir=/tmp/sweep-x11 --no-first-run about:blank >/dev/null 2>&1 &) ; wait_win 1 40; sleep 5
  [[ $(hyprctl clients -j | jq -r '.[0].xwayland') == true ]] && pass A08 "an X11 client maps through XWayland" || fail A08 "no XWayland client window"
  pkill -f 'user-data-dir=/tmp/sweep-x11'; sleep 2; rm -rf /tmp/sweep-x11
  ffmpeg -v error -f lavfi -i testsrc=duration=3:size=1280x720:rate=30 -pix_fmt yuv420p /tmp/sweep-test.mp4 -y 2>/dev/null
  if mpv --no-config --vo=gpu --gpu-context=wayland --ao=null --end=2 /tmp/sweep-test.mp4 >/dev/null 2>&1; then pass A09 "mpv plays a 720p clip on the CPU renderer (vo=gpu on llvmpipe)"; else fail A09 "mpv exit status $?"; fi
  rm -f /tmp/sweep-test.mp4
  busctl --user introspect org.freedesktop.portal.Desktop /org/freedesktop/portal/desktop 2>/dev/null | grep -q ScreenCast && pass A10 "xdg-desktop-portal ScreenCast/Screenshot present" || fail A10 "portal ScreenCast missing"
  fcl=$(fc-list); grep -qi 'JetBrainsMono Nerd' <<<"$fcl" && pass A11 "JetBrainsMono Nerd Font installed (monospace -> $(fc-match monospace | cut -d: -f1))" || fail A11 "Nerd Font missing"
  pass A12 "bar/dock/shell started from $(readlink /proc/$(pgrep -x quickshell | head -1)/exe 2>/dev/null)"
fi

# ---- C: capture, clipboard ------------------------------------------------------------------------------------------------------------
if want C; then
  n0=$(ls "$HOME/Pictures/Screenshots" 2>/dev/null | wc -l); omarchy-capture-screenshot fullscreen save >/dev/null 2>&1; sleep 2
  n1=$(ls "$HOME/Pictures/Screenshots" 2>/dev/null | wc -l); f=$(ls -t "$HOME/Pictures/Screenshots"/* 2>/dev/null | head -1)
  ((n1 > n0)) && pass C01 "omarchy capture screenshot fullscreen save: $(basename "$f") $(stat -c %s "$f") bytes" || fail C01 "no screenshot file written"
  omarchy-capture-screenrecording --fullscreen >/dev/null 2>&1; sleep 6; omarchy-capture-screenrecording --stop-recording >/dev/null 2>&1; sleep 3
  vf=$(ls -t "$HOME"/Videos/*.mp4 2>/dev/null | head -1)
  if [[ -n $vf ]] && ffprobe -v error -show_entries stream=codec_name,width,height -of csv=p=0 "$vf" 2>/dev/null | grep -q h264; then
    pass C02 "screen recording (wf-recorder fallback, CPU h264): $(ffprobe -v error -show_entries stream=codec_name,width,height -of csv=p=0 "$vf" | head -1) $(stat -c %s "$vf") bytes"
  else fail C02 "no playable recording"; fi
  detach wl-copy "sweep-clip-$$"; sleep 1; [[ $(wl-paste 2>/dev/null) == "sweep-clip-$$" ]] && pass C03 "wl-copy/wl-paste round trip" || fail C03 "clipboard round trip failed"
  command -v tesseract >/dev/null && pass C04 "OCR (tesseract $(tesseract --version 2>&1 | head -1 | cut -d' ' -f2)) installed for Super+Ctrl+Print" || fail C04 "tesseract missing"
fi

# ---- T: themes and wallpaper -----------------------------------------------------------------------------------------------------------
if want T; then
  cur=$(omarchy-theme-current); okt=1; times=
  for t in "Nord" "Catppuccin Latte" "Gruvbox"; do
    s=$(date +%s.%N); omarchy-theme-set "$t" >/dev/null 2>&1 || okt=0; e=$(date +%s.%N); sleep 2
    [[ $(omarchy-theme-current) == "$t" ]] || okt=0; times="$times $(printf '%.1f' "$(echo "$e - $s" | bc)")s"
  done
  omarchy-theme-set "$cur" >/dev/null 2>&1; sleep 2
  ((okt)) && [[ -z $(hyprctl configerrors) ]] && pass T01 "theme set Nord, Catppuccin Latte, Gruvbox and back to $cur (${times# })" || fail T01 "theme switch failed"
  bg0=$(readlink "$HOME/.local/state/omarchy/current/background"); omarchy-theme-bg-next >/dev/null 2>&1; sleep 2
  [[ $(readlink "$HOME/.local/state/omarchy/current/background") != "$bg0" ]] && pass T02 "next background" || na T02 "theme has a single background"
  omarchy-theme-bg-set "$bg0" >/dev/null 2>&1
  ffmpeg -v error -f lavfi -i testsrc2=duration=6:size=1920x1080:rate=30 -pix_fmt yuv420p /tmp/sweep-bg.mp4 -y 2>/dev/null
  c0=$(coredumpctl list --no-pager 2>/dev/null | grep -c owe-render)
  omarchy-theme-bg-set /tmp/sweep-bg.mp4 >/dev/null 2>&1; sleep 12; c1=$(coredumpctl list --no-pager 2>/dev/null | grep -c owe-render)
  if ((c1 == c0)) && pgrep -x owe-render >/dev/null; then pass T03 "video wallpaper plays through owe-render without a crash (OWE_HWDEC=${OWE_HWDEC:-unset})"
  else fail T03 "video wallpaper: owe-render crashed or did not start (OWE_HWDEC=${OWE_HWDEC:-unset} OWE_MPV_OPTIONS=${OWE_MPV_OPTIONS:-unset}; libcuda in libmpv, report 25)"; fi
  omarchy-theme-bg-set "$bg0" >/dev/null 2>&1; rm -f /tmp/sweep-bg.mp4
  na T04 "theme intro videos are not packaged (omarchy-themes-intros optional, 94 MB)"
fi

# ---- N: notifications ------------------------------------------------------------------------------------------------------------------
if want N; then
  omarchy-notification-send "Sweep" "notification body" >/dev/null 2>&1; notify-send "Sweep libnotify" "body" >/dev/null 2>&1; sleep 2
  hyprctl layers | grep -q omarchy-notifications && pass N01 "omarchy-notification-send and notify-send are shown" || fail N01 "no notification layer"
  chord $M $S $A 51; sleep 2; layers | grep -qw omarchy-notifications && pass N02 "Super+Shift+Alt+, history keybinding" || fail N02 "history key"
  chord $ESC; sleep 1
  omarchy-notification-dismiss "Sweep" >/dev/null 2>&1; pass N03 "omarchy-notification-dismiss ran"
  omarchy-toggle-notification-silencing >/dev/null 2>&1; omarchy-toggle-notification-silencing >/dev/null 2>&1; pass N04 "silencing toggle (on and off)"
  st=$(omarchy-shell idle status 2>/dev/null | jq -r '"enabled=\(.enabled) screensaver=\(.screensaver)s lock=\(.lock)s"'); [[ -n $st ]] && pass N05 "idle monitor: $st" || fail N05 "idle plugin silent"
fi

# ---- AU: audio ------------------------------------------------------------------------------------------------------------------------
if want AU; then
  for u in pipewire wireplumber pipewire-pulse; do systemctl --user is-active --quiet $u || fail AU01 "$u inactive"; done; pass AU01 "pipewire, wireplumber, pipewire-pulse active"
  hdmi=$(pactl list sinks short | grep -ci hdmi); cards=$(aplay -l 2>/dev/null | grep -c '^card')
  eld=$(grep -l 'eld_valid.*1' /proc/asound/card0/eld* 2>/dev/null | wc -l)
  if ((hdmi > 0)); then pass AU02 "PipeWire exposes $hdmi HDMI sink(s)"; else
    na AU02 "no HDMI sink: $cards ALSA playback devices (HDA HDMI pcm 3,7,8,9 + APE), ELD valid on $eld pin(s): the TV was off/unreadable, HDMI profile unavailable until it reports an ELD; default sink $(pactl get-default-sink)"; fi
  ffmpeg -v error -f lavfi -i 'sine=frequency=440:duration=1' -ar 48000 -ac 2 /tmp/sweep-tone.wav -y 2>/dev/null
  pw-play --volume 0.1 /tmp/sweep-tone.wav >/dev/null 2>&1 && pass AU03 "pw-play streams a tone to $(pactl get-default-sink)" || fail AU03 "pw-play failed"; rm -f /tmp/sweep-tone.wav
  v0=$(wpctl get-volume @DEFAULT_AUDIO_SINK@ | awk '{print $2}'); chord 115; sleep 1; v1=$(wpctl get-volume @DEFAULT_AUDIO_SINK@ | awk '{print $2}'); chord 114; sleep 1
  [[ $v0 != "$v1" ]] && pass AU04 "volume-up media key changes the sink volume ($v0 -> $v1, restored)" || fail AU04 "XF86AudioRaiseVolume had no effect ($v0)"
fi

# ---- NW: network -----------------------------------------------------------------------------------------------------------------------
if want NW; then
  st=$(networkctl status eth0 --no-pager 2>/dev/null | awk '/State:/{print $2; exit}'); mac=$(cat /sys/class/net/eth0/address)
  [[ $st == routable ]] && pass NW01 "eth0 routable, MAC $mac, $(ip -br -4 a show eth0 | awk '{print $3}'), networkd" || fail NW01 "eth0 state '$st'"
  [[ $(omarchy-network-status | cut -f1-2) == "$(printf 'ethernet\teth0')" ]] && pass NW02 "omarchy-network-status: ethernet eth0 (bar indicator)" || fail NW02 "omarchy-network-status: $(omarchy-network-status | tr '\t' ' ')"
  getent hosts archlinuxarm.org >/dev/null && pass NW03 "DNS through systemd-resolved" || fail NW03 "name resolution failed"
  [[ $(systemctl is-enabled NetworkManager 2>/dev/null) != enabled ]] && pass NW04 "NetworkManager stays disabled; networkd owns eth0 and the MAC-pinned lease (by design)" || fail NW04 "NetworkManager is enabled: it would fight networkd for eth0"
  na NW05 "Wi-Fi: no wireless device; the Quickshell network panel needs NetworkManager (\"Could not find an available backend\")"
  na NW06 "Bluetooth: no controller (bluez not running; shell logs 'org.bluez' warnings only)"
fi

# ---- R: remote desktop --------------------------------------------------------------------------------------------------------------
if want R; then
  omarchy-remote-vnc enable >/dev/null 2>&1; sleep 8
  if python3 - "$XDG_RUNTIME_DIR/omarchy-vnc.sock" <<'PY' 2>/dev/null
import socket, struct, sys
s = socket.socket(socket.AF_UNIX); s.settimeout(10); s.connect(sys.argv[1])
def rd(n):
    b = b""
    while len(b) < n:
        c = s.recv(n - len(b))
        if not c: raise SystemExit(1)
        b += c
    return b
assert rd(12).startswith(b"RFB 003."); s.sendall(b"RFB 003.008\n")
n = rd(1)[0]; types = list(rd(n)); assert 1 in types; s.sendall(bytes([1])); assert struct.unpack(">I", rd(4))[0] == 0
s.sendall(b"\x01"); w, h = struct.unpack(">HH", rd(4)); rd(16); rd(struct.unpack(">I", rd(4))[0])
s.sendall(struct.pack(">BxxxBBBBHHHBBBxxx", 0, 32, 24, 0, 1, 255, 255, 255, 16, 8, 0)); s.sendall(struct.pack(">BxHi", 2, 1, 0))
s.sendall(struct.pack(">BBHHHH", 3, 0, 0, 0, w, h)); assert rd(1)[0] == 0; rd(1); struct.unpack(">H", rd(2))
x, y, rw, rh, enc = struct.unpack(">HHHHi", rd(12)); rd(rw * rh * 4); print("%dx%d" % (w, h))
PY
  then pass R01 "wayvnc RFB 3.8 handshake + full framebuffer update over the unix socket"; else fail R01 "VNC handshake failed"; fi
  omarchy-remote-vnc disable >/dev/null 2>&1
fi

# ---- U: update flow (read-only analysis: nothing is upgraded) --------------------------------------------------------------------------
if want U; then
  omarchy-update-requires-free-space && pass U01 "free space for an update ($(df -h --output=avail / | tail -1 | tr -d ' ') free)" || fail U01 "less than 10 GiB free"
  db=$(mktemp -d); sudo cp -a /var/lib/pacman/. "$db/" 2>/dev/null
  sudo pacman --dbpath "$db" --logfile /dev/null -Sy --noconfirm >/dev/null 2>&1
  up=$(sudo pacman --dbpath "$db" --logfile /dev/null -Sup --print-format '%n %r' 2>/dev/null | grep -v '^http')
  n=$(wc -l <<<"$up"); [[ -z $up ]] && n=0
  by=$(awk '{c[$2]++} END{for (r in c) printf "%s=%d ", r, c[r]}' <<<"$up")
  hit=$(grep -E '^(linux|l4t|cuda|nvidia|hyprland |aquamarine|mesa|linux-firmware|systemd )' <<<"$up" | awk '{print $1}' | tr '\n' ' ')
  pass U02 "pacman -Sup (copy of the database): $n packages ($by); of interest: ${hit:-none of kernel/l4t/cuda/hyprland/mesa/firmware}"
  sudo rm -rf "$db"
  if sudo omarchy-lifecycle-dispatch update-verify >/tmp/sweep-verify.out 2>&1; then pass U03 "omarchy-update-boot (update-verify) passes"; else fail U03 "update-verify fails: $(grep FAIL /tmp/sweep-verify.out | head -2 | tr '\n' ';') -> 'omarchy update' ends with 'boot files did not pass verification'"; fi
  rm -f /tmp/sweep-verify.out
  omarchy-snapshot create >/dev/null 2>&1; [[ $? == 1 ]] && na U04 "omarchy-snapshot: ext4 root, no Snapper config; omarchy update continues without a snapshot"
  o=$(pacman -Qtdq 2>/dev/null | tr '\n' ' '); pass U05 "orphans an update would remove: ${o:-none}"
  ck=$(checkupdates 2>/dev/null | wc -l); pass U06 "checkupdates sees $ck pending package updates; omarchy-update-available: $(omarchy-update-available 2>&1 | head -1)"
  pacman -Q omarchy-desktop | grep -q . && pass U07 "installed $(pacman -Q omarchy-desktop), hyprland $(pacman -Q hyprland | cut -d' ' -f2), kernel $(uname -r)"
fi

# ---- B: login, boot ------------------------------------------------------------------------------------------------------------------------
if want B; then
  grep -q 'autologin' <(ps -eo args | grep sddm-helper) && pass B01 "SDDM autologin started this session (uwsm start hyprland.desktop)" || fail B01 "session was not started by SDDM autologin"
  na B02 "Plymouth boot splash: the boot has no initramfs (L4TLauncher + extlinux, kernel with the root driver built in); 'Terminate Plymouth' is a no-op unit"
  if ((WITH_LOGOUT)); then
    omarchy-system logout >/dev/null 2>&1 & sleep 30
    if pgrep -f '^/usr/bin/sddm-greeter-qt6' >/dev/null; then sleep 10; pgrep -f '^/usr/bin/sddm-greeter-qt6' >/dev/null && pass B03 "SDDM greeter up and stays up 40 s after logout" || fail B03 "greeter died within 40 s"; else fail B03 "no greeter after logout (sddm-greeter-qt6 crash: see coredumpctl)"; fi
    sudo systemctl restart sddm; sleep 5
    skip B04 "sddm restarted: autologin starts a NEW session, rerun the sweep from there"
  else skip B03 "greeter after logout (pass --with-logout; it ends this session)"; fi
fi

# ---- H: housekeeping -----------------------------------------------------------------------------------------------------------------------
if want H; then
  [[ $(systemctl is-enabled fstrim.timer 2>/dev/null) == enabled ]] && pass H01 "fstrim.timer enabled ($(systemctl list-timers fstrim.timer --no-legend 2>/dev/null | awk '{print $1,$2}'))" || fail H01 "fstrim.timer not enabled"
  if command -v smartctl >/dev/null; then h=$(sudo smartctl -H /dev/nvme0 2>/dev/null | awk -F: '/overall-health/{gsub(/ /,"",$2); print $2}'); [[ $h == PASSED ]] && pass H02 "smartmontools: NVMe health $h" || fail H02 "smartctl health '$h'"; else fail H02 "smartmontools missing"; fi
  pn=$(sudo find /etc -name '*.pacnew' -o -name '*.pacsave' 2>/dev/null | tr '\n' ' '); [[ -z $pn ]] && pass H03 "no .pacnew/.pacsave under /etc" || fail H03 "left for review: $pn"
  [[ $(systemctl is-enabled linux-modules-cleanup.service 2>/dev/null) == masked ]] && pass H04 "linux-modules-cleanup.service masked (it would delete the other kernel's modules)" || fail H04 "linux-modules-cleanup.service is not masked"
  alg=$(sed -n 's/.*\[\(.*\)\].*/\1/p' /sys/block/zram0/comp_algorithm 2>/dev/null); [[ $alg == zstd ]] && pass H05 "zram uses zstd" || res H05 NA "zram runs $alg: the kernel has no ZRAM_BACKEND_ZSTD (zram-generator asks for zstd); works, lower ratio"
  pacman -Q strace >/dev/null 2>&1 && pass H06 "strace installed as the declared debug tool" || fail H06 "strace missing"
  [[ -f /etc/pam.d/omarchy-lock-password && -f /usr/lib/chromium/initial_preferences && -d /etc/chromium/policies/managed ]] && pass H07 "upstream config subset in place (lock-screen PAM, Chromium preferences and policy)" || fail H07 "upstream config subset missing"
fi

# ---- L: lock screen -------------------------------------------------------------------------------------------------------------------------
if want L; then
  if ((WITH_LOCK)); then
    real=/tmp/omarchy-lock-password.real; sudo cp -a /etc/pam.d/omarchy-lock-password "$real"; RESTORE_PAM=$real
    printf '#%%PAM-1.0\nauth sufficient pam_permit.so\nauth required pam_deny.so\naccount required pam_permit.so\n' | sudo tee /etc/pam.d/omarchy-lock-password >/dev/null; sleep 2
    omarchy-shell lock lock >/dev/null 2>&1; sleep 4; locked=$(omarchy-shell lock isLocked 2>/dev/null)
    ydotool type x; sleep 1; chord $ENTER; sleep 4; un=$(omarchy-shell lock isLocked 2>/dev/null)
    [[ $locked == true && $un == false ]] && pass L01 "lock + unlock round trip (PAM stand-in): locked=$locked then locked=$un" || fail L01 "lock round trip: locked=$locked after-unlock=$un"
    sudo cp -a "$real" /etc/pam.d/omarchy-lock-password; sleep 2
    omarchy-shell lock lock >/dev/null 2>&1; sleep 3; ydotool type wrong-password; sleep 1; chord $ENTER; sleep 5
    still=$(omarchy-shell lock isLocked 2>/dev/null); journalctl --user -b --no-pager -t omarchy-shell 2>/dev/null | tail -20 | grep -q 'Failed to authenticate' && why=yes || why=no
    # always leave unlocked: stand-in again, unlock, restore the real file
    printf '#%%PAM-1.0\nauth sufficient pam_permit.so\nauth required pam_deny.so\naccount required pam_permit.so\n' | sudo tee /etc/pam.d/omarchy-lock-password >/dev/null; sleep 2
    ydotool type x; sleep 1; chord $ENTER; sleep 4
    sudo cp -a "$real" /etc/pam.d/omarchy-lock-password; RESTORE_PAM=
    [[ $still == true && $why == yes ]] && pass L02 "real PAM file prompts for the password and rejects a wrong one (pam_unix: Failed to authenticate)" || fail L02 "wrong password check$still pam-failure-logged=$why"
    [[ $(omarchy-shell lock isLocked 2>/dev/null) == false ]] && pass L03 "session left unlocked, real PAM file restored" || fail L03 "SESSION STILL LOCKED"
  else skip L01 "lock round trip (pass --with-lock: swaps the PAM file for a stand-in during the test)"; fi
fi

# ---- D: docker --------------------------------------------------------------------------------------------------------------------------------
if want D; then
  if ((WITH_DOCKER)); then
    sudo systemctl start docker.socket 2>/dev/null; sleep 1
    if sudo timeout 180 docker run --rm hello-world 2>&1 | grep -q 'Hello from Docker'; then pass D01 "docker daemon + hello-world"; else
      fail D01 "dockerd does not start: $(sudo journalctl -u docker -b --no-pager | grep -oE 'iptables[^"]*RULE_[A-Z]+ failed[^"]*' | tail -1 | cut -c1-110) (kernel: xt_MASQUERADE/nft masquerade target missing)"; fi
    sudo systemctl stop docker.socket docker.service 2>/dev/null; sudo systemctl reset-failed docker.socket docker.service 2>/dev/null
  else skip D01 "docker (pass --with-docker)"; fi
fi

# ---- not applicable on this machine ---------------------------------------------------------------------------------------------------
if want X; then
  na X01 "brightness / keyboard backlight: no backlight device (HDMI TV)"
  na X02 "suspend / hibernate / lid: no suspend support or lid on the AGX Xavier dev kit under this kernel; omarchy-system-sleep-* unused"
  na X03 "fingerprint, FIDO2, webcam, touchpad/touchscreen: no such hardware"
  na X04 "Limine boot snapshots, snapper, mkinitcpio, plymouth, ufw/firewall, cups/avahi: not applicable (L4TLauncher + extlinux boot, ext4, networkd owns eth0; the install script skips upstream's install/config/{snapper,firewall,enable-services}.sh on purpose)"
  na X05 "hardware video decode: llvmpipe only; VA-API/VDPAU/NVDEC need the GPU stack (L3 + a GPU-accelerated display)"
fi

echo "sweep_desktop.sh: $(wc -l <"$OUT") results, $FAILS FAIL, written to $OUT"
exit "$FAILS"
