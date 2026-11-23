# R39 — GPUDirect Storage: `nvidia-fs` builds and loads on mainline 6.18.63-xavier3-gpu

Date: 2026-11-23. Board: `xavier-board`, kernel **6.18.63-xavier3-gpu** (OOT NVIDIA R36.5 stack + OE4T `nvidia-p2p`).
Status: **kernel half loads**; the NVMe DMA-ops hook and the cuFile userspace end-to-end read are still open.

## 1. Inputs (pinned)

| Piece | Pin | Where |
|---|---|---|
| `gds-nvidia-fs` | `6a65099b667e1838109952a87dcc6c9414ebf81f` (src `GDS_VERSION 1.20.0`) | `~/xavier-build/gds-port/nvidia-fs` on build-host, tarball sha256 `16133566badafbfd73cc874f34fb2cd223d58bdcf71f08b2a75850aac66ab24c` |
| Tegra nv-p2p | OE4T `nvidia-oot` ccf7646c (in the kernel OOT tree) | `oot-6.18.63-gpu/nvidia-oot`, `include/linux/nv-p2p.h` |
| Kernel | 6.18.63, `PROFILE=gpu`, `CONFIG_BLK_DEV_NVME=y` | `build-6.18.63-gpu` |

The source-level audit (`scripts/llm/xavier_gds/audit_nvfs_abi_contract.sh`) predicted 8 interface gaps; a real build
against the tree reproduces them (all error lines below are from the unpatched source).

## 2. Port (`xavier_os/kernel-mainline/patches/gds/`)

`0001-nvfs-p2p-tegra-shim.patch` replaces `nvfs-p2p.h` with thin wrappers that keep every GDS call site unchanged:

| GDS expects (2024 API) | Tegra nv-p2p (2023) provides | Shaft |
|---|---|---|
| `nvidia_p2p_get_pages_persistent(vaddr, size, **pt, flags)` | `nvidia_p2p_get_pages(vaddr, size, **pt, cb, data)` | call with `NULL, NULL` (no release callback; the caller puts) |
| `nvidia_p2p_put_pages_persistent(vaddr, *pt, flags)` | `nvidia_p2p_put_pages(*pt)` | drop vaddr/flags |
| `nvidia_p2p_dma_map_pages(struct pci_dev *, *pt, **map)` | `(struct device *, *pt, **map, direction)` | `&peer->dev`, `DMA_BIDIRECTIONAL` |
| `nvidia_p2p_dma_unmap_pages(struct pci_dev *, *pt, *map)` | `(*map)` | drop peer/page_table |

`0002-nvfs-tegra-members.patch` fixes the members the mainline/Tegra structures do not have:

- `struct nvidia_p2p_dma_mapping::dma_addresses` → `hw_address` (the Tegra name for the same array).
- `struct page::physical_address` → `page_to_phys(page)` (that field is downstream-only; 4 sites).

Both patches apply to a pristine `6a65099` tree; the ported files are the only source changes.

## 3. Build recipe (build-host, container `xavier-mainline-build:ubuntu24.04`)

The shipped `configure` probes the target headers; it must see a release directory with a `build` symlink:

```sh
mkdir -p /lib/modules/6.18.63-xavier3-gpu
ln -sfn /work/tree/build-6.18.63-gpu /lib/modules/6.18.63-xavier3-gpu/build
ln -sfn /work/tree/linux-6.18.63-gpu /lib/modules/6.18.63-xavier3-gpu/source
cd /w/src && ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- ./configure 6.18.63-xavier3-gpu   # 18 features probed yes
ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- make -j2 -C /lib/modules/6.18.63-xavier3-gpu/build M=/w/src \
  NVIDIA_SRC_DIR=/work/tree/oot-6.18.63-gpu/nvidia-oot/include/linux \
  CONFIG_NVFS_STATS= KCPPFLAGS="-DGDS_VERSION=1.20.0" \
  KBUILD_EXTRA_SYMBOLS=/work/tree/oot-6.18.63-gpu/nvidia-oot/Module.symvers \
  KBUILD_MODPOST_WARN=1 modules
```

