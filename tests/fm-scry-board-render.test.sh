#!/usr/bin/env bash
# Behavior tests for the shipped scry board renderer
# (.agents/skills/scry/assets/board-template.html), exercised through a real
# `fm-scry-board.sh build` and then executed under the minimal DOM shim in
# tests/assets/board-render-harness.mjs. The assertions are on what the page
# renders - row badges, the stat strip, the empty state - never on the
# template's source text.
set -u

# shellcheck source=tests/lib.sh
# shellcheck disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

BOARD="$ROOT/bin/fm-scry-board.sh"
HARNESS="$ROOT/tests/assets/board-render-harness.mjs"
TMP_ROOT=$(fm_test_tmproot fm-scry-board-render)

command -v jq >/dev/null 2>&1 || { echo "skip: jq not found"; exit 0; }
command -v node >/dev/null 2>&1 || { echo "skip: node not found"; exit 0; }

make_home() {  # <name>
  local home="$TMP_ROOT/$1" fakebin
  # A build starts a listener for the board it publishes. Registered with
  # tests/lib.sh, not with a shell array: make_home runs inside a command
  # substitution, where an array append never reaches the caller.
  fm_test_track_procevent_home "$home" "$home/procevent-claims"
  mkdir -p "$home/state" "$home/data" "$home/lavish-state"
  fakebin=$(fm_fakebin "$home")
  # The build proves the board session is live before it arms anything, so the
  # stub reports the opened shape the real lavish-axi emits, and records that
  # session in this home's own store. The listener resolves its server from that
  # store; the machine-wide default has no session for this board.
  cat > "$fakebin/lavish-axi" <<'SH'
#!/usr/bin/env bash
case "${1-}" in
  --version) printf '0.1.80\n' ;;
  '')
    printf 'sessions[1]{file,status,url,pending_prompts}:\n'
    [ ! -s "$FM_HOME/lavish-open" ] \
      || printf '  %s,open,"http://127.0.0.1:4387/session/0123456789abcdef",0\n' "$(cat "$FM_HOME/lavish-open")"
    ;;
  poll)
    # The build's listening sample can land before this process resolves a
    # session. Recording entry makes that gap observable: a claim that dies
    # without reaching poll is not a listener.
    printf 'entered\n' > "$FM_HOME/stub-poll"
    # Bounded, so a listener that escapes its test stops on its own.
    while [ "$SECONDS" -lt "${FM_TEST_STUB_MAX_BLOCK_SECONDS:-120}" ]; do sleep 1; done
    exit 75
    ;;
  *)
    real=$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")
    printf '%s\n' "$real" > "$FM_HOME/lavish-open"
    jq -n --arg file "$real" \
      '{sessions:{"0123456789abcdef":{file:$file,url:"http://127.0.0.1:4387/session/0123456789abcdef"}}}' \
      > "$LAVISH_AXI_STATE_DIR/state.json"
    printf 'session:\n  status: opened\n'
    ;;
esac
exit 0
SH
  chmod +x "$fakebin/lavish-axi"
  printf '%s\n' "$home"
}

# The build treats a claimed runner as listening before that runner resolves a
# Lavish session. Wait until the stub poll is entered or the source is no longer
# live, and require both: a claim that dies in the gap is the flake.
require_listener_reached_poll() {  # <home>
  local home=$1 i=0 owner=''
  while [ "$i" -lt 40 ]; do
    i=$((i + 1))
    owner=$(PATH="$home/fakebin:$PATH" FM_HOME="$home" \
      FM_STATE_OVERRIDE="$home/state" FM_DATA_OVERRIDE="$home/data" \
      FM_PROCEVENT_CLAIM_ROOT="$home/procevent-claims" \
      LAVISH_AXI_STATE_DIR="$home/lavish-state" \
      "$ROOT/bin/fm-procevent.sh" list 2>/dev/null \
      | awk 'NR > 1 { print $3; exit }')
    if [ -s "$home/stub-poll" ] && [ "$owner" = live ]; then
      return 0
    fi
    case "$owner" in
      none|orphaned)
        if [ -s "$home/stub-poll" ]; then
          fail "the board listener reached the Lavish poll and then exited (owner: $owner)"
        fi
        fail "the board listener exited before it reached the Lavish poll (owner: $owner)"
        ;;
    esac
    sleep 0.05
  done
  fail "the board listener did not reach the Lavish poll (owner: ${owner:-none})"
}

