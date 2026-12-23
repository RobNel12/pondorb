#!/usr/bin/env bash
# drive-slow-read.sh <worktree-with-tests> <product-root> <label> <find|hold|sweep>
# Real fm-watch-checkpoint.sh + fm-watch.sh in a disposable home; only the slow
# external command (find / tasks-axi) and tmux are stand-ins.
set -u
cd "$1"; . tests/watch-triage-helpers.sh
P=$2; label=$3; site=$4
TMP_ROOT=$(fm_test_tmproot "fm-slow-$label-$site")
dir=$(make_case c); H=$dir; state=$dir/state; fb=$dir/fakebin; mkdir -p "$H/data" "$H/config"
export SLOW_PID=$dir/slow.pid SLOW_ON=$dir/slow.on; : > "$SLOW_ON"
extra=(FM_HEARTBEAT=999999)
case $site in
 find)
  cat > "$fb/find" <<SH
#!/usr/bin/env bash
case "\$*" in *"-print -quit"*) [ ! -e "\$SLOW_ON" ] || { echo \$\$ > "\$SLOW_PID"; exec sleep 60; } ;; esac
exec $(command -v find) "\$@"
SH
  w=test:fm-writing; mkdir -p "$dir/wt/src"; printf 'idle building output' > "$dir/pane"
  printf 'window=%s\nkind=ship\nworktree=%s\n' "$w" "$dir/wt" > "$state/writing.meta"
  printf 'working: implementing\n' > "$state/writing.status"
  printf %s "$(seen_sig "$state/writing.status")" > "$state/.seen-writing_status"
  k=$(watch_window_key $w); h=$(hash_text 'idle building output')
  printf %s "$h" > "$state/.hash-$k"; echo 1 > "$state/.count-$k"; printf %s "$h" > "$state/.stale-$k"
  b=$(( $(date +%s)-500 )); echo $b > "$state/.stale-since-$k"; set_mtime $b "$state/.stale-since-$k"
  echo x > "$dir/wt/src/main.c"
  extra+=(FM_FAKE_TMUX_WINDOW=$w FM_FAKE_TMUX_CAPTURE="$dir/pane" FM_STALE_ESCALATE_SECS=240 FM_WORKTREE_WRITE_TIMEOUT=30) ;;
 hold|sweep)
  cat > "$fb/tasks-axi" <<SH
#!/usr/bin/env bash
case "\$*" in *list*) [ ! -e "\$SLOW_ON" ] || { echo \$\$ > "\$SLOW_PID"; exec sleep 60; } ;; esac
exec $(command -v tasks-axi) "\$@"
SH
  printf '# Backlog\n\n## In flight\n\n## Queued\n\n## Done\n' > "$H/data/backlog.md"
  if [ $site = hold ]; then : > "$H/config/open-decision-reminders"
  else : > "$H/config/progress-sweep"; extra=(FM_HEARTBEAT=1); fi ;;
esac
chmod +x "$fb"/*
run() { # <secs>
  local t0=$EPOCHREALTIME rc=0
  # INT reset to default: a parallel launch would otherwise inherit it ignored.
  env FM_HOME="$H" PATH="$fb:$PATH" FM_COVEN_STATE_BIN="$fb/fm-coven-state.sh" FM_POLL=1 FM_SIGNAL_GRACE=1 \
   FM_CHECK_INTERVAL=999999 FM_PAUSE_RESURFACE_SECS=999 "${extra[@]}" \
   perl -e '$SIG{INT}="DEFAULT"; exec @ARGV' "$P/bin/fm-watch-checkpoint.sh" --seconds "$1" >"$dir/out" 2>"$dir/err" || rc=$?
  awk -v a=$t0 -v b=$EPOCHREALTIME -v rc=$rc -v s=$1 'BEGIN{printf "checkpoint --seconds %s: rc=%s elapsed=%.1fs\n",s,rc,b-a}'
  sed 's/^/  stdout: /' "$dir/out"; sed 's/^/  stderr: /' "$dir/err"
}
{
echo "=== $label / slow $site ==="
run 8
if [ -s "$SLOW_PID" ]; then p=$(cat "$SLOW_PID"); echo "slow read reached: yes"
 if is_live_non_zombie "$p"; then echo "slow read still running after stop: YES"; kill -KILL "$p"; else echo "slow read still running after stop: no"; fi
else echo "slow read reached: NO (proves nothing)"; fi
if [ -e "$state/.watch.lock" ]; then echo "stale .watch.lock left: YES"; else echo "stale .watch.lock left: no"; fi
rm -f "$SLOW_ON"; echo "-- next checkpoint, read no longer slow"; run 4
if [ -e "$state/.watch.lock" ]; then echo "lock after next: YES"; else echo "lock after next: no"; fi
} 2>&1
