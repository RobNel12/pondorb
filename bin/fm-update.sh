#!/usr/bin/env bash
# Self-update a running pondorb and its apprentices to the latest origin.
#
# Mechanical half of the /updatepondorb skill. Fast-forwards the running
# pondorb repo's default branch from origin, then fast-forwards every
# registered apprentice home.
#
# Self-update source. The optional local, gitignored, not-inherited
# $FM_HOME/config/self-update-source replaces origin as the source for this
# command ONLY. It holds one line, "<remote> <branch>", naming a remote that
# already exists in this repository and a branch on it (for example a fork
# branch carrying unmerged fixes on top of upstream). When it is present:
#   - the primary fetches exactly that branch into refs/remotes/<remote>/<branch>
#     and fast-forwards to it under the same guards as the origin path;
#   - local apprentices advance to the primary's resulting default-branch commit
#     (the same commit the startup apprentice sync follows), importing it from
#     the primary first when a standalone clone lacks it;
#   - a remote apprentice is unchanged: its host runs its own copy of this
#     command, which reads the config of that host's code root, so a remote
#     home follows the source only when that code root has the same file.
# Absent, behaviour is exactly the origin path. A present but unreadable or
# malformed file, an unknown remote, or an invalid branch name stops the whole
# update before anything moves; it never falls back to origin. Nothing else
# reads the file: worker spawns, review diffs, the cleanup landed-work test,
# lint, and default-branch detection keep using origin. The fast-forward-only
# guards still apply, so the named branch must only ever move forward.
#
# Before fetching, each source remote (origin, or the self-update source) is
# checked for reachability once per object store by bin/fm-remote-reach-lib.sh;
# an unreachable one skips its targets with "unreachable (remedy on stderr)"
# and prints the exact remedy for its URL's transport on stderr, rather than
# a bare "fetch failed".
#
# Local homes are treehouse worktrees or standalone clones; remote routes update
# their configured code root on that host and then fast-forward the persistent
# home to that root. FAST-FORWARD ONLY, exactly like
# fm-tower-sync.sh: never force, never create a merge commit, never stash.
# An apprentice divergence whose complete local tree result is already present at
# the target is reconciled with reset --keep; every other unsafe target is
# skipped and reported, with divergence recorded durably by fm-ff-lib.sh.
# A tracked-files update never touches the gitignored operational
# dirs (data/, state/, config/, projects/, .no-mistakes/), so an apprentice's
# in-flight work is never disrupted. Worktrees of this repo share one object
# store, so a single fetch refreshes them all; standalone-clone homes are
# fetched on their own. Apprentice homes are leased at a detached HEAD on the
# default branch, so a fast-forward there advances HEAD only and never touches
# any other worktree's checkout or the shared `main` branch.
#
# The fast-forward mechanics live in bin/fm-ff-lib.sh (base_mode "origin" here);
# the same library drives local and remote parent-targeted apprentice sync, so
# there is one ff implementation, not several.
#
# It does NOT re-read AGENTS.md or nudge apprentices itself - those are LLM /
# tmux actions the skill performs. The script's job is the safe git mechanics
# plus a parseable summary telling the caller what to do next:
#   - one status line per target (updated/already current/skipped)
#   - reread-pondorb: yes|no    (did the running pondorb's instructions change)
#   - restart-apprentices: fm-<id>...|none (every live apprentice this pass left
#     on the update target's tip - advanced OR already there - whose recorded
#     runtime can prove a restart)
#   - nudge-apprentices: fm-<id>...|none   (the residual: live apprentices on
#     that same tip whose runtime CANNOT prove a restart, so the older re-read
#     steer is all that is honest for them)
#
# The two sets are disjoint, and restart is UNCONDITIONAL on a successful update
# of that home. It is deliberately not gated on the git diff: replacing the agent
# is the only thing that re-resolves the launch-time wiring - turn-end hooks,
# harness flags, per-harness feature switches - which a running agent froze when
# it started and which no changed_instr list describes. An unchanged tracked
# surface therefore is NOT evidence that the running agent is already on the
# current behavior, so an ALREADY-CURRENT home restarts too.
#
# Only two things keep a live mate out of the restart set, and neither is papered
# over as a reload:
#   - its home was SKIPPED (dirty, uniquely diverged, offline, unsafe). It is not
#     on the new bytes, nothing here forces, stashes, or discards it, and it gets
#     no action at all. A divergence remains in the durable reconciliation record
#     that this or a later bootstrap/update pass surfaces.
#   - its runtime cannot prove the old agent stopped and a replacement came up
#     (bin/fm-apprentice-restart-lib.sh owns that test), so it falls to the
#     honest re-read steer and is reported as a nudge, never as a reload.
# A positively dead or missing endpoint has no agent to replace and is left to
# the ordinary startup recovery; one stopped on purpose is left stopped.
#
# A fast-forward that lands changes bytes under bin/ in place, which desyncs
# the trust binding of any locally armed fm-procevent-when watch whose action
# executable lives in the updated repo; left alone, the watch's next fire
# would be wrongly refused. After each home's own update (primary and every
# local apprentice), this script best-effort runs that home's own
# fm-procevent-when.sh rebind-all to republish those bindings against the new
# bytes; a failure there is swallowed rather than failing the update.
#
# Usage: fm-update.sh [--help]
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
APPRENTICES_MD="$FM_HOME/data/apprentices.md"
# shellcheck source=bin/fm-ff-lib.sh
. "$SCRIPT_DIR/fm-ff-lib.sh"
# shellcheck source=bin/fm-apprentice-restart-lib.sh
. "$SCRIPT_DIR/fm-apprentice-restart-lib.sh"

