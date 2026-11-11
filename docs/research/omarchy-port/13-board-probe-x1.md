# 13 - Board probe X1: which kernel interfaces does the R35 CUDA userland use? (+ read-only security baseline)

Date: 2026-11-11. Author: BoardProbe. Board: `ssh xavier` (stock Ubuntu 20.04 / L4T R35.6.5 / `5.10.216-tegra`,
`MODE_15W_DESKTOP`, idle). All measurements below were taken on the running stock boot; no reboot, no clock/power,
boot-chain, module or partition change. Markers: **[MEASURED]** observed in this session; **[SOURCE]** read from a header or
source file; **[INFERENCE]** my deduction, not observed.

## 0. Verdict

1. **Keeping the R35 `libcuda` on an R36/R39 nvgpu is NO-GO as a plan.** It is *bounded* for the CUDA-compute surface we
   exercised (about **12-25 person-days (pd)**, central ~18, section 4), but 8 separate deviations must be fixed in NVIDIA-owned
   code that OE4T rebases every release, one of them (`/dev/nvhost-ctrl`) is a **new driver with no R36 counterpart**, and the
   whole thing buys only "keep R35 libcuda" which R36 userspace gives for free (Addendum A.1). Keep R35 userland as the
   userland of the stock-5.10 label only; use R36 userspace on the mainline label. Contingency only: if X3 (R36.5.2 libs on a
   booted OOT stack) fails *inside libcuda*, the shim list in section 4 is the finite spike to try after the 36.4-userspace
   fallback (09 Addendum A.6).
2. **The R35 stack uses only 41 distinct ioctl requests on 4 nodes** (`/dev/nvmap`, `/dev/nvhost-ctrl`, `/dev/l3cache`,
   `/dev/nvgpu/igpu0/ctrl` + three anonymous fds it hands out: AS, TSG, channel) for `deviceQuery`, a vector-add and
   `llama-bench` (cuBLAS, VMM). **None** of the legacy nodes (`/dev/nvhost-gpu`, `-as-gpu`, `-ctrl-gpu`, `-tsg-gpu`) is opened.
3. **Corrections to Addendum A.4** [MEASURED unless noted]:
   - It said no ioctl is incompatible apart from nvmap sizes. **Wrong: four codes change because the size is encoded in the
     request**: `NVGPU_GPU_IOCTL_OPEN_TSG` (8->24 B), `NVGPU_IOCTL_CHANNEL_SETUP_BIND` (80->104 B), `NVMAP_IOC_ALLOC` (16->20 B),
     `NVMAP_IOC_QUERY_HEAP_PARAMS` (40->48 B). R36 dispatches with `switch (cmd)` on the full request
     (`ioctl_ctrl.c:2626`, default `-ENOTTY`; `ioctl_channel.c:1277`; `nvmap_dev.c:385`), so **CUDA context creation itself fails**
     (every context does OPEN_TSG x2 and SETUP_BIND x6). All four structs only *append* fields [SOURCE], so a legacy-size case with a
     zero-extended copy is enough.
   - `DIRECT_KIND_CTRL` is set on **161/161** maps (confirmed). **New:** `IO_COHERENT` (0x10) is set on 27/161 and `PLATFORM_ATOMIC`
     (bit 9, 0x200) on 24/161; R36 does not consume bit 4 (`-EINVAL`, "Extra flags") and re-purposes bit 9 as `SYSTEM_COHERENT`.
   - **The UMD does not use `USERSPACE_MANAGED_AS`.** `ALLOC_AS` flags are `0x2` (`UNIFIED_VA` only). The "28 references" risk
     does not apply to this userland. What it uses instead: `ALLOC_SPACE(FIXED_OFFSET)` reserving the whole VA, then every map is
     `FIXED_OFFSET` inside a reservation (161/161). That path exists unchanged in R36 and R39 headers.
   - **`/dev/nvhost-ctrl` is a hard dependency** (was [INFERENCE]): with the open made to fail, CUDA init returns 801 for every call
     (`cudaFree(0)`, `deviceQuery`: `cudaGetDeviceCount returned 801`). R35 serves it from `drivers/video/tegra/host/host1x/host1x.c:687-696`;
     the R36 OOT tree has no handler (grep of `NVHOST_IOCTL_CTRL_*`, only the header).
   - **The UMD crashes (SIGBUS) if `NVGPU_GPU_FLAGS_SUPPORT_MAP_DIRECT_KIND_CTRL` (characteristics bit 23) is not reported**;
     bits 1 (`PARTIAL_MAPPINGS`) and 7 (`USERSPACE_MANAGED_AS`) are *not* needed (cleared: vector-add and llama-bench with VMM still pass).
   - `/dev/l3cache` is **not** needed (open denied: vector-add and llama-bench pass at the same speed). R36 has no l3cache driver.

## 1. Method (and what changed on the board)

