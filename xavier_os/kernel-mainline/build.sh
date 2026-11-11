#!/usr/bin/env bash
# Host-side driver (run on build-host from this directory). Politeness: nice 19, container capped (CPUS/MEM), all state under $WORK.
#   KVER=7.3.4 ./build.sh image|fetch
#   KVER=7.3.4 PROFILE=boot|gpu ./build.sh prep|config|kernel|package|all|oot|ootpackage     (CONFIG_ONLY=1 ./build.sh all : stop after config check)
#   ./build.sh keygen                one-time: module signing key (never commit); MODULE_SIG_FORCE=0 builds without force
#   ./build.sh shell                 interactive container (debugging)
#   KVER=7.3.4 ./build.sh clean      drop tree/ (sources, build dir, OOT copy); keeps src/ and out/
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/versions.env"
WORK=${WORK:-$HOME/xavier-build/mainline}
KVER=${KVER:-$DEFAULT_KVER}
PROFILE=${PROFILE:-boot}
IMG=${IMG:-xavier-mainline-build:ubuntu24.04}
CPUS=${CPUS:-4}; MEM=${MEM:-8g}
mkdir -p "$WORK"/{src,tree,out}; mkdir -p -m 700 "$WORK/keys/modsign"

run() {
  nice -n 19 docker run --rm --name "xavier-mainline-$$" --platform linux/amd64 \
    --cpus "$CPUS" --memory "$MEM" --memory-swap "$MEM" \
    --user "$(id -u):$(id -g)" -e HOME=/tmp -e JOBS="${JOBS:-$((CPUS+2))}" -e KVER="$KVER" -e PROFILE="$PROFILE" ${PATCHES:+-e PATCHES=$PATCHES} ${USB_BUILTIN_FW:+-e USB_BUILTIN_FW=$USB_BUILTIN_FW} ${MODULE_SIG_FORCE:+-e MODULE_SIG_FORCE=$MODULE_SIG_FORCE} ${TEGRA_ONLY:+-e TEGRA_ONLY=$TEGRA_ONLY} ${TRIM_DGPU:+-e TRIM_DGPU=$TRIM_DGPU} ${OOT_MAKE_EXTRA:+-e "OOT_MAKE_EXTRA=$OOT_MAKE_EXTRA"} \
    -e XAVIER_LOCALVERSION="$XAVIER_LOCALVERSION" ${CONFIG_ONLY:+-e CONFIG_ONLY=1} ${FRAGMENTS:+-e "FRAGMENTS=$FRAGMENTS"} \
    -v "$WORK/src:/work/src:ro,z" -v "$WORK/tree:/work/tree:z" -v "$WORK/out:/work/out:z" -v "$HERE:/kernel-mainline:ro,z" -v "$WORK/keys/modsign:/keys:ro,z" \
    "$@"
}

case ${1:-} in
  image)  nice -n 19 docker build --platform linux/amd64 -t "$IMG" "$HERE" ;;
  fetch)  "$HERE/fetch.sh" ;;
  prep|config|prepare|dtb|kernel|package|all|oot|ootpackage) run "$IMG" /kernel-mainline/container-build.sh "$1" ;;
  keygen) # persistent module-signing key+cert (PEM, 0600) outside git; the public cert is baked into every kernel by CONFIG_MODULE_SIG_KEY
          k=$WORK/keys/modsign/xavier-module-signing.pem
          [ -e "$k" ] && { echo "exists: $k"; exit 0; }
          ( umask 077; openssl req -new -x509 -newkey rsa:4096 -nodes -sha512 -days 36500 -subj "/CN=Xavier mainline module signing/" \
              -keyout "$k.key" -out "$k.crt" && cat "$k.key" "$k.crt" > "$k" && rm -f "$k.key" )
          echo "created $k (fingerprint: $(openssl x509 -in "$k.crt" -noout -fingerprint -sha256))" ;;
  shell)  run -it "$IMG" bash ;;
  clean)  run "$IMG" rm -rf /work/tree/linux-"$KVER-$PROFILE" /work/tree/build-"$KVER-$PROFILE" /work/tree/oot-"$KVER-$PROFILE" /work/tree/stage-"$KVER-$PROFILE" /work/tree/oot-stage-"$KVER-$PROFILE" ;;
  *) sed -n '2,8p' "$0"; exit 2 ;;
esac
