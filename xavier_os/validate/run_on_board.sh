#!/usr/bin/env bash
# run_on_board.sh - run xavier-validate on the Xavier from the workstation and fetch the JSON + text report (read-only on the board).
# Purpose: one command for "validate the board I just booted"; the result lands in docs/research/benchmarks/validation/.
# Why: report 19. The suite is copied to /tmp on the board (nothing is installed), run through `sudo -n`, and removed again; the only other
#   writes are the GPU sanity binary cache in /var/tmp (CUDA checks) and, with --bench, a llama-bench run. No packages, no services, no config.
# Usage: xavier_os/validate/run_on_board.sh [--host xavier] [--profile auto|primary|mainline-l1|mainline-l2|mainline-l3|mainline-l4|rescue]
#          [--bench MODEL.gguf] [--llama-bench PATH_ON_BOARD] [--no-gpu] [--out DIR] [--tag LABEL] [--keep-remote] [--dry-run] [-- extra xavier-validate args]
#   --out defaults to docs/research/benchmarks/validation/ of this repo. Files: <UTC>-<kernel>-<profile>[-<tag>].json and .txt
#   Exit code: the remote xavier-validate code (0 pass, 1 failures, 2 errors), 3 = ssh/copy problem.
# Idempotent: every run uses its own /tmp/xavier-validate.<stamp> directory and removes it. Owner: BaseValidation.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
HOST=xavier PROFILE=auto BENCH='' LLAMA_BENCH_PATH='' NOGPU=0 OUT=$REPO/docs/research/benchmarks/validation TAG='' KEEP=0 DRY=0
EXTRA=()
usage() { sed -n '2,12p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
die() { echo "run_on_board: $*" >&2; exit 3; }
while (($#)); do
  case $1 in
    --host) HOST=$2; shift ;;
    --profile) PROFILE=$2; shift ;;
    --bench) BENCH=$2; shift ;;
    --llama-bench) LLAMA_BENCH_PATH=$2; shift ;;
    --no-gpu) NOGPU=1 ;;
    --out) OUT=$2; shift ;;
    --tag) TAG=$2; shift ;;
    --keep-remote) KEEP=1 ;;
    --dry-run) DRY=1 ;;
    -h | --help) usage; exit 0 ;;
    --) shift; EXTRA=("$@"); break ;;
    *) echo "unknown argument $1" >&2; usage >&2; exit 3 ;;
  esac
  shift
done

STAMP=$(date -u +%Y%m%dT%H%M%SZ)
RDIR=/tmp/xavier-validate.$STAMP
RARGS=(--profile "$PROFILE" --json "$RDIR/result.json")
((NOGPU)) && RARGS+=(--no-gpu)
[[ -z $BENCH ]] || RARGS+=(--bench "$BENCH")
((${#EXTRA[@]} == 0)) || RARGS+=("${EXTRA[@]}")
# the remote command: quoted once here, evaluated by the board's shell
q() { printf '%q ' "$@"; }
RENV=''
[[ -z $LLAMA_BENCH_PATH ]] || RENV="LLAMA_BENCH=$(printf '%q' "$LLAMA_BENCH_PATH") "
RCMD="cd $RDIR && sudo -n env ${RENV}bash $RDIR/xavier-validate $(q "${RARGS[@]}") >$RDIR/result.txt 2>&1; echo \$? >$RDIR/rc"

if ((DRY)); then
  echo "would: ssh -o BatchMode=yes $HOST 'mkdir -p $RDIR' && tar -C $HERE --exclude tests -cf - . | ssh $HOST 'tar -C $RDIR -xf -'"
  echo "would: ssh $HOST \"$RCMD\""
  echo "would: fetch $RDIR/result.json and result.txt into $OUT/<UTC>-<kernel>-<profile>${TAG:+-$TAG}.{json,txt}"
  ((KEEP)) || echo "would: ssh $HOST 'rm -rf $RDIR'"
  exit 0
fi

# extra ssh options (e.g. a private known_hosts after a re-flash): XV_SSH_OPTS="-o UserKnownHostsFile=/tmp/kh -o StrictHostKeyChecking=accept-new"
SSHO=()
# shellcheck disable=SC2206
[[ -z ${XV_SSH_OPTS:-} ]] || SSHO=($XV_SSH_OPTS)
SSH=(ssh -o "BatchMode=yes" -o "ConnectTimeout=10" "${SSHO[@]+"${SSHO[@]}"}" "$HOST")
"${SSH[@]}" true 2>/dev/null || die "cannot ssh to $HOST non-interactively (BatchMode)"
"${SSH[@]}" "sudo -n true" 2>/dev/null || die "sudo -n is not available for the login user on $HOST"
trap '((KEEP)) || "${SSH[@]}" "rm -rf $RDIR" >/dev/null 2>&1 || true' EXIT
"${SSH[@]}" "mkdir -p $RDIR" || die "mkdir on the board failed"
COPYFILE_DISABLE=1 tar -C "$HERE" --exclude './tests' -cf - . | "${SSH[@]}" "tar -C $RDIR -xf -" || die "copy to the board failed"
# the package locks (PKG-03, OMA-15) live in xavier_os/lock/, outside the suite directory: ship the *.lock and *.txt files next to it
LOCKFILES='' lf=''
for lf in "$REPO"/xavier_os/lock/*.lock "$REPO"/xavier_os/lock/*.txt; do [[ -f $lf ]] && LOCKFILES+="./${lf##*/} "; done
if [[ -n $LOCKFILES ]]; then
  "${SSH[@]}" "mkdir -p $RDIR/lock" || die "mkdir lock on the board failed"
  # shellcheck disable=SC2086
  (cd "$REPO/xavier_os/lock" && COPYFILE_DISABLE=1 tar -cf - $LOCKFILES) | "${SSH[@]}" "tar -C $RDIR/lock -xf -" || die "copy of the lock files failed"
fi
"${SSH[@]}" "chmod +x $RDIR/xavier-validate" || die "chmod failed"
"${SSH[@]}" "$RCMD" || true
rrc=$("${SSH[@]}" "cat $RDIR/rc" 2>/dev/null || echo 2)
[[ $rrc =~ ^[0-9]+$ ]] || rrc=2

mkdir -p "$OUT"
kernel=$("${SSH[@]}" "uname -r" | tr -c 'A-Za-z0-9.\n-' '_')
prof=$("${SSH[@]}" "grep -o '\"profile\":\"[^\"]*\"' $RDIR/result.json 2>/dev/null | head -n1 | cut -d'\"' -f4" || true)
[[ -n $prof ]] || prof=$PROFILE
base=$OUT/$STAMP-$kernel-$prof${TAG:+-$TAG}
"${SSH[@]}" "cat $RDIR/result.json" >"$base.json" 2>/dev/null || echo "run_on_board: no JSON produced (see the text log)" >&2
"${SSH[@]}" "cat $RDIR/result.txt" >"$base.txt"
echo "wrote $base.txt"
[[ ! -s $base.json ]] || echo "wrote $base.json"
tail -n 3 "$base.txt"
exit "$rrc"
