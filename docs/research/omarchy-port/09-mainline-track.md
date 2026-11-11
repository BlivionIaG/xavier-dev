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

[VERIFIED by diffing `include/uapi/linux/nvgpu*.h`: R35.6.5 on build-host vs OE4T `patches-r36.5`; corrected by the Addendum.] R36's nvgpu ioctl set is a strict superset of R35's (no `_IO*` macro removed; `nvgpu.h`: 6 lines removed, 204 added; `nvgpu-nvs.h`: 1/208), but R36 **drops flag bits** R35 userspace uses: `SUPPORT_PARTIAL_MAPPINGS`, `USERSPACE_MANAGED_AS`, `SUPPORT_MAP_DIRECT_KIND_CTRL` and `AS_MAP_BUFFER_FLAGS_{IO_COHERENT,DIRECT_KIND_CTRL,PLATFORM_ATOMIC}` (bit 9 re-purposed as `SYSTEM_COHERENT`), and R36 `nvmap` changes ioctl struct sizes (Addendum §A.4). [An earlier draft claimed `REGISTER_BUFFER`/`GET_BUFFER_INFO` (ioctls 41/42) were removed; that was a line-wrap diff artefact and is wrong. R35 also already uses `/dev/nvgpu/igpu0/*`.] Hence **our R35.6.5 `libcuda`/`cuda-compat-12-2` should not be assumed to run on an R36-derived nvgpu** [INFERENCE]. The mainline track swaps userspace to **R36.x `nvidia-l4t-core/cuda/3d-core` + `cuda-compat-12-6` (or 12.9)**, the pairing jetson-nixos validated. The 12.2 toolkit (nvcc 12.2.140, cuBLAS 12.2.5.6) still compiles sm_72 and runs on a newer driver API; "CUDA 12.x on sm_72" holds.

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

---

## Addendum: userspace pairing (2026-11-11)

Scope: which CUDA userspace pairs with OE4T's R36.5 out-of-tree nvgpu on T194, and what that implies for the display. Everything below was read from files/APIs fetched today unless tagged [INFERENCE]; nothing was run on the board. Raw artefacts were analysed on the workstation (`strings`, `nm -D`, header diffs) and deleted afterwards.

### A.0 Answers in one table

| Q | Answer | Basis |
| --- | --- | --- |
| (a) userspace | **R36.5.2 `nvidia-l4t-{core,cuda,3d-core,gbm}` from the `t234` feed + `cuda-compat` 12.6 (`common` feed) or 12.9 (CUDA redist) + R35.6 GV11B firmware.** No t194 feed exists for R36. | A.1 |
| (b) `nvidia.ko` | **Unknown for plain host CUDA.** Both public stacks ship it (NVRM-only probe, 9 T194 patches); nobody published a run without it. One 1-hour strace experiment decides (X2). | A.2 |
| (c) sm_72 libs | cuBLAS: only Jetson **12.2.5.6** works; 12.6.4.1/12.9.1.4 give `ARCH_MISMATCH`. cuDNN: no evidence. llama.cpp: build with nvcc 12.9 or 12.2, link cuBLAS 12.2.5.6. | A.3 |
| (d) keep R35 libcuda | **Not a "small shim".** ioctl numbers are fine, but flag bits, `nvmap` struct sizes, possibly userspace-managed VA and `/dev/nvhost-ctrl` break. 8-25 pd, high variance, permanent fork. **Do not.** Use R36 userspace and keep R35 userspace only for the 5.10 label. | A.4 |
| (e) display | OOT `tegra-drm` still contains the full T194 display path (same lineage as mainline) and Armbian *intends* to scan out through it with Plasma/Wayland, but **no source reports it working**; jetson-nixos explicitly excludes display. Rung E3b stays the gate. | A.5 |

### A.1 (a) What the two stacks actually install

