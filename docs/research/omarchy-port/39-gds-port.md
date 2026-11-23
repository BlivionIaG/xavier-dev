# R39 — GPUDirect Storage: `nvidia-fs` builds and loads on mainline 6.18.63-xavier3-gpu

Date: 2026-11-23. Board: `xavier-board`, kernel **6.18.63-xavier3-gpu** (OOT NVIDIA R36.5 stack + OE4T `nvidia-p2p`).
Status: **kernel half loads** and the NVMe DMA-ops hook is implemented as a gds-variant kernel patch (§5.2); the board
build/boot and the cuFile end-to-end read are pending.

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

   **5.1 Why this is not implemented from the callback contract alone (2026-11-23).** Writing the hook by hand from
   `nvfs-dma.c` and the 6.18 `nvme_map_data()` path is not a safe mechanical port; three invariants the NVMe driver
   relies on are not guaranteed by the nvidia-fs iterator:

   - *Segment alignment.* `nvme_pci_setup_data_prp()` splits the first segment at the PRP1 page offset, then consumes
     whole NVMe pages and `WARN_ON_ONCE`s (`bad_sgl`, `BLK_STS_IOERR`) when a segment is shorter than the page still
     being filled. The block iterator's segments satisfy this because it maps page-aligned ranges; `nvfs_map_next_gpu_segment()`
     instead truncates a bvec at the first physical discontinuity and coalesces by physical contiguity
     (`nvfs_check_bvec_contiguity`, `nvfs_coalesce_gpu_pages`), so it can hand the driver a non-page-aligned segment
     in the middle of a transfer.
   - *Segment count.* `nvme_pci_setup_data_sgl()` bounds its loop by `blk_rq_nr_phys_segments(req)`; nvfs can emit
     more segments than there are physical segments (one per contiguous run). The PRP path has no such bound but
     inherits the alignment problem above.
   - *Mixed requests.* `nvfs_blk_rq_dma_map_iter_start()` returns 0 for "CPU page detected" and maps nothing, and
     `..._iter_next()` returns 0 both for "no more segments" and for a CPU page, without a way to continue in the block
     iterator. Only requests whose every page satisfies `nvfs_is_gpu_page()` can be routed through nvfs; a partially
     GPU request must be refused before mapping, not interleaved.

   A wrong hook here corrupts memory for any O_DIRECT read or write the driver routes through nvfs, and the failure
   would appear as filesystem corruption, not as a GDS error. The correct source for this patch is NVIDIA's own per-kernel
   NVMe integration patch, which the `nvidia-fs` repository does not ship (the source tree has no kernel patch
   directory) and which no CUDA 12.6 package we have staged contains. The v1 `struct nvfs_dma_rw_ops` interface does not
   help: it intercepts `dma_map_sg_attrs()`, and the 6.18 NVMe driver no longer maps through a scatterlist.

   Until that patch (or an equivalent reviewed implementation) exists, the GDS data path stays unimplemented; the
   kernel-half module build, signature and load are verified and are the reusable part.

   **Superseded the same day by §5.2**: the hook is implemented from the contract plus the nvfs source, with the three
   invariants above closed structurally rather than assumed.

   **5.2 The hook as implemented (2026-11-23).** `patches/linux/6.18/xavier-0003-nvme-nvfs-dma-ops.patch`, applied by
   the new `series.gpu-gds` variant (`VARIANT=gds`, `XAVIER_LOCALVERSION=-xavier4`), so the xavier3 series and its
   pinned artifacts are untouched:

   - `drivers/nvme/host/nvfs-dma.h` mirrors `struct nvfs_dma_rw_blk_iter_ops` field for field (the table is passed as a
     pointer; the tag is identical on purpose).
   - `nvme-pci` exports `nvme_v2_register_nvfs_dma_ops()` / `nvme_v2_unregister_nvfs_dma_ops()` with
     `EXPORT_SYMBOL_GPL` — `__symbol_get()` rejects non-GPL exports, and nvfs resolves this symbol from vmlinux when
     `CONFIG_BLK_DEV_NVME=y`. Registration validates the feature bits (`0x6C`: is_gpu_page, device_priority,
     iter_start, iter_next) and the callbacks; the data path is behind a static key that is off until nvfs registers.
   - Registration is **per `/dev/nvidia-fs` open** (`nvfs-open` → `nvfs_blk_register_dma_ops()`), so each request stores
     the ops table it mapped with and unmaps through that pointer.
   - Preflight: a request is routed through nvfs only if *every* bio_vec page satisfies `nvfs_is_gpu_page()` and the SGL
     path is not forced. This closes the mixed-request hazard (nvfs itself checks no per-page mgroup and cannot signal
     "CPU page midway": `_next()` returns 0 for both "done" and "not mine").
   - Mapping: `iter_start` once, then `iter_next` from `nvme_pci_prp_iter_next`. PRP only — a segment of the block
     iterator is consumed page by page, and because nvfs truncates contiguity at page granularity every PRP after the
     first is controller-page aligned; the "segment count" concern does not arise because the SGL builder is never
     used for these requests. Unaligned (non-4 KiB) I/O that would produce a short non-final segment fails the I/O in
     `nvme_pci_setup_data_prp` (`bad_sgl`) instead of corrupting.
   - Errors: nvfs collapses negative returns to 0 and reports them in `iter->status`; the hook fails the request when
     the status is not `BLK_STS_OK`.
   - Unmap: exactly one `nvfs_dma_unmap_page(dev, cookie, 0, 0, dir)` per emitted segment (it is a refcount put; the
     cookie comes from `_start`), then the PRP descriptors are freed; `nvfs` mappings are excluded from the
     `dma_vecs` bookkeeping.
   - `NVME_F_BLOCKING` on `nvme_pci_ctrl_ops`: nvfs' first-touch path takes `GFP_KERNEL`, `wait_event()` and
     `nvidia_p2p_dma_map_pages()` and WARNs in atomic context, so blk-mq must dispatch `queue_rq` in sleepable context.
     This is a property of the gds variant kernel only.

   Accepted limits: one GPU allocation (mgroup) per request — true for a single cuFile I/O into one registered buffer,
   not verified by nvfs; payload ≤ 127×64 KiB (nvfs' own check); nvfs' v2 unmap does not decrement its `dma_ref`
   (upstream counter leak, not a lifetime bug); a request mapped by nvfs whose completion never runs leaves its blocks
   in `NVFS_IO_DMA_START`, which nvfs' next `nvfs_mgroup_fill_mpage()` rejects. Verified so far: the patch compiles into
   `pci.o` with both exports and the 6.18 iterator API. The board build/boot/cuFile verification is recorded in a later
   section of this report once it has run.

2. **cuFile userspace.** The 12.2 toolkit has no `libcufile`; the 12.6 staging scripts exist
   (`scripts/llm/stage_cufile_cuda126.sh`). End-to-end = `cuFileDriverOpen` + `cuFileHandleRegister` + aligned
   `cuFileRead` into GPU memory + byte compare, and a negative test showing it fails without the hook.
3. Validation matrix: only the NVMe path is relevant on Xavier (no RDMA/SAN); the other `module_entry` providers
   (nvme-rdma, lustre, beegfs, wekafs) are not installed and are irrelevant here.
