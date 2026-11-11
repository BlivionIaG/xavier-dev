# 09 — Mainline track: latest stable Linux + CUDA + Omarchy desktop on the AGX Xavier

Date: 2026-11-11. Author: MainlineResearch (off-board; nothing run on the board; read-only commands on build-host plus public web reads). Scope: decision-grade feasibility of the latest stable mainline kernel with CUDA (sm_72) and the Omarchy/Hyprland desktop. Updates `05-boot-and-newer-kernel.md` §4.4/§4.6 ("forward-port 40-120+ pd, only Orin proven"), which predates the evidence below; complements `02` (Track B), `04` (display), `08` (Phase D/E).

Markers: **[VERIFIED]** read from a primary source or file in this session; **[INFERENCE]** my deduction, not observed; **[CLAIM]** third-party report we have not reproduced.

---

## 0. Verdict

Mainline Linux with working CUDA on this board is **feasible and already shown by a third party on 6.18.x**. The stack to copy is *not* "patch the R35.6.5 nvgpu onto 6.x" (our old Track B assumption) but **OE4T's R36.5 out-of-tree driver set on mainline + R36 userspace `libcuda` + R35.6.x GV11B firmware**. That turns a research project into an integration project: **25-50 person-days** (low/high) to a bootable 6.18 LTS stack with CUDA and a software-rendered Hyprland session, **+4-12 pd** to ride 7.3.x. Three constraints survive:

1. **No GPU-accelerated desktop.** Nothing open binds GV11B (nouveau, NVK, nova-core). Hyprland is software-rendered (llvmpipe).
2. **Display and CUDA are coupled through host1x.** The CUDA path needs NVIDIA's out-of-tree `host1x` + `tegra-drm`, which replace the in-tree ones. Nobody has shown HDMI/DP on that combination on T194. This is the biggest unknown for "full Omarchy *and* CUDA".
3. **"Latest stable" is a treadmill.** Non-LTS lines live months (7.2 is already EOL on kernel.org; 7.3.4 shipped 2026-11-10). Every bump re-tests drivers that only NVIDIA/OE4T keep compiling. Sustainable target: **6.18 LTS**; 7.3.x is proof/stretch.

| Capability | Verdict | Basis |
|---|---|---|
| Boot: L4TLauncher → EFI stub + `FDT` | **GO, conditional** | Two third-party boards boot 6.18 (UEFI + padded DTB); our path untested (E1). Conditions: DTB padding, `efi=noruntime`, retry counter |
| NVMe root | **GO** | In-tree `pcie-tegra194`; reported on 2 boards |
| Ethernet (EQOS) | **GO with patches** | Needs EMC-floor + stmmac patches; rare TX timeout remains |
| USB, ttyTCU0, thermal, fan | **GO** | In-tree; needs right Kconfig (§1) |
| Power modes | **PARTIAL** | No nvpmodel; sysfs/debugfs substitutes |
| HDMI/DP (mainline tegra-drm) | **GO for KMS alone** | DT enabled; colour bug; unproven with OOT host1x |
| CUDA | **CONDITIONAL GO** | One AI-written, unreproduced validation (6.18.57 + R36.5.2) |
| llama.cpp parity with 5.10 | **UNKNOWN** | EMC policy decides (§2.4) |
| Hyprland, software | **CONDITIONAL GO** | Plausible; no Xavier measurement (E6) |
| Hyprland, GPU | **NO-GO** | No driver (§4) |
| Latest stable (7.3.x) + CUDA | **UNPROVEN** | 6.18→7.3 OOT drift unmeasured |

**Path (§9):** keep Ubuntu default and the stock-5.10 `arch-usb` label as production fallback; add a second label `arch-mainline`. Prove E1/E2 on **7.3.4** (no OOT), E3-E5 on **6.18 LTS**, forward-port to 7.3.x only if measured drift ≤ ~8 pd. Decide at E5.

---

## 1. Version landscape

[VERIFIED] kernel.org `releases.json`, 2026-11-11: latest stable **7.3.4** (2026-11-10); 7.2.15 EOL (2026-11-01); mainline 7.4-rc2. Longterm: **6.18.63**, 6.12.117, 6.6.162, 6.1.192, 5.15.225, **5.10.274**. The board runs 5.10.216 (NVIDIA R35.6.5).

