#!/usr/bin/env bash
# fm-scry-snapshot.sh - compact, bounded, TOON-by-default scry projection.
#
# A thin wrapper OVER the canonical bin/fm-tower-snapshot.sh. It does not parse
# tower state itself: it shells out to `fm-tower-snapshot.sh --json`, projects that
# complete structured contract down to the small set of fields a "pick up where I
# left off" read needs, and renders TOON at the output boundary. The internal data
# model stays JSON (`--json` prints it verbatim); TOON is the default agent-facing
# format per the AXI standard, and TOON/JSON are parity representations of the same
# projected model. The projection is view-specific: it DROPS fields from the scry
# output, it never removes them from - or otherwise weakens - the canonical snapshot,
# which stays complete.
# Open decision rows retain a bounded summary for overview use and a full question
# for decision presentation, including all options recorded in the hold reason.
#
# By default the canonical snapshot performs bounded concurrent remote-ledger reads
# for registered remote homes under one shared collection budget and may atomically
# refresh its parent-side ledger cache. It MAY surface PR URLs already recorded in
# task meta (recorded_prs), but performs no live GitHub discovery or checks. Live PR
# discovery/checks happen ONLY under --include-prs; all gh coupling lives in that
# branch and never in the canonical snapshot. The default output states explicitly
# (the prs: line and the omitted[] surfaces) what was not requested, so an absence is
# never ambiguous.
#
# This wrapper consumes canonical status decisions plus canonically normalized
# backlog roles, unresolved blockers, and wizard actionability.
# Contributions project cached coverage and required actors from fm-contributions.sh;
# only wizard rows are exposed, with counts for the other actors and unmeasured homes. It never infers
# decisions from report or visual-review prose or reimplements snapshot semantics.
# Afoot (in_flight) projects every main live worker plus every active child
# from every readable apprentice ledger, independently of that home's
# scry_state. Each row's name is the durable task title when nonblank and
# its durable task id otherwise, so renderers always receive a task-identifying
# label instead of having to substitute run status. A main row's given_name
# is the task's recorded given name (bin/fm-given-name-lib.sh, through the
# canonical snapshot) or null; an apprentice child's is null. Each apprentices[]
# row carries its apprentice's recorded given name the same way. A home classified
# wizard_decision because it has an open
# wizard hold still contributes each working child as its own Afoot row;
# the home row on apprentices[] keeps the decision and gate classification.
# Wizard-hold placement follows the canonical snapshot's hold_bucket and
# nothing else; this wrapper never inspects hold reason or body prose. The
# buckets are total and mutually exclusive, so every wizard hold appears in
# exactly one decision bucket and none can fall through both. An actively worked
# held task may also appear in Afoot. A "live" hold is a default Wizard's Call
# entry; "blocked", "dated", and "aged" leave the default Wizard's Call, render
# as Foreseen Next gates stating why (the blocking work, the until date, or the
# floored age), and are counted in omitted[].
# --all-decisions reveals every wizard hold available within the bounded snapshot
# and drops its gate, so a hold is never in both Wizard's Call and Foreseen Next.
# Aging is a projection safety net only; the durable
# deferral remains re-holding with --until.
#
# Ordinary Foreseen Next gates are ordered by durable filed date, newest first,
# before the FM_SCRY_GATES bound is applied. Gates without a comparable filed
# date keep their input order after dated gates. The synthetic (return-catchup)
# posture row is reserved ahead of that ordering and bound so it always surfaces.
# A gate's title and reason are shortened for the compact chat digest; --fields
# gate-text adds title_full and reason_full to every gate row, carrying the same
# text with only whitespace collapsed, for surfaces such as the /scry lavish
# board that must never truncate it.
#
# Main-home inventory validity comes from the canonical snapshot's main_inventory
# object (orphan structured in-flight without meta, unstructured current rows).
# Scry never invents Afoot rows from backlog-only ids; it discloses those
# gaps in omitted[] and, when invalid, a Foreseen Next gate line so the four-section
# chat cannot claim an empty tower while main current state is broken.
#
# An open away-return catch-up is disclosed the same way, as a single action-free
# (return-catchup) gate row naming the blockers left to clear or the reason the
# catch-up was retained. Reporting is not ordinary wizard work, so the gate never
# suppresses the digest; an ACTIVE away window still refuses, because the right
# answer there is to run the return first. bin/fm-afk-return.sh owns the gate.
#
# The landed section merges this home's Done with the canonical snapshot's
# apprentice_landed roll-up (fm-tower-snapshot.sh), so merges an apprentice managed -
# recorded in ITS OWN backlog, never the main one - are visible. It stays bounded by
# a per-home cap and an overall cap, with omitted[] disclosure of both and of any
# apprentice home whose backlog was unreadable; no live GitHub call is involved.
# The default landed baseline is balanced across homes: each home keeps its internal
# newest-first ordering, homes iterate in deterministic id order, sparse homes do not
# waste capacity, and --all-landed switches back to the complete global newest-first
# order. Which closed rows either side contributes is bin/fm-landed-lib.sh's rule.
#
# Flags:
#   (default)        compact projection with bounded remote-ledger collection, TOON
#   --json           the same projected model as JSON (machine/debug; parity form)
#   --include-prs    ALSO do live GitHub open-PR discovery + checks
#   --fields <list>  opt in to dropped surfaces: bodies,paths,actions,endpoints,gate-text
#   --all-in-flight  include every in-flight task
#   --all-decisions  include every open decision and wizard hold in the bounded snapshot
#   --all-apprentices include every aggregated apprentice record
#   --all-landed     include every landed record from every home (default: bounded)
#   --all-reports    include the full scout-report inventory (default: relevant only)
#   --all-queued     include every queued gate present in the bounded snapshot
#   --all-recorded-prs include every locally recorded PR
#   --all-unhealthy  include every unhealthy endpoint
#   --all-pr-repos   query every discovered repository under --include-prs
#   -h,--help        usage
#
# Output contract: `fm-scry.v1`. No locks or reports; the underlying snapshot's
# parent-side remote-ledger cache refresh is the only default tower-state mutation.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOWER="$SCRIPT_DIR/fm-tower-snapshot.sh"
# shellcheck source=bin/fm-timeout-lib.sh
# shellcheck disable=SC1091
. "$SCRIPT_DIR/fm-timeout-lib.sh"
# shellcheck source=bin/fm-landed-lib.sh
# shellcheck disable=SC1091
. "$SCRIPT_DIR/fm-landed-lib.sh"  # FM_LANDED_JQ_DEFS: the shared landed selector

