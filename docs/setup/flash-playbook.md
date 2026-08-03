# Flash Playbook — Jetson AGX Xavier → JetPack 5.1.7

> **Goal:** land at JetPack 5.1.7 / L4T r35.6.5 / Ubuntu 20.04 / kernel 5.10
> on a Jetson AGX Xavier. Companion to [`AGENTS.md`](../../AGENTS.md) and
> [`docs/decisions/0001-jetpack-5.1.7-and-llama.cpp.md`](../decisions/0001-jetpack-5.1.7-and-llama.cpp.md).

This document is the **end-to-end procedure** for the BSP re-flash. Every
step references a script under `scripts/flash/` so an agent can drive it.

**Two halves:** the host side (automated) and the physical side (you).

---

## 0. Pre-flight

**Host requirements** (Linux x86_64 with USB-C, USB passthrough to host OS):

- Python 3.x, sudo passwordless, `bzip2`, `xz`, `mkbootimg`, `lsusb`
- `qemu-aarch64-static` — needed by `apply_binaries.sh` for cross-arch installs
- ~30 GB free disk for the BSP tarballs + extracted `Linux_for_Tegra/`
- USB-C cable connecting to the Jetson
- **NOT** under WSL (USB passthrough is unreliable)

Run the check:

```bash
./scripts/flash/preflight_host.sh --strict
```

On Fedora: `sudo dnf install qemu-user-static bzip2 xz python3 usbutils`
On Ubuntu/Debian: `sudo apt-get install qemu-user-static bzip2 xz python3 usbutils`

---

## 1. Download L4T R35.6.5 tarballs

The JetPack SDK 5.1.7 marketing page (`/embedded/jetpack-sdk-517`) does
NOT have direct download links. The actual L4T 35.6.5 download page is at:

**`https://developer.nvidia.com/embedded/jetson-linux-r3565`**

Under **Downloads and Links → Drivers** are two public links (no login
required; verified 2026-08-03):

| File | URL |
|---|---|
| Driver Package (BSP) | `https://developer.nvidia.com/downloads/embedded/l4t/r35_release_v6.5/release/jetson_linux_r35.6.5_aarch64.tbz2` |
| Sample Root Filesystem | `https://developer.nvidia.com/downloads/embedded/l4t/r35_release_v6.5/release/tegra_linux_sample-root-filesystem_r35.6.5_aarch64.tbz2` |

Both 302 → the `developer.download.nvidia.com` CDN. The script saves them
to `~/l4t/Jetson_Linux_R35.6.5_aarch64.tbz2` and
`~/l4t/tegra_linux_sample-root-filesystem_R35.6.5_aarch64.tbz2`.

**Reference SHA-256** (verified 2026-08-03):

```
0341d43c72d4b71f5d56a1bd90cf7631f6d6a00736137e40aa066258afd2fe59  Jetson_Linux_R35.6.5_aarch64.tbz2
f9b10e679d32b6e4747da49d1fc72775fc84aa7d7eeebc05b8ae8a2787fbaf38  tegra_linux_sample-root-filesystem_R35.6.5_aarch64.tbz2
```

```bash
./scripts/flash/get_bsp.sh
# Downloads both files (if missing), verifies SHA-256 against the
# reference values above. Exits non-zero on mismatch.

./scripts/flash/extract_bsp.sh
# Sets up ~/l4t/Linux_for_Tegra/ with the user-space binaries baked in
# and the default 'user' user. Sets APP partition to 64 GiB.
```

---

## 2. **PHYSICAL**: install the NVMe SSD

> **This step is the difference between a comfortable AGX-Xavier-for-LLM and
> a constrained one.** The default JP4.3 install uses the 32 GB eMMC for
> rootfs, which is **too tight** for any of: a Docker layer cache, an LLM
> model, a build tree, and the OS. Adding an NVMe SSD gives you the same
> rootfs on fast storage and a place to keep models.

| Step | Action |
|---|---|
| **2.1** | **Power off** the Jetson. SSH-in: `sudo poweroff`. Or hold the power button for 5 s. |
| **2.2** | Unplug USB-C and HDMI / DisplayPort. |
| **2.3** | Unscrew the 4 screws on the bottom plate of the AGX Xavier dev kit. |
| **2.4** | Locate the **M.2 Key M slot** under the bottom plate (PCIe x4). |
| **2.5** | Insert an **NVMe M.2 2280 SSD** (PCIe, not SATA). Recommended: 512 GB or 1 TB. Faster = better model-load time. |
| **2.6** | Secure the M.2 screw (typically a small Phillips screw, often pre-included with the SSD). |
| **2.7** | Re-attach the bottom plate. |
| **2.8** | Plug USB-C **back into the host** (the same cable that will later carry the flash). |
| **2.9** | Press the power button. The board boots into the existing JP4.3 rootfs on eMMC. Wait for SSH to come back: `ssh user@192.0.2.10`. |

**Verify NVMe visible:**

```bash
ssh user@192.0.2.10 'lsblk -o NAME,SIZE,TYPE,MOUNT,FSTYPE'
# Expect a /dev/nvme0n1 entry, not present before this step.
ssh user@192.0.2.10 'nvme list'
# Should show your drive (model, serial, firmware).
```

