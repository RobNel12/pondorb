#!/usr/bin/env bash
# tests/fm-given-name.test.sh - given names for homunculi and apprentices
# (bin/fm-given-name-lib.sh, bin/fm-given-name.sh): name validation, the
# task-id default, the apprentice charter section and registry marker, the
# apprentice icon and its tab title, renaming and re-iconing without
# re-seeding, the worker launch-brief identity line, the parent-channel label,
# and the spawn-side refusals. The Claude launch's tab title is covered in
# tests/fm-apprentice-harness.test.sh and the composer reading an icon-titled
# rule in tests/fm-composer-lib.test.sh. The OSC 7501 label surface is covered in
# tests/fm-osc7501.test.sh and the readers that must skip the named bridge
# record in tests/fm-backend-hc.test.sh.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TMP_ROOT=$(fm_test_tmproot fm-given-name) || exit 1
[ -n "$TMP_ROOT" ] || exit 1
[ -d "$TMP_ROOT" ] || exit 1

CLI=$ROOT/bin/fm-given-name.sh

t_check_accepts_and_refuses() {
  local name
  for name in Merlin "Mary Ann" "O'Brien" Hemlock-2 x "$(printf 'A%.0s' $(seq 1 32))"; do
    "$CLI" check "$name" 2>/dev/null || fail "check refused valid name '$name'"
  done
  for name in "" 1abc "-x" " Lead" "Trail " "Two  spaces" "Bad]" "semi;colon" $'Tab\tx' \
    $'New\nline' $'Esc\033x' "Mérlin" "$(printf 'A%.0s' $(seq 1 33))"; do
    if "$CLI" check "$name" 2>/dev/null; then
      fail "check accepted invalid name '$(printf '%q' "$name")'"
    fi
  done
  pass "check: short single-line safe names pass; control, delimiter, non-ASCII, and overlong names refuse"
}

t_default_from_task_id() {
  assert_equals "$("$CLI" default hemlock-arcane-voice)" Hemlock "default: first word, capitalized"
  assert_equals "$("$CLI" default sigil_given.names)" Sigil "default: _ and . also end the first word"
  assert_equals "$("$CLI" default merlin)" Merlin "default: a one-word id is the whole name"
  if "$CLI" default 7zip-port >/dev/null 2>&1; then
    fail "default: a first word starting with a digit must give no name"
  fi
  pass "default: a task id's first word, capitalized, or none when that is not a valid name"
}

