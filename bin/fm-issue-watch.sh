#!/usr/bin/env bash
# Watch one GitHub issue for new comments and body edits made by anyone other
# than this machine's authenticated gh user, as an ordinary custom watcher check.
#
# Usage:
#   fm-issue-watch.sh arm <id> <owner>/<repo> <number>
#       Read the issue once and record that as the baseline in
#       state/<id>.issue-watch, then write state/<id>.check.sh and bind its
#       bytes with fm-check-register.sh. Re-arming the same issue under the same
#       id re-baselines it; an existing different state/<id>.check.sh is refused
#       rather than replaced. Nothing is armed when the issue cannot be read.
#   fm-issue-watch.sh disarm <id>
#       Retire the check through fm-check-unregister.sh, then drop its record.
#   fm-issue-watch.sh poll <id> <owner>/<repo> <number>
#       What the generated check runs on every watcher sweep. Prints one line
#       when the issue has new comments from someone other than the gh user, or
#       its body changed and was last edited by someone else; prints nothing
#       otherwise. A read failure prints one line when it starts, then stays
#       quiet until a read succeeds again.
#
# The generated check names no home path. It runs
# "$FM_ROOT/bin/fm-issue-watch.sh" poll with the FM_ROOT the watcher exports to
# every custom check, and poll keeps its record in the exported FM_STATE, so the
# same check bytes work unchanged in whichever home holds them.
#
# Reads use `gh api graphql` against the gh default host, bounded by
# FM_ISSUE_WATCH_TIMEOUT seconds (default 20, inside the watcher's check bound).
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
STATE="${FM_STATE:-${FM_STATE_OVERRIDE:-$FM_HOME/state}}"

# shellcheck source=bin/fm-pr-lib.sh
. "$SCRIPT_DIR/fm-pr-lib.sh"
# shellcheck source=bin/fm-timeout-lib.sh
. "$SCRIPT_DIR/fm-timeout-lib.sh"

usage() { sed -n '2,/^set -u$/s/^# \{0,1\}//p' "$0" | sed '$d'; }
die() { printf 'fm-issue-watch: %s\n' "$1" >&2; exit "${2:-1}"; }

# The $-names are GraphQL variables bound by `gh api -F`, not shell expansions.
# shellcheck disable=SC2016
ISSUE_QUERY='query($owner: String!, $repo: String!, $number: Int!) {
  viewer { login }
  repository(owner: $owner, name: $repo) {
    issue(number: $number) {
      body
      editor { login }
      comments(last: 100) { nodes { databaseId author { login } url } }
    }
  }
}'

valid_args() {  # <id> <repo> <number>
  fm_pr_task_id_valid "$1" || die "invalid check id: $1" 2
  [[ "$2" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "expected <owner>/<repo>, got: $2" 2
  [[ "$3" =~ ^[1-9][0-9]*$ ]] || die "invalid issue number: $3" 2
}

sha256_stdin() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum | awk '{print $1}'
  else
    shasum -a 256 | awk '{print $1}'
  fi
}

# Sets ISSUE_JSON from one bounded read, or ISSUE_ERROR and returns 1.
ISSUE_JSON=
ISSUE_ERROR=
read_issue() {  # <repo> <number>
  local out rc=0 bound=${FM_ISSUE_WATCH_TIMEOUT:-20}
  case "$bound" in ''|*[!0-9]*|0) bound=20 ;; esac
  ISSUE_JSON=
  ISSUE_ERROR=
  out=$(fm_run_timed "$bound" gh api graphql -f query="$ISSUE_QUERY" \
    -F owner="${1%%/*}" -F repo="${1#*/}" -F number="$2" 2>&1 < /dev/null) || rc=$?
  if [ "$rc" -ne 0 ]; then
    if fm_timed_out "$rc"; then
      ISSUE_ERROR="no answer within ${bound}s"
    else
      ISSUE_ERROR=$(printf '%s\n' "$out" | awk 'NF { print; exit }')
      [ -n "$ISSUE_ERROR" ] || ISSUE_ERROR="gh exited $rc"
    fi
    return 1
  fi
  if ! printf '%s' "$out" | jq -e '.data.repository.issue != null and .data.viewer.login != null' >/dev/null 2>&1; then
    ISSUE_ERROR="issue not found or unreadable"
    return 1
  fi
  ISSUE_JSON=$out
}

