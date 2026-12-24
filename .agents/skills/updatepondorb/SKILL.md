---
name: updatepondorb
description: >-
  Self-update a running pondorb and its apprentices to the latest from origin, or from a configured self-update source.
  Use when the wizard invokes /updatepondorb (e.g. "/updatepondorb", "update pondorb", "pull the latest pondorb").
user-invocable: true
metadata:
  internal: true
---

# updatepondorb

Self-update pondorb in place.
Pondorb is its own repo, behind the same no-mistakes gate as any project, so new tracked material (`AGENTS.md`, `bin/`, `.agents/skills/`, and public `skills/`) reaches `main` and then sits there until each running pondorb pulls it.
Only `AGENTS.md`, `bin/`, and `.agents/skills/` are a running pondorb instruction surface; public `skills/` is installer-facing and is not loaded by pondorb.
This skill performs that pull for the running main pondorb and every apprentice, without disturbing any in-flight work.
Updating is consumption, not publication: it only pulls from upstream, so every home runs it regardless of role, and the pondorb-repository publication boundary (`pondorb-self-repo`) never applies to it.

Pulling the files is only half of it.
A running agent holds `AGENTS.md` and every skill it has already loaded frozen from the moment it launched, and no verified harness offers a reload, so new bytes on disk change nothing for it until it starts a fresh conversation.
A re-read cannot substitute: it appends a second copy of the apprentice's own job description with no defined precedence, and it cannot reach a skill that is already loaded.
Replacing the agent is also the only thing that re-resolves the launch-time wiring - turn-end hooks, harness flags, per-harness feature switches - which the apprentice froze when it started and which nothing on disk describes.

That is why **every live apprentice is restarted after a successful update, including one that was already on the target commit.**
Launch-time wiring is not derivable from a file diff, so an unchanged tracked surface is not evidence the running agent is already on the current behavior.
The only live apprentices that do not restart are the ones whose home the update pass had to skip, and the ones whose runtime cannot prove a restart; the updater keeps both cases honest and neither is reported as a reload.

**One-time rollout note:** the update that carries this change is still executed by the previous release, which restarts only the apprentices whose `AGENTS.md` or `.agents/skills/` moved on that pass. After it completes, run `bin/fm-apprentice-restart.sh <fm-id>...` once with every live apprentice ID, not only the ones that release named; later updates follow the normal flow below.

The source is `origin` unless this home has `config/self-update-source`, which names one remote branch for the primary to follow instead, with local apprentices following the primary's resulting commit; [`docs/configuration.md`](../../../docs/configuration.md#self-update-source-configself-update-source) owns that contract, including its remote-apprentice limit.
The primary update is fast-forward only, while each apprentice uses the same guarded convergence path plus one narrow recovery for squash-merged local history.
For a remote route, it updates the configured Pondorb code root on that host from its own origin, then guardedly fast-forwards the persistent home to that code-root commit.
It never forces, never creates a merge commit, and never stashes.
A clean apprentice divergence advances with `reset --keep` only when a three-way tree proof shows its complete local result is already present at the target, which recognizes squash-merged contributions without discarding unique content.
Every other dirty, diverged, offline, or wrong-branch target is skipped and reported, and a genuine divergence leaves a durable `state/.apprentice-update-reconcile/<id>.pending` record that future bootstrap and update passes surface until convergence clears it.
A tracked-files fast-forward leaves the gitignored operational dirs (data/, state/, config/, projects/, .no-mistakes/) untouched, so an apprentice's in-flight work is never disrupted.
This touches only the pondorb repo and its own worktrees, never anything under `projects/`.

## What it does

1. **Run the updater:**
   ```sh
   bin/fm-update.sh
   ```
   It fast-forwards this pondorb repo's default branch from origin, or from the configured self-update source, then updates every registered local or remote apprentice home through its placement-specific guarded path.
   When a source is configured it prints a `self-update source:` line first, and an unusable config file stops the whole update before anything moves; report that file to the wizard rather than editing or removing it.
   It prints one status line per target (`updated <old>..<new>` / `reconciled redundant divergence <old>..<new>` / `already current` / `skipped: <reason>`), followed by three action lines that tell you exactly what to do next:
   - `reread-pondorb: yes|no`
   - `restart-apprentices: fm-<id>...|none`
   - `nudge-apprentices: fm-<id>...|none`

   The two apprentice sets are disjoint and the script owns the split; do not re-derive it.
   `restart-apprentices:` carries every live apprentice the pass left on the latest commit, whether it advanced or was already there.
   An apprentice reaches neither set only because its home was skipped, because it has no live endpoint recorded here, or because its endpoint was positively classified as dead or missing.
   A skipped genuine divergence still requires attention through its durable reconciliation record; the other two cases need no update action from you.

