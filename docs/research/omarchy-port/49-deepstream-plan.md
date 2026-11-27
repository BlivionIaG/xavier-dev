# Plan — NVIDIA DeepStream on Jetson AGX Xavier (Arch Mainline 6.18 / 7.3 + Stock 5.10 Fallback)

Date: 2026-11-27
Status: **Off-board architecture + static binary inspection complete; board tests (`DS-1`..`DS-3`) PENDING USER GO.**

---

## 1. Problem Statement

The user requires **NVIDIA DeepStream** working on the Jetson AGX Xavier (`sm_72`, T194):

1. DeepStream's `nvinfer` plugin depends on **TensorRT** (previous board checks hit `TensorRT 10.4` failing at `createBuilderConfig()` on T194, `FEATURES.md` `CU11`).
2. DeepStream's hardware video pipeline (`nvv4l2decoder`, `nvv4l2h264enc`, `nvvideoconvert`, `nvbufsurface`) depends on `nvidia-l4t-multimedia` + `nvidia-l4t-gstreamer` talking to the kernel media engines (NVDEC/NVENC/NVJPG/VIC), none of which are currently installed on Arch.
3. Arch Linux ARM ships `gstreamer 1.28.9` and rolling `glibc`, whereas NVIDIA's prebuilt DeepStream SDK plugins are built for **Ubuntu 20.04 (GStreamer 1.16, DS 6.3, R35)** or **Ubuntu 22.04 (GStreamer 1.20, DS 7.0, R36)**.

---

## 2. Kernel & Host Readiness (Verified Against Live Board + OOT Source)

### 2.1 Kernel media engines are ALREADY bound (`6.18.63-xavier3-gpu` & `7.3.6-xavier1-gpu`)

Read-only inspection on `6.18.63-xavier3-gpu` and `nvidia-oot/drivers/gpu/drm/tegra/{nvdec,nvenc,vic,nvjpg}.c` establishes:

- OOT `tegra-drm.ko` already compiles and binds all 6 T194 host1x media engines with explicit `nvidia,tegra194-*` DT matches:
  - `/sys/bus/platform/drivers/tegra-nvdec`: `15140000.nvdec`, `15480000.nvdec` (`HOST1X_CLASS_NVDEC`, `nvidia/tegra194/nvdec.bin`)
  - `/sys/bus/platform/drivers/tegra-nvenc`: `154c0000.nvenc`, `15a80000.nvenc` (`HOST1X_CLASS_NVENC`, `nvidia/tegra194/nvenc.bin`)
  - `/sys/bus/platform/drivers/tegra-nvjpg`: `15380000.nvjpg` (`HOST1X_CLASS_NVJPG`, `nvidia/tegra194/nvjpg.bin`)
  - `/sys/bus/platform/drivers/tegra-vic`: `15340000.vic` (`HOST1X_CLASS_VIC`, `nvidia/tegra194/vic.bin`)
- All matching Tegra194 firmware blobs/symlinks already exist under `/usr/lib/firmware/nvidia/tegra194/{nvdec,nvenc,vic,nvjpg}.bin` and `/usr/lib/firmware/tegra19x/nvhost_{nvdec040_ns,nvenc070,nvjpg012}.fw`.
- **Clarification of `FEATURES.md` `D07` note:**
  - `failed to register host1x actmon: -19` in `dmesg` is a non-fatal `dev_info` log (`nvdec.c:916`, `nvenc.c:691`/`707`, `vic.c:775`, `nvjpg.c:693`); probe still succeeds, sets engine clocks, initializes devfreq, and binds all 6 devices. It does **not** abort probe or block codecs (it only disables `actmon`-driven DVFS).
  - R36 `tegra-drm` is **NOT** a V4L2 M2M kernel driver (`CONFIG_VIDEO_TEGRA_VDE` does not apply here). On L4T R36, NVIDIA's hardware codecs operate through DRM/host1x (`HOST1X_CLASS_*` via `/dev/dri/renderD128` + `/dev/nvmap` + `/dev/host1x-fence`) and a userspace `libv4l2_nvvideocodec.so` plugin.
  - That is why `nvidia-l4t-init` (`36.5.2-20260716114719`, `/etc/udev/rules.d/99-tegra-devices.rules:50-52`) intentionally creates `/dev/v4l2-nvdec` and `/dev/v4l2-nvenc` as character devices `c 1 3` (major 1, minor 3) on `bind` so `libv4l2` can open and route them into `libtegrav4l2.so` / `libnvvideo.so` / `libnvrm_host1x.so`:
    ```udev
    KERNEL=="15480000.nvdec", DRIVER=="tegra-nvdec", ACTION=="bind", RUN+="/bin/mknod -m 666 /dev/v4l2-nvdec c 1 3"
    KERNEL=="154c0000.nvenc", DRIVER=="tegra-nvenc", ACTION=="bind", RUN+="/bin/mknod -m 666 /dev/v4l2-nvenc c 1 3"
    ```

