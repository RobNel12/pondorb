#!/usr/bin/env bash
# Live lab: real hc core (isolated fm-hclab-* session via bin/fm-hc-lab.sh),
# real OSC 7501 bridge (bin/fm-osc7501.sh watch) writing into the hc terminal's
# own tty, real fm-wizard-hold.sh / fm-send.sh / fm-watch.sh inbox_steer_check,
# against a disposable FM_HOME with a markdown backlog driven by real tasks-axi.
# The "homunculus" in each terminal is `cat >> <log>`, so every typed doorbell
# lands in a file we can read. tmux/gh/no-mistakes/treehouse are exit-0 shims
# so nothing outside the lab is touched.
set -u
ROOT=${ROOT:?}
. "$ROOT/tests/lib.sh"
export FM_HC_BIN=$(command -v hc)
. "$ROOT/tests/hc-test-safety.sh"

LABROOT=$(mktemp -d "${TMPDIR:-/tmp}/fm-hclab-wh.XXXXXX")
HC_TEST_SES=$("$ROOT/bin/fm-hc-lab.sh" name wizhold)
step() { printf '\n=== %s [%s]\n' "$*" "$(date +%T)"; }
cleanup() {
  local rc=$?
  trap - EXIT
  step "teardown"
  for p in $(jobs -p); do kill "$p" 2>/dev/null; done
  if hc_test_safe_teardown "$ROOT" "$HC_TEST_SES"; then echo "hc lab torn down: $HC_TEST_SES"; else echo "TEARDOWN FAILED"; rc=1; fi
  echo "lab processes left for $HC_TEST_SES: $(pgrep -f -- "$HC_TEST_SES" | wc -l)"; rm -rf "$(hc_test_lab_dir)/$HC_TEST_SES"
  rm -rf "$LABROOT"
  exit "$rc"
}
trap cleanup EXIT

"$ROOT/bin/fm-hc-lab.sh" provision "$HC_TEST_SES" || exit 1
SOCK=$("$ROOT/bin/fm-hc-lab.sh" socket "$HC_TEST_SES")
hc_test_refuse_if_unsafe "$HC_TEST_SES" || exit 1
HC_LAB_DIR=$(hc_test_lab_dir)/$HC_TEST_SES
export HC_SESSION=$HC_TEST_SES FM_HC_SOCKET=$SOCK
export XDG_STATE_HOME="$HC_LAB_DIR/env/xdg-state" XDG_CONFIG_HOME="$HC_LAB_DIR/env/xdg-config" XDG_DATA_HOME="$HC_LAB_DIR/env/xdg-data"
unset HC_TERMINAL_ID HC_TERMINAL_SOCKET HC_SCOPE HC_SOCKET
echo "hc lab session=$HC_TEST_SES socket=$SOCK"

H=$LABROOT/home
mkdir -p "$H/data" "$H/state" "$H/config" "$H/projects/sample" "$LABROOT/work"
fm_test_tasks_toml "$H/.tasks.toml"
printf '## In flight\n\n## Queued\n\n## Done\n' > "$H/data/backlog.md"
FB=$H/fakebin; mkdir -p "$FB"; fm_fake_exit0 "$FB" tmux treehouse no-mistakes gh gh-axi
export FM_HOME=$H FM_ROOT_OVERRIDE=$H FM_STATE_OVERRIDE=$H/state FM_DATA_OVERRIDE=$H/data FM_CONFIG_OVERRIDE=$H/config
export PATH="$FB:$PATH" REAL_TASKS_AXI=$(command -v tasks-axi)
ST=$H/state
WIZ="$ROOT/bin/fm-wizard-hold.sh"
. "$ROOT/bin/fm-backend.sh"; fm_backend_source hc || exit 1
SES=$(fm_backend_hc_container_ensure) || exit 1

hcget() { fm_backend_hc_get "$1" 2>/dev/null | jq -c ".status // null"; }
hcstate() { fm_backend_hc_get "$1" 2>/dev/null | jq -r ".status.state // \"none\""; }
wait_state() {  # <target> <state> <secs>
  local i=0; while [ "$(hcstate "$1")" != "$2" ]; do [ "$i" -lt $(( $3 * 10 )) ] || return 1; sleep 0.1; i=$((i+1)); done
}
doorbells() { grep -c 'steering inbox' "$1" 2>/dev/null || true; }

