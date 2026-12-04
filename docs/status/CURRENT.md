# Where are we (dashboard, 2026-12-03)

One page. Details and every verified row: [`FEATURES.md`](./FEATURES.md) (single source of truth), [`cuda.md`](./cuda.md), [`REPLAY.md`](./REPLAY.md). Board `xavier-board`, Jetson AGX Xavier 32 GB,
`ssh xavier` (192.0.2.11). Arch Linux ARM + Omarchy on the NVMe; Ubuntu 20.04 retired (backup on build-host).

**Soak:** the 2026-11-13T21:24:17Z run was stopped at the user's direction after 1831 of 43200 seconds, to proceed with other work. Raw verdict INCOMPLETE: 0 fatal, error or warning events, 32 samples, mostly initial idle; no completed workload cycle. No 12 h pass is claimed. Evidence: report 36.

The 19:40Z run was stopped early after Chromium experiments overlapped two CUDX-25 failures (22 and 29 MiB CMA losses); attribution is unproven, and its result does not satisfy the uninterrupted 12 h bar (report 31 §5e). An earlier 2 h GPU-session soak passed (report 31 §5d).

**GPU compositing (report 33):** the opt-in GPU-composited Hyprland session renders on the GV11B; the user confirmed the picture and input at 1080p. On 2026-11-13 the installed `xavier-gpu-session` 0.1.0-2 Chromium wrapper passed a short board test with its GPU sandbox on: NVIDIA ANGLE, WebGL2 pixel readback correct, seccomp 2 and no nvrm channel errors (report 36). The helper and NVIDIA driver ioctls remain an additional attack surface. Xwayland GL clients still use llvmpipe; explicit sync hangs in NVIDIA EGL. The 4K60 picture was not watched. The board is kept in the GPU session by a persistent SDDM override; the packaged default remains software-rendered.

Row counts of the feature matrix (grep, `FEATURES.md`): WORKS 73, WORKS-WITH-CAVEAT 52, BROKEN 4, BLOCKED 1, NOT-TESTED 27, NOT-PLANNED 12, total 169.

## Boot menu (extlinux, TIMEOUT 3.0 s; the digit is read from the serial console only)

| Key | Label | Kernel | Use |
|---|---|---|---|
| 0 | `primary` | stock 5.10.216-tegra | serial-menu fallback (stock kernel, NVMe Arch root) |
| 1 | `arch-usb` | stock 5.10.216-tegra | rescue: boots the USB key (root `/dev/sda1`) |
| 2 / 3 | `arch-mainline-L1` / `-L2` | mainline `6.18.63-xavier1` (no GPU) | historical rungs, kept for rollback; CUDA does not work there |
| **4** | **`arch-mainline-L4` = DEFAULT** | **`7.3.6-xavier1-gpu` + `dla.dtb`** | **the desktop: Hyprland on the TV, CUDA 12.6, DLA Core 0/1, DeepStream 7.0, Docker/Podman, open-source NVML; a plain power-on lands here** |
| 5 | `arch-mainline-L4-prev` | `6.18.63-xavier3-gpu` | previous L4 kernel for rollback, never DEFAULT |
| 6 | `arch-mainline-L4-dla` | `6.18.63-xavier3-gpu` + DLA DTB | historical 6.18 DLA test entry |
| 7 | `arch-mainline-L5` | `7.3.6-xavier4k-gpu` | opt-in `64 KiB` / `nvidia-fs` GDS kernel (`0.80 GiB/s` `xcufile`, report 50) |

`6.18.63-xavier1-gpu` and `6.18.63-xavier2-gpu` are off the menu (files stay on disk). Only `xavier_os/scripts/usb/set_default_label.sh` may change DEFAULT (ADR 0013). A hanging L4 hangs every boot (no fallback label).

## Versions

