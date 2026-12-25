#!/usr/bin/env bash
# shellcheck disable=SC2034 # Probe/relaunch output globals are read by sourcing callers.
# fm-apprentice-liveness-lib.sh - shared persistent-apprentice endpoint liveness
# probing and recovery. bin/fm-bootstrap.sh owns the session-start sweep and
# bin/fm-watch.sh owns the ordinary-supervision poll tick; both drive this
# library so classification handling and the guarded relaunch path stay
# single-sourced here.
#
# An apprentice's recorded endpoint is the tmux window, herdr pane, T3 thread,
# or remote peer it runs in. Probing classifies that endpoint through the owning
# backend adapter's fm_backend_agent_state (local) or the remote control script's
# state verb (remote), which returns one of:
#
#   alive       - a primary-agent runtime is positively running
#   dead        - no agent remains in a pane, or T3 reports a failed run
#   missing     - the endpoint itself is gone
#   ambiguous   - backend inventory could not prove either way
#   unreadable  - backend state exists but could not be parsed
#   unverified  - the endpoint is recorded under a session this home does not
#                 own, so probing is not authorized
#   parked      - remote only: dead or missing, and the host itself holds the
#                 deliberate-stop record described below
#
# Only `dead` and `missing` authorize recovery, and only while no deliberate
# stop is on record: bin/fm-control.sh exit leaves state/<id>.control-parked,
# and a dead or missing endpoint under that record reads `parked`, so neither
# driver relaunches it or reports it again. A remote apprentice is stopped on
# its own host (docs/remote-apprentices.md "Stop on purpose"), so its record
# lives there and only the remote state verb reports it; a host whose Pondorb
# copy predates that word still answers dead or missing
# and is relaunched. An explicit launch drops the record once its endpoint is
# ready: `bin/fm-control.sh <id> relaunch` while the stopped local endpoint still
# exists, `bin/fm-spawn.sh <id> --apprentice` once it is gone. A check that
# positively reads the apprentice `alive` again drops it too, however it was
# restarted, after which a crash is recovered as before. The probe and recovery functions
# below own whether that means resuming the endpoint or proving its close before
# replacement; docs/t3code-backend.md owns T3's native status meanings.
# `ambiguous`, `unreadable`, and `unverified` leave the endpoint untouched -
# relaunching on inconclusive evidence could create a second endpoint beside a
# live one - and an unreachable remote host is never evidence of death, so a
# remote route is never replaced by a local endpoint.
#
# Replacement relaunch goes through `bin/fm-spawn.sh <id> --apprentice` with
# FM_SPAWN_NO_GUARD=1, the same guarded path every recovery uses. A local mate
# is pinned to its recorded backend. That path re-resolves placement from the
# task's own metadata and registry route, so a
# remote mate is relaunched on its recorded remote host through bin/fm-on.sh -
# never as a local replacement - behind fm-spawn's own readiness gate and
# per-task spawn lock.
#
# Modes:
#   full - session-start sweep: remote routes run the full readiness repair
#          sequence before probing, and an alive remote route is revalidated
#          (route readable, backend matches the recorded one) so the sweep
#          reports drift.
#   poll - watcher tick: remote routes take one read-only state probe per
#          check; repair still happens, but inside fm-spawn's launch gate only
#          when a relaunch is actually authorized.
#
# Concurrency: fm_apprentice_liveness_lock serializes probe+kill+relaunch per
# task across the bootstrap sweep and the watcher tick, so a concurrent
# relaunch can never be observed mid-flight as a dead endpoint and killed.
# A separate per-home lock serializes relaunches of different mates, since each
# fresh spawn owns the same task-set lock. The watcher uses its spawn timeout
# as the lock-wait bound; an untimed sweep defaults to 600 seconds.
# The attempt ledger (.apprentice-relaunch-<id>, one line per attempt plus one
# per outcome) is both the durable relaunch record and the input to the
# watcher's relaunch bound; teardown removes it.
#
# Relaunch pause: state/.apprentice-relaunch-bound-<id> pauses automatic
# relaunch of that mate in both drivers. The watcher writes it once the bound
# above is spent, and either driver writes it at once when a relaunch ends in
# fm-spawn.sh's not-installed status (FM_SM_LIVE_RUNTIME_MISSING_RC), because
# retrying cannot succeed until the runtime is installed. While it exists,
# neither driver relaunches the mate. A probe that reads the mate live lifts
# it (a `rearmed` ledger row restores the full attempt budget), so the way out
# is an explicit `bin/fm-spawn.sh <id> --apprentice` once the cause is fixed;
# teardown removes it.