- **No R36 feed for Xavier.** `repo.download.nvidia.com/jetson/t194/dists/r36.4/Release` and `.../r36.5/Release` return 404; `t194/r35.6` returns 200; `t234` and `common` have `r36.4` and `r36.5` (HTTP probes, 2026-11-11). Armbian's installer says the same: "L4T 36.x never shipped a t194 feed" and takes the T234 userspace anyway (`extensions/jetson-l4t/files/l4t/install-l4t.sh`, CybrixSystems/armbian-build @ `b673d05`).
- **Packages and versions** (feed `t234/r36.5`, `Packages.gz`): `nvidia-l4t-core` 36.5.2-20260716114719 (3.7 MB, sha256 `014265f2…cacfa4`), `nvidia-l4t-cuda` 36.5.2 (6.7 MB, `88ea0b4e…ba5a`), `nvidia-l4t-3d-core` 36.5.2 (89 MB), `nvidia-l4t-gbm` 36.5.2, `nvidia-l4t-nvml`, `nvidia-l4t-init`; 36.5.0 builds are also still listed. `common/r36.5` has `cuda-compat-12-6` 12.6.36890662-1 (19.7 MB), `cuda-toolkit-12-6`, `libcublas-12-6`. CUDA-redist `cuda_compat` 12.9.40580548 (`https://developer.download.nvidia.com/compute/cuda/redist/cuda_compat/linux-aarch64/cuda_compat-linux-aarch64-12.9.40580548-archive.tar.xz`, 37.4 MB, sha256 `c03fe18b…1c898`, licence field "CUDA Toolkit", from `redistrib_12.9.1.json`).
- **jetson-nixos** (the one with the longest validation): R36.5.2 = JetPack 6.2.3, driver 540.5.0; `driverPackages = [l4t-core l4t-cuda l4t-3d-core l4t-gbm]`; the BSP's native CUDA is 12.6 but applications use `cudaPackages_12_9` whose RUNPATH puts `cuda_compat` 12.9.40580548 *ahead of* the system libcuda; `libnvrm_*` come from R36.5.2 `l4t-core` (`docs/integration.md` lines 46-54, `docs/validation.md` rows "R36 userspace" and "CUDA toolkit and selected cuBLAS"). Both compat 12.6 (native fill passed) and 12.9 (API 12090, SGEMM passed with cuBLAS 12.2.5.6) were exercised on Xavier. **Armbian** uses R36.4 userspace (`common` + `t234`), repacks the debs (`apt`'s solver and the L4T maintainer scripts, which test `/proc/device-tree/compatible`, refuse to install them) and takes GV11B firmware (netlists `NET*_img.bin`, absent from R36) from `t194/r35.6` `nvidia-l4t-firmware`.
- **Library layout** (checked by unpacking the debs): R36 libs live in `/usr/lib/aarch64-linux-gnu/nvidia/`, R35 in `.../tegra/`; the dirs do not collide, so both userlands can be installed side by side and chosen by `ld.so.conf.d` [INFERENCE: not tried].
- **The NvRm layer is a near-superset (R35 → R36 only adds, bar 2 `libnvrm_mem` symbols).** Exported symbols, R35.6.5 → R36.5.2 (`nm -D --defined-only`): `libnvrm_gpu` 171 → 187 (0 removed, 16 added: DomainScheduler, device-local submit info), `libnvrm_host1x` 86 → 88 (0 removed), `libnvrm_mem` 68 → 70 (2 removed, 4 added: `NvRmMemGetFdForRangeFromList`, `NvRmMemGetHwid`, ...). Device paths are the same in both generations (`/dev/nvgpu…`, `/dev/nvmap`, `/dev/nvhost-ctrl`, `/dev/host1x-fence`, `/dev/dri`). So R36 userspace is not an alien stack for Xavier: it is the next revision of the code we already run.
- **Licensing/redistribution.** L4T debs, firmware and CUDA fall under NVIDIA's separate licences; Armbian ships none of them in images and fetches at first boot (`extensions/jetson-l4t/README.md`), jetson-nixos keeps them out of git (`docs/licensing.md`). The OOT kernel sources are mixed MIT/GPL-2.0. [INFERENCE: I did not read the Jetson Software Licence text.] Policy for us, consistent with `xavier_os/packages/l4t`: private repack from NVIDIA's apt on the build host, never published; only our PKGBUILDs/patches go to git.

### A.2 (b) Does host CUDA need `nvidia.ko`?

