# Project: Xavier Modern Stack Upgrade

**Status:** Phase 1 in progress
**Started:** 2026-08-05
**Target:** Run modern LLM inference frameworks (1Cat-vLLM, vLLM, SGLang) natively on Jetson AGX Xavier
**Hardware ceiling:** sm_72 (Volta), 32 GB unified LPDDR4, L4T 35.6.5

---

## Problem statement

The Jetson AGX Xavier is stuck on JetPack 5.1.7 (L4T 35.6.5, Ubuntu 20.04, CUDA 11.4).
NVIDIA has dropped Xavier support in JetPack 6+ (Orin-only). The Xavier is
pin-compatible with AGX Orin at the carrier board level, but the user wants
to maximize the existing hardware before spending $1,500-2,000 on a module
swap.

The 1CatAI/1Cat-vLLM project (the only active open-source engine for Volta
GPUs) requires CUDA 12.8 + Python 3.12 + PyTorch 2.10. None of these are
available on the stock JetPack 5.1.7.

## Three-phase plan

### Phase 1: JP5 + CUDA 12.2 userland upgrade (1 week)

**STATUS: PIVOT — re-flash r35.6.5 → r35.6.1** (2026-08-05)

- ✅ Installed CUDA 12.2 toolkit (nvcc 12.2.140, headers, dev libs) at
  `/usr/local/cuda-12.2/`. nvcc compiles for sm_72 successfully.
- ✅ Reverted `/etc/alternatives/cuda` → 11.4 (llama.cpp still works, links
  against `libcudart.so.11.0`).
- ❌ **CUDA 12.2 runtime FAILS on r35.6.5**: `cuDriverGetVersion()` returns
  **11040 (CUDA 11.4)**. The L4T r35.6.5 `nvidia.ko` reports CUDA 11.4
  compatibility. Vector add: 1024/1024 errors.
- 🔍 **KEY DISCOVERY (corupta/jetson-containers-jp5)**: On JetPack 5.1.5
  (r35.6.1), the same R535-based Tegra driver reports CUDA 12.2/12.4/12.5.
  corupta successfully runs `deviceQuery` with
  `CUDA Driver Version / Runtime Version 12.4 / 12.4` and built PyTorch
  2.7.1 + cuDNN 9.10 + TensorRT 8.6 on Xavier. CUDA 12.6+ fails even on
  r35.6.1 (803 error).
- **Root cause**: NVIDIA downgraded the CUDA version target in the Tegra
  R535 driver build between r35.6.1 (CUDA 12.2) and r35.6.5 (CUDA 11.4).
  This is a deliberate regression, not a hardware limitation.
- **Pivot**: Re-flash from r35.6.5 (JP5.1.7) to r35.6.1 (JP5.1.5) to get
  CUDA 12.2/12.4/12.5 support. The flash scripts in `scripts/flash/` are
  already configured for this — we just need to use the r35.6.1 BSP
  instead of r35.6.5.
- **Effort**: ~1-2 hours re-flash + post-install scripts. Keeps all
  existing optimizations (rootfs resize, NOPASSWD sudo, HF cache, etc.).

**STATUS: BLOCKED on manual recovery mode (2026-08-05)**

- ✅ r35.6.1 BSP downloaded (BSP 762 MB, rootfs 1.4 GB) and extracted to
  `~/l4t-r3561/Linux_for_Tegra/`
- ✅ SHA-256: BSP `9ea28477...6d6d41`, rootfs `9b8ec880...34b0dca`
- ✅ `BootOrderNvme.dtbo` overlay present in r35.6.1 BSP (no patch needed)
- ✅ `flash_l4t_external.xml` identical between r35.6.1 and r35.6.5
- ✅ Flash script ready: `scripts/flash/reflash_r3561.sh`
- ❌ **Cannot enter recovery mode remotely on r35.6.5**:
  - `reboot` is a symlink to `systemctl` (standard systemd, no `forced-recovery`)
  - No `nvpower`, `tegrareset`, `nvbootctl` installed
  - No sysfs entry for recovery mode
  - `sudo reboot --force forced-recovery` was IGNORED — board rebooted
    normally to r35.6.5 (not recovery mode)
- **Blocker**: Only manual recovery works (recovery button + power button).
  This requires physical access to the board.
- **Next step**: User must manually enter recovery mode, then run
  `scripts/flash/reflash_r3561.sh` from the host.

### Phase 2: Port 1Cat-vLLM kernels to sm_72 + CUDA 12.2 (3-4 weeks)

- Extract the valuable parts of 1Cat-vLLM: TurboMind SM70 AWQ kernels +
  FlashAttention-2 V100 kernels.
- Adapt for sm_72 (same Volta family, INT8 addition) + CUDA 12.2.
- Build a minimal PagedAttention-lite inference server in Python:
  - AWQ model loader (HF safetensors → AWQ format)
  - Continuous batching with ~4 concurrent slots
  - OpenAI-compatible HTTP API (FastAPI + SSE)
- **Result:** 2-3× llama.cpp throughput with W4A16 models and concurrency.

### Phase 3: CybrixSystems-style Yocto/OE4T (2-3 months)

- Custom kernel 6.18.22 with T194-specific patches (Xavier is T194 SoC)
- nvidia-kernel-oot 36.5+git (provides nvidia.ko NVRM)
- CUDA 12.6 + cuDNN userland
- Reference: https://www.linkedin.com/posts/mateusz-krawczuk-9417936b_nvidia-jetson-llm-activity-7456810439998357505-oOH5
- **Result:** Full modern AI stack on Xavier. vLLM/SGLang/1Cat-vLLM run natively.

## Timeline

| Phase | Duration | Deliverable |
|-------|----------|-------------|
| 1 | 1 week | CUDA 12.2 + PyTorch 2.6+ working |
| 2 | 3-4 weeks | W4A16 inference server with concurrency |
| 3 | 2-3 months | CUDA 12.6 + kernel 6.18, all modern frameworks |

**Total: 3-4 months for the full upgrade.**

## Risk assessment

| Risk | Likelihood | Mitigation |
|------|------------|------------|
| CUDA 12.2 install breaks 11.4 llama.cpp | Medium | Install to /usr/local/cuda-12.2/, keep /usr/local/cuda → 11.4, verify after install |
| PyTorch 2.6 build fails | High (build from source is fragile) | Use containerized build if host fails |
| sm_72 kernel work doesn't match sm_70 | Low | Same Volta family, WMMA instructions are identical |
| Phase 3 custom kernel breaks boot | High | Keep L4T 5.10 as fallback, dual-boot entry in extlinux.conf |

## References

- [CybrixSystems Yocto build on Xavier (CUDA 12.6, kernel 6.18)](https://www.linkedin.com/posts/mateusz-krawczuk-9417936b_nvidia-jetson-llm-activity-7456810439998357505-oOH5)
- [corupta/jetson-containers-jp5 (CUDA 12.4, PyTorch 2.7, Ubuntu 22.04)](https://github.com/corupta/jetson-containers-jp5)
- [1CatAI/1Cat-vLLM (V100/sm_70 AWQ + FlashAttention-2)](https://github.com/1CatAI/1Cat-vLLM)
- [NVIDIA forum: CUDA 12.2 on JetPack 5](https://forums.developer.nvidia.com/t/install-pytorch-2-6-and-torchvision-0-21/330918)
- [Connect Tech Xavier EOL notice (July 2026)](https://connecttech.com/jetson-xavier-eol-migration-guide/)
- [JetPack 5.1.7 release notes (L4T 35.6.5, final Xavier release)](https://developer.nvidia.com/embedded/jetpack-sdk-517)
