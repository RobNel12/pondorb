#!/usr/bin/env bash
# tests/fm-apprentice-liveness.test.sh - the session-start apprentice liveness
# guarantee owned by bin/fm-backend.sh's detailed fm_backend_agent_state and
# bin/fm-bootstrap.sh's apprentice_liveness_sweep that acts on it.
#
# The gap under test (AGENTS.md "Session start"; evidence 2026-07-07): a
# apprentice agent that has exited leaves its backend endpoint alive as a bare
# shell. fm_backend_target_exists only checks pane PRESENCE, so it reports
# that shell "alive"; recovery only respawns endpoints reported dead, and the
# watcher deliberately exempts apprentices from stale-pane detection (an idle
# apprentice pane is healthy by design). A dead-shell apprentice was therefore
# invisible to every existing check and sat dead indefinitely.
#
# The guarantees under test:
#   - fm_backend_agent_state is the detailed owner that distinguishes alive,
#     dead, missing, ambiguous, unreadable, and unverified.
#   - The tmux classifier returns missing only after a readable session
#     inventory omits the exact window, regardless of display-message fallback.
#   - The Herdr classifier preserves the proven husk mapping while separating a
#     missing pane from an existing agent-less pane.
#   - fm_backend_agent_alive preserves the older three-state compatibility view.
#   - bin/fm-bootstrap.sh's apprentice_liveness_sweep recovers only dead or
#     missing endpoints, keeps successful recovery and already-live results
#     silent by default, and reports ambiguous and unreadable targets distinctly.
#   - The sweep honors an existing relaunch pause and says so, pauses at once
#     when the runtime is not installed, and a live probe lifts the pause.
#   - The sweep converges: once an apprentice reads alive, a later run never
#     re-touches it (idempotent by construction, not by remembering what it
#     already did).
#   - The sweep is skipped entirely under FM_BOOTSTRAP_DETECT_ONLY=1 (the
#     read-only session path), matching the other mutating sweeps.
#   - The sweep is naturally scoped to the primary: with no kind=apprentice
#     meta present (an apprentice's own state/ never holds one, since
#     apprentices never spawn apprentices), it is a silent no-op.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

BASE_PATH=${FM_TEST_BASE_PATH:-/usr/bin:/bin:/usr/sbin:/sbin}
fm_git_identity fmtest fmtest@example.com

TMP_ROOT=$(fm_test_tmproot fm-apprentice-liveness)

# --- unit level: fm_backend_tmux_agent_state --------------------------------

# make_probe_tmux <dir> <pane_current_command>: a fake tmux whose
# #{pane_current_command} display-message query answers with the fixed value;
# every other subcommand is a silent no-op success.
make_probe_tmux() {
  local dir=$1 comm=$2 fakebin
  fakebin=$(fm_fakebin "$dir")
  cat > "$fakebin/tmux" <<SH
#!/usr/bin/env bash
set -u
case "\${1:-}" in
  display-message)
    for a in "\$@"; do case "\$a" in *pane_current_command*) printf '%s\n' '$comm'; exit 0 ;; esac; done
    exit 0 ;;
  list-windows) printf '%s\n' win; exit 0 ;;
esac
exit 0
SH
  chmod +x "$fakebin/tmux"
  printf '%s\n' "$fakebin"
}

# make_failed_probe_tmux <dir> <inventory>: missing and present fail the pane
# read, while unreadable returns a misleading fallback node process but fails
# the inventory that must be authoritative.
make_failed_probe_tmux() {
  local dir=$1 inventory=$2 fakebin
  fakebin=$(fm_fakebin "$dir")
  cat > "$fakebin/tmux" <<SH
#!/usr/bin/env bash
set -u
case "\${1:-}" in
  display-message)
    [ '$inventory' = unreadable ] && { printf '%s\n' node; exit 0; }
    exit 1
    ;;
  list-windows)
    case '$inventory' in
      missing) printf '%s\n' main ; exit 0 ;;
      missing-session) printf '%s\n' "can't find session: sess" >&2; exit 1 ;;
      missing-server) printf '%s\n' "no server running on /tmp/tmux-test/default" >&2; exit 1 ;;
      missing-socket) printf '%s\n' "error connecting to /tmp/tmux-test/default (No such file or directory)" >&2; exit 1 ;;
      present) printf '%s\n' fm-sm1 ; exit 0 ;;
      *) printf '%s\n' "permission denied" >&2; exit 1 ;;
    esac
    ;;
esac
exit 1
SH
  chmod +x "$fakebin/tmux"
  printf '%s\n' "$fakebin"
}

test_tmux_agent_state_classifies() {
  local fb out

  for harness in claude codex opencode grok kimi pi pi-signed pi-launcher Pi; do
    fb=$(make_probe_tmux "$TMP_ROOT/tmux-$harness" "$harness")
    out=$(PATH="$fb:$BASE_PATH" bash -c '. "$0/bin/fm-backend.sh"; fm_backend_agent_state tmux sess:win' "$ROOT")
    [ "$out" = alive ] || fail "a live $harness foreground process should classify as alive, got '$out'"
  done

  for shell in zsh bash -zsh; do
    fb=$(make_probe_tmux "$TMP_ROOT/tmux-${shell#-}" "$shell")
    out=$(PATH="$fb:$BASE_PATH" bash -c '. "$0/bin/fm-backend.sh"; fm_backend_agent_state tmux sess:win' "$ROOT")
    [ "$out" = dead ] || fail "a bare $shell foreground process should classify as dead, got '$out'"
  done

  fb=$(make_probe_tmux "$TMP_ROOT/tmux-node" node)
  out=$(PATH="$fb:$BASE_PATH" bash -c '. "$0/bin/fm-backend.sh"; fm_backend_agent_state tmux sess:win' "$ROOT")
  [ "$out" = ambiguous ] || fail "an existing node process should classify as ambiguous, got '$out'"
  [ "$(PATH="$fb:$BASE_PATH" bash -c '. "$0/bin/fm-backend.sh"; fm_backend_agent_alive tmux sess:win' "$ROOT")" = unknown ] \
    || fail "the compatibility view must keep an existing node process unknown"

  fb=$(make_failed_probe_tmux "$TMP_ROOT/tmux-missing" missing)
  out=$(PATH="$fb:$BASE_PATH" bash -c '. "$0/bin/fm-backend.sh"; fm_backend_agent_state tmux sess:fm-sm1' "$ROOT")
  [ "$out" = missing ] || fail "a readable inventory omitting the target should classify as missing, got '$out'"
  [ "$(PATH="$fb:$BASE_PATH" bash -c '. "$0/bin/fm-backend.sh"; fm_backend_agent_alive tmux sess:fm-sm1' "$ROOT")" = dead ] \
    || fail "the compatibility view should treat an authoritatively missing target as dead"

  for inventory in present unreadable; do
    fb=$(make_failed_probe_tmux "$TMP_ROOT/tmux-$inventory" "$inventory")
    out=$(PATH="$fb:$BASE_PATH" bash -c '. "$0/bin/fm-backend.sh"; fm_backend_agent_state tmux sess:fm-sm1' "$ROOT")
    [ "$out" = unreadable ] || fail "a $inventory inventory case should stay unreadable, got '$out'"
  done

  for inventory in missing-session missing-server missing-socket; do
    fb=$(make_failed_probe_tmux "$TMP_ROOT/tmux-$inventory" "$inventory")
    out=$(PATH="$fb:$BASE_PATH" bash -c '. "$0/bin/fm-backend.sh"; fm_backend_agent_state tmux sess:fm-sm1' "$ROOT")
    [ "$out" = missing ] || fail "a confirmed $inventory inventory failure should classify as missing, got '$out'"
  done

  pass "fm_backend_tmux_agent_state: separates live, dead, missing, ambiguous, and unreadable"
}

test_tmux_agent_state_rejects_malformed_targets_before_probe() {
  local fakebin marker target out
  fakebin=$(fm_fakebin "$TMP_ROOT/tmux-malformed")
  marker="$TMP_ROOT/tmux-malformed-called"
  cat > "$fakebin/tmux" <<'SH'
#!/usr/bin/env bash
printf 'called\n' > "$FM_TEST_TMUX_MARKER"
printf 'bash\n'
SH
  chmod +x "$fakebin/tmux"

  for target in sess sess: :win sess:win:extra; do
    out=$(PATH="$fakebin:$BASE_PATH" FM_TEST_TMUX_MARKER="$marker" \
      bash -c '. "$0/bin/fm-backend.sh"; fm_backend_agent_state tmux "$1"' "$ROOT" "$target")
    [ "$out" = unreadable ] || fail "malformed tmux target '$target' should classify as unreadable, got '$out'"
    [ ! -e "$marker" ] || fail "malformed tmux target '$target' invoked tmux"
  done

  pass "fm_backend_tmux_agent_state: rejects malformed targets before probing tmux"
}

# --- unit level: fm_backend_herdr_agent_state -------------------------------

test_herdr_agent_state_preserves_husk_classifier() {
  local pane_state expected out

  # Pin the session server as running so an installed herdr on the host
  # cannot turn the unknown row into a stopped-server `missing`.
  for row in 'dead missing' 'no-agent dead' 'live alive' 'unknown unreadable'; do
    pane_state=${row%% *}
    expected=${row#* }
    out=$(FM_TEST_PANE_STATE="$pane_state" bash -c '. "$0/bin/backends/herdr.sh"; fm_backend_herdr_pane_agent_state() { printf "%s" "$FM_TEST_PANE_STATE"; }; fm_backend_herdr_server_running_state() { printf running; }; fm_backend_herdr_agent_state "sess:p1"' "$ROOT")
    [ "$out" = "$expected" ] || fail "Herdr pane state $pane_state should map to $expected, got '$out'"
  done

  out=$(bash -c '. "$0/bin/backends/herdr.sh"; fm_backend_herdr_agent_state "no-colon-target"' "$ROOT")
  [ "$out" = unreadable ] || fail "an unparseable Herdr target should classify as unreadable, got '$out'"

  out=$(bash -c '. "$0/bin/backends/herdr.sh"; fm_backend_herdr_pane_agent_state() { printf "no-agent"; }; fm_backend_herdr_agent_alive "sess:p1"' "$ROOT")
  [ "$out" = dead ] || fail "the Herdr compatibility view should keep a no-agent husk dead, got '$out'"

  pass "fm_backend_herdr_agent_state: preserves missing/no-agent/live/unknown husk behavior"
}

# --- unit level: the generic dispatchers ------------------------------------

test_agent_state_dispatcher_and_compatibility() {
  local fb out

  fb=$(make_probe_tmux "$TMP_ROOT/dispatch-tmux" claude)
  out=$(PATH="$fb:$BASE_PATH" bash -c '. "$0/bin/fm-backend.sh"; fm_backend_agent_state tmux sess:win' "$ROOT")
  [ "$out" = alive ] || fail "detailed dispatcher should route tmux, got '$out'"

  out=$(bash -c '. "$0/bin/fm-backend.sh"; fm_backend_source herdr; fm_backend_herdr_pane_agent_state() { printf "live"; }; fm_backend_agent_state herdr sess:p1' "$ROOT")
  [ "$out" = alive ] || fail "detailed dispatcher should route Herdr, got '$out'"

  out=$(bash -c '. "$0/bin/fm-backend.sh"; fm_backend_agent_state zellij sess:7' "$ROOT")
  [ "$out" = unverified ] || fail "Zellij should remain unverified, got '$out'"
  out=$(bash -c '. "$0/bin/fm-backend.sh"; fm_backend_agent_alive zellij sess:7' "$ROOT")
  [ "$out" = unknown ] || fail "the compatibility dispatcher should map unverified to unknown, got '$out'"

  pass "fm_backend_agent_state: routes tmux/Herdr and keeps Zellij unverified"
}

# --- sweep level: bin/fm-bootstrap.sh's apprentice_liveness_sweep -----------

# make_toolchain <dir>: the fixed set of stubs bin/fm-bootstrap.sh's read-only
# diagnostics need to stay quiet (mirrors tests/fm-apprentice-sync.test.sh's
# make_fake_toolchain), MINUS tmux - callers add their own controllable tmux.
make_toolchain() {
  local dir=$1 fakebin
  fakebin=$(fm_fakebin "$dir")
  # claude stands in for the default mates' installed runtime; BASE_PATH
  # never carries the real one.
  fm_fake_exit0 "$fakebin" node chrome-devtools-axi pi-signed claude
  fm_fake_version_tool "$fakebin" lavish-axi FM_FAKE_LAVISH_AXI_VERSION 0.1.80
  cat > "$fakebin/gh-axi" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = --version ]; then
  printf '%s\n' '0.1.29'
  exit 0
fi
exit 0
SH
  chmod +x "$fakebin/gh-axi"
  cat > "$fakebin/gh" <<'SH'
#!/usr/bin/env bash
exit 0
SH
  chmod +x "$fakebin/gh"
  cat > "$fakebin/treehouse" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = --version ]; then
  printf '%s\n' "${FM_FAKE_TREEHOUSE_VERSION:-treehouse version v3.1.8 (fake)}"
  exit 0
fi
if [ "${1:-}" = get ] && [ "${2:-}" = --help ]; then
  printf '%s\n' 'Usage: treehouse get [--lease] [--root <dir>]'
fi
exit 0
SH
  chmod +x "$fakebin/treehouse"
  cat > "$fakebin/no-mistakes" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = --version ]; then
  printf '%s\n' 'no-mistakes version v1.46.0 (fake)'
  exit 0
fi
exit 0
SH
  chmod +x "$fakebin/no-mistakes"
  cat > "$fakebin/tasks-axi" <<'SH'
