#!/usr/bin/env bash
# tests/fm-given-name.test.sh - given names for homunculi and apprentices
# (bin/fm-given-name-lib.sh, bin/fm-given-name.sh): name validation, the
# task-id default, the apprentice charter section and registry marker, renaming
# without re-seeding, the worker launch-brief identity line, the parent-channel
# label, and the spawn-side refusals. The OSC 7501 label surface is covered in
# tests/fm-osc7501.test.sh and the readers that must skip the named bridge
# record in tests/fm-backend-hc.test.sh.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TMP_ROOT=$(fm_test_tmproot fm-given-name)
mkdir -p "$TMP_ROOT"
TMP_ROOT=$(cd "$TMP_ROOT" && pwd -P)
cleanup() { rm -rf -- "$TMP_ROOT"; }
trap cleanup EXIT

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
    || fail "brief: unnamed charter scaffold failed"
  grep -qx '# Given name' "$home/data/plain/brief.md" && fail "brief: an unnamed charter grew a # Given name section"
  # shellcheck disable=SC2016 # expanded by the inner shell
  summary=$(bash -c '. "$1/bin/fm-apprentice-charter-lib.sh"; registry_summary_for_brief "$2"' _ "$ROOT" "$home/data/plain/brief.md")
  assert_equals "$summary" "Own the API." "registry: an unnamed charter keeps its plain summary"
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
  pass "charter: --name writes the identity section and the registry marker; invalid names refuse"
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
  t_set_renames_without_reseed \
  t_worker_role_states_name \
  t_parent_channel_label \
  t_spawn_refuses_bad_name_usage
