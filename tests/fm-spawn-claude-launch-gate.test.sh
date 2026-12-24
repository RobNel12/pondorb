#!/usr/bin/env bash
# Portable regression for bin/fm-spawn.sh's Claude launch gate. A Claude spawn
# reports its brief delivered only once the positional prompt's own
# UserPromptSubmit hook has reached the busy record; a launch dialog on the pane
# refuses the spawn without any key reaching it; neither within the wait keeps
# the record and says the start could not be confirmed. The dialog screens are
# the real Claude Code 2.1.357 captures under tests/captures/, which
# tests/fm-launch-prompt-signals-live-e2e.test.sh refreshes. No real Claude runs.
set -u
# shellcheck source=tests/fixtures.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixtures.sh"
# shellcheck source=bin/fm-busy-lib.sh
. "$ROOT/bin/fm-busy-lib.sh"
TMP_ROOT=$(fm_test_tmproot fm-spawn-claude-launch-gate)
CAPTURES="$ROOT/tests/captures/claude-2.1.357-launch-dialogs"
unset CLAUDECODE PI_CODING_AGENT GROK_AGENT CURSOR_AGENT CURSOR_INVOKED_AS GEMINI_CLI FM_OMP_HARNESS

# The fake pane shows <pane>/screen once the launch line is typed. When
# <pane>/submit exists it plays the positional brief's UserPromptSubmit from the
# generated worktree settings on the first capture, as Claude does when its
# turn starts.
case_dir="$TMP_ROOT/spawn"
fakebin=$(make_spawn_fakebin "$case_dir/fake" claude)
mv "$fakebin/tmux" "$fakebin/tmux.base"
cat > "$fakebin/tmux" <<'SH'
#!/usr/bin/env bash
d=$FM_FAKE_CLAUDE_DIR
case "$*" in
  # <pane>/dead models the agent gone back to its shell, as a relaunch needs.
  *'#{pane_current_command}'*) if [ -f "$d/dead" ]; then printf 'zsh\n'; exit 0; fi ;;
esac
case "${1:-}" in
  send-keys)
    # <pane>/enter-fails models a launch line typed whose own Enter key, sent
    # alone, never lands.
    if [ -f "$d/enter-fails" ] && [ "$#" -eq 4 ] && [ "$4" = Enter ]; then exit 1; fi
    : > "$d/launched"; rm -f "$d/dead" ;;
  capture-pane)
    # Only the spawn's own reads count; a background state refresh also reads.
    from_spawn=0
    case "$(ps -o args= -p "$PPID" 2>/dev/null)" in *fm-spawn.sh*) from_spawn=1 ;; esac
    [ "$from_spawn" = 0 ] || printf 'x\n' >> "$d/captures"
    if [ -f "$d/launched" ]; then
      if [ "$from_spawn" = 1 ] && [ -f "$d/signal" ]; then
        pid=$PPID
        while [ -n "$pid" ] && [ "$pid" -gt 1 ]; do
          parent=$(ps -o ppid= -p "$pid" | tr -d ' ')
          case "$(ps -o args= -p "$parent" 2>/dev/null)" in *fm-spawn.sh*) pid=$parent ;; *) break ;; esac
        done
        kill -"$(cat "$d/signal")" "$pid"
      fi
      if [ -f "$d/submit" ] && [ ! -f "$d/submitted" ]; then
        : > "$d/submitted"
        bash -c "$(jq -r '.hooks.UserPromptSubmit[0].hooks[0].command' "$FM_FAKE_PANE_PATH/.claude/settings.local.json")" </dev/null
      fi
      cat "$d/screen"
    fi
    exit 0
    ;;
  kill-window)
    : > "$d/killed"
    [ ! -f "$d/unkillable" ] || exit 1
    ;;
esac
exec "$(dirname "$0")/tmux.base" "$@"
SH
chmod +x "$fakebin/tmux"
home="$case_dir/home"
fm_test_spawn_home "$home" claude

# claude_spawn <id> <screen-file> <submit:0|1> [fm-spawn args...]: one scout
# spawn in a fresh worktree; leaves the fake pane's records in
# $case_dir/<id>.pane.
claude_spawn() {
  local id=$1 screen=$2 submit=$3 proj wt pane
  shift 3
  proj="$case_dir/project-$id"
  wt="$case_dir/wt-$id"
  pane="$case_dir/$id.pane"
  mkdir -p "$pane"
  cp "$screen" "$pane/screen"
  [ "$submit" = 0 ] || : > "$pane/submit"
  fm_git_worktree "$proj" "$wt" "$id"
  fm_test_spawn_brief "$home" "$id"
  FM_FAKE_CLAUDE_DIR="$pane" FM_FAKE_LAUNCH_LOG="$case_dir/$id.launch" FM_FAKE_ENTER_LOG="$pane/enters" \
    FM_CLAUDE_START_POLLS=4 FM_CLAUDE_START_POLL_INTERVAL=0 \
    fm_test_run_spawn "$home" "$wt" "$fakebin" "$id" "$proj" --scout "$@"
}

