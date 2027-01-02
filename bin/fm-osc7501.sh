#!/usr/bin/env bash
# fm-osc7501.sh - worker-side OSC 7501 (Program Status Protocol) reporter.
#
# The protocol (revision 0.4, https://control-codes.page/proposals/osc-7501/)
# lets a program tell its terminal what it is doing: idle, working, blocked,
# done, or error, with a one-line reason. 7501-aware terminals - herdr-core
# (`hc`), the Herdr app, Ghostty, Rex - then show working/blocked/done with no
# screen inference; every other terminal ignores the unknown OSC unharmed.
#
# `arm` runs inside a task pane at launch (fm-spawn stages it into the launch
# command) and decides whether this worker may report:
#
#   1. the pane must have a writable controlling terminal
#   2. the terminal must be KNOWN 7501-aware by its environment
#      (HC_TERMINAL_ID = herdr-core, REX_BLOCK = Rex,
#      TERM_PROGRAM=ghostty); unknown terminals silently do nothing.
#      backend=herdr (old herdr has no protocol support) and backend=t3code
#      (no task tty) never report
#   3. config/osc7501-status must not say off (default on; an unrecognized
#      word warns once per value and reads as off). This gate is read only
#      after the writable-tty and known-aware-terminal checks pass
#   4. the launch must name the executable it runs (--agent-bin); a launch
#      that names none - a raw launch command whose agent fm-spawn cannot
#      establish - never reports
#   5. the harness must not already report natively: Claude Code >= 2.1.295
#      and Pi >= 1.1.0 (herdr discussions #5073/#5106, verified 2026-10-30),
#      codex-cli >= 0.163.0 (openai/codex#52725, first released in
#      rust-v0.163.0, verified 2026-11-01), and Grok >= 1.0.67 and Muse Code
#      >= 1.4.11 (the lowest versions verified reporting on Rex,
#      docs/verification/runtime-backends.md) send their own root records;
#      a terminal keeps one root record per pane, so a pondorb record would
#      only replace theirs. The probe runs --agent-bin; one of these
#      harnesses whose version cannot be read counts as native, so no
#      unprobed build shares the root record
#
# When all of that holds, arm daemonizes `watch`, which polls pondorb's own
# durable signals for the task and emits records to /dev/tty. Activity comes
# from fm_busy_classify (bin/fm-busy-lib.sh owns every source: the busy-state
# record, Cursor's transcript / Muse's session log, or the rendered pane
# fm-backend.sh captures for Grok/Rovo/Agy). With known busy or idle activity,
# the root record maps, in order:
#
#   busy -> working
#   otherwise the latest status line, when it is terminal:
#     failed              -> error
#     done                -> done ("PR ready" when the note has a URL)
#   otherwise idle
#   A paused declaration has no separate mapping; activity decides as above.
#
# A Pondorb status notice is a blocked record:
#   an open keyed needs-decision or blocked in state/<id>.status
#   (bin/fm-classify-lib.sh owns the fold):
#     needs-decision      -> blocked kind=question
#     blocked             -> blocked kind=permission (kind=auth when the note
#                            names a credential)
#   otherwise the latest status line is wizard-held -> blocked kind=question
# On hc (HC_TERMINAL_ID set) a notice never touches the root record, because
# hc refuses every typed line while the root reads blocked, so Pondorb's
# steering doorbells and exit commands would never reach a worker that is in
# fact idle at its prompt. It is the separate child record id=fm-notice,
# standing beside the root record and cleared once the notice closes. On every
# other terminal the notice is the root record itself, ahead of the activity
# mapping above, because Rex's sounds and notifications follow the root record
# only. A genuine dialog in the agent is the agent's own root report, which the
# bridge never writes and never overrides (gate 5 keeps it off natively
# reporting harnesses).
#
#   Unknown activity proves nothing about the worker and nothing about who
#   owns the root record, so it never triggers a heartbeat. Once the bridge
#   has written a record of its own, though, the durable signals alone keep
#   it honest: they fold the same way with idle activity and the result is
#   written once per change - an open decision or standing wizard hold
#   still carries its notice, a fresh terminal result reads done/error, and
#   anything else parks at idle - so a working record or a notice cannot
#   outlive the signals that produced it. A done/failed line only counts
#   when it was appended to the status file after the last reading that
#   proved a turn was running; one already standing then belongs to an
#   earlier phase and parks at idle while that turn is still in flight. The
#   exit write drops that check: the agent is gone, so its done/error stands.
#   arm's idle clear is the bridge's own first write, so the watcher it
#   starts owns the root record from launch;
#   a watcher with no write of its own stays silent instead: the root record
#   may belong to a native writer. Harnesses whose activity only resolves
#   busy or unknown (Rovo, Antigravity) thereby still reach idle, notices,
#   done, and error through the signals.
#
# Activity goes to the ROOT record (no id), and so do notices except on hc,
# where they go to id=fm-notice with the same app and title, so
# `hc get .status` and the app sidebar classify the worker. A worker with a given name (--name, the rules in
# bin/fm-given-name-lib.sh) shows it: app=<name> in the app alphabet (spaces
# become hyphens, apostrophes drop), the agent label hc and the Herdr app
# show, and title="<name> (fm-<task>)", the record label Rex shows. Without
# one, app=pondorb-<harness> and title=fm-<task>. pondorb's own id=fm
# attention marks on Rex are a separate supervisor-side feature
# (bin/fm-rex-marks.sh) and compose unchanged. The title is the bridge's
# machine identity: hc's and Rex's activity readers skip every record whose
# title is fm-<id> or ends " (fm-<id>)", as well as every app=pondorb-* record
# (bin/backends/hc.sh, bin/backends/rex.sh, bin/backends/rex-eventwait.lua), so
# a record this bridge wrote never comes back as the activity it reads,
# whatever name it shows. The watcher re-emits
# only on change plus a heartbeat (records outlive resends, but a terminal
# that dropped one is repaired). Its lifetime is the agent incarnation: the
# launch runs `disarm` right after the agent command returns, and the watcher
# also exits when its recorded parent - the shell running the launch - dies.
# Either way a final emit keeps done/error and otherwise parks the record at
# idle and clears any notice - including when activity is unknown, provided
# the watcher has a prior write of its own; a TERM/HUP retires it the same
# way. A watcher can also be gone without that write - killed, or TERMed
# before its trap was installed - so retirement (disarm, or a relaunch's arm)
# always writes that same final record itself once the watcher is confirmed
# gone, before the pidfile goes, and a dead watcher's working record or
# notice is retired even when the next launch arms nothing. One watcher per
# controlling terminal
# (<state>/.osc7501watch-<tty>): every arm retires the pane's previous
# watcher before any gate, so a relaunch rebinds to the new agent and a
# natively reporting agent never shares the pane with a stale writer. A
# leftover pidfile marks a watcher that may have died without its final
# write and without disarm having run, so once the pane's terminal proves
# 7501-aware arm writes one idle record to clear it - on every relaunch,
# including off and native ones; panes that never armed get no write. When
# all gates pass, that write (or a fresh one when there was nothing to
# clear) is the new watcher's own first record.
#
# Safety: the reporter never reads terminal input or changes terminal modes.
# Eligibility uses passive environment markers only. Every record write is
# one small write() to the
# pane's tty in the output direction - the same channel fm-rex-marks.sh uses -
# so it can never be read as typed input.
#
# Subcommands:
#   arm --task <id> [--name <given-name>] --harness <h> --backend <b>
#       --kind <k> --state <dir> --config <dir> [--target <t>]
#       [--agent-bin <exe>]
#                                            detect + spawn watcher; exit 0
#   watch --task <id> --kind <k> --state <dir> --harness <h> --parent <pid>
#       [--name <given-name>] [--backend <b> --target <t>] [--owned 1]
#                                            reporter loop; owned carries
#                                            arm's successful write (internal)
#   disarm --state <dir>                     retire this terminal's watcher
#
# Test seams: FM_OSC7501_TTY replaces /dev/tty as the output device (a
# regular file then captures exactly what a terminal would receive), and
# FM_OSC7501_INTERVAL/_HEARTBEAT/_PROBE_SECS tune the loop and version probe.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=bin/fm-timeout-lib.sh
. "$SCRIPT_DIR/fm-timeout-lib.sh"
# shellcheck source=bin/fm-given-name-lib.sh
. "$SCRIPT_DIR/fm-given-name-lib.sh"

