#!/usr/bin/env bash
# Live lab: real treehouse + real tmux + real git, real bin/fm-teardown.sh, in a disposable lab home.
# usage: live-teardown-lab.sh <code-root> <scenario> [files]
# scenarios: clean | late-edit | late-commit | late-corrupt | corrupt | unlanded
set -u
CODE=$1 SC=$2 FILES=${3:-20000}
WTREE={run-worktree}
LAB=$(mktemp -d "${TMPDIR:-/tmp}/fm-lab.XXXXXX"); LAB=$(cd "$LAB" && pwd -P)
"$WTREE/bin/fm-lab-home.sh" create "$LAB" >/dev/null || exit 2
SOCKD=$("$WTREE/bin/fm-lab-home.sh" tmux-dir "$LAB")
SOCK=$SOCKD/tmux-$(id -u)/fm-lab
X=$(mktemp -d "${TMPDIR:-/tmp}/fm-labx.XXXXXX"); X=$(cd "$X" && pwd -P)
cleanup(){ [ -S "$SOCK" ] && tmux -S "$SOCK" kill-server; sleep 0.5; "$WTREE/bin/fm-lab-home.sh" teardown "$LAB"; chmod -R u+w "$LAB" "$X"; rm -rf "$LAB" "$X"; }
trap cleanup EXIT
unset FM_GATE_REFUSE_BYPASS FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_CONFIG_OVERRIDE FM_PROJECTS_OVERRIDE TMUX TMUX_PANE
mkdir -p "$X/home" "$X/shim" "$X/nm"
# no-mistakes is not under test: keep teardown away from the operator's daemon.
printf '#!/bin/sh\nexit 0\n' > "$X/shim/no-mistakes"; chmod +x "$X/shim/no-mistakes"
export HOME=$X/home NM_HOME=$X/nm TREEHOUSE_ROOT=$X/pool PATH="$X/shim:$PATH" FM_HOME=$LAB SHELL=/bin/bash
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
git init -q --bare -b main "$X/origin.git"
git clone -q "$X/origin.git" "$X/seed" 2>/dev/null
( cd "$X/seed"; git checkout -q -b main 2>/dev/null; mkdir -p d; python3 - "$FILES" <<'P'
import os,sys
for i in range(int(sys.argv[1])):
    os.makedirs(f"d/{i%200}",exist_ok=True); open(f"d/{i%200}/f{i}","w").write(f"{i}\n")
P
git add -A; git commit -qm base; git push -q origin main )
P=$LAB/projects/demo; git clone -q "$X/origin.git" "$P"; git -C "$P" remote set-head origin main
T="tmux -S $SOCK"
mkdir -p "$SOCKD/tmux-$(id -u)"; chmod 700 "$SOCKD/tmux-$(id -u)"
$T -f /dev/null new-session -d -s pondorb -n keep -x 200 -y 50 -c "$P" bash --norc
waitwt(){ for _ in $(seq 300); do p=$($T display-message -p -t "pondorb:$1" '#{pane_current_path}'); case $p in "$X"/pool/*) echo "$p"; return;; esac; sleep 0.1; done; echo "NO-WT($p)"; $T capture-pane -p -t "pondorb:$1" >&2; }
for w in fm-task-x1 fm-other-y2; do $T new-window -d -t pondorb: -n $w -c "$P" bash --norc; sleep 0.3; $T send-keys -t pondorb:$w 'treehouse get' Enter; eval "WT_${w##*-}=\$(waitwt $w)"; sleep 1; done
WT=$WT_x1
git -C "$WT" checkout -q -b fm/task-x1; echo work > "$WT/work.txt"; git -C "$WT" add work.txt; git -C "$WT" commit -qm work
git -C "$WT" push -q origin fm/task-x1; git -C "$P" fetch -q
. "$WTREE/bin/fm-wake-lib.sh" >/dev/null 2>&1; fm_treehouse_slot_owner_claim "$WT" task-x1 "$LAB"
printf '%s\n' "window=pondorb:fm-task-x1" endpoint_task_id=task-x1 "worktree=$WT" "project=$P" kind=ship mode=no-mistakes spawn_gen=lab-task-x1 > "$LAB/state/task-x1.meta"
touch "$LAB/state/.last-watcher-beat"
GD=$(git -C "$WT" rev-parse --absolute-git-dir)
# A background worker in the copy that writes when it is told to stop, then exits.
late(){ printf '%s\n' "trap '$1; exit 0' TERM" 'while :; do sleep 0.1; done' > "$X/worker.sh"; $T send-keys -t pondorb:fm-task-x1 "bash $X/worker.sh &" Enter; sleep 1; }
# SLOW=<secs>: real git status takes this long inside the copy (big repo / slow disk), via git's own fsmonitor hook.
if [ -n "${SLOW:-}" ]; then printf '#!/bin/sh\nsleep %s\nexit 1\n' "$SLOW" > "$X/fsmon"; chmod +x "$X/fsmon"; git -C "$P" config core.fsmonitor "$X/fsmon"; fi
case $SC in
 clean) ;;
 late-edit) late "echo precious > late.txt";;
 late-commit) late "echo precious > late.txt; git add late.txt; git commit -qm late";;
 late-corrupt) late "echo garbage > $GD/index";;
 corrupt) echo garbage > "$GD/index";;
 unlanded) echo precious > "$WT/late.txt"; git -C "$WT" add late.txt; git -C "$WT" commit -qm late;;
esac
OTHER=$($T display-message -p -t pondorb:fm-other-y2 '#{pane_pid}'); OTH_TREE=$(ps -o pid= --ppid "$OTHER"); 
red(){ sed -e "s#$X#<X>#g" -e "s#$LAB#<LAB>#g"; }
echo "== scenario=$SC code=$(basename "$CODE") treehouse=$(treehouse --version) tracked-files=$FILES slow-status=${SLOW:-no}"
echo "-- pane process tree before:"; pp=$($T display-message -p -t pondorb:fm-task-x1 '#{pane_pid}'); ps -o pid,ppid,args --pid "$pp"; c=$(ps -o pid= --ppid $pp); ps --no-headers -o pid,ppid,args --pid $c; for k in $c; do ps --no-headers -o pid,ppid,args --ppid $k; done
run(){ echo "\$ fm-teardown.sh task-x1   (attempt $1)"; ( cd "$CODE" && TMUX="$SOCK,1,0" TMUX_TMPDIR=$SOCKD timeout 100 "$CODE/bin/fm-teardown.sh" task-x1 ) 2>&1 | red; echo "exit=${PIPESTATUS[0]}"; }
state(){ echo "-- after: copy=$([ -d "$WT" ] && echo present || echo gone) task-record=$([ -e "$LAB/state/task-x1.meta" ] && echo present || echo gone) late.txt=$(cat "$WT/late.txt" 2>/dev/null || echo none) HEAD=$(git -C "$WT" log -1 --format=%s 2>/dev/null) branch=$(git -C "$P" branch --list fm/task-x1 | tr -d ' +*')"; }
run 1; state
case $SC in clean) [ -e "$LAB/state/task-x1.meta" ] && { run 2; state; };; esac
echo "-- neighbour task's treehouse get still running: $(ps --no-headers -o args --pid $OTH_TREE || echo DEAD); its copy $([ -d "$WT_y2" ] && echo present || echo GONE)"
( cd "$P"; treehouse status 2>&1 | red )
