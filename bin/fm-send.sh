#!/usr/bin/env bash
# Steer a task by durable record: write the message into the task's steering
# inbox and ring a constant doorbell through its backend endpoint, best-effort.
# Usage: fm-send.sh <target> [--resolve-key <key>]... [--fire-and-forget <delivery-id>] <text...>
#        fm-send.sh <local-apprentice> --no-reply <delivery-id> <text...>
#        fm-send.sh <apprentice> --withdraw-reply <corr-id> <reason...>
#   <target> may be an exact task id, a legacy fm-<id> task label resolved
#   through this home's state/<id>.meta, or an explicit well-formed backend
#   target. fm-send refuses unresolved guesses rather than falling back to a
#   tmux window search, because a "successful" send to the wrong endpoint is
#   worse than a loud failure.
# The text must be nonempty: an empty or whitespace-only message is refused
# before anything is marked, recorded, or submitted, because an empty marked
# apprentice request delivers only marker and correlation bytes and leaves the
# parent waiting on a reply to nothing.
# Special keys instead of text: fm-send.sh <target> --key Enter
# Key support is backend-specific: tmux/herdr support Escape, Enter, and C-c;
# Orca supports Enter and C-c only; T3 Code maps Escape and C-c to a native
# turn interrupt and treats Enter as a no-op.
# A key is refused, with nothing sent, while the target shows Claude's
# bypass-permissions warning or workspace-trust dialog, where it would close
# Claude.
#
# Two data planes:
#
# INBOX - the default for text to a task recorded in this home, local and
# remote alike. The message is appended as a durable sequenced record under
# the task's steering inbox (newlines are legal) - state/<id>.inbox/ for a
# local task, or the remote home's host-local inbox reached through fm-on.sh
# for a remote apprentice - and the endpoint receives only one short constant
# self-describing doorbell, best-effort. Pane backends type its line plus Enter;
# T3 Code starts one native turn. The durable record IS
# the delivery, so the record's fate alone governs the exit: 0 = the steer is
# durably sent (recorded); nonzero = nothing was confirmed delivered and a
# resend is appropriate (unresolvable target, an endpoint that cannot be
# locked and revalidated or that retired or changed, an unwritable record, a
# failed or lost remote transport) or a decision-close append failed after
# delivery (the error then carries the exact manual close). The remote enqueue
# is idempotent: the remote leg deduplicates an exact re-run of the same
# request onto the existing record (bin/fm-task-inbox-lib.sh), so after a lost
# transport (ssh exit 255, completion unknown) fm-send retries the same leg
# once itself. For an ordinary reply-bearing request, a later re-run is
# idempotent only through the printed FM_PENDING_REPLY_EXISTING_CORR=<corr>
# command: it preserves the same correlation, body, and record, while a plain
# re-run mints a new correlation and delivers a separate record. An explicit
# fire-and-forget request instead retries with its same caller-supplied delivery
# id. A still-unconfirmed reply-bearing request keeps its reply expectation
# preserved for the record that may have landed.
# Pending-reply bookkeeping trouble after a durable enqueue NEVER exits
# nonzero: with the recovery marker stored the watcher reconciles it silently,
# and with both the commit and the marker lost the send prints a distinct
# "reply-tracking-degraded (steer delivered, do not resend)" warning instead,
# because a resend-inviting status there would duplicate a delivered
# instruction. There is no delivered-unconfirmed
# outcome on this plane: "did the doorbell land" is no longer the question -
# "was the message acted on" is, and that is answered asynchronously for an
# ordinary record by the worker's acknowledgement move into handled/.
# bin/fm-task-inbox-lib.sh owns the record format, doorbell line, and retry and
# escalation policy for ordinary and fire-and-forget records.
# On pane backends, the composer pre-check before the ring is ADVISORY only: when
# the composer visibly holds pending text the ring is skipped with a notice and
# the watcher re-rings an ordinary record later; no composer verdict is
# delivery proof on this plane, and a failed ring never fails the send. Every
# ring outcome other than a rung doorbell is named on stderr, including a
# terminal that refuses the ring because it reports it is blocked waiting on
# input (fm_task_inbox_ring owns the outcomes).
#
# TYPED - the LOCAL text submitted directly instead of through the inbox. On a
# pane backend, a harness-native invocation (a leading "/", or a leading "$" to
# a codex target) must reach the harness's own parser. An explicit backend
# target names an endpoint, not a task, so it stays on this plane even when
# local metadata happens to match it (the same boundary that keeps it unmarked
# and outside --resolve-key). Pane backends type the literal text ONCE, then
# retry Enter without retyping; T3 Code starts one native turn. Typed-plane exit
# contract: 0 = submit confirmed; 3 = the text reached the live endpoint and
# submission was attempted, but the read-back stayed unconfirmed, or an API
# backend's outcome is unproven: a lost reply or an error that can follow a
# commit (verify the endpoint
# before any resend, and never submit blindly; docs/t3code-backend.md owns
# T3 Code's request-id retention and retry policy; a marked request's
# pending-reply expectation stays armed because this outcome is not a proven
# failure); any other nonzero = the send failed and nothing may be assumed
# delivered. Submission dispatches through the target's recorded backend; the
# tmux adapter shares its composer/submit core with the away-mode daemon via
# bin/fm-tmux-lib.sh. Tune with FM_SEND_RETRIES (default 3; agy typed targets
# default to 20 for agy's late busy render) / FM_SEND_SLEEP (0.4). Slash
# commands, and codex `$...` skill invocations resolved through harness meta,
# get a longer pre-Enter settle so completion popups do not swallow Enter.
# A remote apprentice target has no typed text plane at all:
# every remote text steer rides the inbox (a marked apprentice request already
# reaches the harness as marker-prefixed chat rather than a parser command, so
# routing a remote "/..." or "$..." through the record changes nothing the
# parser would have seen); only --key still crosses to the remote endpoint.
#
# Stage-1 compatibility boundary: classification uses the original pre-marker
# text, but apprentice marking still precedes every typed submission. Therefore
# a marked parser-native apprentice invocation intentionally reaches the harness
# as marker-prefixed chat rather than executing as a parser command. This is a
# pre-existing interaction retained for byte compatibility in this local-inbox
# stage; do not move the marker behind the invocation or omit it here. Follow-up
# fm-send-apprentice-harness-invocation-r1 owns that behavior.
#
# From-pondorb marker: when the resolved target is a task selector whose meta
# records kind=apprentice, the message uses the live-charter-compatible
# from-pondorb carrier owned by bin/fm-operational-input.sh so the apprentice
# routes its reply via its status file or a status-pointed doc instead of
# stranding it in chat the main pondorb never reads. On the inbox plane the
# marker travels verbatim inside the recorded body. A homunculus/scout target,
# an explicit backend-target escape-hatch target, and the --key path are never
# marked - their behavior is unchanged.
#
# Parent-owned pending-reply expectation: every newly marked apprentice request
# except an explicit --fire-and-forget or --no-reply delivery receives a privacy-safe
# correlation id and a durable parent record under state/pending-replies/ before
# delivery (bin/fm-pending-reply-lib.sh). Delivery
# success and reply success are separate facts: delivery never resolves the
# expectation. On the inbox plane the durable enqueue IS delivery to the task's
# record, so the expectation is marked delivered at enqueue time; when that
# bookkeeping commit fails after its durable recovery marker is stored, the
# send remains successful and watcher reconciliation owns the repair, and when
# the commit and marker are BOTH lost the send still remains successful with a
# reply-tracking-degraded warning naming the expectation an operator must
# inspect (it can no longer reconcile or escalate on its own). Only a
# failed enqueue discards the expectation. On the typed plane an unconfirmed submit (exit 3) keeps
# it armed rather than dropping it, and only a proven send failure discards it.
# Set FM_PENDING_REPLY_EXISTING_CORR=<id> when re-sending a recovery request
# for an already-open expectation so a second record is not created. Direct
# unmarked wizard input never creates one. A marked apprentice instruction
# sent with --fire-and-forget <16-hex-delivery-id> uses the same inbox transport
# without creating a reply expectation; its delivery id makes uncertain retries
# idempotent while allowing a later identical instruction to be distinct.
# --no-reply <16-hex-delivery-id> drops only the reply expectation: it carries
# the same delivery id with the same idempotence, but writes an ordinary inbox
# record, so the watcher re-rings and escalates it like any other unread steer.
# That ladder is local, so a remote apprentice is refused before anything is
# sent.
#
# Withdrawing a routed request: --withdraw-reply <corr-id> <reason...> sends
# nothing. It settles that one delivered or undelivered reply expectation of
# the named apprentice as withdrawn, under the record's own lock, naming this
# supervision actor and the reason, and appends one audit line to the
# apprentice's parent status log that also closes the request's escalation
# decision if one is open (bin/fm-pending-reply-lib.sh owns the operator
# settle). It is the supported way past a request the mate will never answer,
# such as before retiring an apprentice that cannot run; nothing is withdrawn
# implicitly. A request already resolved is reported and left unchanged, and a
# correlation the apprentice does not own refuses.
#
# Remote apprentice delivery: the send crosses fm-on.sh to a host-local leg
# (bin/fm-remote-apprentice-control.sh cmd_send_stdin) that writes the message as a
# durable record into the remote home's steering inbox and rings the remote
# doorbell, best-effort. The message body travels on the leg's stdin, never as
# an SSH exec argument, so its size is not bounded by remote argv limits; the
# distinct send-stdin verb makes an older remote code root reject the call
# with a usage error instead of misreading the mode word as the body.
# The remote record is the delivery, exactly as it is
# locally: leg exit 0 means durably recorded (fm-send then exits 0, marks the
# pending-reply expectation delivered, and closes any --resolve-key
# decisions), and any real remote failure fails loudly with the remote leg's
# own stderr attached. Transport loss (ssh exit 255) means completion unknown,
# so fm-send retries the identical leg once - safe because the remote write
# deduplicates the same request onto the same record - and a still-lost
# transport exits nonzero while preserving a reply-bearing marked request's
# expectation, since the record may have landed. Its error prints the exact
# FM_PENDING_REPLY_EXISTING_CORR=<id> resend command that preserves the body
# and makes a later remote enqueue deduplicate onto that same record. An answer
# that only settles pending-reply keys has no such correlation, so its printed
# resend repeats the same command without that variable. An unconfirmed
# fire-and-forget request exits 3 and names the same delivery id to retry.
# Every remote transport attempt is bounded by FM_SEND_REMOTE_BUDGET
# seconds (default 30, and any override must be a positive integer): a bound
# hit is completion-unknown and exits through this same unconfirmed contract
# instead of waiting out a busy remote queue.
# The remote host runs no re-ring ladder of its own: a swallowed ordinary
# doorbell surfaces through the parent's pending-reply recovery and escalation,
# whose recovery request re-rings the remote doorbell when it is enqueued;
# fire-and-forget delivery deliberately arms neither mechanism. Internal
# semantic callers may set FM_SEND_EXPECTED_SPAWN_GEN or
# FM_SEND_EXPECTED_REMOTE_HOST to require that sampled identity to still match
# during the final locked remote-route validation; unset or empty guards do not
# change ordinary sends.
#
# Decision closure (answerer-closes): pass --resolve-key <key> (repeatable,
# before the message) when this send answers an open keyed needs-decision: or
# blocked: record in the target task's state/<id>.status. fm-send itself
# appends the closing resolved line to that status file, so the wizard-facing
# OPEN DECISIONS record closes at answer time and never depends on the busy
# worker writing a matching resolved line. For ordinary keys the payload is
# "resolved [key=<key>]: answered: <capped excerpt>" before the emission-time
# handling owned by bin/fm-classify-lib.sh. A reserved key
# (pending-reply-* today; bin/fm-classify-lib.sh's reserved-key guard) is
# closed with the owning library's vocabulary note
# (fm_pending_reply_close_note_for_key / fm_pending_reply_resolved_note), so
# the fold actually drops it; a bare answered: note is not a reserved-key
# transition and is never written for those keys. Closing a pending-reply-<corr>
# key also settles that routed request as answered by the operator (one whose
# delivery was never confirmed can still be resent under its own id, which
# reopens it; bin/fm-pending-reply-lib.sh's operator settle note), and an answer
# that names only such keys is delivered without a new reply expectation, under
# a delivery= token naming the requests it settles; one
# that also answers an ordinary key keeps its ordinary expectation. Such a key
# is refused together with FM_PENDING_REPLY_EXISTING_CORR, which resends a
# request still awaiting its reply. If this send cannot produce
# a note the guard will accept, or the structural key would be lost to the
# status-line cap, it refuses before sending and names the cause rather than
# exiting 0 on a silent no-op. A key nothing owns refuses the same way, for the
# same reason: delivering an answer this send cannot close would leave the
# decision open behind an answer the operator believes settled it. That refusal
# never costs the message - it lists the keys the status log still holds open and
# prints the resend commands with the message quoted back verbatim. The keyed
# resend leaves an explicit <key> placeholder for the operator to replace, even
# when only one key is open, so an answer cannot be redirected to an unrelated
# decision. Every named key is checked before refusing: the refusal names each
# refused key, and the keyed resend keeps every accepted key in the operator's
# order with a placeholder in each refused key's position, so the corrected
# resend closes all of them. It is printed even when the status log holds
# nothing open, because a key transferred to a wizard-held task is answerable
# through that other ledger alone; the status log's own emptiness is stated as
# the emptiness of that FILE, never as a claim about the task. The plain resend
# delivers the message without closing any decision. After a delivered close it
# also re-folds and fails loudly if the named key is still open. On the inbox plane
# the close happens at ENQUEUE time, because enqueue is durable delivery to
# the task's record; the worker reading the answer late is covered by the
# acknowledgement re-ring ladder. On the typed plane it still waits for the
# confirmed submit. The close is a LOCAL append for every target kind -
# homunculus, scout, local apprentice, and remote apprentice alike - because the
# open-decision ledger fm-wake-drain folds lives in this home's own state dir
# (a remote mate's escalations reach it through the parent-replies ingest);
# only the answer message crosses the backend or remote transport.
#
# Answering a decision is the gate-answer path and is main-owned while
# attended: when any named key is an open needs-decision or a wizard-held task
# (a blocked: key is ordinary steering and stays lease-guarded only), the Pi
# supervision branch is refused outright, exactly as its prompt promises. While
# the away-posture record exists main is parked and that one refusal relocates
# to the branch (contract: bin/fm-lease-lib.sh); which findings pondorb may
# decide at all remains ask-user-authority's judgment for either actor.
#
# Chat is also a channel that carries keyed wizard answers, so the same flag
# feeds bin/fm-wizard-hold.sh's one keyed-answer intake for any key that names
# a wizard-held task in this home - the key as a task id itself, through
# the legacy `<task>-decision-<key>` identity for pre-collapse rows, or through
# the single call the key's `wizard-held` transfer names (fm_send_hold_resolved_id
# below owns the lookup). fm-send
# closes nothing itself; it hands the intake `<task-id>\t<answer>\t<label>`
# exactly as every other channel does, and the intake owns what that means.
# This is what lets an answer reach a decision that has already been
# transferred from the live status log to its durable wizard-held task, which
# the status ledger alone can no longer close.
#
# Each named key must therefore currently be open in ONE of the two ledgers: open
# in this home's status log per status_open_decisions (bin/fm-classify-lib.sh), or
# a still-open wizard-held task resolved as above. A key in neither is refused
# before sending, so a mistyped key cannot deliver an answer while silently
# orphaning the decision. A failed or unconfirmed send never closes a key; a
# delivered answer whose closing append fails exits nonzero with the exact
# manual close command, leaving the decision open to re-surface (the safe
# direction). A send without the flag never closes anything: a routine steer,
# working:, or done: event still cannot clear a wizard decision. The flag is
# refused with --key, with an explicit backend target (no task ledger in this
# home), and with an empty message.
#
# After a successful TYPED-plane submit fm-send pauses FM_SEND_SETTLE seconds
# (default 1, 0 disables) before returning: submit confirmation only proves the
# text was accepted, but the harness needs a beat to spin up the turn before its
# busy footer appears, so an immediate peek would otherwise see the stale idle
# pane. The pause is typed-plane-only; the inbox plane, the shared submit core
# (used by the away-mode daemon, which only needs "submitted"), and the --key
# path do not pay it.
set -eu

