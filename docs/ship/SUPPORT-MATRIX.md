# Support matrix: what was tested, what was not, what is known broken

**Rule of this document: "supported" means "ran on the maintainers' one board". Everything else is `[UNTESTED]`.** No second board, second network, second NVMe, second TV or second builder has ever been used. Counts and rows come from the maintainers' feature matrix (`docs/status/FEATURES.md`, state 2026-11-13: 60 WORKS / 44 WORKS-WITH-CAVEAT / 5 BROKEN / 37 NOT-TESTED / 16 NOT-PLANNED = 162 rows). Evidence key: `FEAT <id>` = row of that file; `R<NN>` = `docs/research/omarchy-port/<NN>-*.md`; `ADR` = `docs/decisions/`.

Tags: `[TESTED on our board by <report>]` = exercised by the maintainers on their board with their constants; `[UNTESTED]` = not exercised (reasoned only, marked `[INFERENCE]` where a guess is stated). The `xavier-os` wrapper CLI is new and has never run on hardware (see [DEVELOPER.md](DEVELOPER.md)).

## 1. Tested environment (the only one)

| Item | Tested value | Source |
|---|---|---|
| Board | NVIDIA Jetson AGX Xavier **Developer Kit, 32 GB** (stock DTB `tegra194-p2888-0001-p2822-0000`, SoC Tegra194, GPU GV11B sm_72, 8 Carmel cores) | `docs/status/cuda.md`, FEAT CU02 (31120 MiB, 8 SMs), R05 |
| Firmware / BSP | **JetPack 5.1.7 / L4T R35.6.5** (UEFI + QSPI flashed by `l4t_initrd_flash.sh`, BootOrderNvme overlay); the board came from JetPack 4.3 | `docs/setup/flash-playbook.md`, `AGENTS.md` section 0; ADR 0003 |
| Storage | **KIOXIA EXCERIA G2 500 GB** NVMe (PCIe Gen3 x4); rootfs on NVMe `APP` as ext4; eMMC holds bootloader + ESP (+ a stale copy of the flashed rootfs) | FEAT S01, B11, B12 |
| Rescue / bootstrap medium | **Kingston DataTraveler 3.0**, GPT + ext4 `ARCH-ROOT`, 55-60 GiB (a script guard demands exactly this class of key) | `xavier_os/scripts/usb/prepare_usb.sh`, FEAT S08, B04 |
| Display | **LG TV SSCR2** over HDMI: EDID read (256 B, 51 modes), **1920x1080@60 managed default**, 4K30 clean, 4K60 marginal | FEAT D01-D03, R25 section 11 |
| Input | one **Logitech USB Receiver (046D:C52B, Unifying)** with keyboard + mouse, **only inside the GPU-composited session** | FEAT I01 |
| Network | wired Ethernet, DHCP, 1 Gbps (Marvell 88E1510 PHY, `dwc-eth-dwmac`); no Wi-Fi/Bluetooth hardware | FEAT N01, N05 |
| Audio | HDMI audio on the TV, confirmed audible by the user once; analog output and microphone untested | FEAT A02, A03 |
| Serial console | micro-USB debug port, FT4232H (`0403:6011`) on the build host, Tegra console on the fourth port, 115200 8N1 | `docs/setup/flash-playbook.md` 6b |
| Flash host | **Fedora 44 x86_64**, real hardware, USB passthrough not used (needs OpenSSH >= 10 patch, mke2fs >= 1.47 config) | flash-playbook 6b, ADR 0007 |
| Build host | the same Fedora 44 x86_64 machine, 8 cores, docker + qemu-user binfmt; builds capped at 2-4 CPUs, `nice -n 19` | `xavier_os/REPRODUCE.md` section 0, `MANIFEST.md` |
| Kernel | mainline **6.18.63** LTS, release `6.18.63-xavier3-gpu` (DEFAULT label), `-xavier2-gpu` as previous label; stock `5.10.216-tegra` on `primary` | FEAT K01, K08, B02 |
| NVIDIA userland | L4T **R36.5.2** user-mode libraries with the out-of-tree R36.5 `host1x/nvmap/nvgpu/tegra-drm` (L4 label); L4T R35.6.5 userland on the stock-kernel label | `xavier_os/packages/l4t-r36/README.md` |
| CUDA | **12.6.85** toolkit is the default on the R36 (`*-gpu`) boot since 2026-11-26 (ADR 0024); **12.2.140** stays the default on the stock `primary` boot and is the `--cuda 12.2` escape. Individual 12.6 capabilities have focused tests, not a full-support claim | `docs/status/cuda.md`, ADR 0024, `docs/research/omarchy-port/37-cuda-126-native.md` |
| OS | Arch Linux ARM (rolling, pinned by file at build time), systemd 262, Omarchy **4.5.0** base via our package `omarchy-desktop` 0.1.0-5, Hyprland 0.57.2 on Mesa llvmpipe | `docs/status/CURRENT.md`, FEAT O01 |
| Containers / firewall | Docker 29.9.3 (iptables backend), ufw active | FEAT C01, C06, X03 |