# The two signals are driven apart on purpose: a started turn with no Claude
# screen at all, and a dialog screen whose hook never fires.
empty_screen="$case_dir/empty.pane"
: > "$empty_screen"
[ ! -s "$empty_screen" ] && [ -s "$CAPTURES/bypass.pane" ] || fail 'the screens did not diverge'

if ! out=$(claude_spawn cl-ok "$empty_screen" 1 2>&1); then
  fail "a Claude launch whose brief turn started was refused: $out"
fi
assert_contains "$out" 'The work is afoot: cl-ok has its instructions.' "a started turn was not reported delivered: $out"
case "$out" in *'could not be confirmed'*) fail "a started turn was reported unconfirmed: $out" ;; esac
[ "$(fm_busy_classify tmux fake:w claude cl-ok "$home/state")" = 'busy claude-hook' ] \
  || fail 'the delivered report did not come from the brief turn'
assert_absent "$case_dir/cl-ok.pane/killed" 'a started Claude was closed'
pass "the brief's own UserPromptSubmit proves the start, with nothing readable on the screen"

if out=$(claude_spawn cl-bypass "$CAPTURES/bypass.pane" 0 2>&1); then
  fail "a launch parked on the bypass-permissions warning was accepted: $out"
fi
assert_contains "$out" 'bypass-permissions warning' "the refusal did not name the warning: $out"
assert_contains "$out" 'the default Claude config directory' "the refusal did not name the config directory: $out"
assert_contains "$out" "$home/config/claude-permission-mode" "the refusal did not name the auto-mode remedy: $out"
case "$out" in *'has its instructions'*|*'spawned cl-bypass'*) fail "a refused launch printed the success lines: $out" ;; esac
assert_present "$case_dir/cl-bypass.pane/killed" 'the parked Claude was left running'
assert_absent "$home/state/cl-bypass.meta" 'a closed refused launch kept its record'
assert_grep ': Claude stopped at its bypass-permissions warning' "$home/state/cl-bypass.status" 'the refusal reached no status line'
[ "$(grep -c . "$case_dir/cl-bypass.pane/enters")" = "$(grep -c . "$case_dir/cl-ok.pane/enters")" ] \
  || fail 'a key beyond the launch line reached the bypass-permissions warning'
pass "the bypass-permissions warning refuses the spawn, names its remedies, and gets no key"

for screen in bypass-80col trust trust-worktree; do
  id="cl-$screen"
  if out=$(claude_spawn "$id" "$CAPTURES/$screen.pane" 0 2>&1); then
    fail "a launch parked on $screen was accepted: $out"
  fi
  case "$screen" in
    trust*) assert_contains "$out" "workspace-trust dialog for $case_dir/wt-$id" "the refusal did not name the trust dialog: $out" ;;
    *) assert_contains "$out" 'bypass-permissions warning' "the narrow warning was not named: $out" ;;
  esac
  case "$out" in *'has its instructions'*) fail "a refused launch claimed delivery: $out" ;; esac
  assert_present "$case_dir/$id.pane/killed" "the Claude parked on $screen was left running"
  [ "$(grep -c . "$case_dir/$id.pane/enters")" = "$(grep -c . "$case_dir/cl-ok.pane/enters")" ] \
    || fail "a key beyond the launch line reached $screen"
done
pass "the narrow bypass warning and the workspace-trust dialog refuse the spawn the same way"

if out=$(claude_spawn cl-imports "$CAPTURES/imports.pane" 0 2>&1); then
  fail "a launch parked on the imports dialog was accepted: $out"
fi
assert_contains "$out" 'external CLAUDE.md imports dialog' "the refusal did not name the imports dialog: $out"
assert_contains "$out" "Open Claude in $case_dir/wt-cl-imports by hand" "the refusal did not name the directory: $out"
assert_contains "$out" "choose 'Yes, allow external imports'; a retry needs that answer, and declining blocks later spawns" \
  "the refusal did not name the answer a retry needs: $out"
assert_contains "$out" 'Then spawn cl-imports again' "a fresh refusal lost its retry step: $out"
assert_present "$case_dir/cl-imports.pane/killed" 'the Claude parked on the imports dialog was left running'
[ "$(grep -c . "$case_dir/cl-imports.pane/enters")" = "$(grep -c . "$case_dir/cl-ok.pane/enters")" ] \
  || fail 'a key beyond the launch line reached the imports dialog'
pass "the external CLAUDE.md imports dialog refuses the spawn and gets no key"

