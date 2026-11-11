#!/usr/bin/env bash
# Phase A checks, executed INSIDE the Arch rootfs (under systemd-nspawn on the stock L4T board):
#   nspawn_alarm.sh -- bash -lc /root/phase_a_tests.sh
# Prints one `RESULT <name> PASS|FAIL ...` line per check. Needs: l4t-jetson-cuda-runtime,
# cuda-toolkit-12-2, gcc12 (+ base-devel git python for the samples build).
set -uo pipefail
. /etc/profile.d/cuda-12.2.sh
[ -r /etc/profile.d/cuda-12.2-nvcc.sh ] && . /etc/profile.d/cuda-12.2-nvcc.sh
WORK=${WORK:-/root/phase_a}
mkdir -p "$WORK"; cd "$WORK"
res() { echo "RESULT $1 $2 ${3:-}"; }

echo "== env"; uname -r; cat /etc/os-release | grep PRETTY; echo "LD_LIBRARY_PATH=$LD_LIBRARY_PATH"
ldconfig -p | grep -E "libcuda\.so|libnvrm_gpu" || true
ls -l /dev/nvhost-ctrl /dev/nvmap /dev/nvgpu 2>&1 | head -5

echo "== (a) ctypes cuInit / cuDriverGetVersion (compat first, then without)"
cat > cuinit.py <<'EOF'
import ctypes, sys
cu = ctypes.CDLL("libcuda.so.1")
r = cu.cuInit(0)
v = ctypes.c_int()
cu.cuDriverGetVersion(ctypes.byref(v))
n = ctypes.c_int()
cu.cuDeviceGetCount(ctypes.byref(n))
name = ctypes.create_string_buffer(100)
if n.value: cu.cuDeviceGetName(name, 100, 0)
print(f"cuInit={r} cuDriverGetVersion={v.value} devices={n.value} name={name.value.decode()}")
sys.exit(0 if r == 0 and v.value == int(sys.argv[1]) else 1)
EOF
python3 cuinit.py 12020 && res cuinit_compat PASS 12020 || res cuinit_compat FAIL
LD_LIBRARY_PATH= python3 cuinit.py 11040 && res cuinit_stock PASS 11040 || res cuinit_stock FAIL

echo "== (b) nvcc"
nvcc --version | tail -2
echo "NVCC_CCBIN=$NVCC_CCBIN"; "$NVCC_CCBIN" --version | head -1

echo "== (c) deviceQuery from NVIDIA/cuda-samples v12.2, -arch=sm_72, gcc12 host compiler"
if [ ! -d cuda-samples ]; then git clone --depth 1 --branch v12.2 https://github.com/NVIDIA/cuda-samples.git || res samples_clone FAIL; fi
( cd cuda-samples/Samples/1_Utilities/deviceQuery && make clean >/dev/null 2>&1; \
  make SMS=72 CUDA_PATH=/usr/local/cuda-12.2 HOST_COMPILER=g++-12 2>&1 | tail -3 ) \
  && ./cuda-samples/Samples/1_Utilities/deviceQuery/deviceQuery | tee deviceQuery.out | grep -E "Detected|Device 0|Capability|CUDA Driver|Result|Total amount of global" \
  && grep -q "Result = PASS" deviceQuery.out && res deviceQuery PASS || res deviceQuery FAIL

echo "== (d) vector add, 1M floats, -arch=sm_72"
cat > vadd.cu <<'EOF'
#include <cstdio>
#include <cuda_runtime.h>
__global__ void add(const float* a, const float* b, float* c, int n) { int i = blockIdx.x * blockDim.x + threadIdx.x; if (i < n) c[i] = a[i] + b[i]; }
int main() {
  const int n = 1 << 20; size_t sz = n * sizeof(float);
  float *a, *b, *c; cudaMallocManaged(&a, sz); cudaMallocManaged(&b, sz); cudaMallocManaged(&c, sz);
  for (int i = 0; i < n; i++) { a[i] = i; b[i] = 2 * i; }
  add<<<(n + 255) / 256, 256>>>(a, b, c, n);
  cudaError_t e = cudaDeviceSynchronize();
  int bad = 0; for (int i = 0; i < n; i++) if (c[i] != 3.f * i) bad++;
  int rt; cudaRuntimeGetVersion(&rt);
  printf("err=%d mismatches=%d runtime=%d\n", (int)e, bad, rt);
  return e != cudaSuccess || bad;
}
EOF
nvcc -arch=sm_72 -O2 vadd.cu -o vadd && ./vadd && res vadd PASS || res vadd FAIL
