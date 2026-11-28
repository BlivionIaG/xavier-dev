# R52 — Fixing `BROKEN` (`CU26`) & `WORKS-WITH-CAVEAT` Items (`C07`, `CU14`, `A02`, `B19`/`K07`, `C04`, `N02`)

Date: 2026-11-28. Board: `xavier-board` (`192.0.2.11`, Jetson AGX Xavier 32 GiB, `Tegra194 / GV11B sm_72`).  
Running kernel: **`7.3.6-xavier1-gpu`** (`DEFAULT arch-mainline-L4` + `tegra194-p2972-0000-dla.dtb`), rebuilt on `build-host` with `CONFIG_NF_CONNTRACK_MARK=y` (`xt_connmark`), verified across an unattended DEFAULT reboot with `RETRY_COUNT_A=3`.

---

## 1. Summary of Fixes Verified on Xavier

| Item | Before | After | Fix & Evidence |
|---|---|---|---|
| `CU26` (`xavier_lite`) | `BROKEN` | **`WORKS`** | Fixed int32 nibble-shift truncation bug in [`awq_loader.py`](../../../xavier_lite/model/awq_loader.py); wrote native `sm_72` CUDA kernels [`xavier_kernels.cu`](../../../xavier_lite/kernels/xavier_kernels.cu) (`awq_gemm_f16` + `flash_attn_paged_f16`), wrappers, and Makefile; built `libxavier_lite_kernels.so` (`1,001,280 B`), **146 non-HTTP unit tests** pass, AWQ GEMM `max_diff <= 0.015625` at **`19.03x` speedup** (`0.650 ms` vs `12.374 ms`), paged GQA attention `max_diff = 0.000000`, 2-layer GPU `batched_forward` `cma_delta_kb = 0` ([`52-evidence/xavier-lite-cuda-736.txt`](52-evidence/xavier-lite-cuda-736.txt)) |
| `C07` (Podman `6.2.1`) | `WORKS-WITH-CAVEAT` | **`WORKS`** | Added `CONFIG_NF_CONNTRACK_MARK=y`, `CONFIG_NETFILTER_XT_CONNMARK=m`, `CONFIG_NETFILTER_XT_TARGET_CONNMARK=m`, `CONFIG_NETFILTER_XT_MATCH_CONNMARK=m` to [`20-systemd-arch.config`](../../../xavier_os/kernel-mainline/fragments/20-systemd-arch.config); rebuilt `7.3.6-xavier1-gpu` + OOT modules (`vermagic=7.3.6-xavier1-gpu`, signed `6D:EE:40:D2:12:2`); rebooted cleanly (`RETRY_COUNT_A=3`). **Rootful default bridge NAT (`sudo podman run --rm --device nvidia.com/gpu=all`, NO `--network host`)** now passes `ROOTFUL_BRIDGE_OK`, `nvidia-smi -L`, and `CDI_PROBE_OK`; rootless `pasta` networking + GPU/NVML/`nvidia-smi` CDI also pass ([`52-evidence/reboot-conntrack-podman-736.txt`](52-evidence/reboot-conntrack-podman-736.txt)) |
| `CU14` (`nvidia-smi` / NVML) | `WORKS-WITH-CAVEAT` | `WORKS-WITH-CAVEAT` (expanded) | Added C11 [`nvidia_smi.c`](../../../xavier_os/nvml/nvidia_smi.c) (`/usr/local/bin/nvidia-smi`, supports default table, `-L`, `-q`, `--query-gpu=... --format=csv[,noheader][,nounits]`), fixed `read_emc_mhz()` to read `/etc/xavier/emc-pin.conf` (`1331 MHz` unprivileged), updated [`publish_podman_cdi.sh`](../../../xavier_os/scripts/containers/publish_podman_cdi.sh) to bind `/usr/bin/nvidia-smi` into `/run/cdi/xavier.json`; `MAX_GLIBC_OK (<=2.34)` verified inside `ubuntu:22.04` Podman CDI containers ([`52-evidence/nvidia-smi-736.txt`](52-evidence/nvidia-smi-736.txt)) |
| `N02` (Board MAC) | `WORKS-WITH-CAVEAT` | **`WORKS`** | `7.3.6-xavier1-gpu` is now DEFAULT and sets `00:00:5e:00:53:01` natively from DT `/chosen/nvidia,ether-mac` (`addr_assign_type=0`, `NET-03` PASS) |
| `B19` / `K07` (Boot logs & `regdom`) | `WORKS-WITH-CAVEAT` | `WORKS-WITH-CAVEAT` (cleaner) | Deployed [`wireless-regdom`](../../../xavier_os/files/wireless-regdom) (`WIRELESS_REGDOM="00"`) -> `/etc/conf.d/wireless-regdom`: `REGDOM_WARN_COUNT=0` across reboot (`SVC-05` dropped 17 -> 15 warnings, `SVC-04` = `0` errors), `TCP_CC=bbr` active ([`52-evidence/tier1-736-post-r52.txt`](52-evidence/tier1-736-post-r52.txt)) |
| `A02` (HDMI audio priority) | `WORKS-WITH-CAVEAT` | `WORKS-WITH-CAVEAT` (rule deployed) | Deployed [`50-xavier-hdmi-default.conf`](../../../xavier_os/files/50-xavier-hdmi-default.conf) -> `/etc/wireplumber/wireplumber.conf.d/` (`priority.driver=2000`, `priority.session=2000` on `alsa_output.platform-3510000.hda.*`), restarted `wireplumber` cleanly ([`52-evidence/caveats-live-736.txt`](52-evidence/caveats-live-736.txt)) |
| `C04` (Docker GPU persistence) | `WORKS-WITH-CAVEAT` | `WORKS-WITH-CAVEAT` (reboot-verified) | Both `sudo docker run --rm --gpus all` and `--runtime=nvidia` passed CUDA 12.6 `cuInit(0)` post-reboot (`DOCKER_GPU_OK driver=12060 count=1 name=Xavier`, `DOCKER_CT=0`; [`52-evidence/reboot-conntrack-podman-736.txt`](52-evidence/reboot-conntrack-podman-736.txt)) |

---

## 2. Clean-Boot Tier-1 Validation After Kernel Rebuild

- Run: `bash xavier_os/validate/run_on_board.sh --host xavier --profile auto` ([`52-evidence/tier1-736-post-r52.txt`](52-evidence/tier1-736-post-r52.txt), [`20261128T105948Z-7.3.6-xavier1-gpu-mainline-l4.json`](../benchmarks/validation/20261128T105948Z-7.3.6-xavier1-gpu-mainline-l4.json))
- Result: **`108 pass, 1 fail, 14 warn, 1 skip, 0 error`** (`PKG-01` only: patched `cuda-nvcc-12-2` `crt/math_functions.h`; **`SVC-04 PASS`**, `0` failed systemd units, `RETRY_COUNT_A=3`, `REGDOM_WARN_COUNT=0`).