"$SCRIPT_DIR/fm-guard.sh" || true

usage() { echo "usage: fm-update.sh [--help]" >&2; }

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
  usage
  exit 0
fi
[ $# -eq 0 ] || { usage; exit 1; }

# --- self-update source ----------------------------------------------------

SELF_UPDATE_SOURCE_FILE="$FM_HOME/config/self-update-source"
SELF_UPDATE_REMOTE=""
SELF_UPDATE_BRANCH=""

self_update_source_refuse() {  # <reason>
  echo "error: $SELF_UPDATE_SOURCE_FILE: $1; fix it or remove it to update from origin" >&2
  exit 1
}

# Parse config/self-update-source into SELF_UPDATE_REMOTE and SELF_UPDATE_BRANCH.
# Absent leaves both empty (the origin path); anything present but unusable exits.
read_self_update_source() {
  local content remote branch extra lines
  [ -e "$SELF_UPDATE_SOURCE_FILE" ] || [ -L "$SELF_UPDATE_SOURCE_FILE" ] || return 0
  if [ -L "$SELF_UPDATE_SOURCE_FILE" ] || [ ! -f "$SELF_UPDATE_SOURCE_FILE" ] \
    || [ ! -r "$SELF_UPDATE_SOURCE_FILE" ]; then
    self_update_source_refuse "not a readable regular file"
  fi
  content=$(cat "$SELF_UPDATE_SOURCE_FILE") || self_update_source_refuse "cannot be read"
  lines=$(printf '%s\n' "$content" | grep -c '')
  [ "$lines" -eq 1 ] || self_update_source_refuse "expected exactly one line \"<remote> <branch>\""
  case "$content" in
    *[[:cntrl:]]*) self_update_source_refuse "contains a control character" ;;
  esac
  read -r remote branch extra <<EOF
$content
EOF
  if [ -z "$remote" ] || [ -z "$branch" ] || [ -n "$extra" ]; then
    self_update_source_refuse "expected exactly one line \"<remote> <branch>\""
  fi
  case "$remote" in
    -*|*/*) self_update_source_refuse "invalid remote name '$remote'" ;;
  esac
  git -C "$FM_ROOT" remote get-url "$remote" >/dev/null 2>&1 \
    || self_update_source_refuse "remote '$remote' does not exist in $FM_ROOT"
  case "$branch" in
    -*) self_update_source_refuse "invalid branch name '$branch'" ;;
  esac
  git check-ref-format "refs/heads/$branch" >/dev/null 2>&1 \
    || self_update_source_refuse "invalid branch name '$branch'"
  SELF_UPDATE_REMOTE=$remote
  SELF_UPDATE_BRANCH=$branch
}

read_self_update_source

# --- main pondorb repo ---------------------------------------------------

reread_pondorb="no"
if [ -n "$SELF_UPDATE_REMOTE" ]; then
  echo "self-update source: $SELF_UPDATE_REMOTE $SELF_UPDATE_BRANCH (config/self-update-source)"
  primary_base="refs/remotes/$SELF_UPDATE_REMOTE/$SELF_UPDATE_BRANCH"
  if ! fm_remote_reach_check "$FM_ROOT" "$SELF_UPDATE_REMOTE" "$FM_ROOT"; then
    FF_STATUS="skipped"
    FF_INSTR=""
    echo "pondorb: skipped: $SELF_UPDATE_REMOTE unreachable (remedy on stderr)"
  elif git -C "$FM_ROOT" fetch --quiet --no-tags "$SELF_UPDATE_REMOTE" \
    "+refs/heads/$SELF_UPDATE_BRANCH:$primary_base" 2>/dev/null; then
    ff_target "$FM_ROOT" "pondorb" "$primary_base" no no
  else
    FF_STATUS="skipped"
    FF_INSTR=""
    echo "pondorb: skipped: fetch of $SELF_UPDATE_REMOTE $SELF_UPDATE_BRANCH failed"
  fi
else
  ff_target "$FM_ROOT" "pondorb" origin no no
fi
if [ "$FF_STATUS" = "updated" ]; then
  if [ -n "$FF_INSTR" ]; then
    reread_pondorb="yes"
  fi
  # A fast-forward changes bin/'s bytes out from under any locally armed
  # fm-procevent-when watch's trust binding, with no tampering involved; left
  # alone, the very next fire is refused and the watch dies silently. Refresh
  # every such watch now, right after the update that broke it. FM_ROOT_OVERRIDE
  # is passed explicitly rather than relying on the script's own location: this
  # process's own FM_ROOT is the repo that was just updated, which is not
  # always where this very script file happens to live (FM_ROOT_OVERRIDE, as
  # this test suite uses to point fm-update.sh at a fixture checkout).
  FM_HOME="$FM_HOME" FM_ROOT_OVERRIDE="$FM_ROOT" "$SCRIPT_DIR/fm-procevent-when.sh" rebind-all || true
fi

# --- apprentices -----------------------------------------------------------
# Every live apprentice this pass leaves on the update target is restarted,
# whether it advanced or was already there. The header above owns why the git
# diff does not gate that, and which two conditions - a skipped home, an
# unprovable runtime - are the only ways a live mate stays out of the restart set.

# FF_NUDGE_WINDOWS and FF_SEEN_HOMES are the sweep's own accumulators and are
# reset here per its contract; the instruction-gated nudge set is the session-start
# sweep's threshold, not this command's, so only the two sets below are read.
FF_NUDGE_WINDOWS=""
FF_SEEN_HOMES=""
FF_RESTART_WINDOWS=""
FF_STEER_WINDOWS=""

apprentice_agent_may_be_alive() {  # <id>
  local id=$1 meta="$STATE/$1.meta" remote_host state=unreadable
  remote_host=$(fm_meta_get "$meta" remote_host)
  if [ -n "$remote_host" ]; then
    state=$("$SCRIPT_DIR/fm-on.sh" "$id" \
      fm-remote-apprentice-control.sh state "$id" < /dev/null 2>/dev/null) || state=unreadable
  elif fm_backend_validate_task_endpoint "$meta" "$id" >/dev/null 2>&1; then
    state=$(fm_backend_agent_state "$FM_BACKEND_VALIDATED_BACKEND" \
      "$FM_BACKEND_VALIDATED_TARGET" 2>/dev/null) || state=unreadable
  fi
  case "$state" in
    dead|missing|parked) return 1 ;;
    *) return 0 ;;
  esac
}

selector_claimed() {  # <selector>
  case " $FF_RESTART_WINDOWS $FF_STEER_WINDOWS " in
    *" $1 "*) return 0 ;;
  esac
  return 1
}

# Route one apprentice whose home this pass left on the target commit. Restart is
# the outcome unless its runtime cannot prove one, in which case it keeps the
# re-read steer and is reported as a nudge rather than as a reload. A stopped
# endpoint has no agent to replace and is left to startup recovery.
claim_settled_apprentice() {  # <id>
  local id=$1
  selector_claimed "fm-$id" && return 0
  apprentice_agent_may_be_alive "$id" || return 0
  if fm_apprentice_restart_capable "$STATE/$id.meta"; then
    FF_RESTART_WINDOWS="$FF_RESTART_WINDOWS fm-$id"
  else
    FF_STEER_WINDOWS="$FF_STEER_WINDOWS fm-$id"
  fi
}

# bin/fm-ff-lib.sh calls this for each local home it left AT the base with a live
# endpoint - status "updated" or "current" alike. A skipped home never gets here.
fm_ff_after_apprentice_settled() {  # <id> <home> <window> <status> <instr>
  # Same bin/-changed-out-from-under-a-watch problem as the primary home
  # above, for a local apprentice's own worktree; "current" means bin/ did
  # not move there this pass, so there is nothing to rebind. Run the
  # apprentice's OWN copy of the script, explicitly overriding FM_ROOT to its
  # own worktree rather than letting an outer FM_ROOT_OVERRIDE (this process's
  # own, if the caller set one) leak into the child and misscope it.
  if [ "${4:-}" = "updated" ] && [ -x "$2/bin/fm-procevent-when.sh" ]; then
    FM_HOME="$2" FM_ROOT_OVERRIDE="$2" "$2/bin/fm-procevent-when.sh" rebind-all || true
  fi
  claim_settled_apprentice "$1"
}

# The local apprentice target: origin by default, or the primary's resulting
# default-branch commit under a configured self-update source (see header).
apprentice_base=origin
if [ -n "$SELF_UPDATE_REMOTE" ]; then
  if apprentice_base=$(primary_head_commit "$FM_ROOT"); then
    FF_IMPORT_FROM="$FM_ROOT"
  else
    apprentice_base=""
  fi
fi

# Live direct reports first: state/<id>.meta with kind=apprentice carries the
# authoritative home= path.
if [ -n "$apprentice_base" ]; then
  sweep_live_apprentice_metas "$STATE" "$apprentice_base" yes
else
  echo "local apprentices: skipped: primary default-branch commit cannot be resolved"
fi

# Registry backstop: an apprentice registered in data/apprentices.md but without
# a live meta (e.g. between restarts) is still its persistent on-disk home.
if [ -f "$APPRENTICES_MD" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      "- "*) ;;
      *) continue ;;
    esac
    if ! apprentice_registry_parse_line "$line"; then
      echo "apprentice registry: skipped malformed entry: $line" >&2
      continue
    fi
    id=$APPRENTICE_REGISTRY_ID
    home=$APPRENTICE_REGISTRY_HOME
    if [ "$APPRENTICE_REGISTRY_REMOTE" -eq 1 ]; then
      if remote_out=$("$SCRIPT_DIR/fm-on.sh" "$id" fm-remote-apprentice-control.sh update "$id" < /dev/null 2>&1); then
        remote_result=$(printf '%s\n' "$remote_out" | tail -1)
        case "$remote_result" in
          synced:*)
            remote_detail=${remote_result#synced: }
            # The host reports its advance as "<commit> instr=<paths>"; a host
            # whose Pondorb copy predates that suffix reports the commit alone.
            # The suffix is now reporting detail only: the routing below no longer
            # reads it, so an older host's silence can no longer downgrade a
            # restartable mate to a steer.
            case "$remote_detail" in
              *' instr='*)
                remote_instr=${remote_detail##* instr=}
                remote_commit=${remote_detail%% instr=*}
                ;;
              *) remote_instr=""; remote_commit=$remote_detail ;;
            esac
            if [ -n "$remote_instr" ]; then
              echo "remote apprentice $id: updated on $APPRENTICE_REGISTRY_HOST ($remote_commit, instructions changed: $remote_instr)"
            else
              echo "remote apprentice $id: updated on $APPRENTICE_REGISTRY_HOST ($remote_commit)"
            fi
            if [ -f "$STATE/$id.meta" ] && grep -qx 'kind=apprentice' "$STATE/$id.meta"; then
              claim_settled_apprentice "$id"
            fi
            ;;
          current:*)
            echo "remote apprentice $id: already current on $APPRENTICE_REGISTRY_HOST (${remote_result#current: })"
            # Already on the target commit is a SUCCESSFUL update of that home,
            # so it earns the same restart as one that had to advance.
            if [ -f "$STATE/$id.meta" ] && grep -qx 'kind=apprentice' "$STATE/$id.meta"; then
              claim_settled_apprentice "$id"
            fi
            ;;
          *) echo "remote apprentice $id: skipped on $APPRENTICE_REGISTRY_HOST: malformed update result" >&2 ;;
        esac
      else
        echo "remote apprentice $id: skipped on $APPRENTICE_REGISTRY_HOST: ${remote_out%%$'\n'*}" >&2
      fi
    elif [ -n "$apprentice_base" ]; then
      process_apprentice "$id" "$home" "" "$apprentice_base" yes
    fi
  done < "$APPRENTICES_MD"
fi

# --- caller action summary -------------------------------------------------

# claim_settled_apprentice puts each live settled mate in exactly one set, so the
# two lines below are disjoint by construction: no mate is ever restarted and
# then also steered about the instructions it just relaunched on.

echo "reread-pondorb: $reread_pondorb"
echo "restart-apprentices:${FF_RESTART_WINDOWS:- none}"
echo "nudge-apprentices:${FF_STEER_WINDOWS:- none}"
