# AGENTS.md — Jetson AGX Xavier Knowledge Base

> This repository tracks everything we know about the NVIDIA Jetson AGX Xavier
> at `user@192.0.2.10`: hardware, OS, JetPack, CUDA, LLM inference stack,
> community hacks, and the reproducible provisioning scripts.
>
> Treat this file as the agent entry-point: read it before any work.

---

## 0.0 CURRENT STATUS (2026-11-28) — Arch Linux ARM runs from the NVMe (Ubuntu 20.04 retired); DEFAULT boot `arch-mainline-L4` = `7.3.6-xavier1-gpu` (+ `dla.dtb`); JP5.1.7 / L4T R35.6.5 firmware (§0.0.1)

Board restored 2026-11-10. Reachable at **`192.0.2.11`** (DHCP, MAC
`00:00:5e:00:53:01`; `192.0.2.10` is now an Epson printer), `ssh xavier`
(Mac `~/.ssh/config` entry, passphrase-less `~/.ssh/<BOARD_KEY>`; the
personal `id_ed25519` has a passphrase). Hostname `xavier-board`, user
`user` (SSH key auth; password redacted from HEAD on 2026-11-29), NOPASSWD sudo (`/etc/sudoers.d/90-user-nopasswd`), rootfs
`/dev/nvme0n1p1` grown to 458 GB, **Arch Linux ARM since 2026-11-12 (Ubuntu retired, §0.0.1)**; extlinux DEFAULT is **`arch-mainline-L4`** since 2026-11-12 (ADR 0013: the Omarchy desktop comes up on a plain power-on, no serial needed); since 2026-11-28 the L4 label boots mainline **`7.3.6-xavier1-gpu`** + `tegra194-p2972-0000-dla.dtb` (`arch-mainline-L4-prev` = `6.18.63-xavier3-gpu`, menu key 5; `arch-mainline-L5` = `7.3.6-xavier4k-gpu` `64 KiB` GDS, menu key 7; report 51); `primary` (menu 0, stock kernel) and the `arch-usb` rescue label (1) remain as serial-menu entries (§0.0.1; UEFI reads it since 2026-11-11). **One-page dashboard: `docs/status/CURRENT.md`. Pure CUDA 12.6.85 is installed on L4 (`cuda-*-12-2` uninstalled, `4.2 GiB` freed; clean login `$PATH`/`NVCC_*`; `PKG-01` verifies all 12 CUDA 12.6 + R36 packages at `0 altered files`); Podman 6.2.1 (rootless + CDI) + Docker NVML/`nvidia-smi`/`1331 MHz` CDI parity, open-source NVML (`/usr/local/lib/libnvidia-ml.so.1`, `xavier_os/nvml/`), isolated R36 Vulkan 1.3.251 compute (`/opt/xavier-vulkan/r36/libxavier_vk_icd.so`), `xavier-cve-watch.timer` (`arch-audit`), `200M` journald cap, `volta-forever` CUDA 13.0.2 / `bf16tc` / `sm_72` stack (`/opt/volta-forever`, `/opt/cuda-13.0` + `cuobjdump`/`nvdisasm` `13.0.85`, `xavier-nvcc-13` `sm_72`/`c++14` rewrite, `xavier-cuda-13-env`, reversible `xavier-cuda-select` keeping `12.6` default, `cuCtxCreate_v4` fallback, `cudaDeviceProp` ABI translator, real-world `llama.cpp` `aa75ff323` with `-DGGML_CUDA_FORCE_CUBLAS=ON` + `VF_CAPABILITY=7.5` (`Llama-3.2-3B` `pp512 357.24` / `tg128 17.65` & `Qwen3.8-27B` `qwen35` `pp128 23.45` / `tg32 2.68`), seamless `xavier-cuda-select` `13.0`/`12.6` toggle, & `cuda-extended` `27 pass / 0 fail`, `BlivionIaG/volta-forever@feat/aarch64-xavier-sm72` `526edc0`), `nvdriver` ARM64 PCIe + internal `GV11B` `7.3.6` `.ko` Kbuild (8 merged + 7 open `MERGEABLE` upstream PRs; live signed `nvidia_rs.ko` + `nvidia_rs_drm.ko` `insmod` into `sig_enforce=Y` Stages 0–2 verified on `17000000.gpu`) + LTO 8-gate + SwiGLU MLP + Causal Attention live bridge with authentic `CLASS_SYSTEM` USERD + `CMD_SCHEDULE=OK` (`0x41`..`0xc361`), Gate 8 dual-channel concurrency, `0.474 TFLOPS` double-buffered `64x64` `wmma_gemm_opt_1024`, `--swiglu-pipeline`, & `--attention-pipeline` (`/opt/nvdriver-gv11b/bin/nvdriver-gv11b-runner`, `xavier_os/ports/nvdriver/`, `BlivionIaG/nvdriver@feat/arm64-xavier-gv11b` `0f9975eb`), `0`-leak audit (`audit_leaks_and_perf.sh`), and hobbyist distribution `v0.2.4` (`xavier-os export` clean & bit-identical; `BlivionIaG/xavier-os` + `BlivionIaG/xavier-dev` private repos) are verified (reports 51–62). The earlier 6.18 12 h soak runs remained INCOMPLETE (report 36).** **A hanging L4 hangs every boot: recovery = physical power cycle + build-host serial key `0` (ADR 0013 runbook; after a soft-off press POWER); never warm-reset repeatedly (4 starts without a verify = lockout).**
Scripts still default `XAVIER_HOST=user@192.0.2.10` (stale): run them with
`XAVIER_HOST=xavier`. Ansible: `source ansible/.venv/bin/activate` (core 2.19.11,
`bash ansible/setup.sh`); inventory already points at `192.0.2.11`.

> **SECURITY NOTE (redacted from HEAD 2026-11-29):** the `user` account password previously recorded in this file has been redacted from HEAD;
> treat that legacy credential as compromised until rotated on the board and keep this repository private (`BlivionIaG/xavier-dev`), as the account has NOPASSWD sudo and the board's sshd still has `PasswordAuthentication yes`
> (`docs/research/omarchy-port/13-board-probe-x1.md` §5.2, risk H; hardening plan `docs/research/omarchy-port/12-security-posture.md` §6.4).
> Do not write passwords into any tracked file, log, or commit.

LLM stack after restore: `ansible/playbooks/llm.yml` ran OK (Docker with default
`nvidia` runtime, `dustynv/llama_cpp:r35.4.1` (CUDA **11.4.315** inside, llama.cpp
build 3642; the `-cu126` tag does not exist), container smoke test saw
`/dev/nvhost-as-gpu`). Native `/usr/local/bin/llama-*` and the Gemma model cache
from §0 are gone with the reflash; re-run `ansible/playbooks/build_llama_cpp.yml`
and `scripts/llm/setup_default_model.sh` if you want them back.