# fm-spawn.sh's exit status for a runtime program that is not installed; its
# header "Exit status" owns the meaning.
FM_SM_LIVE_RUNTIME_MISSING_RC=69

set -u

FM_SM_LIVE_LIB_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

# shellcheck source=bin/fm-backend.sh
. "$FM_SM_LIVE_LIB_DIR/fm-backend.sh"
# shellcheck source=bin/fm-remote-readiness-lib.sh
. "$FM_SM_LIVE_LIB_DIR/fm-remote-readiness-lib.sh"
# shellcheck source=bin/fm-timeout-lib.sh
. "$FM_SM_LIVE_LIB_DIR/fm-timeout-lib.sh"

# Per-task probe+kill+relaunch serialization. A busy lock means another
# supervisor (the other sweep, or a racing tick) is mid-episode on this mate;
# callers skip and let that episode finish rather than probe a moving target.
# The lock helpers live in bin/fm-wake-lib.sh, which creates the state
# directory when sourced; load it only when a lock is actually taken so that
# sourcing this library stays side-effect free for read-only bootstrap runs.
fm_sm_live_require_locks() {
  command -v fm_lock_try_acquire >/dev/null 2>&1 && return 0
  # shellcheck source=bin/fm-wake-lib.sh
  . "$FM_SM_LIVE_LIB_DIR/fm-wake-lib.sh"
}

fm_apprentice_liveness_lock() {  # <id>
  fm_sm_live_require_locks || return 1
  fm_lock_try_acquire "$STATE/.apprentice-liveness-$1.lock"
}

fm_apprentice_liveness_unlock() {  # <id>
  fm_sm_live_require_locks || return 0
  fm_lock_release "$STATE/.apprentice-liveness-$1.lock" 2>/dev/null || true
}

# Turn a local relaunchable verdict into `parked` while the deliberate-stop
# record for <id> stands (header). Its presence alone is the signal, so a record that
# cannot be read still keeps the apprentice stopped rather than relaunching it.
fm_sm_live_honor_park() {  # <id>
  local park="$STATE/$1.control-parked" launch="bin/fm-spawn.sh $1 --apprentice"
  [ -e "$park" ] || [ -L "$park" ] || return 0
  # A stop keeps the endpoint, which a fresh spawn refuses to launch beside.
  [ "$FM_SM_LIVE_STATE" != dead ] || launch="bin/fm-control.sh $1 relaunch"
  FM_SM_LIVE_STATUS=parked FM_SM_LIVE_KILL=0 FM_SM_LIVE_RESUME=0
  FM_SM_LIVE_REASON="stopped on purpose (bin/fm-control.sh exit left $park); left stopped until an explicit $launch"
}

# A local apprentice positively running again has ended its deliberate stop, so
# drop the record before it can hide a later crash. The caller holds the
# liveness lock, which bin/fm-control.sh exit also holds from before it writes
# the record until its stop is settled, so a stop in progress keeps its record.
fm_sm_live_end_park() {  # <id>
  local park="${STATE:?}/${1:?}.control-parked"
  rm -f "$park" 2>/dev/null \
    || FM_SM_LIVE_LINE="$FM_SM_LIVE_LINE; its old deliberate-stop record $park could not be removed and would keep it down after a crash"
}

fm_sm_live_first_line() {
  printf '%s\n' "$1" | sed -n '1s/[[:space:]]\{1,\}/ /g;1p'
}

# The last `error:` line of spawn output, without its prefix: fm-spawn.sh's
# refusal, which for a not-installed runtime names the missing program.
fm_sm_live_last_error() {
  printf '%s\n' "$1" | sed -n 's/^error: *//p' | tail -n 1
}

fm_apprentice_liveness_paused() {  # <id>
  [ -e "$STATE/.apprentice-relaunch-bound-$1" ] || [ -L "$STATE/.apprentice-relaunch-bound-$1" ]
}

# Record the relaunch pause; fails when the marker cannot be written.
fm_apprentice_liveness_pause() {  # <id> <state-word>
  printf '%s\t%s\n' "$(date +%s)" "$2" > "$STATE/.apprentice-relaunch-bound-$1" 2>/dev/null
}

