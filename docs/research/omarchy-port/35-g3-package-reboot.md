# 35. G3 packages installed on the board, one guarded warm reboot, everything persisted

Date 2026-11-13. Board `xavier-board`, DEFAULT `arch-mainline-L4` = `6.18.63-xavier3-gpu`. Evidence: `docs/research/omarchy-port/35-evidence/`;
snapshots `docs/research/state-snapshots/{pre,post}-g3-reboot-20261113.txt`; tier-1 and CUDA replay results in `docs/research/benchmarks/validation/20261113T193248Z-*` and `20261113T193427Z-*`.

## 1. Result

The three G3 packages (`egl-wayland-xavier` 1.1.24-1, `egl-gbm-xavier` 1.1.4-1, `xavier-gpu-session` 0.1.0-1) are installed from files with the sha256 of report 33 §15.1 (checked on the
workstation and again on the board). One warm reboot through `l4_cycle.sh` (DEFAULT label, no key): **ssh up 61 s after `systemctl reboot`**, kernel and label unchanged, counter 3 before
and 3 after, 0 failed units, **ufw came back active by itself** with the same rules, Docker 10/10, GPU session back, CUDA PASS. Nothing needed a power cycle.

## 2. Install (report 33 §15.6, followed as written)

1. Pre-flight (read-only): kernel xavier3-gpu, up 8:54, ufw active (kernel state; `ufw.service` `inactive/dead` because the firewall had been enabled live after boot, `UnitFileState=enabled`), 0 failed units,
   retry counter 3, snapshot `pre-g3-reboot-20261113.txt`.
2. Files copied through the workstation; `sha256sum -c` OK for all three on the board (`6445f4f1…53b2`, `a746b259…1fbb`, `cf43df42…10e7`).
3. `sudo rm -f /opt/xavier-gpu/{lib/libgpuc-modlimit.so,bin/Xwayland,session/env.sh,session/xavier-gpu-session}` (the four hand-placed files), then one `sudo pacman -U` of the three packages: no file conflict, the `.INSTALL`
   hook rewrote `omarchy-gpu.desktop` (same content) and installed `/opt/xavier-gpu/session`. `pacman -Qk`: 23 / 13 / 18 files, 0 missing.