# A pinned config directory is the one the remedy names.
cfg="$case_dir/claude account"
mkdir -p "$cfg"
if out=$(FM_TEST_CLAUDE_CONFIG_DIR="$cfg" claude_spawn cl-cfg "$CAPTURES/bypass.pane" 0 2>&1); then
  fail "a launch parked on the bypass-permissions warning was accepted: $out"
fi
assert_contains "$out" "the Claude config directory this launch uses, $cfg" "the refusal did not name the pinned directory: $out"
assert_contains "$out" "CLAUDE_CONFIG_DIR='$cfg' claude --dangerously-skip-permissions" "the remedy command lost the directory: $out"
pass "the remedy names the config directory the launch actually used"

# Neither signal: the start is not claimed, not called a failure, and nothing
# is torn down.
if ! out=$(claude_spawn cl-slow "$CAPTURES/composer.pane" 0 2>&1); then
  fail "an unconfirmed start was reported as a failure: $out"
fi
assert_contains "$out" 'spawned cl-slow harness=claude' "the unconfirmed start lost its record line: $out"
[ "$(printf '%s\n' "$out" | grep -c '^warning: the start of cl-slow could not be confirmed')" -eq 1 ] \
  || fail "the unconfirmed start was not one warning line: $out"
case "$out" in *'has its instructions'*) fail "an unconfirmed start claimed delivery: $out" ;; esac
assert_present "$home/state/cl-slow.meta" 'an unconfirmed start lost its record'
assert_absent "$case_dir/cl-slow.pane/killed" 'an unconfirmed start was closed'
[ "$(grep -c . "$case_dir/cl-slow.pane/captures")" -ge 4 ] || fail 'the wait gave up before its bound'
! grep -q '^failed' "$home/state/cl-slow.status" 2>/dev/null || fail 'an unconfirmed start was recorded as failed'
pass "a start with neither signal exits 0, keeps its record and pane, and says it could not be confirmed"

# A gate refusal whose pane cannot be closed keeps the record, since Claude is
# still waiting there.
mkdir -p "$case_dir/cl-stuck.pane"
: > "$case_dir/cl-stuck.pane/unkillable"
if out=$(claude_spawn cl-stuck "$CAPTURES/bypass.pane" 0 2>&1); then
  fail "a launch parked on the bypass-permissions warning was accepted: $out"
fi
assert_contains "$out" 'could not close endpoint' "the unclosed pane was not reported: $out"
assert_present "$home/state/cl-stuck.meta" 'the record of a Claude left waiting was rolled back'
pass "a refusal that cannot close its pane keeps the record and warns"

