#!/usr/bin/env bash
# fm-send answerer-closes (--resolve-key) behavior.
#
# A wizard decision opened by a keyed needs-decision:/blocked: status line
# historically stayed open forever when the answer kicked off work: the worker's
# next line is working [key=<workstream>], never resolved [key=<decision>].
# fm-send's --resolve-key removes that writer-dependency at its source: the
# ANSWERING pondorb closes the decision in this home's own ledger at answer
# time - for a local target that is ENQUEUE time, because the durable inbox
# write is delivery to the task's record. These tests drive the real fm-send
# executable over stubbed transports and assert closure through the real
# consumer (fm-wake-drain.sh's OPEN DECISIONS section), never through source
# text:
#   1. An answer send closes the open decision, including the answer-starts-work
#      scenario where the worker never writes a matching resolved line.
#   2. A routine steer without the flag never closes anything, and a working:
#      line still cannot clear a wizard decision.
#   3. A key that is not open refuses BEFORE anything is sent (mistype safety).
#   4. The close happens at enqueue: a failed doorbell ring still closes the
#      answered key (the record is durably sent), while a failed ENQUEUE - the
#      real local failure - closes nothing and leaves the decision open.
#   5. A local apprentice answer is marked+corr'd in its record yet closes the
#      same way, and the closing line carries the plain answer, not marker or
#      corr bytes.
#   6. A remote apprentice answer differs only at the transport layer: the
#      message crosses the stubbed ssh transport while the close is the same
#      local ledger append; a failed transport closes nothing.
#   7. Flag misuse (--key, empty message, explicit backend target) refuses.
#   8. A reserved pending-reply-* decision actually closes through --resolve-key
#      (the operator path the OPEN DECISIONS hint names), while an unrelated
#      writer's answered: note still cannot hijack or clear that key. A reserved
#      key this send cannot close refuses before anything is sent.
#   9. The listing and this flag agree: whatever key an OPEN DECISIONS entry
#      shows closes that entry, including a blocked: line whose note trails a
#      "[key=...]" token the key grammar reads as prose. A key nothing owns
#      still refuses, and that refusal hands the operator's message back intact.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=/dev/null
. "$ROOT/bin/fm-marker-lib.sh"

SEND="$ROOT/bin/fm-send.sh"
DRAIN="$ROOT/bin/fm-wake-drain.sh"

TMP_ROOT=$(fm_test_tmproot fm-send-resolve-key)

# Stub tmux: logs literal typed text to FM_SEND_LOG and lets the submit path
# reach a clean "empty" verdict (numeric cursor_y, empty bordered composer).
# FM_FAKE_TMUX_SEND_FAIL=1 makes send-keys fail so the delivery-failure leg can
# assert that a failed send closes nothing.
make_stubs() {  # <dir> -> echoes fakebin dir
  local dir=$1 fb="$1/fakebin"
  mkdir -p "$fb"
  cat > "$fb/tmux" <<'SH'
#!/usr/bin/env bash
set -u
case "${1:-}" in
  send-keys)
    [ "${FM_FAKE_TMUX_SEND_FAIL:-0}" = 1 ] && exit 1
    shift
    literal=0
    while [ $# -gt 0 ]; do
      case "$1" in
        -t) shift 2 ;;
        -l) literal=1; shift ;;
        *) break ;;
      esac
    done
    if [ "$literal" = 1 ]; then
      printf '%s' "${1:-}" >> "$FM_SEND_LOG"
    fi
    exit 0 ;;
  display-message)
    for a in "$@"; do case "$a" in *cursor_y*) printf '1\n'; exit 0 ;; esac; done
    printf 'fakepane\n'; exit 0 ;;
  capture-pane) printf '╭────╮\n│    │\n╰────╯\n'; exit 0 ;;
  list-windows)
    printf '%s\n' fm-t1 fm-t2 fm-t3 fm-t4 fm-t5 fm-t6 fm-t7 fm-t8 fm-t9 fm-mate elsewhere
    exit 0 ;;
esac
exit 0
SH
  chmod +x "$fb/tmux"
  cat > "$fb/sleep" <<'SH'
#!/usr/bin/env bash
exit 0
SH
  chmod +x "$fb/sleep"
  # Stub ssh transport for the remote-apprentice legs, selected via FM_SSH_BIN.
  # Records the full remote invocation and exits FM_FAKE_SSH_RC (default 0).
  cat > "$fb/fake-ssh" <<'SH'
#!/usr/bin/env bash
cat > /dev/null
printf '%s\n' "$*" >> "$FM_SSH_LOG"
exit "${FM_FAKE_SSH_RC:-0}"
SH
  chmod +x "$fb/fake-ssh"
  printf '%s\n' "$fb"
}

# run_send <fakebin> <home> <send-log> <fm-send args...>: run the real fm-send
# with the stubs on PATH against the given home. Guard noise goes to stderr,
# captured per test when the diagnostic matters.
run_send() {
  local fb=$1 home=$2 log=$3; shift 3
  : > "$log"
  env PATH="$fb:$PATH" \
    FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    "$SEND" "$@" 2>/dev/null
}

setup_home() {  # <name> -> echoes a fresh home dir with an empty state/
  local home="$TMP_ROOT/$1-$RANDOM"
  mkdir -p "$home/state"
  printf '%s\n' "$home"
}

drain_out() {  # <home>
  FM_STATE_OVERRIDE="$1/state" "$DRAIN" 2>/dev/null
}

test_answer_send_closes_open_decision() {
  local dir fb log home rc out
  dir="$TMP_ROOT/closes"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"
  home=$(setup_home closes)
  fm_write_meta "$home/state/t1.meta" "window=sess:fm-t1" "kind=ship"
  printf 'needs-decision [key=api-shape]: pick REST or RPC\n' > "$home/state/t1.status"
  printf 'working: kept busy on an unrelated stream\n' >> "$home/state/t1.status"

  out=$(drain_out "$home")
  printf '%s' "$out" | grep -F '[key=api-shape]' >/dev/null \
    || fail "precondition: the buried decision should list as open before the answer"

  run_send "$fb" "$home" "$log" t1 --resolve-key api-shape "go with REST"; rc=$?
  expect_code 0 "$rc" "an answer send with --resolve-key should succeed"
  grep -qF "go with REST" "$home/state/t1.inbox/001.msg" \
    || fail "the answer text should reach the worker's durable inbox record"
  assert_contains "$(cat "$log")" "Pondorb instruction waiting" "the doorbell should be rung for the answer"
  sed -E 's/ \[at=[0-9]+\]//' "$home/state/t1.status" | grep -qF 'resolved [key=api-shape]: answered: go with REST' \
    || fail "fm-send did not append the closing resolved line:"$'\n'"$(cat "$home/state/t1.status")"
  # The drain folded the worker's `working:` line but never listed it, so the
  # close must leave the file for the watcher instead of marking it seen.
  if FM_STATE_OVERRIDE="$home/state" bash -c '
    . "$1"; fm_wake_signal_seen_current "$2" "$3"
  ' _ "$ROOT/bin/fm-wake-lib.sh" "$home/state" "$home/state/t1.status"; then
    fail "the answerer's close hid a worker line the drain never listed"
  fi

  out=$(drain_out "$home")
  if printf '%s' "$out" | grep -F 'OPEN DECISIONS' >/dev/null; then
    fail "the answered decision still lists as open: $out"
  fi
  pass "fm-send --resolve-key: the answer send itself closes the open decision"
}

# The answerer's close is this home's own bookkeeping: it must not re-wake the
# session that wrote it, while any other writer's later line on the same task
# still must. Both directions are read through the production seen-signature
# gate the watcher's signal scan consumes (bin/fm-wake-lib.sh).
test_answer_close_is_self_announced() {
  local dir fb log home rc
  dir="$TMP_ROOT/self-announced"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"
  home=$(setup_home self-announced)
  fm_write_meta "$home/state/t9.meta" "window=sess:fm-t9" "kind=ship"
  printf 'needs-decision [key=port-choice]: 8080 or 9090\n' > "$home/state/t9.status"
  FM_STATE_OVERRIDE="$home/state" bash -c '
    . "$1"
    fm_wake_status_mark_current "$2" "$3"
  ' _ "$ROOT/bin/fm-wake-lib.sh" "$home/state" "$home/state/t9.status" \
    || fail "could not prime the announced baseline"

  run_send "$fb" "$home" "$log" t9 --resolve-key port-choice "use 9090"; rc=$?
  expect_code 0 "$rc" "the answer send should succeed"
  sed -E 's/ \[at=[0-9]+\]//' "$home/state/t9.status" | grep -qF 'resolved [key=port-choice]: answered: use 9090' \
    || fail "the closing resolved line is missing"
  FM_STATE_OVERRIDE="$home/state" bash -c '
    . "$1"; fm_wake_signal_seen_current "$2" "$3"
  ' _ "$ROOT/bin/fm-wake-lib.sh" "$home/state" "$home/state/t9.status" \
    || fail "the answerer's own close was left to re-wake this same home"

  printf 'done: worker finished after the answer\n' >> "$home/state/t9.status"
  if FM_STATE_OVERRIDE="$home/state" bash -c '
    . "$1"; fm_wake_signal_seen_current "$2" "$3"
  ' _ "$ROOT/bin/fm-wake-lib.sh" "$home/state" "$home/state/t9.status"; then
    fail "a later worker line after the self-announced close was swallowed"
  fi
  pass "fm-send --resolve-key: the close never re-wakes its own home, later lines still do"
}