| Step | Command (abridged) |
|---|---|
| Install | `sudo apt-get install -y strace` (strace 5.5-3ubuntu1) - **the only board change** |
| Trace | `strace -f -ff -yy -e trace=openat,ioctl,mmap,close -s 64 -o ~/probe-x1/<run>` under `cuda12-env` (CUDA 12.2.140 + `cuda-compat-12-2` 12.2.34086590-1) |
| Runs | `deviceQuery` (cuda-samples, `-arch=sm_72`); `vecadd` (nvcc 12.2 `-arch=sm_72`: 3x `cudaMalloc`, 2x H2D `cudaMemcpy`, 1 kernel, `cudaDeviceSynchronize`, D2H); `llama-bench -m Llama-3.2-3B-Instruct-Q4_K_M.gguf -p 64 -n 16 -r 1 -ngl 99` (llama.cpp `aa75ff323`, CUDA 12.2, cuBLAS 12.2.5.6, VMM: yes; pp64 97.15, tg16 18.28 tok/s traced) |
| Struct decode | `strace` cannot decode these ioctl structs, so an `LD_PRELOAD` `ioctl()` wrapper (`shim.c`, userspace, no kernel effect) logged the input struct of every `'A'`/`'G'`/`'T'`/`'H'` ioctl (`ALLOC_AS`, `ALLOC_SPACE`, `FREE_SPACE`, `MAP_BUFFER_EX`...) |
| Names | request code -> name by compiling `NAME` -> `(unsigned long)NAME` for every `_IO*` macro in the board's own uapi headers (`/usr/src/linux-headers-5.10.216-tegra-.../{nvgpu,nvidia}/include/uapi/linux/`, 246 names; R35 = board headers) and, for R36/R39, the headers on build-host read-only (`~/xavier-build/mainline/src/ref/nvgpu-r36.5-oe4t`, `.../nvgpu-r39.2.1`, `.../nvidia-kernel-oot/nvidia-oot/include/uapi/linux/{nvmap,nvhost_ioctl}.h`: 259 / 197 names). R39 ref tree has **no nvmap/nvhost uapi**. |
| R36 emulation | `shim2.c` (`LD_PRELOAD`): `X1_DENY=<paths>` makes `open*()` of a node fail with `ENOENT`; `X1_CLRFLAGS=<hex>` clears bits of `nvgpu_gpu_characteristics.flags` after `GET_CHARACTERISTICS`. Used to test "what if the kernel lacks X" without a new kernel. |
| Security | one read-only session (section 5): `sysfs`, `/proc/config.gz`, `dmesg`, `ss`, `sshd -T`, `sudoers`, `apt list --upgradable` (no `apt update`/upgrade) |

**Board changes: (1) `strace` installed and left in place. Nothing else.** No reboot (uptime 45 min at the end), `~/probe-x1` was
removed (build products, shims, traces; a 53 KB compressed copy of traces + scripts is in the repo, section 7). Side effects that are
not changes to the system: `~/.nv/` (created Nov 11 01:17 by an earlier CUDA run, not by me), one deliberate `Bus error` (SIGBUS, flag-clearing experiment) left no core file
(`/var/crash` and `/var/lib/systemd/coredump` empty; later runs used `ulimit -c 0`), and `sudo dd if=/dev/mem bs=1 count=1 skip=0` (read 1 byte at phys 0, returned
0 bytes copied; blocked by `STRICT_DEVMEM`) ran once as part of the baseline. `nvbootctrl dump-slots-info` was also run (read-only; printed
"open fail errno=2" lines for missing files, slot A/B both `normal`).

## 2. Nodes, libraries, memory mappings [MEASURED]

### 2.1 Device nodes opened (identical in all 3 runs)

| Node | open flags | Result | Purpose |
|---|---|---|---|
| `/dev/nvmap` | `O_RDWR\|O_SYNC` | ok | buffer handles (CREATE/ALLOC/GET_FD/FREE, heap queries) |
| `/dev/nvhost-ctrl` (opened **twice**) | `O_RDWR` | ok | char/syncpoint fence services; **hard requirement** |
| `/dev/l3cache` | `O_RDWR` | ok (1 ioctl) | L3 cache info; optional |
| `/dev/nvgpu` and `/dev/nvgpu/igpu0` (directories) | `O_DIRECTORY` | ok | device discovery |
| `/dev/nvgpu/igpu0/ctrl` (opened twice) | `O_RDWR` | ok | GPU control; hands out AS, TSG and channel fds via `ALLOC_AS` / `OPEN_TSG` / `OPEN_CHANNEL` |
| `/dev/nvgpu/igpu0/power` | `O_RDWR` | ok, **no ioctl** | held open (railgate hold) |
| `/dev/nvgpu/igpu0/prof` | `O_RDWR` | **EACCES** for `user` (group `debug`) | probe; harmless |
| `/dev/dri` | `O_DIRECTORY` | ENOENT | probe; harmless |
| anonymous fds `nvhost-gv11b-fdN` (AS), `nvgpu-gv11b-tsgN`, `nvhost-17000000.gv11b-fdN` (channel) | - | ok | created by ioctls on ctrl |

**Not opened**: `/dev/nvhost-gpu`, `/dev/nvhost-as-gpu`, `/dev/nvhost-ctrl-gpu`, `/dev/nvhost-tsg-gpu`, `/dev/nvhost-dbg-gpu`,
`/dev/nvhost-prof-gpu`, `/dev/nvhost-sched-gpu`, `/dev/nvhost-ctxsw-gpu`, `/dev/nvsciipc`. The R35 userland already uses the
`/dev/nvgpu/igpu0/*` hierarchy that R36 uses (consistent with 09 A.4). `mmap` on device fds: 40 `MAP_SHARED|MAP_FIXED` mappings of
`dmabuf` fds (nvmap exports; CPU VA fixed, e.g. `0x200040000`) and one 4 KiB `MAP_SHARED` of `igpu0/ctrl` (usermode doorbell page
[INFERENCE]); everything else is library mapping.

### 2.2 Libraries loaded (`openat` success + `ldd`; `LD_LIBRARY_PATH` = `compat` first via `cuda12-env`)

