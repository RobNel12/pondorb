#!/usr/bin/env bash
# tests/fm-backend-hc-apprentice-smoke.test.sh - real herdr-core proof of the
# hc apprentice and recovery contract (docs/hc-backend.md "Apprentices and
# recovery"), driven through the production scripts:
#
#   A. launch: `fm-spawn.sh <id> <home> --apprentice --backend hc` opens one
#      terminal in the apprentice home, labeled as the launching home's task,
#      in the apprentice home's own Herdr app space, and records hc_socket.
#   B. steer and peek: fm-send records the message in the apprentice's
#      steering inbox and rings its doorbell in that terminal, and fm-peek
#      reads the doorbell back.
#   C. liveness: the agent exiting leaves a shell the probe reads dead and
#      relaunchable; a finished terminal reads missing; a terminal another home
#      labeled at a recorded address reads ambiguous and is never replaced.
#   D. relaunch: `fm-spawn.sh <id> --relaunch` adopts the same terminal.
#   E. reclaim: a homunculus whose terminal was removed is proven gone on the
#      recorded core and relaunched into a fresh terminal in its worktree.
#   F. cleanup: teardown closes both terminals.
#
# The agent is a stand-in script named `claude` that echoes each input line,
# so nothing here spends model tokens. Everything lands in a bin/fm-hc-lab.sh
# session whose core starts with $TMUX scrubbed, so its terminals carry no
# tmux claim; tests/hc-test-safety.sh owns the only sanctioned teardown. Skips
# cleanly when no resolved Core binary, jq, treehouse, python3, or git is
# available; a provisioning or teardown failure is a FAIL, not a skip.
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/lib.sh
. "$ROOT/tests/lib.sh"

fail() { printf 'not ok - %s\n' "$1" >&2; exit 1; }
pass() { printf 'ok - %s\n' "$1"; }

HC_BIN=${FM_HC_BIN:-}
[ -n "$HC_BIN" ] || HC_BIN=$(command -v herdr-core 2>/dev/null || true)
[ -n "$HC_BIN" ] || HC_BIN=$(command -v hc 2>/dev/null || true)
if [ -z "$HC_BIN" ] || [ ! -x "$HC_BIN" ]; then
  echo "skip: hc not found (install via bin/fm-install-hc.sh or set FM_HC_BIN)"
  exit 0
fi
for tool in jq treehouse python3 git; do
  command -v "$tool" >/dev/null 2>&1 || { echo "skip: $tool not found (required by this smoke)"; exit 0; }
done
export FM_HC_BIN=$HC_BIN

# shellcheck source=tests/hc-test-safety.sh
. "$ROOT/tests/hc-test-safety.sh"

TMP_ROOT=$(fm_test_tmproot fm-backend-hc-apprentice)
HC_TEST_SES=$("$ROOT/bin/fm-hc-lab.sh" name apprentice)

cleanup_lab() {
  local rc=$?
  trap - EXIT
  [ -n "${WORKER_WT:-}" ] && (cd "$PROJ" && treehouse return --force "$WORKER_WT") >/dev/null 2>&1
  hc_test_safe_teardown "$ROOT" "$HC_TEST_SES" || rc=1
  fm_test_cleanup
  exit "$rc"
}
trap cleanup_lab EXIT

env -u TMUX -u TMUX_PANE "$ROOT/bin/fm-hc-lab.sh" provision "$HC_TEST_SES" \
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
unset HC_TERMINAL_ID HC_TERMINAL_SOCKET HC_SCOPE HC_SOCKET FM_HC_KEEP_TASKS FM_HC_SPACE
unset TMUX TMUX_PANE FM_BACKEND HERDR_ENV HERDR_PANE_ID HERDR_SESSION CMUX_WORKSPACE_ID TERM_PROGRAM REX_BLOCK

lab() { "$ROOT/bin/fm-hc-lab.sh" run "$HC_TEST_SES" "$@"; }

# The stand-in agent: its process name is `claude`, which the shared
# classifier reads as a harness, and it echoes every line it is sent.
AGENT_DIR=$TMP_ROOT/agent
mkdir -p "$AGENT_DIR"
cat > "$AGENT_DIR/claude" <<'SH'
#!/bin/bash
printf 'stand-in agent ready in %s\n' "$PWD"
while IFS= read -r line; do printf 'got: %s\n' "$line"; done
SH
chmod +x "$AGENT_DIR/claude"
AGENT="$AGENT_DIR/claude --stand-in"

