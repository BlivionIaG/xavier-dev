#!/usr/bin/env bash
# fix_cuda_glibc_mathhdr.sh - make CUDA toolkit headers compile against glibc >= 2.41.
#
# Why: CUDA 12.6's crt/math_functions.h declares rsqrt/rsqrtf/sinpi/sinpif/cospi/cospif without an exception
# specification, while current glibc declares the C23 versions with `noexcept(true)`. Every .cu file that
# includes both therefore fails with
#   "error: exception specification is incompatible with that of previous function \"sinpi\"".
# NVIDIA fixed the declarations in later toolkits; with 12.6 the only local fix is adding `__THROW` (which is
# `noexcept(true)` in C++11 and later) to those six declarations. The patch is idempotent and refuses to touch
# a header whose lines already carry `__THROW`.
#
# Usage: sudo ./fix_cuda_glibc_mathhdr.sh [CUDA_INCLUDE_DIR]      (default /usr/local/cuda-12.6/include)
#        ./fix_cuda_glibc_mathhdr.sh --check
# Owner: OrtCuda / OpenCV CUDA build.
set -euo pipefail

CHECK=0
if [[ "${1:-}" == "--check" ]]; then
  CHECK=1
  shift
fi
INC="${1:-/usr/local/cuda-12.6/include}"
HDR="$INC/crt/math_functions.h"
[[ -f "$HDR" ]] || { echo "no $HDR" >&2; exit 2; }

if grep -q 'xavier-glibc-c23-throw' "$HDR"; then
  echo "already patched: $HDR"
  exit 0
fi
[[ $CHECK -eq 0 ]] || { echo "patch needed: $HDR"; exit 1; }
[[ -w "$HDR" ]] || { echo "need write access to $HDR (run with sudo)" >&2; exit 2; }

python3 - "$HDR" <<'PY'
import re, sys
path = sys.argv[1]
src = open(path).read()
names = ["rsqrt", "rsqrtf", "sinpi", "sinpif", "cospi", "cospif"]
changed = 0
for name in names:
    # one-line host/device declaration without an exception specification
    pat = re.compile(r"^(extern __DEVICE_FUNCTIONS_DECL__ __device_builtin__ [A-Za-z0-9_ *]+?\b" + name +
                     r"\((?:void|double x|float x)\);)$", re.M)
    def rep(m):
        global changed
        changed += 1
        return m.group(1)[:-1] + " __THROW; /* xavier-glibc-c23-throw */"
    src = pat.sub(rep, src)
if changed != len(names):
    sys.exit(f"expected {len(names)} declarations, patched {changed}")
open(path, "w").write(src)
print(f"patched {changed} declarations in {path}")
PY
