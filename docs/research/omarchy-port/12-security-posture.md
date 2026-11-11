# 12 - Security posture and hardening plan for the Xavier OS options

Date: 2026-11-11. Author: SecurityPosture (read-only; no board or build-host access). Goal: "be up to date with fewer
vulnerabilities" (charter `docs/projects/omarchy-xavier.md`, S7). My own numbers are **[computed]** (method in section 1);
unsourced claims are **[INFERENCE]**.

## 0. Verdict

1. **The stock stack is far behind and cannot catch up.** NVIDIA's `5.10.216-tegra` (kernel.org release 2024-05-02)
   is 58 point releases behind the last 5.10 (`5.10.274`, 2026-11-06). The kernel CNA lists **6,142 CVEs that affect
   5.10.216**: 4,083 are fixed somewhere in 5.10.217-274 and **2,059 have no fix in the 5.10 branch at all**, so even
   an up-to-date 5.10 stays exposed. Nine of them are CISA KEV (known exploited). 5.10 goes EOL in Dec 2026.
2. **The mainline/LTS path removes ~99 % of that debt:** of the 6,142 CVEs hitting 5.10.216 only 44 still affect 6.18.63
   and 1 affects 7.3.4; total open CVEs are 2,059 on 5.10.274 vs 110 on 6.18.63 vs 4 on 7.3.4 **[computed]**. It is
   the only route where "up to date" is possible. What it adds is bounded: the forward-ported NVIDIA
   `nvgpu`/`nvmap`/`nvhost` code (about a dozen NVIDIA-disclosed CVEs in those drivers, 2021-2025) plus closed userland
   that nobody patches for CUDA 12.2.
3. **Recommendation:** production kernel **6.18 LTS** (to Dec 2028, 5-day median release gap; the OOT tree pinned in
   `versions.env` declares 6.11..6.18 compatibility); **7.x as canary only**, since a non-LTS branch dies ~2 weeks after
   the next mainline (7.2.15 EOL on 2026-11-01, 13 days after 7.3), a forward-port rebase every ~9 weeks.
   `DEFAULT_KVER=7.3.4` in `kernel-mainline/versions.env` should be re-decided (flag to Main/MainlineKernel).
4. **Cheap wins before any network exposure:** confine NVIDIA device nodes to a `cuda` group and sandbox GPU services;
   harden the kernel fragment (section 7); sign repo and modules; monthly kernel bump + CVE watch. The stock 5.10 board
   **cannot enforce** systemd `DeviceAllow=`/`IPAddress*`: `CONFIG_CGROUP_BPF` is unset
   (`xavier_os/kernel/reports/board-proc-config.txt`).
5. Do **not** burn fuses. UEFI Secure Boot (reversible) only later, together with module signing and lockdown.

## 1. Method and caveats

- **Kernel CVE counts [computed]:** `git clone --depth 1 https://git.kernel.org/pub/scm/linux/security/vulns.git`
  (HEAD `625c095b0b85`, 2026-11-11; 18,225 CNA records 2019-2026). For each record I read the version-based
  `affected` block (default affected, per-branch `unaffected` entries). "Affects 5.10.216" = no unaffected range
  covers 5.10.216; "fixed in 5.10.y" = a `5.10.y ... 5.10.*` unaffected entry. Releases and dates from
  <https://www.kernel.org/releases.json> and <https://cdn.kernel.org/pub/linux/kernel/v5.x/>. Slight undercount where
  a bug was backported into 5.10 mid-branch.