mk_task() {  # <id> <status-text> -> sets T_<id>, LOG_<id>
  local id=$1 addr t log
  (cd "$H" && tasks-axi add "$id" "Lab $id" --kind ship --repo sample --start) >/dev/null || { echo "backlog add failed"; exit 1; }
  printf '%b' "$2" > "$ST/$id.status"
  printf 'g1\n' > "$ST/$id.busy-gen"
  printf 'v1 gen=g1 seq=1 state=idle source=fm-spawn event=lab ts=%s\n' "$(date +%s)" > "$ST/$id.busy-state"
  addr=$(fm_backend_hc_create_task "$SES" "fm-$id" "$LABROOT/work" "$LABROOT/work") || { echo "create_task failed"; exit 1; }
  t="$SES:$addr"; log="$LABROOT/$id.typed"; : > "$log"
  fm_write_meta "$ST/$id.meta" "window=$t" "endpoint_task_id=$id" "worktree=$LABROOT/work" \
    "project=$H/projects/sample" "backend=hc" "hc_session=$SES" "hc_terminal=$addr" "hc_socket=$SOCK" \
    "harness=opencode" "kind=ship" "mode=ship" "spawn_gen=lab-$id"
  sleep 1
  fm_backend_hc_send_text_line "$t" "FM_OSC7501_INTERVAL=1 FM_OSC7501_TTY=\$(tty) bash $ROOT/bin/fm-osc7501.sh watch --task $id --kind ship --state $ST --harness opencode --parent \$\$ >/dev/null 2>&1 & exec cat >> $log" "fm-$id" || { echo "send_text_line failed"; exit 1; }
  printf -v "T_${id//-/_}" '%s' "$t"; printf -v "LOG_${id//-/_}" '%s' "$log"
  echo "task $id -> terminal $t (homunculus = cat >> $log)"
}
watch_check() {  # <target> <id>
  FM_TASK_INBOX_GRACE_SECS=0 FM_TASK_INBOX_RING_MAX=2 bash -c '. "$1" && inbox_steer_check "$2" "$3"' _ "$ROOT/bin/fm-watch.sh" "$1" "$2"
}
due() { bash -c '. "$1"; fm_task_inbox_due_action "$2" "$3"' _ "$ROOT/bin/fm-task-inbox-lib.sh" "$ST" "$1"; }

########## Reported incident (single wizard call, key not a task id)
O=mugwort-acp-omp-trial; CALL=mandragora-acp-omp-config; KEY=acpx-omp-agent
mk_task "$O" "working: trial underway\nneeds-decision [key=$KEY]: which acpx omp agent config\n"
T=$T_mugwort_acp_omp_trial; LOG=$LOG_mugwort_acp_omp_trial
wait_state "$T" blocked 15 && echo "open needs-decision -> hc status: $(hcget "$T")" || echo "WARN: never blocked: $(hcget "$T")"

step "pondorb registers the wizard call and transfers the key (hold + complete)"
"$WIZ" hold "$CALL" --title "Choose the acp omp config" --reason "wizard acp omp config choice pending" --repo sample --origin "$O"
"$WIZ" complete "$O" "$CALL"
echo "--- $O.status:"; cat "$ST/$O.status"
sleep 2.5; echo "hc status after transfer: $(hcget "$T")"

step "S2 (adversarial): plain fm-send while the terminal reads blocked"
rc=0; out=$("$ROOT/bin/fm-send.sh" "$O" "keep going meanwhile" 2>&1) || rc=$?
echo "fm-send rc=$rc"; echo "fm-send output: $out"
sleep 1; echo "doorbells typed into homunculus: $(doorbells "$LOG")"
ls "$ST/$O.inbox"/ 2>/dev/null

step "S3: watcher ladder while blocked (RING_MAX=2, GRACE=0)"
for i in 1 2 3 4; do watch_check "$T" "$O" >/dev/null 2>&1; echo "poll $i: due-next=$(due "$O") typed=$(doorbells "$LOG")"; done
echo "--- wake queue:"; cat "$ST/.wake-queue" 2>/dev/null; echo "--- .escalated: $(tr '\t' ' ' < "$ST/$O.inbox/.escalated" 2>/dev/null)"

