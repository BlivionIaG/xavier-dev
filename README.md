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

| Field | Value |
|---|---|
| Board | NVIDIA Jetson AGX Xavier (Volta, sm_72, 32 GB) |
| Hostname | `xavier-board` |
| SSH | `user@192.0.2.10` |
| OS (as of 2026-08-03) | Ubuntu 18.04.6 LTS |
| JetPack | 4.3 (L4T 32.3.1) |
| Kernel | `4.9.140-tegra` |
| Power mode | `MODE_15W` |

See `docs/research/state-snapshots/initial.txt` for the full snapshot.

## Why this repo exists

The board is in a state of flux: stock JetPack 4.3 (Ubuntu 18.04) → JetPack 5.x
(Ubuntu 20.04) → possibly Ubuntu 22.04. Each step has community hacks, dead-ends,
and tradeoffs. This repo is the audit trail + the runnable reproduction.