# Two distinct --resolve-key answers must each stay quiet even when the seen
# marker does NOT cover them. An in-flight watcher classification that lands
# after the first answer regresses the classified offset behind that answer's
# bytes, so the marker no longer vouches for them; only the home-appends ledger
# does. Without the ledger the second scan re-wakes this home over its own
# close. A later worker line on the same task still wakes.
test_separate_resolve_key_answers_do_not_rewake() {
  local dir fb log home rc status pre_answer ident
  dir="$TMP_ROOT/separate-answers"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"
  home=$(setup_home separate-answers)
  status="$home/state/t7.status"
  fm_write_meta "$home/state/t7.meta" "window=sess:fm-t7" "kind=ship"
  {
    printf 'needs-decision [key=budget]: approve spend?\n'
    printf 'needs-decision [key=vendor]: pick a vendor\n'
  } > "$status"
  FM_STATE_OVERRIDE="$home/state" bash -c '
    . "$1"; fm_wake_status_mark_current "$2" "$3"
  ' _ "$ROOT/bin/fm-wake-lib.sh" "$home/state" "$status" \
    || fail "could not prime the announced baseline"
  pre_answer=$(wc -c < "$status" | tr -d '[:space:]')

  run_send "$fb" "$home" "$log" t7 --resolve-key budget "approved"; rc=$?
  expect_code 0 "$rc" "the first answer should succeed"

  # A watcher classification captured before the answer commits afterwards and
  # rewinds the classified offset behind the answer's bytes.
  ident=$(FM_STATE_OVERRIDE="$home/state" bash -c '
    . "$1"; _fm_open_decisions_file_ident "$2"
  ' _ "$ROOT/bin/fm-classify-lib.sh" "$status") \
    || fail "could not read the status identity"
  FM_STATE_OVERRIDE="$home/state" bash -c '
    . "$1"; fm_wake_status_seen_commit "$2" "$3" "$4" "$5"
  ' _ "$ROOT/bin/fm-wake-lib.sh" "$home/state" "$status" "$pre_answer" "$ident" \
    || fail "could not replay the stale watcher classification"
  FM_STATE_OVERRIDE="$home/state" bash -c '
    . "$1"; fm_wake_signal_seen_current "$2" "$3"
  ' _ "$ROOT/bin/fm-wake-lib.sh" "$home/state" "$status" \
    || fail "the first --resolve-key answer was left to re-wake this home"

  run_send "$fb" "$home" "$log" t7 --resolve-key vendor "acme"; rc=$?
  expect_code 0 "$rc" "the second answer should succeed"
  FM_STATE_OVERRIDE="$home/state" bash -c '
    . "$1"; fm_wake_signal_seen_current "$2" "$3"
  ' _ "$ROOT/bin/fm-wake-lib.sh" "$home/state" "$status" \
    || fail "the second --resolve-key answer was left to re-wake this home"

  printf 'blocked: need staging credentials\n' >> "$status"
  if FM_STATE_OVERRIDE="$home/state" bash -c '
    . "$1"; fm_wake_signal_seen_current "$2" "$3"
  ' _ "$ROOT/bin/fm-wake-lib.sh" "$home/state" "$status"; then
    fail "a later worker line after two answers was swallowed"
  fi
  pass "fm-send --resolve-key: separate answers do not each re-wake; later lines still do"
}

# The reported failure behind issue #2109: a worker that put the colon first
# (needs-decision: [key=X] ...) had its key silently folded to "default", so
# the answer's --resolve-key X refused with "no open decision or blocker with
# that key". The stated key must be honored in that position too, end to end
# through the real send.
test_colon_first_key_position_is_answerable() {
  local dir fb log home rc out
  dir="$TMP_ROOT/colon-first"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"
  home=$(setup_home colon-first)
  fm_write_meta "$home/state/t8.meta" "window=sess:fm-t8" "kind=ship"
  printf 'needs-decision: [key=seam-max-bound] cap the seam at 4 or 8\n' > "$home/state/t8.status"

  out=$(drain_out "$home")
  printf '%s' "$out" | grep -F '[key=seam-max-bound]' >/dev/null \
    || fail "precondition: the colon-first decision should list as open under its stated key: $out"

  run_send "$fb" "$home" "$log" t8 --resolve-key seam-max-bound "cap it at 4"; rc=$?
  expect_code 0 "$rc" "answering a colon-first stated key should succeed, not refuse as unknown"
  sed -E 's/ \[at=[0-9]+\]//' "$home/state/t8.status" | grep -qF 'resolved [key=seam-max-bound]: answered: cap it at 4' \
    || fail "the closing resolved line is missing:"$'\n'"$(cat "$home/state/t8.status")"

  out=$(drain_out "$home")
  if printf '%s' "$out" | grep -F 'OPEN DECISIONS' >/dev/null; then
    fail "the answered colon-first decision still lists as open: $out"
  fi
  pass "fm-send --resolve-key: a colon-first stated key is open under that key and answerable"
}

test_answer_starts_work_never_orphans() {
  local dir fb log home rc out
  dir="$TMP_ROOT/starts-work"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"
  home=$(setup_home starts-work)
  fm_write_meta "$home/state/t2.meta" "window=sess:fm-t2" "kind=ship"
  printf 'needs-decision [key=rollout]: big-bang or phased\n' > "$home/state/t2.status"

  run_send "$fb" "$home" "$log" t2 --resolve-key rollout "phased, gate each region"; rc=$?
  expect_code 0 "$rc" "the rollout answer send should succeed"
  # The forensic scenario: the answer starts a workstream, so the worker's next
  # events use a DIFFERENT key namespace and it never writes
  # resolved [key=rollout] itself.
  printf 'working [key=phased-impl]: building region gates\n' >> "$home/state/t2.status"
  printf 'done [key=phased-impl]: PR up\n' >> "$home/state/t2.status"

  out=$(drain_out "$home")
  if printf '%s' "$out" | grep -F 'OPEN DECISIONS' >/dev/null; then
    fail "the answered decision orphaned after the answer started work: $out"
  fi
  pass "fm-send --resolve-key: an answer that starts a workstream leaves no orphaned decision"
}

test_routine_steer_never_closes() {
  local dir fb log home rc out
  dir="$TMP_ROOT/routine"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"
  home=$(setup_home routine)
  fm_write_meta "$home/state/t3.meta" "window=sess:fm-t3" "kind=ship"
  printf 'needs-decision [key=schema]: split or embed\n' > "$home/state/t3.status"

  run_send "$fb" "$home" "$log" t3 "unrelated nudge, keep going"; rc=$?
  expect_code 0 "$rc" "a routine steer should still succeed"
  printf 'working: resumed\n' >> "$home/state/t3.status"

  if grep -F 'resolved' "$home/state/t3.status" >/dev/null; then
    fail "a routine steer wrote a resolved line: $(cat "$home/state/t3.status")"
  fi
  out=$(drain_out "$home")
  printf '%s' "$out" | grep -F '[key=schema]' >/dev/null \
    || fail "a routine steer or later working line cleared an unanswered wizard decision: $out"
  printf 'done: task complete\nnote: cleanup complete\n' >> "$home/state/t3.status"
  run_send "$fb" "$home" "$log" t3 --resolve-key schema "answer to a stale decision" > "$dir/terminal.out" 2> "$dir/terminal.err"; rc=$?
  expect_code 1 "$rc" "an answer to a terminally superseded decision must refuse"
  [ ! -e "$home/state/t3.inbox/002.msg" ] || fail "a stale decision answer was delivered"
  pass "fm-send preserves decisions through routine work and refuses superseded terminal decisions"
}

test_not_open_key_refuses_before_send() {
  local dir fb log home err rc out
  dir="$TMP_ROOT/not-open"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"; err="$dir/send.err"
  home=$(setup_home not-open)
  fm_write_meta "$home/state/t4.meta" "window=sess:fm-t4" "kind=ship"
  printf 'needs-decision [key=real-key]: choose\n' > "$home/state/t4.status"

  : > "$log"
  env PATH="$fb:$PATH" \
    FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    "$SEND" t4 --resolve-key mistyped "the answer" >/dev/null 2>"$err"; rc=$?
  [ "$rc" -ne 0 ] || fail "a not-open key should refuse"
  assert_contains "$(cat "$err")" "--resolve-key 'mistyped'" "the refusal should name the bad key"
  assert_contains "$(cat "$err")" "nothing was sent" "the refusal should state nothing was sent"
  assert_contains "$(cat "$err")" "open on t4: real-key" \
    "the refusal should list the single open key"
  assert_contains "$(cat "$err")" "t4 --resolve-key '<key>'" \
    "a single open key must still require the operator to choose"
  assert_not_contains "$(cat "$err")" "t4 --resolve-key real-key" \
    "the resend must not select the unrelated open key"
  [ ! -s "$log" ] || fail "a refused answer still typed text: $(cat "$log")"
  [ ! -d "$home/state/t4.inbox" ] || fail "a refused answer still enqueued an inbox record"
  if grep -F 'resolved' "$home/state/t4.status" >/dev/null; then
    fail "a refused answer still closed something: $(cat "$home/state/t4.status")"
  fi
  out=$(drain_out "$home")
  printf '%s' "$out" | grep -F '[key=real-key]' >/dev/null \
    || fail "the real decision disappeared after a refused answer: $out"
  pass "fm-send --resolve-key: a key that is not open refuses loudly before anything is sent"
}

# The close is an enqueue-time fact: the durable record IS the delivery, so a
# failed doorbell keystroke must not reopen the split-brain where the close
# waited on an unconfirmable submit.
test_failed_ring_still_closes_at_enqueue() {
  local dir fb log home rc out
  dir="$TMP_ROOT/ring-fail"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"
  home=$(setup_home ring-fail)
  fm_write_meta "$home/state/t5.meta" "window=sess:fm-t5" "kind=ship"
  printf 'blocked [key=creds]: need the deploy token\n' > "$home/state/t5.status"

  : > "$log"
  env PATH="$fb:$PATH" FM_FAKE_TMUX_SEND_FAIL=1 \
    FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    "$SEND" t5 --resolve-key creds "token is in the vault now" >/dev/null 2>&1; rc=$?
  expect_code 0 "$rc" "a failed doorbell must not fail the durably enqueued answer"
  grep -qF 'token is in the vault now' "$home/state/t5.inbox/001.msg" \
    || fail "the answer must be durably recorded despite the failed ring"
  sed -E 's/ \[at=[0-9]+\]//' "$home/state/t5.status" | grep -qF 'resolved [key=creds]: answered: token is in the vault now' \
    || fail "the enqueued answer must close the decision at answer time: $(cat "$home/state/t5.status")"
  out=$(drain_out "$home")
  if printf '%s' "$out" | grep -F '[key=creds]' >/dev/null; then
    fail "the answered blocker still lists as open after an enqueue-time close: $out"
  fi
  pass "fm-send --resolve-key: the close happens at enqueue, surviving a failed doorbell"
}

# The real local failure - an unwritable record - is the case that must never
# close anything: nothing durable was sent.
test_failed_enqueue_does_not_close() {
  local dir fb log home rc out
  dir="$TMP_ROOT/enqueue-fail"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"
  home=$(setup_home enqueue-fail)
  fm_write_meta "$home/state/t5.meta" "window=sess:fm-t5" "kind=ship"
  printf 'blocked [key=creds]: need the deploy token\n' > "$home/state/t5.status"
  : > "$home/state/t5.inbox"   # a FILE where the inbox dir must go

  : > "$log"
  env PATH="$fb:$PATH" \
    FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    "$SEND" t5 --resolve-key creds "token is in the vault now" >/dev/null 2>&1; rc=$?
  [ "$rc" -ne 0 ] || fail "a failed enqueue should exit nonzero"
  if grep -F 'resolved' "$home/state/t5.status" >/dev/null; then
    fail "a failed enqueue still closed the decision: $(cat "$home/state/t5.status")"
  fi
  [ ! -s "$log" ] || fail "a failed enqueue still typed something: $(cat "$log")"
  out=$(drain_out "$home")
  printf '%s' "$out" | grep -F '[key=creds]' >/dev/null \
    || fail "the blocker vanished after a failed enqueue: $out"
  pass "fm-send --resolve-key: a failed enqueue never closes the decision"
}

test_multiple_keys_close_together() {
  local dir fb log home rc out
  dir="$TMP_ROOT/multi"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"
  home=$(setup_home multi)
  fm_write_meta "$home/state/t6.meta" "window=sess:fm-t6" "kind=ship"
  {
    printf 'needs-decision [key=k1]: first\n'
    printf 'blocked [key=k2]: second\n'
    printf 'needs-decision [key=k3]: third, unanswered\n'
  } > "$home/state/t6.status"

  run_send "$fb" "$home" "$log" t6 --resolve-key k1 --resolve-key k2 \
    "one answer covering both"; rc=$?
  expect_code 0 "$rc" "an answer resolving two keys should succeed"
  out=$(drain_out "$home")
  printf '%s' "$out" | grep -F '[key=k3]' >/dev/null \
    || fail "the unanswered third decision must stay open: $out"
  if printf '%s' "$out" | grep -E '\[key=k1\]|\[key=k2\]' >/dev/null; then
    fail "an answered key is still open after a multi-key answer: $out"
  fi
  pass "fm-send --resolve-key: one answer closes each named key and only those"
}

# Issue 4767: the session-start drain listed both decisions (folding them
# without a watcher seen marker), and one answer closes both. The closes are
# this home's own bookkeeping, so the watcher must not wake it to reread them.
test_multiple_keys_close_after_fold_is_self_announced() {
  local dir fb log home rc out
  dir="$TMP_ROOT/multi-fold"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"
  home=$(setup_home multi-fold)
  fm_write_meta "$home/state/t7.meta" "window=sess:fm-t7" "kind=ship"
  {
    printf 'needs-decision [key=budget]: approve spend?\n'
    printf 'needs-decision [key=vendor]: pick a vendor\n'
  } > "$home/state/t7.status"
  out=$(drain_out "$home")
  printf '%s' "$out" | grep -F '[key=vendor]' >/dev/null \
    || fail "precondition: the drain should list both decisions: $out"

  run_send "$fb" "$home" "$log" t7 --resolve-key budget --resolve-key vendor \
    "approve spend, pick acme"; rc=$?
  expect_code 0 "$rc" "an answer resolving two folded keys should succeed"
  FM_STATE_OVERRIDE="$home/state" bash -c '
    . "$1"; fm_wake_signal_seen_current "$2" "$3"
  ' _ "$ROOT/bin/fm-wake-lib.sh" "$home/state" "$home/state/t7.status" \
    || fail "one answer's two closes after an OPEN DECISIONS drain were left to re-wake this home"
  out=$(drain_out "$home")
  if printf '%s' "$out" | grep -F 'OPEN DECISIONS' >/dev/null; then
    fail "an answered folded key is still open: $out"
  fi
  pass "fm-send --resolve-key: one answer's closes after a drain fold never wake this home"
}

test_local_apprentice_answer_marked_and_closed() {
  local dir fb log home rc got out closing
  dir="$TMP_ROOT/sm"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"
  home=$(setup_home sm)
  fm_write_apprentice_meta "$home/state/domain.meta" "$home" "sess:fm-domain"
  printf 'needs-decision [key=tower-split]: shard by team or by repo\n' > "$home/state/domain.status"

  run_send "$fb" "$home" "$log" fm-domain --resolve-key tower-split "shard by team"; rc=$?
  expect_code 0 "$rc" "an apprentice answer send should succeed"
  got=$(bash -c '. "$1"; fm_task_inbox_body "$2"' _ "$ROOT/bin/fm-task-inbox-lib.sh" \
    "$home/state/domain.inbox/001.msg")
  case "$got" in
    "$FM_FROMFIRST_MARK"corr=*) : ;;
    *) fail "the apprentice answer's record lost its from-pondorb marker/corr framing: $got" ;;
  esac
  closing=$(grep -F 'resolved [key=tower-split]' "$home/state/domain.status" || true)
  [ -n "$closing" ] || fail "the apprentice decision was not closed: $(cat "$home/state/domain.status")"
  case "$closing" in
    *corr=*) fail "the closing line leaked the corr token: $closing" ;;
  esac
  case "$closing" in
    *"$FM_FROMFIRST_SEPARATOR"*) fail "the closing line leaked marker bytes" ;;
  esac
  assert_contains "$closing" "shard by team" "the closing line should carry the plain answer"
  out=$(drain_out "$home")
  if printf '%s' "$out" | grep -F 'OPEN DECISIONS' >/dev/null; then
    fail "the answered apprentice decision still lists as open: $out"
  fi
  pass "fm-send --resolve-key: a marked local-apprentice answer closes with the plain answer text"
}