issue_field() {  # <jq filter>
  printf '%s' "$ISSUE_JSON" | jq -r "$1"
}

# Record: three lines, "body <sha256>", "comment <newest seen comment id>",
# "failing <0|1>".
RECORD_BODY=
RECORD_COMMENT=
RECORD_FAILING=0
record_read() {  # <record>
  local key value
  RECORD_BODY=
  RECORD_COMMENT=
  RECORD_FAILING=0
  [ -f "$1" ] && [ ! -L "$1" ] || return 1
  while read -r key value; do
    case "$key" in
      body) RECORD_BODY=$value ;;
      comment) RECORD_COMMENT=$value ;;
      failing) RECORD_FAILING=$value ;;
    esac
  done < "$1"
  [[ "$RECORD_BODY" =~ ^[0-9a-f]{64}$ ]] && [[ "$RECORD_COMMENT" =~ ^[0-9]+$ ]]
}

record_write() {  # <record> <body-sha> <comment-id> <failing>
  local tmp
  tmp=$(umask 077; mktemp "$STATE/.fm-issue-watch.XXXXXX") || return 1
  if ! printf 'body %s\ncomment %s\nfailing %s\n' "$2" "$3" "$4" > "$tmp" \
    || ! mv -f -- "$tmp" "$1"; then
    rm -f -- "$tmp"
    return 1
  fi
}

current_body_sha() { printf '%s' "$ISSUE_JSON" | jq -j '.data.repository.issue.body // ""' | sha256_stdin; }
current_max_comment() { issue_field '[.data.repository.issue.comments.nodes[].databaseId // 0] | max // 0'; }

action_poll() {  # <id> <repo> <number>
  local id=$1 repo=$2 number=$3 record me editor body_sha max_comment new_count new_authors new_url parts line
  record="$STATE/$id.issue-watch"
  if ! record_read "$record"; then
    # No usable baseline (first run or a lost record): take one silently.
    read_issue "$repo" "$number" || return 0
    record_write "$record" "$(current_body_sha)" "$(current_max_comment)" 0 || true
    return 0
  fi
  if ! read_issue "$repo" "$number"; then
    if [ "$RECORD_FAILING" != 1 ]; then
      printf 'issue-watch %s#%s: cannot read the issue (%s)\n' "$repo" "$number" "$ISSUE_ERROR"
      record_write "$record" "$RECORD_BODY" "$RECORD_COMMENT" 1 || true
    fi
    return 0
  fi
  me=$(issue_field '.data.viewer.login')
  editor=$(issue_field '.data.repository.issue.editor.login // ""')
  body_sha=$(current_body_sha)
  max_comment=$(current_max_comment)
  [ "$max_comment" -ge "$RECORD_COMMENT" ] || max_comment=$RECORD_COMMENT
  new_count=$(printf '%s' "$ISSUE_JSON" | jq -r --argjson last "$RECORD_COMMENT" --arg me "$me" \
    '[.data.repository.issue.comments.nodes[] | select((.databaseId // 0) > $last and (.author.login // "ghost") != $me)] | length')
  new_authors=$(printf '%s' "$ISSUE_JSON" | jq -r --argjson last "$RECORD_COMMENT" --arg me "$me" \
    '[.data.repository.issue.comments.nodes[] | select((.databaseId // 0) > $last and (.author.login // "ghost") != $me) | (.author.login // "ghost")] | unique | join(", ")')
  new_url=$(printf '%s' "$ISSUE_JSON" | jq -r --argjson last "$RECORD_COMMENT" --arg me "$me" \
    '[.data.repository.issue.comments.nodes[] | select((.databaseId // 0) > $last and (.author.login // "ghost") != $me)] | first | .url // ""')
  parts=
  if [ "$new_count" -gt 0 ]; then
    parts="$new_count new comment(s) from $new_authors ($new_url)"
  fi
  if [ "$body_sha" != "$RECORD_BODY" ] && [ "$editor" != "$me" ]; then
    parts="${parts:+$parts; }body edited by ${editor:-unknown}"
  fi
  if [ -n "$parts" ]; then
    line="issue-watch $repo#$number: $parts"
    printf '%s\n' "$line"
  fi
  record_write "$record" "$body_sha" "$max_comment" 0 || true
}

