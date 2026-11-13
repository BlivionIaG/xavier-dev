# 34. ufw enabled on the Xavier (Omarchy's firewall + ssh allowed first)

Date 2026-11-13. Board `xavier-board`, kernel `6.18.63-xavier3-gpu` (DEFAULT L4), Docker 29.9.3 (iptables backend, `iptables v1.8.13 (nf_tables)`),
ufw 0.36.2-7, ufw-docker 251123-2. Tool: `xavier_os/scripts/omarchy/enable_ufw.sh` (runs on the workstation, drives the board over ssh).
User directive (2026-11-13): "if ufw is something default on omarchy we get that but dont forget to first ensure ssh isnt blocked".

## 1. Result

**ufw is ACTIVE and enabled for the next boot** (`ufw.service` enabled, `ENABLED=yes`), default deny incoming / allow outgoing, ssh allowed first (IPv4 and IPv6),
Omarchy's rules unchanged. Proved from the workstation with brand-new ssh connections (`ControlMaster=no`) after `ufw --force enable`: ssh over IPv4 and over
IPv6 (`2a01:e0a:802:bb90:4ab0:2dff:fe2b:7a91`, reachable from the workstation before and after), TCP/22 banner from build-host, an unused port times out (silent DROP), the
allowed LocalSend port answers RST, DHCP renew refreshes the lease, IPv6 default route and RA refresh work, Docker DNS + egress work, `docker_check.sh` 10/10.
The lockout guard (a transient 300 s timer that runs `ufw --force disable`) was armed first, verified, and cancelled only after the last check (227 s left).
**Not exercised: a reboot** (hard rule while the soak runs). The persistence is therefore unproven (section 8).

Soak attribution window (UTC, 2026-11-13; the 2 h `gpu2h` soak was running; no GPU/Hyprland/SDDM/CMA/clock/boot work, no reboot, no big I/O):

| Time | What |
|---|---|
| 15:56-15:58 | `plan`, `apply --dry-run`, `rollback --dry-run`, `status` (read-only); throw-away netns experiments (nothing on the host firewall) |
| 15:58:43-16:01:09 | attempt 1: ufw active from 15:59:01 (verification found two test-design errors, section 5), rolled back by hand 16:00:53-16:01:09 (0 rule diffs against the snapshot) |
| 16:02:25-16:03:52 | attempt 2: snapshot, guard armed 16:02:31 (fires 16:07:31), ufw enabled 16:02:41, 17 checks pass, guard cancelled 16:03:44, persisted |
| from 16:02:41 | **ufw active continuously** |
| 16:04-16:10 | post snapshot, tier-1 `--only SEC` and `--only NET` (26 s), `docker_check.sh` (58 s: pull busybox:1.37, build, compose; images cleaned up), the ufw.service drop-in |

Work on the board was ssh commands, one `docker run` per check, two netns/veth pairs for 4 s each. Any CPU/CMA/GPU effect on the soak in these windows is not
attributable to anything heavier than that (the ufw rules themselves cost nothing measurable: kernel log gained `[UFW BLOCK]` lines only for our own probes and
one LAN multicast datagram, UDP 27036 from a link-local neighbour to `ff02::1`).

## 2. Rule set (Omarchy defaults + ssh)

`ufw status verbose` after the apply (the `22/tcp` rules come first because the script adds them before running Omarchy's `firewall.sh`):

```
Default: deny (incoming), allow (outgoing), deny (routed)
22/tcp                ALLOW IN  Anywhere        # xavier-ssh
53317/udp, 53317/tcp  ALLOW IN  Anywhere        # LocalSend (Omarchy)
172.17.0.1 53/udp     ALLOW IN  172.16.0.0/12   # allow-docker-dns (Omarchy)
172.17.0.1 53/udp     ALLOW IN  192.168.0.0/16  # allow-docker-dns (Omarchy)
22/tcp (v6), 53317/udp (v6), 53317/tcp (v6)  ALLOW IN Anywhere (v6)
```

* `ufw allow 22/tcp comment 'xavier-ssh'`, **not** `ufw limit`: rate limiting would break tooling that opens many ssh sessions (ansible, the validation runs, the soak).
  `/etc/default/ufw` has `IPV6=yes`, so one command adds both families (verified: `22/tcp (v6)` is in the table and ssh over IPv6 works).
* Omarchy's own script (`/usr/share/omarchy/install/config/firewall.sh`, read fully) is run **unchanged except for its last two lines** (`sed -i ENABLED=yes` and
  `systemctl enable ufw`), which `enable_ufw.sh` runs only after the verification. The script refuses to run if upstream changed it (it checks that exactly two lines were dropped).
  Its ufw-docker part uses a `ufw status` shim for the chroot case; harmless here (ufw-docker 251123-2 `install` needs neither a running docker nor an active ufw).
