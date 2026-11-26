# FAQ

Evidence key: `R<NN>` = `docs/research/omarchy-port/<NN>-*.md`, `ADR` = `docs/decisions/`, `FEAT` = `docs/status/FEATURES.md`, `REPRO` = `xavier_os/REPRODUCE.md`, `PB` = `docs/setup/flash-playbook.md`. Tags: `[TESTED on our board by <source>]`, `[UNTESTED]`, `[INFERENCE]`. Everything below describes the maintainers' one board; nobody else has run this.

## About the project

**Is this published? Can I download it?**
No. Nothing has been published, pushed, forked or uploaded anywhere; this tree exists only on the maintainers' machines. Going public needs a new explicit decision by the owner (ADR 0017 open question 1, ADR 0015). If you have it, it was handed to you privately.

**What is it, in one sentence?**
A reproducible recipe that turns a Jetson AGX Xavier devkit into an Arch Linux ARM machine with the Omarchy desktop, a mainline 6.18 LTS kernel plus NVIDIA's out-of-tree R36.5 GPU stack, CUDA 12.6 (12.2 on the stock-kernel boot), Docker and a firewall (`docs/status/CURRENT.md`, `docs/projects/omarchy-xavier.md`).

**Is it affiliated with Omarchy, NVIDIA or Arch Linux ARM?**
No. "Omarchy" is a registered mark of its owner (USPTO Reg. 8250209, Omacom Foundation); this project is an unofficial downstream layer and must not be presented as Omarchy (ADR 0015 Risks). NVIDIA, Jetson, L4T and CUDA are NVIDIA's marks; Arch Linux ARM is a separate project. Licences: [LICENSES.md](LICENSES.md).

**Is it stable?**
Not claimed. The 12-hour soak never completed (first run aborted at 81 min by a page-cache effect on the CMA reading, relaunch stopped by hand; no result exists). Updates, hang recovery and a second person's install were never exercised (`docs/status/CURRENT.md`, FEAT V06, O13, B09).

## Hardware

**Which boards work?**
Tested: one AGX Xavier Developer Kit **32 GB** with a 500 GB class NVMe. Other SKUs (64 GB, 16 GB, 8 GB, Industrial) `[UNTESTED]`; Xavier NX and any Orin are out of scope ([SUPPORT-MATRIX.md](SUPPORT-MATRIX.md)).

**Do I need an NVMe drive?**
Yes for the tested path. eMMC-only is `[UNTESTED]` (FEAT S06).

**Do I need a serial console? I do not have the adapter.**
For the tested path: yes. The boot menu digit is read only from the debug serial port, so reaching the rescue key, the stock kernel, the previous kernel or the UEFI menu needs it; every recovery (ADR 0013) needs it too. The installer prints a no-serial variant (DEFAULT on the rescue key) that was never run from the flashed system and has no hang recovery: `[UNTESTED]`, not recommended. A micro-USB data cable is all the "adapter" the devkit needs: the FTDI bridge is on the board (PB 6b).

**Why is a USB key involved at all?**
The flash gives a sample Ubuntu rootfs; the project builds the Arch rootfs on a USB key, boots it, and replaces the NVMe contents in place from there (ADR 0006, 0011). Flashing the Arch tarball directly was never tried (`REPRO` section 3, untested alternative).

**Do I need a TV or monitor?**
For the desktop, yes. The tested display is one TV over HDMI at 1080p60; 4K60 is marginal, DisplayPort untested (FEAT D01-D05). Headless operation of the server parts (CUDA, Docker) is exercised over ssh.

**Can I use Wi-Fi/Bluetooth?**
The devkit has none; no USB dongle was tested (FEAT N05).

## Software choices

**Why Arch Linux ARM and a mainline kernel instead of JetPack?**
JetPack 5 means Ubuntu 20.04 on a 5.10 kernel with security debt (6,142 known CVEs against 5.10.216, EOL December 2026; FEAT K02, X08). The project runs mainline 6.18 LTS (supported to December 2028) and carries NVIDIA's R36.5 GPU stack out of tree (ADR 0008, 0009, FEAT K01).

**Is the GPU used for the desktop?**
By default no: Hyprland runs on the CPU (llvmpipe), at 1080p60 (FEAT D06). An opt-in, experimental session puts only the compositor on the GPU (ADR 0016, FEAT D09). Chromium and GL clients still draw on the CPU unless you opt in further (Chromium on the GPU needs two switch files; its GPU sandbox can stay on, ADR 0016, report 33 §16, `[TESTED on our board]`, package not yet installed there).

