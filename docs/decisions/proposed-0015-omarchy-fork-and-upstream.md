# ADR 0015 (proposed number) - Omarchy: a thin downstream patch queue plus small upstream PRs, not a long-lived fork

- Status: **Proposed** (2026-11-12). Not accepted: needs the user's answers D-1..D-4 below. Main will assign the final number and may rename this file.
- Date: 2026-11-12. Author: UpstreamStrategy (research and drafts only; nothing was sent to any third party).
- Parents: ADR 0005 (Omarchy-style OS on the L4T kernel; "D7 Omarchy upstream PR vs fork" left open in `docs/projects/omarchy-xavier.md`), ADR 0008 (mainline 6.18 + OOT nvgpu), ADR 0012 (reproducible pipeline, pinned inputs), ADR 0013 (one boot per approval; board is not a CI machine).
  `AGENTS.md`: no secrets, no outbound side effects without approval, atomic commits.
- Evidence: `docs/research/omarchy-port/29-upstream-strategy.md` (all facts and sources), `docs/upstream/patch-split-plan.md`, `docs/upstream/discussion-draft.md`, `docs/upstream/rebase-per-release-checklist.md`, `docs/upstream/fork-readme-draft.md`,
  `xavier_os/packages/omarchy-desktop/` (12 patches, PKGBUILD, validation), `xavier_os/packages/omarchy/omarchy-jetson-platform/`.

## Context

We run the Omarchy 4.5.0 desktop on a Jetson AGX Xavier (aarch64, mainline 6.18.63, Hyprland 0.57.2 on llvmpipe) through a patch series of 12 patches applied to the pinned upstream commit `ac2690cd` by the `omarchy-desktop` PKGBUILD, plus a boot package `omarchy-jetson-platform`.
The open question since the charter (milestone M5, decision D7) is whether to maintain a fork or to send the work upstream. Measured facts (report 29, 2026-11-12):