# Print the header comment as usage before any FM_HOME check or target
# resolution, so the contract this header owns is reachable through --help.
case "${1:-}" in
  --help)
    awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "${BASH_SOURCE[0]}"
    exit 0
    ;;
esac

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"

# shellcheck source=bin/fm-gate-refuse-lib.sh
. "$SCRIPT_DIR/fm-gate-refuse-lib.sh"
# Fail closed before any tower mutation: a no-mistakes gate agent must never steer
# a homunculus (see bin/fm-gate-refuse-lib.sh).
fm_refuse_if_gate_agent

if [ -z "${FM_HOME+x}" ] || [ -z "${FM_HOME:-}" ]; then
  echo "error: FM_HOME is not set; fm-send refuses to resolve targets without an explicit pondorb home" >&2
  exit 1
fi

STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
if [ ! -d "$FM_HOME" ]; then
  echo "error: FM_HOME '$FM_HOME' is not a directory; fm-send cannot resolve this home's state" >&2
  exit 1
fi
if [ ! -d "$STATE" ]; then
  echo "error: state dir '$STATE' is missing; fm-send cannot resolve targets for FM_HOME '$FM_HOME'" >&2
  exit 1
fi

# Pending replies load the backend, marker, classifier, and timeout helpers.
# Reuse those imports before loading the control and inbox helpers.
# shellcheck source=bin/fm-pending-reply-lib.sh
. "$SCRIPT_DIR/fm-pending-reply-lib.sh"
# shellcheck source=bin/fm-control-lib.sh
. "$SCRIPT_DIR/fm-control-lib.sh"
# shellcheck source=bin/fm-line-cap-lib.sh
. "$SCRIPT_DIR/fm-line-cap-lib.sh"
# shellcheck source=bin/fm-wake-lib.sh
. "$SCRIPT_DIR/fm-wake-lib.sh"
# shellcheck source=bin/fm-task-inbox-lib.sh
. "$SCRIPT_DIR/fm-task-inbox-lib.sh"

FM_GUARD_CONTINUE_LINE='This is a supervision warning only; the requested message WILL still be sent.' "$SCRIPT_DIR/fm-guard.sh" || true

fm_send_id_from_meta() { # <meta-file>
  local base
  base=${1##*/}
  printf '%s' "${base%.meta}"
}

# fm_send_clear_after_interrupt: muse RESTORES the interrupted prompt back into
# the composer when Escape cancels a turn, as real bright text (verified: fg
# 38;2;204;211;219, luminance ~210, muse 0.1.0-R708.1), not de-emphasised ghost
# text. Classifying that as pending input is correct - the text really is
# unsubmitted - but leaving it there means the NEXT steer types onto the end of
# it and submits both as one garbled message. Ctrl-U clears the composer
# (verified), so the interrupt is not complete until it has been sent. A failed
# clear is loud rather than silent, because the alternative is a corrupted steer.
# WHICH adapters need that clear, and which key clears them, comes from the one
# control-plane capability table (bin/fm-control-lib.sh) rather than a second
# copy here - the same table bin/fm-control.sh's interrupt verb reads.
fm_send_clear_after_interrupt() { # <key>
  local key=$1 family clear
  [ "$key" = Escape ] || return 0
  family=$(fm_control_harness_family "$TARGET_HARNESS") || return 0
  clear=$(fm_control_interrupt_clear_key "$family") || return 0
  [ -n "$clear" ] || return 0
  [ "$TARGET_BACKEND" != remote ] || return 0
  if ! fm_backend_send_key "$TARGET_BACKEND" "$T" "$clear" "$EXPECTED_LABEL"; then
    echo "error: Escape reached $T, but the $TARGET_HARNESS composer could not be cleared; it still holds the restored prompt. Clear it before sending the next message." >&2
    return 1
  fi
}

fm_send_normalize_key() { # <key>
  case "$1" in
  Escape | escape | Esc | esc) printf '%s' Escape ;;
  *) printf '%s' "$1" ;;
  esac
}

fm_send_record_interrupt() { # <key>
  local key=$1 id gen
  [ "$key" = Escape ] || return 0
  case "$TARGET_HARNESS" in claude*) : ;; *) return 0 ;; esac
  [ -n "$TARGET_META" ] || return 0
  id=$(fm_send_id_from_meta "$TARGET_META")
  [ -f "$STATE/$id.busy-gen" ] || return 0
  gen=$(fm_meta_get "$TARGET_META" busy_gen)
  if [ -n "$gen" ]; then
    "$FM_ROOT/bin/fm-busy-event.sh" apply "$STATE" "$id" idle \
      --gen "$gen" --source fm-interrupt --event interrupt
  else
    "$FM_ROOT/bin/fm-busy-event.sh" apply "$STATE" "$id" idle \
      --current-gen --source fm-interrupt --event interrupt
  fi || {
    echo "error: key '$key' reached $T, but the Claude interrupt state could not be recorded for $id" >&2
    return 1
  }
}