CUDA on the host (2026-11-11): **CUDA 12.2.2 toolkit + `cuda-compat-12-2` installed
opt-in** (role `ansible/roles/xavier_cuda`, playbook `playbooks/cuda.yml`, ADR 0004,
`docs/research/cuda-122-install-20261111.md`). No stock CUDA 11.4 toolkit is on the host
(only the L4T driver stack, `nvidia-l4t-core`/`libcuda.so`), so there is **no system-default
CUDA**: `/usr/local/cuda` does not exist and `nvcc` is not on PATH until you run
`use-cuda-12.2` (login shells) or `cuda12-env <cmd>`; that puts `cuda-12.2/{bin,compat,lib64}`
first. Verified on the board: `cuDriverGetVersion` 12020 with the helper (11040 without),
nvcc 12.2.140, deviceQuery/bandwidthTest/vector-add PASS at `-arch=sm_72`. Never install the
`cuda` metapackage or 12.3+; `nvidia-container-toolkit`, `libnvidia-container1/-tools` are
`apt-mark hold`. CUDA 11.4.315 still lives in the `dustynv/llama_cpp:r35.4.1` container (unchanged).
Containers wanting 12.2 need `-v /usr/local/cuda-12.2:/usr/local/cuda-12.2` plus `LD_LIBRARY_PATH`
with `compat` first (untested). Rollback: see the install doc.

