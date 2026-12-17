<h1 align="center">pondorb</h1>
<p align="center">
  <a
    href="https://img.shields.io/badge/platform-macOS%20%7C%20Linux-blue?style=flat-square"
    ><img
      alt="Platform"
      src="https://img.shields.io/badge/platform-macOS%20%7C%20Linux-blue?style=flat-square"
  /></a>
  <a href="https://github.com/kunchenguid/firstmate"
    ><img
      alt="Forked from firstmate"
      src="https://img.shields.io/badge/forked%20from-kunchenguid%2Ffirstmate-6d3fd6?style=flat-square"
  /></a>
</p>

<h3 align="center">Speak to one familiar. Command a coven of homunculi.</h3>

<p align="center"><strong>English</strong> · <a href="README.ar.md">العربية</a> · <a href="README.de.md">Deutsch</a> · <a href="README.es.md">Español</a> · <a href="README.fr.md">Français</a> · <a href="README.ja.md">日本語</a><br /><a href="README.ko.md">한국어</a> · <a href="README.pt-BR.md">Português (Brasil)</a> · <a href="README.ru.md">Русский</a> · <a href="README.vi.md">Tiếng Việt</a> · <a href="README.zh-CN.md">简体中文</a> · <a href="README.zh-Hant.md">繁體中文</a></p>

<p align="center">
  <img alt="pondorb - a glowing scrying orb on the wizard's desk, ringed by lantern-bearing homunculi" src="assets/banner.svg" width="100%" />
</p>

## What it is

Any wizard can bind one coding agent.
But the moment you want three project tasks done in parallel - fixes, investigations, plans, audits - you become a juggler of scrying glasses: babysitting sessions, copy-pasting context between repos, forgetting which terminal held the failing test.

pondorb flips the model.
You speak to a single agent - your familiar, the orb you ponder in your tower - and it commands the coven for you: conjuring autonomous homunculi in a visible session backend, giving each a clean git worktree to labor in, watching over them until the work is done, and bringing you finished PRs, approved local merges, or standalone investigation reports.
For larger towers, you can opt in to persistent apprentices, which are still ordinary direct reports, but run from their own isolated pondorb homes on this machine or another SSH-reachable host.

pondorb is not a model, not a harness, not a skill, not an MCP server, and not a CLI.
pondorb is an agent distro for running a coven of agents.
An agent distro is a portable directory of instructions, skills, tooling, policies, and state conventions that turns a general-purpose agent into a specialized one.
There is no app to install: the cloned repo is the distro - `AGENTS.md`, bundled pondorb skills, and helper scripts that any terminal coding agent can follow.
Launching a supported harness inside it for your primary session summons your familiar - and makes you the wizard.

The name is *ponder* + *orb*: the scrying orb a wizard ponders in their tower to see the whole coven's work at once.

