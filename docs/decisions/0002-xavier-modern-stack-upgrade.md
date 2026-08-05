# ADR-0002: Upgrade Xavier to modern CUDA/PyTorch via three-phase plan

- **Status:** Accepted
- **Date:** 2026-08-05
- **Deciders:** user (hardware owner), Sisyphus (agent)

## Context

The Jetson AGX Xavier (sm_72, Volta) is stuck on JetPack 5.1.7 (L4T 35.6.5,
Ubuntu 20.04, CUDA 11.4). NVIDIA has dropped Xavier support in JetPack 6+
(Orin-only). The module is EOL'd by Connect Tech (last buy July 2026).

Current state: llama.cpp at 6 t/s gen (MODE_15W), no concurrency, 460 GB
free disk, 32 GB shared memory. Working setup, but limited by lack of
modern frameworks.

Goal: Run modern LLM inference frameworks natively on the Xavier. The
primary target is 1CatAI/1Cat-vLLM (the only active open-source engine for
Volta, requires CUDA 12.8 + Python 3.12 + PyTorch 2.10).

Alternative: buy a Jetson AGX Orin ($1,500-2,000 used) for native JetPack 6
support. This is the "clean" path but requires new hardware.

## Decision

Pursue a three-phase software upgrade of the existing Xavier:

1. **Phase 1 (1 week):** **Re-flash from r35.6.5 (JP5.1.7) to r35.6.1
   (JP5.1.5)** to get CUDA 12.2/12.4/12.5 driver support. Install CUDA
   12.4 toolkit + cuDNN 9.10. Build PyTorch 2.7+ from source (corupta
   confirmed this works on r35.6.1).

2. **Phase 2 (3-4 weeks):** Port 1Cat-vLLM's sm_70 AWQ + FlashAttention-2
   kernels to sm_72 + CUDA 12.2. Build a minimal "vLLM-lite" inference
   server for W4A16 models with concurrency.

3. **Phase 3 (2-3 months):** Build a CybrixSystems-style custom stack
   (Yocto/OE4T, kernel 6.18, CUDA 12.6) to run full 1Cat-vLLM natively.

### Phase 1 pivot (2026-08-05)

Originally Phase 1 planned to install CUDA 12.2 on top of the r35.6.5
L4T (keeping the 11.4 driver). Testing revealed the r35.6.5
`nvidia.ko` reports CUDA driver version **11.4** (hardcoded), blocking
CUDA 12.2 runtime with `"CUDA driver version is insufficient for CUDA
runtime version"`.

Research into [corupta/jetson-containers-jp5](https://github.com/corupta/jetson-containers-jp5)
revealed that on **r35.6.1** (JP5.1.5), the same R535-based Tegra
driver reports CUDA **12.2/12.4/12.5**. corupta successfully built
PyTorch 2.7.1 + cuDNN 9.10 + TensorRT 8.6 + LMDeploy on Xavier with
CUDA 12.4 on r35.6.1. NVIDIA downgraded the CUDA version target in
the Tegra R535 driver build between r35.6.1 and r35.6.5.

**Pivot:** re-flash from r35.6.5 to r35.6.1. CUDA 12.2 toolkit is
already installed on the current board (will persist on the NVMe
rootfs if we use the same rootfs, or will need re-install). The
nvcc 12.2 install at `/usr/local/cuda-12.2/` is reusable.

**Why not just use the r35.6.1 nvidia.ko on r35.6.5?** Too risky —
the nvidia.ko depends on kernel ABI and other Tegra-specific modules.
If it doesn't load, the board is bricked (no display, no SSH). Re-flash
is the safe path.

**Effort:** 1-2 hours re-flash + post-install scripts + re-install
llama.cpp + re-download model (~7 GB). The flash scripts in
`scripts/flash/` are already configured for the correct procedure;
only the BSP version changes.

## Consequences

### Phase 1 outcome (2026-08-05): BLOCKED

CUDA 12.2 toolkit installed and compiles for sm_72, but the L4T 35.6.5
`nvidia.ko` reports CUDA driver version 11.4 (11040). CUDA 12.2 runtime
refuses to initialize: `"CUDA driver version is insufficient for CUDA
runtime version"`. The driver version is hardcoded in the proprietary
kernel module and cannot be changed without replacing the driver.

There is no newer L4T for Xavier (EOL by Connect Tech July 2026, dropped
from JetPack 6+ by NVIDIA). The only ways to get CUDA 12.x runtime on
Xavier are:
1. Replace `nvidia.ko` with a newer build (Phase 3 custom BSP)
2. Buy a Jetson AGX Orin (pin-compatible, native CUDA 12.x)

### Positive
- nvcc 12.2 is available for compilation (useful for Phase 3)
- Each remaining phase produces a usable improvement
- Phase 2's kernel porting work is reusable by other Xavier/Volta users
- Phase 3 would make the Xavier competitive with Orin for LLM inference

### Negative
- Phase 1 cannot deliver as planned (driver blocks runtime)
- Phase 2 cannot start without a CUDA 12.x runtime (PyTorch 2.6+ needs it)
- Phase 3 is a 2-3 month project with significant risk (custom BSP)
- Total investment: 2-3 months vs. $1,500-2,000 for Orin

### Mitigations
- Keep nvcc 12.2 toolkit installed (4.2 GB) for Phase 3
- Phase 2 deferred until Phase 3 (or Orin) provides CUDA 12.x runtime
- Phase 3: keep L4T 5.10 kernel as a dual-boot fallback

## Alternatives considered

- **Buy Orin (rejected for now, under review):** clean solution with
  native CUDA 12.x support. $1,500-2,000 used. Revisit if Phase 3 fails.
- **Stay on llama.cpp (current):** works today at 6 t/s gen, no
  concurrency. Hard ceiling for target use cases.
- **corupta/jetson-containers-jp5 (deferred):** claims CUDA 12.4 on JP5.
  Need to verify how they bypass the driver version check before
  adopting.
- **Phase 3 custom BSP (accepted path forward):** build newer nvidia.ko
  (R555/R560) against custom kernel. 2-3 months.

## References

- [Project roadmap](../projects/xavier-modern-stack.md)
- [corupta/jetson-containers-jp5 (CUDA 12.4, PyTorch 2.7)](https://github.com/corupta/jetson-containers-jp5)
- [CybrixSystems Yocto build (CUDA 12.6)](https://www.linkedin.com/posts/mateusz-krawczuk-9417936b_nvidia-jetson-llm-activity-7456810439998357505-oOH5)
- [Connect Tech Xavier EOL](https://connecttech.com/jetson-xavier-eol-migration-guide/)
