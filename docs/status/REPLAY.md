# Replaying the validation (CUDA and every other feature)

Requested by the user on 2026-11-12: *"build proper tests we can replay to validate cuda and other features"*. This file is the entry point: one command replays
everything that can be automated, a table maps every feature to its test ids and command, and the short list of things a machine cannot judge is explicit.
Feature status itself lives in [`FEATURES.md`](./FEATURES.md); CUDA details in `cuda.md` and [`cuda-evidence/`](./cuda-evidence/).

## The two tiers

| Tier | What | Tool | Catalogue | Time | Changes the board? |
|---|---|---|---|---|---|
| 1 | state checks: boot chain, kernel, identity, network config, NVMe, services, packages, Omarchy files (139 ids) | `xavier-validate` | `xavier_os/validate/catalogue.tsv` | 1-2 min | no (read-only) |
| 2 | functional tests: do the things (modeset + screenshot, desktop sweep with real key events, Docker, throughput, audio stream, thermal under load, CUDA) | `xavier-validate --tier functional` | `xavier_os/validate/functional/catalogue.tsv` | see the table | yes, and every test cleans up |

Both write the same JSON/TXT format (schema 1; tier 2 adds `"tier":2`, per-test `duration_s`, `flags`, `cma_free_mib`) into `docs/research/benchmarks/validation/`.
Only the summary files are committed; the per-run artifacts (screenshots, sweep TSVs, raw tool output, `cma-per-test.tsv`) stay on the board in `/var/tmp/xavier-functional/<UTC>/`.

## One command

```sh
make -C xavier_os validate-all          # tier 1, then tier 2 (default set), both from the workstation over `ssh xavier`; exit code = the worse of the two
```

| Command | Replays | Time |
|---|---|---|
| `make -C xavier_os validate` | tier 1 | 1-2 min |
| `make -C xavier_os validate-functional` | tier 2 default set (everything except the opt-ins below) | ~22 min measured (1329 s; desktop sweep 16 min of it) |
| `make -C xavier_os validate-cuda` | `CUF-01` (device, vector add, SGEMM) + `CUF-02` (the `cuda-extended` suite CUDX-01..25 without the memory stress) | ~3-4 min (nvcc cache warm; the first run builds 14 programs, +5 min) |
| `make -C xavier_os validate-all` | both tiers | ~25 min |
| `make -C xavier_os validate-test` | off-board self-test of both tiers on fixture trees (no board) | ~5 min |