# Relaunch: the replacement arms a fresh generation, so the first incarnation's
# hook record cannot satisfy the gate.
relaunch() {  # <id> <screen-file> <submit:0|1>
  local pane="$case_dir/$1.pane"
  printf 'fm-%s\n' "$1" > "$fakebin/.spawn-window"
  : > "$pane/dead"
  rm -f "$pane/submitted" "$pane/submit" "$pane/launched" "$pane/captures"
  cp "$2" "$pane/screen"
  [ "$3" = 0 ] || : > "$pane/submit"
  FM_FAKE_CLAUDE_DIR="$pane" FM_FAKE_LAUNCH_LOG="$case_dir/$1.relaunch" FM_FAKE_ENTER_LOG="$pane/relaunch-enters" \
    FM_CLAUDE_START_POLLS=4 FM_CLAUDE_START_POLL_INTERVAL=0 \
    fm_test_run_spawn "$home" "$case_dir/wt-$1" "$fakebin" "$1" --relaunch
}
if ! out=$(relaunch cl-ok "$empty_screen" 0 2>&1); then fail "an unconfirmed relaunch failed: $out"; fi
assert_contains "$out" 'the start of cl-ok could not be confirmed' "the old incarnation's hook confirmed the replacement: $out"
if ! out=$(relaunch cl-ok "$empty_screen" 1 2>&1); then fail "a relaunch whose brief turn started failed: $out"; fi
assert_contains "$out" 'has its instructions' "a started relaunch was not reported delivered: $out"
# The previous incarnation's screen, or a file it printed, can still show the
# imports dialog's text above the relaunch's shell prompt.
{ cat "$CAPTURES/imports.pane"; printf '%s\n' '' 'user@host:~/wt$ . /tmp/launch.sh'; } > "$case_dir/imports-stale.pane"
rm -f "$case_dir/cl-ok.pane/killed"
if ! out=$(relaunch cl-ok "$case_dir/imports-stale.pane" 0 2>&1); then fail "old imports text refused a relaunch: $out"; fi
assert_contains "$out" 'the start of cl-ok could not be confirmed' "old imports text changed the verdict: $out"
assert_absent "$case_dir/cl-ok.pane/killed" 'old imports text closed the relaunched Claude'
pass "relaunch: imports dialog text above a shell prompt does not refuse the launch"
if out=$(relaunch cl-ok "$CAPTURES/bypass.pane" 0 2>&1); then fail "a relaunch onto the bypass warning was accepted: $out"; fi
assert_contains "$out" 'bypass-permissions warning' "the relaunch refusal did not name the warning: $out"
assert_contains "$out" 'bin/fm-control.sh cl-ok relaunch --note' "a relaunch refusal did not name the relaunch command: $out"
case "$out" in *'spawn cl-ok again'*) fail "a relaunch refusal told the operator to spawn afresh: $out" ;; esac
pass "relaunch: its own turn is required, and a launch dialog refuses it with the relaunch remedy"
# A refused relaunch leaves its warning in the kept window. Once the warning is
# accepted, the retry can stop at a different prompt with the same footer (rows
# as Claude Code 2.1.357 shows them), which is not the old warning.
{ cat "$CAPTURES/bypass.pane"
  printf '%s\n' 'user@host:~/wt$ . /tmp/launch.sh' '' \
    '  Detected a custom API key in your environment' '' \
    '  ANTHROPIC_API_KEY: sk-ant-...lab-key-000000000000' '' \
    '  Do you want to use this API key?' '' \
    '    Yes' '  ❯ No (recommended)' '' \
    '  enter to confirm · esc to cancel'
} > "$case_dir/bypass-stale.pane"
rm -f "$case_dir/cl-ok.pane/killed"
if ! out=$(relaunch cl-ok "$case_dir/bypass-stale.pane" 0 2>&1); then fail "an old bypass warning refused a relaunch: $out"; fi
assert_contains "$out" 'the start of cl-ok could not be confirmed' "an old bypass warning changed the verdict: $out"
assert_absent "$case_dir/cl-ok.pane/killed" 'an old bypass warning closed the relaunched Claude'
# The warning shown again below its old copy is live.
cat "$CAPTURES/bypass.pane" "$CAPTURES/bypass.pane" > "$case_dir/bypass-twice.pane"
if out=$(relaunch cl-ok "$case_dir/bypass-twice.pane" 0 2>&1); then fail "a repeated bypass warning was accepted: $out"; fi
assert_contains "$out" 'bypass-permissions warning' "a repeated warning was not named: $out"
pass "relaunch: an old bypass warning above a different prompt does not name that prompt"

