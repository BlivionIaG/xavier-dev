# OS + JetPack + CUDA Compatibility Matrix — Jetson AGX Xavier

> Last reviewed: 2026-08-03. Citations and links at the bottom.
> Companion files: [`hacks.md`](./hacks.md), [`llm-inference.md`](./llm-inference.md), [`reproducible.md`](./reproducible.md).

---

## TL;DR

| Decision | Choice | Why |
|---|---|---|
| **OS / BSP** | **JetPack 5.1.7 / L4T r35.6.5** | Latest *and* final JetPack for Xavier AGX. JetPack 6 dropped Xavier. |
| **Ubuntu rootfs** | **20.04 LTS** | What JetPack 5 ships with. No official 22.04 rootfs for Xavier. |
| **CUDA** | **11.4.19** (bundled), upgradable to **11.8** | Last stable CUDA on sm_72. 12.x runs but breaks TensorRT 8.x. |
| **TensorRT** | **8.5.2** | Last TensorRT with sm_72 kernels. TRT 10.5 removed Volta. |
| **Kernel** | **5.10** | Stable; ship with JP5.1.7. |

**Current state of our board (`user@192.0.2.10`):** L4T 32.3.1 / JetPack 4.3 (Ubuntu 18.04, kernel 4.9.140-tegra, MODE_15W). See `state-snapshots/initial.txt`. An upgrade to JP5.1.7 is the goal.

---

## 1. JetPack versions for Jetson Xavier AGX (Volta, sm_72)

| JetPack | L4T | CUDA | TensorRT | cuDNN | Python | Ubuntu rootfs | Xavier AGX |
|---|---|---|---|---|---|---|---|
| 4.6.4 | r32.7.4 | 10.2 | 8.x | 8.x | 3.6 | 18.04 | ✅ |
| 5.0.2 | r35.1 | 11.4 | 8.4 | 8.4 | 3.8 | 20.04 | ✅ |
| 5.1 | r35.2.1 | 11.4 | 8.5 | 8.6 | 3.8 | 20.04 | ✅ |
| 5.1.2 | r35.4.1 | 11.4 | 8.6 | 8.6 | 3.8 | 20.04 | ✅ |
| 5.1.3 | r35.5.0 | 11.4 | 8.6 | 8.6 | 3.8 | 20.04 | ✅ |
| 5.1.5 | r35.6.1 | 11.4.19 | 8.5.2 | 8.6.0 | 3.8 | 20.04 | ✅ |
| 5.1.6 | r35.6.3 | 11.4.19 | 8.5.2 | 8.6.0 | 3.8 | 20.04 | ✅ |
| **5.1.7** | **r35.6.5** | **11.4.19** | **8.5.2** | **8.6.0** | **3.8** | **20.04** | ✅ **latest** |
| 6.0+ | r36.x | 12.x | 10.x | 9.x | 3.10 | 22.04 | ❌ **dropped** |