# Lift the relaunch pause after a live probe: ledger `rearmed`, then remove the
# marker. Fails, leaving the pause in place, when either step fails.
fm_apprentice_liveness_rearm() {  # <id>
  fm_apprentice_liveness_ledger_add "$1" rearmed || return 1
  rm -f "$STATE/.apprentice-relaunch-bound-$1" 2>/dev/null
}

# One line per relaunch attempt and one per outcome, keyed by epoch, plus a
# `rearmed` row when a live probe lifts a parked mate. The watcher bound counts
# `attempt` rows inside its window and after the last `rearmed` row; the whole
# file is the durable per-mate relaunch record the wizard can count to see
# frequency. Fails when the row cannot be appended.
fm_apprentice_liveness_ledger_add() {  # <id> <attempt|relaunched|failed|rearmed>
  printf '%s\t%s\n' "$(date +%s)" "$2" >> "$STATE/.apprentice-relaunch-$1" 2>/dev/null
}

# Count of attempt rows no older than <window-secs> that follow the last
# `rearmed` row. An absent ledger counts
# zero; an existing ledger that cannot be read fails rather than counting zero.
fm_apprentice_liveness_recent_attempts() {  # <id> <window-secs>
  local id=$1 window=$2 now cutoff ledger
  ledger="$STATE/.apprentice-relaunch-$id"
  if [ ! -e "$ledger" ] && [ ! -L "$ledger" ]; then
    printf '0\n'
    return 0
  fi
  now=$(date +%s)
  cutoff=$((now - window))
  awk -F '\t' -v cutoff="$cutoff" \
    '$2 == "rearmed" { n = 0; next } $1 ~ /^[0-9]+$/ && $1 >= cutoff && $2 == "attempt" { n++ } END { print n + 0 }' \
    "$ledger" 2>/dev/null
}