## 2. Not tested, therefore not supported

| Variation | Status | Why it matters |
|---|---|---|
| Other Jetson modules/SKUs: AGX Xavier **64 GB / 16 GB / 8 GB**, **Industrial**, Xavier NX, any Orin | `[UNTESTED]`, NX/Orin out of scope | The mainline DTB used is the single AGX Xavier devkit DTS `tegra194-p2972-0000`; different modules have different DTs/memory maps `[INFERENCE]` |
| Other JetPack/L4T releases (R35.7 / JetPack 5.1.8, JetPack 4.x, JetPack 6) | `[UNTESTED]` | the packaged `nvbootctrl`/L4T userland, the retry-counter model and the validation baselines are R35.6.5 (FEAT M04, ADR 0013 Residual risks) |
| Booting from **eMMC only** (no NVMe) | `[UNTESTED]` | flash script has `--emmc`; migration, labels and PARTUUID logic never ran on eMMC (FEAT S06) |
| Other NVMe models / sizes | `[UNTESTED]` | only the KIOXIA was used; the NVMe baselines even match the model name |
| Other USB sticks for the rescue/bootstrap key | `[UNTESTED]` | `prepare_usb.sh` only accepts a DataTraveler of 55-60 GiB today (to be parameterised, ADR 0017 D4) |
| Other displays, **DisplayPort**, HDMI CEC, 4K120 | `[UNTESTED]` | DP-1/DP-2 never connected (FEAT D05); the forced HDMI connector (`video=HDMI-A-1:e`) is tuned to the one TV |
| Other keyboards/mice, wired keyboards, typing at SDDM/lock screen, Bluetooth HID | `[UNTESTED]` | one wireless receiver in one session only (FEAT I01, I03) |
| Wi-Fi, Bluetooth, camera, DLA/PVA/OFA, hardware video encode/decode, analog audio, microphone | not planned / `[UNTESTED]` | no hardware, or engines bind but were never driven (FEAT N05, D07, Z02, A03) |
| Flash host: macOS, VM, WSL, aarch64 Linux | **does not work / `[UNTESTED]`** | macOS/VM cannot complete the boot-ROM handshake (reproduced, flash-playbook 6b); aarch64 host `[INFERENCE: x86_64 NVIDIA flash tools]` |
| Build host: aarch64 Linux, non-docker, non-Fedora | `[UNTESTED]` | `check-host.sh` accepts aarch64 but the kernel container is an amd64 image (`kernel-mainline/Dockerfile`) |
| A second person's whole flow, the `xavier-os` wrapper, a **no-serial first install**, a flash on a board already on R35.6.5, any MAXN/`jetson_clocks`/`nvpmodel` change | `[UNTESTED]` | never run; MAXN is not approved (FEAT P05) |
| Updates: `pacman -Syu`, `omarchy-update`, kernel update procedure, weekly security timer | `[UNTESTED]` (FEAT O13, M02, M03) | partial-upgrade hazard; only the exercised routes in [INSTALL.md](INSTALL.md) are described |
| Stability claim ("stable") | **not made** | the 12 h soak never completed (first run aborted at 81 min by page cache in the CMA pool, relaunch stopped by hand after 20 min); no result exists (`docs/status/CURRENT.md`, R31 section 5c, FEAT V06) |

