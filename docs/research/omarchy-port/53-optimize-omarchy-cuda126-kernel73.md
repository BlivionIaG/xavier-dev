# Report 53: Omarchy + CUDA 12.6 + Kernel `7.3.6` Optimization, Gap Closure & Ports (2026-11-28)

Live verification and optimization pass on DEFAULT boot **`arch-mainline-L4`** (`7.3.6-xavier1-gpu` + `tegra194-p2972-0000-dla.dtb`, zero reboots).

---

## 1. Pure CUDA 12.6.85 Rootfs & Tier-1 `PKG-01` Migration (`cuda-*-12-2` Removed)

- Initially repaired `PKG-01` (`cuda-nvcc-12-2` `crt/math_functions.{h,hpp}`) cleanly via `pacman -U`, then per user direction removed **all 10 legacy `cuda-*-12-2` packages** (`4294.90 MiB` freed) and `/usr/local/cuda-12.2` / `/etc/profile.d/cuda-12.2*.sh` / `/usr/local/bin/cuda-12.2-env` so Xavier runs pure **CUDA 12.6.85** (`12060`) on `7.3.6-xavier1-gpu`.
- Migrated [`xavier_os/validate/baselines/common.json`](../../../xavier_os/validate/baselines/common.json) (`cuda.root=/usr/local/cuda-12.6`, `cuda.version=12.6`, `cuda.driver_version=12060`, `cuda.cublas_version=12.6.1.4`, `cuda.nvcc_release=V12.6.85`, and `packages.ours` tracking the 12 CUDA 12.6 + R36 packages), kept `12.2` overrides on stock [`primary.json`](../../../xavier_os/validate/baselines/primary.json)/[`rescue.json`](../../../xavier_os/validate/baselines/rescue.json), and updated [`80-gpu.sh`](../../../xavier_os/validate/checks.d/80-gpu.sh), [`fixtures.sh`](../../../xavier_os/validate/tests/fixtures.sh), [`check_default.sh`](../../../xavier_os/validate/cuda126/check_default.sh), [`build_rootfs.sh`](../../../xavier_os/scripts/build_rootfs.sh), and [`xavier_os/Makefile`](../../../xavier_os/Makefile).
- **Verified on Xavier ([`wave1-pkg01-cdi-cve-journald-736.txt`](./53-evidence/wave1-pkg01-cdi-cve-journald-736.txt)):**
  - `pacman -Qq | grep 12-2` empty; `/usr/local/cuda-12.2` absent; `pacman -Dk` clean; all 12 CUDA 12.6 + R36 packages pass `pacman -Qkk` with **`0 altered files`**.
  - Clean login shell (`bash -lc`): `CUDA_HOME=/usr/local/cuda-12.6`, `LD_LIBRARY_PATH=/usr/local/cuda-12.6/lib64:/usr/lib/aarch64-linux-gnu/nvidia`, `NVCC_APPEND_FLAGS` unset, `nvcc` `release 12.6, V12.6.85`, `<math.h>` + `<cmath>` + `cublasSgemm` smoke PASS (`SMOKE126_OK dev=Xavier sm=7.2`).
  - Live `xavier-validate`: `PKG-01 PASS`.

---

## 2. Docker & Podman CDI Full Parity (`libnvidia-ml.so.1`, `nvidia-smi`, `1331 MHz` EMC)

- Added [`xavier_os/files/92-xavier-docker-cdi-nvml.conf`](../../../xavier_os/files/92-xavier-docker-cdi-nvml.conf) (`ExecStart=/usr/local/sbin/xavier-dockerd --cdi-spec-dir=/etc/cdi --cdi-spec-dir=/var/run/cdi`), ordering Docker after `xavier-docker-cdi.service` and `xavier-podman-cdi.service` while leaving `/run/xavier-docker-cdi/xavier.json` intact (`DKR-02 PASS`).
- Updated [`xavier_os/scripts/containers/publish_podman_cdi.sh`](../../../xavier_os/scripts/containers/publish_podman_cdi.sh) to also bind-mount `/etc/xavier/emc-pin.conf` read-only into `/run/cdi/xavier.json` so container `nvidia-smi` reports the live `1331 MHz` EMC clock without host debugfs access.
- **Verified on Xavier:**
  - `sudo docker run --rm --gpus all ubuntu:22.04 nvidia-smi` -> `NVIDIA-SMI 12.540.5.0`, `Driver Version: 540.5.0`, `CUDA Version: 12.6`, `Memory 1331 MHz`.
  - `podman run --rm --device nvidia.com/gpu=all --group-add keep-groups ubuntu:22.04 nvidia-smi --query-gpu=name,driver_version,clocks.mem --format=csv,noheader` -> `Xavier, 540.5.0, 1331 MHz`.
  - Host-compiled `-lcuda -lnvidia-ml` probe inside `ubuntu:22.04` Docker (`--gpus all`) -> `DOCKER_CUDA_NVML_OK cuda_drv=12060 cuda_cnt=1 nvml_cnt=1 name=Xavier emc_mhz=1331`.
  - Left `docker.service` active (`DKR-01 PASS`), `0` leftover containers.

