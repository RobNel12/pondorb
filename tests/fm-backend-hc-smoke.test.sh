#!/usr/bin/env bash
# tests/fm-backend-hc-smoke.test.sh - real herdr-core smoke test for the hc
# session-provider adapter (bin/backends/hc.sh, docs/hc-backend.md).
# Every other hc suite fakes the CLI; this one drives the REAL hc binary, but
# only inside a lab session provisioned by bin/fm-hc-lab.sh: a unique
# fm-hclab-* HC_SESSION, scratch XDG roots, a pinned FM_HC_SOCKET, a
# real-tower tripwire, and a teardown that sweeps the session's serve/hold
# daemons by their HC_SESSION env marker. tests/hc-test-safety.sh owns the
# only sanctioned teardown path and teardown failures propagate through the
# EXIT trap.
#
# Covers one task lifecycle through the bin/fm-backend.sh dispatcher: binary
# and generation gates, container ensure, create, submitted input, cwd
# tracking, capture, agent state for a shell and for an agent-named process,
# and a proven close. A second terminal proves steering delivery around
# blocked status: a Pondorb decision notice from the real OSC 7501 bridge
# (bin/fm-osc7501.sh) leaves the steering doorbell deliverable, while the
# agent's own blocked report is never typed into and its refused doorbell
# reports failure.
#
# Skips cleanly (exit 0, "skip: hc not found ...") when no herdr-core binary
# is installed (optional-binary gate); to pin a specific binary run
# `FM_HC_BIN=/path/to/hc bash tests/fm-backend-hc-smoke.test.sh`. Once the
# binary is present, a provisioning or teardown failure is a FAIL, not a
# skip.
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/lib.sh
. "$ROOT/tests/lib.sh"

# Binary resolution identical to the adapter, installer, and lab: FM_HC_BIN
# wins, then herdr-core, then the hc alias.
HC_BIN=${FM_HC_BIN:-}
[ -n "$HC_BIN" ] || HC_BIN=$(command -v herdr-core 2>/dev/null || true)
[ -n "$HC_BIN" ] || HC_BIN=$(command -v hc 2>/dev/null || true)
if [ -z "$HC_BIN" ] || [ ! -x "$HC_BIN" ]; then
  echo "skip: hc not found (install via bin/fm-install-hc.sh or set FM_HC_BIN)"
  exit 0
fi
command -v jq >/dev/null 2>&1 || { echo "skip: jq not found (required by the hc adapter)"; exit 0; }
export FM_HC_BIN=$HC_BIN

# shellcheck source=tests/hc-test-safety.sh
. "$ROOT/tests/hc-test-safety.sh"

TMP_ROOT=$(fm_test_tmproot fm-backend-hc-smoke)

HC_TEST_SES=$("$ROOT/bin/fm-hc-lab.sh" name smoke)

# The teardown's own result propagates: a tower-tripwire failure or surviving
# session processes keep this run nonzero even on an otherwise-clean pass.
# Armed before provision so a half-provisioned session is still swept when
# the lab helper left a tripwire behind.
cleanup_lab() {
  local rc=$?
  trap - EXIT
  hc_test_safe_teardown "$ROOT" "$HC_TEST_SES" || rc=1
  fm_test_cleanup
  exit "$rc"
}
trap cleanup_lab EXIT

"$ROOT/bin/fm-hc-lab.sh" provision "$HC_TEST_SES" \
  || fail "hc lab could not provision with $HC_BIN"
HC_TEST_SOCK=$("$ROOT/bin/fm-hc-lab.sh" socket "$HC_TEST_SES")
[ -n "$HC_TEST_SOCK" ] || fail "hc lab provisioned without a socket"

hc_test_refuse_if_unsafe "$HC_TEST_SES" \
  || fail "provisioned session '$HC_TEST_SES' does not satisfy the lab safety contract"

HC_LAB_DIR=$(hc_test_lab_dir)/$HC_TEST_SES
export HC_SESSION=$HC_TEST_SES FM_HC_SOCKET=$HC_TEST_SOCK
export XDG_STATE_HOME="$HC_LAB_DIR/env/xdg-state" \
  XDG_CONFIG_HOME="$HC_LAB_DIR/env/xdg-config" \
  XDG_DATA_HOME="$HC_LAB_DIR/env/xdg-data"
unset HC_TERMINAL_ID HC_TERMINAL_SOCKET HC_SCOPE HC_SOCKET

