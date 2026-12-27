#!/usr/bin/env bash
# Drives the real bin/fm-coven-state.sh with the real no-mistakes CLI against a
# disposable NM_HOME whose schema the CLI itself created; run rows are synthetic.
# usage: drive.sh <worktree> <base-commit>
set -u
SRC=$1; BASE=$2
unset NO_MISTAKES_GATE TMUX TMUX_PANE
L=$(mktemp -d /tmp/fm-handoff.XXXXXX); trap 'tmux kill-server 2>/dev/null; rm -rf "$L"' EXIT
export NM_HOME=$L/nm TMUX_TMPDIR=$L/tmux FM_HOME=$L/home FM_COVEN_STATE_NO_FORGE=1
mkdir -p "$NM_HOME" "$TMUX_TMPDIR" "$L/home/state" "$L/home/config" "$L/base"
git -C "$SRC" archive "$BASE" bin | tar -x -C "$L/base"
G="git -c user.name=t -c user.email=t@t -c init.defaultBranch=main"
$G init -q "$L/clone"; $G -C "$L/clone" commit -q --allow-empty -m base
$G -C "$L/clone" worktree add -q -b fm/task "$L/wt"; $G -C "$L/wt" commit -q --allow-empty -m work
HEAD_SHA=$(git -C "$L/wt" rev-parse HEAD)
(cd "$L/clone" && no-mistakes axi >/dev/null 2>&1)   # CLI creates its own schema
tmux new-session -d -s fm -n fm-task -c "$L/wt"       # idle pane, private server
printf 'window=fm:fm-task\nworktree=%s\nkind=ship\n' "$L/wt" > "$L/home/state/task.meta"
seed() { # statuses newest first; "status[:step_status]"; FILL=n other-branch runs
  python3 - "$NM_HOME/state.sqlite" "$L/clone" "$HEAD_SHA" "${FILL:-0}" "$@" <<'PY'
import sqlite3,sys,time
db,path,head,fill,*sts=sys.argv[1:]
c=sqlite3.connect(db); now=int(time.time())
c.execute("delete from step_results");c.execute("delete from runs");c.execute("delete from repos")
c.execute("insert into repos(id,working_path,upstream_url,created_at) values('r1',?,'https://example.invalid/r',?)",(path,now))
def run(id,br,st,t,pr=None):
    c.execute("insert into runs(id,repo_id,branch,head_sha,base_sha,submitted_head_sha,status,pr_url,created_at,updated_at) values(?,?,?,?,?,?,?,?,?,?)",(id,'r1',br,head,head,head,st,pr,t,t))
n=len(sts)
for i,s in enumerate(sts):
    st,_,step=s.partition(':'); t=now-60*(i+1)
    id="01KZZZZZZ%d"%(n-i)+"ABCDEFGHJKMNPQRS"; run(id,'fm/task',st,t,'https://example.invalid/pr/1' if st in('handed_off','completed') else None)
    if st in('completed','handed_off'): step='completed'
    if step: c.execute("insert into step_results(id,run_id,step_name,step_order,status,started_at) values(?,?,'review',1,?,?)",(id+'s',id,step,t))
for i in range(int(fill)): run("01KZZZZZY%02dBCDEFGHJKMNPQRS"%i,'fm/other-%d'%i,'completed',now-10000-i if i%2 else now-30+i//2)
c.commit()
PY
}
sc() { echo; echo "=== $1"; shift; seed "$@"
  echo "--- no-mistakes axi (real CLI)"; (cd "$L/wt" && no-mistakes axi) | grep -A12 '^count:' | grep -v '^help'
  echo "BASE  : $("$L/base/bin/fm-coven-state.sh" task 2>&1)"
  echo "TARGET: $("$SRC/bin/fm-coven-state.sh" task 2>&1)"; }
no-mistakes --version
sc "1 newer run running, older handed_off" running:running handed_off
echo "--- axi status"; (cd "$L/wt" && no-mistakes axi status) | head -20
FILL=14 sc "2 same, inventory capped (sqlite lookup path)" running:running handed_off
sc "3 newer run waiting at review gate, older handed_off" running:awaiting_approval handed_off
sc "4 newer run failed, older handed_off" failed:failed handed_off
sc "5 newer run completed, older handed_off" completed handed_off
sc "6 newest run is handed_off, older completed" handed_off completed
echo "--- axi status"; (cd "$L/wt" && no-mistakes axi status) | head -20
sc "7 two live runs plus handed_off" running:running running:running handed_off
sc "8 truly unrecognized status word" running:running archived