| Component | Version | Source |
|---|---|---|
| Kernel (DEFAULT) | `7.3.6-xavier1-gpu` (`4 KiB` + `dla.dtb`, OOT host1x/nvmap/nvgpu/nvdla/tegra-drm + `0405`/`DESTROY_DUMB`, DT MAC `addr_assign_type=0`) | report 50, report 51, FEATURES K01/K09 |
| Stock kernel / firmware | 5.10.216-tegra, JetPack 5.1.7 / L4T R35.6.5 UEFI | AGENTS.md §0.0 |
| Omarchy | 4.5.0 base, package `omarchy-desktop` 0.1.0-5 deployed 2026-11-13 (0.1.0-4 kept for rollback); Arch rolling repos updated 2026-11-26 (191 packages, 0 pending) | report 31 §2, report 47 |
| Hyprland | 0.57.2 (CPU rendering, Mesa llvmpipe 26.3.1-3, LLVM 23.1.4; rebuilt by the 2026-11-26 update) | FEATURES D06, O01, report 47 |
| CUDA | **pure CUDA 12.6.85 / runtime 12060 on L4 (`cuda-*-12-2` uninstalled, `4294.90 MiB` freed; ADR 0024 + R53)** with cuBLAS 12.6.1.4, cuDNN 9.10.2, Nsight Compute and Tegra Nsight Systems; clean login `$PATH` & `LD_LIBRARY_PATH=/usr/local/cuda-12.6/lib64:/usr/lib/aarch64-linux-gnu/nvidia`; R36.5.2 driver 12060; plus **opt-in CUDA `13.0.2` toolchain** (`/opt/cuda-13.0` + `cuobjdump`/`nvdisasm` `13.0.85`, `xavier-nvcc-13` `sm_72`/`c++14` rewrite + `-cudart shared`, `xavier-cuda-13-env` with default `VF_CUBLAS_BF16_TC=1`/`SKINNY=1`, reversible `xavier-cuda-select` keeping `12.6` default, `volta-forever` `777438a` on `v0.1.7` `184a917` `bf16tc` `sm_72` + 10 forwarded libs + `cuCtxCreate_v4` fallback + `vf_cudart13_get_device_properties` `cudaDeviceProp` ABI translator & `*_v2` unified-memory remaps + `cuEventElapsedTime_v2`, `test_cuda13_full.sh` Gates A–E + `cublasLt` BF16 TC `0.668 TFLOPS`, **`llama.cpp` `aa75ff323` (`VF_CAPABILITY=7.5` `Llama-3.2-3B` `tg128 17.97 vs 17.74`, `Qwen3.8-27B` `qwen35` `tg32 2.68 vs 2.69`, `35` lowered kernels)**, **`cuda-extended` CUDA 13 `27/0/2w/2s` (`0 fail`)** & native 12.6 spot-check `6/0/1w`, `0` CMA/FD leaks in R58–R61); `12.2` stays only as a serial-menu `primary` baseline / rebuildable package in `xavier-os`. Post-cleanup: all 12 CUDA 12.6 + R36 packages pass `pacman -Qkk` (`0 altered files`), `check_default` PASS, login-shell `<cmath>` + `cublasSgemm` PASS, extended 28 pass / 0 fail / 1 warn / 2 skip, portability INCOMPLETE only on unprivileged-`ncu` & VMM partial-map, ORT and OpenCV PASS, GDS SKIP on L4 | `cuda.md` §2a, report 37, report 53, report 57, report 58, report 59, report 60, report 61, report 62 |
| nvgpu stack | NVIDIA R36.5.2 userland + out-of-tree host1x/nvmap/nvgpu/tegra-drm, loaded at boot by `xavier-gpu-load.service` (GPU cap 318.75..675.75 MHz, EMC 1331.2 MHz) | FEATURES K01, P02, P03 |
| Docker / Podman | Docker 29.10.1 (`daemon.json` log caps, `--gpus all` & `--runtime=nvidia` + full NVML/`nvidia-smi`/`1331 MHz` EMC CDI parity via `92-xavier-docker-cdi-nvml.conf`); **Podman 6.2.1** (`crun 1.31`, `netavark 2.1.0` + `CONFIG_NF_CONNTRACK_MARK=y`, `pasta` rootless + rootful default bridge NAT + `/run/cdi/xavier.json` GPU/NVML/`nvidia-smi`/`1331 MHz` EMC CDI) | FEATURES C01/C04/C07, report 51, report 52, report 53 |
| Open-source NVML / `nvidia-smi` | `/usr/local/lib/libnvidia-ml.so.1` & `/usr/local/bin/nvidia-smi` (`xavier_os/nvml/`, ABI `12.540.5.0`, `0 MiB` CMA, `GLIBC<=2.34`, EMC `1331 MHz` via `/etc/xavier/emc-pin.conf`; C/Python/PyTorch/Docker/Podman CDI verified) | report 51, report 52, report 53, FEATURES CU14 |
| `xavier_lite` (`sm_72`) & Vulkan | `xavier_lite/kernels/xavier_kernels.cu` -> `libxavier_lite_kernels.so` (`HAS_KERNELS=True`), `19.03x` AWQ GEMM speedup, `0.000000` paged attention diff, `146` non-HTTP + `37` HTTP `test_server.py` PASS + live `uvicorn` CUDA smoke; zero-env R36 Vulkan `1.3.251` compute via `/opt/xavier-vulkan/r36/libxavier_vk_icd.so` (`l4t-r36-vulkan` PKGBUILD, `vulkaninfo --summary` exit `0`, `check_vulkan_compute.sh` PASS, upstream TensorFold `-Dvulkan=true` stages 1–5 + attention/greedy/pointwise + kernel/gdn kernels PASS) | report 52, report 53, FEATURES CU26, G01 |
| Native Media (NVENC/NVDEC/VIC) | Isolated R36.5.2 multimedia under `/opt/xavier-media/r36` (`l4t-r36-multimedia` + `xavier-media` PKGBUILDs, `/dev/v4l2-nvdec`/`nvenc`), `/usr/local/bin/xavier-nvcodec` & `/usr/local/bin/xavier-video` (`ffmpeg`-piped H.264/HEVC/VP9 encode/decode/transcode via VIC BL->PL); `check_hw_codecs.sh` PASS (1080p 60f bench + MP4/WebM + transcodes, `CmaFree` delta `0 KiB`, `dmesg` clean) | FEATURES D07 |
| Power / Fan / EMC Control | `xavier-power` (`status --json` w/ 6 media devfreq engines, `watch`, `eco`/`15w-stock`/`15w-perf` profiles, `>15W` guard, `--persist`/`apply-saved`), `xavier-fancontrol` (`auto`/`quiet`/`balanced`/`cool`/`max`, `3 C` hysteresis, `>=82 C` `pwm1=255` failsafe, `pwm1_enable=2` restore), opt-in `xavier-powerd` (`EMC_DYNAMIC=1` drops EMC `1331.2 <-> 665.6 MHz`, live GPU/NVENC/NVDEC load boost + zero `tegra-dc` errors), `xavier-power` PKGBUILD + units (`MODE_15W_DESKTOP` default) | FEATURES P02, P04, P06, P07 |
| Firewall | **ufw active**, enabled for boot; SSH and Omarchy rules plus the ufw-docker block. Reboot persistence passed once on 2026-11-13 with rules retained; see report 35 §4 and FEATURES C06. |
| Display | LG TV SSCR2, EDID read, **1080p60 default**; 4K60 applies but is marginal (SCDC errors, `termadj` A/B inconclusive); 4K30 clean | FEATURES D01, D03 |
| llama.cpp (CUDA 12.2) | Qwen3-8B Q4_K_M pp512 150.35 / tg128 8.81 on xavier3 | report 30 §10 |

