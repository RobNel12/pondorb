#!/usr/bin/env bash
# Live guard for bin/fm-spawn.sh's Claude launch gate (live-harness-optin
# family). The portable regression in tests/fm-spawn-claude-launch-gate.test.sh
# replays recorded screens; this guard runs the real bin/fm-spawn.sh against the
# INSTALLED claude in a private tmux server and fails naming its version.
#
# The bypass-permissions warning is accepted per Claude config directory, so
# the launch goes into a fresh temporary CLAUDE_CONFIG_DIR seeded only with
# onboarding and the trust of the directories the launch grants; the spawn
# itself registers the apprentice home's trust there.
# Real Claude must stop at the warning, and the spawn must refuse naming it and
# that directory, close the pane, keep no record, and leave the acceptance
# unwritten. A second launch, in auto mode so that warning stays away, goes into
# a home whose CLAUDE.md imports a file outside it: real Claude must stop at its
# external-imports dialog, and the spawn must refuse naming it and the answer a
# retry needs, without answering it. No prompt reaches a model and no credential
# store is read, so this spends no model tokens and runs wherever tmux and
# claude are installed.
# A missing claude is reported and skipped; a run that checked nothing fails.
#
# Refresh docs/verification/runtime-backends.md ("Claude launch gate") from
# this guard after a Claude upgrade.
set -u
# shellcheck source=tests/fixtures.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixtures.sh"

fm_live_gate default-on FM_CLAUDE_LAUNCH_GATE_LIVE tmux

REAL_TMUX=$(command -v tmux)
SOCKET="fm-claude-gate-$$"
LAB=$(mktemp -d "${TMPDIR:-/tmp}/fm-claude-gate-live.XXXXXX")
cleanup_all() {
  "$REAL_TMUX" -L "$SOCKET" kill-server >/dev/null 2>&1 || true
  if [ -n "${LAB:-}" ]; then
    # fm-spawn leaves the per-task git hooks directory read-only.
    chmod -R u+w "$LAB" 2>/dev/null || true
    rm -rf "$LAB"
  fi
  fm_test_cleanup
}
trap cleanup_all EXIT
note() { printf '# %s\n' "$1"; }

if ! CLAUDE_BIN=$(command -v claude 2>/dev/null) || [ ! -x "$CLAUDE_BIN" ]; then
  case "${FM_CLAUDE_LAUNCH_GATE_LIVE:-${FM_LIVE:-}}" in
    1) fail 'claude is not installed, so the Claude launch gate could not be checked' ;;
  esac
  note 'skip: claude is not installed on this machine, so the Claude launch gate is unverified here'
  printf 'skip: live: claude absent\n'
  exit 0
fi
VERSION=$("$CLAUDE_BIN" --version 2>/dev/null | head -1 | tr -d '\r') || VERSION=
[ -n "$VERSION" ] || VERSION=unknown

mkdir -p "$LAB/shim"
cat > "$LAB/shim/tmux" <<SH
#!/usr/bin/env bash
exec "$REAL_TMUX" -L "$SOCKET" "\$@"
SH
chmod +x "$LAB/shim/tmux"

primary="$LAB/primary"
cfg="$LAB/claude config"
fm_test_spawn_home "$primary" claude
mkdir -p "$cfg" "$LAB/user-home"
# The launch's --add-dir grants sit under the primary home and this code root.
# Claude 2.1.357 asks before adding a directory it has not trusted, which the
# operator's own config has answered for a real home, so this lab trusts both.
printf '{"hasCompletedOnboarding":true,"theme":"dark","projects":{"%s":{"hasTrustDialogAccepted":true},"%s":{"hasTrustDialogAccepted":true}}}\n' \
  "$(cd "$primary" && pwd -P)" "$(cd "$ROOT" && pwd -P)" > "$cfg/.claude.json"