# Build the board from <afoot-json> plus <foreseen-json> and return what the
# renderer produced.
render_board() {  # <home> <afoot-json> <foreseen-json> [foreseen_more] [foreseen_warning_more] [calls-json]
  local home=$1 afoot=$2 foreseen=$3 more=${4:-0} warning_more=${5:-0} data="$1/payload.json"
  jq -n --argjson afoot "$afoot" --argjson foreseen "$foreseen" \
    --argjson more "$more" --argjson warning_more "$warning_more" --argjson calls "${6:-[]}" '{
    schema:"fm-scry-board.v1", home:"render-home", generated:"2026-08-26T00:00Z",
    prs_live:false, wizards_call:$calls, afoot:$afoot, landed:[],
    foreseen:$foreseen, foreseen_more:$more, foreseen_warning_more:$warning_more}' > "$data"
  PATH="$home/fakebin:$PATH" FM_HOME="$home" \
    FM_STATE_OVERRIDE="$home/state" FM_DATA_OVERRIDE="$home/data" \
    FM_PROCEVENT_CLAIM_ROOT="$home/procevent-claims" \
    LAVISH_AXI_STATE_DIR="$home/lavish-state" \
    "$BOARD" build "$data" >/dev/null || fail "the board did not build"
  require_listener_reached_poll "$home"
  node "$HARNESS" "$home/.lavish/scry-board.html" \
    || fail "the built board could not be rendered"
}

# Build the board from <foreseen-json> alone and return what the renderer produced.
render() {  # <home> <foreseen-json> [foreseen_more] [foreseen_warning_more]
  render_board "$1" '[]' "$2" "${3:-0}" "${4:-0}"
}

foreseen_next_count() {  # <render-json>
  printf '%s' "$1" | jq -r '.stats[] | select(.label == "foreseen next") | .n'
}

test_a_warning_row_reads_as_a_repair_not_as_queued_work() {
  local home out
  home=$(make_home warning-badge)
  out=$(render "$home" '[
    {"id":"real-queued","repo":"sample","title":"Queued work","reason":"queued behind the cutover","dispatchable":true},
    {"id":"main-inventory","repo":"sample","title":"Main inventory integrity","reason":"main inventory","dispatchable":false,"kind":"warning"}
  ]')
  printf '%s' "$out" | jq -e '.error == ""' >/dev/null \
    || fail "the board rendered its fail-closed error instead of the tower: $out"
  printf '%s' "$out" | jq -e '
    (.foreseen | length) == 2
      and (.foreseen[0] | .title == "Queued work"
        and [.badges[] | .text] == ["waiting"] and .pickable == true)
      and (.foreseen[1] | .title == "Main inventory integrity"
        and [.badges[] | .text] == ["needs repair"]
        and [.badges[] | .tone] == ["danger"]
        and .pickable == false)
  ' >/dev/null || fail "a warning row did not read differently from queued work: $out"
  pass "a warning row badges needs repair while queued work keeps waiting"
}

test_warnings_are_excluded_from_the_foreseen_next_count() {
  local home out
  home=$(make_home warning-count)
  out=$(render "$home" '[
    {"id":"queued-one","repo":"sample","title":"One","reason":"gated","dispatchable":true},
    {"id":"warn-one","repo":"sample","title":"Home unreadable","reason":"current home state unavailable","dispatchable":false,"kind":"warning"},
    {"id":"warn-two","repo":"sample","title":"Inventory mismatch","reason":"main inventory","dispatchable":false,"kind":"warning"}
  ]')
  [ "$(foreseen_next_count "$out")" = 1 ] \
    || fail "the foreseen next tally counted alarms as queued work: $out"
  printf '%s' "$out" | jq -e '(.foreseen | length) == 3' >/dev/null \
    || fail "excluding warnings from the count also dropped their rows: $out"
  pass "the foreseen next count counts queued work only, and still renders warnings"
}

test_a_board_of_only_warnings_still_reports_nothing_queued() {
  local home out
  home=$(make_home warning-only)
  out=$(render "$home" '[
    {"id":"warn-only","repo":"sample","title":"Home unreadable","reason":"current home state unavailable","dispatchable":false,"kind":"warning"}
  ]')
  [ "$(foreseen_next_count "$out")" = 0 ] \
    || fail "a warning-only board claimed queued work: $out"
  printf '%s' "$out" | jq -e '
    (.empty | length) == 1 and (.empty[0] | test("Nothing is queued"))
      and (.foreseen | length) == 1
  ' >/dev/null || fail "a warning-only board hid the warning or the empty state: $out"
  pass "a warning-only board reports nothing queued and still shows the warning"
}