## 3. Feature status (honest list, from FEATURES.md)

### Works (evidence-backed)
- Unattended boot into the GPU kernel from a plain power-on (6/6 unattended DEFAULT boots, ssh in 54-61 s) and cold boot without the rescue key (FEAT B01, B11).
- Retry-counter model measured on both kernels; `nvbootctrl verify` effective (FEAT B07, R26 section 10).
- Mainline 6.18.63 LTS with out-of-tree NVIDIA stack, module signing enforced, zram zstd, cgroup v2 (FEAT K01, K03-K05, K08).
- CUDA 12.6 (default on the `*-gpu` boot) and 12.2 (stock `primary` boot): nvcc sm_72, streams, graphs, cooperative groups, NVRTC, tensor cores, cuBLAS/cuFFT/cuRAND/cuSPARSE/cuSOLVER, compute-sanitizer, 16 GiB device stress, llama.cpp Qwen3-8B Q4_K_M pp512 about 150 / tg128 about 8.8 tok/s at the stock 15 W desktop clocks (FEAT CU01-CU12, CU16, CU17; `docs/status/cuda.md`; ADR 0024).
- Omarchy/Hyprland session on the TV through SDDM autologin, screenshots, recording, themes, lock screen, notifications, TUIs, Chromium on the CPU (FEAT O01-O09, D08).
- Docker 10/10 on the iptables backend, compose, build, published ports (FEAT C01, C02).
- NVMe, USB 3, Ethernet, HDMI audio sink, thermals/fan via the kernel cooling device, `tegrastats` (FEAT S01, U01, N01, A02, P06, P07).
- Reproducible packages: 23/23 and 18/18 package files bit-identical when built twice; rootfs content-reproducible (FEAT R03, R04).

### Works with a named caveat
- **Desktop renders on the CPU** (llvmpipe) by default; GL clients and Chromium never use the GPU (FEAT D06 BROKEN, D10 NOT-TESTED). An **experimental, opt-in** SDDM session ("Omarchy (GPU compositing, experimental)") puts only the compositor on the GV11B (Hyprland 8-13 % of one core at 4K60 vs 553 % on llvmpipe); the maintainers' board is currently kept in it by a one-shot override; the packaged default stays software; ADR 0016 is Proposed (FEAT D09).
- **4K60 is marginal** (SCDC character errors on one channel); **1080p60 is the default**, 4K30 is clean (FEAT D03).
- CMA (display buffer pool): a leak fixed in `-xavier3-gpu` (render-allowed `DESTROY_DUMB`); a raw `CmaFree` reading depends on page cache, read it after `sync; echo 1 > /proc/sys/vm/drop_caches` (FEAT CU21, V06 note).
- ufw is active; published container ports stay reachable from private LAN addresses (ufw-docker default); reboot persistence of ufw was not yet exercised (FEAT C06, X03).
- `primary` (stock 5.10.216-tegra) has **no firewall**, 6,142 known CVEs against that kernel and reaches EOL in Dec 2026 (FEAT X08, K02).
- Hardening is partial: ssh password auth/permissive sysctls on the maintainers' board are recorded as accepted risks; NOPASSWD sudo for the login user; device nodes `/dev/host1x-fence` 0666 (FEAT X01-X05).
- UEFI runtime services are off (`efi=noruntime`): `efivarfs` is empty on the mainline kernel and `nvbootctrl dump-slots-info` cannot read slots there (FEAT B08, B10).
- The MAC address of the NIC is **random on mainline** unless pinned in userspace (`10-eth0.link`); the kernel patch that reads it from UEFI is not in the running kernel (FEAT N02).
- Hyprland `--verify-config` crashes whenever the config uses `hl.timer` (upstream bug); the real session is unaffected (FEAT O04).
- Docker needs the iptables-compat kernel set of `-xavier2/3-gpu`; the nftables-backend wrapper exists only for kernels without it (FEAT C01, R27).