# Remote apprentice: the answer crosses the (stubbed) ssh transport through the
# real fm-on.sh + registry route, while the close is the SAME local ledger
# append as every other target kind - the transport is the only difference.
setup_remote_home() {  # <name> -> echoes home dir with remote meta + registry
  local home
  home=$(setup_home "$1")
  mkdir -p "$home/data"
  fm_write_meta "$home/state/rsm.meta" \
    "window=fm-remote:w1:p1" \
    "endpoint_task_id=rsm" \
    "harness=claude" \
    "kind=apprentice" \
    "mode=apprentice" \
    "yolo=off" \
    "remote_host=remote-mac" \
    "remote_root=/remote/root" \
    "remote_backend=herdr" \
    "remote_herdr_session=fm-remote" \
    "remote_target=fm-remote:w1:p1"
  cat > "$home/data/apprentices.md" <<EOF
- rsm - remote test domain (host: remote-mac; root: /remote/root; home: /remote/home; scope: remote testing; projects: alpha; added 2026-08-02)
EOF
  printf '%s\n' "$home"
}

test_remote_apprentice_answer_closes_locally() {
  local dir fb log home ssh_log rc out
  dir="$TMP_ROOT/remote-ok"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"; ssh_log="$dir/ssh.log"; : > "$ssh_log"
  home=$(setup_remote_home remote-ok)
  printf 'needs-decision [key=upgrade-window]: tonight or the weekend\n' > "$home/state/rsm.status"

  : > "$log"
  env PATH="$fb:$PATH" \
    FM_ROOT_OVERRIDE="$ROOT" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    FM_SSH_BIN="$fb/fake-ssh" FM_SSH_LOG="$ssh_log" FM_FAKE_SSH_RC=0 \
    "$SEND" rsm --resolve-key upgrade-window "the weekend, freeze Friday" >/dev/null 2>&1; rc=$?
  expect_code 0 "$rc" "a remote apprentice answer send should succeed"
  assert_grep 'fm-remote-entrypoint.sh' "$ssh_log" \
    "the answer message should cross the remote transport"
  sed -E 's/ \[at=[0-9]+\]//' "$home/state/rsm.status" | grep -qF 'resolved [key=upgrade-window]: answered: the weekend, freeze Friday' \
    || fail "the remote answer did not close the local ledger: $(cat "$home/state/rsm.status")"
  out=$(drain_out "$home")
  if printf '%s' "$out" | grep -F 'OPEN DECISIONS' >/dev/null; then
    fail "the answered remote-apprentice decision still lists as open: $out"
  fi
  pass "fm-send --resolve-key: a remote-apprentice answer closes the same local ledger, transport-only difference"
}

# The reported failure: a remote apprentice reply line prepends a
# "[corr=<hex>]" correlation tag ahead of "[key=...]"
# (needs-decision [corr=d448ea86afa4bf67] [key=x]: ...). The verb parser used
# to strip only a leading "[key=...]" token, so the corr tag stayed glued onto
# the returned verb and the fold never recognized the line as a decision at
# all - "--resolve-key x" refused with "no open decision with that key" even
# though the key was right there on the line. This drives the real fm-send
# over that exact line shape and asserts the answer now succeeds and closes it.
test_remote_reply_corr_tag_does_not_block_resolve_key() {
  local dir fb log home ssh_log rc out
  dir="$TMP_ROOT/remote-corr-tag"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"; ssh_log="$dir/ssh.log"; : > "$ssh_log"
  home=$(setup_remote_home remote-corr-tag)
  printf 'needs-decision [corr=d448ea86afa4bf67] [key=loan-installment-cadence-amount]: pick the cadence\n' \
    > "$home/state/rsm.status"

  out=$(drain_out "$home")
  printf '%s' "$out" | grep -F '[key=loan-installment-cadence-amount]' >/dev/null \
    || fail "precondition: the corr-tagged remote decision should list as open under its stated key: $out"

  : > "$log"
  env PATH="$fb:$PATH" \
    FM_ROOT_OVERRIDE="$ROOT" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    FM_SSH_BIN="$fb/fake-ssh" FM_SSH_LOG="$ssh_log" FM_FAKE_SSH_RC=0 \
    "$SEND" rsm --resolve-key loan-installment-cadence-amount "monthly" >/dev/null 2>&1; rc=$?
  expect_code 0 "$rc" "answering a corr-tagged remote decision should succeed, not refuse as unknown"
  sed -E 's/ \[at=[0-9]+\]//' "$home/state/rsm.status" | grep -qF 'resolved [key=loan-installment-cadence-amount]: answered: monthly' \
    || fail "the closing resolved line is missing:"$'\n'"$(cat "$home/state/rsm.status")"

  out=$(drain_out "$home")
  if printf '%s' "$out" | grep -F 'OPEN DECISIONS' >/dev/null; then
    fail "the answered corr-tagged remote decision still lists as open: $out"
  fi
  pass "fm-send --resolve-key: a remote reply's leading [corr=...] tag no longer blocks closing its stated key"
}

test_remote_transport_failure_does_not_close() {
  local dir fb log home ssh_log rc out
  dir="$TMP_ROOT/remote-fail"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"; ssh_log="$dir/ssh.log"; : > "$ssh_log"
  home=$(setup_remote_home remote-fail)
  printf 'blocked [key=quota]: remote host is out of runway\n' > "$home/state/rsm.status"

  : > "$log"
  env PATH="$fb:$PATH" \
    FM_ROOT_OVERRIDE="$ROOT" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    FM_SSH_BIN="$fb/fake-ssh" FM_SSH_LOG="$ssh_log" FM_FAKE_SSH_RC=1 \
    "$SEND" rsm --resolve-key quota "quota refreshed, resume" >/dev/null 2>&1; rc=$?
  [ "$rc" -ne 0 ] || fail "a failed remote transport should exit nonzero"
  if grep -F 'resolved' "$home/state/rsm.status" >/dev/null; then
    fail "a failed remote send still closed the decision: $(cat "$home/state/rsm.status")"
  fi
  out=$(drain_out "$home")
  printf '%s' "$out" | grep -F '[key=quota]' >/dev/null \
    || fail "the remote blocker vanished after a failed transport: $out"
  pass "fm-send --resolve-key: a failed remote transport never closes the decision"
}

test_flag_misuse_refuses() {
  local dir fb log home err rc
  dir="$TMP_ROOT/misuse"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"; err="$dir/send.err"
  home=$(setup_home misuse)
  fm_write_meta "$home/state/t7.meta" "window=sess:fm-t7" "kind=ship"
  printf 'needs-decision [key=k]: choose\n' > "$home/state/t7.status"

  # --resolve-key with --key (both orders) is refused: an answer is text.
  : > "$log"
  env PATH="$fb:$PATH" FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    "$SEND" t7 --resolve-key k --key Enter >/dev/null 2>"$err"; rc=$?
  [ "$rc" -ne 0 ] || fail "--resolve-key before --key should refuse"
  assert_contains "$(cat "$err")" "cannot accompany --key" "the --key refusal should be explicit"
  : > "$log"
  env PATH="$fb:$PATH" FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    "$SEND" t7 --key Enter --resolve-key k >/dev/null 2>"$err"; rc=$?
  [ "$rc" -ne 0 ] || fail "--resolve-key after --key should refuse instead of being silently dropped"
  assert_contains "$(cat "$err")" "cannot accompany --key" "the trailing --resolve-key refusal should be explicit"

  # An empty answer message is refused.
  env PATH="$fb:$PATH" FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    "$SEND" t7 --resolve-key k >/dev/null 2>"$err"; rc=$?
  [ "$rc" -ne 0 ] || fail "an empty answer message should refuse"
  assert_contains "$(cat "$err")" "nonempty answer message" "the empty-message refusal should be explicit"

  # An explicit backend target has no task ledger in this home.
  env PATH="$fb:$PATH" FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    "$SEND" sess:elsewhere --resolve-key k "answer" >/dev/null 2>"$err"; rc=$?
  [ "$rc" -ne 0 ] || fail "an explicit backend target should refuse --resolve-key"
  assert_contains "$(cat "$err")" "no decision ledger" "the explicit-target refusal should be explicit"

  # A malformed key is refused before anything else.
  env PATH="$fb:$PATH" FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    "$SEND" t7 --resolve-key 'bad key!' "answer" >/dev/null 2>"$err"; rc=$?
  [ "$rc" -ne 0 ] || fail "a malformed key should refuse"
  assert_contains "$(cat "$err")" "not a valid decision key" "the malformed-key refusal should be explicit"

  [ ! -s "$log" ] || fail "a refused misuse still typed text: $(cat "$log")"
  if grep -F 'resolved' "$home/state/t7.status" >/dev/null; then
    fail "a refused misuse still closed something: $(cat "$home/state/t7.status")"
  fi
  pass "fm-send --resolve-key: --key, empty message, explicit targets, and malformed keys refuse loudly"
}

# The reported silent no-op: fm-send --resolve-key on a reserved pending-reply-*
# key used to write "answered: ..." and exit 0 while the classify fold left the
# decision open. The operator path must actually close it, using the owning
# library's vocabulary, without weakening the guard against an unrelated writer.
test_reserved_pending_reply_key_closes_through_resolve_key() {
  local dir fb log home rc out key corr
  dir="$TMP_ROOT/reserved-close"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"
  home=$(setup_home reserved-close)
  corr=abcdef0123456789
  key="pending-reply-$corr"
  fm_write_meta "$home/state/mate.meta" "window=sess:fm-mate" "kind=ship"
  printf 'blocked [key=%s]: pending-reply-missed: task=mate pending-reply-id=%s request=ship it\n' \
    "$key" "$corr" > "$home/state/mate.status"

  out=$(drain_out "$home")
  printf '%s' "$out" | grep -F "[key=$key]" >/dev/null \
    || fail "precondition: the reserved pending-reply decision should list as open: $out"

  run_send "$fb" "$home" "$log" mate --resolve-key "$key" "ack, false escalation"; rc=$?
  expect_code 0 "$rc" "closing a reserved pending-reply key via --resolve-key should succeed"
  grep -F "pending-reply-resolved: task=mate pending-reply-id=$corr via=operator-resolve-key" \
    "$home/state/mate.status" >/dev/null \
    || fail "the operator close did not write the owning library's close note:"$'\n'"$(cat "$home/state/mate.status")"
  if grep -E "resolved \[key=$key\]( \[at=[0-9]+\])?: answered:" "$home/state/mate.status" >/dev/null; then
    fail "the operator close still wrote a bare answered: note that the fold ignores:"$'\n'"$(cat "$home/state/mate.status")"
  fi

  out=$(drain_out "$home")
  if printf '%s' "$out" | grep -F 'OPEN DECISIONS' >/dev/null; then
    fail "the reserved pending-reply decision still lists as open after --resolve-key: $out"
  fi
  pass "fm-send --resolve-key: a reserved pending-reply key actually closes through the operator path"
}