---

## 3. Security Watch (`X06` -> `WORKS`), Journald Cap, Hardening Audit (`X07` -> `WORKS`)

- **CVE watch (`X06`, `SEC-09 PASS`):** Installed `arch-audit 0.2.0-5`; added [`xavier_os/files/xavier-cve-watch`](../../../xavier_os/files/xavier-cve-watch), [`xavier-cve-watch.service`](../../../xavier_os/files/xavier-cve-watch.service), [`xavier-cve-watch.timer`](../../../xavier_os/files/xavier-cve-watch.timer), and [`xavier_os/scripts/security/install_cve_watch.sh`](../../../xavier_os/scripts/security/install_cve_watch.sh). Enabled weekly timer (`persistent=true`); live run logged `[2026-11-28T13:39:06Z] xavier-cve-watch: affected=13 upgradable=0` in `/var/log/xavier-cve-watch.log`.
- **Lean journald cap:** Deployed [`xavier_os/files/20-xavier-journald.conf`](../../../xavier_os/files/20-xavier-journald.conf) (`SystemMaxUse=200M`, `SystemKeepFree=1G`, `MaxRetentionSec=14day`); vacuumed usage from `438.9M` to `172.9M`.
- **Runtime hardening audit (`X07`, [`x07-hardening-736.txt`](./53-evidence/x07-hardening-736.txt)):**
  - `/sys/devices/system/cpu/vulnerabilities/*`: `spectre_v1` (`__user pointer sanitization`), `spectre_v2` (`Branch predictor hardening, BHB`); all 17 other classes `Not affected`.
  - Active kernel features: `KASLR enabled`, `KPTI` forced on by KASLR, `kfence: initialized` (2 MiB, 255 objects), `sig_enforce=Y`, `CONFIG_INIT_ON_ALLOC_DEFAULT_ON=y`, `CONFIG_HARDENED_USERCOPY=y`, `CONFIG_FORTIFY_SOURCE=y`, `CONFIG_SHUFFLE_PAGE_ALLOCATOR=y`, `CONFIG_SLAB_FREELIST_RANDOM=y`, `CONFIG_SLAB_FREELIST_HARDENED=y`, `CONFIG_SECURITY_YAMA=y`, `CONFIG_SECURITY_LANDLOCK=y`, `CONFIG_BPF_JIT_ALWAYS_ON=y`, and hardened `90-xavier-hardening.conf` sysctls (`kptr_restrict=1`, `dmesg_restrict=1`, `unprivileged_bpf_disabled=1`, `sysrq=176`, `ptrace_scope=1`, `perf_event_paranoid=2`, protected symlinks/hardlinks/fifos/regular).

---

## 4. Native R36 Vulkan 1.3.251 ICD on `7.3.6` (`G01`)

- Installed `vulkan-tools`, `patchelf`, and `vulkan-headers`.
- Extracted isolated R36.5.2 GL/EGL/Vulkan libraries (`libGLX_nvidia.so.0`, `libEGL_nvidia.so.0`, `libnvidia-glcore.so.540.5.0`, `libnvidia-glvkspirv.so.540.5.0`, `libnvidia-glsi.so.540.5.0`, `libnvidia-eglcore.so.540.5.0`, `libGLESv*`) into `/opt/xavier-vulkan/r36/` (`DT_RPATH` via `--force-rpath`) so global `/usr/lib/aarch64-linux-gnu/nvidia/` and Mesa/Hyprland/SDDM stay completely untouched.
- Implemented clean-room ICD shim [`xavier_os/scripts/gpu/xavier_vk_icd.c`](../../../xavier_os/scripts/gpu/xavier_vk_icd.c) (`libxavier_vk_icd.so`) and installer [`xavier_os/scripts/gpu/install_r36_vulkan_icd.sh`](../../../xavier_os/scripts/gpu/install_r36_vulkan_icd.sh) pointing `/etc/vulkan/icd.d/nvidia_icd.json` to `libxavier_vk_icd.so`: it briefly sets and restores `__EGL_VENDOR_LIBRARY_DIRS=/opt/xavier-vulkan/r36/egl_vendor.d` while preloading the R36 libraries so headless/Wayland apps initialize NVIDIA Tegra Vulkan (`glGetVkProcAddrNV`) with **zero environment variables**.
- **Verified ([`g01-vulkan-736.txt`](./53-evidence/g01-vulkan-736.txt)):** Standalone compute smoke [`xavier_os/validate/vulkan/vk_compute_smoke.c`](../../../xavier_os/validate/vulkan/vk_compute_smoke.c) under `env -i PATH="$PATH"` reported:
  `VULKAN_DEVICE name=NVIDIA Tegra Xavier (nvgpu) type=1 api=1.3.251 queue=0` and `VULKAN_COMPUTE_SMOKE n=65536 bad=0 sample0=1.00 sample42=22.00`.