fm_send_meta_for_key_value() { # <state-dir> <key> <value>
  local state=$1 key=$2 value=$3 meta got
  for meta in "$state"/*.meta; do
    [ -e "$meta" ] || continue
    got=$(fm_meta_get "$meta" "$key")
    [ "$got" = "$value" ] || continue
    printf '%s' "$meta"
    return 0
  done
  return 1
}

fm_send_count_colons() { # <string>
  local s=$1 no_colons
  no_colons=${s//:/}
  printf '%s' $((${#s} - ${#no_colons}))
}

# When an explicit outside-home target has no recorded harness, detect kiro
# from the live pane's foreground process group so the kiro-only composer
# rules apply (fm_composer_kiro_scope). The live e2e guard owns why this
# reads the foreground group through fm-harness.sh ancestry rather than
# #{pane_current_command}: a toolbox wrapper can rename the tmux field
# while comm still reads kiro-cli. Any other (or unreadable) process leaves
# TARGET_HARNESS empty, which is the pre-kiro default and keeps the
# non-kiro typed path - including the unknown-harness `$` settle - unchanged.
fm_send_detect_kiro_from_live_target() {
  local pid verdict
  [ -n "$TARGET_HARNESS" ] && return 0
  [ "$TARGET_BACKEND" = tmux ] || return 0
  [ -n "$RESOLVED_TARGET" ] || return 0
  fm_backend_source tmux || return 0
  while IFS= read -r pid; do
    [ -n "$pid" ] || continue
    case "$pid" in *[!0-9]*) continue ;; esac
    verdict=$("$SCRIPT_DIR/fm-harness.sh" ancestry "$pid" 2>/dev/null || true)
    [ "$verdict" = "comm kiro" ] || continue
    TARGET_HARNESS=kiro
    return 0
  done <<EOF
$(fm_backend_tmux_foreground_pids "$RESOLVED_TARGET" 2>/dev/null || true)
EOF
}

fm_send_resolve_target() { # <raw-target>
  local raw=$1 meta pane_meta target backend assumed colons id session hint

  RESOLVED_TARGET=""
  TARGET_BACKEND=""
  TARGET_HARNESS=""
  EXPECTED_LABEL=""
  TARGET_META=""
  TARGET_SELECTOR=""
  TARGET_REMOTE_ID=""
  TARGET_REMOTE_HOST=""
  RESOLUTION_TRIED=""

  meta=$(fm_backend_meta_for_selector "$raw" "$STATE" 2>/dev/null || true)
  if [ -n "$meta" ]; then
    if [ -n "$(fm_meta_get "$meta" remote_host)" ]; then
      id=$(fm_send_id_from_meta "$meta")
      RESOLVED_TARGET="remote:$id"
      TARGET_BACKEND=remote
      TARGET_META=$meta
      TARGET_HARNESS=$(fm_meta_get "$meta" harness)
      EXPECTED_LABEL="fm-$id"
      TARGET_SELECTOR=1
      TARGET_REMOTE_ID=$id
      TARGET_REMOTE_HOST=$(fm_meta_get "$meta" remote_host)
      RESOLUTION_TRIED="meta=$meta; placement=remote"
      return 0
    fi
    RESOLUTION_TRIED="meta=$meta; backend=from-meta"
    target=$(fm_backend_target_of_meta "$meta")
    if [ -z "$target" ]; then
      echo "error: no backend target recorded in $meta (tried $RESOLUTION_TRIED)" >&2
      return 1
    fi
    backend=$(fm_backend_of_meta "$meta")
    RESOLVED_TARGET=$target
    TARGET_BACKEND=$backend
    TARGET_META=$meta
    TARGET_HARNESS=$(fm_meta_get "$meta" harness)
    EXPECTED_LABEL=$(fm_backend_expected_label_of_selector "$raw" "$STATE")
    TARGET_SELECTOR=1
    return 0
  fi

  case "$raw" in
  fm-*:*)
    # A named Herdr session may itself begin with "fm-". Keep that explicit
    # session:pane target on the validated backend-target path below rather
    # than mistaking it for an unresolved task selector.
    ;;
  fm-*)
    RESOLUTION_TRIED="meta=$STATE/$raw.meta; legacy-meta=$STATE/${raw#fm-}.meta; backend=none"
    echo "error: no metadata for $raw in $STATE (tried $RESOLUTION_TRIED); pass a well-formed explicit backend target only when targeting outside this pondorb home" >&2
    return 1
    ;;
  esac

  pane_meta=$(fm_send_meta_for_key_value "$STATE" herdr_pane_id "$raw" 2>/dev/null || true)
  if [ -n "$pane_meta" ]; then
    session=$(fm_meta_get "$pane_meta" herdr_session)
    hint="${session:-<herdr-session>}:$raw"
    id=$(fm_send_id_from_meta "$pane_meta")
    echo "error: target '$raw' matches herdr_pane_id in $pane_meta but is missing its herdr session prefix; expected <herdr-session>:<pane-id> such as '$hint' or use 'fm-$id' (tried meta=$STATE/$raw.meta; backend=herdr)" >&2
    return 1
  fi

  meta=$(fm_backend_meta_for_window "$raw" "$STATE" 2>/dev/null || true)
  if [ -n "$meta" ]; then
    target=$(fm_backend_target_of_meta "$meta")
    if [ -z "$target" ]; then
      echo "error: no backend target recorded in $meta (tried explicit target '$raw' via recorded window/terminal; backend=from-meta)" >&2
      return 1
    fi
    RESOLVED_TARGET=$target
    TARGET_BACKEND=$(fm_backend_of_meta "$meta")
    TARGET_META=$meta
    TARGET_HARNESS=$(fm_meta_get "$meta" harness)
    RESOLUTION_TRIED="explicit target '$raw' matched $meta; backend=$TARGET_BACKEND"
    return 0
  fi

  case "$raw" in
  *:*)
    colons=$(fm_send_count_colons "$raw")
    if [ "$colons" -ge 2 ]; then
      assumed=herdr
    else
      assumed=tmux
    fi
    if ! fm_backend_target_exists "$assumed" "$raw"; then
      echo "error: explicit target '$raw' is not a live $assumed endpoint (tried meta=$STATE/$raw.meta; metadata window/terminal lookup; backend=$assumed). Use fm-<id> for a recorded task/lane, or pass a target whose backend endpoint can be verified." >&2
      return 1
    fi
    RESOLVED_TARGET=$raw
    TARGET_BACKEND=$assumed
    RESOLUTION_TRIED="meta=$STATE/$raw.meta; metadata window/terminal lookup; backend=$assumed; endpoint=verified"
    return 0
    ;;
  esac

  echo "error: target '$raw' is not resolvable (tried meta=$STATE/$raw.meta; metadata window/terminal lookup; backend=none). Use fm-$raw for a recorded task/lane, or pass a well-formed explicit backend target such as session:window." >&2
  return 1
}

RAW_TARGET=$1
fm_send_resolve_target "$RAW_TARGET" || exit 1
T=$RESOLVED_TARGET
fm_send_detect_kiro_from_live_target
# The recorded harness, or kiro detected from a meta-less explicit target's
# live pane, scopes the harness-only composer rules for every composer read this
# send makes (fm_composer_kiro_scope in bin/fm-composer-lib.sh).
# shellcheck disable=SC2034
FM_COMPOSER_HARNESS=$TARGET_HARNESS
shift

# Supervision lease guard: a steer is overlap territory between the two Pi
# supervision actors, so refuse while the OTHER actor holds this task's live
# lease. A home with no supervision branch has no lease files and passes
# untouched (contract: bin/fm-lease-lib.sh).
# shellcheck source=bin/fm-lease-lib.sh
. "$SCRIPT_DIR/fm-lease-lib.sh"
if [ -n "$TARGET_META" ]; then
  LEASE_GUARD_TASK=$(fm_send_id_from_meta "$TARGET_META")
  if [ -n "$LEASE_GUARD_TASK" ]; then
    fm_lease_guard "$LEASE_GUARD_TASK" "steer (fm-send)"
    trap 'fm_lease_guard_release' EXIT
  fi
fi

# Collect --resolve-key flags (answerer-closes; see the header contract). They
# must precede --key or the message text; everything after the last flag is the
# message exactly as before, so ordinary sends are byte-identical.
RESOLVE_KEYS=
FIRE_AND_FORGET_ID=
NO_REPLY_ID=
WITHDRAW_CORR=
WITHDRAW_SET=0
fm_send_add_resolve_key() { # <key>
  local k=$1
  case "$k" in
  '' | *[!A-Za-z0-9._-]*)
    echo "error: --resolve-key '$k' is not a valid decision key (allowed: A-Z a-z 0-9 . _ -)" >&2
    return 1
    ;;
  esac
  case " $RESOLVE_KEYS " in
  *" $k "*)
    echo "error: duplicate --resolve-key '$k'" >&2
    return 1
    ;;
  esac
  RESOLVE_KEYS="${RESOLVE_KEYS}${RESOLVE_KEYS:+ }$k"
}
while :; do
  case "${1:-}" in
  --resolve-key)
    [ $# -ge 2 ] || {
      echo "error: --resolve-key requires a key" >&2
      exit 1
    }
    fm_send_add_resolve_key "$2" || exit 1
    shift 2
    ;;
  --resolve-key=*)
    fm_send_add_resolve_key "${1#--resolve-key=}" || exit 1
    shift
    ;;
  --fire-and-forget)
    [ $# -ge 2 ] || {
      echo "error: --fire-and-forget requires a delivery id" >&2
      exit 1
    }
    [ -z "$FIRE_AND_FORGET_ID" ] || {
      echo "error: duplicate --fire-and-forget" >&2
      exit 1
    }
    FIRE_AND_FORGET_ID=$2
    shift 2
    ;;
  --fire-and-forget=*)
    [ -z "$FIRE_AND_FORGET_ID" ] || {
      echo "error: duplicate --fire-and-forget" >&2
      exit 1
    }
    FIRE_AND_FORGET_ID=${1#--fire-and-forget=}
    shift
    ;;
  --no-reply | --no-reply=*)
    [ -z "$NO_REPLY_ID" ] || {
      echo "error: duplicate --no-reply" >&2
      exit 1
    }
    if [ "$1" = --no-reply ]; then
      NO_REPLY_ID=${2:-}
      shift
    else
      NO_REPLY_ID=${1#--no-reply=}
    fi
    [ -n "$NO_REPLY_ID" ] || {
      echo "error: --no-reply requires a delivery id" >&2
      exit 1
    }
    shift
    ;;
  --withdraw-reply | --withdraw-reply=*)
    [ "$WITHDRAW_SET" = 0 ] || {
      echo "error: duplicate --withdraw-reply" >&2
      exit 1
    }
    WITHDRAW_SET=1
    if [ "$1" = --withdraw-reply ]; then
      [ $# -ge 2 ] || {
        echo "error: --withdraw-reply requires a correlation id" >&2
        exit 1
      }
      WITHDRAW_CORR=$2
      shift 2
    else
      WITHDRAW_CORR=${1#--withdraw-reply=}
      shift
    fi
    ;;
  *) break ;;
  esac
done

if [ "$TARGET_BACKEND" != remote ]; then
  fm_backend_validate "$TARGET_BACKEND" || exit 1
fi

# Classify a from-pondorb -> apprentice request. Only a task selector resolved
# through this home's meta whose authoritative kind is apprentice is marked: the
# apprentice then routes its reply via the status path (see fm-marker-lib.sh).
# An explicit backend target (the escape hatch for endpoints outside this home)
# and any homunculus/scout target are left unmarked, and so is the --key path.
MARK_FROM_PONDORB=0
PENDING_REPLY_CORR=
PENDING_REPLY_CREATED=0
TARGET_TASK_ID=
fm_send_known_undelivered_cleanup() {
  [ -n "$PENDING_REPLY_CORR" ] || return 0
  if [ "$PENDING_REPLY_CREATED" = 1 ]; then
    fm_pending_reply_discard_undelivered "$STATE" "$PENDING_REPLY_CORR"
  else
    fm_pending_reply_reset_known_undelivered "$STATE" "$PENDING_REPLY_CORR"
  fi
}
if [ -n "$TARGET_SELECTOR" ] && [ -n "$TARGET_META" ] && [ "$(fm_meta_get "$TARGET_META" kind)" = apprentice ]; then
  MARK_FROM_PONDORB=1
  TARGET_TASK_ID=$(fm_send_id_from_meta "$TARGET_META")
fi

# Validate the answerer-closes request before any durable mutation or send: the
# target must have a task ledger in THIS home, the send must carry an answer
# message, and every named key must be open right now in that ledger per the
# ONE authoritative fold (status_open_decisions). Refusing here, before the
# send, is what keeps a mistyped key loud instead of delivering an answer that
# silently leaves its decision open.
RESOLVE_STATUS_FILE=
# Which ledger each answered key belongs to. A key still open in the status log
# is owned by the status log: fm-wizard-hold's `complete` closes that live copy
# at the moment it transfers a decision to its durable wizard-held task, so
# "still open in status" and "already held" are the two sides of one transfer,
# never both at once. Checking the backlog only for keys the status log no
# longer owns also keeps the common path free of any backlog read.
RESOLVE_STATUS_KEYS=
RESOLVE_HOLD_KEYS=
RESOLVE_CLOSE_MAX=$FM_LINE_CAP_DEFAULT

# Resolve a --resolve-key key that the status log no longer owns to the
# wizard-held task that carries it: the key as a task id itself (the collapsed
# identity - a wizard call IS a task held for the wizard), then the legacy
# derived `<task>-decision-<key>` identity for pre-collapse rows, then the
# inventory the key's still-current `wizard-held [key=<key>]: tracked by
# <inventory>` transfer names (fm-wizard-hold.sh `complete` writes it), only
# when that inventory is a single call. `complete` names the whole inventory in
# every transfer, so a several-call inventory cannot say which call owns the
# key: that returns 2 with the still-open calls named, and the answer goes
# through `fm-wizard-hold.sh answer <task>` plus a plain send instead.
# Answerable means not closed and still carrying the wizard-hold annotations
# tasks-axi preserves even past a hold-until date.
fm_send_hold_answerable() { # <id>
  local show state hold_kind
  show=$(FM_HOME="$FM_HOME" FM_DATA_OVERRIDE='' "$SCRIPT_DIR/fm-tasks-axi.sh" show "$1" --full 2>/dev/null) || return 1
  state=$(printf '%s\n' "$show" | sed -n 's/^  state: //p' | head -1)
  hold_kind=$(printf '%s\n' "$show" | sed -n 's/^  hold_kind: //p' | head -1)
  [ "$state" != "done" ] && [ "$hold_kind" = captain ]
}
fm_send_hold_resolved_id() { # <task-id> <decision-key>
  local id note tracked open=''
  command -v tasks-axi >/dev/null 2>&1 || return 1
  for id in "$2" "$1-decision-$2"; do
    fm_send_hold_answerable "$id" || continue
    printf '%s\n' "$id"
    return 0
  done
  note=$(status_key_held_note "$STATE/$1.status" "$2")
  tracked=${note#tracked by }
  [ -n "$note" ] && [ "$tracked" != "$note" ] || return 1
  case "$tracked" in
  *,*)
    for id in $(printf '%s' "$tracked" | tr ',' ' '); do
      case "$id" in '' | *[!A-Za-z0-9._-]*) continue ;; esac
      if fm_send_hold_answerable "$id"; then
        open="${open}${open:+ }$id"
      elif fm_send_hold_answerable "$1-decision-$id"; then
        open="${open}${open:+ }$1-decision-$id"
      fi
    done
    [ -n "$open" ] || return 1
    echo "error: --resolve-key '$2' was transferred to several wizard calls ($tracked), so the key cannot name which one this answer settles; still open: $open. Answer the call with bin/fm-wizard-hold.sh answer <task>, then deliver the answer with a plain fm-send; nothing was sent." >&2
    return 2
    ;;
  esac
  case "$tracked" in '' | *[!A-Za-z0-9._-]*) return 1 ;; esac
  for id in "$tracked" "$1-decision-$tracked"; do
    fm_send_hold_answerable "$id" || continue
    printf '%s\n' "$id"
    return 0
  done
  return 1
}

# The still-open keys in a folded "<key>\t<verb>\t<note>" open set, one per line.
fm_send_open_set_keys() {  # <open-set>
  [ -n "$1" ] || return 0
  printf '%s\n' "$1" | cut -f1
}

# The message this send was carrying, quoted for a copy-paste resend, so a
# refused key never costs the operator the text they typed.
fm_send_quoted_message() {  # <text...>
  printf '%q' "$*"
}

# --- printed resend commands ------------------------------------------------
#
# Every command this script prints for the operator to run must reach the SAME
# home and the SAME script this invocation used. Neither is recoverable from the
# command line alone: a one-shot "FM_HOME=<home> bin/fm-send.sh ..." leaves
# nothing exported for the next command, and a relative invocation cannot be
# re-run from any other directory. A printed command missing either resolves
# somewhere else - another home's state dir, or no script at all - so the
# operator's preserved message is still never delivered.
# These two are the ONE statement of that context; both printed resend paths
# (the unconfirmed remote retry and the refused --resolve-key) call them rather
# than restating the quoting and fallback rules.

# The environment prefix a printed resend must carry: the absolute home always,
# and FM_STATE_OVERRIDE only when this invocation was actually given one, so the
# printed command never invents a state dir the caller was not using.
fm_send_resend_env() {  # -> "FM_HOME=<q> [FM_STATE_OVERRIDE=<q> ]"
  local home state
  home=$(cd "$FM_HOME" 2>/dev/null && pwd) || home=$FM_HOME
  printf 'FM_HOME=%q ' "$home"
  if [ "${FM_STATE_OVERRIDE+x}" = x ]; then
    state=$(cd "$STATE" 2>/dev/null && pwd) || state=$STATE
    printf 'FM_STATE_OVERRIDE=%q ' "$state"
  fi
}

# This script's absolute path, quoted. Deliberately not "$0": a relative "$0" is
# only valid from the directory this invocation happened to run in.
fm_send_resend_exe() {
  printf '%q' "$SCRIPT_DIR/fm-send.sh"
}

# Close-note body for --resolve-key. Ordinary keys keep answered: <excerpt>,
# with any corr= token spelled pending-reply-id= so this home's own line never
# reads as a mate's correlated reply.
# A pending-reply-* key uses the owning library's vocabulary so the reserved-key
# fold actually closes it (fm_pending_reply_close_note_for_key).
fm_send_resolve_close_note() { # <key> <excerpt>
  local k=$1 excerpt=$2 owned
  if owned=$(fm_pending_reply_close_note_for_key "$k" "$RESOLVE_TASK_ID" operator-resolve-key "$excerpt"); then
    printf '%s' "$owned"
    return 0
  fi
  printf 'answered: %s' "${excerpt//corr=/pending-reply-id=}"
}

if [ -n "$FIRE_AND_FORGET_ID" ]; then
  printf '%s' "$FIRE_AND_FORGET_ID" | grep -Eq '^[a-f0-9]{16}$' ||
    {
      echo "error: --fire-and-forget delivery id must be 16 lowercase hex characters" >&2
      exit 1
    }
  [ "$MARK_FROM_PONDORB" = 1 ] ||
    {
      echo "error: --fire-and-forget requires a recorded apprentice task selector" >&2
      exit 1
    }
  [ -z "$RESOLVE_KEYS" ] ||
    {
      echo "error: --fire-and-forget cannot accompany --resolve-key" >&2
      exit 1
    }
fi

if [ -n "$NO_REPLY_ID" ]; then
  printf '%s' "$NO_REPLY_ID" | grep -Eq '^[a-f0-9]{16}$' ||
    {
      echo "error: --no-reply delivery id must be 16 lowercase hex characters" >&2
      exit 1
    }
  [ "$MARK_FROM_PONDORB" = 1 ] ||
    {
      echo "error: --no-reply requires a recorded apprentice task selector" >&2
      exit 1
    }
  [ -z "$RESOLVE_KEYS" ] && [ -z "$FIRE_AND_FORGET_ID" ] ||
    {
      echo "error: --no-reply cannot accompany --resolve-key or --fire-and-forget" >&2
      exit 1
    }
  [ "$TARGET_BACKEND" != remote ] ||
    {
      echo "error: --no-reply requires a local apprentice; $TARGET_REMOTE_ID is remote, where nothing re-rings an unread steer. Use --fire-and-forget; nothing was sent" >&2
      exit 1
    }
fi

# Who an operator settle names: this supervision actor (bin/fm-lease-lib.sh).
fm_send_operator_identity() {
  local actor
  actor=$(fm_lease_actor) || return 1
  printf 'pondorb-%s' "$actor"
}

# One line of operator text for a settle record, with no control bytes.
fm_send_settle_text() { # <text...>
  printf '%s' "$*" | tr '\n\r\t' '   ' | LC_ALL=C tr -d '\000-\037\177' |
    sed 's/^[[:space:]]*//;s/[[:space:]]*$//'
}