t_charter_scaffold_and_registry_marker() {
  local home=$TMP_ROOT/charter summary out
  mkdir -p "$home/data" "$home/state"
  FM_HOME=$home FM_APPRENTICE_CHARTER='Own the docs site.' "$ROOT/bin/fm-brief.sh" scribe --apprentice --no-projects --name Merlin >/dev/null \
    || fail "brief: --name charter scaffold failed"
  grep -qx '# Given name' "$home/data/scribe/brief.md" || fail "brief: no # Given name section"
  assert_contains "$(cat "$home/data/scribe/brief.md")" "Introduce and sign yourself as Merlin, never as Pondorb." \
    "brief: the charter tells the apprentice its name"
  # shellcheck disable=SC2016 # expanded by the inner shell
  summary=$(bash -c '. "$1/bin/fm-apprentice-charter-lib.sh"; registry_summary_for_brief "$2"' _ "$ROOT" "$home/data/scribe/brief.md") \
    || fail "registry summary refused a named charter"
  assert_equals "$summary" "[name: Merlin] Own the docs site." "registry: the summary leads with the name marker"
  FM_HOME=$home FM_APPRENTICE_CHARTER='Own the API.' "$ROOT/bin/fm-brief.sh" plain --apprentice --no-projects >/dev/null \
    || fail "brief: charter scaffold without --name failed"
  # shellcheck disable=SC2016 # expanded by the inner shell
  assert_equals "$(bash -c '. "$1/bin/fm-given-name-lib.sh"; fm_given_name_charter "$2"' _ "$ROOT" "$home/data/plain/brief.md")" Plain \
    "brief: an apprentice created without --name takes its id's default name"
  # shellcheck disable=SC2016 # expanded by the inner shell
  summary=$(bash -c '. "$1/bin/fm-apprentice-charter-lib.sh"; registry_summary_for_brief "$2"' _ "$ROOT" "$home/data/plain/brief.md")
  assert_equals "$summary" "[name: Plain] Own the API." "registry: a defaulted name is marked like a chosen one"
  out=$(FM_HOME=$home FM_APPRENTICE_CHARTER='x' "$ROOT/bin/fm-brief.sh" bad --apprentice --no-projects --name '9 Lives' 2>&1) \
    && fail "brief: an invalid --name was accepted"
  assert_contains "$out" "invalid given name '9 Lives'" "brief: an invalid --name is refused by name"
  [ ! -e "$home/data/bad/brief.md" ] || fail "brief: an invalid --name left a charter behind"
  out=$(FM_HOME=$home "$ROOT/bin/fm-brief.sh" shipx repo --mode direct-PR --name Merlin 2>&1) \
    && fail "brief: --name was accepted on a ship brief"
  assert_contains "$out" "--name applies only to --apprentice charters" "brief: --name on a ship brief points at spawn"
  printf '# Given name\nBad]Name\n' >"$home/data/plain/brief.md.bad"
  cat "$home/data/plain/brief.md" >>"$home/data/plain/brief.md.bad"
  # shellcheck disable=SC2016 # expanded by the inner shell
  if bash -c '. "$1/bin/fm-apprentice-charter-lib.sh"; registry_summary_for_brief "$2"' _ "$ROOT" "$home/data/plain/brief.md.bad" >/dev/null 2>&1; then
    fail "registry: a hand-edited invalid # Given name was accepted"
  fi
  printf 'You are a persistent apprentice.\n\n# Charter\nOwn the API.\n' >"$home/data/plain/brief.md.legacy"
  # shellcheck disable=SC2016 # expanded by the inner shell
  summary=$(bash -c '. "$1/bin/fm-apprentice-charter-lib.sh"; registry_summary_for_brief "$2"' _ "$ROOT" "$home/data/plain/brief.md.legacy")
  assert_equals "$summary" "Own the API." "registry: a legacy charter with no # Given name keeps its plain summary"
  out=$(FM_HOME=$home FM_APPRENTICE_CHARTER='x' "$ROOT/bin/fm-brief.sh" 7zip --apprentice --no-projects 2>&1) \
    && fail "brief: an id with no default name was created nameless"
  assert_contains "$out" "gives no default given name" "brief: a nameless id is refused"
  assert_contains "$out" "pass --name <name>" "brief: the refusal names the remedy"
  [ ! -e "$home/data/7zip/brief.md" ] || fail "brief: a refused nameless apprentice left a charter behind"
  pass "charter: every new charter is named (--name or the id's default) with an icon; invalid or nameless refuse"
}

icon_valid() {  # <icon>
  # shellcheck disable=SC2016 # expanded by the inner shell
  bash -c '. "$1/bin/fm-given-name-lib.sh"; fm_given_name_icon_valid "$2"' _ "$ROOT" "$1"
}