### 2.2 Remaining Host / CDI Wiring (Pending User Go)

1. `l4t-init 35.6.5-2` currently only creates `/dev/v4l2-nvenc` (`c 1 3`), **not `/dev/v4l2-nvdec`**. An Arch udev drop-in for `15480000.nvdec` (`c 1 3`) supplies `/dev/v4l2-nvdec` alongside `/dev/v4l2-nvenc`.
2. System Docker CDI (`scripts/llm/xavier_container/publish_xavier_cdi.sh`) currently exposes the R36 compute nodes and `/usr/lib/aarch64-linux-gnu/nvidia`; DeepStream hardware video in a container also needs `/dev/dri/renderD128`, `/dev/host1x-fence`, `/dev/v4l2-nvdec`, and `/dev/v4l2-nvenc` mapped into the container (either in a DeepStream container override or an extended CDI spec once verified).

---

## 3. Off-Board Static Binary Inspection Findings (2026-11-27, build-host)

All inspected DEBs were downloaded from `https://repo.download.nvidia.com/jetson/` and SHA-256 verified against NVIDIA's `Packages` index:

### 3.1 TensorRT 8.6.2.3 (`libnvinfer8_8.6.2.3-1+cuda12.2_arm64.deb`, `common/dists/r36.3`)

- **Size:** `221 MiB` (`/usr/lib/aarch64-linux-gnu/libnvinfer.so.8.6.2`, SHA-256 `eea369672f2398a9973fdbed34d8d003b3c8aebca12b764bd10c8ae9242f8544`).
- **Xavier (`sm_72`) coverage:** `strings` analysis shows **65 `sm_72`** and **41 `compute_72`** hits (`--arch=sm_72`, `-arch=compute_72`, `.target sm_72`, `SPA_SM_70_SM_72_SM_75`), plus explicit Xavier DLA rules (`Only Xavier and Orin are currently supported`, `Xavier DLA does not support exclusive average pooling`).
- **Caution:** `libnvinfer.so.8.6.2` also contains `"Add the maximum per-core SRAM size for the new device."` (the same assertion message hit by TensorRT 10.3/10.4). Static strings prove T194/SM72 kernels and DLA rules are still present in 8.6.2, unlike 10.4 where Volta/Xavier builder paths were stripped, **but live runtime builder execution (`DS-1`) must still verify `createBuilderConfig()` on Xavier.**

### 3.2 R36.5.2 Multimedia & GStreamer (`nvidia-l4t-multimedia` + `nvidia-l4t-gstreamer` `36.5.2-20260716114719`)

- `libnvbufsurface.so.1.0.0` `NEEDED`: `libnvrm_mem.so`, `libnvrm_surface.so`, `libnvrm_chip.so`, `libEGL.so.1`, `libnvos.so`, `libnvbuf_fdmap.so.1.0.0`, `libnvrm_gpu.so` — **exact match** to the R36.5.2 libraries already installed in `/usr/lib/aarch64-linux-gnu/nvidia/` by `l4t-r36-core` (plus standard `libglvnd` `libEGL.so.1`).
- `libnvbufsurftransform.so.1.0.0` `NEEDED`: `libnvrm_host1x.so`, `libEGL.so.1`, `libnvvic.so`, `libnvbufsurface.so.1.0.0`, `libcuda.so.1`.
- `libnvvideo.so` uses `NvRmHost1xChannelOpen` / `NvRmHost1xStream*` / `NvRmMem*` (NOT `/dev/video*` or legacy `/dev/nvhost-nvdec` direct nodes).
- `libv4l2_nvvideocodec.so` -> `libtegrav4l2.so` targets `/dev/v4l2-nvdec` and `/dev/v4l2-nvenc` (with fallback strings for `/dev/nvhost-nvdec` / `/dev/nvhost-msenc`).
- `libnvmedia.so` explicitly mentions `"Nvmedia: VP8 Enc not supported in T194 & T234"` and `libnvbufsurftransform.so` references `194`/`234`. However, `libnvmedia_ide_sci.so` / `libnvvideo.so` query `NvTegraSysGetChipId` (`Unsupported chip type`), so live hardware probing on Xavier (`DS-2`) is required to confirm T194 is accepted at runtime.

---

## 4. Recommended Architecture

### Primary Path: Containerized DeepStream 7.0 on Mainline Linux (`6.18.63-xavier3-gpu` & `7.3.6-xavier1-gpu`)

Run DeepStream inside an **Ubuntu 22.04 ARM64** Docker container using our existing CDI GPU runtime (`C04`, `runc` default + `--gpus all`), cleanly isolated from Arch's rolling GStreamer 1.28.9 and glibc:

