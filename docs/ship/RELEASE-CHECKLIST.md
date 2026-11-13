# Release checklist: handing a private export to a friend

For the day the maintainer decides to give one person a copy. Nothing here publishes anything: the maintainer builds the tarball on his own machine and sends it himself
(ADR 0017: no public location yet). **Never send a clone of the repository, only the export**: the git history and the maintainer's own notes carry his identity
(`xavier_os/ship/scrub/scrub_check.sh --history` is expected to report findings; that is why).

## 1. Decisions that must be answered first

Open `docs/ship/OPEN-QUESTIONS.md`. Before a copy leaves the maintainer's machines, items 1 and 3 (copyright owner, author line) must be answered and written into `LICENSE`,
`xavier_os/packages/omarchy/omarchy-jetson-platform/LICENSE` and the two author fields; item 2 (project URL) and item 4 (kernel banner strings) are optional. Read
`docs/ship/LICENSES.md` once more: the NVIDIA files are fetch-only and are not in the tarball. Changing the package `LICENSE` also changes the `LICENSE` entry in that package's PKGBUILD
`sha256sums` and the package hash in `xavier_os/lock/artifacts.lock` (OPEN-QUESTIONS item 6): update both, or `makepkg` fails its checksum check.

## 2. Build the export

```
git status --short                      # the export stages HEAD: commit what you want in it
xavier_os/ship/xavier-os export --out /tmp/xos-release
```

- It must end with `scrub: ... passed` and print a tarball path and a sha256. If it refuses, it names the findings (masked); fix them **in the source**, commit, run again.
  Never add a real value to `xavier_os/ship/scrub/allowlist.txt`.
- Run it twice (different `--out`): the two `.tar.gz.sha256` files must be identical.
- Check the tarball: `tar tzf xos-release/xavier-os-*.tar.gz | grep -E '(^|/)\.git(/|$)|docs/research|docs/status|\.pem$|\.key$'` prints nothing, and `AGENTS.md` inside
  is the public one (`cmp` with `xavier_os/ship/export/AGENTS-public.md`).
- Look at the excluded-paths list next to the tarball once: it is for you only, never send it.
- `xavier_os/ship/scrub/scrub_check.sh <unpacked tree>` on a fresh unpack must say `PASS`.
- Run the offline tests once on the same commit: `make -C xavier_os ship-test validate-test`.

## 3. Send it

- Send the `.tar.gz` and **the sha256 separately** (another channel or message); the friend verifies with `sha256sum -c`. Do not sign anything with your own keys here.
- Keep the sha256 and the commit id (printed by `export`, also in the tarball's `MANIFEST`) in your notes, so you know which version he has.

## 4. What to tell the friend (read this part aloud)

1. **Tested on one board only.** Everything was run on the maintainer's single AGX Xavier 32 GB devkit (plus stubs and fixtures). Anything on a second board is `[UNTESTED]`;
   `docs/ship/SUPPORT-MATRIX.md` says what is claimed.
2. **Start read-only.** `xavier_os/ship/xavier-os doctor`, then `--dry-run` of every command. Nothing writes to the board without `--yes`.
3. **Your own config and your own keys.** `xavier-os init` writes `~/.config/xavier-os/config` (outside the tree, mode 600). He builds **his own kernel with his own module
   signing key** (`xavier-os build --target kernel --kernel build`); no kernel binary is shipped. The key is generated on his machine and must never be sent back.
4. **NVIDIA files come from NVIDIA.** `xavier-os fetch` asks him to accept NVIDIA's licence himself.
5. **A serial console is the only recovery from a boot hang.** He needs a USB serial adapter or the board's micro-USB console (ttyTCU0) and a terminal program on another machine
   *before* he flashes or changes the boot entry: `docs/ship/SAFETY.md` section 4. Without it a bad boot entry cannot be repaired from outside (the board then needs a flash again).
6. **Do not use RESET as a recovery tool; do not power-cycle in a loop.** Each failed start is counted by the boot chain. Recovery mode is: power off, hold RECOVERY,
   press and release POWER, release RECOVERY.
7. **Keep the rescue key.** The Arch USB key written by `xavier-os image` is his way back (boot entry `1`); keep it, do not reuse the stick for anything else until the NVMe system
   has booted from the NVMe on its own several times, and keep the pre-migration backup.
8. **Capture your baseline.** After the first good boot: `xavier-os validate --capture-baseline`, then `xavier-os validate`. The identity checks compare against **his** board;
   without the captured files they report SKIP. The captured files live in `~/.config/xavier-os/baselines/` and stay on his machine.
9. **Where to report problems:** there is no public place yet (`<REPORT-DESTINATION: not decided>`); he sends the serial log and `dmesg` to the maintainer directly.

## 5. After sending

Note the date, the recipient, the commit and the tarball sha256 in your private notes (not in this repository). A second friend gets a new export of the then-current `HEAD`,
with this checklist run again.

## 6. Additional gates before any public release

Public release is a separate owner decision; this checklist does not authorize publishing, pushing, forking, or contacting upstream. The private-first policy remains in force until explicitly changed.

- **Repository and history:** never make the current private repository public or push its history as-is. The history contains private board information and a credential. Prefer a fresh repository created from a reviewed export, without `.git`; otherwise a separately approved history rewrite and review of every ref, tag, release asset and CI log is required. Rotate any still-valid exposed credential; history rewriting cannot revoke copies.
- **Privacy and security:** repeat the scrub on the exact release commit and unpacked artifact, including exact-value checks for known sensitive material without printing it. Review exclusions, symlinks, binaries, images and logs manually; automated scanning is not proof of absence. Keep signing keys, board baselines, backups and private evidence out of release and CI artifacts.
- **Licences and provenance:** audit each included file and patch, retain required upstream copyright and licence notices, record sources and versions, and resolve every UNKNOWN in `LICENSES.md`. Apache-2.0 is not generally compatible with GPL-2.0-only for a combined derivative: verify licensing per file and contribution, not merely by keeping patches in separate files. Obtain legal advice where needed. Keep NVIDIA components fetch-only under the current project policy; do not publish prebuilt images, firmware, repackaged libraries or kernel artifacts until their redistribution terms and complete corresponding-source obligations have been reviewed.
- **Name and attribution:** choose a project name and URL, check NVIDIA and Omarchy trademarks and non-affiliation wording, and resolve the copyright owner and author placeholders. Do not imply upstream endorsement.
- **Supply chain:** pin and independently rebuild dependencies and packages, including the GPU-session build dependencies currently obtained from a live builder. Publish an inventory of shipped components and source pins, hashes and reproducibility limitations. Decide release-signing key custody, rotation and revocation; do not publish private keys.
- **Security and support:** review installer privilege boundaries, recovery paths, firewall defaults and the Chromium GPU sandbox helper and its driver/ioctl exposure. Document supported hardware, experimental features, known failures and recovery prerequisites. Provide a private vulnerability-reporting channel, maintenance and update policy, and a way to report issues without exposing serial logs or credentials publicly.
- **Release evidence:** complete the stability and recovery gates, verify on at least one independent supported board, run installation and rollback from a clean environment, and test the exact exported artifact. Document untested SKUs and capabilities instead of implying broad support. Keep the final release commit, test results, checksums, approvals and distribution plan together.