- Arch Linux ARM `linux-aarch64` is **7.3.3** (PKGBUILD), so stable parity with x86 Arch/Omarchy is a package base. Its config has `ARCH_TEGRA_194_SOC`, `BLK_DEV_NVME`, `BTRFS_FS`, `ARM_TEGRA194_CPUFREQ` but **`PCIE_TEGRA194_HOST`, `PHY_TEGRA194_P2U`, `SERIAL_TEGRA_TCU`, `PWM_TEGRA` are off** [VERIFIED]: unmodified it has no NVMe link, no ttyTCU0, no fan. A Xavier config is mandatory.
- systemd NEWS "CHANGES WITH 260" [VERIFIED]: baseline 5.10, *recommended* 5.14, 6.6 for full functionality. So 5.10 still runs systemd; "≥5.14" is the recommended floor.
- 5.10/5.15 EOL Dec 2026; 6.18 → Dec 2028 (`05` §4.1; not re-verified).
- NVIDIA's Bring-Your-Own-Kernel page lists Tegra patches upstream by **v6.7** [VERIFIED], so any kernel ≥6.7 has the SoC fixes NVIDIA cares about; the missing piece is the GPU.

---

## 2. What mainline gives on p2972-0000 (v7.3.4)

Our board (p2888-0001 + p2822-0000) *is* DT `tegra194-p2972-0000` [VERIFIED DTS Makefile; Armbian `.wip`].

| Block | State | Notes |
|---|---|---|
| CPU/cpufreq | `tegra194-cpufreq.c`; all 8 Carmel cores online | BPMP does DVFS [INFERENCE] |
| PCIe C1/C3/C4/C5, NVMe | DTS enables all four; `pcie-tegra194` + P2U | 2 correctable PCIe link errors seen on a 6.18.46 board, no I/O errors |
| EQOS Ethernet | `dwmac-dwc-qos-eth.c` | §2.4 |
| USB | `xhci-tegra`, padctl; `nvidia/tegra194/xusb.bin` in linux-firmware (`WHENCE`) | module loaded after rootfs |
| UART | `nvidia,tegra194-tcu` → `ttyTCU0` | needs `SERIAL_TEGRA_TCU(_CONSOLE)`, `TEGRA_HSP_MBOX`, `TEGRA_IVC` built in |
| Thermal/fan | BPMP zones (cpu, gpu, aux, pllx, ao, tj); `pwm-fan` + cooling maps in DTS | `PWM_TEGRA`, `SENSORS_PWM_FAN`; jetson-nixos adds a 45/60/75 °C curve |
| Display | `display-hub`, 3× dpaux, 3× sor (DP, DP, **HDMI** w/ HPD M2 + DDC), HDA; `tegra-drm` has `DRIVER_RENDER` (`drm.c:883`) | KMS works but colours too dark (CMU patch unmerged, Jan 2026; `04` §1.4). Correction to `04`: a render node *is* advertised |
| BPMP, MC/EMC, ICC | in-tree | ICC `.set` is a no-op on T194 (§2.4) |
| GPU `gpu@17000000` (`nvidia,gv11b`) | DT node only; **no driver binds** | nouveau ends at GP10B; nova-core is GSP-only |
| GV11B firmware | **not in linux-firmware** | 15 blobs from `nvidia-l4t-firmware` 35.6.x; R36 packages carry only 6 [VERIFIED Armbian `install-l4t.sh`] |
| nvdec/vic/nvenc | host1x engines in DTS | no userspace consumer [INFERENCE] |

### 2.1 Boot via L4TLauncher

- Phase C proves L4TLauncher boots an arm64 `Image` via EFI stub (ADR 0006). Mainline adds a **different `FDT`** (`tegra194-p2972-0000.dtb`); NVIDIA's downstream DTB is incompatible with mainline bindings.
- **DTB padding is mandatory.** A replacement DTB with zero free capacity fails in the EFI stub ("invalid FDT header") because UEFI applies overlays to it; jetson-nixos reserved 64 KiB and boots; mechanism "inferred from source" [VERIFIED `docs/sources.md`]. Expect the same on our `FDT` path.
- MAC: UEFI patches the NIC MAC into its own tree; whether it does for an `FDT` file is unknown [INFERENCE, `05` §1.3].
- `efi=noruntime`: Armbian says T194 UEFI runtime services fault after ExitBootServices; jetson-nixos says runtime EFI-variable writes were unavailable. Then the kernel cannot write `RootfsStatusSlotA`, and `nvbootctrl verify` may fail to reset the retry budget [INFERENCE]. This is the **safety-critical** question (ADR 0003): until E1 answers it, cold power-cycle between tests and keep Ubuntu default.
- Serial is the primary channel: attached HDMI/USB peripherals "have interfered with otherwise working vendor-kernel boots" (jetson-nixos `integration.md`).