# seed_routed_request <home> <task> <escalate:0|1>: one delivered, reply-bearing
# routed request to <task> in the real pending-reply library, optionally driven
# to its keyed escalation through the library's own recovery-failure path.
# Echoes the correlation id.
seed_routed_request() {
  FM_HOME="$1" FM_PENDING_REPLY_NOW=1000 bash -c '
    set -e
    . "$0/bin/fm-pending-reply-lib.sh"
    state="$1/state"
    corr=$(fm_pending_reply_create "$1" "$state" "$2" "please re-read your AGENTS.md")
    fm_pending_reply_mark_delivered "$state" "$corr" 900
    if [ "$3" = 1 ]; then
      rec=$(fm_pending_reply_path "$state" "$corr")
      fm_pending_reply_set "$rec" recovery_delivery_outcome failed
      fm_pending_reply_set "$rec" phase recovery_failed
      fm_pending_reply_maybe_escalate "$state" "$corr"
    fi
    printf "%s\n" "$corr"
  ' "$ROOT" "$1" "$2" "$3"
}

record_field() {  # <home> <corr> <key>
  sed -n "s/^$3=//p" "$1/state/pending-replies/$2" | tail -1
}

record_count() {  # <home>
  find "$1/state/pending-replies" -maxdepth 1 -type f ! -name '.*' | wc -l | tr -d ' '
}

# The documented operator close of an escalated routed request settles that
# request instead of leaving it unresolved, and delivers the answer without
# minting a new reply expectation (so retirement is no longer blocked by it).
test_resolve_key_settles_the_escalated_routed_request() {
  local dir fb log home rc out corr key
  dir="$TMP_ROOT/settle-escalated"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"
  home=$(setup_home settle-escalated)
  fm_write_meta "$home/state/mate.meta" "window=sess:fm-mate" "kind=apprentice" "harness=claude"
  corr=$(seed_routed_request "$home" mate 1) || fail "could not seed an escalated routed request"
  key="pending-reply-$corr"
  [ "$(record_field "$home" "$corr" phase)" = escalated ] \
    || fail "precondition: the seeded request should be escalated"
  out=$(drain_out "$home")
  printf '%s' "$out" | grep -F "[key=$key]" >/dev/null \
    || fail "precondition: the escalation should list as an open decision: $out"

  run_send "$fb" "$home" "$log" mate --resolve-key "$key" "withdrawn: the apprentice cannot run"; rc=$?
  expect_code 0 "$rc" "closing an escalated routed request should succeed"
  [ "$(record_field "$home" "$corr" phase)" = resolved ] \
    || fail "the operator close left the routed request unresolved: $(cat "$home/state/pending-replies/$corr")"
  [ "$(record_field "$home" "$corr" resolved_via)" = operator-resolve-key ] \
    || fail "the settled request does not record the operator close"
  [ "$(record_field "$home" "$corr" settled_by)" = pondorb-main ] \
    || fail "the settled request does not say who closed it"
  [ "$(record_count "$home")" = 1 ] \
    || fail "the close minted a new reply expectation: $(ls "$home/state/pending-replies")"
  assert_grep 'withdrawn: the apprentice cannot run' "$home/state/mate.inbox/001.msg" \
    "the answer should still reach the apprentice"
  assert_no_grep 'corr=' "$home/state/mate.inbox/001.msg" \
    "the answer must not ask the apprentice for a correlated reply"
  if FM_HOME="$home" bash -c '. "$0/bin/fm-pending-reply-lib.sh"; fm_pending_reply_task_has_open "$1/state" mate' "$ROOT" "$home"; then
    fail "an unresolved routed request remains for the apprentice after the close"
  fi
  out=$(drain_out "$home")
  if printf '%s' "$out" | grep -F 'OPEN DECISIONS' >/dev/null; then
    fail "the escalation still lists as open after the close: $out"
  fi
  pass "fm-send --resolve-key: closing an escalated routed request settles it and mints no new one"
}

# One send that settles two routed requests carries one delivery token naming
# both in sorted order, whichever order the keys were given in.
test_settling_two_requests_gives_one_token_in_either_order() {
  local dir fb log home other a b want got_ab got_ba rc
  dir="$TMP_ROOT/settle-two"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"
  home=$(setup_home settle-two)
  fm_write_meta "$home/state/mate.meta" "window=sess:fm-mate" "kind=apprentice" "harness=claude"
  a=$(seed_routed_request "$home" mate 1) || fail "could not seed the first request"
  b=$(seed_routed_request "$home" mate 1) || fail "could not seed the second request"
  other=$(setup_home settle-two-other); rmdir "$other/state"
  cp -R "$home/state" "$other/state"
  sed -i.bak -e "s#^parent_home=.*#parent_home=$other#" \
    -e "s#^parent_status=.*#parent_status=$other/state/mate.status#" "$other/state/pending-replies/"*
  rm -f "$other/state/pending-replies/"*.bak
  want=$(printf '%s\n%s\n' "$a" "$b" | LC_ALL=C sort | paste -sd- -)

  run_send "$fb" "$home" "$log" mate --resolve-key "pending-reply-$a" --resolve-key "pending-reply-$b" "both withdrawn"; rc=$?
  expect_code 0 "$rc" "settling two requests in one send should succeed"
  run_send "$fb" "$other" "$log" mate --resolve-key "pending-reply-$b" --resolve-key "pending-reply-$a" "both withdrawn"; rc=$?
  expect_code 0 "$rc" "settling the same two requests in the other order should succeed"
  got_ab=$(grep -Eo 'delivery=[^ ]+' "$home/state/mate.inbox/001.msg") || fail "the first settle carries no delivery token"
  got_ba=$(grep -Eo 'delivery=[^ ]+' "$other/state/mate.inbox/001.msg") || fail "the second settle carries no delivery token"
  [ "$got_ab" = "delivery=$want" ] || fail "the settle token should name both requests in sorted order: $got_ab, want delivery=$want"
  [ "$got_ab" = "$got_ba" ] || fail "the key order changed the settle token: $got_ab vs $got_ba"
  pass "fm-send --resolve-key: settling two requests gives one sorted token in either key order"
}

# still_open <home> <corr>: run the library's own resolve pass, then succeed
# only when the request still awaits its reply.
still_open() {
  FM_HOME="$1" bash -c '. "$0/bin/fm-pending-reply-lib.sh"; fm_pending_reply_try_resolve "$1/state" "$2"' \
    "$ROOT" "$1" "$2" || true
  [ "$(record_field "$1" "$2" phase)" != resolved ]
}

# Operator text on this home's own close lines is not a reply: naming another
# open request there leaves that request open, while a mate's own correlated
# line resolves it even when it quotes the close vocabulary.
test_operator_close_text_never_answers_another_request() {
  local dir fb log home rc a b c escalated
  dir="$TMP_ROOT/close-text"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"
  home=$(setup_home close-text)
  fm_write_meta "$home/state/mate.meta" "window=sess:fm-mate" "kind=apprentice" "harness=claude"
  a=$(seed_routed_request "$home" mate 0) || fail "could not seed the withdrawn request"
  b=$(seed_routed_request "$home" mate 0) || fail "could not seed the named request"
  c=$(seed_routed_request "$home" mate 0) || fail "could not seed the replied request"
  escalated=$(seed_routed_request "$home" mate 1) || fail "could not seed the escalated request"

  run_send "$fb" "$home" "$log" mate --withdraw-reply "$a" "superseded by corr=$b"; rc=$?
  expect_code 0 "$rc" "the withdrawal should succeed"
  assert_grep "superseded by corr=$b" "$home/state/mate.status" "the audit line should keep the operator's reason"
  still_open "$home" "$b" || fail "a withdrawal reason answered another open request"

  run_send "$fb" "$home" "$log" mate --resolve-key "pending-reply-$escalated" "covered by corr=$b"; rc=$?
  expect_code 0 "$rc" "closing the escalated request should succeed"
  still_open "$home" "$b" || fail "an escalation close answered another open request"

  printf 'needs-decision [key=api]: REST or RPC\n' >> "$home/state/mate.status"
  run_send "$fb" "$home" "$log" mate --resolve-key api "REST, as in corr=$b"; rc=$?
  expect_code 0 "$rc" "answering an ordinary decision should succeed"
  still_open "$home" "$b" || fail "an ordinary decision answer answered another open request"

  printf 'resolved [corr=%s]: saw your pending-reply-resolved: note, all clear\n' "$c" >> "$home/state/mate.status"
  ! still_open "$home" "$c" || fail "a genuine reply that mentions the close phrase was ignored"
  printf 'done: pending-reply-resolved: is documented now corr=%s\n' "$b" >> "$home/state/mate.status"
  ! still_open "$home" "$b" || fail "a genuine reply that opens with the close phrase was ignored"
  pass "fm-send: operator close text never answers another request, and a genuine reply still does"
}

test_resolve_key_refuses_an_explicit_resend_correlation() {
  local dir fb log home rc corr err before
  dir="$TMP_ROOT/resolve-resend"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"; err="$dir/err"; : > "$log"
  home=$(setup_home resolve-resend)
  fm_write_meta "$home/state/mate.meta" "window=sess:fm-mate" "kind=apprentice" "harness=claude"
  corr=$(seed_routed_request "$home" mate 1) || fail "could not seed an escalated routed request"
  before=$(cat "$home/state/mate.status")
  env PATH="$fb:$PATH" FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    FM_PENDING_REPLY_EXISTING_CORR="$corr" \
    "$SEND" mate --resolve-key "pending-reply-$corr" "again" >/dev/null 2>"$err"; rc=$?
  [ "$rc" -ne 0 ] || fail "closing a request while resending it should refuse"
  assert_contains "$(cat "$err")" "cannot accompany FM_PENDING_REPLY_EXISTING_CORR" \
    "the refusal should say why"
  [ ! -e "$home/state/mate.inbox" ] && [ ! -s "$log" ] || fail "the refused send delivered something"
  [ "$(record_field "$home" "$corr" phase)" = escalated ] || fail "the refused send changed the request"
  [ "$(cat "$home/state/mate.status")" = "$before" ] || fail "the refused send wrote to the status log"
  pass "fm-send --resolve-key: a pending-reply key refuses an explicit resend correlation"
}

# A message that also answers an ordinary key asks for a reply as it always
# did, whether or not its text names the request it settles.
test_mixed_resolve_keys_keep_the_ordinary_reply_expectation() {
  local dir fb log home rc corr new text
  for text in "use REST" "corr=CORR use REST"; do
    dir="$TMP_ROOT/resolve-mixed-$RANDOM"; mkdir -p "$dir"
    fb=$(make_stubs "$dir"); log="$dir/send.log"
    home=$(setup_home resolve-mixed)
    fm_write_meta "$home/state/mate.meta" "window=sess:fm-mate" "kind=apprentice" "harness=claude"
    corr=$(seed_routed_request "$home" mate 1) || fail "could not seed an escalated routed request"
    # An escalation of an undelivered request is the one a resend may reuse.
    sed -i.bak '/^delivered_epoch=/d' "$home/state/pending-replies/$corr"
    rm -f "$home/state/pending-replies/$corr.bak"
    printf 'needs-decision [key=api]: REST or RPC\n' >> "$home/state/mate.status"
    run_send "$fb" "$home" "$log" mate --resolve-key "pending-reply-$corr" --resolve-key api "${text/CORR/$corr}"; rc=$?
    expect_code 0 "$rc" "answering both keys should succeed"
    [ "$(record_field "$home" "$corr" resolved_via)" = operator-resolve-key ] \
      || fail "the named routed request was not settled"
    [ "$(record_count "$home")" = 2 ] || fail "the ordinary answer lost its reply expectation ($text)"
    new=$(find "$home/state/pending-replies" -maxdepth 1 -type f ! -name '.*' ! -name "$corr" -exec basename {} \;)
    [ "$(record_field "$home" "$new" phase)" = awaiting_report ] || fail "the new expectation is not open"
    assert_grep "corr=$new" "$home/state/mate.inbox/001.msg" "the answer should ask for a correlated reply"
  done
  pass "fm-send --resolve-key: a mixed answer settles the request and keeps the ordinary expectation"
}