# The command a refused relaunch prints has to work. Real processes in a private
# tmux server, because the retry depends on what is left in the real window. The
# stand-in claude shows the recorded warning until <real>/accepted exists, then
# begins its turn through the worktree's own UserPromptSubmit hook.
real="$case_dir/real"
real_tmux=$(PATH=${PATH#"$fakebin:"} command -v tmux || true)
mkdir -p "$real/native"
if [ -z "$real_tmux" ] || ! standin=$(fm_agent_standin "$real/standin"); then
  printf 'skip: relaunch retry: no real tmux or no stand-in binary\n'
else
  sock="fm-claude-retry-$$"
  trap '"$real_tmux" -L "$sock" kill-server >/dev/null 2>&1; fm_test_cleanup' EXIT
  ln -s "$standin" "$real/native/claude"
  real_bin=$(fm_fakebin "$real/fake")
  cat > "$real_bin/tmux" <<SH
#!/usr/bin/env bash
exec "$real_tmux" -L "$sock" "\$@"
SH
  cat > "$real_bin/treehouse" <<SH
#!/usr/bin/env bash
[ "\$1" = get ] || exit 0
cd "$real/wt" && exec bash --norc --noprofile
SH
  cat > "$real_bin/claude" <<SH
#!/usr/bin/env bash
case "\${1:-}" in --version|--help) exit 0 ;; esac
if [ -f "$real/accepted" ]; then
  bash -c "\$(jq -r '.hooks.UserPromptSubmit[0].hooks[0].command' "$real/wt/.claude/settings.local.json")" </dev/null
else
  clear
  cat "$CAPTURES/bypass.pane"
fi
exec "$real/native/claude" 900
SH
  chmod +x "$real_bin/tmux" "$real_bin/treehouse" "$real_bin/claude"
  fm_git_worktree "$real/project" "$real/wt" cl-retry
  fm_test_spawn_brief "$home" cl-retry
  mkdir -p "$home/user-home"
  in_real_tmux() {
    env -u TMUX -u TMUX_PANE FM_BACKEND=tmux FM_ROOT_OVERRIDE='' FM_HOME="$home" \
      HOME="$home/user-home" CLAUDE_CONFIG_DIR='' FM_STATE_OVERRIDE="$home/state" \
      FM_DATA_OVERRIDE="$home/data" FM_PROJECTS_OVERRIDE="$home/projects" \
      FM_CONFIG_OVERRIDE="$home/config" FM_SPAWN_NO_GUARD=1 FM_CLAUDE_START_POLLS=40 \
      SHELL=/bin/bash PATH="$real_bin:$PATH" "$@" 2>&1
  }
  window_id() { "$real_tmux" -L "$sock" list-windows -a -F '#{window_name} #{window_id}' | grep '^fm-cl-retry '; }
  # A child shell keeps the shim PATH and the sourced library out of this one.
  agent_state() {
    PATH="$real_bin:$PATH" bash -c '. "$1/bin/fm-backend.sh"; fm_backend_agent_state tmux "$(fm_meta_get "$2" window)"' \
      _ "$ROOT" "$home/state/cl-retry.meta"
  }

  : > "$real/accepted"
  out=$(in_real_tmux "$ROOT/bin/fm-spawn.sh" cl-retry "$real/project" --scout) || fail "the first launch failed: $out"
  assert_contains "$out" 'has its instructions' "the first launch did not start: $out"
  before=$(window_id)
  # The first agent dies, and the acceptance is gone when it is relaunched.
  pkill -f "^$real/native/claude 900" || fail 'the first stand-in was not running'
  rm -f "$real/accepted"
  if out=$(in_real_tmux "$ROOT/bin/fm-control.sh" cl-retry relaunch --note 'it died'); then
    fail "a relaunch onto the bypass warning was accepted: $out"
  fi
  assert_contains "$out" 'Claude stopped at its bypass-permissions warning' "the refusal did not name the warning: $out"
  [ "$(window_id)" = "$before" ] || fail "the refused relaunch lost its window: $out"
  [ "$(agent_state)" = dead ] || fail "the refused relaunch left Claude waiting: $(agent_state): $out"
  retry=$(printf '%s\n' "$out" | sed -n "s/^error: Claude stopped.*, then run \(bin\/fm-control.sh .*\)$/\1/p")
  [ -n "$retry" ] || fail "the refusal printed no retry command: $out"
  : > "$real/accepted"
  out=$(cd "$ROOT" && in_real_tmux bash -c "$retry") || fail "the printed retry '$retry' failed: $out"
  assert_contains "$out" 'relaunched cl-retry harness=claude' "the printed retry did not relaunch: $out"
  [ "$(window_id)" = "$before" ] || fail 'the retry did not reuse the kept window'
  [ "$(agent_state)" = alive ] || fail 'the retry left no agent running'
  "$real_tmux" -L "$sock" kill-server >/dev/null 2>&1 || true
  pass "relaunch: a refusal stops Claude but keeps its tmux window, and the command it prints then works"
fi

# An interrupt during the wait keeps the record of the Claude already running.
# The fake pane signals the spawn on its first capture.
for spec in HUP:129 INT:130 TERM:143; do
  sig=${spec%%:*}
  id="cl-int-$sig"
  mkdir -p "$case_dir/$id.pane"
  printf '%s\n' "$sig" > "$case_dir/$id.pane/signal"
  rc=0
  out=$(claude_spawn "$id" "$empty_screen" 0 2>&1) || rc=$?
  [ "$rc" = "${spec#*:}" ] || fail "$sig during the wait exited $rc: $out"
  assert_contains "$out" 'was interrupted after launch delivery began; verified preserved' "$sig lost the preserved-state message: $out"
  assert_present "$home/state/$id.meta" "$sig during the wait rolled back the record"
  assert_absent "$case_dir/$id.pane/killed" "$sig during the wait closed the pane"
  [ "$(grep -c . "$case_dir/$id.pane/captures")" -eq 1 ] || fail "$sig did not stop the polling"
done
pass "a signal during the wait stops polling, keeps the record, and exits with the signal's status"

# An apprentice refusal.
mate="$case_dir/mate"
mkdir -p "$mate/bin" "$mate/data" "$mate/state" "$mate/config" "$mate/projects"
printf '# Pondorb\n' > "$mate/AGENTS.md"
printf 'cl-mate\n' > "$mate/.fm-apprentice-home"
printf 'charter\n' > "$mate/data/charter.md"
fm_git_init_commit "$mate"
mkdir -p "$case_dir/cl-mate.pane"
cp "$CAPTURES/bypass.pane" "$case_dir/cl-mate.pane/screen"
if out=$(FM_FAKE_CLAUDE_DIR="$case_dir/cl-mate.pane" FM_CLAUDE_START_POLLS=4 FM_CLAUDE_START_POLL_INTERVAL=0 \
  fm_test_run_spawn "$home" "$mate" "$fakebin" cl-mate "$mate" claude --apprentice); then
  fail "an apprentice parked on the bypass warning was accepted: $out"
fi
assert_contains "$out" 'then run bin/fm-spawn.sh cl-mate --apprentice' "the apprentice refusal did not name its own command: $out"
assert_absent "$home/state/cl-mate.meta" 'a refused first apprentice launch kept a record'
pass "an apprentice refusal names the apprentice launch command"

# A raw command reads the worktree's hooks too, so the same gate covers it, but
# it may set its own config directory and never reads claude-permission-mode.
raw_ship() {  # <id> <screen-file> <submit:0|1>
  local proj="$case_dir/project-$1" wt="$case_dir/wt-$1" pane="$case_dir/$1.pane"
  mkdir -p "$pane"
  cp "$2" "$pane/screen"
  [ "$3" = 0 ] || : > "$pane/submit"
  fm_git_worktree "$proj" "$wt" "$1"
  fm_test_spawn_brief "$home" "$1"
  FM_FAKE_CLAUDE_DIR="$pane" FM_CLAUDE_START_POLLS=4 FM_CLAUDE_START_POLL_INTERVAL=0 \
    FM_TEST_CLAUDE_CONFIG_DIR="$cfg" \
    fm_test_run_spawn "$home" "$wt" "$fakebin" "$1" "$proj" 'claude --dangerously-skip-permissions go' \
    --mode no-mistakes --yolo off
}
for screen in bypass trust trust-worktree imports; do
  id="cl-raw-$screen"
  if out=$(raw_ship "$id" "$CAPTURES/$screen.pane" 0 2>&1); then
    fail "a raw launch parked on $screen was accepted: $out"
  fi
  assert_contains "$out" "error: Claude stopped at its" "the raw refusal did not name the $screen dialog: $out"
  assert_contains "$out" 'the Claude config directory your launch command uses' "the raw $screen remedy lost its directory: $out"
  case "$out" in *"$cfg"*|*'the default'*|*claude-permission-mode*|*'has its instructions'*)
    fail "the raw $screen refusal gave a remedy the raw command does not follow: $out" ;;
  esac
  assert_present "$case_dir/$id.pane/killed" "the raw Claude parked on $screen was left running"
