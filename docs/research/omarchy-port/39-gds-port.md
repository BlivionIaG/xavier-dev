# R39 — GPUDirect Storage: the nvfs kernel half builds, boots and loads; the 64 KiB page contract blocks the data path

Date: 2026-11-23. Board: `xavier-board`, kernel **6.18.63-xavier3-gpu** (L4) and **6.18.63-xavier4-gpu** (L5 test;
OOT NVIDIA R36.5 stack + OE4T `nvidia-p2p` + the gds kernel variant).
Status: **kernel half done and verified on the board** — the gds variant kernel (§5.2) boots as L5, `nvidia_p2p` and
`nvidia-fs` 2.31.5 load and `/proc/driver/nvidia-fs/version` reads 2.31. cuFile does **not** reach the data path: nvfs
1.20 (arm64 build) requires a 64 KiB host page and Oopses on its 4 KiB rejection path (§6). Two defects, one page-size
gate. Nothing is claimed about GDS throughput.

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

### 3.1 Rebuilding for another KREL (the gds variant)

Everything in the recipe is parameterised by the kernel release and the *tree tag* of the build (`$KREL` and
`container-build.sh`'s `TAG`). For the gds variant (`VARIANT=gds`, `XAVIER_LOCALVERSION=-xavier4`) the tag is
`6.18.63-gpu-gds` and the release `6.18.63-xavier4-gpu`, so the same container run becomes:

```sh
# inside xavier-mainline-build:ubuntu24.04, with $WORK (work3) mounted at /work and the source at /w/src
KREL=6.18.63-xavier4-gpu; TAG=6.18.63-gpu-gds
mkdir -p /lib/modules/$KREL
ln -sfn /work/tree/build-$TAG /lib/modules/$KREL/build
ln -sfn /work/tree/linux-$TAG /lib/modules/$KREL/source
cd /w/src && ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- ./configure $KREL
ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- make -j3 -C /lib/modules/$KREL/build M=/w/src \
  NVIDIA_SRC_DIR=/work/tree/oot-$TAG/nvidia-oot/include/linux \
  CONFIG_NVFS_STATS= KCPPFLAGS="-DGDS_VERSION=1.20.0" \
  KBUILD_EXTRA_SYMBOLS=/work/tree/oot-$TAG/nvidia-oot/Module.symvers \
  KBUILD_MODPOST_WARN=1 modules
```

`oot-$TAG/nvidia-oot/Module.symvers` only exists after that variant's `oot` step, and the module must be rebuilt for
every kernel release: `MODULE_SIG_FORCE=y` plus vermagic makes an `-xavier3` `nvidia-fs.ko` unusable on `-xavier4`.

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

## 6. Board run 2026-11-23 (L5 = `6.18.63-xavier4-gpu`)

### 6.1 Boot, stage, module load — all PASS

- Kernel built with `VARIANT=gds` (`XAVIER_LOCALVERSION=-xavier4`): Image `9afad953…`, DTB `5d730ef7…` (byte-identical
  to xavier1/2/3), module tarballs `xavier-mainline-gpu-{boot,modules,oot-modules-display,oot-modules-all}-6.18.63-xavier4-gpu.tar.zst`.
- extlinux: `apply_extlinux_label.sh add --target mainline-l5 --krel 6.18.63-xavier4-gpu --extra-args video=HDMI-A-1:e`;
  the block is the 8th label (serial key **7**) and its cmdline is identical to L4's. `DEFAULT` stayed
  `arch-mainline-L4`; the board was rebooted back to L4 after the run (clean, 0 failed units).
- Boot: menu digit sent from build-host serial, ssh up 50 s after the reboot, `uname -r` = `6.18.63-xavier4-gpu`,
  `xavier-gpu-load` active, `/dev/dri/card0` + `renderD128` present.
- `stage_mainline_e4.sh` staged the display OOT set (980 module files, merged `modules.dep` `c93138f…`); `nvidia-p2p.ko`
  (from the all-OOT tarball, sha256 `709702fc…`) and `nvidia-fs.ko` were installed by hand under
  `updates/drivers/nv-p2p/` and `updates/gds/` (the shipped compute set has neither). `nvidia-fs` was rebuilt for this
  release: 2.31.5, vermagic `6.18.63-xavier4-gpu`, `signer: Xavier mainline module signing`, sha256 `808c0361…`
  — the module Makefile does not sign, `scripts/sign-file sha512 /keys/xavier-module-signing.pem …` is a required step.
- `modprobe nvidia_p2p; modprobe nvidia_fs` → rc 0, `/proc/driver/nvidia-fs/version` = `2.31`.

### 6.2 Defect 1: nvfs 1.20 wants 64 KiB host pages, the kernel has 4 KiB (blocker)

```
[   46.157878] nvidia-fs:nvfs_pin_gpu_pages:1304 nvidia_p2p_get_pages_persistent assumption of 64KB pages failed size_id=0
```

`nvfs-core.c:1290` rejects every page table whose `page_size != NVIDIA_P2P_PAGE_SIZE_64KB`; `nvfs-core.h:241` fixes
`GPU_PAGE_SHIFT 16` (and the code has `PAGE_SIZE < GPU_PAGE_SIZE` / `==` branches, i.e. it is written for a 64 KiB
host). Our kernel reports `user pgtable: 4k pages` and the OE4T `nvidia-p2p` always sets
`NVIDIA_P2P_PAGE_SIZE_4KB` (`nvidia-p2p.c:160`). The pin is refused before any I/O: the kprobe on
`nvfs_dma_map_sg_attrs` counted **0** hits, so the §5.2 NVMe hook was never exercised in this run.

### 6.3 Defect 2: NULL `free_callback` turns that rejection into a kernel Oops

```
[   46.158204] Unable to handle kernel NULL pointer dereference at virtual address 0000000000000000
[   46.254261] pc : 0x0   lr : nvidia_p2p_mn_release+0x1c/0x38 [nvidia_p2p]
[   46.338628] Call trace:
[   46.343152]  mmu_notifier_unregister+0x5c/0x130
[   46.347702]  nvidia_p2p_put_pages+0x1c/0x4c [nvidia_p2p]
[   46.353215]  nvfs_unpin_gpu_pages+0xc0/0x17c [nvidia_fs]
[   46.358558]  nvfs_ioctl+0xc04/0xdb4 [nvidia_fs]
```

nvfs passes a NULL callback, `mmu_notifier_unregister()` always invokes `.release`, and
`nvidia_p2p_mn_release()` dereferences the pointer. The unregister also leaves the notifier on the dying mm, so the
process exit faults again (`__mmu_notifier_release` ← `exit_mmap` ← `nvmap_release`) and the kernel ends with
`Fixing recursive fault but reboot is needed!`. `0407-nv-p2p-guard-a-null-free-callback.patch` guards both call sites
(dry-run applies cleanly to the pinned OOT tree; the module loaded for this run was built before the patch).

### 6.4 Why the page size is structural, and the chosen design

The contract is not cosmetic. In NVIDIA's own implementation
(`open-gpu-kernel-modules/kernel-open/nvidia/nv-p2p.c`), `page_table->page_size` is an index into
`{4 KiB, 64 KiB, 128 KiB}` — the **P2P/GPU page** size, not the host page size — and
`nvidia_p2p_get_pages_persistent(vaddr, len, &page_table, flags)` fills one entry per GPU page. nvfs
then maps each entry for `page_size` bytes at `page_to_phys(pages[i])`. On Tegra (GPU memory = system
DRAM) that means **one 64 KiB GPU page must be one physically contiguous OS page**, which is true by
construction only with 64 KiB host pages. With 4 KiB pages it would hold only if the allocator happens
to hand out 64 KiB-contiguous runs — an assumption that corrupts data when it fails, not one that fails
loudly. So:

- **Patching nvfs for 4 KiB is rejected as the primary design**: it would mean either mapping 16
  independent 4 KiB pages as one 64 KiB descriptor (unsafe) or re-architecting nvfs' GPU-page addressing
  and chunking (large, unverifiable without NVIDIA's spec).
- **The page size stays a system property and is decided by measurement**, not preference: build the
  gds variant with `CONFIG_ARM64_64K_PAGES=y` (`VARIANT=gds64k`, KREL `6.18.63-xavier4k-gpu`, fragment
  `fragments/variant-gds64k.config`; variant fragments are now picked up by `container-build.sh`), boot it
  as L5, prove the GDS path with the probe + kprobe, and run the same measurements as the 4 KiB L4
  baseline (tier-1 validation, CUDA extended, llama-bench, Hyprland screenshot). At parity, one 64 KiB
  kernel can carry everything; with a real regression, GDS ships as an opt-in 64 KiB profile and
  `arch-mainline-L4` stays the default.
- The nv-p2p NULL-callback guard (`0407`) is required either way: the first pin of any failing GDS open
  Oopses without it.

Status at the time of writing: the 64 KiB variant is being built; no 64 KiB boot, no GDS data path and no
page-size cost measurements exist yet. Nothing here claims GDS works.

Either way the next step is the same shape as this one: build, install on L5, boot with the serial key, run
`/var/tmp/gds/cufile_gds_probe` with the `nvfs_dma_map_sg_attrs` kprobe armed, count hits, byte-compare.

### 6.5 Replay files

- probe: `xavier_os/validate/gds/cufile_gds_probe.cpp` + `README.md` (build line, kprobe recipe, pass/fail rule).
- evidence: `docs/research/omarchy-port/39-evidence/gds-l5-crash-dmesg-20261123.log`
  (988 lines, sha256 `134efa4f482b759ddde3df48bbe6fa877ec875afcfbc0a20a847210615f8cf3a`).

### 6.6 64 KiB preparation, verified before the first boot

Everything below was checked without a 64 KiB boot; none of it is evidence that GDS works.

| Item | Check | Result |
|---|---|---|
| Variant config | `VARIANT=gds64k CONFIG_ONLY=1 build.sh config`, gate `check-config.sh` | 501 symbols, all landed; `CONFIG_ARM64_64K_PAGES=y`, `CONFIG_LOCALVERSION="-xavier4k-gpu"` |
| Pin removal is inert | re-resolved the 4 KiB `VARIANT=gds` with the same `00-boot.config` | `CONFIG_ARM64_4K_PAGES=y`, same 498-symbol gate — the base fragment no longer pins a page size, it only asks for it, so a variant can override it without failing the gate |
| `0407` in the live build | `patches/oot/series` in the build tree synced before the OOT phase | the OOT modules for `-xavier4k` carry the guard; without it a failed pin still Oopses in `nv_p2p_put_pages` |
| nvfs page-size assumptions | `grep` of the nvfs sources for `PAGE_SIZE`/`PAGE_SHIFT` constants | none; the only use is the contiguity predicate `prev_phys + PAGE_SIZE == curr_phys` (`nvfs-dma.c:341`), i.e. nvfs already reasons in host pages |
| L5 label swap | `apply_extlinux_label.sh add --target mainline-l5 --krel 6.18.63-xavier4k-gpu --kdir /boot/omarchy/mainline-6.18.63-xavier4k-gpu --extra-args 'video=HDMI-A-1:e' --extlinux <copy of the board file> --dry-run` | diff touches exactly `MENU LABEL`, `LINUX`, `FDT` of the L5 block; `APPEND` byte-identical; `DEFAULT arch-mainline-L4` and all other labels untouched; L5 stays menu digit 7 |
| Staging path | `stage_mainline_e4.sh --build xavier4k` | new explicit build entry (`6.18.63-xavier4k-gpu`, `/boot/omarchy/mainline-6.18.63-xavier4k-gpu`, modules dir `/usr/lib/modules/6.18.63-xavier4k-gpu`); `xavier4` added too because it had only ever been staged through `KREL`/`KDIR_REL` environment overrides |

One-command replay once the kernel is installed: `xavier_os/validate/gds/run_gds_check.sh --expect-krel
6.18.63-xavier4k-gpu` — it arms the `nvfs_dma_map_sg_attrs` kprobe, runs the probe, and exits 3 (not 0)
when the copy is correct but no NVMe request reached nvfs, so the POSIX fallback cannot pass as GDS.

Baseline for the comparison, measured on the running 4 KiB L4 kernel (`6.18.63-xavier3-gpu`, 2026-11-23,
`/var/tmp/page-size-xavier3-gpu`, `xavier_os/validate/page-size/collect.sh`): host page size **4096**,
`Slab 2275788 kB`, `PageTables 13104 kB`, `CmaTotal 524288 kB`, `CmaFree 445180 kB` before **and** after
`sync; drop_caches` (no clean cache held). The 64 KiB boot is compared against exactly these fields.

### 6.7 The L5 acceptance run (method, to be filled in with results)

Exact sequence; every step is a repo tool or a recorded command. Nothing here is a result.

1. **Build** (build-host): `VARIANT=gds64k XAVIER_LOCALVERSION=-xavier4k ./build.sh all && … oot && OOT_DISPLAY=1 … ootpackage`
   → `out/6.18.63-gpu-gds64k/{boot,modules,oot-modules,oot-modules-display}-6.18.63-xavier4k-gpu.tar.zst`.
2. **nvfs** (build-host): `KREL=6.18.63-xavier4k-gpu TAG=6.18.63-gpu-gds64k ./nvfs-build.sh` → `nvidia-fs.ko`
   compiled against the 64 KiB headers (`PAGE_SIZE` = 65536), signed with the same key.
3. **Stage** (board, still on L4): `stage_mainline_e4.sh stage --build xavier4k --dir <tarballs>` then the
   `nvidia-fs.ko` + `nvidia-p2p.ko` install into `/usr/lib/modules/6.18.63-xavier4k-gpu`; label via
   `apply_extlinux_label.sh add --target mainline-l5 --krel 6.18.63-xavier4k-gpu --kdir
   /boot/omarchy/mainline-6.18.63-xavier4k-gpu --extra-args 'video=HDMI-A-1:e'` (dry-run already verified, §6.6).
4. **Boot**: serial capture armed (`e1_serial.sh pick 7`), cold power cycle, key `7` at the extlinux menu;
   `sudo nvbootctrl verify` as root right after login so the retry counter returns to 3 (guard with
   `retry_counter_read.sh`).
5. **GDS**: `xavier_os/validate/gds/run_gds_check.sh --expect-krel 6.18.63-xavier4k-gpu` (exit 0 = data
   identical **and** kprobe > 0; exit 3 = POSIX fallback, GDS not native).
6. **Parity**: `make -C xavier_os validate` (tier 1), `make -C xavier_os validate-cuda`,
   `xavier_os/validate/page-size/collect.sh` on the 64 KiB boot, `grim` + idle CPU from the session, and the
   dmesg diff against `pre-64k-l5-20261123.txt` / the 4 KiB baseline in §6.6.
7. **Rollback**: `apply_extlinux_label.sh --target mainline-l5 remove` (+ unstage the modules); L4 and DEFAULT
   are never touched by any step above.

## 7. 64 KiB kernel: booted as L5, and the real blocker is in nv-p2p, not in the page size

Boot 2026-11-23 ~20:52 board time (CET; menu digit 7 from the serial console, one attempt):
`uname -r` **6.18.63-xavier4k-gpu**, `getconf PAGESIZE` **65536**, ssh up 55 s after the reboot,
`nvbootctrl verify` exit 0 and `RETRY_COUNT_A=3` right after login, no failed systemd units, DEFAULT still
`arch-mainline-L4`. Staged files: Image `15dbf646…` (50 006 528 B), DTB `5d730ef7…` (193 950 B), 980 module
files with merged `modules.dep` `c93138ff…`; `nvidia-p2p` comes from the `oot-modules-all` tarball (the display
set does not carry it), `nvidia-fs` 2.31.5 signed (`signer: Xavier mainline module signing`, sha512,
sha256 `466cc05f…`) into `updates/gds/`.

What works on this kernel: both modules load (`nvidia_p2p` ← `nvidia_fs` in `lsmod`), nvfs creates
`/dev/nvidia-fs0..15`, cufile reports `nvfs 2.31`, the GPU session is up (`card0` + `renderD128`, sddm active,
Hyprland pid running). No crash: `0407` did its job on the rejection path.

What fails, and why it is not the page size:

```
nvidia-fs:nvfs_pin_gpu_pages:1304 nvidia_p2p_get_pages_persistent assumption of 64KB pages failed size_id=0
```

`docs/... /nvfs-core.c:1291` requires `page_table->page_size == NVIDIA_P2P_PAGE_SIZE_64KB`. The Tegra out-of-tree
nv-p2p that the OOT build ships (`nvidia-oot/drivers/nv-p2p/nvidia-p2p.c:162`) **hardcodes**
`NVIDIA_P2P_PAGE_SIZE_4KB` although it fills the table with `get_user_pages_unlocked()` pages — pages of the
*host* page size. On the 4 KiB kernel that label happened to match the kernel; on the 64 KiB kernel it is wrong
by 4×, and nvfs rejects the table (a consumer that trusted it would index 4× past the entries). The probe
consequently read data that did not match (`cuFileRead` succeeded with 8388608 bytes, FNV mismatch), i.e. a
silently wrong path — the exact failure class §6.4 set out to avoid.

Fix, and it is small: report what the table actually contains (`0408-nv-p2p-report-the-host-page-size.patch`,
`#if PAGE_SIZE == 4096 → 4KB`, `== 65536 → 64KB`, otherwise `#error`). The patch is in `patches/oot/series`
after `0407`; the OOT set and `nvidia-fs` are rebuilt against the 64 KiB tree and reloaded without a reboot.

### 7.1 Page-size facts, 64 KiB boot vs the 4 KiB baseline (§6.6)

| field | `6.18.63-xavier3-gpu` (4 KiB) | `6.18.63-xavier4k-gpu` (64 KiB) |
|---|---|---|
| `getconf PAGESIZE` | 4096 | 65536 |
| `Slab` | 2 275 788 kB | 359 680 kB |
| `PageTables` | 13 104 kB | 33 664 kB |
| `CmaTotal` | 524 288 kB | 524 288 kB |
| `CmaFree` (before = after drop) | 445 180 kB | 445 184 kB |

Both from `xavier_os/validate/page-size/collect.sh` (`/var/tmp/page-size-{xavier3-gpu,xavier4k-gpu}`). The
collapsed slab is the most visible difference; CMA is unchanged, and the page tables cost 20 MB more. No
conclusion about a rollout is drawn from one boot — the CUDA/desktop parity runs come after the `0408` fix.

### 7.2 Tier-1 validation on the 64 KiB boot

`make -C xavier_os validate` (profile `mainline-l4`, `docs/research/benchmarks/validation/20261123T205518Z-6.18.63-xavier4k-gpu-mainline-l4.txt`):
**103 pass, 4 fail, 14 warn, 1 skip, 0 error**. Every failure is explained, none is a 64 KiB defect:

| check | verdict on this boot | why |
|---|---|---|
| `KERN-01` | kernel release `6.18.63-xavier4k-gpu` != baseline `6.18.63-xavier3-gpu` | the baseline pins the L4 kernel; this is L5 |
| `BOOT-11` | unknown label `arch-mainline-L4-dla`, `arch-mainline-L5` | baseline label list predates both test labels |
| `SVC-03`, `SVC-04` | 2 kernel/journal error lines: the two `nvfs_pin_gpu_pages` messages | our own probe run, the §7 finding |

Nothing else moved: the desktop session is up (`OMA-16` Hyprland running), Docker/network/ufw checks pass, the
warns are the known accepted set (`SEC-05`, `SEC-11`, TV off `DISP-06`, USB key absent `STOR-09`, …). The
`SEC-07` warn lists the new `/dev/nvidia-fs*` nodes as unknown world-writable devices — expected while nvfs is
loaded, not installed by default.

### 7.3 CUDA on the 64 KiB kernel

`make -C xavier_os validate-cuda` on the same boot (`20261123T205654Z-6.18.63-xavier4k-gpu-mainline-l4-functional`):
**cuda-extended 23 pass, 0 fail, 1 warn, 3 skip, 0 error** (the skips are the opt-in `--deep` stress set), outer
result 2 pass / 0 fail. CUDA 12.6 on 64 KiB pages is at parity with the 4 KiB kernel by this suite: driver
query, memory, streams, kernels, cuBLAS/curand paths all pass. The GPU-composited and software Hyprland sessions
were both up during tier-1 (`OMA-16`).

Still unmeasured on 64 KiB: a throughput benchmark (llama.cpp is not installed on the board since the reflash, so
this is reported as absent rather than skipped silently), Hyprland frame pacing under load, and a soak.

## 8. Verdict: the kernel side is solved, libcufile does not support Xavier

After `0408` (nv-p2p reports the host page size) and a module reload on the same 64 KiB boot:

- the nvfs rejection is gone (no `nvfs_pin_gpu_pages` error after the reload);
- the probe reads **byte-identical** data at 64 KiB, 1 MiB and 8 MiB (`compare: 0 of N bytes differ`, full and offset
  read). The "data mismatch" of §7 was a bug in the probe itself: it ran a 4 KiB read at file offset 4096 into the
  same buffer *before* comparing the whole buffer, so a correct read could never match. Fixed (pattern-filled buffer,
  compare first, offset read afterwards, per-read diff counts).
- GDS is still not engaged, and the reason is outside our code. libcufile 1.11.1 with
  `CUFILE_LOGGING_LEVEL=TRACE CUFILE_LOGFILE_PATH=…` (full log:
  `39-evidence/cufile-xavier-platform-20261123.log`, sha256 `bbccab35fee31dbbea20f78a2aa61d30943f5d1a9a7e85b338f5fe26d29176ce`):

```
cufio-plat:386 cuda GPU device attributes: gpu :0 model :Xavier nvdirect :0 …
cufio-plat:431 GPU index 0 Xavier: Model Not Supported
cufio-topo-nvfs:275 no device entries present in platform topology
cufio:294 cuFileHandleRegister GDS not supported or disabled by config, using cuFile posix read/write with compat mode enabled
properties.use_compat_mode : true
```

So: `nvdirect :0` for the Xavier model, the platform table has no entry for it, the nvfs topology probe returns no
devices, and every handle falls back to POSIX. kprobe `nvfs_dma_map_sg_attrs` = 0 hits at all three sizes confirms
the data never enters nvfs. This is a **libcufile platform-support limit** (closed-source binary), not a kernel or
driver-ABI problem; our nv-p2p page-table fix is still correct and required by any consumer that describes host
pages.

Consequences recorded elsewhere in this commit: `FEATURES.md` `CU29` = BROKEN (blocked upstream), ADR 0021 accepted
with no page-size promotion, `arch-mainline-L4` (4 KiB) stays DEFAULT, `arch-mainline-L5` keeps the 64 KiB kernel as
the experimental entry (`6.18.63-xavier4k-gpu`), and the 64 KiB variant stays reproducible (`VARIANT=gds64k`,
`0407` + `0408`, nvfs rebuilt per kernel).

Board state after the run (2026-11-23T22:11 board time): a plain reboot landed on the DEFAULT
`arch-mainline-L4` = **6.18.63-xavier3-gpu**, `getconf PAGESIZE` 4096, `nvbootctrl verify` exit 0 and
`RETRY_COUNT_A=3`, 0 failed units, `arch-mainline-L4`'s `LINUX` line still the xavier3-gpu Image; L5 keeps the
64 KiB kernel (`6.18.63-xavier4k-gpu`, modules `/usr/lib/modules/6.18.63-xavier4k-gpu`, label rewritten in place).
Snapshot: `docs/research/state-snapshots/post-64k-l5-cycle-20261123.txt`.

## 9. If we port it ourselves: what is on the table, and what it is worth

Everything the official path needs is open except the userspace library: our NVMe→nvfs DMA-ops hook (`0003`),
the Tegra `nv-p2p` (source, now with `0408`), and `nvidia-fs`/`nvfs` 2.31.5 (source). The client ABI is small:
`NVFS_IOCTL_MAP` takes `{gpuvaddr, cpuvaddr, size, pdevinfo}`, `NVFS_IOCTL_READ/WRITE` takes
`{cpuvaddr, offset, size, file_args{inum,majdev,devptroff}, fd, sync}` (`nvfs-core.h:91-128`). A minimal synchronous
read/write client (FIEMAP for `devptroff`, CUDA VMM to give the buffer a CPU/GPU address pair, ioctls, fences) is
300-600 lines, 1-2 weeks with hardening; the risk is ABI assumptions (shadow/bounce semantics, fences, IOMMU
behaviour) that only show up under load, and any mistake means silent data corruption.

Before spending that, the value was measured on the same NVMe file (`/home/user/gds-bench.bin`, 512 MiB, XAVIER
`MODE_15W_DESKTOP`, `xavier_os/validate/gds/xcufile_zerocopy_probe.c`):

| path | 4 MiB IO | 16 MiB | 32 MiB | 64 MiB |
|---|---|---|---|---|
| A: O_DIRECT → pinned host memory with a GPU UVA alias (**zero copies**) | 1.24 GiB/s | 1.25 | 1.49 | **1.51** |
| B: O_DIRECT → bounce → `cuMemcpyHtoD` (what the cufile POSIX fallback does) | 0.90 | 0.94 | 1.05 | 1.21 |
| C: page-cache pread → host (reference) | 2.3-4.3 (warm) | | | |

Device ceiling on this board: single-thread `dd iflag=direct bs=32M` 1.9 GB/s, four in parallel ~2.3 GB/s
aggregate. So:

- **A port cannot beat the NVMe**, and the copy-free path that needs **no** nvfs, p2p or cufile already delivers
  ~84 % of the single-thread device rate with a 40-line loop. On Tegra the GPU reads the same DRAM, so "direct to
  GPU memory" is exactly this buffer with a device alias.
- A `mini-cufile` would add: reads straight into a GPU-VA-only buffer (no host alias), queue depth/async, and the
  `cuFile` API shape for software that already calls it. Its unique throughput headroom over A is small (the copy
  it removes costs 0.3-0.4 GiB/s here).

Recommendation: ship the zero-copy loader pattern (pinned buffer + `O_DIRECT` + device alias, e.g. as
`xavier_os/validate/gds/xcufile_zerocopy_probe.c` grown into a small loader API) as the GDS-equivalent of this
board; treat `mini-cufile` as a separate, optional project only if a real consumer needs GPU-VA-direct IO. Either
way the kernel prerequisites stay in the tree (`0407`, `0408`, `VARIANT=gds64k`).

## 10. M1 PASSED (2026-11-23): a first-party read goes through nvfs, byte-exact, at 64 KiB - 4 MiB

Board on `arch-mainline-L5` = `6.18.63-xavier4k-gpu` (64 KiB host pages), `nvidia_p2p` + `nvidia_fs` 2.31.5 from the
gds64k build, signed and loaded. Tool: `xavier_os/gds/xcufile/tools/xgds_smoke.c` (host-pinned CUDA buffer, shadow VMA,
`NVFS_IOCTL_MAP`, `NVFS_IOCTL_READ`, byte compare against a `pread` reference).

| IO | result | nvfs path (kprobe) | dmesg |
|---|---|---|---|
| 64 KiB | 0 bytes differ | `nvfs_blk_rq_dma_map_iter_start` 1, `nvfs_is_gpu_page` 16, `nvfs_get_dma` 16 | clean |
| 256 KiB | 0 bytes differ | - | clean |
| 1 MiB | 0 bytes differ | same 1/16/16 for the 1 MiB run | clean |
| 4 MiB | 0 bytes differ | - | clean |

The kprobe counts are the gate that separates GDS from POSIX: the NVMe request was mapped through nvfs, not served by
the page cache. Remaining dmesg noise is `nvfs_pci: no hash entry for pdevinfo:0000:01:00.0` + `Invalid pci device info
for mapping buffer` - the NVMe BDF has no entry in nvfs' GPU hash because the Tegra GPU is a platform device
(`17000000.gpu`); the mapping path does not depend on it.

### 10.1 What it took: four mapping shapes, three of them wrong

The DMA mapping `nvidia_p2p_dma_map_pages()` publishes and the way nvfs consumes it must agree on two numbers *per page*:
the page's DMA address, and how many DMA chunks exist versus GPU physical chunks.

1. **One `dma_map_sg` over the whole table** (upstream shape): contiguous pages merge into one range, `entries == 1` for
   a 1 MiB buffer, nvfs indexes `hw_address[1]` and fails (`gpu_page_index :1 dma_mapping->entries :1`, `nvfs_get_dma
   failed`, I/O error).
2. **`dma_map_page()` per page**: every page gets its own IOVA, so the DMA chunks (16) no longer match the GPU physical
   chunks (3) and nvfs rejects the mapping (`DMA Address chunks 16 != GPU Physical address chunks 3`).
3. **Merged-range expansion by arithmetic**: derived addresses were wrong for fragmented buffers and a 4 MiB read sent
   the controller an unmapped address - NVMe data transfer errors, reset failure, controller disabled, ext4 journal
   aborted, board hung (`39-evidence/gds-nvfs-dma-chunk-collapse-20261123.log`).
4. **One `dma_map_sg` per physically contiguous run** (`patches/oot/0409`): one DMA mapping per GPU physical run - the
   invariant nvfs verifies - plus one published address per page (run base + page offset). This is what passes above.

Two traps found on the way, both now encoded in the patch: `nvidia_p2p_page_table.page_size` is an **enum**
(4KB=0, 64KB=1, 128KB=2), not a byte count, and `page_table->size` is not a reliable multiple of `entries * page_size`,
so the run grouping is built from the page table itself (`page_to_phys()` steps), not from `size`.

### 10.2 Still open

- `--buf device` (`cudaMalloc` VA pinned through p2p) maps and "reads" but the bytes do not match: device-memory
  registration is not supported by this path yet (`--buf host` and `--buf managed` are the usable ones).
- Write path (`NVFS_IOCTL_WRITE`), async/fences, teardown-across-processes and throughput (M3/M4) are untested.
- NVIDIA `libcufile` still refuses Xavier (`Model Not Supported`); this is a separate, first-party stack.

### 10.3 M2: the cuFile-shaped library (`libxcufile.so`) passes the same gate

`xavier_os/gds/xcufile/` now builds `libxcufile.so.0` with the synchronous subset a cuFile consumer calls:
`cuFileDriverOpen/Close`, `cuFileHandleRegister/Deregister` (`CU_FILE_HANDLE_TYPE_OPAQUE_FD`),
`cuFileBufRegister/Deregister`, `cuFileRead/Write`. No CUDA headers are needed by the library itself; the caller keeps
owning its CUDA buffers.

On L5, driven through the public API (`tools/xcufile_apitest.c`): a 1 MiB read into `buffer + 4096` and a 4 MiB read at
offset 0 are both byte-identical, dmesg clean. An unaligned file offset is refused with `CU_FILE_INVALID_VALUE` before
any ioctl - the nvfs data path is `O_DIRECT`-only.

Two behaviours the API hides, both grounded in `nvfs-core.c`:

- **4 KiB alignment** of file offset, size and buffer is required (`O_DIRECT`); violations are refused, never bounced.
- **nvfs refuses an IO that starts inside a 64 KiB GPU page with a size beyond that page** (`nvfs-core.c:1811`,
  `invalid size, gpu_page_offset ...`). The library splits such a request once - page tail, then the 64 KiB-aligned rest -
  so the caller sees an ordinary `cuFileRead`.

Registration is host-pinned / managed memory (`cuMemAllocHost`, `cuMemAllocManaged`, `cudaHostAlloc`): nvfs pins the
user VA with `nvidia_p2p_get_pages`. `cudaMalloc` device memory is not supported by this path (see §10.2).

### 10.4 M3: writes and teardown

`cuFileWrite` goes through `NVFS_IOCTL_WRITE` with the same mapping, so it inherits every fix above; the handle is
reopened `O_RDWR | O_DIRECT` when the caller's fd is writable. On L5
(`tools/xcufile_writetest write FILE SIZE`, deterministic pattern):

| size | write -> `pread` verify | write -> `cuFileRead` verify | nvfs kprobes | dmesg |
|---|---|---|---|---|
| 64 KiB | 0 bytes differ | 0 | - | clean |
| 4 MiB | 0 bytes differ | 0 | `iter` 4, `get_dma` 32 | clean |

Teardown: 700 × (`cuFileBufRegister` + 1 MiB `cuFileRead` + `cuFileBufDeregister`), measured with `sync; drop_caches`
before and after each batch:

| batch | Slab | SReclaimable | CmaFree | VmallocUsed | bad cycles |
|---|---|---|---|---|---|
| 100 | +768 kB (noise, not reproducible) | 0 | 0 | - | 0 |
| 300 | -64 kB | -64 kB | 0 | +64 kB | 0 |
| 300 | +64 kB | 0 | 0 | +64 kB | 0 |

No per-cycle growth (a 4 KiB leak over 300 cycles would be +1.2 MB); `VmallocUsed` moves in single 64 KiB allocator
steps, CmaFree is bit-identical. `munmap` of the shadow VMA is what releases the mgroup and the pinned pages.

### 10.5 M4: throughput - at device rate, gate met from 4 MiB chunks

512 MiB from `/home/user/gds-bench.bin` on `MODE_15W_DESKTOP`, three runs each (`bench` mode of the write test; the
baseline rows are the same boot):

| path | chunk | rate |
|---|---|---|
| `dd iflag=direct` (device reference) | 4 MiB / 16 MiB | 1.5-1.8 / 1.8 GB/s |
| `xcufile` (`cuFileRead` into a pinned buffer, zero copy) | 1 MiB | 1.17 GiB/s |
| `xcufile` | 4 MiB | 1.64-1.64 GiB/s |
| `xcufile` | 16 MiB | 1.67-1.73 GiB/s |
| copy-free POSIX baseline (report 39 §9) | 64 MiB | 1.51 GiB/s |

The gate ("within 10 % of the 1.51 GiB/s copy-free baseline") is met at 4 MiB (+8 %) and 16 MiB (+11..15 %), i.e. the
GDS path reads at the raw device rate - 1.64 GiB/s = 1.76 GB/s against `dd`'s 1.8 GB/s. 1 MiB chunks lose ~22 % to
per-IO overhead (one syscall + one DMA mapping + one nvfs request per call), so the documented default is 4 MiB.

### 10.6 M5: the replay gate

One command, on the board from a checkout (or a copy of the two trees):

```
xavier_os/validate/gds/run_gds_check.sh [FILE]
```

It refuses a 4 KiB kernel (the nvfs/nv-p2p pair only works with 64 KiB host pages), loads `nvidia_p2p` + `nvidia_fs`,
requires `nvfs_blk_rq_dma_map_iter_start` in `/proc/kallsyms` (the 0409 build), builds the library and both checks, creates
a 64 MiB file if needed, disables and removes the existing nvfs kprobes, arms `nvfs_blk_rq_dma_map_iter_start` and
`nvfs_is_gpu_page`, then runs: 1 MiB read at buffer offset 4096, 4 MiB read, 4 MiB write (checked by `pread` and by
`cuFileRead`), 100 register/read/deregister cycles, a bench clamped to the file size at 4 MiB chunks, and finally the
kprobe counters plus a dmesg window. Exit 0 PASS, 2 setup, 3 data matched but no nvfs mapping (POSIX path), 4 a check
failed.

First full run (2026-11-23, L5): PASS, `nvfs_blk_rq_dma_map_iter_start` 140, `nvfs_is_gpu_page` 739, 0 dmesg errors,
1.57 GiB/s on the 64 MiB file. Three runner bugs were found and fixed by that run: `-:<name>` does not remove a probe
(use the `group/name` form, after disabling it), the kprobe must be armed before the trace buffer is cleared, and the bench
size must be clamped to the test file or the read ends short at EOF.