FM_HOME_DIR=$TMP_ROOT/home
WORK_DIR=$TMP_ROOT/work
mkdir -p "$FM_HOME_DIR" "$WORK_DIR"
WORK_DIR=$(cd "$WORK_DIR" && pwd -P)
export FM_HOME=$FM_HOME_DIR FM_ROOT_OVERRIDE=$FM_HOME_DIR

# shellcheck source=/dev/null
. "$ROOT/bin/fm-backend.sh"
fm_backend_source hc || fail "could not source the hc adapter"

# wait_for <seconds> <cmd...>: poll a condition without a fixed sleep budget.
wait_for() {
  local tries=$(( $1 * 10 ))
  shift
  while [ "$tries" -gt 0 ]; do
    "$@" && return 0
    tries=$((tries - 1))
    sleep 0.1
  done
  return 1
}

LABEL=fm-smoke1
SES=$(fm_backend_hc_container_ensure) || fail "container_ensure failed"
assert_equals "$SES" "$HC_TEST_SES" "container_ensure names the lab session"
ADDR=$(fm_backend_hc_create_task "$SES" "$LABEL" "$WORK_DIR" "$WORK_DIR") || fail "create_task failed"
T="$SES:$ADDR"
fm_backend_target_exists hc "$T" "$LABEL" || fail "the new terminal must exist under its label"
pass "hc smoke: create_task started $T"

mkdir -p "$WORK_DIR/sub"
fm_backend_hc_send_text_line "$T" "cd sub" "$LABEL" || fail "send_text_line failed"
path_is_sub() { [ "$(fm_backend_hc_current_path "$T" "$LABEL")" = "$WORK_DIR/sub" ]; }
wait_for 10 path_is_sub || fail "current_path did not follow cd (got $(fm_backend_hc_current_path "$T" "$LABEL"))"
pass "hc smoke: current_path follows the shell's cwd"

fm_backend_hc_send_text_line "$T" "echo Smoke-Line-42" "$LABEL" || fail "send_text_line failed"
captured() { fm_backend_capture hc "$T" 50 "$LABEL" | grep -qx 'Smoke-Line-42'; }
wait_for 10 captured || fail "capture did not show the submitted command's output"
pass "hc smoke: send_text_line ran the command and capture shows its output"

verdict=$(fm_backend_hc_send_text_submit "$T" "echo Sub-Line-7" 1 0.4 0 "$LABEL")
case "$verdict" in
  empty|pending|pending-unproven|unknown) ;;
  *) fail "send_text_submit returned '$verdict', outside its vocabulary" ;;
esac
sub_captured() { fm_backend_capture hc "$T" 50 "$LABEL" | grep -qx 'Sub-Line-7'; }
wait_for 10 sub_captured || fail "send_text_submit's text never reached the terminal (verdict $verdict)"
pass "hc smoke: send_text_submit delivers through send --wait (verdict $verdict)"

assert_equals "$(fm_backend_agent_state hc "$T")" dead "an idle shell is dead"
STANDIN=$(fm_agent_standin "$TMP_ROOT/standin") || fail "no agent stand-in survives a foreign name here"
mkdir -p "$TMP_ROOT/bin/claude"
cp "$STANDIN" "$TMP_ROOT/bin/claude/claude"
fm_backend_hc_send_text_line "$T" "exec $TMP_ROOT/bin/claude/claude 600" "$LABEL" || fail "agent launch send failed"
is_alive() { [ "$(fm_backend_agent_state hc "$T")" = alive ]; }
wait_for 10 is_alive || fail "agent_state did not report the agent-named foreground (got $(fm_backend_agent_state hc "$T"))"
pass "hc smoke: agent_state reads dead for a shell and alive for an agent-named foreground"

fm_backend_kill hc "$T" || fail "kill failed"
assert_equals "$(fm_backend_agent_state hc "$T")" missing "a closed terminal is missing"
fm_backend_kill hc "$T" || fail "closing an already-closed terminal must be a silent success"
pass "hc smoke: kill closes and removes the terminal"

# A worker idle at its prompt with an open needs-decision: the bridge's
# notice must leave hc accepting input, so the steering doorbell lands. The
# fake agent is bash under an agent name, appending each line it reads.
# shellcheck source=/dev/null
. "$ROOT/bin/fm-task-inbox-lib.sh"
LABEL2=fm-smoke2
NDIR=$TMP_ROOT/notice
mkdir -p "$NDIR/state/n1.inbox" "$TMP_ROOT/bin/agent"
cp "$(command -v bash)" "$TMP_ROOT/bin/agent/claude"
# shellcheck disable=SC2016
printf '%s\n' 'tty > "$1/tty"' 'while IFS= read -r l; do printf "%s\n" "$l" >> "$1/got"; done' > "$NDIR/agent.sh"
ADDR2=$(fm_backend_hc_create_task "$SES" "$LABEL2" "$WORK_DIR" "$WORK_DIR") || fail "create_task (notice terminal) failed"
T2="$SES:$ADDR2"
fm_backend_hc_send_text_line "$T2" "exec $TMP_ROOT/bin/agent/claude $NDIR/agent.sh $NDIR" "$LABEL2" \
  || fail "fake agent launch send failed"
