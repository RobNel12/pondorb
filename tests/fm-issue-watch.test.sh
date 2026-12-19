#!/usr/bin/env bash
# Behavior tests for bin/fm-issue-watch.sh: arming generates and registers a
# custom check that wakes only on new comments and body edits by someone other
# than the gh user, reports a read failure once, runs unchanged from another
# home, and refuses to replace a different check.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

WATCH="$ROOT/bin/fm-issue-watch.sh"
TMP_ROOT=$(fm_test_tmproot fm-issue-watch)

make_home() {
  local name=$1 home fakebin
  home="$TMP_ROOT/$name"
  mkdir -p "$home/state" "$home/data" "$home/config"
  fakebin=$(fm_fakebin "$home")
  cat > "$fakebin/gh" <<'SH'
#!/usr/bin/env bash
if [ -n "${FM_FAKE_GH_FAIL:-}" ]; then
  echo "HTTP 502: bad gateway" >&2
  exit 1
fi
cat "$FM_FAKE_GH_JSON"
SH
  chmod +x "$fakebin/gh"
  printf '%s\n' "$home"
}

# issue_json <home> <body> <editor> [<id>:<login>...]
issue_json() {
  local home=$1 body=$2 editor=$3 nodes='[]' pair
  shift 3
  for pair in "$@"; do
    nodes=$(jq -c --argjson id "${pair%%:*}" --arg login "${pair#*:}" \
      '. + [{databaseId: $id, author: {login: $login}, url: ("https://github.com/o/r/issues/7#issuecomment-" + ($id | tostring))}]' <<<"$nodes")
  done
  jq -n --arg body "$body" --arg editor "$editor" --argjson nodes "$nodes" \
    '{data: {viewer: {login: "me"}, repository: {issue: {body: $body,
      editor: (if $editor == "" then null else {login: $editor} end),
      comments: {nodes: $nodes}}}}}' > "$home/issue.json"
}

# Run the generated check the way the watcher does: only FM_HOME, FM_STATE, and
# FM_ROOT name the home.
run_check() {
  local home=$1
  ( cd / && PATH="$home/fakebin:$PATH" FM_FAKE_GH_JSON="$home/issue.json" \
    FM_HOME="$home" FM_STATE="$home/state" FM_ROOT="$ROOT" \
    bash "$home/state/watch.check.sh" )
}

test_arm_wakes_only_on_others_activity() {
  local home out
  home=$(make_home basic)
  issue_json "$home" "original" "" 10:alice
  out=$(PATH="$home/fakebin:$PATH" FM_FAKE_GH_JSON="$home/issue.json" FM_HOME="$home" \
    "$WATCH" arm watch o/r 7) || fail "arm failed: $out"
  assert_contains "$out" "armed: state/watch.check.sh" "arm did not report the armed check"
  [ -e "$home/state/watch.check-trust" ] || fail "arm did not register the check"

  out=$(run_check "$home")
  assert_equals "" "$out" "an unchanged issue woke"

  issue_json "$home" "original" "" 10:alice 11:me
  out=$(run_check "$home")
  assert_equals "" "$out" "the gh user's own comment woke"

  issue_json "$home" "original" "" 10:alice 11:me 12:bob 13:carol
  out=$(run_check "$home")
  assert_equals "issue-watch o/r#7: 2 new comment(s) from bob, carol (https://github.com/o/r/issues/7#issuecomment-12)" \
    "$out" "new comments by others did not wake once with their authors"
  out=$(run_check "$home")
  assert_equals "" "$out" "already reported comments woke again"

  issue_json "$home" "edited by me" "me" 10:alice 11:me 12:bob 13:carol
  out=$(run_check "$home")
  assert_equals "" "$out" "the gh user's own body edit woke"

  issue_json "$home" "edited by dave" "dave" 10:alice 11:me 12:bob 13:carol
  out=$(run_check "$home")
  assert_equals "issue-watch o/r#7: body edited by dave" "$out" "a body edit by someone else did not wake"
  out=$(run_check "$home")
  assert_equals "" "$out" "an already reported body edit woke again"
  pass "issue watch wakes once on others' new comments and body edits, never on the gh user's own"
}