# The launching home and the apprentice home, a clone of this checkout like a
# provisioned one.
MAIN=$TMP_ROOT/main
mkdir -p "$MAIN/state" "$MAIN/data" "$MAIN/config" "$MAIN/projects"
APP_ID=hcappr
APP_HOME=$TMP_ROOT/apprentice-home
git clone -q --no-hardlinks "$ROOT" "$APP_HOME"
git -C "$APP_HOME" checkout -q --detach HEAD
mkdir -p "$APP_HOME/state" "$APP_HOME/data" "$APP_HOME/config" "$APP_HOME/projects"
printf '%s\n' "$APP_ID" > "$APP_HOME/.fm-apprentice-home"
printf '# Smoke apprentice\nDo nothing.\n' > "$APP_HOME/data/charter.md"

PROJ=$TMP_ROOT/project
mkdir -p "$PROJ"
git -C "$PROJ" init -q
printf '# scratch\n' > "$PROJ/README.md"
git -C "$PROJ" add README.md
git -C "$PROJ" -c user.name='Pondorb Tests' -c user.email='tests@example.invalid' commit -qm initial
git clone --quiet --bare "$PROJ" "$PROJ.origin.git"
git -C "$PROJ" remote add origin "file://$PROJ.origin.git"

hometag_of() {  # <home> -> that home's tag with its own code root
  (unset FM_ROOT_OVERRIDE FM_CONFIG_OVERRIDE; FM_HOME=$1 FM_ROOT=$2 \
    bash -c '. "$1/bin/fm-backend.sh"; fm_backend_source hc >/dev/null; fm_backend_hometag' _ "$ROOT")
}
MAIN_TAG=$(hometag_of "$MAIN" "$ROOT")
APP_TAG=$(hometag_of "$APP_HOME" "$APP_HOME")
[ -n "$MAIN_TAG" ] && [ -n "$APP_TAG" ] || fail "could not resolve the home tags"

as_main() { FM_HOME=$MAIN FM_ROOT_OVERRIDE=$ROOT FM_SPAWN_NO_GUARD=1 FM_GATE_REFUSE_BYPASS=1 "$@"; }
meta_value() { sed -n "s/^$2=//p" "$1" | head -n 1; }
# shellcheck disable=SC2016 # positional params expand in the child shell.
agent_state() { as_main bash -c '. "$1/bin/fm-backend.sh"; fm_backend_agent_state hc "$2"' _ "$ROOT" "$1"; }
wait_state() {  # <target> <state> -> waits up to 15s
  local i
  for i in $(seq 1 75); do
    [ "$(agent_state "$1")" = "$2" ] && return 0
    [ "$i" -lt 75 ] && sleep 0.2
  done
  return 1
}
screen_has() {  # <terminal> <text> -> waits up to 10s
  local i
  for i in $(seq 1 50); do
    lab read --lines 200 "$1" 2>/dev/null | grep -qF -- "$2" && return 0
    sleep 0.2
  done
  return 1
}

# --- A. launch ---------------------------------------------------------------
OUT=$(as_main "$ROOT/bin/fm-spawn.sh" "$APP_ID" "$APP_HOME" --apprentice --harness "$AGENT" --backend hc 2>"$TMP_ROOT/a.err") \
  || fail "the hc apprentice spawn failed"$'\n'"$OUT"$'\n'"$(cat "$TMP_ROOT/a.err")"
META=$MAIN/state/$APP_ID.meta
[ "$(meta_value "$META" kind)" = apprentice ] || fail "meta must record kind=apprentice"$'\n'"$(cat "$META")"
[ "$(meta_value "$META" backend)" = hc ] || fail "meta must record backend=hc"$'\n'"$(cat "$META")"
[ "$(meta_value "$META" hc_socket)" = "$HC_TEST_SOCK" ] || fail "meta must record the core socket"$'\n'"$(cat "$META")"
APP_TERM=$(meta_value "$META" hc_terminal)
APP_TARGET=$HC_TEST_SES:$APP_TERM
[ "$(meta_value "$META" window)" = "$APP_TARGET" ] || fail "window must be session:terminal"$'\n'"$(cat "$META")"
REC=$(lab get --json "$APP_TERM") || fail "could not read the apprentice terminal"
jq -e --arg main "fm-$APP_ID" --arg home "$MAIN_TAG" --arg space "fm-$APP_TAG" --arg tab "$MAIN_TAG-fm-$APP_ID" '
  .labels["pondorb.task"] == $main and .labels["pondorb.home"] == $home
  and .labels["herdr.space"] == $space and .labels["herdr.tab"] == $tab and .keep == false