**Which CUDA?**
12.2.140 (nvcc for sm_72), cuBLAS 12.2.5.6; the driver reports 12060. **No cuDNN and no TensorRT** for CUDA 12 on this stack (FEAT CU11), so GPU PyTorch/ONNX convolutions are blocked; GPU inside containers is untested (FEAT C04). A sample llama.cpp result: Qwen3-8B Q4_K_M about 150 tok/s prompt, 8.8 tok/s generation at the stock desktop power mode (`docs/status/cuda.md`).

**Can I use MAXN or `jetson_clocks`?**
Not tested and not approved (FEAT P05). The GPU clock cap and EMC pin reproduce the stock 15 W desktop mode.

## Building and licences

**Do you ship NVIDIA's files?**
Never. Your machine downloads them from NVIDIA's own servers with *your* acknowledgement of NVIDIA's licences, checked against pinned sha256 values (`xavier-os fetch`, `xavier_os/lock/inputs.lock`; ADR 0017 D1). If NVIDIA removes a file we cannot replace it (R20 G2).

**Do you ship a kernel?**
No. You build it (about 70 min at 4 CPUs, 40 GB disk) with a signing key generated on your machine, so no key is shared and no binary is redistributed. A prebuilt GPL kernel is a possible later, private step that needs a licence audit, a dedicated release key and a two-build reproducibility check first (ADR 0017 D2, D6).

**Why do I need to keep a signing key?**
The kernel enforces module signatures (`MODULE_SIG_FORCE=y`): modules signed by another key do not load, and DKMS cannot work. Lose the key and you can still run the installed kernel, but any new kernel or module must be rebuilt together with a new key (REPRO "New keys", FEAT K03). The maintainers' own backup/restore of theirs was only recently made and never restore-tested (R32 section 8).

**Will my build be identical to yours?**
No. A different key changes every kernel and module hash; Arch Linux ARM keeps no archive, so the exact package set may no longer exist (R20 G1, G4); the Omarchy dependency closure is unpinned (G6). What *is* reproducible: 23/23 and 18/18 package files built twice are bit-identical, and the rootfs tarball is content-reproducible (FEAT R03, R04). No kernel was ever built twice (FEAT K10).

**Can I build on macOS or in a VM?**
No for flashing (boot-ROM handshake fails; PB 6b). Builds need Linux with docker; x86_64 is the tested builder, aarch64 `[UNTESTED]`. `xavier-os doctor`, `export` and ssh-based steps work from a Mac `[UNTESTED]`.

## Operation

**The board will not boot after I pressed RESET a few times.**
Probably the retry counter ran out: `RootfsStatusSlotA = 0xFF`. See [SAFETY.md](SAFETY.md) section 1 and [TROUBLESHOOTING.md](TROUBLESHOOTING.md) 1.1.

**How do I go back to the stock firmware/Ubuntu?**
A fresh flash of the NVIDIA BSP (PB "Reverting"; the maintainers went JetPack 4.3 to 5.1.7 that way). The in-place migration's own rollback restores Ubuntu from *your* backup; a restore was never performed (FEAT S07).

**Can I update the system?**
No tested procedure exists (FEAT O13, M02, M03). Do not run `pacman -Syu`. A new kernel is staged as a new label and tried by serial digit before promotion; changed packages are deployed with `pacman -U` (INSTALL section 11).

**Is it secure?**
Partly. Module signing is enforced; the kernel is current LTS; the sysctl hardening is partial; ufw is on (reboot persistence was not yet proven); published Docker ports stay LAN-reachable; the login user has NOPASSWD sudo by default; the package repository is unsigned (FEAT X01-X08, K03). The `primary` stock-kernel entry has no firewall (FEAT X08).

**Why does the first boot after a power-off need the POWER button?**
After a soft `poweroff` the board is in soft-off and the barrel plug alone does not power it on (`docs/status/CURRENT.md`).

**Where do I report problems?**
There is no public place yet: `<REPORT-DESTINATION: not decided>`. Keep the serial log and the output of `xavier-os doctor`.

**What does "[TESTED on our board by ...]" mean?**
That the underlying procedure ran on the maintainers' board with their hardware, their user name, hostname, MAC, disk identifiers and keys, and the cited report records the result. It does **not** mean the `xavier-os` wrapper or your parameterised values were tested.
