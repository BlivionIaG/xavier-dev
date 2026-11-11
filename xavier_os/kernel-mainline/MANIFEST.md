# MANIFEST — mainline kernel track (built on build-host, 2026-11-11, nothing installed or booted)

Builder: build-host (x86_64 Fedora 44, 8 cores), docker image `xavier-mainline-build:ubuntu24.04` (Ubuntu 24.04, aarch64-linux-gnu-gcc 13.3,
pahole 1.25), container `--cpus 4 --memory 8g`, `-j6`. Everything under `~/xavier-build/mainline/` on build-host
(`out/<KVER>-<profile>/` holds the artifacts and the raw logs quoted below). Recipe: `README.md`; pins: `versions.env`.

## 1. Kernel versions (kernel.org `releases.json`, checked 2026-11-11)

| line | version | released | role | tarball sha256 (verified: PGP detached sig by Greg KH `647F 2865 4894 E3BD 4571 99BE 38DB BDC8 6092 693E` over the .tar **and** `sha256sums.asc`) |
|---|---|---|---|---|
| stable (latest) | **7.3.4** | 2026-11-10 | canary (`KVER_CANARY`); 7.2.15 is already EOL | `b11b6df8295e8e991ff040b71aaa4994a8b55caa23b6b092907f195b5840fd1f` |
| longterm (newest) | **6.18.63** | 2026-11-10 | production (`DEFAULT_KVER`) | `81764a545072d160748beff4d9de2e7d95aa9f16e8261110288f067a2cc61d71` |

## 2. Per-version results (patches, OOT, blockers) — see §5 for timings/hashes

| KVER | profile | kernel patches | config check | kernel build | OOT (R36.5 + 15+3+2+11 patches) | blockers |
|---|---|---|---|---|---|---|
| **6.18.63** | boot | `series.boot` 10 patches, all apply (offsets only) | 379+ symbols landed | **built, E1-booted by Main** (§5) | n/a (no OOT in this profile) | first attempt failed late: `xusb.bin` missing because `fetch.sh` had not been re-run after the firmware step (fixed; resumed) |
| **6.18.63** | gpu | `series.gpu` 15 patches, all apply | 398 symbols landed (hardening incl.) | built (§5) | **OOT patches (all 31) apply with zero fuzz.** Triage build on a `modules_prepare` tree: `nvgpu.ko`, `nvmap.ko`, `host1x.ko`, `host1x-nvhost.ko`, `host1x-fence.ko`, `nvhwpm.ko`, `mc-utils.ko`, `ivc_ext.ko`, ... compile **with zero errors, zero code changes** (modpost "undefined" warnings only because `Module.symvers` was absent). `nvidia.ko` (nvdisplay) stops only on 3 symbols (`del_timer_sync` x51, `hrtimer_init`, `sys_close`): these are conftest false negatives caused by the missing `Module.symvers` (`NV_IS_EXPORT_SYMBOL_PRESENT_*` reads it), not real drift. **Final OOT build against the full kernel build is pending.** | none known; needs full kernel tree |
| **7.3.4** | boot | `series.boot` 10 patches apply after 2 rebases (see §8) | 379 symbols landed (after per-series fragment `hardening-kmalloc-7.3`) | built (§5) | n/a | none known |
| **7.3.4** | gpu | `series.gpu` 14 patches apply (nixos-0001 defconfig patch dropped: hunk gone, redundant); DTB builds (128454 B) | config check passes | built (§5) | not yet attempted (needs kernel build for `Module.symvers`; error categories to be recorded here) | forward-port work packages unknown until OOT compile |

R35.6.5 `public_sources` OOT route: **not attempted by design** (research 09/11: 5.10-only nvhost).

## 3. Out-of-tree sources pinned

OE4T `nvidia-kernel-oot` `3428d01926de97ca8b0f25fe6edd9c76e19472a1` (branch `wip-r36.5-6.18`; submodule gitlinks in `patches/oot/README.md`).
Third-party patch origins: CybrixSystems/armbian-build `b673d05018528b6735408bd777f4e3bf33d5becf`, AkosSeres/jetson-nixos `5c52fee368f63e165e7536fc41394654c9eaf0b8`.
NVIDIA R35.6.5 `public_sources.tbz2` was **not** used for the OOT part (5.10-only nvhost; documented dead end, research 09 §3 / `patches/oot/README.md`).
XUSB firmware embedded in the Image: linux-firmware `bdeb9f0f93f18d10b281217e66e81838527ce55a` `nvidia/tegra194/xusb.bin` sha256 `adcba419d22f453a7d79ba3df302e452aa24f917dce02cefd033de2e5fa54885`.
Module-signing cert fingerprint (public; key stays on build-host `~/xavier-build/mainline/keys/modsign/`, 0600): `sha256 69:2C:67:CD:6E:5A:DD:19:BA:6F:EF:BA:87:DE:06:38:DC:C4:10:9E:3E:A3:5B:2C:E1:49:CE:A5:97:C4:55:D2`.