#!/usr/bin/env bash
case "${1:-} ${2:-}" in
  "--version ") printf '%s\n' '0.2.6' ;;
  "update --help") printf '%s\n' 'usage: tasks-axi update <id> [flags]' '  --archive-body' ;;
  "mv --help") printf '%s\n' 'usage: tasks-axi mv <id> [<id>...] --to <path-or-dir>' ;;
esac
exit 0
SH
  chmod +x "$fakebin/tasks-axi"
  cat > "$fakebin/quota-axi" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = --version ]; then
  printf '%s\n' '0.1.51'
  exit 0
fi
exit 0
SH
  chmod +x "$fakebin/quota-axi"
  printf '%s\n' "$fakebin"
}

# make_liveness_tmux <dir>: a controllable tmux stub. FM_TEST_PANE_CMD may be
# a foreground command, `missing` (readable inventory omits the window), or
# `unreadable` (both pane and inventory reads fail). FM_TEST_PANE_SCREEN names
# a file the pane shows.
make_liveness_tmux() {
  local dir=$1 fakebin
  fakebin=$(fm_fakebin "$dir")
  cat > "$fakebin/tmux" <<'SH'
#!/usr/bin/env bash
set -u
mode=${FM_TEST_PANE_CMD:-zsh}
windows="${FM_TMUX_CALL_LOG:?}.windows"
case "${1:-}" in
  capture-pane)
    [ -z "${FM_TEST_PANE_SCREEN:-}" ] || cat "$FM_TEST_PANE_SCREEN"
    exit 0 ;;
  send-keys)
    if [ -n "${FM_FAKE_LAUNCH_LOG:-}" ]; then
      for arg in "$@"; do
        case "$arg" in
          ". '"*"'") staged=${arg#". '"}; staged=${staged%"'"}; [ ! -f "$staged" ] || cat "$staged" >> "$FM_FAKE_LAUNCH_LOG" ;;
          *'encode launch-brief'*|*'Pondorb operational input waiting: read'*) printf '%s\n' "$arg" >> "$FM_FAKE_LAUNCH_LOG" ;;
        esac
      done
    fi
    exit 0 ;;
  display-message)
    for a in "$@"; do
      case "$a" in
        *pane_current_command*)
          case "$mode" in
            missing) printf '%s\n' node; exit 0 ;;
            unreadable) exit 1 ;;
            *) printf '%s\n' "$mode"; exit 0 ;;
          esac
          ;;
      esac
    done
    exit 0
    ;;
  list-windows)
    case "$mode" in
      missing)
        printf '%s\n' main
        [ ! -s "$windows" ] || cat "$windows"
        exit 0 ;;
      unreadable) exit 1 ;;
      *)
        [ -e "${FM_TMUX_CALL_LOG:?}.killed" ] || printf '%s\n' fm-sm1
        [ ! -s "$windows" ] || cat "$windows"
        exit 0 ;;
    esac
    ;;
  new-window|kill-window)
    printf '%s\n' "$*" >> "${FM_TMUX_CALL_LOG:?}"
    [ "${FM_TEST_FAIL_KILL:-0}" = 1 ] && [ "${1:-}" = kill-window ] && exit 1
    if [ "${1:-}" = new-window ] && [ -n "${FM_TEST_NEW_WINDOW_PAUSE:-}" ]; then
      sleep "$FM_TEST_NEW_WINDOW_PAUSE"
    fi
    if [ "${1:-}" = new-window ]; then
      name=
      previous=
      for arg in "$@"; do
        [ "$previous" = -n ] && name=$arg
        previous=$arg
      done
      grep -Fqx -- "$name" "$windows" 2>/dev/null || printf '%s\n' "$name" >> "$windows"
    fi
    [ "${1:-}" = kill-window ] && : > "${FM_TMUX_CALL_LOG}.killed"
    [ "${FM_TEST_FAIL_NEW_WINDOW:-0}" = 1 ] && [ "${1:-}" = new-window ] && exit 1
    [ "${1:-}" = new-window ] && rm -f "${FM_TMUX_CALL_LOG}.killed"
    exit 0
    ;;
  has-session) exit 0 ;;
esac
exit 0
SH
  chmod +x "$fakebin/tmux"
  printf '%s\n' "$fakebin"
}

# new_world <name>: a scratch pondorb HOME (state/, watcher beacon, pinned
# harness) with no kind=apprentice meta yet. FM_ROOT is left to resolve
# naturally to the real checkout under test ($ROOT), exactly as production
# always has it - this sweep's own fm-spawn.sh invocation resolves the
# apprentice harness through $FM_ROOT/bin/fm-harness.sh, which only exists in
# the real tree. The harness is pinned because ambient own-harness detection is
# environment-dependent: interactive harness sessions expose markers or parent
# process names, while a plain pipeline shell can fall through to "unknown",
# which has no fm-spawn.sh launch template.
new_world() {
  local name=$1 w
  w="$TMP_ROOT/$name"
  mkdir -p "$w/home/state" "$w/home/config"
  touch "$w/home/state/.last-watcher-beat"
  printf 'codex\n' > "$w/home/config/coven-harness"
  printf '%s\n' "$w"
}

# add_sm_home <w> <id> <window>: a plain (non-git) apprentice home - the
# probe/respawn machinery under test never requires the home to be a real
# worktree; a non-git home just makes the unrelated fast-forward sweep log a
# harmless "not a git repo" skip.
add_sm_home() {
  local w=$1 id=$2 window=$3 harness=${4:-claude}
  local home="$w/$id"
  mkdir -p "$home/bin" "$home/data" "$home/state" "$home/config" "$home/projects"
  printf '%s\n' "$id" > "$home/.fm-apprentice-home"
  printf '# Pondorb\n' > "$home/AGENTS.md"
  printf 'charter\n' > "$home/data/charter.md"
  printf '%s\n' 'projects/' 'state/' 'data/' 'config/' '.no-mistakes/' > "$home/.gitignore"
  git -C "$home" init -q -b main
  {
    printf 'window=%s\n' "$window"
    printf 'kind=apprentice\n'
    printf 'harness=%s\n' "$harness"
    printf 'home=%s\n' "$home"
  } > "$w/home/state/$id.meta"
}

run_bootstrap() {  # <fakebin> <home> <pane-cmd> <call-log> [extra env...] -> stdout
  local fb=$1 home=$2 cmd=$3 log=$4; shift 4
  PATH="$fb:$BASE_PATH" TMUX='' FM_BACKEND=tmux FM_HOME="$home" \
    FM_TEST_PANE_CMD="$cmd" FM_TMUX_CALL_LOG="$log" \
    env "$@" "$ROOT/bin/fm-bootstrap.sh" 2>&1
}

test_sweep_respawns_confirmed_dead_apprentice() {
  local w fb tmuxfb log out
  w=$(new_world sweep-dead)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" zsh "$log")

  assert_not_contains "$out" "APPRENTICE_LIVENESS: apprentice sm1: respawned" \
    "a successfully respawned apprentice should be handled silently"
  assert_contains "$(cat "$log")" "kill-window -t =pondorb:=fm-sm1" \
    "the stale endpoint must be killed before respawn (tmux refuses a same-named window over a live one)"
  assert_contains "$(cat "$log")" "new-window" \
    "a confirmed-dead apprentice should actually be relaunched"
  assert_grep 'relaunched' "$w/home/state/.apprentice-relaunch-sm1" \
    "the shared library did not leave the durable per-mate relaunch record"
  pass "sweep: a confirmed-dead apprentice endpoint is killed and respawned"
}

# FM_CLAUDE_START_POLLS=0 (tests/lib.sh) leaves every Claude start unconfirmed.
test_relaunch_reports_carry_an_unconfirmed_claude_start() {
  local w fb tmuxfb log out line
  w=$(new_world sweep-unconfirmed)
  printf 'claude\n' > "$w/home/config/coven-harness"
  mkdir -p "$w/user-home"
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  fm_fake_exit0 "$tmuxfb" claude
  log="$w/calls.log"; : > "$log"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" zsh "$log" HOME="$w/user-home" CLAUDE_CONFIG_DIR=)
  assert_contains "$out" 'BOOTSTRAP_INFO: apprentice sm1 relaunched after ' \
    "session start did not report the relaunch the warning belongs to"
  [ "$(printf '%s\n' "$out" | grep -c '^warning: the start of sm1 could not be confirmed')" -eq 1 ] \
    || fail "session start dropped the unconfirmed start: $out"
  assert_not_contains "$out" "spawned sm1" "session start carried more than the warning line"
  assert_grep 'relaunched' "$w/home/state/.apprentice-relaunch-sm1" \
    "an unconfirmed start must still count as relaunched"

  w=$(new_world watch-unconfirmed)
  printf 'claude\n' > "$w/home/config/coven-harness"
  mkdir -p "$w/user-home" "$w/home/data"
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  fm_fake_exit0 "$tmuxfb" claude
  log="$w/calls.log"; : > "$log"
  out=$(PATH="$tmuxfb:$fb:$BASE_PATH" TMUX='' FM_BACKEND=tmux FM_HOME="$w/home" HOME="$w/user-home" \
    CLAUDE_CONFIG_DIR='' FM_TEST_PANE_CMD=zsh FM_TMUX_CALL_LOG="$log" FM_APPRENTICE_LIVENESS_SECS=1 \
    FM_POLL=1 FM_SIGNAL_GRACE=0 FM_CHECK_INTERVAL=999999 FM_HEARTBEAT=999999 \
    timeout 60 "$ROOT/bin/fm-watch.sh" 2>&1) || true
  line=$(printf '%s\n' "$out" | grep 'check: apprentice sm1 auto-relaunched after ') \
    || fail "the watcher reported no relaunch: $out"
  assert_contains "$line" "warning: the start of sm1 could not be confirmed" \
    "the watcher reported the relaunch without the warning"
  assert_not_contains "$out" "spawned sm1" "the watcher carried more than the warning line"
  pass "relaunch reports: session start and the watcher carry an unconfirmed Claude start"
}

test_sweep_respawns_on_the_recorded_backend() {
  local w fb tmuxfb log out
  w=$(new_world sweep-pinned-backend)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"

  # The home now selects hc for new spawns; the dead mate is recorded on tmux.
  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" zsh "$log" FM_BACKEND=hc)

  assert_not_contains "$out" "APPRENTICE_LIVENESS: apprentice sm1:" \
    "the respawn should succeed on the recorded backend: $out"
  assert_contains "$(cat "$log")" "new-window" \
    "the respawn must land on the backend the mate is recorded on, not the configured default"
  assert_no_grep 'backend=hc' "$w/home/state/sm1.meta" \
    "the respawned record must stay on its recorded backend"
  pass "sweep: a dead apprentice respawns on its recorded backend, not a changed default"
}

# make_liveness_hc <dir>: a stateful hc stub. Each terminal is <dir>/hc/<t>.json;
# `run` records a live terminal with its --cwd and --label arguments, `ls`
# lists live terminals matching every --label, `kill` finishes one, and `rm`
# removes it. Every call is logged to <dir>/hc/calls.log.
make_liveness_hc() {
  local dir=$1 fakebin
  fakebin=$(fm_fakebin "$dir")
  mkdir -p "$dir/hc"
  cat > "$fakebin/hc" <<'SH'
#!/usr/bin/env bash
set -u
D=${FM_FAKE_HC_DIR:?}
printf '%s\n' "$*" >> "$D/calls.log"
cmd=${1:-}
last=
for a in "$@"; do last=$a; done
labels='{}' cwd= prev=
for a in "$@"; do
  case "$prev" in
    --label) labels=$(jq -c --arg kv "$a" '. + {($kv | split("=")[0]): ($kv | split("=")[1:] | join("="))}' <<<"$labels") ;;
    --cwd) cwd=$a ;;
  esac
  prev=$a
done
case "$cmd" in
  --version) printf 'hc 0.1.23\n' ;;
  server) printf '{"live":0}\n' ;;
  connect) IFS= read -r _ || true; printf '{"jsonrpc":"2.0","id":1,"result":{"generation":1}}\n' ;;
  ls)
    cat "$D"/t*.json 2>/dev/null | jq -s --argjson want "$labels" \
      '{terminals: [.[] | select(.state == "live") | select(.labels | contains($want))]}'
    ;;
  run)
    n=$(cat "$D/next" 2>/dev/null || echo 2)
    printf '%s\n' "$((n + 1))" > "$D/next"
    jq -n --arg a "t$n" --arg c "$cwd" --argjson l "$labels" \
      '{address: $a, state: "live", labels: $l, cwd: $c, foreground: {name: "bash", argv: ["bash"], cwd: $c, pid: 1}}' > "$D/t$n.json"
    printf '{"address":"t%s"}\n' "$n"
    ;;
  get)
    [ -f "$D/$last.json" ] || { printf '{"error":{"kind":"not_found"}}\n' >&2; exit 3; }
    cat "$D/$last.json"
    ;;
  kill) jq '.state = "finished"' "$D/$last.json" > "$D/$last.tmp" && mv "$D/$last.tmp" "$D/$last.json"; printf '{}\n' ;;
  rm) rm -f "$D/$last.json"; printf '{}\n' ;;
  send) printf '{"started":true,"wait":{"status":"working"}}\n' ;;
  read) printf '\n' ;;
  *) printf '{}\n' ;;
esac
SH
  chmod +x "$fakebin/hc"
  printf '%s\n' "$fakebin"
}

