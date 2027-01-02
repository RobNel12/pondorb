---
name: apprentice-provisioning
description: >-
  Load when creating, seeding, validating, launching, recovering, handing backlog to, pushing inherited local material into, or retiring an apprentice home, or when editing data/apprentices.md.
user-invocable: false
metadata:
  internal: true
---

# apprentice-provisioning

Use this reference before creating, seeding, validating, launching, handing backlog to, recovering, pushing inherited local material into, or retiring a persistent apprentice, and before editing `data/apprentices.md`.

Keep the always-inline routing rules in `AGENTS.md` authoritative: route by natural-language `scope:`, local-only projects stay with the main pondorb unless main grants a [landing route](#local-only-landing-routes), and apprentices are idle by default.

## Routing table

`data/apprentices.md` has one parser-compatible line per persistent apprentice.
A local route uses:

```markdown
- <id> - <one-sentence charter summary> (home: <absolute-home-path>; scope: <natural-language responsibility>; projects: <project-a>, <project-b>; added <date>)
```

A whole-home remote route uses:

```markdown
- <id> - <one-sentence charter summary> (host: <ssh-alias>; root: <absolute-remote-code-root>; home: <absolute-remote-home>; scope: <natural-language responsibility>; projects: <project-a>, <project-b>; added <date>)
```

Each registry entry stays concise and single-line: the summary is one sentence naming the durable charter, `scope:` is the natural-language intake responsibility, `projects:` is the non-exclusive clone list, and any extra prose is limited to genuinely domain-specific hard rules that change routing or safety for that apprentice.
Natural-language summary and `scope:` text may contain parentheses and semicolons; keep the generated `(home: ...; scope: ...; projects: ...; added ...)` suffix intact so operational consumers resolve its explicit field markers.
The `home:` path points to the seeded home containing `data/charter.md`; no extra registry pointer field is needed.
An apprentice's summary starts with a `[name: <given name>]` marker that the seed and `bin/fm-given-name.sh set` write from its charter's `# Given name` section; see [Given names](../../../docs/configuration.md#given-names).
For a remote route, `host:` is an OpenSSH config alias and `root:` is that host's separate tracked Pondorb code root.
See [remote launch and recovery](../../../docs/remote-apprentices.md#launch-or-recover) for backend selection and readiness (Herdr remains the default; Rex requires explicit selection and a ready doctor verdict).
Remote placement covers whole apprentice homes, never individual homunculi.
[`docs/remote-apprentices.md`](../../../docs/remote-apprentices.md) owns current operator setup and transport behavior.
The home-seeded `data/charter.md` is the sole owner of boilerplate idle-by-default behavior, the normal delegation lifecycle, and standard escalation contracts, so point to that charter rather than restating those contracts in the registry entry.
The `scope:` field is used during intake.
The `projects:` field is a non-exclusive clone list, not ownership.

## Charter and seed

Scaffold an apprentice charter with:

```sh
bin/fm-brief.sh <id> --apprentice {<project>...|--no-projects} [--name <name>] [--icon <icon>]
```

The scaffold writes a charter brief instead of a task brief.
Set `FM_APPRENTICE_CHARTER='<charter>'` to fill the charter text and `FM_APPRENTICE_SCOPE='<scope>'` when the routing scope differs.
If you scaffold without `FM_APPRENTICE_CHARTER`, replace the `{TASK}` placeholder before seeding.
Pass `--no-projects` instead of a project list to scaffold a project-less charter for a domain whose subject is the pondorb repo itself, whose home is a pondorb worktree and whose homunculi take pooled worktrees of the same repo.
`--no-projects` is mutually exclusive with a project list, and omitting both still fails loudly, so an accidental omission is never mistaken for a deliberate project-less seed.
Re-seeding a populated home as project-less is refused non-destructively when the home contains project clones or `data/projects.md` entries.
Retire or clean that home first, and re-scaffold a stale project-bearing charter with `--no-projects` before seeding.
Keep custom charter text focused on the persistent responsibility, available project clones, and genuinely domain-specific hard rules.
The scaffolded charter, later copied to `data/charter.md`, owns the standard lifecycle and escalation wording.
Preserve the generated charter sections unless the domain genuinely needs a hard rule.

Provision a local persistent home and registry entry after the charter is filled:

```sh
bin/fm-home-seed.sh <id> <home|-> {<project>...|--no-projects}
```

Provision a whole remote home through its configured SSH host with:

```sh
bin/fm-remote-home-seed.sh <id> <ssh-alias> <remote-root> <remote-home> {<project>[=<origin-url>]...|--no-projects}
```

You resolve each project's origin yourself - from the wizard, the project registry, a clone that exists elsewhere, `gh-axi`, or an explicit paste - and name it as `<project>=<origin-url>`; the seed validates and transports what you supply.
A remote seed therefore creates nothing in this home beyond the route, the charter brief, and a launch record once it is launched: never clone a project into `projects/`, initialize no-mistakes here, or run a tower sync just to seed a remote apprentice.
A bare `<project>` remains a convenience for a project this home already has cloned, whose configured origin is read instead.
[`docs/remote-apprentices.md`](../../../docs/remote-apprentices.md#provision-a-route) owns the rest of the operator contract, and [`bin/fm-project-origin-lib.sh`](../../../bin/fm-project-origin-lib.sh) owns the accepted origin forms.
Pass `--no-projects` in the project position to seed the project-less home described above; the same mutual-exclusion and fail-loud-on-omission rules apply.
It may only seed a home with no project clones or project-registry entries, and refuses conversion of populated homes without changing them.
`-` durably leases a fresh pondorb worktree via `treehouse get --lease` under the apprentice id.
The lease survives with no live process and is never recycled by later `treehouse get` or `prune`.
The slot stays reserved across restarts until the lease is released.
Release happens only on explicit retirement or seed rollback, never on routine restart or recovery.

`bin/fm-home-seed.sh` copies the charter into the apprentice home as `data/charter.md`.
It also writes the gitignored `.fm-apprentice-parent` durable binding before the required `.fm-apprentice-home` identity marker; the parser header in [`bin/fm-apprentice-parent-lib.sh`](../../../bin/fm-apprentice-parent-lib.sh) owns the record contract, and both files must remain in place.
[`docs/configuration.md`](../../../docs/configuration.md#choose-the-apprentice-harness) owns the primary's apprentice runtime pins, per-mate overrides, launch precedence, compatibility, and malformed-file refusal.
Select the registered apprentice's id when resolving its pin; [`bin/fm-harness.sh`](../../../bin/fm-harness.sh)'s header owns the resolver commands.

This section is the single owner of the apprentice sync and inherited-local-material propagation contract; `AGENTS.md` sections 3 and 4 point here.
Before a local launch, `fm-spawn.sh --apprentice` locally fast-forwards the home to the primary pondorb checkout's current default-branch commit when it is safe, or reconciles a clean divergence whose complete local result is already present there (e.g. after a squash merge) with `reset --keep`; dirty, uniquely diverged, or in-flight homes launch unchanged with a warning, and a genuine divergence gets the same durable reconciliation record `bin/fm-ff-lib.sh` writes for `/updatepondorb`.
The locked session-start deferred network stage runs the same bootstrap sweep for every live local apprentice home, discovered from `state/<id>.meta` records with `kind=apprentice` (`data/apprentices.md` only backfills `home=` for older records).
That no-fetch path is a purely local fast-forward or redundant-divergence reconcile of tracked files, never an origin fetch, and it never touches the gitignored operational dirs, so an apprentice's backlog, projects, and in-flight work are never disturbed; a linked worktree advances immediately, while a standalone clone that lacks the target receives pondorb updates through `/updatepondorb`.
A remote launch and the deferred bootstrap sweep hand the configured host the primary's own default-branch commit and ask it to fast-forward, or reconcile a redundant divergence, the persistent home to exactly that commit, under the same clean, ancestry, and branch guards a local home gets.
A remote home is a standalone clone on another machine, so that host imports the one commit it was given - already present, else from that host's own Pondorb copy without moving it, else from the home's origin - and skips with an actionable reason when none of them holds it, which is what an unpushed primary commit looks like from there.
Neither path moves the host's Pondorb copy, and the host-local launch never re-targets that copy after the parent has already synced the home.
`/updatepondorb` is the one path that still follows that copy: it first updates the remote code root from its own origin, then syncs the home to that refreshed code-root commit.
SSH exit 255 preserves the route and reports unknown completion; it never triggers local respawn or failover.
The same placement-specific launch and deferred bootstrap sweep also propagate the primary's inherited local material declared by [`fm_config_inherit_items`](../../../bin/fm-config-inherit-lib.sh), whose owner also defines which items are session-scoped.
Because these paths are gitignored, that propagation is a separate, primary-authoritative copy independent of the tracked-files fast-forward: it re-converges every live home whether or not its tracked files advanced, and it touches only the declared items.
Propagation failures warn without blocking a local apprentice launch or session-start continuation; a remote prelaunch transfer failure refuses that launch.
The destination keeps whatever safely validated state the helper left behind.
For inherited config files, local propagation and the remote sender preserve the destination item on source inspection errors and mirror only proven absence; [`fm-config-inherit-lib.sh`](../../../bin/fm-config-inherit-lib.sh) owns this boundary.
Inheritance copies the literal `config/coven-harness` file, so an apprentice's own homunculi use the primary's homunculus harness only when it names a concrete adapter such as `codex`; an unset or `default` value has nothing concrete to inherit, and the apprentice's own homunculi fall back to the apprentice's own or detected harness instead.
Inherited `config/backend` becomes that apprentice home's local runtime-backend default for future spawns only; it never retargets, rewrites, migrates, stops, or restarts an already-live homunculus endpoint.
A present primary `config/backend` value always converges byte-exact into validated apprentice homes, and primary absence removes that backend setting so those homes keep runtime auto-detection.
Explicit per-spawn `--backend` and `FM_BACKEND` remain stronger than every home's local `config/backend`, including an inherited default.
The declared `config/supervision-host-off` opt-out follows the same primary-authoritative propagation: its presence opts apprentice homes out even if they have their own engine setting, and its absence removes their copy at convergence.
`config/supervision-host` itself is not inherited; each home selects its own engine.
`config/apprentice-harness` is not inherited because it is only the primary's knob for launching apprentice agents.
`config/pondorb-role` is inherited under the additional [resolved-role and receipt policy](../../../docs/configuration.md#pondorb-role-configpondorb-role), not as a raw copy of the primary file.
Account pins are not inherited.
[`Worker account pin`](../../../docs/configuration.md#homunculus-account-pin-configclaude-account-configpi-account) owns `config/claude-account`, `config/claude-accounts`, `config/codex-accounts`, and `config/pi-account` inheritance and backend limits; [`T3 provider instances`](../../../docs/t3code-backend.md#provider-instances-and-models) owns T3 account selection.
[`docs/configuration.md` "Per-apprentice account pins"](../../../docs/configuration.md#per-apprentice-account-pins) owns the explicit `config/apprentice-accounts/<id>/` override and the independent homunculus pins inside each apprentice's home.
`data/wizard-shared.md` is main-authoritative in the primary home and read-only in apprentice homes.
Its primary file header must state that the file is main-authoritative, read-only in apprentice homes, must not be edited there, and that new wizard-preference discoveries are routed to the main pondorb through marked status or a document pointer.
Every propagation point converges the apprentice copy to the primary bytes; when the primary file is absent, any existing apprentice copy is quarantined and removed so absence converges too.
Both the local helper and the remote receiver compare the destination against the generation each last published there, so an untouched inherited copy is replaced quietly instead of being reported as drift.
A destination matching neither the primary bytes nor that recorded generation is quarantined to a collision-safe private dated sibling file before replacement, with a `APPRENTICE_SYNC:` diagnostic naming the home and quarantine artifact on the local route, so genuine local edits and interrupted publication keep a recovery copy.
The helper rejects unsafe directories, symlinked or nonordinary source or destination artifacts, and hardlinked destination files.
Between propagation runs, the apprentice copy is filesystem read-only; the helper may make its owned destination writable only around a guarded update and restores read-only mode on success, unchanged bytes, and recoverable failure paths.
Never copy any apprentice `data/wizard-shared.md` back into the primary.
Keep each home's `data/wizard.md` domain-local.
After first propagation to an existing home, trim that home's local `data/wizard.md` by hand to domain-specific content plus pointers to `data/wizard-shared.md`; do not automate or silently delete private content.
Keep every `data/learnings.md` fully local by wizard decision; route tower-general machinery facts into tracked documentation through the normal pondorb repo path rather than inventing shared learnings propagation.
No AGENTS.md reread nudge is needed at spawn or respawn because the agent reads instructions fresh on launch; only the bootstrap sweep's running-home instruction-surface advance needs that AGENTS.md re-read.
Bootstrap reports successful AGENTS.md re-read sends as `BOOTSTRAP_INFO:` and only emits `NUDGE_APPRENTICES:` when that send fails and needs retry.
A separate, literal-content config reread is required whenever inherited `config/*` material changes under an already-running apprentice.
For a local home, after each successful allowlisted config write, both the locked bootstrap convergence path and mid-session `bin/fm-config-push.sh` use the shared propagation report to build one per-home generation-specific private instruction file from the validated destination post-write bytes for only the declared config items that actually changed for that home, in declaration order.
Each changed path is printed with clear begin/end delimiters and the destination file's full exact new bytes unparsed, or the explicit token `ABSENT` when propagation removed the destination copy.
The instruction uses only minimal framing that these are defaults/rules and do not remove judgment; it never includes SHA values, selected profiles, parsed summaries, or any other generated interpretation.
`data/wizard-shared.md` is not a config file and is never inlined into this instruction file or message.
Homes whose allowlisted config files were all unchanged receive no config-reread message when no retry is pending.
Different homes may receive different changed-file sets based on their pre-push destination bytes.
Delivery uses the existing routed apprentice path (`fm-send`) with only a single-line `CONFIG_REREAD: <absolute generation-specific instruction path>` pointer; a failed instruction publication retains the generated exact bytes in a bounded private retry queue when possible, legacy retry reports remain recoverable, a failed publication or retry-marker write retains the exact generation until it can be delivered, a failed send records a per-generation durable retry marker when possible, and all failures surface a concrete `CONFIG_REREAD:` diagnostic without claiming the live agent already re-read the values.
The propagation, generation publication, and pointer-delivery sequence holds one per-home inheritance lock, so concurrent mid-session pushes cannot deliver an older generation after a newer one.
A newly launched or relaunched apprentice already reads its files at launch, so its pending config-reread generations are discarded or quarantined after cleanup failure and it needs no redundant live-agent config nudge unless propagation changes files after launch.
Quarantined pre-relaunch generations are retained in bounded private history, and cleanup skips creating an empty quarantine generation.
Successfully delivered generations are retained only within a bounded per-home state history, while pending generations remain until delivery succeeds or a launch supersedes them.
A remote home receives the same allowlisted bytes through `fm-remote-inherit.sh` and gets one marked re-read instruction after successful convergence when a transfer or tracked instruction-surface change requires it, or an earlier re-read remains owed.
An unchanged transfer or a tracked advance outside `AGENTS.md`, `bin/`, and `.agents/skills/` creates no new re-read obligation.
The parent records that nudge before delivery, retains it after a failed send, a partial apply, unknown completion, or an attempt killed before it reported, and retries the exact same route during locked bootstrap convergence.
[`fm-apprentice-nudge-lib.sh`](../../../bin/fm-apprentice-nudge-lib.sh) owns the durable obligation record and compatibility behavior.
It does not receive a pointer to a primary-local generation path that cannot exist on that host.
Inherited harness and runtime-backend defaults must not harden `fm-spawn` to reject a deliberate runtime choice that differs from those defaults.
The [homunculus launch environment contract](../../../docs/configuration.md#homunculus-launch-environment-configlaunch-env-allowlist) separately governs explicit environment grants.
For already-live apprentices, use `bin/fm-config-push.sh` to push a mid-session inherited local-material change without running the tracked-file fast-forward.
It uses the same live-home discovery and propagation helper as bootstrap, reports each item as `pushed`, `unchanged`, `skipped`, or `error`, and follows the config-reread contract above for changed or pending generations.
`bin/fm-home-seed.sh` refuses to copy a missing or placeholder charter.

Direct seed without a preexisting brief requires `FM_APPRENTICE_CHARTER`.
Run `bin/fm-home-seed.sh validate` when checking registry integrity; its header owns the complete validation and refusal mechanics.

Seeding is transactional.
If validation, cloning, no-mistakes initialization, or registry update fails, generated briefs, new homes, new project clones, and registry edits are rolled back.

Apprentice project lists may include `no-mistakes` and `direct-PR` projects, plus a `local-only` project only as a [landing route](#local-only-landing-routes).
Otherwise `local-only` projects stay with the main pondorb.
For `no-mistakes` projects, seeding initializes only projects newly cloned into an apprentice home and refuses to mutate a preexisting clone that is not already initialized.

## Local-only landing routes

A landing route lets one LOCAL apprentice work a `local-only` project in that project's single designated existing checkout and land its own tasks there, keeping the no-remote, no-PR workflow.
Grant it only on the wizard's explicit word for that project and apprentice; without a route, local-only work stays main-owned, and main keeps landing the tasks it already owns in that checkout.
[`bin/fm-apprentice-landing-lib.sh`](../../../bin/fm-apprentice-landing-lib.sh) owns the route and approval records and every ownership check; this section owns the procedure.

1. Provision: pass the project as `<project>=<checkout>` to `bin/fm-home-seed.sh`, naming the absolute path of the existing checkout this home's own `projects/<project>` resolves to.
   The seed never clones it: it links the apprentice's `projects/<project>` to that checkout and records the route, refusing any other path, a project or checkout another route owns, and a remote placement.
2. Hand off: `bin/fm-backlog-handoff.sh` moves a queued item whose `(repo: <project>)` names a local-only project only to the apprentice holding that project's route, and refuses it for every other or remote apprentice.
   Never move an in-flight main task; it stays with main until it lands or is cleaned up.
3. Approve: when the apprentice's child reports ready, review that exact commit and get the wizard's approval (or apply standing `yolo` authority), then run `bin/fm-apprentice-land-approve.sh <apprentice-id> <task-id> <head>` here.
   It refuses a head other than the task's recorded ready head, a moved branch, another apprentice's checkout, and a remote route.
4. Relay: send the approval to the apprentice with `bin/fm-send.sh`; the apprentice releases any hold of its own and runs `bin/fm-merge-local.sh <task-id>` itself, which lands only with a matching route and approval plus the usual exact-head, expected-branch, clean-tree, and fast-forward guards.
   A refusal is reported back through the apprentice's normal parent channel; never land the apprentice's task from the main home.
5. Retire: retiring the apprentice drops its routes and approvals and detaches its links before its home is removed, so the checkout itself is never touched.

## Record intake for an existing or inherited domain

Classify the domain before seeding, because this step applies to only one of the two cases.
A greenfield domain has no delivered domain work yet: nothing already shipped in its projects, no live deployment, and no predecessor records to import.
Seed a greenfield domain normally; there is nothing to reconcile and this section adds no work to it.
An existing or inherited domain is any domain whose product is already in development, and any predecessor's domain a new apprentice takes over, including a consolidation after a retirement.
Both of those cases require record intake before the new apprentice acts on any inherited plan.

For an existing or inherited domain, the creating agent must:

1. Reconcile every inherited plan against the domain's authoritative shipped state, which is `origin/main` for each relevant project plus the live deployment.
   A fetched clone of each relevant project is a precondition of that reconciliation, so wire the home to its projects before reconciling rather than on first task.
   The imported backlog, the predecessor's own notes, instruction-surface prose, and an absent or unfetched local view are all inadmissible as shipped-state evidence.
2. Seed the new home with only genuinely open work plus the domain's durable knowledge, meaning the learnings, decisions, and delivery posture that are still live.
3. Never inherit a plan backlog blind.
   A plan row whose work is already shipped is dropped, or recorded as done with the merged evidence that settles it, and is never carried forward as open.

A live backlog keeps only the configured recent Done entries by design, so an inherited queue structurally over-represents plans and under-represents deliveries.
Treat an inherited queue that carries plans with no matching delivery record as unreconciled rather than as open work, and record whatever could not be reconciled as an explicit residual-uncertainty list in the new home rather than leaving that gap silent.

## Backlog handoff

Apply `AGENTS.md` section 10's work-items-only backlog contract before creation or handoff.
When an apprentice is created for a domain, existing main-backlog items that fall under its scope should become its work instead of staying stranded in the main backlog.
Scope-matching is pondorb's judgment against the apprentice's natural-language scope, not a keyword rule.
Read `data/backlog.md`, pick queued items that fit the new scope, and move them with:

```sh
bin/fm-backlog-handoff.sh <apprentice-id> <item-key>...
```

After seeding, run this handoff for the new apprentice's in-scope queued items.
For an existing or inherited domain, complete record intake first so no already-shipped plan row is handed off as open work.
For a local route, the helper resolves and validates the apprentice home from `data/apprentices.md`, then delegates the item move to `tasks-axi mv` (the single owner of the backlog format), which moves each named item - and a whole connected set, blocker plus dependents, atomically - from the main `data/backlog.md` into the apprentice home's `data/backlog.md`.
For a remote route, the same helper first moves the dependency-closed set atomically from the main backlog into `data/handoff/<id>.outbox.md`, then transfers that backlog-format outbox through `fm-on.sh` and lets the remote home's `fm-backlog-receive.sh` move every not-already-present key under the destination lock.
After a new local placement or a remote outbox receipt becomes durable, the helper attempts one marked routed-work instruction through the receiving apprentice's recorded endpoint.
[`bin/fm-backlog-handoff.sh`](../../../bin/fm-backlog-handoff.sh) owns route-specific wake outcomes, remote outbox release after durable receipt, and stable wake-correlation retry behavior.
There is no two-phase handoff journal and no tasks-axi release beyond the already-required atomic `mv` capability.
Bootstrap retries pending outboxes and wakes when mutation is authorized and emits `APPRENTICE_HANDOFF:` for any outboxes that remain.
This delegated route remains required when `config/backlog-backend=manual`, which controls only routine pondorb backlog edits.
It moves each queued item's whole block - the `- [ ] <id> ...` header plus every following two-or-more-space-indented body line and blank separator, up to the next item or column-0 section heading - byte-exact under the same section, treating an indented `## ...` line as body rather than a section boundary, so neither the header nor its body is duplicated or orphaned.
It refuses a selected item with a single-space or tab-indented continuation rather than risk leaving content orphaned in the main backlog.
It accepts in-scope `## Queued` entries only and refuses `## In flight` and historical `## Done` entries.
Done records stay with their home for pruning or archiving.
It is idempotent; an item already in the apprentice backlog is skipped.
After a successful move it warns for any moved key that still owes a public relay reply bound to `main/<key>`, because that binding no longer names the home owning the work; rebind the commitment to `secondmate:<id>` through the `fmx-respond` promised-final procedure, which owns those commands.
That same rule governs routing generally: a Relay-linked request whose work goes to an apprentice cannot use the home-local mention link at all and needs a promised-final commitment bound to that apprentice's home.
It refuses any destination that is not a genuine seeded pondorb home with safe operational directories and a matching `.fm-apprentice-home` marker, so a move can never land in a project.
Hand off a `local-only` item only to the apprentice holding that project's [landing route](#local-only-landing-routes); the helper refuses every other destination.

## Recovery

For local `kind=apprentice` meta with no window, treat the apprentice as a dead persistent direct report and respawn it with:

```sh
bin/fm-spawn.sh <id> --apprentice
```

Use the recorded `home=` in meta.
The same command recovers an apprentice whose automatic relaunch is paused, for example because its runtime was not installed: fix the cause, then run it; the next liveness check that reads it live lifts the pause ([`fm-apprentice-liveness-lib.sh`'s header](../../../bin/fm-apprentice-liveness-lib.sh) owns the pause).
If meta is missing but `data/apprentices.md` still registers the apprentice, respawn from the registry entry and its persistent home.
For a remote route, the same command probes and relaunches only on the configured host.
Automatic relaunch of a dead or missing endpoint leaves an apprentice stopped on purpose with `bin/fm-control.sh <id> exit` stopped, until an explicit launch: `bin/fm-control.sh <id> relaunch` while its local endpoint still exists, or this command once that endpoint is gone; a remote apprentice is [stopped on its own host with a longer command](../../../docs/remote-apprentices.md#stop-on-purpose), and [an older host copy does not report that stop](../../../docs/remote-apprentices.md#liveness-recovery) ([`fm-apprentice-liveness-lib.sh`'s header](../../../bin/fm-apprentice-liveness-lib.sh)).
An SSH transport failure or unreadable remote endpoint remains unknown and must be reconciled on that host; never launch a local replacement.
`stuck-homunculus-recovery`'s remote-apprentice note owns why the endpoint-dead and send-failed verdicts that seem to justify this are themselves unreliable.
Respawn re-resolves the apprentice harness from current config, uses the same guarded pre-launch sync, and re-propagates inherited local material, so recovered apprentices converge inherited config items and shared wizard preferences whenever their home validates; tracked-file sync remains guarded separately.
If the apprentice is already running and only inherited local material changed, prefer `bin/fm-config-push.sh` over respawning.
Before moving a live LOCAL apprentice onto a newly pinned harness, model, or effort, check replacement support in [`docs/agent-control.md`](../../../docs/agent-control.md#fail-closed-boundaries).
On a supported backend, set `config/apprentice-harness` and relaunch it with `bin/fm-control.sh <id> relaunch`, which re-resolves that pin, stops the agent, and launches the replacement in the same home.
The same relaunch and recovery paths honor the durable [per-apprentice account pin](../../../docs/configuration.md#per-apprentice-account-pins).
That plane refuses a remotely placed apprentice by name, because its agent runs on another host where none of the plane's postconditions can be read.
Move a REMOTE one with `bin/fm-remote-apprentice-relaunch.sh <id> <harness> <model|default|-> <effort|default|->`, which runs that same control-plane relaunch on its host and then republishes this primary's own route metadata from the identity the host confirmed; pass the profile explicitly and use `default` for an absent pin, because `config/apprentice-harness` is not inherited and the copy on that host belongs to a different home ([`docs/remote-apprentices.md`](../../../docs/remote-apprentices.md)).
Never call `fm-remote-apprentice-control.sh relaunch` through `fm-on.sh` directly for this: it leaves this primary's own record naming the runtime the apprentice used to run.
A successful update restarts every live apprentice of both placements on its own, including one already on the target commit; the `/updatepondorb` skill owns that pass, and `bin/fm-apprentice-restart.sh` owns its persist gate and failure vocabulary.

Do not reconstruct an apprentice's whole tree from the main home.
The main pondorb reconciles only direct reports.
Each apprentice is a pondorb in its own home, so it runs recovery on startup and reconciles its own homunculi.
An apprentice's recovery reconciles only work that is already its own and then idles.
It never initiates a survey or audit during recovery.

## Retirement and teardown

An apprentice is persistent by default.
An empty queue is healthy and does not trigger teardown.
Run `bin/fm-teardown.sh <id>` for `kind=apprentice` only when the wizard or main pondorb explicitly decides to retire that persistent apprentice.

The safety check is the apprentice's own home.
Teardown refuses while its `state/*.meta` contains in-flight work.
Non-forced retirement also refuses while any parent pending-reply for that id is still unresolved.
When a refused request will never be answered, such as one sent to an apprentice that cannot run, withdraw that one request with `bin/fm-send.sh <id> --withdraw-reply <corr> <reason>` instead of forcing; its header owns the withdrawal.
The `AGENTS.md` re-read note and the remote instructions-or-config re-read note expect no reply, so they never block retirement; the local configuration re-read (`CONFIG_REREAD:`) still expects one.
Non-forced retirement also checks the home's project clones, once before it stops the agent and again after, before it removes any record, and refuses while any clone under `projects/` holds work that exists nowhere else: uncommitted or untracked files, stashes, or commits on any local branch, detached HEAD, or linked worktree's HEAD that no remote has, plus uncommitted or untracked files in a linked worktree that retirement deletes, which is one inside the home, the home's own Treehouse pool, or the apprentice's temp root.
A link under `projects/` is checked like a clone when retirement deletes its target; when the target survives, only its linked worktrees that retirement deletes are checked. A clone, a linked worktree that retirement deletes, or a link that it cannot read or resolve refuses too, and the refusal names each clone and what it holds.
At the same two points it refuses, naming them, while the home or a clone that retirement deletes, including its submodules, holds git-ignored entries, such as a local `.env` or `node_modules/`, other than Pondorb's own material in the home, and while those entries cannot be listed.
Once those named entries may be deleted, `bin/fm-teardown.sh <id> --discard-ignored` lets them go and keeps every other check, including the refusal over entries that cannot be listed; it is never a reason to use `--force`.
Ignored files in linked worktrees that retirement deletes (the home's Treehouse pool or the recorded temp root) are not checked, so retirement deletes them without naming them.
A remote route delegates the in-flight and project-clone guards to its configured host and additionally refuses while the primary has a pending handoff outbox.
SSH exit 255 preserves the route and local records because remote completion is unknown.
When retirement proceeds, teardown kills the direct endpoint, removes every parent pending-reply record for that id including resolved leftovers and its delivery confirmation, removes the `data/apprentices.md` route, clears the main home metadata, and removes the retired apprentice home.
An endpoint close that could not be made stops the retirement before any record naming that endpoint is removed, so a cleanup never reports success for an agent that may still be live with nothing left on disk naming it.
[`bin/fm-teardown.sh`](../../../bin/fm-teardown.sh)'s `endpoint_close_refusal` contract owns backend-specific `--force` limits; [endpoint-close verification](../../../docs/verification/runtime-backends.md#endpoint-close) records what each backend can prove.
Removing a leased home releases its durable treehouse lease via `treehouse return` after clearing the home's gitignored operational material, so the pool slot is freed for reuse, seedable again, rather than left leased forever.
A plain-clone home with no pool slot is simply removed.
If `treehouse return` fails for a leased home, teardown stops with state intact rather than raw-removing the directory and hiding a held lease.
Before either return or direct removal, teardown asks the target home's process-event runner to retire its registrations and physically owned machine-wide claims through the safe generation-bound path.
It refuses retirement while that cleanup is uncertain or unavailable, preserving the home and retirement records for a later retry.
Raw deletion is unsupported because a blocking process-event child can outlive its home.

With `--force`, teardown is the explicit discard path.
The worktree-slot ownership contract in `bin/fm-teardown.sh` still applies: `--force` never authorizes returning a descendant pool slot that another task may own.
It kills child windows, discards child work, project-clone work, and state inside the apprentice home, removes the route, releases the lease, and removes the retired apprentice home.
If forced teardown contends with a fresh task publication in any affected home, one command refuses without publishing or removing task state; treat that refusal as terminal and inspect the other operation before retrying.
`fm-spawn.sh --relaunch` and non-forced teardown remain outside that task-set serialization; [`fm-apprentice-liveness-lib.sh`'s header](../../../bin/fm-apprentice-liveness-lib.sh) owns automatic recovery serialization.
Never use `--force` unless the wizard explicitly said to discard the work.
