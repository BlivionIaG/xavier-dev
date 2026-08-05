# AGENTS.md — Jetson AGX Xavier Knowledge Base

> This repository tracks everything we know about the NVIDIA Jetson AGX Xavier
> at `user@192.0.2.10`: hardware, OS, JetPack, CUDA, LLM inference stack,
> community hacks, and the reproducible provisioning scripts.
>
> Treat this file as the agent entry-point: read it before any work.

---

## 0. Status — flashed to JetPack 5.1.7 (L4T R35.6.5)

**Board is flashed and running JP5.1.7.** The L4T R35.6.5 BSP has been downloaded,
SHA-256 verified, extracted, and the board has been flashed end-to-end via
`l4t_initrd_flash.sh` (with `BootOrderNvme.dtbo` overlay). The board boots from
the **NVMe SSD** with UEFI bootloader on eMMC.

| Field | Value |
|---|---|
| OS | **Ubuntu 20.04.6 LTS** (focal) |
| Kernel | **5.10.216-tegra** aarch64 |
| L4T | **R35 (release), REVISION: 6.5** (`# R35 , REVISION: 6.5`) |
| `/etc/nv_tegra_release` | `R35 (release), REVISION: 6.5, GCID: 46196569, BOARD: t186ref, EABI: aarch64, DATE: Wed Jul  1 09:42:50 UTC 2026` |
| Boot chain | UEFI (eMMC bootloader) → kernel 5.10 from NVMe → rootfs on NVMe |
| Rootfs | `/dev/nvme0n1p1` ext4 **458 GB** on **NVMe** (resized from 28 GB flash default; see `scripts/post-install/grow_rootfs.sh`) |
| eMMC | bootloader + ESP only (no rootfs there) |
| nvpmodel | MODE_15W (default; not changed — user kept defaults) |
| Hostname | `xavier-board` (set by user post-flash) |
| User | `user` (created via `l4t_create_default_user.sh`) |
| Sudo | **NOPASSWD for user** (granted by user 2026-08-05 — ansible plays run without `--ask-become-pass`) |
| SSH | key auth (host's `~/.ssh/<SSH_KEY>.pub` installed) + password fallback |
| Python | 3.8.10 (Ubuntu 20.04 default) |
| e2fsprogs | system `1.45.5` (focal); `/usr/local/sbin/resize2fs.new` is `1.47.3` built from source on Jetson for resize past `FEATURE_C12`-class feature flags (see `scripts/post-install/grow_rootfs.sh`) |
| nvcc | **12.2.140** installed at `/usr/local/cuda-12.2/` (compiles sm_72, runtime blocked) |
| LLM stack | llama.cpp installed at `/usr/local/bin/llama-{cli,bench,server}` (version 10285, commit `717dad5c8`). Gemma 4 12B QAT Q4_0 in HF cache. |

**Mutations unblocked.** `ansible/playbooks/llm.yml` is safe to run.
`ansible/playbooks/power.yml` is **deliberately skipped** — user wants the
baseline `MODE_15W` to stay. The container pulls (`dustynv/llama_cpp:r35.4.1-cu126`)
and pip wheels (`jp/v51`) targeted at ADR-0001's end-state will match.

See `docs/research/state-snapshots/post-flash-jp517-20260805.txt` for the
pre-resize snapshot and `post-resize-nvme-app-20260805-064259Z.txt` for the
post-resize snapshot.

### 0.1 Modern Stack Upgrade Project (in progress)

Three-phase plan to upgrade Xavier to modern CUDA/PyTorch for 1Cat-vLLM
inference. See `docs/projects/xavier-modern-stack.md` for full roadmap
and `docs/decisions/0002-xavier-modern-stack-upgrade.md` for the ADR.

| Phase | Goal | Status |
|-------|------|--------|
| 1 | Re-flash r35.6.5 → r35.6.1 for CUDA 12.x driver support | **BLOCKED** on manual recovery mode (r35.6.5 reboot ignores `forced-recovery`). BSP downloaded, flash script ready. |
| 2 | Port 1Cat-vLLM kernels to sm_72 (arch-agnostic, just build flag change). Build PagedAttention-lite inference server with 4 concurrent slots. | **READY** — 1002-line Python skeleton at `xavier_lite/`. 1-2 weeks after Phase 1. |
| 3 | CybrixSystems-style Yocto/OE4T (CUDA 12.6, kernel 6.18) | **BLOCKED** — OE4T does not support Xavier (T194 SoC). 4-6 month BSP port or buy Orin ($1500-2000). |

**Key files**:
- `scripts/flash/reflash_r3561.sh` — Phase 1 re-flash (run from host after manual recovery)
- `scripts/post-install/post_flash_r3561.sh` — Post-flash setup (CUDA 12.4, rootfs)
- `scripts/post-install/build_pytorch.sh` — PyTorch 2.7.1 from source
- `xavier_lite/` — Phase 2 inference server skeleton
- `~/l4t-r3561/Linux_for_Tegra/` — r35.6.1 BSP (extracted, ready to flash)
- `~/1Cat-vLLM/` — Cloned for Phase 2 kernel analysis (arch-agnostic)

---

## 1. The board

- **Hardware**: NVIDIA Jetson AGX (Volta, sm_72, 32 GB shared LPDDR4 in our SKU)
- **Hostname**: (set by user post-flash; check with `hostname`)
- **Device tree model**: `Jetson-AGX`
- **SSH access**: `ssh user@192.0.2.10`
  - The first repo agent that needs SSH access MUST first verify with:
    `ssh -o ConnectTimeout=4 -o BatchMode=yes user@192.0.2.10 true`
  - If SSH is unreachable, do **not** retry blindly; raise the issue.
  - <REDACTED_PASSWORD> / `user` (user changed post-flash)

---

## 2. Repo layout

```
.
├── AGENTS.md                   <- you are here
├── README.md                   <- one-page elevator pitch
├── docs/
│   ├── research/               <- curated findings, versioned
│   │   ├── os-cuda.md          <- OS + JetPack + CUDA compatibility matrix
│   │   ├── llm-inference.md    <- ranked inference runtimes
│   │   ├── hacks.md            <- community workarounds
│   │   ├── reproducible.md     <- provisioning options
│   │   └── state-snapshots/    <- dated, raw `probe.sh` outputs
│   ├── setup/
│   │   └── reproducible.md     <- end-to-end "from blank board to running LLM"
│   ├── llm/                    <- model cards, GGUF sources, quantization notes
│   └── decisions/              <- ADRs for big architectural choices
├── ansible/                    <- Ansible stack (deploy updates, install LLM)
├── scripts/                    <- shell-script equivalents (fallback)
│   ├── probe/probe.sh          <- snapshot board state to state-snapshots/
│   ├── flash/                  <- flash + JetPack provisioning
│   ├── post-install/           <- first-boot configuration (clocks, swap, zram)
│   ├── hacks/                  <- one-shot remediation scripts
│   └── llm/                    <- run/bench a specific LLM stack
└── .omo/                       <- opencode session scratch (gitignored)
```

---

## 3. Conventions for agents working in this repo

### 3.1 Research first, code second
- Every claim in `docs/research/*.md` MUST cite a URL (NVIDIA docs, GitHub issue, blog).
- Every architectural decision must be an ADR in `docs/decisions/NNNN-slug.md`
  with **Context / Decision / Consequences**.

### 3.2 Reproducibility
- Anything that could be re-run on the board lives under `scripts/` and is
  **idempotent** (safe to re-run, re-failure-friendly).
- Every script has a header comment with: purpose, why, usage example, owner.
- Shell scripts: `set -euo pipefail`, prefer `bash` for now, parameterize via
  `XAVIER_HOST` env var (default `user@192.0.2.10`).

### 3.3 State snapshots
- BEFORE any board mutation, run `scripts/probe/probe.sh` to capture state.
- Save output to `docs/research/state-snapshots/<reason>-<date>.txt`.
- Reference the snapshot path in the ADR.

### 3.4 Secrets — DO NOT COMMIT
- Never commit API keys, OAuth tokens, model download tokens, or SSH private keys.
- Prefer environment variables for any required tokens (e.g., HuggingFace gated
  models); a `.env.local` file is permitted in the project root if `.gitignore`d.

### 3.5 Commits
- Atomic commits. One logical change per commit.
- Imperative subject line, ≤ 72 chars.
- Body explains **what changed, why, how verified**.

### 3.6 Tags for this board's current software state
Pin a tag like `state/<jetpack-version>-<date>` whenever you finish a major
configuration step (e.g. `state/jp5.1.2-20260804`). This makes the
progression of `docs/research/` annotations inspectable later.

---

## 4. Critical commands cheat-sheet

(These are the only commands that mutate board state. Anything else goes through
a script in `scripts/` and an ADR.)

```bash
# Snapshot current state (safe, idempotent)
./scripts/probe/probe.sh

# SSH to the board (note: -t when running interactive TUI like tegrastats)
ssh user@192.0.2.10

# Read power mode + clocks (no mutation)
ssh user@192.0.2.10 'sudo nvpmodel -q && sudo jetson_clocks --show'

# Switch to max-N (~30W; needed for LLM inference)
ssh user@192.0.2.10 'sudo nvpmodel -m 0 && sudo jetson_clocks'

# Live thermal/perf watch (Ctrl+C to exit)
ssh -t user@192.0.2.10 tegrastats
```

---

## 5. Where to look for what

| Question | Look in |
|---|---|
| "Which JetPack supports Xavier AGX?" | `docs/research/os-cuda.md` |
| "Which LLM runtime actually works on Volta?" | `docs/research/llm-inference.md` |
| "How do I enable NVMe swap / root on NVMe?" | `docs/research/hacks.md` + `scripts/hacks/` |
| "Why did we pick JetPack X over Y?" | `docs/decisions/` |
| "What did the board look like on 2026-08-03 (pre-flash)?" | `docs/research/state-snapshots/post-apt-upgrade-2026-08-03.txt` |
| "What did the board look like on 2026-08-05 (post-flash)?" | `docs/research/state-snapshots/post-flash-jp517-20260805.txt` |
| "How do I bring up a fresh board?" | `docs/setup/reproducible.md` |

---

## 6. Anti-patterns (blockers)

- Do **not** mutate `nvpmodel`, `jetson_clocks`, rootfs, boot chain, kernel
  modules, or bootloader from an agent without an ADR justifying it and a
  `state-snapshots/` before/after pair.
- Do **not** delete `state-snapshots/` entries — they are the audit trail.
- Do **not** pull a newer JetPack without first checking `docs/research/os-cuda.md`
  for Xavier compatibility.
- Do **not** assume CUDA 12 features work on sm_72 — check before using
  cooperative-groups async copies, TMA, etc.
- Do **not** silently downgrade or replace `.ini` / `.conf` files on the board;
  if you must, capture with `rsync -a` first into `state-snapshots/`.
- **`/home/user/Projects/infrastructure/xavier/ansible/`** — added 2026-08-03.
  Mutual: the Ansible stack is the canonical way to deploy changes (declarative,
  idempotent, dry-runnable). The shell scripts in `scripts/` remain as a fallback
  for one-off actions. As of 2026-08-05 the board has been flashed to JP5.1.7
  (kernel 5.10, L4T 35.6.5), so `power.yml` and `llm.yml` are now safe to run.
  The `dustynv/llama_cpp:r35.4.1-cu126` container, `nvcc` from
  `cuda-toolkit-11.8`, and pip wheels from the `jp/v51` index all match the
  current installed L4T 35.6.5. Only `probe.yml` was safe to run before;
  everything is safe now.