# Bounds (overridable for tests / large towers).
FM_SCRY_LANDED=${FM_SCRY_LANDED:-6}
FM_SCRY_LANDED_PER_HOME=${FM_SCRY_LANDED_PER_HOME:-$FM_SCRY_LANDED}
FM_SCRY_IN_FLIGHT=${FM_SCRY_IN_FLIGHT:-20}
FM_SCRY_DECISIONS=${FM_SCRY_DECISIONS:-20}
FM_SCRY_APPRENTICES=${FM_SCRY_APPRENTICES:-20}
FM_SCRY_GATES=${FM_SCRY_GATES:-20}
FM_SCRY_REPORTS=${FM_SCRY_REPORTS:-20}
FM_SCRY_RECORDED_PRS=${FM_SCRY_RECORDED_PRS:-20}
FM_SCRY_UNHEALTHY=${FM_SCRY_UNHEALTHY:-20}
FM_SCRY_PR_REPOS=${FM_SCRY_PR_REPOS:-10}
FM_SCRY_PR_LIMIT=${FM_SCRY_PR_LIMIT:-20}
FM_SCRY_PR_TIMEOUT=${FM_SCRY_PR_TIMEOUT:-20}
case "$FM_SCRY_PR_TIMEOUT" in ''|*[!0-9]*|0) FM_SCRY_PR_TIMEOUT=20 ;; esac
validate_bound() {  # <name> <value>
  case "$2" in ''|*[!0-9]*|0) echo "fm-scry-snapshot: $1 must be a positive integer" >&2; exit 2 ;; esac
}
validate_bound FM_SCRY_LANDED "$FM_SCRY_LANDED"
validate_bound FM_SCRY_LANDED_PER_HOME "$FM_SCRY_LANDED_PER_HOME"
validate_bound FM_SCRY_IN_FLIGHT "$FM_SCRY_IN_FLIGHT"
validate_bound FM_SCRY_DECISIONS "$FM_SCRY_DECISIONS"
validate_bound FM_SCRY_APPRENTICES "$FM_SCRY_APPRENTICES"
validate_bound FM_SCRY_GATES "$FM_SCRY_GATES"
validate_bound FM_SCRY_REPORTS "$FM_SCRY_REPORTS"
validate_bound FM_SCRY_RECORDED_PRS "$FM_SCRY_RECORDED_PRS"
validate_bound FM_SCRY_UNHEALTHY "$FM_SCRY_UNHEALTHY"
validate_bound FM_SCRY_PR_REPOS "$FM_SCRY_PR_REPOS"
validate_bound FM_SCRY_PR_LIMIT "$FM_SCRY_PR_LIMIT"

usage() {
  cat <<'EOF'
usage: fm-scry-snapshot.sh [--json] [--include-prs] [--fields <list>]
                               [--all-in-flight] [--all-decisions]
                               [--all-apprentices] [--all-landed]
                               [--all-reports] [--all-queued]
                               [--all-recorded-prs] [--all-unhealthy]
                               [--all-pr-repos]

Compact scry projection over fm-tower-snapshot.sh. TOON by default.
Default collection performs bounded concurrent remote-ledger reads for registered
remote homes under one shared snapshot budget and may refresh the parent-side cache.
--include-prs additionally performs live GitHub discovery and checks.

Default fields: schema, home, generated, prs,
  in_flight{id,kind,given_name,state,repo,name,doing},
  apprentices{id,given_name,state,doing,provenance,freshness,age_seconds,contradiction,reason},
  apprentice_reconcile{id,spawn_gen,host,kind,ids},
  decisions_open{id,key,verb,summary,question,owner}, landed{id,what,artifact,owner},
  gates{id,title,blocked_by,reason,owner,filed}, reports{id,path}, recorded_prs{id,url},
  unhealthy_endpoints{...} (only when non-empty), omitted{surface,reveal}.
Default gates are selected newest filed first before their bound; undated gates
  retain input order after dated gates.
Decision presentation uses question, the full title and hold reason; summary
  remains a bounded overview and must not substitute for the question/options.
landed merges this home's Done with registered apprentice homes' Done, bounded by
  a per-home cap (FM_SCRY_LANDED_PER_HOME) and an overall cap (FM_SCRY_LANDED),
  with omitted[] disclosure. Default selection is balanced across deterministic home
  order while preserving each home's internal newest-first order; sparse homes do
  not waste capacity. --all-landed reveals the full global newest-first set.
For every registered apprentice, readable structured facts from its own home are
  authoritative, including independently trustworthy surfaces from a partial summary.
  Parent events and bounded terminal reads are labeled fallback or contradiction
  evidence and never become current work. The provenance and freshness fields
  distinguish live and cached ledgers; a home without either is explicitly unreadable.
Opt-in surfaces: --fields bodies|paths|actions|endpoints|gate-text
  (gate-text adds untruncated gates{title_full,reason_full}), --all-in-flight,
  --all-decisions (all open decisions and wizard holds in the bounded snapshot),
  --all-apprentices, --all-landed, --all-reports, --all-queued, --all-recorded-prs,
  --all-unhealthy, --all-pr-repos, --include-prs (adds candidate_prs).
Raise FM_SCRY_PR_LIMIT to expand per-repository open-PR results.
EOF
}