# fm_apprentice_liveness_probe <meta> <id> <full|poll>
#
# Probe of one registered apprentice's recorded endpoint. It never touches the
# endpoint; its one write drops the deliberate-stop record of a local apprentice
# that positively reads alive (header). Populates:
#
#   FM_SM_LIVE_STATUS  silent | alive | relaunchable | parked | skipped
#   FM_SM_LIVE_STATE   the raw classifier/state word
#   FM_SM_LIVE_KILL    1 when relaunch must first kill a confirmed-dead local
#                      endpoint (its shell husk occupies the name)
#   FM_SM_LIVE_RESUME  1 when relaunch continues the endpoint in place instead
#                      of replacing it: a T3 thread whose last run failed is
#                      still readable and takes a new turn on its own
#                      transcript, so it is resumed, never replaced
#   FM_SM_LIVE_CAUSE   relaunch cause phrase, on relaunchable
#   FM_SM_LIVE_WHERE   backend=<b> or host=<h>, on relaunchable
#   FM_SM_LIVE_REASON  exact skip suffix, on skipped
#   FM_SM_LIVE_LINE    verbose already-live line body, on alive
#
# `silent` means the meta records no endpoint at all - that shape is owned by
# apprentice-provisioning recovery, not liveness. `parked` is a dead or missing
# endpoint whose stop is on record as deliberate (header); FM_SM_LIVE_REASON
# then says so, and the caller leaves it stopped without a notification.
#
# The caller must hold fm_apprentice_liveness_lock for <id>.
fm_apprentice_liveness_probe() {  # <meta> <id> <full|poll>
  local meta=$1 id=$2 mode=$3
  FM_SM_LIVE_STATUS=skipped FM_SM_LIVE_STATE=unknown FM_SM_LIVE_KILL=0 FM_SM_LIVE_RESUME=0
  FM_SM_LIVE_CAUSE='' FM_SM_LIVE_WHERE='' FM_SM_LIVE_REASON='' FM_SM_LIVE_LINE=''
  local window harness remote_host remote_rc out agent_state readiness_reason route_out remote_backend expected_remote_backend
  window=$(fm_meta_get "$meta" window)
  [ -n "$window" ] || { FM_SM_LIVE_STATUS=silent; return 0; }
  harness=$(fm_meta_get "$meta" harness)
  remote_host=$(fm_meta_get "$meta" remote_host)
  if [ -n "$remote_host" ]; then
    # A record written before rex existed carries no remote_backend; those
    # endpoints are herdr.
    expected_remote_backend=$(fm_meta_get "$meta" remote_backend)
    [ -n "$expected_remote_backend" ] || expected_remote_backend=herdr
    if [ "$mode" = full ]; then
      remote_rc=0
      fm_remote_readiness_ensure "$FM_SM_LIVE_LIB_DIR" "$id" "$expected_remote_backend" || remote_rc=$?
      if [ "$remote_rc" -eq 255 ]; then
        FM_SM_LIVE_REASON="remote host unavailable or endpoint state unknown; route preserved on $remote_host"
        return 0
      fi
      if [ "$remote_rc" -ne 0 ]; then
        readiness_reason=$(printf '%s\n' "$FM_REMOTE_READINESS_OUT" \
          | awk '/^check [^=]+=(fixable|human):|^error:/ { print; exit }')
        [ -n "$readiness_reason" ] || readiness_reason=$(fm_sm_live_first_line "$FM_REMOTE_READINESS_OUT")
        [ -n "$readiness_reason" ] || readiness_reason="unknown readiness failure"
        FM_SM_LIVE_REASON="remote readiness failed on $remote_host: $readiness_reason"
        return 0
      fi
    fi
    if out=$("$FM_SM_LIVE_LIB_DIR/fm-on.sh" "$id" fm-remote-apprentice-control.sh state "$id" < /dev/null 2>/dev/null); then
      remote_rc=0
    else
      remote_rc=$?
    fi
    if [ "$remote_rc" -eq 255 ]; then
      FM_SM_LIVE_REASON="remote host unavailable or endpoint state unknown; route preserved on $remote_host"
      return 0
    fi
    if [ "$remote_rc" -ne 0 ]; then
      FM_SM_LIVE_REASON="remote endpoint probe unreadable on $remote_host"
      return 0
    fi
    agent_state=$(printf '%s\n' "$out" | tail -1)
    FM_SM_LIVE_STATE=$agent_state
    case "$agent_state" in
      alive)
        if [ "$mode" = full ]; then
          if route_out=$("$FM_SM_LIVE_LIB_DIR/fm-on.sh" "$id" fm-remote-apprentice-control.sh route "$id" < /dev/null 2>/dev/null); then
            remote_rc=0
          else
            remote_rc=$?
          fi
          if [ "$remote_rc" -eq 255 ]; then
            FM_SM_LIVE_REASON="remote host unavailable or endpoint route unknown; route preserved on $remote_host"
            return 0
          fi
          if [ "$remote_rc" -ne 0 ]; then
            FM_SM_LIVE_REASON="alive remote endpoint route is unreadable on $remote_host; inspect and migrate or retire it explicitly"
            return 0
          fi
          remote_backend=$(printf '%s\n' "$route_out" | sed -n 's/^backend=//p' | tail -1)
          if ! fm_backend_capable "$remote_backend" remote-apprentice; then
            FM_SM_LIVE_REASON="alive remote endpoint is recorded on backend '${remote_backend:-missing}'; migrate or retire it explicitly"
            return 0
          fi
          if [ "$remote_backend" != "$expected_remote_backend" ]; then
            FM_SM_LIVE_REASON="alive remote endpoint runs on backend '$remote_backend', but this home recorded '$expected_remote_backend'; migrate or retire it explicitly"
            return 0
          fi
        fi
        FM_SM_LIVE_STATUS=alive
        FM_SM_LIVE_LINE="remote apprentice $id already live (host=$remote_host)"
        ;;
      dead|missing)
        FM_SM_LIVE_STATUS=relaunchable
        FM_SM_LIVE_CAUSE="remote endpoint $agent_state on its configured host"
        FM_SM_LIVE_WHERE="host=$remote_host"
        ;;
      parked)
        FM_SM_LIVE_STATUS=parked
        FM_SM_LIVE_REASON="stopped on purpose on its host $remote_host; left stopped until an explicit bin/fm-spawn.sh $id --apprentice"
        ;;
      ambiguous|unreadable|unverified)
        FM_SM_LIVE_REASON="remote endpoint state is $agent_state on $remote_host"
        ;;
      *)
        FM_SM_LIVE_REASON="remote endpoint returned an invalid state"
        ;;
    esac
    return 0
  fi

  local backend target
  backend=$(fm_backend_of_meta "$meta")
  target=$(fm_backend_target_of_meta "$meta")
  [ -n "$target" ] || target="$window"
  agent_state=$(fm_backend_agent_state "$backend" "$target" 2>/dev/null) || agent_state=unreadable
  case "$harness" in
    claude|codex|opencode|pi|pi-signed|grok|kimi|omp) ;;
    *)
      case "$agent_state" in dead|missing) agent_state=unverified-harness ;; esac
      ;;
  esac
  FM_SM_LIVE_STATE=$agent_state
  case "$agent_state" in
    alive)
      FM_SM_LIVE_STATUS=alive
      FM_SM_LIVE_LINE="apprentice $id already live (backend=$backend)"
      fm_sm_live_end_park "$id"
      ;;
    dead|missing)
      FM_SM_LIVE_STATUS=relaunchable
      if [ "$agent_state" = dead ] && [ "$backend" = t3code ]; then
        FM_SM_LIVE_RESUME=1
        FM_SM_LIVE_CAUSE="a failed run on its still-readable T3 thread, resumed in place"
      elif [ "$agent_state" = dead ]; then
        FM_SM_LIVE_KILL=1
        FM_SM_LIVE_CAUSE="confirmed agent absence on existing endpoint"
      else
        # A T3 thread reads missing once archived, which T3 may still be
        # finishing; its idempotent kill re-proves the close before a
        # replacement thread is launched. An hc terminal reads missing once
        # finished, which the core keeps listing until it is removed; its
        # kill removes that record, so the app shows no dead apprentice tab
        # beside the replacement, and is a silent success when it is gone.
        case "$backend" in t3code|hc) FM_SM_LIVE_KILL=1 ;; esac
        FM_SM_LIVE_CAUSE="recorded endpoint confidently missing"
      fi
      FM_SM_LIVE_WHERE="backend=$backend"
      fm_sm_live_honor_park "$id"
      ;;
    ambiguous)
      FM_SM_LIVE_REASON="existing endpoint has ambiguous agent process (backend=$backend)"
      ;;
    unreadable)
      FM_SM_LIVE_REASON="endpoint probe unreadable (backend=$backend)"
      ;;
    unverified-harness)
      FM_SM_LIVE_REASON="recorded harness '$harness' is unverified for recovery (backend=$backend)"
      ;;
    *)
      FM_SM_LIVE_REASON="agent recovery classifier unverified (backend=$backend)"
      ;;
  esac
  return 0
}