- Evidence *for*: jetson-nixos's headless reference "includes an NVRM-only `nvidia.ko` path from the nvdisplay source", with a service that creates `/dev/nvidiactl` and `/dev/nvidia0` "because the NVRM frontend does not create those nodes"; "creating the nodes alone does not prove a working GPU" (`docs/integration.md` 64-74). Armbian patches 0006-0015 (MC helper, HAL/rmconfig T194 tables, `nv_platform_device_nvrm_probe()`) exist only to make this module probe on T194 with `nvidia,tegra194-nvrm` and to create `/dev/nvidia*`; its documented reason is graphics (`libnvidia-allocator` talks NVRM).
- Evidence *against* being required: R35.6.5 `libcuda.so.1` already contains the strings `/dev/nvidiactl`, `/dev/nvidia%d`, `/dev/nvidia-uvm` and R35 works with no `nvidia.ko`; the strings only prove shared code with dGPU builds, in R36 as well (`nvidia-l4t-cuda` 36.5.2 and compat 12.6 contain the same set). No log or doc in either project tests CUDA with the module absent.
- So: **[INFERENCE] 55-65% that plain host CUDA runs without it, nobody has shown it.** The cost of carrying it is known (OOT patches 0006-0015, 0018-0020 against 6.18.46/57; ~420 lines per §2) and is already in budget; risk is only that the 6.18 → 7.3 drift adds `nvdisplay` conftest breakage (+1-3 pd in the existing +4-12). Test X2 below.

### A.3 (c) sm_72 libraries and llama.cpp

Verbatim from jetson-nixos `docs/validation.md` 31-54 (Xavier, 6.18.57), SGEMM 32x32:

| Compiler/runtime | cuBLAS payload | UMD | Result |
| --- | --- | --- | --- |
| 12.6 | Jetson 12.6.4.1 | compat 12.6 | `ARCH_MISMATCH` (status 8) |
| 12.9 | Jetson 12.9.1.4 | compat 12.9 or native 12060 | `ARCH_MISMATCH` |
| 12.9 | SBSA 12.9.1.4 | compat 12.9 | `ALLOC_FAILED` (status 3) |
| 12.9 | **Jetson 12.2.5.6** | compat 12.9 | **pass**, all 1024 results, `CUDA_DISABLE_PTX_JIT=1` |

Original-payload inspection there finds no Volta SASS in Jetson cuBLAS 12.6/12.9 and native sm_72 in 12.2.5.6. That is the same cuBLAS our current 12.2 stack runs (baseline 9.07 tok/s), so cuBLAS does not change between the stock and mainline labels.