done
pass "a raw ship at a launch dialog is refused with the raw remedy"

if ! out=$(raw_ship cl-raw-ok "$empty_screen" 1 2>&1); then fail "a started raw launch was refused: $out"; fi
assert_contains "$out" 'The work is afoot: cl-raw-ok has its instructions.' "a started raw turn was not reported delivered: $out"
[ "$(fm_busy_classify tmux fake:w claude cl-raw-ok "$home/state")" = 'busy claude-hook' ] \
  || fail 'the raw delivered report did not come from the first turn'
if ! out=$(raw_ship cl-raw-slow "$CAPTURES/composer.pane" 0 2>&1); then fail "an unconfirmed raw start failed: $out"; fi
assert_contains "$out" 'warning: the start of cl-raw-slow could not be confirmed' "an unstarted raw turn was not reported: $out"
case "$out" in *'has its instructions'*) fail "an unstarted raw turn claimed delivery: $out" ;; esac
pass "a raw ship reports success only when its turn starts"

rm -f "$case_dir/cl-mate.pane/launched" "$case_dir/cl-mate.pane/captures" "$case_dir/cl-mate.pane/killed"
if ! out=$(FM_FAKE_CLAUDE_DIR="$case_dir/cl-mate.pane" FM_CLAUDE_START_POLLS=4 FM_CLAUDE_START_POLL_INTERVAL=0 \
  fm_test_run_spawn "$home" "$mate" "$fakebin" cl-mate "$mate" 'claude --dangerously-skip-permissions go' --apprentice); then
  fail "a raw apprentice launch failed: $out"
fi
case "$out" in *'has its instructions'*) fail "an unchecked raw apprentice claimed delivery: $out" ;; esac
carried=$(bash -c '. "$1/bin/fm-backend.sh"; fm_spawn_unconfirmed_start "$2"' _ "$ROOT" "$out")
assert_contains "$carried" 'this raw launch has no start signal, so its start was not checked' \
  "callers cannot carry the raw apprentice warning: $out"
assert_present "$home/state/cl-mate.meta" 'an unchecked raw apprentice lost its record'
pass "a raw apprentice says its start was not checked instead of claiming delivery"

# An apprentice is launched again by the same fresh spawn, over its existing
# record. A refusal puts that record back as it was, so the liveness drivers keep
# probing the apprentice; the endpoint it names is the closed one.
mate_pane="$case_dir/cl-mate.pane"
mate_relaunch() {  # <screen-file>: the agent is gone and its window closed
  : > "$mate_pane/dead"
  rm -f "$fakebin/.spawn-window" "$mate_pane/launched" "$mate_pane/captures" "$mate_pane/killed"
  cp "$1" "$mate_pane/screen"
  FM_FAKE_CLAUDE_DIR="$mate_pane" FM_CLAUDE_START_POLLS=4 FM_CLAUDE_START_POLL_INTERVAL=0 \
    fm_test_run_spawn "$home" "$mate" "$fakebin" cl-mate "$mate" claude --apprentice
}
mate_copies() { find "$home/state" -name '.cl-mate.meta.*' | sed -n 1p; }
mate_refusals() { grep -c '^failed .*: Claude stopped at its bypass-permissions warning' "$home/state/cl-mate.status"; }
cp -p "$home/state/cl-mate.meta" "$case_dir/cl-mate.meta.before"
refusals=$(mate_refusals)
if out=$(mate_relaunch "$CAPTURES/bypass.pane" 2>&1); then
  fail "an apprentice relaunch parked on the bypass warning was accepted: $out"
