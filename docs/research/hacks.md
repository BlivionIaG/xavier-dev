# Community Hacks for Jetson Xavier AGX

> Last reviewed: 2026-08-03. Each hack should be applied via a script in `scripts/`
> with an entry in `docs/research/state-snapshots/` before/after.

---

## 1. Memory configuration

Xavier uses **unified memory** — RAM shared between CPU and GPU. The total RAM is fixed by SKU (8/16/32 GB). The default GPU carveout is 8 GB; you cannot grow it by fiddling — only by reducing CPU RAM given to the OS.

### View
```bash
# IO virtual memory map (per-process GPU allocations)
sudo cat /sys/kernel/debug/nvmap/iovmm/maps

# VPR (Video Protected Region) carveout size
sudo cat /sys/kernel/debug/nvmap/iovmm/vpr

# Free what's reclaimable
sudo sysctl -w vm.drop_caches=3
```

### EMC (memory clock) frequency
EMC tops out at **2133 MHz** on Xavier. Locking it gives reproducible LLM inference latency instead of variable throttling.

```bash
echo 2133000000 | sudo tee /sys/kernel/debug/bpmp/debug/clk/emc/max_rate
sudo bash -c 'echo 1 > /sys/kernel/debug/bpmp/debug/clk/emc/mrq_rate_locked'
sudo bash -c 'echo 1 > /sys/kernel/debug/bpmp/debug/clk/emc/state'
echo 2133000000 | sudo tee /sys/kernel/debug/bpmp/debug/clk/emc/rate
```

