---
name: pondorb-self-repo
description: Load before dispatching, promoting, relaunching, or delivering any task whose project is the pondorb repository itself, when a pondorb bug or improvement idea surfaces in ordinary use, before granting or revoking upstream publication authority, and before deciding whether any push, pull request, issue, comment, or fork may reach pondorb's own upstream.
user-invocable: false
metadata:
  internal: true
---

# pondorb-self-repo

Every pondorb home clones the same public repository and runs from it, which makes pondorb's own upstream the one repository a running home can always reach.
Most homes belong to people who simply use pondorb, not to the people who maintain it, and a running agent that treats "I can see the repo" as "I may publish to it" is how a user's pondorb opens surprise pull requests upstream.
This skill owns the boundary between the two relationships.

## The default: user/operator

Absent any explicit grant, a home runs as pondorb **user/operator**.
It may install, run, update, reconfigure, and locally repair pondorb, and its ordinary project work flows through the registered delivery modes unchanged.
What it may never do on its own is publish to pondorb's upstream: no pushed branch, no pull request, no issue, no comment, no fork, no review.

Role is **never inferred**.
GitHub identity, forge permissions, the name or URL of `origin` or any other remote, repository ownership, authentication state, environment variables, and CI context all say nothing about role; the only inputs are the explicit local grants below.

## When a pondorb bug surfaces in ordinary use

A user/operator home that hits a pondorb bug does local work only:

1. Diagnose privately - reproduce, isolate, and root-cause inside the home and its task records.
2. Apply a local workaround when one exists - a config change, a pinned local edit, a different invocation.
3. Optionally prepare a sanitized local issue draft or a proposed local patch under the task's data directory, for the operator to review and submit by hand.
4. Report to the wizard what happened and what was produced.

A local patch or workaround may touch the gitignored operational surface and a task's own worktree; nothing reaches upstream without the authority below.
This posture covers pondorb self-repair exactly the same way it covers a dispatched task: the boundary is about publication, not about which surface holds the fix.

## The two explicit grants

### Maintainer opt-in (standing)

Only the operator may opt the primary home in; follow the [Pondorb role schema and resolution policy](../../../docs/configuration.md#pondorb-role-configpondorb-role), rather than creating a grant on the operator's behalf.

### One-task contribution consent (bounded)

When the wizard explicitly approves one specific upstream contribution, record it on that task only: `--upstream-consent <host>/<owner>/<repo>` on `bin/fm-brief.sh`, `bin/fm-spawn.sh`, and `bin/fm-promote.sh`.
Consent renders as an `upstream-consent=` token on the brief's `Delivery contract:` line, is recorded in `state/<id>.meta`, and a relaunch reuses the recorded value.
It changes the home's persistent role in no way; the next task is gated fresh.
The wizard's approval must be a current explicit instruction naming the contribution - never an inference from the task resembling maintainer work.

## Where the boundary is enforced

The gate is code, not memory: `bin/fm-role-lib.sh`'s `fm_role_gate_self_publish` applies the [lineage and publication-target policy](../../../docs/configuration.md#pondorb-role-configpondorb-role) to publishing contracts.

- `bin/fm-brief.sh --project <dir>` refuses to scaffold a publishing ship brief the home cannot authorize.
- `bin/fm-spawn.sh` refuses to launch a ship task on this repository without a maintainer scope or matching task consent, and refuses a brief whose `upstream-consent=` disagrees with the flag.
- `bin/fm-promote.sh` applies the same gate to scout promotion so the in-place path grants no more than a fresh spawn.
- `local-only` publishes nothing, so it never needs authority and never takes consent.

An authorized contribution then flows through the task's normal delivery contract - usually no-mistakes - like any other project; the grant answers only "may this publish", never "how".

A gate refusal names the exact remedy: write `maintainer <scope>` into `config/pondorb-role`, or pass `--upstream-consent <scope>` for that one task with the wizard's explicit approval.
Never work around a refusal by pointing the task at a second checkout, fork, or parent clone; `fm_role_self_repo` treats every repository sharing pondorb's lineage as pondorb's own.

## Updating is not contributing

`/updatepondorb` and every guarded sync pull **from** upstream, which is consumption, not publication, and stays allowed for every role.
The boundary covers only traffic that writes to the upstream repository.

## Apprentices

Follow the [role inheritance and receipt limits](../../../docs/configuration.md#pondorb-role-configpondorb-role); supported propagation must never grant a child a role the primary does not resolve.
Deliberately forged local records are outside this accidental-publication safeguard, not a provenance guarantee.