# An hc apprentice whose terminal finished reads missing. The respawn removes
# that finished terminal, so the app shows no dead tab beside the replacement,
# and opens the replacement in the apprentice home, labeled as this home's task
# and grouped in the apprentice home's own space.
test_sweep_respawns_finished_hc_apprentice_in_its_home() {
  local w fb hcfb out home primary_tag mate_tag t2
  w=$(new_world sweep-hc)
  home="$w/sm1"
  add_sm_home "$w" sm1 fmt:t1
  fb=$(make_toolchain "$w"); hcfb=$(make_liveness_hc "$w")
  primary_tag=$(FM_HOME="$w/home" bash -c '. "$1/bin/fm-backend.sh"; fm_backend_source hc; fm_backend_hometag' _ "$ROOT")
  mate_tag=$(unset FM_ROOT_OVERRIDE; FM_HOME="$home" FM_ROOT="$home" \
    bash -c '. "$1/bin/fm-backend.sh"; fm_backend_source hc; fm_backend_hometag' _ "$ROOT")
  [ -n "$primary_tag" ] && [ -n "$mate_tag" ] || fail "could not resolve the home tags"
  {
    printf 'backend=hc\nendpoint_task_id=sm1\nhc_session=fmt\nhc_terminal=t1\n'
  } >> "$w/home/state/sm1.meta"
  jq -n --arg h "$primary_tag" '{address: "t1", state: "finished", labels: {"pondorb.task": "fm-sm1", "pondorb.home": $h}}' > "$w/hc/t1.json"

  out=$(run_bootstrap "$hcfb:$fb" "$w/home" zsh "$w/unused.log" \
    FM_FAKE_HC_DIR="$w/hc" FM_HC_BIN="$hcfb/hc" HC_SESSION=fmt FM_HC_SOCKET="$w/fmt.sock")

  assert_not_contains "$out" "APPRENTICE_LIVENESS: apprentice sm1:" "the hc respawn should succeed silently: $out"
  assert_contains "$(cat "$w/hc/calls.log")" "rm --json t1" "the finished terminal must be removed before the respawn"
  [ ! -e "$w/hc/t1.json" ] || fail "the finished apprentice terminal is still listed"
  t2="$w/hc/t2.json"
  [ -f "$t2" ] || fail "the respawn did not open a new hc terminal: $(cat "$w/hc/calls.log")"
  assert_equals "$(jq -r .cwd "$t2")" "$home" "the apprentice terminal must start in the apprentice home"
  assert_equals "$(jq -r '.labels["pondorb.home"]' "$t2")" "$primary_tag" "the terminal is labeled as the launching home's task"
  assert_equals "$(jq -r '.labels["pondorb.task"]' "$t2")" fm-sm1 "the terminal carries the apprentice's task label"
  assert_equals "$(jq -r '.labels["herdr.space"]' "$t2")" "fm-$mate_tag" "the apprentice sits in its own home's Herdr app space"
  assert_equals "$(sed -n 's/^window=//p' "$w/home/state/sm1.meta")" fmt:t2 "the respawned record must name the new terminal"
  assert_equals "$(sed -n 's/^backend=//p' "$w/home/state/sm1.meta")" hc "the respawn must stay on hc"
  assert_equals "$(sed -n 's/^hc_socket=//p' "$w/home/state/sm1.meta")" "$w/fmt.sock" "the record must name the core socket"
  pass "sweep: a finished hc apprentice terminal is removed and the apprentice respawns in its home on hc"
}

test_sweep_recovers_the_durable_apprentice_account() {
  local w fb tmuxfb log out
  w=$(new_world sweep-account)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  mkdir -p "$w/home/config/apprentice-accounts/sm1" "$w/mate-account" "$w/primary-account" "$w/user-home"
  printf 'claude\n' > "$w/home/config/apprentice-harness"
  printf '%s\n' "$w/primary-account" > "$w/home/config/claude-account"
  printf '%s\n' "$w/mate-account" > "$w/home/config/apprentice-accounts/sm1/claude-account"
  : > "$w/mate-account/.credentials.json"
  cat > "$fb/claude" <<'SH'
#!/usr/bin/env bash
[ "${1:-}" = auth ] && [ "${2:-}" = status ] || exit 0
[ -f "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.credentials.json" ]
SH
  chmod +x "$fb/claude"
  log="$w/calls.log"; : > "$log"
  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" zsh "$log" \
    HOME="$w/user-home" CLAUDE_CONFIG_DIR="$w/ambient-account" FM_FAKE_LAUNCH_LOG="$w/launch.log")
  assert_not_contains "$out" 'APPRENTICE_LIVENESS: apprentice sm1:' "account recovery should succeed: $out"
  assert_grep 'relaunched' "$w/home/state/.apprentice-relaunch-sm1" "recovery must finish"
  assert_grep "account=$w/mate-account" "$w/home/state/sm1.meta" "recovery must record the configured mate account"
  assert_grep "CLAUDE_CONFIG_DIR='$w/mate-account'" "$w/launch.log" "recovery must launch on the durable mate pin, not the ambient account"
  pass "sweep: apprentice recovery resolves its durable account despite a different ambient login"
}

test_sweep_serializes_distinct_apprentice_relaunches() {
  local w fb tmuxfb log out id
  w=$(new_world sweep-concurrent-relaunch)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  add_sm_home "$w" sm2 pondorb:fm-sm2
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"

  # Keep the first fresh spawn inside new-window with its task-set lock held.
  # A parallel sweep races the second spawn into that lock and loses it.
  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" missing "$log" FM_TEST_NEW_WINDOW_PAUSE=2)

  assert_not_contains "$out" 'APPRENTICE_LIVENESS: apprentice sm' \
    "both distinct mates should relaunch without task-set contention"
  for id in sm1 sm2; do
    assert_grep 'relaunched' "$w/home/state/.apprentice-relaunch-$id" \
      "$id did not complete its relaunch"
  done
  [ "$(grep -c '^new-window ' "$log")" -eq 2 ] \
    || fail "both mates should reach a fresh spawn: $(cat "$log")"
  pass "sweep: distinct apprentice relaunches serialize across the task-set lock"
}

# The T3-only close refusal (fm_apprentice_liveness_relaunch) must leave every
# other backend on its existing best-effort kill: a tmux close that fails is
# still followed by the guarded spawn, exactly as before.
test_sweep_keeps_tmux_best_effort_kill_when_close_fails() {
  local w fb tmuxfb log out
  w=$(new_world sweep-dead-close-fails)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" zsh "$log" FM_TEST_FAIL_KILL=1)

  assert_contains "$(cat "$log")" "kill-window -t =pondorb:=fm-sm1" "the close is attempted"
  assert_not_contains "$out" "could not prove the old" "a non-T3 close failure must not take the T3-only refusal path"
  assert_contains "$out" "APPRENTICE_LIVENESS: apprentice sm1: respawn failed after confirmed agent absence on existing endpoint" \
    "the guarded spawn still runs after a failed tmux close, as before"
  pass "sweep: a tmux apprentice whose close fails keeps the existing best-effort kill and guarded spawn"
}

test_sweep_skips_mate_whose_liveness_lock_is_held() {
  local w fb tmuxfb log out holder i=0
  w=$(new_world sweep-lock-held)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"

  # A concurrent liveness episode (the watcher's tick) owns the per-mate lock;
  # the sweep must skip rather than probe or relaunch a moving target.
  ( STATE="$w/home/state" bash -c \
      '. "$1" && fm_lock_acquire_wait "$2" && sleep 30' \
      _ "$ROOT/bin/fm-wake-lib.sh" "$w/home/state/.apprentice-liveness-sm1.lock" ) &
  holder=$!
  while [ ! -d "$w/home/state/.apprentice-liveness-sm1.lock" ] && [ "$i" -lt 100 ]; do
    sleep 0.05
    i=$((i + 1))
  done
  [ -d "$w/home/state/.apprentice-liveness-sm1.lock" ] || fail "the fixture never acquired the liveness lock"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" zsh "$log")

  assert_contains "$out" "APPRENTICE_LIVENESS: apprentice sm1: skipped: another liveness check is already in progress" \
    "a mate under an active liveness lock should be skipped, not probed"
  [ ! -s "$log" ] || fail "a locked mate must never be killed or respawned: $(cat "$log")"
  kill "$holder" 2>/dev/null || true
  wait "$holder" 2>/dev/null || true
  pass "sweep: a mate mid-episode under the shared liveness lock is skipped entirely"
}

test_relaunch_waits_for_other_mates_relaunch_lock() {
  local w fb tmuxfb log out holder i=0 lock
  w=$(new_world sweep-relaunch-lock-held)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"
  lock="$w/home/state/.apprentice-relaunch.lock"

  ( STATE="$w/home/state" bash -c \
      '. "$1" && fm_lock_try_acquire "$2" && trap '\''fm_lock_release "$2"'\'' EXIT && sleep 5' \
      _ "$ROOT/bin/fm-wake-lib.sh" "$lock" ) &
  holder=$!
  while [ ! -e "$lock" ] && [ "$i" -lt 100 ]; do
    sleep 0.05
    i=$((i + 1))
  done
  [ -e "$lock" ] || fail "the fixture never acquired the per-home relaunch lock"

  out=$(PATH="$tmuxfb:$fb:$BASE_PATH" FM_HOME="$w/home" FM_BACKEND=tmux \
    FM_ROOT="$ROOT" FM_TEST_PANE_CMD=zsh FM_TMUX_CALL_LOG="$log" \
    STATE="$w/home/state" bash -c '
      . "$1/bin/fm-apprentice-liveness-lib.sh"
      fm_apprentice_liveness_probe "$2" sm1 poll
      rc=0
      fm_apprentice_liveness_relaunch "$2" sm1 1 || rc=$?
      printf "rc=%s status=%s reason=%s\n" "$rc" "$FM_SM_LIVE_STATUS" "$FM_SM_LIVE_REASON"
    ' _ "$ROOT" "$w/home/state/sm1.meta")
  kill "$holder" 2>/dev/null || true
  wait "$holder" 2>/dev/null || true

  assert_contains "$out" "rc=1 status=skipped" \
    "a relaunch blocked on another mate must return a skipped failure"
  assert_contains "$out" "another apprentice relaunch still owns the per-home relaunch lock after 1s" \
    "a liveness relaunch must bound its lock wait by the spawn timeout"
  [ ! -e "$w/home/state/.apprentice-relaunch-sm1" ] \
    || fail "a relaunch blocked on another mate was counted as an attempt"
  [ ! -s "$log" ] || fail "a blocked relaunch touched the endpoint: $(cat "$log")"
  pass "relaunch: the spawn timeout bounds the lock wait before touching the endpoint"
}

test_sweep_refuses_relaunch_on_ledger_errors() {
  local w fb tmuxfb log out mode ledger word
  if [ "$(id -u)" -eq 0 ]; then
    pass "sweep: ledger permission errors skipped (root ignores file modes)"
    return 0
  fi
  for mode in 200 444; do
    case "$mode" in 200) word=unreadable ;; *) word=unwritable ;; esac
    w=$(new_world "sweep-ledger-$mode")
    add_sm_home "$w" sm1 pondorb:fm-sm1
    fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
    log="$w/calls.log"; : > "$log"
    ledger="$w/home/state/.apprentice-relaunch-sm1"
    : > "$ledger"
    chmod "$mode" "$ledger"

    out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" zsh "$log")
    chmod 644 "$ledger"

    assert_contains "$out" "APPRENTICE_LIVENESS: apprentice sm1: skipped: relaunch ledger $ledger is $word" \
      "a mode-$mode relaunch ledger should skip the relaunch with its reason"
    [ ! -s "$log" ] || fail "a mode-$mode relaunch ledger still killed or spawned: $(cat "$log")"
    [ ! -s "$ledger" ] || fail "a mode-$mode ledger gained rows: $(cat "$ledger")"
  done
  pass "sweep: an unreadable or unwritable relaunch ledger refuses to kill or spawn"
}

test_sweep_leaves_alive_apprentice_untouched() {
  local w fb tmuxfb log out
  w=$(new_world sweep-alive)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" claude "$log")

  assert_not_contains "$out" "APPRENTICE_LIVENESS: apprentice sm1: already-live" \
    "an already-live apprentice should be handled silently"
  [ ! -s "$log" ] || fail "an already-live apprentice must never be killed or respawned: $(cat "$log")"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" claude "$log" FM_BOOTSTRAP_VERBOSE_FACTS=1)
  assert_contains "$out" "BOOTSTRAP_INFO: apprentice sm1 already live (backend=tmux)" \
    "verbose diagnostics should identify the already-live outcome"
  [ ! -s "$log" ] || fail "verbose reporting must not touch an already-live apprentice: $(cat "$log")"
  pass "sweep: an already-live apprentice is untouched and distinguishable in verbose diagnostics"
}

