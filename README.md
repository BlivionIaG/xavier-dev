# Jetson AGX Xavier — Knowledge Base

Reproducible notes and provisioning for `user@192.0.2.10`.

**Read [`AGENTS.md`](./AGENTS.md) first.** It points at every directory in this repo.

## Quick links

- Hardware/OS research: [`docs/research/`](./docs/research/)
- State snapshots of the actual board: [`docs/research/state-snapshots/`](./docs/research/state-snapshots/)
- Architectural decisions: [`docs/decisions/`](./docs/decisions/)
- Reproducible provisioning: [`docs/setup/reproducible.md`](./docs/setup/reproducible.md)
- Scripts: [`scripts/`](./scripts/)

## Current state

**⚠️ Hybrid state as of 2026-08-03.** Ubuntu 20.04 userland + JetPack 4.3 kernel — not a finished OS.

| Field | Value |
|---|---|
| Board | NVIDIA Jetson AGX Xavier (Volta, sm_72, 32 GB) |
| Hostname | `xavier-board` |
| SSH | `user@192.0.2.10` |
| OS userland | Ubuntu 20.04.6 LTS (apt-upgraded from 18.04) |
| L4T / JetPack | 32.3.1 / 4.3 — **UNCHANGED**; userland ≠ kernel |
| Kernel | `4.9.140-tegra` — UNCHANGED |
| Power mode | `MODE_15W` |
| nvcc | not installed |
| Target end-state | JetPack 5.1.7 / L4T r35.6.5 (kernel 5.10) — **not yet reached** |

See `docs/research/state-snapshots/post-apt-upgrade-2026-08-03.txt` for the full snapshot.

## Why this repo exists

The board is in a state of flux: stock JetPack 4.3 (Ubuntu 18.04 kernel) →
hybrid 20.04 userland on 4.3 kernel (current) → JetPack 5.1.7 (Ubuntu 20.04
+ kernel 5.10) → possibly Ubuntu 22.04. Each step has community hacks, dead-ends,
and tradeoffs. This repo is the audit trail + the runnable reproduction.