## What works (evidence-backed)

* Plain power-on and cold boot without the key (S8 PASSED 2026-11-13); 3 unattended DEFAULT boots + 1 serial-attached boot on xavier3 (ssh 54-61 s, retry counter 3).
* Omarchy/Hyprland session on the TV (SDDM autologin), CMA leak fixed (DISP-32 PASS), CUDA (cuda-extended 23 pass + stress 5/5), Docker 10/10, BBR, zram zstd, `/dev/cec0`, VNC handshake.
* Reproducible package/rootfs builds (identical rebuilds, report 20). Validation: tier 1 `mainline-l4` 109 pass / 0 fail on xavier2 and xavier3; tier 2 functional 52 pass / 0 fail on xavier2, 51 pass / 1 fail on xavier3 (`DSK-10` R01 VNC timing flake; the test was fixed afterwards, report 31 §3).

## Known issues

* Packaged default desktop renders on the CPU (`D06`); 4K60 is marginal. CUDA 12.6 is opt-in and incomplete: managed-memory hints fail, native GPUDirect Storage is unavailable, and staged TensorRT 10.3/10.4 fail builder configuration. System Docker now passes standalone `--gpus` and explicit NVIDIA-runtime CUDA checks; persistence across board reboot remains unverified (`C04`).
* Host firewall: ufw is active (2026-11-13); published container ports stay reachable from the LAN (ufw-docker default trusts RFC1918), the stock `primary` kernel has none; ssh password auth on and the `user` password sits in `AGENTS.md` (accepted risk, SECURITY NOTE there).
* After a soft `poweroff` the board is in soft-off: replugging the barrel plug does not power it on, press POWER (never FORCE RECOVERY).
* Stale Ubuntu copy still on the eMMC (not before 2026-11-26); repo not signed (Gate B open).