- **cuDNN: no evidence either way.** jetson-nixos lists cuDNN/TensorRT as unvalidated (`docs/validation.md` 110). The cuDNN 9.10 support matrix lists Volta only as compute capability 7.0 and marks pre-Turing "deprecated" (<https://docs.nvidia.com/deeplearning/cudnn/backend/v9.10.0/reference/support-matrix.html>); 7.2 is not mentioned. The JetPack 5 line (cuDNN 8.x) is the native sm_72 one [INFERENCE]. Anything needing cuDNN 9 on Xavier is untested and should not gate the port.
- **llama.cpp.** Builds with `-DCMAKE_CUDA_ARCHITECTURES=72` and nvcc 12.2/12.9 (both accept sm_72) produce native SASS. Its GEMM path calls cuBLAS (`cublasGemmEx` family) for FP16/F32 and its own MMQ kernels for quantised weights; the Qwen3-8B tg128 baseline runs mostly MMQ/MMVQ. With cuBLAS 12.2.5.6 on the loader path (RUNPATH or `LD_LIBRARY_PATH`, soname `libcublas.so.12`) everything stays as today [INFERENCE: ABI-compatible across 12.x minors]. The failure mode to fear is a *silent* swap to a newer Jetson cuBLAS (e.g. via `libcublas-12-6` as a dependency of `cuda-toolkit-12-6`) → `cublasCreate` fails at first use; guard with a test that checks the mapped `libcublas` path (jetson-nixos does exactly this). Fallback if cuBLAS ever breaks: `-DGGML_CUDA_FORCE_MMQ=ON` keeps quantised models working without cuBLAS for the hot path [INFERENCE, not run].

### A.4 (d) Could R35.6.5 `libcuda` + `cuda-compat-12-2` run on the R36 nvgpu/nvmap?

Re-verified today from `drivers/gpu/nvgpu` (R35.6.5 on build-host vs OE4T `patches-r36.5`) and the uAPI headers, and **correcting §3.3**: no ioctl was removed.

| Break | R35.6.5 | R36.5 | Effect on R35 userspace | Shim size |
| --- | --- | --- | --- | --- |
| ioctl numbers (`nvgpu`, `nvgpu-ctrl`, `nvgpu-as`) | - | superset: `_IOWR` 43/44 in ctrl, TSG 17-21, profiler, dbg 33 added | none | 0 |
| `AS_MAP_BUFFER_FLAGS_DIRECT_KIND_CTRL` (1<<8) | **mandatory**: `gk20a_as_ioctl_map_buffer_ex` returns `-EINVAL` without it (`ioctl_as.c:112`) | bit removed; `nvgpu_vm_translate_linux_flags` returns `-EINVAL` ("Extra flags") for any unconsumed bit (`vm.c`) | **every map ioctl fails** | ~3 lines (consume and ignore) |
| `IO_COHERENT` (1<<4, deprecated), `PLATFORM_ATOMIC` (1<<9) | accepted | bit 9 = `SYSTEM_COHERENT` (different meaning), bit 4 dropped | likely unused on Xavier [INFERENCE] | ~5 lines |
| characteristics bits 1 `PARTIAL_MAPPINGS`, 7 `USERSPACE_MANAGED_AS`, 23 `MAP_DIRECT_KIND_CTRL` | reported (`nvgpu_init.c:1062`) | gone (bits free in R36 header) | UMD may refuse paths when unreported | ~5 lines |
| `ALLOC_AS_FLAGS_USERSPACE_MANAGED` | 28 references in `common/mm` (`vm.c`, `vm_area.c`, `as.c`) | **0 references**; R36 `gk20a_as_translate_as_alloc_flags` silently ignores it | semantic: VM is kernel-managed instead; works only if the UMD's fixed-offset maps always sit in a reserved vm_area | unknown, 3-10 pd if mm core must be restored |
| `nvmap` ioctl structs (`NVMAP_IOC_*` encodes `sizeof`; `nvmap_ioctl()` is `switch (cmd)`, `nvmap_dev.c:385`) | `nvmap_alloc_handle` 16 B, `nvmap_handle_parameters`, `nvmap_query_heap_params`, `nvmap_sciipc_map.sci_ipc_id` u32 | +`numa_nid`, +`serial_id`, +`granule_size`, `sci_ipc_id` u64; +ioctl 107 | **R35 `NVMAP_IOC_ALLOC` (basic buffer allocation) gets `-ENOTTY`** | 4 legacy-size handlers: 100-250 lines, 3-6 pd |
| Syncpoints | `/dev/nvhost-ctrl` (string present in R35 and R36 `libnvrm_host1x`); R35 kernel `nvhost` presumably provides it [INFERENCE: grep of its `tegra/host` found no literal] | OOT `host1x-nvhost`/`host1x-fence` provide fences, not that node (forum 370627) | CUDA stream/fence paths may open `/dev/nvhost-ctrl` and fail [INFERENCE] | 0 if the UMD tolerates absence (R36's own lib carries the string and works); otherwise a large nvhost-ctrl emulation (≥10 pd) |

Judgement: **three independent ABI breaks, two certain (map flag, nvmap sizes), two unverified (managed VA, nvhost-ctrl)**, and every fix lives in NVIDIA code that OE4T rebases each release. Optimistic 8 pd, realistic 15-25 pd, tail unbounded; and it buys only "keep the R35 libcuda", which R36 userspace replaces for free (A.1). **Recommendation: do not shim.** The R35 userland remains the production userland of the *stock-5.10 `arch-usb` label* and Ubuntu; the mainline label uses R36 userspace.

*Cheap way to bound the shim anyway* (runs on the existing stock boot, no new kernel): X1 below.

### A.5 (e) Display: OOT `host1x`+`tegra-drm` vs mainline `tegra-drm` on T194

Facts:

1. **They cannot coexist.** Both provide `host1x`/`tegra-drm`. jetson-nixos disables mainline `DRM_TEGRA` and `TEGRA_HOST1X` and keeps only the built-in `TEGRA_HOST1X_CONTEXT_BUS` (patch `0003`), building OOT `host1x`, `host1x-fence`, `host1x-nvhost`, `tegra-drm`, `nvmap`, `nvgpu`, `nvidia` (`docs/integration.md` 76-90, `pkgs/kernel-config.nix` 81-84, `pkgs/nvidia-oot.nix` 141). nvgpu needs the OOT `host1x-nvhost` shim, hence OOT host1x; a mainline `tegra-drm` cannot be paired with the OOT `host1x`.
2. **OOT `tegra-drm` does contain T194 display.** `drivers/gpu/Makefile` exports `CONFIG_DRM_TEGRA_HAVE_DISPLAY=y`; `drivers/gpu/drm/tegra/Makefile` then builds `dc.o hub.o sor.o dpaux.o hdmi.o dsi.o dp.o`; match tables include `nvidia,tegra194-dc`, `-display`, `-sor`, `-vic`; `host1x/dev.c` has `nvidia,tegra194-host1x` → `host1x07`; `DRIVER_MODESET|ATOMIC|RENDER` are set and cleared only if no CRTC registers (`drm.c:909,1373`), exactly like mainline. This is NVIDIA's rebased copy of the mainline driver (copyright 2022-2025), so mainline's DT bindings (§5) should carry over [INFERENCE: not diffed against 7.3.x].
3. **No one reports it working on Xavier.** jetson-nixos: "Display, camera and hardware video support are outside the headless scope", "do not claim ... display" (`docs/validation.md` 312, `docs/archive/bringup-2026-09.md` 204); the display-hub/SOR/DPAUX DT nodes' state under its patched DTB is not documented. Armbian *plans* it: README says with the extension "the display driver on Xavier is tegra-drm.ko" and builds `tegra-udrm-gbm` (`tegra_gbm.so`, because NVIDIA's `libnvidia-allocator` needs a PCI GPU: "NVRM: No NVIDIA GPU found") plus `egl-gbm`, installs **KDE Plasma on Wayland only** ("X11 on Tegra EGL is a documented dead end"), and denies `nvidia-drm`/`nvidia-modeset`; but the board is `.wip`, the first-boot path "has not yet had a full clean-image validation run. Treat it as staging". So: intent and plumbing, no evidence of a lit panel.
4. **Mainline-only display is proven in principle**: the Armbian README states that without the extension the same board gives "display through `drm/tegra`, no GPU acceleration, no CUDA", and `04`/§5 verified the p2972 DT enables the HDMI path in v7.3.4. No board log either (the claim is documentation), so also [INFERENCE].
5. **Hyprland needs more than scanout.** On either driver, Aquamarine needs a GBM allocator and EGL. With Mesa's `libgbm` plus llvmpipe/kms_swrast, dumb-buffer scanout through `tegra-drm` is enough [INFERENCE from `05`/Aquamarine notes]. Accelerated Hyprland via NVIDIA's EGL (`egl-gbm` + `tegra_gbm.so`) is Armbian-only, untested with Hyprland, and not in scope.

Judgement [INFERENCE]: P(OOT `tegra-drm` lights HDMI on T194 within +3 pd) ≈ 60%, P(after up to +10 pd) ≈ 85%. The residual risk is regressions NVIDIA's fork never exercised on T194 (it dropped T194 in R36) and DT-binding drift of the 7.3 `tegra194.dtsi`. If it fails, the two-label fallback of §0/§6 stands: `arch-desktop` = mainline `host1x`+`tegra-drm` (no CUDA), `arch-cuda` = OOT stack headless.

### A.6 Recommendation and effort

1. **Userspace for the CUDA label: R36.5.2 `nvidia-l4t-core/cuda/3d-core/gbm` (t234 feed) + `cuda-compat` 12.9 (RUNPATH-first) or 12.6 + Jetson cuBLAS 12.2.5.6 + GV11B firmware from R35.6.** Keep the 12.2 toolkit for builds if preferred (nvcc 12.2 accepts sm_72). R35 userspace stays on the stock label.
2. **Packaging:** new PKGBUILD set `l4t-r36` next to `xavier_os/packages/l4t`, downloading from NVIDIA at build time into private storage, installing under `/usr/lib/aarch64-linux-gnu/nvidia/` with an `ld.so.conf.d` snippet; selecting R35 vs R36 per boot via a one-line systemd unit that rewrites that snippet from `uname -r` (or two roots) [INFERENCE: design not tried]. Effort 2-4 pd.
3. **Kernel side:** unchanged from §6 (OOT R36.5 `nvmap/nvgpu/host1x*/tegra-drm`, plus `nvidia.ko` unless X2 shows it is unnecessary). A.2 saves up to ~1-3 pd if `nvidia.ko` can be dropped; A.5 adds 0-10 pd on top of the §6 display line; A.4's rejection removes a 15-25 pd option. **Net effect on the §6 total: +0 to +4 pd** (+2-4 packaging, minus 0-3 if `nvidia.ko` can be dropped); A.5 only re-labels the existing display risk. Range stays ≈25-55 pd.

### A.7 Experiments that settle each point

| ID | Where | What | Settles | Cost |
| --- | --- | --- | --- | --- |
| **X1** | **stock boot (5.10, already working)** | `strace -f -ttt -e trace=openat,ioctl -s0 deviceQuery` and a short `llama-bench`; histogram ioctl `(type,nr,size)` for `nvgpu`/`nvmap`/`nvhost-ctrl`; record `ALLOC_AS` flags (managed bit), `MAP_BUFFER_EX` flags, whether `/dev/nvhost-ctrl` is opened and for what | A.4: bounds the shim (is managed VA used? which nvhost-ctrl calls?) | 0.5 h, no reboot |
| **X2** | OOT stack booted (E3/E4) | run vectorAdd/deviceQuery with `nvidia.ko` **not loaded** and no `/dev/nvidiactl`, then with it; `strace -e openat,ioctl` on `cuInit` | A.2 | 1 h |
| **X3** | E4 | R36.5.2 libs + compat 12.6 and 12.9 + cuBLAS 12.2.5.6: deviceQuery, SGEMM with `CUDA_DISABLE_PTX_JIT=1`, mapped-library paths; then llama-bench Qwen3-8B tg128 (abort < 8.2 tok/s, §8) | A.1/A.3, pairing and perf | 2 h |
| **X4** | E3b (OOT `host1x`+`tegra-drm` only, no `nvgpu`) | HDMI scanout: `modetest`/`kmscube`, `dmesg` for `tegra-dc`/`sor`/`hdmi`; then repeat with `nvgpu` loaded | A.5 | 2-4 h (+ serial) |
| **X5** | any x86 box or build-host build dir | cross-build OOT modules (nvmap, nvgpu, host1x*, tegra-drm, nvidia) against 6.18.y and 7.3.4 headers | drift for A.2/A.5 | 1-2 d (off-board) |

Order: X1 now (needs no new kernel), X5 in parallel off-board, then X2-X4 as soon as E3 exists. Abort/defer rules from §8 are unchanged; add: **if X3 fails with R36.5.2 libs on a booted OOT stack and the cause is in libcuda or `nvidia.ko` (not nvgpu), try 36.4 userspace (Armbian's pairing) before abandoning the track.**

### A.8 Sources (addendum)

- NVIDIA apt feeds: `https://repo.download.nvidia.com/jetson/{t234,common}/dists/r36.5/main/binary-arm64/Packages.gz`, `.../t194/dists/r35.6/...` (fetched 2026-11-11); `https://developer.download.nvidia.com/compute/cuda/redist/redistrib_12.9.1.json`.
- jetson-nixos: `docs/integration.md`, `docs/validation.md`, `docs/sources.md`, `docs/licensing.md`, `pkgs/kernel-config.nix`, `pkgs/nvidia-oot.nix`, `pkgs/userspace.nix` (repo `AkosSeres/jetson-nixos`, shallow clone 2026-11-11).
- Armbian: `extensions/jetson-l4t/README.md`, `files/l4t/install-l4t.sh`, `files/graphics/install-gbm.sh`, `files/tools/install-desktop.sh`, `files/dkms/0007,0013,0015*.patch`, `files/modprobe/denylist-nvidia-pci.conf` at `https://github.com/CybrixSystems/armbian-build/tree/b673d05018528b6735408bd777f4e3bf33d5becf`.
- OE4T `linux-nvgpu` and `linux-nv-oot` branch `patches-r36.5`: `drivers/gpu/nvgpu/os/linux/{ioctl_as,ioctl_ctrl,vm,ioctl}.c`, `include/uapi/linux/nvgpu*.h`; `drivers/gpu/{Makefile,host1x/dev.c,drm/tegra/{Makefile,drm.c,dc.c,hub.c}}`; `drivers/video/tegra/nvmap/nvmap_dev.c`, `include/uapi/linux/nvmap.h`. R35.6.5 counterparts from the public sources on build-host (`~/xavier-build/kernel/ks/kernel/{nvgpu,nvidia}`).
- Library analysis: `nvidia-l4t-core`/`-cuda` 35.6.5 (t194 feed) and 36.5.2 (t234 feed), `cuda-compat-12-6` 12.6.36890662-1; `strings`/`nm -D` on `libnvrm_{gpu,mem,host1x}.so`, `libcuda.so.1`.
- cuDNN support matrix: <https://docs.nvidia.com/deeplearning/cudnn/backend/v9.10.0/reference/support-matrix.html>.
