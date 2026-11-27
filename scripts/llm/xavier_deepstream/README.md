# DeepStream Off-Board Probes & Container Blueprint

Design rationale and validation gates: [`docs/research/omarchy-port/49-deepstream-plan.md`](../../../docs/research/omarchy-port/49-deepstream-plan.md).

**Nothing in this directory has been run against the Xavier board yet.** Run live board gates only with explicit user approval.

## Files

- [`validate_trt86.sh`](validate_trt86.sh) + [`trt86_gpu_probe.cpp`](trt86_gpu_probe.cpp): disposable **Gate `DS-1`** probe testing R36.3 `libnvinfer8` (`8.6.2.3-1+cuda12.2`) + `libcudnn8` against the host's `/usr/local/cuda-12.2` and R36 `/usr/lib/aarch64-linux-gnu/nvidia` driver libs. Requires `--accept-nvidia-eula`.
- [`Dockerfile.ds70`](Dockerfile.ds70): draft Ubuntu 22.04 ARM64 DeepStream 7.0 image pairing SHA-256-pinned R36.5.2 `nvidia-l4t-multimedia`/`-gstreamer` DEBs with DeepStream 7.0 (`r36.3`). Expects host R36 driver mount via Docker `--gpus all` (CDI) plus `/dev/dri/renderD128`, `/dev/host1x-fence`, `/dev/v4l2-nvdec`, `/dev/v4l2-nvenc`.

## Intended Execution Order (Pending User Go)

1. Run Gate `DS-1`:
   ```sh
   XAVIER_HOST=xavier bash scripts/llm/xavier_deepstream/validate_trt86.sh --accept-nvidia-eula
   ```
2. Add `/dev/v4l2-nvdec` (`c 1 3` on `15480000.nvdec`) udev rule and build/test `Dockerfile.ds70` for Gate `DS-2` (HW codec `nvv4l2decoder`/`nvv4l2h264enc`) and Gate `DS-3` (DeepStream pipeline).
3. Fallback: if `DS-1` fails on `8.6.2.3`, rebuild `gst-nvinfer`/`nvdsinfer` against proven TensorRT `8.5.2` (`scripts/llm/xavier_tensorrt/validate_trt85.sh`) or use `nvinferserver` + ONNX Runtime CUDA EP; if full vendor support is required without R36 risk, boot `primary` (`5.10.216-tegra`) and use JetPack 5 / DeepStream 6.3.