| Library | Path | Version / package |
|---|---|---|
| **libcuda (compat)** | `/usr/local/cuda-12.2/compat/libcuda.so.1.1` | `cuda-compat-12-2` 12.2.34086590-1 (29.5 MB) |
| libnvcucompat | `/usr/lib/aarch64-linux-gnu/tegra/libnvcucompat.so` | `nvidia-l4t-cuda` 35.6.5-20260701022834 (the L4T stock `tegra/libcuda.so.1.1`, 23.2 MB, is **not** loaded when compat is first) |
| NVRM userland | `tegra/libnvrm_gpu.so`, `libnvrm_mem.so`, `libnvrm_sync.so`, `libnvrm_host1x.so`, `libnvrm_chip.so`, `libnvos.so`, `libnvsocsys.so`, `libnvsciipc.so` | `nvidia-l4t-core` 35.6.5-20260701022834 |
| CUDA runtime | `/usr/local/cuda-12.2/targets/aarch64-linux/lib/libcudart.so.12.2.140` | `cuda-cudart-12-2` 12.2.140-1 |
| cuBLAS / cuBLASLt (llama-bench only) | `libcublas.so.12.2.5.6`, `libcublasLt.so.12.2.5.6` | `libcublas-12-2` 12.2.5.6-1 |
| llama.cpp | `~/llama.cpp-cuda122/build-default/bin/libggml-cuda.so.0.29.0` etc. | build 12282 (`aa75ff323`) |
| host | `libc-2.31`, `libstdc++.so.6.0.28`, `libgomp.so.1` | Ubuntu 20.04 |

So the compat `libcuda` (CUDA 12.2) sits **on top of the R35 `libnvrm_*` stack**: the kernel boundary is `libnvrm_{gpu,mem,sync,host1x}`
-> `/dev/nvgpu`, `/dev/nvmap`, `/dev/nvhost-ctrl`. That is why the R35.6.5 userland - not CUDA 12.2 - defines the ABI. The L4T release
is `R35 (release), REVISION: 6.5, GCID 46196569`.

## 3. ioctl x count x R36-compatible? [MEASURED counts; compat from headers [SOURCE] + R36 source]

Total ioctl calls: deviceQuery 1123, vecadd 1152, llama-bench 1544; **41 distinct request codes**, all `_IOC`-style (0 unclassified).
The only failing ioctl is `NVHOST_IOCTL_CTRL_SYNCPT_WAITMEX` -> `EAGAIN` x10 in llama-bench (poll timeouts of fence waits, harmless).
"Same" means the request code (type, nr, size, direction) is identical in the R36.5 OOT / R39.2.1 headers; "size a->b" means the
request code differs, i.e. an R35 binary gets `-ENOTTY` from R36's `switch (cmd)`.

