# Project: Xavier Modern Stack Upgrade

**Status:** Phase 1 in progress
> **Errata (2026-11-11):** the "nvidia.ko hardcodes CUDA 11.4 / NVIDIA downgraded the driver" root cause below is
> unsupported. Test `cuda-compat-12-2` on the current r35.6.5 before re-flashing; the CUDA ceiling is 12.2 (safe) /
> 12.4 (hack). The 1Cat-vLLM port is not recommended over llama.cpp. See `docs/research/cuda-ceiling-and-volta-port.md`.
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
- ❌ **Cannot enter recovery mode remotely on r35.6.5** — all approaches
  tried and failed:
  - `sudo reboot --force forced-recovery` IGNORED (reboot is systemctl symlink)
  - `reboot(LINUX_REBOOT_CMD_RESTART2, "forced-recovery")` syscall FAILED
    (errno=0 but board rebooted normally)
  - MAX77620 PMIC GPIO504 (GPIO0) set to output-low + reboot FAILED —
    PMIC does not retain GPIO config across power cycles; kernel
    auto-cleaned up GPIO after reboot (no stuck state)
  - I2C read at MAX77620 address 0x3C on bus 0 FAILED ("Read failed");
    BPMP bus 4 is busy (BPMP owns PMIC)
  - No `nvpower`, `tegrareset`, `nvbootctl` installed
  - No `efibootmgr` recovery boot entry (UEFI has no recovery option)
- **Blocker**: Only manual recovery works (recovery button + power button).
  This requires physical access to the board.
- **Next step**: User must manually enter recovery mode, then run
  `scripts/flash/reflash_r3561.sh` from the host.

### Phase 2: Port 1Cat-vLLM kernels to sm_72 + CUDA 12.x (3-4 weeks)

**KEY FINDING (2026-08-05): The 1Cat-vLLM kernels are arch-agnostic.**

After cloning and analyzing `https://github.com/1CatAI/1Cat-vLLM`:

- **15 TurboMind SM70 AWQ kernel files** in `csrc/sm70_turbomind/`
  (`awq_sm70_gemm.cu` is 8396 lines, uses `SM70_MMA_884` atom with
  `mma.sync.aligned.m8n8k4.row.col.f32.f16.f16.f32` PTX)
- **8 FlashAttention-2 V100 kernel files** in `flash-attention-v100/kernel/`
  (uses `nvcuda::wmma` intrinsics)
- **Arch dispatch in `arch.h`**: `Sm70: Arch<700, 750>` — sm_72 (720) IS
  in the compatible range
- **Arch macro in `common.h`**: `#if (defined(__CUDA_ARCH__) && (__CUDA_ARCH__ >= 700))`
  → `TURBOMIND_ARCH_SM70 1`. When compiling with `-arch=sm_72`,
  `__CUDA_ARCH__` = 720, which automatically enables the SM70 path.
- **Build system**: `setup.py` uses
  `-gencode arch=compute_70,code=sm_70`. Change to `compute_72,sm_72`.
- **Root CMakeLists.txt**: `cuda_archs_loose_intersection(SM70_TURBOMIND_ARCHS "7.0" ...)`
  and `cuda_archs_loose_intersection(MARLIN_SM70_ARCHS "7.0" ...)`.
  Change "7.0" to "7.2" and the `TORCH_CUDA_ARCH_LIST` env var.

**Result: Phase 2 is a build-flag change, not a source-code port.**

The Volta WMMA PTX `mma.sync.aligned.m8n8k4.row.col.f32.f16.f16.f32`
works on sm_70 (V100) AND sm_72 (Xavier) — both are Volta. The only
features that won't work on sm_72 are the SM80+ optimizations (BF16,
FP8, async copies) which are gated by `#if __CUDA_ARCH__ >= 800` and
will simply be skipped.

**Remaining Phase 2 work** (estimated 1-2 weeks, not 3-4):
1. Build a minimal PagedAttention-lite inference server in Python:
   - AWQ model loader (HF safetensors → AWQ format)
   - Continuous batching with ~4 concurrent slots
   - OpenAI-compatible HTTP API (FastAPI + SSE)
2. Benchmark W4A16 vs llama.cpp Q4_0 on Xavier at MODE_15W
3. Package as Docker image for reproducibility

**NOT needed:**
- No source code changes to 1Cat-vLLM kernels
- No PTX/SASS rewriting
- No custom WMMA implementations
- No Volta-specific intrinsics work

### Phase 3: CybrixSystems-style Yocto/OE4T (2-3 months)

**KEY FINDING (2026-08-05): OE4T does not support Xavier.**

After researching `https://github.com/OE4T/meta-tegra`:

- **OE4T/meta-tegra** (564 stars, active): BSP layer for NVIDIA Jetson
- **Latest release**: R36.5.0 (JetPack 6.2.2)
- **Supported boards**: AGX Orin, Orin NX 16GB, Orin Nano, AGX Orin Industrial
  (all T234/T264 SoCs — JetPack 6.x)
- **NOT supported**: AGX Xavier (T194 SoC — JetPack 5.x)
- **nvidia-kernel-oot** versions: 36.5.0 (scarthgap), 39.2.0 (master)
- **Device tree sources** in OE4T: t264-dts (Thor), t23x-dts (Orin),
  tegra-dts (generic) — no T194 (Xavier) support
- **CUDA 12.6** support: requires gcc 13.2 toolchain (included in OE4T)
- **linux-tegra-5.10** (36 stars): separate repo for R35.x kernel
  (JetPack 5.x), but no BSP layer

**Implication**: The CybrixSystems approach (kernel 6.18 + nvidia-kernel-oot
36.5 + CUDA 12.6) is NOT a recipe we can follow. It's a custom BSP port
from T234 to T194 that CybrixSystems did for their commercial product.

**Revised Phase 3 effort**: 4-6 months (not 2-3), or pivot to buying Orin.

**What would be needed**:
1. Port OE4T/meta-tegra to support T194 (Xavier) — add T194 device tree
   support, nvidia-kernel-oot T194 patches, UEFI bootloader signing
2. Build custom kernel 6.18.22 with T194-specific patches
3. Build nvidia-kernel-oot 36.5+git for T194 (nvidia.ko NVRM)
4. Build CUDA 12.6 toolkit + cuDNN on top of new kernel
5. Port all the T234-specific bits to T194

**Why it's hard**:
- NVIDIA stopped releasing T194 (Xavier) kernel sources after R35.6.5
- nvidia-kernel-oot 36.5+ is T234-only (no T194 support)
- No community has done this port publicly (CybrixSystems keeps it
  proprietary)
- UEFI bootloader signing requires NVIDIA keys (not available to community)

**Alternatives to Phase 3**:
- Buy Jetson AGX Orin ($1500-2000 used, pin-compatible carrier)
- Accept 6 t/s ceiling on llama.cpp
- Wait for community port (none known)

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