FM_OSC7501_MSG_MAX=${FM_OSC7501_MSG_MAX:-120}
FM_OSC7501_TITLE_MAX=${FM_OSC7501_TITLE_MAX:-64}
FM_OSC7501_INTERVAL=${FM_OSC7501_INTERVAL:-2}
FM_OSC7501_HEARTBEAT=${FM_OSC7501_HEARTBEAT:-45}
FM_OSC7501_PROBE_SECS=${FM_OSC7501_PROBE_SECS:-3}
FM_OSC7501_APP_MAX=32
FM_OSC7501_AUTH_RE='credential|login|log in|sign[ -]?in|auth|token|password|api key'
FM_OSC7501_CONFIG=osc7501-status
FM_OSC7501_UNKNOWN_PREFIX=.osc7501-gate-

usage() {
  {
    echo "usage: fm-osc7501.sh arm --task <id> [--name <given-name>] --harness <h> --backend <b> --kind <k> --state <dir> --config <dir> [--target <t>] [--agent-bin <exe>]"
    echo "       fm-osc7501.sh watch --task <id> --kind <k> --state <dir> --harness <h> --parent <pid> [--name <given-name>] [--backend <b> --target <t>]"
    echo "       fm-osc7501.sh disarm --state <dir>"
  } >&2
  exit 2
}