| fd / node | ioctl (R35 header name) | code | type nr size dir | deviceQuery | vecadd | llama-bench | vs R36.5 OOT | vs R39.2.1 |
|---|---|---|---|--:|--:|--:|---|---|
| `/dev/nvmap` | `NVMAP_IOC_CREATE` | `c0084e00` | `'N' 0 8 RW` | 145 | 148 | 174 | same | n/a (no uapi in ref tree) |
| `/dev/nvmap` | `NVMAP_IOC_ALLOC` | `40104e03` | `'N' 3 16 W` | 145 | 148 | 174 | **size 16→20 B (new code 40144e03)** | n/a (no uapi in ref tree) |
| `/dev/nvmap` | `NVMAP_IOC_FREE` | `00004e04` | `'N' 4 0 -` | 0 | 3 | 20 | same | n/a (no uapi in ref tree) |
| `/dev/nvmap` | `NVMAP_IOC_GET_FD` | `c0084e0f` | `'N' 15 8 RW` | 460 | 469 | 554 | same | n/a (no uapi in ref tree) |
| `/dev/nvmap` | `NVMAP_IOC_GET_AVAILABLE_HEAPS` | `80084e19` | `'N' 25 8 R` | 1 | 1 | 1 | same | n/a (no uapi in ref tree) |
| `/dev/nvmap` | `NVMAP_IOC_QUERY_HEAP_PARAMS` | `80284e69` | `'N' 105 40 R` | 1 | 1 | 8 | **size 40→48 B (new code 80304e69)** | n/a (no uapi in ref tree) |
| `/dev/nvhost-ctrl` | `NVHOST_IOCTL_CTRL_SYNCPT_WAITMEX` | `c0204809` | `'H' 9 32 RW` | 0 | 4 | 88 | same | n/a (no uapi in ref tree) |
| `/dev/nvhost-ctrl` | `NVHOST_IOCTL_CTRL_GET_CHARACTERISTICS` | `c010480e` | `'H' 14 16 RW` | 1 | 1 | 1 | same | n/a (no uapi in ref tree) |
| `/dev/nvhost-ctrl` | `NVHOST_IOCTL_CTRL_POLL_FD_CREATE` | `80084810` | `'H' 16 8 R` | 3 | 3 | 3 | same | n/a (no uapi in ref tree) |
| `/dev/l3cache` | `TEGRA_L3_CACHE_GET_IOCTL_DATA` | `80184301` | `'C' 1 24 R` | 1 | 1 | 1 | absent | n/a (no uapi in ref tree) |
| `/dev/nvgpu/igpu0/ctrl` | `NVGPU_GPU_IOCTL_ZCULL_GET_CTX_SIZE` | `80044701` | `'G' 1 4 R` | 2 | 2 | 2 | same | same |
| `/dev/nvgpu/igpu0/ctrl` | `NVGPU_GPU_IOCTL_ZCULL_GET_INFO` | `80284702` | `'G' 2 40 R` | 2 | 2 | 2 | same | same |
| `/dev/nvgpu/igpu0/ctrl` | `NVGPU_GPU_IOCTL_GET_CHARACTERISTICS` | `c0104705` | `'G' 5 16 RW` | 2 | 2 | 2 | same | same |
| `/dev/nvgpu/igpu0/ctrl` | `NVGPU_GPU_IOCTL_ALLOC_AS` | `c0404708` | `'G' 8 64 RW` | 1 | 1 | 1 | same | same |
| `/dev/nvgpu/igpu0/ctrl` | `NVGPU_GPU_IOCTL_OPEN_TSG` | `c0084709` | `'G' 9 8 RW` | 2 | 2 | 2 | **size 8→24 B (new code c0184709)** | size 8→24 B |
| `/dev/nvgpu/igpu0/ctrl` | `NVGPU_GPU_IOCTL_GET_TPC_MASKS` | `c010470a` | `'G' 10 16 RW` | 2 | 2 | 2 | same | same |
| `/dev/nvgpu/igpu0/ctrl` | `NVGPU_GPU_IOCTL_OPEN_CHANNEL` | `c004470b` | `'G' 11 4 RW` | 6 | 6 | 6 | same | same |
| `/dev/nvgpu/igpu0/ctrl` | `NVGPU_GPU_IOCTL_VSMS_MAPPING` | `c0084713` | `'G' 19 8 RW` | 2 | 2 | 2 | same | same |
| `/dev/nvgpu/igpu0/ctrl` | `NVGPU_GPU_IOCTL_GET_ENGINE_INFO` | `c010471a` | `'G' 26 16 RW` | 2 | 2 | 2 | same | same |
| `/dev/nvgpu/igpu0/ctrl` | `NVGPU_GPU_IOCTL_CLK_GET_RANGE` | `c010471c` | `'G' 28 16 RW` | 4 | 4 | 4 | same | same |
| `/dev/nvgpu/igpu0/ctrl` | `NVGPU_GPU_IOCTL_CLK_GET_VF_POINTS` | `c018471d` | `'G' 29 24 RW` | 2 | 2 | 2 | same | same |
| `/dev/nvgpu/igpu0/ctrl` | `NVGPU_GPU_IOCTL_CLK_GET_INFO` | `c010471e` | `'G' 30 16 RW` | 4 | 2 | 74 | same | same |
| `/dev/nvgpu/igpu0/ctrl` | `NVGPU_GPU_IOCTL_GET_FBP_L2_MASKS` | `c0104726` | `'G' 38 16 RW` | 2 | 2 | 2 | same | same |
| `/dev/nvgpu/igpu0/ctrl` | `NVGPU_GPU_IOCTL_SET_DETERMINISTIC_OPTS` | `c0104728` | `'G' 40 16 RW` | 1 | 1 | 3 | same | same |
| `/dev/nvgpu/igpu0/ctrl` | `NVGPU_GPU_IOCTL_REGISTER_BUFFER` | `c0184729` | `'G' 41 24 RW` | 145 | 148 | 174 | same | same |
| `tsg fd (anon)` | `NVGPU_IOCTL_TSG_EVENT_ID_CTRL` | `c0105407` | `'T' 7 16 RW` | 4 | 4 | 4 | same | same |
| `tsg fd (anon)` | `NVGPU_IOCTL_TSG_SET_TIMESLICE` | `40085409` | `'T' 9 8 W` | 1 | 1 | 1 | same | same |
| `tsg fd (anon)` | `NVGPU_TSG_IOCTL_BIND_CHANNEL_EX` | `c018540b` | `'T' 11 24 RW` | 6 | 6 | 6 | same | same |
| `channel fd (anon)` | `NVGPU_IOCTL_CHANNEL_ALLOC_OBJ_CTX` | `c010486c` | `'H' 108 16 RW` | 6 | 6 | 6 | same | same |
| `channel fd (anon)` | `NVGPU_IOCTL_CHANNEL_SET_ERROR_NOTIFIER` | `c018486f` | `'H' 111 24 RW` | 6 | 6 | 6 | same | same |
| `channel fd (anon)` | `NVGPU_IOCTL_CHANNEL_WDT` | `40084877` | `'H' 119 8 W` | 6 | 6 | 6 | same | same |
| `channel fd (anon)` | `NVGPU_IOCTL_CHANNEL_SET_PREEMPTION_MODE` | `4008487a` | `'H' 122 8 W` | 1 | 1 | 1 | same | same |
| `channel fd (anon)` | `NVGPU_IOCTL_CHANNEL_GET_USER_SYNCPOINT` | `8010487e` | `'H' 126 16 R` | 6 | 6 | 6 | same | same |
| `channel fd (anon)` | `NVGPU_IOCTL_CHANNEL_SETUP_BIND` | `c0504880` | `'H' 128 80 RW` | 6 | 6 | 6 | **size 80→104 B (new code c0684880)** | size 80→104 B |
| `as fd (anon)` | `NVGPU_AS_IOCTL_BIND_CHANNEL` | `c0044101` | `'A' 1 4 RW` | 6 | 6 | 6 | same | same |
| `as fd (anon)` | `NVGPU_AS_IOCTL_FREE_SPACE` | `c0204103` | `'A' 3 32 RW` | 0 | 0 | 2 | same | same |
| `as fd (anon)` | `NVGPU_AS_IOCTL_UNMAP_BUFFER` | `c0084105` | `'A' 5 8 RW` | 0 | 3 | 20 | same | same |
| `as fd (anon)` | `NVGPU_AS_IOCTL_ALLOC_SPACE` | `c0204106` | `'A' 6 32 RW` | 4 | 4 | 6 | same | same |
| `as fd (anon)` | `NVGPU_AS_IOCTL_MAP_BUFFER_EX` | `c0284107` | `'A' 7 40 RW` | 132 | 135 | 161 | same | same |
| `as fd (anon)` | `NVGPU_AS_IOCTL_GET_VA_REGIONS` | `c0104108` | `'A' 8 16 RW` | 2 | 2 | 2 | same | same |
| `as fd (anon)` | `NVGPU_AS_IOCTL_GET_SYNC_RO_MAP` | `8010410c` | `'A' 12 16 R` | 1 | 1 | 1 | same | same |