# The resend printed for an unconfirmed remote answer must itself be accepted.
test_unconfirmed_remote_close_prints_a_usable_resend() {
  local dir fb log home ssh_log rc corr err keys cmd phase
  for keys in pending mixed; do
    dir="$TMP_ROOT/resolve-unconfirmed-$keys"; mkdir -p "$dir"
    fb=$(make_stubs "$dir"); log="$dir/send.log"; ssh_log="$dir/ssh.log"; err="$dir/err"
    : > "$ssh_log"; : > "$log"
    home=$(setup_remote_home "resolve-unconfirmed-$keys")
    corr=$(seed_routed_request "$home" rsm 1) || fail "could not seed a remote escalated request"
    printf 'needs-decision [key=api]: REST or RPC\n' >> "$home/state/rsm.status"
    set -- --resolve-key "pending-reply-$corr"
    [ "$keys" = pending ] || set -- "$@" --resolve-key api
    env PATH="$fb:$PATH" FM_ROOT_OVERRIDE="$ROOT" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
      FM_SSH_BIN="$fb/fake-ssh" FM_SSH_LOG="$ssh_log" FM_FAKE_SSH_RC=255 \
      "$SEND" rsm "$@" "use REST" >/dev/null 2>"$err"; rc=$?
    [ "$rc" -ne 0 ] || fail "an unconfirmed remote answer should fail ($keys)"
    cmd=$(grep '^FM_HOME=' "$err")
    [ -n "$cmd" ] || fail "no resend command was printed ($keys): $(cat "$err")"
    env PATH="$fb:$PATH" FM_ROOT_OVERRIDE="$ROOT" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
      FM_SSH_BIN="$fb/fake-ssh" FM_SSH_LOG="$ssh_log" FM_FAKE_SSH_RC=0 \
      bash -c "$cmd" >/dev/null 2>"$err.resend"; rc=$?
    expect_code 0 "$rc" "the printed resend should be accepted ($keys): $(cat "$err.resend")"
    phase=$(record_field "$home" "$corr" phase)
    if [ "$keys" = pending ]; then
      [ "$phase" = resolved ] || fail "the resend did not settle the routed request"
    else
      assert_contains "$(cat "$err")" "--withdraw-reply $corr" "the separate close should be printed"
      [ "$(record_count "$home")" = 2 ] || fail "the mixed resend minted another expectation"
    fi
  done
  pass "fm-send --resolve-key: the resend printed for an unconfirmed remote close is usable"
}

# Closes sent to a remote apprentice go through the host's real inbox writer,
# which drops a body it already holds: closing a second request with the same
# words must still arrive, while a retry of one close must not arrive twice.
test_remote_closes_with_equal_text_each_arrive_once() {
  local dir fb log home host route a b c d
  dir="$TMP_ROOT/remote-equal-text"; mkdir -p "$dir/account"
  fb=$(make_stubs "$dir"); log="$dir/send.log"; : > "$log"
  home=$(setup_remote_home remote-equal-text)
  host="$dir/host"; route="$host/state/parent-route"
  mkdir -p "$route" "$host/bin"
  printf 'rsm\n' > "$host/.fm-apprentice-home"
  printf '# Pondorb\n' > "$host/AGENTS.md"
  fm_write_meta "$route/rsm.meta" "window=fm-remote:w1:p1" "endpoint_task_id=rsm" \
    "worktree=$host" "project=$host" "harness=claude" "kind=apprentice" "backend=herdr" \
    "herdr_session=fm-remote" "herdr_workspace_id=w1" "herdr_tab_id=w1:t1" "herdr_pane_id=w1:p1"
  printf '#!/usr/bin/env bash\nexit 1\n' > "$fb/herdr"
  chmod +x "$fb/herdr"
  cat > "$fb/host-ssh" <<SH
#!/usr/bin/env bash
while [ "\$#" -gt 0 ]; do
  case "\$1" in -o) shift 2 ;; --) shift; break ;; *) exit 90 ;; esac
done
shift 2
rargs=()
while IFS= read -r -d '' a; do rargs+=("\$a"); done \
  < <(perl -MMIME::Base64=decode_base64 -e 'print decode_base64(\$ARGV[0])' "\$4")
env -u FM_STATE_OVERRIDE HOME='$dir/account' FM_HOME='$host' FM_ROOT_OVERRIDE='$ROOT' \
  "$ROOT/bin/\${rargs[0]}" "\${rargs[@]:1}" || exit \$?
[ ! -e '$dir/lose-reply' ] || exit 255
SH
  chmod +x "$fb/host-ssh"
  close_remote() {
    env PATH="$fb:$PATH" FM_ROOT_OVERRIDE="$ROOT" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
      FM_SSH_BIN="$fb/host-ssh" "$SEND" rsm "$@" "withdrawn, continue" >/dev/null 2>"$dir/err"
  }
  arrived() { find "$route/rsm.inbox" -name '*.msg' | wc -l | tr -d ' '; }
  a=$(seed_routed_request "$home" rsm 1) || fail "could not seed the first request"
  b=$(seed_routed_request "$home" rsm 1) || fail "could not seed the second request"
  c=$(seed_routed_request "$home" rsm 1) || fail "could not seed the third request"
  d=$(seed_routed_request "$home" rsm 1) || fail "could not seed the fourth request"

  close_remote --resolve-key "pending-reply-$a" || fail "the first close failed: $(cat "$dir/err")"
  [ "$(arrived)" = 1 ] || fail "the first close did not arrive"
  : > "$dir/lose-reply"
  ! close_remote --resolve-key "pending-reply-$b" || fail "a close with a lost reply should be unconfirmed"
  [ "$(arrived)" = 2 ] || fail "a second request closed with the same text never arrived"
  [ "$(record_field "$home" "$b" phase)" = escalated ] || fail "an unconfirmed close settled its request"
  rm -f "$dir/lose-reply"
  close_remote --resolve-key "pending-reply-$b" || fail "the retried close failed: $(cat "$dir/err")"
  [ "$(arrived)" = 2 ] || fail "a retry of the same close arrived twice"
  [ "$(record_field "$home" "$b" phase)" = resolved ] || fail "the retried close did not settle its request"

  : > "$dir/lose-reply"
  ! close_remote --resolve-key "pending-reply-$c" --resolve-key "pending-reply-$d" \
    || fail "a joint close with a lost reply should be unconfirmed"
  rm -f "$dir/lose-reply"
  [ "$(arrived)" = 3 ] || fail "the joint close did not arrive as its own message"
  close_remote --resolve-key "pending-reply-$d" --resolve-key "pending-reply-$c" \
    || fail "the reordered joint close failed: $(cat "$dir/err")"
  [ "$(arrived)" = 3 ] || fail "naming the same requests in another order arrived twice"
  [ "$(record_count "$home")" = 4 ] || fail "a close minted a reply expectation"
  ! grep -rqF 'corr=' "$route/rsm.inbox" || fail "a close asked for a correlated reply"
  pass "fm-send --resolve-key: remote closes with equal text each arrive exactly once"
}

# --withdraw-reply is the supported, explicit withdrawal of one delivered
# routed request: settled under its own lock with who and why, one audit line,
# nothing sent, idempotent, and scoped to the named apprentice's own request.
test_withdraw_reply_settles_one_named_request() {
  local dir fb log home rc err corr other line
  dir="$TMP_ROOT/withdraw"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"; err="$dir/err"
  home=$(setup_home withdraw)
  fm_write_meta "$home/state/mate.meta" "window=sess:fm-mate" "kind=apprentice" "harness=claude"
  fm_write_meta "$home/state/t1.meta" "window=sess:fm-t1" "kind=apprentice" "harness=claude"
  fm_write_meta "$home/state/t2.meta" "window=sess:fm-t2" "kind=ship"
  corr=$(seed_routed_request "$home" mate 0) || fail "could not seed a routed request"
  other=$(seed_routed_request "$home" t1 0) || fail "could not seed a second routed request"

  env PATH="$fb:$PATH" FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    "$SEND" mate --withdraw-reply "$corr" >/dev/null 2>"$err"; rc=$?
  [ "$rc" -ne 0 ] || fail "a withdrawal without a reason should refuse"
  assert_contains "$(cat "$err")" "requires a reason" "the missing-reason refusal should be explicit"
  env PATH="$fb:$PATH" FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    "$SEND" mate --withdraw-reply "$other" "not yours" >/dev/null 2>"$err"; rc=$?
  [ "$rc" -ne 0 ] || fail "withdrawing another apprentice's request should refuse"
  assert_contains "$(cat "$err")" "has no routed request with correlation $other" \
    "the wrong-owner refusal should name the correlation"
  env PATH="$fb:$PATH" FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    "$SEND" t2 --withdraw-reply "$corr" "not an apprentice" >/dev/null 2>"$err"; rc=$?
  [ "$rc" -ne 0 ] || fail "a withdrawal aimed at a non-apprentice should refuse"
  env PATH="$fb:$PATH" FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    "$SEND" mate --withdraw-reply "$corr" --resolve-key "pending-reply-$corr" "both" >/dev/null 2>"$err"; rc=$?
  [ "$rc" -ne 0 ] || fail "a withdrawal combined with --resolve-key should refuse"
  [ "$(record_field "$home" "$corr" phase)" = awaiting_report ] \
    || fail "a refused withdrawal changed the request"
  [ "$(record_field "$home" "$other" phase)" = awaiting_report ] \
    || fail "a refused withdrawal changed another apprentice's request"
  [ ! -e "$home/state/mate.status" ] || fail "a refused withdrawal wrote an audit line"

  env PATH="$fb:$PATH" FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    "$SEND" mate --withdraw-reply "$corr" "retiring the apprentice; it cannot run" >/dev/null 2>"$err"; rc=$?
  expect_code 0 "$rc" "withdrawing a delivered request should succeed: $(cat "$err")"
  [ "$(record_field "$home" "$corr" phase)" = resolved ] || fail "the withdrawal left the request unresolved"
  [ "$(record_field "$home" "$corr" resolved_via)" = operator-withdraw ] \
    || fail "the withdrawn request does not record how it was settled"
  [ "$(record_field "$home" "$corr" settled_by)" = pondorb-main ] \
    || fail "the withdrawn request does not record who withdrew it"
  [ "$(record_field "$home" "$corr" settled_reason)" = "retiring the apprentice; it cannot run" ] \
    || fail "the withdrawn request does not record why"
  [ "$(record_field "$home" "$other" phase)" = awaiting_report ] \
    || fail "the withdrawal settled a request it did not name"
  line=$(grep -F "pending-reply-id=$corr via=operator-withdraw by=pondorb-main reason=retiring the apprentice" \
    "$home/state/mate.status" || true)
  [ -n "$line" ] || fail "the withdrawal left no audit line: $(cat "$home/state/mate.status" 2>/dev/null)"
  [ ! -e "$home/state/mate.inbox" ] || fail "a withdrawal must send nothing to the apprentice"
  [ ! -s "$log" ] || fail "a withdrawal typed text: $(cat "$log")"

  env PATH="$fb:$PATH" FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    "$SEND" mate --withdraw-reply "$corr" "again" >/dev/null 2>"$err"; rc=$?
  expect_code 0 "$rc" "withdrawing an already resolved request is reported, not an error"
  assert_contains "$(cat "$err")" "already resolved" "the repeat should say nothing was withdrawn"
  [ "$(grep -c 'via=operator-withdraw' "$home/state/mate.status")" = 1 ] \
    || fail "a repeat withdrawal wrote a second audit line"
  pass "fm-send --withdraw-reply: one named request is withdrawn explicitly, audited, and nothing is sent"
}

# Withdrawing an escalated request also closes its open escalation decision,
# and a remote apprentice's request is withdrawn in this home with no transport.
test_withdraw_reply_closes_escalation_and_covers_remote() {
  local dir fb log home rhome ssh_log rc out corr rcorr
  dir="$TMP_ROOT/withdraw-escalated"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"; ssh_log="$dir/ssh.log"; : > "$ssh_log"
  home=$(setup_home withdraw-escalated)
  fm_write_meta "$home/state/mate.meta" "window=sess:fm-mate" "kind=apprentice" "harness=claude"
  corr=$(seed_routed_request "$home" mate 1) || fail "could not seed an escalated routed request"
  run_send "$fb" "$home" "$log" mate --withdraw-reply "$corr" "the apprentice cannot run"; rc=$?
  expect_code 0 "$rc" "withdrawing an escalated request should succeed"
  [ "$(record_field "$home" "$corr" phase)" = resolved ] || fail "the escalated request was not withdrawn"
  [ -n "$(record_field "$home" "$corr" escalation_closed_epoch)" ] \
    || fail "the withdrawn request does not record its escalation closed"
  out=$(drain_out "$home")
  if printf '%s' "$out" | grep -F 'OPEN DECISIONS' >/dev/null; then
    fail "the escalation still lists as open after the withdrawal: $out"
  fi

  rhome=$(setup_remote_home withdraw-remote)
  rcorr=$(seed_routed_request "$rhome" rsm 0) || fail "could not seed a remote routed request"
  env PATH="$fb:$PATH" FM_ROOT_OVERRIDE="$ROOT" FM_HOME="$rhome" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    FM_SSH_BIN="$fb/fake-ssh" FM_SSH_LOG="$ssh_log" \
    "$SEND" rsm --withdraw-reply "$rcorr" "remote mate retired" >/dev/null 2>&1; rc=$?
  expect_code 0 "$rc" "withdrawing a remote apprentice's request should succeed"
  [ "$(record_field "$rhome" "$rcorr" phase)" = resolved ] || fail "the remote request was not withdrawn"
  [ ! -s "$ssh_log" ] || fail "a remote withdrawal used the transport: $(cat "$ssh_log")"
  pass "fm-send --withdraw-reply: closes an open escalation, and works for a remote apprentice"
}