2. **Re-read AGENTS.md if your own instructions changed.**
   When the updater printed `reread-pondorb: yes`, the tracked instruction surface (`AGENTS.md`, `bin/`, or `.agents/skills/`) just advanced under you.
   **Read `AGENTS.md` now** (CLAUDE.md is a real `@AGENTS.md` pointer to it) to refresh your operating instructions before doing anything else, so you are acting on the new instructions rather than the stale ones you were started with.
   When it printed `reread-pondorb: no`, nothing changed for you - skip the re-read.

3. **Restart every apprentice the updater named.**
   Pass the whole `restart-apprentices:` list to one command (skip this step entirely when it says `none`):
   ```sh
   FM_HOME=<this-pondorb-home> bin/fm-apprentice-restart.sh <fm-id>...
   ```
   Include `FM_HOME=<this-pondorb-home>` unless `FM_HOME` is already set to the active pondorb home.
   This is automatic and needs no per-mate confirmation from the wizard.
   Local and remote apprentices go in the same list; the command owns the transport, the profile each replacement runs on, and the wait.

   It asks every listed apprentice first to write down the open work it holds only in its conversation, and restarts one only after that apprentice's own answer comes back.
   An apprentice that is mid-turn queues the request behind that turn.
   That is the whole point of the step, so do not work around it: it is what keeps a wizard call the apprentice had formed but never registered from being lost with the conversation.
   Its header owns the request, the bound, and the two knobs that change them.

   Read its per-mate lines and its closing `summary:` line as the outcome:
   - `restarted: <id>` - that apprentice is now genuinely running the current instructions and launch-time settings, unless the line ends with a `warning:` that its start could not be confirmed; inspect that apprentice before reporting it as reloaded.
   - `nudged: <id>: <reason>` - the restart was not safe, so the apprentice got the older re-read message instead and is still running the conversation and launch-time settings it started with.
     Never report one of these as a clean reload.
   - `unreached: <id>: <reason>` - no safe running outcome could be confirmed, including an ambiguous relaunch result.

4. **Send the re-read message to the rest.**
   For every target on the `nudge-apprentices:` line (do nothing when it says `none`), send the one-line re-read steer, which asks for no reply.
   For a local apprentice:
   ```sh
   FM_HOME=<this-pondorb-home> bin/fm-send.sh <id> --no-reply "$(od -An -tx1 -N8 /dev/urandom | tr -d ' \n')" 'pondorb was updated to the latest - please re-read your AGENTS.md to pick up the new instructions.'
   ```
   For a remote apprentice (its `state/<id>.meta` has a `remote_host=` line):
   ```sh
   FM_HOME=<this-pondorb-home> bin/fm-send.sh <id> --fire-and-forget "$(od -An -tx1 -N8 /dev/urandom | tr -d ' \n')" 'pondorb was updated to the latest - please re-read your AGENTS.md to pick up the new instructions.'
   ```
   The local steer is rung again while it stays unread; the remote one is best effort and is rung only once.
   These are the apprentices that are on the latest bytes but could not be restarted provably, so the steer is the most this pass can honestly do for them.
   It is a gentle steer, not an interruption: the apprentice already got a safe tracked-files fast-forward, and the steer never forces, tears down, or discards its work.
   Never describe one of these as reloaded; its agent is still running the wiring it launched with.

5. **Report to the wizard in plain outcomes, in one line where you can.**
   Summarize what landed under `AGENTS.md` section 9 without pondorb's internal vocabulary: which parts of the tower are now on the latest, and which were left as-is and why.
   For example: "Wizard, pondorb and both apprentices are now on the latest."
   Say plainly when an apprentice got the message rather than a clean reload, and why - never let a partial reload read as a full one.
   Surface any skipped target whose reason needs the wizard's attention - for instance a home with its own un-landed changes (diverged) or local edits (dirty), which were left untouched on purpose.

## Safety

- **Guarded convergence only.**
  A dirty, offline, non-default, or uniquely diverged target is skipped and reported, never forced or stashed.
  Only a clean apprentice divergence whose complete local result is already present upstream may move without ancestry, and `reset --keep` still refuses conflicting working-tree changes.
  Nothing with unlanded work is ever discarded - this is prime directive #3.
- **Only the pondorb repo and its worktrees** are touched, never `projects/`.
  It is the same sanctioned self-write as the tower sync.
- **Nothing with work in it is disrupted.**
  A local or remote apprentice gets a tracked-files fast-forward only when its own checkout is safe to advance, and an apprentice whose home was skipped is not restarted either.
  A restart replaces that apprentice's agent in the same home and endpoint after its open work is written down; it is never a teardown and never forced.
  Its homunculi keep running in their own endpoints, and every durable record - backlog, held wizard calls, unread status, unhandled instructions - is re-presented to the replacement at startup.
  A restart refused before it is attempted leaves that apprentice on the re-read path; once a relaunch is attempted, any failed or ambiguous result is reported as unknown rather than attributed to either incarnation.