# A stop made on purpose (bin/fm-control.sh exit leaves state/<id>.control-parked)
# is not a crash: the sweep leaves a dead or missing endpoint under that record
# stopped and silent, an explicit fm-spawn --apprentice drops the record, and a
# crash of that relaunched agent is recovered exactly as before.
test_sweep_leaves_deliberately_stopped_apprentice_stopped() {
  local w fb tmuxfb log out park
  w=$(new_world sweep-parked)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"
  park="$w/home/state/sm1.control-parked"
  printf 'parked_at=1 outcome=stopped\n' > "$park"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" zsh "$log")
  assert_not_contains "$out" "APPRENTICE_LIVENESS: apprentice sm1" \
    "a deliberately stopped apprentice must raise no liveness line: $out"
  [ ! -s "$log" ] || fail "a deliberately stopped apprentice was killed or relaunched: $(cat "$log")"
  assert_absent "$w/home/state/.apprentice-relaunch-sm1" \
    "a deliberately stopped apprentice must not spend a relaunch attempt"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" missing "$log" FM_BOOTSTRAP_VERBOSE_FACTS=1)
  assert_contains "$out" "BOOTSTRAP_INFO: apprentice sm1 stopped on purpose" \
    "verbose diagnostics should name the deliberate stop: $out"
  [ ! -s "$log" ] || fail "a missing endpoint under a deliberate stop was relaunched: $(cat "$log")"
  [ -e "$park" ] || fail "the sweep dropped the deliberate-stop record"

  out=$(PATH="$tmuxfb:$fb:$BASE_PATH" TMUX='' FM_BACKEND=tmux FM_HOME="$w/home" \
    FM_TEST_PANE_CMD=missing FM_TMUX_CALL_LOG="$log" FM_SPAWN_NO_GUARD=1 \
    "$ROOT/bin/fm-spawn.sh" sm1 --apprentice --backend tmux 2>&1) \
    || fail "the explicit apprentice launch failed: $out"
  assert_absent "$park" "an explicit apprentice launch must drop the deliberate-stop record"
  assert_contains "$(cat "$log")" "new-window" "the explicit launch did not start the apprentice"

  # The relaunched agent then crashes: its window remains with a bare shell.
  : > "$log"; rm -f "$log.windows" "$log.killed"
  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" zsh "$log")
  assert_contains "$(cat "$log")" "new-window" \
    "a crash after the explicit launch must be relaunched, not kept down by the old stop: $out"
  assert_grep 'relaunched' "$w/home/state/.apprentice-relaunch-sm1" \
    "the crash relaunch was not ledgered"
  pass "sweep: a deliberately stopped apprentice stays stopped until an explicit launch"
}

# A stop keeps its pane, and a fresh spawn refuses to open a second one under
# the same name. That refused launch started nothing, so the stop still stands.
test_refused_launch_keeps_the_stop_record() {
  local w fb tmuxfb log out park
  w=$(new_world refused-launch)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"
  park="$w/home/state/sm1.control-parked"
  printf 'parked_at=1 outcome=stopped\n' > "$park"

  if out=$(PATH="$tmuxfb:$fb:$BASE_PATH" TMUX='' FM_BACKEND=tmux FM_HOME="$w/home" \
    FM_TEST_PANE_CMD=zsh FM_TMUX_CALL_LOG="$log" FM_SPAWN_NO_GUARD=1 \
    "$ROOT/bin/fm-spawn.sh" sm1 --apprentice --backend tmux 2>&1); then
    fail "precondition: a launch beside the stopped pane should be refused: $out"
  fi
  assert_contains "$out" "already exists" "the launch was refused for another reason"
  assert_grep 'outcome=stopped' "$park" "a refused launch dropped the deliberate-stop record"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" zsh "$log" FM_BOOTSTRAP_VERBOSE_FACTS=1)
  [ ! -s "$log" ] || fail "the sweep restarted a stopped apprentice after a refused launch: $(cat "$log")"
  assert_contains "$out" "bin/fm-control.sh sm1 relaunch" \
    "the stop notice should name the launch that reuses the existing pane: $out"
  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" missing "$log" FM_BOOTSTRAP_VERBOSE_FACTS=1)
  assert_contains "$out" "bin/fm-spawn.sh sm1 --apprentice" \
    "the stop notice should name the launch that replaces a missing pane: $out"
  pass "spawn: a refused apprentice launch leaves the deliberate stop on record"
}

# A record beside an apprentice that is running again describes a stop that is
# over (an older version's automatic relaunch, or a restart by hand, left it).
test_check_ends_the_stop_of_a_running_apprentice() {
  local w fb tmuxfb log out park
  w=$(new_world sweep-leftover-record)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"
  park="$w/home/state/sm1.control-parked"
  printf 'parked_at=1 outcome=stopped\n' > "$park"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" claude "$log")
  assert_absent "$park" "a check that read the apprentice alive kept its old stop record: $out"
  assert_not_contains "$out" "APPRENTICE_LIVENESS: apprentice sm1" "ending an old stop should be silent"
  [ ! -s "$log" ] || fail "ending an old stop touched the live endpoint: $(cat "$log")"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" zsh "$log")
  assert_contains "$(cat "$log")" "new-window" "the next crash was not recovered: $out"
  pass "sweep: a running apprentice's leftover stop record is dropped and its next crash is recovered"
}

test_inconclusive_check_keeps_the_stop_record() {
  local w fb tmuxfb log park command
  w=$(new_world sweep-record-inconclusive)
  add_sm_home "$w" sm1 pondorb:fm-sm1 pi
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"
  park="$w/home/state/sm1.control-parked"
  printf 'parked_at=1 outcome=stopped\n' > "$park"
  for command in node unreadable; do
    run_bootstrap "$tmuxfb:$fb" "$w/home" "$command" "$log" > "$w/out"
    assert_grep 'APPRENTICE_LIVENESS: apprentice sm1: skipped:' "$w/out" \
      "precondition: a '$command' endpoint should be inconclusive"
    assert_grep 'parked_at=1 outcome=stopped' "$park" "an inconclusive '$command' reading dropped the stop record"
  done
  pass "sweep: an ambiguous or unreadable endpoint keeps the stop record"
}

test_unremovable_stop_record_keeps_the_alive_verdict() {
  local w fb tmuxfb log out
  w=$(new_world sweep-record-stuck)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"
  mkdir "$w/home/state/sm1.control-parked"
  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" claude "$log" FM_BOOTSTRAP_VERBOSE_FACTS=1)
  assert_contains "$out" "BOOTSTRAP_INFO: apprentice sm1 already live (backend=tmux); its old deliberate-stop record" \
    "the live fact should name the record that could not be removed: $out"
  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" claude "$log")
  assert_not_contains "$out" "APPRENTICE_LIVENESS: apprentice sm1" "a stuck record must not notify on every check"
  [ ! -s "$log" ] || fail "a stuck record made the check touch a live endpoint: $(cat "$log")"
  pass "sweep: a stop record that cannot be removed keeps the alive verdict and is named in its fact"
}

# make_exit_tmux <dir>: a tmux whose agent stops when the exit command is typed,
# unless <dir>/stubborn exists. It copies the park record as it stands at that
# moment to <dir>/park-at-exit, then runs <dir>/during-exit if there is one.
make_exit_tmux() {
  local dir=$1 fakebin
  fakebin=$(fm_fakebin "$dir/exit")
  printf 'claude\n' > "$dir/command"
  cat > "$fakebin/tmux" <<SH
#!/usr/bin/env bash
case "\${1:-}" in
  send-keys)
    if [ "\${*: -1}" = /exit ]; then
      cp '$dir/home/state/sm1.control-parked' '$dir/park-at-exit' 2>/dev/null
      [ ! -x '$dir/during-exit' ] || '$dir/during-exit'
      [ -e '$dir/stubborn' ] || printf 'zsh\n' > '$dir/command'
    fi ;;
  display-message)
    case "\$*" in
      *cursor_y*) printf '1\n' ;;
      *pane_current_command*) cat '$dir/command' ;;
      *) printf 'fakepane\n' ;;
    esac ;;
  capture-pane) printf '╭────╮\n│    │\n╰────╯\n' ;;
  list-windows) printf 'fm-sm1\n' ;;
esac
exit 0
SH
  chmod +x "$fakebin/tmux"
  printf 'worktree=%s\nproject=%s\n' "$dir/sm1" "$dir/sm1" >> "$dir/home/state/sm1.meta"
  printf '%s\n' "$fakebin"
}

run_exit() {  # <fakebin> <home>
  PATH="$1:$PATH" FM_HOME="$2" FM_CONTROL_POLL=0.01 FM_CONTROL_SETTLE_WAIT=0.05 \
    FM_CONTROL_EXIT_WAIT=0.05 FM_CONTROL_LIVENESS_WAIT="${EXIT_LIVENESS_WAIT:-10}" \
    "$ROOT/bin/fm-control.sh" sm1 exit 2>&1
}

liveness_lock_free() {  # <w>
  STATE="$1/home/state" bash -c '. "$1/bin/fm-apprentice-liveness-lib.sh"
    fm_apprentice_liveness_lock sm1 && fm_apprentice_liveness_unlock sm1' _ "$ROOT"
}

# hold_liveness_lock <w> [state-dir] [id]: hold one liveness lock (sm1's by
# default), as a relaunch in progress does, until <w>/release exists.
hold_liveness_lock() {
  local w=$1 i=0
  STATE="${2:-$w/home/state}" bash -c '
    . "$1/bin/fm-apprentice-liveness-lib.sh"
    fm_apprentice_liveness_lock "$3" || exit 1
    : > "$2/held"
    n=0
    while [ ! -e "$2/release" ] && [ "$n" -lt 600 ]; do sleep 0.05; n=$((n + 1)); done
    fm_apprentice_liveness_unlock "$3"
  ' _ "$ROOT" "$w" "${3:-sm1}" &
  LIVENESS_LOCK_HOLDER=$!
  while [ ! -e "$w/held" ] && [ "$i" -lt 100 ]; do sleep 0.05; i=$((i + 1)); done
  [ -e "$w/held" ] || fail "the fixture never acquired the liveness lock"
}

test_exit_refuses_while_a_relaunch_is_in_progress() {
  local w fb out rc=0
  w=$(new_world exit-relaunch-busy)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_exit_tmux "$w")
  hold_liveness_lock "$w"
  out=$(EXIT_LIVENESS_WAIT=1 run_exit "$fb" "$w/home") || rc=$?
  expect_code 1 "$rc" "a stop during a relaunch should refuse: $out"
  assert_contains "$out" "automatic liveness check or relaunch is in progress for apprentice sm1; nothing was changed" \
    "the refusal should name its cause"
  assert_absent "$w/home/state/sm1.control-parked" "a refused stop left a record"
  assert_absent "$w/park-at-exit" "a refused stop typed the exit command"
  [ "$(cat "$w/command")" = claude ] || fail "a refused stop stopped the agent"
  ! liveness_lock_free "$w" || fail "a refused stop released a lock it did not hold"
  : > "$w/release"
  wait "$LIVENESS_LOCK_HOLDER" || fail "the lock holder fixture failed"
  pass "exit: a stop during an automatic relaunch refuses with nothing changed"
}

# The relaunch it waits for moves the apprentice to a new endpoint; the stop
# must reach that one, not the endpoint recorded when the command started.
test_exit_waits_out_a_short_liveness_check() {
  local w fb out exit_pid i=0
  w=$(new_world exit-relaunch-brief)
  add_sm_home "$w" sm1 old:fm-sm1
  fb=$(make_exit_tmux "$w")
  hold_liveness_lock "$w"
  run_exit "$fb" "$w/home" > "$w/exit.out" &
  exit_pid=$!
  while [ ! -d "$w/home/state/.control-sm1.lock" ] && [ "$i" -lt 100 ]; do sleep 0.05; i=$((i + 1)); done
  sleep 1
  sed 's/^window=.*/window=new:fm-sm1/' "$w/home/state/sm1.meta" > "$w/meta.new"
  mv "$w/meta.new" "$w/home/state/sm1.meta"
  assert_absent "$w/home/state/sm1.control-parked" "the stop did not wait for the liveness lock"
  : > "$w/release"
  wait "$LIVENESS_LOCK_HOLDER" || fail "the lock holder fixture failed"
  wait "$exit_pid" || fail "a stop should succeed once the check ends: $(cat "$w/exit.out")"
  out=$(cat "$w/exit.out")
  assert_contains "$out" "endpoint=new:fm-sm1" "the stop used the endpoint from before the relaunch"
  assert_grep 'outcome=stopped' "$w/home/state/sm1.control-parked" "the stop was not recorded"
  liveness_lock_free "$w" || fail "the finished stop kept the liveness lock"
  pass "exit: a stop waits out a short liveness check and stops the current endpoint"
}

test_exit_records_the_stop_before_the_agent_dies() {
  local w fb out park
  w=$(new_world exit-order)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_exit_tmux "$w")
  park="$w/home/state/sm1.control-parked"
  out=$(run_exit "$fb" "$w/home") || fail "stopping a live apprentice failed: $out"
  [ -s "$w/park-at-exit" ] || fail "the agent was stopped before its stop was on record"
  assert_grep 'outcome=stopped' "$park" "the finished stop should record its outcome"
  liveness_lock_free "$w" || fail "a successful stop kept the liveness lock"
  pass "exit: an apprentice's stop is on record before its agent is stopped"
}

# The session-start sweep runs while the stop has its record written and the
# agent still alive, which is when a check would otherwise drop that record. An
# earlier sweep converges the inherited config, so the nested one has nothing to
# send: a send would wait on a lock the stop holds.
test_check_during_an_exit_keeps_its_record() {
  local w fb toolfb tmuxfb out sent
  w=$(new_world exit-during-check)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  toolfb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  : > "$w/calls.log"
  run_bootstrap "$tmuxfb:$toolfb" "$w/home" claude "$w/calls.log" > "$w/converge.out"
  sent=$(find "$w/home/state/sm1.inbox" -name '*.msg' 2>/dev/null | wc -l)
  fb=$(make_exit_tmux "$w")
  cat > "$w/during-exit" <<SH
#!/usr/bin/env bash
. '$ROOT/bin/fm-timeout-lib.sh'
fm_run_timed 60 env PATH='$tmuxfb:$toolfb:$BASE_PATH' TMUX='' FM_BACKEND=tmux FM_HOME='$w/home' \\
  FM_TEST_PANE_CMD=claude FM_TMUX_CALL_LOG='$w/calls.log' '$ROOT/bin/fm-bootstrap.sh' > '$w/check.out' 2>&1
printf '%s\n' "\$?" > '$w/check.rc'
cp '$w/home/state/sm1.control-parked' '$w/park-after-check'
SH
  chmod +x "$w/during-exit"
  out=$(run_exit "$fb" "$w/home") || fail "the stop failed: $out"
  [ "$(cat "$w/check.rc")" = 0 ] || fail "the check during the stop did not finish: $(cat "$w/check.out")"
  [ "$(find "$w/home/state/sm1.inbox" -name '*.msg' 2>/dev/null | wc -l)" = "$sent" ] \
    || fail "the fixture let the check during the stop send a message"
  assert_grep 'apprentice sm1: skipped: another liveness check is already in progress' "$w/check.out" \
    "the check should have found the stop in progress"
  [ -s "$w/park-after-check" ] || fail "a check dropped the record of a stop in progress"
  assert_grep 'outcome=stopped' "$w/home/state/sm1.control-parked" "the finished stop is not on record"
  pass "exit: a liveness check during a stop never drops its record"
}