- **Counts are not severity.** The kernel CNA assigns a CVE to nearly every fix (<https://docs.kernel.org/process/cve.html>)
  and many sit in drivers we may not build `[INFERENCE]`. Proxies: core subsystems (`net fs mm kernel security crypto io_uring
  ipc block`) and CISA KEV (<https://www.cisa.gov/sites/default/files/feeds/known_exploited_vulnerabilities.json>, 2026.11.10).
- NVIDIA bulletins: `github.com/NVIDIA/product-security` (`2024/`-`2026/`) and NVD API v2, 2026-11-11.

## 2. Vulnerability debt of the stock stack (Ubuntu 20.04 + L4T R35.6.5 + CUDA 12.2)

### 2.1 Kernel 5.10.216-tegra

| Metric (vs 5.10.216) | Value | Source |
|---|---|---|
| Latest 5.10 | 5.10.274, 2026-11-06 (5.10.273 = 2026-10-30, one fat release) | kernel.org releases.json |
| 5.10 projected EOL | Dec 2026 (also 5.15). 6.1/6.6 Dec 2027; 6.12/6.18 Dec 2028 | <https://www.kernel.org/category/releases.html> |
| CVEs affecting 5.10.216 | **6,142** | [computed] |
| ...fixed in 5.10.217-274 | **4,083** (654 in releases of 2024, 770 in 2025, **2,659 in 2026**) | [computed] |
| ...never fixed in the 5.10 branch | **2,059** (2,015 of them are fixed in 6.18.63) | [computed] |
| In core subsystems | 1,769 fixed + 755 unfixed = 2,524 | [computed] |
| Fix rate, 2026 | Jun 450, Jul 351, Aug 373, Sep 387, Oct 576 CVEs landed per month (mean 427) | [computed] |
| CISA KEV entries affecting 5.10.216 | **9**: CVE-2024-53104 (uvc), -50302 (hid), -53150, -53197 (usb-audio), CVE-2025-38352 (posix-cpu-timers LPE), CVE-2025-39964 and CVE-2026-31431 (`crypto/af_alg`, algif_aead), CVE-2026-53266 (ebt_snat), CVE-2026-46300 (skbuff). Fixed in 5.10.230-259 | KEV + [computed] |
| Board config gaps (`/proc/config.gz`) | `CGROUP_BPF`, `INIT_ON_ALLOC/FREE`, `BPF_JIT_ALWAYS_ON`, `BPF_UNPRIV_DEFAULT_OFF`, `MODULE_SIG_FORCE`, `SECURITY_LOCKDOWN_LSM` all unset; `kernel.sysrq=1`; cmdline has `nospectre_bhb` | `xavier_os/kernel/reports/board-proc-config.txt`, report 03 |

Already on: `RANDOMIZE_BASE`, `STACKPROTECTOR_STRONG`, `VMAP_STACK`, `STRICT_KERNEL_RWX`, `HARDENED_USERCOPY`, `FORTIFY_SOURCE`,
`SLAB_FREELIST_HARDENED`, `STRICT_DEVMEM`, `YAMA`. `[INFERENCE]` KASLR may be inert without a UEFI RNG/`kaslr-seed`; check
`dmesg` for "KASLR disabled due to lack of seed".

### 2.2 NVIDIA Jetson security bulletins relevant to AGX Xavier / R35 (2024-2026)

Source: `NVIDIA/product-security` bulletin files; NVD for descriptions and CVSS v3.1.

| Bulletin | CVE (CVSS) | Component | Xavier R35 fix |
|---|---|---|---|
| 5555, 2024-07-23 | CVE-2024-0108 (8.7) | **nvgpu** GMMU map error path (LPE) | Listed only for R32 (<= 32.7.4 -> 32.7.5). R35 not listed `[INFERENCE: not affected or fixed earlier; diff nvgpu's gmmu error path in our tree to confirm]` |
| 5662, 2025-07-15 | CVE-2025-23270 (7.1), -23269 (4.7) | UEFI MM side channel; kernel predictor state | JP5 35.6.2 |
| 5716, 2025-10-14 (rev 2026-01-14) | CVE-2025-33182 (7.6), **CVE-2025-33177 (5.5)** | UEFI DTB authentication; **nvmap** over-allocation DoS | Xavier 35.6.3 |
| 5797, 2026-03-31 | CVE-2026-24148 (8.3), -24154 (7.6), -24153 (5.2) | machine-id init default; initrd cmdline injection; nvluks TA not disabled | 35.6.4 |
| none since | - | JetPack 5.1.8 / R35.7 (2026-10-30) "brings security fixes"; no bulletin published yet | R35.7 content unknown |

Our board runs R35.6.5, so everything NVIDIA published through March 2026 is fixed there; the open item is what R35.7
(2026-10-30) fixed silently: its notes name no CVEs and say only "Linux Kernel 5.10" (sublevel **not verified**; OE4T has
no R35.7 branch, newest `l4t-r35.6.4-base`, SUBLEVEL 216). JetPack 5 is EOL, "no longer receive any critical updates",
NVIDIA points to RidgeRun
(<https://forums.developer.nvidia.com/t/announcing-end-of-life-for-nvidia-jetpack-5-with-the-release-of-jetpack-5-1-8/387446/1>,
2026-10-30; <https://developer.nvidia.com/embedded/jetson-linux-r357>).

NVIDIA-disclosed bugs in the drivers we would forward-port (NVD, CPE `jetson_linux` + keywords): nvmap CVE-2021-1106/-1107
(7.8, writes to read-only buffers), -1112, CVE-2021-34403 (7.8, use-after-free, "any user with a local account"),
CVE-2025-33177; nvgpu CVE-2021-34401 (7.8), CVE-2024-0108 (8.7); nvhost CVE-2021-34406; NVDEC CVE-2021-34402; crypto node
CVE-2021-1114; FuSa capture CVE-2021-1108; `nvdla_emu_task_submit` CVE-2022-42270 (7.8): **about a dozen memory-safety
bugs in four years, reachable by any member of group `video`**. Physical-attacker items (CVE-2022-21819, CVE-2023-25518,
CVE-2024-0148) are out of scope for a LAN-only board.

### 2.3 Userland: Ubuntu 20.04, glibc, OpenSSL, CUDA

- **Ubuntu 20.04:** standard maintenance ended **May 2025**; ESM (Ubuntu Pro, free for personal use on up to five
  machines) runs to **May 2030** (<https://ubuntu.com/about/release-cycle>); 20.04 OpenSSL ESM fixes exist (USN-8847-2,
  <https://ubuntu.com/security/notices/USN-8847-2>). Without `pro attach` the Ubuntu fallback gets no Ubuntu fixes; with it
  only Ubuntu packages are covered, **not** the NVIDIA kernel or `nvidia-l4t-*` debs. The board has glibc 2.31, OpenSSL
  1.1.1f (upstream EOL Sept 2023), Python 3.8.10, gcc 9.4 (`cuda-ceiling-and-volta-port.md`).
- **CUDA 12.2:** nine CUDA Toolkit bulletins (2024-04 to 2026-11, 39 CVE IDs) all name a fixed version **newer than 12.2**
  (12.4U1 ... 13.1, 13.4U1; latest <https://github.com/NVIDIA/product-security/tree/main/2026/5910>, nvJPEG), so 12.2 never
  gets a fix. Mostly tool/parser bugs (Nsight, nvJPEG) needing a hostile file or local user. 12.6+ breaks on the JP5 driver
  (`cuda-ceiling-and-volta-port.md`) and TensorRT 8.5.2 is frozen. `[INFERENCE]` "GPU Display Driver" bulletins
  (`nvidia.ko`) do not cover Tegra `nvgpu`.

## 3. Security properties of the mainline path (Arch + 6.18 LTS / 7.x + forward-ported nvgpu)

### 3.1 What improves

| Branch | Affects .0 | Fixed in branch | **Open at newest** | Newest, date | Median release gap |
|---|---|---|---|---|---|
| 5.10 | 8,755 | 6,696 | **2,059** | 5.10.274, 2026-11-06 | 5 d (2026: 8.5 d) |
| 5.15 | 9,915 | 7,967 | 1,948 | 5.15.225 | - |
| 6.1 | 9,721 | 9,194 | 527 | 6.1.192 | - |
| 6.6 | 9,395 | 9,052 | 343 | 6.6.162 | - |
| 6.12 | 8,700 | 8,513 | 187 | 6.12.117 | - |
| **6.18 LTS** | 7,513 | 7,403 | **110** | 6.18.63, 2026-11-10 | **5 d** (63 releases in 11 months, median 80 CVEs/release) |
| 7.3 | 51 | 47 | 4 | 7.3.4, 2026-11-10 | 4 d |

All **[computed]**. Younger branches trivially have fewer *open* CVEs, but the absolute effect is real: of the 6,142 CVEs
hitting 5.10.216 only **44** still affect 6.18.63 and **1** affects 7.3.4. Mainline also brings what 5.10 lacks: Landlock
(5.13), `RANDOMIZE_KSTACK_OFFSET`, `INIT_STACK_ALL_ZERO`, `LIST_HARDENED`, `RANDOM_KMALLOC_CACHES`,
`kernel.io_uring_disabled` (6.6), KFENCE on arm64, and `CGROUP_BPF` for systemd's device/IP filters.

### 3.2 What it costs

- **Rebase tempo.** 7.0 2026-04-13, 7.1 06-14, 7.2 08-17, 7.3 10-19 (~9-week cycle); 7.3 will be EOL ~2 weeks after 7.4
  (rc2 was 2026-11-09, final ~mid-late Dec). Tracking 7.x means re-porting nvgpu ~6x a year; 6.18 means one port plus
  point bumps to Dec 2028. The only proof of the OOT stack on mainline is Orin on 6.18.57 (report 05: talos-jetson-orin;
  OE4T needed 60+ backports, meta-tegra#2196).
- **Forward-ported out-of-tree code is the new attack surface and we own its quality.** Base: OE4T `wip-r36.5-6.18` (a
  work-in-progress branch, rev pinned in `versions.env`) plus our carried patches (e.g. the `host1x` context-bus patch,
  `31-oot-owns-host1x.config`). Risks: NVIDIA bulletins stop mapping 1:1 to ported code; API-drift shims are where
  lifetime/locking bugs appear; one upstream maintainer group; NVIDIA's own history in 2.2. Mitigations: a
  **CVE-parity audit** (is each NVIDIA fix in our tree; diff R35.7 for silent ones), KASAN/KFENCE test builds, and an ioctl
  fuzz of `/dev/nvmap` and `/dev/nvhost-*` before promotion `[INFERENCE: 5-8 pd]`.
- **Closed userland.** `libcuda`, `libnvrm_*`, `libnvos` run inside every CUDA process and drive NVIDIA's ioctls; a
  compromised CUDA process has kernel ioctl reach. Stock `99-tegra-devices.rules` puts `nvhost*`, `nvmap`, `host1x`,
  `dma_heap` in group `video` (0660) and the login user must be in `video` (report 03 1.4), so **every process of that
  user** reaches them. The desktop is software-rendered (report 04, llvmpipe), so browsers and the Wayland session never
  need `/dev/nvmap`: only designated services should (6.1). This is the largest single reduction available.
- **`/dev/mem` for `nvbootctrl`** (reports 03/07: scratch registers), hence `DEVMEM=y`, `IO_STRICT_DEVMEM` unset;
  `STRICT_DEVMEM=y` (already in `00-boot.config`) still blocks RAM. Residual: root-equivalent code can poke unclaimed MMIO.
  Tier 1 (now): `/dev/mem` 0600 root, verify unit with `DeviceAllow=/dev/mem rw`, `CapabilityBoundingSet=CAP_SYS_RAWIO`,
  `PrivateNetwork=yes`. Tier 2: replace it with a ~100-line root-only driver exposing only the retry scratch register
  `[INFERENCE: 2-3 pd]`, which unlocks `lockdown=integrity`, which blocks `/dev/mem`, unsigned modules and debugfs writes
  (<https://man7.org/linux/man-pages/man7/kernel_lockdown.7.html>; `LOCKDOWN_DEV_MEM` sits below `LOCKDOWN_INTEGRITY_MAX`
  in `include/linux/security.h`). Keep Yama `ptrace_scope=1` (cuda-gdb on children works).
- **Firmware:** `/lib/firmware/gv11b/{acr,fecs,gpccs,gpmu,pmu}` and `nvhost_*.fw` exist only in NVIDIA L4T debs (not in
  linux-firmware, report 05); NVIDIA-signed `[INFERENCE]`, unauditable. Control: sha256-pin in the `l4t` PKGBUILD, re-check
  per R35.x refresh.
- **Secure boot, fuses, TEE.** Our chain uses NVIDIA's test key; **no fuses burned** (report 05 1.7). Fused Secure Boot
  (PKC/SBK) "cannot be reversed" (<https://docs.nvidia.com/jetson/archives/r35.6.5/DeveloperGuide/SD/Security/SecureBoot.html>)
  and needs every boot component signed at flash time: **reject** (brick risk, key custody, breaks "Ubuntu stays fallback",
  protects only against physical attackers). **UEFI Secure Boot** needs no fuses: sign `extlinux.conf` (CMS `.sig`),
  `initrd`, `Image` (`sbsign`), kernel DTB and `BOOTAA64.efi` with our db key; enabling from the Ubuntu prompt is revertible
  ("Reset Secure Boot Keys" or `noPK.auth`), enabling at flash time is not without a reflash (same doc). It blocks persistent
  kernel/initrd replacement by a root attacker only with the key off-box **and** signed modules + lockdown. 3-5 pd, **after** S1-S6. TEE: R35.7 ships "OP-TEE as Trusted Execution Environment" (R35.7 page); the
  `optee_os` version is **unverified**. No TPM on the devkit `[INFERENCE]`, so no measured boot.
- **Hardware:** Carmel is ARMv8.2-A + RAS, no PAuth/BTI/MTE (`AArch64Processors.td`: `Carmel = [HasV8_2aOps, ... FeatureRAS]`),
  so `ARM64_BTI`/`ARM64_MTE`/`ARM64_PTR_AUTH_KERNEL` in the board config buy nothing. Only software kCFI/Shadow Call Stack
  remain; they need a Clang kernel **and** CFI-clean Clang-built OOT modules (NVIDIA code casts function pointers):
  low feasibility, 10-20 pd `[INFERENCE]`, Phase 4.

## 4. Arch Linux ARM security model and Omarchy exposure

- **Signing:** all ALARM packages carry one build-system key `68B3537F39A313B3E574D06777193F152BDBE6A6`; **repo DBs are
  not signed** (`SigLevel = Required DatabaseOptional`), mirrors rsync from one master
  (<https://archlinuxarm.org/about/package-signing>).
- **Currency (2026-11-11):** openssl 4.1.0-1, openssh 10.6p1-3, sudo 1.9.17.p2-7, systemd 262.2-1 are identical on ALARM and
  Arch (built 2026-11-10; <https://archlinux.org/packages/search/json/>); `linux-aarch64` is 7.3.3-2. **But** glibc is
  `2.43+r22-2` on ALARM (2026-05-03) vs `2.44+r50` on Arch (2026-09-27): per-package lag exists.
- **CVE tracking is weak:** Arch's security tracker has published no advisory since June 2025; a forum count shows 55 CVEs
  covered since 2024 vs 21,528 tracked by Debian (<https://bbs.archlinux.org/viewtopic.php?id=314349>, Oct 2026).
  **`arch-audit` is not a sufficient control.** Use Syft's `alpm` cataloger
  (<https://oss.anchore.com/docs/capabilities/all-os/>) for SBOMs, Grype (v0.121.3, 2026-11-09) with CPE matching, a
  "package lag vs upstream" check, and vulns.git for the kernel (6.6).
- **Our repo `xavier-os` key custody (proposal):**

| Key | Where | Use | Rotation |
|---|---|---|---|
| Repo master (ed25519, cert-only) | offline hardware token + paper backup of revocation cert | signs signing subkey and `xavier-os-keyring` | never; 5 y |
| Repo signing subkey | YubiKey on build-host (build host, the only builder) | `makepkg --sign`, **`repo-add --sign` (sign the DB, unlike ALARM)** | 1 y, distributed via keyring pkg |
| Module signing key | ephemeral per kernel build, **or** persistent in the same token; public cert baked via `CONFIG_SYSTEM_TRUSTED_KEYS` | `MODULE_SIG_FORCE` | per kernel release |
| UEFI db key (later) | offline | `sbsign`, `.sig` payloads | 2 y |

  Clients use `SigLevel = Required DatabaseRequired TrustedOnly` for `[xavier-os]`. Reproducibility: pin hashes (NVIDIA
  debs; kernel tarball PGP + `sha256sums.asc` already enforced in `kernel-mainline/fetch.sh`), set `SOURCE_DATE_EPOCH` and
  `KBUILD_BUILD_*`, ship `.BUILDINFO` and a per-package SBOM `[INFERENCE: standard makepkg practice, not fetched]`.
- **Omarchy defaults (`omacom/omarchy` HEAD, 2026-11-11):** `ufw default deny incoming` but **opens LocalSend 53317
  tcp+udp** (`install/config/firewall.sh`); narrow `NOPASSWD` sudoers entries only (`omarchy-dns`, set-timezone,
  locale-generate, theme-browser); `timestamp_timeout=10`, `passwd_tries=10`, `faillock deny=10` (laxer than stock 3); user
  deliberately not in `docker` group; `omarchy-setup-security-sshd` is opt-in, adds `ufw limit 22/tcp` and a key but (as
  read) **does not set `PasswordAuthentication no`** `[INFERENCE]`. Also review mise-downloaded toolchains, coding agents
  and rootful Docker (user-level supply chain).

## 5. Risk-ranked comparison

Risk 1 = highest. "Open CVEs" = kernel CNA CVEs affecting the newest kernel of that stack **[computed]**.

| Rank | Stack | Kernel (open CVEs; KEV) | Userland patching | NVIDIA out-of-tree + closed libs | Supply chain | Hardening headroom | Net |
|---|---|---|---|---|---|---|---|
| 1 | **Stock Ubuntu 20.04 + R35.6.5** (today's default boot) | 5.10.216: **6,142**; 9 KEV | Ubuntu ESM only with Pro to May 2030; glibc 2.31 / OpenSSL 1.1.1f / Py 3.8 | NVIDIA code as shipped, CUDA 11.4/12.2 never patched | NVIDIA apt + Canonical | Low: no BPF-cgroup, no lockdown, old toolchain | **Highest** |
| 2 | **Arch + stock 5.10.216** (Phases A-D) | same **6,142** | **Current** (rolling, days of lag; glibc lag months) | same as 1 | ALARM single key + ours | Medium: userland sandboxing works, kernel features missing (no `CGROUP_BPF`) | High, only userland improved |
| 2b | Arch + CIP/5.10.274 merge (report 05 option) | **2,059** (CIP backports may close some) | Current | same + merge conflicts | + RidgeRun/CIP | Medium | Medium-high, EOL-bound (CIP to 2031) |
| 3 | **Arch + 6.18 LTS + forward-ported nvgpu** (goal) | **110**; fixes within ~5 d of upstream | Current | **Adds** ported nvgpu/nvmap/nvhost (about a dozen NVIDIA CVEs 2021-25) + closed libs; mitigated by sandboxing + parity audit | ALARM + ours + OE4T WIP pin | **High**: lockdown, module signing, BPF LSM, Landlock, KFENCE | **Medium-low** |
| 3b | same on 7.3 (canary) | **4**; but EOL in ~10 weeks | Current | same as 3 | same | High | Low now, rebase churn |
| 4 | **Arch + open stack** (nouveau/NVK, no CUDA) | as 3 | Current | none out-of-tree; but no GV11B in nouveau and no CUDA (report 05 4.5) `[INFERENCE: hypothetical]` | Mesa upstream | Highest | **Lowest, not currently achievable** |

Reading: 1 -> 3 removes ~99 % of the known kernel debt **and** turns "no patches possible" into "patches within a week";
the price is owning one nvgpu port, the dominant residual risk. `[INFERENCE]` Upside: if the R36.5 OOT nvgpu is the ABI
base, R36.5's userland `libcuda` (CUDA 12.6+, still patched) might run on Xavier, which would end the frozen-12.2
problem; test at gate L4.

## 6. Hardening plan

### 6.1 GPU device isolation (systemd + udev)
1. Replace L4T rules: group of `nvmap`, `nvhost-*`, `host1x`, `dma_heap/*` -> **`cuda`** (not `video`), mode 0660;
   profiling nodes (`nvhost-prof-gpu`, `tegra-soc-hwpm`) stay `debug`, root-only by default. Only service users
   (`llama`, CI) and an explicit `cuda`-group dev user get access; **desktop/browser users are not in `cuda`**.
2. Service template (Mainline kernel needs `CGROUP_BPF`; on 5.10 it is **silently not enforced**):

```ini
[Service]
User=llama
SupplementaryGroups=cuda
DevicePolicy=closed
DeviceAllow=/dev/nvmap rw
DeviceAllow=/dev/nvhost-ctrl rw
DeviceAllow=/dev/nvhost-ctrl-gpu rw
DeviceAllow=/dev/nvhost-gpu rw
DeviceAllow=/dev/nvhost-as-gpu rw
NoNewPrivileges=yes
CapabilityBoundingSet=
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
ProtectProc=invisible
RestrictNamespaces=yes
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6
LockPersonality=yes
SystemCallFilter=@system-service
SystemCallArchitectures=native
IPAddressDeny=any
IPAddressAllow=localhost
# MemoryDenyWriteExecute stays off: libcuda JIT needs W+X [INFERENCE]
```
   Take the node list from `strace -f -e openat deviceQuery` (report 03 section 5); verify glob support with
   `systemd-analyze security` `[INFERENCE]`. Gate: `deviceQuery` + `llama-bench` pass under the unit. Containers: bind
   only the same nodes (`systemd-nspawn --bind=`, rootless Podman).

### 6.2 Kernel runtime policy (`/etc/sysctl.d/90-xavier-hardening.conf`)
`kernel.kptr_restrict=2`, `dmesg_restrict=1`, `yama.ptrace_scope=1`, `unprivileged_bpf_disabled=2`, `net.core.bpf_jit_harden=2`,
`kexec_load_disabled=1`, `io_uring_disabled=2` (6.6+), `vm.unprivileged_userfaultfd=0`, `kernel.sysrq=176` (replaces L4T's `=1`),
`perf_event_paranoid=2`, `fs.protected_{symlinks,hardlinks,fifos,regular}=1/1/2/2`, `rp_filter=1`. **Drop `nospectre_bhb`
from the mainline cmdline.** Leave user namespaces on (browser sandbox, Podman, Flatpak) but set `RestrictNamespaces=yes`
on system services, and blacklist `algif_aead`, `algif_skcipher`, `nft_bridge`, `sctp`, `tipc`, `rds`, `vsock` unless needed.

### 6.3 LSM and lockdown
No AppArmor/SELinux (Arch ships no profiles). Use **systemd sandboxing + Landlock + BPF-LSM**
(`LSM="landlock,lockdown,yama,integrity,bpf"` is in `20-systemd-arch.config`; the `SECURITY_LANDLOCK/YAMA/LOCKDOWN_LSM`
symbols must still be set, section 7). Mainline has no "lock down under Secure Boot" option, so lockdown is the
`lockdown=integrity` cmdline: stage 0 none; stage 1 integrity once modules are signed and `/dev/mem` is not needed.

### 6.4 Network, SSH, audit
- ufw (Omarchy's): keep default-deny, **delete the LocalSend 53317 rule** unless used, `ufw limit 22/tcp`.
- `/etc/ssh/sshd_config.d/50-xavier.conf`: `PasswordAuthentication no`, `KbdInteractiveAuthentication no`,
  `PermitRootLogin no`, `AuthenticationMethods publickey`, `MaxAuthTries 3`, `AllowUsers <login>`; sudo `passwd_tries=3`,
  `faillock deny=5`.
- `auditd`: `finit_module/init_module/delete_module`, `kexec_load`, `ptrace`, `/dev/mem`, `/dev/nvmap`, `/dev/nvhost-*`
  opens by non-service users, root `execve` by `uid>=1000`; to journald.

### 6.5 Updates and rollback
Arch forbids partial upgrades and Omarchy blocks bare `pacman -Syu`. Provide an opt-in weekly `xavier-security-update.timer`:
snapper pre-snapshot -> full `-Syu` -> `xavier-l4t-boot update` (`arch` + `arch-prev` labels, report 05) -> reboot;
`nv-update-verifier`'s retry counter makes UEFI fall back after 3 failed boots. Cadence: **newest 6.18.y within 7 days,
within 48 h if a KEV entry matches the kernel we run**.

### 6.6 CVE-tracking and CI pipeline (build-host / GitHub Actions)
1. **Kernel watcher:** poll `releases.json` daily; a new 6.18.y opens a PR bumping `KVER`.
2. **Kernel CVE report:** clone `vulns.git`, apply the section-1 algorithm to the pinned version; fail CI on any KEV CVE or
   any unfixed CVE in `net/ crypto/ fs/ mm/ drivers/gpu/host1x/ drivers/soc/tegra/`; publish the open-CVE count per release.
3. **NVIDIA watcher:** poll `NVIDIA/product-security/<year>/README.md` for `Jetson|IGX|CUDA Toolkit|TensorRT|Container Toolkit|Tegra|nvgpu|nvmap`; open an issue and trigger the parity audit.
4. **SBOM + scan:** `syft` (alpm) per image, `grype --fail-on high`, lag-vs-upstream check.
5. **Integrity:** `pacman -Qkk`, hash-pinned NVIDIA debs, `check-config.sh` covering every symbol in section 7.

## 7. Kernel fragment additions (new `fragments/40-hardening.config`; applied after the 00-30 fragments)

```
# --- exploit mitigation (GCC-only, no plugins) ---
CONFIG_INIT_ON_ALLOC_DEFAULT_ON=y
# CONFIG_INIT_ON_FREE_DEFAULT_ON is not set        # ~1-3 % cost, revisit with llama-bench
CONFIG_INIT_STACK_ALL_ZERO=y
CONFIG_ZERO_CALL_USED_REGS=y                       # needs GCC >= 11 (CC_HAS_ZERO_CALL_USED_REGS)
CONFIG_RANDOMIZE_KSTACK_OFFSET_DEFAULT=y
CONFIG_LIST_HARDENED=y
CONFIG_BUG_ON_DATA_CORRUPTION=y
CONFIG_SCHED_STACK_END_CHECK=y
CONFIG_SLAB_FREELIST_RANDOM=y
CONFIG_SLAB_FREELIST_HARDENED=y
CONFIG_RANDOM_KMALLOC_CACHES=y
CONFIG_SLAB_BUCKETS=y
CONFIG_SHUFFLE_PAGE_ALLOCATOR=y
CONFIG_HARDENED_USERCOPY=y
CONFIG_FORTIFY_SOURCE=y
CONFIG_STACKPROTECTOR_STRONG=y
CONFIG_VMAP_STACK=y
CONFIG_STRICT_KERNEL_RWX=y
CONFIG_STRICT_MODULE_RWX=y
CONFIG_RANDOMIZE_BASE=y
CONFIG_RANDOMIZE_MODULE_REGION_FULL=y
CONFIG_UNMAP_KERNEL_AT_EL0=y
CONFIG_ARM64_SW_TTBR0_PAN=y
CONFIG_MITIGATE_SPECTRE_BRANCH_HISTORY=y
CONFIG_DEBUG_WX=y
CONFIG_KFENCE=y
CONFIG_KFENCE_SAMPLE_INTERVAL=100
CONFIG_RANDSTRUCT_NONE=y                           # seed is public in a distro kernel; breaks OOT/DKMS
# CONFIG_KSTACK_ERASE is not set                   # optional: needs GCC plugin or sancov-stack-depth; try later
# --- policy ---
CONFIG_BPF_UNPRIV_DEFAULT_OFF=y
CONFIG_BPF_JIT_ALWAYS_ON=y
CONFIG_SECURITY_DMESG_RESTRICT=y
CONFIG_SECURITY_YAMA=y
CONFIG_SECURITY_LANDLOCK=y
CONFIG_SECURITY_LOCKDOWN_LSM=y
CONFIG_SECURITY_LOCKDOWN_LSM_EARLY=y
CONFIG_LOCK_DOWN_KERNEL_FORCE_NONE=y               # flip to _INTEGRITY in the hardened label (stage 1)
# CONFIG_PROC_KCORE is not set
# CONFIG_KEXEC is not set
# CONFIG_KEXEC_FILE is not set
# CONFIG_IO_STRICT_DEVMEM is not set               # unchanged until nvbootctrl is replaced; STRICT_DEVMEM=y stays
# --- module signing (REMOVE "# CONFIG_MODULE_SIG is not set" from 00-boot.config) ---
CONFIG_MODULE_SIG=y
CONFIG_MODULE_SIG_SHA512=y
CONFIG_MODULE_SIG_FORCE=y                          # once nvgpu/nvmap are signed in the same build
CONFIG_MODULE_SIG_KEY="certs/xavier-module-signing.pem"
# --- shrink the attack surface; each is a KEV or repeat-offender area ---
CONFIG_CRYPTO_USER_API_AEAD=m                      # was =y in 20-systemd-arch: CVE-2025-39964 / CVE-2026-31431 (algif_aead, KEV)
CONFIG_CRYPTO_USER_API_SKCIPHER=m                  # blacklist unless iwd is used
CONFIG_CRYPTO_USER_API_HASH=m
# CONFIG_NF_TABLES_BRIDGE is not set               # was =m: CVE-2026-53266 (ebt_snat, KEV); no ebtables use
# CONFIG_NFT_BRIDGE_META is not set
# CONFIG_NFT_BRIDGE_REJECT is not set
# CONFIG_IP_SCTP is not set
# CONFIG_TIPC is not set
# CONFIG_RDS is not set
# CONFIG_L2TP is not set
# CONFIG_ATM is not set
# CONFIG_AX25 is not set
```

Notes: (a) `CONFIG_DEBUG_FS=y` (30-gpu-oot) is kept because nvgpu and Jetson tools use it `[INFERENCE: verify
tegrastats]`; add `debugfs=off` to the cmdline and mount it only for debugging; (b) `ARM64_BTI/PTR_AUTH/MTE` are
irrelevant on Carmel; (c) `USERFAULTFD=y` (20-) stays, backed by `vm.unprivileged_userfaultfd=0`; (d) `MAGIC_SYSRQ`
stays with `sysrq=176`; (e) all Kconfig names were checked against Linux v7.3.4 Kconfig files on git.kernel.org
(`STACKLEAK` is now `KSTACK_ERASE`, `CFI_CLANG` is `CFI`); `KFENCE` lives in `mm/kfence/Kconfig` (exists since 5.12).
Add every symbol above to `check-config.sh` so drift fails the build.

## 8. Prioritized backlog

| # | Item | Effort | Owner | Gate |
|---|---|---|---|---|
| P0-1 | Decide kernel branch: 6.18 LTS production + 7.x canary; update `versions.env` | 0.5 pd | Main / MainlineKernel | ADR |
| P0-2 | Add `40-hardening.config`, remove `# CONFIG_MODULE_SIG is not set` from 00-boot, extend `check-config.sh` | 1 pd | MainlineKernel | config check passes |
| P0-3 | udev `cuda` group, drop desktop user from `video`; boot unit confinement for `nv-update-verifier` | 1 pd | Packages (`l4t`) | `deviceQuery` as service user OK; browser has no `/dev/nvmap` |
| P0-4 | sysctl + sshd drop-in + ufw review in `omarchy-jetson-platform` | 1 pd | OmarchyDesktop | `ss -tlnp` clean, `sshd -T` |
| P0-5 | Repo key plan: master offline, signing subkey on YubiKey on build-host, `xavier-os-keyring`, signed DB, client `SigLevel` | 2 pd | Packages/Release | `pacman -Syu` verifies DB |
| P1-1 | Kernel watcher + vulns.git CVE report + NVIDIA bulletin watcher (CI) | 3 pd | Ops/CI | weekly report in repo |
| P1-2 | systemd sandbox template for CUDA services (needs `CGROUP_BPF`) | 1 pd | Packages | `llama-bench` within 5 % under unit |
| P1-3 | NVIDIA parity audit: each CVE in section 2.2 vs OOT tree; diff R35.7 vs R35.6.5 nvgpu/nvmap | 3-5 pd | MainlineKernel | written table |
| P1-4 | ioctl fuzz + KASAN/KFENCE soak on the ported nvgpu/nvmap before promotion | 5-8 pd | MainlineKernel | no KASAN hit in 24 h |
| P1-5 | Module signing key + `MODULE_SIG_FORCE`; OOT modules signed in the build | 1-2 pd | MainlineKernel | boot with FORCE on |
| P1-6 | SBOM (Syft alpm) + Grype in CI | 1-2 pd | Ops/CI | fail-on high |
| P1-7 | `pro attach` the Ubuntu fallback (ESM to May 2030); ADR on flashing R35.7 firmware (UEFI/MB2/OP-TEE) | 1.25 pd | Main (board) | `pro status`; ADR + snapshots |
| P2-1 | Replace `nvbootctrl` `/dev/mem` use with a scoped driver; enable `lockdown=integrity` label | 3-5 pd | Kernel | verify works under lockdown |
| P2-2 | Weekly security-update timer with snapper + rollback drill; auditd rules to journald | 2.5 pd | OmarchyDesktop | update drill (S6) |
| P2-3 | Reproducible kernel/package builds, `.BUILDINFO`, per-package SBOM | 3 pd | Release | rebuild hash equal |
| P3-1 | UEFI Secure Boot with our db key (sign Image/initrd/DTB/extlinux) | 3-5 pd | Kernel/Boot | UEFI-menu revert path proven first |
| P4-1 | Clang kCFI + Shadow Call Stack | 10-20 pd | Kernel | OOT modules boot CFI-clean |
| P4-2 | Open GPU stack (nouveau/NVK) | research | report 11 | - |

## 9. Unverified items

- R35.7's 5.10 sublevel and security content (release notes name no CVEs; tarball not inspected).
- Carmel KPTI need and KASLR seed (`/sys/devices/system/cpu/vulnerabilities/*`, `dmesg`): one read-only board session; I had none.
- OP-TEE version; `DeviceAllow` glob behaviour; `tegrastats` dependence on debugfs; need for `/dev/nvhost-prof-gpu`.
- The 6,142 treats every CNA CVE equally; mapping `programFiles` to `CONFIG_` via Makefiles would shrink it and is a good CI refinement.

## 10. Sources

All cited inline with fetch date 2026-11-11 (kernel.org, vulns.git, CISA KEV, `NVIDIA/product-security`, NVD API v2, Ubuntu,
ALARM/Arch, Anchore, `omacom/omarchy`, LLVM). Repo inputs: `docs/projects/omarchy-xavier.md`, reports 03/05/07/08,
`cuda-ceiling-and-volta-port.md`, `xavier_os/kernel/reports/*`, `xavier_os/kernel-mainline/{versions.env,fragments/*}`.