- **Caveat:** `vulkaninfo` (`1.4.363`) fails at startup probing `VK_KHR_display` because `/dev/tegra_dc_ctrl` is absent on mainline `tegra-drm`; pure compute/graphics Vulkan works without `VK_KHR_display`.

---

## 5. Storage (`S04` -> `WORKS`), Profiling (`CU13`), Omarchy GPU Desktop (`D09`/`D10`/`O12`)

- **NVMe throughput (`S04`, [`s04-nvme-736.txt`](./53-evidence/s04-nvme-736.txt)):** `fio 3.43-1` (`direct=1`, `libaio`) on `KIOXIA-EXCERIA G2` (`/dev/nvme0n1p1`, `scheduler=none`, PCIe Gen3 x4):
  - Sequential Read `1M` QD16: **`2016 MiB/s` (`2114 MB/s`)**
  - Sequential Write `1M` QD16: **`1610 MiB/s` (`1688 MB/s`)**
  - Random Read `4K` QD32: **`79.9 MiB/s` (`20,433 IOPS`)**
  - Random Write `4K` QD32: **`88.3 MiB/s` (`22,584 IOPS`)**
  - `media_errors=0`, `critical_warning=0`, `0` dmesg errors.
- **Unprivileged Nsight Compute (`CU13`):** Tested `allow_all=0` and `allow_all=1` on `/sys/devices/platform/bus@0/17000000.gpu/allow_all` and reverted `allow_all=0`. `strace` confirmed `/dev/nvhost-prof*-gpu` are already `root:debug 0660` (`user` is in `debug`), and `ncu` directly checks `geteuid() = 1000` before returning `Insufficient privileges to launch app for profiling`; root remains required (`TOOL-16` passes as root).
- **Packaged `omarchy-gpu` (`D09`) & sandboxed `chromium-gpu` (`D10` C2, [`d09-d10-gpu-desktop-736.txt`](./53-evidence/d09-d10-gpu-desktop-736.txt)):**
  - Verified live `Hyprland` running under `XAVIER_GPU_SESSION=1` + `libgpuc-modlimit.so` with open `nvgpu-gv11b-tsg` channels and `0` `llvmpipe` mappings (`CmaFree 458,028 kB` after `drop_caches`).
  - Enabled packaged `/opt/xavier-gpu/bin/chromium-gpu` switches (`chromium-gpu` + `chromium-gpu-sandbox` using `libgpuc-fdbroker.so`); CDP `SystemInfo.getInfo` confirmed `ANGLE (NVIDIA Corporation, NVIDIA Tegra Xavier (nvgpu)/integrated, OpenGL ES 3.2 NVIDIA 540.5.0)`, `gpu_compositing: enabled`, `2d_canvas: enabled`, `webgl: enabled`, `webgpu: enabled`, `aux.sandboxed: True`, `Seccomp: 2`, `0` nvrm channel errors.
- **`O12` (`FM02` `omarchy-cmd-terminal-cwd`) root cause:** Tested interactive `foot --working-directory=/tmp/fm02-test-dir` under Hyprland (`omarchy-cmd-terminal-cwd` still returned `/home/user`). Root cause verified in `/proc/config.gz`: **`# CONFIG_PROC_CHILDREN is not set`** in `7.3.6-xavier1-gpu`, so `/proc/$pid/task/*/children` does not exist for `/usr/bin/omarchy-cmd-terminal-cwd` (owned by packaged `omarchy-desktop 0.1.0-5`). Fixing requires enabling `CONFIG_PROC_CHILDREN=y` in a future kernel build or adding a `/proc/*/stat` PPID fallback in `omarchy-desktop`.

---

## 6. `CU25` (vLLM `sm_72` Port Attempt) & `CU26` (`xavier_lite` HTTP + CUDA Server)