CUDA 12.6 queue: expand validation of the newly built `sm_72` PyTorch wheel beyond its CUDA smoke tests; validate NCCL beyond one rank where hardware permits; the DLA device-tree + signed-driver boot is validated on the `arch-mainline-L4-dla` label (report 38); validate additional APIs, profiler features and the installer. The NVIDIA Jetson cuDSS packages surveyed contain no `sm_72`-compatible image, and no source for a native port has been identified. Upstream PyTorch aarch64 wheels fail on `sm_72`; `cudlaDeviceGetCount` reports 2 on the `arch-mainline-L4-dla` label. Native llama.cpp inference, cuDNN convolution, VMM cross-process sharing, Tegra Nsight Systems CUDA tracing, single-rank NCCL AllReduce, an NVIDIA OCI CSV-mode container and selected toolkit libraries have passed focused tests. See [report 37](../research/omarchy-port/37-cuda-126-native.md).

**Validation scope:** the owner has no second Xavier. Independent-board installation and cross-board NCCL validation are unavailable, not passed; release evidence must say **single-board only**. Continue all feasible single-board development and validation.

Detailed test sequence, pass criteria and safety gates for sparse solver, Docker GPU, managed memory, native GDS, DLA and TensorRT: [`cuda126-validation-queue.md`](./cuda126-validation-queue.md).

CUDA 12.6 full-support gap plan (what is still missing, the G1-G15 matrix and phases P1-P4): [`docs/projects/cuda126-full-support.md`](../projects/cuda126-full-support.md).