test_failed_exit_leaves_no_new_record() {
  local w fb out rc=0 park
  w=$(new_world exit-failed)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_exit_tmux "$w")
  park="$w/home/state/sm1.control-parked"
  : > "$w/stubborn"
  out=$(run_exit "$fb" "$w/home") || rc=$?
  expect_code 1 "$rc" "a stop the agent survives should fail"
  assert_contains "$out" "the agent did not stop within" "the failed stop should keep its own message"
  [ -s "$w/park-at-exit" ] || fail "the failing stop never reached the exit command"
  assert_absent "$park" "a failed stop left a deliberate-stop record behind"
  liveness_lock_free "$w" || fail "a failed stop kept the liveness lock"

  printf 'parked_at=1 outcome=stopped\n' > "$park"
  rc=0
  out=$(run_exit "$fb" "$w/home") || rc=$?
  expect_code 1 "$rc" "a repeated failing stop should fail"
  assert_grep 'parked_at=1 outcome=stopped' "$park" "a failed stop removed a record it did not create"
  pass "exit: a failed stop removes only the record it created"
}

# hold_relaunch_lock_then_stop <w>: hold the per-home relaunch lock until
# <w>/probed exists, then record a deliberate stop and release it.
hold_relaunch_lock_then_stop() {
  local w=$1 i=0
  STATE="$w/home/state" bash -c '
    . "$1/bin/fm-wake-lib.sh"
    fm_lock_try_acquire "$2/home/state/.apprentice-relaunch.lock" || exit 1
    : > "$2/held"
    n=0
    while [ ! -e "$2/probed" ] && [ "$n" -lt 600 ]; do sleep 0.05; n=$((n + 1)); done
    sleep 1
    printf "parked_at=1 outcome=stopped\n" > "$2/home/state/sm1.control-parked"
    fm_lock_release "$2/home/state/.apprentice-relaunch.lock"
  ' _ "$ROOT" "$w" &
  RELAUNCH_LOCK_HOLDER=$!
  while [ ! -e "$w/held" ] && [ "$i" -lt 100 ]; do sleep 0.05; i=$((i + 1)); done
  [ -e "$w/held" ] || fail "the fixture never acquired the per-home relaunch lock"
}

test_stop_during_relaunch_wait_prevents_the_relaunch() {
  local w fb tmuxfb log out
  w=$(new_world stop-while-waiting)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"
  hold_relaunch_lock_then_stop "$w"
  out=$(PATH="$tmuxfb:$fb:$BASE_PATH" FM_HOME="$w/home" FM_BACKEND=tmux \
    FM_ROOT="$ROOT" FM_TEST_PANE_CMD=zsh FM_TMUX_CALL_LOG="$log" \
    STATE="$w/home/state" bash -c '
      . "$1/bin/fm-apprentice-liveness-lib.sh"
      fm_apprentice_liveness_probe "$2/home/state/sm1.meta" sm1 poll
      printf "probe=%s\n" "$FM_SM_LIVE_STATUS"
      : > "$2/probed"
      rc=0
      fm_apprentice_liveness_relaunch "$2/home/state/sm1.meta" sm1 30 || rc=$?
      printf "rc=%s status=%s\n" "$rc" "$FM_SM_LIVE_STATUS"
      fm_lock_try_acquire "$STATE/.apprentice-relaunch.lock" && printf "lock=free\n"
    ' _ "$ROOT" "$w")
  wait "$RELAUNCH_LOCK_HOLDER" || fail "the lock holder fixture failed"
  assert_contains "$out" "probe=relaunchable" "precondition: the probe should precede the stop: $out"
  assert_contains "$out" "rc=1 status=parked" "a stop during the lock wait must cancel the relaunch: $out"
  assert_contains "$out" "lock=free" "the cancelled relaunch kept the per-home relaunch lock"
  [ ! -s "$log" ] || fail "the cancelled relaunch touched the endpoint: $(cat "$log")"
  assert_absent "$w/home/state/.apprentice-relaunch-sm1" "the cancelled relaunch was counted as an attempt"
  [ -e "$w/home/state/sm1.control-parked" ] || fail "the cancelled relaunch dropped the stop record"
  pass "relaunch: a stop that lands during the lock wait prevents it"
}

test_sweep_is_quiet_when_a_stop_lands_during_its_wait() {
  local w fb tmuxfb log out
  w=$(new_world sweep-stop-while-waiting)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"
  mv "$tmuxfb/tmux" "$tmuxfb/tmux-real"
  cat > "$tmuxfb/tmux" <<SH
#!/usr/bin/env bash
case "\$*" in *pane_current_command*) : > '$w/probed' ;; esac
exec '$tmuxfb/tmux-real' "\$@"
SH
  chmod +x "$tmuxfb/tmux"
  hold_relaunch_lock_then_stop "$w"
  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" zsh "$log")
  wait "$RELAUNCH_LOCK_HOLDER" || fail "the lock holder fixture failed"
  assert_not_contains "$out" "APPRENTICE_LIVENESS: apprentice sm1" \
    "a relaunch cancelled by a deliberate stop must not be reported: $out"
  [ ! -s "$log" ] || fail "the sweep relaunched an apprentice stopped during its wait: $(cat "$log")"
  assert_absent "$w/home/state/.apprentice-relaunch-sm1" "the cancelled relaunch was counted as an attempt"
  pass "sweep: a stop that lands during the relaunch wait stays silent"
}

test_sweep_respawns_authoritatively_missing_pi_apprentice() {
  local w fb tmuxfb log out
  w=$(new_world sweep-missing-pi)
  add_sm_home "$w" sm1 pondorb:fm-sm1 pi
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" missing "$log")

  assert_not_contains "$out" "APPRENTICE_LIVENESS:" "a successful missing-window recovery should stay silent by default"
  assert_contains "$(cat "$log")" "new-window" "an authoritatively missing Pi apprentice should be relaunched"
  assert_not_contains "$(cat "$log")" "kill-window" "an absent window should not need a destructive pre-kill"
  pass "sweep: an authoritatively missing Pi apprentice window is relaunched"
}

test_sweep_respawns_authoritatively_missing_pi_signed_apprentice() {
  local w fb tmuxfb log out
  w=$(new_world sweep-missing-pi-signed)
  printf '%s\n' pi-signed > "$w/home/config/apprentice-harness"
  add_sm_home "$w" sm1 pondorb:fm-sm1 pi-signed
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" missing "$log")

  assert_not_contains "$out" "unverified for recovery" \
    "a recorded pi-signed apprentice should be verified for recovery"
  assert_contains "$(cat "$log")" "new-window" \
    "an authoritatively missing pi-signed apprentice should be relaunched"
  assert_not_contains "$(cat "$log")" "kill-window" \
    "an absent pi-signed window should not need a destructive pre-kill"
  pass "sweep: an authoritatively missing pi-signed apprentice window is relaunched"
}

test_sweep_never_acts_on_ambiguous_existing_process() {
  local w fb tmuxfb log out
  w=$(new_world sweep-ambiguous)
  add_sm_home "$w" sm1 pondorb:fm-sm1 pi
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" node "$log")

  assert_contains "$out" "APPRENTICE_LIVENESS: apprentice sm1: skipped: existing endpoint has ambiguous agent process" \
    "an existing Pi-shaped node process should be reported as ambiguous"
  [ ! -s "$log" ] || fail "an ambiguous existing process must never trigger kill or relaunch: $(cat "$log")"
  pass "sweep: an existing ambiguous Pi process prevents duplicate recovery"
}

test_sweep_never_acts_on_transient_unreadability() {
  local w fb tmuxfb log out
  w=$(new_world sweep-unreadable)
  add_sm_home "$w" sm1 pondorb:fm-sm1 pi
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" unreadable "$log")

  assert_contains "$out" "APPRENTICE_LIVENESS: apprentice sm1: skipped: endpoint probe unreadable" \
    "a transiently unreadable target should be distinguished from an absent one"
  [ ! -s "$log" ] || fail "an unreadable target must never trigger kill or relaunch: $(cat "$log")"
  pass "sweep: transient target unreadability never licenses recovery"
}

test_sweep_reports_missing_endpoint_relaunch_failure() {
  local w fb tmuxfb log out
  w=$(new_world sweep-missing-failure)
  add_sm_home "$w" sm1 pondorb:fm-sm1 pi
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" missing "$log" FM_TEST_FAIL_NEW_WINDOW=1)

  assert_contains "$out" "APPRENTICE_LIVENESS: apprentice sm1: respawn failed after recorded endpoint confidently missing" \
    "a failed missing-endpoint relaunch should retain its authorizing cause"
  pass "sweep: failed relaunch diagnostics distinguish a confidently missing endpoint"
}

# A relaunch that Claude stops at a launch dialog keeps the apprentice's record,
# so each later check probes the endpoint it names - closed by that refusal -
# and the watcher's bound counts every failed attempt and then pauses.
test_refused_relaunch_keeps_the_record_and_its_bound() {
  local w fb tmuxfb log out leg state screen drain seq gen
  w=$(new_world refused-relaunch)
  state="$w/home/state"
  printf 'claude\n' > "$w/home/config/coven-harness"
  mkdir -p "$w/user-home" "$w/home/data"
  add_sm_home "$w" sm1 pondorb:fm-sm1
  cp -p "$state/sm1.meta" "$w/meta.before"
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  fm_fake_exit0 "$tmuxfb" claude
  log="$w/calls.log"; : > "$log"
  screen="$ROOT/tests/captures/claude-2.1.357-launch-dialogs/bypass.pane"
  drain="$ROOT/bin/fm-wake-drain.sh"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" zsh "$log" HOME="$w/user-home" CLAUDE_CONFIG_DIR= \
    FM_TEST_PANE_SCREEN="$screen" FM_CLAUDE_START_POLLS=2 FM_CLAUDE_START_POLL_INTERVAL=0)
  assert_contains "$out" "APPRENTICE_LIVENESS: apprentice sm1: respawn failed" \
    "session start did not report the refused relaunch: $out"
  assert_grep ': Claude stopped at its bypass-permissions warning' "$state/sm1.status" \
    "the relaunch failed for another reason: $out"
  [ "$(grep -c '^kill-window' "$log")" -eq 2 ] \
    || fail "the old window and the refused launch's window were not both closed: $(cat "$log")"
  cmp -s "$w/meta.before" "$state/sm1.meta" \
    || fail "the refused relaunch did not put the record back as it was: $(diff "$w/meta.before" "$state/sm1.meta" 2>&1)"

  for leg in 1 2 3; do
    # The refusal closed the window this fake still lists.
    rm -f "$log.windows" "$state/.apprentice-liveness-tick"
    : > "$log"
    out=$(PATH="$tmuxfb:$fb:$BASE_PATH" TMUX='' FM_BACKEND=tmux FM_HOME="$w/home" HOME="$w/user-home" \
      CLAUDE_CONFIG_DIR='' FM_TEST_PANE_CMD=zsh FM_TMUX_CALL_LOG="$log" FM_APPRENTICE_LIVENESS_SECS=1 \
      FM_TEST_PANE_SCREEN="$screen" FM_CLAUDE_START_POLLS=2 FM_CLAUDE_START_POLL_INTERVAL=0 \
      FM_POLL=1 FM_SIGNAL_GRACE=0 FM_CHECK_INTERVAL=999999 FM_HEARTBEAT=999999 \
      timeout 60 "$ROOT/bin/fm-watch.sh" 2>&1) || true
    if [ "$leg" -lt 3 ]; then
      assert_contains "$out" "check: apprentice sm1 auto-relaunch failed after recorded endpoint confidently missing" \
        "watcher leg $leg did not retry the apprentice its record names: $out"
      [ "$(grep -c '^new-window' "$log")" -eq 1 ] && [ "$(grep -c '^kill-window' "$log")" -eq 1 ] \
        || fail "watcher leg $leg did not open and close exactly one window: $(cat "$log")"
    else
      assert_contains "$out" "check: apprentice sm1 auto-relaunch paused after 3 attempts in 3600s" \
        "the watcher did not pause at its bound: $out"
      [ ! -s "$log" ] || fail "the watcher relaunched past its bound: $(cat "$log")"
      assert_present "$state/.apprentice-relaunch-bound-sm1" "the bound marker was not written"
    fi
    cmp -s "$w/meta.before" "$state/sm1.meta" \
      || fail "watcher leg $leg changed the record: $(diff "$w/meta.before" "$state/sm1.meta" 2>&1)"
    [ -z "$(find "$state" -name '.sm1.meta.*')" ] || fail "watcher leg $leg left a copy of the record"
    # Handle the wake as a pondorb would, so the next leg runs its tick.
    FM_HOME="$w/home" FM_STATE_OVERRIDE="$state" "$drain" > /dev/null 2> "$w/drain.err" || true
    seq=$(sed -n 's/^WAKE_ACK_REQUIRED:.*--ack-through \([0-9][0-9]*\).*$/\1/p' "$w/drain.err")
    gen=$(sed -n 's/^WAKE_ACK_REQUIRED:.*--recovery-generation \([A-Za-z0-9._-][A-Za-z0-9._-]*\).*$/\1/p' "$w/drain.err")
    [ -z "$seq" ] || [ -z "$gen" ] ||
      FM_HOME="$w/home" FM_STATE_OVERRIDE="$state" "$drain" --ack-through "$seq" --recovery-generation "$gen" > /dev/null 2>&1 || true
  done
  [ "$(awk -F '\t' '$2 == "attempt"' "$state/.apprentice-relaunch-sm1" | wc -l | tr -d ' ')" -eq 3 ] \
    || fail "the ledger did not count each refused attempt once: $(cat "$state/.apprentice-relaunch-sm1")"
  [ "$(awk -F '\t' '$2 == "failed"' "$state/.apprentice-relaunch-sm1" | wc -l | tr -d ' ')" -eq 3 ] \
    || fail "the ledger did not record each refusal as failed: $(cat "$state/.apprentice-relaunch-sm1")"
  pass "relaunch: a launch dialog keeps the record, and the watcher's bound counts each refusal"
}