# fm_apprentice_liveness_relaunch <meta> <id> [timeout-secs]
#
# Acts on a `relaunchable` probe verdict for <id>: takes the per-home relaunch
# lock, records the attempt, kills a confirmed-dead local endpoint if required
# (FM_SM_LIVE_KILL), runs the guarded spawn, then records its outcome.
# On t3code a close that cannot be proven stops there: the thread and its
# metadata stay as recorded, the verdict becomes skipped, and nothing is
# spawned, because a second thread beside a live one is the duplicate
# supervisor recovery must never create. Other backends keep their existing
# best-effort kill. FM_SM_LIVE_RESUME instead sends the endpoint's backend
# resume turn and spawns nothing.
# The header owns the lock-wait bounds. A positive timeout separately
# wraps the spawn in fm_run_timed so a watcher poll stays bounded; 124/137 mean
# the bound fired. Returns the spawn exit status; combined spawn output is in
# FM_SM_LIVE_OUT and the status in FM_SM_LIVE_RC. When the lock wait expires,
# the ledger cannot be read, or the attempt row cannot be appended, nothing is
# killed or spawned and no attempt is recorded: the verdict becomes
# FM_SM_LIVE_STATUS=skipped with FM_SM_LIVE_REASON set and this returns 1.
# A local apprentice stopped on purpose while this waited for the lock is left
# stopped the same way, with FM_SM_LIVE_STATUS=parked; that is not a failure.
# Caller holds the liveness lock and owns reporting.
fm_apprentice_liveness_relaunch() {  # <meta> <id> [timeout-secs]
  local meta=$1 id=$2 timeout=${3:-} relaunch_lock wait_seconds rc=0
  FM_SM_LIVE_OUT='' FM_SM_LIVE_RC=0
  if ! fm_apprentice_liveness_recent_attempts "$id" 0 >/dev/null; then
    FM_SM_LIVE_STATUS=skipped
    FM_SM_LIVE_REASON="relaunch ledger $STATE/.apprentice-relaunch-$id is unreadable; endpoint left $FM_SM_LIVE_STATE"
    FM_SM_LIVE_RC=1
    return 1
  fi
  fm_sm_live_require_locks || return 1
  relaunch_lock="$STATE/.apprentice-relaunch.lock"
  wait_seconds=${timeout:-600}
  if ! fm_lock_acquire_wait_bounded "$relaunch_lock" "$wait_seconds"; then
    FM_SM_LIVE_STATUS=skipped
    FM_SM_LIVE_REASON="another apprentice relaunch still owns the per-home relaunch lock after ${wait_seconds}s; endpoint left $FM_SM_LIVE_STATE"
    FM_SM_LIVE_RC=1
    return 1
  fi
  [ -n "$(fm_meta_get "$meta" remote_host)" ] || fm_sm_live_honor_park "$id"
  if [ "$FM_SM_LIVE_STATUS" = parked ]; then
    fm_lock_release "$relaunch_lock" || true
    FM_SM_LIVE_RC=1
    return 1
  fi
  if ! fm_apprentice_liveness_ledger_add "$id" attempt; then
    fm_lock_release "$relaunch_lock" || true
    FM_SM_LIVE_STATUS=skipped
    FM_SM_LIVE_REASON="relaunch ledger $STATE/.apprentice-relaunch-$id is unwritable; endpoint left $FM_SM_LIVE_STATE"
    FM_SM_LIVE_RC=1
    return 1
  fi
  if [ "$FM_SM_LIVE_KILL" = 1 ]; then
    local backend target window
    backend=$(fm_backend_of_meta "$meta")
    target=$(fm_backend_target_of_meta "$meta")
    if [ -z "$target" ]; then
      window=$(fm_meta_get "$meta" window)
      target=$window
    fi
    if [ "$backend" != t3code ]; then
      if [ -n "$target" ]; then
        if [ "$backend" = rex ]; then
          local home
          home=$(fm_meta_get "$meta" home)
          [ -n "$home" ] || home=$(fm_meta_get "$meta" worktree)
          ( unset FM_ROOT_OVERRIDE; FM_HOME="$home" FM_ROOT="$home" STATE="$home/state" fm_backend_kill "$backend" "$target" ) 2>/dev/null || true
        else
          fm_backend_kill "$backend" "$target" 2>/dev/null || true
        fi
      fi
    elif [ -n "$target" ] && ! fm_backend_kill "$backend" "$target" 2>/dev/null; then
      fm_apprentice_liveness_ledger_add "$id" failed || true
      FM_SM_LIVE_STATUS=skipped
      fm_lock_release "$relaunch_lock" || true
      FM_SM_LIVE_REASON="could not prove the old $backend endpoint $target closed; it and its record are left in place, not replaced"
      FM_SM_LIVE_RC=1
      return 1
    fi
  fi
  if [ "$FM_SM_LIVE_RESUME" = 1 ]; then
    local target
    target=$(fm_backend_target_of_meta "$meta")
    if fm_backend_source t3code && FM_SM_LIVE_OUT=$(fm_backend_t3code_resume_failed "$target" 2>&1); then
      fm_apprentice_liveness_ledger_add "$id" relaunched || true
    else
      rc=$?
      FM_SM_LIVE_RC=$rc
      fm_apprentice_liveness_ledger_add "$id" failed || true
    fi
    fm_lock_release "$relaunch_lock" || true
    return "$rc"
  fi
  # The respawn stays on the backend the mate is recorded on: a changed
  # config/backend applies to new spawns, and moving a live mate to another
  # backend is the explicit `fm-control.sh <id> relaunch --backend` path.
  # A remote mate's backend is its host's, so it is never pinned from here.
  local -a respawn_args=("$id" --apprentice)
  [ -n "$(fm_meta_get "$meta" remote_host)" ] || respawn_args+=(--backend "$(fm_backend_of_meta "$meta")")
  if [ -n "$timeout" ]; then
    FM_SM_LIVE_OUT=$(FM_SPAWN_NO_GUARD=1 fm_run_timed "$timeout" "$FM_ROOT/bin/fm-spawn.sh" "${respawn_args[@]}" 2>&1) || rc=$?
  else
    FM_SM_LIVE_OUT=$(FM_SPAWN_NO_GUARD=1 "$FM_ROOT/bin/fm-spawn.sh" "${respawn_args[@]}" 2>&1) || rc=$?
  fi
  FM_SM_LIVE_RC=$rc
  if [ "$rc" -eq 0 ]; then
    fm_apprentice_liveness_ledger_add "$id" relaunched || true
  else
    fm_apprentice_liveness_ledger_add "$id" failed || true
  fi
  fm_lock_release "$relaunch_lock" || true
  return "$rc"
}