### 2.2 Power modes

No `nvpmodel`/`nvfancontrol`: their `libjetsonpower` interface is missing [VERIFIED `integration.md`]. Substitutes [INFERENCE]: CPU online mask and `scaling_max_freq`, nvgpu devfreq `max_freq`, EMC via `/sys/kernel/debug/bpmp/debug/clk/emc/{rate,mrq_rate_locked,max_rate}`, kernel fan trips. The stock board runs `MODE_15W_DESKTOP` (4 cores, GPU 675 MHz); mainline defaults to 8 cores, so benchmarks must record clocks before comparing with 9.07 tok/s.

### 2.3 GPU power

nvgpu uses in-tree BPMP GPC clock/reset/power-domain and loads 15 blobs. Missing netlist shows as `Direct firmware load for gv11b/NETD_img.bin failed` [VERIFIED Armbian comments]. jetson-nixos sets `nvgpu devfreq_timer=delayed`.

### 2.4 EMC: performance and stability trap

[VERIFIED Armbian patch 0009, `pin-emc-max.sh`] On T186/T194 the interconnect `.set` is a stub, so EMC stays at its boot rate (**1600 MHz vs 2133 MHz max**); EQOS overflows its RX FIFO unless EMC is raised. `echo $max > …/clk/emc/rate` plus `mrq_rate_locked=1` works. llama.cpp token generation is DRAM-bound (~50% of 85 GB/s at 9 tok/s, `AGENTS.md` §0.0), so unpinned EMC likely costs throughput [INFERENCE]. Pin before any benchmark.

---

## 3. CUDA on mainline

### 3.1 Evidence

