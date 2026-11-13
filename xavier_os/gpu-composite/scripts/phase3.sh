#!/bin/bash
# PHASE 3 board runner: GL clients on the GV11B in the GPU-composited session (G3, report 33 §13). NOT RUN IN PHASE 1: it starts only after
# Main's "BOARD GO" (a soak runs in the GPU session until then). Runs ON the board (ssh xavier). Every experiment goes through
# m_begin/m_end (scripts/metrics.sh): CmaFree after sync+drop_caches, temps, filtered kernel log, CPU%, GPU load, grim screenshot.
#
#   phase3.sh preflight                       read-only: GPU session up? staged files? CmaFree guard
#   phase3.sh g3-stage                        write the per-variant EGL external-platform JSON dirs under ~/.local/share/xavier-gpu
#   phase3.sh c0 <variant> [secs]             C0: wl_egl_client (EGL_PLATFORM_WAYLAND, linux-dmabuf present) in the LIVE GPU session;
#                                             variant = shipped | arch | wl2 | none (see session/env.sh gpuc_env_client)
#   phase3.sh c1 [gl|es]                      C1: Xwayland (glamor) as a client of the GPU session on NVIDIA EGL/GBM + what X11 clients get
#   phase3.sh c2 [url]                        C2: Chromium with ANGLE-GLES on NVIDIA EGL (ozone wayland), chrome://gpu screenshot + OCR + gpu-process fds
#   phase3.sh k0410 on|off                    C3 step 1: swap the OOT tegra-drm.ko for the 0410 build (runtime only, no reboot, no file in
#                                             /lib/modules is replaced); STOPS SDDM and restarts it (trap). off = modprobe the stock module back
#   phase3.sh c3                              C3 step 2: after `k0410 on`: DRM_CAP_SYNCOBJ_TIMELINE, wp_linux_drm_syncobj_manager_v1, c0 re-run
#
# Gates and the decision tree: report 33 §13.4. The software session stays the packaged default; nothing here changes a default.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
GPUC=${GPUC:-$HOME/gpuc}
# shellcheck source=../session/env.sh
. "$here/../session/env.sh"
# shellcheck source=metrics.sh
. "$here/metrics.sh"
G3=$GPUC_G3
die() { echo "FAIL: $*" >&2; exit 1; }

hypr_env() {
  export XDG_RUNTIME_DIR=/run/user/$(id -u)
  local sig; sig=$(ls -t "$XDG_RUNTIME_DIR/hypr" 2>/dev/null | head -1)
  [[ -n $sig ]] || die "no Hyprland instance"
  export HYPRLAND_INSTANCE_SIGNATURE=$sig
  export WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-wayland-1}
  HPID=$(pgrep -u "$(id -u)" -x Hyprland | head -1) || die "Hyprland is not running"
}
need_gpu_session() {
  hypr_env
  tr '\0' '\n' < "/proc/$HPID/environ" | grep -q '^XAVIER_GPU_SESSION=1$' || die "Hyprland $HPID is not the GPU session (no XAVIER_GPU_SESSION=1): phase2.sh g2-select on + restart sddm"
  [[ $(ls -l "/proc/$HPID/fd" | grep -c nvgpu) -gt 0 ]] || die "Hyprland $HPID has no nvgpu fds: not rendering on the GPU"
}
guard() { gpuc_cma_ok || die "CmaFree $(gpuc_cma_free_mib) MiB below $GPUC_CMA_MIN_MIB MiB (after drop_caches): no display experiment"; }
sdd_alive() { pgrep -u "$(id -u)" -x Hyprland >/dev/null; }

# the white-line-free centre points of the three bars of wl_egl_client, from the window geometry in `hyprctl clients`
client_geometry() { # class -> "x y w h"
  hyprctl clients | awk -v c="$1" 'BEGIN{RS=""} $0 ~ "class: " c { for (i=1;i<=NF;i++) {} match($0,/at: [0-9-]+,[0-9-]+/); a=substr($0,RSTART+4,RLENGTH-4); match($0,/size: [0-9]+,[0-9]+/); s=substr($0,RSTART+6,RLENGTH-6); split(a,p,","); split(s,z,","); print p[1], p[2], z[1], z[2]; exit }'
}
px() { magick "$1" -format '%[fx:int(255*p{'"$2,$3"'}.r+0.5)],%[fx:int(255*p{'"$2,$3"'}.g+0.5)],%[fx:int(255*p{'"$2,$3"'}.b+0.5)]' info: 2>/dev/null; }