test_omitted_warnings_never_count_as_more_queued() {
  local home out
  home=$(make_home warning-more)
  out=$(render "$home" '[
    {"id":"warn-visible","repo":"sample","title":"Home unreadable","reason":"current home state unavailable","dispatchable":false,"kind":"warning"}
  ]' 0 1)
  [ "$(foreseen_next_count "$out")" = 0 ] \
    || fail "an omitted warning was counted as queued work: $out"
  printf '%s' "$out" | jq -e '
    (.empty | length) == 1 and (.empty[0] | test("Nothing is queued"))
      and (.more == ["+1 more repair warning - ask pondorb for the full scroll"])
      and ([.more[] | select(test("more queued"))] | length) == 0
  ' >/dev/null || fail "an omitted warning was labeled as more queued: $out"
  pass "omitted warnings remain separate from omitted queued work"
}

test_an_omitted_kind_keeps_the_existing_queued_rendering() {
  local home out
  home=$(make_home default-kind)
  out=$(render "$home" '[
    {"id":"with-reason","repo":"sample","title":"With reason","reason":"blocked on prep","dispatchable":true},
    {"id":"no-reason","repo":"sample","title":"No reason","reason":"","dispatchable":true}
  ]' 2)
  [ "$(foreseen_next_count "$out")" = 4 ] \
    || fail "an omitted kind changed the foreseen next tally: $out"
  printf '%s' "$out" | jq -e '
    ([.foreseen[0].badges[] | .text] == ["waiting"])
      and (.foreseen[1].badges == [])
  ' >/dev/null || fail "an omitted kind changed the existing queued badges: $out"
  pass "an omitted kind renders exactly as queued work always did"
}

test_an_afoot_row_leads_with_the_task_name_and_keeps_its_run_status() {
  local home out
  home=$(make_home afoot-name)
  out=$(render_board "$home" '[
    {"id":"fm-board-name-r1","repo":"pondorb","name":"Show task names on the board",
     "state":"working","kind":"ship","doing":"no-mistakes: review round 2"}
  ]' '[]')
  printf '%s' "$out" | jq -e '
    (.afoot | length) == 1
      and (.afoot[0]
        | .title == "Show task names on the board"
          and (.sub | test("no-mistakes: review round 2"))
          and (.sub | test("ship")) and (.sub | test("pondorb"))
          and [.badges[] | .text] == ["working"])
  ' >/dev/null || fail "an afoot row did not lead with the task name: $out"
  pass "an afoot row leads with the task name and still reports its run status"
}

test_an_afoot_row_leads_with_the_given_name_when_it_has_one() {
  local home out
  home=$(make_home afoot-given-name)
  out=$(render_board "$home" '[
    {"id":"hemlock-arcane-voice","repo":"pondorb","name":"Wizard persona theme","given_name":"Hemlock",
     "state":"working","kind":"ship","doing":"writing tests"},
    {"id":"mate/child-1","repo":null,"name":"mate/child-1","given_name":null,
     "state":"working","kind":"apprentice","doing":"fixing the failing check"}
  ]' '[]')
  printf '%s' "$out" | jq -e '
    (.afoot | length) == 2
      and .afoot[0].title == "Hemlock · Wizard persona theme"
      and (.afoot[0].sub | startswith("writing tests · "))
      and .afoot[1].title == "mate/child-1"
  ' >/dev/null || fail "an afoot row did not lead with its given name, or an unnamed row gained one: $out"
  pass "an afoot row leads with the homunculus's given name and an unnamed row keeps its label"
}

test_an_afoot_identifier_label_is_not_replaced_by_run_status() {
  local home out
  home=$(make_home afoot-identifier)
  out=$(render_board "$home" '[
    {"id":"mate/child-1","repo":null,"name":"mate/child-1",
     "state":"working","kind":"apprentice","doing":"fixing the failing check"}
  ]' '[]')
  printf '%s' "$out" | jq -e '
    (.afoot | length) == 1
      and (.afoot[0]
        | .title == "mate/child-1"
          and (.sub | startswith("fixing the failing check · "))
          and (.title != "fixing the failing check"))
  ' >/dev/null || fail "an identifier-labelled afoot row rendered as status-only: $out"
  pass "an afoot identifier label is not replaced by run status"
}