warn() { printf 'warning: osc7501: %s\n' "$*" >&2; }

task_ok() { # <id>
  case "$1" in '' | .* | *[!A-Za-z0-9._-]*) return 1 ;; esac
  [ "${#1}" -le 64 ]
}

# osc_app <harness> [given-name] -> the record's app: the given name in the
# app alphabet, else pondorb-<harness>, at most FM_OSC7501_APP_MAX bytes.
osc_app() {
  local app
  if [ -n "${2:-}" ] && app=$(fm_given_name_app "$2"); then
    printf '%s' "$app"
    return 0
  fi
  app="pondorb-$1"
  app="${app:0:$FM_OSC7501_APP_MAX}"
  printf '%s' "${app%-}"
}

# osc_title <task> [given-name] -> the record's title: "<name> (fm-<task>)"
# when named and it fits FM_OSC7501_TITLE_MAX, else fm-<task>. Either shape
# marks the record as this bridge's for the activity readers.
osc_title() {
  local title
  if [ -n "${2:-}" ] && fm_given_name_valid "$2"; then
    title="$2 (fm-$1)"
    if [ "${#title}" -le "$FM_OSC7501_TITLE_MAX" ]; then
      printf '%s' "$title"
      return 0
    fi
  fi
  printf 'fm-%s' "$1"
}

# --- record formatting --------------------------------------------------------

osc_clean() { # <text> -> one line, control characters as spaces
  printf '%s' "$1" | tr '\000-\037\177' ' '
}

osc_b64() { # <text> -> base64 on one line
  printf '%s' "$1" | base64 | tr -d '\n'
}

# osc_seq <state> [kind] [title] [msg] [id] -> one OSC 7501 report, to the
# root record unless <id> names a child. msg/title are clipped and
# base64-encoded. FM_OSC_APP must name the reporting program.
osc_seq() {
  local f="state=$1"
  case "${5:-}" in '') ;; *) f="$f:id=$5" ;; esac
  case "${2:-}" in '') ;; *) f="$f:kind=$2" ;; esac
  f="$f:app=$FM_OSC_APP"
  case "${3:-}" in '') ;; *)
    local t
    t=$(osc_clean "${3:0:$FM_OSC7501_TITLE_MAX}")
    f="$f:title=$(osc_b64 "$t")" ;;
  esac
  case "${4:-}" in '') ;; *)
    local m
    m=$(osc_clean "${4:0:$FM_OSC7501_MSG_MAX}")
    f="$f:msg=$(osc_b64 "$m")" ;;
  esac
  printf '\033]7501;%s\033\134' "$f"
}

# The child record a Pondorb status notice occupies on hc, beside the root
# record.
FM_OSC7501_NOTICE_ID=fm-notice

# osc_notice_clear -> the report that removes a standing notice.
osc_notice_clear() {
  printf '\033]7501;state=clear:id=%s\033\134' "$FM_OSC7501_NOTICE_ID"
}

