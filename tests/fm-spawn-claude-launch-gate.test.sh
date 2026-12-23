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
  send-keys) : > "$d/launched"; rm -f "$d/dead" ;;
  capture-pane)
    printf 'x\n' >> "$d/captures"
    if [ -f "$d/launched" ]; then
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

for screen in bypass-80col trust; do
  id="cl-$screen"
  if out=$(claude_spawn "$id" "$CAPTURES/$screen.pane" 0 2>&1); then
    fail "a launch parked on $screen was accepted: $out"
  fi
  case "$screen" in
    trust) assert_contains "$out" "workspace-trust dialog for $case_dir/wt-$id" "the refusal did not name the trust dialog: $out" ;;
    *) assert_contains "$out" 'bypass-permissions warning' "the narrow warning was not named: $out" ;;
  esac
  case "$out" in *'has its instructions'*) fail "a refused launch claimed delivery: $out" ;; esac
  assert_present "$case_dir/$id.pane/killed" "the Claude parked on $screen was left running"
  [ "$(grep -c . "$case_dir/$id.pane/enters")" = "$(grep -c . "$case_dir/cl-ok.pane/enters")" ] \
    || fail "a key beyond the launch line reached $screen"
done
pass "the narrow bypass warning and the workspace-trust dialog refuse the spawn the same way"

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
assert_contains "$out" 'The start of cl-slow could not be confirmed' "the unconfirmed start was not reported: $out"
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
assert_contains "$out" 'The start of cl-ok could not be confirmed' "the old incarnation's hook confirmed the replacement: $out"
if ! out=$(relaunch cl-ok "$empty_screen" 1 2>&1); then fail "a relaunch whose brief turn started failed: $out"; fi
assert_contains "$out" 'has its instructions' "a started relaunch was not reported delivered: $out"
if out=$(relaunch cl-ok "$CAPTURES/bypass.pane" 0 2>&1); then fail "a relaunch onto the bypass warning was accepted: $out"; fi
assert_contains "$out" 'bypass-permissions warning' "the relaunch refusal did not name the warning: $out"
pass "relaunch: its own turn is required, and a launch dialog refuses it"