**jetson-nixos** (<https://github.com/AkosSeres/jetson-nixos>, HEAD `5c52fee`; README, `docs/*`, `patches/`, module and packages read in full). Self-described "almost fully AI written". [CLAIM, detailed and timestamped]: 6.18.46 booted on two AGX Xavier; 6.18.57 passed staged checks (2026-10-16) and a ~68 h follow-up on one board (131 GB traffic, no TX watchdog, no GPU fault): NVMe root, EQOS, padded-DTB boot, fan, host CUDA (sm_72 kernel), CDI container, cuBLAS SGEMM 1024/1024 as user/root/container, NvMap cgroup accounting. **Not validated:** display, camera, video, TensorRT, cuDNN, llama.cpp; the module asserts `!services.xserver.enable`. Stack: Linux 6.18 + OE4T `nvidia-kernel-oot` `3428d019` (`wip-r36.5-6.18`) + T194 patches + **R36.5.2 userspace** (libcuda via `cuda_compat` 12.9.40580548) + **R35.6.5 GV11B/XUSB firmware**. Open: rare EQOS TX timeout, RX page-pool leak.

**cuBLAS caveat** [VERIFIED `validation.md`]: Jetson cuBLAS 12.6.4.1 and 12.9.1.4 have no Volta code → `cublasCreate` = `ARCH_MISMATCH` (even on 12.6); SBSA 12.9 = `ALLOC_FAILED`; only **12.2.5.6** passed. That version comes from the CUDA 12.2 Update 2 manifest [VERIFIED `sources.md`], i.e. our 12.2.2 toolkit generation (confirm installed package version with `dpkg`); an upgrade to 12.4+ would break llama.cpp's cuBLAS path.

**CybrixSystems/armbian-build** @ `b673d05` (2026-08-11) [VERIFIED clone]: `config/boards/jetson-agx-xavier.wip`, `extensions/jetson-l4t/`. Predecessor of the nixos patches. Boot: L4T UEFI → GRUB → mainline, `efi=noruntime console=ttyTCU0,115200n8`. OOT modules built **on the device via DKMS** from OE4T `wip-r36.5-6.18` with `-std=gnu17` and `KERNEL_SRC/KBUILD_OUTPUT` set (else conftest silently picks pre-5.18 paths and fails on `<linux/dma-buf-map.h>`); autoload `nvmap nvidia nvgpu tegra-bpmp-thermal ina3221 xhci-tegra`. Config: **256 MB CMA** (nvgpu comptags), devfreq governors built in, `DRM_TEGRA=m`, `TEGRA_HOST1X_CONTEXT_BUS=y`, `ARM64_PMEM`, `FRAME_WARN=2048`, Marvell PHY built in. Userspace: R36.4 `t234`/`common` feeds repacked (`Depends:` stripped) + R35.6 `t194` for firmware; CUDA 12.6; TensorRT 10.3 lacks sm_72 config. Its README: "staging… first-boot path has not had a full clean-image validation run".

**OE4T**: `meta-tegra` master supports only tegra234/tegra264 (`COMPATIBLE_MACHINE` in `linux-yocto-tegra.inc`, HEAD `80f9e27`, 2026-11-04) [VERIFIED]. Maintainers: NVIDIA has not published OOT sources compatible with recent kernels; OE4T carries "60+ patches" on R36.5 (<https://github.com/OE4T/meta-tegra/issues/2196>). So Xavier-on-6.18 rests on one community stack nobody tests for T194.

**Orin precedent** (NVIDIA forum 370627): Talos 6.18.24 + OE4T OOT on Orin NX reaches 97% of JetPack tok/s once `tegra-drm`, `host1x-nvhost`, `nvhwpm` are built from the *same* OOT tree. Mainline `tegra-drm` beside OOT `host1x` fails (`Unknown symbol host1x_job_alloc`); without the render node `cuInit` returns 801.

**Other**: Fedora and Manjaro ran mainline on Xavier in 2021 with KMS + llvmpipe only (`02`, `04`). No Debian/Ubuntu/postmarketOS Xavier-with-GPU evidence found. Upstream Tegra194: the v7.4-rc1 Tegra DT pull touches `tegra194*.dts*` only for cleanups [VERIFIED <https://lists.infradead.org/pipermail/linux-arm-kernel/2026-October/1183052.html>]: maintained, no GPU work.

### 3.2 Interfaces

[VERIFIED from jetson-nixos/Armbian files, forum 370627, OE4T issue 2196] With R36 userspace:

| Userspace | Kernel interface | Provider |
|---|---|---|
| `libcuda` (via `cuda_compat`; needs `libnvrm_gpu`, `libnvrm_mem`) | `/dev/nvgpu/igpu0/{ctrl,as,tsg,…}` (+ legacy `/dev/nvhost-*-gpu` links via udev) | OOT `nvgpu` |
| `libnvrm_mem` | `/dev/nvmap` | OOT `nvmap` (needs `ARM64_PMEM`, CMA) |
| `libnvrm_host1x` | `/dev/host1x-fence`, render node `/dev/dri/renderD128`; no `/dev/nvhost-ctrl` (absent on stock JP6 too) | OOT `host1x`, `host1x-fence`, `host1x-nvhost`, **OOT `tegra-drm`** |
| `/dev/nvidiactl`, `nvidia0` (major 195) | NVRM frontend | OOT `nvidia.ko` (9 T194 HAL patches). CDI needs it per jetson-nixos; plain host CUDA unknown → test both in E4 |

Mainline `host1x`/`tegra-drm` are disabled; the built-in `TEGRA_HOST1X_CONTEXT_BUS` is kept via a local Kconfig patch; BPMP, MC/EMC, IOMMU stay in-tree.

### 3.3 ABI pairing

[VERIFIED by diffing `include/uapi/linux/nvgpu*.h`: R35.6.5 on build-host vs OE4T `patches-r36.5`.] R36's uAPI is mostly additive (`nvgpu.h`: 6 lines removed, 204 added; `nvgpu-nvs.h`: 1/208) but **removes** calls R35 userspace uses: `GPU_IOCTL_REGISTER_BUFFER`/`GET_BUFFER_INFO` (ioctls 41/42), `SUPPORT_PARTIAL_MAPPINGS`, `USERSPACE_MANAGED_AS`, and `AS_MAP_BUFFER_FLAGS_{IO_COHERENT,DIRECT_KIND_CTRL,PLATFORM_ATOMIC}` (replaced by `SYSTEM_COHERENT`). R36 also moves nodes under `/dev/nvgpu/igpu0` and syncpoints to host1x/DRM [INFERENCE from forum 370627]. Hence **our R35.6.5 `libcuda`/`cuda-compat-12-2` should not be assumed to run on an R36-derived nvgpu** [INFERENCE]. The mainline track swaps userspace to **R36.x `nvidia-l4t-core/cuda/3d-core` + `cuda-compat-12-6` (or 12.9)**, the pairing jetson-nixos validated. The 12.2 toolkit (nvcc 12.2.140, cuBLAS 12.2.5.6) still compiles sm_72 and runs on a newer driver API; "CUDA 12.x on sm_72" holds.

### 3.4 Why not port the R35.6.5 nvgpu

R35's nvgpu needs the downstream `nvhost` (`nvidia/drivers/video/tegra/host`: **79,015 lines**; plus `nvmap` 11,442, `host1x` 11,667, `drm/tegra` 27,923, counted on build-host) on a 5.10 API surface. R36's nvgpu already sits on upstream-shaped host1x. Both public stacks chose R36; no R35-on-6.x attempt found. Port estimate 60-150 pd [INFERENCE]: rejected.

### 3.5 Patch categories and size (R36.5 → 6.18)

[VERIFIED GitHub compare `OE4T/*` `l4t/l4t-r36.5…patches-r36.5`] **nvgpu: 2 commits, +13 lines** (`MODULE_IMPORT_NS`, `hrtimer_init`→`hrtimer_setup`). **linux-nv-oot: 46 commits, 67 files, +1,281/−499:**

| Category | Examples |
|---|---|
| DRM (OOT `tegra-drm` rebase) | "Update to Linux v6.8/6.12/6.13/6.14/6.16-rc1", "Fix build for 6.14/6.17", gem prime/attach |
| dma-buf/mm (nvmap) | drop `dma_buf_ops.cache_sgt_mapping`; `f_count` (6.13); page-address calc |
| time | `from_timer()` (6.16), `hrtimer_setup()` |
| GPIO/PM | `gpio_chip.set` (6.17), `of_node`; PMC contextual power API (meta-tegra patch `0006`); `struct syscore` context API (6.18.52, jetson-nixos patch) |
| Out-of-scope drivers | Bluetooth, ASoC, CAN, crypto, r8126 (excluded by headless patch) |
| Toolchain | `-std=gnu17` (gcc ≥14), `__assign_str` conftest, Clang `LLVM=1` conftest gaps |

T194 restoration on the R36 tree (NVIDIA's R36 has no T194 awareness): 15 patches ≈347 lines (mc-utils, HAL/rmconfig, NVRM-only probe, `host1x-fence` alias, CAN clock, fbdev, LKCA). Kernel side: 16 patches ≈265 lines; NVIDIA security backports 11 patches ≈520 lines [VERIFIED by counting]. **6.18→7.3 drift is unmeasured**; no public 7.x OOT build found [INFERENCE]. Budget +4-12 pd first port, +1-3 pd per bump. E3 includes a probe: apply the set to 7.3.4 headers and count conftest/compile failures.

### 3.6 Failure modes to expect

`cuInit` 801 without the OOT render node; `Unknown symbol host1x_job_alloc` with mixed host1x; `failed to load netlist image` with R36-only firmware; `CUBLAS_STATUS_ARCH_MISMATCH` with Jetson cuBLAS ≥12.4; OOT probe failure if devfreq `userspace` governor is a module; nvgpu comptag allocation failing with small CMA; EQOS TX timeout / RX stall at low EMC; OOT built without `KERNEL_SRC/KBUILD_OUTPUT` silently using old code paths.

---

## 4. Display and desktop

**GPU rendering: none.** nouveau lacks GV11B; NVK needs the nouveau DRM uAPI (≥6.6) and supports Kepler…consumer Blackwell [VERIFIED <https://docs.mesa3d.org/drivers/nvk.html>]; I found no NVK backend for `nvgpu` [INFERENCE]. Mesa's Gallium `tegra` is a scanout wrapper (`04` §1.5).

**NVIDIA EGL on mainline.** Armbian's KDE attempt uses L4T `nvidia-l4t-3d-core` EGL + patched `egl-gbm` + `tegra-udrm-gbm` (NvBufSurface-allocated buffers), because NVIDIA's own GBM allocator is PCI/NVRM-only on T194. No evidence it produced a picture. Aquamarine's GBM-allocator + dmabuf-import + explicit-sync assumptions are untested against it [INFERENCE]. **Research, 15-40 pd, low odds; do not plan on it.**

**Software path (realistic):**
- Aquamarine needs a DRM fd for its GBM allocator and renders GLES through EGL; with no GPU that is Mesa `llvmpipe` (GLES 3.2 shown on a GPU-less VM) [VERIFIED <https://github.com/timsonner/aquamarine-swrender> `FEASIBILITY.md`]. Hyprland 0.56.2 detects software rendering by DRM driver *name* (`llvmpipe`/`softpipe`), so on a `tegra` device it does not, and llvmpipe drops frames without the post-0.56.2 `GL_RENDERER` fix (hyprwm #16343) [VERIFIED same doc].
- Mesa has no Tegra194 3D driver, so EGL on the `tegra-drm` render node falls back to `kms_swrast`/llvmpipe [INFERENCE; matches the 2021 Manjaro report].
- Outlier: a Hyper-V KMS-only guest delivered 3-13 fps on a headless output at low CPU, unaffected by disabling blur/shadows/animations (aquamarine #351): scheduling/blocking, not necessarily general.
- Fallbacks: Sway (pixman), Xvnc (`04` §3).
- Expected performance [INFERENCE, unmeasured]: 8 Carmel cores shared with CUDA. A damage-driven 1080p terminal/neovim/tmux desktop with effects off should use under one core; full-screen animation, scrolling browsers and video need several and will stutter. E6 bar: ≥30 fps window drag at 1080p, <25% CPU idle (`glmark2-es2`, `weston-simple-egl`, `perf`).
- OOT `tegra-drm` has `dc/hub/sor/hdmi/dp` behind `CONFIG_DRM_TEGRA_HAVE_DISPLAY` (OE4T Makefile) [VERIFIED]; whether it drives T194 HDMI/DP is **untested by anyone found**. Fallback: two labels — `arch-desktop` (mainline host1x/tegra-drm, no CUDA) and `arch-cuda` (OOT, headless) — chosen at the serial menu.

---

## 5. Risk register

| # | Risk | L | I | Mitigation / trigger |
|---|---|---|---|---|
| R1 | Retry-counter lockout on mainline (no runtime EFI vars; `nvbootctrl`) | M | H | E1 measures; cold power-cycles; Ubuntu default; abort if recovery needs flashing |
| R2 | OOT host1x/tegra-drm cannot drive T194 display | M | H | E3b early; two-label fallback |
| R3 | Evidence is AI-written, one author, unreproduced | H | M | Reproduce E3-E5 before depending |
| R4 | 6.18→7.3 drift exceeds budget | M | M | Measure in E3; stay on 6.18 LTS |
| R5 | EQOS TX timeout / RX leak | M | M | stmmac patches, EMC pin, soak |
| R6 | R36 UMD unsupported on Xavier; NVIDIA SLA | M | M | Repack from NVIDIA feeds on-device; never redistribute |
| R7 | GPU MMU fault/hang under llama load | L-M | H | 1 h soak; abort criteria |
| R8 | llama.cpp slower than 5.10 | M | M | Pin EMC; record clocks |
| R9 | Hyprland software unusable | M | M | Sway-pixman/VNC |
| R10 | DTB padding/MAC problems | M | L | pad 64 KiB; set MAC |
| R11 | OE4T/Cybrix stop maintaining | M | M | Vendor patches into our repo; pin SHAs |
| R12 | Unpatched NVIDIA OOT security bugs (11 backports needed) | M | M | Track bulletins |
| R13 | Update treadmill | H | M | 6.18 LTS as production line |

---

## 6. Effort (person-days, [INFERENCE])

| Rung | Work | Low | High |
|---|---|---|---|
| E1 | Xavier config on ALARM 7.3.x, padded DTB, initramfs, label, `nvbootctrl` study | 3 | 6 |
| E2 | KMS on mainline `tegra-drm`, colour patch | 2 | 5 |
| E3 | OOT on 6.18 + 16 kernel + 18 OOT patches + firmware + device nodes | 6 | 15 |
| E3b | Display on OOT `tegra-drm` | 2 | 8 |
| E4 | R36 UMD + compat, deviceQuery | 2 | 5 |
| E5 | llama-bench, EMC/clock tuning, 1 h soak | 1 | 3 |
| E6 | Hyprland software session (+ `GL_RENDERER` patch) | 3 | 8 |
| Pkg | pacman packages, DKMS vs prebuilt, boot hooks | 4 | 8 |
| **6.18 total** | | **23** | **58** (≈25-50 realistic) |
| 7.3 port | | +4 | +12 |

---

## 7. Abort criteria

Fall back to stock/CIP 5.10 + Arch on L4T userland if:

1. **E1:** no serial login after 4 pd, or the retry-counter cannot be made safe (return to Ubuntu would need recovery-mode flashing).
2. **E3:** `nvgpu` does not probe after 5 pd with the known patch set, or needs >40 lines of new kernel work beyond published patches.
3. **E4:** `cuInit`/deviceQuery fails after render node, firmware, nodes and library pairing are verified, within 3 pd.
4. **E5:** Qwen3-8B Q4_K_M tg128 < **8.2 tok/s** (90% of 9.07) at matched clocks/EMC, or any GPU fault/hang/panic in a 1 h soak, or >1 EQOS watchdog per 24 h.
5. **E3b/E6:** OOT `tegra-drm` shows no picture and the two-label fallback is unacceptable.
6. **Budget:** >30 pd without E5 passing.
7. **7.3.x:** forward-port >12 pd → pin 6.18 LTS.

---

## 8. Mainline versus staying on 5.10 (+CIP)

Stock 5.10.216: zero effort, proven CUDA (12.2, 9.07 tok/s), EOL Dec 2026, display broken on this board (`tegradc failed head enable`, `04` §2). 5.10 + CIP (`05` §4.2): 3-8 pd, supported to 2031, CUDA proven by RidgeRun on 5.10.254-cip72 (<https://developer.ridgerun.com/wiki/index.php/NVIDIA_Jetson_Xavier_Long-Term_Kernel_Support>), display still the stock driver. Mainline 6.18 LTS: 25-50 pd, supported to Dec 2028, CUDA proven only by a third party, display plausible. Mainline 7.3.x: +4-12 pd, "latest stable" literally, weeks-to-months life per line. Mainline is the only option giving **both a current kernel and a chance at HDMI/DP**; it is also the only one with research risk. **Run both**: CIP (cheap) as production, mainline as the parallel label until E5.

---

## 9. Experiment ladder and path

Rules: new extlinux label only; `DEFAULT primary` unchanged; cold power-cycle between attempts; serial capture on build-host; build in `~/xavier-build/mainline/` (owner `MainlineKernel`); commit scripts/results per rung.

| Rung | Goal | Pass criteria |
|---|---|---|
| **E1** | Mainline 7.3.x boots to Arch shell from USB, serial only | ttyTCU0 login; NVMe visible; Ethernet up (MAC checked); `/proc/cmdline` sane; retry-counter/`nvbootctrl` behaviour recorded; 5-boot loop; Ubuntu still default |
| **E2** | + KMS (mainline `tegra-drm`) | HDMI picture; `modetest`, `kmscube` on llvmpipe; EDID mode set; colour check |
| **E3** | 6.18.y + OOT stack, `nvgpu` loaded | `nvmap host1x host1x-nvhost host1x-fence nvgpu tegra-drm (nvidia)` load; `/dev/nvgpu/igpu0/*`, `/dev/nvmap`, render node present; no netlist/MMU errors; 7.3.4 drift probe counted |
| **E3b** | KMS on OOT `tegra-drm` | picture with OOT host1x; else activate two-label fallback |
| **E4** | deviceQuery/bandwidthTest/vectorAdd | sm_72; R36 libcuda via compat 12.6/12.9; cuBLAS 12.2.5.6 SGEMM passes with `CUDA_DISABLE_PTX_JIT=1`; test with/without `nvidia.ko` |
| **E5** | llama-bench Qwen3-8B Q4_K_M | ≥8.2 tok/s tg128 at matched clocks; EMC pinned; 1 h soak clean |
| **E6** | Hyprland software session | starts on `tegra` KMS + llvmpipe (with `GL_RENDERER` fix); ≥30 fps drag; terminal/tmux usable; concurrent llama-bench slowdown measured |

Gates: E1 (go/no-go for the track), E3 (CUDA feasible), E5 (parity → promote), E6 (desktop acceptable → Omarchy-lite on mainline). 7.3.x forward-port only after E5.

**Concrete path:**
1. E1/E2 now on 7.3.x: ALARM 7.3.3 base + Armbian/jetson-nixos Kconfig set, padded DTB, USB rootfs, label `arch-mainline`.
2. Off-board meanwhile: build OOT (`OE4T/nvidia-kernel-oot` `wip-r36.5-6.18` @ `3428d019` + jetson-nixos patches) against 6.18.y headers on build-host, count failures against 7.3.4; repack R36.x userspace and R35.6.x firmware in `xavier_os/packages/l4t`.
3. E3-E5 on 6.18.y reproducing their SGEMM check with our CUDA 12.2 toolkit and llama-bench.
4. E6; keep Sway-pixman/VNC fallback.
5. Promote only after E5+E6 and a closed boot-counter risk; if abort criteria trip, adopt CIP 5.10.
6. New ADRs: mainline boot counter; R36 userspace pairing; OOT host1x/display coupling.

---

## 10. Upstream contribution angle

- **EMC ICC floor** (Armbian 0009/0010): stub `.set` on T186/T194; authors flag it as a mainline candidate needing discussion of the bytes-per-cycle constant. Send to Thierry Reding/Jon Hunter with an AGX Xavier test.
- **stmmac**: reset IRQ-window fix (netdev, March 2026), RX-exhaustion recovery (0011), Tegra194 FIFO/PBL defaults: candidates after our soak.
- **DT**: p2972 fan curve (45/60/75 °C), thermal-zone names.
- **tegra-drm CMU/sRGB** (dri-devel, unmerged Jan 2026): give a Tested-by.
- **OE4T/jetson-nixos**: our reproduction report and T194 restoration patches as a documented branch.
- **Hyprland/Aquamarine**: confirm `GL_RENDERER` software detection on a `tegra` device.

---

## 11. Sources

kernel.org <https://www.kernel.org/releases.json>; v7.3.4 files via `https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git/plain/<path>?h=v7.3.4`; ALARM <https://github.com/archlinuxarm/PKGBUILDs/tree/master/core/linux-aarch64>; jetson-nixos <https://github.com/AkosSeres/jetson-nixos>; Armbian fork <https://github.com/CybrixSystems/armbian-build/commit/b673d05018528b6735408bd777f4e3bf33d5becf>; OE4T `nvidia-kernel-oot`, `linux-nv-oot`, `linux-nvgpu` (GitHub compare), `meta-tegra` issue 2196; NVIDIA forum 370627 <https://forums.developer.nvidia.com/t/dev-nvhost-ctrl-missing-with-jetpack-6-out-of-tree-modules-on-mainline-kernel/370627>; BYOK <https://docs.nvidia.com/jetson/archives/r36.5/DeveloperGuide/SD/Kernel/BringYourOwnKernel.html>; Tegra PR <https://lists.infradead.org/pipermail/linux-arm-kernel/2026-October/1183052.html>; systemd NEWS <https://github.com/systemd/systemd/blob/main/NEWS>; aquamarine-swrender <https://github.com/timsonner/aquamarine-swrender/blob/main/docs/FEASIBILITY.md>; aquamarine #351 <https://github.com/hyprwm/aquamarine/issues/351>; NVK <https://docs.mesa3d.org/drivers/nvk.html>; linux-firmware `WHENCE`; Anastas 2020 <https://anastas.io/embedded/linux/2020/06/01/mainline-linux-xavier.html>. Repo: `05`, `02`, `04`, `AGENTS.md` §0.0; build-host `~/xavier-build/kernel/ks/kernel/{nvgpu,nvidia}` (R35.6.5; line counts, uAPI diff).