# --no-reply drops only the reply expectation of a message to a local
# apprentice: the record stays on the watcher's re-ring and escalation ladder.
test_no_reply_keeps_the_ordinary_delivery_guarantee() {
  local dir fb log home rc rec action id=0123456789abcdef other=1123456789abcdef
  dir="$TMP_ROOT/no-reply"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"
  home=$(setup_home no-reply)
  fm_write_meta "$home/state/mate.meta" "window=sess:fm-mate" "kind=apprentice" "harness=claude"
  rec="$home/state/mate.inbox/001.msg"
  due() {
    FM_STATE_OVERRIDE="$home/state" FM_TASK_INBOX_GRACE_SECS=60 FM_TASK_INBOX_RING_MAX=1 bash -c '
      . "$1/bin/fm-task-inbox-lib.sh"
      [ "$4" != rung ] || fm_task_inbox_record_ring "$2" mate "$3" || exit 1
      fm_task_inbox_due_action "$2" mate' _ "$ROOT" "$home/state" "$rec" "${1:-}"
  }

  FM_FAKE_TMUX_SEND_FAIL=1 run_send "$fb" "$home" "$log" mate --no-reply "$id" "re-read your notes"; rc=$?
  expect_code 0 "$rc" "a --no-reply message whose ring fails is still recorded"
  assert_grep "delivery=$id re-read your notes" "$rec" "the record should carry its delivery id"
  assert_no_grep 'corr=' "$rec" "a --no-reply message must not ask for a correlated reply"
  [ -z "$(find "$home/state/pending-replies" -type f 2>/dev/null)" ] \
    || fail "a --no-reply message left a reply expectation"
  FM_HOME="$home" bash -c '. "$0/bin/fm-pending-reply-lib.sh"; ! fm_pending_reply_task_has_open "$1/state" mate' \
    "$ROOT" "$home" || fail "a --no-reply message would block retirement"

  touch -t 202001010000 "$rec"
  action=$(due)
  [ "$action" = "ring $rec" ] || fail "an unread --no-reply message is not due for a re-ring: $action"
  action=$(due rung)
  [ "$action" = "escalate $rec 1" ] || fail "an unread --no-reply message never escalates: $action"

  run_send "$fb" "$home" "$log" mate --no-reply "$id" "re-read your notes" || fail "the repeated send failed"
  [ "$(find "$home/state/mate.inbox" -name '*.msg' | wc -l)" -eq 1 ] \
    || fail "the same delivery id created a second record"
  run_send "$fb" "$home" "$log" mate --no-reply "$other" "re-read your notes" || fail "a new delivery id failed"
  [ "$(find "$home/state/mate.inbox" -name '*.msg' | wc -l)" -eq 2 ] \
    || fail "a new delivery id did not create its own record"
  pass "fm-send --no-reply: re-rung and escalated while unread, idempotent, and no reply is owed"
}

test_no_reply_misuse_refuses_with_nothing_sent() {
  local dir fb log home ssh_log err rc want id=0123456789abcdef
  dir="$TMP_ROOT/no-reply-misuse"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"; ssh_log="$dir/ssh.log"; err="$dir/err"
  : > "$log"; : > "$ssh_log"
  home=$(setup_remote_home no-reply-misuse)
  fm_write_meta "$home/state/mate.meta" "window=sess:fm-mate" "kind=apprentice" "harness=claude"
  fm_write_meta "$home/state/t1.meta" "window=sess:fm-t1" "kind=ship"
  refuses() {
    want=$1; shift
    env PATH="$fb:$PATH" FM_ROOT_OVERRIDE="$ROOT" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
      FM_SSH_BIN="$fb/fake-ssh" FM_SSH_LOG="$ssh_log" "$SEND" "$@" >/dev/null 2>"$err"; rc=$?
    [ "$rc" -ne 0 ] || fail "fm-send $* should refuse"
    assert_contains "$(cat "$err")" "$want" "fm-send $* refused for another reason"
  }
  refuses "requires a local apprentice" rsm --no-reply "$id" "note"
  refuses "requires a recorded apprentice" t1 --no-reply "$id" "note"
  refuses "requires a delivery id" mate --no-reply "" "note"
  refuses "requires a delivery id" mate --no-reply
  refuses "16 lowercase hex" mate --no-reply short "note"
  refuses "duplicate --no-reply" mate --no-reply "$id" --no-reply "$id" "note"
  refuses "cannot accompany --resolve-key" mate --no-reply "$id" --resolve-key k "note"
  refuses "cannot accompany --resolve-key or --fire-and-forget" mate --no-reply "$id" --fire-and-forget "$id" "note"
  refuses "cannot accompany --key" mate --no-reply "$id" --key Enter
  refuses "nothing was withdrawn" mate --no-reply "$id" --withdraw-reply "$id" "reason"
  [ ! -s "$ssh_log" ] || fail "a refused --no-reply used the remote transport: $(cat "$ssh_log")"
  [ ! -s "$log" ] || fail "a refused --no-reply typed text: $(cat "$log")"
  [ -z "$(find "$home/state" -name '*.msg')" ] || fail "a refused --no-reply wrote a record"
  [ -z "$(find "$home/state/pending-replies" -type f 2>/dev/null)" ] \
    || fail "a refused --no-reply left a reply expectation"
  pass "fm-send --no-reply: a remote target and wrong combinations refuse with nothing sent"
}

test_unrelated_writer_cannot_close_or_hijack_reserved_key() {
  local dir fb log home rc out key corr
  dir="$TMP_ROOT/reserved-guard"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"
  home=$(setup_home reserved-guard)
  corr=abcdef0123456789
  key="pending-reply-$corr"
  fm_write_meta "$home/state/mate.meta" "window=sess:fm-mate" "kind=ship"
  {
    printf 'blocked [key=%s]: pending-reply-missed: task=mate pending-reply-id=%s request=ship it\n' \
      "$key" "$corr"
    printf 'blocked [key=%s]: shipping is blocked on infra\n' "$key"
    printf 'resolved [key=%s]: answered: operator thought this would close it\n' "$key"
    printf 'resolved [key=%s]: all good now\n' "$key"
  } > "$home/state/mate.status"

  out=$(drain_out "$home")
  printf '%s' "$out" | grep -F "pending-reply-id=$corr" >/dev/null \
    || fail "an unrelated answered: resolution cleared a reserved decision: $out"
  if printf '%s' "$out" | grep -F 'shipping is blocked on infra' >/dev/null; then
    fail "an unrelated writer took over a reserved decision key: $out"
  fi

  run_send "$fb" "$home" "$log" mate --resolve-key "$key" "dismiss the missed-reply hold"; rc=$?
  expect_code 0 "$rc" "the operator close should still succeed after foreign no-op lines"
  out=$(drain_out "$home")
  if printf '%s' "$out" | grep -F 'OPEN DECISIONS' >/dev/null; then
    fail "the reserved key stayed open after the operator close: $out"
  fi
  pass "fm-send --resolve-key: an unrelated writer cannot close or hijack a reserved key, and the operator close still can"
}

test_unclosable_reserved_key_refuses_before_send() {
  local dir fb log home err rc out
  dir="$TMP_ROOT/reserved-refuse"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"; err="$dir/send.err"
  home=$(setup_home reserved-refuse)
  fm_write_meta "$home/state/t1.meta" "window=sess:fm-t1" "kind=ship"
  printf 'blocked [key=secret-abc]: secret-held: keep this\n' > "$home/state/t1.status"

  : > "$log"
  env PATH="$fb:$PATH" \
    FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    FM_CLASSIFY_RESERVED_KEY_PREFIXES='pending-reply- secret-' \
    "$SEND" t1 --resolve-key secret-abc "this must not silently no-op" >/dev/null 2>"$err"; rc=$?
  [ "$rc" -ne 0 ] || fail "a reserved key this send cannot close should refuse"
  assert_contains "$(cat "$err")" "--resolve-key 'secret-abc'" "the refusal should name the reserved key"
  assert_contains "$(cat "$err")" "cannot take effect" "the refusal should say the close cannot take effect"
  assert_contains "$(cat "$err")" "nothing was sent" "the refusal should state nothing was sent"
  [ ! -s "$log" ] || fail "a refused reserved-key close still typed text: $(cat "$log")"
  [ ! -d "$home/state/t1.inbox" ] || fail "a refused reserved-key close still enqueued an inbox record"
  if grep -F 'resolved' "$home/state/t1.status" >/dev/null; then
    fail "a refused reserved-key close still wrote a resolved line: $(cat "$home/state/t1.status")"
  fi
  out=$(drain_out "$home")
  printf '%s' "$out" | grep -F '[key=secret-abc]' >/dev/null \
    || fail "the reserved decision disappeared after a refused close: $out"
  pass "fm-send --resolve-key: a reserved key this send cannot close refuses loudly before anything is sent"
}

test_long_decision_key_refuses_before_send() {
  local dir fb log home err key rc out
  dir="$TMP_ROOT/long-key"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"; err="$dir/send.err"
  home=$(setup_home long-key)
  key=$(printf 'k%.0s' {1..230})
  fm_write_meta "$home/state/t1.meta" "window=sess:fm-t1" "kind=ship"
  printf 'needs-decision [key=%s]: choose safely\n' "$key" > "$home/state/t1.status"

  : > "$log"
  env PATH="$fb:$PATH" \
    FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    "$SEND" t1 --resolve-key "$key" "answer the long-key decision" >/dev/null 2>"$err"; rc=$?
  [ "$rc" -ne 0 ] || fail "a key whose close prefix cannot fit should refuse before sending"
  assert_contains "$(cat "$err")" "decision key of length 230" "the refusal should report the key-length cause"
  assert_contains "$(cat "$err")" "220-character status-line cap" "the refusal should report the truncation limit"
  assert_contains "$(cat "$err")" "nothing was sent" "the refusal should state nothing was sent"
  [ ! -s "$log" ] || fail "a refused long-key close still typed text: $(cat "$log")"
  [ ! -d "$home/state/t1.inbox" ] || fail "a refused long-key close still enqueued an inbox record"
  if grep -F 'resolved' "$home/state/t1.status" >/dev/null; then
    fail "a refused long-key close still wrote a malformed resolution: $(cat "$home/state/t1.status")"
  fi
  out=$(drain_out "$home")
  printf '%s' "$out" | grep -F 'OPEN DECISIONS' >/dev/null \
    || fail "the long-key decision disappeared after a refused close: $out"
  pass "fm-send --resolve-key: an overlong decision key refuses before sending"
}

# The cap bounds the line that is actually APPENDED. The self-announced append
# stamps each close with its emission time, so a cap measured before the stamp
# lets the stored line overrun it and every 220-capped rendering downstream
# silently loses that much real note text.
test_stamped_close_line_stays_within_the_status_line_cap() {
  local dir fb log home rc answer line
  dir="$TMP_ROOT/cap-with-stamp"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"
  home=$(setup_home cap-with-stamp)
  fm_write_meta "$home/state/t1.meta" "window=sess:fm-t1" "kind=ship"
  printf 'needs-decision [key=api-shape]: REST or gRPC\n' > "$home/state/t1.status"
  answer=$(printf 'x%.0s' {1..400})

  run_send "$fb" "$home" "$log" t1 --resolve-key api-shape "$answer"; rc=$?
  expect_code 0 "$rc" "answering with an over-long note should succeed, not refuse"
  line=$(grep -F 'resolved [key=api-shape]' "$home/state/t1.status") \
    || fail "the closing resolved line is missing:"$'\n'"$(cat "$home/state/t1.status")"
  case "$line" in
    *' [at='*']: '*) : ;;
    *) fail "the appended close carries no emission stamp: $line" ;;
  esac
  [ "${#line}" -le 220 ] \
    || fail "the appended close is ${#line} characters, past the 220-character cap: $line"
  pass "fm-send --resolve-key: a stamped close line stays inside the status-line cap"
}