**PyTorch build preservation:** the clean `sm_72` source build finished 2026-11-16 and its static gate passed (446 `sm_72` cubins). The wheel passed focused CUDA smoke: FP32 matmul, convolution and SDPA with autograd; [output](../research/omarchy-port/30-evidence/cuda126-pytorch-wheel-smoke-20261116.txt). Its SHA-256 is `f311263d10b03a499f5127e482f59766beede957bfe08fd4122672fc720d4c14`. The private archive at `~/xavier-backups/pytorch-cuda126/pytorch-sm72.CKhlfAtW-20261116T182545Z` was restored to a temporary Xavier shadow tree and passed the resume preflight; a real build from that restored copy was not run. A separate guarded same-tree shadow build passed its static gate but failed extended GPU integration; later fixes passed against a temporary linked library, not a new wheel. `ccache` 4.14.1-1 is installed with an isolated launcher; repeated GCC and CUDA fixture compiles hit the cache, but PyTorch speedup and bit-identical rebuilds are unproven. [Details](./cuda126-validation-queue.md#8-native-xavier-flashattention).

The standalone FP16 attention implementation includes GQA/MQA, dropout and device-resident Philox state. Its current revision passed **316 full-suite checks**; each of CUDA memcheck, initcheck, synccheck and racecheck passed **262 quick checks** with zero sanitizer errors (racecheck zero warnings). The memcheck used an earlier test-harness revision with identical kernel sources. The tile loaders now issue every LDG before the first STS (the interleaved form serialized the cache latencies; measured 0.880→0.724 ms forward at d64, backward d128 −6.8%, d128 forward unchanged because it is memory-pipe bound). [Details](cuda126-validation-queue.md#8-native-xavier-flashattention).

An earlier opt-in PyTorch wheel passed focused SDPA/ATen dispatch, numerical and gradient tests for supported FP16 cases, but its reproducibility gate failed because pthreadpool forced an unexpected `/usr/bin/ccache` C/C++ launcher. It predates the GQA/MQA and dropout integration described below.

The follow-on PyTorch GQA/MQA shadow wheel passed its static gate but failed stock-backward GPU integration. A subsequent temporary library, built by recompiling only five changed attention objects and reusing the other build objects, passed the stricter integration suite including GQA/MQA, dropout and CUDA graph replay for the tested cases. A **private wheel** assembled from that library also passed the same GPU integration suite and an isolated pip install/import; both checks loaded its CUDA libraries from the extracted or installed wheel. The original wheel is unchanged ([queue](cuda126-validation-queue.md)). PyTorch emitted a graph stream-mismatch warning. This wheel uses the board's CUDA and retained Python environment and is not cleared for redistribution; dependency resolution, bit-identical rebuilds, cache speedup and full board restoration remain untested.

**FlashAttention integration 4** adds top-left non-square causal masks, head dim 129-256, GQA/MQA routing, dropout Philox and CUDA graph replay to the PyTorch glue. Its temporary library and a private wheel built from the same bytes passed the 84-check integration suite with byte-identical results; the wheel installs offline into `/home/user/.local/venvs/xavier-torch-cuda126-int4` and maps both CUDA libraries from the venv. A paired-timing benchmark against the stock Sm70 kernels shows the FA path **slower for every measured prefill shape (0.37-0.83x) and for backward (0.51-1.03x); decode is parity**; no speed advantage is claimed ([evidence](../research/omarchy-port/30-evidence/pytorch-flash-integration4-20261125.txt)).

**Reproducibility in progress:** the earlier PyTorch experiment's 35 Python package versions have a post-hoc wheel hash lock. An offline installation into a separate environment succeeded, but `pip check` failed: the old PyTorch wheel and cuDSS require missing NVIDIA packages and conflicting NCCL/NVSHMEM versions; cuSPARSELt also reports an unsupported platform. The lock captures that experiment, not a dependency-consistent or GPU-compatible solution. A clean input closure and a clean rebuild matching hashes remain required; integration-4 GPU validation is done. See [report 37](../research/omarchy-port/37-cuda-126-native.md).

**Jetson-aware NCCL / open-source NVML:** NCCL 2.30.7 built with the Xavier patch passed a **7/7 same-GPU two-rank quick matrix** (in-process and multi-process, with `NCCL_MAX_CTAS=2`); the peer-failure control reported a connection error after 65 seconds. PyTorch's NCCL integration also passed repeated two-process, same-GPU integer all-reduce, all-gather and broadcast, and asynchronous FP32 all-reduce from the private wheel. The full native matrix passed **11/18**: same-GPU paths remained P2P despite forced SHM/NET requests, and uncapped CTAs timed out. Six integer-average datatype checks were skipped. Two independent full builds are byte-identical after zeroing nvcc's per-process `__nv_module_id` field; natural builds differ only in that identifier. Communicator recovery, multiple devices and inter-board operation remain unverified; [details](cuda126-validation-queue.md). NVIDIA still omits NVML on Jetson, so `xavier_os/nvml/` (`libnvidia-ml.so.1`, ABI `12.540.5.0`) now provides clean-room sysfs/procfs telemetry with `0 MiB` CMA cost, verified with `test_nvml`, PyTorch `2.14.1`, and `ubuntu:22.04` Podman CDI containers ([report 51](../research/omarchy-port/51-7.3-default-podman-nvml.md)).

**Queued — native sparse direct solver:** experimental `scripts/llm/xavier_sparse/` SPD Cholesky and unpivoted symmetric-indefinite LDLᵀ passed **3,798 full-suite checks / 0 failed** on one Xavier. All four CUDA sanitizer tools passed the 3,430-check quick suite with zero errors. Ill-conditioned or outside-class cases were sometimes rejected rather than solved; general indefinite pivoting remains open. [Details](cuda126-validation-queue.md#1-native-sparse-direct-solver-and-cudss-compatibility). Assess a clean-room cuDSS-compatible API/ABI against consumer calls and licensing; no cuDSS compatibility is claimed.

**Queued — managed memory:** investigate native prefetch and GPU preferred-location support, including driver changes where feasible; verify real API semantics and data migration rather than masking errors. The current device reports `concurrentManagedAccess=0`, and Tegra prefetch is documented as unsupported.

**GPUDirect Storage — M1–M5 done (2026-11-23):** a first-party open-source `libcufile` replacement (`xavier_os/gds/xcufile`, MIT, decision `0022`) reads and writes NVMe data straight into pinned host memory through `nvidia-fs` (nvfs), on the 64 KiB test kernel `arch-mainline-L5` = `6.18.63-xavier4k-gpu`. Reads 64 KiB–4 MiB and a 4 MiB write are byte-exact against the same-file reference, 700 register/read/deregister cycles are leak-free, and 512 MiB reads run at 1.64 GiB/s (4 MiB chunks) vs `dd` 1.8 GB/s. Proof of routing is a kprobe count, never a correct copy: `xavier_os/validate/gds/run_gds_check.sh` (PASS: 140/739 hits, 0 dmesg errors). Kernel prerequisites: `VARIANT=gds64k` + OOT patches 0407/0408/0409 and `patches/gds/0001..0003`. Limits: NVIDIA's own `libcufile` 1.11.1 still refuses Xavier; host-pinned/managed buffers only; synchronous only; the 64 KiB kernel is a test label and `DEFAULT` stays `arch-mainline-L4`. Details: `docs/research/omarchy-port/39-gds-port.md` §10, `docs/decisions/0022-xcufile-opensource-gds.md`, `docs/projects/xcufile.md`.

**Queued — TensorRT and DLA:** TensorRT 10.4's builder (`createBuilderConfig`) fails even for a GPU-only network; with the DLA driver live it reports 2 DLA cores but fails with the same T194 SRAM message, so the 10.4 userspace has no working T194 entry and we cannot fix it on the board. The JetPack 5 TensorRT 8.5.2 baseline builds **and runs** a GPU engine plus a DLA-requested conv engine whose every output element matched a host reference on three runs (2026-11-23, `TRT85_DLA=1`), with a negative control; TensorRT logs three DLA-loadable tactic-deserialize warnings first, so **placement is unverified** and the result is not a proven DLA execution. The DLA device-tree candidate and signed driver boot on the `arch-mainline-L4-dla` label (menu 6, never DEFAULT): both `nvdla` nodes probe, `/dev/nvhost-ctrl-nvdla0/1` exist, udev autoloads the module, `cudlaDeviceGetCount` = 2 (report 38). [Evidence and limits](./cuda126-validation-queue.md#6-tensorrt).

**CUDA 12.6 portability, 2026-11-19:** runtime 13/13 and CUDA math libraries 19/19 passed; NVIDIA EGLStream/EGLImage–CUDA data transfers passed. nvJPEG baseline and progressive cases passed, but the imaging suite failed four NPP checks (stride errors and bilinear comparison). CUDA-GDB passed with a temporarily staged vendor debugger backend, which is not installed. [Evidence and limitations](./cuda126-validation-queue.md#7-reusable-cuda-feature-coverage-and-129-comparison).

## What needs the user

1. **USB keyboard/mouse**: verified 2026-11-13 with a Logitech wireless receiver in the GPU session (keyboard and mouse events, cursor moves, `I01`); still to try: typing the lock-screen password, SDDM, a wired keyboard, the default software session (`MAN-05`).
2. **Audio**: confirmed audible on the TV by the user 2026-11-13 ("audio works"; default sink HDMI3, volume 0.71, chosen by hand). Still open: making the HDMI sink the default automatically, and the analog output and microphone (`A03`).
3. **TV hotplug**: unplug/replug the HDMI cable and a USB device (`MAN-03`); also judge the picture (`MAN-02`).
4. ~~ufw decision~~: **done 2026-11-13** (report 34). Left: prove the persistence on the next reboot (`ssh xavier 'systemctl is-enabled ufw; sudo ufw status | head -12'`, `enable_ufw.sh status`; if ssh is down use the build-host console and `sudo ufw --force disable`).
5. **Rescue key**: plugging the USB key back in is optional (cold boot works without it; the `BOOT-12` check wants it present).
6. Go for the eMMC stale-copy cleanup after 2026-11-26; go before any extra reboot drill.

## Replay validation (workstation, over `ssh xavier`; do not run during the soak)

```sh
make -C xavier_os validate            # tier 1 state checks, 1-2 min, read-only
make -C xavier_os validate-functional # tier 2 functional, ~22 min
make -C xavier_os validate-cuda       # CUDA device + extended suite, ~3-4 min
make -C xavier_os validate-all        # tier 1 + tier 2, ~25 min
make -C xavier_os validate-test       # off-board self-test on fixtures, no board
# opt-ins: DEEP=1 (lock/logout, 16 GiB CUDA stress), MODESETS=1 (4K/720p switches), REBOOTS=N (needs a GO + serial reader)
```

Soak tool: `xavier_os/validate/soak/soak.sh launch|status|stop|summarize` (report 31 §5, §7). Full map of features to test ids: [`REPLAY.md`](./REPLAY.md).

## Recovery

* Runbook: [ADR 0013](../decisions/0013-default-boot-entry-policy.md) "Recovery runbook". No ping/ssh within ~10 min of power-on = a hang. **Never press reset repeatedly** (4 starts without `nvbootctrl verify` lock the board, ADR 0003).
* Steps: arm the serial key on build-host (`e1_serial.sh pick 0 400`, digit 0 = `primary`, 1 = `arch-usb`), physical cold power cycle (barrel plug out/in), then on primary `set_default_label.sh restore`. After a soft-off press the POWER button.
* Lockout (`RootfsStatusSlotA = 0xFF`): UEFI menu (ESC, Device Manager, NVIDIA Configuration, OS chain A status = Normal) or the ADR 0003 route. Needs build-host's serial: a standing dependency.
* Kernel rollback without a hang: menu key 5 (xavier2) or 0 / 1.

## Open decisions

* ufw: whether LAN hosts should also need `ufw-docker allow` for published ports (`ufw-docker install --docker-subnets`; the Omarchy default trusts RFC1918); eMMC stale copy cleanup (after 2026-11-26); sudoless docker group (`C03`); `user` password rotation / sshd hardening (declined for now).
* Upstream plan: hybrid, private first (ADR 0015, `docs/decisions/0015-omarchy-fork-and-upstream.md`, status Accepted-private-first, report 29): nothing is public.
* GPU-composited desktop, 4K60 margin (cable/port or 4:2:0), CUDA 12.6 remaining capabilities and PyTorch/TensorRT integration, GPU-in-container CUDA, signed repo (Gate B), MAXN (not approved), E1b runtime services without `efi=noruntime`.
* The user chose to proceed without waiting for the 12-hour soak; the run remains INCOMPLETE, not a pass.
