#!/usr/bin/env bash
# driver.sh <scenario> [code-root]: real claude + real fm-spawn/fm-control + private tmux,
# disposable lab home and Claude config; only the model API is a localhost emulator.
set -u
WT=$PWD; ROOT=${2:-$WT}; HERE=$(cd "$(dirname "$0")" && pwd)
unset FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_CONFIG_OVERRIDE FM_PROJECTS_OVERRIDE FM_GATE_REFUSE_BYPASS FM_HOME TMUX TMUX_PANE
for v in $(env | sed -n 's/^\(CLAUDE[A-Z_]*\)=.*/\1/p'); do unset "$v"; done
LAB=$(mktemp -d /tmp/fm-lab.XXXXXX); X=$(mktemp -d /tmp/fm-labx.XXXXXX)
"$WT/bin/fm-lab-home.sh" create "$LAB" >/dev/null; mkdir -p "$LAB/tmux" "$X/home" "$X/cfg"
S="$LAB/tmux/tmux-$(id -u)/fm-lab"; T() { tmux -S "$S" "$@"; }
node "$HERE/emulator.js" "$X/port" & EMU=$!
cleanup() { [ ! -S "$S" ] || T kill-server; kill $EMU 2>/dev/null; wait $EMU 2>/dev/null; sleep 1; chmod -R u+w "$X" "$LAB" 2>/dev/null; rm -rf "$X" "$LAB"; [ -e "$X" ] || [ -e "$LAB" ] || echo "(lab removed)"; }
trap cleanup EXIT
until [ -s "$X/port" ]; do sleep .1; done
# a git identity and quiet shell for the disposable user home
printf '[user]\n name=Lab\n email=lab@example.invalid\n' > "$X/home/.gitconfig"
key=sk-ant-lab-key-0000000000000000000000
jq -n --arg k "${key: -20}" --arg a "$LAB" --arg b "$ROOT" --arg c "$X" '{hasCompletedOnboarding:true,theme:"dark",customApiKeyResponses:{approved:[$k],rejected:[]},projects:({($a):{hasTrustDialogAccepted:true},($b):{hasTrustDialogAccepted:true}})}' > "$X/cfg/.claude.json"
export HOME="$X/home" CLAUDE_CONFIG_DIR="$X/cfg" ANTHROPIC_API_KEY=$key ANTHROPIC_BASE_URL="http://127.0.0.1:$(cat "$X/port")" FM_HOME="$LAB" TMUX_TMPDIR="$LAB/tmux" CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 DISABLE_AUTOUPDATER=1 SHELL=/bin/bash FM_SPAWN_NO_GUARD=1
echo claude > "$LAB/config/coven-harness"; touch "$LAB/state/.last-watcher-beat"
(unset NO_MISTAKES_GATE; tmux -L fm-lab new-session -d -s primary -x 160 -y 45 -c "$X" bash --norc)
export TMUX="$S,$(T display -p '#{pid}'),0" TMUX_PANE="$(T display -p -t primary '#{pane_id}')" FM_BACKEND=tmux
P="$X/proj"; git init -q -b main "$P"; echo hi > "$P/README.md"; printf '.claude/\n' > "$P/.gitignore"; [ "$1" != imports ] || { echo outside > "$X/outside.md"; echo "@$X/outside.md" > "$P/CLAUDE.md"; }
git -C "$P" add -A; git -C "$P" commit -qm initial; git clone -q --bare "$P" "$X/o.git"; git -C "$P" remote add origin "file://$X/o.git"; git -C "$P" fetch -q; git -C "$P" remote set-head origin main
brief() { mkdir -p "$LAB/data/$1"; { [ -z "${2:-}" ] || echo "Delivery contract: mode=$2"; printf '# Task\n## Wizard'"'"'s intent\nSay hello.\n\n## Pondorb spec\nSay hello.\n'; } > "$LAB/data/$1/brief.md"; }
run() { local s rc; echo; echo "\$ $*"; s=$(date +%s); (cd "$ROOT" && "$@") > "$X/out" 2>&1; rc=$?; grep -v '^fm-gate-refuse' "$X/out"; echo "[exit $rc, $(($(date +%s)-s))s]"; }
pane() { echo "--- pane $1 ---"; T capture-pane -p -t "primary:$1" | grep -v '^ *$' | tail -${2:-14}; echo "--- end ---"; }
facts() { echo "windows: $(T list-windows -t primary -F '#{window_name}(#{pane_current_command})' | tr '\n' ' ')| record $1: $([ -e "$LAB/state/$1.meta" ] && echo present || echo absent) | bypass accepted: $(accepted)"; }
accepted() { grep -qs '"skipDangerousModePermissionPrompt": *true' "$X/cfg/settings.json" "$X/cfg/.claude.json" && echo yes || echo no; }
accept() { echo '{"skipDangerousModePermissionPrompt":true}' > "$X/cfg/settings.json"; echo "(operator acceptance pre-seeded)"; }
unaccept() { rm -f "$X/cfg/settings.json"; echo "(acceptance removed)"; }
operator() { # the printed remedy, done by hand in the operator's own window
  T new-window -d -t primary -n operator -c "$ROOT" "claude --dangerously-skip-permissions"; for _ in $(seq 40); do T capture-pane -p -t primary:operator | grep -q 'Yes, I accept' && break; sleep .5; done; sleep 1; pane operator 6
  T send-keys -t primary:operator Down; sleep .5; T send-keys -t primary:operator Enter; for _ in $(seq 20); do [ "$(accepted)" = yes ] && break; sleep .5; done; echo "(operator chose 'Yes, I accept'; stored: $(accepted))"; T kill-window -t primary:operator; }