**Cut-off reason.** JetPack 6.x (L4T r36.x) supports **only** Jetson Orin. NVIDIA confirmed on the developer forum: *"No, there's no plan to support AGX Xavier by JetPack 6."* → [forum thread](https://forums.developer.nvidia.com/t/excuse-me-when-will-jetpack-6-be-available-on-agx-xavier/275159).

**JetPack 5 EOL timeline.**
- 5.x enters EOL **Q3 2026** ([NVIDIA forum announcement](https://forums.developer.nvidia.com/t/jetpack-5-upcoming-end-of-life-notice/357725)).
- Jetson AGX Xavier module availability: through **July 2027** ([product lifecycle](https://developer.nvidia.com/embedded/lifecycle)).
- RidgeRun announced extended kernel maintenance (CIP 5.10 → 2031) for sustaining JP5 devices.

---

## 2. Highest Ubuntu LTS on Xavier AGX

| Flashing scenario | Host Ubuntu version |
|---|---|
| JetPack 4.x (L4T r32.x) | Ubuntu **18.04** only |
| JetPack 5.x (L4T r35.x) | Ubuntu **18.04 or 20.04** |
| JetPack 6.x (L4T r36.x) | Ubuntu **20.04 or 22.04** (not used here) |

The Xavier module itself runs **Ubuntu 20.04** rootfs on JetPack 5.x. There is **no official Ubuntu 22.04 rootfs** for Xavier AGX — L4T r36.x's Ubuntu 22.04 rootfs is Orin-only (see [L4T 35.6.5 release notes](https://docs.nvidia.com/jetson/archives/r35.6.5/ReleaseNotes/Jetson_Linux_Release_Notes_r35.6.5.pdf)).

**Community Ubuntu 22.04 on Xavier?** [corupta/jetson-containers-jp5](https://github.com/corupta/jetson-containers-jp5) demonstrates it (CUDA 12.4 + TensorRT 8.6.2 on a hand-rolled Ubuntu 22.04 rootfs), but:

- The NVIDIA apt repos target CUDA 11.x — `apt` dependency hell.
- Vanilla kernel 6.x boots CPU, USB, SATA, **but** GPU/VPU/VPI/display drivers and NVENC are wired to the L4T kernel. You lose most of the value.
- Vulkan crashes against vanilla kernels.
- Official TensorRT 8.x has no aarch64 + CUDA 12 build; community builds only.

**Recommendation:** stay on official Ubuntu 20.04 rootfs. If you need Python 3.10+ for an LLM dependency, run it in a container (Docker) on top of JP5.1.7.

---

## 3. CUDA on sm_72 (Volta) — is 12.x usable?

**Driver level:** CUDA 12.x on Xavier is technically functional — `deviceQuery` and `bandwidthTest` pass. **The driver supports sm_72.** Problems start at the library level.

| CUDA | sm_72 driver | TensorRT 8.x (JP5.1.7 default) | Notes |
|---|---|---|---|
| 11.4.19 | ✅ | ✅ | Bundled, fully supported |
| 11.8 (upgrade) | ✅ | ✅ | [NVIDIA: in-place CUDA upgrade](https://developer.nvidia.com/blog/simplifying-cuda-upgrades-for-nvidia-jetson-users/) |
| 12.2 | ✅ | ❌ | No aarch64 TRT 8.x built for 12.2 |
| 12.4 | ✅ | ⚠️ | TRT 8.6.2 builds but 12.5 header changes break it |
| 12.5 | ✅ | ❌ | TRT 8.6 broken |
| 12.6+ | ⚠️ | ❌ | Driver quirks; no TRT |
| 12.9 | ❌ | ❌ | Samples segfault |

**Bottom line:** `cuda-toolkit-11.8` is the highest safe upgrade path. CUDA 12.x is a research curiosity, not a production target. (See [corupta/jetson-containers-jp5](https://github.com/corupta/jetson-containers-jp5) for the receipts.)

### Compute-capability 7.2 in TensorRT (the real cliff)

| TensorRT | sm_72 status |
|---|---|
| 8.5.x (bundled in JP5.1.7) | ✅ full support |
| 10.0 | ⚠️ **deprecated** — Volta to be removed in 10.5 |
| 10.5 | ❌ **removed** — Volta support entirely gone ([release notes](https://docs.nvidia.com/deeplearning/tensorrt/10.16.1/getting-started/release-notes-10/10.5.0.html)) |

> **Note on terminology:** Xavier's compute capability is **7.2** (sm_72), classified under NVIDIA's "Volta" family. The TRT 10.0 deprecation notice says *"GPUs with compute capability 7.0"* — Xavier falls under that heading.

**For LLM inference the practical conclusion:** keep TensorRT 8.5.2 (the JetPack 5.1.7 default). If you need newer TensorRT features, you have to leave Xavier AGX behind.

---

## 4. Component versions in JetPack 5.1.7 (L4T r35.6.5)

| Component | Version |
|---|---|
| CUDA | 11.4.19 (upgradable to 11.8) |
| cuDNN | 8.6.0 |
| cuBLAS | bundled with CUDA 11.4 |
| TensorRT | 8.5.2 |
| VPI | 2.4 |
| OpenCV | 4.5.4 |
| Vulkan | 1.3 |
| Linux kernel | 5.10 |
| Bootloader | UEFI (replaces CBoot from JP4) |
| TEE | OP-TEE |
| Nsight Systems | 2022.5 |
| Nsight Graphics | 2022.6 |
| Nsight Compute | 2022.2 |

---

## 5. Boot chain & secure boot on Xavier AGX (JetPack 5.x)

| Layer | Technology |
|---|---|
| BootROM | On-die root-of-trust |
| Bootloader | UEFI |
| Trusted OS | OP-TEE |
| Kernel | Linux 5.10 |
| Rootfs | Ubuntu 20.04 |

**Secure Boot options**
- PKC (RSA-2K / RSA-3K) + optional SBK encryption.
- KEK0/KEK1/KEK2 fuse storage for EKB Root Key (KEK2 = 128-bit).
- UEFI payload encryption via `--uefi-enc` (`ROOTFS_ENC=1`).
- Fuses are burned via `odmfuse.sh` — **irreversible**.
- After fusing, OS upgrades that change the boot chain (e.g. JP4 → JP5) need re-fusing or the device bricks.

[Secure Boot Guide (L4T r35.6)](https://docs.nvidia.com/jetson/archives/r35.6.0/DeveloperGuide/SD/Security/SecureBoot.html) · [OP-TEE Guide (L4T r35.5)](https://docs.nvidia.com/jetson/archives/r35.5.0/DeveloperGuide/SD/Security/OpTee.html).

---

## 6. Authoritative references

| Resource | URL |
|---|---|
| NVIDIA JetPack Archive | https://developer.nvidia.com/embedded/jetpack-archive |
| NVIDIA Jetson Linux Archive | https://developer.nvidia.com/embedded/jetson-linux-archive |
| NVIDIA Jetson Product Lifecycle | https://developer.nvidia.com/embedded/lifecycle |
| JetPack 5.1.7 page | https://developer.nvidia.com/embedded/jetpack-sdk-517 |
| L4T 35.6.5 Release Notes (PDF) | https://docs.nvidia.com/jetson/archives/r35.6.5/ReleaseNotes/Jetson_Linux_Release_Notes_r35.6.5.pdf |
| TensorRT Support Matrix | https://docs.nvidia.com/deeplearning/tensorrt/latest/getting-started/support-matrix.html |
| TensorRT 10.5 Volta removal | https://docs.nvidia.com/deeplearning/tensorrt/10.16.1/getting-started/release-notes-10/10.5.0.html |
| JetPack 5 EOL forum | https://forums.developer.nvidia.com/t/jetpack-5-upcoming-end-of-life-notice/357725 |
| "No JetPack 6 for Xavier" confirmation | https://forums.developer.nvidia.com/t/excuse-me-when-will-jetpack-6-be-available-on-agx-xavier/275159 |
| ProventusNova JetPack version table | https://proventusnova.com/blog/jetpack-versions-l4t-compatibility-table/ |
| RidgeRun Xavier perf tuning | https://developer.ridgerun.com/wiki/index.php/Xavier/JetPack_5.0.2/Performance_Tuning/Set_Values_Manually |
| dusty-nv/jetson-containers | https://github.com/dusty-nv/jetson-containers |