- **Base:** `ubuntu:22.04` (arm64, GStreamer 1.20)
- **L4T R36.5.2 Multimedia layer inside container:** `nvidia-l4t-nvsci`, `nvidia-l4t-multimedia-utils`, `nvidia-l4t-multimedia`, `nvidia-l4t-camera`, `nvidia-l4t-gstreamer` (`36.5.2-20260716114719`) matching the host's R36.5.2 `libnvrm_*` and `libcuda.so.1` mounted read-only via CDI.
- **CUDA & DeepStream layer:** `cuda-cudart-12-2` / `libcublas-12-2` + `libcudnn8` (`8.9.4.25`) + `deepstream-7.0` (`7.0.0-1`, `r36.3` feed) + `libnvinfer8` (`8.6.2.3-1+cuda12.2`).
- **Device & driver wiring:** Host mounts `/usr/lib/aarch64-linux-gnu/nvidia` (RO) + `/dev/nvhost-*-gpu`, `/dev/nvmap`, `/dev/nvhost-ctrl`, `/dev/dri/renderD128`, `/dev/host1x-fence`, `/dev/v4l2-nvdec`, `/dev/v4l2-nvenc`.

#### Decision Matrix / Built-in Fallbacks

| Subsystem | Ideal Outcome (Mainline R36) | Fallback if Gate Fails on T194 |
|---|---|---|
| **Inference (`nvinfer`)** | `libnvinfer8` **8.6.2.3** passes `DS-1` on `sm_72` (+ DLA if enabled) | 1. Rebuild open-source `gst-nvinfer` / `nvdsinfer` against proven **TensorRT 8.5.2** (`CU11`, isolated CUDA 11.4 runtime inside container), OR<br>2. Use `nvinferserver` / GStreamer over already-verified **ONNX Runtime CUDA EP 1.22** (`CU24`, 639/719 models on CUDA 12.6). |
| **Video decode/encode (`nvv4l2*`)** | `nvidia-l4t-multimedia 36.5.2` passes `DS-2` on `renderD128` (`NVDEC` + `NVENC` + `VIC`) | Use GStreamer software codecs (`avdec_h264`, `videoconvert`, `x264enc`) feeding GPU `nvvideoconvert` / CUDA tensors, OR use **Path 2 (Stock 5.10 kernel)** when full HW codec throughput is needed. |

### Secondary / Zero-Risk Fallback Path: DeepStream 6.3 on `primary` (`5.10.216-tegra`, R35.6.5)

When booted into `primary` (serial menu key `0`), Xavier runs NVIDIA's native R35.6.5 kernel and userland where **DeepStream 6.3** (`TensorRT 8.5.2`, CUDA 11.4, native `/dev/nvhost-nvdec`/`msenc`/`vic`/`nvdla`) is 100% vendor-supported.

---

## 5. Three-Gate Board Validation Plan (**PENDING USER GO**)

No packages or containers have been run on the Xavier board yet. Execute sequentially only after user approval:

1. **Gate `DS-1` — TensorRT 8.6.2.3 disposable `sm_72` probe (host CUDA 12.2 + R36 driver):**
   - Script: `scripts/llm/xavier_deepstream/validate_trt86.sh --accept-nvidia-eula`
   - Downloads/verifies `r36.3` `libnvinfer8` 8.6.2.3, `libnvinfer-dev`, `libnvinfer-headers-dev`, and `libcudnn8` into `/var/tmp`, compiles & runs `trt86_gpu_probe.cpp` against `/usr/local/cuda-12.2` and `/usr/lib/aarch64-linux-gnu/nvidia`, and removes everything on exit.
   - Pass criteria: `createBuilderConfig()` succeeds, GPU FC+ReLU engine builds/serializes/infers with exact numerical output (optional `TRT86_DLA=1` also exercises DLA conv engine build).
2. **Gate `DS-2` — R36.5.2 Hardware Video Codec (`NVDEC`/`VIC`/`NVENC`) probe:**
   - Stage `/dev/v4l2-nvdec` (`c 1 3`) udev rule for `15480000.nvdec` alongside `/dev/v4l2-nvenc`.
   - Inside an Ubuntu 22.04 container with `nvidia-l4t-multimedia` + `nvidia-l4t-gstreamer` `36.5.2` and `/dev/dri/renderD128` + `/dev/host1x-fence` + `/dev/v4l2-nv*`, run `gst-inspect-1.0 nvv4l2decoder`, `gst-launch-1.0 videotestsrc num-buffers=30 ! nvvideoconvert ! nvv4l2h264enc ! h264parse ! nvv4l2decoder ! fakesink`, verifying non-zero NVDEC/NVENC output and clean `dmesg`.
3. **Gate `DS-3` — DeepStream 7.0 End-to-End Container Pipeline:**
   - Build `scripts/llm/xavier_deepstream/Dockerfile.ds70` on the board (or build-host) and run a `deepstream-app` / `gst-launch-1.0` sample config (`filesrc ! qtdemux ! h264parse ! nvv4l2decoder ! m.sink_0 nvstreammux ! nvinfer ! nvvideoconvert ! nvdsosd ! fakesink`) over `--gpus all` + media device mappings, measuring FPS and live power via `xavier_os/scripts/power/xavier-power.sh`.
