# 11 - Open-source GPU compute and graphics stack for GV11B (AGX Xavier)

Date: 2026-11-11. Author: OpenStackResearch (read-only research; no board, no build-host, no reboot).
Convention: **[VERIFIED]** = fetched or parsed this session (URL/path given). **[INFERENCE]** = reasoned, not observed. Effort is in person-days (pd) for one engineer with coding agents; agents speed typing, not hardware bring-up. Context: charter `docs/projects/omarchy-xavier.md` (direction 2026-11-11: build or port an open CUDA layer/driver if needed, "up to date with fewer vulnerabilities"), reports 03/04/05, `docs/research/cuda-ceiling-and-volta-port.md`. Reports 09/10/12 did not exist when written; the only peer output read is Track C's pinned series (`xavier_os/kernel-mainline/{versions.env,patches/oot/series,fragments/30-gpu-oot.config}`).

## 0. Verdict

| Question | Verdict |
|---|---|
| Open kernel driver for GV11B today? | **Yes: `nvgpu`** (MIT core + GPLv2 glue, NVIDIA-maintained; GV11B still present in the R39.2.1 tree of 2026-08-11). The kernel-side problem is maintenance, not absence. |
| Mainline `nouveau` on GV11B? | **No, and nobody is working on it.** Last GV11B nouveau patch traffic: NVIDIA's Thierry Reding, 2019-09 to 2020-07. Finishing it: 120-300 pd, high risk. |
| NVIDIA `open-gpu-kernel-modules`? | **Not applicable**: Turing+ only (needs GSP). Xavier has none. |
| Open Vulkan compute (NVK/NAK) on Volta? | **Compiler and Vulkan layer exist** (NVK conformant on Titan V since 2025-04; NAK has `sm70`; Mesa maps GV11B's chip id to SM72). **Missing: a Tegra kernel-mode backend.** An `nvkmd` backend over nvgpu ioctls: 25-100 pd. |
| Open CUDA-API layer for NVIDIA GPUs | **Does not exist** (every candidate targets AMD/Intel/SPIR-V). New building block (Mesa 26.2, 2026-06): NVK can **import and launch NVIDIA-compiled cubins** (`VK_NVX_binary_import`), which makes a driver-API subset for nvcc-built `sm_72` binaries a bounded research project: 65-140 pd beyond Vulkan. |
| Pragmatic substitute | **llama.cpp Vulkan backend.** Other Volta cards: token generation 97-100% of CUDA, prompt processing 30-46% (no tensor cores via Vulkan; NVK has no cooperative-matrix before Turing). |
| GPU-accelerated Hyprland | **Blocked** (no DRM render node, dma-buf/sync path). Not a 12-month item. |

**Realistic for one engineer plus agents** [INFERENCE; tables in section 5]:

| Horizon | Realistic | Not realistic |
|---|---|---|
| 3 months | M0 (closed CUDA userland on forward-ported nvgpu, Track C), M1 sandboxing, measured llama.cpp Vulkan vs CUDA on the stock proprietary Tegra Vulkan driver, NVK building on aarch64, `nvkmd_nvgpu` prototype that enumerates the device and allocates memory | any open-stack compute result |
| 6 months | NVK over nvgpu runs Vulkan compute; llama.cpp Vulkan produces correct tokens on an open userland (only firmware closed); downstream patch or Mesa MR | CUDA parity, graphics |
| 12 months | Maintained open Vulkan inference stack (M2); prototype `libcuda` subset launching nvcc-built sm_72 cubins (vector add, some llama.cpp kernels) | PyTorch, cuBLAS/cuDNN, PTX JIT, nouveau-GV11B, GPU Wayland |

Do not make "replace CUDA" a milestone. The milestone is: *shrink the closed userland that touches the GPU, with a measured fallback.*

## 1. Kernel side

### 1.1 nouveau on Tegra [VERIFIED 2026-11-11]

- torvalds/linux master `nvkm/engine/device/base.c`: Tegra chip tables `nv13b_chipset` (GP10B) plus GM20B/GK20A; Volta only as `nv140_chipset` (GV100, PCIe dGPU with `gv100_gsp_new`, `gv100_devinit`, SEC2 ACR). **No `0x15b` (GV11B), no `0x17b` (GA10B).** `nouveau_platform.c` matches only `nvidia,gk20a|gm20b|gp10b`. `tegra194.dtsi` has `nvidia,gv11b` at `gpu@17000000`; nothing binds it (report 04 s1.5). GV11B's chip id is `0x15B` (`NVGPU_GPUID_GV11B`, nvgpu `gk20a.h`).
- linux-firmware `WHENCE`: `nvidia/{gk20a,gm20b,gp10b,gv100,tu102,...}`, "Licence: Redistributable. See LICENCE.nvidia". **No `nvidia/gv11b`.**
- Tegra nouveau work today is for older SoCs: Aaron Kling, GP10B reclocking (2025-08-22, [Phoronix](https://www.phoronix.com/news/Nouveau-GP10B-Reclocking): "starting with Tegra186 gpu clock handling is done by the bpmp") and Tegra devfreq (2025-09); Sasha Levin, GM20B fuse-clock series (2026-10-13..16, [nouveau list](https://www.mail-archive.com/nouveau@lists.freedesktop.org/msg54454.html)).
- GV11B history: Reding's six "Preparatory work for GV11B support" patches (2019-09-16): GV11B "is the first Tegra incarnation of the GPU where the aperture really matters ... I have not made much progress on secboot support yet" ([dri-devel](http://www.mail-archive.com/dri-devel@lists.freedesktop.org/msg279213.html)); RFC "Make BAR1 support optional" (2019-11-08); DT binding and `arm64: tegra: Add the GPU on Tegra194` (2020-07-16, [lkml](http://lists.infradead.org/pipermail/linux-arm-kernel/2020-July/586023.html)). Phoronix 2019-09-17: NVIDIA's Tegra nouveau work follows "customer demand/requirements" and "don't expect the open-source support to be particularly useful". I found no later GV11B patch.

### 1.2 How far is nouveau from GV11B? [INFERENCE from chip tables and nvgpu sources]

| Subdev | Reusable base | GV11B gap |
|---|---|---|
| core, instmem, timer, fuse, top, bus | `nv13b_chipset` entries | none expected |
| clk | `gp10b_clk_new` (BPMP does the work from Tegra186 on) | confirm Tegra194 gpcclk id; low |
| mc, privring, ltc, fb | `gp10b_*` | Volta register deltas (MIT `hw/gv11b` headers in nvgpu), aperture fields |
| mmu, fault | `gv100_mmu_new`, `gv100_fault_new` | Tegra aperture, coherency, SMMU; medium |
| fifo, ce | `gv100_fifo_new`, `gv100_ce_new` (runlists, usermode doorbell) | no PCI BAR1/BAR2; medium |
| acr/secboot | GP10B ACR runs on the **PMU falcon**, GV100 ACR on **SEC2** | GV11B nvgpu ACR is PMU-bootstrapped (`acr->bootstrap_owner = FALCON_ID_PMU`; LS falcons FECS, GPCCS; PMU optional via `g->support_ls_pmu`; `acr_sw_gv11b.c`, R35.6.1 [VERIFIED]): gp10b-style bootstrap with Volta LS images; **high**: signed blobs, no debugger |
| gr | `gv100_gr_new`, `ctxgv100.c` | L4T ships GR context data as `NET?_img.bin` netlists, not nouveau's `sw_*.bin`: needs a netlist parser; **high** |
| bar, bios, devinit, disp, nvdec, sec2, vfn | dGPU only | drop or adapt |

Effort anchors. **GP10B in nouveau:** Alexandre Courbot (NVIDIA) posted 13 commits, **+676/-92 lines** (GitHub stats of the 2017-03-29 series: core, platform, gr, ibus, mc, fb, fifo, 4 secboot, msgqueue); merged for Linux 4.12 ([Phoronix 2017-04-08](https://www.phoronix.com/news/GP10B-GP107-DRM-Next), which says he "last week left the company"); the TX2 was announced 2017-03-07. It was cheap because Pascal dGPU support landed in the same cycle and GM20B secboot-on-PMU already existed. GV11B has no such head start in its Tegra-specific parts. **GB10:** David Airlie needed ~100 invasive patches to boot nouveau+NVK on DGX Spark (2026-09-08, [Phoronix](https://www.phoronix.com/news/Experiment-Nouveau-NVIDIA-GB10)). **My estimate for GV11B: 120-300 pd** for someone fluent in nvkm. Documentation helps: NVIDIA's [open-gpu-doc](https://github.com/NVIDIA/open-gpu-doc) has `manuals/volta/gv100` (dev_fifo, dev_mmu, dev_fault, dev_ram, dev_ctxsw, dev_usermode...), `classes/{compute,3d,dma-copy}` and a `Falcon-Security` page; class IDs match GV100 (`VOLTA_A 0xC397`, `VOLTA_COMPUTE_A 0xC3C0`, `VOLTA_DMA_COPY_A 0xC3B5`, nvgpu `class.h`).

### 1.3 Firmware and license [VERIFIED: unpacked `nvidia-l4t-firmware_35.6.5-20260701022834_arm64.deb`, repo.download.nvidia.com/jetson/t194, 2026-11-11]

`/lib/firmware/gv11b/` (bytes): `acr_ucode_prod.bin` 24832, `acr_ucode_dbg.bin` 24832, `pmu_bl.bin` 1280, `pmu_sig.bin` 108, `gpmu_ucode.bin` 97168, `gpmu_ucode_image.bin` 96512, `gpmu_ucode_desc.bin` 656, `fecs.bin` 528, `fecs_sig.bin` 108, `gpccs.bin` 528, `gpccs_sig.bin` 108, `NETA..NETD_img.bin` ~100 KB each (same set as the 2022 listing at [threedots.ovh](https://threedots.ovh/blog/2022/05/nvidias-open-source-drivers)). Roles [INFERENCE from `acr_sw_gv11b.c` and names]: `acr_ucode_*` = NVIDIA-signed high-secure ACR (prod for fused boards); FECS/GPCCS = light-secure falcons loaded through it; `NET*` = per-SKU GR netlists.

License (package `copyright`): "NVIDIA Driver License Agreement". s1.1(d) allows distributing the software **"for use with operating system kernels distributed under ... an OSI-approved open source license ... provided that (i) the binary files thereof are not modified in any way ... and (ii) this Agreement is provided to each SOFTWARE recipient"**; s2.1 use only with NVIDIA-designed SoCs; s2.3 no modification of binary-form software. Consequences [INFERENCE, not legal advice]: (a) shipping the **unmodified `gv11b/*` files plus the EULA** is permitted, correcting report 03 s6 R7 and report 04's "blocked on redistributable firmware" for this package (other L4T debs stay fetch-at-build); (b) a nouveau port must **parse NVIDIA's blobs at load time**; shipping converted `sw_*.bin` files would be "modifying"; (c) only NVIDIA can add `nvidia/gv11b` to linux-firmware under `LICENCE.nvidia`.

### 1.4 `open-gpu-kernel-modules` does not cover Tegra iGPUs [VERIFIED]

[NVIDIA kernel_open README](https://download.nvidia.com/XFree86/Linux-x86_64/570.153.02/README/kernel_open.html): open modules "cannot support GPUs before Turing, because ... [they] depend on the GPU System Processor (GSP)"; Volta dGPUs use the proprietary `nvidia.ko`. Xavier's GV11B has no GSP. NVIDIA's *separate* Tegra display driver (`nvdisplay`, "opensrc-disp" in threedots.ovh) is what Track C's `cybrix-0007..0015` patches adapt to T194. Nova (Rust) is a Turing+ driver [INFERENCE: per its GSP-based design] and cannot cover Volta either.

### 1.5 `nvgpu` as the open kernel driver

- **License/shape [VERIFIED]:** generic code MIT (e.g. `acr_sw_gv11b.c`), Linux glue GPLv2; supports GM20B, GP10B, GV11B, GA10B; depends on nvmap and host1x; userland stays proprietary ([threedots.ovh](https://threedots.ovh/blog/2022/05/nvidias-open-source-drivers)).
- **It is alive on newer kernels [VERIFIED]:** JetPack 7.2 / L4T R39.2 moved Orin from 5.15 to `linux-noble-nvidia-tegra` **6.8.12** and still ships `kernel-module-nvgpu` ([OE4T R39.2 notes](https://github.com/OE4T/meta-tegra/blob/master/docs/release-notes/JetPack-7.2-L4T-R39.2.0-Notes.md): "nvgpu, nvdisplay, hwpm, and device tree sources all updated"; `nvidia-kernel-oot.inc`).
- **NVIDIA's R39.2.1 nvgpu still contains GV11B [VERIFIED]:** gitlab.com/nvidia/nv-tegra/tegra/kernel-src/linux-nvgpu, branch `l4t/l4t-r39.2.1` (last commit 2026-08-11): `hal/init/hal_gv11b.c`, `os/linux/platform_gv11b_tegra.c` (copyright 2016-2025), `{ .compatible = "nvidia,gv11b" ... }` in `module.c`, `CONFIG_NVGPU_SUPPORT_GV11B := y`; same in r38.2. (GP10B is already gone from R35's `hal/init`; R36.5 keeps GM20B/GV11B/GA10B/GA100/TU104.) Track C pins OE4T R36.5 + 6.18 (`versions.env`), which also has GV11B. **R39.2.1 is NVIDIA's own 6.8 port and deserves a trial rebase** (15-40 pd [INFERENCE] vs carrying 60+ backports on R36.5, doc 05 s4.4).
- **UAPI is append-only [VERIFIED by parse, struct layouts not diffed]:** counting `#define NVGPU_* _IO*(magic, nr[, type])` in `include/uapi/linux/nvgpu{,-as,-ctrl,-event,-nvs}.h`, R35.6.1 (OE4T) has 156 ioctls, R39.2.1 has 184: **0 removed, 28 added, 1 cosmetic change** (`NVGPU_PROFILER_IOCTL_FREE_PMA_STREAM` gained its argument type). So R35's `libnvrm_gpu`/`libcuda` plausibly keep working on a newer nvgpu [INFERENCE until E1], and an NVK backend written against this uAPI survives kernel bumps.
- **Who carries it:** NVIDIA; OE4T (meta-tegra, `linux-nvgpu`, `wip-r36.5-6.18`; maintainers cite 60+ backports for 6.18, meta-tegra#2196); jetson-nixos; Talos on Orin (6.18.57, CUDA at 84-97% of JetPack, report 05); Cybrix Armbian Xavier WIP (per `30-gpu-oot.config` header). Nobody mainlines it; plan to **carry patches, not upstream** [INFERENCE: it is a HAL tree built around nvmap/nvhost].

**Kernel decision:** keep nvgpu through M2; consider nouveau-GV11B only if a specialist joins or a DRM render node becomes the blocker for graphics (s4).

## 2. Userland compute: NVK, NAK, Rusticl

### 2.1 What Mesa main already knows [VERIFIED, gitlab.freedesktop.org/mesa/mesa main, 2026-11-11]

| Fact | Where |
|---|---|
| NVK supports "Kepler and later ... up to Ada, plus consumer Blackwell"; conformant Vulkan 1.4; needs Linux >= 6.6 | docs.mesa3d.org/drivers/nvk.html |
| Maxwell/Pascal/Volta conformant 1.3 (Titan V) since 2025-04-22; dGPUs stuck at boot clocks (firmware) | [Collabora](https://www.collabora.com/news-and-blog/news-and-events/nvk-enabled-for-maxwell,-pascal,-and-volta-gpus.html) |
| `sm_for_chipset()`: `>= 0x14b -> 72`, `>= 0x140 -> 70`, `0x17b -> 87` | `src/nouveau/winsys/nouveau_device.c` |
| NAK Volta encoder/scheduler: `sm70.rs`, `sm70_encode.rs` (4849 lines), `sm75/sm80_instr_latencies.rs`, `qmd.rs` | `src/nouveau/compiler/nak/` |
| Volta: fp16, int8, integer-dot on; **`VK_KHR_cooperative_matrix` only `>= TURING_A`** | `nvk_physical_device.c` (lines 129, 429, 483, 513) |
| Tegra is a device type (`NV_DEVICE_TYPE_SOC`, single sysmem heap marked DEVICE_LOCAL, `NVK_DEBUG=coherent` "only applies to Tegra") but `nvk_is_conformant()` says "Tegra is not currently supported" | same file (lines 88, 1680) |
| Tracker "nvk: Tegra support" #14105 (Faith Ekstrand, 2025-10-15): kernel work open (cache-flush ioctls for VM_BIND, nouveau#453; coherent-map SIGBUS, nouveau#452); NVK-side mostly done (TegraColor GOB MR 37824; userspace cache flushing MR 33959, aarch64 only) | gitlab issue 14105 |
| Faith Ekstrand, 2026-07-27: Aaron Kling "has been working on this precisely for the switch ... the Tegra X2 is sketchy ... most of it does work ... we're missing some kernel work to fix issues that Vulkan seems to hammer where GL doesn't" | [mesa-dev](http://www.mail-archive.com/mesa-dev@lists.freedesktop.org/msg225194.html) |
| **`nvkmd` seam:** `nvkmd/nvkmd.h` (627 lines) + one backend `nvkmd/nouveau/` (5 files, **1,336 lines**: ctx 474, mem 312, va 255, pdev 193, dev 102); device info from `winsys/nouveau_device.c` (680 lines) | Mesa tree |
| **Cubin import:** `src/nouveau/cubin/{nv_cubin,nv_fatbin}.c` + `nvk_cubin.c` (Autumn Ashton, 2025) implement `VK_NVX_binary_import` (`vkCreateCuModuleNVX`, `vkCreateCuFunctionNVX`, `vkCmdCuLaunchKernelNVX`, `CU_LAUNCH_PARAM_BUFFER_POINTER`), gated `cls_eng3d >= MAXWELL_A` + `NVK_EXPERIMENTAL=dlss`; merged for Mesa 26.2 (2026-08-05) to run DLSS ([Phoronix](https://www.phoronix.com/news/Mesa-NVK-Vulkan-Does-DLSS)) | Mesa tree |

Net: no compiler, ISA or Vulkan-feature work lies between us and a Volta compute dispatch; **the missing piece is a kernel-mode backend.**

### 2.2 NVK over nvgpu vs over a nouveau port

| | A: `nvkmd_nvgpu` (new userland backend) | B: nouveau-GV11B + stock `nvkmd_nouveau` |
|---|---|---|
| New code | ~1.5-2.5k lines C in Mesa (size class of `nvkmd_nouveau`) | ~1-3k lines kernel + firmware loader |
| Interfaces | `/dev/nvgpu/igpu0/{ctrl,as,tsg,channel}`, nvmap, host1x syncpoints | nouveau uAPI (VM_BIND/EXEC, mainline since 6.6) |
| Kernel risk | none new (nvgpu already runs CUDA here) | new driver, secboot bring-up |
| Closed code | firmware only | firmware only |
| DRM render node / dma-buf / syncobj | **no** (char devices) | **yes** |
| Precedent | **`danfromtico/mesa-switch`** (Mesa 26.2.4): NVK and Gallium NVC0 on Tegra X1 GM20B over Horizon nvdrv via a purpose-written `src/nouveau/horizon` backend that "owns the device, address space, memory, channel submission, syncpoint synchronization, cache maintenance and error handling" (README; nvdrv is nvgpu's ioctl ancestor [INFERENCE]); `jhuz0/nvk-switch` (Mesa 25.0.7) | GB10, ~100 patches by a dedicated team |
| Estimate | **25-100 pd** (smoke 25-45; llama.cpp-correct 45-100) | **120-300 pd** |

**Recommendation: A first.** It is the only route to a working open compute stack within a year, and keeps M0's kernel. Its weakness (no DRM node) matters only for graphics. The work carries over to B: only the `nvkmd` backend is swapped. Upstream acceptance of a second `nvkmd` backend is plausible (the seam exists) but not promised; budget 2-4 pd per Mesa release to rebase a downstream patch [INFERENCE].

### 2.3 Performance expectations

llama.cpp `llama-bench`, Llama-2-7B Q4_0 (CUDA: [discussion 15013](https://github.com/ggml-org/llama.cpp/discussions/15013); Vulkan: [10879](https://github.com/ggml-org/llama.cpp/discussions/10879); Vulkan driver not stated, presumably NVIDIA's) [VERIFIED data]:

| GPU | CUDA pp512 / tg128 | Vulkan pp512 / tg128 | Vulkan/CUDA |
|---|---|---|---|
| Titan V (Volta, HBM2) | 2617 / 108.8 | 796 / 105.1 | pp 30%, tg 97% |
| Tesla V100 | 3043 / 129.1 | 1391 / 129.6 | pp 46%, tg 100% |
| Jetson Orin Nano, Gemma-3-4B Q4_K_M ([CiphemonJY](https://github.com/CiphemonJY/jetson-orin-llama-cpp-gpu)), JetPack 6 | 757 / 18.4 | 217 / 15.9 (no coopmat; nvmap single-allocation cap) | pp 29%, tg 86% |

Our CUDA baseline: Qwen3-8B Q4_K_M pp512 ~151, tg128 ~9.0 at 15 W (charter S3); 277 / 13.7 at MAXN (dnewcome, `cuda-ceiling-and-volta-port.md`).

Extrapolation [INFERENCE]: generation is bandwidth-bound (~110 GB/s measured D2D), so Vulkan should reach 75-100% of CUDA tg; NVK adds a derate versus NVIDIA's Vulkan driver (Phoronix 2026-07-18: "for most games there still is a significant difference"; no Volta compute number exists), so plan on **60-90% tg**; prefill **15-35% of CUDA** because Volta tensor cores are unreachable (same cause as Orin Nano). Chat-style use loses little; long-prompt use loses 3-6x in prefill. **E0 (s8) measures this on the stock proprietary Tegra Vulkan driver, an upper bound for NVK.**

### 2.4 Rusticl / OpenCL

Rusticl targets Gallium drivers; the default-enabled list in Mesa `meson.options` is `asahi, freedreno, panfrost, radeonsi`. NVK is Vulkan, so OpenCL on it means Rusticl over Zink over NVK, experimental [INFERENCE]. Skip for M2; llama.cpp Vulkan needs only Vulkan.

## 3. An open CUDA layer for NVIDIA GPUs

### 3.1 Inventory [VERIFIED 2026-11-11]

| Project | What | Verdict for GV11B |
|---|---|---|
| gdev (shinpei0208/CPFL, MIT) | CUDA driver+runtime on nouveau/pscnv/NVRM, GPU Ocelot front-end | dead (last pushes 2014-11, 2017-12), Fermi/Kepler era; driver API largely "Not Implemented Yet" (`cuda/driver/execution.c`) |
| ZLUDA (vosen, Apache-2.0, pushed 2026-11-03) | PTX JIT to AMD; Intel backend dropped; FAQ: NVIDIA "unlikely to ever be on the roadmap ... open to contributions"; Vulkan/OpenCL port "significantly reduced functionality" | AMD only; its `ptx` crate is the best open PTX front-end to study |
| SCALE (Spectral Compute) | CUDA-source compiler + runtime for AMD gfx targets; "SCALE Free License" (not open source) | AMD only |
| chipStar (pushed 2026-11-11) | CUDA/HIP source to SPIR-V via OpenCL or Level Zero | source-level recompile; no suitable OpenCL on an open NVIDIA stack |
| GPU Ocelot (pushed 2025-02) | PTX to LLVM/CPU | unmaintained |
| LLVM NVPTX | emits PTX (open), not SASS | needs closed `ptxas`/`libnvidia-ptxjitcompiler` |
| **NVK `VK_NVX_binary_import`** | loads **NVIDIA-compiled cubins/fatbins** and launches them from Vulkan | the only open component that executes real NVIDIA binaries on NVIDIA hardware |

No open implementation of the CUDA driver/runtime API works on any post-2014 NVIDIA architecture.

### 3.2 What running CUDA apps on GV11B needs, split by build time vs run time

`ptxas` is a **build-time** tool for ahead-of-time binaries. `nvcc -arch=sm_72` (our llama.cpp build uses `CMAKE_CUDA_ARCHITECTURES=72`) already embeds Volta SASS. A `libcuda` replacement for those binaries needs **no PTX compiler**:

1. **Driver-API surface:** `cuInit`, device/context, `cuMemAlloc/Free/Memcpy*`, streams, events, `cuModuleLoadData`/`cuLibrary*`, `cuLaunchKernel`, `cuFuncSetAttribute`, `cuGetProcAddress`, occupancy, optionally graphs. Closed `libcudart` calls into it. NVIDIA's compat `libcuda` is 29.5 MB (report 03), so the full surface is large; llama.cpp's backend uses a subset [INFERENCE; unaudited, E3].
2. **Cubin loading and parameter ABI** (ELF, `.nv.info`, constant bank 0 layout, shared/local sizing): done upstream in `nv_cubin.c`.
3. **Compute launch** (QMD, pushbuf, channel, VA, sync): `nak/qmd.rs`, `nvk_cmd_dispatch.c`, plus the s2.2 backend.
4. **Closed math libraries:** cuBLAS/cuDNN are closed binaries carrying sm_72 SASS that call the driver API; they could run on a faithful layer but break silently on undocumented behaviours [INFERENCE]. llama.cpp can avoid cuBLAS for quantized kernels (MMQ/MMVQ, `GGML_CUDA_FORCE_MMQ`), but on Volta prompts of 64+ tokens normally take cuBLAS FP16 (`cuda-ceiling-and-volta-port.md` s3), so prefill needs the MMQ path or a cuBLAS strategy.
5. **PTX-only (JIT) binaries and NVRTC:** need PTX to NIR (control flow, memory model, `mma.sync`, barriers, atomics), then NAK. No such front-end exists; ZLUDA parses PTX to LLVM IR for AMD. The largest single item and **optional** if we require `sm_72` SASS.

Out of reach for now: dynamic parallelism, cooperative launch, graph fidelity, NCCL, NVML, `cudaMallocManaged` semantics. **PyTorch** also needs cuBLAS, cuDNN and NVRTC plus ~2000 more APIs: not feasible in 12 months.

### 3.3 Staged strategy

| Stage | Deliverable | pd | Exit |
|---|---|---|---|
| S0 | NVIDIA `libcuda` (M0) | 0 | running |
| S1 | llama.cpp **Vulkan** on proprietary Tegra Vulkan, then on NVK (= M2) | s5 | correct tokens, measured tg/pp ratios |
| S2 | `libcuda` subset "cuda-nvk": driver-API core + cubin loader over NVK binary import, device pointers via buffer-device-address, streams as queues/timeline semaphores | 25-50 | nvcc-built (`-arch=sm_72`) vectorAdd/deviceQuery-class samples pass |
| S3 | enough surface for llama.cpp's CUDA backend without cuBLAS fast paths or graphs | 40-90 | `llama-bench` Qwen3-8B Q4_K_M tg >= 70% of NVIDIA CUDA, identical tokens |
| S4 | PTX to NIR front-end, NVRTC replacement | 120-300 | PTX-only fatbin runs; optional |
| S5 | cuBLAS replacement or loading NVIDIA's over the shim | 60-200 | prefill on par; high risk |

**Total to S3: 65-140 pd beyond M2** (3-6 months). A driver-API shim over cubin import is research-scale but bounded; a PTX JIT and a cuBLAS replacement are year-plus projects, to start only if S3 proves value. Note the trade: for llama.cpp, S3 gives little security gain over Vulkan (S1) at 2-3x the cost. S2/S3 pays only if a named CUDA-only workload must run on the open stack.

### 3.4 The pragmatic substitute

llama.cpp's Vulkan backend is upstream, actively tuned, needs `glslc` + SPIRV-Headers (aarch64 recipe in the Orin Nano repo above) and any conformant Vulkan driver. It is testable **today** on NVIDIA's own Vulkan ICD (`nvidia-l4t-3d-core` ships `/etc/vulkan/icd.d/nvidia_icd.json`; L4T advertises Vulkan 1.3; report 04 s1.2).

## 4. Graphics: GPU-accelerated Wayland/Hyprland

Available: NVK+Zink is conformant OpenGL 4.6 and default for Turing+ since Mesa 25.1 (docs); Volta can opt in via `MESA_LOADER_DRIVER_OVERRIDE=zink` [INFERENCE]. Mainline `tegra-drm` lights HDMI/DP on Tegra194 (report 04 s1.4).

Blockers, in order:

1. **No DRM render node for the GPU.** nvgpu is char devices; `tegra-drm` on T194 is KMS-only. Aquamarine needs a DRM fd for its GBM allocator (report 04 s1.3).
2. **dma-buf and modifiers.** `nvkmd` has `import_dma_buf`; the Switch port has none (no POSIX fds). On Linux nvmap exports dma-bufs, but the backend must implement import/export, pitch/block-linear modifiers Tegra display accepts, and Tegra cache maintenance (MR 33959).
3. **Explicit sync.** Wayland explicit sync wants DRM syncobj/sync_file; nvgpu fences are host1x syncpoints (`host1x-fence` in our OOT series) [INFERENCE: dma_fence mapping unverified].
4. **Display driver conflict.** Track C disables mainline `tegra-drm` (`nixos-0001`, `31-oot-owns-host1x.config`) because NVIDIA's host1x provides nvhost for nvgpu; mainline KMS and nvgpu cannot share host1x without more work (report 04 s1.4).

Routes: (i) **nouveau-GV11B** gives DRM node, syncobj and dma-buf: 120-300 pd + 10-20 pd glue. (ii) **DRM render-node shim over nvgpu**: 40-80 pd of *new kernel code* [INFERENCE], growing the attack surface this project wants to shrink. (iii) software rendering plus remote desktop (the charter's S4). **Verdict: GPU-accelerated graphics is out of scope for 12 months; M2 is compute-only.**

## 5. Layered strategy, effort, milestones

| Milestone | Scope / exit | pd low-high |
|---|---|---|
| **M0** (now, Track C) | closed NVIDIA userland (L4T/CUDA 12.2 compat) over forward-ported nvgpu on mainline; charter gates L4/L5 | 40-120 (report 05; owned elsewhere) |
| M0+ | trial rebase of R39.2.1 nvgpu; UAPI/ABI check against R35 `libnvrm_gpu` (E1); go/no-go | 15-40 |
| **M1** hardening | closed userland sandboxed: GPU nodes in a dedicated group, per-service `DeviceAllow`, containers/bwrap exposing only needed nodes, no GPU for browsers, `NoNewPrivileges`/seccomp for inference servers, lockdown + module signing, monthly kernel bump, CVE watch (policy: report 12) | 6-14 |
| **M2a** | E0: llama.cpp Vulkan vs CUDA on the stock proprietary Vulkan ICD | 1-3 |
| **M2b** | NVK for aarch64 on Arch; `nvkmd_nvgpu` (pdev/dev/mem/va/ctx/sync, Volta channel + usermode doorbell, nvmap); `vulkaninfo`, `dEQP-VK.compute.*` subset, vector add | 25-45 |
| **M2c** | llama.cpp Vulkan correct and fast on NVK (cache flushing, coherency, VA, fences); 24 h soak | 20-55 |
| M2d | rebase per Mesa release; upstream attempt | 2-4 per release |
| **M3a** | cubin shim S2-S3 | 65-140 |
| **M3b** | nouveau-GV11B + stock nvkmd; then DRM-node graphics | 120-300 |

Order: M0 -> M1 -> M2a (parallel, ~1 week) -> M2b -> M2c -> D3 -> M3a **or** M3b (not both inside 12 months). Budget at ~220 pd/year: M0 ~60, M1 ~10, M2 70-100, M3a up to ~60, remainder incidents and kernel bumps. **M3b does not fit** without a second engineer.

## 6. Risk register

| # | Risk | P | Impact | Mitigation / signal |
|---|---|---|---|---|
| R1 | nvgpu uAPI does not map onto NVK's VM_BIND model (unmap, sparse, fixed-address gaps) | M | rework `nvkmd_va` | prototype VA first (M2b weeks 1-3); Switch port shows the ancestor API suffices |
| R2 | Tegra cache coherency / SIGBUS-class bugs (nouveau#452/#453 are nouveau-specific; nvmap differs) | M | silent corruption | NVK explicit-flush path (MR 33959), `NVK_DEBUG=coherent`, CTS memory tests |
| R3 | No coopmat on Volta in NVK: prefill 15-35% of CUDA | H | long-prompt UX | measure in E0; Volta coopmat is a separate, unscheduled Mesa project |
| R4 | nvmap single-allocation caps (seen with NVIDIA's Tegra Vulkan on Orin Nano) | M | `-ngl 99` fails | test on 32 GB Xavier in E0; our own backend controls allocation |
| R5 | NVIDIA drops GV11B from nvgpu (R40+) | M | rebase burden | vendor R39.2.1; carry is MIT/GPL code, no legal blocker |
| R6 | EULA reading wrong (s1.1(d) vs s2.3) | L | cannot ship blobs | keep fetch-at-build fallback; ask NVIDIA licensing |
| R7 | nouveau-GV11B stays unattractive (secboot, blobs) | H | no DRM node | do not start without a specialist |
| R8 | Mesa churn in `nvkmd` | H | 2-4 pd/release | pin Mesa, small patch, upstream if possible |
| R9 | Single-engineer bus factor | H | stall | every milestone shippable alone |
| R10 | Home-grown DRM shim enlarges kernel attack surface | M | contradicts S7 | prefer nouveau (upstream-reviewed) |
| R11 | Closed userland stays on the GPU path for months | certain | residual CVE exposure | M1 sandboxing, report 12 tracking |
| R12 | cuBLAS/cuDNN behaviours unsupported by shim | H | S3-S5 blocked | stop at S2/S3; never promise PyTorch |

## 7. Decision points and abort criteria

| ID | When | Decision | Proceed if | Abort / fall back if |
|---|---|---|---|---|
| D1 | end of E0 (week 2-3) | Is Vulkan worth building? | proprietary-Vulkan tg >= 70% of CUDA tg (Qwen3-8B Q4_K_M) and an 8B model loads on 32 GB | tg < 50% of CUDA, or allocation caps block loading: drop M2/M3a, keep M0/M1; revisit in 6 months |
| D2 | M2b, pd 30 | Is `nvkmd_nvgpu` viable? | device enumerates and a compute dispatch with readback works (`dEQP-VK.compute.basic` subset) | no dispatch by pd 45 or unresolvable VA/cache corruption: abandon A, write up |
| D3 | month 6 | Next step after llama.cpp on NVK | correct output and tg >= 60% of CUDA | below: stop at "documented experimental", CUDA stays default |
| D4 | month 6-9 | S2 shim vs nouveau-GV11B vs nothing | a named CUDA-only workload Vulkan cannot serve, or GPU graphics becomes a hard requirement | no named need: stop; M1 + Vulkan already serves the security goal |
| D5 | any time | nvgpu base: R36.5 vs R39.2.1 | R39.2.1 builds on 6.18 in <= 15 pd and R35 `libnvrm_gpu` still passes deviceQuery | otherwise stay on R36.5 |
| Global | quarterly | Is the open stack reducing exposure? | count of closed userland components with GPU access fell | cost > 1.5x estimate with no working dispatch: freeze at last shippable milestone |

## 8. Cheapest next experiments (none touches the boot chain; board steps need Main's approval)

- **E0 (1-3 pd, board, no kernel change):** on the stock install build llama.cpp `-DGGML_VULKAN=ON`; `vulkaninfo` for devices, `VK_KHR/NV_cooperative_matrix`, `maxMemoryAllocationSize`; `llama-bench -p 512 -n 128 -fa 0,1` vs CUDA, same model and power mode. Fills the s2.3 table for GV11B and decides D1.
- **E1 (2 pd, off-board):** diff struct layouts in nvgpu UAPI R35.6.1 vs R39.2.1; try building R39.2.1 nvgpu against Track C's 6.18 tree and count errors.
- **E2 (3-5 pd, off-board):** build Mesa main `-Dvulkan-drivers=nouveau` in a container; read `nvkmd_nouveau_*`; write the ioctl-by-ioctl `nvkmd_nvgpu` mapping as a design note, confirming VA and sync (R1).
- **E3 (1 pd):** `nm -D --undefined-only` on `libggml-cuda.so` and cuBLAS to list the driver-API entry points actually used; sizes S3.

## 9. Sources (fetched 2026-11-11 unless dated)

- **nouveau/kernel:** torvalds/linux `drivers/gpu/drm/nouveau/nvkm/engine/device/base.c`, `nouveau_platform.c`; linux-firmware `WHENCE`; Reding [dri-devel 2019-09-16](http://www.mail-archive.com/dri-devel@lists.freedesktop.org/msg279213.html), [Phoronix 2019-09-17](https://www.phoronix.com/news/NVIDIA-Nouveau-GV11B-Volta-Xav), [lkml 2020-07-16](http://lists.infradead.org/pipermail/linux-arm-kernel/2020-July/586023.html); Courbot GP10B commits 2017-03-29 (GitHub API stats), [Phoronix 2017-04-08](https://www.phoronix.com/news/GP10B-GP107-DRM-Next); [GP10B reclocking](https://www.phoronix.com/news/Nouveau-GP10B-Reclocking); [Levin series](https://www.mail-archive.com/nouveau@lists.freedesktop.org/msg54454.html); [GB10](https://www.phoronix.com/news/Experiment-Nouveau-NVIDIA-GB10).
- **NVIDIA:** [open-gpu-doc](https://github.com/NVIDIA/open-gpu-doc); [kernel_open README](https://download.nvidia.com/XFree86/Linux-x86_64/570.153.02/README/kernel_open.html); `nvidia-l4t-firmware_35.6.5-20260701022834_arm64.deb` (unpacked locally); nvgpu: gitlab.com/nvidia/nv-tegra/tegra/kernel-src/linux-nvgpu (`l4t/l4t-r39.2.1`, `l4t/l4t-r38.2`), github.com/OE4T/linux-nvgpu (`l4t/l4t-r35.6.1`, `l4t/l4t-r36.5`), [OE4T R39.2 notes](https://github.com/OE4T/meta-tegra/blob/master/docs/release-notes/JetPack-7.2-L4T-R39.2.0-Notes.md); [threedots.ovh](https://threedots.ovh/blog/2022/05/nvidias-open-source-drivers).
- **Mesa/NVK:** [NVK docs](https://docs.mesa3d.org/drivers/nvk.html); source under gitlab.freedesktop.org/mesa/mesa `src/nouveau/{vulkan,winsys,compiler/nak,cubin}`; [Collabora 2025-04-22](https://www.collabora.com/news-and-blog/news-and-events/nvk-enabled-for-maxwell,-pascal,-and-volta-gpus.html); [mesa#14105](https://gitlab.freedesktop.org/mesa/mesa/-/work_items/14105), [MR 33959](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/33959), nouveau [#452](https://gitlab.freedesktop.org/drm/nouveau/-/work_items/452), [#453](https://gitlab.freedesktop.org/drm/nouveau/-/work_items/453); [mesa-dev 2026-07-27](http://www.mail-archive.com/mesa-dev@lists.freedesktop.org/msg225194.html); [NVK cubin/DLSS](https://www.phoronix.com/news/Mesa-NVK-Vulkan-Does-DLSS); [NVK 26.2 perf](https://www.phoronix.com/news/NVK-Mesa-26.2-Performance); [mesa-switch](https://github.com/danfromtico/mesa-switch); [Rusticl](https://docs.mesa3d.org/rusticl.html).
- **CUDA layers:** [gdev](https://github.com/shinpei0208/gdev), [ZLUDA FAQ](https://zluda.readthedocs.io/latest/faq.html), [SCALE](https://docs.scale-lang.com/stable/manual/comparison/), [chipStar](https://github.com/CHIP-SPV/chipStar) (activity dates via GitHub API).
- **Performance:** llama.cpp discussions [15013](https://github.com/ggml-org/llama.cpp/discussions/15013), [10879](https://github.com/ggml-org/llama.cpp/discussions/10879); [Orin Nano CUDA vs Vulkan](https://github.com/CiphemonJY/jetson-orin-llama-cpp-gpu).
- **Repo:** `docs/projects/omarchy-xavier.md`, `docs/research/cuda-ceiling-and-volta-port.md`, reports 03-05, `xavier_os/kernel-mainline/` files named above.

## E0 result (2026-11-11)

On NVIDIA's stock Tegra Vulkan ICD (API 1.3.212, subgroup 32, 48 KiB shared memory, fp16/int8/16-bit storage/integer-dot exposed, **no** cooperative matrix, unified 30 GiB heap, ~4 GiB max single allocation) llama.cpp b12282 (`-DGGML_VULKAN=ON`, same commit as the CUDA baseline, MODE_15W_DESKTOP, `-ngl 99 -p 512 -n 128 -r 3`, same session) reaches, versus CUDA 12.2: Qwen3-8B Q4_K_M tg128 6.85 vs 9.07 tok/s (**75.5%**, fa1; 79.3% fa0), pp512 53.4 vs 150.9 (35%); Qwen2.5-7B tg 79-82%, pp 36%; Llama-3.2-3B tg 81-85%, pp 35%. Output text is identical to CUDA for a fixed greedy prompt on all three models, and 4.4-4.7 GiB models load despite the ~4 GiB allocation cap (R4 not triggered). **D1: tg >= 70% gate met, continue toward NVK**; prefill stays at ~35% of CUDA (no coopmat, R3 confirmed). Caveat: closed NVIDIA driver, so this is a ceiling for NVK, not a prediction (an NVK derate of 10-30% would put 8B tg near the 70% line). Report, logs and reproducer: `docs/research/benchmarks/vulkan-vs-cuda-xavier-20261111.md`, `scripts/llm/bench_llama_vulkan.sh`; binaries in `~/llama.cpp-vulkan/build/bin` on the board.