test_sweep_never_acts_on_unverified_harness_dead_reading() {
  local w fb tmuxfb log out
  w=$(new_world sweep-unverified-harness)
  add_sm_home "$w" sm1 pondorb:fm-sm1 custom-agent
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" zsh "$log")

  assert_contains "$out" "APPRENTICE_LIVENESS: apprentice sm1: skipped: recorded harness 'custom-agent' is unverified for recovery" \
    "an unverified harness should not let a dead endpoint become actionable"
  [ ! -s "$log" ] || fail "an unverified harness must never trigger kill or relaunch: $(cat "$log")"
  pass "sweep: an unverified harness blocks recovery with a concrete diagnostic"
}

# The relaunch pause (bin/fm-apprentice-liveness-lib.sh) is a state marker the
# watcher writes; session start must honor it rather than relaunch again.
test_sweep_honors_relaunch_pause() {
  local w fb tmuxfb log out
  w=$(new_world sweep-paused)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"
  printf '%s\tdead\n' "$(date +%s)" > "$w/home/state/.apprentice-relaunch-bound-sm1"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" zsh "$log")

  assert_contains "$out" "APPRENTICE_LIVENESS: apprentice sm1: skipped: automatic relaunch is paused; endpoint left dead - fix the cause, then relaunch with bin/fm-spawn.sh sm1 --apprentice" \
    "session start must say a paused apprentice stays paused: $out"
  [ ! -s "$log" ] || fail "session start relaunched an apprentice whose automatic relaunch is paused: $(cat "$log")"
  [ -e "$w/home/state/.apprentice-relaunch-bound-sm1" ] || fail "session start removed the relaunch pause"
  [ ! -e "$w/home/state/.apprentice-relaunch-sm1" ] \
    || fail "a paused apprentice must not spend a relaunch attempt: $(cat "$w/home/state/.apprentice-relaunch-sm1")"
  pass "sweep: session start honors an existing relaunch pause and says so"
}

test_sweep_pauses_when_runtime_not_installed() {
  local w fb tmuxfb log out
  w=$(new_world sweep-no-runtime)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  printf 'claude\n' > "$w/home/config/apprentice-harness"
  rm -f "$fb/claude"
  mkdir -p "$w/user-home"
  log="$w/calls.log"; : > "$log"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" zsh "$log" HOME="$w/user-home" CLAUDE_CONFIG_DIR=)

  assert_contains "$out" "APPRENTICE_LIVENESS: apprentice sm1: respawn failed after confirmed agent absence on existing endpoint: its runtime is not installed (claude executable not found on PATH" \
    "session start must name the missing runtime: $out"
  assert_contains "$out" "automatic relaunch is paused - install it, then relaunch with bin/fm-spawn.sh sm1 --apprentice" \
    "session start must say how to resume: $out"
  [ -e "$w/home/state/.apprentice-relaunch-bound-sm1" ] || fail "a not-installed runtime did not pause automatic relaunch"
  assert_not_contains "$(cat "$log")" "new-window" "a refused launch must not open a terminal"

  : > "$log"
  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" missing "$log" HOME="$w/user-home" CLAUDE_CONFIG_DIR=)
  assert_contains "$out" "APPRENTICE_LIVENESS: apprentice sm1: skipped: automatic relaunch is paused" \
    "the next session start must keep the pause: $out"
  [ ! -s "$log" ] || fail "the next session start relaunched a paused apprentice: $(cat "$log")"
  [ "$(awk -F '\t' '$2 == "attempt"' "$w/home/state/.apprentice-relaunch-sm1" | wc -l | tr -d ' ')" -eq 1 ] \
    || fail "a not-installed runtime must cost exactly one attempt: $(cat "$w/home/state/.apprentice-relaunch-sm1")"
  pass "sweep: a runtime that is not installed pauses relaunch at once and later sessions keep it"
}

test_sweep_paused_mate_recovers_after_install() {
  local w fb tmuxfb log out
  w=$(new_world sweep-paused-recover)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"
  printf 'claude\n' > "$w/home/config/apprentice-harness"
  printf '%s\tmissing\n' "$(date +%s)" > "$w/home/state/.apprentice-relaunch-bound-sm1"
  mkdir -p "$w/user-home"

  # The runtime is installed again (the toolchain carries claude): the
  # documented way out is an explicit launch, then any live probe lifts the
  # pause and restores the full attempt budget.
  out=$(PATH="$tmuxfb:$fb:$BASE_PATH" TMUX='' FM_BACKEND=tmux FM_HOME="$w/home" \
    HOME="$w/user-home" CLAUDE_CONFIG_DIR='' \
    FM_TEST_PANE_CMD=missing FM_TMUX_CALL_LOG="$log" FM_SPAWN_NO_GUARD=1 \
    "$ROOT/bin/fm-spawn.sh" sm1 --apprentice 2>&1) \
    || fail "an explicit launch of a paused apprentice failed: $out"
  assert_contains "$(cat "$log")" "new-window" "the explicit launch did not open the apprentice"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" claude "$log")
  assert_not_contains "$out" "APPRENTICE_LIVENESS: apprentice sm1:" "a live recovered apprentice should be silent: $out"
  [ ! -e "$w/home/state/.apprentice-relaunch-bound-sm1" ] || fail "a live probe at session start did not lift the pause"
  assert_grep 'rearmed' "$w/home/state/.apprentice-relaunch-sm1" "lifting the pause must restore the attempt budget"
  pass "sweep: a paused apprentice recovers by an explicit launch once its runtime is installed"
}

# The claude check runs only when an existing apprentice is relaunched: that
# relaunch refuses with the not-installed status (69) and the remedy, leaving
# the record as it was, and goes ahead once claude is in ~/.local/bin. A first
# apprentice launch is not checked.
test_explicit_relaunch_checks_claude_only_for_an_existing_apprentice() {
  local w fb tmuxfb log out rc
  w=$(new_world relaunch-claude-check)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  printf 'claude\n' > "$w/home/config/apprentice-harness"
  rm -f "$fb/claude"
  mkdir -p "$w/user-home"
  cp "$w/home/state/sm1.meta" "$w/sm1.meta.before"
  log="$w/calls.log"; : > "$log"
  spawn_sm() {
    PATH="$tmuxfb:$fb:$BASE_PATH" TMUX='' FM_BACKEND=tmux FM_HOME="$w/home" \
      HOME="$w/user-home" CLAUDE_CONFIG_DIR='' FM_TEST_PANE_CMD=missing \
      FM_TMUX_CALL_LOG="$log" FM_SPAWN_NO_GUARD=1 "$ROOT/bin/fm-spawn.sh" "$@" 2>&1
  }

  rc=0; out=$(spawn_sm sm1 --apprentice) || rc=$?
  [ "$rc" -eq 69 ] || fail "relaunching an existing apprentice without claude must exit 69, got $rc: $out"
  assert_contains "$out" "claude executable not found on PATH" "the refusal did not name the missing program: $out"
  assert_contains "$out" "put claude on the search path or in ~/.local/bin" "the refusal did not name the remedy: $out"
  cmp -s "$w/sm1.meta.before" "$w/home/state/sm1.meta" || fail "the refusal changed the apprentice's record"
  assert_not_contains "$(cat "$log")" "new-window" "a refused relaunch must not open a terminal"

  rc=0; out=$(spawn_sm sm1 "$w/absent/claude --model opus" --apprentice) || rc=$?
  [ "$rc" -eq 69 ] || fail "a raw relaunch whose claude path is absent must exit 69, got $rc: $out"
  assert_contains "$out" "launch program $w/absent/claude is not an installed executable file" \
    "the raw refusal did not name the program it would run: $out"

  mkdir -p "$w/user-home/.local/bin"
  fm_fake_exit0 "$w/user-home/.local/bin" claude
  out=$(spawn_sm sm1 --apprentice) || fail "a relaunch with claude in ~/.local/bin was refused: $out"
  assert_contains "$out" "spawned sm1 harness=claude" "the relaunch did not run on claude: $out"
  assert_contains "$(cat "$log")" "new-window" "the relaunch with claude in ~/.local/bin did not open the apprentice"
  rm -f "$w/user-home/.local/bin/claude"

  add_sm_home "$w" sm2 pondorb:fm-sm2
  rm -f "$w/home/state/sm2.meta"
  : > "$log"
  out=$(spawn_sm sm2 "$w/sm2" --apprentice) || fail "a first apprentice launch was refused for a claude it cannot find: $out"
  assert_not_contains "$out" "executable not found" "a first apprentice launch was checked for its program"
  assert_contains "$out" "spawned sm2 harness=claude" "the first apprentice launch did not run on claude: $out"
  assert_contains "$(cat "$log")" "new-window" "the first apprentice launch did not open the apprentice"
  pass "relaunching an existing apprentice checks claude; a first apprentice launch does not"
}

test_sweep_converges_no_retouch_once_alive() {
  local w fb tmuxfb log out1 out2
  w=$(new_world sweep-idempotent)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"

  # Round 1: dead -> respawned silently (kill + new-window logged).
  out1=$(run_bootstrap "$tmuxfb:$fb" "$w/home" zsh "$log")
  assert_not_contains "$out1" "APPRENTICE_LIVENESS: apprentice sm1: respawned" "round 1 should handle the successful respawn silently"
  [ -s "$log" ] || fail "round 1 should have logged the kill+respawn window operations"

  # Round 2: the (now-respawned) apprentice is genuinely alive - a second
  # sweep must converge to a pure no-op, not respawn again.
  : > "$log"
  out2=$(run_bootstrap "$tmuxfb:$fb" "$w/home" claude "$log")
  assert_not_contains "$out2" "APPRENTICE_LIVENESS: apprentice sm1: already-live" "round 2 should handle the already-live apprentice silently"
  [ ! -s "$log" ] || fail "round 2 must not re-kill or re-respawn an already-live apprentice: $(cat "$log")"
  pass "sweep: idempotent by construction - a live apprentice is never re-touched on a later run"
}

test_sweep_skipped_under_detect_only() {
  local w fb tmuxfb log out
  w=$(new_world sweep-detect-only)
  add_sm_home "$w" sm1 pondorb:fm-sm1
  mkdir -p "$w/home/config"
  printf 'codex\n' > "$w/home/config/coven-harness"
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" zsh "$log" FM_BOOTSTRAP_DETECT_ONLY=1)

  assert_not_contains "$out" "COVEN_HARNESS_OVERRIDE:" \
    "detect-only should keep routine harness facts silent"
  assert_not_contains "$out" "APPRENTICE_LIVENESS:" \
    "the read-only detect-only path must never run the mutating liveness sweep"
  [ ! -s "$log" ] || fail "detect-only must never touch any endpoint: $(cat "$log")"
  pass "sweep: skipped entirely under FM_BOOTSTRAP_DETECT_ONLY=1, exactly like the other mutating sweeps"
}

test_sweep_noop_with_no_apprentice_meta() {
  local w fb tmuxfb log out
  w=$(new_world sweep-no-apprentices)
  # No add_sm_home call: this state/ dir looks exactly like what a
  # apprentice's OWN home always has (apprentices never spawn apprentices),
  # proving the sweep's primary-only scoping falls out naturally.
  fb=$(make_toolchain "$w"); tmuxfb=$(make_liveness_tmux "$w")
  log="$w/calls.log"; : > "$log"

  out=$(run_bootstrap "$tmuxfb:$fb" "$w/home" zsh "$log")

  assert_not_contains "$out" "APPRENTICE_LIVENESS:" \
    "with no kind=apprentice meta present, the sweep must print nothing"
  [ ! -s "$log" ] || fail "with no apprentice meta, no endpoint should ever be touched: $(cat "$log")"
  pass "sweep: a silent no-op with no kind=apprentice meta present (an apprentice home's own natural scoping)"
}

# --- library level: the watcher's poll-mode remote probe ---------------------
# bin/fm-apprentice-liveness-lib.sh's `poll` mode is the read-only probe the
# watcher tick runs per cadence: exactly one remote `state` call, `dead` and
# `missing` alone authorize relaunch, and transport failure (ssh exit 255) is
# never evidence of death. Full-mode remote readiness repair and route
# revalidation remain the startup sweep's own behavior, covered by the sweep
# tests above and tests/fm-remote-apprentice-lifecycle-e2e.test.sh.

