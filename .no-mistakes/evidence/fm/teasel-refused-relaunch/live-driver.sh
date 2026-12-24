#!/usr/bin/env bash
# Live driver: real bin/fm-spawn.sh / bin/fm-watch.sh + real tmux (private
# socket) + the installed claude, in a disposable marked lab home.
# Usage: live-driver.sh <code-root> <mode: manual|watch> <label>
set -u
ROOT=$1 MODE=$2 LABEL=$3
REAL_TMUX=$(command -v tmux)
SOCKET="fm-lab-relaunch-$$"
LAB=$(mktemp -d "${TMPDIR:-/tmp}/fm-lab.XXXXXX")
cleanup() {
  "$REAL_TMUX" -L "$SOCKET" kill-server >/dev/null 2>&1 || true
  chmod -R u+w "$LAB" 2>/dev/null || true
  rm -rf "$LAB"
}
trap cleanup EXIT
say() { printf '%s\n' "$*"; }
say "=== $LABEL: code root $(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || basename "$ROOT"), $(claude --version | head -1), $($REAL_TMUX -V)"

primary="$LAB/primary"
"$ROOT/bin/fm-lab-home.sh" create "$primary" >/dev/null || { say "lab home create failed"; exit 2; }
touch "$primary/state/.last-watcher-beat"
printf 'claude\n' > "$primary/config/coven-harness"
mkdir -p "$LAB/shim" "$LAB/user-home" "$LAB/cfg"
cat > "$LAB/shim/tmux" <<SH
#!/usr/bin/env bash
exec "$REAL_TMUX" -L "$SOCKET" "\$@"
SH
chmod +x "$LAB/shim/tmux"
cfg="$LAB/cfg"
printf '{"hasCompletedOnboarding":true,"theme":"dark","projects":{"%s":{"hasTrustDialogAccepted":true},"%s":{"hasTrustDialogAccepted":true}}}\n' \
  "$(cd "$primary" && pwd -P)" "$(cd "$ROOT" && pwd -P)" > "$cfg/.claude.json"

id=sm1
sm="$LAB/$id"
mkdir -p "$sm/bin" "$sm/data" "$sm/state" "$sm/config" "$sm/projects"
printf '# Pondorb\n' > "$sm/AGENTS.md"
printf '%s\n' "$id" > "$sm/.fm-apprentice-home"
printf 'charter\n' > "$sm/data/charter.md"
printf '%s\n' 'projects/' 'state/' 'data/' 'config/' '.no-mistakes/' > "$sm/.gitignore"
git -C "$sm" init -q -b main
git -C "$sm" add -A
git -C "$sm" -c user.name=lab -c user.email=lab@example.invalid commit -qm initial

# The apprentice's existing task record: its window is gone (the agent died).
meta="$primary/state/$id.meta"
printf 'window=pondorb:fm-%s\nkind=apprentice\nharness=claude\nhome=%s\n' "$id" "$sm" > "$meta"
cp -p "$meta" "$LAB/meta.before"
say "--- record before:"; sed "s|$LAB|<lab>|g" "$meta"

scrub=(env -u TMUX -u TMUX_PANE -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_SESSION_ID
  -u CLAUDE_CODE_CHILD_SESSION -u CLAUDE_PID -u CLAUDE_EFFORT -u CLAUDE_CODE_MESSAGING_SOCKET
  -u CLAUDE_CODE_MESSAGING_TOKEN -u CLAUDE_CODE_CHILD_NOTES_DIR -u CLAUDE_CODE_SESSION_ATTENDED
  -u CLAUDE_CODE_STARTER_READS_FOLDER_SETTINGS -u CLAUDE_CODE_EXECPATH
  -u FM_ROOT_OVERRIDE -u FM_STATE_OVERRIDE -u FM_DATA_OVERRIDE -u FM_CONFIG_OVERRIDE -u FM_PROJECTS_OVERRIDE
  -u FM_GATE_REFUSE_BYPASS
  PATH="$LAB/shim:$PATH" FM_BACKEND=tmux FM_HOME="$primary" HOME="$LAB/user-home" CLAUDE_CONFIG_DIR="$cfg"
  FM_CLAUDE_START_POLLS=60 FM_CLAUDE_START_POLL_INTERVAL=0.5)

