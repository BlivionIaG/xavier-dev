# Five-reboot drill and clean soak

2026-11-13; board on `6.18.63-xavier3-gpu`, DEFAULT `arch-mainline-L4`.

Five guarded warm reboots D1–D5 returned through DEFAULT with serial login observed, no post-check failures and retry counter 3 after each. SSH returned in 56, 56, 56, 56 and 57 seconds respectively (`36-evidence/cycles.log`). GPU session and ufw were active, no units failed, and post-cache-drop CmaFree was 406 MiB on each recorded post-boot snapshot. D1 and D5 tier-1 validation each returned 108 pass, 0 fail, 13 warn and 1 skip; Docker's iptables check passed 10/10 on D1 and D5. Individual evidence is in `36-evidence/`.

The package `xavier-gpu-session 0.1.0-2` was installed before the drill. Its opt-in Chromium sandbox wrapper has not been exercised on the board; defer that test until the soak is finished to avoid contaminating the run.

A new 12-hour soak started at 2026-11-13T21:24:17Z in `/var/tmp/xavier-soak/20261113T212417Z-6.18.63-xavier3-gpu-soak-clean-post-reboot`. Retry counter at start was 3. It is planned for 43200 seconds; no result is claimed until it finishes and the raw evidence is adjudicated. Keep other workloads off the board.

The previous 19:40Z run was stopped early after Chromium tests overlapped two CUDX-25 failures; overlap does not establish causation. See report 31 §5e. Its data cannot satisfy the uninterrupted 12-hour criterion.
