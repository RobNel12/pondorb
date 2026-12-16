# Handoff: the pondorb wizard retheme and upstream sync

This fork of [kunchenguid/firstmate](https://github.com/kunchenguid/firstmate) retells the orchestration distro as a wizard's tower.
The owner wants every user-facing word to be wizard-flavored, and wants the fork to stay current with upstream without losing that flavor.
This note is for the next agent picking the work up.

## Vocabulary

| Upstream | pondorb |
| --- | --- |
| captain (the user) | wizard |
| first mate, firstmate (the agent, the distro) | familiar, pondorb |
| crewmate, worker (markdown prose only) | homunculus, homunculi |
| secondmate, second mate, bare "mate" in prose | apprentice |
| crew | coven |
| fleet | tower |
| `/ahoy`, `/bearings`, `/stow`, `/updatefirstmate` | `/hark`, `/scry`, `/inscribe`, `/updatepondorb` |
| ⛵ ⚓ status glyphs, Calm sail `◿│◣` | 🔮 📜, wizard's hat `◢✦◣` |

Task kinds `ship` and `scout`, the `fm-` script prefix ("familiar"), and `FM_*` variables are deliberately unchanged.

## How the flavor is produced

- `bin/fm-pondorb-flavor.py` is the single owner of the mechanical retheme: ordered literal pairs and a few regex rules applied to every tracked file's content and path, plus markdown-only rules for worker, mate, and link anchors.
- Values owned by other programs are protected inside that script, never renamed: tasks-axi's `captain` hold kind, `--approved-by captain` and `secondmate:<id>` work homes; the Pi native-adapter channel and MCP name; the process-event-adapter/1 package protocol; and markers shared with firstmate installs.
  Renaming any of these breaks a real integration while every in-repo test still agrees with itself, so extend the protections whenever a new external token appears.
- `bin/fm-upstream-sync.sh` fetches upstream, flavors a pristine copy, records it on the `upstream-flavored` branch (parents: the previous snapshot and the upstream commit), and merges that branch into the current branch.
- `.github/workflows/upstream-sync.yml` runs the sync daily and opens a pull request from `sync/upstream`.
  It runs only after the owner enables Actions on the fork and allows GitHub Actions to create pull requests in the repository settings.

## The invariant

`main` equals the flavored upstream snapshot plus a small hand-written overlay: `README.md`, `AGENTS.md` persona lines, `GROK_BOT.md`, `VISION.md`, `docs/calm.md`, `docs/scripts.md` rows, the Calm sprite comment, `assets/banner.svg` (replacing `banner.png`), the two sync scripts, the workflow, and this note with its `docs/documentation-audiences.json` entry.
Check it by flavoring the upstream commit `upstream-flavored^2` in a scratch worktree and diffing that tree against `main`; only overlay files may differ.

When you change the flavor script, apply the same change to `main` in the same commit: flavor that upstream commit with the old and the new script, then `git apply --3way --index` the difference onto `main`.
Overlay files conflict there by design; keep the overlay wording.
Skipping this makes the next sync deliver the change as an upstream edit.

## Verification state

- Run tests in a clean environment: the owner's terminal exports `HC_*`, `PI_*`, `CLAUDECODE`, and `OMPCODE`, which make backend autodetection tests fail.
  Use `env -i HOME="$HOME" USER="$USER" PATH="$PATH" LANG=C.UTF-8 TERM=xterm-256color bash tests/<name>.test.sh` from a Linux-filesystem clone; `/mnt/d` is slow.
- A full-suite run against the first retheme commit, under the contaminated environment, surfaced the tasks-axi coupling, which the protections now fix.
  A clean full-suite run has not completed; compare any failure against upstream commit `cbac7892` before treating it as a retheme regression.
- `bin/fm-test-run.sh --check-coverage`, `bin/fm-doc-audience-check.sh`, ShellCheck on `bin/fm-upstream-sync.sh`, and actionlint on the new workflow pass.

## Open items

- Run the complete suite clean, ideally on GitHub Actions once the owner enables them, and fix real regressions through flavor-script rules.
- Upstream sometimes uses singular "a crew" for one crewmate; it currently reads "a coven".
  A guarded rule such as `(a|each|every|any|this|that|one) crew` to homunculus was proposed but not applied.
- User-visible strings in `bin/*.sh` still say "worker", because the worker mapping is markdown-only; fix them with exact literal pairs if wanted.
- The Pi Calm spaceship variant and its saucer art are unchanged.
- The flavor script warns about one identifier collision (`second_mate`, a test-local variable); it is harmless.
