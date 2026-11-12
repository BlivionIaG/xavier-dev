# ADR 0013 - Default boot entry policy: `primary` stays DEFAULT until the retry-counter evidence and a recovery rehearsal exist; one sanctioned tool flips it

- Status: **Proposed** (2026-11-12). Nothing is flipped by this ADR; it defines the gates and the tool. Decision D8 of ADR 0009 item 1 ("flipping DEFAULT needs its own ADR").
- Date: 2026-11-12. Author: RetryCounter. Parents: ADR 0003 (UEFI RootfsStatus lockout), ADR 0009 (mainline ladder; DEFAULT/TIMEOUT unchanged), ADR 0011 (NVMe Arch), ADR 0006 (extlinux label method).
- Evidence: `docs/research/omarchy-port/26-retry-counter.md` (counter mechanics, `nvbootctrl` disassembly, evidence protocol), reports 14, 24, 25 (L4 desktop works; section 8 aborted probe). Tools: `xavier_os/scripts/usb/{set_default_label.sh,retry_probe.sh,test_retry_default_fixture.sh}`, existing `apply_extlinux_label.sh`, `e1_serial.sh`.

## Context

The L4 entry (`arch-mainline-L4`, 6.18.63-xavier1-gpu: display, CUDA, Hyprland) is the desktop the user wants. The boot menu only takes its digit from the serial console (`ttyTCU0`, `L4TLauncher.c:1360-1368`, report 07); the user has no serial console, so today L4 can only be reached by an agent with build-host's serial. The only no-serial way to reach L4 is to make it the DEFAULT.

Facts (report 26, with sources):

1. The UEFI retry counter is one 2-bit field in the PMC scratch word `0x0C39041C`, decremented at every L4TLauncher start whatever the entry; a fresh state (power cycle, or `nvbootctrl verify` which zeroes the word) allows **three** starts, the **fourth** sets `RootfsStatusSlotA = 0xFF` and every later start boots recovery (ADR 0003).
2. `nvbootctrl verify` on `efi=noruntime` exits 0, which proves the single 32-bit store to that word executed; whether it takes effect on the mainline kernel is **not measured** (every L1-L4 run had at most 2 starts between two primary verifies). On the stock kernel it is proven (10 warm reboots, report 17).
3. The counter is **not observable** through any supported interface (`-t rootfs dump-slots-info` is gated on `RootfsRedundancyLevel == 1`; ours is 0); the measurement route (Option R) needs explicit approval and is not run yet.
4. L4TLauncher boots exactly **one** extlinux entry. There is **no fallback to the next label**. Automatic fallback exists only when loading/`StartImage` returns an error (then the `kernel` partition = the stock kernel, `L4TLauncher.c:2394-2470`). A kernel that boots and hangs/panics never returns and is never reset: with `DEFAULT` = L4 and a hanging L4, **every** boot hangs.
5. A hang is recovered only by a physical power cycle plus the serial menu key (`0`), i.e. by an agent with build-host's serial; the lockout (`0xFF`) additionally needs the UEFI menu or the flash-initrd route (ADR 0003).
6. Rejected tricks that would add warm resets: `panic=`, a watchdog auto-reset (ADR 0009 item 9). Each reset is a start; four are the lockout.

## Options

| | Option | Desktop without serial | Recovery from an L4 that hangs | Counter exposure | Verdict |
|---|---|---|---|---|---|
| A | `primary` stays DEFAULT; L4 only by serial key (status quo) | no | n/a (DEFAULT never L4) | none | **now** |
| B | `arch-mainline-L4` DEFAULT, `primary` = serial rescue key `0`, `arch-usb` = key `1` | yes | needs serial + physical power cycle every time | L4's verify must be proven effective | **after the gates** |
| C | `primary` DEFAULT, L4 chosen by a one-shot "try next boot" | would be ideal | | | **impossible**: extlinux has no BootNext/one-shot; L4TLauncher has no fallback label |
| D | `primary` DEFAULT as a trampoline that `kexec`s into the 6.18 kernel after a health gate | yes | stays on primary after a failed trial (marker file) | primary's verify runs first | **not evaluated**: needs `CONFIG_KEXEC` in the 5.10 tegra kernel (unchecked), GPU/display hand-over after kexec on T194 is unknown [INFERENCE]; open item for a later ADR |
| E | GRUB/other chain with boot counting | yes | counts only returned errors, not hangs | double starts | rejected here (changes the UEFI boot mode `L4TDefaultBootMode`, report 05); no hang protection either |

## Decision