- **`CU25` (`vllm-main` `sm_72` port attempt, [`cu25-vllm-736.txt`](./53-evidence/cu25-vllm-736.txt)):**
  - In isolated venv `/home/user/.local/venvs/xavier-vllm-cuda126` (Python `3.14.10`, `torch 2.14.1a0+git5c48869`, PyPI `triton 3.9.0 cp312-abi3 aarch64`), patched `vllm-main` `CMakeLists.txt` `CUDA_SUPPORTED_ARCHS` to include `7.2`.
  - CMake configure **succeeded (`CMAKE_RC=0`)** with GCC `16.1.1` host + GCC `12.3.0` CUDA (`nvcc 12.6.85`), cleanly skipping `DeepGEMM`, `DeepSelect`, `FlashMLA`, and `FlashKDA` for `7.2`.
  - Compiled **39 / 347** extension objects before hitting a Volta ISA wall in `csrc/.../gdn_prefill_conv.cu`:
    `ptxas ... gdn_prefill_conv.ptx ... error : Feature 'tanh' requires .target sm_75 or higher` (Turing PTX `tanh` instruction).
  - Older `vllm v0.8.5.post1` lists `7.2` in `CUDA_SUPPORTED_ARCHS`, but restricts `cmake/utils.cmake` to Python `<= 3.12` and `torch == 2.6.0`. Scratch build directory and temp venv were cleaned to keep NVMe lean.
- **`CU26` (`xavier_lite` full OpenAI HTTP + `sm_72` CUDA, [`xavier-lite-server-736.txt`](./53-evidence/xavier-lite-server-736.txt)):**
  - Added `fastapi`/`uvicorn`/`httpx`/`pytest` in `xavier-torch-cuda126-int4`; **`xavier_lite/tests/test_server.py` passed `37 passed`** (0 failed).
  - Verified live `uvicorn` HTTP server serving `/health`, `/v1/models`, and `/v1/chat/completions` alongside live `awq_gemm.linear` on `cuda:0`.

---

## 7. Full Validation & Hygiene Summary

| Suite | Result | Notes | Evidence |
|---|---|---|---|
| Off-board `xavier_os/validate` unit tests | **1996 passed, 0 failed** | `run_tests.sh --no-static` (post CUDA 12.6 baseline migration) | — |
| On-board `cuda126/check_default.sh` | **8 passed, 0 failed** | Login shell clean (`CUDA_HOME=/usr/local/cuda-12.6`), zero `cuda-12.2` entries | [`wave1-...txt`](./53-evidence/wave1-pkg01-cdi-cve-journald-736.txt) |
| Deterministic native C builds (`nvml` + `libxavier_vk_icd.so`) | **Bit-identical** | `libnvidia-ml.so.1` (`7c48f7bc...`), `nvidia-smi` (`8bf2d85f...`), `libxavier_vk_icd.so` (`b28838e1...`); Vulkan smoke `65536/65536 bad=0` | [`wave1-...txt`](./53-evidence/wave1-pkg01-cdi-cve-journald-736.txt) |
| Ansible `--syntax-check` + live `--check --diff` | `cuda.yml`: `ok=8 changed=0 failed=0`; `base.yml`: `ok=24 changed=1 failed=0` | All Report 50–53 files/services `ok`/`changed=0` (1 diff only on pre-existing `/etc/locale.gen` whitespace) | [`wave1-...txt`](./53-evidence/wave1-pkg01-cdi-cve-journald-736.txt) |
| CUDA 12.6 `run_acceptance.sh` on `7.3.6-xavier1-gpu` | `default PASS (6/6)`, `extended PASS`, `ort PASS`, `opencv PASS`, `gds SKIP`, `portability INCOMPLETE` | `t_runtime` 13/13 PASS, `t_libraries` 19/19 PASS; SKIPs only on VMM partial-map & unprivileged `ncu` | [`cuda126-acceptance-736.txt`](./53-evidence/cuda126-acceptance-736.txt) |
| Live Tier-1 `xavier-validate --profile auto` (post CUDA 12.6 migration) | **`107 pass, 2 fail, 14 warn, 1 skip, 0 error`** | **`PKG-01 PASS` (25 packages, `0 altered files`)**, `SEC-09 PASS`, `DKR-01 PASS`, `DKR-02 PASS`, `SVC-01/02/06 PASS`; 2 FAILs (`SVC-03`/`SVC-04`, `SVC-07` WARN) from earlier `13:43:50` `Hyprland`/`foot` crash on this un-rebooted boot | [`20261128T215856Z`](../benchmarks/validation/20261128T215856Z-7.3.6-xavier1-gpu-mainline-l4-post-cuda126-only.txt) |
| Board hygiene | Clean | `allow_all=0`, `RETRY_COUNT_A=3`, `CmaFree=449,324 kB`, `0` failed systemd units, `0` containers | [`wave1-...txt`](./53-evidence/wave1-pkg01-cdi-cve-journald-736.txt) |