FORMAT=toon
INCLUDE_PRS=0
ALL_REPORTS=0
ALL_QUEUED=0
ALL_IN_FLIGHT=0
ALL_DECISIONS=0
ALL_APPRENTICES=0
ALL_LANDED=0
ALL_RECORDED_PRS=0
ALL_UNHEALTHY=0
ALL_PR_REPOS=0
FIELDS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --json) FORMAT=json ;;
    --include-prs) INCLUDE_PRS=1 ;;
    --all-reports) ALL_REPORTS=1 ;;
    --all-queued) ALL_QUEUED=1 ;;
    --all-in-flight) ALL_IN_FLIGHT=1 ;;
    --all-decisions) ALL_DECISIONS=1 ;;
    --all-apprentices) ALL_APPRENTICES=1 ;;
    --all-landed) ALL_LANDED=1 ;;
    --all-recorded-prs) ALL_RECORDED_PRS=1 ;;
    --all-unhealthy) ALL_UNHEALTHY=1 ;;
    --all-pr-repos) ALL_PR_REPOS=1 ;;
    --fields) shift; FIELDS=${1:-} ;;
    --fields=*) FIELDS=${1#--fields=} ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
  shift
done

command -v jq >/dev/null 2>&1 || { echo "fm-scry-snapshot: jq not found" >&2; exit 1; }

# The shared read-only away-return owner is consulted, not obeyed. An active
# away window still refuses here: the correct answer to a scry request then
# is to run the return first. Return CATCH-UP is different - the wizard is
# back and asking for the picture, so the catch-up posture is reported as
# content (a Foreseen Next gate row) and collection continues. bin/fm-afk-return.sh
# owns both the gate format and the branch distinction; scry reproduces
# neither. Acting on the tower still waits for its `check`.
RETURN_CATCHUP=null
GUARD_RC=0
GUARD_ERR=$("$SCRIPT_DIR/fm-afk-return.sh" guard 2>&1 >/dev/null) || GUARD_RC=$?
if [ "$GUARD_RC" -ne 0 ] && [ "$GUARD_RC" -ne 4 ]; then
  [ -z "$GUARD_ERR" ] || printf '%s\n' "$GUARD_ERR" >&2
  exit "$GUARD_RC"
fi
if [ "$GUARD_RC" -eq 4 ]; then
  CATCHUP_LINE=$("$SCRIPT_DIR/fm-afk-return.sh" catchup-summary) || CATCHUP_LINE=""
  CATCHUP_BLOCKERS=${CATCHUP_LINE%%$'\t'*}
  case "$CATCHUP_BLOCKERS" in ''|*[!0-9]*) CATCHUP_BLOCKERS=0 ;; esac
  CATCHUP_REASON=""
  case "$CATCHUP_LINE" in *"$(printf '\t')"*) CATCHUP_REASON=${CATCHUP_LINE#*$'\t'} ;; esac
  RETURN_CATCHUP=$(jq -n --argjson blockers "$CATCHUP_BLOCKERS" --arg reason "$CATCHUP_REASON" \
    '{pending:true,blockers:$blockers,reason:$reason}')
fi

NOW=${FM_SCRY_NOW:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}
if [ "$ALL_LANDED" = 1 ] || [ "$ALL_APPRENTICES" = 1 ]; then
  if [ "$ALL_LANDED" = 1 ]; then
    SNAP=$(FM_SNAPSHOT_NOW="$NOW" FM_SNAPSHOT_APPRENTICES=0 FM_SNAPSHOT_APPRENTICE_LANDED_PER_HOME=0 "$TOWER" --json) || exit $?
  else
    SNAP=$(FM_SNAPSHOT_NOW="$NOW" FM_SNAPSHOT_APPRENTICES=0 "$TOWER" --json) || exit $?
  fi
else
  SNAP=$(FM_SNAPSHOT_NOW="$NOW" "$TOWER" --json) || exit $?
fi
HOME_LABEL=$(printf '%s' "$SNAP" | jq -er '.fm_home | strings | split("/") | (.[-2:] | join("/"))') \
  || { echo "fm-scry-snapshot: invalid canonical snapshot" >&2; exit 1; }

# --- optional live GitHub PR enrichment -------------------------------------
PR_STATUS='not_requested (run: /scry include PRs)'
CANDIDATE_PRS='[]'
PR_REPOS_TOTAL=0
PR_REPOS_SHOWN=0
PR_ROWS_CAPPED=0
PR_ROWS_MIN_TOTAL=0

# Parse owner/repo from an https or ssh GitHub remote/PR URL; empty if not GitHub.
repo_slug() {  # <url>
  printf '%s' "$1" | sed -n 's#.*github\.com[:/]\([^/]*/[^/]*\)#\1#p' | sed 's#\.git$##; s#/pull/.*$##; s#/$##'
}

# Bounded gh call; prints stdout, non-zero on timeout/failure. gh only.
# bin/fm-timeout-lib.sh owns the bound itself.
gh_bounded() {  # <args...>
  fm_run_timed "$FM_SCRY_PR_TIMEOUT" \
    env GH_PROMPT_DISABLED=1 GH_NO_UPDATE_NOTIFIER=1 gh "$@"
}

if [ "$INCLUDE_PRS" = 1 ]; then
  if ! command -v gh >/dev/null 2>&1; then
    PR_STATUS='unavailable (gh not found)'
  else
    # Candidate repos: recorded pr= URLs plus live worktree origins. Deduped.
    repos=""
    while IFS= read -r u; do
      [ -n "$u" ] || continue
      s=$(repo_slug "$u"); [ -n "$s" ] || continue
      case " $repos " in *" $s "*) : ;; *) repos="$repos $s" ;; esac
    done <<EOF
$(printf '%s' "$SNAP" | jq -r '.tasks[].pr.url // empty')
EOF
    while IFS= read -r wt; do
      [ -n "$wt" ] || continue
      [ -d "$wt" ] || continue
      u=$(git -C "$wt" remote get-url origin 2>/dev/null) || continue
      s=$(repo_slug "$u"); [ -n "$s" ] || continue
      case " $repos " in *" $s "*) : ;; *) repos="$repos $s" ;; esac
    done <<EOF