Variables: `VONLY=GROUP|ID,..`, `DEEP=1` (opt-in: desktop lock and logout round trips `DSK-09/11`, 16 GiB CUDA memory stress `CUF-03`), `MODESETS=1` (opt-in: 4K and 720p mode
switches `DSP-04..06`, they allocate CMA, see "Known product bugs"), `REBOOTS=N` (guarded warm reboots, needs the maintainer's GO), `VPROFILE=auto|primary|mainline-l4`,
`LAN_URL=`, `DRY_RUN=1` (prints what would run and touches nothing). The same without make:

```sh
xavier_os/validate/run_on_board.sh --tier functional --profile mainline-l4 [--only GROUP|ID,..] [--deep] [--with-modesets] [--with-reboots N] [--dry-run]
```

Exit codes: `0` no blocker failed (WARN/SKIP do not count), `1` a FAIL, `2` usage error or a test that crashed, `3` ssh/copy problem, `4` reboot replay refused or failed.
`ssh xavier` must reach the board with passwordless `sudo`. Replay on L4 (`mainline-l4`) or on `primary`; the profile is detected from the kernel (`--profile auto`).

## Feature -> test ids -> command

`R` = `xavier_os/validate/run_on_board.sh --tier functional --profile mainline-l4 --only`. Measured group times of the live run: DSK 941 s, CUF 159 s, DSP 82 s, THM 31 s, DKR 22 s, INP 15 s, SND 8 s, LAN 7 s, PKF 6 s, STG 3 s, BST 1 s.

| Feature | Tier 2 ids | Tier 1 / other ids | Replay command | Automatic? |
|---|---|---|---|---|
| Boot health: retry counter 3, nv-update-verifier, settled system, clean dmesg | `BST-01..04` | `BOOT-*`, `UEFI-*`, `SVC-*` | `R BST` | yes |
| CMA pool (display buffers) at start/end of a session | `CMA-01`, `CMA-02`, `DSP-11` | | `R CMA,DSP-11` | yes |
| Warm reboot to L4 (counter guard, serial capture, desktop + CUDA after each) | `REB-01` | `check_l4_boot.sh --desktop --cuda --autoload` | `run_on_board.sh --tier functional --with-reboots N` | yes, **needs GO**, serial reader on build-host |
| HDMI/EDID/modes, modeset to 1080p60, DPMS, screenshots, idle CPU | `DSP-01..03`, `DSP-07..10` | `DISP-*` | `R DSP` | yes |
| 4K30 / 4K60 / 720p mode switches | `DSP-04..06` | | `R DSP --with-modesets` | yes, opt-in (CMA) |
| TV picture quality | | | | **manual** `MAN-02` |
| Desktop: session, keys, apps, screenshots/recording, notifications, menus, files, screensaver | `DSK-01..08`, `DSK-10` | `OMA-*` | `R DSK` | yes |
| Lock/unlock round trip, logout/autologin | `DSK-09`, `DSK-11` | | `R DSK-09 --deep` | yes, opt-in |
| Docker: daemon, run, port, build, compose, DNS, egress, cleanup | `DKR-01..08` | `NET-*` | `R DKR` | yes |
| LAN, DNS, NTP, HTTPS, throughput | `LAN-01..05` | `NET-*`, `IDENT-*` | `R LAN` | yes (workstation serves a 200 MiB file) |
| NVMe: throughput, fstrim, SMART, filesystem | `STG-01..04` | `STOR-*` | `R STG` | yes |
| HDMI audio: ELD, PipeWire sink, a stream on the TV sink | `SND-01..03` | `AUD-*` | `R SND` | yes |
| Audio actually heard | | | | **manual** `MAN-01` |
| Input: synthetic keyboard/mouse (uinput), physical USB devices present | `INP-01`, `INP-02` | `USB-*` | `R INP` | yes |
| Typing on a physical keyboard, HDMI/USB hotplug | | | | **manual** `MAN-05`, `MAN-03` |
| Thermal, fan, EMC pin, GPU cap under CUDA, power monitors | `THM-01..05` | `PWR-*` | `R THM` | yes |
| Packages intact, pacman DB, lock files | `PKF-01..03` | `PKG-*` | `R PKF` | yes |
| CUDA: sm_72 device, vector add, SGEMM | `CUF-01` | `GPU-03..05` (stock only) | `make -C xavier_os validate-cuda` | yes |
| CUDA extended: streams, graphs, tensor cores, cuFFT/cuRAND/cuSPARSE/cuSOLVER/cuBLAS, sanitizer, concurrency, session coexistence, caps, CmaFree drift | `CUF-02` -> `CUDX-01..25` | `cuda-extended/README.md` | `R CUF-02` or `cuda-extended/run.sh` on the board | yes |
| CUDA 16 GiB memory stress | `CUF-03` -> `CUDX-19` | | `R CUF-03 --deep` | yes, opt-in |
| Cold boot without the USB key (S8 drill), rescue/fallback boots | | | | **manual** `MAN-04`, `MAN-06` |

## Things a machine cannot judge (the `MAN-*` rows)

Printed by every tier-2 run as `SKIP ... manual: <instruction>`:

| Id | What to do | Pass |
|---|---|---|
| `MAN-01` | run `SND-03`, listen at the TV (input = the Xavier HDMI) | a 440 Hz tone for 3 s from the TV speakers |
| `MAN-02` | look at the TV after `DSP-03..07` | sharp desktop at 1080p60, no flicker/blank/overscan, same picture after the 4K and DPMS tests |
| `MAN-03` | unplug/replug the HDMI cable and a USB device | the desktop returns at 1080p60; the device is usable again |
| `MAN-04` | cold boot (power off, power on) without the USB key (track G S8) | L4 desktop comes up; `BST-01` reads 3 |
| `MAN-05` | type on a physical USB keyboard | keys reach the focused window |
| `MAN-06` | rescue (`arch-usb`) and `primary` entries from the serial menu | each boots to ssh; the retry counter is verified |

## Replaying safely

* **Board rules.** No `nvpmodel`/`jetson_clocks`/MAXN, no `/dev/mem` of ours (the retry counter is read through `retry_counter_read.sh`), no reboot unless `--with-reboots`.
* **Idempotent cleanup.** Every mutating test registers its cleanups (`defer`), which run even after a timeout kill; `ssh xavier 'sudo /tmp/xavier-validate.*/xavier-validate --tier functional --cleanup'`
  (or a run with `--cleanup`) restores the default display mode and removes `xvf-*` containers/networks, the 256 MiB I/O file and the tone wav. Docker images stay cached.
* **Timeouts.** Every test has `timeout_s`; a hang is killed (children first), its cleanups run and it is a FAIL (a WARN for warn-severity rows).
* **Flaky ids** (desktop sweep `K11 FM02 SC02 SC06 OM02 OM09`, from report 25) give WARN, never FAIL; the list is the baseline key `func.desktop_flaky`.
* **Idle lock (report 31).** Omarchy starts the screensaver after 150 s and locks the session after 300 s without input; the lock turns the output's DPMS off, and `grim` then blocks until its timeout
  (that is what failed `CUDX-21` "1 of 16 compositor probes failed" in a run that started on an untouched desktop). **Choice:** `run_on_board.sh --tier functional` wakes the output and sets Omarchy's
  stay-awake toggle (`omarchy-toggle-idle`) before the run and flips it back at exit, only when it set it and only on the same boot; the sweeps already do the same per sweep (they find it set and leave it
  alone) and unlock a session that was already locked with the PAM stand-in (`N06`/`N07`). Not chosen: unlocking from the runner (needs the PAM swap or a typed password) and a per-test wake. A tier-2 run started
  by hand on the board (not through `run_on_board.sh`) has no guard: touch the desktop first or expect `CUDX-21`/screenshot WARNs. `soak.sh` leaves the lock alone on purpose (idle-locked, DPMS-off is the state it soaks).
* **`DSK-10` `R01` (VNC) is a timing flake, not an idle-lock failure (report 31).** It failed in 3 of the 5 recorded runs on the same package (0.1.0-4). The old test slept a fixed 8 s after `omarchy-remote-vnc enable`
  and tried the RFB handshake once; wayvnc answers 1.4-3.1 s after `enable` returns, early tries meet no socket, a stale socket or a half-initialised server, and the failing runs missed the window. Locked + DPMS-off
  sessions pass the handshake (probe `soak/vnc_probe.sh`, 4/4). **Fix (test):** `sweep_desktop.sh` R01 retries the whole handshake for up to 40 s and its note records the time to ready, the attempt and the first
  error (or, on a failure, unit state, wayvnc process, socket, lock state and journal tail), so a future failure explains itself. No product change.
* **`--with-reboots N`** (host-driven, mainline-l4 only; ADR 0013): refuses unless the build-host serial reader is running (`cat /dev/ttyUSB3` into `~/xavier-build/serial/current`), reads the
  retry counter before every reboot (must be 3), never starts the board more than 3 times without a verified reset, stops at the first failure (exit 4). A hang means: stop, keep the serial log,
  ask for a cold power cycle and build-host serial key `0`. It is **not** part of `validate-all`.
* **The 16 GiB CUDA stress and the 4K modesets are opt-in** (`--deep`, `--with-modesets`): see the CMA finding below.
* **`CmaFree` is read after `sync; drop_caches 1`** (`CMA-01/02`, `DSP-11`, the modeset leak checks, `cma-per-test.tsv`, `DISP-32`, `CUDX-25`, the soak guard): clean page cache sits in the CMA pool and counts as used (a 22.7 GB file copy aborted the first 12 h soak at 4839 s, not a leak; report 31 §5c). Do not copy large files during a replay or soak, and do not read a raw `CmaFree` as a leak indicator. Off-board tested only.

## Results

Live run on L4, 2026-11-12 22:52 UTC, kernel 6.18.63-xavier1-gpu, `make validate-functional` equivalent (`--tag replay1`), no opt-ins:
[`20261112T225229Z-...-replay1-functional.{txt,json}`](../research/benchmarks/validation/) = **48 pass / 2 fail / 5 warn / 13 skip / 0 error**; the 2 fails were test bugs, fixed, and re-run
(`--only CMA,THM,CUF-01`, `...T231504Z-...-replay1b-functional`) = 8 pass / 0 fail. Net: every automatic test passes on the board.

| Result | Ids | Classification |
|---|---|---|
| FAIL -> fixed, PASS | `CUF-01`, `THM-03` | **test bug**: the stock wrapper `cuda-12.2-env` aborts with "double free or corruption" on L4 (report 26 10.2); tier 2 now uses `xavier-cuda-env` (what cuda-extended uses) |
| WARN -> fixed | `THM-02`, `THM-04` | **test bug**: cleanup `pkill` returned 1 when nothing was left to kill |
| WARN | `DSK-06` (OM02), `DSK-07` (FM02) | known flaky desktop sweep ids (list in the baseline `func.desktop_flaky`): WARN by design, not a product failure |
| WARN | `INP-02` | no physical USB keyboard/mouse attached (only gpio-keys): environment, plug one in; covered by manual `MAN-05` |
| SKIP | `REB-01`, `DSP-04..06`, `DSK-09`, `DSK-11`, `CUF-03`, `MAN-01..06` | opt-in or manual by design (see above); **not run** |
| PASS | the other 48 | incl. `CUF-02` (22 pass, 1 warn = CUDX-04 managed-memory prefetch hints, 2 skip = stress/bench opt-ins), `DSP-03/07/08/09/10/11`, `DKR-01..08`, `LAN-04` 884 Mbit/s, `STG-01` write 1300 / read 1700 MB/s, `THM-02` 49 C peak, `SND-03`, `CMA-01/02` (CmaFree 133 MiB flat across all 59 tests) |

Earlier single-group live runs (`/tmp`, not committed) passed `BST`, `LAN`, `STG`, `PKF`, `DKR`, `SND`, `DSP-01/02`; the opt-in modeset tests were exercised by hand (below).

Measured values of that run (thresholds are in `baselines/common.json`): idle desktop CPU 5% of all cores (limit 25), LAN 884 Mbit/s (floor 300), NVMe seq write 1300 / read 1700 MB/s (floors 500/600), peak 49 C under 20 s all-core load (limit 85).

## Known product bugs found by the replay

> **Status update 2026-11-13:** item 1 (the CMA leak) is **FIXED on `6.18.63-xavier3-gpu`** (the DEFAULT; patch 0405 + render-allowed `DESTROY_DUMB`, DISP-32 PASS, report 30 §10); the text below is the 2026-11-12 record on `-xavier1-gpu`, the "board currently sits at 133 MiB" sentence is historical, and `--with-modesets` is allowed again on the xavier3 kernel. The first-CUDA-context ~37 MiB stays. Items 2-3 are unchanged.

1. **CMA leak on every modeset to a new size (kernel, tegra-drm).** Bisect on a freshly booted L4 (CmaFree 444 MiB, one `hyprctl` step at a time; full log in
   [`20261112-cma-exhaustion-evidence.txt`](../research/benchmarks/validation/20261112-cma-exhaustion-evidence.txt)): 1080p -> 4K30 loses 96 MiB (3 swapchain buffers of 32 MiB), 4K30 -> 4K60 0 (same size), 4K60 -> 1080p
   24 MiB, 1080p -> 720p 11 MiB, 720p -> 1080p 24 MiB; DPMS off/on, `hyprctl reload` and 10 `grim` screenshots 0. **Nothing is returned**: a 1080p -> 4K -> 1080p round trip costs ~120 MiB for good, a
   restart of sddm/Hyprland frees nothing (kernel-side), so four trips exhaust `cma=512M`; then every display allocation fails (`drm drm: failed to allocate buffer of size ...`), the TV falls back to 1152x864@60 and
   `hyprctl reload` cannot recover: only a reboot does. The first CUDA context of a boot also keeps ~37 MiB (FeatureMatrix: 170 -> 133 MiB, later CUDA incl. the 16 GiB stress 0).
   Owner: DisplayCuda / DisplaySpec (suspected: OOT `gem.c` cached-pin GEM reference, patch 0405, report 28 section 11; not verified by me). Detection in the replay: `CMA-01/02`, `DSP-11`, the guards and leak check of
   `DSP-03..06`, `BST-04` (flags `drm drm: failed to allocate buffer`), `CUDX-25`. After the fix set `display.cma_leak_max_mib` to 16 in `baselines/common.json`. Specialised repro: `xavier_os/display-spec/tests/disp2x.sh`
   (DISP-32/33; DisplaySpec has only run `bash -n` on it, check before relying on it). **The board currently sits at 133 MiB free: until the next reboot do not run `--with-modesets`.**
2. `CUDX-21` failed once (4 of 8 hyprctl/grim probes slow, max 5 s) at 22:51 with CmaFree 133 MiB right after my modeset experiments; it passed (18 probes, max 263 ms) inside the replay. Cause not established
   (FeatureMatrix); a degraded compositor after the CMA exhaustion is the likely explanation `[INFERENCE]`.
3. `cuda-12.2-env` (stock wrapper) still aborts on L4 with "double free or corruption" (already in report 26 10.2); anything that calls it on L4 fails. Tier 1 `GPU-03..05` use it but are stock-only.

## Not exercised live (honest limits)

* `--with-reboots N` (`REB-01`): only `--dry-run`; it needs Main's GO, the serial reader on build-host and the retry-counter guard (ADR 0013).
* The opt-in tests `DSP-04..06` (4K30/4K60/720p switches with guards), `DSK-09` (lock round trip, swaps the PAM file for a few seconds) and `DSK-11` (logout) and `CUF-03` (16 GiB stress; FeatureMatrix ran it separately).
  The mode switches were exercised by hand and cause the leak above; their CMA guard and leak check are fixture-tested only. The mechanics of lock/logout are covered by the sweep itself (tier 1 `sweep_desktop.sh`).
* The `primary` (stock 5.10) profile of tier 2 is fixture-verified only (24 tests golden + mutations); the board ran L4 during this work.
* `STG-01` used the `dd O_DIRECT` branch; the `fio` branch (when fio is installed) is not exercised.
* The warm reboot, cold boot without the key (S8), rescue and `primary` boots, HDMI hotplug, audibility and picture quality are manual (`MAN-*`).
* No fixture can prove a live command's flags; the live run above is that evidence (the two live-only test bugs it found are fixed).