# make_remote_probe_world <name>: a parent home carrying one remote-route
# apprentice meta plus a fake ssh that logs every call and answers with
# FM_FAKE_REMOTE_REPLY on FM_FAKE_REMOTE_RC.
make_remote_probe_world() {
  local name=$1 w fakebin
  w="$TMP_ROOT/$name"
  fakebin=$(fm_fakebin "$w")
  mkdir -p "$w/home/state" "$w/home/data" "$w/home/config"
  cat > "$w/home/state/rsm1.meta" <<EOF
window=remote:rsm1
kind=apprentice
harness=claude
remote_host=lab-host
remote_backend=herdr
remote_herdr_session=fm-remote
remote_target=fm-remote:w1:p1
home=/remote/rsm1-home
EOF
  cat > "$w/home/data/apprentices.md" <<EOF
- rsm1 - Remote mate (host: lab-host; root: /remote/root; home: /remote/rsm1-home; scope: remote work; projects: alpha; added 2026-01-01)
EOF
  cat > "$fakebin/ssh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${FM_FAKE_SSH_LOG:?}"
[ -z "${FM_FAKE_REMOTE_REPLY:-}" ] || printf '%s\n' "$FM_FAKE_REMOTE_REPLY"
exit "${FM_FAKE_REMOTE_RC:-0}"
SH
  chmod +x "$fakebin/ssh"
  printf '%s\n' "$w"
}

# probe_remote <w> <mode> [env...] -> "<status>|<state>|<kill>|<cause>|<where>|<reason>"
probe_remote() {
  local w=$1 mode=$2; shift 2
  # shellcheck disable=SC2016 # positional params expand in the child shell.
  env STATE="$w/home/state" FM_HOME="$w/home" FM_DATA_OVERRIDE="$w/home/data" \
    FM_SSH_BIN="$w/fakebin/ssh" FM_FAKE_SSH_LOG="$w/ssh.log" "$@" \
    bash -c '
      . "$0/bin/fm-apprentice-liveness-lib.sh"
      fm_apprentice_liveness_probe "$1" rsm1 "$2"
      printf "%s|%s|%s|%s|%s|%s\n" \
        "$FM_SM_LIVE_STATUS" "$FM_SM_LIVE_STATE" "$FM_SM_LIVE_KILL" \
        "$FM_SM_LIVE_CAUSE" "$FM_SM_LIVE_WHERE" "$FM_SM_LIVE_REASON"
    ' "$ROOT" "$w/home/state/rsm1.meta" "$mode"
}

test_remote_poll_probe_maps_states() {
  local w out
  w=$(make_remote_probe_world probe-states)

  out=$(probe_remote "$w" poll FM_FAKE_REMOTE_REPLY=dead)
  [ "$out" = 'relaunchable|dead|0|remote endpoint dead on its configured host|host=lab-host|' ] \
    || fail "a dead remote reply should authorize relaunch on its own host, got: $out"

  out=$(probe_remote "$w" poll FM_FAKE_REMOTE_REPLY=missing)
  [ "$out" = 'relaunchable|missing|0|remote endpoint missing on its configured host|host=lab-host|' ] \
    || fail "a missing remote reply should authorize relaunch on its own host, got: $out"

  out=$(probe_remote "$w" poll FM_FAKE_REMOTE_REPLY=alive)
  [ "$out" = 'alive|alive|0|||' ] || fail "an alive remote reply should be a quiet no-op, got: $out"

  out=$(probe_remote "$w" poll FM_FAKE_REMOTE_REPLY=ambiguous)
  [ "$out" = 'skipped|ambiguous|0|||remote endpoint state is ambiguous on lab-host' ] \
    || fail "an ambiguous remote reply must preserve the endpoint, got: $out"

  out=$(probe_remote "$w" poll FM_FAKE_REMOTE_REPLY=unverified)
  [ "$out" = 'skipped|unverified|0|||remote endpoint state is unverified on lab-host' ] \
    || fail "an unverified remote reply must preserve the endpoint, got: $out"

  out=$(probe_remote "$w" poll FM_FAKE_REMOTE_REPLY=bogus)
  [ "$out" = 'skipped|bogus|0|||remote endpoint returned an invalid state' ] \
    || fail "an invalid remote reply must preserve the endpoint, got: $out"

  [ "$(wc -l < "$w/ssh.log" | tr -d ' ')" -eq 6 ] \
    || fail "each poll-mode probe should spend exactly one remote state call: $(cat "$w/ssh.log")"
  pass "poll probe: remote states map to the same contract as local, one call each"
}

# make_remote_host_world <name>: the remote probe world with a real host behind
# the transport. The fake ssh runs this checkout's own remote command against a
# host home whose endpoint is a fake herdr pane; <w>/agent holds its condition
# (live, dead = pane without an agent, gone = no pane).
make_remote_host_world() {
  local name=$1 w route
  w=$(make_remote_probe_world "$name")
  route="$w/host/state/parent-route"
  mkdir -p "$route" "$w/host/bin" "$w/host/data" "$w/host/config" "$w/hostbin" "$w/account"
  printf 'rsm1\n' > "$w/host/.fm-apprentice-home"
  printf '# Pondorb\n' > "$w/host/AGENTS.md"
  cat > "$route/rsm1.meta" <<EOF
window=fm-remote:w1:p1
endpoint_task_id=rsm1
worktree=$w/host
project=$w/host
harness=claude
kind=apprentice
home=$w/host
backend=herdr
herdr_session=fm-remote
herdr_workspace_id=w1
herdr_tab_id=w1:t1
herdr_pane_id=w1:p1
EOF
  printf 'dead\n' > "$w/agent"
  cat > "$w/hostbin/herdr" <<SH
#!/usr/bin/env bash
condition=\$(cat '$w/agent')
case "\${1:-} \${2:-}" in
  "status --json") printf '{"server":{"running":true}}\n' ;;
  "pane get")
    if [ "\$condition" = gone ]; then
      printf '{"error":{"code":"pane_not_found"}}\n'
    else
      printf '{"result":{"pane":{"pane_id":"w1:p1"}}}\n'
    fi ;;
  "agent get")
    if [ "\$condition" = live ]; then
      printf '{"result":{"agent":{"agent_status":"idle"}}}\n'
    else
      printf '{"error":{"code":"agent_not_found"}}\n'
    fi ;;
  "pane process-info")
    printf '{"result":{"type":"pane_process_info","process_info":{"pane_id":"w1:p1","shell_pid":%s,"foreground_processes":[{"pid":%s,"name":"claude","argv0":"claude","argv":["claude"],"cmdline":"claude"}]}}}\n' "\$\$" "\$\$" ;;
esac
exit 0
SH
  chmod +x "$w/hostbin/herdr"
  cat > "$w/fakebin/ssh" <<SH
#!/usr/bin/env bash
while [ "\$#" -gt 0 ]; do
  case "\$1" in -o) shift 2 ;; --) shift; break ;; *) exit 90 ;; esac
done
shift 2
rargs=()
while IFS= read -r -d '' a; do rargs+=("\$a"); done \
  < <(perl -MMIME::Base64=decode_base64 -e 'print decode_base64(\$ARGV[0])' "\$4")
if [ "\${rargs[1]:-}" = update ]; then
  printf 'current: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n'
  exit 0
fi
exec env -u FM_STATE_OVERRIDE -u FM_DATA_OVERRIDE -u FM_CONFIG_OVERRIDE -u STATE \
  HOME='$w/account' PATH='$w/hostbin':"\$PATH" FM_HOME='$w/host' FM_ROOT_OVERRIDE='$ROOT' \
  "$ROOT/bin/\${rargs[0]}" "\${rargs[@]:1}"
SH
  printf '%s\n' "$w"
}

stop_on_host() {  # <w>: the operator's deliberate stop, run on the apprentice's host
  env HOME="$1/account" PATH="$1/hostbin:$PATH" HERDR_SESSION=fm-remote \
    FM_HOME="$ROOT" FM_ROOT_OVERRIDE="$ROOT" \
    FM_STATE_OVERRIDE="$1/host/state/parent-route" \
    FM_DATA_OVERRIDE="$1/host/data/.parent-route" \
    FM_CONFIG_OVERRIDE="$1/host/config" FM_BACKEND_REX_NO_AUTOSTART=1 \
    "$ROOT/bin/fm-control.sh" rsm1 exit 2>&1
}

# A remote apprentice is stopped on its own host, which holds the record. The
# primary learns of it only through the host's state verb, and an explicit
# launch there ends it even when the agent turns out to be running already.
test_remote_deliberate_stop_is_reported_by_its_host() {
  local w out condition parked
  w=$(make_remote_host_world remote-parked)
  parked='parked|parked|0|||stopped on purpose on its host lab-host; left stopped until an explicit bin/fm-spawn.sh rsm1 --apprentice'
  out=$(probe_remote "$w" poll)
  [ "$out" = 'relaunchable|dead|0|remote endpoint dead on its configured host|host=lab-host|' ] \
    || fail "a crashed remote agent with no stop on record should be relaunchable, got: $out"

  out=$(stop_on_host "$w") || fail "the host-side stop failed: $out"
  for condition in dead gone; do
    printf '%s\n' "$condition" > "$w/agent"
    out=$(probe_remote "$w" poll)
    [ "$out" = "$parked" ] || fail "a $condition remote endpoint stopped on its host should read parked, got: $out"
  done
  out=$(FM_HOME="$w/home" FM_SSH_BIN="$w/fakebin/ssh" "$ROOT/bin/fm-coven-state.sh" rsm1 2>&1)
  assert_contains "$out" "stopped on purpose on lab-host" "the state reader should name the deliberate stop"
  assert_not_contains "$out" "unknown-remote" "a deliberate stop is not an unknown remote state"

  printf 'live\n' > "$w/agent"
  out=$(FM_HOME="$w/home" FM_SSH_BIN="$w/fakebin/ssh" "$ROOT/bin/fm-on.sh" rsm1 \
    fm-remote-apprentice-control.sh launch rsm1 claude - - herdr < /dev/null 2>&1) \
    || fail "the explicit launch on the host failed: $out"
  printf 'dead\n' > "$w/agent"
  out=$(probe_remote "$w" poll)
  case "$out" in
    'relaunchable|dead|'*) ;;
    *) fail "a crash after an explicit launch must be recovered, got: $out" ;;
  esac
  pass "poll probe: a stop on the remote host reads parked until an explicit launch"
}

test_remote_state_ends_the_stop_of_a_running_apprentice() {
  local w route park out
  w=$(make_remote_host_world remote-leftover-record)
  route="$w/host/state/parent-route"
  park="$route/rsm1.control-parked"
  stop_on_host "$w" >/dev/null || fail "the host-side stop failed"
  printf 'live\n' > "$w/agent"

  hold_liveness_lock "$w" "$route" rsm1
  out=$(probe_remote "$w" poll)
  [ "$out" = 'alive|alive|0|||' ] || fail "a busy host lock changed the reported state, got: $out"
  assert_present "$park" "the state verb dropped the record while the host's liveness lock was busy"
  : > "$w/release"
  wait "$LIVENESS_LOCK_HOLDER" || fail "the lock holder fixture failed"

  out=$(probe_remote "$w" poll)
  [ "$out" = 'alive|alive|0|||' ] || fail "a running remote apprentice should read alive, got: $out"
  assert_absent "$park" "the state verb kept the stop record of a running apprentice"
  printf 'dead\n' > "$w/agent"
  out=$(probe_remote "$w" poll)
  case "$out" in
    'relaunchable|dead|'*) ;;
    *) fail "the next remote crash must be recovered, got: $out" ;;
  esac
  out=$(stop_on_host "$w") || fail "the state verb kept the host's liveness lock: $out"
  pass "poll probe: a running remote apprentice's leftover stop record is dropped on its host"
}

# A stop finishes on the host just after the state verb read the agent alive.
test_remote_state_keeps_a_stop_that_lands_after_its_read() {
  local w park out
  w=$(make_remote_host_world remote-stop-after-read)
  park="$w/host/state/parent-route/rsm1.control-parked"
  printf 'live\n' > "$w/agent"
  mv "$w/hostbin/herdr" "$w/hostbin/herdr-real"
  cat > "$w/hostbin/herdr" <<SH
#!/usr/bin/env bash
'$w/hostbin/herdr-real' "\$@"
rc=\$?
if [ "\${1:-} \${2:-}" = "agent get" ] && [ ! -e '$w/stopped' ]; then
  : > '$w/stopped'
  printf 'dead\n' > '$w/agent'
  printf 'parked_at=1 outcome=stopped\n' > '$park'
fi
exit "\$rc"
SH
  chmod +x "$w/hostbin/herdr"
  out=$(probe_remote "$w" poll)
  [ "$out" = 'alive|alive|0|||' ] || fail "precondition: the first read should precede the stop, got: $out"
  assert_grep 'parked_at=1 outcome=stopped' "$park" "the state verb dropped the record of a stop that had just finished"
  out=$(probe_remote "$w" poll)
  case "$out" in
    'parked|parked|'*) ;;
    *) fail "the finished stop should read parked, got: $out" ;;
  esac
  pass "poll probe: a stop that lands after the host's read keeps its record"
}