state_report() {  # what supervision can see after the attempt
  if [ -e "$meta" ]; then
    if cmp -s "$LAB/meta.before" "$meta"; then say "RECORD: present, byte-identical to before"
    else say "RECORD: present but CHANGED:"; diff "$LAB/meta.before" "$meta" | sed "s|$LAB|<lab>|g"; fi
  else say "RECORD: ABSENT (state/$id.meta is gone)"; fi
  say "COPIES: $(find "$primary/state" -name ".$id.meta.*" | wc -l | tr -d ' ') leftover .$id.meta.* files"
  say "WINDOWS: [$("$REAL_TMUX" -L "$SOCKET" list-windows -a -F '#{window_name}' 2>/dev/null | tr '\n' ' ')]"
  say "CLAUDE PROCS in lab: $(pgrep -f "CLAUDE_CONFIG_DIR=$cfg|$sm" -c 2>/dev/null || true) (pane pids: $("$REAL_TMUX" -L "$SOCKET" list-panes -a -F '#{pane_pid}:#{pane_current_command}' 2>/dev/null | tr '\n' ' '))"
}

if [ "$MODE" = manual ]; then
  rc=0
  out=$("${scrub[@]}" FM_SPAWN_NO_GUARD=1 "$ROOT/bin/fm-spawn.sh" "$id" "$sm" claude --apprentice 2>&1) || rc=$?
  say "--- fm-spawn.sh $id <sm-home> claude --apprentice  -> exit $rc"
  printf '%s\n' "$out" | sed "s|$LAB|<lab>|g" | cut -c1-400
  state_report
  say "--- status log:"; sed "s|$LAB|<lab>|g" "$primary/state/$id.status" 2>/dev/null | cut -c1-300
else
  for leg in ${LEGS:-1 2 3 4 5}; do
    rm -f "$primary/state/.apprentice-liveness-tick"
    rc=0
    out=$("${scrub[@]}" FM_APPRENTICE_LIVENESS_SECS=1 FM_POLL=1 FM_SIGNAL_GRACE=0 FM_CHECK_INTERVAL=999999 FM_HEARTBEAT=999999 \
      timeout ${LEG_TIMEOUT:-150} "$ROOT/bin/fm-watch.sh" 2>&1) || rc=$?
    say "--- watcher leg $leg (fm-watch.sh exit $rc):"
    printf '%s\n' "$out" | sed "s|$LAB|<lab>|g" | cut -c1-500
    state_report
    "${scrub[@]}" "$ROOT/bin/fm-wake-drain.sh" > /dev/null 2> "$LAB/drain.err" || true
    seq=$(sed -n 's/^WAKE_ACK_REQUIRED:.*--ack-through \([0-9][0-9]*\).*$/\1/p' "$LAB/drain.err")
    gen=$(sed -n 's/^WAKE_ACK_REQUIRED:.*--recovery-generation \([A-Za-z0-9._-][A-Za-z0-9._-]*\).*$/\1/p' "$LAB/drain.err")
    [ -z "$seq" ] || [ -z "$gen" ] ||
      "${scrub[@]}" "$ROOT/bin/fm-wake-drain.sh" --ack-through "$seq" --recovery-generation "$gen" > /dev/null 2>&1 || true
  done
  say "--- relaunch ledger (state/.apprentice-relaunch-$id):"
  cat "$primary/state/.apprentice-relaunch-$id" 2>/dev/null | sed "s|$LAB|<lab>|g"
  say "--- bound marker: $(ls "$primary/state/.apprentice-relaunch-bound-$id" 2>/dev/null | sed "s|$LAB|<lab>|g" || true)"
  say "--- status log:"; sed "s|$LAB|<lab>|g" "$primary/state/$id.status" 2>/dev/null | cut -c1-300
fi