**Roll-up of R36 compatibility (distinct requests / calls in llama-bench):**

| Class | Requests | llama-bench calls | Needed shim |
|---|---|---|---|
| Identical code in R36.5 (and R39.2.1 for nvgpu) | 33 (nvgpu 29 + nvmap 4) | 1 261 | none at ioctl-code level (semantics: 3.1) |
| **Size changed** | 4 (`OPEN_TSG`, `SETUP_BIND`, `NVMAP_IOC_ALLOC`, `NVMAP_IOC_QUERY_HEAP_PARAMS`) | 190 | legacy-size cases, zero-extend |
| nvhost-ctrl (code ok, **no driver in R36**) | 3 (`WAITMEX` 88, `POLL_FD_CREATE` 3, `GET_CHARACTERISTICS` 1) | 92 | emulation driver |
| l3cache | 1 (absent in R36) | 1 | none (tolerated) |

### 3.1 Flags and VA management [MEASURED from the struct dumps]

| Item | Observed (all three runs; llama-bench shown) | R35 kernel | R36.5 nvgpu | Needed |
|---|---|---|---|---|
| `ALLOC_AS` | 1 call: `big_page_size=0`, `flags=0x2` (`UNIFIED_VA`), VA `0x4000000-0x2000000000` | ok | ok (`UNIFIED_VA` kept); `USERSPACE_MANAGED` (bit 0) **never set** | none |
| `ALLOC_SPACE` | 4 calls (deviceQuery/vecadd), 6 in llama-bench: all `flags=0x1` (`FIXED_OFFSET`), `page_size=4096`; reservations `0x4000000+64 MiB`, `0x8000000+3.9 GiB`, `0x100000000+4 GiB`, `0x200000000+30.3 GiB`, then 2x `0x991000000+32 GiB` (VMM reserve, each followed by `FREE_SPACE`) | ok | flag and `vm_area` kept in header | none known; [INFERENCE] same semantics |
| `SPARSE` | 0 calls | - | - | none |
| `MAP_BUFFER_EX` | 161 calls: **161 `FIXED_OFFSET`, 161 inside a prior reservation (0 outside)**, `page_size=4096`, `compr_kind=-1`, `incompr_kind=0` (1x 202 = pitch-linear kind) | ok | see flags below | flags |
| &nbsp;&nbsp;flags 0x905 (132) | `FIXED_OFFSET\|CACHEABLE\|DIRECT_KIND_CTRL\|ACCESS=RW` | ok | `-EINVAL`: bit 8 not consumed | consume bit 8 |
| &nbsp;&nbsp;flags 0xb11 (24) | `FIXED\|IO_COHERENT\|DIRECT_KIND_CTRL\|PLATFORM_ATOMIC\|RW` | ok | `-EINVAL` (bits 4, 8); bit 9 = `SYSTEM_COHERENT` in R36 | consume 4, 8; decide meaning of 9 |
| &nbsp;&nbsp;flags 0x915 (3) | `FIXED\|CACHEABLE\|IO_COHERENT\|DIRECT_KIND_CTRL\|RW` | ok | `-EINVAL` (bits 4, 8) | consume 4, 8 |
| &nbsp;&nbsp;flags 0x901 (1) | `FIXED\|DIRECT_KIND_CTRL\|RW` | ok | `-EINVAL` (bit 8) | consume bit 8 |
| `GET_CHARACTERISTICS` bits | UMD **needs bit 23** (`MAP_DIRECT_KIND_CTRL`): clearing it -> `SIGBUS` at first CUDA call. Bits 1 and 7 cleared: vecadd and llama-bench (VMM) still pass (99.2 / 18.9 tok/s) | reports 1, 7, 23 | bits gone | report bit 23 |

### 3.2 "What if the kernel lacks it?" experiments (userspace emulation on the stock kernel) [MEASURED]

| Experiment | vecadd | deviceQuery | llama-bench (pp64 / tg16 tok/s) | Baseline |
|---|---|---|---|---|
| none | PASS | PASS | 97.2 / 18.3 (traced), ~99.9 / 18.9 | - |
| `/dev/l3cache` open -> ENOENT | PASS | - | 99.9 / 18.9 | tolerated |
| `/dev/nvhost-ctrl` open -> ENOENT | **801 on every call incl. `cudaFree(0)`** | `cudaGetDeviceCount returned 801`, FAIL | not run | **hard dependency** |
| char flags bit 23 cleared | **SIGBUS** | - | - | required |
| char flags bits 1, 7 cleared | PASS | - | 99.2 / 18.9 | not required |

## 4. Is an R35-userland shim on an R36/R39 nvgpu bounded? Go / no-go

Everything the three workloads need, as a finite list (estimates are mine, in pd, **[INFERENCE]**; the code locations are
[SOURCE] in the OE4T tree on build-host):

