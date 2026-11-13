# 31 - omarchy-desktop 0.1.0-5 on the board, the VNC `R01` flake, the idle lock, and the soak tool (`soak.sh`)

Author: Soak24. Date 2026-11-13. Board: `ssh xavier`, L4 = `6.18.63-xavier3-gpu` (DEFAULT), no reboot, no `/dev/mem`, no MAXN/nvpmodel/jetson_clocks change. Tags: [MEASURED] = observed this session, [INFERENCE] = not proven.
Inputs: reports 25 (desktop sweep), 26 (retry counter), 28, 30; `docs/status/REPLAY.md`, `xavier_os/validate/`.

## 1. Status of the ticket (read this first)

| Part | State |
|---|---|
| Bookkeeping: lock rows, pkglist, KERN-01 text, stale `install-test.sh` line | **done**, commit `1f8f8e8` |
| Deploy omarchy-desktop 0.1.0-5 without a partial upgrade, validate, keep -4 for rollback | **done** (section 2) |
| Diagnose the `DSK-10`/`R01` VNC flake | **done: timing flake, test fixed; idle lock excluded** (section 3) |
| Replay tier robust against the idle lock, choice recorded in `REPLAY.md` | **done** (section 4) |
| `soak.sh` written, tested with `--dry-run` and a 10 minute live run | **done** (section 5); the live run found and I fixed two defects, the fix to the second one was **not** re-run live |
| **12 h soak, 5 warm reboots through DEFAULT, final tier 1 + tier 2** | **12 h soak: started 2026-11-13T12:16Z, ABORTED at 13:37:30Z, 4839 s of 43200 s, by a page-cache false positive on `CmaFree`** (section 5c; not a leak, no other fault in the 81 minutes recorded). **No 12 h result, no reboot evidence, no final validation.** The tools are fixed off-board and not yet re-run on the board; section 7 is the command list. Nothing here claims a soak result. |

## 2. omarchy-desktop 0.1.0-5 deployed [MEASURED]

* Lock: `artifacts.lock` row `pkg-omarchy-desktop-0.1.0-5-aarch64`, sha256 `8680e27364523005ee9cbb4adbab4dd3b41c8369af0317532ba138d997f51eee`, 83485399 bytes (the -4 row stays); `omarchy-desktop-pkglist.txt` says 0.1.0-5; the KERN-01 text follows `baselines/*.json`; `install-test.sh` compares `omarchy-version` with `pacman -Q omarchy-desktop`.
* Route (no `-Sy`/`-Syu`): the package and a regenerated `SHA256SUMS` went into `/var/lib/xavier-repo`, `repo-add` rebuilt the `[xavier-os]` database, that one database file was copied to `/var/lib/pacman/sync/xavier-os.db` (the repo is `file://`; core/extra are untouched), then `sudo pacman -U --noconfirm --needed <that one file>`. Log: [`soak/20261113-omarchy-desktop-0.1.0-5-deploy.log`](../benchmarks/soak/).
* Content change -4 -> -5 (file diff of the two archives, run on build-host): the 36 ImageMagick PNG icons plus three files, `default/hypr/autostart.lua`, `default/hypr/omarchy.lua` (the `require("default.hypr.jetson-session")` line moved from the first to the second) and `install/user/first-run/wifi.sh`, i.e. the re-cut patches 0010-0012. The four `/etc` override files were identical before and after, no `.pacnew`.
* Validation after the deploy: `pacman -Qk omarchy-desktop omarchy-jetson-platform` 0 missing, `pacman -Qkk omarchy-desktop` 0 altered, `pacman -Dk` clean, `systemctl --failed` empty; one `systemctl restart sddm` (new Hyprland, 1920x1080@60, shell layers up, the quickshell environment keeps `LIBGL_ALWAYS_SOFTWARE=1` and `MESA_LOADER_DRIVER_OVERRIDE=kms_swrast`, no coredump, only the known `gkr-pam` journal line); tier 1 `--only OMA` **15 pass / 0 fail / 0 warn / 1 skip** (OMA-15: the 912 installed packages equal the lock); `sweep_desktop.sh --only S` 16 results, 0 FAIL. The tier 1 run before the deploy was 105 pass / 2 fail / 14 warn; the 2 FAILs (`SVC-03/04`) are nvgpu `sm err state` lines from other agents' CUDA runs, the OMA-15 WARN was the lock already naming -5. Evidence: [`soak/`](../benchmarks/soak/) (`*-pre-omarchy5.txt`, `*-post-omarchy5.txt`, `*-sweep-S-post-omarchy5.tsv`).
* **Rollback** (the file is kept on the board and on build-host, sha256 `43f26475...`): `sudo pacman -U /var/lib/xavier-repo/omarchy-desktop-0.1.0-4-aarch64.pkg.tar.xz`, then `systemctl restart sddm` (`pacman -U --print` of it resolves; not executed).