t_icon_rules() {
  local icon
  for icon in 🧙 🧙‍♀️ 🧙‍♂️ 🧙🏽‍♀️ 🔮 ✨️ ♀️ 👨‍👩‍👧‍👦 $'🛡\xef\xb8\x8f' 🕵🏽 $'🏳\xef\xb8\x8f\xe2\x80\x8d🌈'; do
    icon_valid "$icon" || fail "icon rules refused valid icon '$icon'"
  done
  for icon in "" A "🧙 " " 🧙" 🧙🧙 "🧙‍" "‍🧙" ✨ 🇺🇸 🏽 é "🧙]" '🧙"' $'🧙\n' $'\033]0;x\a' \
    $'\xc2\x9b' $'\xf0\x9f\xa7' $'\xe2\x80\xae🧙' 🧙‍♀️‍🔮‍🐈‍⬛ \
    $'\xf0\x9f\x9b\xa1' $'\xf0\x9f\x95\xb5' $'\xf0\x9f\x96\xa5' $'\xf0\x9f\x8c\xa1' $'\xf0\x9f\x9b\xa0' 🄰 🀀 \
    $'\xe2\x9c\x93\xef\xb8\x8f' $'🧙\xe2\x80\x8d\xf0\x9f\x9b\xa1' 🔮🏽; do
    if icon_valid "$icon"; then
      fail "icon rules accepted invalid icon '$(printf '%q' "$icon")'"
    fi
  done
  assert_equals "$(LC_ALL=C icon_valid 🧙‍♀️ && echo ok)" ok "icon rules: the verdict does not depend on the locale"
  # shellcheck disable=SC2016 # expanded by the inner shell
  assert_equals "$(bash -c '. "$1/bin/fm-given-name-lib.sh"; fm_given_name_tab_title "🧙‍♀️" Circe circe' _ "$ROOT")" "🧙‍♀️ Circe" \
    "tab title: '<icon> <name>'"
  # shellcheck disable=SC2016 # expanded by the inner shell
  assert_equals "$(bash -c '. "$1/bin/fm-given-name-lib.sh"; fm_given_name_tab_title "🧙" "" legacy-mate' _ "$ROOT")" "🧙 legacy-mate" \
    "tab title: an unnamed apprentice shows its id"
  # shellcheck disable=SC2016 # expanded by the inner shell
  if bash -c '. "$1/bin/fm-given-name-lib.sh"; fm_given_name_tab_title "x" Circe circe' _ "$ROOT" >/dev/null 2>&1; then
    fail "tab title: an invalid icon made a title"
  fi
  pass "icon: one two-column emoji, ZWJ sequences included; one-column glyphs, ASCII, controls, delimiters, bidi, and malformed UTF-8 refuse"
}

t_brief_icon() {
  local home=$TMP_ROOT/brief-icon out summary
  mkdir -p "$home/data" "$home/state"
  FM_HOME=$home FM_APPRENTICE_CHARTER='Own the lore.' "$ROOT/bin/fm-brief.sh" circe --apprentice --no-projects --icon 🧙‍♀️ >/dev/null \
    || fail "brief: --icon charter scaffold failed"
  # shellcheck disable=SC2016 # expanded by the inner shell
  summary=$(bash -c '. "$1/bin/fm-apprentice-charter-lib.sh"; registry_summary_for_brief "$2"' _ "$ROOT" "$home/data/circe/brief.md")
  assert_equals "$summary" "[name: Circe] Own the lore." "brief: the route summary carries no icon"
  grep -qx 'Icon: 🧙‍♀️' "$home/data/circe/brief.md" || fail "brief: --icon is not recorded beside the name"
  out=$(FM_HOME=$home FM_APPRENTICE_CHARTER='x' "$ROOT/bin/fm-brief.sh" bad --apprentice --no-projects --icon A 2>&1) \
    && fail "brief: an invalid --icon was accepted"
  assert_contains "$out" "invalid icon" "brief: an invalid --icon is refused"
  [ ! -e "$home/data/bad/brief.md" ] || fail "brief: an invalid --icon left a charter behind"
  out=$(FM_HOME=$home "$ROOT/bin/fm-brief.sh" shipx repo --mode direct-PR --icon 🧙 2>&1) \
    && fail "brief: --icon was accepted on a ship brief"
  assert_contains "$out" "--icon applies only to --apprentice charters" "brief: --icon on a ship brief is refused"
  sed 's/^Icon: .*/Icon: X/' "$home/data/circe/brief.md" >"$home/data/circe/brief.md.bad"
  # shellcheck disable=SC2016 # expanded by the inner shell
  if bash -c '. "$1/bin/fm-apprentice-charter-lib.sh"; registry_summary_for_brief "$2"' _ "$ROOT" "$home/data/circe/brief.md.bad" >/dev/null 2>&1; then
    fail "registry: a hand-edited invalid icon was accepted"
  fi
  pass "brief: --icon records a valid icon beside the name; invalid and ship-brief icons refuse"
}

