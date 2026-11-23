# Project: `xcufile` — open-source cuFile-compatible GDS for Xavier

Owner: GdsPort. Decision: ADR 0022. Evidence base: `docs/research/omarchy-port/39-gds-port.md` §6-§9.

Target: a small MIT userspace library that gives CUDA consumers cuFile semantics (handle, buffer registration,
synchronous read/write) on top of `nvidia-fs` + our NVMe hook, on the 64 KiB kernel where nvfs' page-table contract
holds. No NVIDIA userspace binary, no closed platform table.

## Non-goals

- cuFile async/batch APIs, RDMA, dmabuf, `cuFileGetVersion`'s full property surface, multi-GPU (Xavier has one).
- Any kernel ABI of our own: nvfs stays a client of the existing `NVFS_IOCTL_*` ABI (mirrored in `nvfs_abi.h`).
- Making GDS the DEFAULT boot: `arch-mainline-L4` (4 KiB) stays DEFAULT; the 64 KiB kernel stays `arch-mainline-L5`.

## Milestones and gates

| # | Deliverable | Gate (all must pass) |
|---|---|---|
| M1 | `tools/xgds_smoke` — one-shot read: alloc buffer (host/device/managed), `mmap` the nvfs shadow VMA, `NVFS_IOCTL_MAP`, `NVFS_IOCTL_READ` | On L5 (`6.18.63-xavier4k-gpu`): byte-identical data at 64 KiB / 1 MiB / 8 MiB **and** kprobe `nvfs_dma_map_sg_attrs` > 0 |
| M2 | `libxcufile.so` with the cuFile API subset over the M1 path; error codes mapped from ioctl | Same gate as M1, driven through the public API; host-buffer reads documented as POSIX (no GDS) |
| M3 | Write path (`cuFileWrite`), offset/length validation, teardown without leaks (`munmap` closes the mgroup) | Byte compare after write; repeated map/unmap cycles return memory (CmaFree/Slab stable, `drop_caches` corrected) |
| M4 | Throughput: 32-64 MiB IO, queue depth where possible, compare against the copy-free baseline (1.51 GiB/s) and `dd` (1.9 GB/s) | Within 10 % of the copy-free baseline; no regression vs M1's copy count |
| M5 | Packaging for friends (ADR 0017): build recipe against the user's own modules, docs, `xcufile` test in the validation suite | A second board (or a clean rootfs) reproduces M1-M4 from the repo alone |

## Working notes for M1 (facts read from `nvidia-fs` 2.31.5 source)

- `NVFS_IOCTL_MAP` (`_IOW('t', 3, int)`): `size` = GPU buffer length, `gpuvaddr` = the **user** VA that
  `nvidia_p2p_get_pages` will pin (host-pinned or managed memory on Tegra), `cpuvaddr` = an address inside a VMA
  created by `mmap()` on `/dev/nvidia-fsN` (the kernel checks `vma->vm_private_data == mgroup`), `sbuf_block` =
  shadow length / 4096, `pdevinfo` = `(domain << 32) | (bus << 8) | (dev << 3 | fn)` of the **NVMe** controller
  (`0000:01:00.0` → `0x100`), plus the NVMe class bit `1 << 17` if the kernel requires it (test both).
- `NVFS_IOCTL_READ` (`_IOW('t', 2, int)`): `cpuvaddr` (must resolve to a mapped mgroup), `offset` = file offset,
  `size`, `fd` must be `O_DIRECT`, `sync = 1`, `optype = 0`, `devptroff` = offset **inside the GPU buffer** (0 for
  a fresh read), `file_args` = `{inum, generation, majdev, mindev}` of the file from `fstat`, else `-ESTALE`.
- `va_offset % 4096 == 0` is enforced, and `devptroff <= gpu_buf_len - size`.
- Teardown: `munmap` of the shadow VMA drops the mgroup; a `NVFS_IOCTL_REMOVE` exists for explicit teardown.

## Risks

1. **ABI drift** — `nvidia-fs` may change between builds; the version check must fail loudly.
2. **Pinning device memory** — `cudaMalloc` memory may not be `get_user_pages`-able on Tegra; M1 measures it
   instead of guessing. Managed memory depends on `nvidia-uvm`, which our kernels may not ship.
3. **Silent corruption** — every gate compares all bytes and counts kprobe hits; a "works" claim without both is
   rejected.
4. **Fences/async** — sync-only in M1-M4; `end_fence_value` semantics are untested and stay unused.