agent_up() { [ -s "$NDIR/tty" ] && [ "$(fm_backend_agent_state hc "$T2")" = alive ]; }
wait_for 10 agent_up || fail "the fake agent did not start (agent state $(fm_backend_agent_state hc "$T2"))"
AGENT_TTY=$(cat "$NDIR/tty")
printf 'g1\n' > "$NDIR/state/n1.busy-gen"
printf 'v1 gen=g1 seq=1 state=idle source=fm-spawn event=test ts=%s\n' "$(date +%s)" > "$NDIR/state/n1.busy-state"
printf 'needs-decision [at=1] [key=k1]: approve the release?\n' > "$NDIR/state/n1.status"
HC_TERMINAL_ID=$ADDR2 FM_OSC7501_TTY=$AGENT_TTY FM_OSC7501_INTERVAL=1 bash "$ROOT/bin/fm-osc7501.sh" watch \
  --task n1 --kind ship --state "$NDIR/state" --harness opencode --parent "$$" &
WATCH_PID=$!
notice_up() { fm_backend_hc_get "$T2" | jq -e '.records["fm-notice"].state == "blocked"' >/dev/null 2>&1; }
wait_for 15 notice_up || fail "the bridge's decision notice never reached hc ($(fm_backend_hc_get "$T2"))"
root=$(fm_backend_hc_get "$T2" | jq -r '[.status.app // "", .status.state // ""] | join(" ")')
assert_equals "$root" "pondorb-opencode idle" "the notice leaves the root record at the worker's idle activity"
printf 'steer\n' > "$NDIR/state/n1.inbox/001.msg"
ring_rc=0
fm_task_inbox_ring hc "$T2" "$NDIR/state/n1.inbox/001.msg" "$LABEL2" || ring_rc=$?
assert_equals "$ring_rc" 0 "the doorbell rings an idle worker whose decision is open"
doorbell_landed() { grep -q 'Pondorb instruction waiting' "$NDIR/got" 2>/dev/null; }
wait_for 10 doorbell_landed || fail "the doorbell never reached the worker behind its open decision"
pass "hc smoke: a Pondorb decision notice never blocks the steering doorbell"

# Retiring the watcher clears its notice; then the agent's own blocked report
# is a genuine dialog: nothing is typed, and the refused doorbell is a failure.
kill "$WATCH_PID" 2>/dev/null
wait "$WATCH_PID" 2>/dev/null || true
notice_gone() { fm_backend_hc_get "$T2" | jq -e '(.records // {}) | has("fm-notice") | not' >/dev/null 2>&1; }
wait_for 10 notice_gone || fail "the retired watcher left its notice standing ($(fm_backend_hc_get "$T2"))"
printf '\033]7501;state=blocked:kind=permission:app=smoke-agent:msg=%s\033\134' \
  "$(printf 'Allow rm -rf build?' | base64 | tr -d '\n')" > "$AGENT_TTY"
dialog_up() { [ "$(fm_backend_hc_get "$T2" | jq -r '.status.state // empty')" = blocked ]; }
wait_for 10 dialog_up || fail "the agent's own blocked report never reached hc"
lines_before=$(wc -l < "$NDIR/got")
ring_rc=0
fm_task_inbox_ring hc "$T2" "$NDIR/state/n1.inbox/001.msg" "$LABEL2" || ring_rc=$?
assert_equals "$ring_rc" 4 "a doorbell refused by a genuine dialog reports the blocked refusal"
verdict=$(fm_backend_send_text_submit hc "$T2" "answer the dialog" 1 0.4 0 "$LABEL2" 2>/dev/null)
assert_equals "$verdict" send-failed "a steer refused by a genuine dialog reports failure"
sleep 1
assert_equals "$(wc -l < "$NDIR/got")" "$lines_before" "nothing was typed into the agent's dialog"
pass "hc smoke: a genuine dialog is never typed into and its refused delivery reports failure"
fm_backend_kill hc "$T2" || fail "kill (notice terminal) failed"
echo FM_TEST_COMPLETE
