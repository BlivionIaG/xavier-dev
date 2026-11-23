# GPUDirect Storage (GDS) on the Xavier - replayable check

Status: **kernel side built and installed, end-to-end test pending** (2026-11-23).
Background and the reasoning behind the kernel patch: `docs/research/omarchy-port/39-gds-port.md`.

## What has to be true

GDS on Xavier is three pieces, and only the third one is new:

1. `nvidia-p2p` (OOT, in-tree in our mainline build) - exports the peer-to-peer page table API nvfs needs.
2. `nvidia-fs` (nvfs 2.31.5, out-of-tree from the GDS 1.20 tarball) - registers nvme DMA ops.
3. **The kernel hands nvme block requests to nvfs.** Stock 6.18 calls its own
   `nvme_map_data()`/`dma_map_sgtable()` straight into `dma-iommu`; the GDS 1.20 nvfs patches
   (based on 5.10) expect `dma_map_sg_attrs` to be routed through it. That is what
   `xavier-0003-nvme-nvfs-dma-ops.patch` restores.

A cuFile run that returns correct data proves *nothing* on its own: libcufile silently falls back to a
POSIX bounce buffer. The proof is a **kprobe counter on `nvfs_dma_map_sg_attrs`**, because that
function can only be reached if an nvme request carried the w3 dma_map_sg_attrs into nvfs.

## Kernel

```
VARIANT=gds make -C xavier_os/kernel-mainline-gpu ...   # 6.18.63-xavier4-gpu, xavier-0003 applied
```
Installed on the board as the `arch-mainline-L5` extlinux label (test only; DEFAULT stays
`arch-mainline-L4`). Modules: `boot/omarchy/mainline-6.18.63-xavier4-gpu/` and
`/usr/lib/modules/6.18.63-xavier4-gpu`.

## nvfs module (per kernel release, never reused across releases)

```
KREL=6.18.63-xavier4-gpu TAG=6.18.63-gpu-gds ~/xavier-build/nvfs-build.sh
```
Inside the `xavier-mainline-build:ubuntu24.04` container, source `~/xavier-build/gds-port/nvidia-fs/src`
(checkout of the GDS 1.20 userspace tree), `./configure $KREL` then the external-module build against
`tree/build-$TAG` with `NVIDIA_SRC_DIR=tree/oot-$TAG/nvidia-oot/include/linux` and
`KBUILD_EXTRA_SYMBOLS=tree/oot-$TAG/nvidia-oot/Module.symvers`.

`CONFIG_NVFS_STATS=y` does **not** build against this `nvidia-p2p`: `nvfs-stat.c` reads
`nvidia_p2p_page_table_t::gpu_uuid`, which our OOT driver no longer has. Stats stay off; use the kprobe.

The module is signed with the board's mainline key (same `MODULE_SIG_FORCE=y` rules as always).

## Run

```sh
# 1. module
sudo modprobe nvidia_p2p
sudo insmod /usr/lib/modules/6.18.63-xavier4-gpu/updates/drivers/nvidia-fs/nvidia-fs.ko
cat /proc/driver/nvidia-fs/version        # expect: version: 2.31

# 2. counter on the nvme -> nvfs path
sudo sh -c 'echo "p:nvfsmap nvfs_dma_map_sg_attrs" > /sys/kernel/tracing/kprobe_events;
            echo 1 > /sys/kernel/tracing/events/kprobes/nvfsmap/enable;
            echo > /sys/kernel/tracing/trace'

# 3. the probe (4 KiB / 8 MiB O_DIRECT reads into GPU memory, byte-compared)
./cufile_gds_probe /var/tmp/gds-test.bin

# 4. evidence
sudo sh -c 'grep -c nvfs_dma_map_sg_attrs /sys/kernel/tracing/trace;
            echo 0 > /sys/kernel/tracing/events/kprobes/nvfsmap/enable;
            echo "-:nvfsmap" >> /sys/kernel/tracing/kprobe_events'
```

PASS = probe exit 0 **and** a non-zero kprobe count. A PASS with a zero count is a POSIX fallback:
report it as "cuFile works, GDS not native", not as GDS.

## Files

| file | what |
|---|---|
| `cufile_gds_probe.cpp` | the probe; CUDA driver API + cuFile only, no cudart (see its header for the build line) |
| `run_gds_check.sh` | one-command replay: arms the kprobe, runs the probe, byte-compares, exits 3 when the data is right but nvfs never saw the request |
| this README | the replay recipe and the pass/fail rule |