| # | Shim item | Where (R36 OOT) | pd |
|---|---|---|---|
| S1 | legacy `OPEN_TSG` (`c0084709`): add `case`, zero-extend 8->24 B (`flags=0`, no share) | `nvgpu/.../os/linux/ioctl_ctrl.c` | 0.5 |
| S2 | legacy `CHANNEL_SETUP_BIND` (`c0504880`): 80->104 B, 3 appended **out** u64 (`gpfifo_gpu_va`, `userd_gpu_va`, `usermode_mmio_gpu_va`) + new flag `USERMODE_GPU_MAP_RESOURCES_SUPPORT`: check the old UMD's expectations | `.../ioctl_channel.c:1277` | 1-2 |
| S3 | `MAP_BUFFER_EX`: consume bits 4 and 8 (ignore), define bit 9 handling (platform-atomic vs system-coherent) | `.../os/linux/vm.c:45-90` | 1-2 |
| S4 | report characteristics bit 23 (and optionally 1, 7) | `.../os/linux/ioctl_ctrl.c` | 0.25 |
| S5 | nvmap legacy `ALLOC` (16 B) and `QUERY_HEAP_PARAMS` (40 B): add cases, zero-extend (`numa_nid=0`, `granule_size` unused) | `nvidia-oot/.../nvmap/nvmap_dev.c:385` | 1-2 |
| S6 | **`/dev/nvhost-ctrl` emulation**: `GET_CHARACTERISTICS`, `POLL_FD_CREATE`, `SYNCPT_WAITMEX` over the R36 host1x/`host1x-nvhost` syncpoint API, interoperating with syncpoints that nvgpu hands out via `GET_USER_SYNCPOINT` (6 calls). The A.4 ">=10 pd" holds | new driver (nothing in R36 OOT) | 8-15 |
| S7 | integration: boot loop on a real R36 kernel, vecadd + llama-bench + cuBLAS graphs; rebase per OE4T drop | build-host + board | 3-5 |
| | **Total** | | **~15-26** (central ~18) |

Verdict on the bound: **<= 25 pd holds for the CUDA-compute surface exercised here, with a tail above it**: (a) S2/S6 semantics
cannot be verified without X3 on a real R36 kernel (everything above is header/source reading plus userspace emulation); (b) the
list says nothing about untested paths (CUDA graphs on this userland, cuDNN/TensorRT, NVDEC/NVENC/NVJPG/VIC nodes, `libnvrm_*`
users such as EGL/Wayland, `nvargus`); (c) each item patches NVIDIA code that OE4T rewrites per release, so the cost recurs.

**Recommendation: NO-GO** on keeping R35 libcuda on mainline/R36 as the production path.
- Keep: R35 userland on the stock-5.10 `arch-usb` label and Ubuntu (it works today; 41 ioctls, all served).
- Mainline label: R36 (or 36.4, per A.6) userspace, which matches the R36 nvgpu/nvmap/nvhost ABI by construction.
- Spike trigger (not scheduled): X3 fails in libcuda *and* 36.4 userspace also fails -> do S1-S5 first (~5 pd, they only touch
  nvgpu/nvmap and are testable one at a time) and only then decide on S6, because without S6 CUDA does not initialise at all.
- A cheaper S6 probe that needs no kernel: a userspace `LD_PRELOAD` `open`/`ioctl` shim that fakes `/dev/nvhost-ctrl` (answer
  `GET_CHARACTERISTICS`, return a dummy fd for `POLL_FD_CREATE`, busy-wait on the syncpoint value read through nvgpu for `WAITMEX`).
  It would also tell whether `WAITMEX` is on the correctness path (4 calls per vecadd, 88 per llama-bench).

## 5. Security baseline (read-only, stock boot) [MEASURED]

Raw outputs: `docs/research/benchmarks/probe-x1/probe-x1-traces.tar.gz` (`sec-baseline-{1,2}.txt`). Risk: H = fix before any
network exposure, M = fix with the hardening pass (12-security-posture.md section 7), L = accept/monitor.

### 5.1 CPU, kernel and boot