# osc_frame <title> -> the bridge's whole report for the current plan: the
# notice child when one is open, then the root record.
osc_frame() {
  [ -z "$N_KIND" ] || osc_seq blocked "$N_KIND" "$1" "$N_MSG" "$FM_OSC7501_NOTICE_ID"
  osc_seq "$W_STATE" "$W_KIND" "$1" "$W_MSG"
}

# --- gates --------------------------------------------------------------------

# config gate: first non-comment word of config/osc7501-status; absent -> on.
# An unrecognized word warns once per value (marker under the state dir).
osc_gate() { # <config> <state>
  local file="$1/$FM_OSC7501_CONFIG" line word marker
  [ -f "$file" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line#"${line%%[![:space:]]*}"}
    case "$line" in '' | '#'*) continue ;; esac
    word=$(printf '%s' "${line%%[[:space:]]*}" | tr '[:upper:]' '[:lower:]')
    case "$word" in
      on) return 0 ;;
      off) return 1 ;;
    esac
    case "$word" in *[!a-z0-9_-]*) word=invalid ;; esac
    marker="$2/$FM_OSC7501_UNKNOWN_PREFIX$word"
    if [ ! -e "$marker" ]; then
      warn "$file: unknown value; using off (on or off)"
      : >"$marker" 2>/dev/null || true
    fi
    return 1
  done <"$file"
  return 0
}

# known-aware environment: the pane runs inside a terminal whose 7501 support
# is established by its own marker; unknown terminals never report.
osc_env_aware() {
  [ -n "${HC_TERMINAL_ID:-}" ] && return 0
  [ -n "${REX_BLOCK:-}" ] && return 0
  [ "${TERM_PROGRAM:-}" = ghostty ] && return 0
  return 1
}

# --- native reporting ---------------------------------------------------------

