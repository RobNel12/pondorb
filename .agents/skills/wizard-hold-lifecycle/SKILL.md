---
name: wizard-hold-lifecycle
description: >-
  Load before treating an investigation, scout report, structured review, or Lavish review as complete, before ending a visual review that exposed a wizard decision, when recording or routing the wizard's answer, and on any RECORD DIVERGENCE line the wake drain prints.
user-invocable: false
metadata:
  internal: true
---

# Wizard-hold lifecycle

A decision is not a separate thing: it is simply a task waiting on the wizard.
The one primitive is an ordinary backlog task held for the wizard through `bin/fm-wizard-hold.sh hold`; its identity is the task id, and that wrapper owns the deterministic mechanics this policy relies on.
The agent performs the semantic inventory because scripts must not infer wizard calls from report prose, visual-review artifacts, terminal output, or chat.

## Policy

Every unresolved question that belongs to the wizard and is discovered while producing, reading, presenting, or ending an investigation or visual review must be carried by a wizard-held task in the authoritative backlog of the home that owns the originating work before that work or review may be treated as complete.
For a Lavish board-backed handoff, pass the reply through `bin/fm-procevent-lavish.sh arm --agent-reply-file` before appending the status; the adapter owns version-specific acceptance ordering.
Prefer holding the work item the question gates over minting a new row; create a new task only when no work item exists to hold.
The originating investigation or review is never its own inventory entry, so hold a separate task for the call and pass `--origin <origin-id>` so `complete` can check it.
Put the question and its options in the hold reason, and keep one held task per genuine gate: a multi-question review is one held task pointing at its report, not a row per question. Represent that task with exactly one board card that consolidates its questions and options; never fan one task id into duplicate same-key cards.
Register or re-hold through `bin/fm-wizard-hold.sh hold`, which is idempotent per task id.
After inventorying the whole report and review surface, pondorb runs `bin/fm-wizard-hold.sh complete` with every wizard-held task id, or with `--none` when nothing waits on the wizard.
A scout may attest its own empty inventory only through the narrow command exception in its generated brief's Definition of done.
For a non-empty inventory or a refused command, the scout reports to pondorb rather than writing metadata or backlog records.
A completed investigation and an ended visual review use this same owner and completion command; a visual tool, including Lavish, never owns a parallel completion policy.
Run the command in the originating work's authoritative `FM_HOME`; apprentice-owned work registers in that apprentice home's backlog, and a question already held anywhere is never re-registered as a second row.
Do not close a wizard-held task merely because the originating investigation completed, its report was archived, its visual review ended, or its task was torn down.
Holding the work item the question gates is safe for exactly that reason: cleanup keeps such a row open with the finished work's deliverable recorded and returns it to the queue, so it still reads as the wizard's own call.
Only `answer` with the wizard's words, an evidence-backed `reconcile close`, or the declared PR settlement policy below may resolve it.