* ufw-docker's `install` wrote the `# BEGIN UFW AND DOCKER` block to `/etc/ufw/after.rules` (IPv4, source/dest ranges 10/8, 172.16/12, 192.168/16) and `after6.rules` (IPv6, `fd00::/8`).
* Per listener (`ss -tulnp` before): `0.0.0.0:22` and `[::]:22` sshd -> allowed (xavier-ssh); `127.0.0.53/54:53` systemd-resolved stub, `127.0.0.1:33917` containerd -> loopback, ufw accepts `lo`;
  wayvnc listens on a unix socket only; nothing listens on 53317 (the rule is Omarchy's, inert until LocalSend runs); resolved has LLMNR and mDNS off, avahi is not running, nothing on 5353/5355, so no mDNS rule is needed.
* ufw's sysctls (`/etc/ufw/sysctl.conf`, applied by `ufw-init start`): `rp_filter` all/default 0/2 -> 1/1 (eth0 keeps its own 2), `accept_redirects` and `accept_source_route` 0, `icmp_echo_ignore_broadcasts` 1; `ip_forward` stays 1 (Docker's; not in ufw's list).
  Policies after enable: INPUT DROP, FORWARD DROP, OUTPUT ACCEPT for v4 and v6 (v6 FORWARD was ACCEPT before, now DROP; v6 forwarding is off anyway).

## 3. Network behaviour with ufw on (measured before / after)

| Check | Before | After |
|---|---|---|
| IPv6 default route (RA) | `expires 1632 sec` | `expires 1766 sec` at 16:04, `1761` at 16:10 after the 16:02 enable: the lifetime was **refreshed**, so unsolicited RAs are accepted (ufw's `before6.rules` permits ICMPv6 incl. NDP/RA) |
| IPv6 internet ping `2606:4700:4700::1111` | ok | ok |
| ping to the IPv6 gateway `fe80::3a07:...%eth0` | no reply | no reply (the router does not answer echo on its link-local address with or without ufw: not a ufw effect) |
| IPv4 gateway ping | ok | ok |
| DHCPv4 (systemd-networkd, 12 h lease) | `valid_lft 42978` | `networkctl renew eth0` -> `43199` after 1 s, address `192.0.2.11` unchanged: the server's reply (udp 67 -> 68) passes `before.rules`. DHCPv6 replies (fe80 547 -> 546) are in `before6.rules`; not separately exercised |
| ICMP echo from the workstation | not measured | answers |
| `nc` to unused port 18096 from the workstation | not measured (`[INFERENCE]` RST: nothing listens, no firewall) | **timeout** (DROP = default deny in force) |
| `nc` to 53317 (allowed, no listener) | not measured (`[INFERENCE]` RST) | refused (RST: passes the firewall, the stack answers) |

## 4. Docker with ufw + the DOCKER-USER block

* Container DNS + HTTP egress (`busybox` `nslookup` + `wget` through NAT MASQUERADE): works with ufw on (`docker_check.sh`: 10 pass / 0 FAIL, including `published port on the LAN address` and
  `compose` with service-name DNS). Container egress passes because ufw-docker's block returns early for container sources (`-s 172.16.0.0/12 -j RETURN`).
* The Omarchy `allow-docker-dns` rules (to `172.17.0.1:53`) are in the table, but nothing listens on `172.17.0.1:53` on this board (Omarchy's docker config, `daemon.json` dns + a resolved stub on docker0, is not installed, C05); they are inert and harmless.
* **ufw-docker semantics, corrected (this differs from the assumption in the task):** after `ufw-docker install` published container ports are **not** blocked from the LAN. The generated block is

  ```
  -A DOCKER-USER -j ufw-user-forward
  -A DOCKER-USER -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN
  -A DOCKER-USER -m conntrack --ctstate INVALID -j DROP
  -A DOCKER-USER -i docker0 -o docker0 -j ACCEPT
  -A DOCKER-USER -s 10.0.0.0/8 -j RETURN       # and 172.16.0.0/12, 192.168.0.0/16
  -A DOCKER-USER -d 10.0.0.0/8 -m conntrack --ctstate NEW -j ufw-docker-logging-deny   # and the other two ranges
  -A DOCKER-USER -j RETURN
  ```

  i.e. **sources inside RFC1918 are trusted, any other source is dropped** (with a rate-limited `[UFW DOCKER BLOCK]` log line). A container port published on the board is reachable from
  the LAN (the workstation `192.0.2.72` reached it in attempt 1 and again in attempt 2: logged as INFO), and blocked for a public source address. Proof of the block with a public source:
  a throw-away netns/veth client `198.51.100.2` (TEST-NET-2) -> `198.51.100.1:18095` (DNAT to the container): **blocked** by default (8 `[UFW DOCKER BLOCK] 198.51.100.2 -> 198.51.100.2 DPT=80` log lines),
  **reachable after `ufw-docker allow xufw-pub 80/tcp`** (adds `ufw route allow proto tcp from any to 198.51.100.2 port 80`), **blocked again after `ufw-docker delete allow`**. On this board the exposure that matters is the IPv6
  global address (`2a01:e0a:...`): Docker's IPv6 is off, so a published port is served on `[::]` by docker-proxy through INPUT, where ufw's default deny applies (not separately tested with a v6 client: the board's own INPUT policy is DROP).
  Decision for the user: keep Omarchy's default (LAN hosts trusted, internet blocked: fits a home LAN behind a NAT router), or `ufw-docker install --docker-subnets` (sources trusted only from Docker's own subnets, then even LAN hosts need `ufw-docker allow`); not done because it deviates from Omarchy.
  Opening a published port to a public source: `sudo ufw-docker allow NAME PORT[/tcp]`.
* Measured in a netns (`ufw-init --datadir` on a copy of `/etc/ufw` plus a Docker-like `DOCKER-USER`): **`ufw-init stop` / `ufw disable` does not remove ufw's chains and DOCKER-USER rules**, it flushes the ufw chains and sets
  INPUT/OUTPUT/**FORWARD policy ACCEPT** (a Docker host loses its FORWARD DROP), leaving 41 `ufw` lines per family. Consequences: (a) `rollback` removes the jumps and chains, flushes DOCKER-USER (only when the snapshot had no rules in it) and restores the FORWARD policy
  from the snapshot (tested live: the normalised `iptables-save`/`ip6tables-save` rule lists differ from the pre-state snapshot by 0 lines, 0 ufw lines left, policies as in the snapshot); (b) the guard timer is `systemd-run ... -p Type=oneshot -p 'ExecStartPost=/usr/bin/iptables -P FORWARD DROP'` (v4/v6 according to the pre-state) so a fired guard does not leave FORWARD open.

## 5. The script and what the first apply taught

`enable_ufw.sh [plan|apply|rollback|status] [--dry-run] [--host H] [--guard-seconds N] [--snapshot DIR] [--no-docker-tests]` (header has the full contract):

* `plan` (default, read-only): state, kernel capability (`iptables_probe.sh` in a netns: 33 ok / 0 FAIL / 1 optional skip), reachability of 22 over v4/v6/build-host, the steps.
  `apply` **refuses** (exit 4) when the probe fails (the stock `primary` kernel case), when ufw / ufw-docker / `firewall.sh` is missing, when sshd is not on 0.0.0.0:22, when `IPV6` is not `yes`.
* `apply`: snapshot (`/var/lib/xavier-ufw/<UTC>/`: `/etc/ufw`, `/etc/default/ufw`, iptables-save, ip6tables-save, sysctls, listeners, network; `pre-state` = the first snapshot taken while ufw was inactive) -> guard armed and verified in `systemctl list-timers` ->
  the enable runs as a **detached transient unit** (`xavier-ufw-apply.service`, writes `apply.log`/`apply.done`), so a cut ssh connection cannot interrupt it and the guard fires on its own -> verification from the workstation -> commit (stop the timer, `systemctl enable ufw`, the kernel drop-in, one more fresh ssh) or rollback.
  If ssh stops answering the script waits for the guard and then rolls back; SIGINT leaves the guard armed.
* `rollback`: described in section 4; `--dry-run` prints the steps and the snapshot listing. Tested live once (below).
* `status`: board state plus a fresh ssh and port probes from the workstation.

What attempt 1 (15:58:43Z) found, all fixed in the script, none touched the board's reachability (ssh answered on every fresh connection throughout):
1. macOS `nc -z` prints nothing without `-v`, so "refused" looked like "timeout" for port 53317 (check now `nc -vz`).
2. The ufw-docker assumption of the task (section 4) was wrong; the check was replaced by the public-source netns client, and the LAN reachability is logged as INFO.
3. A bug in `rollback`: it sourced `meta.env`, whose values contain spaces, so the rollback script failed after `set -u`; the driver then treated a script failure as "ssh is down" and slept for the guard. Fixed (values parsed with `sed`; script failures and ssh failures (rc 255) are separated).
   The rollback was then run by hand: `ufw disabled`, `/etc/ufw` restored, 0 leftover ufw lines (v4 0 / v6 0), policies INPUT ACCEPT / FORWARD DROP / OUTPUT ACCEPT (v6 FORWARD ACCEPT as in the snapshot), rule diff 0 / 0, guard stopped, `ssh` fine. That is the real rollback test.
The guard's `ExecStartPost` property syntax was checked first with a harmless transient timer (`xufw-guardtest`, 2 s).

## 6. Verification of attempt 2 (all from the workstation, fresh connections)

17 pass, 0 fail, 0 not exercised: fresh ssh IPv4; fresh ssh IPv6 (`-6 -o HostName=<global v6>`, host key by alias); build-host -> `192.0.2.11:22` banner `SSH-2.0-OpenSSH_10.6` (build-host has no ssh key to the board, so a banner read over `/dev/tcp`, no keys created);
unused port times out; 53317 passes (RST); ICMP echo; IPv6 gateway ping unchanged; IPv6 default route; IPv6 internet ping; IPv4 gateway ping; DHCP renew; docker DNS + egress; published port from the board; public-source client blocked;
open after `ufw-docker allow`; blocked after `ufw-docker delete allow`; fresh ssh after the guard was cancelled. Raw logs: `34-evidence/apply-attempt1-rolled-back.log`, `34-evidence/apply-attempt2-committed.log`.
Tier 1 on the board after the apply (`run_on_board.sh --profile mainline-l4 --only SEC|NET --no-gpu`, files in `34-evidence/`): **SEC-06 PASS** ("ufw active, 22/tcp allowed"), SEC group 5 pass / 0 fail / 6 warn (the pre-existing accepted risks), NET 7 pass / 0 fail / 1 warn.
NET-08 warns about `tcp/127.0.0.1:33917`: that is containerd's loopback port (random per start, present since Docker runs), not a ufw effect and not reachable from outside; the allowlist matches by port number so a loopback ephemeral listener needs a wildcard (not changed here).
`docker_check.sh --expect-backend iptables`: 10 pass / 0 FAIL (`34-evidence/docker_check-ufw-active.txt`).

## 7. Install path (omarchy-desktop flow)

`install_omarchy_desktop.sh` gained a `firewall()` step (`--firewall auto|no`, default `auto`), after the package install and before the overlay: when `ufw`, `ufw-docker` and Omarchy's `firewall.sh` exist **and the running kernel loads ufw's real v4 + v6 rules**
(`ufw-init --datadir <copy of /etc/ufw> force-reload` in a throw-away netns, > 40 rules per family; this is the report-30 method), it runs `ufw allow 22/tcp comment 'xavier-ssh'` first and then `firewall.sh` unchanged (so `ENABLED=yes` and `systemctl enable ufw`:
ufw comes up at the next boot, nothing is started now), writes `/etc/systemd/system/ufw.service.d/10-xavier-kernel.conf` (`ConditionKernelVersion=*xavier*`) and flips the `00-xavier-omarchy.preset` line from `disable ufw.service` to `enable ufw.service`
(otherwise a later `preset-all` would undo the persistence). On a kernel that cannot load the rules (the stock 5.10 `primary` entry) it prints a warning and configures nothing. `remove_omarchy_desktop.sh` leaves the firewall in place on purpose.
Tested: `bash -n`, shellcheck (no finding in the new code), and `ufw_loads_here` extracted and run on the board as root: rc 0 (real v4 + v6 rules load in a netns on `-xavier3-gpu`; netns and temp dir cleaned up). The whole step was **not run** on the board (the installer's `--dry-run` resolves packages against a pacman database copy: too heavy during the soak) and the negative case (a kernel that cannot load the rules, i.e. the stock one) was not exercised: not bootable during the soak.

## 8. Persistence, ordering, failure modes (read from the unit; reboot not exercised)

`ufw.service`: `Type=oneshot`, `RemainAfterExit`, `DefaultDependencies=no`, `After=systemd-sysctl.service`, **`Before=sysinit.target`**, `WantedBy=multi-user.target` only, `RequiredBy=` empty.
`docker.service` (`After=docker.socket ... network-online.target`), sshd (`After=sysinit.target network.target ... basic.target`) and network-online.target all order after `sysinit.target` (read with `systemctl show`), so the rules (and ufw-docker's `DOCKER-USER` chain, created by ufw's `after.rules`) exist before Docker inserts its `FORWARD -j DOCKER-USER`. Nothing requires ufw, so **a failing ufw start cannot block boot**; the price is fail-open (no firewall) and a failed unit.
Whether a half-failed `ufw-init start` could leave the DROP policy without the ssh rule was not traced (`[INFERENCE]` no: `ufw-init` builds its chains and loads `before`/`user`/`after` rules with `iptables-restore -n`; the live `ufw enable` loaded everything in under 2 s and the same files load in a netns). The ssh rule is in `user.rules`/`user6.rules`, loaded in the same run. On the stock kernel the drop-in skips the unit (no half-loaded rules). `systemd-analyze verify ufw.service` shows only the unrelated `nv-update-verifier.service` URL notices.
First boot after this change: ufw starts before Docker, a combination only the netns experiments exercised (Docker-like chains), not the real daemon: that is what the reboot check in section 9 is for.
Until that boot, `systemctl is-active ufw` reads `inactive` although `ufw status` is active: the rules were loaded by `ufw enable` (ufw-init), not by the unit. Do not read that as a failure now; after the reboot the unit must read `active`.
Order of ufw's own steps at boot: ufw rules (incl. the DOCKER-USER block, `:DOCKER-USER` created by ufw first) -> docker finds the chain and only inserts its `FORWARD -j DOCKER-USER`. The ssh rule is in `user.rules`/`user6.rules` and is loaded with them.

## 9. What to check after the next reboot (Main)

From the workstation, with a fresh connection: `ssh xavier 'systemctl is-enabled ufw; systemctl is-active ufw; sudo ufw status | head -12; systemctl list-units --failed --no-legend; sudo iptables -S DOCKER-USER'`.
Expected: ssh comes up within ~60 s (the L4 baseline 54-61 s); `enabled`; `active` (exited); `Status: active` with `22/tcp ALLOW IN # xavier-ssh`, 53317 and the two `allow-docker-dns` rules; no failed unit; the ufw-docker block in `DOCKER-USER`;
then `xavier_os/scripts/usb/docker_check.sh --expect-backend iptables` (container egress after `ufw` started before Docker) and `xavier_os/scripts/omarchy/enable_ufw.sh status`. If ssh does not come up: build-host serial console (`ttyUSB3`, user `user`), `sudo ufw --force disable`, and report which rule failed to load (`journalctl -b -u ufw`).
If it is fine, `FEATURES.md` `C06` can go to WORKS (persistence proven) and `X03` loses its caveat except the ufw-docker RFC1918 note.

## 10. Caveats and open points

* Reboot persistence: unproven (section 8). Rollback: `enable_ufw.sh rollback` (pre-state `/var/lib/xavier-ufw/pre-state` = `20261113T155843Z`), tested live in attempt 1.
* ufw-docker default trusts RFC1918 sources (section 4); the choice of `--docker-subnets` is the user's.
* ufw logs blocked packets at `LOGLEVEL=low` (`[UFW BLOCK]` in the kernel log: our own probes and LAN multicast noise such as UDP 27036 discovery); the soak's kernel-log check (`dmesg` lines) can see them. `ufw logging off` would silence them; not changed (Omarchy default).
* The firewall does not change who may try ssh: port 22 stays open to everyone, password auth and NOPASSWD sudo stay (the user declined other hardening).
* NET-08 lists containerd's `127.0.0.1:<random>`; unchanged.
* Pre/post snapshots: `docs/research/state-snapshots/pre-ufw-20261113.txt`, `post-ufw-20261113.txt` (read-only commands; `scripts/probe/probe.sh` was not used: its full run is heavier than needed during the soak).