cmd_preflight() {
  echo "kernel: $(uname -r)"; echo "CmaFree: $(gpuc_cma_free_mib) MiB (guard $GPUC_CMA_MIN_MIB, read after drop_caches; Cached $(gpuc_cached_mib) MiB)"
  gpuc_cma_ok || echo "WARNING: CmaFree below the guard"
  if hypr_env 2>/dev/null; then
    echo "Hyprland pid $HPID"; echo "  GPU session: $(tr '\0' '\n' < "/proc/$HPID/environ" | grep -cE '^XAVIER_GPU_SESSION=1$') nvgpu fds: $(ls -l "/proc/$HPID/fd" | grep -c nvgpu)"
  else echo "no Hyprland running"; fi
  for f in "$G3/bin/wl_egl_client" "$GPUC_R/nvidia/libnvidia-egl-wayland.so.1" "$G3/egl-platform/egl-wayland/usr/lib/libnvidia-egl-wayland.so.1.1.24" "$G3/egl-platform/egl-wayland2/usr/lib/libnvidia-egl-wayland2.so.1.0.2" "$G3/kmod/tegra-drm.ko"; do
    [[ -e $f ]] && echo "ok      $f" || echo "MISSING $f"
  done
  for t in Xwayland chromium glxinfo es2_info xeyes xterm xdpyinfo tesseract magick grim; do printf '%-10s %s\n' "$t" "$(command -v $t || echo -)"; done
  echo "tegra-drm loaded: $(lsmod | awk '$1=="tegra_drm"{print $1, $2, "used by", $3}')"
}

cmd_g3_stage() {
  mkdir -p "$GPUC_PLATFORM_ROOT"/{shipped,arch,wl2,none}
  mk() { # variant json-name library
    [[ -e $3 ]] || { echo "skip $1: $3 missing"; return 0; }
    printf '{\n    "file_format_version" : "1.0.0",\n    "ICD" : {\n        "library_path" : "%s"\n    }\n}\n' "$3" > "$GPUC_PLATFORM_ROOT/$1/$2"
    echo "wrote $GPUC_PLATFORM_ROOT/$1/$2 -> $3"
  }
  mk shipped 10_nvidia_wayland.json "$GPUC_R/nvidia/libnvidia-egl-wayland.so.1.1.11"
  mk arch 10_nvidia_wayland.json "$G3/egl-platform/egl-wayland/usr/lib/libnvidia-egl-wayland.so.1.1.24"
  mk wl2 09_nvidia_wayland2.json "$G3/egl-platform/egl-wayland2/usr/lib/libnvidia-egl-wayland2.so.1.0.2"
  echo "variants: $(ls "$GPUC_PLATFORM_ROOT" | tr '\n' ' ')"
}

cmd_c0() {
  local variant=${1:?shipped|arch|wl2|none} secs=${2:-20} label cp rc=0 g x y w h t gsum=0 gmax=0 gn=0 l
  label=c0-$variant
  need_gpu_session; guard
  [[ -x $G3/bin/wl_egl_client ]] || die "$G3/bin/wl_egl_client missing (build.sh g3 on the build host, rsync out/g3 to $G3)"
  [[ -d $GPUC_PLATFORM_ROOT/$variant ]] || die "run g3-stage first"
  m_begin "$label"
  ls "$HOME/.cache/hyprland" 2>/dev/null | sort > "$GPUC_OUT/$label.crashreports.before"
  (
    gpuc_env_client "$variant"
    export EGL_LOG_LEVEL=debug
    exec timeout $((secs + 40)) "$G3/bin/wl_egl_client" -n $((secs * 60)) -v
  ) > "$GPUC_OUT/$label.client.txt" 2>&1 &
  cp=$!
  sleep 5
  # let the client run: sample the GPU load and look for the window
  t=$((SECONDS + secs - 5))
  while ((SECONDS < t)) && kill -0 "$cp" 2>/dev/null; do
    l=$(m_gpu_load); [[ $l =~ ^[0-9]+$ ]] && { gsum=$((gsum + l)); gn=$((gn + 1)); ((l > gmax)) && gmax=$l; }
    sleep 0.2
  done
  read -r x y w h < <(client_geometry xavier-gl-client || true)
  if [[ -n ${w:-} ]]; then
    echo "client window: at $x,$y size ${w}x$h"
    grim -g "$x,$y ${w}x$h" "$GPUC_OUT/$label.client.png" 2>/dev/null || true
    if [[ -s $GPUC_OUT/$label.client.png ]]; then
      echo "bar centres (want 255,0,0 / 0,255,0 / 0,0,255): $(px "$GPUC_OUT/$label.client.png" $((w / 6)) $((h / 2))) / $(px "$GPUC_OUT/$label.client.png" $((w / 2)) $((h / 2))) / $(px "$GPUC_OUT/$label.client.png" $((5 * w / 6)) $((h / 2)))"
    fi
  else echo "no xavier-gl-client window in hyprctl clients"; fi
  wait "$cp" || rc=$?
  echo "client exit status $rc"
  echo "GPU load while the client ran: avg $((gn ? gsum / gn : 0))/1000 max $gmax/1000 ($gn samples)"
  sdd_alive && echo "Hyprland still running: $(pgrep -u "$(id -u)" -x Hyprland | head -1) (was $HPID)" || echo "FAIL: Hyprland is gone"
  ls "$HOME/.cache/hyprland" 2>/dev/null | sort | comm -13 "$GPUC_OUT/$label.crashreports.before" - | sed 's/^/NEW crash report: /'
  grep -E '^\[(PASS|FAIL|INFO)\]' "$GPUC_OUT/$label.client.txt" || true
  grep -avE '^\[(PASS|FAIL|INFO)\]' "$GPUC_OUT/$label.client.txt" | head -30 | sed 's/^/client stderr: /'
  m_end "$label"
}