test_failed_close_recovery_command_is_shell_safe() {
  local dir fb log home err marker answer rc diagnostic manual out
  dir="$TMP_ROOT/manual-close"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"; err="$dir/send.err"
  home=$(setup_home "manual close")
  marker="$dir/injected"
  answer="ok'; touch $marker; echo '"
  fm_write_meta "$home/state/t1.meta" "window=sess:fm-t1" "kind=ship"
  printf 'needs-decision [key=quote-safety]: choose safely\n' > "$home/state/t1.status"
  chmod 0400 "$home/state/t1.status"

  env PATH="$fb:$PATH" \
    FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    "$SEND" t1 --resolve-key quote-safety "$answer" >/dev/null 2>"$err"; rc=$?
  chmod 0600 "$home/state/t1.status"
  [ "$rc" -ne 0 ] || fail "a delivered answer with a failed close append should fail loudly"
  diagnostic=$(cat "$err")
  assert_contains "$diagnostic" "Close it manually with:" "the close failure should provide recovery guidance"
  manual=${diagnostic#*Close it manually with: }
  manual=${manual% - do not resend the answer.}
  bash -c "$manual" || fail "the generated manual close command should execute successfully"
  [ ! -e "$marker" ] || fail "the generated manual close command executed answer text as shell code"
  out=$(drain_out "$home")
  if printf '%s' "$out" | grep -F 'OPEN DECISIONS' >/dev/null; then
    fail "the generated manual close command did not close the decision: $out"
  fi
  pass "fm-send --resolve-key: failed-close recovery commands safely quote operator text and paths"
}

test_remote_reserved_pending_reply_key_closes_locally() {
  local dir fb log home ssh_log rc out key corr
  dir="$TMP_ROOT/remote-reserved"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"; ssh_log="$dir/ssh.log"; : > "$ssh_log"
  home=$(setup_remote_home remote-reserved)
  corr=d448ea86afa4bf67
  key="pending-reply-$corr"
  printf 'blocked [key=%s]: pending-reply-missed: task=rsm pending-reply-id=%s request=ship it\n' \
    "$key" "$corr" > "$home/state/rsm.status"

  : > "$log"
  env PATH="$fb:$PATH" \
    FM_ROOT_OVERRIDE="$ROOT" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    FM_SSH_BIN="$fb/fake-ssh" FM_SSH_LOG="$ssh_log" FM_FAKE_SSH_RC=0 \
    "$SEND" rsm --resolve-key "$key" "ack the missed-reply hold" >/dev/null 2>&1; rc=$?
  expect_code 0 "$rc" "a remote reserved-key --resolve-key should succeed"
  grep -F "pending-reply-resolved: task=rsm pending-reply-id=$corr via=operator-resolve-key" \
    "$home/state/rsm.status" >/dev/null \
    || fail "the remote operator close did not write the owning library's close note: $(cat "$home/state/rsm.status")"
  out=$(drain_out "$home")
  if printf '%s' "$out" | grep -F 'OPEN DECISIONS' >/dev/null; then
    fail "the remote reserved pending-reply decision still lists as open: $out"
  fi
  pass "fm-send --resolve-key: a remote apprentice reserved-key close is the same local ledger append"
}

# The decision-answer partition (bin/fm-send.sh header "Answering a decision"):
# a --resolve-key naming an open needs-decision or a wizard-held task is a
# decision answer, main-owned while attended and refused for the supervision
# branch before anything is sent; a blocked: key is ordinary steering for
# either actor; and while the away-posture record exists the same branch
# answer is sent and closes the key, because main is parked. Main itself never
# meets the partition.
test_decision_answer_partition_relocates_under_the_record() {
  local dir fb log home rc out
  dir="$TMP_ROOT/partition"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"
  home=$(setup_home partition)
  fm_write_meta "$home/state/t1.meta" "window=sess:fm-t1" "kind=ship"
  printf 'needs-decision [key=api-shape]: pick REST or RPC\n' > "$home/state/t1.status"
  printf 'blocked [key=token]: pondorb can refresh the token\n' >> "$home/state/t1.status"

  # Attended branch: the decision is refused at the partition, nothing sent.
  : > "$log"
  out=$(env PATH="$fb:$PATH" FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    FM_SUPERVISION_ACTOR=branch "$SEND" t1 --resolve-key api-shape "go with REST" 2>&1); rc=$?
  expect_code 6 "$rc" "an attended branch answering a decision must be refused at the partition"
  assert_contains "$out" "decision answer (fm-send --resolve-key) refused" "the partition refusal lost its action label"
  [ ! -e "$home/state/t1.inbox" ] || fail "a refused decision answer still reached the worker's inbox"
  [ ! -s "$log" ] || fail "a refused decision answer still rang the doorbell"
  out=$(drain_out "$home")
  printf '%s' "$out" | grep -F '[key=api-shape]' >/dev/null \
    || fail "the refused answer closed the decision anyway: $out"

  # Attended branch: a blocked: key is steering, sent and closed under the
  # ordinary lease guard alone.
  FM_SUPERVISION_ACTOR=branch run_send "$fb" "$home" "$log" t1 --resolve-key token "refreshed the token; resume"; rc=$?
  expect_code 0 "$rc" "an attended branch resolving a blocker is ordinary steering"
  sed -E 's/ \[at=[0-9]+\]//' "$home/state/t1.status" | grep -qF 'resolved [key=token]: answered: refreshed the token; resume' \
    || fail "the branch's blocker answer did not close the key:"$'\n'"$(cat "$home/state/t1.status")"
  grep -qF "refreshed the token; resume" "$home/state/t1.inbox/001.msg" \
    || fail "the branch's blocker answer did not reach the worker's inbox"

  # Under the record: the same decision answer is sent and closes the key.
  FM_HOME="$home" "$ROOT/bin/fm-afk-contract.sh" enter >/dev/null || fail "away entry failed"
  out=$(env PATH="$fb:$PATH" FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    FM_SUPERVISION_ACTOR=branch "$SEND" t1 --resolve-key api-shape "go with REST" 2>&1); rc=$?
  expect_code 0 "$rc" "under the away-posture record the branch's decision answer must be sent: $out"
  assert_contains "$out" "main is parked" "the relocation did not announce itself"
  sed -E 's/ \[at=[0-9]+\]//' "$home/state/t1.status" | grep -qF 'resolved [key=api-shape]: answered: go with REST' \
    || fail "the relocated answer did not close the decision:"$'\n'"$(cat "$home/state/t1.status")"
  grep -qF "go with REST" "$home/state/t1.inbox/002.msg" \
    || fail "the relocated answer did not reach the worker's inbox"
  out=$(drain_out "$home")
  if printf '%s' "$out" | grep -F '[key=api-shape]' >/dev/null; then
    fail "the relocated answer left the decision open: $out"
  fi

  # Main never meets the partition, attended or not.
  FM_HOME="$home" "$ROOT/bin/fm-afk-contract.sh" archive >/dev/null || fail "away archive failed"
  printf 'needs-decision [key=db]: postgres or sqlite\n' >> "$home/state/t1.status"
  run_send "$fb" "$home" "$log" t1 --resolve-key db "postgres"; rc=$?
  expect_code 0 "$rc" "main answering a decision attended is unaffected by the partition"
  sed -E 's/ \[at=[0-9]+\]//' "$home/state/t1.status" | grep -qF 'resolved [key=db]: answered: postgres' \
    || fail "main's attended decision answer did not close the key"
  pass "fm-send --resolve-key: a decision answer refuses the attended branch before sending, a blocked: key stays steering, and the away-posture record relocates the answer"
}

# The reported failure this pair exists for: a worker trailed its key AFTER the
# summary ("blocked: ... [key=no-mistakes-start]"), where the key grammar reads
# it as prose, so the line opened "default". The listing then suppressed
# "[key=default]" and printed the note verbatim, leaving the decoy token as the
# only key a reader could see - and the command the listing itself advises
# refused, discarding the steer with it. The invariant both halves restore: the
# key an OPEN DECISIONS entry SHOWS is the key that closes it.
test_listed_key_closes_a_trailing_token_blocker() {
  local dir fb log home rc out entry key
  dir="$TMP_ROOT/trailing-token"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"
  home=$(setup_home trailing-token)
  fm_write_meta "$home/state/t10.meta" "window=sess:fm-t10" "kind=ship"
  printf 'blocked: axi run hung without registering a branch run [key=no-mistakes-start]\n' \
    > "$home/state/t10.status"

  out=$(drain_out "$home")
  entry=$(printf '%s\n' "$out" | grep '^t10 ') \
    || fail "the blocked line produced no OPEN DECISIONS entry: $out"

  # Read the key exactly as an operator does: the first [key=...] on the entry.
  key=${entry#*[key=}
  key=${key%%]*}
  [ "$key" != "$entry" ] \
    || fail "the listed entry states no key at all, so the advised command cannot be composed: $entry"

  run_send "$fb" "$home" "$log" t10 --resolve-key "$key" "restart the run"; rc=$?
  expect_code 0 "$rc" \
    "the key the listing showed ('$key') must close the entry the listing showed it for"
  grep -qF "restart the run" "$home/state/t10.inbox/001.msg" \
    || fail "the answer never reached the worker's durable inbox record"
  sed -E 's/ \[at=[0-9]+\]//' "$home/state/t10.status" | grep -F "resolved [key=$key]: answered: restart the run" >/dev/null \
    || fail "the closing resolved line is missing:"$'\n'"$(cat "$home/state/t10.status")"

  out=$(drain_out "$home")
  if printf '%s' "$out" | grep -F 'OPEN DECISIONS' >/dev/null; then
    fail "the answered blocker still lists as open: $out"
  fi
  pass "fm-send --resolve-key: the key an OPEN DECISIONS entry shows closes that entry"
}

# The compound failure: the refusal must stay a refusal (delivering an answer
# this send cannot close would orphan the decision behind it), so the message
# must survive the refusal instead. Proven by running the resend command the
# refusal itself prints and asserting the original text arrives byte-intact -
# quotes, dollars and newline included.
test_unresolvable_key_refusal_preserves_the_message() {
  local dir fb log home err rc msg resend
  dir="$TMP_ROOT/preserved"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"; err="$dir/send.err"
  home=$(setup_home preserved)
  fm_write_meta "$home/state/t11.meta" "window=sess:fm-t11" "kind=ship"
  printf 'blocked: axi run hung [key=decoy-token]\nneeds-decision [key=alpha]: A or B\n' \
    > "$home/state/t11.status"
  msg="don't restart it; \$RUN is still live
second line"

  : > "$log"
  env PATH="$fb:$PATH" \
    FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    "$SEND" t11 --resolve-key decoy-token "$msg" >/dev/null 2>"$err"; rc=$?
  [ "$rc" -ne 0 ] || fail "a key that is only mentioned inside a note should refuse"
  [ ! -d "$home/state/t11.inbox" ] || fail "a refused answer still enqueued an inbox record"
  assert_contains "$(cat "$err")" "nothing was sent" "the refusal should state nothing was sent"
  assert_contains "$(cat "$err")" "open on t11:" \
    "the refusal should name the keys that ARE open, so the next attempt is right"

  assert_contains "$(cat "$err")" "t11 --resolve-key '<key>'" \
    "several open keys must require the operator to choose"

  # The message is preserved only if the printed resend command actually works.
  resend=$(grep -F 'deliver without closing anything' "$err" \
    | sed 's/[[:space:]]*#.*$//; s/^[[:space:]]*//') \
    || fail "the refusal printed no resend command: $(cat "$err")"
  env PATH="$fb:$PATH" \
    FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    bash -c "$resend" >/dev/null 2>&1 \
    || fail "the resend command the refusal printed does not run: $resend"
  grep -qF "don't restart it; \$RUN is still live" "$home/state/t11.inbox/001.msg" \
    || fail "the preserved message lost bytes on resend: $(cat "$home/state/t11.inbox/001.msg")"
  grep -qF 'second line' "$home/state/t11.inbox/001.msg" \
    || fail "the preserved message lost its second line: $(cat "$home/state/t11.inbox/001.msg")"
  if grep -F 'resolved' "$home/state/t11.status" >/dev/null; then
    fail "the plain resend closed a decision it was never asked to close: $(cat "$home/state/t11.status")"
  fi
  pass "fm-send --resolve-key: an unresolvable key refuses without swallowing the message"
}

# An empty status open set is not an empty task. fm-wizard-hold's `complete`
# transfers a decision to a durable wizard-held task and writes the
# "wizard-held [key=k]" line that the fold drops, so the status log folds to
# nothing while `--resolve-key k` still closes through the other ledger
# fm_send_hold_resolved_id reads. A mistype in that state must therefore not
# claim nothing is open on the task, and must still offer the keyed resend - the
# one command that would have worked.
test_empty_status_open_set_still_offers_the_keyed_resend() {
  local dir fb log home err msg keyed
  dir="$TMP_ROOT/held-only"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"; err="$dir/send.err"
  home=$(setup_home held-only)
  fm_write_meta "$home/state/t14.meta" "window=sess:fm-t14" "kind=ship"
  printf 'needs-decision [key=migration]: cut over now or after the freeze\nwizard-held [key=migration]: transferred to the wizard-held task\n' \
    > "$home/state/t14.status"
  msg="cut over after the freeze"

  # Precondition: the status log really does fold to an empty open set.
  if drain_out "$home" | grep -F 'OPEN DECISIONS' >/dev/null; then
    fail "the wizard-held transfer left the decision in the status open set: $(drain_out "$home")"
  fi

  : > "$log"
  env PATH="$fb:$PATH" \
    FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    "$SEND" t14 --resolve-key migratoin "$msg" >/dev/null 2>"$err" \
    && fail "a mistyped key should refuse"
  [ ! -d "$home/state/t14.inbox" ] || fail "a refused answer still enqueued an inbox record"

  assert_not_contains "$(cat "$err")" "is open on t14" \
    "an empty status open set must not be reported as nothing being open on the task"
  assert_contains "$(cat "$err")" "no decision or blocker is open in $home/state/t14.status" \
    "the emptiness claim must name the ledger it actually read"
  assert_contains "$(cat "$err")" "t14 --resolve-key '<key>'" \
    "an empty status open set must still offer the keyed resend"

  # The offered line has to be a runnable command, not just printed text: run it
  # with the placeholder still in place and it must reach fm-send's own key
  # grammar refusal rather than a shell error, delivering nothing.
  keyed=$(grep -F -- "--resolve-key '<key>'" "$err" | sed 's/^[[:space:]]*//')
  [ -n "$keyed" ] || fail "the refusal printed no keyed resend command: $(cat "$err")"
  ( cd / && env -u FM_HOME -u FM_STATE_OVERRIDE PATH="$fb:$PATH" \
      FM_SEND_LOG="$log" FM_SEND_SETTLE=0 bash -c "$keyed" ) >/dev/null 2>"$dir/keyed.err" \
    && fail "the keyed resend ran the placeholder as a real key: $keyed"
  assert_contains "$(cat "$dir/keyed.err")" "not a valid decision key" \
    "a verbatim paste of the keyed resend must fail through fm-send, not the shell"
  [ ! -d "$home/state/t14.inbox" ] \
    || fail "the placeholder paste delivered a message it could not close"
  pass "fm-send --resolve-key: an empty status open set stays scoped to that ledger and keeps the keyed resend"
}

# Preserving the message is only half of not losing it - the printed resend has
# to actually reach the same home and the same script. Neither survives the
# command line on its own: a one-shot "FM_HOME=<home> bin/fm-send.sh ..." exports
# nothing to the next command, and a relative path is valid only from the
# directory that invocation ran in. So this drives the refusal exactly that way
# and then runs what it printed from a DIFFERENT directory with nothing supplied
# - no FM_HOME, no FM_STATE_OVERRIDE - which is what an operator copying the
# line into a fresh prompt actually does.
test_refusal_resend_carries_its_own_routing_context() {
  local dir fb log home err msg resend state
  dir="$TMP_ROOT/routing"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"; err="$dir/send.err"
  home=$(setup_home routing)
  fm_write_meta "$home/state/t12.meta" "window=sess:fm-t12" "kind=ship"
  printf 'needs-decision [key=alpha]: A or B\n' > "$home/state/t12.status"
  msg="hold the deploy until the migration lands"

  # A one-shot FM_HOME and a RELATIVE script path, invoked from the repo root.
  : > "$log"
  ( cd "$ROOT" && env PATH="$fb:$PATH" \
      FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
      bin/fm-send.sh t12 --resolve-key mistyped "$msg" ) >/dev/null 2>"$err" \
    && fail "a mistyped key should refuse"
  resend=$(grep -F 'deliver without closing anything' "$err" \
    | sed 's/[[:space:]]*#.*$//; s/^[[:space:]]*//')
  [ -n "$resend" ] || fail "the refusal printed no resend command: $(cat "$err")"

  # Run it the way an operator would: another directory, nothing exported.
  ( cd / && env -u FM_HOME -u FM_STATE_OVERRIDE PATH="$fb:$PATH" \
      FM_SEND_LOG="$log" FM_SEND_SETTLE=0 bash -c "$resend" ) >/dev/null 2>"$dir/resend.err" \
    || fail "the printed resend does not run outside its original context: $resend"$'\n'"$(cat "$dir/resend.err")"
  grep -qF "$msg" "$home/state/t12.inbox/001.msg" \
    || fail "the resend did not deliver the preserved message to the intended home"

  # An explicit FM_STATE_OVERRIDE is part of that routing too: without it the
  # resend silently resolves to <home>/state and answers a different ledger.
  state="$dir/elsewhere-state"; mkdir -p "$state"
  fm_write_meta "$state/t13.meta" "window=sess:fm-t13" "kind=ship"
  printf 'needs-decision [key=beta]: C or D\n' > "$state/t13.status"
  : > "$log"
  ( cd "$ROOT" && env PATH="$fb:$PATH" \
      FM_HOME="$home" FM_STATE_OVERRIDE="$state" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
      bin/fm-send.sh t13 --resolve-key mistyped "$msg" ) >/dev/null 2>"$err" \
    && fail "a mistyped key should refuse under an explicit state override"
  resend=$(grep -F 'deliver without closing anything' "$err" \
    | sed 's/[[:space:]]*#.*$//; s/^[[:space:]]*//')
  [ -n "$resend" ] || fail "the override refusal printed no resend command: $(cat "$err")"
  ( cd / && env -u FM_HOME -u FM_STATE_OVERRIDE PATH="$fb:$PATH" \
      FM_SEND_LOG="$log" FM_SEND_SETTLE=0 bash -c "$resend" ) >/dev/null 2>&1 \
    || fail "the printed resend dropped the state override: $resend"
  grep -qF "$msg" "$state/t13.inbox/001.msg" \
    || fail "the resend delivered outside the state directory the caller was using"
  [ ! -d "$home/state/t13.inbox" ] \
    || fail "the resend answered the wrong ledger: it fell back to <home>/state"
  pass "fm-send --resolve-key: a printed resend carries the home, state override, and script path it needs"
}

# A refused key must not lose the other keys the same send named, wherever it
# sits among them. Every key is checked before refusing, so a keyed resend
# carrying only the placeholder would close the corrected key and leave the
# other decisions open behind the answer.
refusal_keyed_resend_case() { # <name> <expected keyed args> <resolve-key>...
  local name=$1 expected=$2 dir fb log home err msg keyed args=() k
  shift 2
  for k in "$@"; do args+=(--resolve-key "$k"); done
  dir="$TMP_ROOT/multi-key-$name"; mkdir -p "$dir"
  fb=$(make_stubs "$dir"); log="$dir/send.log"; err="$dir/send.err"
  home=$(setup_home "multi-key-$name")
  fm_write_meta "$home/state/t15.meta" "window=sess:fm-t15" "kind=ship"
  printf 'needs-decision [key=alpha]: A or B\nneeds-decision [key=beta]: C or D\n' \
    > "$home/state/t15.status"
  msg="A, and C"

  : > "$log"
  env PATH="$fb:$PATH" \
    FM_ROOT_OVERRIDE="$home" FM_HOME="$home" FM_SEND_LOG="$log" FM_SEND_SETTLE=0 \
    "$SEND" t15 "${args[@]}" "$msg" >/dev/null 2>"$err" \
    && fail "$name: a mistyped key should refuse"
  [ ! -d "$home/state/t15.inbox" ] || fail "$name: a refused answer still enqueued an inbox record"
  for k in "$@"; do
    case "$k" in alpha | beta) continue ;; esac
    assert_contains "$(cat "$err")" "--resolve-key '$k': no open decision" \
      "$name: the refusal must name every refused key"
  done

  keyed=$(grep -F -- "--resolve-key '<key>'" "$err" | sed 's/^[[:space:]]*//')
  [ -n "$keyed" ] || fail "$name: the refusal printed no keyed resend command: $(cat "$err")"
  assert_contains "$keyed" "t15 $expected " \
    "$name: the keyed resend must keep every accepted key in order"

  # Fill in the corrected key the way an operator would and run it: both
  # decisions the answer was meant for must close.
  # A second placeholder is a key the operator drops rather than corrects.
  keyed=${keyed/"'<key>'"/beta}
  keyed=${keyed//" --resolve-key '<key>'"/}
  ( cd / && env -u FM_HOME -u FM_STATE_OVERRIDE PATH="$fb:$PATH" \
      FM_SEND_LOG="$log" FM_SEND_SETTLE=0 bash -c "$keyed" ) >/dev/null 2>"$dir/keyed.err" \
    || fail "$name: the corrected keyed resend failed: $keyed"$'\n'"$(cat "$dir/keyed.err")"
  grep -qF "$msg" "$home/state/t15.inbox/001.msg" \
    || fail "$name: the corrected resend did not deliver the preserved message"
  if drain_out "$home" | grep -F 'OPEN DECISIONS' >/dev/null; then
    fail "$name: the corrected resend left a decision open: $(drain_out "$home")"
  fi
}

test_refusal_keyed_resend_keeps_the_accepted_keys() {
  refusal_keyed_resend_case open-first \
    "--resolve-key alpha --resolve-key '<key>'" alpha bta
  refusal_keyed_resend_case refused-first \
    "--resolve-key '<key>' --resolve-key alpha" bta alpha
  refusal_keyed_resend_case two-refused \
    "--resolve-key '<key>' --resolve-key alpha --resolve-key '<key>'" zz alpha bta
  pass "fm-send --resolve-key: a refused key's keyed resend keeps every accepted key in order"
}

test_answer_send_closes_open_decision
test_answer_close_is_self_announced
test_separate_resolve_key_answers_do_not_rewake
test_listed_key_closes_a_trailing_token_blocker
test_unresolvable_key_refusal_preserves_the_message
test_refusal_resend_carries_its_own_routing_context
test_empty_status_open_set_still_offers_the_keyed_resend
test_refusal_keyed_resend_keeps_the_accepted_keys
test_colon_first_key_position_is_answerable
test_answer_starts_work_never_orphans
test_routine_steer_never_closes
test_not_open_key_refuses_before_send
test_failed_ring_still_closes_at_enqueue
test_failed_enqueue_does_not_close
test_multiple_keys_close_together
test_multiple_keys_close_after_fold_is_self_announced
test_local_apprentice_answer_marked_and_closed
test_remote_apprentice_answer_closes_locally
test_remote_reply_corr_tag_does_not_block_resolve_key
test_remote_transport_failure_does_not_close
test_flag_misuse_refuses
test_reserved_pending_reply_key_closes_through_resolve_key
test_unrelated_writer_cannot_close_or_hijack_reserved_key
test_resolve_key_settles_the_escalated_routed_request
test_settling_two_requests_gives_one_token_in_either_order
test_withdraw_reply_settles_one_named_request
test_withdraw_reply_closes_escalation_and_covers_remote
test_no_reply_keeps_the_ordinary_delivery_guarantee
test_no_reply_misuse_refuses_with_nothing_sent
test_operator_close_text_never_answers_another_request
test_resolve_key_refuses_an_explicit_resend_correlation
test_mixed_resolve_keys_keep_the_ordinary_reply_expectation
test_unconfirmed_remote_close_prints_a_usable_resend
test_remote_closes_with_equal_text_each_arrive_once
test_unclosable_reserved_key_refuses_before_send
test_long_decision_key_refuses_before_send
test_stamped_close_line_stays_within_the_status_line_cap
test_failed_close_recovery_command_is_shell_safe
test_remote_reserved_pending_reply_key_closes_locally
test_decision_answer_partition_relocates_under_the_record