test_read_failure_reports_once() {
  local home out
  home=$(make_home failure)
  issue_json "$home" "original" ""
  PATH="$home/fakebin:$PATH" FM_FAKE_GH_JSON="$home/issue.json" FM_HOME="$home" \
    "$WATCH" arm watch o/r 7 >/dev/null || fail "arm failed"
  out=$(FM_FAKE_GH_FAIL=1 run_check "$home")
  assert_equals "issue-watch o/r#7: cannot read the issue (HTTP 502: bad gateway)" "$out" "a read failure was not reported"
  out=$(FM_FAKE_GH_FAIL=1 run_check "$home")
  assert_equals "" "$out" "a continuing read failure was reported again"
  issue_json "$home" "original" "" 20:alice
  out=$(run_check "$home")
  assert_contains "$out" "1 new comment(s) from alice" "activity during the outage was lost after recovery"
  pass "issue watch reports a read failure once and catches up after recovery"
}

test_check_runs_unchanged_in_another_home() {
  local home other out
  home=$(make_home origin-home)
  other=$(make_home moved-home)
  issue_json "$home" "original" ""
  PATH="$home/fakebin:$PATH" FM_FAKE_GH_JSON="$home/issue.json" FM_HOME="$home" \
    "$WATCH" arm watch o/r 7 >/dev/null || fail "arm failed"
  cp -p "$home/state/watch.check.sh" "$home/state/watch.issue-watch" "$other/state/"
  rm -rf -- "$home"
  issue_json "$other" "original" "" 30:alice
  out=$(run_check "$other")
  assert_contains "$out" "1 new comment(s) from alice" "the moved check did not run from its new home"
  [ -f "$other/state/watch.issue-watch" ] || fail "the moved check lost its record"
  pass "the generated check runs unchanged from another home"
}

test_arm_refuses_and_rolls_back() {
  local home err rc=0
  home=$(make_home refuse)
  err="$home/err"
  printf '#!/usr/bin/env bash\necho other\n' > "$home/state/watch.check.sh"
  chmod 0700 "$home/state/watch.check.sh"
  issue_json "$home" "original" ""
  PATH="$home/fakebin:$PATH" FM_FAKE_GH_JSON="$home/issue.json" FM_HOME="$home" \
    "$WATCH" arm watch o/r 7 >/dev/null 2>"$err" || rc=$?
  [ "$rc" -ne 0 ] || fail "arm replaced a different existing check"
  assert_grep "already holds a different check" "$err" "arm did not explain the refusal"
  assert_contains "$(cat "$home/state/watch.check.sh")" "echo other" "arm changed the existing check"

  rc=0
  PATH="$home/fakebin:$PATH" FM_FAKE_GH_JSON="$home/issue.json" FM_FAKE_GH_FAIL=1 FM_HOME="$home" \
    "$WATCH" arm fresh o/r 7 >/dev/null 2>"$err" || rc=$?
  [ "$rc" -ne 0 ] || fail "arm succeeded for an unreadable issue"
  [ ! -e "$home/state/fresh.check.sh" ] && [ ! -e "$home/state/fresh.issue-watch" ] \
    || fail "a failed arm left a check or record behind"

  PATH="$home/fakebin:$PATH" FM_FAKE_GH_JSON="$home/issue.json" FM_HOME="$home" \
    "$WATCH" arm fresh o/r 7 >/dev/null || fail "arm failed"
  FM_HOME="$home" "$WATCH" disarm fresh >/dev/null || fail "disarm failed"
  [ ! -e "$home/state/fresh.check.sh" ] && [ ! -e "$home/state/fresh.check-trust" ] \
    && [ ! -e "$home/state/fresh.issue-watch" ] || fail "disarm left check artifacts behind"
  pass "issue watch arm refuses to replace other checks or arm unreadable issues, and disarm retires it"
}

test_arm_wakes_only_on_others_activity
test_read_failure_reports_once
test_check_runs_unchanged_in_another_home
test_arm_refuses_and_rolls_back