## 4. Hardening symbols (check-config.sh output per build)

`check-config.sh` verified every symbol of `fragments/40-hardening.config` (init_on_alloc, INIT_STACK_ALL_ZERO, ZERO_CALL_USED_REGS, KSTACK offset, LIST_HARDENED, SLAB_FREELIST_*/SLAB_BUCKETS, HARDENED_USERCOPY, FORTIFY, STACKPROTECTOR_STRONG, VMAP_STACK, RWX, KASLR, SW_TTBR0_PAN, BHB mitigation, DEBUG_WX, KFENCE, RANDSTRUCT_NONE, BPF_UNPRIV_DEFAULT_OFF, BPF_JIT_ALWAYS_ON, DMESG_RESTRICT, YAMA, LANDLOCK, LOCKDOWN_LSM, no KCORE/KEXEC, MODULE_SIG+SHA512, AF_ALG types =m, no NF_TABLES_BRIDGE/SCTP/TIPC/RDS/L2TP/ATM/AX25) as landed on **6.18.63 gpu (398 symbols) and boot (429 incl. tegra-only), 7.3.4 boot (379)**; 6.18 uses `RANDOM_KMALLOC_CACHES`, 7.3 `KMALLOC_PARTITION_CACHES`+`_RANDOM` (symbol renamed: found by the check). Deviations from report 12: `CRYPTO_USER_API_*` are `=m`, bridge nft off (as requested); MODULE_SIG_FORCE=y per build (`97-modsig.config`, `MODULE_SIG_FORCE=0` to disable); `IO_STRICT_DEVMEM` unset, `DEVMEM=y` kept for `nvbootctrl` [INFERENCE: from `strings`, research 03 s5, not traced on mainline]. Raw logs: `out/<KVER>-<profile>/check-config.log`.

## 5. Artifacts (sha256), timings, disk

All four kernel builds finished (build-host, `-j6`, container `--cpus 4`, `TEGRA_ONLY=1`; gpu profile `TRIM_DGPU=1`). Artifacts live in `~/xavier-build/mainline/out/<KVER>-<profile>/` (not in git). `KREL` is `<KVER>-xavier1`. `Image` is the raw (uncompressed) arm64 Image with `xusb.bin` built in; the DTB is `tegra194-p2972-0000.dtb`, padded by 64 KiB (`dtc -p 65536`, dts-equivalence checked) plus `…unpadded.dtb`.

| out/ dir | file | bytes | sha256 |
|---|---|---|---|
| 6.18.63-boot | `xavier-mainline-boot-boot-6.18.63-xavier1.tar.zst` | 15637064 | `ec93ef125b4eb41c8ef388ab56b6476a36e8964c4d83ffa18692f25ea322e0d9` |
| 6.18.63-boot | `xavier-mainline-boot-modules-6.18.63-xavier1.tar.zst` | 14137733 | `81f974bc7c22f1f096a1d546d26dd8512779a96060ee0dd998e8474ab26f02a8` |
| 6.18.63-gpu | `xavier-mainline-gpu-boot-6.18.63-xavier1.tar.zst` | 15627246 | `e49df67008976cf62b72b4bb28a85efc521bd4941335be87953ef777449eed87` |
| 6.18.63-gpu | `xavier-mainline-gpu-modules-6.18.63-xavier1.tar.zst` | 13111939 | `2f8c844a82cef20ff2a0dbbd0982cd5e2cc6570b36e2ea2a25d8777fe1ca86fd` |
| 7.3.4-boot | `xavier-mainline-boot-boot-7.3.4-xavier1.tar.zst` | 15643059 | `1f074ef6acc72292d5163b50ac56827f87704a57bf6bde9b6b6788423db77f5c` |
| 7.3.4-boot | `xavier-mainline-boot-modules-7.3.4-xavier1.tar.zst` | 15959970 | `c5c486c3150402b5b7dd2556adce894350d37d43f58a1c1b41b59c9c98485a0a` |
| 7.3.4-gpu | `xavier-mainline-gpu-boot-7.3.4-xavier1.tar.zst` | 15652018 | `1c93a62f8f8eca64f4751256d22722ec3d01c8e0ab3ca48ba702f12de09e0acd` |
| 7.3.4-gpu | `xavier-mainline-gpu-modules-7.3.4-xavier1.tar.zst` | 14865415 | `49b381e20cce35e39c9b6ab09fab251d1ffa634cc2183a2519fc8447c0ffcdd6` |