# launch_refused <id> [claude-md]: launch real Claude through the real spawn into
# a fresh apprentice home, which must be refused with its pane closed and no
# record kept. Leaves the spawn's output in $out.
launch_refused() {
  local id=$1 sm="$LAB/$1" started rc=0 elapsed pane windows
  mkdir -p "$sm/bin" "$sm/data" "$sm/state" "$sm/config" "$sm/projects"
  printf '# Pondorb\n' > "$sm/AGENTS.md"
  [ -z "${2:-}" ] || printf '%s\n' "$2" > "$sm/CLAUDE.md"
  printf '%s\n' "$id" > "$sm/.fm-apprentice-home"
  printf 'charter\n' > "$sm/data/charter.md"
  fm_git_init_commit "$sm"
  started=$(date +%s)
  out=$(FM_BACKEND=tmux FM_ROOT_OVERRIDE="$ROOT" FM_HOME="$primary" \
    HOME="$LAB/user-home" CLAUDE_CONFIG_DIR="$cfg" \
    FM_STATE_OVERRIDE="$primary/state" FM_DATA_OVERRIDE="$primary/data" \
    FM_PROJECTS_OVERRIDE="$primary/projects" FM_CONFIG_OVERRIDE="$primary/config" \
    FM_SPAWN_NO_GUARD=1 FM_CLAUDE_START_POLLS=60 FM_CLAUDE_START_POLL_INTERVAL=0.5 \
    env -u TMUX -u TMUX_PANE PATH="$LAB/shim:$PATH" \
    "$ROOT/bin/fm-spawn.sh" "$id" "$sm" claude --apprentice 2>&1) || rc=$?
  elapsed=$(($(date +%s) - started))
  note "claude $VERSION: spawn exited $rc after ${elapsed}s"
  note "$(printf '%s\n' "$out" | grep -m1 '^error:' || true)"
  # On a failure, show what the pane holds now, if the spawn left it open.
  pane=$("$REAL_TMUX" -L "$SOCKET" capture-pane -p -t "pondorb:fm-$id" -S -40 2>/dev/null || true)
  [ -z "$pane" ] || out="$out
--- pane fm-$id ---
$pane"
  [ "$rc" -ne 0 ] || fail "claude $VERSION: the parked launch of $id was not refused: $out"
  case "$out" in *'has its instructions'*|*"spawned $id"*) fail "claude $VERSION: a refused launch printed the success lines: $out" ;; esac
  assert_absent "$primary/state/$id.meta" "claude $VERSION: the refused launch kept its record"
  windows=$("$REAL_TMUX" -L "$SOCKET" list-windows -a -F '#{window_name}' 2>/dev/null || true)
  case $'\n'"$windows"$'\n' in *$'\n'"fm-$id"$'\n'*) fail "claude $VERSION: the parked Claude window was left open: $windows" ;; esac
}

launch_refused sm-gate
assert_contains "$out" 'Claude stopped at its bypass-permissions warning' \
  "claude $VERSION: the refusal did not name the real bypass-permissions warning: $out"
assert_contains "$out" "the Claude config directory this launch uses, $cfg" \
  "claude $VERSION: the refusal did not name the launch's config directory: $out"
for f in "$cfg/.claude.json" "$cfg/settings.json"; do
  [ ! -f "$f" ] || ! grep -q 'skipDangerousModePermissionPrompt' "$f" \
    || fail "claude $VERSION: the bypass acceptance was written into $f"
done
pass "claude $VERSION: a real launch at its bypass-permissions warning refuses the spawn, names the config directory, closes the pane, and writes no acceptance"

printf 'auto\n' > "$primary/config/claude-permission-mode"
printf 'outside\n' > "$LAB/outside.md"
launch_refused sm-imports "@$LAB/outside.md"
assert_contains "$out" 'Claude stopped at its external CLAUDE.md imports dialog' \
  "claude $VERSION: the refusal did not name the real imports dialog: $out"
assert_contains "$out" "choose 'Yes, allow external imports'" \
  "claude $VERSION: the refusal did not name the answer a retry needs: $out"
[ "$(jq '[.projects[] | select(.hasClaudeMdExternalIncludesApproved or .hasClaudeMdExternalIncludesWarningShown)] | length' "$cfg/.claude.json")" = 0 ] \
  || fail "claude $VERSION: the refused launch recorded an answer to the imports dialog"
pass "claude $VERSION: a real launch at its external-imports dialog refuses the spawn, names the answer a retry needs, closes the pane, and records no answer"
