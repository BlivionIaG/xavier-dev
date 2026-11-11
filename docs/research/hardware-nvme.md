# NVMe SSD in the Xavier (hardware + health)

Measured 2026-11-11 on `xavier-board` (L4T R35.6.5, kernel 5.10.216-tegra) with
`smartctl 7.1`. Raw output: `docs/research/state-snapshots/nvme-kioxia-exceria-g2-smart-20261111.txt`.

## Drive

| Field | Value |
|---|---|
| Model | KIOXIA EXCERIA G2 SSD (PCI `1e0f:0009`, rev 01) |
| Serial / firmware | `<NVME_SERIAL>` / `ECFA17.1` |
| Capacity | 500,107,862,016 B (500 GB, 465.8 GiB), 1 namespace, 512 B LBA |
| Interface | NVMe on the M.2 slot, `0000:01:00.0` |
| PCIe link | **Gen3 x4**: `current_link_speed` = `max_link_speed` = 8.0 GT/s, width 4/4 (link is not degraded) |
| Power states | PS0 7.69 W, PS1 6.18 W, PS2 5.42 W (non-operational PS3/PS4) |
| Temp thresholds | warning 72 C, critical 90 C |
| Layout | one ext4 `APP` partition `/dev/nvme0n1p1` (`/`), grown to the whole disk by `scripts/post-install/grow_rootfs.sh` |

UEFI sees it as `Boot0001 UEFI KIOXIA-EXCERIA G2 SSD <NVME_SERIAL> 1` (first in `BootOrder`).

## Health at the time of measurement

| SMART item | Value | Reading |
|---|---|---|
| Overall assessment | PASSED | |
| Critical warning | 0x00 | none |
| Available spare / threshold | 100% / 5% | fine |
| Percentage used | 0% | new drive |
| Media and data integrity errors | 0 | fine |
| Error log (`Log 0x01`) | "No Errors Logged" | the header counter `Error Information Log Entries: 256` has no matching entries |
| Temperature | 54 C | idle, under the 72 C warning |
| Data written / read | 254 GB / 130 GB | mostly our flashes and rootfs copies |
| Power on hours | 42 | |
| Power cycles / **unsafe shutdowns** | 107 / **89** | see below |

**Unsafe shutdowns (89 of 107 power cycles):** [INFERENCE] these come from the
repeated hard power-offs and recovery-mode cycles during the 2026-08 to 2026-11 boot
debugging, not from drive trouble. Media errors stay at 0 and the filesystem
mounts cleanly. Re-check after a few weeks of normal use: if the unsafe-shutdown
count keeps rising without hard power-offs, investigate the power supply.

## How to re-check

```bash
ansible-playbook ansible/playbooks/base.yml      # installs smartmontools + nvme-cli
ssh xavier 'sudo smartctl -a /dev/nvme0n1'
ssh xavier 'sudo nvme smart-log /dev/nvme0n1'
XAVIER_HOST=xavier ./scripts/probe/probe.sh      # snapshot now includes an "nvme health" section
```

`smartctl` 7.1 (focal) handles this drive without `-d` flags. Raw device paths:
`/dev/nvme0n1` (disk), `/dev/nvme0` (controller).
