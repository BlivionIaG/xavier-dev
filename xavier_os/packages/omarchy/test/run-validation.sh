#!/bin/bash
# Validate the omarchy layer packages on build-host (x86_64 Fedora, docker + qemu-user
# for linux/arm64): build in an Arch Linux ARM container, then install into a
# clean one and exercise the result. Run from the repo, as the ansible user's host:
#
#   xavier_os/packages/omarchy/test/run-validation.sh
#
# Everything lives under ~/xavier-build/omarchy/ on build-host; containers run niced,
# --cpus 4 --memory 8g. Logs come back to test/evidence/.
set -euo pipefail

host=${BUILD-HOST:-builder@192.0.2.50}
key=${BUILD-HOST_KEY:-$HOME/.ssh/<ANSIBLE_KEY>}
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
pkgs=$(cd "$here/.." && pwd)
ssh_() { ssh -i "$key" "$host" "$@"; }
work=xavier-build/omarchy

rsync -a --delete -e "ssh -i $key" "$pkgs/" "$host:$work/pkgs/"
mkdir -p "$here/evidence"

ssh_ "bash -s" <<EOF 2>&1 | tee "$here/evidence/validation.log"
set -uo pipefail
W=\$HOME/$work
cd "\$W"
mkdir -p srcdest out evidence
cp -n dl/omarchy-ac2690c.tar.gz srcdest/ 2>/dev/null || true
[ -f srcdest/mise-v2026.11.5-linux-arm64.tar.xz ] || cp dl/mise.tar.xz srcdest/mise-v2026.11.5-linux-arm64.tar.xz
rm -f out/*
D="docker run --rm --platform linux/arm64 --cpus 4 --memory 8g"
docker image inspect xavier-omarchy-builder >/dev/null
docker image inspect xavier-omarchy-clean >/dev/null 2>&1 || nice -n 19 docker build --platform linux/arm64 -t xavier-omarchy-clean -f pkgs/test/Dockerfile.clean pkgs/test
echo "builder image: \$(docker image inspect -f '{{.Id}}' xavier-omarchy-builder)"
echo "clean image:   \$(docker image inspect -f '{{.Id}}' xavier-omarchy-clean)"
echo "##### BUILD"
tipmount=(); [ -d tip ] && tipmount=(-v "\$W/tip:/tip:ro,z")
nice -n 19 \$D --user builder -v "\$W/pkgs:/pkgs:ro,z" -v "\$W/srcdest:/srcdest:rw,z" -v "\$W/out:/out:rw,z" "\${tipmount[@]}" xavier-omarchy-builder bash /pkgs/test/container/build.sh
echo "BUILD exit status: \$?"
echo "##### INSTALL"
nice -n 19 \$D -v "\$W/pkgs:/pkgs:ro,z" -v "\$W/out:/out:ro,z" xavier-omarchy-clean bash /pkgs/test/container/install-test.sh
echo "INSTALL exit status: \$?"
EOF