[Source: RidgeRun — Xavier perf tuning](https://developer.ridgerun.com/wiki/index.php/Xavier/JetPack_5.0.2/Performance_Tuning/Set_Values_Manually).

### GPU frequency
```bash
# Xavier max: 1377 MHz in MAXN
echo 1377000000 | sudo tee /sys/devices/17000000.gv11b/devfreq/17000000.gv11b/max_freq
echo 1377000000 | sudo tee /sys/devices/17000000.gv11b/devfreq/17000000.gv11b/min_freq
```

### Memory carveout via DTB (rare)
If you really need a different VPR size, you must rebuild and flash the device tree. **Do not do this without an ADR and a snapshot.** The relevant carveout block in `tegra194.dts` is `vpr-carveout` (default ~2.6 GB on JP5).

---

## 2. Power modes and clocks

### `nvpmodel`
```
m0 = MAXN  (~30W, 8 CPUs, GPU 1377 MHz)
m1 = 10W   (2 CPUs, GPU 520 MHz)
m2 = 15W   (4 CPUs, GPU 670 MHz)   <-- default desktop mode
m3 = 30W   (8 CPUs, GPU 900 MHz)
m4 = 30W   (6 CPUs, GPU 900 MHz)
m5 = 30W   (4 CPUs, GPU 900 MHz)
m6 = 30W   (2 CPUs, GPU 900 MHz)
m7 = 15W   (2 CPUs, GPU 670 MHz)
```
```bash
sudo nvpmodel -m 0          # MAXN
sudo nvpmodel -q            # query
```

### `jetson_clocks`
```bash
sudo jetson_clocks           # lock to static max
sudo jetson_clocks --show    # query
sudo jetson_clocks --store ~/l4t_dfs.conf
sudo jetson_clocks --restore ~/l4t_dfs.conf
sudo jetson_clocks --fan     # also max fan
```

> **Run jetson_clocks AFTER nvpmodel.** If you change power mode, re-run `jetson_clocks`.

### jetson-stats / `jtop`
```bash
sudo pip3 install -U jetson-stats
jtop
```
Gives a TUI for power mode, fan, clocks, temps, GPU/CPU/EMC/RAM.

### Fan
```bash
# Profiles
sudo nvfancontrol --profile cool
sudo nvfancontrol --profile quiet

# Manual PWM (0–255)
echo 200 | sudo tee /sys/devices/pwm-fan/target_pwm   # near max
echo 0   | sudo tee /sys/devices/pwm-fan/target_pwm   # off (don't do this unless you know what you're doing)

# RPM
cat /sys/class/hwmon/hwmon*/rpm_measured 2>/dev/null

# Edit curve
sudo nano /etc/nvfancontrol.conf
```

### GPU overclocking
**Not supported.** Volta has no user-visible vBIOS for AGX. The "MAXN" mode is already the hardware ceiling. NVIDIA forum answer: *"Overclocking is not supported and would void warranty."*

---

## 3. Storage / rootfs on NVMe

### Why
SD-card boot is slow. Loading a 7B GGUF model from SD on a fresh boot is painful. NVMe boots faster and you get larger rootfs.

### What AGX Xavier supports
- **eMMC** is the internal boot device.
- **Boot order**: SD → USB → NVMe → eMMC → net.
- Bootloader + kernel + initrd **must stay on eMMC** (AGX can't natively chainload from NVMe; Orin can).
- You can move **rootfs** to NVMe and pivot at boot.

### Method A — `jetsonhacks/rootOnNVMe` (easiest)
```bash
git clone https://github.com/jetsonhacks/rootOnNVMe
cd rootOnNVMe
./copy-rootfs-ssd.sh
sudo ./setup-service.sh
sudo reboot
```
After reboot, the rootfs is on NVMe; kernel still on eMMC.

### Method B — `l4t_initrd_flash.sh` (initrd-based flash to NVMe)
```bash
cd Linux_for_Tegra
sudo ./tools/kernel_flash/l4t_initrd_flash.sh \
  --external-device nvme0n1p1 \
  -c tools/kernel_flash/flash_l4t_external.xml \
  -S 8GiB \
  --external-only \
  --showlogs \
  jetson-agx-xavier-devkit \
  nvme0n1p1
```
[Source: RidgeRun — Boot from NVMe](https://developer.ridgerun.com/wiki/index.php/How_to_flash_and_boot_a_Jetson_from_NVMe_SSD).

### Method C — manual rsync + extlinux.conf
```bash
sudo mount /dev/nvme0n1p1 /mnt
sudo rsync -aAXv / --exclude={"/dev/*","/proc/*","/sys/*","/tmp/*","/run/*","/mnt/*","/media/*"} /mnt
# Edit /boot/extlinux/extlinux.conf on eMMC: root=/dev/nvme0n1p1
```
> **Critical:** keep `/boot` and `/lib/modules/` in sync on eMMC after every kernel update.

---

## 4. Swap

### zram (default, in-RAM compressed)
```bash
sudo systemctl disable nvzramconfig
sudo systemctl stop nvzramconfig

# Or re-enable
sudo systemctl enable nvzramconfig
```

**Trade-off:** zram uses ~2–4 GB of RAM for compressed swap. Disabling it frees RAM for the LLM but eliminates emergency swap. For GPU-bound inference this is fine — **GPU/CUDA cannot use swap** (needs physical addressing), so swap only helps user-space processes.

### NVMe-backed swap file (recommended for builds / Docker)
```bash
sudo systemctl disable nvzramconfig

sudo fallocate -l 16G /mnt/16GB.swap
sudo chmod 600 /mnt/16GB.swap
sudo mkswap /mnt/16GB.swap
sudo swapon /mnt/16GB.swap

echo '/mnt/16GB.swap  none  swap  sw  0  0' | sudo tee -a /etc/fstab
```

### swappiness
```bash
echo 'vm.swappiness=10' | sudo tee -a /etc/sysctl.conf
sudo sysctl -p
```
Low swappiness keeps the OS from prematurely pushing memory out to swap.

---

## 5. Containers

### dusty-nv / jetson-containers — the recommended stack
```bash
git clone https://github.com/dusty-nv/jetson-containers
cd jetson-containers
bash install.sh

# Auto-detect L4T version and run a container
jetson-containers run $(autotag l4t-pytorch)
jetson-containers run $(autotag llama_cpp)
```

### Docker daemon: nvidia runtime
```bash
sudo tee /etc/docker/daemon.json > /dev/null <<'EOF'
{
    "runtimes": {
        "nvidia": {
            "path": "nvidia-container-runtime",
            "runtimeArgs": []
        }
    },
    "default-runtime": "nvidia"
}
EOF
sudo systemctl restart docker
docker info | grep 'Default Runtime'
```

### NVIDIA NGC containers
```bash
sudo docker pull nvcr.io/nvidia/l4t-base:r35.4.1
sudo docker run --runtime nvidia -it --rm nvcr.io/nvidia/l4t-base:r35.4.1
```

---

## 6. Build flags for sm_72

### llama.cpp
```bash
cmake -B build \
  -DGGML_CUDA=ON \
  -DCMAKE_CUDA_ARCHITECTURES=72 \
  -DGGML_CUDA_F16=ON \
  -DGGML_CUDA_DMMV_X=64 \
  -DGGML_CPU_ARM_ARCH=armv8-a \
  -DGGML_NATIVE=OFF
cmake --build build --config Release -j $(nproc)
```

### PyTorch from source
```bash
export TORCH_CUDA_ARCH_LIST="7.2"   # Xavier only
# Or for JetPack 5 with all Jetson-class archs:
export TORCH_CUDA_ARCH_LIST="5.3;6.2;7.2"
export USE_CUDA=1 USE_CUDNN=1 USE_NCCL=0 USE_DISTRIBUTED=0
export USE_MKLDNN=0 USE_NNPACK=0 USE_QNNPACK=0
export BUILD_TEST=0 MAX_JOBS=8
```

### PyTorch pre-built wheels (NVIDIA redist)
```bash
export JP_VERSION=51
python3 -m pip install --no-cache \
  https://developer.download.nvidia.com/compute/redist/jp/v${JP_VERSION}/pytorch/torch-2.0.0+nv23.05-cp38-cp38-linux_aarch64.whl
```

---

## 7. Known issues

| Issue | When | Workaround |
|---|---|---|
| WiFi dies after suspend | JP 5.1.4 | Hard reboot. Awaiting NVIDIA PCIe driver fix. |
| Ethernet RX drops | JP 5.0.x | Upgrade to JP 5.1.3+. Or `ethtool -s eth0 wol d`. |
| Ethernet pause storm after soft reboot | JP 5.1.2 | Device tree mismatch. Re-flash DTB. |
| Fan always full speed | Some carrier boards | `nvfancontrol --profile cool`, or check 2-pin vs 4-pin fan. |
| USB-C alt-mode fails | JP 4.6 DTB on JP 5.x | Re-apply JP 5.x USB-C DT patches. |
| llama.cpp slow first load | Almost always | Build with `-DCMAKE_CUDA_ARCHITECTURES=72`. |

[Source: NVIDIA forums — AGX Xavier board](https://forums.developer.nvidia.com/c/jetson/agx-xavier/135).

---

## 8. Quick-reference script

See [`scripts/hacks/jetson-xavier-setup.sh`](../../scripts/hacks/jetson-xavier-setup.sh)
for the canonical first-run optimization script. It:

1. Sets MAXN + `jetson_clocks`.
2. Disables zram.
3. Creates 16 GB NVMe swap if NVMe is present.
4. Sets `vm.swappiness=10`.
5. Locks EMC at 2133 MHz.
6. Reports final state.

---

## 9. References

- [RidgeRun — Xavier perf tuning](https://developer.ridgerun.com/wiki/index.php/Xavier/JetPack_5.0.2/Performance_Tuning/Set_Values_Manually)
- [RidgeRun — NVMe boot](https://developer.ridgerun.com/wiki/index.php/How_to_flash_and_boot_a_Jetson_from_NVMe_SSD)
- [jetsonhacks/rootOnNVMe](https://github.com/jetsonhacks/rootOnNVMe)
- [rbonghi/jetson_stats](https://github.com/rbonghi/jetson_stats)
- [dusty-nv/jetson-containers](https://github.com/dusty-nv/jetson-containers)
- [NVIDIA Forum — L4T 35.6.2 docs](https://docs.nvidia.com/jetson/archives/r35.6.2/)
- [L4T Dev Guide — Clock & Power](https://docs.nvidia.com/jetson/archives/r35.6.2/DeveloperGuide/SD/PlatformPowerAndPerformance/JetsonXavierNxSeriesAndJetsonAgxXavierSeries.html)
- [llama.cpp sm_72 fix (#4006)](https://github.com/ggerganov/llama.cpp/issues/4006)
- [PyTorch for Jetson](https://docs.nvidia.com/deeplearning/frameworks/install-pytorch-jetson-platform/index.html)
