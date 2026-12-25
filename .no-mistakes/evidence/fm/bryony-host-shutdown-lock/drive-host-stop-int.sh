#!/usr/bin/env bash
# usage: drive-host-stop.sh <pondorb tree> <mode> <signal>
# Runs the tree's real supervision host/arm/watcher in a temporary home (stub engine),
# and signals the host while its own `ln` for the wake queue lock is in flight.
#  pending : no other holder; ln completes once the watcher retires, or after 2s
#  stalled : same, but ln stays stalled until the watcher retires (up to 15s)
#  foreign : a live foreign process holds the queue lock when the signal lands
#  random  : no instrumentation; signal 0-900ms after the handled wake
set -u
TREE=$1 MODE=$2 SIG=$3
. "$TREE/tests/supervision-host-helpers.sh"
home=$(make_home "$MODE" attended); q="$home/state/.wake-queue.lock"; REAL=$(command -v ln)
case $MODE in pending) lim=100;; stalled) lim=750;; esac
case $MODE in pending|stalled)
cat > "$home/fakebin/ln" <<SH
#!/usr/bin/env bash
host=\$(awk -F '\t' '\$1 == "host" { print \$2; exit }' "\$FM_HOME/state/.supervision-host" 2>/dev/null)
if [ "\${!#}" = "$q" ] && [ "\$PPID" = "\$host" ] && [ ! -e "\$FM_HOME/ln-paused" ] && grep -q '	handled	' "\$FM_HOME/state/.supervision-host.log" 2>/dev/null; then
  : > "\$FM_HOME/ln-paused"; i=0
  while [ -L "\$FM_HOME/state/.watch.lock" ] && [ \$i -lt $lim ]; do sleep 0.02; i=\$((i+1)); done
fi
exec "$REAL" "\$@"
SH
chmod +x "$home/fakebin/ln";; esac
set -m; start_host "$home"; set +m
wait_until 150 watcher_live "$home" || fail "no watcher"
if [ $MODE = foreign ]; then
  # hold the lock from the moment the turn is recorded handled
  echo held > "$home/stub-mode"; mkfifo "$home/stub-release"
fi
append_status "$home" 'step one'
case $MODE in
 pending|stalled) wait_until 250 test -e "$home/ln-paused" || fail "ln never intercepted";;
 foreign) wait_until 250 test -e "$home/stub-ready" || fail "engine not started"
   FM_HOME="$home" bash -c '. "$1"; fm_lock_acquire_wait "$2"; : > "$3/foreign-held"; while [ ! -e "$3/foreign-go" ]; do sleep .05; done; fm_lock_release "$2"' _ "$TREE/bin/fm-wake-lib.sh" "$q" "$home" & fp=$!
   wait_until 100 test -e "$home/foreign-held" || fail "foreign never held";;
 random) wait_until 250 handled_at_least "$home" 1 || fail "not handled"; sleep "0.$((RANDOM%9))$((RANDOM%10))";;
esac
pid=$(awk -F '\t' '$1 == "host" { print $2; exit }' "$home/state/.supervision-host")
echo "host $pid live; sending SIG$SIG; queue lock pid before: $(cat $q/pid 2>/dev/null || echo none)"
t0=$(date +%s.%N); kill -$SIG "$pid"
if [ $MODE = foreign ]; then sleep 4; echo "4s later: foreign holder=$fp queue lock pid=$(cat $q/pid 2>/dev/null)"
  [ "$(cat $q/pid)" = $fp ] || echo "RESULT FAIL foreign lock was taken"; : > "$home/foreign-go"; fi
host_done() { [ -s "$home/host.rc" ]; }
if wait_until 200 host_done; then
  echo "host exited rc=$(cat "$home/host.rc") after $(awk "BEGIN{printf \"%.1f\", $(date +%s.%N)-$t0}")s"
  FM_HOME="$home" timeout 10 bash -c '. "$1"; fm_wake_append check probe "check: probe"' _ "$TREE/bin/fm-wake-lib.sh" && grep -q 'check: probe' "$home/state/.wake-queue" \
   && echo "RESULT PASS queue usable; leftover lock links: $(ls -d $home/state/.wake-queue.lock $home/state/.wake-queue.lock.steal 2>/dev/null | wc -l)" || echo "RESULT FAIL queue lock still held"
else
  echo "RESULT HANG host $pid alive 20s after SIG$SIG; queue lock names pid $(cat $q/pid 2>/dev/null)"
  ps -o pid,ppid,etimes,args --ppid "$pid" | cut -c1-150 | sed "s#$TREE#<tree>#g"
  kill -KILL "$pid"; sleep 1
fi
stop_home_processes "$home"