1. Upstream is fast and ARM-friendly: `quattro` gained 501 commits in 8 days after `v4.5.0`; it already has `aarch64`, `aarch64-apple`, `aarch64-qualcomm`, `aarch64-n1x`, `aarch64-gb10`, and ARM packages are built natively in CI. Platform work landed from outside contributors in 0-32 days when split into small PRs (GB10: #14895 and others, N1x #14820, Snapdragon #8672); a large stale fork (#1897) was closed after ten months.
2. Upstream's design prescribes the shape: a new platform is `aarch64-<family>` "only once it needs code of its own", boot chains behind `omarchy-lifecycle-dispatch` implemented by a separate platform package, and "the default is to get it fixed upstream ... platform-only replacements are a last resort" (`AGENTS.md`). Registration is code in the dispatcher: a downstream package cannot register itself.
3. Our series applies to the `quattro` tip with one rejected test hunk; patch 0005 is already upstream (#17035); patches 0006 and 0009 exist only because stable carries Hyprland 0.56.2 and `edge` already has 0.57.2, `aquamarine` 0.16.0, a titlebars build for 0.57.2 and an aarch64 `vi`.
4. No Jetson/NVIDIA platform team exists upstream, their CI boots x86/ARM VMs (a Xavier cannot join), "Omarchy" is a registered mark (USPTO Reg. 8250209, Class 9, owner Omacom Foundation) with no published fork-naming policy, and Hyprland, OE4T, the kernel and Mesa all require human-written messages and AI-use disclosure.
5. The NVIDIA userland, CUDA and kernel packages are not redistributable; only the recipes and our own MIT/Apache files can be public.

## Options

| | Option | Maintenance (h/month) | Fit with upstream rules | Worst case | Verdict |
|---|---|---|---|---|---|
| A | Long-lived fork (mirror + `xavier` branch, public) | 12-20 [INFERENCE] | poor | the Omarchy 3 -> 4 failure pattern; trademark takedown of a distro named like Omarchy | not chosen (score 42/80) |
| B | Upstream-first only; no public downstream | 2-4 if merged; unbounded if refused | best | Core refuses a Jetson family: nothing to fall back on but the private series | not chosen (54/80) |
| **C** | **Hybrid: public thin patch queue + PKGBUILDs + CI; small PRs upstream, generic first** | **4-8** | **good** | **Core refuses the platform: becomes D plus the generic PRs that were accepted** | **proposed (69/80)** |
| D | Status quo: private series, no contact | 4-8 | n/a | no leverage, no help, patches never shrink | fallback (56/80) |

## Decision (proposed)

1. **No long-lived fork.** The downstream is a **patch queue** (`format-patch` files applied in the PKGBUILD's `prepare()`, as today) plus the two PKGBUILDs, the validation harness and a tracking CI, in a small **public repository** (name and owner per D-2; suggested `omarchy-xavier-layer`, with a non-affiliation line, no logo or wordmark, no image or ISO named Omarchy; mail `foundation@omarchy.org` before the repository or the packages carry the name publicly).
2. **Send upstream, in this order, each PR a no-op on x86 and other platforms, one problem per PR:** (PR-0) a Discussion in *Suggestions* written and posted by a human; PR-1 first-run network check without NetworkManager (generic); PR-2 `aarch64-jetson` detector; PR-3 skip the NVIDIA PCI driver step on a Jetson; PR-4 light session defaults (or the generic probe extension, if Core prefers); PR-5 session client GL environment; PR-6 dispatcher registration once Core names a home for `omarchy-jetson-boot`. PR-2..PR-6 are sent only after the Discussion shows a Jetson family is welcome. Details: `docs/upstream/patch-split-plan.md`.
3. **Delete patches as they become obsolete**: 0005 now (merged), 0006 and 0009 when stable carries `hyprland >= 0.57` (or when the edge-channel experiment T2 passes), 0002-0004 from the desktop series now (not needed by the desktop; upstream `plans/server.md` is Revision 1 of their own design), each of 0001/0007/0010/0011/0012 on merge.
4. **Versioning**: `pkgver=<upstream tag>+xavier.<N>` (e.g. `4.5.0+xavier.1`), `provides` the upstream versions; git tag `v<upstream>+xavier.<N>`; the previous queue is kept as `series/<upstream-tag>`.
5. **Tracking**: rebase on tags and rc tags (`docs/upstream/rebase-per-release-checklist.md`); a scheduled job on GitHub's native `ubuntu-24.04-arm` runner (public repository, free) applies the queue to every new upstream tag and nightly to `quattro`, runs the upstream tests for the touched areas and the package build in a clean container, and opens an issue **in our repository** on any reject. It never writes to Omarchy. Real-board validation stays manual, one approved boot at a time (ADR 0013). No CI runner on the Xavier.
6. **Distribution**: public part (`omarchy-desktop`, `omarchy-jetson-platform`) as a signed pacman repository on GitHub Releases (the `[asahi-alarm]` pattern), `SigLevel = Required DatabaseOptional`, its own signing key; NVIDIA-derived packages (l4t, cuda, kernels) stay private on build-host; the recipes may be public, the built binaries not.
7. **Elsewhere**: OE4T (Discussion, human-written, with the required `AI-Generated:` trailer) later when the OOT patch series is stable; an ALARM forum request to enable `PCIE_TEGRA194_HOST` and `PHY_TEGRA194_P2U` in `linux-aarch64` (human-written); nothing to Mesa/nouveau, NVIDIA, AUR; Hyprland only by a human and only for a reproduced bug.
8. **Experiments before the first PR** (build-host containers, no board): T1 rebase trial script, T2 edge channel without 0006/0009, T3 stock `omarchy` + `omarchy-settings` + `omarchy-jetson-platform` on a clean ALARM container (decides how thin the downstream can be), T5 `vercmp` ordering of the version scheme.

## Questions the user must answer (gates for Accepted)

- **D-1** Hybrid (recommended), long-lived fork, or keep everything private for now?
- **D-2** Which GitHub account or new org owns the public repository and posts upstream? (The Mac has a global git identity `BlivionIaG` and a `gh` configuration; not verified as the intended public identity.)
- **D-3** May the Discussion and PRs disclose AI-agent assistance under human review? (Recommended yes; a human must write every message to maintainers.)
- **D-4** Only recipes and MIT/Apache material become public; everything NVIDIA-derived stays private?

## Consequences

- Positive: the maintenance cost is bounded by what upstream refuses; the queue shrinks as PRs merge; reviewers get the same evidence we use (validation ids, sweep); a patch queue is the structure that survived upstream's architecture changes.
- Negative: a public repository needs a GitHub identity, a signing key, license review and a naming conversation before it exists; PR shepherding costs about 2-4 h per PR for the first weeks [INFERENCE]; Core may refuse the platform, in which case 0001/0007/0010/0011 stay carried.
- Risks and mitigations: trademark (no image/ISO named Omarchy, disclaimer, mail the foundation); AI-policy violations upstream (humans write and post; disclosure everywhere); leaking NVIDIA material into the public repo (a scan before the first push, recipes only); the dispatcher's required-operation set growing (watch `docs/lifecycle-dispatch.md` diffs in the checklist); the stock `omarchy-settings` payload unsafe on L4TLauncher (T3 will measure; until then the PKGBUILD keeps replacing the pair).
- Reversible: yes. Nothing here changes the board, the boot chain or any private asset; D (status quo) is one `git rm -r` of the public repository away.

## Revisit

At day 30 (2026-12-12) with the actual hours per rebase and the fate of PR-1..PR-3; at each upstream minor release; if Core states a Jetson family is out of scope (then drop PR-2..PR-6 and stay a downstream layer sending only generic PRs).
