# Five-reboot drill and clean soak

2026-11-13; board on `6.18.63-xavier3-gpu`, DEFAULT `arch-mainline-L4`.

Five guarded warm reboots D1–D5 returned through DEFAULT with serial login observed, no post-check failures and retry counter 3 after each. SSH returned in 56, 56, 56, 56 and 57 seconds respectively (`36-evidence/cycles.log`). GPU session and ufw were active, no units failed, and post-cache-drop CmaFree was 406 MiB on each recorded post-boot snapshot. D1 and D5 tier-1 validation each returned 108 pass, 0 fail, 13 warn and 1 skip; Docker's iptables check passed 10/10 on D1 and D5. Individual evidence is in `36-evidence/`.

The package `xavier-gpu-session 0.1.0-2` was installed before the drill. Its installed Chromium sandbox wrapper was tested at 21:55:52–21:56:15Z with temporary opt-in switches: NVIDIA ANGLE, WebGL2 readback 255,0,127,255, GPU compositing enabled, `Seccomp: 2`, `NoNewPrivs: 1`, and zero nvrm channel or eglCreateSync errors. Evidence is in `36-evidence/chromium-wrapper/`. Sustained use and a security review of the helper remain open.

The 21:24:17Z soak was stopped at the user's direction after 1831 of 43200 seconds: raw verdict INCOMPLETE, 0 fatal/error/warn, 32 samples and 0 completed workload cycles. Evidence is in `36-evidence/`. It was predominantly the initial idle phase and is not a 12-hour pass.

The previous 19:40Z run was stopped early after Chromium tests overlapped two CUDX-25 failures; overlap does not establish causation. See report 31 §5e. Its data cannot satisfy the uninterrupted 12-hour criterion.
