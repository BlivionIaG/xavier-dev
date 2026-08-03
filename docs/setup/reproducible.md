# Reproducible Setup — From Blank Board to Running LLM

> Companion to [`AGENTS.md`](../../AGENTS.md) and
> [`docs/decisions/0001-jetpack-5.1.7-and-llama.cpp.md`](../decisions/0001-jetpack-5.1.7-and-llama.cpp.md).
> Every step references a script in `scripts/` and a playbook in `ansible/`
> so the entire procedure is idempotent and re-runnable.

**Target:** Jetson AGX Xavier 32 GB at `user@192.0.2.10`.
**BSP:** JetPack 5.1.7 / L4T r35.6.5 / Ubuntu 20.04.
**LLM stack:** llama.cpp via `dustynv/llama_cpp:r35.4.1` container.

> ⚠️ **Do not run mutating playbooks (`power.yml`, `llm.yml`) while the BSP
> upgrade is in progress.** Only `probe.yml` is safe; see [§0.5](#05-board-state).

---

## 0.5 Board state

The board is currently **mid-upgrade** from JetPack 4.3 (Ubuntu 18.04) to
JetPack 5.1.7 (Ubuntu 20.04). The kernel and L4T user-space are still 32.3.1
while Ubuntu userland is 20.04. Do **not** change `nvpmodel`, `jetson_clocks`,
install packages, or replace configs until the kernel is 5.10 and the L4T
packages are 35.6.5. Verify with:

```bash
./scripts/probe/probe.sh docs/research/state-snapshots/before-next-mutation.txt
cat docs/research/state-snapshots/before-next-mutation.txt | grep -E 'kernel|Linux|JetPack|nvpmodel|MODE'
```

Proceed only when:
- Kernel: `5.10` (or newer 5.x)
- `/etc/nvjetpack` reports `35.6.5`
- `cat /etc/nvjetpack/sec` reports nothing about pending updates

---

## 1. Snapshot the current state

```bash
cd /home/user/Projects/infrastructure/xavier
./scripts/probe/probe.sh docs/research/state-snapshots/pre-action-$(date +%Y%m%d).txt
# Or via Ansible:
source ansible/.venv/bin/activate
ansible-playbook ansible/playbooks/probe.yml
```

This captures OS, kernel, JetPack, nvpmodel, tegrastats, llm-stack probe.

---

## 2. Flash JetPack 5.1.7 to NVMe

On the **host PC** (Ubuntu 20.04 x86_64):

```bash
# 2.1 Download L4T R35.6.5 tarballs
./scripts/flash/get_bsp.sh
# Downloads:
#   Jetson_Linux_R35.6.5_aarch64.tbz2
#   tegra_linux_sample-root-filesystem_r35.6.5_aarch64.tbz2

# 2.2 Extract and apply NVIDIA binaries
tar xpf ~/l4t/Jetson_Linux_R35.6.5_aarch64.tbz2
sudo tar xpf ~/l4t/tegra_linux_sample-root-filesystem_r35.6.5_aarch64.tbz2 \
  -C Linux_for_Tegra/rootfs/
cd Linux_for_Tegra
sudo ./apply_binaries.sh

# 2.3 Create default user
sudo ./tools/l4t_create_default_user.sh -u user -p <pass>

# 2.4 Put Jetson in recovery mode (USB-C, recovery button + reset)
# 2.5 Flash to NVMe
sudo ./tools/kernel_flash/l4t_initrd_flash.sh \
  --external-device nvme0n1p1 \
  -c tools/kernel_flash/flash_l4t_external.xml \
  -S 8GiB \
  --external-only \
  --showlogs \
  jetson-agx-xavier-devkit nvme0n1p1
```

After flash, the Jetson boots from eMMC (kernel + initrd) and pivots root to NVMe.

---

## 3. First-boot configuration

Once the board is reachable via SSH:

```bash
# 3.1 Re-snapshot post-flash
./scripts/probe/probe.sh docs/research/state-snapshots/post-flash-jp5.1.7-$(date +%Y%m%d).txt
# Or via Ansible:
source ansible/.venv/bin/activate
ansible-playbook ansible/playbooks/probe.yml

# 3.2 Power mode + max clocks + swap + zram
# (Shell fallback)
./scripts/hacks/jetson-xavier-setup.sh
# (Ansible — preferred, idempotent + dry-runnable)
ansible-playbook ansible/playbooks/power.yml

# 3.3 LLM stack bootstrap (Docker + jetson-containers + first llama.cpp run)
# (Shell fallback)
./scripts/post-install/bootstrap_llm.sh
# (Ansible — preferred)
ansible-playbook ansible/playbooks/llm.yml
```

The `bootstrap_llm.sh` script does:
1. Installs Docker + nvidia-container-runtime.
2. Configures Docker daemon to use the nvidia runtime.
3. Sets `vm.swappiness=10`.
4. Clones `dustynv/jetson-containers` and runs `install.sh`.
5. Pulls `dustynv/llama_cpp:r35.4.1`.
6. Pulls `dustynv/ollama:r35.4.1` (optional).
7. Snapshots final state.

The Ansible playbooks split this into discrete roles (`xavier_power`,
`xavier_memory`, `xavier_docker`, `xavier_llm`), each with `ansible.builtin`
and `community.docker` modules that are idempotent and produce a real diff
via `--check --diff`.

---

## 4. Run a small model

```bash
# Sanity check: 7B Q4_K_M, 2048 ctx
./scripts/llm/run_llama_cpp.sh \
  --hf TheBloke/Llama-2-7B-Chat-GGUF \
  --gguf llama-2-7b-chat.Q4_K_M.gguf \
  --ctx 2048 \
  --prompt "Explain capacitance in 30 words."
```

A successful first run writes a `state-snapshots/first-llama-*.txt` and prints
tok/s to stdout.

---

## 5. Promote to a service (optional)

If you want the LLM listening on a port:

```bash
# Option A: llama.cpp server mode
./scripts/llm/run_llama_cpp.sh --server --port 8080

# Option B: Ollama
docker run --runtime nvidia --rm -d -p 11434:11434 \
  -v /mnt/llm-models:/models \
  dustynv/ollama:r35.4.1
curl http://localhost:11434/api/generate -d '{
  "model": "llama3.1:8b-instruct-q4_K_M",
  "prompt": "Hello",
  "stream": false
}'
```

---

## 6. Tag the new state

```bash
git tag -a state/jp5.1.7-$(date +%Y%m%d) -m "JetPack 5.1.7, llama.cpp container, post-upgrade"
```

This makes the progression of board states inspectable.

---

## Reverting (if anything goes wrong)

The flash wrote to NVMe. The eMMC was **not** modified. To revert:

1. `ssh user@192.0.2.10 'sudo nvbootctl -p emmc'` (or simply physically
   remove the NVMe SSD).
2. Reboot — falls back to eMMC with the original JetPack 4.3.

See `docs/research/state-snapshots/` for the original snapshot.

---

## What to do if JetPack 5.1.7 stops working

- Boot from NVMe fails → check `dmesg` for `tegra_memmap` errors; possibly a memory carveout issue ([hacks.md §1](../research/hacks.md)).
- llama.cpp is slow to load → verify `-DCMAKE_CUDA_ARCHITECTURES=72` (the build is in the container, but the slow-load path is fixed by dustynv's tag).
- Permission errors on `/sys/kernel/debug` → run as `sudo` or via `sudo -E` (jetpack-nixos approach).
- Newer JetPack 5.x release → re-run from §2 with the new tarball URL.

---

## Repeated runs

This whole procedure is idempotent. Re-run any step:

```bash
# Just re-snapshot (always safe)
./scripts/probe/probe.sh
# Or:
ansible-playbook ansible/playbooks/probe.yml

# Re-apply power mode + clocks + swap (idempotent)
./scripts/hacks/jetson-xavier-setup.sh
# Or:
ansible-playbook ansible/playbooks/power.yml

# Re-run bootstrap (idempotent — apt-get install and docker pull are safe)
./scripts/post-install/bootstrap_llm.sh
# Or:
ansible-playbook ansible/playbooks/llm.yml

# Dry-run: see what would change without applying
ansible-playbook ansible/playbooks/site.yml --check --diff --tags power
```

---

## References

- [`docs/research/os-cuda.md`](../research/os-cuda.md) — version matrix
- [`docs/research/llm-inference.md`](../research/llm-inference.md) — engine ranking
- [`docs/research/hacks.md`](../research/hacks.md) — community tuning
- [`docs/research/reproducible.md`](../research/reproducible.md) — provisioning options
- [`docs/decisions/0001-jetpack-5.1.7-and-llama.cpp.md`](../decisions/0001-jetpack-5.1.7-and-llama.cpp.md) — decision rationale
- [NVIDIA L4T R35.6.5 release notes](https://docs.nvidia.com/jetson/archives/r35.6.5/ReleaseNotes/Jetson_Linux_Release_Notes_r35.6.5.pdf)
- [RidgeRun — Boot from NVMe](https://developer.ridgerun.com/wiki/index.php/How_to_flash_and_boot_a_Jetson_from_NVMe_SSD)
- [dusty-nv/jetson-containers](https://github.com/dusty-nv/jetson-containers)