test_foreseen_next_reads_newest_filed_first() {
  local home out
  home=$(make_home foreseen-order)
  out=$(render_board "$home" '[]' '[
    {"id":"oldest","repo":"sample","title":"Filed in June","reason":"queued","dispatchable":true,"filed":"2026-06-01"},
    {"id":"newest","repo":"sample","title":"Filed in August","reason":"queued","dispatchable":true,"filed":"2026-08-14T09:30:00Z"},
    {"id":"middle","repo":"sample","title":"Filed in July","reason":"queued","dispatchable":true,"filed":"2026-07-22"}
  ]')
  printf '%s' "$out" | jq -e '
    [.foreseen[] | .title] == ["Filed in August", "Filed in July", "Filed in June"]
  ' >/dev/null || fail "foreseen next was not ordered newest filed first: $out"
  pass "foreseen next renders the most recently filed work first"
}

test_foreseen_rows_without_a_filed_date_follow_the_dated_rows_in_payload_order() {
  local home out
  home=$(make_home foreseen-undated)
  out=$(render_board "$home" '[]' '[
    {"id":"undated-first","repo":"sample","title":"Undated one","reason":"queued","dispatchable":true},
    {"id":"dated","repo":"sample","title":"Dated","reason":"queued","dispatchable":true,"filed":"2026-07-22"},
    {"id":"undated-second","repo":"sample","title":"Undated two","reason":"queued","dispatchable":true,"filed":null}
  ]')
  printf '%s' "$out" | jq -e '
    [.foreseen[] | .title] == ["Dated", "Undated one", "Undated two"]
  ' >/dev/null || fail "undated foreseen rows did not keep a stable trailing order: $out"
  pass "foreseen rows with no filed date follow the dated rows in payload order"
}

test_full_snapshot_question_reaches_the_rendered_decision() {
  local home a b reason snapshot calls out
  home=$(make_home full-decision-question)
  a='A: retain the existing workflow through the complete staged verification and preserve all current integrations until each dependency has reported its result.'
  b='B: defer the independent migration until the remaining review has finished, keeping the full fallback route and the final café / 東京 approval.'
  reason="Which route should proceed? $a $b"
  cat > "$home/data/backlog.md" <<EOF
## In flight

## Queued
- [ ] scope-call - Choose rollout scope (repo: sample) (kind: wizard) (hold: $reason) (hold-kind: captain)

## Done
EOF
  snapshot=$(FM_HOME="$home" FM_ROOT_OVERRIDE="$ROOT" "$ROOT/bin/fm-scry-snapshot.sh" --json) \
    || fail "the decision snapshot failed"
  # Composition consumes the complete recorded question directly. Options are
  # authored explicitly here, never inferred by parsing the stored prose.
  calls=$(printf '%s' "$snapshot" | jq '[.decisions_open[] | {
    key:.key,type:"decision",repo:"sample",title:"Rollout scope",decide:.question,
    options:[{value:"a",label:"Retain the workflow"},{value:"b",label:"Defer the migration"}]}]')
  out=$(render_board "$home" '[]' '[]' 0 0 "$calls")
  printf '%s' "$out" | jq -e --arg question "Choose rollout scope: $reason" --arg a "$a" --arg b "$b" '
    .error == "" and (.wizards_call | length) == 1
      and (.wizards_call[0] | contains($question) and contains($a) and contains($b))
  ' >/dev/null || fail "the rendered call lost its full question or final option: $out"
  pass "the complete snapshot question and options reach rendered decision text"
}

test_full_snapshot_question_reaches_the_rendered_decision
LONG_TITLE="Make the 'Already packed with serial' pack-screen warning readable on the smallest handheld scanner we support"
LONG_REASON="Queued, nothing blocking, waiting on the scanner vendor to confirm which firmware ships next quarter"
long_foreseen() {
  jq -cn --arg title "$LONG_TITLE" --arg reason "$LONG_REASON" '[
    {id:"long-gate",repo:"packsmith-app",title:$title,reason:$reason,dispatchable:true},
    {id:"long-warning",repo:"packsmith-app",title:("Repair: " + $title),reason:$reason,dispatchable:false,kind:"warning"}
  ]'
}

