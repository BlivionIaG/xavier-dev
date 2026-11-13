#!/usr/bin/env bash
# selftest.sh - off-board tests of soak.sh's kernel-log classification (cuda-extended grace window) and of `summarize --adjudicate`.
# Why: the 12 h soak logged ERROR events for the nvgpu `sm err state` line of cuda-extended's planted OOB kernel (CUDX-14) because the line reaches the kernel log
#   after the cudx step ended; soak.sh now keeps a grace window and can re-judge a finished run without changing it (report 31). No board, no root, no network.
# Usage: bash xavier_os/validate/soak/tests/selftest.sh      Exit 0 = every assertion held.
# Owner: Soak24.
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SOAK=$HERE/../soak.sh
W=$(mktemp -d "${TMPDIR:-/tmp}/soak-selftest.XXXXXX")
trap 'rm -rf "$W"' EXIT
pass=0 fail=0
check() { # DESCRIPTION EXPECTED ACTUAL
  if [[ $2 == "$3" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: expected '$2', got '$3'" >&2; fi
}
SM='[ 5666.529975] nvgpu: 17000000.gpu gv11b_gr_intr_record_sm_error_state:1949 [ERR]  sm err state gpc_id(0), tpc_id(0), offset(0), sm_id(6), hww_global_esr 32'
OTHER='[ 5700.100000] nvgpu: 17000000.gpu gk20a_fifo_handle_pbdma_intr:2321 [ERR]  channel 504 timeout'
FATAL='[ 5700.100000] Internal error: Oops: 96000005 [#1] SMP'
cls() { SOAK_RUN_DIR=$1 SOAK_LINE=$2 bash "$SOAK" _classify; } # RUNDIR LINE

# --- classification --------------------------------------------------------------------------------------------------------------------------
R=$W/run1; mkdir -p "$R"
check "sm err state with no cudx step at all"             ERROR "$(cls "$R" "$SM")"
touch "$R/.cudx-active"
check "sm err state while a cudx step runs"               NOTE  "$(cls "$R" "$SM")"
check "other nvgpu error while a cudx step runs"          ERROR "$(cls "$R" "$OTHER")"
check "fatal line while a cudx step runs"                 FATAL "$(cls "$R" "$FATAL")"
rm -f "$R/.cudx-active"
echo $(($(date +%s) - 10)) >"$R/.cudx-end"
check "sm err state 10 s after the step end"              NOTE  "$(cls "$R" "$SM")"
check "other nvgpu error 10 s after the step end"         ERROR "$(cls "$R" "$OTHER")"
echo $(($(date +%s) - 300)) >"$R/.cudx-end"
check "sm err state 5 min after the step end"             ERROR "$(cls "$R" "$SM")"
check "other nvgpu error 5 min after the step end"        ERROR "$(cls "$R" "$OTHER")"
echo $(($(date +%s) - 10)) >"$R/.cudx-end"
check "grace 5 s: sm err state 10 s after the end"        ERROR "$(SOAK_CUDX_GRACE_S=5 cls "$R" "$SM")"
check "eqosw line stays NOTE"                             NOTE  "$(cls "$R" '[ 1.0] tegra-mc 2c00000.memory-controller: eqosw: EMEM address decode error')"

# --- adjudication ----------------------------------------------------------------------------------------------------------------------------
mkrun() { # DIR: samples (600 s), run.env, steps.tsv with a cudx step ending at +300 s that ran 100 s, no events yet
  mkdir -p "$1"
  printf 'ts\tepoch\telapsed_s\tphase\tstep\n2026-01-01T00:00:00Z\t1000\t0\tidle\t-\n2026-01-01T00:10:00Z\t1600\t600\tidle\t-\n' >"$1/samples.tsv"
  printf 'PLAN_S=600\nKERNEL=test\n' >"$1/run.env"
  printf '2026-01-01T00:05:00Z\t300\tload-cuda\tcudx\t0\t100\tRESULT cuda-extended exit 0\n' >"$1/steps.tsv"
  : >"$1/events.tsv"
}
ev() { printf '2026-01-01T00:00:00Z\t%s\t%s\t%s\t%s\n' "$2" "$3" "$4" "$5" >>"$1/events.tsv"; } # DIR ELAPSED CLASS SOURCE TEXT
adj() { bash "$SOAK" summarize "$1" --adjudicate; }

D=$W/a; mkrun "$D"
ev "$D" 310 ERROR dmesg "$SM"                       # 10 s after the step end
ev "$D" 320 ERROR dmesg "$SM"                       # 20 s after
sum0=$(cksum <"$D/events.tsv")
out=$(adj "$D"); rc=$?
check "A: only expected sm errors -> exit 0 (PASS)"       0 "$rc"
check "A: raw verdict named FAIL"                         1 "$(grep -c '^RAW .*verdict FAIL' <<<"$out")"
check "A: adjudicated verdict named PASS"                 1 "$(grep -c '^ADJUDICATED .*verdict PASS' <<<"$out")"
check "A: verdict.adjudicated"                            PASS "$(cat "$D/verdict.adjudicated")"
check "A: two events re-classified"                       2 "$(grep -c . "$D/adjudicated.tsv")"
check "A: events.tsv untouched"                           "$sum0" "$(cksum <"$D/events.tsv")"
check "A: no raw verdict/summary written"                 "no" "$([[ -e $D/verdict || -e $D/summary.json || -e $D/summary.tsv ]] && echo yes || echo no)"
check "A: adjudicated.json is valid"                      PASS "$(jq -r .adjudicated.verdict "$D/adjudicated.json" 2>/dev/null)"
check "A: adjudicated.json raw verdict"                   FAIL "$(jq -r .raw.verdict "$D/adjudicated.json" 2>/dev/null)"

D=$W/b; mkrun "$D"
ev "$D" 310 ERROR dmesg "$SM"                       # expected: step end + 10 s
ev "$D" 650 ERROR dmesg "$SM"                       # 350 s after the step end
ev "$D" 315 ERROR dmesg "$OTHER"                    # other nvgpu error right after the step
ev "$D" 320 ERROR step "cudx failed (rc 1): RESULT cuda-extended exit 1"
out=$(adj "$D"); rc=$?
check "B: unexpected ERRORs remain -> exit 1 (FAIL)"      1 "$rc"
check "B: adjudicated verdict FAIL"                       FAIL "$(cat "$D/verdict.adjudicated")"
check "B: only one event re-classified"                   1 "$(grep -c . "$D/adjudicated.tsv")"
check "B: three ERRORs remain in the JSON"                3 "$(jq '.remaining_errors | length' "$D/adjudicated.json" 2>/dev/null)"
check "B: the late sm err state is listed as remaining"   1 "$(jq '[.remaining_errors[] | select(.elapsed_s == 650)] | length' "$D/adjudicated.json" 2>/dev/null)"

D=$W/c; mkrun "$D"; : >"$D/steps.tsv"               # no cudx step recorded at all
ev "$D" 310 ERROR dmesg "$SM"
adj "$D" >/dev/null; rc=$?
check "C: sm err state with no cudx step stays ERROR"     1 "$rc"
check "C: nothing re-classified"                          0 "$(grep -c . "$D/adjudicated.tsv")"

D=$W/d; mkrun "$D"                                  # a FATAL or an abort is never adjudicated away
ev "$D" 310 ERROR dmesg "$SM"
ev "$D" 330 FATAL dmesg "$FATAL"
adj "$D" >/dev/null; rc=$?
check "D: FATAL stays FAIL"                               1 "$rc"

D=$W/e; mkrun "$D"; ev "$D" 250 ERROR dmesg "$SM"   # inside the step (200-300): also fine
adj "$D" >/dev/null; rc=$?
check "E: event inside the step window -> PASS"           0 "$rc"
D=$W/f; mkrun "$D"; ev "$D" 150 NOTE dmesg "$SM"
check "F: no ERROR at all -> PASS"                        0 "$(adj "$D" >/dev/null; echo $?)"

echo "soak selftest: $pass passed, $fail failed"
((fail == 0))