- `CONFIG_NVFS_STATS` is **off**: `nvfs-stat.c` uses `page_table->gpu_uuid`, another 2024-only field; the stats file is
  optional. (Enabling it needs a UUID shim.)
- `KBUILD_EXTRA_SYMBOLS` is the OOT tree's `nvidia-oot/Module.symvers` (not the per-module ones).
- The tree must be writable for the probes; the module build itself does not touch it.

Result: `nvidia-fs.ko`, `vermagic 6.18.63-xavier3-gpu`, `depends: nvidia-p2p`, no modpost warnings, signed with the
board key (`Xavier mainline module signing`), sha256 `32400a6a7d68e4da21484052c42e227079cd711acaed3c9eb6ddaf68edbc91a8`.

## 4. Board evidence (2026-11-23, DLA-label boot, GPU stack up)

```
modprobe nvidia-p2p   rc=0
modprobe nvidia-fs    rc=0
dmesg: nvidia_fs: Initializing nvfs driver module
       nvidia_fs: registered correctly with major number 506
       max_peer_devs : 64 and max_pci_depth : 16
/proc/driver/nvidia-fs/: bridges devcount modules peer_affinity peer_distance version
       version: 2.31, devcount: 16
```

Before `nvidia-p2p` was installed (it is not in the shipped compute set) the load failed with `Unknown symbol
nvidia_p2p_get_pages` etc.; installing the signed `nvidia-p2p.ko` under `updates/drivers/nv-p2p/` fixed that.

## 5. What is still missing

1. **NVMe DMA-ops hook.** `nvfs-dma.c` resolves `nvme_v2_register_nvfs_dma_ops` / `..._unregister...` at runtime
   (`module_entry`, v2 selected because `have_blk_map_iter` is yes). Mainline `nvme-core` exports neither, and
   `CONFIG_BLK_DEV_NVME=y` means a kernel patch + rebuild, not an OOT module. This is the actual GDS data path:
   without it `nvfs_blk_register_dma_ops()` finds no provider and cuFile reads fall back or fail.

   The contract the kernel side must implement (`src/nvfs-dma.h`, `struct nvfs_dma_rw_blk_iter_ops`):

   | Kernel exports / calls | When |
   |---|---|
   | `int nvme_v2_register_nvfs_dma_ops(struct nvfs_dma_rw_blk_iter_ops *ops)` | `EXPORT_SYMBOL_GPL`; stores the ops for the nvme-pci DMA path |
   | `void nvme_v2_unregister_nvfs_dma_ops(void)` | `EXPORT_SYMBOL_GPL`; clears them |
   | `ops->nvfs_blk_rq_dma_map_iter_start(req, dma_dev, state, iter, &cookie)` | at the start of `nvme_map_data()` |
   | `ops->nvfs_blk_rq_dma_map_iter_next(req, dma_dev, state, iter)` | per `blk_dma_iter` step |
   | `ops->nvfs_dma_unmap_page(device, cookie, addr, size, dir)` | in the nvme unmap path, per mapped range |
   | `ops->nvfs_is_gpu_page(page)`, `ops->nvfs_gpu_index(page)`, `ops->nvfs_device_priority(dev, gpu_index)` | predicates used while mapping |

   Static feature bits `nvfs_ft_blk_dma_map_iter_start/next` must be set by nvfs; the kernel must only call the
   start/next callbacks when those bits are present. `struct dma_iova_state` and `struct blk_dma_iter` are the 6.18
   blk-mq DMA iterator types (`linux/blk-mq-dma.h`). This is one focused patch to
   `drivers/nvme/host/{core,pci}.c`, then a kernel variant build + a test boot on a non-DEFAULT label.
2. **cuFile userspace.** The 12.2 toolkit has no `libcufile`; the 12.6 staging scripts exist
   (`scripts/llm/stage_cufile_cuda126.sh`). End-to-end = `cuFileDriverOpen` + `cuFileHandleRegister` + aligned
   `cuFileRead` into GPU memory + byte compare, and a negative test showing it fails without the hook.
3. Validation matrix: only the NVMe path is relevant on Xavier (no RDMA/SAN); the other `module_entry` providers
   (nvme-rdma, lustre, beegfs, wekafs) are not installed and are irrelevant here.