step "S1: wizard answers; pondorb runs fm-wizard-hold.sh answer"
printf 'Use the acpx omp agent with the default config.\n' > "$LABROOT/decision.txt"
"$WIZ" answer "$CALL" --decision-file "$LABROOT/decision.txt"
echo "--- $O.status:"; cat "$ST/$O.status"
t0=$(date +%s%N)
if wait_state "$T" idle 15; then echo "hc status flipped to idle after $(( ($(date +%s%N) - t0) / 1000000 ))ms: $(hcget "$T")"; else echo "FAIL: hc still $(hcget "$T")"; fi

step "S3b: watcher re-arms the blocked escalation and rings once unblocked"
watch_check "$T" "$O" 2>&1 | tail -3
sleep 3; echo "doorbells typed into homunculus: $(doorbells "$LOG")"; echo "stale wakes in queue: $(grep -c 'unread pondorb instruction' "$ST/.wake-queue" 2>/dev/null)"

step "S1b: plain fm-send carrying the answer"
before=$(doorbells "$LOG")
rc=0; out=$("$ROOT/bin/fm-send.sh" "$O" "The wizard answered: use the acpx omp agent with the default config." 2>&1) || rc=$?
echo "fm-send rc=$rc output: ${out:-<none>}"
sleep 3; echo "doorbells typed: before=$before after=$(doorbells "$LOG")"
echo "--- homunculus typed log:"; cat "$LOG"
echo "--- hc read (screen):"; "$FM_HC_BIN" read "${T#*:}" 2>/dev/null | tail -8

########## --resolve-key before answer on a single-call transfer
O2=sage-lab-trial; CALL2=sage-lab-call; KEY2=sage-choice
mk_task "$O2" "working: trial\nneeds-decision [key=$KEY2]: pick sage route\n"
T2=$T_sage_lab_trial; LOG2=$LOG_sage_lab_trial
step "S5: --resolve-key on a key transferred to exactly one call"
"$WIZ" hold "$CALL2" --title "Choose sage route" --reason "wizard sage route pending" --repo sample --origin "$O2" >/dev/null
"$WIZ" complete "$O2" "$CALL2" >/dev/null
wait_state "$T2" blocked 15; sleep 1.5; echo "hc status before: $(hcget "$T2")"
rc=0; out=$("$ROOT/bin/fm-send.sh" "$O2" --resolve-key "$KEY2" "The wizard answered: north route." 2>&1) || rc=$?
echo "fm-send rc=$rc output: $out"
echo "--- $O2.status:"; cat "$ST/$O2.status"
(cd "$H" && tasks-axi show "$CALL2" --full) | grep -E '^  (state|hold_kind):'
wait_state "$T2" idle 15 && echo "hc status after: $(hcget "$T2")" || echo "FAIL: hc still $(hcget "$T2")"
sleep 3; echo "doorbells typed at enqueue: $(doorbells "$LOG2")"
if [ "$(doorbells "$LOG2")" = 0 ]; then
  touch -t 202001010000 "$ST/$O2.inbox"/*.msg
  watch_check "$T2" "$O2" >/dev/null 2>&1; sleep 3
  echo "doorbells typed after one watcher poll: $(doorbells "$LOG2")"
fi

########## --resolve-key on a two-call transfer must refuse
O3=yarrow-lab-pair; mk_task "$O3" "needs-decision [key=pair-shape]: shape\nneeds-decision [key=pair-order]: order\n"
step "S6 (adversarial): --resolve-key on a key transferred to two calls"
"$WIZ" hold yarrow-call-a --title "Shape" --reason "wizard shape pending" --repo sample --origin "$O3" >/dev/null
"$WIZ" hold yarrow-call-b --title "Order" --reason "wizard order pending" --repo sample --origin "$O3" >/dev/null
"$WIZ" complete "$O3" yarrow-call-a yarrow-call-b >/dev/null
rc=0; out=$("$ROOT/bin/fm-send.sh" "$O3" --resolve-key pair-shape "Answer for call A" 2>&1) || rc=$?
echo "fm-send rc=$rc output: $out"
for c in yarrow-call-a yarrow-call-b; do echo "$c: $( (cd "$H" && tasks-axi show "$c" --full) | sed -n 's/^  state: //p')"; done
echo "inbox records: $(ls "$ST/$O3.inbox"/*.msg 2>/dev/null | wc -l)"