## 3. The `DSK-10` `R01` VNC flake

**Record.** `R01` (wayvnc RFB 3.8 handshake + a full 1920x1080 framebuffer update, `sweep_desktop.sh` group R) failed in 3 of the 5 tier-2 runs on the *same* package 0.1.0-4: FAIL on `xavier2` L5, `xavier3` L5, `xavier3` L4-promoted; PASS on `xavier1` (replay1) and `xavier2` L4-promoted. The test did `omarchy-remote-vnc enable; sleep 8`, one handshake try, stderr to `/dev/null`: a failure said "VNC handshake failed" and nothing else. K08 called it an "idle-state flake".

**Evidence from the user journal of the board** (failing `L4x3-promoted` run, 10:51 UTC): `Started ... (wayvnc)` 10:51:09, `capturing HDMI-A-1` 10:51:10, `Stopping` 10:51:20: the unit started and the handshake failed inside the 11 s window (8 s sleep + <3 s), so the failure was fast (no 10 s socket timeout).

**Hypotheses tested** (all on the board, one wayvnc at a time):

| Hypothesis | Test | Result |
|---|---|---|
| Idle lock / screensaver / DPMS-off breaks wayvnc | `soak/vnc_probe.sh`, 4 attempts after 0/100/150/150 s idle: unlocked; screensaver-idle; **locked with DPMS off**; locked with DPMS on | 4/4 PASS, 1920x1080 framebuffer in 0.36-0.42 s |
| An earlier test leaves state behind | tier 2 `--only` bisects: `DSK-08,DSK-10`; `DSK-06,07,10`; `DSK-01..05,10`; `CMA-01,BST,DSP,DSK-10` | all PASS (`R01` PASS) |
| Cold start (new session, no stale sockets, empty page cache) | restart sddm, delete the sockets, `echo 3 > drop_caches`, probe | ready 3.6-3.7 s after the `enable` call began |
| CPU load | `vnc_ready.sh`: 8 busy loops during the start | ready 1.4-1.5 s after `enable` returned |

**What was measured about readiness:** `omarchy-remote-vnc enable` itself returns after 2.8-3.0 s; the first complete handshake follows after 1.4-3.1 s. Early tries fail with `FileNotFoundError` (no socket yet), connection refused (the stale `omarchy-vnc.sock` of the last `disable`; wayvnc deletes it at start) or an `AssertionError` (a server that answers a half-initialised handshake). The old test had one try at a fixed time, so it passes or fails on how fast wayvnc comes up on that day.