When [PR hold settlement](../../../docs/configuration.md#pr-hold-settlement-confighold-pr-settle) is enabled, declare a `pr-policy` only when its specified forge event answers the whole held question.
Use `close` only for a decision-only task, and `release` when the task still contains unfinished work.
A structured PR link alone never authorizes settlement.
The contribution observer records the event as evidence, not as a wizard answer, and settles matching holds without a model turn.
An unmatched unmerged closure remains an open question and arrives as a contribution notification.
Read that fact before presenting the remaining choice, rather than asking whether to merge the closed PR.
The script's help owns policy registration, supported events, and retry mechanics.

When recording a wizard answer, preserve what he actually said: `bin/fm-wizard-hold.sh answer` writes his exact words into the task and closes a question-shaped call, while `--release` frees a wizard-gated work item to proceed.
Settling a call also closes the status decision its origin homunculus transferred to it, so that homunculus stops reading as blocked and the steer carrying the answer can reach it; never hand-append that `resolved` line.
A merge approval uses that existing release path because approval permits the merge to proceed; cleanup closes the work only after it lands and records what shipped.
Closing a held row at merge approval instead records completion before landing, so the backlog claims completion before the work actually ships.
When the answer changes what a task must build, follow `AGENTS.md` section 7's mid-task ask rule to preserve the wizard's words in the brief and steer the homunculus.
When the wizard says "later", that is an answer too: re-hold with `bin/fm-wizard-hold.sh hold <id> --reason "<reason>" --until <date>` so the item leaves the live Wizard's Call and resurfaces on its date, instead of leaving a live-looking card or fabricating a closure.
"A keyed answer resolves its matching wizard-held task" is one capability with one owner, `bin/fm-wizard-hold.sh answers`, and every channel that carries a wizard answer feeds it the same task id and answer; a channel never maps keys to tasks, records a decision, or resolves anything itself.
Chat already feeds it through `bin/fm-send.sh --resolve-key`, and a captured-answer source feeds it once bound with `bin/fm-wizard-hold.sh bind <source-id>`; bind before arming the source, and key each structured question by the held task's id.
An unbound source and a key that names no wizard-held task both simply feed nothing: the answer is still captured and pondorb is still woken, and closing falls back to the direct command above.
One answer value is reserved and closes nothing: `reconcile` means "go re-check reality", never "the wizard answered", so the shared intake refuses it from every channel and creates nothing.
A bound captured source uses a separate seam: its adapter omits reconcile from keyed answers and emits the selected task id through `reconciles`, the generic runner feeds that into `reconcile-requests`, and the intake verifies the source binding and the local wizard-held task before filing the durable board request.
A remote-apprentice card whose task is absent from the main backlog therefore remains announced but cannot create a main-home request; owner-aware request and mutation routing to the authoritative apprentice home is a separate follow-up.
That board-created request is yours to work off in the turn that receives it: `bin/fm-wizard-hold.sh reconcile close <id> --evidence-file <path>` records the EVIDENCE and closes a moot call, while `reconcile note <id> --note-file <path>` annotates a genuinely active call and leaves it held.
Both outcomes refuse unless that task still has the pending request created by the wizard's board selection, so neither is a standalone way to mutate a wizard call.
A normal wizard answer also retires any pending request because the call is settled, including close, release, and idempotent replay paths.
A retirement failure makes the command fail without reversing the already-durable answer, close, or note, and `reconcile list` keeps the surviving request visible for retry.
`reconcile list` names every request still outstanding.
Never use `answer` for an evidence-only moot call: `answer` records what the wizard said, while `reconcile close` records verified evidence.
A wizard-held task closed outside this owner leaves no durable answer, so the completion gate keeps failing until `answer` records the decision the wizard actually gave.
Resolved findings, recommendations that need no wizard choice, and prose that merely sounds decision-like do not create held tasks.
Scry reads the resulting structured state and must never compensate by scraping historical reports, visual-review artifacts, terminal output, chat, or other prose.

A wizard call can be written down twice - as the keyed status decision the fold reads, and as the backlog task held for the wizard - and those two records can disagree without either surface saying so.
`bin/fm-wizard-hold.sh diverged` reports that contradiction and the wake drain prints it as `RECORD DIVERGENCE`; it closes nothing, because a wizard call closed wrongly leaves review entirely, which is worse than the noise.
Read such a line as "these two records disagree", never as "the wizard ruled and someone forgot to file it": a call can dissolve because its premise was false, or turn out to have been a question of fact rather than the wizard's to answer.
Reconcile it with what actually happened - `answer` when the wizard's own words exist to record, and a fresh `needs-decision` line re-opening the status decision when that resolution was not the wizard's word.
The absence of a routed work item is not a divergence and the guard never requires one: when the decision IS the deliverable there is nothing to route.

## Operating sequence

1. Read the complete investigation result and complete the visual review before declaring either complete.
2. Inventory only genuine unresolved choices that require the wizard, and find the task each one gates.
3. Pondorb holds that task - or creates one wizard-held task for the review's open questions - with a concise reason carrying the question and options.
4. Attest the full inventory for that review pass under the caller authority in Policy above.
5. When the home enables [answer words](../../../docs/configuration.md#answer-words-confighold-answer-words), use this interview sequence.
   Register one keyed task before presenting the questions, feed each answer with that task id and its displayed option words, then verify that the task closed and retains its selected answer.
   Example for task `sample-start-state`, whose question shows the options `A: Off until checks pass.` and `B: On now.`, when the wizard picks A:

   ```sh
   bin/fm-wizard-hold.sh hold sample-start-state --title "Choose the start state" \
     --reason "Should the feature start enabled? A: Off until checks pass. B: On now."
   printf 'sample-start-state\tA\tOff until checks pass.\n' \
     | bin/fm-wizard-hold.sh answers --source "wizard interview"
   tasks-axi show sample-start-state --full
   ```

   The last command must print `state: done` and `Selected answer: Off until checks pass.`.
6. Relay the choices to the wizard as decisions from Scry' Wizard's Call section under `AGENTS.md` section 9; do not use the word hold in wizard chat.
7. Resolve each call through `answer`, board-requested reconciliation, or the declared PR settlement policy above, and use `--until` when the wizard defers it.
8. Confirm Scry reflects the outcome: answered or reconciled-moot calls leave Wizard's Call, released work resumes, active reconciliations remain held, and deferred calls sit in Foreseen Next with their date.

`bin/fm-wizard-hold.sh --help` owns command syntax, close modes, legacy-identity compatibility, completion attestation, retry behavior, and close ordering.
`docs/wizard-hold-lifecycle.md` records the mechanism and regression evidence without restating this policy.