Image sizes/sha256 (raw `boot/Image-<KREL>` inside the boot tarballs): 6.18.63-boot 48069120 B `1f1a257d2e8d3e2326bf492d2fbb9ea4e72e41fcb9faddb7a56faf4285f32357`; 6.18.63-gpu 48069120 B `7b368a4207a2c8c74160fdf42c59a3d6019355eb1ba99560623876ed9921e04c`; 7.3.4-boot 48712192 B `6944eb5054fff9b1a37c35a509fe9311957921a656c0de124365f6ecf3fc29e1`; 7.3.4-gpu 48712192 B `ddd69d7af543345ea1c7d530cb703bf8bc007564aa9a8e9bb6e698dc623b99b9`.

| profile | kernel+dtb+modules (`timings.txt`) | padded DTB (`dtb-padding.txt`) | check-config | modules dir | build tree |
|---|---|---|---|---|---|
| 6.18.63 boot | 1665 s (resumed run: the first run died at the missing `xusb.bin` after ~1.7 h of compiling) | 128231 -> 193767 B (+65536) | 429 symbols, all landed | 71 MB | 8.4 GB |
| 6.18.63 gpu | 3773 s (+22 s `modules_prepare`) | 128414 -> 193950 B | 452, all landed | 66 MB | 7.6 GB |
| 7.3.4 boot | 4287 s | 128271 -> 193807 B | 431, all landed | 81 MB | 9.0 GB |
| 7.3.4 gpu | 3931 s | 128454 -> 193990 B | 454, all landed | 75 MB | 8.2 GB |

`check-config.log` NOTE common to all: `CONFIG_USB_XHCI_TEGRA` wanted `=m`, resolved `=y` (the built-in firmware variant needs it built in).
**E1 result (Main, `docs/research/omarchy-port/14-e1-mainline-boot.md`): the 6.18.63 boot-profile Image booted on the board.**

OOT_PLACEHOLDER

## 6. UAPI comparison for the userland-compatibility question (R35.6.5 vs R36.5 vs R39.2.1)

