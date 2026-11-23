# R38 — DLA (mode) on the mainline L4 stack: driver exposed, `cudlaDeviceGetCount` = 2

Date: 2026-11-23. Board: `xavier-board`, kernel **6.18.63-xavier3-gpu** (OOT NVIDIA R36.5 stack), Arch ARM.
Status: **driver + device discovery WORKS on a dedicated boot label**; DLA *inference* is not yet proven (needs a
`.nvdla` loadable; TensorRT 10.4 rejects `t194` in its DLA SRAM setup, CU11).

## 1. What was missing

| Piece | State before | Now |
|---|---|---|
| Device tree | stock DTB has no `nvdla0`/`nvdla1` nodes | experimental DTB with the two nodes, kept as a separate file and a separate extlinux label |
| Kernel module | `nvhost-nvdla.ko` built in the OOT tree but **not shipped** (not a dependency of the shipped compute roots) | built for `6.18.63-xavier3-gpu`, signed, installed, **autoloaded by udev** |
| Userspace | `libcudla.so.1` present (CUDA 12.2) but zero devices | `cudlaDeviceGetCount` = 2 |

## 2. DTB: `tegra194-p2972-0000-dla.dtb`

Built with the repo's `container-build.sh dla-dtb` (no source or build tree change, no change to the default
artifacts): the baseline DTS is preprocessed, the derived DTB gets the `nvdla0@15880000`/`nvdla1@158c0000` nodes
(the same `nvidia,tegra194-nvdla` compatible as downstream t194), padded to 64 KiB, and `fdtput -r` proves the rest
is identical to the baseline DTB (the script refuses otherwise).

| Artifact | sha256 | size |
|---|---|---|
| baseline padded DTB (deployed by L4) | `5d730ef7045e235554778c29a3a60f4e7d4e01d909699e1dccd7140700d405b8` | 193950 |
| experimental DLA DTB | `4a2eea725c32472ae6bb4e59d341bb65e56df9feae78863e34709db220cdcb41` | 194482 |

Staged on the board as `/boot/omarchy/mainline-6.18.63-xavier3-gpu/tegra194-p2972-0000-dla.dtb`.

## 3. Boot label

`xavier_os/scripts/usb/apply_extlinux_label.sh --target mainline-l4-dla` renders a managed block that is **identical to
L4 except `FDT`**: same `LINUX` Image, same `APPEND` (same `video=HDMI-A-1:e` extra arg), never DEFAULT. Marker
prefixes `xavier-arch-mainline-dla-L4` so block matching cannot confuse them with the L4 block.

```
6 = arch-mainline-L4-dla
```

DEFAULT stays `arch-mainline-L4`; the DLA label is reached only with the serial digit. Menu labels are now 0-6.

## 4. Module

- Source: OOT `drivers/video/tegra/host/nvdla/` (GPL-2.0, `nvhost-nvdla.ko`), already built in the xavier3 OOT tree
  (`vermagic 6.18.63-xavier3-gpu SMP preempt mod_unload aarch64`).
- The compute tarball did not carry it: `nvhost-nvdla` is not in the dependency closure of the shipped roots. Fixed in
  `xavier_os/kernel-mainline/container-build.sh` (`oot_compute_set` now lists `nvhost-nvdla`).
- Signed with the board's key (`scripts/sign-file sha512 xavier-module-signing.pem xavier-module-signing.pem.crt`):
  signer **Xavier mainline module signing**, `sig_key 6D:EE:40:D2:12:28:02:48:32:BE:2E:D1:07:09:D2:02:C4:07:44:C4`
  (`CONFIG_MODULE_SIG_FORCE=y` refuses anything else).
- Installed at `/lib/modules/6.18.63-xavier3-gpu/updates/drivers/video/tegra/host/nvdla/nvhost-nvdla.ko`, `depmod -a`.
  The driver has `MODULE_DEVICE_TABLE(of, …)`, so udev autoloads it when the DT nodes appear.

## 5. Evidence (2026-11-23)

Boot 1 — manual `modprobe`, serial pick `6` at 17:01:22 (menu prompt `Press 0-6`), board up at ~54 s:

```
[  212.761427] nvdla 15880000.nvdla0: syncpt_unit_base 60000000 syncpt_unit_size 400000 size 1000
[  212.770530] nvdla 158c0000.nvdla1: syncpt_unit_base 60000000 syncpt_unit_size 400000 size 1000
```

Boot 2 — no manual step, same label, **autoload at 21.4 s**:

```
[   21.475574] nvdla 15880000.nvdla0: syncpt_unit_base 60000000 syncpt_unit_size 400000 size 1000
[   21.487384] nvdla 158c0000.nvdla1: syncpt_unit_base 60000000 syncpt_unit_size 400000 size 1000
lsmod: nvhost_nvdla 106496 0   (host1x_nvhost, host1x, nvhwpm loaded)
/dev/nvhost-ctrl-nvdla0, /dev/nvhost-ctrl-nvdla1
```

`cudla` probe (`gcc -I/usr/local/cuda-12.2/include … -lcudla`):

```
cudlaDeviceGetCount status=0 count=2
```

Retry counter after the boot (`retry_counter_read.sh`): `RETRY_COUNT_A=3` (verify ran; nothing locked).

## 6. Open

- **Inference**: needs a loadable. `cudlaModuleLoadFromMemory` consumes a `.nvdla` blob; the only builder on this stack
  is TensorRT, which fails for `t194` (CU11: TRT 10.4 DLA SRAM setup; 10.3 config). Until that is fixed the honest
  claim is *device discovery*, not inference.
- DLA only exists under the `arch-mainline-L4-dla` label (by design: the stock DTB has no nodes; the DEFAULT keeps the
  validated DTB).
- Camera (argus/V4L2), PVA, OFA in Z02 are still untested.

## 7. Repro

```bash
# DTB (build-host, in the build container)
KVER=6.18.63 PROFILE=gpu bash xavier_os/kernel-mainline/container-build.sh dla-dtb

# label (board, root)
apply_extlinux_label.sh add --target mainline-l4-dla \
  --kdir /boot/omarchy/mainline-6.18.63-xavier3-gpu --krel 6.18.63-xavier3-gpu \
  --extra-args 'video=HDMI-A-1:e' --partuuid a0000000-0000-4000-8000-000000000012

# module (build-host → board)
scripts/sign-file sha512 xavier-module-signing.pem xavier-module-signing.pem.crt nvhost-nvdla.ko
install -D -m644 nvhost-nvdla.ko /lib/modules/6.18.63-xavier3-gpu/updates/drivers/video/tegra/host/nvdla/
depmod -a 6.18.63-xavier3-gpu

# check
ls /dev/nvhost-ctrl-nvdla*; cudlaDeviceGetCount  # → 2
```