cmd_c1() {
  local mode=${1:-gl} log disp=:9
  need_gpu_session; guard
  command -v Xwayland >/dev/null || die "Xwayland missing"
  log=$GPUC_OUT/c1-xwayland-$mode.log
  m_begin "c1-xwayland-$mode"
  ( gpuc_env_client none; exec timeout 120 Xwayland $disp -rootless -noreset -verbose 3 -logverbose 3 -glamor "$mode" -logfile "$log" ) > "$GPUC_OUT/c1-xwayland-$mode.out" 2>&1 &
  local xp=$!
  sleep 6
  grep -aiE 'glamor|EGL|GBM|GL_|renderer|dri3|gbm|modifier|dmabuf|syncobj' "$log" | head -40 || true
  if [[ -S /tmp/.X11-unix/X9 ]]; then
    echo "Xwayland $disp is up"
    command -v xdpyinfo >/dev/null && DISPLAY=$disp xdpyinfo 2>&1 | grep -E 'name of display|version number|GLX|DRI3|Present|extensions' | head -8
    for c in "glxinfo -B" "es2_info"; do
      set -- $c
      command -v "$1" >/dev/null || continue
      echo "--- $c on $disp, NVIDIA client env:"; (gpuc_env_client none; DISPLAY=$disp timeout 20 $c 2>&1 | grep -iE 'renderer|vendor|version|error|direct rendering' | head -8) || true
      echo "--- $c on $disp, stock (Mesa) env:";   (unset __EGL_VENDOR_LIBRARY_DIRS; DISPLAY=$disp timeout 20 $c 2>&1 | grep -iE 'renderer|vendor|error|direct rendering' | head -8) || true
    done
    if command -v xeyes >/dev/null; then DISPLAY=$disp timeout 8 xeyes >/dev/null 2>&1 & sleep 4; m_screenshot "c1-xwayland-$mode-xeyes"; fi
  else echo "FAIL: Xwayland did not come up, see $log"; fi
  kill "$xp" 2>/dev/null || true; wait "$xp" 2>/dev/null || true
  m_end "c1-xwayland-$mode"
}