pondorb is a fantasy-themed fork of [kunchenguid/firstmate](https://github.com/kunchenguid/firstmate): the same orchestration engine, retold as a wizard's tower ([pulling upstream changes](#pulling-upstream-changes) is optional and manual).

### Lexicon of the tower

| Word | Meaning |
| --- | --- |
| **Wizard** | You. Every request, decision, and merge call comes from you. |
| **Familiar** | The one agent you talk to (named Pondorb). It never does project work itself; it conjures and supervises homunculi. |
| **Homunculus** (pl. homunculi) | An autonomous coding agent conjured for one task, laboring in its own isolated worktree. |
| **Coven** | The homunculi working for you at any moment. |
| **Tower** | Everything your familiar oversees: every project, task, and homunculus in one home. |
| **Apprentice** | An optional persistent pondorb with its own isolated home and charter, which runs its own homunculi and reports back to yours. |
| **Ship task / scout task** | A homunculus that delivers a change, or one that scries a question and returns a written report. |
| `/hark`, `/scry`, `/inscribe` | Recap what happened while you were away, survey the tower, and inscribe durable knowledge before a reset. |

## Features

- **One liaison** - you talk only to the familiar; it dispatches, supervises, escalates only real decisions, and reports plain outcomes.
- **A visible coven** - every homunculus works in its own tmux window or Herdr tab, or in an experimental Zellij tab, experimental cmux workspace, experimental Tern block, experimental Orca terminal, or experimental T3 Code thread you can watch or interact with; the familiar reconciles.
- **Disposable worktrees** - each task runs in a clean [treehouse](https://github.com/kunchenguid/treehouse) git worktree, or an Orca-managed worktree when `backend=orca`, so parallel work on one repo never collides.
- **Two task shapes** - ship tasks deliver authorized changes; scout tasks leave standalone investigation reports when the intake contract warrants separate research.
- **Explicit project modes** - each project ships via `no-mistakes`, `direct-PR`, or `local-only`, with an optional `+yolo` merge-autonomy flag, an optional `branch=<prefix>` override for the default `fm/` ship-branch prefix, and an optional `forge=gerrit` binding under which the homunculus publishes a Gerrit change instead of opening a pull request, plus an optional `pr=manual` token under which the homunculus writes the PR title and body instead of the pipeline.
- **Self-repo boundary** - a home runs as pondorb user/operator by default, so a pondorb bug is diagnosed and patched locally but never pushed, PRed, issued, commented, or forked upstream on its own; publishing to pondorb's own repository needs the `config/pondorb-role` maintainer opt-in or a per-task wizard consent ([schema](docs/configuration.md#pondorb-role-configpondorb-role)).
- **Optional apprentices** - opt in to persistent apprentices that run from isolated pondorb homes with their own `FM_HOME`, state, projects, and session lock, either locally or as a whole home on an SSH-reachable host, with guarded updates and recovery that never turns an unavailable remote route into a local replacement.
- **Event-driven, zero-token supervision** - a bash watcher sleeps on the tower and wakes the familiar only when something needs you; verified primary harnesses also get a turn-end backstop that blocks or follows up on a blind stop when work is afoot and supervision is not live.
- **Optional Relay** - opt in with one local `.env` pairing token so pondorb can answer your public mentions on X and Discord alike, act on normal reversible mention requests through the same lifecycle as chat requests, acknowledge spawned work, and post up to three public-safe completion follow-ups within seven days for genuine milestones and the final outcome without changing non-Relay behavior; a final reply promised in a thread becomes durable state that is reconciled from disk, so a restart or a compacted conversation cannot lose it; dry-run preview records would-be replies and dismissals locally before go-live.
- **Strict project boundary** - the familiar is read-only over your projects except for the narrow guarded and wizard-approved operations authorized by [hard rule 1](AGENTS.md#1-identity-and-prime-directives), including tower sync's guarded safe branch pruning; homunculi make every other project change behind the configured merge authority.
- **Restart-proof** - all state lives on disk and in the active session backend (see [backend selection](docs/configuration.md#backend-selection-order)); the next session reconciles after a restart, while ordinary supervision recovers confirmed-dead apprentice agents without waiting for one.

Full detail on every feature lives in [docs/architecture.md](docs/architecture.md).

## Quick Start

### Requirements

- A verified primary agent harness: Claude Code, Grok, Pi, `pi-signed`, Oh My Pi (`omp`), Codex, OpenCode, Cursor Agent CLI, or Antigravity CLI (`agy`).
- Git and the GitHub CLI, authenticated through `gh auth login`.
- The CLI and dependencies for your selected runtime backend; tmux is the reference default.

The familiar detects supported missing or outdated tools and offers their install or upgrade after you approve.
Backend-specific setup is linked in [Documentation](#documentation).

### Recommended harnesses

**Claude Code, Grok, and Pi are equal co-primary recommendations** for running the primary pondorb session, with `pi-signed` supported as Pi's distinct signed-wrapper identity.
Claude Code uses tracked Stop and StopFailure hooks for [tokenless watcher re-arm and rewake](docs/watcher-continuity.md#claude-stop-hook), including API-error turn ends, Grok uses background-notify wake cycles, and Pi uses its tracked primary watcher extension.
All three have verified turn-end guard paths when launched with their documented setup.
Pick whichever one matches your subscription and workflow.

Oh My Pi (`omp`), a Pi fork, is verified as a primary with the same extension-owned watcher model as Pi and a stronger turn-end guard: its blocking `session_stop` hook compels a continuation instead of requesting one.
Codex and OpenCode are also verified and supported as primary harnesses.
Codex uses bounded foreground checkpoints by default and offers a [model-free native Stop park](docs/configuration.md#codex-native-stop-park-configcodex-stop-park).
OpenCode uses a TUI plugin.
Cursor Agent CLI is verified as a primary too, using a tracked project-scope `.cursor/hooks.json` whose `stop` hook parks on the watcher between turns, closest in shape to Claude Code's.
Launch it with `--trust`, or none of its project hooks load; it also has no turn-end hook in headless `cursor-agent -p`, so run the primary session interactively.
Antigravity CLI (`agy`) is verified as a primary too, using a tracked project-local `.agents/hooks.json` whose Stop hook parks on the watcher between turns like Cursor's by default and offers an opt-in background rewaker (`config/agy-async`) so the session idles between turns like Claude Code's; see [its supervision protocol](docs/supervision-protocols/agy.md).

### Install and launch

```sh
gh auth login
git clone https://github.com/RobNel12/pondorb
cd pondorb
```

Then launch one of the co-primary harnesses; AGENTS.md takes over from there:

**Claude Code**

```sh
claude
```

**Grok**

```sh
grok --trust
```

**Pi**

```sh
pi
# or, when the signed wrapper is installed
FM_PI_HARNESS=pi-signed pi-signed
```

**Oh My Pi**

```sh
omp
# or, when starting from inside a Claude Code pane
FM_OMP_HARNESS=omp omp
```

Start `omp` with this checkout as its working directory: it auto-discovers the tracked `.omp/extensions/*.ts` files with no trust dialog, and naming them with `-e` as well would load each twice.

For Grok, `--trust` is needed once per clone so project hooks and the turn-end guard load; `/hooks-trust` inside Grok works too.
For Pi, approve the project trust prompt once per clone on first launch so the tracked `.pi/extensions/*.ts` files auto-load.
The `/calm` toggle on Pi, and on Claude Code behind its default-off early-access function-hooks flag, hides supported transcript chrome, including canonically classified Pondorb operational user rows, and uses a Calm-only animated working presentation, a wizard's barge drifting along the tower moat during active runs by default or, on Pi, the ambient spaceship that `config/calm-ship` selects, while preserving all model context and session data.
Calm changes only presentation, not the user-role delivery, ordering, authority, persistence, or exports of the operational inputs it hides.
The preference persists for the effective Pondorb home, and toggling it off restores ordinary rendering.
[Calm's current behavior and supported limits](docs/calm.md) are separate from its [version-scoped maintainer evidence](docs/calm-mode-feasibility.md).
Pi's `/supervision-model` command pins a cheaper model and a shallower reasoning effort for the supervision branch alone, from the eligible models and thinking levels Pi itself reports, and with no pin the branch normally follows your own conversation's model and effort; see the [configuration schema](docs/configuration.md#pi-supervision-branch-model-and-effort-configsupervision-branch-model-configsupervision-branch-effort).

### Talk to it

```sh
> hark, familiar! peer into my github project xyz, then fix the flaky login test and add dark mode

# your familiar checks its reagents (asking your consent before installing or upgrading anything),
# clones the project under projects/ and conjures two homunculi in the active backend.
# Minutes later:

  Wizard, the runes are clear - a PR awaits your review: https://github.com/you/xyz/pull/42
  (fix flaky login test - risk: low - CI green)

> so be it, merge it
```

### More backends

Setup guides for tmux (the default) and every other supported backend (herdr, zellij, Orca, cmux, Paseo, Rex, T3 Code, tern, hc) are linked in [Documentation](#documentation) below.

## How It Works

```
            you (the wizard)
                  │  chat: requests, decisions, "merge it"
                  ▼
 ┌─────────────────────────────────────┐
 │ 🔮 the familiar       (this repo)   │
 │ reads projects/ + pondorb routes    │
 │ writes guarded backlog/briefs/state │
 └──┬──────────────┬───────────────┬───┘
    │ backend sends / status files │
    ▼              ▼               ▼
 ┌──────────┐ ┌──────────┐    ┌──────────┐
 │ fm-task1 │ │ fm-task2 │ ...│ fm-taskN │  one visible task endpoint each
 │homunculus│ │homunculus│    │homunculus│  one autonomous agent each
 └────┬─────┘ └────┬─────┘    └────┬─────┘
     ▼            ▼               ▼
  treehouse worktree, Orca worktree, or isolated apprentice home
     │
     ├─ ship: project mode ► PR/local merge ► teardown
     │
     └─ scout: report at data/<id>/report.md ► decision inventory ► relay findings ► teardown
```

You chat with the familiar.
It routes each request to a homunculus in its own session endpoint and git worktree, supervises the tower with a zero-token event-driven watcher, and brings you finished PRs, approved local merges, or investigation reports.
Optional apprentices extend this to persistent local or whole-home remote apprentices, dispatch profiles let you steer which harness handles which task, and opt-in Relay lets the same tower answer public mentions.
`codex-app` is not a runtime backend yet; [docs/codex-app-backend.md](docs/codex-app-backend.md) owns the Codex App boundary.

Full architecture - the supervision engine, worktree isolation, apprentices, dispatch profiles, project modes, optional Relay, tower sync, and self-update - is in [docs/architecture.md](docs/architecture.md).

## Built-in skills

Pondorb ships these user-invocable built-in skills.
Claude and grok use the slash form shown here; codex uses the same names with `$`, such as `$afk`.

| Skill              | What it does                                                                                                                                  |
| ------------------ | -------------------------------------------------------------------------------------------------------------------------------------------- |
| `/afk`             | Enter away-mode supervision: Pi's in-process branch, a [supervision host](docs/configuration.md#supervision-host-configsupervision-host) beside the other primaries (on by default for Claude), or the daemon handles wakes while you step away; see the [away procedure](.agents/skills/afk/SKILL.md) for the posture and return contract |
| `/quiet`           | Keep routine wakes off main while staying and chatting; requested actions proceed now rather than waiting for your return. Where Pi's branch or an [attended supervision host](docs/supervision-host.md#quiet-mode) already does this, it only says so; otherwise it starts the quiet daemon, which stays active through ordinary chat until `/quiet off` |
| `/hark`            | Recap visible session events since the prior real wizard message plus visibly unanswered wizard decisions, then guide the wizard through any open decisions one at a time in agent-judged impact order; fall back to Scry when invoked as the session's first real wizard message |
| `/scry`        | Generate a concise four-section chat digest from bounded tower state, including registered remote-home ledgers and measured follow-up for owned contributions; use `/scry file` to also replace today's dated report in `data/`, and add `include PRs` for live GitHub enrichment |
| `/lavish-url <url> [--mobile]` | Capture an http or https page without URL credentials, public or local, into an annotatable Lavish review snapshot with `[Fix Layout]`, `[Update Text]`, and `[Mobile Bug]` chips and project-aware element labels; add `--mobile` for mobile emulation. Feedback returns as a notification and is filed to the backlog of the registered project that owns the site, or surfaced for a decision when the site's project is not certain |
| `/updatepondorb` | Guardedly update the running pondorb and its apprentices - fast-forward, or reconcile a redundant post-squash-merge divergence - then persist and restart every live apprentice successfully left on the target commit - including already-current homes - with an honest re-read nudge only when restart cannot be proven |
| `/inscribe`            | Sweep the session for uncaptured durable knowledge, persist the open work records this session knows are unfiled or now wrong, curate tiered startup memory with decay and cold archival, enforce each home's budget or surface the required decision, cascade to registered apprentices, and report what is safe to reset |

Scry invocation examples:

- `/scry` returns the fresh four-section digest in chat only.
- Owned-contribution follow-up comes from the cached coverage projection; `include PRs` remains the opt-in for repository-wide live PR enrichment.
- `/scry include PRs` keeps chat-only mode and opts into live PR enrichment.
- `/scry file` replaces today's `data/status-report-<YYYY-MM-DD>.md` from scratch and links it from the four-section chat digest.
- `/scry file include PRs` combines the dated report with live PR enrichment.

Agent-only reference skills live under `.agents/skills/` and are loaded by pondorb at the trigger points named in [`AGENTS.md`](AGENTS.md).

### Two-tier skill layout

Pondorb's skills live in two separate places with different audiences:

- `.agents/skills/` - agent-loaded skills (this section's table, plus pondorb's agent-only reference skills). Every one of these assumes a live pondorb home and is meaningless, or actively misleading, installed anywhere else, so each carries `metadata.internal: true` in its frontmatter. That flag hides them from installer discovery (tools like the [skills.sh](https://skills.sh) `npx skills add` installer) without affecting how pondorb itself loads them - frontmatter metadata is inert to the agent's own skill loader.
- `skills/` - public, installer-facing skills meant to be installed standalone into any project, independent of pondorb.
  Each one is a self-contained skill with no dependency on pondorb's paths, tools, or vocabulary.
  Today that is `skills/inscribe`, a generic session-knowledge-sweep skill that routes findings by explicit instruction first, then existing local conventions, then a private `.inscribe-notes.md` fallback, and curates tiered entries through decay, local archival, and user-approved on-demand offload proposals.
  It intentionally shares no code with the pondorb-internal `.agents/skills/inscribe` it is named after, so the two can evolve independently.

## Documentation

- [docs/architecture.md](docs/architecture.md) - maintainer architecture for the coven, supervision, worktrees, apprentices, and project modes.
- [docs/configuration.md](docs/configuration.md) - environment variables, `FM_HOME`, runtime backend selection, optional Relay and its X and Discord setup steps, trusted external process-event adapter setup, the files you set, and harness support.
- [docs/extension-bindings.md](docs/extension-bindings.md) - maintainer architecture for the narrow trusted external `process-event-adapter/1` package, binding, handshake, and evidence boundary.
- [docs/remote-apprentices.md](docs/remote-apprentices.md) - current setup, routing, transfer, recovery, and safety behavior for whole-home remote apprentices.
- [docs/calm.md](docs/calm.md) - current `/calm` behavior on Pi and Claude Code and its supported presentation limits.
- [docs/voice-relay.md](docs/voice-relay.md) - the optional spoken interface: setup on both machines, measured round-trip cost, what a spoken answer may read, and what this build does not do yet.
- [docs/tower-ledger.md](docs/tower-ledger.md) - the opt-in activity ledger outside tools can read to follow a home's tasks, and its record contract.
- [docs/wedge-alarm.md](docs/wedge-alarm.md) - configure the active alert for an away-mode escalation delivery that gets stuck.
- [docs/usage-warner.md](docs/usage-warner.md) - configure the opt-in local threshold warner for Claude usage windows.
- [docs/tmux-backend.md](docs/tmux-backend.md) - current setup and limits for the tmux reference backend.
- [docs/herdr-backend.md](docs/herdr-backend.md) - current setup, CI coverage, safety boundaries, and limits for the Herdr backend.
- [docs/zellij-backend.md](docs/zellij-backend.md) - current setup and limits for the experimental Zellij backend.
- [docs/orca-backend.md](docs/orca-backend.md) - current setup and limits for the experimental Orca backend.
- [docs/cmux-backend.md](docs/cmux-backend.md) - current setup, socket security, and limits for the experimental cmux backend.
- [docs/paseo-backend.md](docs/paseo-backend.md) - current setup, terminal-name routing, and limits for the experimental Paseo backend.
- [docs/rex-backend.md](docs/rex-backend.md) - current setup, auto-detection, block-id routing, the absence proof, and limits for the experimental Rex backend.
- [docs/t3code-backend.md](docs/t3code-backend.md) - current setup, sign-in, and limits for the experimental T3 Code backend.
- [docs/tern-backend.md](docs/tern-backend.md) - current setup, surfaces capture, native-state degradation, and limits for the experimental tern backend.
- [docs/hc-backend.md](docs/hc-backend.md) - current setup, task labels, and limits for the experimental hc (herdr-core) backend.
- [docs/codex-app-backend.md](docs/codex-app-backend.md) - the current blocked Codex App backend boundary and rollout contract.
- [docs/verification/runtime-backends.md](docs/verification/runtime-backends.md) - active maintainer verification for runtime backend guarantees.
- [docs/gerrit-forge-integration.md](docs/gerrit-forge-integration.md) - maintainer architecture for the forge axis: why change-shaped review is not a forge variant, the mode/forge/shape composition test, and where responsibility for forge mechanics sits.
- [docs/external-review-forge.md](docs/external-review-forge.md) - maintainer architecture for `forge=external`, where a review tool uploads its own snapshot: the no-push invariant and its three layers, the personal backup remote, and the accepted residual.
- [docs/gitlab-merge-watch.md](docs/gitlab-merge-watch.md) - maintainer verification for watching and merging GitLab merge requests on arbitrary instances.
- [docs/gerrit-change-watch.md](docs/gerrit-change-watch.md) - maintainer verification for watching Gerrit changes read-only, and why the merge path refuses one.
- [docs/forgejo-tea-integration.md](docs/forgejo-tea-integration.md) - maintainer verification for watching and merging Forgejo/Gitea pull requests via `tea`.
- [docs/turnend-guard.md](docs/turnend-guard.md) - the primary session's current "no turn ends blind" backstop, scope, loop safety, and compatibility limits.
- [docs/verification/supervision.md](docs/verification/supervision.md) - active maintainer verification for session-start, guard, continuity, and wedge integrations.
- [docs/supervision-protocols/](docs/supervision-protocols/) - rendered primary-harness watcher protocols for Claude, Codex, OpenCode, Pi and `pi-signed`, omp, Grok, Cursor, and unknown harness fallback.
- [docs/scripts.md](docs/scripts.md) - the `bin/` toolbelt reference.
- [docs/documentation-audiences.md](docs/documentation-audiences.md) - documentation audiences and the machine-checked placement boundary.
- [`AGENTS.md`](AGENTS.md) - the supervisor contract, role boundary, and routing index for conditional procedures.
- [CONTRIBUTING.md](CONTRIBUTING.md) - how to contribute, including the dev/test commands.

## Pulling upstream changes

pondorb is forked from [kunchenguid/firstmate](https://github.com/kunchenguid/firstmate) and makes no promise to track it; any file may diverge.
When an upstream change is worth having, it can be pulled by hand, already retold in pondorb vocabulary:

```sh
bin/fm-upstream-sync.sh            # fetch upstream, flavor it, merge it
git push origin HEAD upstream-flavored
```

The script fetches upstream `main`, runs [`bin/fm-pondorb-flavor.py`](bin/fm-pondorb-flavor.py) over a pristine copy, records the result on the `upstream-flavored` branch, and merges that branch into the current one, so only upstream's changes since the previous snapshot arrive.
Expect conflicts wherever pondorb has diverged; resolve them in pondorb's favor, `git commit`, then push.
Values other tools own stay as those tools expect, such as tasks-axi's `captain` hold kind and `secondmate:<id>` work homes.

## Contributing

Contributions are welcome - see [CONTRIBUTING.md](CONTRIBUTING.md) for the workflow, repo conventions, and how to run the tests.

## License

MIT - see [LICENSE](LICENSE).

## Star History

<a href="https://www.star-history.com/?repos=kunchenguid%2Ffirstmate&type=date&legend=top-left">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=kunchenguid/firstmate&type=date&theme=dark&legend=top-left" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=kunchenguid/firstmate&type=date&legend=top-left" />
   <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=kunchenguid/firstmate&type=date&legend=top-left" />
 </picture>
</a>
