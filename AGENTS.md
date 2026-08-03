# AGENTS.md — Jetson AGX Xavier Knowledge Base

> This repository tracks everything we know about the NVIDIA Jetson AGX Xavier
> at `user@192.0.2.10`: hardware, OS, JetPack, CUDA, LLM inference stack,
> community hacks, and the reproducible provisioning scripts.
>
> Treat this file as the agent entry-point: read it before any work.

---

## 0. Status — board is ready to flash

**The host has the L4T R35.6.5 BSP downloaded and SHA-256 verified** (see
`~/l4t/Jetson_Linux_R35.6.5_aarch64.tbz2` and
`~/l4t/tegra_linux_sample-root-filesystem_R35.6.5_aarch64.tbz2`). The flash
is fully scripted in `scripts/flash/` and `docs/setup/flash-playbook.md`.

**What's blocking the flash:** two physical steps that only the human can do:

1. Power off the Jetson, install an M.2 NVMe SSD (PCIe, not SATA).
2. Put the board in USB recovery mode (hold recovery button, press reset).

After those two steps, an agent can run `./scripts/flash/flash_xavier.sh --nvme`
end-to-end. See `docs/setup/flash-playbook.md` for the full procedure.

**The mutation-playbook pause rules still apply** (`ansible/playbooks/{power,llm}.yml`):
do NOT run them until post-flash `verify_post_flash.sh` confirms
kernel=5.10.x-tegra and L4T=35.6.5.

---

## 1. The board

- **Hardware**: NVIDIA Jetson AGX (Volta, sm_72, 32 GB shared LPDDR4 in our SKU)
- **Hostname**: `xavier-board`
- **Device tree model**: `Jetson-AGX` (confirmed initial `probe.sh` snapshot)
- **SSH access**: `ssh user@192.0.2.10`
  - The first repo agent that needs SSH access MUST first verify with:
    `ssh -o ConnectTimeout=4 -o BatchMode=yes user@192.0.2.10 true`
  - If SSH is unreachable, do **not** retry blindly; raise the issue.

> ⚠️ **Board is in a non-standard hybrid state as of 2026-08-03 (after the user "finished the upgrade").**
> Current state (`docs/research/state-snapshots/post-apt-upgrade-2026-08-03.txt`):
>
> | Field | Value |
> |---|---|
> | OS (userland) | **Ubuntu 20.04.6 LTS** (focal) — apt-upgraded from 18.04 |
> | Kernel | **4.9.140-tegra** — UNCHANGED; still JetPack 4.3 / L4T R32.3.1 |
> | L4T packages | `nvidia-l4t-core 32.3.1`, `nvidia-l4t-kernel 4.9.140-tegra-32.3.1` (built for 18.04) |
> | `/etc/nv_tegra_release` | `R32 (release), REVISION: 3.1, ... DATE: Mon Dec 16 21:38:34 UTC 2019` |
> | nvpmodel | MODE_15W (kernel sysfs still functional) |
> | nvcc | not installed |
> | /usr/local/cuda | not present |
> | RAM | 31.9 GB |
> | Swap | 15.9 GB (zram only — no NVMe detected) |
> | Storage | 28 GB eMMC (`/dev/mmcblk0p1`) only — no NVMe |
> | Python | 3.8.10 |
>
> **What changed vs. earlier today:** the userland went 18.04 → 20.04 (`do-release-upgrade`). The kernel, L4T kernel-mode driver packages, and NVIDIA userspace did NOT update — they are still the JetPack 4.3 R32.3.1 versions from December 2019.
>
> **What this means for ADR-0001:** ADR-0001 expects kernel 5.10 + L4T R35.6.5 (JetPack 5.1.7). The current state has userland 20.04 + kernel + L4T still on 4.3. That target has not been reached.
>
> **To land at ADR-0001's target requires a board re-flash** via `l4t_initrd_flash.sh` from L4T R35.6.5 tarballs. **This cannot be done over SSH** — it requires the board in USB recovery mode (recovery button + reset, USB-C cable to a Linux host). The Ansible control machine can drive the host side, but the physical recovery-mode step must be done by a human.
>
> **Mutations still paused.** Don't run `power.yml` or `llm.yml`. The container pulls (`dustynv/llama_cpp:r35.4.1-cu126`) and pip wheels (`jp/v51`) targeted at ADR-0001's end-state will mismatch the actual installed L4T 32.3.1. Read-only `probe.yml` is fine.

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
| "What did the board look like on 2026-08-03?" | `docs/research/state-snapshots/` |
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
  for one-off actions. **Do NOT run any mutating playbook (`power.yml`,
  `llm.yml`) until the JetPack 5.1.7 BSP flash lands.** Kernel + L4T must
  be at 5.10 / 35.6.5 first; otherwise the `dustynv/llama_cpp:r35.4.1-cu126`
  container, `nvcc` from `cuda-toolkit-11.8`, and pip wheels from the
  `jp/v51` index all mismatch. Only `probe.yml` is safe — it's read-only.