# osc_probe_version <bin> -> first x.y.z in `<bin> --version`, bounded by
# FM_OSC7501_PROBE_SECS and run at every launch.
osc_probe_version() { # <bin>
  local rp tmp ver
  rp=$(command -v "$1" 2>/dev/null) || rp=$1
  case "$rp" in /*) ;; *) return 1 ;; esac
  tmp=$(mktemp "${TMPDIR:-/tmp}/fm-osc7501.XXXXXX") || return 1
  if fm_run_timed "$FM_OSC7501_PROBE_SECS" "$rp" --version >"$tmp" 2>/dev/null; then
    ver=$(grep -Eo '[0-9]+\.[0-9]+\.[0-9]+' "$tmp" 2>/dev/null | head -1)
  else
    ver=
  fi
  rm -f "$tmp"
  [ -n "${ver:-}" ] || return 1
  printf '%s' "$ver"
}

# osc_version_ge <ver> <floor>
osc_version_ge() {
  local v1 v2 v3 f1 f2 f3 rest
  IFS=. read -r v1 v2 v3 rest <<EOF
$1
EOF
  IFS=. read -r f1 f2 f3 rest <<EOF
$2
EOF
  case "$v1$v2" in *[!0-9]*) return 1 ;; esac
  v3=${v3:-0}; f3=${f3:-0}
  case "$v3$f3" in *[!0-9]*) return 1 ;; esac
  if [ "$v1" -ne "$f1" ]; then [ "$v1" -gt "$f1" ]; return; fi
  if [ "$v2" -ne "$f2" ]; then [ "$v2" -gt "$f2" ]; return; fi
  [ "$v3" -ge "$f3" ]
}

# osc_native <harness> <agent-bin>: 0 when the launched agent reports
# OSC 7501 itself at the probed version (floors: the header's gate 5). A
# harness with a native floor reads as native when its probe fails.
osc_native() {
  local floor ver
  case "$1" in
    claude) floor=2.1.295 ;;
    pi | pi-signed) floor=1.1.0 ;;
    codex) floor=0.163.0 ;;
    grok) floor=1.0.67 ;;
    muse) floor=1.4.11 ;;
    *) return 1 ;;
  esac
  ver=$(osc_probe_version "$2") || return 0
  osc_version_ge "$ver" "$floor"
}

# --- signal -> state ----------------------------------------------------------

LIBS_LOADED=0
osc_load_libs() {
  [ "$LIBS_LOADED" = 1 ] && return 0
  # shellcheck source=bin/fm-classify-lib.sh
  . "$SCRIPT_DIR/fm-classify-lib.sh" || return 1
  # shellcheck source=bin/fm-busy-lib.sh
  . "$SCRIPT_DIR/fm-busy-lib.sh" || return 1
  # shellcheck source=bin/fm-backend.sh
  . "$SCRIPT_DIR/fm-backend.sh" || return 1
  LIBS_LOADED=1
}

# osc_activity -> busy or idle from fm_busy_classify; 1 when unknown. Backend
# and target let the classifier reach a harness whose only activity source is
# its rendered pane.
osc_activity() { # <harness> <task> <state> [backend] [target]
  local act
  act=$(fm_busy_classify "${4:-}" "${5:-}" "$1" "$2" "$3" 2>/dev/null) || return 1
  act=${act%% *}
  case "$act" in busy | idle) printf '%s' "$act" ;; *) return 1 ;; esac
}

# osc_mark <status-file> -> its line count, the append position a later
# line must pass to be newer than this reading; 0 when absent or empty.
osc_mark() {
  local n
  n=$(grep -c '' "$1" 2>/dev/null) || n=${n:-0}
  printf '%s' "${n:-0}"
}

# osc_plan sets the root record's W_STATE, W_KIND, and W_MSG, and the hc
# notice child's N_KIND and N_MSG (empty N_KIND: no child), from the task's
# signals and its activity. Off hc an open notice is the root record. act=unknown folds the same signals as idle - no unproven working
# claim - except that a terminal line then proves the worker finished only
# when it was appended past <busy-mark>, the status file's osc_mark taken
# just after the reading that last proved a turn was running: a done/failed
# standing by then can belong to an earlier phase while the turn that
# superseded it is still in flight. Append order, unlike a whole-second
# stamp, orders a line against a reading in the same second. 0 means no
# line preceded any busy reading.
osc_plan() { # <task> <kind> <state> <busy|idle|unknown> [busy-mark]
  local task=$1 kind=$2 state_dir=$3 act=$4 busy_mark=${5:-0} file line verb note held at
  file="$state_dir/$task.status"
  W_STATE=
  W_KIND=
  W_MSG=
  N_KIND=
  N_MSG=
  held=${FM_CLASSIFY_WIZARD_HELD_VERB:-$FM_CLASSIFY_WIZARD_HELD_VERB_DEFAULT}
  line=$(status_open_decisions "$file" "$kind" 2>/dev/null | tail -n 1)
  verb=$(printf '%s' "$line" | cut -f2)
  note=$(printf '%s' "$line" | cut -f3- | tr '\t\r\n' '   ')
  case "$verb" in
    needs-decision)
      N_KIND=question
      N_MSG="Needs your decision: $note"
      ;;
    blocked)
      N_KIND=permission
      if printf '%s' "$note" | grep -Eiq "$FM_OSC7501_AUTH_RE"; then N_KIND=auth; fi
      N_MSG="Blocked: $note"
      ;;
  esac
  line=$(last_status_line "$file" 2>/dev/null)
  verb=$(status_line_verb "$line" 2>/dev/null) || verb=
  note=$(status_line_note "$line" 2>/dev/null) || note=
  note=$(printf '%s' "$note" | tr '\t\r\n' '   ')
  if [ -z "$N_KIND" ] && [ "$verb" = "$held" ]; then
    N_KIND=question
    N_MSG="Needs your decision: $note"
  fi
  if [ -n "$N_KIND" ] && [ -z "${HC_TERMINAL_ID:-}" ]; then
    W_STATE=blocked
    W_KIND=$N_KIND
    W_MSG=$N_MSG
    N_KIND=
    N_MSG=
    return 0
  fi
  if [ "$act" = busy ]; then
    W_STATE=working
    return 0
  fi
  case "$verb" in
    failed | done)
      if [ "$act" = unknown ] && [ "$busy_mark" -gt 0 ] 2>/dev/null; then
        at=$(grep -nxF -- "$line" "$file" 2>/dev/null | tail -n 1 | cut -d: -f1)
        [ "${at:-0}" -gt "$busy_mark" ] 2>/dev/null || { W_STATE=idle; return 0; }
      fi
      if [ "$verb" = failed ]; then
        W_STATE=error
        W_MSG="Failed: $note"
      else
        W_STATE='done'
        case "$note" in
          *https://*) W_MSG="PR ready: $note" ;;
          *) W_MSG="Done: $note" ;;
        esac
      fi
      return 0
      ;;
  esac
  W_STATE=idle
}

# --- watcher ------------------------------------------------------------------

# osc_emit <frame>: write one osc_frame to the watcher's terminal, first
# clearing a notice the previous write left standing when this one carries
# none. `noticed` remembers whether the last write carried a notice.
osc_emit() {
  local pre=''
  [ -z "${noticed:-}" ] || [ -n "$N_KIND" ] || pre=$(osc_notice_clear)
  printf '%s%s' "$pre" "$1" >&3 2>/dev/null
  noticed=$N_KIND
}

# final record before exit: the agent is gone, so no turn is in flight and
# its latest done/error is its outcome whatever activity last read; keep that
# result, park everything else at idle, and clear any notice. Unknown
# activity does not silence it - its own working record or notice must never
# outlive the agent - but a watcher that never wrote stays silent, leaving a
# possible native owner of the root record untouched.
osc_final() {
  if [ -z "${last:-}" ] \
    && ! osc_activity "$WATCH_HARNESS" "$WATCH_TASK" "$WATCH_STATE" "$WATCH_BACKEND" "$WATCH_TARGET" >/dev/null; then
    return 0
  fi
  osc_plan "$WATCH_TASK" "$WATCH_KIND" "$WATCH_STATE" idle
  case "$W_STATE" in
    done | error) ;;
    *) W_STATE=idle W_KIND='' W_MSG='' ;;
  esac
  N_KIND=
  osc_emit "$(osc_frame "$WATCH_TITLE")"
}

osc_watch() { # --task --kind --state --harness [--backend] [--target] [--owned 1] --parent
  local opt
  WATCH_TASK=
  WATCH_KIND=
  WATCH_STATE=
  WATCH_HARNESS=
  WATCH_BACKEND=
  WATCH_TARGET=
  WATCH_PARENT=
  WATCH_OWNED=
  WATCH_NAME=
  while [ $# -gt 0 ]; do
    opt=$1
    shift
    case "$opt" in
      --task) WATCH_TASK=$1 ;;
      --name) WATCH_NAME=$1 ;;
      --kind) WATCH_KIND=$1 ;;
      --state) WATCH_STATE=$1 ;;
      --harness) WATCH_HARNESS=$1 ;;
      --backend) WATCH_BACKEND=$1 ;;
      --target) WATCH_TARGET=$1 ;;
      --parent) WATCH_PARENT=$1 ;;
      --owned) WATCH_OWNED=$1 ;;
      *) usage ;;
    esac
    shift
  done
  task_ok "$WATCH_TASK" || exit 0
  case "$WATCH_PARENT" in '' | *[!0-9]*) exit 0 ;; esac
  [ -d "$WATCH_STATE" ] || exit 0
  WATCH_KIND=${WATCH_KIND:-ship}
  FM_OSC_APP=$(osc_app "$WATCH_HARNESS" "$WATCH_NAME")
  WATCH_TITLE=$(osc_title "$WATCH_TASK" "$WATCH_NAME")
  local dev=${FM_OSC7501_TTY:-/dev/tty} hb=0 hb_ticks last='' seq act busy_mark=0 noticed=''
  [ "$WATCH_OWNED" = 1 ] && last=$(osc_seq idle '' "$WATCH_TITLE" '')
  exec 3>>"$dev" 2>/dev/null || exit 0
  osc_load_libs || exit 0
  trap 'osc_final; exit 0' TERM INT HUP
  [ "${FM_OSC7501_INTERVAL:-1}" -ge 1 ] 2>/dev/null || FM_OSC7501_INTERVAL=1
  hb_ticks=$((FM_OSC7501_HEARTBEAT / FM_OSC7501_INTERVAL))
  [ "$hb_ticks" -ge 1 ] || hb_ticks=1
  while :; do
    if ! kill -0 "$WATCH_PARENT" 2>/dev/null; then
      osc_final
      break
    fi
    if act=$(osc_activity "$WATCH_HARNESS" "$WATCH_TASK" "$WATCH_STATE" "$WATCH_BACKEND" "$WATCH_TARGET"); then
      [ "$act" = busy ] && busy_mark=$(osc_mark "$WATCH_STATE/$WATCH_TASK.status")
      osc_plan "$WATCH_TASK" "$WATCH_KIND" "$WATCH_STATE" "$act"
      seq=$(osc_frame "$WATCH_TITLE")
      if [ "$seq" != "$last" ]; then
        osc_emit "$seq"
        last=$seq
        hb=0
      else
        hb=$((hb + 1))
        if [ "$hb" -ge "$hb_ticks" ]; then
          osc_emit "$seq"
          hb=0
        fi
      fi
    else
      hb=0
      # Unknown activity cannot prove the root record is still the bridge's,
      # so there is no hold and no heartbeat. While the bridge's own last
      # write stands, keep it honest: fold the durable signals alone (no
      # unproven working claim) and write the result once per change,
      # retiring whatever they no longer justify. A done/failed line still
      # has to be appended after the last reading that proved a turn was
      # running.
      if [ -n "$last" ]; then
        osc_plan "$WATCH_TASK" "$WATCH_KIND" "$WATCH_STATE" unknown "$busy_mark"
        seq=$(osc_frame "$WATCH_TITLE")
        if [ "$seq" != "$last" ]; then
          osc_emit "$seq"
          last=$seq
        fi
      fi
    fi
    sleep "$FM_OSC7501_INTERVAL" 2>/dev/null &
    wait $! 2>/dev/null
  done
}

# --- arm / disarm -------------------------------------------------------------

# osc_tty_key -> pidfile key naming this process's controlling terminal (the
# device /dev/tty opens), or the FM_OSC7501_TTY stand-in; 1 without one.
osc_tty_key() {
  local key
  if [ -n "${FM_OSC7501_TTY:-}" ]; then
    key=$FM_OSC7501_TTY
  else
    key=$(ps -o tty= -p "$$" 2>/dev/null) || return 1
    key=${key//[[:space:]]/}
  fi
  case "$key" in '' | *'?'*) return 1 ;; esac
  key=${key#/dev/}
  printf '%s' "${key//\//_}"
}

# osc_gone <pid> <ticks>: 0 once <pid> has exited, polling every 0.1s.
osc_gone() {
  local i=0
  while kill -0 "$1" 2>/dev/null; do
    [ "$i" -ge "$2" ] && return 1
    sleep 0.1
    i=$((i + 1))
  done
}

# The final record retirement writes for a watcher it has confirmed gone -
# exactly osc_final's emit: the signals fold with idle activity, done/error
# survive, everything else parks at idle, and the hc notice child is cleared
# whether or not the dead watcher left one standing. The pidfile proves the records
# are the bridge's own.
osc_dead_final() { # <task> <kind> <harness> <state> [given-name]
  local wtask=$1 wkind=$2 wharness=$3 wstate=$4 wname=${5:-} dev pre=''
  task_ok "$wtask" || return 0
  osc_load_libs || return 0
  FM_OSC_APP=$(osc_app "$wharness" "$wname")
  osc_plan "$wtask" "${wkind:-ship}" "$wstate" idle
  case "$W_STATE" in
    done | error) ;;
    *) W_STATE=idle W_KIND='' W_MSG='' ;;
  esac
  N_KIND=
  dev=${FM_OSC7501_TTY:-/dev/tty}
  [ -z "${HC_TERMINAL_ID:-}" ] || pre=$(osc_notice_clear)
  printf '%s%s' "$pre" "$(osc_frame "$(osc_title "$wtask" "$wname")")" >>"$dev" 2>/dev/null || true
}

# osc_retire <pidfile> <state>: stop the watcher it records - TERM a live
# one, killing it when it is still busy past the grace so it can never write
# after the next owner - and once it is confirmed gone, by whatever route,
# write its final record and forget it. Whether the watcher managed its own
# final write is never inferred: a repeat of it is identical and harmless.
# Returns 1, keeping the pidfile, when the watcher survives.
osc_retire() {
  local opid='' wtask='' wharness='' wkind='' wname=''
  [ -f "$1" ] || return 0
  # The given name is last: it may hold spaces, and a legacy pidfile has none.
  read -r opid wtask _ wharness wkind wname <"$1" 2>/dev/null || true
  case "$opid" in '' | *[!0-9]*) opid='' ;; esac
  if [ -n "$opid" ] && kill -0 "$opid" 2>/dev/null \
    && ps -o command= -p "$opid" 2>/dev/null | grep -q 'fm-osc7501\.sh'; then
    kill "$opid" 2>/dev/null || true
    if ! osc_gone "$opid" 50; then
      kill -KILL "$opid" 2>/dev/null || true
      osc_gone "$opid" 10 || return 1
    fi
  fi
  osc_dead_final "$wtask" "$wkind" "$wharness" "$2" "$wname"
  rm -f "$1"
}

osc_disarm() { # --state <dir>
  local opt state=''
  while [ $# -gt 0 ]; do
    opt=$1
    shift
    case "$opt" in
      --state) state=$1 ;;
      *) usage ;;
    esac
    shift
  done
  [ -d "$state" ] || exit 0
  local key
  key=$(osc_tty_key) || exit 0
  osc_retire "$state/.osc7501watch-$key" "$state"
  exit 0
}

osc_arm() { # --task [--name] --harness --backend --kind --state --config [--target] [--agent-bin]
  local opt task='' name='' harness='' backend='' kind='' state='' config='' target='' agent_bin=''
  while [ $# -gt 0 ]; do
    opt=$1
    shift
    case "$opt" in
      --task) task=$1 ;;
      --name) name=$1 ;;
      --harness) harness=$1 ;;
      --backend) backend=$1 ;;
      --kind) kind=$1 ;;
      --state) state=$1 ;;
      --config) config=$1 ;;
      --target) target=$1 ;;
      --agent-bin) agent_bin=$1 ;;
      *) usage ;;
    esac
    shift
  done
  task_ok "$task" || exit 0
  [ -d "$state" ] || exit 0
  local key pidfile
  key=$(osc_tty_key) || exit 0
  pidfile="$state/.osc7501watch-$key"
  # a leftover pidfile marks a watcher that may have died without its final
  # write, leaving its record standing on this pane
  local had_watcher=''
  [ -f "$pidfile" ] && had_watcher=1
  osc_retire "$pidfile" "$state" || exit 0
  # a pane without a writable tty can never report
  local dev=${FM_OSC7501_TTY:-/dev/tty}
  [ -w "$dev" ] || exit 0
  case "$backend" in herdr | t3code) exit 0 ;; esac
  osc_env_aware || exit 0
  FM_OSC_APP=$(osc_app "$harness" "$name")
  # a leftover only a previous watcher could have written is the bridge's
  # own to retire, whatever the new launch is - a fresh worker, a natively
  # reporting agent, or reporting switched off. Panes that never armed stay
  # untouched.
  local owned=''
  if [ -n "$had_watcher" ]; then
    printf '%s' "$(osc_seq idle '' "$(osc_title "$task" "$name")" '')" >>"$dev" 2>/dev/null && owned=1
  fi
  osc_gate "$config" "$state" || exit 0
  # a natively reporting agent never sees a competing record
  [ -n "$agent_bin" ] || exit 0
  osc_native "$harness" "$agent_bin" && exit 0
  # every gate passed, so this pane's reporting belongs to the bridge: this
  # write is the one the new watcher inherits as its own first record
  if [ -z "$owned" ]; then
    printf '%s' "$(osc_seq idle '' "$(osc_title "$task" "$name")" '')" >>"$dev" 2>/dev/null && owned=1
  fi
  FM_OSC7501_WATCHER=1 nohup bash "$SCRIPT_DIR/fm-osc7501.sh" watch \
    --task "$task" --kind "$kind" --state "$state" --harness "$harness" \
    --name "$name" --backend "$backend" --target "$target" --owned "$owned" \
    --parent "$PPID" </dev/null >/dev/null 2>&1 &
  printf '%s %s %s %s %s %s\n' "$!" "$task" "$$" "$harness" "$kind" "$name" >"$pidfile" 2>/dev/null || true
  exit 0
}

case "${1:-}" in
  -h | --help | help)
    sed -n '2,/^set -u/p' "$0" | sed '$d; s/^# \{0,1\}//'
    exit 0 ;;
  arm)
    shift
    osc_arm "$@" ;;
  watch)
    shift
    osc_watch "$@" ;;
  disarm)
    shift
    osc_disarm "$@" ;;
  *) usage ;;
esac