Tool: `tools/uapi-diff.py` (compiles a probe against each tree's headers, compares encoded ioctl numbers = direction/magic/nr/**argument size**, plus struct body text). Raw output: `results/uapi-diff-*.txt`.
* **nvgpu ioctls:** R35.6.5 156, R36.5 168, R39.2.1 184. R35 -> R36.5: 0 removed, 12 added, **3 changed encoding**: `NVGPU_GPU_IOCTL_OPEN_TSG` arg 8 -> 24, `NVGPU_IOCTL_CHANNEL_SETUP_BIND` 80 -> 104, `NVGPU_PROFILER_IOCTL_FREE_PMA_STREAM` 0 -> 12. R39.2.1 vs R35: 28 added, 4 changed (the same 3 + `CHANNEL_ALLOC_GPFIFO_EX` same size, text change); 12 argument structs differ textually.
* **nvmap/nvhost ioctls (76 / 78 / 76):** R35 -> R36.5: 2 added, **5 changed encoding**: `NVMAP_IOC_ALLOC` 16 -> 20 (appended `s32 numa_nid`), `GET_SCIIPCID`/`HANDLE_FROM_SCIIPCID` 24 -> 32, `PARAMETERS` 64 -> 72, `QUERY_HEAP_PARAMS` 40 -> 48. R39.2.1: `NVMAP_IOC_ALLOC` 32 (+`u64 va`), and **removes** `NVMAP_IOC_CACHE_LIST`, `GET_HEAP_SIZE`, `SET_TAG_LABEL`.
* **Consequence:** an R35 userland (`libnvrm_mem`, `libnvrm_gpu`, libcuda 11.4/12.2-compat) sends the old cmd numbers; both R36.5 and R39.2.1 nvmap/nvgpu dispatch on the full cmd (`switch (cmd)` in `nvmap_dev.c`) so those calls fail with `-ENOTTY`. Layout changes are append-only, so a kernel-side compat shim (accept the legacy cmd, zero-fill the new tail) for the 5 nvmap + 3 nvgpu ioctls is a small, bounded work package; alternatively use R36 userland (what jetson-nixos/Cybrix do). R39.2.1 additionally drops 3 nvmap ioctls R35 may use [INFERENCE: not checked against libcuda's actual call set].

## 7. R39.2.1 nvgpu trial rebase (time-boxed)

Sources located and cloned (shallow) on build-host `src/ref/`: nvgpu `gitlab.com/nvidia/nv-tegra/tegra/kernel-src/linux-nvgpu` `l4t/l4t-r39.2.1` @ `fc23d33512d3bf1361b201e31406c47762102429`; nvidia-oot `gitlab.com/nvidia/nv-tegra/linux-nv-oot` `l4t/l4t-r39.2.1` @ `e71bacb7c611f880c5f341263967f13de54de3a9`; R36.5 nvgpu `OE4T/linux-nvgpu` `l4t/l4t-r36.5` @ `a4145c7b`. R39.2.1 nvgpu still has `hal_gv11b*` and `CONFIG_NVGPU_SUPPORT_GV11B := y` (GM20B/GP10B HALs are gone, GV11B/GA10B/GA100/GB10B/GB20C present). Delta vs the R36.5 nvgpu gitlink: **2324 files / ~551k changed lines** (new `nvsched/`, multimedia, VM sched ioctls). **The build trial itself was not run** (it needs a finished 6.18 kernel build tree for `Module.symvers` and the R39 nvidia-oot + hwpm + nvsched swapped into the superproject layout); no drift counts to report. Next step: after `6.18.63 gpu` finishes, copy `src/nvidia-kernel-oot` replacing `nvgpu/`+`nvidia-oot/` with the R39.2.1 trees and run `make nvidia-oot nvgpu` with the same make args as `oot_make` (skip nvdisplay).

## 8. Drift log (fixes written by us)

* **Linux 7.3.4:** `cybrix-0009` (EMC ICC floor) rebased: ICC callback renamed `tegra186_emc_icc_set_bw()`, include context moved (`patches/linux/7.3/cybrix-0009-...`). `nixos-0004` (stmmac TX defaults): `include/linux/stmmac.h` hunk context (`u8 host_dma_width` etc.). `nixos-0001` (arm64 defconfig) dropped: hunk gone and redundant. Other stmmac patches (`cybrix-0011`, `nixos-0004/0006`) apply with offsets up to +429 lines in `stmmac_main.c` (heavy refactor in 7.x): **semantic review and a compile on real hardware paths still required**.
* **Linux 6.18.63:** all patches apply unchanged (offsets <= 25 lines).
* **OOT on 6.18.63:** no source changes needed for nvgpu/nvmap/host1x/nvhost/hwpm (zero compile errors); nvdisplay needs the real `Module.symvers` (not a source fix). No OOT drift patches exist yet (`patches/oot/6.18`, `patches/oot/7.3` are empty).
* **Recipe fixes found while building:** `fetch.sh` must run before the first build (firmware); never `rm -rf` the tool dir under a running chain; OOT conftest false negatives on trees without `Module.symvers`.

## 9. E2 variant (prepared 2026-11-11, nothing booted; report `docs/research/omarchy-port/15-e2-prep.md`)

* **E2a needs no new kernel**: the display DT (display-hub, dpaux, sor0/1/2, hda, HDMI ddc/hpd/supply) is already in the E1 DTB and the display/HDA drivers are already `=m` in the E1 config. A `VARIANT=e2` DTB build is byte-identical to E1 (`dtb` step: unpadded sha256 `40dd7f29…bd0`; padded `cb9ffc1d…a4be2f`, 65536 B free). E2a reuses `Image-6.18.63-xavier1` + its modules; only the cmdline (label `arch-mainline-L2`) and the key rootfs overlay change.
* **E2b (optional): `-xavier2`** = `xavier-0001-net-stmmac-dwc-qos-take-the-MAC-from-chosen-nvidia-ether-mac.patch` (`patches/linux/6.18/`, listed in `series.boot-e2`): `tegra_eqos_probe()` takes the MAC from the string property `/chosen/nvidia,ether-mac` (UEFI) when `res->mac` is zero, instead of letting `stmmac_check_ether_addr` invent a random one. Recipe: `VARIANT=e2 XAVIER_LOCALVERSION=-xavier2 KVER=6.18.63 PROFILE=boot ./build.sh all` (work dirs `6.18.63-boot-e2`, refuses `-xavier1`). Cost [INFERENCE from the E1 run: ~28 min at 4 cpus + modules]; not run.
* **Verified off-board on build-host (`~/xavier-build/E2Prep/`)**: the patch applies with **zero fuzz** after the 10 `series.boot` patches; `dwmac-dwc-qos-eth.o` compiles with **no warnings** (`./build.sh objects`) and contains the string `nvidia,ether-mac`; `check-config.sh`: 429 requested symbols checked, all landed; `config-6.18.63-xavier2` differs from `-xavier1` only in `CONFIG_LOCALVERSION`; `modules_prepare` 14 s. **Not done**: the 7.3.4 apply of the patch (the build-host host has no `patch`), a full `-xavier2` build, any boot.
* **Recipe additions**: `VARIANT` (extra series `series.<profile>-<VARIANT>`, `TAG=<KVER>-<profile>-<VARIANT>`; the `prep` stamp of plain builds is unchanged) and the `objects` step (`OBJS=...`).
* **Not shipped, documented in report 15**: DT `assigned-clock-rates` for the EMC (a failing `of_clk_set_defaults()` fails the EMC probe and defers every interconnect consumer); a DT HDMI patch (stock and mainline agree on HPD gpio M2, DDC bus, supplies); a `supports-cqe` delete for `mmc@3460000`.
