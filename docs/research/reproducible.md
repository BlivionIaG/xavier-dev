# Reproducible Provisioning — Jetson Xavier AGX

> Last reviewed: 2026-08-03. The canonical procedure lives in
> [`docs/setup/reproducible.md`](../setup/reproducible.md). This file is the
> options matrix and decision rationale.

---

## TL;DR — our recommended path

**`flash.sh` for L4T R35.6.5 (JetPack 5.1.7) + `dustynv/jetson-containers` for the LLM stack + a single bootstrap script.**

Score: reproducibility 4.5/5, effort 2–4h, works on x86_64 Ubuntu 20.04 host.

| Layer | Tool | Why |
|---|---|---|
| BSP flash | `l4t_initrd_flash.sh` (L4T R35.6.5) | Scriptable, pinned version, rootfs onto NVMe |
| LLM stack | `dustynv/llama_cpp:r35.4.1` container | Highest reproducibility for inference; sm_72 supported |
| Power / clocks | `scripts/post-install/bootstrap_llm.sh` | Idempotent, declarative, one place to change |
| Models | `ollama` style `~/.ollama` + `Modelfile` | Declarative, git-diffable |

---

## Options matrix

| # | Approach | Xavier AGX | Latest version / URL | Effort | Reproducibility |
|---|---|---|---|---|---|
| 1 | NVIDIA SDK Manager | ✅ | 1.9.x — https://developer.nvidia.com/nvidia-sdk-manager | 1–2h | 3/5 |
| 2 | `flash.sh` / L4T BSP | ✅ | L4T R35.6.5 — https://developer.nvidia.com/linux-tegra | 3–5h | 4/5 |
| 3 | L4T container images (nvcr.io) | ✅ | `nvcr.io/nvidia/l4t-base:r35.4.1` | 0.5h | 5/5 (for app layer) |
| 4a | NixOS-jetson (anduril/jetpack-nixos) | ✅ (JP5 only) | https://github.com/anduril/jetpack-nixos | 4–8h | 5/5 |
| 4b | Ansible (jetson-containers / cloud-native-stack) | ✅ | https://github.com/dusty-nv/jetson-containers | 2–4h | 3/5 |
| 4c | balena-jetson-orin | ❌ (Orin only) | https://github.com/balena-os/balena-jetson-orin | N/A | N/A |
| 5 | Packer / image bake | ⚠️ (hacky on AGX) | `Linux_for_Tegra/tools/jetson-disk-image-creator.sh` | 3–6h | 4/5 |
| 6 | Nix GitOps (post-flash) | ✅ | nixpkgs + jetpack-nixos overlay | 2–4h | 4/5 |
| 7 | Bootstrap shell scripts | ✅ | `scripts/post-install/` | 1–2h | 3/5 |

---

## 1. NVIDIA SDK Manager

**What it is:** GUI/CLI on a Linux host that pulls L4T and JetPack components and flashes the Jetson over USB recovery mode.

