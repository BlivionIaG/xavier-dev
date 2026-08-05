# Post-Recovery Runbook: r35.6.5 → r35.6.1 Re-flash

**Audience:** User (user) doing the manual recovery + re-flash
**Time:** 1-2 hours of active work + 4-8 hours of unattended PyTorch build
**Risk:** Medium (re-flash wipes NVMe, but scripts are idempotent and tested)

---

> **Skip the manual phase-by-phase commands? Just run the orchestrator.**
> After Phase 1 completes (board boots on r35.6.1, SSH works):
> ```bash
> bash scripts/run_all_on_xavier.sh
> ```
> That one command runs post-flash + PyTorch build + AWQ kernel build +
> model download + server start + benchmark. Every step is idempotent
> (skips completed work) and logs to `/tmp/xavier_lite_setup_*.log`.
> Total wall-clock: 5-10 hours (mostly unattended).
> The rest of this runbook is for users who want finer control.

---

## Phase 0: Manual Recovery (5 minutes)

The board is currently on r35.6.5. The driver reports CUDA 11.4, which
blocks CUDA 12.x runtime. We need to re-flash to r35.6.1 (JP5.1.5), which
reports CUDA 12.2/12.4/12.5 (confirmed by corupta's builds).

**Remote recovery is impossible** (r35.6.5 ignores `forced-recovery`; PMIC
GPIO/I2C approaches failed). The ONLY way is:

1. **Power off the board:**
   ```bash
   ssh user@192.0.2.10 'sudo poweroff'
   ```
   Or hold the power button for 10 seconds.

2. **Hold the recovery button** (middle button on the dev kit).

3. **Press the power button** while holding recovery.

4. **Release the recovery button** after 2 seconds.

5. **Verify on the host** that the board is in recovery mode:
   ```bash
   lsusb | grep -i nvidia
   # Should show: Bus XXX Device XXX: ID 0955:7019 NVIDIA Corp. APX
   ```

If you see the APX device, proceed to Phase 1.

---

## Phase 1: Re-flash (15-30 minutes)

All commands run from the **host** machine (not the Jetson).

```bash
# Verify recovery mode
lsusb | grep -i nvidia
# Expected: NVIDIA Corp. APX (0955:7019)

# Run the re-flash script (all checks + flash in one go)
cd /home/user/Projects/infrastructure/xavier
bash scripts/flash/reflash_r3561.sh
```

The script will:
1. Verify recovery mode (APX device present)
2. Run `l4t_initrd_flash.sh` with r35.6.1 BSP
3. Flash bootloader to eMMC, rootfs to NVMe
4. Wait for board to come back up
5. Verify `/etc/nv_tegra_release` reports R35.6.1

**If the script fails:** check the console output. Common issues:
- USB cable not connected (APX device missing)
- BSP extraction incomplete (re-run `tar -xjf`)
- extlinux.conf mismatch (re-check `BootOrderNvme.dtbo`)

---

## Phase 2: Post-Flash Configuration (20-30 minutes)

SSH into the board (hostname will be `xavier-board` or similar):

```bash
ssh user@192.0.2.10
# <REDACTED_PASSWORD> (if SSH key not yet installed)
```

Run the post-flash setup script:

```bash
sudo bash /home/user/Projects/infrastructure/xavier/scripts/post-install/post_flash_r3561.sh
```

This script will:
1. Verify R35.6.1 (CUDA driver should report 12.x)
2. Resize rootfs to fill NVMe (458 GB)
3. Reboot (needed for rootfs resize)
4. Re-apply NOPASSWD sudo
5. Install CUDA 12.4 toolkit
6. Run deviceQuery to verify CUDA 12.4 works

**Expected deviceQuery output:**
```
CUDA Device Query (Runtime API) version (CUDART static linking)
Detected 1 CUDA Capable device(s)
Device 0: "Xavier"
  CUDA Driver Version / Runtime Version          12.4 / 12.4
  CUDA Capability Major/Minor version number:    7.2
  Total amount of global memory:                 30991 MBytes
Result = PASS
```

---

## Phase 3: Re-install llama.cpp (15 minutes)

The old llama.cpp binaries (compiled against CUDA 11.4) need rebuilding
against CUDA 12.4:

```bash
# From the host
cd /home/user/Projects/infrastructure/xavier
ansible-playbook -i ansible/inventory/hosts.yml ansible/playbooks/build_llama_cpp.yml
```

Or manually:
```bash
ssh user@192.0.2.10
sudo /opt/llama.cpp/build_clean.sh  # if exists
cd /opt/llama.cpp
cmake -B build -DGGML_CUDA=ON -DCMAKE_CUDA_ARCHITECTURES=72 \
      -DGGML_NATIVE=ON -DGGML_LLAMAFILE=ON -DCMAKE_BUILD_TYPE=Release
cmake --build build --config Release -j8
sudo cp build/bin/llama-{cli,bench,server} /usr/local/bin/
```

Verify:
```bash
/usr/local/bin/llama-cli --version
# Should show new build with CUDA 12.4
/usr/local/bin/llama-bench --model ~/.cache/huggingface/.../gemma-4-12b-it-qat-q4_0.gguf ...
# Verify GPU offload works (-ngl 99)
```

---

## Phase 4: Build PyTorch 2.7+ (4-8 hours unattended)

PyTorch needs to be built from source against CUDA 12.4. The build
takes 4-8 hours on Xavier (MODE_15W).

```bash
ssh user@192.0.2.10
bash /home/user/Projects/infrastructure/xavier/scripts/post-install/build_pytorch.sh
```

**This will take several hours. Run it overnight or while you do other work.**

Expected output at the end:
```
=== Verify PyTorch on Xavier GPU ===
PyTorch version: 2.7.1
CUDA available: True
CUDA version: 12.4
Device name: Xavier
Compute capability: 7.2
SUCCESS: PyTorch 2.7.1 works on Xavier GPU
```

If the build fails, common issues:
- Out of disk space (need ~10 GB free during build)
- Out of memory (Xavier has 32 GB shared, build uses ~8 GB)
- Missing dependencies (check apt-get install output)

---

## Phase 5: Re-download Model (5 minutes)

The HF cache was wiped by the re-flash. Re-download Gemma 4 12B:

```bash
ssh user@192.0.2.10
huggingface-cli download google/gemma-4-12b-it-qat-q4_0-gguf
# Also download an AWQ model for Phase 2 testing
huggingface-cli download Qwen/Qwen2.5-7B-Instruct-AWQ
```

---

## Phase 6: Build 1Cat-vLLM AWQ Kernels for sm_72 (30-60 minutes)

The 1Cat-vLLM kernels are arch-agnostic (Volta WMMA works on sm_70 and
sm_72). Just the build flag changes from compute_70 to compute_72.

```bash
ssh user@192.0.2.10
bash /home/user/Projects/infrastructure/xavier/scripts/post-install/build_awq_kernels.sh
```

This script:
1. Clones 1Cat-VLLM
2. Patches `setup.py` and `CMakeLists.txt` to use `compute_72/sm_72`
3. Builds FlashAttention-2 V100 for sm_72
4. Builds AWQ GEMM (TurboMind SM70) for sm_72
5. Verifies `HAS_KERNELS = True`

---

## Phase 7: Benchmark (10 minutes)

Compare xavier_lite W4A16 vs llama.cpp Q4_0:

```bash
ssh user@192.0.2.10
bash /home/user/Projects/infrastructure/xavier/scripts/llm/bench_xavier_lite_vs_llama.sh
```

Results saved to `docs/research/benchmarks/xavier_lite_vs_llama_cpp-<date>.txt`.

Expected: 2-3× llama.cpp throughput at 4 concurrent slots.

---

## Phase 8: Start the xavier_lite Server

```bash
ssh user@192.0.2.10
python3 -m xavier_lite.server.app --model Qwen/Qwen2.5-7B-Instruct-AWQ --port 8000
```

Test it:
```bash
curl -X POST http://192.0.2.10:8000/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "Qwen/Qwen2.5-7B-Instruct-AWQ",
    "messages": [{"role": "user", "content": "Hello!"}],
    "max_tokens": 100
  }'
```

Check metrics:
```bash
curl http://192.0.2.10:8000/metrics
# Prometheus text format
```

---

## Quick Reference: Key Paths

| Path | Purpose |
|------|---------|
| `~/l4t-r3561/Linux_for_Tegra/` | r35.6.1 BSP (extracted, ready to flash) |
| `~/l4t/Linux_for_Tegra/` | r35.6.5 BSP (old, no longer needed) |
| `~/1Cat-VLLM/` | 1Cat-VLLM clone (for kernel build) |
| `~/.cache/huggingface/` | HF model cache (wiped by re-flash) |
| `/usr/local/cuda-12.4/` | CUDA 12.4 toolkit (installed by post_flash_r3561.sh) |
| `/opt/pytorch/` | PyTorch build (installed by build_pytorch.sh) |
| `/opt/llama.cpp/` | llama.cpp build (installed by build_llama_cpp.yml) |

## Quick Reference: Key Commands

```bash
# Check L4T version
cat /etc/nv_tegra_release

# Check CUDA version
/usr/local/cuda-12.4/bin/nvcc --version

# Check power mode (should be MODE_15W)
sudo nvpmodel -q

# Check GPU
nvidia-smi 2>/dev/null || tegrastats --interval 1000

# Check PyTorch
python3 -c "import torch; print(torch.__version__, torch.cuda.is_available())"
```

## Troubleshooting

| Symptom | Likely Cause | Fix |
|---------|--------------|-----|
| APX device not in lsusb | Board not in recovery mode | Hold recovery button during power-on |
| Flash fails "device not found" | USB cable issue | Check USB-C cable, try different port |
| nvcc not found | CUDA not installed | Run `post_flash_r3561.sh` |
| PyTorch can't find CUDA | PyTorch built against wrong CUDA | Rebuild PyTorch with `build_pytorch.sh` |
| llama-bench OOM | Model too large for KV cache | Use smaller model or fewer GPU layers |
| AWQ kernel build fails | Missing dependencies | Check cmake/nvcc paths |
| xavier_lite server crashes on startup | Model path wrong | Check `config.model.model_path` |

## Rollback Plan

If the re-flash breaks something, you can re-flash back to r35.6.5:

```bash
# Download r35.6.5 BSP (similar to r35.6.1)
wget https://developer.download.nvidia.com/embedded/l4t/r35_release_v6.5/release/Jetson_Linux_R35.6.5_aarch64.tbz2
wget https://developer.download.nvidia.com/embedded/l4t/r35_release_v6.5/Tegra_Linux_Sample-Root-Filesystem_R35.6.5_aarch64.tbz2
# Extract and flash with the same procedure
```

The r35.6.5 BSP and flash script are recoverable from NVIDIA's archive.