# --withdraw-reply (the header's "Withdrawing a routed request"): settle one
# named request and send nothing.
if [ "$WITHDRAW_SET" = 1 ]; then
  [ "$MARK_FROM_PONDORB" = 1 ] || {
    echo "error: --withdraw-reply requires a recorded apprentice task selector; nothing was withdrawn" >&2
    exit 1
  }
  [ -z "$RESOLVE_KEYS" ] && [ -z "$FIRE_AND_FORGET_ID" ] && [ -z "$NO_REPLY_ID" ] && [ "${1:-}" != --key ] || {
    echo "error: --withdraw-reply cannot accompany --resolve-key, --fire-and-forget, --no-reply, or --key; nothing was withdrawn" >&2
    exit 1
  }
  printf '%s' "$WITHDRAW_CORR" | grep -Eq '^[a-f0-9]{16}$' || {
    echo "error: --withdraw-reply correlation id must be 16 lowercase hex characters; nothing was withdrawn" >&2
    exit 1
  }
  withdraw_reason=$(fm_send_settle_text "$@")
  [ -n "$withdraw_reason" ] || {
    echo "error: --withdraw-reply requires a reason; nothing was withdrawn" >&2
    exit 1
  }
  withdraw_by=$(fm_send_operator_identity) || exit 1
  withdraw_key=$(fm_pending_reply_escalation_key "$WITHDRAW_CORR")
  withdraw_max=$((FM_LINE_CAP_DEFAULT - $(status_stamp_width)))
  fm_cap_line_var "resolved [key=$withdraw_key]: $(fm_pending_reply_withdraw_note "$TARGET_TASK_ID" "$WITHDRAW_CORR" "$withdraw_by" "$withdraw_reason")" "$withdraw_max"
  withdraw_line=$FM_LINE_CAP_LINE
  if [ "$(_fm_decision_key "$withdraw_line" 2>/dev/null)" != "$withdraw_key" ] ||
    ! _fm_decision_key_transition_allowed "$withdraw_key" "$(status_line_note "$withdraw_line")"; then
    echo "error: --withdraw-reply cannot fit its audit line for $TARGET_TASK_ID inside the $FM_LINE_CAP_DEFAULT-character status-line cap; nothing was withdrawn" >&2
    exit 1
  fi
  withdraw_rc=0
  fm_pending_reply_operator_settle "$STATE" "$WITHDRAW_CORR" "$TARGET_TASK_ID" operator-withdraw \
    "$withdraw_by" "$withdraw_reason" "$withdraw_line" || withdraw_rc=$?
  case "$withdraw_rc" in
  0) echo "fm-send: withdrew routed request $WITHDRAW_CORR to $TARGET_TASK_ID (by $withdraw_by: $withdraw_reason); nothing was sent" >&2 ;;
  3) echo "fm-send: routed request $WITHDRAW_CORR to $TARGET_TASK_ID is already resolved; nothing was withdrawn" >&2 ;;
  2)
    echo "error: $TARGET_TASK_ID has no routed request with correlation $WITHDRAW_CORR; nothing was withdrawn" >&2
    exit 1
    ;;
  *)
    echo "error: routed request $WITHDRAW_CORR to $TARGET_TASK_ID could not be withdrawn; it is unchanged unless its audit line already landed in $STATE/$TARGET_TASK_ID.status, and retrying is safe" >&2
    exit 1
    ;;
  esac
  exit 0
fi