' <<<"$REC" >/dev/null || fail "apprentice terminal labels are wrong"$'\n'"$REC"
wait_state "$APP_TARGET" alive || fail "the apprentice agent never read alive (last: $(agent_state "$APP_TARGET"))"
screen_has "$APP_TERM" "stand-in agent ready in $APP_HOME" \
  || fail "the apprentice did not start in its home"$'\n'"$(lab read --lines 40 "$APP_TERM")"
pass "launch: the apprentice runs in its home on hc, labeled as the launching home's task in its own Herdr app space"

# --- B. steer and peek -------------------------------------------------------
as_main "$ROOT/bin/fm-send.sh" "$APP_ID" "smoke-steer-one" >"$TMP_ROOT/b.out" 2>&1 \
  || fail "fm-send to the hc apprentice failed"$'\n'"$(cat "$TMP_ROOT/b.out")"
grep -rqF smoke-steer-one "$MAIN/state/$APP_ID.inbox" "$APP_HOME/state/$APP_ID.inbox" 2>/dev/null \
  || fail "the steer was not recorded in the apprentice's steering inbox"$'\n'"$(cat "$TMP_ROOT/b.out")"
screen_has "$APP_TERM" "got: : Pondorb instruction waiting" \
  || fail "the doorbell never reached the apprentice agent"$'\n'"$(lab read --lines 40 "$APP_TERM")"
PEEK=$(as_main "$ROOT/bin/fm-peek.sh" "$APP_ID" 40 2>&1) || fail "fm-peek on the hc apprentice failed"$'\n'"$PEEK"
case "$PEEK" in *"Pondorb instruction waiting"*) : ;; *) fail "fm-peek did not show the delivered doorbell"$'\n'"$PEEK" ;; esac
pass "steer and peek: fm-send records the steer and rings the apprentice's agent in its hc terminal, and fm-peek reads it back"