$(printf '%s' "$SNAP" | jq -r '.tasks[] | select(.kind != "apprentice") | .paths.worktree.path // empty')
EOF

    for repo in $repos; do PR_REPOS_TOTAL=$((PR_REPOS_TOTAL + 1)); done
    nrepos=0; npr=0; nwarn=0; ncapped=0; rows='[]'
    pr_fetch_limit=$((FM_SCRY_PR_LIMIT + 1))
    # The task side of the mapping rides a temp file, not an argv element: a
    # tower snapshot exceeds the ~128KB per-argument exec cap on large towers,
    # and an E2BIG there would drop the repo's PR rows into the warning count.
    tasks_file=$(mktemp "${TMPDIR:-/tmp}/fm-scry-tasks.XXXXXX") \
      || { echo "fm-scry-snapshot: cannot create a temporary tasks file" >&2; exit 1; }
    printf '%s' "$SNAP" | jq '.tasks // []' > "$tasks_file"
    for repo in $repos; do
      if [ "$ALL_PR_REPOS" != 1 ] && [ "$nrepos" -ge "$FM_SCRY_PR_REPOS" ]; then break; fi
      nrepos=$((nrepos + 1))
      out=$(gh_bounded pr list --repo "$repo" --state open --limit "$pr_fetch_limit" \
        --json number,title,url,headRefName,reviewDecision,mergeable,statusCheckRollup 2>/dev/null) \
        || { nwarn=$((nwarn + 1)); continue; }
      [ -n "$out" ] || out='[]'
      repo_result=$(printf '%s' "$out" | jq --arg repo "$repo" --argjson limit "$FM_SCRY_PR_LIMIT" --slurpfile tasks "$tasks_file" '
        ($tasks[0] // []) as $all_tasks
        | def task_for_branch($ref):
            ( [ $all_tasks[] | select((.branch // ("fm/" + .id)) == $ref) | .id ] | .[0] )
            // (if ($ref | startswith("fm/")) then ($ref | ltrimstr("fm/")) else "-" end);
        [ .[] | {
          num:(.number|tostring),
          repo:$repo,
          task:task_for_branch(.headRefName // ""),
          url:(.url // "-"),
          review:(.reviewDecision // "none"),
          mergeable:(.mergeable // "UNKNOWN"),
          checks:(
            (.statusCheckRollup // []) as $c
            | if ($c|length) == 0 then "none"
              elif any($c[]; (.conclusion // .state // "") as $s | ($s=="FAILURE" or $s=="ERROR" or $s=="TIMED_OUT" or $s=="CANCELLED" or $s=="ACTION_REQUIRED")) then "failing"
              elif any($c[]; ((.status // "") != "COMPLETED") and ((.state // "") != "SUCCESS")) then "pending"
              else "passing" end)
        } ] as $rows | {returned:($rows | length), rows:$rows[:$limit]}') || { nwarn=$((nwarn + 1)); continue; }
      returned=$(printf '%s' "$repo_result" | jq '.returned')
      repo_rows=$(printf '%s' "$repo_result" | jq '.rows')
      cnt=$(printf '%s' "$repo_rows" | jq 'length')
      [ "$returned" -gt "$FM_SCRY_PR_LIMIT" ] && ncapped=$((ncapped + 1))
      npr=$((npr + cnt))
      rows=$(jq -n --argjson a "$rows" --argjson b "$repo_rows" '$a + $b')
    done
    rm -f "$tasks_file"
    PR_REPOS_SHOWN=$nrepos
    PR_ROWS_CAPPED=$ncapped
    PR_ROWS_MIN_TOTAL=$((npr + ncapped))
    CANDIDATE_PRS=$rows
    warnnote=""
    [ "$nwarn" -gt 0 ] && warnnote="; ${nwarn} repo(s) unavailable"
    cappednote=""
    [ "$ncapped" -gt 0 ] && cappednote="; ${npr} shown, at least ${PR_ROWS_MIN_TOTAL} open; capped in ${ncapped} repo(s)"
    if [ "$ncapped" -gt 0 ]; then
      PR_STATUS="checked (${nrepos} repos${cappednote}${warnnote})"
    else
      PR_STATUS="checked (${nrepos} repos, ${npr} open${warnnote})"
    fi
  fi
fi

# --- projection: canonical snapshot -> fm-scry.v1 model (JSON) ----------
SCRY_TODAY=${NOW%%T*}
case "$SCRY_TODAY" in
  [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) : ;;
  *) SCRY_TODAY=$(date -u +%Y-%m-%d) ;;
esac
MODEL=$(printf '%s' "$SNAP" | jq \
  --arg home "$HOME_LABEL" \
  --arg now "$NOW" \
  --arg today "$SCRY_TODAY" \
  --arg prs "$PR_STATUS" \
  --arg fields "$FIELDS" \
  --argjson landed_n "$FM_SCRY_LANDED" \
  --argjson landed_per_home_n "$FM_SCRY_LANDED_PER_HOME" \
  --argjson in_flight_n "$FM_SCRY_IN_FLIGHT" \
  --argjson decisions_n "$FM_SCRY_DECISIONS" \
  --argjson apprentices_n "$FM_SCRY_APPRENTICES" \
  --argjson gates_n "$FM_SCRY_GATES" \
  --argjson reports_n "$FM_SCRY_REPORTS" \
  --argjson recorded_prs_n "$FM_SCRY_RECORDED_PRS" \
  --argjson unhealthy_n "$FM_SCRY_UNHEALTHY" \
  --argjson include_prs "$INCLUDE_PRS" \
  --argjson all_in_flight "$ALL_IN_FLIGHT" \
  --argjson all_decisions "$ALL_DECISIONS" \
  --argjson all_apprentices "$ALL_APPRENTICES" \
  --argjson all_landed "$ALL_LANDED" \
  --argjson all_reports "$ALL_REPORTS" \
  --argjson all_queued "$ALL_QUEUED" \
  --argjson all_recorded_prs "$ALL_RECORDED_PRS" \
  --argjson all_unhealthy "$ALL_UNHEALTHY" \
  --argjson pr_repos_total "$PR_REPOS_TOTAL" \
  --argjson pr_repos_shown "$PR_REPOS_SHOWN" \
  --argjson pr_rows_capped "$PR_ROWS_CAPPED" \
  --argjson pr_rows_min_total "$PR_ROWS_MIN_TOTAL" \
  --argjson return_catchup "$RETURN_CATCHUP" \
  --argjson candidate_prs "$CANDIDATE_PRS" "$FM_LANDED_JQ_DEFS"'
  def oneline: if . == null then null else (tostring | gsub("\\s+"; " ")) end;
  def trunc($n): if . == null then null else
    (oneline | if (length > $n) then (.[:$n] + "…") else . end) end;
  def fit($n):
    tostring | gsub("\\s+"; " ")
    | if $n <= 0 then ""
      elif length > $n then (if $n == 1 then "…" else (.[:($n - 1)] + "…") end)
      else . end;
  def live_wizard_call: .hold_bucket == "live";
  def projected_deferred_hold:
    .hold_bucket != null and .hold_bucket != "live";
  def bounded_blocker_note($n):
    ((.unresolved_blocker_ids // []) | map(tostring)) as $ids
    | reduce range(0; $ids | length) as $i
        ({shown:[]};
         ($ids[0:($i + 1)]) as $candidate
         | (($ids | length) - ($i + 1)) as $remaining
         | ("blocked-by " + ($candidate | join(","))
            + (if $remaining > 0 then " +\($remaining) more" else "" end)) as $rendered
         | if ($rendered | length) <= $n then .shown = $candidate else . end)
    | .shown as $shown
    | (($ids | length) - ($shown | length)) as $remaining
    | if ($shown | length) == 0 then "blocked-by +\($remaining) more"
      else ("blocked-by " + ($shown | join(","))
            + (if $remaining > 0 then " +\($remaining) more" else "" end))
      end;
  def hold_note:
    if .hold_bucket == "blocked" then bounded_blocker_note(70)
    elif .hold_bucket == "dated" then ("until " + (.hold_until // "-"))
    elif .hold_bucket == "aged" and .hold_age_days != null then
      ("held " + (.hold_age_days | tostring) + "d")
    else null end;
  def hold_gate_reason:
    (.hold_reason // .blocked_reason // "-") as $base
    | (hold_note) as $note
    | if $note == null then $base else ($note + ": " + $base) end;
  def full_hold_gate_reason:
    (.hold_reason // .blocked_reason // "-") as $base
    | (if .hold_bucket == "blocked" then
         ("blocked-by " + ((.unresolved_blocker_ids // []) | map(tostring) | join(",")))
       else hold_note end) as $note
    | if $note == null then $base else ($note + ": " + $base) end;
  def hold_summary($title; $base):
    (hold_note) as $note
    | if $note == null then (($title + ": " + $base) | trunc(90))
      else ($note | length) as $note_n
      | (86 - $note_n) as $context_n
      | if $context_n < 2 then ($note | fit(90))
        else ([46, ($context_n / 2 | floor)] | min) as $title_n
        | (($title | fit($title_n)) + ": " + $note + ": "
           + ($base | fit($context_n - $title_n)))
        end
      end;
  def as_gate($owner):
    {id, title:(.title | trunc(60)),
     blocked_by:((.unresolved_blocker_ids // []) | if length > 0 then join(",") else "-" end | trunc(120)),
     reason:(hold_gate_reason | trunc(40)), owner:$owner,
     filed:((.since // null) | trunc(40)),
     title_full:(.title | oneline), reason_full:(full_hold_gate_reason | oneline)};
  def gate_text($wanted):
    if $wanted then . else del(.title_full, .reason_full) end;
  def round_robin_landed($n):
    . as $groups
    | [range(0; (($groups | map(length) | max) // 0)) as $i
       | $groups[]
       | select(length > $i)
       | .[$i]][:$n];
  ($fields | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(. != ""))) as $fl
  | (($fl | index("bodies")) != null) as $f_bodies
  | (($fl | index("paths")) != null) as $f_paths
  | (($fl | index("actions")) != null) as $f_actions
  | (($fl | index("endpoints")) != null) as $f_endpoints
  | (($fl | index("gate-text")) != null) as $f_gate_text
  | ([ .backlog.records[] | select(landed_record)
       | {id, title, kind, hold_kind, pr_url, report_path, local_note, completion,
          home:"(main)", home_id:"(main)"} ]) as $main_done
  | ((.apprentice_landed.records) // []) as $mate_done
  | ($main_done + $mate_done) as $all_landed_rows
  | ([ $all_landed_rows | group_by(.home_id)[]
       | sort_by([(.completion.date // ""), .id]) | reverse
       | (if $all_landed == 1 then . else .[:$landed_per_home_n] end) ]) as $per_home_groups
  | ($per_home_groups | add // []) as $per_home_capped
  | ([ $all_landed_rows | group_by(.home_id)[] | select(length > $landed_per_home_n) ] | length) as $home_cap_dropped
  | ($per_home_capped | sort_by([(.completion.date // ""), .id]) | reverse) as $landed_sorted
  | (if $all_landed == 1 then $landed_sorted else ($per_home_groups | round_robin_landed($landed_n)) end) as $done
  | ($done | map(.id)) as $done_ids
  | ([.tasks[] | select(.kind != "apprentice") | .id]) as $live_ids
  | ([.tasks[] | select(.kind != "apprentice" and .current_state.state == "working") | .id]) as $working_ids
  | ([.tasks[] | select((.given_name | type) == "string") | {key:.id, value:.given_name}] | from_entries) as $given_names
  | ($live_ids + $done_ids) as $rel_ids
  | ([ .tasks[]
       | select(.endpoint.exists == false or .endpoint.agent_alive == "dead")
       | {id, backend, target:(.endpoint.target // "-"), exists:.endpoint.exists, agent:.endpoint.agent_alive} ]
     + [ (.apprentice_current.records // [])[] as $m | $m.endpoints[]?
         | select(.endpoint.exists == false or .endpoint.agent_alive == "dead")
         | {id:($m.id + "/" + .id),backend:"apprentice-home",target:(.endpoint.target // "-"),exists:.endpoint.exists,agent:.endpoint.agent_alive} ]) as $unhealthy_all
  | ([ (.apprentice_current.records // [])[]
       | ([.decisions_open[]? | select(.source == "backlog" and .verb == "wizard-hold"
            and live_wizard_call)]) as $wizard_holds
       | ([.holds[]? | select(.source == "backlog")]) as $backlog_holds
       | . + {
           scry_wizard_holds:$wizard_holds,
           scry_holds:(if .current.state == "wizard_decision" then $backlog_holds else .holds end),
           scry_state:(
             if .current.state == "wizard_decision" then
               if ($wizard_holds | length) > 0 then "wizard_decision"
               elif (.active_children | length) > 0 then "active_child_work"
               elif ($backlog_holds | length) > 0 then "externally_held"
               else "unknown" end
             else .current.state end)
         } ]) as $apprentice_views
  | ([ if .apprentice_current.registry.available == false then
         {id:"(registry)",given_name:null,state:"unknown",doing:(.apprentice_current.registry.reason // "Registered apprentice table unavailable"),
          provenance:(.apprentice_current.registry.provenance // "registered-table"),
          freshness:(.apprentice_current.registry.freshness.status // "unavailable"),
          age_seconds:null,contradiction:false,reason:(.apprentice_current.registry.reason // "Registered apprentice table unavailable")}
       else empty end ]
     + [ $apprentice_views[]
       | {id,given_name:($given_names[.id] // null),state:.scry_state,
          doing:((if .scry_state == "active_child_work" then
                    ([.active_children[] | .id + ": " + (.doing // .state)] | join("; "))
                  elif .scry_state == "wizard_decision" then
                    ([.scry_wizard_holds[] | .summary] | join("; "))
                  elif .scry_state == "externally_held" then
                    ([.scry_holds[] | .id + ": " + (.reason // "held")] | join("; "))
                  elif .scry_state == "no_active_work" then "No active child work - the apprentice rests"
                  else (.current.reason // "Current home state unavailable") end) | trunc(120)),
          provenance:(if .provenance.summary_source == "remote-ledger-cache" then "structured-home-cache"
                      else .provenance.selected end),freshness:.freshness.status,
          age_seconds:.freshness.age_seconds,contradiction:(.contradiction // false),
          reason:(.current.reason // "-")} ]) as $apprentices_all
  | ([ .tasks[]
       | select(.kind != "apprentice")
       | select(.backlog.current_role != "program")
       | select(.backlog.current_role != "held" or .current_state.state == "working")
       | {id, kind,
        given_name:(.given_name // null),
        state: .current_state.state,
        repo:(.backlog.repo // .project // null),
        name:((.backlog.title // "") as $name
              | (if ($name | test("[^[:space:]]")) then $name else .id end) | trunc(70)),
        doing: ((.current_state.detail // "") as $d
                | (if $d != "" then $d else (.hints.last_event_text // "") end) | trunc(90))
      } ]
     + [ $apprentice_views[] as $m
         | $m.active_children[]?
         | {id:($m.id + "/" + .id),
            kind:(.kind // "apprentice"),
            given_name:null,
            state:(.state // "working"),
            repo:(.repo // null),
            name:((.name // "") as $name
                  | (if (($name | type) == "string" and ($name | test("[^[:space:]]")))
                     then $name else ($m.id + "/" + .id) end) | trunc(70)),
            doing:((.doing // .state) | trunc(90))} ]) as $in_flight_all
  | ([ .backlog.records[]
         | . as $record
         | select(.structured and .hold_bucket != null)
         | select(($all_decisions == 1) or live_wizard_call)
         | {id,key:.id,verb:"wizard-hold",
            summary:hold_summary(.title; .hold_reason),
            question:(.title + ": " + .hold_reason),owner:"(main)"} ]
     + [ (.apprentice_current.records // [])[] as $m
         | ([ $m.decisions_open[]?
              | select(.source == "backlog" and .verb == "wizard-hold")
              | select(($all_decisions == 1) or live_wizard_call)
              | {id:($m.id + "/" + .id),key,verb,
                 summary:hold_summary((.summary // .id);
                                      (.reason // "wizard decision pending")),
                 question:(.question // ((.summary // .id) + ": " + (.reason // "wizard decision pending"))),owner:$m.id} ]
            + [ $m.queued[]?
                | select($all_decisions == 1 and .hold_kind == "captain")
                | select(.id as $id
                         | [$m.decisions_open[]?
                            | select(.source == "backlog" and .verb == "wizard-hold")
                            | .id]
                         | index($id) | not)
                | {id:($m.id + "/" + .id),key:.id,verb:"wizard-hold",
                   summary:hold_summary((.title // .id);
                                        (.hold_reason // "wizard decision pending")),
                   question:(.question // ((.title // .id) + ": " + (.hold_reason // "wizard decision pending"))),owner:$m.id} ])[] ]) as $decisions_all
  | ([ .backlog.records[]
         | . as $record
         | select(.structured and projected_deferred_hold) ]
     + [ (.apprentice_current.records // [])[] | .queued[]?
         | select(.hold_kind == "captain" and projected_deferred_hold) ]
     | length) as $decisions_marked_deferred
  | (if ($return_catchup.pending // false) then
       ((if ($return_catchup.blockers // 0) > 0 then
           "\($return_catchup.blockers) blocker(s) to clear before ordinary work"
         elif (($return_catchup.reason // "") != "") then
           ("catch-up retained: " +
            ($return_catchup.reason | sub("[,;] *catch-up stays gated$"; "")))
         else "away-return catch-up is still open" end) as $title
       | [{id:"(return-catchup)",
           title:($title | trunc(60)),
           blocked_by:"-",
           reason:"away-return catch-up",
           owner:"(main)",
           filed:null,
           title_full:($title | oneline),
           reason_full:"away-return catch-up"}])
     else [] end) as $return_catchup_gate
  | ((if (.main_inventory.valid == false) then
        [{id:"(main-inventory)",
          title:((.main_inventory.reason // "main inventory invalid") | trunc(60)),
          blocked_by:"-",
          reason:"main inventory",
          owner:"(main)",
          filed:null,
          title_full:((.main_inventory.reason // "main inventory invalid") | oneline),
          reason_full:"main inventory"}]
      else [] end)
     + [ .backlog.records[]
         | . as $record
         | select(.structured and
             (.hold_bucket != null or .state == "queued" or
              (.state == "in_flight" and .current_role == "held" and ($working_ids | index($record.id) | not))))
         | select(.wizard_actionable != true)
         | select((.hold_bucket == null) or ($all_decisions == 0))
         | as_gate("(main)") ]
     + [ (.apprentice_current.records // [])[] as $m
         | select($m.provenance.selected == "structured-home")
         | $m.queued[]?
         | select(.wizard_actionable != true)
         | select((.hold_bucket == null) or ($all_decisions == 0))
         | as_gate($m.id) ]) as $gates_all
  | ([ .scout_reports[]
       | . as $r
       | select(($all_reports == 1) or (($rel_ids | index($r.id)) != null))
       | {id, path} ]) as $reports_all
  | ([ .tasks[] | select(.kind != "apprentice" and .pr.url != null and .pr.source == "meta") | {id, url:.pr.url} ]) as $recorded_prs_all
  | def filed_epoch:
      (.filed // null) as $filed
      | if ($filed | type) != "string" then null
        elif ($filed | test("T")) then try ($filed | fromdateiso8601) catch null
        else try (($filed + "T00:00:00Z") | fromdateiso8601) catch null end;
    def newest_filed_first:
      to_entries
      | sort_by((.value | filed_epoch) as $epoch
          | if $epoch == null then [1, 0, .key] else [0, -$epoch, .key] end)
      | map(.value);
    . as $snap
  | {
      schema: "fm-scry.v1",
      home: $home,
      generated: $now,
      prs: $prs,
      contributions:(
        ([$snap.contributions + {owner:"(main)"}]
          + [($snap.apprentice_current.records // [])[] as $m | if $m.contributions == null then null else $m.contributions + {owner:$m.id} end])
        | map(if . != null and .owner != "(main)" and .known > 0 and (.valid_until // 0) < ($now | fromdateiso8601)
              then .complete=false | .proven_clear=false | .checked=0 | .wizard=[]
                | .unmeasured=(.unmeasured // 0)
                | .counts={wizard:0,tower:(.known - .unmeasured),maintainer:0,nobody:0}
              else . end) as $homes
        | ([$homes[] | select(. != null)]) as $measured
        | {scope:"owned contributions per home",known:([$measured[].known] | add // 0),
           checked:([$measured[].checked] | add // 0),
           counts:{wizard:([$measured[].counts.wizard] | add // 0),tower:([$measured[].counts.tower] | add // 0),
                   maintainer:([$measured[].counts.maintainer] | add // 0),nobody:([$measured[].counts.nobody] | add // 0)},
           complete:(all($homes[]; . != null and .complete) and ($snap.apprentice_current.truncated // 0) == 0
                     and $snap.apprentice_current.registry.available != false
                     and $snap.apprentice_current.registry.input_truncated != true
                     and $snap.apprentice_current.registry.records_truncated != true),
           proven_clear:(all($homes[]; . != null and .proven_clear) and ($snap.apprentice_current.truncated // 0) == 0
                     and $snap.apprentice_current.registry.available != false
                     and $snap.apprentice_current.registry.input_truncated != true
                     and $snap.apprentice_current.registry.records_truncated != true),
           unmeasured_homes:([$homes[] | select(. == null)] | length),
           unreadable_records:([$measured[].unreadable_records] | add // 0),
           unmeasured:([$measured[].unmeasured] | add // 0),
           stale_verdicts:([$measured[].stale_verdicts] | add // 0),
           missing_verdicts:([$measured[].missing_verdicts] | add // 0),
           wizard_omitted:([$measured[].wizard_omitted] | add // 0),
           wizard:[$measured[] as $h | $h.wizard[]? | . + {owner:$h.owner}]}),
      in_flight: (if $all_in_flight == 1 then $in_flight_all else $in_flight_all[:$in_flight_n] end),
      apprentices: (if $all_apprentices == 1 then $apprentices_all else $apprentices_all[:$apprentices_n] end),
      apprentice_reconcile: [ (.apprentice_current.records // [])[]
        | select(.reconcile_inventory != null)
        | {id, spawn_gen:(.spawn_gen // null), host:(.host // null), kind:(.reconcile_inventory.kind // null), ids:((.reconcile_inventory.ids // []) | map(select(type == "string")) | sort)} ],
      decisions_open: (if $all_decisions == 1 then $decisions_all else $decisions_all[:$decisions_n] end),
      landed: ($done | map({id, what:(.title | trunc(70)),
                            artifact:(landed_artifact // "-"),owner:.home_id})),
      gates: ($return_catchup_gate
              + ($gates_all | newest_filed_first
                 | if $all_queued == 1 then . else .[:$gates_n] end)
              | map(gate_text($f_gate_text))),
      reports: (if $all_reports == 1 then $reports_all else $reports_all[:$reports_n] end),
      recorded_prs: (if $all_recorded_prs == 1 then $recorded_prs_all else $recorded_prs_all[:$recorded_prs_n] end)
    }
  | . + (if ($unhealthy_all | length) > 0 then
           {unhealthy_endpoints:(if $all_unhealthy == 1 then $unhealthy_all else $unhealthy_all[:$unhealthy_n] end)}
         else {} end)
  | . + (if $include_prs == 1 then {candidate_prs:$candidate_prs} else {} end)
  | . + (if $f_bodies then {bodies:[ $snap.backlog.records[] | select(.structured and (.state == "queued" or .state == "done")) | {id, body:((.body_excerpt // .raw // "-") | trunc(200))} ]} else {} end)
  | . + (if $f_paths then {paths:[ $snap.tasks[] | {id, worktree:(.paths.worktree.path // "-"), home:(.paths.home.path // "-"), status:.paths.status_log.path, report:.paths.report.path} ]} else {} end)
  | . + (if $f_actions then {actions:[ $snap.tasks[] | {id, watch:(.actions.watch // .actions.send // "-"), steer:(.actions.steer // .actions.send // "-")} ]} else {} end)
  | . + (if $f_endpoints then {endpoints:[ $snap.tasks[] | {id, backend, target:(.endpoint.target // "-"), exists:.endpoint.exists, agent:.endpoint.agent_alive} ]} else {} end)
  | . + {omitted: (
      [ (if $f_bodies then empty else {surface:"backlog item bodies", reveal:"--fields bodies"} end),
        (if $f_paths then empty else {surface:"task paths", reveal:"--fields paths"} end),
        (if $f_actions then empty else {surface:"watch/steer actions", reveal:"--fields actions"} end),
        (if $f_endpoints then empty else {surface:"healthy endpoint detail", reveal:"--fields endpoints"} end),
        (if $f_gate_text then empty else {surface:"full gate title and reason text", reveal:"--fields gate-text"} end),
        (if $all_reports == 1 then empty else {surface:"full scout-report inventory", reveal:"--all-reports"} end),
        (if $all_landed == 0 and ($per_home_capped | length) > ($done | length) then {surface:("landed showing \($done | length) of \($per_home_capped | length)" + (($done | map(.home_id) | unique | map(select(. != "(main)")) | length) as $k | if $k > 0 then " (incl. \($k) apprentice home(s))" else "" end)), reveal:"--all-landed"} else empty end),
        (if $all_landed == 0 and $home_cap_dropped > 0 then {surface:("landed per-home capped at \($landed_per_home_n) for \($home_cap_dropped) home(s)"), reveal:"--all-landed"} else empty end),
        (if (($snap.apprentice_landed.unreadable // []) | length) > 0 then {surface:("apprentice home(s) with unreadable structured state: \(($snap.apprentice_landed.unreadable // []) | length)"), reveal:"inspect the listed apprentice home ledgers"} else empty end),
        (if $all_landed == 0 and (($snap.apprentice_landed.truncated // []) | length) > 0 then {surface:("apprentice home Done capped at the snapshot layer for \(($snap.apprentice_landed.truncated // []) | length) home(s)"), reveal:"--all-landed"} else empty end),
        ((($snap.main_inventory.orphan_in_flight // []) | length) as $n
         | if $n > 0 then {surface:("main in-flight backlog item(s) have no child metadata: \($n)"), reveal:"inspect main data/backlog.md In flight vs state/*.meta"} else empty end),
        ((($snap.main_inventory.unstructured_current_count // 0)) as $n
         | if $n > 0 then {surface:("main unstructured current backlog row(s): \($n)"), reveal:"inspect main data/backlog.md In flight and Queued free-form rows"} else empty end),
        (if $all_in_flight == 0 and ($in_flight_all | length) > $in_flight_n then {surface:("in_flight showing \($in_flight_n) of \($in_flight_all | length)"), reveal:"--all-in-flight"} else empty end),
        (($snap.apprentice_current.records // [])[] as $m
         | ([($m.omitted // [])[] | select(.surface == "active_children") | .count] | add // 0) as $n
         | if $n > 0 then {surface:("apprentice " + $m.id + " active children omitted by snapshot bound: \($n)"), reveal:"raise FM_SNAPSHOT_APPRENTICE_CHILDREN"} else empty end),
        (if $all_apprentices == 0 and ($apprentices_all | length) > $apprentices_n then {surface:("apprentices showing \($apprentices_n) of \($apprentices_all | length)"), reveal:"--all-apprentices"} else empty end),
        (if (($snap.apprentice_current.truncated // 0) > 0) then {surface:("registered apprentices omitted by snapshot bound: \($snap.apprentice_current.truncated)"), reveal:"raise FM_SNAPSHOT_APPRENTICES"} else empty end),
        (if $snap.apprentice_current.registry.input_truncated == true then {surface:"apprentice registry input truncated by bounded read", reveal:"raise FM_SNAPSHOT_REGISTRY_LINES or FM_SNAPSHOT_REGISTRY_BYTES"} else empty end),
        (if $snap.apprentice_current.registry.records_truncated == true then {surface:"apprentice registry records omitted by bounded read", reveal:"raise FM_SNAPSHOT_REGISTRY_RECORDS"} else empty end),
        (if $snap.apprentice_current.registry.available == false then {surface:("apprentice registry unavailable: " + ($snap.apprentice_current.registry.reason // "read failed")), reveal:"inspect data/apprentices.md"} else empty end),
        (($snap.apprentice_current.records // [])[]
         | select(.provenance.summary_source == "remote-ledger-cache")
         | {surface:("apprentice " + .id + " served from cached home ledger"),reveal:"inspect the home ledger publication and remote route"}),
        (([($snap.apprentice_current.records // [])[] | select(.parent_event.activity_scan.input_truncated == true or .parent_event.activity_scan.retained_truncated == true)] | length) as $n | if $n > 0 then {surface:("apprentice parent activity evidence truncated for \($n) record(s)"), reveal:"raise FM_SNAPSHOT_PARENT_ACTIVITY_LINES, FM_SNAPSHOT_PARENT_ACTIVITY_BYTES, or FM_SNAPSHOT_PARENT_ACTIVITIES"} else empty end),
        (([($snap.apprentice_current.records // [])[] | select(.parent_event.activity_scan.available == false)] | length) as $n | if $n > 0 then {surface:("apprentice parent activity evidence unavailable for \($n) record(s)"), reveal:"inspect the parent status logs"} else empty end),
        (if $all_decisions == 0 and ($decisions_all | length) > $decisions_n then {surface:("decisions_open showing \($decisions_n) of \($decisions_all | length)"), reveal:"--all-decisions"} else empty end),
        (if $all_decisions == 0 and $decisions_marked_deferred > 0 then {surface:("wizard holds bucketed blocked, dated, or aged: \($decisions_marked_deferred)"), reveal:"--all-decisions"} else empty end),
        (if $all_queued == 0 and ($gates_all | length) > $gates_n then {surface:("gates showing \($gates_n) of \($gates_all | length)"), reveal:"--all-queued"} else empty end),
        (if $all_reports == 0 and ($reports_all | length) > $reports_n then {surface:("reports showing \($reports_n) of \($reports_all | length)"), reveal:"--all-reports"} else empty end),
        (if $all_recorded_prs == 0 and ($recorded_prs_all | length) > $recorded_prs_n then {surface:("recorded_prs showing \($recorded_prs_n) of \($recorded_prs_all | length)"), reveal:"--all-recorded-prs"} else empty end),
        (if $all_unhealthy == 0 and ($unhealthy_all | length) > $unhealthy_n then {surface:("unhealthy_endpoints showing \($unhealthy_n) of \($unhealthy_all | length)"), reveal:"--all-unhealthy"} else empty end),
        (if $include_prs == 1 and $pr_repos_total > $pr_repos_shown then {surface:("PR repositories showing \($pr_repos_shown) of \($pr_repos_total)"), reveal:"--all-pr-repos"} else empty end),
        (if $include_prs == 1 and $pr_rows_capped > 0 then {surface:("candidate_prs showing \($candidate_prs | length) of at least \($pr_rows_min_total); capped in \($pr_rows_capped) repo(s)"), reveal:"raise FM_SCRY_PR_LIMIT"} else empty end),
        (if $include_prs == 1 then empty else {surface:"live PR discovery + checks", reveal:"--include-prs"} end) ]) }
') || { echo "fm-scry-snapshot: projection failed" >&2; exit 1; }

if [ "$FORMAT" = json ]; then
  printf '%s\n' "$MODEL"
  exit 0
fi

# --- TOON renderer (output boundary; parity with the JSON model) ------------
# Nested objects use indented keys; arrays of uniform scalar objects use
# the tabular array form
# (key[N]{fields}: + comma rows at +2 indent), and the empty-array form (key: []),
# per the TOON spec. Quoting follows the spec exactly.
TOON=$(printf '%s\n' "$MODEL" | jq -r '
  def q:
    tostring
    | if (. == "")
        or test("^\\s|\\s$")
        or (. == "true" or . == "false" or . == "null")
        or test("^-?[0-9]+(\\.[0-9]+)?([eE][+-]?[0-9]+)?$")
        or test("[:\"\\\\\\[\\]{},]")
        or test("[[:cntrl:]]")
        or test("^-")
      then "\"" + (gsub("\\\\"; "\\\\") | gsub("\""; "\\\"") | gsub("\n"; "\\n") | gsub("\r"; "\\r") | gsub("\t"; "\\t")) + "\""
      else . end;
  def scal:
    if . == null then "null"
    elif type == "boolean" then (if . then "true" else "false" end)
    elif type == "number" then tostring
    else q end;
  def emit($k; $v):
    if ($v | type) == "object" then
      "\($k): ", ($v | to_entries[] | emit(.key;.value) | "  " + .)
    elif ($v | type) == "array" then
      if ($v | length) == 0 then "\($k): []"
      else
        ($v[0] | keys_unsorted) as $ks
        | ( "\($k)[\($v | length)]{\($ks | map(q) | join(","))}:",
            ($v[] as $row | "  " + ([ $ks[] as $kk | ($row[$kk] | scal) ] | join(","))) )
      end
    else "\($k): " + ($v | scal)
    end;
  [ to_entries[] | emit(.key; .value) ] | join("\n")
') || { echo "fm-scry-snapshot: TOON rendering failed" >&2; exit 1; }
printf '%s\n' "$TOON"