llama.cpp CUDA 12.2 benchmark (2026-11-11, board in stock `MODE_15W_DESKTOP`: GPU max 675 MHz, EMC 1331 MHz,
4 cores; NOT MAXN): llama.cpp master `aa75ff323` (b12282) builds fine natively with gcc 9.4.0 + nvcc 12.2.140
(`-DGGML_CUDA=ON -DCMAKE_CUDA_ARCHITECTURES=72`, ~50 min at `-j4`; used the cmake 3.30.5 aarch64 tarball, apt's 3.16 not tried) and runs on
the compat driver; vs the CUDA 11.4 container (b3642) pp512 is equal (GPU-clock-bound at the same clocks) and tg128 is
mixed: 3B models +1..+7%, Qwen2.5-7B/14B -5..-9% with default op fusion (`GGML_CUDA_DISABLE_FUSION=1` restores parity,
but costs Gemma-3-12B 6%), e.g. Qwen2.5-7B Q4_K_M tg 8.76 vs 9.55 tok/s, Qwen3-8B Q4_K_M tg 8.45 (9.04 with `-fa`;
9.51 fusion off), 14B ~5 tok/s. `-DGGML_CUDA_FORCE_MMQ=ON` cuts pp ~40% on Volta, tg unchanged. The gain of 12.2 is new
model support (Qwen3/Gemma 3 cannot load in the b3642 container), not speed; tg is DRAM-bound (~50% of 85 GB/s).
`GGML_CUDA_NO_VMM` is compile-time only. Report, raw logs and reproducer:
`docs/research/benchmarks/llama-cpp-cuda122-20261111.md`, `scripts/llm/bench_llama_cuda122.sh`. Builds/models live
on the board in `~/llama.cpp-cuda122` and `/mnt/llm-models`.

Storage: **KIOXIA EXCERIA G2 500 GB** NVMe (serial `<NVME_SERIAL>`, fw `ECFA17.1`),
PCIe Gen3 x4, SMART PASSED, 0% used, 89 unsafe shutdowns (from the 2026-08..11
hard power-offs). Details: `docs/research/hardware-nvme.md`. `smartmontools` and
`nvme-cli` come from `ansible/playbooks/base.yml` (role `xavier_base`, also in
`site.yml`); `scripts/probe/probe.sh` now snapshots NVMe health.
Power mode: the flashed BSP's default is `nvpmodel` ID 7 **MODE_15W_DESKTOP**
(`/etc/nvpmodel.conf` `DEFAULT=7`, 4 cores online), not ID 2 `MODE_15W` named in
§0 below; unchanged by us, `power.yml` still not to be run.

**Root cause of the "NVIDIA logo, then black, never boots" failure (2026-08-09 →
11-10):** UEFI variable `RootfsStatusSlotA = 0xFF` ("Unbootable"). L4TLauncher
then forces a recovery boot and never loads the kernel from extlinux, so nothing
(even a debug initrd entry) ran. The flag is set after the 3-warm-reset retry
budget is spent without `nvbootctrl verify` running in userspace. Fix = reset it
to 0; see `docs/setup/flash-playbook.md` §6c and
`docs/decisions/0003-uefi-rootfs-status-unbootable.md`. Power-cycle between boot
attempts when debugging (reset-button/warm resets burn the retry budget).

### 0.0.1 Omarchy-style OS port: Phase status and how to boot Arch (2026-11-11)

Plan and gates: `docs/research/omarchy-port/00-master-plan.md`; charter, milestones M0-M5 and the mainline ladder L1-L6: `docs/projects/omarchy-xavier.md`; ADRs 0005 (accepted), 0006 (Phase C, accepted), 0007 (ext4 feature, accepted), 0008 (mainline 6.18 LTS + out-of-tree nvgpu, accepted), 0009 (mainline boot ladder and method, accepted), 0010 (native open GPU stack, direction accepted).

Feature matrix (single source of truth for what works / is broken / is untested) and CUDA status: `docs/status/FEATURES.md` (2026-11-28 counts: 72 WORKS / 53 WORKS-WITH-CAVEAT / 4 BROKEN / 1 BLOCKED / 27 NOT-TESTED / 12 NOT-PLANNED = 169 rows, counted by grep), `docs/status/cuda.md`, dashboard `docs/status/CURRENT.md`; replayable CUDA tests: `xavier_os/validate/cuda-extended/` (`README.md`); update the matrix in the same commit as any status change.

| Phase | Status | Evidence |
|---|---|---|
| A chroot proof (CUDA 12.2 in an Arch rootfs on the Ubuntu host) | **PASSED** | `docs/research/omarchy-port/06-phase-a-results.md` |
| B packages / signed repo / reproducible rootfs script | in progress (`xavier_os/`); **identical rebuilds measured** (2026-11-12/13, report 20 §5/§5.1: 31 package files built twice in containers on build-host are bit-identical; the `omarchy-desktop` zst only on the same day because `imagemagick` is unpinned, gap G13; the rootfs tarball differs in 11 random paths, content identical); `make fetch/alarm-snapshot/packages/rootfs` and the lock files in `xavier_os/lock/` are the pipeline; Gate B stays **open**: the repo is not signed (local `[xavier-os]` repo, `SigLevel` Optional) | `xavier_os/README.md`, `xavier_os/REPRODUCE.md`, ADR 0012 |
| C Arch from a USB key on the stock kernel via an extlinux label | **PASSED** (2026-11-11); Gate C remainder: the x10 reboot loop and the DEFAULT flip (D8) are done (rows G and DEFAULT flip below), a formal rollback drill is still open | ADR 0006 Outcome, `docs/research/omarchy-port/07-phase-c-prep.md` §9, `docs/research/state-snapshots/{pre,post}-phase-c-20261111.txt` |
| **G Ubuntu exit (S8)** | **DONE 2026-11-12; cold boot without the rescue key PASSED 2026-11-13** (power off, key removed, POWER button; L4 DEFAULT booted by itself, NVMe root, Hyprland up): only the eMMC stale Ubuntu copy remains (own go after the 14-day backup soak, not before 2026-11-26). Note: after a soft `poweroff` replugging the barrel plug does not power the board on, press POWER (never FORCE RECOVERY). NVMe `APP` boots Arch Linux ARM by DEFAULT, 11/11 warm boots passed, verified Ubuntu backup on build-host | `docs/research/omarchy-port/17-ubuntu-exit-runbook.md` §11, ADR 0011, `docs/research/state-snapshots/{pre,post}-ubuntu-exit-20261112.txt` |
| **E1 mainline kernel boots Arch from the USB key (ladder rung L1)** | **PASSED** (2026-11-11, boot at 22:16 UTC, one attempt): kernel **`6.18.63-xavier1`**, label `arch-mainline-L1` (menu entry 2), **no initrd**, `efi=noruntime`, padded DTB; login on `ttyTCU0` ~45 s after the menu key (13.4 s kernel + 27.0 s userspace); **eth0 1 Gbps** (`dwc-eth-dwmac`, but a **random MAC**: mainline ignores `chosen/nvidia,ether-mac`, DHCP lease `.74` not `.145`); NVMe Gen3 x4 and USB OK; **EMC stuck at 1600 MHz** (no OPP tables, scaling disabled); no display (`tegra_drm`/`host1x` blacklisted for E1); `nvbootctrl verify` exit 0 under `efi=noruntime` (efivars empty, `get-current-slot` fails), slot A stayed `00000000`; `tegra-mc` EQOS decode error at 0.33 s and one eMMC CQE recovery (both benign so far) | `docs/research/omarchy-port/14-e1-mainline-boot.md` §7, ADR 0009, `docs/research/state-snapshots/{pre,post}-e1-20261111.txt` |
| **Omarchy desktop on the NVMe Arch, L2 entry (mainline 6.18.63-xavier1, HDMI, CPU rendering)** | **PASSED 2026-11-12**: `omarchy-desktop` 0.1.0-3 + Hyprland 0.57.2 installed by `xavier_os/scripts/omarchy/install_omarchy_desktop.sh` (903 packages, `/boot` untouched, a second run changes nothing); menu digit **3** reaches the Omarchy session on the LG TV by SDDM autologin (1920x1080@60, llvmpipe, 3 % idle CPU; 4K@60 pegs all 8 cores); `primary` unchanged, CUDA/llama.cpp re-verified (pp512 151.35 / tg128 9.07). Open: remove→install cycle, rescue-entry boot, VNC, input devices | `docs/research/omarchy-port/18-omarchy-install-nvme.md`, `xavier_os/lock/omarchy-desktop-pkglist.txt` |
| **E4 display + CUDA on one mainline kernel (label `arch-mainline-L4`, `6.18.63-xavier1-gpu`)** | **PASSED 2026-11-12, first boot** (OOT `tegra-drm` on the OOT `host1x`, loaded by hand over ssh, `GPU_AUTOLOAD=no`): `/dev/dri/renderD128` driver `tegra`, HDMI-A-1 modeset (the TV was off: forced with `video=HDMI-A-1:e`, 1024x768), Omarchy/Hyprland 0.57.2 session up by SDDM autologin on `card0` (screenshot 141856 colours); CUDA R36.5.2 sm_72 vecadd + SGEMM PASS as root and `user` with **both** libnvrm_host1x backends (DRM `renderD128`+`/dev/host1x-fence`, and `/dev/nvhost-ctrl` when the render node is root-only); llama-bench Qwen3-8B pp512 149.25 / tg128 8.68 with the `MODE_15W_DESKTOP` GPU cap (318.75..675.75 MHz, udev rule), 0 oops. Open: GPU_AUTOLOAD=yes boot, TV on at a real EDID mode, `omarchy-jetson-platform` 0.1.0-2 install | `docs/research/omarchy-port/24-display-plus-cuda.md`, `docs/research/omarchy-port/24-evidence/` |
| **E4 follow-up: GPU_AUTOLOAD boot + L4 validation (label `arch-mainline-L4`)** | **VERIFIED 2026-11-12 (one L4 boot, then primary)**: with `GPU_AUTOLOAD=yes` a plain menu-4 boot loads the whole OOT stack by `xavier-gpu-load.service` with nobody logged in (DRM up at 22.4 s, login prompt ~32 s), SDDM starts after the loader (`critical-chain`: sddm <- xavier-gpu-load, 0 restarts, no race), Hyprland up, no failed unit, no oops; CUDA at the GPU cap: 34 collector checks PASS, llama-bench pp512 148.69 / tg128 8.71; `l4t-nvfancontrol` 35.6.5-2 is skipped on `*xavier*` kernels (the R35 daemon aborted in `__stpcpy_chk` against the R36 `libjetsonpower`); `run_on_board.sh --profile mainline-l4`: 105 pass, 1 FAIL (SVC-04, self-inflicted by the session's own nvfancontrol repro and Docker start attempts), five suite bugs fixed; back on primary: slot A `00000000`, `nvbootctrl verify` rc 0, `--profile primary` 106 pass / 0 fail. L4 as DEFAULT: **done 2026-11-12, next row**. Still open: TV on (the connector is forced, EDID empty), Docker (no MASQUERADE) | `docs/research/omarchy-port/25-omarchy-full-sweep.md` §9, `xavier_os/scripts/omarchy/check_l4_autoload.sh` |
| **DEFAULT flip (D8, ADR 0013): `arch-mainline-L4` is the DEFAULT** | **DONE 2026-11-12** after the UEFI retry counter was *measured* (report 26 §10; `retry_counter_read.sh` = unmodified `nvbootctrl -t rootfs dump-slots-info` over synthetic efivars in a private mount namespace; no raw `/dev/mem` access by us): on two consecutive L4 starts counter **2 before / 3 after** `nvbootctrl verify` (3 starts boot, the 4th locks; verify zeroes SR_RF `0x0C39041C`); then 10/10 warm L4 reboots and 6/6 unattended boots (no key) with desktop (grim 136 k colours), CUDA PASS, autoload 13/13, counter 3 every time; the guard in `l4_cycle.sh` refuses to reboot unless the counter reads 3; rescue key digit 1 booted and primary by digit 0; `set_default_label.sh restore` byte-identical on the board; 22 boots of 30, no hang, no lockout. `run_on_board.sh --profile mainline-l4`: 106 pass, 1 FAIL (BOOT-02: baseline `boot.default` still `primary`, for its owner to update), 14 warn. Tool: `xavier_os/scripts/usb/set_default_label.sh` (`status`, `set LABEL`, `restore`; the only sanctioned way to change DEFAULT). Not exercised: physical cold power cycle, UEFI-menu lockout fix | `docs/research/omarchy-port/26-retry-counter.md` §10, `docs/research/omarchy-port/26-evidence/`, `docs/decisions/0013-default-boot-entry-policy.md` |
| **L4 with the TV on (LG TV SSCR2): EDID, 1080p, HDMI audio, 4K** (closes the "TV on" item of the row above) | **VERIFIED 2026-11-12** (one guarded L4 boot, DEFAULT label, counter 3 before/after): with `video=HDMI-A-1:e` **kept**, EDID is read at boot (256 B, 51 modes, 3840x2160 first), Hyprland runs the managed 1920x1080@60 (idle CPU 4 %), the tegra DRM node is **card1** when the TV is on at power-up (UEFI GOP = simpledrm card0 first; card0 with the TV off), `eld#5.0` valid (`LG TV SSCR2`), PipeWire has the LG HDMI sink and a test tone ran on it (stream RUNNING); 4K@60/@30 apply (idle 3 %, interactive load not measured). Validation `mainline-l4`: 109 pass / 0 fail (DISP-03/04/06, AUD-02, BOOT-02 PASS). Root cause of the earlier 1024x768/4K surprise: Omarchy's Super+/ scaler persists an output-specific `preferred` rule that beats the wildcard 1080p block; the block now names HDMI-A-1 and OMA-09 checks the effective rule. **Not verifiable by us: that the tone is audible** (a person must listen; the default sink is still the stereo fallback). A TV plugged in after boot needs `echo detect > /sys/class/drm/card*-HDMI-A-1/status` | `docs/research/omarchy-port/25-omarchy-full-sweep.md` §11 |
| **Docker on L4 (`6.18.63-xavier1-gpu`)** | **WORKS 2026-11-12** without a kernel change: the kernel has `nf_tables`/`nft_masq` but not the xtables `MASQUERADE`/`comment` modules Docker's iptables-nft backend needs (D01/F6); `xavier-dockerd` (drop-in installed by `stage_mainline_e4.sh config`, enabled by `docker on`) starts dockerd with `--firewall-backend=nftables` + `ip_forward=1`: hello-world, pull, container DNS/egress, published port, `docker build`, compose with two services, `omarchy-install-docker-dbs`, lazydocker all PASS on the running L4 boot; fixture 197/197. The 39-symbol iptables-compat kernel set (ufw, ufw-docker, `-j REJECT`) is verified by config resolution only, not built. Open: first boot after the change, ufw | `docs/research/omarchy-port/27-docker-kernel.md`, `27-evidence/` |
| **Stabilization kernel `6.18.63-xavier2-gpu` booted as L5 and promoted to `arch-mainline-L4` (report 30)** | **DONE 2026-11-13**: L5 test boot 54 s, then the extlinux L4 block rewritten in place to xavier2 (DEFAULT unchanged), xavier1 kept as `arch-mainline-L4-prev` (menu 5, never DEFAULT); one serial-attached + three unattended DEFAULT boots (ssh 55-61 s, counter 3 before/after each); tier 1 `mainline-l4` 109 pass / 0 fail, tier 2 functional 52 pass / 0 fail; Docker 10/10 on the iptables backend (the nftables-backend wrapper of the row above is superseded), ufw IPv4 rules load, BBR + zram zstd + `/dev/cec0`; CUDA 23 pass + stress, llama-bench pp512 150.58 / tg128 8.74; CmaFree returns to the pool on client exit (0405). **Known issues: DISP-32 FAIL** (in-session swapchain leak: Mesa kms_swrast `MODE_DESTROY_DUMB` EACCES on `renderD128`, -35 MiB per 1080p<->720p round trip; `systemctl restart sddm` returns CmaFree) and **ufw IPv6** (`rt`/`hl` match modules); both fixed in the built, not yet booted `6.18.63-xavier3-gpu` | `docs/research/omarchy-port/30-stabilization-kernel.md` §7-§9, `docs/research/omarchy-port/30-evidence/`, `docs/status/FEATURES.md` |
| **Stabilization kernel `6.18.63-xavier3-gpu` booted as L5 and promoted to `arch-mainline-L4` (report 30 §10-§11)** | **DONE 2026-11-13**: one serial-attached L5 test boot (ssh 54 s), acceptance: DISP-32 PASS (drift -1/-4 MiB), 1080p->4K30->1080p and ->4K60 return CmaFree (400-402 MiB at 1080p), strace of Hyprland over 4 mode changes 26 `DESTROY_DUMB` / **0 EACCES**, ufw IPv4+IPv6 real rules load in a netns (95 + 131 rules, ufw not enabled), DTB hash unchanged, Docker 10/10, cuda-extended 23 pass + stress 5/5, llama-bench pp512 150.35 / tg128 8.81, 20 min idle+CPU+GPU soak clean (CmaFree flat, 0 dmesg lines). Then the L4 block rewritten in place to xavier3 (DEFAULT unchanged), xavier2 is `arch-mainline-L4-prev` (menu 5, never DEFAULT), xavier1 left the menu (files stay on disk); one serial-attached + three unattended DEFAULT boots (ssh 54-61 s, counter 3 each); tier 1 `mainline-l4` 109 pass / 0 fail, tier 2 functional 51 pass / 1 fail (DSK-10 R01 VNC, idle-state flake; `vnc2.sh` passes). **Known caveats:** Omarchy's 5-min idle lock breaks `grim`-based checks until `systemctl restart sddm`; one swapchain (~32 MiB) can stay held until the next mode change (no accumulation) | `docs/research/omarchy-port/30-stabilization-kernel.md` §10-§11, `docs/research/omarchy-port/30-evidence/x3-*`, `docs/status/FEATURES.md` |
| **Next: E2 (L2)** mainline display KMS (`tegra-drm`/`host1x` without the E1 blacklist: `/dev/dri`, `modetest`, EDID, `kmscube`), after the MAC fix; then E1b (runtime services without `efi=noruntime`), EMC pin, 5-boot loop, E3 (out-of-tree `nvgpu`, `gpu` kernel profile) | needs its own approval per boot (one boot per approval; since 2026-11-12 DEFAULT is `arch-mainline-L4`, so a plain boot is L4 and other rungs need the serial menu key; ADR 0013) | `docs/research/omarchy-port/14-e1-mainline-boot.md` §7.7, `docs/research/omarchy-port/09-mainline-track.md` §9, ADR 0009 |
| D NVMe btrfs (offline `APP` shrink), F Omarchy-lite polish | not started; master-plan Phase E (stage-2 kernel) is **superseded by the mainline track** (ADR 0008). E1-E6 in this table are the mainline ladder rungs of report 09 §9, not master-plan phases | master plan, ADR 0008 |

**UPDATE 2026-11-12, track G (S8): Ubuntu 20.04 is retired from the NVMe.** After a verified backup (22.7 GB, `~/xavier-build/ubuntu-backup/ubuntu2004-20261112/` on build-host, sha256 `80c0a505...5fa77`, `tar --compare` OK, keep >= 14 days) `/dev/nvme0n1p1` (APP, same ext4 filesystem, UUID `a0000000-0000-4000-8000-000000000010`, never recreated) now holds the Arch rootfs cloned from the key: hostname `xavier-board`, user `user`, host key `<SSH_HOSTKEY_FP_2>`, stock kernel `5.10.216-tegra`, `/dev/nvme0n1p1` as `/`. `extlinux.conf` DEFAULT is `primary` (menu 0, NVMe Arch); `arch-usb` (1) boots the key as rescue; `arch-mainline-L1/L2` (2/3) boot the NVMe root. Verified on the board: `verify_nvme_arch.sh --cuda --bench` 33 pass / 0 fail (deviceQuery sm_72, llama-bench Qwen3-8B pp512 151.4 / tg128 9.07 = parity), slot A `00000000`, `nv-update-verifier` exit 0, reboot loop 10/10 and a no-key default boot, all warm resets with the key plugged in. **Not verified:** cold boot without the key, mainline L1/L2 from the NVMe, the eMMC stale APP copy (`/dev/mmcblk0p1`, old Ubuntu) is untouched. Kept: `/mnt/llm-models`, Ubuntu's old home as `/home/user/ubuntu-backup` (3.8 GB). Runbook and results: `docs/research/omarchy-port/17-ubuntu-exit-runbook.md` (§11), ADR 0011, snapshots `{pre,post}-ubuntu-exit-20261112.txt`. The paragraphs below that say "Ubuntu is the DEFAULT" describe the state before this date.

Board state after Phase C (no secrets here): Ubuntu 20.04 on NVMe `APP` is still the **DEFAULT** boot. `/boot/extlinux/extlinux.conf` on `APP`
has the marked block `# BEGIN xavier-arch-usb ... # END xavier-arch-usb` (label `arch-usb`: stock kernel `/boot/Image`, stock `INITRD /boot/initrd`, no `FDT`, `root=PARTUUID=a0000000-0000-4000-8000-000000000011`);
the canary token `xavier_canary=1` is not in the cmdline any more. `nvidia-l4t-{bootloader,kernel,init,initrd,kernel-dtbs}` are on `apt-mark hold` (extlinux is now authoritative, so an apt change to `/boot/Image` or `extlinux.conf`
would affect both OSes; never `apt-mark unhold` them or install `nvidia-l4t-bootloader` without an ADR). The key is a Kingston DataTraveler 3.0 (GPT, ext4 `ARCH-ROOT`), Arch Linux ARM + `l4t-*` + CUDA 12.2 compat, systemd 262.1,
hostname `xavier-board`, user `user` (ssh key; console password only on build-host `~/xavier-build/usb/serial-password`).
Arch result: `nvgpu`/`nvmap` load, `nv-update-verifier` (`nvbootctrl verify`) exits 0, `RootfsStatusSlotA` stays `00000000`, `deviceQuery` OK (driver 12020, sm_72),
llama-bench Qwen3-8B Q4_K_M `-fa 1` pp512 151.22 / tg128 9.07 tok/s vs Ubuntu 151.12 / 9.04 (`MODE_15W_DESKTOP`).

**Ubuntu 20.04 is retiring** (user, direction update 3 in `docs/projects/omarchy-xavier.md`): it is no longer a target OS, only the DEFAULT boot and rollback until Arch on the NVMe has a verified rollback entry and the Ubuntu rootfs is backed up to build-host (never wiped without a backup). Arch is the primary userland; the mainline label replaces the stock-kernel Arch label as rungs pass.

After E1 (2026-11-11, ADR 0009): `extlinux.conf` also has the marked block `# BEGIN xavier-arch-mainline-L1 ... # END xavier-arch-mainline-L1` (label `arch-mainline-L1`: `LINUX /boot/omarchy/mainline-6.18.63/Image-6.18.63-xavier1`, `FDT /boot/omarchy/mainline-6.18.63/tegra194-p2972-0000.dtb`, no `INITRD`, `root=PARTUUID=a0000000-0000-4000-8000-000000000011 rw rootwait rootfstype=ext4 console=tty0 console=ttyTCU0,115200n8 net.ifnames=0 efi=noruntime loglevel=7 modprobe.blacklist=tegra_drm,host1x`); the menu is `0 primary [DEFAULT]`, `1 arch-usb`, `2 arch-mainline-L1` (`Press 0-2 within 3.0 s`). The files and the label were kept after the rollback (`/boot/Image` `29ba7487...`, `/boot/initrd` `b9001f2e...` unchanged). `modules/6.18.63-xavier1` sit on the key beside `5.10.216-tegra`; modules are signed and `MODULE_SIG_FORCE=y` (key on build-host only).

**Boot Arch:** serial capture first (build-host `/dev/ttyUSB3`, 115200 8N1), key in a USB-A port, **cold power-cycle** (never warm resets: they spend the RootfsStatus retry budget), and within the 3.0 s
extlinux menu (`Press 0-4 within 3.0 s`) send the digit on the serial console (L4TLauncher reads the digit from `ttyTCU0`, not from keyboard/HDMI): `0` = `primary` (NVMe Arch, stock kernel), `1` = `arch-usb` (the key, rescue), `2`/`3` = mainline L1/L2 on the NVMe root, `4` = `arch-mainline-L4` (the **DEFAULT since 2026-11-12**, ADR 0013). Without a keypress the DEFAULT boots L4 (Hyprland desktop, CUDA). (Before 2026-11-12 the DEFAULT was `primary`, and before that Ubuntu.) To leave a hanging L4: arm `e1_serial.sh pick 0 400` on build-host, then a physical cold power cycle; then `set_default_label.sh restore`.
Procedure, rollback ladder and abort criteria: `docs/research/omarchy-port/07-phase-c-prep.md` §4, §5, §7.

**Boot the mainline label** (only with explicit approval, one boot per approval): same procedure as above with serial capture first and a cold power-cycle, send digit **2** at the menu. Since 2026-11-12 the L1/L2 labels boot the **NVMe** Arch root (not the key); to return to the stock kernel press digit `0` (`primary`) on the serial console at the next boot (the DEFAULT is now L4: a bare reboot lands in L4, which is verified). The mainline kernel needs no initrd (xHCI firmware is built in); the stock labels still need the stock initrd.

**Known quirks**

- *UEFI boots `root=/dev/nvme0n1p1` with the stock cmdline no matter what you edit in extlinux* (the 2026-11-10 "extlinux edits never worked" mystery): now explained. UEFI's Ext4Dxe cannot mount ext4 with
  `metadata_csum_seed` (the flash host's mke2fs >= 1.47 sets it); L4TLauncher logged `Attempting Direct Boot / Failed to open boot\extlinux\extlinux.conf: Not Found / Attempting Kernel Boot` and booted the `kernel`
  partition instead. Fixed offline on 2026-11-11 for `/dev/nvme0n1p1` and the eMMC leftover `/dev/mmcblk0p1` (`scripts/hacks/stage_fsfix_initramfs.sh`, ADR 0007); extlinux is now read. If edits are ignored again run
  `sudo dumpe2fs -h /dev/nvme0n1p1 | grep -i features` (must not list `metadata_csum_seed`; flash-playbook §6d). `RootfsStatusSlotA=0xFF` (above) is the other, independent cause.
- Both `APP` copies still have `orphan_file` (UEFI ignores it); stock `e2fsck`/`tune2fs` 1.45.5 refuse them: use e2fsprogs >= 1.47 (Arch tree in `/srv/alarm/root`). The eMMC `extlinux.conf` was edited too (backups `*.xavier-orig`, `*.xavier-prev-*`).
- The stock initrd must stay in every **stock-kernel** label: the xHCI firmware `xusb.bin` is only inside it (`CONFIG_EXTRA_FIRMWARE=""`), without it the USB key does not enumerate. The mainline `6.18.63-xavier1` Image has `xusb.bin` built in and boots without any initrd (ADR 0009).
- A hot-plugged USB key is not detected by Ubuntu until the xHCI root hubs are forced awake: `echo on | sudo tee /sys/bus/usb/devices/usb{1,2}/power/control` (not needed when the key is present at boot).
- `/dev/console` is the last `console=` (`tty0`, the display); the serial console is `ttyTCU0`. Scripts that must print to serial open `/dev/ttyTCU0`.
- systemd 262 on 5.10 prints "kernel older than baseline 5.14" and lacks BPF LSM/cgroup firewalling: expected, no failed units. The Arch boot's system clock was wrong early in the boot (snapshot dates 2026-10-18).

**Debug access that works:** micro-USB debug port → FT4232 on the host
(`/dev/ttyUSB0-3`, console = `ttyUSB3`, 115200 8N1). Needs a **data** micro-USB
cable and DC power. The HDMI/DP display logs `tegradc ... failed head enable`
under Linux, so a black monitor is NOT evidence of a dead boot ([INFERENCE]: the
display may stay black with the OS up) — use serial or ARP for MAC `48:b0:2d`.

Flash recipe (see `docs/setup/flash-playbook.md` §6b): real x86_64 Linux host
(macOS cannot), `scripts/flash/patch_bsp_openssh10.sh` (OpenSSH>=10 has no DSA),
NVIDIA's NVMe command **without** `--external-only`. Flash host: **build-host**
(`builder@192.0.2.50`, Fedora 44, `~/l4t65/Linux_for_Tegra`).

## 0. Status — flashed to JetPack 5.1.7 (L4T R35.6.5)

**Board is flashed and running JP5.1.7.** The L4T R35.6.5 BSP has been downloaded,
SHA-256 verified, extracted, and the board has been flashed end-to-end via
`l4t_initrd_flash.sh` (with `BootOrderNvme.dtbo` overlay). The board boots from
the **NVMe SSD** with UEFI bootloader on eMMC.

| Field | Value |
|---|---|
| OS | **Arch Linux ARM since 2026-11-12** (this table and §1-§9 below describe the Ubuntu 20.04.6 LTS that ran here until then; it was replaced on the NVMe, see §0.0.1; backup on build-host) |
| Kernel | **DEFAULT `6.18.63-xavier3-gpu`** (`arch-mainline-L4`, since 2026-11-13; ADR 0013); stock **5.10.216-tegra** aarch64 on `primary` (menu 0) |
| L4T | **R35 (release), REVISION: 6.5** (`# R35 , REVISION: 6.5`) |
| `/etc/nv_tegra_release` | `R35 (release), REVISION: 6.5, GCID: 46196569, BOARD: t186ref, EABI: aarch64, DATE: Wed Jul  1 09:42:50 UTC 2026` |
| Boot chain | UEFI (eMMC bootloader) → kernel 5.10 from NVMe → rootfs on NVMe |
| Rootfs | `/dev/nvme0n1p1` ext4 **458 GB** on **NVMe** (resized from 28 GB flash default; see `scripts/post-install/grow_rootfs.sh`) |
| eMMC | bootloader + ESP only (no rootfs there) |
| nvpmodel | MODE_15W (default; not changed — user kept defaults) |
| Hostname | `xavier-board` (set by user post-flash) |
| User | `user` (created via `l4t_create_default_user.sh`) |
| Sudo | **NOPASSWD for user** (granted by user 2026-08-05 — ansible plays run without `--ask-become-pass`) |
| SSH | key auth (host's `~/.ssh/<SSH_KEY>.pub` installed) + password fallback |
| Python | 3.8.10 (Ubuntu 20.04 default) |
| e2fsprogs | system `1.45.5` (focal); `/usr/local/sbin/resize2fs.new` is `1.47.3` built from source on Jetson for resize past `FEATURE_C12`-class feature flags (see `scripts/post-install/grow_rootfs.sh`) |
| nvcc | **12.2.140** installed at `/usr/local/cuda-12.2/` (compiles sm_72; runs on L4 with driver 12060 and on `primary` via compat; status `docs/status/cuda.md`) |
| LLM stack | llama.cpp installed at `/usr/local/bin/llama-{cli,bench,server}` (version 10285, commit `717dad5c8`). Gemma 4 12B QAT Q4_0 in HF cache. |

**Mutations unblocked.** `ansible/playbooks/llm.yml` is safe to run.
`ansible/playbooks/power.yml` is **deliberately skipped** — user wants the
baseline `MODE_15W` to stay. The container pulls (`dustynv/llama_cpp:r35.4.1`)
and pip wheels (`jp/v51`) targeted at ADR-0001's end-state will match.

See `docs/research/state-snapshots/post-flash-jp517-20260805.txt` for the
pre-resize snapshot and `post-resize-nvme-app-20260805-064259Z.txt` for the
post-resize snapshot.

### 0.1 Modern Stack Upgrade Project (in progress)

> **2026-11-11 research update:** the Phase 1 root cause below is unsupported and the `xavier_lite` kernels/AWQ loader
> are not usable with real checkpoints (HAS_KERNELS is always False; loader layout differs from real AWQ). Ceiling:
> CUDA 12.2 via `cuda-compat` (safe), 12.4 in a 22.04 container (hack). Recommended path: llama.cpp first. Read
> `docs/research/cuda-ceiling-and-volta-port.md` before any CUDA/1Cat work.
Three-phase plan to upgrade Xavier to modern CUDA/PyTorch for 1Cat-vLLM
inference. See `docs/projects/xavier-modern-stack.md` for full roadmap
and `docs/decisions/0002-xavier-modern-stack-upgrade.md` for the ADR.

| Phase | Goal | Status |
|-------|------|--------|
| 1 | Re-flash r35.6.5 → r35.6.1 for CUDA 12.x driver support | **BLOCKED** on manual recovery mode (r35.6.5 reboot ignores `forced-recovery`). BSP downloaded, flash script ready. |
| 2 | Port 1Cat-vLLM kernels to sm_72 (arch-agnostic, just build flag change). Build PagedAttention-lite inference server with 4 concurrent slots. | **READY** — 4258-line Python package at `xavier_lite/`, **109/109 tests passing** (0 skipped), full forward pass (RMSNorm, RoPE, GQA, SwiGLU), deployment surface (systemd + Docker), monitoring (Prometheus + Grafana), stress tests, architecture docs. Only the AWQ kernel build (Phase 2.1) remains — ~30 min on Xavier after Phase 1. |
| 3 | CybrixSystems-style Yocto/OE4T (CUDA 12.6, kernel 6.18) | **BLOCKED** — OE4T does not support Xavier (T194 SoC). 4-6 month BSP port or buy Orin ($1500-2000). |

**Key files** (Phase 1 — ready to run on manual recovery):
- `scripts/flash/reflash_r3561.sh` — Phase 1 re-flash (run from host after manual recovery)
- `scripts/post-install/post_flash_r3561.sh` — Post-flash setup (CUDA 12.4, rootfs)
- `scripts/post-install/build_pytorch.sh` — PyTorch 2.7.1 from source
- `scripts/post-install/build_awq_kernels.sh` — Build 1Cat-VLLM AWQ + FlashAttention-2 for sm_72
- `scripts/llm/bench_xavier_lite_vs_llama.sh` — Benchmark W4A16 vs Q4_0
- `~/l4t-r3561/Linux_for_Tegra/` — r35.6.1 BSP (extracted, ready to flash)
- `~/1Cat-vLLM/` — Cloned for Phase 2 kernel analysis (arch-agnostic)
- `docs/projects/post-recovery-runbook.md` — 8-phase runbook (manual recovery → re-flash → post-flash → llama.cpp → PyTorch → model download → AWQ build → benchmark → server)

**Key files** (Phase 2 — xavier_lite/, complete and tested on host):
- `xavier_lite/README.md` — Package entry point (status, quick start, performance)
- `xavier_lite/docs/ARCHITECTURE.md` — How it works (data flow, design, perf, failure modes)
- `xavier_lite/docs/DEPLOY.md` — Deployment guide (foreground, systemd, Docker, capacity, troubleshooting)
- `xavier_lite/docs/MONITORING.md` — Monitoring guide (Prometheus, Grafana, runbook)
- `xavier_lite/deploy/start.sh` — Startup script
- `xavier_lite/deploy/xavier-lite.service` — systemd unit (hardened, journald)
- `xavier_lite/deploy/healthcheck.sh` — 3-step health probe
- `xavier_lite/deploy/prometheus-alerts.yml` — 10 alert rules
- `xavier_lite/deploy/grafana-dashboard.json` — 11-panel dashboard
- `xavier_lite/scripts/bench_forward.py` — Forward-pass benchmark
- `xavier_lite/pyproject.toml` — Proper packaging with [dev] extras, ruff/pytest/coverage config
- `.github/workflows/xavier-lite-tests.yml` — CI: 4 Python versions, full test suite, lint, coverage, benchmark smoke
- `docs/research/benchmarks/forward-host-baseline-20260805.md` — Host baseline numbers

**Run xavier_lite tests on host** (no GPU, no Jetson):
```bash
cd /home/user/Projects/infrastructure/xavier
pip install -e "xavier_lite/[dev]"
pytest xavier_lite/tests/ -W ignore
# 109 passed in ~9s
```

---

## 1. The board

- **Hardware**: NVIDIA Jetson AGX (Volta, sm_72, 32 GB shared LPDDR4 in our SKU)
- **Hostname**: (set by user post-flash; check with `hostname`)
- **Device tree model**: `Jetson-AGX`
- **SSH access**: `ssh user@192.0.2.10`
  - The first repo agent that needs SSH access MUST first verify with:
    `ssh -o ConnectTimeout=4 -o BatchMode=yes user@192.0.2.10 true`
  - If SSH is unreachable, do **not** retry blindly; raise the issue.
  - Password fallback: redacted (changed post-flash; use SSH key auth)

---

## 2. Repo layout

```
.
├── AGENTS.md                   <- you are here
├── README.md                   <- one-page elevator pitch
├── docs/
│   ├── research/               <- curated findings, versioned
│   │   ├── os-cuda.md          <- OS + JetPack + CUDA compatibility matrix
│   │   ├── llm-inference.md    <- ranked inference runtimes
│   │   ├── hacks.md            <- community workarounds
│   │   ├── reproducible.md     <- provisioning options
│   │   ├── benchmarks/         <- dated benchmark results (e.g. forward-host-baseline-20260805.md)
│   │   └── state-snapshots/    <- dated, raw `probe.sh` outputs
│   ├── setup/
│   │   └── reproducible.md     <- end-to-end "from blank board to running LLM"
│   ├── llm/                    <- model cards, GGUF sources, quantization notes
│   ├── projects/               <- project plans (xavier-modern-stack, post-recovery-runbook, etc.)
│   └── decisions/              <- ADRs for big architectural choices
├── ansible/                    <- Ansible stack (deploy updates, install LLM)
├── scripts/                    <- shell-script equivalents (fallback)
│   ├── probe/probe.sh          <- snapshot board state to state-snapshots/
│   ├── flash/                  <- flash + JetPack provisioning
│   ├── post-install/           <- first-boot configuration (clocks, swap, zram, AWQ kernels)
│   ├── hacks/                  <- one-shot remediation scripts
│   └── llm/                    <- run/bench a specific LLM stack
├── xavier_lite/                <- Phase 2 PagedAttention-lite W4A16 inference server
│   ├── __init__.py             # Public exports
│   ├── config.py               # ModelConfig, EngineConfig, ServerConfig
│   ├── metrics.py              # InferenceMetrics + Prometheus renderer
│   ├── logging_config.py       # Namespaced logger setup
│   ├── tokenizer.py            # HF AutoTokenizer + byte-level fallback
│   ├── model/awq_loader.py     # AWQLayer (int4 packed) + AWQModel
│   ├── engine/                 # Forward pass + scheduler + KV cache + sampling
│   │   ├── paged_kv_cache.py   # Block-based KV cache (block_size=16)
│   │   ├── scheduler.py        # ContinuousBatchingScheduler (4 slots)
│   │   ├── sampling.py         # Greedy, top-k, top-p, temperature
│   │   └── forward.py          # RMSNorm, RoPE, GQA, SDPA, SwiGLU, batched_forward
│   ├── server/                 # FastAPI app + CLI entry point
│   │   ├── app.py              # Lifespan-based startup, OpenAI-compat endpoints
│   │   └── run.py              # CLI (python -m xavier_lite.server.run)
│   ├── kernels/__init__.py     # AWQ linear + FlashAttention-2 dispatch (HAS_KERNELS)
│   ├── scripts/bench_forward.py # Forward-pass benchmark
│   ├── deploy/                 # Production deployment artifacts
│   │   ├── start.sh            # Startup script
│   │   ├── xavier-lite.service # systemd unit (hardened, journald)
│   │   ├── healthcheck.sh      # 3-step health probe
│   │   ├── prometheus-alerts.yml # 10 alert rules
│   │   └── grafana-dashboard.json # 11-panel dashboard
│   ├── docs/                   # Package documentation
│   │   ├── DEPLOY.md           # Deployment guide
│   │   ├── MONITORING.md       # Monitoring guide
│   │   └── ARCHITECTURE.md     # Architecture deep-dive
│   ├── tests/                  # 109 tests, 0 skipped (all run on host CPU)
│   │   ├── test_xavier_lite.py # 20 component tests
│   │   ├── test_tokenizer_logging.py # 14
│   │   ├── test_sampling.py    # 9
│   │   ├── test_metrics.py     # 12 (incl. live scheduler/KV probes)
│   │   ├── test_forward.py     # 34 (rms_norm, RoPE, GQA, SDPA, batched_forward)
│   │   ├── test_server.py      # 8 HTTP integration (lifespan-based)
│   │   └── test_stress.py      # 6 concurrent scheduler load
│   ├── pyproject.toml          # Proper packaging with [dev] extras + ruff/pytest/coverage
│   ├── Dockerfile              # Reproducible build (dustynv/l4t-pytorch:r35.6.1-cu124-22.04)
│   └── README.md               # Package entry point
├── .github/workflows/          # CI: xavier-lite-tests.yml (test + lint + benchmark smoke)
└── .omo/                       <- opencode session scratch (gitignored)
```

---

## 3. Conventions for agents working in this repo

### 3.1 Research first, code second
- Every claim in `docs/research/*.md` MUST cite a URL (NVIDIA docs, GitHub issue, blog).
- Every architectural decision must be an ADR in `docs/decisions/NNNN-slug.md`
  with **Context / Decision / Consequences**.

### 3.2 Reproducibility
- Anything that could be re-run on the board lives under `scripts/` and is
  **idempotent** (safe to re-run, re-failure-friendly).
- Every script has a header comment with: purpose, why, usage example, owner.
- Shell scripts: `set -euo pipefail`, prefer `bash` for now, parameterize via
  `XAVIER_HOST` env var (default `user@192.0.2.10`).

### 3.3 State snapshots
- BEFORE any board mutation, run `scripts/probe/probe.sh` to capture state.
- Save output to `docs/research/state-snapshots/<reason>-<date>.txt`.
- Reference the snapshot path in the ADR.

### 3.4 Secrets — DO NOT COMMIT
- Never commit API keys, OAuth tokens, model download tokens, or SSH private keys.
- Prefer environment variables for any required tokens (e.g., HuggingFace gated
  models); a `.env.local` file is permitted in the project root if `.gitignore`d.

### 3.5 Commits
- Atomic commits. One logical change per commit.
- Imperative subject line, ≤ 72 chars.
- Body explains **what changed, why, how verified**.

### 3.6 Tags for this board's current software state
Pin a tag like `state/<jetpack-version>-<date>` whenever you finish a major
configuration step (e.g. `state/jp5.1.2-20260804`). This makes the
progression of `docs/research/` annotations inspectable later.

---

## 4. Critical commands cheat-sheet

(These are the only commands that mutate board state. Anything else goes through
a script in `scripts/` and an ADR.)

```bash
# Snapshot current state (safe, idempotent)
./scripts/probe/probe.sh

# SSH to the board (note: -t when running interactive TUI like tegrastats)
ssh user@192.0.2.10

# Read power mode + clocks (no mutation)
ssh user@192.0.2.10 'sudo nvpmodel -q && sudo jetson_clocks --show'

# Switch to max-N (~30W; needed for LLM inference)
ssh user@192.0.2.10 'sudo nvpmodel -m 0 && sudo jetson_clocks'

# Live thermal/perf watch (Ctrl+C to exit)
ssh -t user@192.0.2.10 tegrastats
```

---

## 5. Where to look for what

| Question | Look in |
|---|---|
| "Which JetPack supports Xavier AGX?" | `docs/research/os-cuda.md` |
| "Which LLM runtime actually works on Volta?" | `docs/research/llm-inference.md` |
| "How do I enable NVMe swap / root on NVMe?" | `docs/research/hacks.md` + `scripts/hacks/` |
| "Why did we pick JetPack X over Y?" | `docs/decisions/` |
| "What did the board look like on 2026-08-03 (pre-flash)?" | `docs/research/state-snapshots/post-apt-upgrade-2026-08-03.txt` |
| "What did the board look like on 2026-08-05 (post-flash)?" | `docs/research/state-snapshots/post-flash-jp517-20260805.txt` |
| "How do I bring up a fresh board?" | `docs/setup/reproducible.md` |

---

## 6. Anti-patterns (blockers)

- Do **not** mutate `nvpmodel`, `jetson_clocks`, rootfs, boot chain, kernel
  modules, or bootloader from an agent without an ADR justifying it and a
  `state-snapshots/` before/after pair.
- Do **not** delete `state-snapshots/` entries — they are the audit trail.
- Do **not** pull a newer JetPack without first checking `docs/research/os-cuda.md`
  for Xavier compatibility.
- Do **not** assume CUDA 12 features work on sm_72 — check before using
  cooperative-groups async copies, TMA, etc.
- Do **not** silently downgrade or replace `.ini` / `.conf` files on the board;
  if you must, capture with `rsync -a` first into `state-snapshots/`.
- **`/home/user/Projects/infrastructure/xavier/ansible/`** — added 2026-08-03.
  Mutual: the Ansible stack is the canonical way to deploy changes (declarative,
  idempotent, dry-runnable). The shell scripts in `scripts/` remain as a fallback
  for one-off actions. As of 2026-08-05 the board has been flashed to JP5.1.7
  (kernel 5.10, L4T 35.6.5), so `power.yml` and `llm.yml` are now safe to run.
  The `dustynv/llama_cpp:r35.4.1` container, `nvcc` from
  `cuda-toolkit-11.8`, and pip wheels from the `jp/v51` index all match the
  current installed L4T 35.6.5. Only `probe.yml` was safe to run before;
  everything is safe now.