| Item | Finding | Risk note |
|---|---|---|
| `/sys/devices/system/cpu/vulnerabilities/*` | `spectre_v1`: "Mitigation: __user pointer sanitization"; `spectre_v2`: "Mitigation: Branch predictor hardening, BHB"; **Not affected**: meltdown, spec_store_bypass, mds, l1tf, itlb_multihit, mmio_stale_data, retbleed, srbds, tsx_async_abort, gather_data_sampling, reg_file_data_sampling, spec_rstack_overflow | L. Carmel is not listed as vulnerable by the kernel |
| KPTI | `dmesg`: "kernel page table isolation **forced ON by KASLR**" + "detected: Kernel page table isolation (KPTI)", while sysfs says meltdown "Not affected" (arm64 5.10 behaviour: KASLR forces `unmap_kernel_at_el0`) | L security-wise; **costs syscall/TLB performance** [INFERENCE]. Whether mainline 6.18 also forces KPTI on Carmel is unchecked (`kpti=off` is the knob) |
| KASLR | dmesg "KASLR enabled" at 0.34 s; `_text` = `ffffd5d80a190000` (not the 5.10 default image base); `CONFIG_RANDOMIZE_BASE=y`, `RANDOMIZE_MODULE_REGION_FULL=y`; cmdline has no `nokaslr` | L. `kernel.kptr_restrict=1` only, so root reads `/proc/kallsyms` (163 365 symbols); 12 asks for 2 |
| Cmdline | `root=/dev/nvme0n1p1 rw rootwait ... console=ttyTCU0,115200n8 console=tty0 fbcon=map:0 net.ifnames=0 video=efifb:off` | **No `nospectre_bhb`** on this boot (12 section 3 table cites it; probably the `arch-usb`/older label) |
| Hardening configs (`/proc/config.gz`) | **set**: `STRICT_DEVMEM`, `RANDOMIZE_BASE`, `HARDENED_USERCOPY`, `FORTIFY_SOURCE`, `STACKPROTECTOR_STRONG`, `STRICT_KERNEL_RWX`, `STRICT_MODULE_RWX`, `VMAP_STACK`, `SLAB_FREELIST_RANDOM/HARDENED`, `SHUFFLE_PAGE_ALLOCATOR`, `UNMAP_KERNEL_AT_EL0`, `ARM64_PAN`, `ARM64_SW_TTBR0_PAN`, `ARM64_BTI`, `ARM64_E0PD`, `ARM64_MTE`, `SECCOMP(_FILTER)`, `MODULE_SIG`(+`_ALL`, sha512), `SECURITY_YAMA`, `SECURITY_SELINUX`, `SECURITY_DMESG_RESTRICT`, `DM_VERITY`, `AUDIT`, `OPTEE`/`TEE`. **unset**: `INIT_ON_ALLOC_DEFAULT_ON`, `INIT_ON_FREE_DEFAULT_ON`, `IO_STRICT_DEVMEM`, `MODULE_SIG_FORCE`, `SECURITY_LOCKDOWN_LSM`, `CGROUP_BPF`, `BPF_JIT_ALWAYS_ON`, `BPF_UNPRIV_DEFAULT_OFF`, `SECURITY_APPARMOR`, `IMA`, `EVM`, `DEBUG_LIST`, `PAGE_POISONING`, `SCHED_STACK_END_CHECK`, `GCC_PLUGIN_*`. **also set**: `BPF`, `BPF_SYSCALL`, `BPF_JIT`, `USER_NS`, `KEXEC`, `DEVMEM`, `DEBUG_FS`, `KALLSYMS_ALL`; `PROC_KCORE` unset (no `/proc/kcore`) | M: no heap init, no lockdown, `KEXEC=y` with `kexec_load_disabled=0`, `BPF` + unprivileged userns on |
| `CONFIG_LSM` vs active LSM | compiled `lockdown,yama,loadpin,safesetid,integrity,selinux,bpf`; **active: `capability,yama,selinux`** (`/sys/kernel/security/lsm`). `DEFAULT_SECURITY_SELINUX=y` but `/sys/fs/selinux/enforce` = **0** (permissive, no policy [INFERENCE]); no AppArmor; **no lockdown** (`/sys/kernel/security/lockdown` absent, `SECURITY_LOCKDOWN_LSM` unset) | M: effectively DAC-only + Yama `ptrace_scope=1` |
| Kernel lockdown | **not available / not active** | M (root can write `/dev/mem`-class interfaces subject only to `STRICT_DEVMEM`; kexec/modules open) |
| Module signing | `MODULE_SIG=y`, `MODULE_SIG_FORCE` unset, `sig_enforce=N`; `nvgpu.ko` (2.5 MB, used by 16) is a module signed by "Build time autogenerated kernel key"; `nvmap` (57 users) also a module; 80 modules loaded | M: unsigned module loads are allowed (taint only) |
| `/dev/mem` | `crw-r----- root:kmem`, `/dev/kmem` absent, `STRICT_DEVMEM=y` (1-byte read of phys 0 as root: 0 bytes), `IO_STRICT_DEVMEM` unset | L-M (this is the interface `nvbootctrl` tries; see MainlineKernel's evidence) |
| debugfs | mounted `rw,nosuid,nodev,noexec` at `/sys/kernel/debug` (`CONFIG_DEBUG_FS=y`) | M: nvgpu/nvhost debugfs knobs are root-reachable |
| sysctls | `kptr_restrict=1`, `dmesg_restrict=1`, `randomize_va_space=2`, `yama.ptrace_scope=1`, `unprivileged_bpf_disabled=1`, `bpf_jit_harden=0`, `perf_event_paranoid=2`, `kexec_load_disabled=0`, `modules_disabled=0`, `mmap_min_addr=32768`, `fs.protected_{symlinks,hardlinks,fifos,regular}=1/1/1/2`, **`kernel.sysrq=1`**, `suid_dumpable=2`, `user.max_user_namespaces=123653` (no `unprivileged_userns_clone` knob) | M: sysrq fully enabled, userns open to all, `bpf_jit_harden=0` |
| UEFI Secure Boot | `SecureBoot=0`, `SetupMode=1` (efivars); EDK II v2.70 | M: no verified boot chain; reversible to enable later with module signing (12 section 7) |
| OP-TEE | kernel driver: **"optee: revision 3.22 (eb8130c7)"**, dynamic shared memory on; DT `linaro,optee-tz` over `smc`; `nv-tee-supplicant.service` active; `nvidia-l4t-optee` 35.6.5-20260701022834. Trusty DT node present but `status=disabled` | M: OP-TEE 3.22 is old; NVIDIA ships it as a blob, updated only by reflash |
| ARM Trusted Firmware | **no version string is exposed to the OS**: `psci: PSCIv1.1 detected in firmware`, "SMC Calling Convention v1.2", `SMCCC: SOC_ID jep106:036b:0019 Revision 0x00000102`, "Trusted OS migration not required"; `nvbootctrl`: both slots `normal`, bootloader version string `0.0.2` (capsule status 0). Serial-boot logs were not consulted | unknown: ATF/MB1/MB2/UEFI come from the flashed BSP only; `dmesg | grep -i -E 'atf|arm-trusted'` is empty |

### 5.2 Device access, network, accounts

| Item | Finding | Risk note |
|---|---|---|
| NVIDIA nodes | `/dev/nvmap`, `/dev/l3cache`, all `/dev/nvhost-*` and `/dev/nvgpu/igpu0/{as,channel,ctrl,power,tsg}`: `root:video 0660` (udev `99-tegra-devices.rules`); `ctxsw`, `dbg`, `prof*` (and `nvhost-{ctxsw,dbg,prof*}-gpu`): `root:debug 0660`; `sched`/`nvhost-sched-gpu`: `root:root`; `nvsched` `root:video 0640`; `tegra-nvvse-crypto` `root:root 0600`, `tegra-crypto` `root:crypto` | M: **any member of `video` gets the whole 41-ioctl GPU/nvmap surface** (section 3) |
| `user` groups | `adm, sudo, audio, video, render, gdm, docker, weston-launch`; **not** in `debug` (hence `igpu0/prof` EACCES), `kmem`, `crypto` | `video`+`render` needed for CUDA; `docker`+`sudo` = root |
| World-writable device | `/dev/nvsciipc` `crw-rw-rw- root:root` (234:0) is the only unexpected one | M: NVIDIA SCI IPC reachable by any local user/container [INFERENCE: CUDA does not open it] |
| SUID | standard set plus `pkexec`, `pppd`, `mount.nfs`, `tegra/weston/weston-launch` | L-M: drop `pppd`, `pkexec` if unused |
| Listening ports (`ss -ltnup`) | TCP: **22 sshd** (0.0.0.0, ::), **111 rpcbind** (0.0.0.0, ::), 53 `systemd-resolved` (127.0.0.53). UDP: 5353 + 2 random `avahi-daemon`, 111 rpcbind, 67 `dhcpd` (bound to `l4tbr0` 198.51.100.0/24 only, USB device mode), 53 stub | M: rpcbind (and `nfs-client.target`) unnecessary; avahi unnecessary on a server. `eth0` also has two **global IPv6** addresses (`2a01:e0a:...`): 22 and 111 are reachable from outside if the router forwards IPv6 [INFERENCE] |
| Firewall | `iptables -P INPUT ACCEPT`, `FORWARD DROP` (Docker chains only); no `ufw`, no `nft` | M: no host firewall |
| `sshd -T` | `passwordauthentication yes`, `pubkeyauthentication yes`, `permitrootlogin without-password`, `kbdinteractiveauthentication no`, `permitemptypasswords no`, `x11forwarding yes`, `allowtcpforwarding yes`, `maxauthtries 6`, `logingracetime 120`; no `AllowUsers`; OpenSSH_8.2p1 Ubuntu-4ubuntu0.13; 2 authorized keys (`user@fedora`, `xavier-agent@mac`) | **H: password login is on, and the account password is documented in `AGENTS.md` section 0.0 and stored as MD5-crypt (`$1$`)**; disable `PasswordAuthentication` once key access is confirmed (not done: read-only session) |
| sudoers | `/etc/sudoers.d/90-user-nopasswd`: `user ALL=(ALL) NOPASSWD:ALL`; `%sudo`, `%admin` full | M by design (agent access); any `user` compromise = root |
| Docker | `docker.service` active, `dockerd -H fd://`, socket `/var/run/docker.sock root:docker 0660`; **no TCP 2375/2376**; `daemon.json`: `default-runtime: nvidia` only; no containers present (`docker ps -a` empty); no userns-remap | M: `docker` group = root; `nvidia` default runtime hands every container the GPU nodes |
| Accounts | UID 0 `root`, UID 1000 `user` only; `user` has a password hash set; no empty passwords | see sshd row |
| Services enabled | `avahi-daemon`, `bluetooth`, `rpcbind`, `nfs-client.target`, `nvargus-daemon`, `nvfancontrol`, `nvpmodel`, `docker`, `ssh`, `nv-tee-supplicant`, `nv-l4t-usb-device-mode` | L-M: trim bluetooth/avahi/rpcbind on the server image |
| Patch state | `apt list --upgradable` = **9** (`distro-info*`, `update-manager*`, `ubuntu-pro-client`/`ubuntu-advantage-tools`, `wireless-regdb`): no kernel, openssh, libc, openssl, sudo or docker packages pending; apt lists dated 2026-11-10/11 (so the count is current as of the last `apt update`, which I did not run); `unattended-upgrades` not installed; nothing upgraded | L for userland; **the kernel is the debt** (12 section 0: 6 142 CVEs affect 5.10.216) |

## 6. What this changes for the plan

- 09 Addendum A.4: replace the "three independent ABI breaks, two certain, two unverified" paragraph by this section's list:
  **five certain** (OPEN_TSG/SETUP_BIND/nvmap sizes, map flags bits 4/8/9, bit 23 reporting, `/dev/nvhost-ctrl` absent) and **zero
  pending on managed VA**, shim 15-26 pd instead of "unknown, 3-10 pd for mm core".
- Experiment X1 is closed. X2-X5 are unchanged. Cheap follow-up that stays on the stock boot: the userspace `nvhost-ctrl` fake
  (section 4) answers whether S6 can be avoided.
- 12-security-posture.md section 8 open item "Carmel KPTI need and KASLR seed" is answered (5.1): KPTI forced on by KASLR,
  KASLR enabled; the `nospectre_bhb` cmdline claim does not hold for the running label.

## 7. Reproduce and artifacts

`docs/research/benchmarks/probe-x1/probe-x1-traces.tar.gz` (53 KB): `traces/{dq,va,lb}.<pid>` (strace output, 3 runs), `traces/{dq,va,lb}.log` (struct dumps
from the `ioctl` wrapper), `traces/{names,r36,r39}.tbl` (code -> name tables), `shim.c` / `shim2.c` (wrappers), `t.cu` / `t2.cu`
(vector-add; `t2` prints each call's error code), `gen_names.sh` / `gen2.sh` (table generators; run on the board against the headers),
`an.py` / `logs.py` (histogram and struct decode), `sec.sh` / `sec2.sh` + `sec-baseline-{1,2}.txt` (security session).
Build: `gcc -shared -fPIC -o ioctlshim.so shim.c -ldl`; run:
`X1_LOG=out.log LD_PRELOAD=$PWD/ioctlshim.so cuda12-env strace -f -ff -yy -e trace=openat,ioctl,mmap,close -s 64 -o tr ./vecadd`.
