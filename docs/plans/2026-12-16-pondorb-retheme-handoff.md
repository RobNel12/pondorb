# Handoff: the pondorb wizard retheme and upstream sync

This fork of [kunchenguid/firstmate](https://github.com/kunchenguid/firstmate) retells the orchestration distro as a wizard's tower.
The owner wants every user-facing word to be wizard-flavored. Tracking upstream is no longer a goal: any file may be edited directly.
Correction, 2026-12-24: the owner now wants pondorb kept up to date with upstream through manual syncs; files may still be edited directly.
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
- Both scripts are optional manual tools. `.github/workflows/upstream-sync.yml` runs the sync only on manual dispatch.

## No upstream invariant

`main` no longer has to equal the flavored upstream snapshot plus an overlay. Edit any file directly; a change to an upstream-derived file does not need a flavor-script rule.
A future sync will conflict wherever files have diverged; resolve those conflicts in pondorb's favor.
When syncing, extend the flavor script's protections for any new external token, and review the guarded singular-crew rule (`CREW_ONE`) and the exact `LITERAL_PHRASES` worker strings against upstream's new text.

## Testing

Run tests in a clean environment: the owner's terminal exports `HC_*`, `PI_*`, `CLAUDECODE`, and `OMPCODE`, which make backend autodetection tests fail.
Use `/usr/bin/env -i HOME="$HOME" USER="$USER" PATH="$PATH" LANG=C.UTF-8 TERM=xterm-256color /usr/bin/bash tests/<name>.test.sh` from a Linux-filesystem clone.