4. `~/.local/share/xavier-gpu/{modlimit,xwayland-glamor}` touched; `chromium-gpu` and `chromium-no-gpu-sandbox` do **not** exist (not touched).
5. Stale G3 experiment leftovers: `~/.local/share/xavier-gpu/egl_platform.d/{shipped,patched,gbm,gbm-patched,arch,wl2,x11,none}` (JSON pointing at `~/gpuc/g3/...` and `~/dsp-egl/...` builds) were not used any more (the packaged
   `/usr/share/xavier-gpu/egl_platform.d/<variant>` wins in `gpuc_env_client`); they were archived to `~/g3-stale-backup/egl_platform.d-g3-experiments.tgz` on the board and removed. What stays by design: `egl_vendor.d/10_nvidia.json`
   (written by `setup-private-dirs.sh`, the private NVIDIA tree), `~/dsp-egl` and `~/gpuc` (private, non-redistributable build/probe trees, not placed files). `/usr/share/egl/egl_external_platform.d` does not exist (no NVIDIA entry in glvnd's directory).
6. `/dev/dri/card0` question: before the reboot `card0` was the tegra-drm device (the module-reload trick of `phase3.sh tegra_drm_quiesce`), not a `mknod`; `/dev/dri` is devtmpfs, so nothing hand-made survives a reboot.

## 3. Reboot

Guard `retry_counter_read.sh` = 3; serial reader armed on build-host (`e1_serial.sh start g3-reboot`, log on build-host, password never printed); CmaFree before 403 MiB (after `drop_caches`).
`l4_cycle.sh --tag G3 --expect-kernel 6.18.63-xavier3-gpu --desktop --cuda --autoload`: `RESULT ... ssh_s=61 login_seen=yes check_fails=0 RC_POST=3`. Serial: `L4TLauncher: Attempting Direct Boot`,
`Press 0-5 ... 3.0 s` (no key), kernel `6.18.63-xavier3-gpu`, `login:` before 27 s. The cycle's own checks, all PASS: K01 kernel, V01 `nv-update-verifier` success, R02 counter after verify = 3, S01 no failed units,
D01 no oops/BUG/call trace/EXT4/NVMe errors, G01 autoload 13 PASS / 0 FAIL, H01/H02 Hyprland up, grim 1920x1080 213 136 colours, C01 CUDA device sm 7.2 driver 12060 runtime 12020, vecadd + SGEMM PASS.

## 4. Post-boot checks

| Check | Result |
|---|---|
| DEFAULT label / kernel | `DEFAULT arch-mainline-L4` (BOOT-01/02), `6.18.63-xavier3-gpu` |
| Retry counter | 3 after the boot (R02) and still 3 after the whole test series (`retry_counter_read.sh`) |
| ufw | `is-enabled` enabled, `is-active` active (it started at boot: it was `inactive/dead` before the reboot), `ufw status`: 22/tcp + 22/tcp (v6) `xavier-ssh`, 53317/udp+tcp (v4, v6), two `allow-docker-dns` rules; `enable_ufw.sh status`: ufw active, ENABLED=yes, unit enabled, ssh rule 1, sshd v4/v6, FORWARD DROP, fresh ssh from the workstation OK, unused port times out (DROP); `iptables -S DOCKER-USER`: 11 rules (ufw-user-forward, conntrack, three RFC1918 return rules, three `ufw-docker-logging-deny`), as before |
| Docker | `docker_check.sh --expect-backend iptables`: 10 pass / 0 FAIL |
| GPU session | Hyprland pid 685 with `XAVIER_GPU_SESSION=1`, `LD_PRELOAD=/opt/xavier-gpu/lib/libgpuc-modlimit.so`, `GPUC_MODLIMIT=15`, `AQ_*` scope variables: the **GPU session** came up. **The "one-shot" override `/etc/sddm.conf.d/99-xavier-gpu-once.conf` (`Session=omarchy-gpu`) is not consumed by anything**: it is a plain drop-in, so every boot lands in the GPU session until it is removed (`phase2.sh rollback`, or delete the file). sddm active, never restarted |
| `/dev/dri` | `card1` (tegra-drm; simpledrm owns minor 0 while the TV is on) + `renderD128`, by-path links to them; **no `card0`**, nothing hand-made; the patched egl-wayland does not need it |
| `phase3.sh c0 wayland 20` (packaged variant) | PASS: `GL_RENDERER NVIDIA Tegra Xavier (nvgpu)/integrated`, bars 255,0,0 / 0,255,0 / 0,0,255 (grim), 1199 frame callbacks, 49.6 fps, GPU load avg 198 / max 284 per mille, Hyprland unchanged. This needed a one-line fix in `phase3.sh` (the check demanded a hand-staged variant dir; it now accepts the packaged dir) |
| Chromium GPU | skipped: `chromium-gpu` opt-in file does not exist |
| CmaFree | 406 MiB at c0 start, 415 852 kB = 406 MiB after the validations, all after `sync; drop_caches 1` (>= 256 MiB) |
| Tier 1 `make -C xavier_os validate VPROFILE=mainline-l4` | **108 pass, 0 fail, 13 warn, 1 skip, 0 error**. SVC-04 (journal err) **PASS, 0 unknown lines** (it FAILed with 195 lines at 18:48 in the previous session on this board: that boot's own Hyprland restarts/crashes; this boot is clean). SVC-05 WARN: 20 unknown warning lines (`cfg80211: Process '/usr/bin/set-wireless-regdom' failed with exit code 1` and `host1x: loading out-of-tree module taints kernel`). SVC-07 no core dumps (the previous session had 10). Other WARNs, all the known accepted ones: BOOT-12/STOR-09 (rescue key not plugged), KERN-11, NET-08 (a 127.0.0.1 listener), USB-02 (no mouse), SEC-01/05/07/09/10/11, OMA-15 (the three new packages and aquamarine-xavier-gpu are "not in lock" of the desktop pkglist, expected); OMA-03 skip (opt-in `--deep`) |
| CUDA | `make validate-cuda`: CUF-01 PASS, CUF-02 (cuda-extended `--no-stress`) 22 pass / 0 fail / 1 warn (CUDX-04: 3 prefetch/advise hints return an error, data paths PASS) / 2 skip (stress, llama-bench opt-in) |
| llama-bench | Qwen3-8B Q4_K_M `-fa 1`, GPU session running: pp512 **150.02**, tg128 **8.70** tok/s (xavier3 L5 test boot: 150.35 / 8.81) |
| dmesg / journal errors by type | dmesg err: 1 `tegra-mc eqosw ... EMEM address decode error` (known, boot-time), 1 `bpf-restrict-fs ... Operation not supported` (systemd, known), 1 nvgpu `sm err state` (expected, from CUDX-14 of the CUDA run); journal -p err adds `gkr-pam: couldn't unlock the login keyring` and a duplicate fcitx dbus service name; 0 oops/BUG/hung task/call trace |
| Failed units | 0 |

## 5. What this changes

* C06 (ufw): persistence across a reboot proved (ssh came up, rules identical, `ufw.service` started at boot): WORKS.
* The G3 packages now provide the session pieces; the board no longer depends on hand-placed `/opt/xavier-gpu` files.
* The override file is a persistent default for the board, not a one-shot: decision for the user whether the default session should go back to `omarchy` (software).

## 6. Soak

All gates passed (0 failed units, counter 3, ufw active, CUDA PASS), so the 12 h soak was launched with `xavier_os/validate/soak/soak.sh launch --hours 12 --tag g3pkg12h` (planned 43200 s, 30 min idle-initial, then cycles; the GPU session as is, no file copy to the board while it runs). Run directory on the board: `/var/tmp/xavier-soak/20261113T194038Z-6.18.63-xavier3-gpu-soak-g3pkg12h`. Result: pending; no claim here.