# The routed requests this send's --resolve-key answers settle (header), and the
# named keys that are not such a request.
RESOLVE_PENDING_REPLY_CORRS=
RESOLVE_ORDINARY_KEYS=
if [ -n "$RESOLVE_KEYS" ]; then
  if [ -z "$TARGET_SELECTOR" ] || [ -z "$TARGET_META" ]; then
    echo "error: --resolve-key needs a task selector resolved through this home's metadata; an explicit backend target has no decision ledger here" >&2
    exit 1
  fi
  if [ "${1:-}" = "--key" ]; then
    echo "error: --resolve-key cannot accompany --key; answering a decision requires a text answer" >&2
    exit 1
  fi
  if [ -z "$*" ]; then
    echo "error: --resolve-key requires a nonempty answer message" >&2
    exit 1
  fi
  RESOLVE_TASK_ID=$(fm_send_id_from_meta "$TARGET_META")
  RESOLVE_STATUS_FILE="$STATE/$RESOLVE_TASK_ID.status"
  resolve_open_set=$(status_open_decisions "$RESOLVE_STATUS_FILE")
  resolve_resend_args=
  resolve_refused_keys=
  resolve_unowned_keys=
  for k in $RESOLVE_KEYS; do
    case "$resolve_open_set" in
    "$k"$'\t'* | *$'\n'"$k"$'\t'*)
      RESOLVE_STATUS_KEYS="${RESOLVE_STATUS_KEYS}${RESOLVE_STATUS_KEYS:+ }$k"
      resolve_resend_args="$resolve_resend_args --resolve-key $k"
      continue
      ;;
    esac
    # Not open in the status log. A decision already transferred to its durable
    # wizard-held task is exactly this case, and it is answerable - just
    # through the other ledger - so check there before refusing.
    resolve_hold_rc=0
    resolved_hold_id=$(fm_send_hold_resolved_id "$RESOLVE_TASK_ID" "$k") || resolve_hold_rc=$?
    if [ "$resolve_hold_rc" -eq 0 ]; then
      RESOLVE_HOLD_KEYS="${RESOLVE_HOLD_KEYS}${RESOLVE_HOLD_KEYS:+ }$resolved_hold_id"
      resolve_resend_args="$resolve_resend_args --resolve-key $k"
      continue
    fi
    [ "$resolve_hold_rc" -eq 2 ] \
      || resolve_unowned_keys="${resolve_unowned_keys}${resolve_unowned_keys:+ }$k"
    resolve_refused_keys="${resolve_refused_keys}${resolve_refused_keys:+ }$k"
    resolve_resend_args="$resolve_resend_args --resolve-key '<key>'"
  done
  # Nothing owns a refused key, so refuse rather than deliver. Sending the
  # answer anyway would leave the decision open behind an answer the operator
  # believes settled it - the orphaned decision --resolve-key exists to
  # prevent - so the send keeps ONE meaning: answered and closed, or neither.
  # The cost of refusing is paid here instead of by the operator: name what is
  # actually open and hand the message back quoted so a refused key never
  # costs the text they typed.
  if [ -n "$resolve_refused_keys" ]; then
    {
      for k in $resolve_unowned_keys; do
        echo "error: --resolve-key '$k': no open decision or blocker with that key in $RESOLVE_STATUS_FILE, and no wizard-held task '$k', '$RESOLVE_TASK_ID-decision-$k', or the single call its wizard-held transfer names still open (already closed or mistyped); nothing was sent."
      done
      resolve_open_keys=$(fm_send_open_set_keys "$resolve_open_set")
      if [ -n "$resolve_open_keys" ]; then
        printf '  open on %s: %s\n' "$RESOLVE_TASK_ID" "$(printf '%s' "$resolve_open_keys" | tr '\n' ' ')"
      else
        printf '  no decision or blocker is open in %s.\n' "$RESOLVE_STATUS_FILE"
      fi
      resolve_quoted_message=$(fm_send_quoted_message "$@")
      # Carry this invocation's own routing context into both printed commands:
      # a resend that resolves to another home, or to no script at all, delivers
      # the preserved message nowhere.
      resolve_resend_prefix="$(fm_send_resend_env)$(fm_send_resend_exe)"
      printf '  resend, your message preserved:\n'
      printf '    %s %s%s %s\n' \
        "$resolve_resend_prefix" "$RESOLVE_TASK_ID" "$resolve_resend_args" "$resolve_quoted_message"
      printf '    %s %s %s   # deliver without closing anything\n' \
        "$resolve_resend_prefix" "$RESOLVE_TASK_ID" "$resolve_quoted_message"
    } >&2
    exit 1
  fi
  for k in $RESOLVE_KEYS; do
    if [[ " $RESOLVE_STATUS_KEYS " == *" $k "* && $k =~ ^pending-reply-[a-f0-9]{16}$ ]]; then
      RESOLVE_PENDING_REPLY_CORRS="${RESOLVE_PENDING_REPLY_CORRS}${RESOLVE_PENDING_REPLY_CORRS:+ }${k#pending-reply-}"
    else
      RESOLVE_ORDINARY_KEYS="${RESOLVE_ORDINARY_KEYS}${RESOLVE_ORDINARY_KEYS:+ }$k"
    fi
  done
  if [ -n "$RESOLVE_PENDING_REPLY_CORRS" ] && [ "${FM_PENDING_REPLY_EXISTING_CORR+x}" = x ]; then
    echo "error: --resolve-key pending-reply-<corr> cannot accompany FM_PENDING_REPLY_EXISTING_CORR: the key settles a routed request as answered, while the variable resends one that still awaits its reply; nothing was sent. Resend without the key, or close the request without the variable." >&2
    exit 1
  fi
  # The decision-answer partition (the header's "Answering a decision"
  # contract): a key that is an open needs-decision, or already a wizard-held
  # task, is a decision, and answering one is main-owned while attended. A
  # blocked: key is ordinary steering and takes no partition guard. Under the
  # away-posture record the guard passes the branch instead (relocation:
  # bin/fm-lease-lib.sh); which findings pondorb may decide at all stays
  # ask-user-authority's judgment, for either actor.
  RESOLVE_IS_DECISION=0
  [ -z "$RESOLVE_HOLD_KEYS" ] || RESOLVE_IS_DECISION=1
  for k in $RESOLVE_STATUS_KEYS; do
    [ "$(_fm_open_set_verb "$resolve_open_set" "$k")" = needs-decision ] && RESOLVE_IS_DECISION=1
  done
  if [ "$RESOLVE_IS_DECISION" -eq 1 ]; then
    fm_lease_forbid_branch "decision answer (fm-send --resolve-key)" --away-relocated
  fi
  # Refuse before send when a named status-log key cannot actually close: a
  # reserved key with an answered: note is a silent no-op in the fold.
  # The cap bounds the line that is actually APPENDED, and the self-announced
  # append stamps each line with its emission time. Reserve that stamp's width
  # here so the probe below measures the same bytes the writer will produce and
  # the close record stays inside the cap this refusal cites.
  RESOLVE_CLOSE_MAX=$((FM_LINE_CAP_DEFAULT - $(status_stamp_width)))
  [ "$RESOLVE_CLOSE_MAX" -ge 0 ] || RESOLVE_CLOSE_MAX=0
  resolve_excerpt=$(printf '%s' "$*" | tr '\n\r\t' '   ' | LC_ALL=C tr -d '\000-\037\177')
  for k in $RESOLVE_STATUS_KEYS; do
    probe=$(fm_send_resolve_close_note "$k" "$resolve_excerpt")
    if ! _fm_decision_key_transition_allowed "$k" "$probe"; then
      echo "error: --resolve-key '$k' cannot take effect: this key is reserved for its owning library, and this send cannot produce a close note that library's fold will accept. Refusing rather than writing a silent no-op; nothing was sent." >&2
      exit 1
    fi
    probe_line="resolved [key=$k]: $probe"
    fm_cap_line_var "$probe_line" "$RESOLVE_CLOSE_MAX"
    probe_key=$(_fm_decision_key "$FM_LINE_CAP_LINE") || probe_key=
    if [ "$(status_line_verb "$FM_LINE_CAP_LINE")" != resolved ] || [ "$probe_key" != "$k" ]; then
      echo "error: --resolve-key cannot close a decision key of length ${#k}: its ${#probe_line}-character close record exceeds the $FM_LINE_CAP_DEFAULT-character status-line cap, and truncation would remove the structural key delimiter. Refusing rather than writing an ineffective close; nothing was sent." >&2
      exit 1
    fi
  done
fi

# Close each answered decision in this home's ledger, only after the answer is
# durably sent: enqueued on the inbox plane, submit-confirmed on the typed
# plane. An append failure exits nonzero with the manual close
# command; the decision then stays open and re-surfaces, never silently lost.
# All of one answer's closes are this home's own bookkeeping, written by the
# very turn that answered the decisions, so they go through ONE guarded
# self-announced append (bin/fm-wake-lib.sh). That records the appended byte
# range so separate --resolve-key answers do not each wake this same session,
# including when this home already folded those bytes through OPEN DECISIONS
# without a matching watcher seen marker; any concurrent foreign status bytes,
# or a worker line the fold read but never listed, leave the watcher's wake
# path untouched.
fm_send_close_resolved_keys() { # <answer-text>
  local note=$1 k close_note append_rc still manual_close_cmd close_lines=() i=0
  note=$(printf '%s' "$note" | tr '\n\r\t' '   ' | LC_ALL=C tr -d '\000-\037\177')
  for k in $RESOLVE_STATUS_KEYS; do
    close_note=$(fm_send_resolve_close_note "$k" "$note")
    fm_cap_line_var "resolved [key=$k]: $close_note" "$RESOLVE_CLOSE_MAX"
    close_lines+=("$FM_LINE_CAP_LINE")
  done
  [ "${#close_lines[@]}" -gt 0 ] || return 0
  append_rc=0
  fm_wake_status_append_self_announced "$STATE" "$RESOLVE_STATUS_FILE" "${close_lines[@]}" || append_rc=$?
  if [ "$append_rc" -eq 2 ]; then
    printf -v manual_close_cmd ' %q' "${close_lines[@]}"
    printf -v manual_close_cmd "printf '%%s\\n'%s >> %q" "$manual_close_cmd" "$RESOLVE_STATUS_FILE"
    echo "error: the answer was delivered to $T, but the close for decision key(s) '$RESOLVE_STATUS_KEYS' could not be appended to $RESOLVE_STATUS_FILE. Close it manually with: $manual_close_cmd - do not resend the answer." >&2
    return 1
  fi
  still=$(status_open_decisions "$RESOLVE_STATUS_FILE")
  for k in $RESOLVE_STATUS_KEYS; do
    case "$still" in
    "$k"$'\t'* | *$'\n'"$k"$'\t'*)
      printf -v manual_close_cmd "printf '%%s\\n' %q >> %q" "${close_lines[$i]}" "$RESOLVE_STATUS_FILE"
      echo "error: the answer was delivered to $T, but decision key '$k' is still open in $RESOLVE_STATUS_FILE; it may have been reopened concurrently or the fold did not accept the close. Close it manually with: $manual_close_cmd - do not resend the answer." >&2
      return 1
      ;;
    esac
    i=$((i + 1))
  done
  fm_send_settle_resolved_pending_replies "$note"
}

# Settle each routed request whose escalation this answer just closed (the
# header's decision closure): its close line is already the audit line.
fm_send_settle_resolved_pending_replies() { # <one-line-answer>
  local reason corr by rc
  [ -n "$RESOLVE_PENDING_REPLY_CORRS" ] || return 0
  reason=$(fm_send_settle_text "$1")
  reason=${reason:0:200}
  [ -n "$reason" ] || reason=answered
  by=$(fm_send_operator_identity) || return 1
  for corr in $RESOLVE_PENDING_REPLY_CORRS; do
    rc=0
    fm_pending_reply_operator_settle "$STATE" "$corr" "$RESOLVE_TASK_ID" operator-resolve-key "$by" "$reason" || rc=$?
    case "$rc" in
    0 | 2 | 3) ;;
    *)
      echo "error: the answer was delivered to $T and decision key 'pending-reply-$corr' closed, but its routed request could not be settled; settle it with: $(fm_send_resend_env)$(fm_send_resend_exe) $RESOLVE_TASK_ID --withdraw-reply $corr <reason> - do not resend the answer." >&2
      return 1
      ;;
    esac
  done
}

# Feed the answered wizard-held tasks to the ONE keyed-answer intake, as keyed
# lines, exactly the way every other channel does. fm-send decides nothing here:
# it does not build a decision record or choose a close path; the keys were
# already resolved to task ids above, so the intake needs no legacy origin.
fm_send_feed_resolved_holds() { # <answer-text>
  local note=$1 k lines=''
  [ -n "$RESOLVE_HOLD_KEYS" ] || return 0
  note=$(printf '%s' "$note" | tr '\n\r\t' '   ' | LC_ALL=C tr -d '\000-\037\177')
  for k in $RESOLVE_HOLD_KEYS; do
    lines="${lines}${k}"$'\t'"${note}"$'\t'$'\n'
  done
  if ! printf '%s' "$lines" | "$SCRIPT_DIR/fm-wizard-hold.sh" answers \
    --source "a pondorb answer sent to $RESOLVE_TASK_ID" >/dev/null 2>&1; then
    echo "error: the answer was delivered to $T, but this wizard-held task could not be closed: ${RESOLVE_HOLD_KEYS}. Close it with fm-wizard-hold.sh answer - do not resend the answer." >&2
    return 1
  fi
}

