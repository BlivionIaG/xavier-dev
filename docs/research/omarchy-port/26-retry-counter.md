# 26 - The UEFI rootfs retry counter: where it lives, what `nvbootctrl verify` writes, what we can observe, and the evidence protocol for DEFAULT=L4 (2026-11-12)

Author: RetryCounter. Question from Main: may the L4 entry (`arch-mainline-L4`, 6.18.63-xavier1-gpu, `efi=noruntime`) become the extlinux DEFAULT, i.e. does `nvbootctrl verify` run from that boot really reset the UEFI boot retry counter, so that repeated L4 boots cannot re-create the ADR 0003 lockout (`RootfsStatusSlotA = 0xFF`)?
Tags used: **[SOURCE]** edk2-nvidia code (raw files fetched from GitHub, tags `r35.6.1`..`r35.6.4` and `r35.7`; `L4TRootfsValidation.c` is **byte-identical** in all five, `L4TLauncher.c` r35.6.1 = r35.6.4, r35.7 differs only in the copyright year; the board's firmware is R35.6.5, which has no public tag, so the identity is [INFERENCE] for the last step); **[DISASM]** instruction-level reading of the shipped `nvbootctrl` binary (closed source: it is not in `public_sources.tbz2`, which holds no bootloader tools; `l4t-tools 35.6.5-1`, sha256 `521a2584695e5a1bd07cdae6caea1ea737424be8d8de9214f6e0e2422a1e00e0`, **the same file on the board and in build-host's rootfs tree**; disassembled off-board with the BSP's `aarch64-linux-objdump`, never executed); **[BOARD]** a read-only observation made once on `primary` (listed in section 4.4); **[DOC]** an earlier report/ADR of this repo; **[INFERENCE]** not observed.
Hard rule kept: nothing in this work read, mapped or wrote `/dev/mem`, `/dev/kmem` or `/dev/port` itself. The only access to the scratch word is `nvbootctrl`'s own (its `verify`, and its `-t rootfs dump-slots-info` through Option R, section 10). The first version of this report (off-board analysis, one read-only look at primary) is sections 0-9; the measured results of the evidence run are **section 10**, which supersedes the "not yet measured" statements in 0.4-0.7, 3.4 and 7.

## 0. Answers in one page

1. **Where the counter lives:** in a PMC scratch register, **SR_RF = physical `0x0C39041C`** on T194 (`NVIDIA.dec:313`, `PcdRootfsRegisterBaseAddressT194`), not in a UEFI variable. Layout (`L4TRootfsValidation.h:11-24`): bits 0-15 magic `0xFACE`, 16-17 current slot, 18-19 retry count slot B, **20-21 retry count slot A**. It survives warm reset and is cleared by a power cycle. UEFI variables hold only (a) the *status* `RootfsStatusSlotA/B` (NV; `0` normal, `0xFF` unbootable) and (b) the configuration `RootfsRetryCountMax = 3` and `RootfsRedundancyLevel = 0` (DT overlay, volatile "runtime, locked": `L4TConfiguration.dts:35-44`). **No variable named `RootfsRetryCountA/B` exists** [BOARD: efivarfs lists exactly 7 Rootfs/BootChain/L4T variables, section 4.4].
2. **The rule** (L4TRootfsValidation.c:522-605, 709-749): every L4TLauncher start with a valid register decrements slot A's count *if it is not 0*; at 0 the start is refused. From a fresh state (cold boot, or after `verify`) the register is invalid, UEFI initialises it to Max = 3 and then decrements: **the first, second and third start boot; the fourth start is the lockout** (recovery boot, `RootfsStatusSlotA := 0xFF`). Earlier reports said "count 3 -> 0 = unbootable"; that is off by one (section 5).
3. **What `nvbootctrl verify` does** [DISASM]: (i) `BootChainFwStatus` handling through efivarfs/ESP file (a no-op, "Info: variable BootChainFwStatus is not found", when the variable is absent, which is always the case here); (ii) **one 32-bit store of `0` to SR_RF (0x0C39041C)** through `mmap` of `/dev/mem` page `0x0C390000`. It does **not** write a retry count: it invalidates the magic, and the *next UEFI start* re-initialises the count to Max (above). Step (ii) needs no EFI runtime service, so it works under `efi=noruntime`; exit status 0 means that open, mmap and store all succeeded.
4. **Is the counter observable by us?** Not through any supported interface: `nvbootctrl -t rootfs dump-slots-info` prints it only when the locked variable `RootfsRedundancyLevel == 1`, which it is not (section 3.3). **Option R (section 6.2) works**: the unmodified `nvbootctrl` inside a private mount namespace with synthetic variables prints it; it was dry-proved against the real binary under qemu-user with a plain file as the memory node (`test_retry_counter_fixture.sh`, 26 checks; strace: one open, one 4096-byte mmap at `0xc390000`, nothing else), then used on the board about 55 times without incident (section 10).
5. **Measured (2026-11-12, section 10): `nvbootctrl verify` on the mainline L4 boot resets the counter.** On two consecutive L4 starts the counter read **2 before** and **3 after** the manual verify (3 = register invalid = Max). Then 10/10 L4 warm reboots with the unit's own verify, and 6/6 unattended boots with DEFAULT = L4 (no key), every one ended with the counter at 3, the desktop rendered, CUDA passing and the journal unchanged. Also on the stock kernel: 10/10 reboots (report 17 line 308).
6. **Protocol:** section 7, executed as 7.2 (Option R) with the guard of section 10.1: no reboot is issued unless the counter reads 3, so at most one start is ever unverified. The deliberate fourth start of 7.3 was never needed.
7. **Policy:** ADR 0013 is **Accepted**; DEFAULT = `arch-mainline-L4` since 2026-11-12 with `primary` (0) and `arch-usb` (1) kept as serial-menu entries. L4TLauncher has **no fallback to the next label** after a failed or hung kernel (section 2.4): a hanging L4 needs a cold power cycle plus build-host's serial key (ADR 0013 runbook).

## 1. Method

* edk2-nvidia files read at `r35.6.1`: `Silicon/NVIDIA/Application/L4TLauncher/{L4TLauncher.c,L4TLauncher.h,L4TRootfsValidation.c,L4TRootfsValidation.h}`, `Silicon/NVIDIA/Library/PlatformResourceLib/{PlatformResourceLib.c,T194ResourceConfig.c}`, `Silicon/NVIDIA/NVIDIA.dec`, `Silicon/NVIDIA/Tegra/DeviceTree/L4TConfiguration.dts`, `Silicon/NVIDIA/Include/NVIDIAConfiguration.h`. Copies in `/tmp` only (not committed); build-host work directory `~/xavier-build/RetryCounter/` (copy of the binary, `nvbootctrl.dis`, fixtures).
* `nvbootctrl` has no public source in the BSP: `public_sources.tbz2` (build-host `~/xavier-build/kernel/src`) contains kernel, gstreamer, atf, optee, dtc etc. but no `nvbootctrl.c`, no `tegra-bootloader-update`, no UEFI sources. The OE4T `tegra-boot-tools` is a clean-room replacement and is **not** the binary on the board. All statements about nvbootctrl below come from its disassembly (addresses are virtual addresses in the ELF; `.text` 0x18e0, `.rodata` 0x41c8, `.data` 0x17000).
* The saved variable store `docs/research/state-snapshots/uefi_variables-mmcblk0p39-pre-fix-20261110.bin` (`scripts/hacks/uefi_vars_dump.py`) was listed offline: 52 output lines (live records), none of them a retry count; `RootfsStatusSlotA ff000000` (the ADR 0003 lockout), `MTC 1d000000`.

## 2. L4TLauncher: counter, decrement, lockout, fallback [SOURCE r35.6.1]

### 2.1 Where each piece lives

| Item | Where | Cite |
|---|---|---|
| Retry count A / B, current slot, magic `0xFACE` | **SR_RF**, T194 `0x0C39041C`; read `MmioRead32`, written `MmioWrite32` | `T194ResourceConfig.c:503-525`; `NVIDIA.dec:313`; layout `L4TRootfsValidation.h:11-24` |
| Boot-chain register SR_BL (chain select/status bits 22/23) | `0x0C390418` | `NVIDIA.dec:310`, `T194ResourceConfigPrivate.h:103-104,113-124` |
| Boot-ROM chain register SR_BR | `0x0C390568` | `NVIDIA.dec:307` |
| `RootfsStatusSlotA/B` | NV UEFI variables (variable store `mmcblk0p39`), `0` normal / `0xFF` unbootable | `L4TRootfsValidation.c:26-38`; `NVIDIAConfiguration.h:23-24` |
| `RootfsRetryCountMax = 3`, `RootfsRedundancyLevel = 0` | DT overlay variables, "runtime; locked", not in the NV store | `L4TConfiguration.dts:35-44` |
| `BootChainFwCurrent`, `BootChainOsCurrent` | volatile, set by UEFI/L4TLauncher at every start (`ProcessBootParams`) | `L4TLauncher.c:1650-1712` |
| `BootChainFwNext`, `BootChainFwStatus` | created only by firmware updates; "is not found" is the normal state | `L4TRootfsValidation.c:51-62,103-114` |
| `RootfsRetryCountA/B` as variables | **do not exist** in this source | grep of the whole tree and [BOARD] |

### 2.2 Per-start state machine (`ValidateRootfsStatus`, redundancy 0 = BOOT_ONLY, our configuration)

`ValidateRootfsStatus` is called from `ProcessBootParams` (`L4TLauncher.c:1702`) **once at every L4TLauncher start**, before the boot menu, whatever the chosen entry will be.

| Start since the last *reset event* (cold power cycle, or a `verify` store) | SR_RF before | What UEFI does | Result |
|---|---|---|---|
| 1 | invalid (magic != `0xFACE`) | `InitializeRootfsStatusReg` (:233-302): count A := `RootfsRetryCountMax` = 3 (0 if `RootfsStatusSlotA == 0xFF`, :270) and decrements (:717-718) | boots, A = 2 |
| 2 | A = 2 | decrement | boots, A = 1 |
| 3 | A = 1 | decrement | boots, **A = 0** |
| **4** | A = 0 | `IsRootfsSlotBootable` false (:543-548) -> `BootMode := RECOVERY`, `RootfsStatusSlotA := 0xFF` queued (:730-731) and written by `CheckAndUpdateVariable` (:864, `gRT->SetVariable`, boot services), SR_RF := 0 (:746) | recovery kernel; **no extlinux, no menu** |
| every later start | status `0xFF` | `IsValidRootfs` false (:457-461) -> recovery again, SR_RF := 0 (:688-704) | stays locked until the variable is reset |

So a fresh state allows **three** starts; the fourth is the lockout. A reset event is any of: power cycle (scratch cleared), or `nvbootctrl verify` (stores 0). `BootChainFwNext` is not involved at redundancy 0 (the `ResetCold` at :894 belongs to the A/B branch only).

### 2.3 What counts as a "start"

Any trip through L4TLauncher: a Linux `reboot`/PSCI reset, a UEFI `ResetCold`, the 5-minute UEFI watchdog (armed before `StartImage`, :1543, :2380), `sysrq-b`, the reset button [INFERENCE]. It is the same for every entry; **entry choice does not matter**. Only a power cycle gives a fresh count, with no help from software.

### 2.4 Fallback behaviour after the decrement (this answers the ADR 0013 question)

`L4TLauncher.c:2394-2470` (DIRECT mode, `L4TDefaultBootMode = 1`):

* `ProcessExtLinuxConfig` (:1147-1300) parses `TIMEOUT` (:1199), `DEFAULT` (:1207), up to `MAX_EXTLINUX_OPTIONS = 10` labels (`L4TLauncher.h:52`; the rest is ignored). The `DEFAULT` label's index is found by `StrCmp` (:1270-1280); an unknown `DEFAULT` leaves index **0** (the first label).
* `ExtLinuxBootMenu` (:1314-1386): **`TIMEOUT 0` or a single label = return DEFAULT without printing anything** (:1325-1328): no key can select anything then. Otherwise it prints the menu, waits `Timeout/10` s (extlinux `TIMEOUT 30` = 3.0 s), takes `0`..`N-1` from `gST->ConIn` (the serial console ttyTCU0, as measured, report 07), any other key or silence = DEFAULT.
* `ExtLinuxBoot` (:1388-1560) is called **once with the chosen option** (:2406). It loads FDT/initrd/kernel and `StartImage`s the EFI-stub kernel after arming the 5-minute watchdog. If *loading* fails or `StartImage` **returns an error** (missing file, "invalid FDT", stub error), the code sets `BootMode := BOOTIMG` (:2409) and runs "Attempting Kernel Boot" (:2454): the `kernel`/`kernel-dtb` partition, i.e. the stock kernel; if that fails and a rootfs is valid it calls `ResetCold()` (:2459-2460), which is another start. **There is no "try the next label".** A kernel that boots and then **hangs or panics** never returns: after the EFI stub's `ExitBootServices` the UEFI watchdog no longer applies [INFERENCE: standard EDK2, report 14 section 4], and no reset happens. This matches every observed L-rung hang (cold power cycle needed).
* A bad/unreadable `extlinux.conf` also ends in the BOOTIMG fallback (:2397-2402; [DOC] observed in Phase C).

## 3. `nvbootctrl` [DISASM of l4t-tools 35.6.5-1]

### 3.1 The register access function (`.text` 0x2b28; wrappers 0x2dc0 read, 0x2da0 write)

* A table in `.data` (0x17070, entries of 32 bytes: chip-id string, register index, base, offset) maps `TEGRA_CHIPID` from `/etc/nv_boot_control.conf` (`0x19` on this board, [BOARD] snapshot) and an index to a physical address:

| chip | index 0 | index 1 | index 2 |
|---|---|---|---|
| `0x19` (T194) | `0x0C390000 + 0x568` (SR_BR) | `0x0C390000 + 0x418` (SR_BL) | **`0x0C390000 + 0x41C` (SR_RF)** |
| `0x23` (T234) | `+0x3cc` | `+0x3a4` | `+0x3a8` |

  These equal the edk2 PCDs exactly (`NVIDIA.dec:307,310,313`; T234 `0x0C3903A8`).
* The function computes `addr = base + offset`, opens `/dev/mem` with `O_RDWR|O_SYNC|O_CLOEXEC` (flags `0x101002`), `mmap`s **one 4 KiB page** `addr & ~0xFFF` (= `0x0C390000`) `PROT_READ|PROT_WRITE`, `MAP_SHARED`, and then does **exactly one** aligned 32-bit access: `ldr w1,[x0,#(off & ~3)]` for a read (0x2c78) or `str w1,[x0,#...]` for a write (0x2ccc), then `munmap`/`close`. It reads *only the one word*.
* This is the mechanism of the strace seen in report 25 section 8.2 ("`/dev/mem` mmap'ed at physical 0xc390000, 4 KiB"): the **page** is the mapping granule, the **word** at 0x41C is the access. The hang of 2026-11-12 came from reading the whole page (every register of the `0x0C390000` scratch block), which `nvbootctrl` never does; it must not be repeated, by anyone, by any route (note also that an ordinary `pread()` on `/dev/mem` is not equivalent to nvbootctrl's `mmap` + `ldr`: on arm64 `read_mem` goes through `xlate_dev_mem_ptr`/`ioremap_cache` [INFERENCE: kernel source from memory, not re-read here], i.e. a cacheable mapping of device space, whereas `mmap` of `/dev/mem` uses a device attribute).

### 3.2 `verify` (default target bootloader; main at 0x1be4-0x1c1c, verify op 0x3020)

1. `ops->verify` (0x3020): builds `<efivars>/BootChainFwStatus-781e084c-...`, `access(R_OK)`; absent -> prints "Info: variable BootChainFwStatus is not found." and returns 0 (our case, always); present -> reads it, prints success/failed, deletes it (efivarfs, or the ESP file route `/opt/nvidia/esp/EFI/NVDA/Variables/` when efivars are unusable).
2. `ops->set_scratch(2, 0)` (0x1c0c-0x1c14 -> wrapper 0x2da0 -> 0x2b28 with index 2, value 0, write): **SR_RF := 0x00000000**. This runs even if step 1 failed (0x1cdc falls through to 0x1c00); the exit status is 70 if either step failed, else 0. Failure of step 2 prints "Error verify rootfs: ..." (`0x5308`) or "Error: can not open /dev/mem"/"memory map failed" (0x47f0/0x4810).
3. `-t rootfs verify` is not implemented ("verify rootfs is not implemented", 0x52e0): the rootfs target never writes the register.

### 3.3 Reading: `dump-slots-info`, and the primary discrepancy

* `nvbootctrl dump-slots-info` (bootloader target, 0x35e0...): reads variable `BootChainFwCurrent` (current/active slot lines), then the per-slot status of the two bootloader chains **from the scratch block** (the two single-word reads at 0x3924/0x39d4 with a table of shifts/masks; T194 chain status is SR_BL bits 22/23, `T194ResourceConfigPrivate.h:103-104`) and prints `slot: n, status: normal|unbootable`. It never reads SR_RF. That is why on primary it prints `Current bootloader slot: A`, `num_slots: 2`, `slot: 0/1 status: normal` [BOARD, snapshot pre-e1 lines 196-200 and the one run of section 4.4], and why it fails under `efi=noruntime` with `read variable BootChainFwCurrent failed!` (before any scratch read).
* `nvbootctrl -t rootfs dump-slots-info` (rootfs ops table 0x17298, op +0x40 = 0x3dd8): reads the variable `RootfsRedundancyLevel`; **if it is not 1 it prints "RootFS A/B is not enabled." and returns** (0x3e18-0x3e2c). Only with value 1 does it continue (`BootChainOsCurrent`, `RootfsStatusSlotA/B`, `RootfsRetryCountMax`) and **read SR_RF** (`mov w0,#2` ... `bl 0x2b28` at 0x3f4c) to print `slot: n, retry_count: c, status: s` for the *current* slot (bits 20-21 for A; the other slot is printed as Max or 0 from the status variable; if the magic is not `0xFACE` the current slot's count is printed as `RootfsRetryCountMax`, 0x3f5c-0x3f70). On this board `RootfsRedundancyLevel = 0` (BOOT_ONLY: no `APP_b`, `L4TConfiguration.dts:40-43`) [BOARD], hence "RootFS A/B is not enabled."
* **Resolution of the discrepancy** (Main's question): the two targets read *different things*. The bootloader dump shows slot **status** (a different scratch word, SR_BL, plus a variable) and works with A/B off; the rootfs dump is the only code path that can print the **retry count** and is gated on the A/B variable. The "BootChainFwStatus is not found" line is the `verify` output (step 1), not `dump-slots-info`'s.

### 3.4 Why `verify` should work on the mainline kernel, and the residual risk

* It needs: `/dev/mem` present (`CONFIG_DEVMEM=y`, [DOC] report 14 section 2), `STRICT_DEVMEM=y` (RAM only; the scratch block is MMIO) with `IO_STRICT_DEVMEM` unset, so `mmap` of the page succeeds (exit 0 proves it did), and a CPU store reaching the PMC scratch word. Firmware (MB1/MB2/TZ) decides whether a store is accepted; the kernel does not, so primary and mainline behave identically in this respect [INFERENCE].
* Observed on L1/L2/L3/L4: `nvbootctrl verify` exit 0, message only "Info: variable BootChainFwStatus is not found." [DOC + snapshots `post-e1`, `post-e2`, `post-e3-e1verify`, `post-e3b-e1verify`]. By section 3.2 exit 0 means the store executed without error.
* What is **not** shown: that the hardware word really changed (nothing reads it back). On 5.10 the same store demonstrably works (10 reboots, section 0 item 5). Residual risk = "same store, same address, different kernel, no effect": low, but it is exactly the thing the protocol in section 7 measures.

## 4. Observations explained

### 4.1 E1 / E2 / E3 / E4: "slot A stayed `00000000`"

E1 (report 14 section 7.4): primary -> L1 -> primary = **two** starts after the last reset event (Ubuntu's `nv-l4t-bootloader-config` verify). By section 2.2 the count was 3 -> 2 -> 1; it could not reach the lockout whether or not L1's verify took effect. The unchanged status therefore carries **no information about L1's verify**; the same holds for every later rung (E2, E3, E3b, E4: two starts each). The variable-store comparison of report 14 section 7.4 (only `MTC` +2 and `PlatformConfigData` changed) is consistent: `MTC` appears to count UEFI starts ([INFERENCE]: +2 for two boots, `0x1d` in the 2026-11-10 dump, `0x26 -> 0x28` across E1) and is the one independent start ledger we have; `retry_probe.sh` records it.

### 4.2 What works under `efi=noruntime`

| Part | Under noruntime | Why |
|---|---|---|
| L4TLauncher decrement, lockout, `RootfsStatusSlotA` write | **unchanged** | runs in UEFI boot services before the kernel; the kernel choice and `efi=` do not matter |
| `nvbootctrl verify` step 2 (SR_RF := 0) | **works** (exit 0) | `/dev/mem` only |
| `nvbootctrl verify` step 1 | no-op "not found" | efivarfs empty |
| `get-current-slot`, `dump-slots-info`, `-t rootfs dump-slots-info` | **fail** (`read variable BootChainFwCurrent / RootfsRedundancyLevel failed`) | they read variables first |
| reading `RootfsStatusSlotA/B` from the kernel | impossible | efivarfs empty |
| `nv-update-verifier` condition | **not** skipped: `ConditionPathExists=/sys/firmware/efi/efivars` is only the directory, which exists, empty [DOC 14 section 7.3] | |

### 4.3 The retry-counter test that was not run (report 25 section 8.2)

The three-boot order "L4 (handover), L4, primary" was judged unsafe there because the third start was thought to be the lockout. By section 2.2 the **third start still boots**; the fourth locks. The protocol below keeps the stricter habit (at most 2 unproven starts) but its arithmetic is corrected.

### 4.4 Board observation (primary, read-only, once, 2026-11-12 ~18:23 local)

`uname -r` 5.10.216-tegra, `root=/dev/nvme0n1p1`, up 16 min. `ls /sys/firmware/efi/efivars | wc -l` = 49. Rootfs/BootChain/L4T entries: `BootChainFwCurrent`, `BootChainOsCurrent`, `L4TDefaultBootMode`, `RootfsRedundancyLevel`, `RootfsRetryCountMax`, `RootfsStatusSlotA`, `RootfsStatusSlotB` (nothing else; `BootChainFwNext`/`BootChainFwStatus` absent). Values (4-byte attributes + data): `RootfsRetryCountMax 06000000 03000000` (BS+RT, volatile, value 3), `RootfsRedundancyLevel 06000000 00000000` (0), `RootfsStatusSlotA/B 07000000 00000000` (NV, normal), `BootChainFwCurrent/OsCurrent ...00000000` (A). `nvbootctrl dump-slots-info`: `Current/Active bootloader slot: A`, `num_slots: 2`, slot 0/1 `normal`; `nvbootctrl -t rootfs dump-slots-info`: `RootFS A/B is not enabled.` `sha256sum /usr/bin/nvbootctrl` = the build-host copy; `pacman -Qo`: `l4t-tools 35.6.5-1`.
**Safety note for Main (not part of the question):** on that boot `nv-update-verifier.service` was `inactive (dead)`, `enabled`, `Active` timestamp empty, with unit reloads logged at 18:06:13/18:06:17: the unit did **not** run during this primary boot. This is consistent with the earlier probe masking it (report 25 section 8.3) and the unmask happening after this boot [INFERENCE]. Primary's retry count is therefore one start below Max (A = 2 if this was the first start after the cold cycle) until `sudo nvbootctrl verify` (or the next boot's verifier) runs; no action was taken here.

## 5. Corrections to earlier statements

| Where | Said | Correct (this report) |
|---|---|---|
| ADR 0003 context, 0009 decision 9, report 14 section 4, report 05 section 1.2 | the budget is spent after "3 warm resets", at 0 the status is persisted | consistent, but be precise: three starts boot, **the fourth start** persists `0xFF` |
| report 25 section 8.2 | "L4, L4, primary would make the primary boot the third start ... count 3 -> 0 = unbootable" | the third start boots (count 1 -> 0); only a fourth is locked |
| reports 14/16/21 | "`verify` restores the count" | `verify` **zeroes SR_RF**; UEFI re-initialises it to Max on the next start, and the first start after that boots with 2 left |
| report 25 section 8.2 | "the `retry_count` print belongs to the A/B path" | right, and gated on `RootfsRedundancyLevel == 1`, which is a locked DT variable of this firmware |
| assignment text | `RootfsRetryCountA` as a variable | does not exist |
| report 25 section 8.3 | masking `nv-update-verifier` on the shared NVMe root so primary's auto-verify "does not hide the counter" | the mask also stops *primary's* verify, so every primary boot spends a start with no reset (observed 18:06, 4.4); use the kernel-gated drop-in of section 7 instead |

## 6. Can we observe the counter?

### 6.1 Interfaces

| Interface | Shows | primary | L1-L4 (`noruntime`) | Verdict |
|---|---|---|---|---|
| efivarfs `RootfsStatusSlotA/B` | normal / `0xFF` | yes | no (empty) | only the *consequence* of a lockout |
| efivarfs `RootfsRetryCountMax`, `RootfsRedundancyLevel` | configuration (3, 0) | yes | no | static |
| `nvbootctrl dump-slots-info` | slot status (SR_BL/variable), not the count | yes | fails | not the count |
| `nvbootctrl -t rootfs dump-slots-info` | the count, **only if** `RootfsRedundancyLevel == 1` | "not enabled" | fails | gated |
| variable store dump (`dd if=/dev/mmcblk0p39` + `uefi_vars_dump.py`) | status variables, `MTC` (start ledger, [INFERENCE]) | yes | yes if the eMMC node exists | consequence + start ledger |
| UEFI serial log | `Attempting Direct Boot` vs `Attempting Recovery Boot`; no count print in `ValidateRootfsStatus` (only errors, `L4TRootfsValidation.c`) | yes | n/a | consequence |
| `/dev/mem` single-word access at 0x0C39041C | the count | **forbidden**; nvbootctrl is the only sanctioned reader | | see 6.2 |

Conclusion: **no supported interface exposes the count on this board.** The only access that does is the one `nvbootctrl` itself performs (section 3.1: one device-mapped 32-bit load at `0x0C39041C`); we are not writing, and do not recommend writing, any other reader.

### 6.2 Option R (not run; needs Main's explicit approval)

Idea: let the **unmodified** `nvbootctrl -t rootfs dump-slots-info` take its read-SR_RF path by showing it synthetic variables. The binary opens `/sys/firmware/efi/efivars/<name>-781e084c-...` with `fopen("r")`, reads at most 64 bytes and requires exactly 8 (4-byte attributes + 4-byte data; 0x2e94 `cmp x23,#8`), so a bind-mounted tmpfs inside a **private mount namespace** (the real efivarfs is not touched) is enough. Derived from the disassembly, never executed (the binary is aarch64; build-host is x86_64, and emulating it on build-host would open build-host's own physical-memory node: not done). Files needed (all 8 bytes, attributes `06 00 00 00`): `RootfsRedundancyLevel` = `01 00 00 00` (A/B "on" for this view), `BootChainOsCurrent` = 0, `BootChainFwCurrent` = 0, `RootfsStatusSlotA/B` = 0, `RootfsRetryCountMax` = 3. On primary copy the real ones first and override `RootfsRedundancyLevel`; on an `efi=noruntime` boot create all six.

```bash
# as root on the board; the only hardware access is nvbootctrl's own single 32-bit load of SR_RF (0x0C39041C)
G=781e084c-a330-417c-b678-38e696380cb9; D=/run/rf-synth; mkdir -p $D
for n in RootfsRedundancyLevel:1 BootChainOsCurrent:0 BootChainFwCurrent:0 RootfsStatusSlotA:0 RootfsStatusSlotB:0 RootfsRetryCountMax:3; do
  printf '\x06\x00\x00\x00' >$D/${n%%:*}-$G; printf "\\x0${n##*:}\\x00\\x00\\x00" >>$D/${n%%:*}-$G; done
unshare -m sh -c "mount --bind $D /sys/firmware/efi/efivars && nvbootctrl -t rootfs dump-slots-info"
# expected shape: Current rootfs slot: A / num_slots: 2 / slot: 0, retry_count: N, status: normal  (N = 3 - starts since the reset event;
# a printed 3 right after a verify is the "register invalid" fallback of 0x3f6c)
```

Risk assessment [INFERENCE]: the load targets the same word that every `verify` *stores* to; reading cannot be more hazardous than writing it. It still needs approval because the 2026-11-12 incident shows that this MMIO block is not forgiving. Not implemented in `retry_probe.sh` (which never opens any physical-memory node and calls only the unmodified `dump-slots-info`s).

## 7. Evidence protocol: "does `verify` on L4 reset the counter?"

### 7.1 Rules

* **Budget rule:** between two *proven* reset events there are at most **2** L4TLauncher starts with an unproven verify (the real limit is 3; one start is kept as margin for an unplanned reset). Proven events: a cold power cycle (the user, barrel plug) and a verify on **primary** (stock kernel: proven by the 10-reboot evidence).
* One boot per approval is not enough here (the point is the sequence); each step needs the previous step's result. Every boot is steered by `e1_serial.sh pick DIGIT`, serial capture on build-host armed first, and `retry_probe.sh` is run before and after every step into one ledger file.
* Prepare once, on primary (reversible; the only board change): a drop-in that stops the auto-verify on `*-gpu` kernels only, so that on L4 the verify is *manual* and the count can be read before it, while primary keeps verifying normally:
  `/etc/systemd/system/nv-update-verifier.service.d/xavier-measure.conf` = `[Unit]` + `ConditionKernelVersion=!*-gpu`; `systemctl daemon-reload`. Undo: delete the drop-in. (Never mask the unit: it is shared by primary and L4, report 25 section 8.3.)

### 7.2 Sequence with Option R (zero lockout risk)

| Step | Action | Observe (ledger) | Starts since reset | Expected if verify works |
|---|---|---|---|---|
| S0 | primary: `retry_probe.sh LOG --label S0`; confirm the verifier ran this boot (`ActiveEnterTimestamp` set); if not, `sudo nvbootctrl verify`; install the drop-in | unit state, slot A/B 0, store hash, `MTC` | 0 (verify on primary) | n/a |
| S1 | primary, Option R read | `retry_count` | 0 | **3** (register invalid: fallback to Max) |
| S2 | warm reboot, menu `4` (L4) ; on L4: probe, Option R read (**pre**), `nvbootctrl verify` (rc 0), Option R read (**post**), probe | pre / post / `MTC` +1 | 1 | pre **2**, post **3** |
| S3 | warm reboot, menu `4` again (second consecutive non-primary start); read **pre**, `nvbootctrl verify`, read **post**, probe | pre / post / `MTC` +2 | 1 again (if S2's verify worked) | pre **2**, post **3** |
| S4 | warm reboot, no key (DEFAULT `primary`); primary's own verify runs; probe; keep or remove the drop-in per ADR 0013 | slot A 0, `MTC` +3 | 1 then 0 | normal |

Why S3 matters: it separates "the post-read says 3" (the verify store changed *something* readable) from "the next UEFI start behaved as after a reset" (pre = 2, not 1). If S2's verify were ineffective, S3's pre would read **1**.

Decision table:

| Observation | Meaning | Action |
|---|---|---|
| S1 reads 3, S2 pre 2 / post 3, S3 pre 2 / post 3 | model confirmed; L4 verify resets the counter; two consecutive L4 starts behave as if each followed a reset | gate G1 of ADR 0013 passes |
| S2 post == pre (still 2) | the store on L4 has no effect (or verify did not run) | **no DEFAULT=L4**; keep L4 as a manual rung: never more than 2 consecutive non-primary starts; report to Main |
| S3 pre = 1 (not 2) after a good S2 post | the start did not re-initialise (magic not invalid) or an extra start happened | stop; compare `MTC` (an extra UEFI start?); no flip until explained |
| S1 reads anything but 3 (e.g. the model's count, valid magic) | verify on primary did not run / the method misreads | stop; do not proceed to L4; fix the reading first |
| any read prints an error, nvbootctrl segfaults or the board hangs | the synthetic-variable trick or the register is not usable | stop at once; cold power cycle; no more reads; fall back to the budget method (7.3) only with Main's decision |
| `MTC` jumps by more than the planned starts | unplanned warm resets occurred (watchdog, reset) | recount the budget before the next step |

### 7.3 Sequence without Option R (deliberate 4th start; needs recovery rehearsed)

Only on Main's explicit approval with the serial recovery of ADR 0013 rehearsed first (the UEFI menu path ESC -> Device Manager -> NVIDIA Configuration -> L4T Configuration -> *OS chain A status = Normal*; open it and leave without changes). Sequence: cold power cycle, primary boots and verifies (starts: 1, verify -> reset); then L4 three times in a row with each L4 boot's verify as the **only** resets (starts 1, 2, 3 after the primary verify; all boot whatever happens); the **fourth** consecutive L4 start (menu `4`) boots only if at least one of L4's verifies was effective (decision: boot = effective; "Attempting Recovery Boot" on the serial log and no extlinux menu = ineffective, board locked: recover through the serial UEFI menu, ADR 0003). Cost of a wrong answer: a serial-only recovery. This is why Option R is preferred.

### 7.4 What the evidence unlocks

Only gate G1 of ADR 0013. It says nothing about whether the L4 *desktop* comes up unattended (G4), or how to leave a hanging DEFAULT (G2). A passing protocol does **not** make DEFAULT=L4 free of lockout: a user who forces four consecutive warm starts before any verify (four hard resets during boot, or a boot-loop from a reset source) still hits the fourth-start rule on any entry.

## 8. Artifacts of this report

* `xavier_os/scripts/usb/retry_probe.sh` - the read-only snapshot helper (ledger line per run); never opens a physical-memory node.
* `xavier_os/scripts/usb/set_default_label.sh` - the only tool that changes `DEFAULT` (ADR 0013).
* `xavier_os/scripts/usb/retry_counter_read.sh` - Option R (section 6.2) as a script; `test_retry_counter_fixture.sh` - its proof against the real `nvbootctrl` under qemu-user (26 checks).
* `xavier_os/scripts/usb/check_l4_boot.sh` (board side) and `l4_cycle.sh` (workstation side) - the per-boot checks and the guarded reboot of section 10.
* `xavier_os/scripts/usb/test_retry_default_fixture.sh` - fixture tests (loop-mounted ext4 on build-host: 66 checks pass; `SKIP_LOOP=1` 65); the E2/E3/E4 fixture tests are untouched.
* `docs/decisions/0013-default-boot-entry-policy.md` (Accepted).
* Evidence of the run: `docs/research/omarchy-port/26-evidence/` (per-boot TSV, journal-error sets, autoload TSV, filtered serial lines, `cycles.log`, flip transcript, final probe) and `docs/research/benchmarks/validation/20261112T202104Z-*-mainline-l4-g4-default-l4.{txt,json}`.

## 9. Open items

1. R35.6.5 identity with the public r35.6.1-r35.7 tags (no public tag): the register address and logic are [INFERENCE] for the last 6.1 -> 6.5 step; the measured behaviour (count 2 after a start, 3 after verify, on both kernels; the lockout of 2026-11-10) agrees.
2. Whether a hard reset button press is a "start" that keeps the scratch register (assumed yes). Not tested: it would spend a start.
3. The cold-power-cycle path (what the runbook of ADR 0013 relies on) was not exercised: it needs a person at the barrel plug. The warm paths and the serial-key paths were.
4. `MTC` as a start ledger: the final store dump shows `MTC 0x5c` (92) with `RootfsStatusSlotA/B 0`; the 2026-11-10 dump had `0x1d`, E1 `0x26 -> 0x28`. The +2 per two boots of E1 fits one increment per UEFI start, but no dump pair around one known boot was taken in this run.
5. The validation baseline `xavier_os/validate/baselines/common.json` `boot.default` still says `primary`: BOOT-02 FAILs by design since the flip (section 10.5); owned by BaseValidation/Main, not changed here.

## 10. Results of the evidence run (2026-11-12, board `xavier`, 22 boots of the budget of 30)

### 10.1 Method and guard

* **Reading the counter (Option R, `retry_counter_read.sh`).** First dry-proved off the board: the real `nvbootctrl` (aarch64) ran under qemu-user on build-host inside a chroot whose memory node was a **regular sparse file** (`stat` = regular file, checked before every run), with the same synthetic variable view the script builds on the board. 26 checks (`test_retry_counter_fixture.sh`): register word -> printed count for seven values (`0x0030FACE` -> 3, `0x0020FACE` -> 2, `0x0010FACE` -> 1, `0x0000FACE` -> 0, magic 0 -> 3, wrong magic -> 3, current-slot bits set -> 2); `qemu -strace`: exactly **one** `openat` of the memory node, **one** `mmap(NULL,4096,PROT_READ|PROT_WRITE,MAP_SHARED,fd,0xc390000)`, then `munmap`, `close`: no `read`/`pread`/`lseek`/`ioctl`/`write` on it; the six variable files opened `O_RDONLY` only; nothing opened for writing; the register word unchanged; no `BootChainFwStatus` access (no verify path); a missing efivars directory is shadowed by a tmpfs inside the namespace and the host directory stays untouched. The script never names a physical-memory node itself; `nvbootctrl verify` and the read are the only things that reach the word, both through `nvbootctrl`. The first real use on the board was the very first board step (primary): it printed `retry_count: 3` (the register invalid after that boot's verify), the real efivarfs still listed its 49 variables, no error: the run proceeded.
* **Guard by construction.** `l4_cycle.sh` reads the counter on the running boot immediately before every `systemctl reboot`; anything but 3 refuses (exit 4, no reboot). A start is therefore **never** issued while the previous one is unverified: at most one unverified start exists at any time (the one just begun). 22 of 22 guards read 3 (`~/rc/rc.log` on the board has 24 logged reads).
* **Per-boot checks** (`check_l4_boot.sh`): kernel glob, `nv-update-verifier` ran by itself (or the manual verify rc 0), counter after verify == 3, no failed units (only `nvpmodel` tolerated), dmesg without oops/BUG/call trace/EXT4/NVMe errors, journal `-p err` set recorded, `check_l4_autoload.sh` 0 FAIL (13 PASS), Hyprland running and a grim screenshot of the rendered desktop, CUDA sanity (`xavier-cuda-env`: sm 7.2, vector add, SGEMM PASS). Serial capture (`e1_serial.sh start`, one log per phase: `G1-retry-counter`, `G2-recovery-rehearsal`, `G3-l4-reboot-loop`, `G4-unattended-default-l4` on build-host) was attached for every non-primary start; the menu digit, when one was needed, was sent by `e1_serial.sh pick` inside the 3.0 s window.
* **Gate for the unit:** a drop-in `nv-update-verifier.service.d/xavier-measure.conf` (`ConditionKernelVersion=!*-gpu`) was installed on primary only for S2/S3 (so that the count could be read before the manual verify) and **removed** before G3 (the unit was never masked).

### 10.2 G1: does verify on L4 reset the counter? **Yes**

| Step | Kernel | Start | Counter read | Meaning |
|---|---|---|---|---|
| S0/S1 primary (verifier had run) | 5.10.216-tegra | verified | **3** (first Option R read ever; probes and efivars as 4.4) | register invalid after verify |
| S2 menu `4` (first L4 start since a verify) | 6.18.63-xavier1-gpu | 1 | pre **2** -> `nvbootctrl verify` rc 0 -> post **3** | UEFI decremented 3 -> 2; verify took effect on the mainline kernel under `efi=noruntime` |
| S3 menu `4` again (second consecutive non-primary start) | 6.18.63-xavier1-gpu | 1 again | pre **2** (not 1) -> verify rc 0 -> post **3** | the start after S2's verify re-initialised the counter: S2's verify had really reset it |
| S4 DEFAULT (primary), drop-in then removed | 5.10.216-tegra | 1 | post **3** (unit by itself) | normal |

All other check lines of S2/S3 passed (autoload 13/13, Hyprland, CUDA); the only FAIL of S2 was the check's own CUDA call (`cuda-12.2-env` instead of `xavier-cuda-env`, which aborts with "double free" on L4: the validation suite's `cuda_sanity` must be run through `xavier-cuda-env`; fixed in `check_l4_boot.sh`; S3 re-ran it: PASS). Row 1 of the section 7.2 decision table: the model is confirmed, no lockout risk was taken (maximum one unverified start at any time).

### 10.3 G2: serial-side recovery rehearsal (no lockout created)

* Rescue key `arch-usb` (menu digit **1**), booted from primary with the L4 label present: kernel 5.10.216-tegra, root `/dev/sda1`, `nv-update-verifier` ran (verify rc 0), counter read **3** through the stdin-fed reader (no `~/rc` on the key's rootfs); ssh up 51 s after the reboot command. Then **digit 0** (`primary`) pressed explicitly: primary booted, counter 3, ssh up 57 s.
* Measured timings of a **warm** reboot (from `systemctl reboot` on the board): the `Press 0-4 ... within 3.0 seconds` line appears **21-28 s** later (`e1_serial.sh pick` was armed 1.5 s before the reboot and reported "sent N after 23-29 s"; it needs one fresh menu line in the log and sends the digit within the 3.0 s window); ssh answers **51-61 s** after the reboot command (L4: 54-61 s, primary/key: 51-59 s). With DEFAULT = L4 and no key the same menu appears, times out after 3.0 s and L4 boots (serial: `L4TLauncher: Attempting Direct Boot`, `Press 0-4 to boot selection within 3.0 seconds.`, then `Linux version 6.18.63-xavier1-gpu`).
* **Not rehearsed:** the physical cold power cycle (needs a person) and the UEFI setup-menu path (ESC -> Device Manager -> NVIDIA Configuration -> L4T Configuration -> OS chain A status), which only matters after a lockout; both stay in the runbook as documented, not exercised.
* **Revert rehearsed on the board (no reboot)**, after G4 (`26-evidence/G4-restore-roundtrip.txt`): `set_default_label.sh restore` -> `DEFAULT primary`, `cmp` against the pre-flip backup `extlinux.conf.xavier-prev-20261112T201120Z`: **byte-identical**; `set arch-mainline-L4 ...` again -> the same sha256 as before (`cb0d2147fbc289e2...`), exactly one `DEFAULT` line; final state DEFAULT = L4.

### 10.4 G3: 10 warm L4 reboots (menu `4` each time, DEFAULT still primary), then primary

All 10: login seen on serial, ssh 54-58 s, `nv-update-verifier` ran by itself, **counter 3 after verify**, 0 failed units, dmesg clean, autoload 13 PASS / 0 FAIL, Hyprland up, CUDA PASS (vector add + SGEMM), journal `-p err` set **identical** in all 10 boots (4 known lines: `tegra-mc eqosw ... EMEM decode error`, `gkr-pam: couldn't unlock the login keyring`, `bpf-restrict-fs ... Operation not supported`, `Ignoring duplicate name 'org.fcitx.Fcitx5'`). Return to primary: counter 3. The screenshot statistics of 7 iterations show the full desktop (1024x768, 136 030-136 041 colours, mean 0.3758, sd 0.1897); **iterations 3, 4 and 10 captured an early frame** (2 788-2 791 colours, mean 0.0142: black with the two stale notification cards, wallpaper and bar not drawn yet, 23 s after the kernel start) because the first version of the check accepted any frame with sd >= 0.01. That is a defect of the check, not shown to be one of the boot; the check now requires a rendered desktop (>= 10 000 colours, retried for up to 120 s) and G4 re-ran six boots under it. The iteration table is in `26-evidence/cycles.log` and the per-boot `G3-l4-NN.tsv`.

### 10.5 G4: DEFAULT = L4, six unattended boots

* From primary (counter 3): `set_default_label.sh set arch-mainline-L4 --i-understand-recovery-needs-serial` (transcript `26-evidence/G4-flip.txt`: backups `extlinux.conf.xavier-orig`, `.xavier-prev-20261112T201120Z`, state file keeps `DEFAULT primary`; status: 0 primary, 1 arch-usb, 2 L1, 3 L2, **4 arch-mainline-L4 [DEFAULT]**, all `files ok`, TIMEOUT 30).
* Then **six reboots with no key at all**: each reached L4 by the DEFAULT/timeout (serial shows no pick), ssh 54-61 s, verifier by itself, counter **3**, the rendered desktop in the strict check (136 036-136 043 colours, mean 0.3758, sd 0.1897), autoload 13/13, CUDA PASS, 0 failed units, dmesg clean (`G4-unattended-1..6.tsv`).
* `run_on_board.sh --profile mainline-l4` on the final L4 boot (`20261112T202104Z-...-mainline-l4-g4-default-l4`): **106 pass, 1 fail, 14 warn, 1 skip, 0 error**. The one FAIL is **BOOT-02** "extlinux DEFAULT 'arch-mainline-L4' != expected 'primary'": the baseline (`baselines/common.json` `boot.default`) was written for DEFAULT = primary; it is the flip itself, not a fault. The WARN/SKIP set equals the earlier L4 runs (zram lzo-rle, lockdown none, EDID empty with the forced connector, no ELD, no mouse, SEC-xx known risks, PKG-03 `l4t-nvfancontrol -2`, OMA-03 opt-in). SVC-05 lists 10 unknown journal warnings; the same family as before (`systemd-sysctl: Couldn't write 'bbr'` ...).
* Final store dump (`G4-final-probe-full.log`): `RootfsStatusSlotA/B = 00000000`, `MTC 0x5c`; Option R read **3**; no recovery boot ever appeared on the serial log.

### 10.6 Budget and verdict

Boots used: G1 3 (L4, L4, primary), G2 2 (key, primary), G3 11 (10 L4 + primary), G4 6 = **22 of 30**, all warm; no cold power cycle was needed and none was done; no hang, no lockout, no boot without ssh. **Gates G1, G2 (serial side), G3, G4 passed; G5 was granted in writing by the user conditionally on G1-G4 (Main's message).** ADR 0013: Accepted. State left: **DEFAULT = `arch-mainline-L4`**, `primary` and `arch-usb` intact (menu digits 0 and 1, serial only), `nv-update-verifier` enabled, no drop-in, `~/rc/*` on the board (scripts, `rc.log`).

Serial-log tally on build-host (`~/xavier-build/serial/G{1,2,3,4}-*.log`, 3 + 2 + 11 + 6 phases): **22** `L4TLauncher: Attempting Direct Boot` and 22 menu lines `Press 0-4 ...`, **0** `Attempting Recovery Boot` / `Attempting Kernel Boot` (the logs, 2.5 MB, stay on build-host; the filtered lines are in the evidence directory).
