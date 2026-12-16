# Handoff: the pondorb wizard retheme and upstream sync

This fork of [kunchenguid/firstmate](https://github.com/kunchenguid/firstmate) retells the orchestration distro as a wizard's tower.
The owner wants every user-facing word to be wizard-flavored, and wants the fork to stay current with upstream without losing that flavor.
This note is for the next agent picking the work up.

## Vocabulary

| Upstream | pondorb |
| --- | --- |
| captain (the user) | wizard |
| first mate, firstmate (the agent, the distro) | familiar, pondorb |
| crewmate, worker (markdown prose) | homunculus, homunculi |
| worker in operator-facing script strings (listed literally) | homunculus, homunculi |
| secondmate, second mate, bare "mate" in prose | apprentice |
| crew (the group, compounds such as "crew state", CLI verbs) | coven |
| "a crew", "the crew is", "a stopped crew" (one crewmate) | homunculus |
| fleet | tower |
| `/ahoy`, `/bearings`, `/stow`, `/updatefirstmate` | `/hark`, `/scry`, `/inscribe`, `/updatepondorb` |
| scry board Underway, Charted Next, At Anchor, "the full chart" | Afoot, Foreseen Next, Slumbering, "the full scroll" |
| under way, voice summary key `workers_on_deck` | afoot, `homunculi_astir` |
| "Aye" in public-voice examples | "As you will", "Hark", "So it is woven" |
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
  Use `/usr/bin/env -i HOME="$HOME" USER="$USER" PATH="$PATH" LANG=C.UTF-8 TERM=xterm-256color /usr/bin/bash tests/<name>.test.sh` from a Linux-filesystem clone; `/mnt/d` is slow.
  Spell out `/usr/bin/env` and `/usr/bin/bash` inside an agent shell, whose builtin `env` and emulated `bash` hand out fake process ids that break `tests/lib.sh`.
- Upstream CI is green at the synced upstream commit, so every fork-only CI failure is a retheme regression until shown otherwise; compare against a pristine upstream worktree before blaming a rule.
- The retheme regressions from the first fork CI run are fixed by flavor rules: tasks-axi hold-kind values in help stubs, wrapped hold calls, and the watcher's due-hold awk; terminal-box fixture rows that must keep their border column; the Claude session title in composer fixtures; the AGENTS.md role-line test; sorted test-path runs; sha256 pins of rewritten files; hex spellings of renamed text; and the lane-capacity comparison against a pre-retheme revision.
  Each fixed test passed locally in a clean environment.
- After the vocabulary sweep, most affected tests passed locally; `fm-session-start`, `fm-codex-stop-park`, `fm-apprentice-restart`, `fm-control-relaunch`, `fm-pr-check-security`, `fm-public-followup`, and `fm-watch-triage-busy` failed or timed out under heavy local parallel load and were not rerun alone, so read the next CI run before trusting or blaming them.
  In the agent sandbox, Node's refusal to load `.ts` Pi extension libraries and `fm-session-lock-ancestry` fail the same way on pristine upstream, so they are environment failures there; `fm-turnend-guard`, `fm-watch-doorbell`, and `fm-watch-beacon-progress` failed both before and after the sweep but were not compared against pristine upstream.
- `bin/fm-test-run.sh --check-coverage`, `bin/fm-doc-audience-check.sh`, ShellCheck on `bin/fm-upstream-sync.sh`, and actionlint on the new workflow pass.

## Open items

- Confirm the CI run on the push after this sweep is green, and fix any remaining regression through a flavor-script rule; the macOS job has repeatedly waited for a runner and been cancelled, which is GitHub capacity, not a code failure.
- Singular crew is a guarded rule (`CREW_ONE`): a singular determiner, optionally followed by listed adjectives, and no following compound noun.
  When upstream adds a new compound ("crew <noun>") or adjective, extend the lists, and review the rule's matches after every sync.
- Operator-facing "worker" strings in scripts are mapped by exact phrases in `LITERAL_PHRASES`, so new upstream messages stay "worker" until a phrase is added.
  Other workers (the remote job worker, lint, test-runner, deferred-check, and voice threads), the `You are a homunculus: an autonomous worker agent` gloss, `worker-dead` progress reasons, and the live lab's `--worker` role are deliberately unchanged.
- The Pi Calm spaceship variant, its saucer art, and the Claude Calm plugin's "sailboat working animation" description are unchanged.
- Technical uses of anchor (regex, cursor, lock anchors), `lookout.beat` (an external schema), and `wizard-on-deck-line` smoke-test tokens stay as they are.
- The scry board template has since been restyled by hand with its own arcane palette, so its colour names no longer track upstream.
- The flavor script warns about one identifier collision (`second_mate`, a test-local variable); it is harmless.