test_a_long_foreseen_row_renders_its_full_title_and_reason() {
  local home out
  home=$(make_home foreseen-long)
  out=$(render "$home" "$(long_foreseen)")
  printf '%s' "$out" | jq -e --arg title "$LONG_TITLE" --arg reason "$LONG_REASON" '
    (.foreseen | length) == 2
      and (.foreseen[0] | .title == $title and .sub == ($reason + " · packsmith-app")
        and [.badges[] | .text] == ["waiting"])
      and (.foreseen[1] | .title == ("Repair: " + $title)
        and .sub == ($reason + " · packsmith-app"))
  ' >/dev/null || fail "a long foreseen row did not render its full title and reason: $out"
  pass "a long foreseen row renders its full title and reason text"
}

find_chrome() {
  local c
  for c in "${FM_TEST_CHROME:-}" google-chrome google-chrome-stable chromium chromium-browser \
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"; do
    [ -n "$c" ] || continue
    if command -v "$c" >/dev/null 2>&1; then command -v "$c"; return 0; fi
  done
  return 1
}

# Lay the built board out in a real browser at phone and desktop widths and
# measure every Foreseen Next title and reason line: none may clip its text, and
# the long ones must wrap rather than stay on one line.
test_a_long_foreseen_row_wraps_instead_of_clipping_in_a_browser() {
  local home chrome probe width dom measured
  if ! chrome=$(find_chrome); then
    echo "skip: no Chrome or Chromium found for the Foreseen Next layout check (set FM_TEST_CHROME)"
    return 0
  fi
  home=$(make_home foreseen-layout)
  render "$home" "$(long_foreseen)" >/dev/null
  probe="$home/probe.html"
  awk '{ sub(/<\/body>/, "<script>window.addEventListener(\"load\", function () { var rows = []; document.querySelectorAll(\"#bb-foreseen .bb-row\").forEach(function (r) { var line = function (c) { var n = r.querySelector(c); return {clipped: n.scrollWidth > n.clientWidth, height: n.getBoundingClientRect().height, lineHeight: parseFloat(getComputedStyle(n).lineHeight)}; }; rows.push({title: line(\".bb-row__title\"), sub: line(\".bb-row__sub\"), right: r.getBoundingClientRect().right}); }); var p = document.createElement(\"pre\"); p.id = \"layout-probe\"; p.textContent = JSON.stringify({rows: rows, viewport: document.documentElement.clientWidth, pageWidth: document.documentElement.scrollWidth}); document.body.appendChild(p); });</script></body>"); print }' \
    "$home/.lavish/scry-board.html" > "$probe"
  for width in 500 1280; do
    dom=$("$chrome" --headless=new --no-sandbox --disable-gpu --hide-scrollbars \
      --virtual-time-budget=5000 --window-size="$width,1200" --dump-dom "file://$probe" 2>/dev/null) \
      || fail "Chrome could not lay out the board at width $width"
    measured=$(printf '%s' "$dom" | node -e '
      let s = ""; process.stdin.on("data", (d) => (s += d)).on("end", () => {
        const m = s.match(/<pre id="layout-probe">([\s\S]*?)<\/pre>/);
        const unescape = (t) => t.replace(/&quot;/g, "\"").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&");
        process.stdout.write(m ? unescape(m[1]) : "");
      });')
    [ -n "$measured" ] || fail "the layout probe did not report at width $width"
    printf '%s' "$measured" | jq -e '
      (.rows | length) == 2
        and all(.rows[]; (.title.clipped | not) and (.sub.clipped | not))
        and all(.rows[]; .title.height > (.title.lineHeight * 1.5))
        and all(.rows[]; .right <= $vw) and .pageWidth <= .viewport
    ' --argjson vw "$width" >/dev/null \
      || fail "a long foreseen row clipped or failed to wrap at width $width: $measured"
  done
  pass "a long foreseen row wraps its full text at phone and desktop widths in a browser"
}

test_a_long_foreseen_row_renders_its_full_title_and_reason
test_a_long_foreseen_row_wraps_instead_of_clipping_in_a_browser
test_an_afoot_row_leads_with_the_task_name_and_keeps_its_run_status
test_an_afoot_identifier_label_is_not_replaced_by_run_status
test_an_afoot_row_leads_with_the_given_name_when_it_has_one
test_foreseen_next_reads_newest_filed_first
test_foreseen_rows_without_a_filed_date_follow_the_dated_rows_in_payload_order
test_a_warning_row_reads_as_a_repair_not_as_queued_work
test_warnings_are_excluded_from_the_foreseen_next_count
test_a_board_of_only_warnings_still_reports_nothing_queued
test_omitted_warnings_never_count_as_more_queued
test_an_omitted_kind_keeps_the_existing_queued_rendering