echo "== $1 | code: $(basename "$ROOT") | $(claude --version)"
case $1 in
scout-relaunch) accept; brief a1; run bin/fm-spawn.sh a1 "$P" --scout; pane fm-a1; facts a1
  w=$(sed -n 's/^worktree=//p' "$LAB/state/a1.meta"); echo precious > "$w/uncommitted.txt"; unaccept
  run bin/fm-control.sh a1 relaunch --note exited; facts a1; cmd=$(sed -n 's/.*then run \(bin.*\)$/\1/p' "$X/out" | head -1); echo "printed command: $cmd"
  operator; run bash -c "$cmd"; sleep 2; pane fm-a1; facts a1
  echo "uncommitted work: $(cat "$w/uncommitted.txt"); same worktree: $([ "$w" = "$(sed -n 's/^worktree=//p' "$LAB/state/a1.meta")" ] && echo yes || echo no)";;
ship) brief b1 local-only; run bin/fm-spawn.sh b1 "$P" --mode local-only --yolo off; facts b1; [ "$ROOT" = "$WT" ] || { sleep 5; pane fm-b1; facts b1; exit; }
  operator; run bin/fm-spawn.sh b1 "$P" --mode local-only --yolo off; sleep 2; pane fm-b1; facts b1;;
unconfirmed) accept; jq '.customApiKeyResponses.approved=[]' "$X/cfg/.claude.json" > "$X/t" && mv "$X/t" "$X/cfg/.claude.json"
  brief c1; run bin/fm-spawn.sh c1 "$P" --scout; pane fm-c1; facts c1
  brief c2; echo; echo "== TERM during the wait"; (cd "$ROOT"; exec bin/fm-spawn.sh c2 "$P" --scout) > "$X/o2" 2>&1 & p=$!
  for _ in $(seq 60); do T capture-pane -p -t primary:fm-c2 2>/dev/null | grep -q 'use this API key' && break; sleep .5; done; sleep 1; kill -TERM $p; wait $p; echo "[exit $?]"; grep -v ^fm-gate "$X/o2"; pane fm-c2 6; facts c2;;
raw) brief d1; run bin/fm-spawn.sh d1 "$P" 'claude --dangerously-skip-permissions hello' --scout; facts d1; accept
  run bin/fm-spawn.sh d1 "$P" 'claude --dangerously-skip-permissions hello' --scout; sleep 2; pane fm-d1; facts d1
  mkdir "$X/cfg2"; cp "$X/cfg/.claude.json" "$X/cfg/settings.json" "$X/cfg2/"; jq --arg a "$LAB" --arg b "$ROOT" '.projects|=with_entries(select(.key==$a or .key==$b))' "$X/cfg/.claude.json" > "$X/cfg2/.claude.json"
  brief d2; run bin/fm-spawn.sh d2 "$P" "CLAUDE_CONFIG_DIR=$X/cfg2 claude --dangerously-skip-permissions hello" --scout; facts d2;;
apprentice) m() { git init -q -b main "$X/$1"; mkdir -p "$X/$1"/{bin,data,state,config,projects}; echo '# Pondorb' > "$X/$1/AGENTS.md"; echo "$1" > "$X/$1/.fm-apprentice-home"; echo charter > "$X/$1/data/charter.md"; git -C "$X/$1" add AGENTS.md; git -C "$X/$1" commit -qm i; }
  m e1; m e2; accept; run bin/fm-spawn.sh e1 "$X/e1" claude --apprentice; sleep 2; pane fm-e1; facts e1
  run bin/fm-spawn.sh e2 "$X/e2" 'claude --dangerously-skip-permissions hello' --apprentice; facts e2
  unaccept; echo auto > "$LAB/config/claude-permission-mode"; brief e3; run bin/fm-spawn.sh e3 "$P" --scout; pane fm-e3 6; facts e3;;
imports) accept; brief f1 local-only; run bin/fm-spawn.sh f1 "$P" --mode local-only --yolo off; facts f1; echo "answers recorded: $(jq '[.projects[]|select(.hasClaudeMdExternalIncludesWarningShown)]|length' "$X/cfg/.claude.json")";;
stale) accept; brief g1; run bin/fm-spawn.sh g1 "$P" --scout; unaccept; run bin/fm-control.sh g1 relaunch --note x; facts g1
  accept; echo "(API key approval withdrawn, so a DIFFERENT prompt shows below the old warning)"; jq '.customApiKeyResponses.approved=[]' "$X/cfg/.claude.json" > "$X/t" && mv "$X/t" "$X/cfg/.claude.json"
  FM_CLAUDE_START_POLLS=24 run bin/fm-control.sh g1 relaunch --note y; pane fm-g1 24; facts g1;;
esac