t_icon_refusal_is_actionable() {
  local home=$TMP_ROOT/icon-refusal charter out caller icon
  mkdir -p "$home/data" "$home/state"
  charter=$home/charter.md
  printf '# Given name\nCirce\nIcon: ✨\n\n# Charter\nOwn the lore.\n' >"$charter"
  for caller in set-icon brief charter; do
    case "$caller" in
      set-icon) out=$(FM_HOME=$home "$CLI" set-icon circe ✨ 2>&1) ;;
      brief) out=$(FM_HOME=$home FM_APPRENTICE_CHARTER='x' "$ROOT/bin/fm-brief.sh" circe --apprentice --no-projects --icon ✨ 2>&1) ;;
      # shellcheck disable=SC2016 # expanded by the inner shell
      charter) out=$(bash -c '. "$1/bin/fm-apprentice-charter-lib.sh"; registry_summary_for_brief "$2"' _ "$ROOT" "$charter" 2>&1) ;;
    esac && fail "$caller: a symbol the icon rule refuses was accepted"
    assert_contains "$out" "one emoji that is always drawn two columns wide" "$caller: the refusal states the rule"
    for icon in 🧙 🧙‍♀️ 🔮 ✨ ⭐ ⚡; do
      assert_contains "$out" "$icon" "$caller: the refusal names $icon"
    done
  done
  for icon in 🧙 🧙‍♀️ 🔮; do
    FM_HOME=$home FM_APPRENTICE_CHARTER='x' "$ROOT/bin/fm-brief.sh" "ok-$(printf '%s' "$icon" | cksum | cut -d' ' -f1)" \
      --apprentice --no-projects --name Circe --icon "$icon" >/dev/null || fail "the refusal suggests $icon, which is refused"
  done
  for icon in ✨ ⭐ ⚡; do
    ! icon_valid "$icon" || fail "the refusal says $icon is refused, but it is accepted"
  done
  pass "icon refusal: every caller states the rule, its examples are accepted, and its counterexamples are refused"
}

t_set_icon_without_reseed() {
  local home=$TMP_ROOT/icon apprentice=$TMP_ROOT/icon-home out f
  mkdir -p "$home/data" "$home/state" "$apprentice/data"
  FM_HOME=$home FM_APPRENTICE_CHARTER='Own the lore.' "$ROOT/bin/fm-brief.sh" circe --apprentice --no-projects >/dev/null
  cp "$home/data/circe/brief.md" "$apprentice/data/charter.md"
  printf -- '- circe - [name: Circe] Own the lore. (home: %s; scope: lore; projects: ; added 2026-12-23)\n' "$apprentice" >"$home/data/apprentices.md"
  grep -qx 'Icon: 🧙' "$home/data/circe/brief.md" || fail "brief: the default icon is not recorded at creation"
  out=$(FM_HOME=$home "$CLI" set-icon circe 🧙‍♀️) || fail "set-icon: changing the icon failed"
  assert_contains "$out" 'a Claude Code apprentice shows "🧙‍♀️ Circe" as its tab title' "set-icon: promises the tab title only on Claude Code"
  assert_equals "$(sed -n 1p "$home/data/apprentices.md")" \
    "- circe - [name: Circe] Own the lore. (home: $apprentice; scope: lore; projects: ; added 2026-12-23)" \
    "set-icon: the route is unchanged"
  for f in "$home/data/circe/brief.md" "$apprentice/data/charter.md"; do
    assert_equals "$(grep -c '^Icon: ' "$f")" 1 "set-icon: $f has exactly one icon line"
    grep -qx 'Icon: 🧙‍♀️' "$f" || fail "set-icon: $f does not carry the new icon"
  done
  FM_HOME=$home "$CLI" set circe Medea >/dev/null || fail "set: renaming an iconed apprentice failed"
  assert_contains "$(sed -n 1p "$home/data/apprentices.md")" "[name: Medea] Own the lore." "set: the route carries the new name"
  grep -qx 'Icon: 🧙‍♀️' "$apprentice/data/charter.md" || fail "set: a rename dropped the charter icon"
  if FM_HOME=$home "$CLI" set-icon circe A >/dev/null 2>&1; then
    fail "set-icon: an invalid icon was accepted"
  fi
  printf -- '- legacy - Old domain. (home: /elsewhere; scope: old; projects: ; added 2026-01-01)\n' >>"$home/data/apprentices.md"
  out=$(FM_HOME=$home "$CLI" set-icon legacy 🔮 2>&1) && fail "set-icon: an unnamed apprentice got an icon without a name"
  assert_contains "$out" "fm-given-name.sh set legacy <name>" "set-icon: an unnamed apprentice is told to name it first"
  printf -- '- lost - [name: Lost] Old domain. (home: /elsewhere-lost; scope: old; projects: ; added 2026-01-01)\n' >>"$home/data/apprentices.md"
  out=$(FM_HOME=$home "$CLI" set-icon lost 🔮 2>&1) && fail "set-icon: reported success with no charter to record the icon in"
  assert_contains "$out" "no charter to record an icon in" "set-icon: a missing charter is refused"
  pass "set-icon: changes a named apprentice's icon in both charters; set keeps it"
}

