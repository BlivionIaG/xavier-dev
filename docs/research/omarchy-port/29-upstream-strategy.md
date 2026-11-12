# 29. Upstream strategy: fork vs upstream PR for Omarchy on the Xavier

Date: 2026-11-12. Author: UpstreamStrategy (research and drafts only). Status: **recommendation, awaiting the user's decision (section 7)**.
Nothing was sent anywhere: no fork, issue, PR, comment, star, account or repository was created; every network access was a read (web pages,
`git ls-remote`, shallow clones into `/tmp/up/` and `/tmp/up-armforks/`, HTTP GET of the public package databases, one public USPTO status page).
Companion drafts: `docs/upstream/{discussion-draft,patch-split-plan,fork-readme-draft,rebase-per-release-checklist}.md`;
ADR draft `docs/decisions/proposed-0015-omarchy-fork-and-upstream.md`.
Statements not observed are marked [INFERENCE]. Dates are 2026 unless written out. `omacom/omarchy` is the current home of what older text calls
`basecamp/omarchy` (the user's task text); `git ls-remote https://github.com/basecamp/omarchy.git` answers with the same `HEAD`
(`ac6cb9c7`), i.e. a redirect.

## 0. Answer in five lines

1. **Do not run a long-lived fork. Keep a thin patch queue downstream and send the generic pieces upstream first (option C, hybrid).**
   Upstream's own design asks for exactly this: platform code is named `aarch64-<family>`, boot chains go behind `omarchy-lifecycle-dispatch` into a
   separate platform package, and "the default is to get it fixed upstream" (`AGENTS.md` at `quattro` `ac6cb9c`, section "Platforms").
2. Measured today: our 12 patches against `v4.5.0` apply to `quattro` (501 commits later) with **one rejected test hunk**, and **patch 0005 is
   already merged upstream (#17035)**. The downstream carries about 56 touched files; only 20 changed upstream in 501 commits. A rebase costs minutes to
   a few hours (section 3.7).
3. Two of our most "Jetson-policy" patches are going stale by themselves: Omarchy's **edge** channel already ships `hyprland 0.57.2`, `aquamarine 0.16.0`,
   `omarchy-hyprland-titlebars 0.4.0` (depends `hyprland=0.57.2`) and an aarch64 `vi` (measured 2026-11-12; section 2.3), so patches 0006 and 0009 can disappear at
   the next stable promotion, or earlier by moving the Jetson to the edge channel (to be tested: task T2).
4. The upstream is welcoming to ARM and to outside work but has **no Jetson/NVIDIA team** and tests every change by booting x86/ARM VMs; a Xavier cannot
   be in their CI. Expect a "yes to generic fixes, maybe to a platform name if you maintain it" answer [INFERENCE]. The Discussion draft asks exactly that.
5. **User decision needed now** (section 7): which GitHub identity/org hosts a public downstream repo, and whether a human posts the Discussion.
   The local Mac has a `gh` configuration and a global git identity named `BlivionIaG`; whether that is the account to use is the user's call.

## 1. Upstream facts

### 1.1 Repositories, license, branches, cadence

| Fact | Value | Source |
|---|---|---|
| Home | `github.com/omacom/omarchy` (the `basecamp/omarchy` name still answers) | `git ls-remote` 2026-11-12 |
| License | MIT, "Copyright (c) David Heinemeier Hansson" | `LICENSE` at `ac6cb9c` |
| Default branch | `quattro` (tip `ac6cb9c712848741f994d7ecbaccdbab90b526e8`, 2026-11-12, "Keep the dock steady through a theme switch (#18674)") | `git ls-remote`, clone |
| Other long branches | `master` `f4378f0d` (legacy v3 layout: `master/version` = 3.8.5, report 01 section 1.1), `dev` `1801adc1`, `rc` `7e89cd20`; **606 branches** in total, many `backport/*` (e.g. `backport/v4-5-0-quattro-fixes`) and platform branches (`gb10`, `n1x`, `n1x-gb10`, `arm64-generic`, `apple-silicon-xdr-color`) | `git ls-remote --heads` |
| Tags | `v4.0.0 .. v4.0.6`, `v4.5.0-rc1..rc3`, `v4.5.0` (= `ac2690cd`, 2026-11-04) | `git ls-remote --tags` |
| Release | 4.5.0 on 2026-11-04: "over 740 pull requests merged from more than 180 contributors in just twelve weeks" | https://omarchy.org/news/2026/11/omarchy-4-5/ |
| Velocity | 501 commits on `quattro` between `v4.5.0` and 2026-11-12; 100 on 2026-11-11 alone | `git rev-list --count v4.5.0..quattro` in `/tmp/up/omarchy-quattro` |
| Channels | `stable`, `rc`, `edge`; the package `omarchy` is 4.5.0-3 on stable/rc/edge; `omarchy-settings-dev` follows `quattro` on edge (`4.0.0.r7840.gac6cb9c-1`) | `pkgs.omarchy.org/<channel>/aarch64/omarchy.db` read 2026-11-12 |
| Migrations | per-user scripts `migrations/*.sh` (247 at 4.5.0 per report 01); a failed migration holds back every later one | `agents/skills/migrations.md`, `docs/update-process.md` |
| Version file | `version` on `quattro` still says `4.0.0.alpha`; packages are versioned from tags | clone |

### 1.2 How packages are built and served (read from `omacom/omarchy-pkgs`, `omarchy-mirror`, `omarchy-iso` by the ArmForks sub-research)

* Recipes in `omacom/omarchy-pkgs` (`pkgbuilds/<pkg>/PKGBUILD` + `.omarchy/package.json`, 289 recipes, MIT) publish to `https://pkgs.omarchy.org/<edge|rc|stable>/<arch>`.
  Channels move edge to rc to stable by manual promotion; signing happens on a GitHub-hosted runner; one key `40DFB630FF42BCFFB047046CF0134EE680CAC571`
  (`pkgs [at] omarchy.org`) signs ISOs and repo (`manual/48-security.md`).
* **aarch64 is built natively in CI, not under QEMU**: ordinary packages on GitHub `ubuntu-24.04-arm`; kernels on a Namespace Apple-silicon runner
  (comment in `build-pr.yml`: `linux-omarchy-n1x` "took 1h45m on the 4 vCPU, and takes 24 minutes there"). x86 builds use ephemeral DigitalOcean droplets.
* Arch Linux ARM is **mirrored by Omarchy** (`arm-{,rc-,stable-}mirror.omarchy.org/aarch64/$repo`, hourly stage from ALARM, SHA-256 + package-signature check;
  rc and stable only move forward by promotion). ALARM signs packages (key `68B3537F...E6A6`, shipped as `default/pacman/keys/68B3...asc`) and not databases.
  Our own measurement of the three ARM mirrors on 2026-11-12: stable mirror `hyprland 0.56.2-4`, `aquamarine 0.15.1-1`; edge mirror `hyprland 0.57.2-1`, `aquamarine 0.16.0-1`;
  `neovim 0.12.6-1` in both (databases fetched with HTTP GET).
* Upstream's ARM pacman template lists `[omarchy]` first, then `[core]`, `[extra]`, `[alarm]` from the mirror (`default/pacman/aarch64/pacman-stable.conf`); Apple adds
  `[asahi-alarm]` served from **GitHub Releases** (ArmForks section 1). That is a precedent inside Omarchy for a third-party pacman repo on GitHub Releases.
* A third party gets a package into `[omarchy]` by a PR to `omarchy-pkgs`: one package per PR, `arch=()` set, git sources pinned, PGP keys vendored, an upstream watch declared;
  the build waits for a maintainer's `build-approved` label unless the author is a collaborator or listed in `.github/VOUCHED.td` (35 lines; lists `birkskyum`, `jdvmi00`).
  "An imported recipe is Omarchy's from then on" (`omarchy-pkgs/README.md`). No documented way to run a separate channel with Omarchy's key [INFERENCE: a separate
  `[xyz]` section with its own key, as Apple does].
* The Omarchy CI test (`.github/workflows/test.yml`) boots the **x86_64** VM image of the current release on `ubuntu-26.04` with QEMU+KVM and runs `./test/all` in it; PRs from forks run the same way.
  Namespace is giving "$100,000 a year in compute ... plowing straight into ARM builds and QA": "every change has to work on ARM before it ships ... we have to actually install the thing and watch it boot"
  (https://omarchy.org/news/2026/10/namespace-joins-as-a-distinguished-corporate-patron/, 2026-10-09).

### 1.3 ARM and extension points that already exist (this is the part that decides the strategy)

From `AGENTS.md`, `docs/lifecycle-dispatch.md`, `docs/file-layout.md` (all at `ac6cb9c`):

* Platforms: `x86`, `aarch64` ("every ARM machine without a family of its own (Raspberry Pis and ARM VMs today)"), `aarch64-apple`, `aarch64-qualcomm`, `aarch64-n1x`, `aarch64-gb10`.
  "A new family is named `aarch64-<family>` ... and is added only once it needs code of its own". `omarchy-hw-platform` prints the most specific name; detectors `omarchy-hw-aarch64-<family>`.
* Where platform code lives: `install/omarchy-<platform>.packages`, `default/pacman/<platform>/`, `install/hardware/<family>/` gated by the predicate, and "boot chains Omarchy can't drive
  generically: a platform package behind `omarchy-lifecycle-dispatch`".
* **Registration is code, not configuration**: "No file, environment variable or `PATH` entry decides what runs as root" (`docs/lifecycle-dispatch.md`, "Platform registration").
  Adding a platform (like our `aarch64-jetson` registering `/usr/lib/omarchy/jetson-boot`) therefore **cannot be done by a downstream package**; it needs a change in
  `bin/omarchy-lifecycle-dispatch` and `bin/omarchy-hw-platform`. This is what makes a patch queue (or an upstream PR) unavoidable.
* What a platform package CAN do without any Omarchy change: the **platform root** `/usr/share/omarchy-platform/` (files `key-names`, `displays.conf`, `fingerprint-readers`, `keyrings`;
  "Omarchy ships nothing there; a missing root or file means no platform additions"; `docs/file-layout.md` "Platform root"), extra pacman repositories (Apple's `[asahi-alarm]`), and the `post-install`,
  `setup-system`, `setup-user` operations (optional). None of them can replace the boot or settings payload.
* Routing rule, written by upstream for the Mac packages (`omacom/omarchy-mac-pkgs` `CONTRIBUTING.md`): "if a change only means something on an Apple Silicon Mac, it belongs in a package here; if Omarchy needs a new
  place for a platform to plug in, or the fix helps other machines too, it belongs upstream." For a change needing both: "First propose the new plug-in point upstream, doing nothing on a platform that doesn't implement it."
* Stance on workarounds (`AGENTS.md`): "The experience should be the same on every platform. When a package or feature is missing or broken on one, the default is to get it fixed upstream ... and leave the gap visible
  meanwhile, not to paper over it ... Alternative packages and platform-only replacements are a last resort ... with the reason written next to the code."
  Consequence for us: our patch 0006 (exclusion list) and 0009 (repository order) are the "last resort" kind; do not propose them as features (section 2).
* **There is no Jetson, Tegra or Xavier mention** in the repository: a whole-word, case-insensitive search of the `quattro` tip for `jetson|tegra|tegra194|xavier` finds one line, a test description in
  `test/shell.d/hw-n1x-test.sh` ("a Spark (2e12, Tegra I2C ids) is not N1x"); a plain substring search also matches "integrate". The
  ArmForks search found no Jetson/Tegra/Orin/Xavier port, branch or issue in the Omacom repos. The only Tegra-family project found is `marcho78/omarchy-shield` (SHIELD TV 2017, Tegra X1, mainline 7.2.11).
  Our earlier research (report 02) lists Jetson Omarchy ports on Orin/Thor (`raytone-lab/Omarchy-Thor-T5000`, `Babbletrax/omarchy-jetson`) which consume upstream Omarchy "untouched" or as "a thin Jetson layer".
* The most relevant NVIDIA precedent is the **GB10 (DGX Spark)**: the outside contributor Jim Martin (`jdvmi00`) landed `aarch64-gb10` ("Give the NVIDIA GB10 a platform name of its own", #14895, merged 2026-10-10/11) and
  `install/omarchy-aarch64-gb10.packages` (`linux-omarchy-nvidia-open`, `nvidia-container-toolkit`, `rdma-core`); Spencer Bull (Core) did N1x (#14820 merged 2026-10-15). Both are ACPI machines with the
  mainline-like `linux-omarchy-aarch64` kernel (7.3), not a 6.18 LTS plus out-of-tree GPU stack like ours.

### 1.4 Contribution policy (there is no `CONTRIBUTING.md` in `omacom/omarchy`)

* Issues are "verified bugs only"; suggestions go to Discussions ("Suggest a new feature, change to existing feature, or other ideas in Discussions."); support to Discord
  (`.github/ISSUE_TEMPLATE/config.yml`). The bug form opens with "Omarchy is an open source gift, not a product you bought from a vendor".
* PR template (`.github/pull_request_template.md`): "One problem per PR. Lead with what changes and why, in plain terms." Sections: *What changes*, *Verification* ("'Tests pass' alone isn't enough ... State anything you couldn't check."),
  *Screenshots* (CI flags PRs touching shell, configs, themes or package lists when empty).
* `AGENTS.md` "Tests": a test only if it catches a regression nothing else would; "No test for a small declarative change: a menu row, a config value, a package-list entry"; "A bug fix with logic in it gets the one test that fails on the base branch and passes with the fix";
  "Git": atomic commits, succinct messages; style: bash 5 conditionals, two spaces, `#!/bin/bash`.
* No "discussion first or be closed" rule was found. Outside PRs are merged directly (Jim Martin's GB10 PRs) and Core re-lands big outside work **preserving authorship** (#8039 -> #8672; Marcelo's #13362 -> #14431 with `Co-authored-by` trailers).
  Stale, large forks are closed: #1897 (an Asahi/Parallels fork, 185 commits, opened 2025-09-23) was closed unmerged on 2026-07-18 by DHH: "targets the pre-Quattro architecture and can no longer be applied ... can be proposed again against the new implementation".
* AI: agent-assisted PRs are normal (our patch 0005 carries `Co-Authored-By: Claude` and `Codex` trailers and was merged as #17035; `default/agents/skills/omarchy/contributing.md` tells agents to follow `AGENTS.md`;
  the 4.5 notes credit `@omarchybot`; Greptile reviews "almost 1,500 Omarchy pull requests": https://omarchy.org/news/2026/10/greptile-joins-as-a-distinguished-corporate-patron). A secondary summary of DHH on the Lex Fridman podcast
  #501 (2026-11-04) says agents review the queue and "about 400 pull requests are still unmerged" (https://smashnotes.com/p/lex-fridman-podcast/e/501-dhh-future-of-programming-ai-agentic-engineering-vibe-coding-and-linux/s/how-does-omarchy-review-a-flood-of-pull-requests; secondary source).
  Disclose anyway.
* Platform teams: Core (13 people), M (Apple, 16), Dragon (Snapdragon, 5), Security, Design, Rangers; **no NVIDIA/Jetson team**; "We should have teams responsible for every major platform" (Dragon post 2026-09-18,
  https://omarchy.org/news/2026/09/introducing-omarchy-dragon/). Contact for Apple is `apple [at] omarchy.org`; for partnerships `foundation@omarchy.org`; "Most of Omarchy happens in the Discord and on GitHub" (https://omarchy.org/teams/).
  The 2026-11-05 post: Marcelo Alcantara and Birk Skyum "are doing the most to take Omarchy beyond x86"; Birk's job is "making sure the fixes land where they help everyone" (https://omarchy.org/news/2026/11/marcelo-alcantara-and-birk-skyum-join-omarchy-core).
  Dragon's post also says community members "built and hosted the aarch64 packages ... before moving to the Omarchy Package Repository": community-first, then absorbed, is the established path.

### 1.5 ARM landing timeline (ArmForks, git log + GitHub API)

| Platform | First work -> merged | Author | Docs added |
|---|---|---|---|
| Snapdragon | commits 2026-08-25 -> #8672 merged 2026-09-13 (17 days) | outside (JimmayVV, Birk Skyum), later Dragon/Core | `aarch64-qualcomm` in `AGENTS.md` |
| Apple Silicon | `omarchy-mac` from 2025-09 -> #13362 closed -> #14431 merged 2026-10-10 | Marcelo Alcantara | #14431 created the `AGENTS.md` "Platforms" section and `docs/lifecycle-dispatch.md` |
| NVIDIA N1x | commits from 2026-09-03 -> #14820 merged 2026-10-15 (42 days; 113 files, +4832) | Spencer Bull (Core), Ryan Hughes | `aarch64-n1x`, `omarchy-iso/N1X.md` |
| NVIDIA GB10 | #10752 (2026-09-08), #13260, #13426, #14895 -> merged 2026-10-10/11 (0-32 days) | Jim Martin (outside CONTRIBUTOR) | `aarch64-gb10`, `install/omarchy-aarch64-gb10.packages` |
| aarch64 packages | Ryan Hughes concept 2025-10-29; edge aarch64 published by 2026-09-06; native build support PR `omarchy-pkgs#240` (from `riverscn`, created 2026-08-30, merged ~2026-09-18) | Core + outside | n/a |

Lesson: small PRs against the current `quattro` merge in days; big stale forks die. The platform name PRs came with an `AGENTS.md` edit.

### 1.6 Existing downstream ports and how they track upstream (ArmForks section 2)

| Project | Tracking method | What went wrong |
|---|---|---|
| `alexisraitano-myffu/omarchy-arm` | pristine `quattro` + `arm64` branch ("`git diff quattro arm64` is the port") | Now "no longer actively developed ... propose new ARM work upstream" |
| `vincenth19/omarchy-pi` | patch series on a `pi5` branch, "rebased on each upstream release", `scripts/sync-upstream.sh` | pkgs.omarchy.org "publishes x86_64 only ... tracking upstream means rebuilding packages, not pulling a repo" (then aarch64 arrived) |
| `TensorFleet/omarchy-cm5` | `upstream.lock` pins a quattro commit + `overlay/` | rebuilds Quickshell per Qt bump (~3 h under emulation) |
| `jondkinney/armarchy` PR #1897 | fork branch for Omarchy 3.x | closed after 10 months "pre-Quattro"; `omarchy-pkgs` reorganisation and expired image links broke commenters |
| `omarchy-mac/*`, `maralcbr/omarchy-mx-mac` | forked and merged `quattro` | converged into upstream (Omarchy M) |
| `october-dev/omarchy` | integration fork that "sends generally useful improvements back upstream rather than presenting the distribution as its own" | example of the preferred posture |
| `marcho78/omarchy-shield` (Tegra X1) | applies `omarchy-arm` + `patches/omarchy-arm/` | the only Tegra project |

Pattern: forks that carry the install architecture or whole trees die at the next architecture change (Omarchy 3 -> 4 packages + ISO installer, then F1 image installer in 4.5);
patch queues and pinned-commit overlays survive. Our setup (pinned commit + `format-patch` series applied in `prepare()`) is already the surviving pattern.

### 1.7 Name and trademark

* "Omarchy is a pending trademark. All rights reserved. Write foundation@omarchy.org for partnerships." (https://omarchy.org/brand/, text stale).
  USPTO: OMARCHY, standard characters, serial 99322411, **Reg. No. 8250209 registered 2026-05-12**, Class 9 ("Downloadable computer operating system software ..."), owner OMACOM FOUNDATION after an
  assignment update on 2026-10-28 (https://tsdr.uspto.gov/statusview/sn99322411, read 2026-11-12 by the ArmForks research). CIPO 2429559 registered 2026-11-06. The foundation "holds the trademarks" (https://omarchy.org/foundation/).
* The only written naming rule found is for meetups (https://omarchy.org/meetups/): "Use the name and logo responsibly ... Don't imply that you're Omarchy itself, the Omacom Foundation, or an authorized representative."
  **No fork/derivative naming policy was found** (absence of evidence).
* The code is MIT (grants no trademark rights) [INFERENCE]. A registered Class 9 mark on "operating system software" makes a distributed **image or distribution** named "Omarchy ..." the exposure; plain
  statements of compatibility ("for Omarchy", "based on Omarchy", with a non-affiliation line, no logo or wordmark) are the conventional safe harbour [INFERENCE, not legal advice].
  Today our binaries ship an `os-release` with `NAME="Omarchy"` copied from upstream's packaging (`PKGBUILD` `etc-overrides/os-release`) and the package `omarchy-desktop` provides `omarchy`: fine for a private machine, to be reviewed before a **public** package repo (section 3.4).

## 2. Our patch series mapped to upstreamability

Base `v4.5.0` (`ac2690cd`). Classification: **G** generic aarch64/software-rendering/networking (upstream-able), **P** platform-specific to a Jetson (upstream via the existing extension points or a
platform package), **D** downstream-only. Trial application of the series (minus 0005) on the `quattro` tip: all apply except one test hunk of 0010.

| # | Patch (lines +/-) | What it changes | Class | Upstream path | Fate expected |
|---|---|---|---|---|---|
| 0001 | `aarch64-jetson-platform` (+148 -26, 15 files) | `omarchy-hw-platform` token `nvidia,tegra194` and contradiction rules, `omarchy-hw-aarch64-jetson`, `omarchy-pkg-defaults`, image manifest, pacman helper mapping, package list, dispatcher registration of `/usr/lib/omarchy/jetson-boot`, docs, 7 tests | **P** | PR-2 (detector) + PR-6 (registration) | carry until merged; needs Core to accept a family |
| 0002 | `omarchy-edition-and-server-packages` (+136 -3) | `omarchy-edition`, `omarchy-edition-server`, `install/omarchy-server.packages` | G-ish (implements upstream `plans/server.md`) | do not send unprompted (PR-7) | drop from the desktop series (not needed by the desktop) |
| 0003 | `server-edition-update-and-theme-guards` (+35 -9) | guards in `omarchy-update`, `-restart`, `omarchy-theme-set`, `omarchy-snapshot` | same | same | same |
| 0004 | `omarchy-lite-package-name` (+5 -2) | `omarchy-version` / `omarchy-update-available` know `omarchy-lite` | D | no | lite only |
| 0005 | `hyprland-software-rendering-upstream` (+724 -7) | animations/blur/shadows off on a software renderer | G | **already upstream, #17035** | delete at next rebase |
| 0006 | `jetson-excluded-packages` (+77 -6) | `install/omarchy-<platform>-excluded.packages`; excludes `nvim`, `vi`, `omarchy-hyprland-titlebars`; adds `neovim`, `wf-recorder` | D (conflicts with "fix it upstream" stance) | no mechanism PR; ask for `vi`/`nvim` on aarch64 stable | **expires at stable promotion** (edge already has `vi`; titlebars 0.4.0 depends `hyprland=0.57.2`) |
| 0007 | `jetson-software-rendering-defaults` (+57) | install-time `no-animations`, `window-opaque`, `screensaver-off` on a Jetson | P (with a G variant: do it in the #17035 probe) | PR-4, or the generic variant if Core prefers | carry |
| 0008 | `omarchy-desktop-package-name` (+39 -3) | `omarchy-version`/`update-available` look for `omarchy-desktop` | D | no | disappears if the downstream stops replacing `omarchy` (T3) |
| 0009 | `jetson-pacman-repository-order` (+145 -11) | `default/pacman/aarch64-jetson/`: ALARM current first, Omarchy last | D (Jetson policy) | no (PR-8) | **expires** when stable carries Hyprland >= 0.57 |
| 0010 | `jetson-no-nvidia-driver-step` (+19) | `install/hardware/nvidia.sh` branch for a Jetson | P | PR-3 | carry; re-cut test hunk |
| 0011 | `jetson-session-client-gl-env` (+28) | `LIBGL_ALWAYS_SOFTWARE=1` for clients once Hyprland has its own renderer (`default/hypr/jetson-session.lua`) | P | PR-5; root cause belongs to aquamarine/Hyprland | carry |
| 0012 | `first-run-network-without-networkmanager` (+45 -5) | `nm-online` replaced by a kernel route check when NetworkManager is not active | **G** | **PR-1, first** | merge, then delete |

Not patches, not upstreamable (**D**): `omarchy-desktop` PKGBUILD (replaces `omarchy`+`omarchy-settings`, `provides` both, `conflicts` the upstream pair, a curated `/etc` list that leaves out
Limine/mkinitcpio/plymouth), `omarchy-remote-vnc` (+unit; Omarchy 4.5 ships **Gliff**, "a remote desktop over SSH"), `80-omarchy-desktop.preset`, `sddm-autologin.conf.example`, the managed 1080p monitor block in
`install_omarchy_desktop.sh` (VAL OMA-09: 4K@60 on llvmpipe pegs all 8 cores), the whole kernel/CUDA/NVIDIA userland (`xavier_os/kernel*`, `packages/l4t*`, `packages/cuda`, `gpu-open`; the NVIDIA binaries are not redistributable, `xavier_os/README.md`).
`omarchy-jetson-platform` (the boot package: `omarchy-jetson-boot` 623 lines + hooks, udev rules, power stubs, lifecycle wrappers; 1229 lines in 15 files incl. the licence; Apache-2.0)
is **P**: its natural home is a platform repository modelled on `omarchy-mac-pkgs`, with a recipe in `omarchy-pkgs` (section 3.4, 4.1).

### 2.1 Zero-x86-risk argument per PR

Every Jetson branch is gated by `omarchy-hw-aarch64-jetson`, which is true only when the device tree names `nvidia,tegra194`. The generic PR-1 must change behaviour only where NetworkManager is neither enabled nor active;
**our shipped patch 0012 gates on `is-active` alone, which is false while NetworkManager is still `activating`, so it must be re-cut with an `is-enabled` guard before it is sent** (found while drafting `docs/upstream/pr-1-first-run-network-draft.md`; [INFERENCE] from systemd semantics, not reproduced).
The detailed PR list, sizes, risks and test evidence is `docs/upstream/patch-split-plan.md` (six PRs, about 230 changed lines plus ~170 lines of tests, versus 1458 insertions in the whole series of which 724 are the merged 0005).

### 2.2 The one structural gap: the stock `omarchy-settings` payload

Our downstream replaces `omarchy` + `omarchy-settings` because the settings payload "carries Limine, plymouth and mkinitcpio assumptions that are unsafe on an L4TLauncher machine" (PKGBUILD header; report 10).
If the stock pair could be installed unmodified (plus `omarchy-jetson-platform`), patches 0008 and most of the PKGBUILD would vanish and "downstream" would shrink to the platform package + 3-4 small patches.
How unsafe the stock payload really is has not been tested in a clean container [INFERENCE]; this is task T3 (section 6) and the single largest lever on long-term maintenance.

### 2.3 Measured package gaps on 2026-11-12 (HTTP GET of the public databases)

| Name | stable aarch64 | rc aarch64 | edge aarch64 |
|---|---|---|---|
| `hyprland` | 0.56.2-7 | 0.56.2-7 | **0.57.2-2** |
| `aquamarine` | 0.15.1-1.3 | 0.15.1-1.3 | **0.16.0-1.1** |
| `omarchy-hyprland-titlebars` | 0.2.2-2 (`hyprland=0.56.2`) | n/a | **0.4.0-1 (`hyprland=0.57.2`)** |
| `vi` | absent | n/a | **1:070224-9** (x86 stable has it) |
| package named `nvim` | absent everywhere in the Omarchy databases; `omarchy-nvim` depends `neovim>=0.9.0 git` | | |
| `quickshell` | 0.3.2.r7.g2b4501a-1 | | 0.3.2.r7.g2b4501a-10 |
| `omarchy` / `omarchy-settings` | 4.5.0-3 | 4.5.0-3 | 4.5.0-3 |

Hyprland 0.57.0 (2026-10-28) is the first release with hyprwm/Hyprland#16343 ("render: detect software rendering from the GL renderer", merged 2026-09-27; JetsonHomes research):
without it a CPU-rendered session on `tegra-drm` draws incomplete frames (our PKGBUILD header, report 10).

## 3. Options and decision matrix

### 3.1 The options

**A. Long-lived fork.** A public GitHub repo (mirror of `quattro` + a `xavier` branch of our commits, rebased per release; or merge upstream into it), packages built from it.
**B. Upstream-first.** Discussion, then a series of small PRs; keep only what upstream refuses, as an unpublished private patch set; no public downstream.
**C. Hybrid (recommended).** A small public downstream repo holding the *patch queue* (not a fork of the tree), the PKGBUILDs of `omarchy-desktop` and `omarchy-jetson-platform`, the validation harness and the tracking CI;
send the generic and platform-registration PRs upstream in the order of `docs/upstream/patch-split-plan.md`; shrink the queue as PRs merge.
**D. Status quo.** Private patch series in this repo; nobody outside sees it; decide later.

### 3.2 Matrix (1 = bad, 5 = good; weights are our judgement, scores are [INFERENCE] from section 1 facts)

| Criterion (weight) | A fork | B upstream-first | C hybrid | D status quo |
|---|---|---|---|---|
| Maintenance hours per month (x3): A about 12-20 h (tree, installer, packages move 100 commits/day); B 2-4 h if all merged, but unbounded if refused; C 4-8 h (section 3.7); D 4-8 h | 2 | 3 | 4 | 4 |
| Fit with upstream's rules, `AGENTS.md` (x3): "get it fixed upstream" | 1 | 5 | 5 | 2 |
| Survives upstream architecture changes (x2): forks died at 3->4 | 2 | 4 | 4 | 3 |
| Time to first value for the board (x2): already works (0.1.0-4) | 5 | 2 | 5 | 5 |
| Independence from upstream decisions (x2): a Jetson family can be refused | 5 | 1 | 4 | 5 |
| Trademark / naming exposure (x2): public repo/image named Omarchy | 2 | 4 | 3 | 5 |
| Community leverage (x1): Discord/Discussion contact, other Jetson users | 2 | 4 | 5 | 1 |
| Bus factor and reviewability (x1): others can verify our claims | 3 | 4 | 5 | 1 |
| **Weighted total (max 80)** | **42** | **54** | **69** | **56** |

Arithmetic (weights 3,3,2,2,2,2,1,1 in table order): A = 6+3+4+10+10+4+2+3 = 42; B = 9+15+8+4+2+8+4+4 = 54; C = 12+15+8+10+8+6+5+5 = 69; D = 12+6+6+10+10+10+1+1 = 56.
Sensitivity: C leads D by 13 points. With everything else equal, D overtakes C only if the trademark/naming weight rises from 2 to about 8.5 (each unit moves 2 points); if community leverage and reviewability are
ignored altogether, a trademark weight of about 4.5 suffices. If Core refuses every Jetson PR, C degrades to D plus the generic PRs, so its worst case equals another option's normal case, which is the reason for recommending it.

### 3.3 Where to host (what is needed from the user)

| Place | For | Against |
|---|---|---|
| **GitHub** (user or new org) | Omarchy lives there; PRs and Discussions need a GitHub identity anyway; **free native arm64 runners for public repos** (`ubuntu-24.04-arm`, 4 vCPU public / 2 vCPU private; GA 2025-08-07 and for private repos 2026-01-29: https://github.blog/changelog/2025-08-07-arm64-hosted-runners-for-public-repositories-are-now-generally-available, https://github.blog/changelog/2026-01-29-arm64-standard-runners-are-now-available-in-private-repositories); Releases as a pacman repo (precedent `[asahi-alarm]`); same platform as the people who may help | Not self-hosted; trademark takedowns are easiest here |
| Codeberg (Forgejo) | Non-profit, no big-tech dependency | Upstream is not there (PRs need GitHub regardless); hosted Actions only for "public, free-licensed repos"; arm64 hosted runners not documented in what I read [INFERENCE: none]; its Actions meta repo got a commit "Explicitly prohibit CI/CD for LLM-driven workflows" on 2026-10-19 (https://codeberg.org/actions/meta), awkward for an agent-assisted project |
| build-host (self-hosted Gitea/Forgejo) | Private, no limits, holds the NVIDIA-encumbered inputs and the signing keys already | Not reachable by contributors, home network; keep as the private origin of the build, not the public face |

The user has a local `gh` CLI configuration and a global git identity (`BlivionIaG`); this report did not read the credentials, did not use them, and does not know whether that account should be the public identity or whether a
dedicated org (e.g. for the board and kernel work too) is preferable. **Needed from the user:** the GitHub account/org that will own the public repo, 2FA on it, and a decision on who posts upstream.

### 3.4 Naming, branding, distribution

* **Repo names**: avoid `omarchy-jetson` (taken: `Babbletrax/omarchy-jetson`, AGX Orin). Suggested public name: `omarchy-xavier-layer` with description "Unofficial downstream layer (patch queue + packages) to run Omarchy on the NVIDIA Jetson AGX Xavier. Not affiliated with Omarchy or the Omacom Foundation."
  Keep the existing project repo (`xavier`, with kernel, NVIDIA userland, ADRs) private or separately public without NVIDIA binaries. Draft README: `docs/upstream/fork-readme-draft.md`.
* **Package names**: `omarchy-jetson-platform`, `omarchy-jetson-boot` mimic `omarchy-mac*` and are the names a future upstream recipe would use; keep them while we are a layer *for* Omarchy, ask `foundation@omarchy.org` first (draft sentence in the discussion), and rename (e.g. `xavier-platform`) if told to. Do **not** ship an image or ISO called "Omarchy ...". Do not use the logo or wordmark.
* **Distribution of our packages**: only `omarchy-desktop` and `omarchy-jetson-platform` (MIT / Apache-2.0, our files + a patched copy of MIT code) are public candidates; the L4T/CUDA/kernel packages embed NVIDIA binaries "not redistributable" and stay private on build-host (`xavier_os/README.md`).
  The **recipes** (PKGBUILDs that fetch from NVIDIA's CDN) can be public; built NVIDIA packages cannot.
  Today's `[xavier-os]` repo is local on the board/build-host; signing a pacman repo is still an open Gate B item (AGENTS.md section 0.0.1 row B). Hosting options for the public part: (1) **GitHub Releases** with `repo-add` databases as release assets
  (`https://github.com/<o>/<r>/releases/download/<tag>/`, the `[asahi-alarm]` pattern): free, no extra account, 2 GB per asset, versioned; (2) GitHub Pages: simple, soft 1 GB site limit [INFERENCE from GitHub's published limits, verify];
  (3) Cloudflare R2 (what Omarchy itself uses, `omarchy-mirror`): free egress but one more account and a key to manage; (4) build-host: private only. Recommend (1), with a dedicated signing key (never the kernel module-signing key), `SigLevel = Required DatabaseOptional` as upstream uses.
* **ALARM compatibility**: our repo must not shadow ALARM packages other than ours; the existing `00-omarchy-jetson-guard.hook` refuses `linux-aarch64*`, `cuda`, `nvidia-utils`, `limine`, `grub`... from other repos and is the right shape. Order in `pacman.conf`: `[xavier-os]` first only for names it owns.

### 3.5 ARM CI

| Option | Verdict |
|---|---|
| GitHub native `ubuntu-24.04-arm` (public repo, free) | **Use** for: apply series on the `quattro` tip and tags, run upstream `test/shell.d` areas, `makepkg` of `omarchy-desktop` and `omarchy-jetson-platform` (no NVIDIA inputs), namcap, clean-container install. Upstream builds its own aarch64 packages on the same label. |
| qemu-user on x86 (build-host today, `run-validation.sh`) | Keep as the offline fallback and for the private NVIDIA-dependent builds; slow (Quickshell rebuilds ~3 h under emulation per TensorFleet) |
| Self-hosted runner on the Xavier | **No**: the board is busy, a hung L4 needs a physical power cycle and the serial key (ADR 0013), and a public runner on a machine with NOPASSWD sudo is a security risk |
| Real-board validation | Manual, human-approved, one boot per approval, as today (`validate/run_on_board.sh --profile mainline-l4`) |

### 3.6 Versioning

Today: `omarchy-desktop 0.1.0-4` with `provides=("omarchy=4.5.0" "omarchy-settings=4.5.0")`, tracking upstream only in the `_upstream` variable. Proposed: **`pkgver=<upstream tag>+xavier.<N>`**, e.g. `4.5.0+xavier.1`,
`pkgrel` for packaging-only changes; release candidates `4.6.0rc1+xavier.1`. 0.1.0 < 4.5.0+xavier.1 so existing installs upgrade without an epoch. [INFERENCE: verify the ordering with `vercmp` on build-host, T5.]
This makes the upstream base visible in `pacman -Q`, orders correctly across upstream tags, and distinguishes "same upstream, new patches" (`+xavier.2`) from "new upstream".
Git tags of the downstream repo: `v4.5.0+xavier.1`; branch `series/<upstream-tag>` keeps the previous queue.

### 3.7 Update workflow, maintenance burden, divergence risk

Full procedure: `docs/upstream/rebase-per-release-checklist.md`. Measured/derived numbers:

* Rebase trial 2026-11-12: 501 commits later, 1 reject (a test hunk, ~15 min), 0005 absorbed. Files our series touches that changed upstream: 20 of 56 (7 because of 0005).
  The costly files if they move: `bin/omarchy-hw-platform`, `bin/omarchy-lifecycle-dispatch`, `install/helpers/pacman.sh`, `AGENTS.md` (1-3 h).
* Per release, target 3-5 h (8 h if a patch needs redesign); upstream releases a minor about every 12 weeks with rc tags days apart, so **4-8 h per month** [INFERENCE from tags and the 12-week figure].
* PR shepherding is extra: 2-4 h per PR for the first 8 weeks (answering review, re-cutting on the moving tip) [INFERENCE from the PR template's demands and upstream's pace].
* Divergence risks, with their triggers: (1) installer/packaging architecture change (3 -> 4, F1 image installer) breaks anything that is not a patch queue (section 1.6); (2) the dispatcher's required-operation set grows ("adding one is a change to Omarchy",
  `docs/lifecycle-dispatch.md`): our package must implement it or fail closed, and a platform without the new operation blocks `update-verify`: watch `docs/lifecycle-dispatch.md` diffs; (3) migrations that assume Limine/GPU: a failed migration holds back every later one;
  (4) Hyprland Lua config API (`hl.*`, 0.57) churn; (5) `omarchy-settings` payload growth (`/etc` list in our PKGBUILD must be diffed per release); (6) Omarchy's mirror policy (stable ARM mirror snapshots) changing under 0009.
* Risk reduction already in place: pinned commit + sha256 (`PKGBUILD`), patches as plain files, `lock/` of 85 inputs, `OMARCHY_SRC` override, container validation (61 upstream tests pass on the patched tree).

## 4. Other upstream homes for non-Omarchy parts (JetsonHomes research, 2026-11-12)

| Piece | Home | Policy and state | Verdict |
|---|---|---|---|
| 6.18 forward-port, OOT drivers (`nvgpu`, `nvmap`, `host1x*`), our `xavier_os/kernel-mainline/patches/oot/` (T194 restoration, host1x ownership, security backports; `0200-nvhost-ctrl`) | OE4T `nvidia-kernel-oot` (branch `wip-r36.5-6.18`, pinned by us at `3428d01926de...`, ADR 0008) and `OE4T/linux-nvgpu` (mirror of `gitlab.com/nvidia/nv-tegra/linux-nvgpu`) | OE4T supports Xavier only on retired R35 branches (`kirkstone`, `scarthgap-l4t-r35.x`), none on R36+; PRs against `master` with DCO `Signed-off-by`, **`AI-Generated: <tool>` trailer, human-written commit messages**; Discussions, not issues; maintainers' stance on mainline + OOT: "use Jetson Linux directly or try the demo distro" (issue #2196). https://github.com/OE4T/meta-tegra/blob/master/CONTRIBUTING.md | **Later**: a Discussion (human-written) when the patch set is stable; expect "unsupported, host a `wip-` branch" |
| NVIDIA nvgpu | `gitlab.com/nvidia/nv-tegra/linux-nvgpu` (GPL v2) | no documented external patch path; NVIDIA EOL: JetPack 5.1.8 (2026-10-30) is the last for Xavier (https://forums.developer.nvidia.com/t/announcing-end-of-life-for-nvidia-jetpack-5-with-the-release-of-jetpack-5-1-8/387449) | **Never** (nothing to send) |
| Mainline Tegra194 DT / drivers | `linux-tegra@vger.kernel.org`, tree `git.kernel.org/.../tegra/linux.git` (Thierry Reding, Jonathan Hunter); human `Signed-off-by` only; AI disclosure per `docs.kernel.org/process/coding-assistants.html` | no reproduced DT/driver bug to send today | **Later**, per verified bug |
| Mesa / nouveau / NVK | gitlab.freedesktop.org/mesa/mesa; nouveau: code must be human-written, "strictly forbidden" to use LLM hacking tools on binaries (https://nouveau.freedesktop.org/Humanity.html); no GV11B in nouveau (`nouveau_platform.c` matches gk20a/gm20b/gp10b); Tegra tracker mesa#14105 | our `gpu-open/` NVK/nouveau work cannot be contributed as LLM-produced code | **Never** for code; a human may comment on #14105 |
| Arch Linux ARM | `archlinuxarm/PKGBUILDs` (one package per PR, clean-chroot built, forum for requests; no Jetson/L4T package; "alarm" repo for functionality "in use by the community"). Stock `linux-aarch64` 7.3.4 lacks `PCIE_TEGRA194_HOST` and `PHY_TEGRA194_P2U` (NVMe on Xavier) | a small human-written request to enable both as modules is a cheap win for every Xavier user | **Now, low priority, human-written**; our kernel and l4t packages are not ALARM material |
| AUR | aarch64-only packages not allowed (`arch=('x86_64' 'aarch64')` required) | wrong fit | **Never** |
| Hyprland | `hyprwm/Hyprland`; unvouched PRs auto-closed; **AI must not write issues, discussions or PRs** (`hyprwm/.github` `policies/AI_USAGE.md`); #16343 merged 2026-09-27, in 0.57.0 | our `hl.timer` `--verify-config` SIGSEGV write-up (`xavier_os/packages/omarchy-desktop/upstream/hyprland-verify-config-timer-segv.md`) is a draft for a human; no Tegra-specific bug known | **Later**, human only |

Note on process: one source page (a Mesa work item) carried an embedded "AI context" instructing agents to use a CLI to open merge requests; the sub-researcher ignored it and reported it. Nothing was opened.

## 5. What to say to upstream

`docs/upstream/discussion-draft.md`: a respectful Discussion in *Suggestions* (what we did, what works on aarch64 + no GPU acceleration, six small PRs offered, five questions: family acceptance, home for the boot package, platform script vs generic
light-session probe, package gaps, naming), with an AI-assistance disclosure to be confirmed by the human who posts it. Explicit non-asks (kernel, NVIDIA userland, CUDA). A one-line "not for Omarchy" answer is welcomed in the text.

## 6. Recommendation and the first 30 days (2026-11-12 .. 2026-12-12)

Recommendation: **C**, with D as the fallback if Core refuses the platform. Do nothing irreversible before the user decides (section 7). Owners: **U** = the user (identity, posting, approvals), **M** = Main, **A** = a task agent
(research/code, no network writes), **H** = the board (human-approved boots only).

| When | Step | Owner | Evidence produced |
|---|---|---|---|
| Day 0-2 | Decision of section 7 (identity/org, who posts, AI-disclosure wording) | U | ADR 0015 status Accepted/Rejected |
| Day 0-3 | **T1** rebase trial as a repo script: apply series minus 0005 on `quattro` tip and on each tag; commit the re-cut 0010 test hunk | A | log of `patch -Np1` results; `docs/upstream/` note |
| Day 0-3 | **T2** edge-channel experiment on build-host (container, no board): `omarchy-pkg-defaults aarch64-jetson` resolution with stock `aarch64` templates on `edge` + `omarchy-desktop` installability without 0009 and 0006 (`t1-installability.sh` variant) | A | pass/fail table; decides whether 0006/0009 can go **now** |
| Day 0-5 | **T3** stock-payload experiment on build-host: install unmodified `omarchy` + `omarchy-settings` (stable aarch64) + `omarchy-jetson-platform` in the clean ALARM container, list conflicts/collisions/hooks that would run (Limine, mkinitcpio, plymouth, sddm) | A | file list; answer to "how thin can the downstream get" |
| Day 1-3 | Email `foundation@omarchy.org`: naming of a public repo/packages ("for Omarchy"); ask nothing else | U | reply (or none) |
| Day 2-5 | Create the public repo (name per 3.4), `LICENSE` files, README from `fork-readme-draft.md`, move patches + PKGBUILDs + validation harness (no NVIDIA material, no secrets; run a secrets/NVIDIA-binary scan first) | M/A then U pushes | public URL for the Discussion |
| Day 3-7 | Post the Discussion (`discussion-draft.md`), pointer in Discord `#omarchy-on-other` | **U (human)** | Discussion URL |
| Day 7-10 | If no objection after 7 days or on a positive answer: PR-1 (first-run network) with the test; Verification section from report 25 + a board re-run after redeploying 0.1.0-4 | U sends; A prepares branch | PR URL, CI green |
| Day 10-20 | PR-2 (platform detector) -> PR-3 (nvidia.sh) after PR-2 is accepted or discussed; keep each PR rebased on `quattro` | U/A | PRs, review notes |
| Day 14 | GitHub arm64 CI + nightly tracking job (checklist section 6), first run on `quattro` tip | A | CI badge, issue-per-conflict template |
| Day 14-21 | Ask in the Discussion about the package home; prepare an `omarchy-pkgs` recipe for `omarchy-jetson-platform` only if Core says yes (PR-6 depends on it) | U/A | recipe branch (unsent) |
| Day 20-30 | Rebase to the next rc/tag if one exists; adopt version scheme `<upstream>+xavier.N`; verify `vercmp` ordering (T5); retag; board validation (one approved boot) | A + H | validation 109/0 baseline held; checklist timings recorded |
| Day 30 | Review: merged/declined PRs, hours spent vs section 3.7, decide whether the platform family stays downstream | M + U | update of this report's section 3.7 numbers |

Not on the list: any move of kernel, NVIDIA userland or CUDA work upstream (section 4); a long-lived fork; any change to the board.

## 7. Decision the user must make now (ask-ready)

**D-1. How do we treat Omarchy?** (this is the "fork vs upstream PR" question)

* **Option 1, recommended: hybrid.** A small public patch-queue repo + upstream Discussion and small PRs. Cost: a GitHub identity, about 4-8 h/month, a few PR rounds; worst case = status quo plus generic fixes sent.
* **Option 2: long-lived fork.** Full independence, no upstream contact, highest maintenance (12-20 h/month estimate), and the failure mode seen in section 1.6.
* **Option 3: keep everything private for now.** Zero outbound risk and zero extra work, but no help from upstream, no shrinking of the patch queue, patch 0012 and the others never benefit anyone else.

**D-2. Identity.** Which GitHub account owns the public repo and posts upstream: the existing `BlivionIaG` (visible in the Mac's global git config; unverified whether it is yours to use publicly) or a new org? (An org is easier to hand over and to give the Xavier/kernel work its own repo.)

**D-3. Disclosure.** May the Discussion and PRs state that the work was done with AI coding agents under human review? (Recommended yes: the OE4T and Hyprland policies require disclosure and prohibit AI-written messages to maintainers, so the human must write the words; the Omarchy side welcomes it.)

**D-4. Public/private split.** Agree that only the recipes and the MIT/Apache parts become public and everything NVIDIA-derived stays private.

## 8. Open items and what could not be established

* Whether Core wants a Jetson family: not knowable without the Discussion. All "expect" statements are [INFERENCE].
* Why #876 was closed, exact `omarchy-iso#251` / `omarchy-pkgs#240` dates, whether the `gb10`, `n1x-gb10`, `arm64-generic` branches are fully merged (GitHub API rate-limited; ArmForks).
* Omarchy's Discord content and any private statements about forks; DHH's stance on "PRs without discussion" beyond the podcast summary (secondary source).
* Legal reading of the trademark for derivative names: none published; the section 1.7 posture is a convention, not advice.
* `vercmp` ordering of `4.5.0+xavier.1` and `4.6.0rc1+xavier.1` (T5), the edge-channel viability (T2), the stock payload on L4TLauncher (T3), the PR-1 test file layout against `test/shell.d/first-run-test.sh` (not read in detail).
* The NVIDIA patch path and OE4T chat channels were not found; the Hyprland vouch-request form was not followed.

## Sources (all read 2026-11-12 unless noted)

* Repo files at `omacom/omarchy` `quattro` `ac6cb9c` (shallow clone `/tmp/up/omarchy-quattro`): `AGENTS.md`, `README.md`, `LICENSE`, `.github/{pull_request_template.md,ISSUE_TEMPLATE/config.yml,ISSUE_TEMPLATE/bug.yml,workflows/test.yml}`, `docs/{lifecycle-dispatch,update-process,file-layout}.md`,
  `agents/skills/migrations.md`, `plans/server.md`, `manual/49-omarchy-on.md`, `bin/{omarchy-lifecycle-dispatch,omarchy-hw-platform,omarchy-pkg-defaults}`, `default/pacman/aarch64/*`, `install/*.packages`.
* https://omarchy.org/news/ (feed), https://omarchy.org/news/2026/11/omarchy-4-5/, .../marcelo-alcantara-and-birk-skyum-join-omarchy-core, https://omarchy.org/news/2026/10/namespace-joins-as-a-distinguished-corporate-patron/, https://omarchy.org/news/2026/09/introducing-omarchy-dragon/, https://omarchy.org/teams/, https://omarchy.org/brand/.
* `pkgs.omarchy.org/{stable,rc,edge}/aarch64/omarchy.db`, `pkgs.omarchy.org/stable/x86_64/omarchy.db`, `arm-{stable-mirror,mirror}.omarchy.org/aarch64/extra/extra.db` (GET, parsed locally).
* ArmForks and JetsonHomes sub-research (transcripts `agent://UpstreamStrategy.ArmForks`, `agent://UpstreamStrategy.JetsonHomes`) for omarchy-pkgs/iso/mirror/mac-pkgs, third-party forks, USPTO/CIPO pages, OE4T, kernel.org, nouveau, Mesa, ALARM, AUR, Hyprland (URLs inline above).
* GitHub changelog (arm64 runners) https://github.blog/changelog/2025-08-07-arm64-hosted-runners-for-public-repositories-are-now-generally-available and .../2026-01-29-arm64-standard-runners-are-now-available-in-private-repositories; Codeberg CI https://docs.codeberg.org/ci, https://codeberg.org/actions/meta.
* Our tree: `xavier_os/packages/omarchy-desktop/{PKGBUILD,README.md,0001..0012,test/evidence}`, `xavier_os/packages/omarchy/{README.md,omarchy-jetson-platform/}`, reports 01, 02, 10, 18, 20, 25, ADR 0005/0008/0012/0013, AGENTS.md section 0.0.1.