# --- C. liveness -------------------------------------------------------------
AGENT_PID=$(lab get --json "$APP_TERM" | jq -r '.foreground.pid // empty')
[ -n "$AGENT_PID" ] || fail "no foreground agent process to stop"
kill "$AGENT_PID" 2>/dev/null || fail "could not stop the stand-in agent"
wait_state "$APP_TARGET" dead || fail "an apprentice whose agent exited must read dead (last: $(agent_state "$APP_TARGET"))"
# shellcheck disable=SC2016 # positional params expand in the child shell.
PROBE=$(as_main bash -c '. "$1/bin/fm-backend.sh"; . "$1/bin/fm-apprentice-liveness-lib.sh"
  STATE=$2; fm_apprentice_liveness_probe "$3" "$4" full; printf "%s %s %s" "$FM_SM_LIVE_STATUS" "$FM_SM_LIVE_STATE" "$FM_SM_LIVE_KILL"' \
  _ "$ROOT" "$MAIN/state" "$META" "$APP_ID" 2>&1)
[ "$PROBE" = "relaunchable dead 1" ] || fail "the liveness probe must call the dead apprentice relaunchable, got '$PROBE'"
FOREIGN=$(lab run --bg --json --no-parent --outlive-parent --no-notify --cwd /tmp \
  --label pondorb.task="fm-$APP_ID" --label pondorb.home=another-home | jq -r '.address // empty')
[ -n "$FOREIGN" ] || fail "could not create another home's terminal"
[ "$(agent_state "$HC_TEST_SES:$FOREIGN")" = ambiguous ] \
  || fail "another home's terminal at a recorded address must read ambiguous"
lab kill --json "$FOREIGN" >/dev/null 2>&1
lab rm --json "$FOREIGN" >/dev/null 2>&1
pass "liveness: an exited apprentice reads dead and relaunchable, and another home's terminal is never attributed"

# --- D. relaunch adopts the terminal ------------------------------------------
as_main "$ROOT/bin/fm-spawn.sh" "$APP_ID" --relaunch --harness "$AGENT" >"$TMP_ROOT/d.out" 2>&1 \
  || fail "the hc apprentice relaunch failed"$'\n'"$(cat "$TMP_ROOT/d.out")"
[ "$(meta_value "$META" window)" = "$APP_TARGET" ] || fail "a relaunch must keep the adopted terminal"$'\n'"$(cat "$META")"
[ "$(meta_value "$META" hc_socket)" = "$HC_TEST_SOCK" ] || fail "a relaunch must keep hc_socket"$'\n'"$(cat "$META")"
wait_state "$APP_TARGET" alive || fail "the relaunched apprentice never read alive (last: $(agent_state "$APP_TARGET"))"
pass "relaunch: the apprentice comes back in the same hc terminal"

# --- E. reclaim a homunculus whose terminal was removed --------------------------
WORKER=hcrecl
mkdir -p "$MAIN/data/$WORKER"
printf '# Task\n## Wizard'"'"'s intent\nSmoke the hc reclaim.\n\n## Pondorb spec\nNothing.\n' > "$MAIN/data/$WORKER/brief.md"
as_main "$ROOT/bin/fm-spawn.sh" "$WORKER" "$PROJ" "$AGENT" --backend hc --mode no-mistakes --yolo off >"$TMP_ROOT/e1.out" 2>&1 \
  || fail "the hc homunculus spawn failed"$'\n'"$(cat "$TMP_ROOT/e1.out")"
WMETA=$MAIN/state/$WORKER.meta
WORKER_WT=$(meta_value "$WMETA" worktree)
OLD_TERM=$(meta_value "$WMETA" hc_terminal)
wait_state "$HC_TEST_SES:$OLD_TERM" alive || fail "the homunculus never read alive"
lab kill --json "$OLD_TERM" >/dev/null 2>&1
lab rm --json "$OLD_TERM" >/dev/null 2>&1
[ "$(agent_state "$HC_TEST_SES:$OLD_TERM")" = missing ] || fail "a removed terminal must read missing"
# shellcheck disable=SC2016 # positional params expand in the child shell.
VERDICT=$(as_main bash -c '. "$1/bin/fm-backend.sh"; . "$1/bin/fm-control-lib.sh"; fm_control_endpoint_absence_verdict hc "$2" "$3"' \
  _ "$ROOT" "$HC_TEST_SES:$OLD_TERM" "$WMETA")
[ "${VERDICT%%$'\t'*}" = gone ] || fail "the removed terminal must be proven gone on the recorded core, got '$VERDICT'"
as_main "$ROOT/bin/fm-spawn.sh" "$WORKER" --relaunch --harness "$AGENT" >"$TMP_ROOT/e2.out" 2>&1 \
  || fail "the hc reclaim relaunch failed"$'\n'"$(cat "$TMP_ROOT/e2.out")"
NEW_TERM=$(meta_value "$WMETA" hc_terminal)
[ -n "$NEW_TERM" ] && [ "$NEW_TERM" != "$OLD_TERM" ] || fail "the reclaim must rebind to a new terminal"$'\n'"$(cat "$WMETA")"
[ "$(meta_value "$WMETA" window)" = "$HC_TEST_SES:$NEW_TERM" ] || fail "the record must name the new terminal"$'\n'"$(cat "$WMETA")"
[ "$(meta_value "$WMETA" worktree)" = "$WORKER_WT" ] || fail "the reclaim must keep the worktree"$'\n'"$(cat "$WMETA")"
wait_state "$HC_TEST_SES:$NEW_TERM" alive || fail "the reclaimed homunculus never read alive"
screen_has "$NEW_TERM" "stand-in agent ready in $WORKER_WT" \
  || fail "the reclaimed homunculus did not start in its worktree"$'\n'"$(lab read --lines 40 "$NEW_TERM")"
pass "reclaim: a removed homunculus terminal is proven gone on its recorded core and replaced in the same worktree"

# --- F. cleanup --------------------------------------------------------------
as_main "$ROOT/bin/fm-teardown.sh" "$WORKER" >"$TMP_ROOT/f1.out" 2>&1 \
  || fail "homunculus teardown failed"$'\n'"$(cat "$TMP_ROOT/f1.out")"
WORKER_WT=
lab get --json "$NEW_TERM" >/dev/null 2>&1 && fail "teardown left the homunculus terminal behind"
# shellcheck disable=SC2016 # positional params expand in the child shell.
as_main bash -c '. "$1/bin/fm-backend.sh"; fm_backend_kill hc "$2" "" "$3"' _ "$ROOT" "$APP_TARGET" "fm-$APP_ID" \
  || fail "closing the apprentice terminal failed"
lab get --json "$APP_TERM" >/dev/null 2>&1 && fail "the apprentice terminal survived its close"
pass "cleanup: teardown and the labeled close remove both terminals"

echo FM_TEST_COMPLETE