t_set_renames_without_reseed() {
  local home=$TMP_ROOT/rename apprentice=$TMP_ROOT/rename-home out
  mkdir -p "$home/data" "$home/state" "$apprentice/data"
  FM_HOME=$home FM_APPRENTICE_CHARTER='Own the docs site.' "$ROOT/bin/fm-brief.sh" scribe --apprentice --no-projects >/dev/null
  cp "$home/data/scribe/brief.md" "$apprentice/data/charter.md"
  printf -- '- other - Keeps the lights on. (home: /elsewhere; scope: ops; projects: ; added 2026-01-01)\n' >"$home/data/apprentices.md"
  printf -- '- scribe - Own the docs site. (home: %s; scope: docs (site; blog); projects: ; added 2026-01-02)\n' "$apprentice" >>"$home/data/apprentices.md"
  if FM_HOME=$home "$CLI" show scribe >/dev/null 2>&1; then
    fail "show: an unnamed apprentice reported a name"
  fi
  out=$(FM_HOME=$home "$CLI" set scribe Merlin) || fail "set: naming a registered apprentice failed"
  assert_contains "$out" "named scribe Merlin" "set: reports the new name"
  assert_equals "$(FM_HOME=$home "$CLI" show scribe)" Merlin "show: the route carries the new name"
  FM_HOME=$home "$CLI" set scribe "Old Merlin" >/dev/null || fail "set: renaming failed"
  assert_equals "$(sed -n 2p "$home/data/apprentices.md")" \
    "- scribe - [name: Old Merlin] Own the docs site. (home: $apprentice; scope: docs (site; blog); projects: ; added 2026-01-02)" \
    "set: the marker is replaced in place and the route suffix is untouched"
  assert_equals "$(sed -n 1p "$home/data/apprentices.md")" \
    "- other - Keeps the lights on. (home: /elsewhere; scope: ops; projects: ; added 2026-01-01)" \
    "set: other routes are untouched"
  # shellcheck disable=SC2016 # expanded by the inner shell
  assert_equals "$(bash -c '. "$1/bin/fm-apprentice-registry-lib.sh"; apprentice_registry_field "$2" scribe scope' _ "$ROOT" "$home/data/apprentices.md")" \
    "docs (site; blog)" "set: the renamed route still parses"
  local f
  for f in "$home/data/scribe/brief.md" "$apprentice/data/charter.md"; do
    assert_equals "$(grep -c '^# Given name$' "$f")" 1 "set: $f has exactly one # Given name section"
    assert_contains "$(cat "$f")" "Introduce and sign yourself as Old Merlin, never as Pondorb." "set: $f carries the new name"
    grep -q 'yourself as Merlin,' "$f" && fail "set: $f kept the old name"
    grep -qx '# Charter' "$f" || fail "set: $f lost its # Charter section"
  done
  if FM_HOME=$home "$CLI" set scribe 'Bad;Name' >/dev/null 2>&1; then
    fail "set: an invalid name was accepted"
  fi
  if FM_HOME=$home "$CLI" set ghost Merlin >/dev/null 2>&1; then
    fail "set: an unregistered apprentice was named"
  fi
  pass "set: names and renames a registered apprentice in its route and both charters without re-seeding"
}