### Broken
- On the default CUDA 12.6 / R36 stack, **TensorRT 10.3/10.4 builder configuration fails**; no engine has run. cuDNN convolution has passed focused GPU checks, not full library coverage. The older stock-kernel JetPack 5 path has different library availability (FEAT CU11; `docs/status/cuda.md`).
- **CUDA does not work on the L1/L2 labels** by design (no nvgpu) (FEAT CU22).
- `xavier_lite` W4A16 server is not functional (FEAT CU26); stock 5.10 security debt (X08).
- The CPU-rendered desktop (D06) as above.

### Not tested
- GPU/CUDA **inside containers** (no nvidia-container-toolkit), PyTorch/OpenCV/ONNX GPU, Nsight, CUDA >= 12.4 toolkit (FEAT C04, CU13, CU24, CU27).
- Real HDMI/USB hotplug, typing at the lock screen/SDDM, wired keyboards, hardware video engines, NVMe throughput on mainline, SATA, eMMC, USB device mode (FEAT D04, I01, D07, S04-S06, U02).
- Update flows, CVE watch, suspend (not planned), Secure Boot (not available), MAXN, runtime UEFI services, hang recovery (never needed, never rehearsed), **a full 12 h soak** (FEAT O13, X06, B09, B10, B17, P05, V06).

### Not planned
Wi-Fi/Bluetooth/NetworkManager panel, suspend/hibernate, snapshots (ext4, no snapper), Steam/Proton, kernel 7.x (canary only), the open Mesa/NVK/nouveau GPU stack (research only), Spotify/1Password/Signal launchers (FEAT N05, N06, P09, O15, Z01, Z03, K09, G02-G05).

## 4. What "green" means on another board

`xavier-os validate` (the replay suite, [FIRST-HOUR.md](FIRST-HOUR.md)) was written against one board: its baselines encode that board's hostname, host-key fingerprint, machine-id, NVMe model, MAC, PARTUUIDs, rescue-key USB id and benchmark numbers (`xavier_os/validate/baselines/common.json`). Until the installer generates a per-site baseline, expect identity rows to differ; the first-hour checklist lists exactly which rows are site-dependent and which must be green regardless. Maintainer reference runs: GPU kernel 109 pass / 0 fail / 12 warn / 1 skip (tier 1, 2026-11-12), tier 2 52 pass / 0 fail on `-xavier2-gpu` and 51/1 on `-xavier3-gpu` (one VNC timing flake, test since fixed) (`docs/status/CURRENT.md`).

## 5. Version table

| Component | Version | Source |
|---|---|---|
| Kernel (default label) | 6.18.63-xavier3-gpu | FEAT K08 |
| Kernel (previous label) | 6.18.63-xavier2-gpu | FEAT K08 |
| Stock kernel (fallback label) | 5.10.216-tegra | FEAT K02 |
| L4T (flash, UEFI, `primary` userland) | R35.6.5 / JetPack 5.1.7 | `lock/inputs.lock` |
| GPU userland (default label) | L4T R36.5.2 | `l4t-r36/README.md` |
| CUDA toolkit | 12.6.85 default on `*-gpu` boots; 12.2.140 on the stock `primary` boot | `docs/status/cuda.md`, ADR 0024 |
| Omarchy / Hyprland | 4.5.0 base (`omarchy-desktop` 0.1.0-5) / 0.57.2 | `CURRENT.md` |
| Docker | 29.9.3 | FEAT C01 |
| llama.cpp (CUDA 12.2 native build, benchmark tool only) | b12282 (`aa75ff323`); Qwen3-8B Q4_K_M as the benchmark model | `docs/status/cuda.md` section 3 |