# Resolve the target's harness from its meta (recorded by fm-spawn), used to
# scope the codex `$<skill>` popup-settle below and the kiro composer rules
# above. A task selector carries meta. An explicit backend-target escape hatch
# has none, so its harness stays unknown and is treated as non-codex (the safe
# default that keeps the `$` fast path) unless the live pane's foreground
# process group is kiro (fm_send_detect_kiro_from_live_target).
# The target's BACKEND comes from selector meta, from matching an explicit target
# back to recorded meta, or from strict explicit-target shape validation.
# Do not add a separate passive liveness preflight here. Active send paths own
# backend readiness: herdr, for example, must route through its session-aware
# target_ready path before sending, while zellij verifies pane labels in its
# send implementation. A failed backend send is still surfaced below as a hard
# error with the attempted resolution attached.

if [ "${1:-}" = "--key" ]; then
  [ -z "$FIRE_AND_FORGET_ID" ] ||
    {
      echo "error: --fire-and-forget cannot accompany --key" >&2
      exit 1
    }
  [ -z "$NO_REPLY_ID" ] ||
    {
      echo "error: --no-reply cannot accompany --key" >&2
      exit 1
    }
  case "$*" in
  *--resolve-key*)
    echo "error: --resolve-key cannot accompany --key; answering a decision requires a text answer" >&2
    exit 1
    ;;
  esac
  key=$2
  semantic_key=$(fm_send_normalize_key "$key")
  if [ "$TARGET_BACKEND" = remote ]; then
    FM_SEND_REMOTE_BUDGET=${FM_SEND_REMOTE_BUDGET:-30}
    case "$FM_SEND_REMOTE_BUDGET" in
    '' | *[!0-9]* | 0)
      echo "error: FM_SEND_REMOTE_BUDGET must be a positive integer: $FM_SEND_REMOTE_BUDGET" >&2
      exit 1
      ;;
    esac
    if ! fm_run_timed "$FM_SEND_REMOTE_BUDGET" "$SCRIPT_DIR/fm-on.sh" "$TARGET_REMOTE_ID" \
      fm-remote-apprentice-control.sh key "$TARGET_REMOTE_ID" "$key" </dev/null; then
      echo "error: key '$key' not sent to remote apprentice $TARGET_REMOTE_ID; completion may be unknown" >&2
      exit 1
    fi
  else
    if ! fm_backend_source "$TARGET_BACKEND" || ! fm_composer_dialog_sink_prepare; then
      echo "error: key '$key' not sent to $T; its screen could not be checked for a dialog" >&2
      exit 1
    fi
    fm_backend_composer_state "$TARGET_BACKEND" "$T" ${EXPECTED_LABEL:+"$EXPECTED_LABEL"} >/dev/null 2>&1 || true
    key_dialog=$(fm_composer_blocking_dialog_noted) || key_dialog=
    fm_composer_dialog_sink_release
    case "$key_dialog" in
    'Claude bypass-permissions warning' | 'Claude workspace-trust dialog')
      echo "error: key '$key' not sent to $T; it shows a dialog ($key_dialog) that the key could answer by closing Claude. Someone at that terminal has to answer it" >&2
      exit 1
      ;;
    esac
    if ! fm_backend_send_key "$TARGET_BACKEND" "$T" "$key" "$EXPECTED_LABEL"; then
      echo "error: key '$key' not sent to $T ($TARGET_BACKEND send failed; tried $RESOLUTION_TRIED)" >&2
      exit 1
    fi
  fi
  fm_send_clear_after_interrupt "$semantic_key" || exit 1
  fm_send_record_interrupt "$semantic_key" || exit 1