1. **`primary` remains DEFAULT** (extlinux order stays: 0 primary, 1 arch-usb, 2 L1, 3 L2, 4 L4 as of the last `apply_extlinux_label.sh status`). Nobody edits `DEFAULT` by hand, by `apply_extlinux_label.sh` (it never touches `DEFAULT`, ADR 0009) or by `omarchy-jetson-boot`'s `SET_DEFAULT` (it writes a `# DEFAULT-WAS` marker; that interplay is why the sanctioned tool below owns its own state file and backups).
2. **Option B is allowed only when all gates pass**, recorded in a report with the ledger files:
   * **G1 counter:** the report-26 protocol (section 7) passed: Option R S0-S4 with the decision table's first row, or, only with Main's explicit approval and the serial UEFI-menu recovery rehearsed, the section 7.3 fourth-start test. A failed G1 means B is rejected and L4 stays a manual rung (never more than 2 consecutive non-primary starts per primary verify).
   * **G2 recovery rehearsal, with serial attached:** `set_default_label.sh set arch-mainline-L4 --i-understand-recovery-needs-serial`, cold power cycle with an armed `pick 0`, boot primary, `set_default_label.sh restore`, verify the DEFAULT line is byte-identical to the original (the tool's own test does this on a fixture; this is the same on the board). The UEFI-menu recovery (OS chain A status = Normal) opened and left without a change.
   * **G3 L4 reboot loop:** at least 10 consecutive L4 warm reboots with no key (`reboot_loop.sh --count 10 --digit ''` adapted to the L4 login/verifier checks), each with a successful `nvbootctrl verify` (manual or unit) and `MTC` growing by exactly one per reboot in the ledger.
   * **G4 unattended desktop:** the L4 session reaches the login/desktop with no manual step (GPU module load, DRM master, autostart; the state recorded in reports 24/25 must be re-confirmed after a cold boot).
   * **G5 user acceptance:** the user has been told in writing that if the desktop does not appear, recovery requires a physical power cycle **and** an agent with build-host's serial (no self-service recovery), and that repeated hard resets during boot can lock the board (fourth start).
3. **The flip tool** is `xavier_os/scripts/usb/set_default_label.sh` and only it: `status | set LABEL | restore`; `--dry-run` runs every guard and prints the one-line diff; it edits **only** the `DEFAULT` line, refuses unless the extlinux file has exactly one `DEFAULT`, no CR, the label among the first 10 options (`MAX_EXTLINUX_OPTIONS`), its `LINUX`/`FDT`/`INITRD` files present and non-empty, the rescue label (`--rescue`, default `primary`) present with its files, and `TIMEOUT > 0` (0 = no menu at all, `L4TLauncher.c:1325-1328`); it needs `--i-understand-recovery-needs-serial` for any target other than the rescue label (checked last, so `--dry-run` shows the other failures first); keeps `.xavier-orig` (shared with `apply_extlinux_label.sh`), `.xavier-prev-<ts>` backups and the verbatim previous DEFAULT in `<extlinux.conf>.xavier-default-orig` for `restore`; writes atomically, verifies line by line, undoes on failure. Setting the rescue label back needs no flag. 66 fixture checks pass on build-host (loop-mounted ext4): byte-identical restore, guards, edge cases (no final newline, duplicate/missing DEFAULT, CR, 11th label), `e2fsck` clean.
4. **`TIMEOUT` stays 30** (3.0 s): shorter windows would make the serial pick unreliable, 0 removes it. No `panic=`, no watchdog resets.
5. **After a flip** every L4 boot must run `nvbootctrl verify` (the unit `nv-update-verifier.service` stays enabled; do **not** mask it, it is shared with primary: report 26 section 5).

## Recovery runbook (DEFAULT = L4 and L4 does not come up)

Not for the user alone: it needs an agent with build-host's serial.

1. Symptom: no ping/ssh within ~10 minutes of power-on. Do **not** press reset or `sysrq` repeatedly: each is a start; the fourth is the lockout.
2. build-host: save the failed boot first: `bash ~/xavier-build/e1_serial.sh start NAME` is already running (it must be, any boot under this policy is captured), `e1_serial.sh show 200` into the report; never print the serial password.
3. Arm the one-shot key **before** the power-up: `nohup bash ~/xavier-build/e1_serial.sh pick 0 400 &` (digit `0` = `primary`; `1` = `arch-usb`, use it if the NVMe root itself is broken; read the digits from `set_default_label.sh status`).
4. The user (or anyone at the board) does a physical cold power cycle: barrel plug out/in (this also clears the scratch counter). Never a warm reset.
5. `e1_serial.sh await 'Linux version 5.10' 150`, then `await 'login:' 180`; `ssh xavier` is primary.
6. On primary: `sudo bash set_default_label.sh restore` (or `set primary`), then check `sudo nvbootctrl verify` ran (unit state) and `status` shows `[DEFAULT]` on `primary`; run `retry_probe.sh LOG --label recovery`; collect the L4 serial log for the diagnosis.
7. If the serial shows `Attempting Recovery Boot` / no extlinux menu: lockout, `RootfsStatusSlotA = 0xFF`. Recover through the UEFI menu (serial, ESC at the logo: Device Manager -> NVIDIA Configuration -> L4T Configuration -> OS chain A status = Normal), or the ADR 0003 flash-initrd route (`scripts/hacks/uefi_vars_dump.py --set`). Both documented, the first still to be rehearsed (G2).
8. If build-host or its serial adapter is down, the board cannot be recovered by anyone else. B therefore adds build-host's serial as a **standing dependency**; the user must accept that (G5).

## Consequences

* Positive: the DEFAULT flip becomes a single guarded, reversible, tested step; the counter question has an explicit measurement; the "no fallback label" fact is on record.
* Negative: until G1-G5, the user cannot start the L4 desktop without an agent (unchanged from today). The measurement (Option R) is not run yet and needs approval; the fourth-start alternative can lock the board.
* Residual risks even after B: a hanging L4 hangs every boot (recovery needs serial); four unplanned warm starts before a verify lock the board, with any entry; the register identity between the public r35.6.1-r35.7 sources and the board's R35.6.5 firmware is [INFERENCE]; `RootfsStatusSlotA = 0xFF` recovery paths are documented, not rehearsed on this board with the UEFI menu.
* Docs to update at the time of an actual flip: `docs/projects/omarchy-xavier.md` (D8), the `arch-mainline-L4` section of report 24, and any AGENTS.md line that states which entry is DEFAULT (owned by Main).