t_worker_role_states_name() {
  local out
  # shellcheck disable=SC2016 # expanded by the inner shell
  out=$(bash -c '. "$1/bin/fm-dod-lib.sh"; fm_brief_worker_role /s hemlock-arcane-voice /r Hemlock' _ "$ROOT")
  assert_contains "$out" "Your given name is Hemlock: introduce and sign yourself as Hemlock, while the task id \`hemlock-arcane-voice\` stays the key" \
    "role: the launch brief states the homunculus's given name"
  # shellcheck disable=SC2016 # expanded by the inner shell
  out=$(bash -c '. "$1/bin/fm-dod-lib.sh"; fm_brief_worker_role /s legacy-task /r' _ "$ROOT")
  assert_not_contains "$out" "given name" "role: an unnamed task gets no name line"
  pass "role: a named homunculus's launch brief states its name and keeps the id as the key"
}

t_parent_channel_label() {
  local home=$TMP_ROOT/channel parent=$TMP_ROOT/channel-parent
  mkdir -p "$home/state" "$home/data" "$parent/state"
  printf 'mate\n' >"$home/.fm-apprentice-home"
  printf 'schema=fm-apprentice-parent.v1\nroute=local\nparent_home=%s\n' "$parent" >"$home/.fm-apprentice-parent"
  printf 'kind=ship\ngiven_name=Hemlock\n' >"$home/state/hemlock-arcane-voice.meta"
  printf 'kind=ship\n' >"$home/state/legacy-task.meta"
  # shellcheck disable=SC2016 # expanded by the inner shell
  bash -c '. "$1/bin/fm-parent-channel-lib.sh"
    fm_parent_channel_report "$2" "$2/state" "done [key=child-pr-a]: child $(fm_parent_channel_child_label "$2" "$2/state" hemlock-arcane-voice) PR ready: https://example.test/pull/1"
    fm_parent_channel_report "$2" "$2/state" "done [key=child-pr-b]: child $(fm_parent_channel_child_label "$2" "$2/state" legacy-task) PR ready: https://example.test/pull/2"' \
    _ "$ROOT" "$home" || fail "channel: report failed"
  assert_grep "child Hemlock (hemlock-arcane-voice) PR ready: https://example.test/pull/1" "$parent/state/mate.status" \
    "channel: a named child reads '<name> (<id>)'"
  assert_grep "child legacy-task PR ready: https://example.test/pull/2" "$parent/state/mate.status" \
    "channel: an unnamed child keeps its bare id"
  pass "parent channel: outcome lines name a child by its given name with the id still present"
}

t_spawn_refuses_bad_name_usage() {
  local home=$TMP_ROOT/spawn out
  mkdir -p "$home/state" "$home/data" "$home/config"
  out=$(FM_HOME=$home FM_SPAWN_NO_GUARD=1 "$ROOT/bin/fm-spawn.sh" demo-task "$TMP_ROOT" --scout --name '9 Lives' 2>&1) \
    && fail "spawn: an invalid --name was accepted"
  assert_contains "$out" "invalid --name" "spawn: an invalid --name is refused by name"
  out=$(FM_HOME=$home FM_SPAWN_NO_GUARD=1 "$ROOT/bin/fm-spawn.sh" demo-task --apprentice --name Merlin 2>&1) \
    && fail "spawn: --name was accepted on an apprentice"
  assert_contains "$out" "an apprentice's given name comes from its charter" "spawn: --name on an apprentice points at the charter"
  local record
  for record in "$home/state"/*; do
    [ ! -e "$record" ] || fail "spawn: a refused --name left task record $record behind"
  done
  pass "spawn: --name is validated and refused on apprentices before anything is recorded"
}

fm_test_run \
  t_check_accepts_and_refuses \
  t_default_from_task_id \
  t_charter_scaffold_and_registry_marker \
  t_icon_rules \
  t_brief_icon \
  t_icon_refusal_is_actionable \
  t_set_renames_without_reseed \
  t_set_icon_without_reseed \
  t_worker_role_states_name \
  t_parent_channel_label \
  t_spawn_refuses_bad_name_usage