test_update_leaves_remote_deliberate_stop_alone() {
  local w out
  w=$(make_remote_host_world remote-parked-update)
  git init -q --bare "$w/origin.git"
  git -C "$w/origin.git" symbolic-ref HEAD refs/heads/main
  git init -q -b main "$w/main"
  mkdir -p "$w/main/bin"
  printf 'v1\n' > "$w/main/AGENTS.md"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$w/main/bin/fm-remote-apprentice-control.sh"
  chmod +x "$w/main/bin/fm-remote-apprentice-control.sh"
  git -C "$w/main" add -A
  git -C "$w/main" commit -qm c1
  git -C "$w/main" remote add origin "$w/origin.git"
  git -C "$w/main" push -q -u origin main
  git -C "$w/main" remote set-head origin main

  printf 'live\n' > "$w/agent"
  out=$(FM_ROOT_OVERRIDE="$w/main" FM_HOME="$w/home" FM_SSH_BIN="$w/fakebin/ssh" \
    "$ROOT/bin/fm-update.sh" 2>&1)
  assert_contains "$out" "restart-apprentices: fm-rsm1" "a live remote apprentice should restart on update"

  printf 'dead\n' > "$w/agent"
  stop_on_host "$w" >/dev/null || fail "the host-side stop failed"
  out=$(FM_ROOT_OVERRIDE="$w/main" FM_HOME="$w/home" FM_SSH_BIN="$w/fakebin/ssh" \
    "$ROOT/bin/fm-update.sh" 2>&1)
  assert_contains "$out" "remote apprentice rsm1: already current" "the update should still reach the host"
  assert_contains "$out" "restart-apprentices: none" "an update restarted an apprentice stopped on purpose"
  assert_contains "$out" "nudge-apprentices: none" "an update steered an apprentice stopped on purpose"
  pass "update: a remote apprentice stopped on purpose is neither restarted nor steered"
}

test_remote_poll_probe_unreachable_preserves_route() {
  local w out
  w=$(make_remote_probe_world probe-unreachable)

  out=$(probe_remote "$w" poll FM_FAKE_REMOTE_RC=255)
  [ "$out" = 'skipped|unknown|0|||remote host unavailable or endpoint state unknown; route preserved on lab-host' ] \
    || fail "ssh exit 255 must never read as a dead endpoint, got: $out"

  out=$(probe_remote "$w" poll FM_FAKE_REMOTE_RC=1)
  [ "$out" = 'skipped|unknown|0|||remote endpoint probe unreadable on lab-host' ] \
    || fail "a non-transport remote probe failure must stay inconclusive, got: $out"
  pass "poll probe: unreachable or inconclusive remote reads preserve the route"
}

# make_remote_probe_world_rex <name>: the same remote probe world on a rex
# route, whose fake ssh answers the doctor, the state verb, and the route verb
# separately so a full-mode probe exercises readiness plus the route re-check.
make_remote_probe_world_rex() {
  local name=$1 w fakebin
  w="$TMP_ROOT/$name"
  fakebin=$(fm_fakebin "$w")
  mkdir -p "$w/home/state" "$w/home/data" "$w/home/config"
  cat > "$w/home/state/rsm1.meta" <<EOF
window=remote:rsm1
kind=apprentice
harness=claude
remote_host=lab-host
remote_backend=rex
remote_rex_session_id=session:00000001-0000-7000-8000-000000000002
remote_rex_server=unix:///remote/rex.sock
remote_target=00000001-0000-7000-8000-000000000002:00000003-0000-7000-8000-000000000004
home=/remote/rsm1-home
EOF
  cat > "$w/home/data/apprentices.md" <<EOF
- rsm1 - Remote mate (host: lab-host; root: /remote/root; home: /remote/rsm1-home; scope: remote work; projects: alpha; added 2026-01-01)
EOF
  cat > "$fakebin/ssh" <<'SH'
#!/usr/bin/env bash
while [ "$#" -gt 0 ]; do
  case "$1" in -o) shift 2 ;; --) shift; break ;; *) exit 90 ;; esac
done
host=$1
entry=$2
shift 2
[ "$host" = lab-host ] || exit 91
[ "$entry" = fm-remote-entrypoint.sh ] || exit 92
argv_b64=$4
command_fields=$(perl -MMIME::Base64=decode_base64 -e '
  my $data=decode_base64($ARGV[0]);
  my @args=split(/\0/, $data);
  print join("\t", map { defined $_ ? $_ : "" } @args[0..2]);
' "$argv_b64")
IFS=$'\t' read -r command_name _command_action command_rel <<EOF
$command_fields
EOF
printf '%s %s %s\n' "$command_name" "$_command_action" "$command_rel" >> "${FM_FAKE_SSH_LOG:?}"
case "$command_name:$_command_action" in
  fm-remote-doctor.sh:*)
    [ -z "${FM_FAKE_DOCTOR_OUT:-}" ] || printf '%s\n' "$FM_FAKE_DOCTOR_OUT"
    exit "${FM_FAKE_DOCTOR_RC:-0}"
    ;;
  fm-remote-apprentice-control.sh:route)
    [ "${FM_FAKE_REMOTE_RC:-0}" -eq 0 ] || exit "$FM_FAKE_REMOTE_RC"
    printf 'schema=fm-remote-apprentice-control.v1\n'
    printf 'backend=%s\n' "${FM_FAKE_ROUTE_BACKEND:-rex}"
    printf 'target=%s\n' "${FM_FAKE_ROUTE_TARGET:-00000001-0000-7000-8000-000000000002:00000003-0000-7000-8000-000000000004}"
    printf 'rex_session_id=session:00000001-0000-7000-8000-000000000002\n'
    printf 'rex_server=unix:///remote/rex.sock\n'
    printf 'harness=claude\n'
    exit 0
    ;;
  fm-remote-apprentice-control.sh:state)
    printf '%s\n' "${FM_FAKE_REMOTE_REPLY:-alive}"
    exit "${FM_FAKE_REMOTE_RC:-0}"
    ;;
esac
exit 0
SH
  chmod +x "$fakebin/ssh"
  printf '%s\n' "$w"
}

test_remote_full_probe_rex_route() {
  local w out
  w=$(make_remote_probe_world_rex probe-rex)

  # A green readiness gate, an alive rex endpoint, and a matching route keep
  # the recorded rex backend live.
  out=$(probe_remote "$w" full)
  [ "$out" = 'alive|alive|0|||' ] || fail "a live rex route should stay a quiet no-op, got: $out"
  grep -q -- '--backend rex' "$w/ssh.log" \
    || fail "the readiness gate did not ask the remote doctor about rex: $(cat "$w/ssh.log")"
  pass "full probe: a live rex route stays alive through the rex readiness gate"
}

test_remote_full_probe_rex_backend_drift() {
  local w out
  w=$(make_remote_probe_world_rex probe-rex-drift)

  # The remote reports a different backend than this home recorded: a skip,
  # never a silent migration.
  out=$(probe_remote "$w" full FM_FAKE_ROUTE_BACKEND=herdr)
  [ "$out" = "skipped|alive|0|||alive remote endpoint runs on backend 'herdr', but this home recorded 'rex'; migrate or retire it explicitly" ] \
    || fail "a herdr route under a rex record must be reported, got: $out"

  out=$(probe_remote "$w" full FM_FAKE_ROUTE_BACKEND=tmux)
  [ "$out" = "skipped|alive|0|||alive remote endpoint is recorded on backend 'tmux'; migrate or retire it explicitly" ] \
    || fail "an unsupported remote backend must be reported, got: $out"
  pass "full probe: remote backend drift is reported, never migrated"
}

test_remote_full_probe_rex_readiness_verdicts() {
  local w out
  w=$(make_remote_probe_world_rex probe-rex-readiness)

  out=$(probe_remote "$w" full FM_FAKE_DOCTOR_RC=1 \
    FM_FAKE_DOCTOR_OUT='check rex-server=fixable: no persistent rex server answers')
  case "$out" in
    'skipped|unknown|0|||remote readiness failed on lab-host: check rex-server=fixable:'*) : ;;
    *) fail "a rex readiness gap must be reported, got: $out" ;;
  esac

  out=$(probe_remote "$w" full FM_FAKE_DOCTOR_RC=255)
  [ "$out" = 'skipped|unknown|0|||remote host unavailable or endpoint state unknown; route preserved on lab-host' ] \
    || fail "an unreachable rex readiness probe must preserve the route, got: $out"
  pass "full probe: rex readiness gaps and unreachable hosts stay explicit"
}

test_remote_full_probe_readiness_reason_ignores_notes() {
  local w out doctor_out
  w=$(make_remote_probe_world probe-readiness-note)

  # bin/fm-remote-doctor.sh's line protocol: a note never blocks readiness, so
  # a failed gate whose only blocker is a missing required tool must name that
  # tool, never the note's operator action.
  doctor_out=$(printf '%s\n' \
    'mode=check' \
    'required tasks-axi=OUTDATED (incompatible)' \
    'check herdr-server=ok: session fm-remote is running' \
    "check herdr-detached=note: session fm-remote's server does not lead its own session (detached_server_daemon=false)" \
    'action: herdr-detached: only to save this host in herdr, replace the server by live handoff' \
    'error: required tools do not resolve on the remote runtime PATH: tasks-axi' \
    'error: this host is not ready for a remote apprentice')
  out=$(probe_remote "$w" full FM_FAKE_REMOTE_RC=1 FM_FAKE_REMOTE_REPLY="$doctor_out")
  [ "$out" = 'skipped|unknown|0|||remote readiness failed on lab-host: error: required tools do not resolve on the remote runtime PATH: tasks-axi' ] \
    || fail "a readiness failure must name its blocking cause, not a note's action, got: $out"
  pass "full probe: a non-blocking doctor note never becomes the readiness failure reason"
}

test_remote_full_probe_legacy_record_defaults_herdr() {
  local w out
  w=$(make_remote_probe_world_rex probe-legacy)

  # A record written before rex existed carries no remote_backend; it is a
  # herdr route, so the gate asks the doctor about herdr and a herdr route
  # reply keeps it alive.
  sed -i.bak '/^remote_backend=/d;/^remote_rex_/d' "$w/home/state/rsm1.meta"
  rm -f "$w/home/state/rsm1.meta.bak"
  printf 'remote_herdr_session=fm-remote\nremote_target=fm-remote:w1:p1\n' >> "$w/home/state/rsm1.meta"
  out=$(probe_remote "$w" full FM_FAKE_ROUTE_BACKEND=herdr)
  [ "$out" = 'alive|alive|0|||' ] || fail "a legacy route should stay alive on herdr, got: $out"
  grep -q -- '--backend herdr' "$w/ssh.log" \
    || fail "a legacy record did not ask the remote doctor about herdr: $(cat "$w/ssh.log")"
  pass "full probe: a record without remote_backend stays a herdr route"
}

test_tmux_agent_state_classifies
test_tmux_agent_state_rejects_malformed_targets_before_probe
test_herdr_agent_state_preserves_husk_classifier
test_agent_state_dispatcher_and_compatibility
test_sweep_respawns_confirmed_dead_apprentice
test_relaunch_reports_carry_an_unconfirmed_claude_start
test_sweep_respawns_on_the_recorded_backend
test_sweep_respawns_finished_hc_apprentice_in_its_home
test_sweep_recovers_the_durable_apprentice_account
test_sweep_serializes_distinct_apprentice_relaunches
test_sweep_keeps_tmux_best_effort_kill_when_close_fails
test_sweep_leaves_alive_apprentice_untouched
test_sweep_leaves_deliberately_stopped_apprentice_stopped
test_refused_launch_keeps_the_stop_record
test_check_ends_the_stop_of_a_running_apprentice
test_inconclusive_check_keeps_the_stop_record
test_unremovable_stop_record_keeps_the_alive_verdict
test_exit_records_the_stop_before_the_agent_dies
test_check_during_an_exit_keeps_its_record
test_failed_exit_leaves_no_new_record
test_exit_refuses_while_a_relaunch_is_in_progress
test_exit_waits_out_a_short_liveness_check
test_stop_during_relaunch_wait_prevents_the_relaunch
test_sweep_is_quiet_when_a_stop_lands_during_its_wait
test_sweep_respawns_authoritatively_missing_pi_apprentice
test_sweep_respawns_authoritatively_missing_pi_signed_apprentice
test_sweep_never_acts_on_ambiguous_existing_process
test_sweep_never_acts_on_transient_unreadability
test_sweep_reports_missing_endpoint_relaunch_failure
test_refused_relaunch_keeps_the_record_and_its_bound
test_sweep_never_acts_on_unverified_harness_dead_reading
test_sweep_honors_relaunch_pause
test_sweep_pauses_when_runtime_not_installed
test_sweep_paused_mate_recovers_after_install
test_explicit_relaunch_checks_claude_only_for_an_existing_apprentice
test_sweep_converges_no_retouch_once_alive
test_sweep_skipped_under_detect_only
test_sweep_noop_with_no_apprentice_meta
test_sweep_skips_mate_whose_liveness_lock_is_held
test_relaunch_waits_for_other_mates_relaunch_lock
test_sweep_refuses_relaunch_on_ledger_errors
test_remote_poll_probe_maps_states
test_remote_poll_probe_unreachable_preserves_route
test_remote_deliberate_stop_is_reported_by_its_host
test_remote_state_ends_the_stop_of_a_running_apprentice
test_remote_state_keeps_a_stop_that_lands_after_its_read
test_update_leaves_remote_deliberate_stop_alone
test_remote_full_probe_rex_route
test_remote_full_probe_rex_backend_drift
test_remote_full_probe_rex_readiness_verdicts
test_remote_full_probe_readiness_reason_ignores_notes
test_remote_full_probe_legacy_record_defaults_herdr

echo "# all fm-apprentice-liveness tests passed"