else
  MESSAGE=$*
  if [ -z "${MESSAGE//[[:space:]]/}" ]; then
    echo "error: a text steer requires a nonempty message; nothing was sent (an empty marked request would deliver only marker and correlation bytes and leave the parent waiting on a reply to nothing)" >&2
    exit 1
  fi
  if [ "$TARGET_BACKEND" = remote ]; then
    FM_SEND_REMOTE_BUDGET=${FM_SEND_REMOTE_BUDGET:-30}
    case "$FM_SEND_REMOTE_BUDGET" in
    '' | *[!0-9]* | 0)
      echo "error: FM_SEND_REMOTE_BUDGET must be a positive integer: $FM_SEND_REMOTE_BUDGET" >&2
      exit 1
      ;;
    esac
  fi
  # The pre-marker answer text, kept for the closing resolved note so the
  # durable ledger records the plain answer without marker or corr bytes.
  RESOLVE_ANSWER_TEXT=$MESSAGE
  if [ "$MARK_FROM_PONDORB" = 1 ] && [ -n "$FIRE_AND_FORGET_ID$NO_REPLY_ID" ]; then
    fm_message_mark_from_pondorb "$MESSAGE" MESSAGE
    MESSAGE="${FM_FROMFIRST_MARK}delivery=${FIRE_AND_FORGET_ID:-$NO_REPLY_ID} ${MESSAGE#"$FM_FROMFIRST_MARK"}"
    FM_SEND_IDEMPOTENT=1
  elif [ "$MARK_FROM_PONDORB" = 1 ] && [ -n "$RESOLVE_PENDING_REPLY_CORRS" ] && [ -z "$RESOLVE_ORDINARY_KEYS" ]; then
    # This answer only settles routed requests (the header's decision closure),
    # so it asks for nothing back: marked, with no new reply expectation. The
    # delivery token names every settled request in a fixed order, so the remote
    # enqueue deduplicates a retry of this close and never another one.
    settle_delivery=$(printf '%s\n' "$RESOLVE_PENDING_REPLY_CORRS" | tr ' ' '\n' | LC_ALL=C sort | paste -sd- -) || exit 1
    fm_message_mark_from_pondorb "$MESSAGE" MESSAGE
    MESSAGE="${FM_FROMFIRST_MARK}delivery=${settle_delivery} ${MESSAGE#"$FM_FROMFIRST_MARK"}"
  elif [ "$MARK_FROM_PONDORB" = 1 ]; then
    # Reuse an existing correlation id for recovery resends; otherwise create a
    # durable parent expectation before delivery. Transport success never
    # resolves that expectation (see fm-pending-reply-lib.sh).
    existing_corr_explicit=0
    if [ "${FM_PENDING_REPLY_EXISTING_CORR+x}" = x ]; then
      existing_corr_explicit=1
      existing_corr=$FM_PENDING_REPLY_EXISTING_CORR
    else
      existing_corr=$(fm_pending_reply_extract_corr "$MESSAGE")
      case " $RESOLVE_PENDING_REPLY_CORRS " in *" $existing_corr "*) existing_corr= ;; esac
    fi
    if [ -n "$existing_corr" ] &&
      fm_pending_reply_corr_reusable "$STATE" "$existing_corr" "$TARGET_TASK_ID"; then
      PENDING_REPLY_CORR=$existing_corr
    else
      if [ "$existing_corr_explicit" = 1 ]; then
        echo "error: explicitly requested pending-reply correlation '${existing_corr:-empty}' is not reusable for $TARGET_TASK_ID; refusing to mint a replacement correlation" >&2
        exit 1
      fi
      if [ -z "$TARGET_TASK_ID" ]; then
        echo "error: cannot create pending-reply expectation without a resolvable apprentice task id" >&2
        exit 1
      fi
      PENDING_REPLY_CORR=$(fm_pending_reply_create "$FM_HOME" "$STATE" "$TARGET_TASK_ID" "$MESSAGE") ||
        {
          echo "error: failed to create parent pending-reply expectation for $TARGET_TASK_ID" >&2
          exit 1
        }
      PENDING_REPLY_CREATED=1
    fi
    fm_pending_reply_embed_corr "$MESSAGE" "$PENDING_REPLY_CORR" MESSAGE
    if [ "$PENDING_REPLY_CREATED" != 1 ] &&
      fm_pending_reply_delivery_attempt_unresolved "$STATE" "$PENDING_REPLY_CORR"; then
      if [ "$TARGET_BACKEND" = remote ]; then
        if ! fm_pending_reply_reset_known_undelivered "$STATE" "$PENDING_REPLY_CORR"; then
          echo "error: pending-reply delivery for $TARGET_TASK_ID could not be reset for an idempotent remote resend of correlation $PENDING_REPLY_CORR" >&2
          exit 1
        fi
      else
        echo "error: pending-reply delivery for $TARGET_TASK_ID is unresolved; refusing to resend correlation $PENDING_REPLY_CORR" >&2
        exit 1
      fi
    fi
    if ! fm_pending_reply_prepare_delivery "$STATE" "$PENDING_REPLY_CORR"; then
      [ "$PENDING_REPLY_CREATED" != 1 ] ||
        fm_pending_reply_discard_undelivered "$STATE" "$PENDING_REPLY_CORR" || true
      echo "error: failed to durably prepare pending-reply delivery for $TARGET_TASK_ID" >&2
      exit 1
    fi
  fi
  # Data-plane selection (see the header): text addressed to a task selector
  # resolved through this home's metadata rides the inbox plane, unless it is
  # a LOCAL harness-native invocation that must reach the harness's own parser
  # - a leading "/" (slash command), or a leading "$" to a codex target (skill
  # invocation). A remote apprentice selector always rides the inbox: its
  # requests are marked, and a marked request reaches the harness as
  # marker-prefixed chat rather than a parser command anyway, so no remote
  # text has a typed plane to lose. An explicit backend target stays typed
  # even when it happens to match local metadata: it names an endpoint, not a
  # task, the same boundary that keeps it unmarked and outside --resolve-key.
  # Classification reads the pre-marker text so a marked apprentice request
  # and a plain homunculus steer classify identically. It deliberately does NOT
  # promise that a marked parser-native apprentice request executes as a parser
  # command: the pre-existing marker-first wire bytes are retained in stage 1.
  INBOX_PLANE=0
  if [ -n "$TARGET_SELECTOR" ]; then
    if [ -n "$FIRE_AND_FORGET_ID$NO_REPLY_ID" ] || [ "$TARGET_BACKEND" = remote ]; then
      INBOX_PLANE=1
    else
      case "$RESOLVE_ANSWER_TEXT" in
      /*) ;;
      \$*) [ "$TARGET_HARNESS" = codex ] || INBOX_PLANE=1 ;;
      *) INBOX_PLANE=1 ;;
      esac
    fi
  fi
  if [ "$INBOX_PLANE" = 1 ] && [ "$TARGET_BACKEND" = remote ]; then
    # Remote inbox leg: the message becomes a durable record in the remote
    # home's steering inbox, written idempotently by the host-local leg, then
    # the remote doorbell rings, best-effort. One identical retry after ssh
    # 255 is safe by that idempotence; a still-lost transport preserves a
    # reply-bearing request's expectation, while fire-and-forget reports the
    # delivery id that must be reused, because the record may have landed.
    # Every transport attempt is bounded by FM_SEND_REMOTE_BUDGET seconds
    # (default 30, overridable) so a busy remote queue cannot hold this send
    # open indefinitely; a bound hit exits through the same
    # unconfirmed-delivery contract.
    REMOTE_META_LOCK=$(fm_meta_lock_path "$TARGET_META") || exit 1
    if ! fm_task_inbox_lock_acquire "$REMOTE_META_LOCK"; then
      if [ "$PENDING_REPLY_CREATED" = 1 ] && [ -n "$PENDING_REPLY_CORR" ]; then
        fm_pending_reply_discard_undelivered "$STATE" "$PENDING_REPLY_CORR" || true
      fi
      echo "error: steer not sent to remote apprentice $TARGET_REMOTE_ID: its parent task metadata could not be locked for final delivery validation" >&2
      exit 1
    fi
    CURRENT_REMOTE_ID=
    CURRENT_REMOTE_HOST=
    CURRENT_REMOTE_SPAWN_GEN=
    if [ -f "$TARGET_META" ]; then
      CURRENT_REMOTE_ID=$(fm_send_id_from_meta "$TARGET_META")
      CURRENT_REMOTE_HOST=$(fm_meta_get "$TARGET_META" remote_host)
      CURRENT_REMOTE_SPAWN_GEN=$(fm_meta_get "$TARGET_META" spawn_gen)
    fi
    if [ "$CURRENT_REMOTE_ID" != "$TARGET_REMOTE_ID" ] ||
      { [ -n "${FM_SEND_EXPECTED_SPAWN_GEN:-}" ] &&
        [ "$CURRENT_REMOTE_SPAWN_GEN" != "$FM_SEND_EXPECTED_SPAWN_GEN" ]; } ||
      { [ -n "${FM_SEND_EXPECTED_REMOTE_HOST:-}" ] &&
        [ "$CURRENT_REMOTE_HOST" != "$FM_SEND_EXPECTED_REMOTE_HOST" ]; } ||
      [ -z "$CURRENT_REMOTE_HOST" ] ||
      [ "$CURRENT_REMOTE_HOST" != "$TARGET_REMOTE_HOST" ]; then
      fm_lock_release "$REMOTE_META_LOCK"
      if [ "$PENDING_REPLY_CREATED" = 1 ] && [ -n "$PENDING_REPLY_CORR" ]; then
        fm_pending_reply_discard_undelivered "$STATE" "$PENDING_REPLY_CORR" || true
      fi
      echo "error: steer not sent to remote apprentice $TARGET_REMOTE_ID: its parent task retired or changed route during target resolution" >&2
      exit 1
    fi
    remote_rc=0
    remote_completion_unknown=0
    REMOTE_SEND_ARGS=("$TARGET_REMOTE_ID")
    [ -z "$FIRE_AND_FORGET_ID" ] || REMOTE_SEND_ARGS+=(fire-and-forget)
    # Each transport attempt is bounded by FM_SEND_REMOTE_BUDGET seconds.
    # fm_run_timed's 124 means the attempt was killed at the bound with remote
    # completion unknown - the enqueue may have landed - so it exits through
    # the same unconfirmed-delivery contract as a lost transport, without a
    # retry that would only wait out the same busy remote queue again. (A
    # remote job's own timeout also relays as 124; treating it as unconfirmed
    # stays safe because the remote enqueue deduplicates.)
    printf '%s' "$MESSAGE" | fm_run_timed "$FM_SEND_REMOTE_BUDGET" "$SCRIPT_DIR/fm-on.sh" --stdin \
      "$TARGET_REMOTE_ID" fm-remote-apprentice-control.sh send-stdin "${REMOTE_SEND_ARGS[@]}" || remote_rc=$?
    if [ "$remote_rc" -eq 124 ]; then
      remote_completion_unknown=1
    elif [ "$remote_rc" -eq 255 ]; then
      remote_completion_unknown=1
      remote_rc=0
      printf '%s' "$MESSAGE" | fm_run_timed "$FM_SEND_REMOTE_BUDGET" "$SCRIPT_DIR/fm-on.sh" --stdin \
        "$TARGET_REMOTE_ID" fm-remote-apprentice-control.sh send-stdin "${REMOTE_SEND_ARGS[@]}" || remote_rc=$?
    fi
    fm_lock_release "$REMOTE_META_LOCK"
    if [ "$remote_rc" -ne 0 ] && [ "$remote_completion_unknown" -eq 1 ]; then
      if [ -n "$FIRE_AND_FORGET_ID" ]; then
        echo "error: fire-and-forget steer to remote apprentice $TARGET_REMOTE_ID is unconfirmed (delivery-id=$FIRE_AND_FORGET_ID); retry only with the same delivery id" >&2
        exit 3
      fi
      if [ -n "$PENDING_REPLY_CORR" ]; then
        fm_pending_reply_mark_delivery_unknown "$STATE" "$PENDING_REPLY_CORR" || true
      fi
      resend_kind=correlation-reusing
      [ -n "$PENDING_REPLY_CORR" ] || resend_kind=exact
      if [ "$remote_rc" -eq 255 ]; then
        echo "error: steer to remote apprentice $TARGET_REMOTE_ID is unconfirmed (transport lost twice; remote completion unknown). Only the ${resend_kind} resend below is idempotent and lands on the same remote inbox record:" >&2
      elif [ "$remote_rc" -eq 124 ]; then
        echo "error: steer to remote apprentice $TARGET_REMOTE_ID is unconfirmed (the remote transport did not complete within its ${FM_SEND_REMOTE_BUDGET}s budget; remote completion unknown). Only the ${resend_kind} resend below is idempotent and lands on the same remote inbox record:" >&2
      else
        echo "error: steer to remote apprentice $TARGET_REMOTE_ID is unconfirmed (the first transport attempt had unknown completion and the retry failed). Only the ${resend_kind} resend below is idempotent and lands on the same remote inbox record:" >&2
      fi
      # A resend that carries the correlation cannot also name a pending-reply
      # key (refused above), so those requests are closed separately.
      resend_keys=$RESOLVE_KEYS
      printf '%s' "$(fm_send_resend_env)" >&2
      if [ -n "$PENDING_REPLY_CORR" ]; then
        resend_keys=$RESOLVE_ORDINARY_KEYS
        printf 'FM_PENDING_REPLY_EXISTING_CORR=%q ' "$PENDING_REPLY_CORR" >&2
      fi
      printf '%s %q' "$(fm_send_resend_exe)" "$RAW_TARGET" >&2
      for k in $resend_keys; do
        printf ' --resolve-key %q' "$k" >&2
      done
      for resend_arg in "$@"; do
        printf ' %q' "$resend_arg" >&2
      done
      printf '\n' >&2
      if [ -n "$PENDING_REPLY_CORR" ]; then
        for k in $RESOLVE_PENDING_REPLY_CORRS; do
          echo "  then close routed request $k: $(fm_send_resend_env)$(fm_send_resend_exe) $RAW_TARGET --withdraw-reply $k <reason>" >&2
        done
      fi
      exit 1
    fi
    if [ "$remote_rc" -ne 0 ]; then
      fm_send_known_undelivered_cleanup ||
        echo "error: known-undelivered pending-reply state could not be reset for $TARGET_TASK_ID" >&2
      echo "error: steer not sent to remote apprentice $TARGET_REMOTE_ID (the remote steering-inbox record could not be written; the remote leg's stderr above has the reason)" >&2
      exit 1
    fi
    # The remote record is durable delivery, exactly as a local enqueue is.
    if [ -n "$PENDING_REPLY_CORR" ]; then
      if fm_pending_reply_confirm_delivery "$STATE" "$PENDING_REPLY_CORR"; then
        :
      else
        delivery_commit_status=$?
        if [ "$delivery_commit_status" = 2 ]; then
          echo "notice: the steer was durably recorded in the remote inbox, but its pending-reply delivery commit failed; a durable recovery marker was stored and the watcher will reconcile it. Do not resend." >&2
        else
          echo "warning: reply-tracking-degraded (steer delivered, do not resend): the steer was durably recorded in the remote inbox, but its pending-reply delivery commit and recovery marker both failed, so the reply expectation for this request may not reconcile on its own. Inspect $STATE." >&2
        fi
      fi
    fi
    if [ -n "$RESOLVE_KEYS" ]; then
      fm_send_close_resolved_keys "$RESOLVE_ANSWER_TEXT" || exit 1
      fm_send_feed_resolved_holds "$RESOLVE_ANSWER_TEXT" || exit 1
    fi
    exit 0
  fi
  if [ "$INBOX_PLANE" = 1 ]; then
    INBOX_TASK_ID=$(fm_send_id_from_meta "$TARGET_META")
    INBOX_DELIVERY_LOCK=$(fm_task_inbox_delivery_lock_path "$STATE" "$INBOX_TASK_ID")
    if ! fm_task_inbox_lock_acquire "$INBOX_DELIVERY_LOCK"; then
      if [ "$PENDING_REPLY_CREATED" = 1 ] && [ -n "$PENDING_REPLY_CORR" ]; then
        fm_pending_reply_discard_undelivered "$STATE" "$PENDING_REPLY_CORR" || true
      fi
      echo "error: steer not sent to $INBOX_TASK_ID: its inbox delivery lock could not be acquired" >&2
      exit 1
    fi
    INBOX_META_LOCK=$(fm_meta_lock_path "$TARGET_META") || {
      fm_lock_release "$INBOX_DELIVERY_LOCK"
      exit 1
    }
    if ! fm_task_inbox_lock_acquire "$INBOX_META_LOCK"; then
      fm_lock_release "$INBOX_DELIVERY_LOCK"
      if [ "$PENDING_REPLY_CREATED" = 1 ] && [ -n "$PENDING_REPLY_CORR" ]; then
        fm_pending_reply_discard_undelivered "$STATE" "$PENDING_REPLY_CORR" || true
      fi
      echo "error: steer not sent to $INBOX_TASK_ID: its task metadata could not be locked for final delivery validation" >&2
      exit 1
    fi
    CURRENT_INBOX_TARGET=
    CURRENT_INBOX_BACKEND=
    CURRENT_INBOX_SPAWN_GEN=
    if [ -f "$TARGET_META" ]; then
      CURRENT_INBOX_TARGET=$(fm_backend_target_of_meta "$TARGET_META")
      CURRENT_INBOX_BACKEND=$(fm_backend_of_meta "$TARGET_META")
      CURRENT_INBOX_SPAWN_GEN=$(fm_meta_get "$TARGET_META" spawn_gen)
    fi
    if [ "$CURRENT_INBOX_TARGET" != "$T" ] ||
      [ "$CURRENT_INBOX_BACKEND" != "$TARGET_BACKEND" ] ||
      { [ -n "${FM_SEND_EXPECTED_SPAWN_GEN:-}" ] &&
        [ "$CURRENT_INBOX_SPAWN_GEN" != "$FM_SEND_EXPECTED_SPAWN_GEN" ]; } ||
      [ -n "$(fm_meta_get "$TARGET_META" remote_host)" ]; then
      fm_lock_release "$INBOX_META_LOCK"
      fm_lock_release "$INBOX_DELIVERY_LOCK"
      if [ "$PENDING_REPLY_CREATED" = 1 ] && [ -n "$PENDING_REPLY_CORR" ]; then
        fm_pending_reply_discard_undelivered "$STATE" "$PENDING_REPLY_CORR" || true
      fi
      echo "error: steer not sent to $INBOX_TASK_ID: the task retired or changed endpoint during target resolution" >&2
      exit 1
    fi
    if [ "${FM_SEND_IDEMPOTENT:-0}" = 1 ]; then
      INBOX_RECORD=$(fm_task_inbox_write_idempotent "$STATE" "$INBOX_TASK_ID" "$MESSAGE" \
        "${FIRE_AND_FORGET_ID:+fire-and-forget}") || inbox_write_rc=$?
    else
      INBOX_RECORD=$(fm_task_inbox_write "$STATE" "$INBOX_TASK_ID" "$MESSAGE" \
        "${FIRE_AND_FORGET_ID:+fire-and-forget}") || inbox_write_rc=$?
    fi
    if [ "${inbox_write_rc:-0}" -ne 0 ]; then
      fm_lock_release "$INBOX_META_LOCK"
      fm_lock_release "$INBOX_DELIVERY_LOCK"
      if [ "$PENDING_REPLY_CREATED" = 1 ] && [ -n "$PENDING_REPLY_CORR" ]; then
        fm_pending_reply_discard_undelivered "$STATE" "$PENDING_REPLY_CORR" || true
      fi
      echo "error: steer not sent to $INBOX_TASK_ID: its inbox record could not be written under $STATE/$INBOX_TASK_ID.inbox" >&2
      exit 1
    fi
    fm_lock_release "$INBOX_META_LOCK"
    fm_lock_release "$INBOX_DELIVERY_LOCK"
    # Enqueue IS durable delivery to the task's record: mark the pending
    # expectation delivered now, without resolving it - only a correlated
    # parent report acknowledges the request.
    if [ -n "$PENDING_REPLY_CORR" ]; then
      if fm_pending_reply_confirm_delivery "$STATE" "$PENDING_REPLY_CORR"; then
        :
      else
        delivery_commit_status=$?
        if [ "$delivery_commit_status" = 2 ]; then
          echo "notice: the steer was recorded at $INBOX_RECORD, but its pending-reply delivery commit failed; a durable recovery marker was stored and the watcher will reconcile it. Do not resend." >&2
        else
          # Both the commit and its recovery marker failed. The durable inbox
          # record is what delivers the steer, so the send still SUCCEEDED:
          # a nonzero here would read as undelivered to every automated caller
          # and invite a duplicate enqueue - the exact defect this plane
          # removes. Surface the degradation as its own distinct,
          # non-resend-inviting condition instead: reply tracking for this
          # request may not resolve or escalate on its own until an operator
          # inspects it.
          echo "warning: reply-tracking-degraded (steer delivered, do not resend): the steer was durably recorded at $INBOX_RECORD, but its pending-reply delivery commit and recovery marker both failed, so the reply expectation for this request may not reconcile on its own. Inspect $STATE." >&2
        fi
      fi
    fi
    # The answer is durably sent: close each answered decision at enqueue time
    # (answerer-closes; see the header contract).
    if [ -n "$RESOLVE_KEYS" ]; then
      fm_send_close_resolved_keys "$RESOLVE_ANSWER_TEXT" || exit 1
      fm_send_feed_resolved_holds "$RESOLVE_ANSWER_TEXT" || exit 1
    fi
    # Ring the doorbell, best-effort: no ring outcome changes the exit status,
    # because the watcher owns loss detection from here, either through its
    # bounded re-ring ladder or direct unavailable-endpoint recovery.
    ring_rc=0
    fm_task_inbox_ring "$TARGET_BACKEND" "$T" "$INBOX_RECORD" "$EXPECTED_LABEL" || ring_rc=$?
    ring_retry="the watcher will re-ring"
    case "$ring_rc" in
    1|2|4)
      if [ -z "$FIRE_AND_FORGET_ID" ]; then
        case "$(fm_task_inbox_due_action "$STATE" "$INBOX_TASK_ID")" in
        escalate\ *) ring_retry="the watcher will escalate the oldest unread steer before any further ring" ;;
        esac
      elif [ -e "${FM_CONFIG_OVERRIDE:-$FM_HOME/config}/wait-no-turns" ]; then
        if fm_task_inbox_mark_retry "$STATE" "$INBOX_TASK_ID" "$INBOX_RECORD"; then
          ring_retry="the watcher will ring it once more"
        else
          ring_retry="its one retry ring could not be recorded, so nothing will ring it again"
        fi
      else
        ring_retry="the watcher owes it no retry ring"
      fi
      if oldest_record=$(fm_task_inbox_oldest_unhandled "$STATE" "$INBOX_TASK_ID") \
        && oldest_cause=$(fm_task_inbox_escalation_cause "$STATE" "$INBOX_TASK_ID" "$oldest_record"); then
        if [ "$oldest_cause" = blocked ]; then
          ring_retry="will be delivered once the terminal unblocks"
        elif [ -z "$FIRE_AND_FORGET_ID" ]; then
          ring_retry="the watcher has already escalated the oldest unread steer and will ring nothing until that one is handled"
        fi
      fi
      ;;
    esac
    case "$ring_rc" in
    1) echo "fm-send: doorbell skipped (composer visibly holds pending text); the steer is durably recorded at $INBOX_RECORD and $ring_retry" >&2 ;;
    2) echo "fm-send: doorbell did not reach $T; the steer is durably recorded at $INBOX_RECORD and $ring_retry" >&2 ;;
    3) echo "fm-send: doorbell not typed because the agent in $T has exited; the steer is durably recorded at $INBOX_RECORD for recovery (stuck-homunculus-recovery), and the watcher will not re-ring a dead pane" >&2 ;;
    4)
      if [ -n "${FM_TASK_INBOX_RING_DIALOG:-}" ]; then
        echo "fm-send: doorbell refused because $T shows a dialog ($FM_TASK_INBOX_RING_DIALOG) that a typed line or Enter would answer, so nothing was typed; the steer is durably recorded at $INBOX_RECORD and $ring_retry. Someone at that terminal has to answer the dialog" >&2
      else
        if [ -n "$RESOLVE_KEYS" ]; then
          blocked_hint="The terminal's status may still be catching up with the decision this send resolved"
        else
          blocked_hint="An open or wizard-held decision on the task reads as blocked until it is resolved"
        fi
        echo "fm-send: doorbell refused because the terminal $T reports it is blocked waiting on input, so nothing was typed (never forced); the steer is durably recorded at $INBOX_RECORD and $ring_retry. $blocked_hint" >&2
      fi
      ;;
    esac
    exit 0
  fi
  # Slash commands open a completion popup in some TUIs (verified on codex);
  # submitting too fast selects nothing, so give the popup time to settle before
  # the (retried) Enter. Codex opens the same kind of popup for a `$<skill>`
  # invocation, so a `$...` message to a codex target gets the same settle. That
  # `$` case is scoped to codex on purpose: unlike `/`, a leading `$` commonly
  # starts ordinary text ("$5/month", "$HOME"), so a universal `$` rule would
  # needlessly slow plain text to claude/opencode/pi. The target backend's
  # verified submit retry still backs the settle up either way.
  case "$*" in
  /*) settle=1.2 ;;
  \$*)
    if [ "$TARGET_HARNESS" = codex ]; then settle=1.2; else settle=0.3; fi
    ;;
  *) settle=0.3 ;;
  esac
  # Per-harness submit-confirm budget. agy's bare `>` composer verdict is
  # `unknown`, so a landed submit is acknowledged only by the idle-to-busy
  # transition poll, and agy renders its verified busy footer well after the
  # shared budget expires: ~1.5s after Enter for a short steer, ~4-5s for a
  # realistic longer brief (live-measured, agy 1.2.1), against the shared
  # default's 3 x 0.4s. With the shared default a typed steer to an agy
  # endpoint was reported exit-1 non-delivery for a message that landed and
  # ran, inviting a duplicate resend. agy typed targets get a longer default
  # budget (~8s at the default cadence, twice the worst measured render); an
  # explicit FM_SEND_RETRIES still wins, and every other harness keeps the
  # shared 3-retry default untouched.
  case "$TARGET_HARNESS" in
    agy) retries=${FM_SEND_RETRIES:-20} ;;
    *) retries=${FM_SEND_RETRIES:-3} ;;
  esac
  sleep_s=${FM_SEND_SLEEP:-0.4}
  # Type once, submit, verify. Only exact empty confirms delivery; every other
  # verdict preserves the loud refusal boundary. Only LOCAL targets reach this
  # block: remote text rides the inbox leg above, and remote --key exits
  # earlier.
  send_rc=0
  if verdict=$(fm_backend_send_text_submit "$TARGET_BACKEND" "$T" "$MESSAGE" "$retries" "$sleep_s" "$settle" "$EXPECTED_LABEL"); then
    :
  else
    send_rc=$?
  fi
  if [ "$send_rc" -ne 0 ]; then
    fm_send_known_undelivered_cleanup ||
      echo "error: known-undelivered pending-reply state could not be reset for $TARGET_TASK_ID" >&2
    echo "error: text not sent to $T ($TARGET_BACKEND send failed; tried $RESOLUTION_TRIED)" >&2
    exit 1
  fi
  case "$verdict" in
  empty)
    ;;
  send-failed)
    fm_send_known_undelivered_cleanup ||
      echo "error: known-undelivered pending-reply state could not be reset for $TARGET_TASK_ID" >&2
    echo "error: text not sent to $T ($TARGET_BACKEND send failed; tried $RESOLUTION_TRIED)" >&2
    exit 1
    ;;
  pending)
    # The text was typed into the live target and Enter was sent; only the
    # submit read-back stayed unconfirmed (e.g. a busy harness queues the
    # steer and keeps rendering it). That is not a proven failure, so never
    # re-type the message: verify the pane instead. Exit 3 is the documented
    # delivered-unconfirmed status.
    # The pending-reply expectation is deliberately NOT discarded here:
    # dropping it would silently stop tracking a marked request that very
    # likely landed. It stays armed on its unconfirmed-delivery marker, so a
    # correlated report still resolves it and an unanswered one still
    # surfaces through the library's own reconciliation
    # (bin/fm-pending-reply-lib.sh).
    echo "fm-send: text delivered to $T but submission is unconfirmed (verdict=pending; tried $RESOLUTION_TRIED); do not retype or blindly resend - verify with fm-peek.sh, then re-send '--key Enter' only if the composer still holds the text" >&2
    exit 3
    ;;
  unconfirmed)
    # An API backend's outcome is unproven: a lost reply or an error that can
    # follow a commit (T3 Code commits a send before it answers). Like
    # pending, delivery is unproven
    # rather than refused, so the pending-reply expectation stays armed; the
    # adapter retains the logical delivery's request id under the retry policy
    # in docs/t3code-backend.md. A marked apprentice request is the exception:
    # a plain rerun mints a new
    # correlation, so its text and request id differ, and the armed attempt
    # refuses a resend of this one.
    if [ -n "$PENDING_REPLY_CORR" ]; then
      echo "fm-send: delivery to $T is unconfirmed (verdict=unconfirmed: the $TARGET_BACKEND outcome is unproven, a lost reply or an error that can follow a commit; tried $RESOLUTION_TRIED); do not resend - a rerun mints a new pending-reply correlation and would deliver twice; correlation $PENDING_REPLY_CORR stays armed, so verify with fm-peek.sh and let its reply or the watcher's reconciliation settle it" >&2
    else
      echo "fm-send: delivery to $T is unconfirmed (verdict=unconfirmed: the $TARGET_BACKEND outcome is unproven, a lost reply or an error that can follow a commit; tried $RESOLUTION_TRIED); verify with fm-peek.sh, and resend only the identical text, which reuses its request id" >&2
    fi
    exit 3
    ;;
  *)
    if [ "$PENDING_REPLY_CREATED" = 1 ] && [ -n "$PENDING_REPLY_CORR" ]; then
      fm_pending_reply_discard_undelivered "$STATE" "$PENDING_REPLY_CORR" || true
    fi
    echo "error: text not submitted to $T (delivery unconfirmed; verdict=${verdict:-unknown}; tried $RESOLUTION_TRIED)" >&2
    exit 1
    ;;
  esac
  # Delivery confirmed. Mark the pending expectation delivered without resolving
  # it: only a correlated parent report acknowledges the request.
  if [ -n "$PENDING_REPLY_CORR" ]; then
    if fm_pending_reply_confirm_delivery "$STATE" "$PENDING_REPLY_CORR"; then
      :
    else
      delivery_commit_status=$?
      if [ "$delivery_commit_status" = 2 ]; then
        echo "error: text was delivered to $T, but its pending-reply delivery commit failed; a durable recovery marker was stored and the watcher will reconcile it. Do not resend." >&2
      else
        echo "error: text was delivered to $T, but its pending-reply delivery commit and recovery marker both failed. Do not resend; inspect $STATE manually." >&2
      fi
      exit 1
    fi
  fi
  # Delivery is fully confirmed: close each answered decision in this home's
  # ledger (answerer-closes; see the header contract).
  if [ -n "$RESOLVE_KEYS" ]; then
    fm_send_close_resolved_keys "$RESOLVE_ANSWER_TEXT" || exit 1
    fm_send_feed_resolved_holds "$RESOLVE_ANSWER_TEXT" || exit 1
  fi
  # Submit landed with exact empty. Confirmation only proves the text was
  # accepted; the harness still needs a beat to spin up the
  # turn before its busy footer shows. Pause so an immediate peek catches the
  # homunculus actually working instead of the stale idle pane. FM_SEND_SETTLE=0
  # disables it. Scoped to this path only, never the shared submit core.
  [ "${FM_SEND_SETTLE:-1}" = 0 ] || sleep "${FM_SEND_SETTLE:-1}"
fi
