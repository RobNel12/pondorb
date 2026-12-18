#!/usr/bin/env bash
# Record the main home's exact-head approval for one local apprentice's
# local-only task, so that apprentice lands it itself with
# bin/fm-merge-local.sh <task-id> in the checkout its landing route designates.
#
# Run it in the home that registered the apprentice, after the wizard approves
# that exact commit (or under the project's standing yolo merge authority), then
# relay the approval to the apprentice with bin/fm-send.sh. Recording an
# approval never touches the checkout; the apprentice's own guarded fast-forward
# does the landing.
#
# Refuses unless the apprentice is registered once on a LOCAL route, its home
# carries the matching identity marker, its task record is a local-only ship
# whose project resolves to the checkout this home's landing route grants that
# apprentice, <head> is the full commit id equal to the task's recorded local
# done head, and the task's ship branch in that checkout still points at it.
# The approval binds apprentice, task, checkout, head, and the task's spawn
# generation, so a later done report, relaunch, or branch move leaves it stale
# and the apprentice's landing refuses. Approving again replaces it.
# bin/fm-apprentice-landing-lib.sh owns the route and approval records.
# Usage: fm-apprentice-land-approve.sh <apprentice-id> <task-id> <head>
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
DATA="${FM_DATA_OVERRIDE:-$FM_HOME/data}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
# shellcheck source=bin/fm-pr-lib.sh
. "$SCRIPT_DIR/fm-pr-lib.sh"
# shellcheck source=bin/fm-backlog-transition-lib.sh
. "$SCRIPT_DIR/fm-backlog-transition-lib.sh"
# shellcheck source=bin/fm-dod-lib.sh
. "$SCRIPT_DIR/fm-dod-lib.sh"
# shellcheck source=bin/fm-apprentice-landing-lib.sh
. "$SCRIPT_DIR/fm-apprentice-landing-lib.sh"
# shellcheck source=bin/fm-lease-lib.sh
. "$SCRIPT_DIR/fm-lease-lib.sh"

die() { echo "error: $*" >&2; exit 1; }

case "${1:-}" in -h|--help) awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"; exit 0 ;; esac
[ "$#" -eq 3 ] || { echo "usage: fm-apprentice-land-approve.sh <apprentice-id> <task-id> <head>" >&2; exit 2; }
APPRENTICE=$1
TASK=$2
HEAD=$3
case "$APPRENTICE" in ''|*[!A-Za-z0-9._-]*) die "invalid apprentice id: $APPRENTICE" ;; esac
fm_pr_task_id_valid "$TASK" || die "invalid task id: $TASK"
case "$HEAD" in ''|*[!0-9a-f]*) die "approve a full lowercase commit id, not '$HEAD'" ;; esac
case ${#HEAD} in 40|64) ;; *) die "approve a full commit id, not the abbreviated '$HEAD'" ;; esac

# Merge authority is main-owned; the Pi supervision branch never approves.
fm_lease_forbid_branch "apprentice landing approval (fm-apprentice-land-approve)"

REG="$DATA/apprentices.md"
apprentice_registry_validate_bindings "$REG" apprentice_registry_path_key "$APPRENTICE" \
  || die "$APPRENTICE_REGISTRY_ERROR"
[ "$APPRENTICE_REGISTRY_MATCH_REMOTE" -eq 0 ] \
  || die "apprentice $APPRENTICE is on a remote route; remote apprentices never land local-only work"
SUB_HOME=$(fm_landing_canonical_dir "$APPRENTICE_REGISTRY_MATCH_HOME") \
  || die "apprentice $APPRENTICE's home is unreachable: $APPRENTICE_REGISTRY_MATCH_HOME"
MARKER="$SUB_HOME/.fm-apprentice-home"
{ [ -f "$MARKER" ] && [ ! -L "$MARKER" ] && [ "$(sed -n '1p' "$MARKER")" = "$APPRENTICE" ]; } \
  || die "$SUB_HOME is not the seeded home of apprentice $APPRENTICE"

META="$SUB_HOME/state/$TASK.meta"
{ [ -f "$META" ] && [ ! -L "$META" ]; } || die "apprentice $APPRENTICE has no task record for $TASK"
[ "$(fm_dod_meta_value "$META" mode)" = local-only ] || die "task $TASK is not a local-only task"
PROJ=$(fm_dod_meta_value "$META" project)
CHECKOUT=$(fm_landing_canonical_dir "$PROJ") || die "task $TASK's project checkout is unreachable: $PROJ"
rc=0; fm_landing_route_find "$(fm_landing_routes_path "$DATA")" checkout "$CHECKOUT" || rc=$?
case "$rc" in
  0) [ "$FM_LANDING_APPRENTICE" = "$APPRENTICE" ] \
       || die "checkout $CHECKOUT lands through apprentice $FM_LANDING_APPRENTICE, not $APPRENTICE" ;;
  1) die "this home grants apprentice $APPRENTICE no landing route for checkout $CHECKOUT" ;;
  *) die "$FM_LANDING_ERROR" ;;
esac

RECORDED=$(fm_dod_local_done_head "$META") \
  || die "task $TASK has no accepted ready head yet; approve only after the apprentice reports it ready"
[ "$HEAD" = "$RECORDED" ] \
  || die "task $TASK is ready at $RECORDED, not $HEAD; review and approve the recorded head"
BRANCH=$(fm_dod_meta_value "$META" branch)
[ -n "$BRANCH" ] || BRANCH="fm/$TASK"
[ "$(git -C "$CHECKOUT" rev-parse --verify --quiet "refs/heads/$BRANCH^{commit}" 2>/dev/null)" = "$HEAD" ] \
  || die "branch $BRANCH in $CHECKOUT no longer points at $HEAD"
fm_backlog_meta_spawn_gen_optional "$META" "$SUB_HOME/state" || die "$FM_BACKLOG_TRANSITION_ERROR"

APPROVAL=$(fm_landing_approval_path "$STATE" "$APPRENTICE" "$TASK")
fm_landing_approval_write "$APPROVAL" "$APPRENTICE" "$TASK" "$CHECKOUT" "$HEAD" "$FM_BACKLOG_META_SPAWN_GEN" \
  || die "could not record the approval at $APPROVAL"
echo "approved $TASK at $HEAD for apprentice $APPRENTICE to land in $CHECKOUT"
echo "next: relay it with bin/fm-send.sh $APPRENTICE; the apprentice runs bin/fm-merge-local.sh $TASK"
