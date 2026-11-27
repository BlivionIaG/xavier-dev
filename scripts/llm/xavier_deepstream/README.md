# DeepStream 7.0 Stack & Probes (`6.18.63-xavier3-gpu` & `7.3.6-xavier1-gpu`)

Design rationale and validation results: [`docs/research/omarchy-port/49-deepstream-plan.md`](../../../docs/research/omarchy-port/49-deepstream-plan.md).

All three validation gates (**`DS-1`** TensorRT 8.6.2.3 + CUDA 12.2, **`DS-2`** R36.5.2 HW codecs `VIC`/`NVENC`/`NVDEC`, **`DS-3`** DeepStream 7.0 `deepstream-app` ResNet18 FP16 at `132.5–134.5 FPS` avg) passed on both `6.18.63-xavier3-gpu` (`arch-mainline-L4`) and `7.3.6-xavier1-gpu` (`arch-mainline-L5`).

## Files

- [`validate_trt86.sh`](validate_trt86.sh) + [`trt86_gpu_probe.cpp`](trt86_gpu_probe.cpp): disposable **Gate `DS-1`** probe testing R36.3 `libnvinfer8` (`8.6.2.3-1+cuda12.2`) + `libcudnn8` (`8.9.4.25`) + `nvidia-l4t-dla-compiler` (`36.3.0-20240506102626`) against the host's `/usr/local/cuda-12.2` and R36 `/usr/lib/aarch64-linux-gnu/nvidia` driver libs. Requires `--accept-nvidia-eula`.
- [`pins.tsv`](pins.tsv) + [`Dockerfile.ds70`](Dockerfile.ds70): Ubuntu 22.04 ARM64 DeepStream 7.0 (`xavier-deepstream:7.0`) image built from 19 SHA-256-pinned NVIDIA DEBs (`nvidia-l4t-multimedia`/`-gstreamer`/`-3d-core` `36.5.2`, `deepstream-7.0` `7.0.0-1`, `libnvinfer8` `8.6.2.3`, `libcudnn8` `8.9.4.25`), preserving container multimedia libs in `/usr/lib/aarch64-linux-gnu/nvidia-container` alongside the CDI read-only host driver mount.
- [`run_deepstream.sh`](run_deepstream.sh): host/remote runner supporting `build`, `codec-check` (Gate `DS-2`), `--smoke` (Gate `DS-3`), or custom `deepstream-app -c ...` / shell commands over Docker `--gpus all` + `/dev/dri/renderD128`, `/dev/host1x-fence`, `/dev/v4l2-nvdec`, `/dev/v4l2-nvenc`.

## Prerequisites & Usage

Host requires `/etc/udev/rules.d/99-xavier-v4l2-nvdec.rules` creating `/dev/v4l2-nvdec` (`c 1 3` on `15480000.nvdec`, alongside `/dev/v4l2-nvenc`) and active `xavier-docker-cdi.service` + `docker.service`.

```sh
# Gate DS-1 (disposable TRT 8.6.2 + CUDA 12.2 probe):
XAVIER_HOST=xavier bash scripts/llm/xavier_deepstream/validate_trt86.sh --accept-nvidia-eula

# Gate DS-2 (HW VIC/NVENC/NVDEC 60-frame pipeline inside xavier-deepstream:7.0):
ssh xavier 'sudo bash -s -- codec-check' < scripts/llm/xavier_deepstream/run_deepstream.sh

# Gate DS-3 (DeepStream 7.0 1080p H.264 -> nvinfer ResNet18 FP16 smoke test):
ssh xavier 'sudo bash -s -- --smoke' < scripts/llm/xavier_deepstream/run_deepstream.sh
```