**Diagnosis.** A timing flake in the test (fixed sleep, single try), not the idle lock and not a product bug: the service starts and serves every time it is given time. **I could not reproduce a start slower than 8 s** in about 16 wayvnc starts (probe, cold-start, load and sweep runs), so *why* the three failing runs were slower is not established [INFERENCE: load from other agents' CUDA runs on the board at that time, unmeasured].

**Fix (test, `xavier_os/scripts/omarchy/sweep_desktop.sh`):** `R01` retries the whole handshake for up to 40 s (1 s apart); the PASS note records the time to ready, the attempt number and the first error, a FAIL note records the last error plus unit state, wayvnc process count, socket, lock state and journal tail. Re-run after the change: `DSK-10` **PASS** (22 pass, 3 NA, 0 fail; `R01`: ready 1 s after `enable`, attempt 2, first error `FileNotFoundError`), earlier version of the same change PASS in 4 runs ([`soak/20261113T120902Z-...-vnc-final-functional.*`](../benchmarks/soak/)). A failure in a future run now says what happened.

**Product proposal (not applied; it needs a package rebuild):** `omarchy-remote-vnc enable` could wait (<= 30 s) for the listener before returning, so scripts and people do not race the 1.5-3 s start. FEATURES `RD02` now has L4 evidence for the handshake; an interactive client test is still missing.

## 4. The idle lock and the replay tier

Facts [MEASURED]: screensaver after 150 s idle, lock after 300 s (`omarchy-shell idle status`); at the lock the output goes DPMS-off (`locked=true dpms=0` in a soak sample, 12:07 -> 12:08 UTC); `grim` on a DPMS-off output blocks until its timeout. The 10 minute soak test failed `CUDX-21` ("1 of 16 compositor probes failed during the CUDA load", max latency 5034 ms = the 5 s `grim` timeout) exactly when the lock engaged mid-run. The earlier post-reboot `CUDX-21` FAIL noted in FEATURES V02 has the same signature [INFERENCE: not re-examined].

**Choice** (recorded in `docs/status/REPLAY.md`): `run_on_board.sh --tier functional` wakes the output and sets Omarchy's stay-awake toggle before the run and flips it back at exit (same boot only, only if it set it). Tested: `CMA-01` run printed `lock=false stayAwake=false toggled boot=...`, `stayAwake` was `false` again afterwards. The sweeps already hold the toggle per sweep and unlock a locked session with the PAM stand-in, so the two do not fight. A run started by hand on the board has no guard. `soak.sh` deliberately does not hold it (idle-locked + DPMS-off is the state it soaks); it passes `--no-session` to cuda-extended so `CUDX-21` is not judged in that state.

## 5. `xavier_os/validate/soak/soak.sh` (+ `vnc_probe.sh`)

`soak.sh launch|run|status|stop|summarize` (`--help` for the options), run on the board as the desktop user with `sudo -n`. Idle-initial 30 min, then cycles of cuda (`llama-bench` short + `cuda-extended --no-stress --no-session`), docker (hello-world + compose up/down), net (128 MiB HTTP range), 120 s idle; at most once per `--hourly-s`: a 1080p<->720p modeset round trip (only with CmaFree > 256 MiB, drift judged) and a `grim` screenshot check. Every 60 s one row in `samples.tsv` (temperatures of 3 zones + tmp451 + NVMe, GPU/CPU/EMC clocks, load, CmaFree, MemAvailable, swap, fan, docker, verifier, Hyprland pid/mode/DPMS/lock, new dmesg/journal lines); a 10 s guard aborts on temp > 80 C, CmaFree < 128 MiB or any FATAL kernel line (Oops, BUG, hung task, panic, lockup, rcu stall) and keeps sampling for `--post-abort-min`. Retry counter read at start and end (`retry_counter_read.sh`, must read 3). Verdict PASS/FAIL/INCOMPLETE (exit 0/1/4), `summary.json`/`summary.tsv` with min/max/avg/p95, CmaFree and MemAvailable slopes (overall and idle-only), per-step aggregates and event counts.

**Tests** [MEASURED]: `shellcheck -S warning` clean; `--dry-run` on the board prints the plan and 14 prerequisite lines, creates nothing; live 10 minute run `--minutes 10 --idle-minutes 2 --hourly-s 120 --tag test` (summaries in [`soak/10min-test-*`](../benchmarks/soak/)):

| Metric (14 samples, 742 s, 2 cycles) | min | max | avg |
|---|---|---|---|
| CPU / GPU thermal zone (C) | 41.0 / 41.0 | 46.5 / 47.0 | 42.7 / 42.6 |
| tmp451 diode (C) / NVMe (C) | 52.0 / 47 | 54.6 / 51 | 53.2 / 48.0 |
| GPU clock (MHz) | 318 | 675 | 369 |
| CPU clock avg / max core (MHz) | 643 / 1497 | 2265 / 2265 | 1170 / 1958 |
| CmaFree (MiB) | 401 | 408 | 406 (408 -> 405, slope -25 MiB/h over 10 min: noise, not a leak claim) |
| fan PWM | 0 | 64 | 32 |

Steps: llama-bench pp128 83.3 / tg32 8.65 t/s, docker hello-world + compose ok, WAN 128 MiB at 137 Mbit/s, modeset round trip `1920x1080 -> 1280x720 -> 1920x1080` CmaFree 404 -> 405 -> 404 (drift 0 MiB), 3 screenshots 1920x1080 201 k colours sd 0.187, counter 3 at start and 3 at end, 0 leftover containers. Events: 0 FATAL, 1 ERROR, 2 NOTE (nvgpu `sm err state` while cuda-extended ran = the expected CUDX-14 sanitizer trap). **Verdict FAIL by design of the rules: the one ERROR was cuda-extended `CUDX-21` failing at the lock (section 4)**; the tool classified it correctly. MemAvailable slopes in the summary are meaningless over 10 min (llama-bench fills the page cache) and only become useful on the 12 h run.

Defects found by the live test and fixed in the repo: (1) `launch` kept the ssh session open until the soak ended (backgrounded the whole `&&` list instead of the command) - fixed, **re-tested only as far as the board copy of the file parses and `status` answers**, the new `launch` was not run again; (2) `status`/`stop` exited silently under `set -e` (`remote_or_local`) - fixed, `status` tested on the board (also without `--local`, on the board itself), `stop` shares the fix and was **not run**; (3) `--no-session` for cuda-extended (above) - **not re-run live**.

## 5b. False ERRORs in the 12 h soak and how it is adjudicated

**Finding** (Main, from the running 12 h soak `20261113T121651Z-6.18.63-xavier3-gpu-soak-12h`): `events.tsv` holds ERROR lines `nvgpu ... gv11b_gr_intr_record_sm_error_state ... sm err state ... hww_global_esr 32` at 13:05:51Z, 13:09:11Z and 13:09:21Z, roughly one per cuda cycle. They are the expected trap of cuda-extended's planted out-of-bounds kernel (CUDX-14, compute-sanitizer), but the kernel log shows them 10 s or so after the cudx step ended (steps ended 13:05:41, 13:09:10, 13:12:38), and `classify()` only treated them as NOTE while `.cudx-active` existed. My 10 minute test did not show it (its one ERROR was `CUDX-21`). The 12 h run keeps running the old rule, so its raw verdict will be FAIL.

**Fix in `soak.sh` (not on the running board copy):**
* The runner writes the step end epoch to `.cudx-end`; `classify()` keeps `RE_NVGPU_EXPECTED` lines NOTE while a cudx step runs **and for `CUDX_GRACE_S` (default 30, `--cudx-grace-s N`, env `SOAK_CUDX_GRACE_S`) after it**. Any other nvgpu pattern, the same line without a nearby cudx step, and FATAL lines are unchanged.
* `soak.sh summarize DIR --adjudicate [--cudx-grace-s N]` judges an existing run again and changes nothing in it: an ERROR event of source `dmesg` whose text matches `RE_NVGPU_EXPECTED` and whose elapsed second lies in `[step end - step seconds, step end + grace]` of a recorded `cudx` row of `steps.tsv` becomes NOTE (both files count seconds from the run start). Step failures, other kernel errors, a late `sm err state` and an `sm err state` with no cudx row stay ERROR. It prints `RAW verdict ...` and `ADJUDICATED verdict ...` with both event counts and the remaining ERRORs, and writes `adjudicated.tsv` (each re-classified event with its step and offset), `adjudicated.json` (raw and adjudicated verdicts, counts, re-classified and remaining events) and `verdict.adjudicated`; `verdict`, `summary.*` and `events.tsv` are never modified. Exit 0/1/4 follows the adjudicated verdict.
* Tests: `xavier_os/validate/soak/tests/selftest.sh` (29 assertions, off-board): expected line at step end +10 s = NOTE; the same line 5 min after the step = ERROR; other nvgpu error = ERROR (also at +10 s and during a step); FATAL unchanged; grace 5 s makes +10 s an ERROR; adjudication: only expected lines -> raw FAIL / adjudicated PASS, mixed with an unexpected one -> FAIL, no cudx row -> FAIL, FATAL -> FAIL, event inside the step -> PASS, raw files untouched. Not run against real 12 h data (the run is in progress).

**After the 12 h run** (use the repo copy; the board copy stays as launched): copy the small files of the run to the workstation and adjudicate there,
`D=20261113T121651Z-6.18.63-xavier3-gpu-soak-12h; mkdir -p /tmp/$D && ssh xavier "cd /var/tmp/xavier-soak/$D && tar -cf - samples.tsv events.tsv steps.tsv run.env verdict summary.json summary.tsv abort.reason 2>/dev/null" | tar -C /tmp/$D -xf -`
then `xavier_os/validate/soak/soak.sh summarize /tmp/$D --adjudicate`. Report both lines, the raw `summary.json` numbers, and every remaining ERROR; the raw verdict is kept as it was.

## 5c. The first 12 h soak ABORTED at 4839 s: page cache in the CMA pool, not a leak [MEASURED]

* Run `20261113T121651Z-6.18.63-xavier3-gpu-soak-12h` (board, `/var/tmp/xavier-soak/`, samples and events kept there). **It aborted at 13:37:30Z, elapsed 4839 s of 43200 s (11 %)**, `abort.reason` = `CmaFree 39 MiB < 128 MiB`. **There is no 12 h result**; V06 stays NOT-TESTED.
* The previous 81 minutes were otherwise clean: CmaFree 404-405 MiB flat, hottest zone 53.9 C, 0 FATAL dmesg lines, the only kernel ERROR-class lines were the expected nvgpu `sm err state` ones from the CUDX-14 planted out-of-bounds access (the CUDX-14 grace window of section 5b).
* Cause (measured by Main, not a leak): from 13:13Z to 13:48Z a 22.7 GB archive was being copied to a USB stick on the same board. Clean, movable page-cache pages are allowed in the CMA pool and filled it; `CmaFree` counts them as used. The same effect failed `CUDX-25` in the cuda-extended run c15 ("lost 29/122/32 MiB").
* Controlled test on the idle board (Main): `dd` of 14 GB took CmaFree 402 -> 12 MiB in 5 s; `echo 3 > /proc/sys/vm/drop_caches` returned it to 402 MiB immediately. With CmaFree at 28 MiB, Hyprland modesets 1080p -> 720p -> 1080p -> 4K30 -> 1080p all succeeded and dmesg stayed clean. So raw `CmaFree` is **not** a valid leak or exhaustion indicator while the page cache is large; the value after `sync; drop_caches 1` is.
* What I changed (off-board; **not yet run on the board**, the self-tests below are fixtures):
  * `soak.sh`: a `CmaFree` below the limit is re-read after `sync; echo 1 > /proc/sys/vm/drop_caches` (sudo, 2 s settle, `SOAK_DROP_WAIT`); only a value that is STILL below 128 MiB aborts (reason names raw value, post-drop value and cache size). The recovered case is a NOTE event `CmaFree low but recovered after drop_caches (cache N MiB): A -> B MiB` (at most one per 60 s). Modeset steps and the pre-flight read after the drop. `samples.tsv` gets two columns APPENDED at the end (`cached_mib` = `Cached` of `/proc/meminfo`; `cma_free_after_drop_mib` = post-drop reading, taken at every idle-phase sample, `-` in load phases), existing columns and parsers unchanged; `summary.tsv/json` gain `cma_after_drop_slope_mib_per_h_idle`, `cma_after_drop_first_last_mib` and `cached_mib` statistics. The raw `cma_free_mib` columns are kept (cache-polluted by design). The hidden mode `soak.sh _guard` (env `SOAK_RUN_DIR`, `SOAK_MEMINFO`, `SOAK_DROP_CMD`) runs one guard pass for the self-test: `soak/tests/selftest.sh` now 38+ assertions (low-then-recovered = no abort + NOTE, still low = abort, healthy = no drop, summary columns).
  * `cuda-extended/run.sh`: the before and after `CmaFree` of every check (so `CUDX-25`) are read after `sync; drop_caches 1`; a drift that survives the drop still FAILs. Self-test 204 assertions (3 new: cache-faked drift = PASS, 6 MiB at start from cache = no WARN, drift surviving the drop = FAIL), 0 failed.
  * Tier 2: `CMA-01/02` (`cma_free`), `DSP-11` and the modeset leak checks (`dsp_cma`), the runner's per-test `cma-per-test.tsv` and `DISP-32`/`disp2x.sh` (`cmafree`) read after `sync; drop_caches 1`.
  * Measured off-board after these changes: `soak/tests/selftest.sh` 39 passed, 0 failed; `cuda-extended/tests/selftest.sh` 204 held, 0 failed; `validate/tests/run_tests.sh --no-static` 1680 passed, 0 failed (the tier-2 wrappers are not executed under the fixtures; they were checked with `shellcheck -S warning`). No board run of any of it yet.
* **Rule for the next 12 h run**: nobody copies large files to or from the board during it (the guard now tolerates it, but the page cache also slows the workload and the idle-phase trend is cleaner without it). Relaunch: `xavier_os/validate/soak/soak.sh launch --hours 12 --tag 12h` from the workstation (it copies `soak/` and `cuda-extended/` to `~/xavier-soak-bin` on the board, replacing the old copy). Afterwards `soak.sh summarize` and `--adjudicate` as in section 5b.

## 6. Not verified

* Everything about 12 h: thermal steady state, CmaFree trend over hours, the idle-lock/DPMS cycle with real overnight idle, the hourly modeset/screenshot steps beyond the one repetition in the 10 minute test, the abort path (never triggered; fixture-free).
* The 5 warm reboots, the counter guard across them, and the final tier 1 + tier 2 after them.
* Whether `--no-session` clears the `CUDX-21` ERROR in the soak (it is the documented cause; the fixed script was only dry-run).

## 7. To finish the ticket (exact commands)

1. `xavier_os/validate/soak/soak.sh launch --hours 12 --tag 12h` (the board must be left alone: no display/CUDA work by anyone), then `soak.sh status` every 1-2 h; `soak.sh stop` ends it early; the result directory is `/var/tmp/xavier-soak/<UTC>-6.18.63-xavier3-gpu-soak-12h/`, copy `summary.json`, `summary.tsv`, `events.tsv`, `steps.tsv` into `docs/research/benchmarks/soak/` and fill this report's section 5 with the numbers.
2. `ssh -i ~/.ssh/<ANSIBLE_KEY> builder@192.0.2.50 'bash ~/xavier-build/e1_serial.sh start soak24-reboots'`, then 5 times `xavier_os/scripts/usb/l4_cycle.sh --tag soak24-N --expect-kernel '6.18.63-xavier3-gpu' --evidence <dir> --desktop --cuda --autoload` (no `--digit`: DEFAULT; redeploy the repo `check_l4_*.sh` to `~/rc/` first; stop at the first failure; a hang means a cold power cycle + serial key `0`).
3. `xavier_os/validate/run_on_board.sh --profile mainline-l4` and `--tier functional --profile mainline-l4`.