If no NVMe is visible, re-seat the M.2 SSD and re-check.

---

## 3. (optional) Wipe the NVMe before flashing

If the SSD is brand-new, you can skip this. If it had data on it:

```bash
ssh user@192.0.2.10 'sudo blkdiscard /dev/nvme0n1'
```

---

## 4. **PHYSICAL**: put the board in USB recovery mode

This is the gate for `l4t_initrd_flash.sh`. Without this, the host doesn't see
the board as a flashable device.

```
1. Power off the board (hold the power button for 5 s — or SSH sudo poweroff).
2. **Hold** the **recovery button** on the AGX Xavier (the small button near
   the recovery pin header). Don't release yet.
3. Press and release the **power button** while still holding recovery.
   The board powers up but does NOT boot the eMMC rootfs.
4. Release the recovery button.
5. Verify the host sees the board:
   lsusb
   → Bus 00x Device 00x: ID 0955:7019 NVIDIA Corp. APX
```

If you don't see `0955:7019`, repeat steps 2-4. The board stays in recovery
mode indefinitely until you power off or send it the right USB command.

---

## 5. Flash to NVMe

Back on the host (this Ansible control machine):

```bash
# Confirm recovery mode is visible
lsusb | grep -E '0955:'
# Bus 002 Device 005: ID 0955:7019 NVIDIA Corp. APX  ← this is what we want

# Flash. NVMe rootfs; kernel + bootloader stay on eMMC.
./scripts/flash/flash_xavier.sh --nvme --showlogs
```

The script invokes:

```bash
sudo ~/l4t/Linux_for_Tegra/tools/kernel_flash/l4t_initrd_flash.sh \
  --external-device nvme0n1p1 \
  -c ~/l4t/Linux_for_Tegra/tools/kernel_flash/flash_l4t_external.xml \
  --external-only \
  --showlogs \
  jetson-agx-xavier-devkit nvme0n1p1
```

**Time:** 20–60 min depending on host speed. Watch the log output.

After flash, the board reboots automatically into the new rootfs.

---

## 5b. Flash to eMMC (fallback — only if NVMe install skipped)

```bash
./scripts/flash/flash_xavier.sh --emmc
```

Rootfs + bootloader both on eMMC. Leaves ~32 GB total which is tight for LLMs
but works. Use this if you couldn't install an NVMe.

---

## 6. Verify the post-flash state

```bash
./scripts/flash/verify_post_flash.sh
# ssh ... uname -r  →  5.10.x-tegra
# /etc/nv_tegra_release  →  R35, REVISION: 6.5
# lsblk  →  /dev/nvme0n1p1 mounted at /
# df -h /  →  ~64 GB free on rootfs
```

The script writes the result to `docs/research/state-snapshots/post-flash-*.txt`.

**If anything fails** the snapshot shows what's wrong. The most common:
- "kernel still 4.9.x" → flash didn't take; check that recovery mode held
  through the flash and the host didn't drop the USB cable.
- "L4T R35, REVISION: 6.5 not found" → same, BSP didn't apply.
- "ssh unreachable" → board is in a different network state. Plug a
  DisplayPort cable or use the serial console header.

---

## 7. Tag the state and run the Ansible stack

```bash
git tag -a state/jp5.1.7-$(date +%Y%m%d) -m "BSP flash to JP5.1.7 complete"

# Apply the Ansible power tuning + LLM stack
source ansible/.venv/bin/activate
ansible-playbook ansible/playbooks/power.yml     # MAXN + jetson_clocks + memory tweaks
ansible-playbook ansible/playbooks/llm.yml       # Docker + dustynv/llama_cpp
```

After this, you should have a board that:
- Boots kernel 5.10 + L4T 35.6.5 + Ubuntu 20.04 rootfs on NVMe
- Has `dustynv/llama_cpp:r35.4.1-cu126` ready to run

---

## Reverting

The flash wrote to NVMe. The eMMC was **not** modified. To revert:

1. Physically remove the NVMe SSD (board will fail to find it; just won't boot).
2. Reboot — falls back to eMMC with the original JetPack 4.3.

Or, restore the AGX to factory JP4.3:

1. `flash.sh jetson-agx-xavier-devkit internal` (re-flash eMMC).

Either way, `docs/research/state-snapshots/post-apt-upgrade-2026-08-03.txt`
captures the state just before the BSP flash.

---

## References

- [JetPack 5.1.7 page](https://developer.nvidia.com/embedded/jetpack-sdk-517)
- [L4T 35.6.5 release notes (PDF)](https://docs.nvidia.com/jetson/archives/r35.6.5/ReleaseNotes/Jetson_Linux_Release_Notes_r35.6.5.pdf)
- [RidgeRun — boot from NVMe](https://developer.ridgerun.com/wiki/index.php/How_to_flash_and_boot_a_Jetson_from_NVMe_SSD)
- [`docs/research/reproducible.md`](../research/reproducible.md) — provisioning options
- [`docs/research/hacks.md`](../research/hacks.md) — community tuning
- [`AGENTS.md`](../../AGENTS.md) §5 cheat-sheet