**Version:** 1.9.x (as of 2026). [docs](https://docs.nvidia.com/sdk-manager/).

**Pros.** Official, broad coverage, pins versions via major.minor.

**Cons.** GUI-first; "pinning" is fuzzy; USB-C cable flakiness. Recovery-mode USB needed for first flash.

**Verdict:** fine for a one-off setup, not great for repeatability.

```bash
sdkmanager --cli --action install --login-type devzone \
  --product Jetson --version 5.1.7 \
  --target JETSON_AGX_XAVIER_TARGETS --flash --license accept
```

---

## 2. `flash.sh` / L4T BSP — **recommended for BSP**

**What it is:** Download L4T tarballs, apply NVIDIA binaries, flash via USB. Scriptable, fully under your control.

**Latest for Xavier:** L4T **R35.6.5** (JetPack 5.1.7).

**Pros.** Fully scriptable; exact version pinning via tarball URLs; `apply_binaries.sh` lets you customize the rootfs before flash.

**Cons.** Manual host setup first; qemu-user-static for cross-arch installs.

**Canonical procedure:**
```bash
# Host side (Ubuntu 20.04 x86_64)
tar xpf Jetson_Linux_R35.6.5_aarch64.tbz2
sudo tar xpf tegra_linux_sample-root-filesystem_r35.6.5_aarch64.tbz2 \
  -C Linux_for_Tegra/rootfs/

cd Linux_for_Tegra
sudo ./apply_binaries.sh
sudo ./tools/l4t_create_default_user.sh -u user -p <pass>

# Board in recovery mode (USB-C, recovery button held)
sudo ./flash.sh jetson-agx-xavier-devkit internal
# Or to NVMe:
sudo ./tools/kernel_flash/l4t_initrd_flash.sh \
  --external-device nvme0n1p1 \
  -c tools/kernel_flash/flash_l4t_external.xml \
  -S 8GiB --external-only --showlogs \
  jetson-agx-xavier-devkit nvme0n1p1
```

**Reproducibility score 4/5.** Versions are pinned in URLs; rootfs is pre-flash-customizable. The only reproducibility gap is drift between flash generations (apt-installed packages).

---

## 3. NVIDIA L4T container images (nvcr.io/nvidia/l4t-*)

**What it is:** NVIDIA's pre-built L4T container images. `l4t-base`, `l4t-jetpack`, `l4t-ml`, `l4t-pytorch`.

**Pros.** Highest reproducibility for the inference stack; SHA-tagged images; GPU passthrough.

**Cons.** Still need a flashed host OS. AGX Xavier needs JP5; some images are JP6-only.

**Use this on top of `flash.sh`.** Don't pick it as a substitute for flashing.

---

## 4a. NixOS-jetson (anduril/jetpack-nixos)

**What it is:** NixOS modules packaging JetPack components; CUDA libraries correctly configured for `sm_72`.

**Status:** JetPack 5 supported for Xavier AGX; **JP6 not supported (Xavier dropped)**.

**Pros.** Content-addressed Nix closures (5/5 reproducibility). Cross-platform flakes.

**Cons.** Steep learning curve. Adds 4–8h first time. JP5-only.

**Use when:** you want hermetic, fully-reproducible builds for the entire OS AND you're already a Nix shop.

[anduril/jetpack-nixos #427](https://github.com/anduril/jetpack-nixos/issues/427) is a known issue: CUDA package selection complexity.

---

## 4b. Ansible (dusty-nv, NVIDIA cloud-native-stack)

**What it is:** Ansible playbooks for post-flash setup.

**Pros.** Familiar inventory/playbook model. `jetson-containers` automates Docker runtime.

**Cons.** Plays mostly target JP5.x. Post-flash only. Quality varies by playbook.

**Use when:** you have multiple Jetsons to manage.

---

## 4c. balena-jetson — **not an option for Xavier AGX**

`balena-os/balena-jetson-orin` is Orin-only. **Xavier AGX is not in the supported list.**

---

## 5. Packer / image bake

**What it is:** NVIDIA's `jetson-disk-image-creator.sh` ships with L4T BSP. Forks target more boards.

**Issue on AGX Xavier:** the AGX boots from eMMC, not SD. Image-bake workflows assume SD-card boot. AGX has eMMC so "bake once, deploy many" is less natural — instead, you clone the eMMC image after first flash.

**Use when:** you need to ship the same image to many Xavier AGX units.

---

## 6. Nix GitOps (post-flash)

**What it is:** After flashing with `flash.sh`, manage the LLM stack via Nix home-manager or GitOps.

**aarch64 + CUDA caveats.** PyTorch has `+nv` wheels for JP5/JP6; that's the easy path. CUDA library paths and `LD_LIBRARY_PATH` need explicit setting — use `jetpack-nixos` overlay, not raw nixpkgs.

**Is this worth it?** Only if you're already running Nix on your dev machines. For one Jetson, the bootstrap script is simpler.

---

## 7. Bootstrap shell scripts — **recommended for app layer**

**What it is:** A single idempotent shell script that handles post-flash: power mode, jetson_clocks, Docker, NVMe swap, container pull.

**Pros.** Universal, grep-able, easy to version in git.

**Cons.** Doesn't get you hermetic builds, just idempotent configuration.

**Our choice:** `scripts/post-install/bootstrap_llm.sh`.

---

## Final decision matrix for LLM inference on Xavier AGX

| Constraint | Required |
|---|---|
| sm_72 support | Must (Volta) |
| Reproducibility | ≥ 4/5 |
| JetPack 5.x only | Yes (JP6 dropped Xavier) |
| Ubuntu 20.04 rootfs | Yes (no official 22.04) |
| Native SASS, no JIT | Yes (sm_72 JIT is slow) |
| Heremtic / content-addressed | Nice-to-have, not required |

**Best fit:** `flash.sh` for L4T R35.6.5 → dusty-nv container for llama.cpp → bootstrap script for power mode + clocks + swap.

If we ever need hermetic builds, layer `jetpack-nixos` on top.

---

## References

- [NVIDIA SDK Manager docs](https://docs.nvidia.com/sdk-manager/)
- [NVIDIA JetPack Archive](https://developer.nvidia.com/embedded/jetpack-archive)
- [Aquila: in-place CUDA upgrade on Jetson](https://developer.nvidia.com/blog/simplifying-cuda-upgrades-for-nvidia-jetson-users/)
- [anduril/jetpack-nixos](https://github.com/anduril/jetpack-nixos)
- [NVIDIA cloud-native-stack](https://github.com/NVIDIA/cloud-native-stack)
- [dusty-nv/jetson-containers](https://github.com/dusty-nv/jetson-containers)
- [nenekodev/jetson-image](https://github.com/nenekodev/jetson-image)
- [RidgeRun — NVMe boot](https://developer.ridgerun.com/wiki/index.php/How_to_flash_and_boot_a_Jetson_from_NVMe_SSD)