check_content() {  # <id> <repo> <number>
  printf '%s\n' \
    '#!/usr/bin/env bash' \
    "# Generated by fm-issue-watch.sh: watch $2#$3 for new comments and body edits by others." \
    '# The watcher exports FM_ROOT, FM_HOME, and FM_STATE to custom checks, so these bytes name no home.' \
    "[ -n \"\${FM_ROOT:-}\" ] || { echo 'issue-watch $1: the watcher did not export FM_ROOT'; exit 0; }" \
    "exec \"\$FM_ROOT/bin/fm-issue-watch.sh\" poll $1 $2 $3"
}

action_arm() {  # <id> <repo> <number>
  local id=$1 repo=$2 number=$3 check record want device tmp
  [ -d "$STATE" ] && [ ! -L "$STATE" ] || die "state directory is unavailable: $STATE"
  check="$STATE/$id.check.sh"
  record="$STATE/$id.issue-watch"
  want=$(check_content "$id" "$repo" "$number")
  device=$(fm_pr_file_device "$STATE") || die "state directory is unavailable: $STATE"
  fm_pr_regular_destination_on_device_or_absent "$check" "$device" || die "state/$id.check.sh is unsafe to write"
  if [ -e "$check" ] && [ "$(cat "$check" 2>/dev/null)" != "$want" ]; then
    die "state/$id.check.sh already holds a different check; retire it with fm-check-unregister.sh $id or pick another id"
  fi
  read_issue "$repo" "$number" || die "cannot read $repo#$number: $ISSUE_ERROR"
  record_write "$record" "$(current_body_sha)" "$(current_max_comment)" 0 || die "cannot write state/$id.issue-watch"
  tmp=$(umask 077; mktemp "$STATE/.fm-issue-watch-check.XXXXXX") || die "cannot write state/$id.check.sh"
  if ! printf '%s\n' "$want" > "$tmp" || ! chmod 0700 "$tmp" || ! mv -f -- "$tmp" "$check"; then
    rm -f -- "$tmp" "$record"
    die "cannot write state/$id.check.sh"
  fi
  if ! FM_HOME="$FM_HOME" FM_STATE_OVERRIDE="$STATE" "$SCRIPT_DIR/fm-check-register.sh" "$id" >/dev/null; then
    rm -f -- "$check" "$record"
    die "could not register state/$id.check.sh"
  fi
  printf 'armed: state/%s.check.sh watching %s#%s\n' "$id" "$repo" "$number"
}

action_disarm() {  # <id>
  local id=$1
  fm_pr_task_id_valid "$id" || die "invalid check id: $id" 2
  FM_HOME="$FM_HOME" FM_STATE_OVERRIDE="$STATE" "$SCRIPT_DIR/fm-check-unregister.sh" "$id" >/dev/null \
    || die "could not retire state/$id.check.sh"
  rm -f -- "$STATE/$id.issue-watch"
  printf 'disarmed: state/%s.check.sh\n' "$id"
}

case "${1:-}" in
  arm|poll)
    [ "$#" -eq 4 ] || { usage >&2; exit 2; }
    valid_args "$2" "$3" "$4"
    if [ "$1" = arm ]; then action_arm "$2" "$3" "$4"; else action_poll "$2" "$3" "$4"; fi
    ;;
  disarm)
    [ "$#" -eq 2 ] || { usage >&2; exit 2; }
    action_disarm "$2"
    ;;
  -h|--help) usage ;;
  *) usage >&2; exit 2 ;;
esac