fi
assert_contains "$out" 'Claude stopped at its bypass-permissions warning' "the relaunch was refused for another reason: $out"
assert_present "$mate_pane/killed" 'the refused apprentice relaunch left Claude waiting'
[ ! -s "$fakebin/.spawn-window" ] || fail 'the refused apprentice relaunch left its window open'
cmp -s "$case_dir/cl-mate.meta.before" "$home/state/cl-mate.meta" \
  || fail "the refused relaunch did not put the apprentice's record back as it was: $(diff "$case_dir/cl-mate.meta.before" "$home/state/cl-mate.meta" 2>&1)"
[ -z "$(mate_copies)" ] || fail "the refused relaunch left a copy of the record: $(mate_copies)"
[ "$(mate_refusals)" -eq $((refusals + 1)) ] || fail 'the refused relaunch reached no status line'
pass "a refused apprentice relaunch puts its previous record back as it was"

# A refusal that cannot close the window keeps the record naming the Claude
# still waiting there, as for a first launch, and no copy of the old one.
: > "$mate_pane/unkillable"
if out=$(mate_relaunch "$CAPTURES/bypass.pane" 2>&1); then
  fail "an apprentice relaunch parked on the bypass warning was accepted: $out"
fi
assert_contains "$out" 'could not close endpoint' "the unclosed window was not reported: $out"
[ "$(cat "$fakebin/.spawn-window")" = fm-cl-mate ] || fail 'precondition: the unclosable window is gone'
before_gen=$(sed -n 's/^spawn_gen=//p' "$case_dir/cl-mate.meta.before")
kept_gen=$(sed -n 's/^spawn_gen=//p' "$home/state/cl-mate.meta")
[ -n "$kept_gen" ] && [ "$kept_gen" != "$before_gen" ] \
  || fail "the record of the Claude left waiting is not the refused launch's own: $before_gen -> $kept_gen"
grep -qx 'window=pondorb:fm-cl-mate' "$home/state/cl-mate.meta" || fail 'the kept record does not name the waiting window'
[ -z "$(mate_copies)" ] || fail "the kept record left a copy of the old one: $(mate_copies)"
rm -f "$mate_pane/unkillable"
pass "a refused apprentice relaunch that cannot close its window keeps the record of that window"

# A relaunch that starts replaces the record and keeps no copy of the old one.
cp -p "$home/state/cl-mate.meta" "$case_dir/cl-mate.meta.before"
if ! out=$(mate_relaunch "$CAPTURES/composer.pane" 2>&1); then fail "an unconfirmed apprentice relaunch failed: $out"; fi
assert_contains "$out" 'spawned cl-mate harness=claude' "the apprentice relaunch did not start: $out"
! cmp -s "$case_dir/cl-mate.meta.before" "$home/state/cl-mate.meta" || fail 'the started relaunch kept the old record'
[ -z "$(mate_copies)" ] || fail "the started relaunch left a copy of the old record: $(mate_copies)"
pass "a started apprentice relaunch replaces its record and keeps no copy"

# A launch typed into an endpoint left open may have started the agent there,
# which the old record may not name, so it is not put back: no record is left,
# as for a first launch, and the refusal says why.
: > "$mate_pane/enter-fails"
if out=$(mate_relaunch "$CAPTURES/composer.pane" 2>&1); then
  fail "an apprentice relaunch whose Enter was not delivered was accepted: $out"
fi
rm -f "$mate_pane/enter-fails"
assert_present "$mate_pane/launched" "precondition: the launch line was not typed: $out"
assert_absent "$mate_pane/killed" 'precondition: the endpoint was closed'
assert_contains "$out" "apprentice cl-mate's previous task record was not put back, because endpoint pondorb:fm-cl-mate may hold the agent this launch started" \
  "the refusal did not say why the record was not put back: $out"
case "$(printf '%s\n' "$out" | grep -m1 '^error: ')" in
  "error: apprentice cl-mate's previous task record was not put back, because "*) ;;
  *) fail "the refusal's first error line does not carry why the record was not put back: $out" ;;