cmd_c2() {
  local url=${1:-chrome://gpu} dir cpid gp
  need_gpu_session; guard
  command -v chromium >/dev/null || die "chromium missing"
  dir=$(mktemp -d /tmp/gpuc-chromium.XXXXXX)
  m_begin "c2-chromium"
  (
    gpuc_env_client none
    export MOZ_ENABLE_WAYLAND=1
    exec timeout 90 chromium --user-data-dir="$dir" --no-first-run --ozone-platform=wayland --use-gl=angle --use-angle=gles-egl \
      --ignore-gpu-blocklist --enable-gpu-rasterization --enable-zero-copy --enable-logging=stderr --v=0 ${CHROMIUM_EXTRA:-} "$url"
  ) > "$GPUC_OUT/c2-chromium.log" 2>&1 &
  cpid=$!
  sleep 25
  m_screenshot "c2-chromium-$(basename "${url//:/_}")"
  for gp in $(pgrep -f 'chromium.*--type=gpu-process' || true); do
    echo "gpu-process $gp: nvgpu fds $(ls -l "/proc/$gp/fd" 2>/dev/null | grep -c nvgpu), libEGL_nvidia mapped: $(grep -c libEGL_nvidia "/proc/$gp/maps")"
  done
  command -v tesseract >/dev/null && { tesseract "$GPUC_OUT/c2-chromium-$(basename "${url//:/_}").png" - 2>/dev/null | grep -iE 'canvas|compositing|raster|webgl|video decode|vulkan|skia|gl_renderer|gl renderer|angle|vendor' | head -30; }
  kill "$cpid" 2>/dev/null || true; pkill -f "chromium --user-data-dir=$dir" 2>/dev/null || true; wait "$cpid" 2>/dev/null || true
  grep -aiE 'gpu|angle|egl|gbm|dmabuf|error' "$GPUC_OUT/c2-chromium.log" | head -30 || true
  rm -rf "$dir"
  m_end "c2-chromium"
}

# --- C3: kernel patch 0410 as a runtime module swap (no reboot, no file in /lib/modules touched) ---
SDDM_STOPPED=0
restore_desktop() { ((SDDM_STOPPED)) && { echo "restarting sddm"; sudo systemctl start sddm; SDDM_STOPPED=0; } || true; }
cmd_k0410() {
  local ko=$G3/kmod/tegra-drm.ko
  case ${1:?on|off} in
    on)
      [[ -f $ko ]] || die "$ko missing (build-0410.sh on the build host, copy out/k0410/tegra-drm.ko)"
      guard
      m_begin k0410-on
      trap restore_desktop EXIT INT TERM
      sudo systemctl stop sddm; SDDM_STOPPED=1; sleep 3
      lsmod | grep -E '^tegra_drm|^host1x' || true
      if sudo rmmod tegra_drm; then
        sudo insmod "$ko" && echo "inserted $ko" || { echo "insmod failed: putting the stock module back"; sudo modprobe tegra-drm; }
      else echo "rmmod tegra_drm failed (in use): nothing changed"; fi
      echo "tegra_drm now: $(modinfo -F filename tegra_drm 2>/dev/null) loaded: $(lsmod | awk '$1=="tegra_drm"{print $2, "used by", $3}')"
      sleep 2
      journalctl -k --since "-1min" --no-pager | grep -iE 'tegra|drm|host1x|nvgpu|BUG|WARN' | tail -15 || true
      restore_desktop; trap - EXIT INT TERM
      m_end k0410-on
      ;;
    off)
      m_begin k0410-off
      trap restore_desktop EXIT INT TERM
      sudo systemctl stop sddm; SDDM_STOPPED=1; sleep 3
      sudo rmmod tegra_drm && sudo modprobe tegra-drm && echo "stock tegra-drm loaded: $(modinfo -F filename tegra_drm)"
      restore_desktop; trap - EXIT INT TERM
      m_end k0410-off
      ;;
  esac
}

cmd_c3() {
  need_gpu_session
  m_begin c3-explicit-sync
  echo "tegra_drm: $(lsmod | awk '$1=="tegra_drm"{print $1, $2}') srcversion $(cat /sys/module/tegra_drm/srcversion 2>/dev/null)"
  [[ -x $G3/bin/drm_caps ]] && "$G3/bin/drm_caps" | tee "$GPUC_OUT/c3-drm_caps.txt" || echo "drm_caps missing in $G3/bin"
  hyprctl systeminfo 2>/dev/null | grep -iE 'explicit|syncobj' | head -5 || true
  m_end c3-explicit-sync
  echo "next: phase3.sh c0 <variant> (its [INFO] compositor globals line shows drm_syncobj=yes/no) and the compare vs the earlier c0 run"
}

case ${1:-} in
  preflight) cmd_preflight ;;
  g3-stage) cmd_g3_stage ;;
  c0) shift; cmd_c0 "$@" ;;
  c1) shift; cmd_c1 "$@" ;;
  c2) shift; cmd_c2 "$@" ;;
  k0410) shift; cmd_k0410 "$@" ;;
  c3) cmd_c3 ;;
  *) sed -n '2,19p' "$0"; exit 2 ;;
esac