esac
assert_absent "$home/state/cl-mate.meta" 'a record was put back beside an endpoint that may hold the launched agent'
[ -z "$(mate_copies)" ] || fail "the unrestored record left a copy behind: $(mate_copies)"
pass "a typed apprentice relaunch whose endpoint stays open does not put back the old record"

# Orca's default read is the output stream, which omits the dialog's pinned
# footer; only its --screen read returns the rendered rows.
orca_dir="$case_dir/orca"
orca_bin=$(fm_fakebin "$orca_dir/fake")
fm_fake_exit0 "$orca_bin" claude
cat > "$orca_bin/orca" <<'SH'
#!/usr/bin/env bash
d=$FM_TEST_ORCA_DIR
case "$1 $2" in
  'status --json') printf '{"ok":true,"result":{"runtime":{"reachable":true,"state":"ready"}}}\n' ;;
  'repo show') exit 1 ;;
  'repo add') printf '{"ok":true,"result":{"repo":{"id":"repo1"}}}\n' ;;
  'worktree create')
    git -C "$d/project" worktree add --quiet -b orca-task "$d/wt" >&2 || exit 1
    printf '{"ok":true,"result":{"worktree":{"id":"wt-1","path":"%s"}}}\n' "$d/wt"
    ;;
  'terminal create') printf '{"ok":true,"result":{"terminal":{"handle":"term-1"}}}\n' ;;
  'terminal close') : > "$d/closed" ;;
  'terminal read')
    case " $* " in
      *' --screen '*) jq -Rs '{ok:true,result:{terminal:{source:"screen",tail:split("\n")}}}' "$d/screen" ;;
      *) grep -vi 'enter to confirm' "$d/screen" | jq -Rs '{ok:true,result:{terminal:{source:"stream",tail:split("\n")}}}' ;;
    esac
    ;;
esac
exit 0
SH
chmod +x "$orca_bin/orca"
fm_git_init_commit "$orca_dir/project"
cp "$CAPTURES/bypass.pane" "$orca_dir/screen"
fm_test_spawn_brief "$home" cl-orca
if out=$(FM_TEST_ORCA_DIR="$orca_dir" FM_CLAUDE_START_POLLS=4 FM_CLAUDE_START_POLL_INTERVAL=0 \
  fm_test_run_spawn "$home" "$orca_dir/wt" "$orca_bin" cl-orca "$orca_dir/project" \
  --mode no-mistakes --yolo off --backend orca --harness claude); then
  fail "an Orca launch parked on the bypass warning was accepted: $out"
fi
assert_contains "$out" 'Claude stopped at its bypass-permissions warning' "the Orca refusal did not name the warning: $out"
assert_present "$orca_dir/closed" 'the Claude parked on Orca was left running'
pass "the gate reads Orca's rendered screen, not its output stream"

# The host-local half of a remote launch captures the spawn's output, so its own
# success has to carry the unconfirmed start to the parent.
# shellcheck source=tests/remote-herdr-fixture.sh
. "$(dirname "${BASH_SOURCE[0]}")/remote-herdr-fixture.sh"
install_remote_herdr_fixture "$case_dir/remote" "$case_dir/herdr.state" "$case_dir/herdr.log" \
  "$case_dir/herdr-send-fail" "$case_dir/herdr.sock"
fm_fake_exit0 "$case_dir/remote/bin" claude
remote_mate="$case_dir/remote-mate"
mkdir -p "$remote_mate/bin" "$remote_mate/data" "$case_dir/remote-user"
printf '# Pondorb\n' > "$remote_mate/AGENTS.md"
printf 'cl-remote\n' > "$remote_mate/.fm-apprentice-home"
printf 'charter\n' > "$remote_mate/data/charter.md"
git -C "$remote_mate" init -q
rc=0
PATH="$case_dir/remote/bin:$PATH" TMUX='' FM_SPAWN_NO_GUARD=1 HOME="$case_dir/remote-user" CLAUDE_CONFIG_DIR='' \
  FM_ROOT_OVERRIDE="$ROOT" FM_HOME="$remote_mate" \
  "$ROOT/bin/fm-remote-apprentice-control.sh" launch cl-remote claude - - herdr \
  > "$case_dir/remote.out" 2> "$case_dir/remote.err" || rc=$?
[ "$rc" = 0 ] || fail "the host-local launch failed: $(cat "$case_dir/remote.err")"
assert_grep 'harness=claude' "$case_dir/remote.out" 'the host-local launch printed no route'
[ "$(grep -c '^warning: the start of cl-remote could not be confirmed' "$case_dir/remote.err")" -eq 1 ] \
  || fail "the host-local launch dropped the unconfirmed start: $(cat "$case_dir/remote.err")"
assert_no_grep '^spawned ' "$case_dir/remote.err" 'the host-local launch carried more than the warning'
pass "a remote host-local launch reports an unconfirmed start beside its route"
