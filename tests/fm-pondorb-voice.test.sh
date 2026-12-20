#!/usr/bin/env bash
# tests/fm-pondorb-voice.test.sh - pondorb's runtime voice
# (bin/fm-pondorb-voice.sh): persona intensity resolution, themed outcome lines
# that always carry their plain fact and stay plain for bad news, the
# session-start closing and orb banner, and the /scry spellbook headings; plus
# the flavor layer (bin/fm-pondorb-flavor.py) keeping config/persona-intensity
# in an upstream snapshot's inherited-config list. The session-start, scry
# board, and scry snapshot surfaces are covered in their own test files.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TMP_ROOT=$(fm_test_tmproot fm-pondorb-voice)
[ -n "$TMP_ROOT" ] && [ -d "$TMP_ROOT" ] || fail "no disposable test root"
VOICE=$ROOT/bin/fm-pondorb-voice.sh

# voice <config-dir> <args...>
voice() {
  local config=$1
  shift
  FM_HOME="$TMP_ROOT/unused-home" FM_CONFIG_OVERRIDE="$config" bash "$VOICE" "$@"
}

# config_with <name> <persona-intensity file bytes, or - for absent>
config_with() {
  local dir="$TMP_ROOT/config-$1"
  mkdir -p "$dir"
  [ "$2" = - ] || printf '%s' "$2" > "$dir/persona-intensity"
  printf '%s\n' "$dir"
}

lines() {  # <text>
  printf '%s\n' "$1" | wc -l | tr -d ' '
}

t_intensity_resolution() {
  local absent empty spaced theatrical bogus
  absent=$(config_with absent -)
  empty=$(config_with empty '')
  spaced=$(config_with spaced $'  subtle \t\nsecond line ignored\n')
  theatrical=$(config_with theatrical $'theatrical\n')
  bogus=$(config_with bogus $'Loud\n')

  [ "$(voice "$absent" intensity)" = standard ] || fail "an absent file must mean standard"
  [ "$(voice "$empty" intensity)" = standard ] || fail "an empty file must mean standard"
  [ "$(voice "$spaced" intensity)" = subtle ] || fail "surrounding whitespace must be ignored"
  [ "$(voice "$theatrical" intensity)" = theatrical ] || fail "theatrical was not read"
  [ "$(voice "$bogus" intensity)" = standard ] || fail "an unrecognized value must mean standard"

  [ "$(voice "$absent" status)" = 'persona-intensity: standard (default)' ] \
    || fail "status did not report the default: $(voice "$absent" status)"
  [ "$(voice "$theatrical" status)" = 'persona-intensity: theatrical (config/persona-intensity)' ] \
    || fail "status did not report the configured level"
  [ "$(voice "$bogus" status)" = 'persona-intensity: standard (unrecognized value "Loud" in config/persona-intensity)' ] \
    || fail "status did not name the unrecognized value: $(voice "$bogus" status)"
  pass "intensity resolves subtle/standard/theatrical and defaults absent, empty, and unknown values to standard"
}

t_outcome_lines_carry_the_plain_fact() {
  local subtle standard theatrical cfg url=https://github.com/RobNel12/pondorb/pull/14 out
  subtle=$(config_with o-subtle subtle)
  standard=$(config_with o-standard -)
  theatrical=$(config_with o-theatrical theatrical)

  [ "$(voice "$subtle" outcome pr-ready "$url")" = "PR ready for your review: $url" ] || fail "subtle pr-ready is not plain"
  [ "$(voice "$standard" outcome pr-ready "$url")" = "The scroll awaits your seal: $url" ] || fail "standard pr-ready theme missing"
  [ "$(voice "$theatrical" outcome pr-ready "$url")" = "Hark - the scroll awaits your seal: $url" ] || fail "theatrical pr-ready theme missing"

  [ "$(voice "$subtle" outcome merged 'the retry fix')" = "Merged: the retry fix" ] || fail "subtle merged is not plain"
  [ "$(voice "$standard" outcome merged 'the retry fix')" = "So it is woven: the retry fix" ] || fail "standard merged theme missing"
  out=$(voice "$theatrical" outcome merged 'the retry fix')
  case "$out" in "So it is woven"*": the retry fix") ;; *) fail "theatrical merged lost its theme or fact: $out" ;; esac

  [ "$(voice "$subtle" outcome blocked 'CI needs a GitHub token')" = "Blocked: CI needs a GitHub token" ] || fail "subtle blocked is not plain"
  [ "$(voice "$standard" outcome blocked 'CI needs a GitHub token')" = "A ward bars the way: CI needs a GitHub token" ] \
    || fail "standard blocked theme missing"
  out=$(voice "$theatrical" outcome blocked 'CI needs a GitHub token')
  case "$out" in *"a ward bars the way: CI needs a GitHub token") ;; *) fail "theatrical blocked lost its theme or reason: $out" ;; esac

  # Bad news and serious findings are plain at every intensity.
  for cfg in "$subtle" "$standard" "$theatrical"; do
    [ "$(voice "$cfg" outcome failed 'the migration test fails')" = "Failed: the migration test fails" ] \
      || fail "a failure gained flavor at $(voice "$cfg" intensity)"
    [ "$(voice "$cfg" outcome serious 'the token is logged in plain text')" = "Serious finding: the token is logged in plain text" ] \
      || fail "a serious finding gained flavor at $(voice "$cfg" intensity)"
  done
  pass "outcome lines scale with intensity, always end with the plain fact, and stay plain for bad news"
}

t_outcome_refuses_a_line_without_its_fact() {
  local cfg status out args
  cfg=$(config_with refuse theatrical)
  for args in "pr-ready|" "pr-ready|   " "pr-ready|#14" "pr-ready|github.com/RobNel12/pondorb/pull/14" \
    "pr-ready|https://" "pr-ready|https://example.com/pull/1 extra" "merged|" "blocked| " "failed|"; do
    status=0
    out=$(voice "$cfg" outcome "${args%%|*}" "${args#*|}" 2>&1) || status=$?
    expect_code 2 "$status" "outcome ${args%%|*} '${args#*|}' must refuse"
    assert_not_contains "$out" "scroll" "a refused outcome still printed a themed line"
  done
  status=0
  voice "$cfg" outcome conjured 'x' >/dev/null 2>&1 || status=$?
  expect_code 2 "$status" "an unknown outcome kind must refuse"
  pass "outcome refuses a missing fact, a pr-ready fact that is not a full https URL, and unknown kinds"
}

t_closing_and_banner_scale_with_intensity() {
  local subtle standard theatrical out std_banner
  subtle=$(config_with b-subtle subtle)
  standard=$(config_with b-standard -)
  theatrical=$(config_with b-theatrical theatrical)

  [ "$(voice "$subtle" closing)" = "The digest is read." ] || fail "subtle closing is not plain"
  [ "$(voice "$standard" closing)" = "The orb is read; as you will." ] || fail "standard closing changed"
  [ "$(voice "$theatrical" closing)" = "The orb is read; as you will." ] || fail "theatrical closing changed"

  [ "$(voice "$subtle" banner)" = "The digest is read." ] || fail "subtle banner must be the plain closing alone"
  std_banner=$(voice "$standard" banner)
  assert_contains "$std_banner" "The orb is read; as you will." "standard banner lost the closing"
  [ "$(lines "$std_banner")" -ge 3 ] || fail "standard banner has no orb: $std_banner"
  [ "$(lines "$std_banner")" -le 6 ] || fail "standard banner is not small: $std_banner"
  out=$(voice "$theatrical" banner)
  [ "$(lines "$out")" -eq "$(( $(lines "$std_banner") + 1 ))" ] \
    || fail "theatrical banner must add exactly one line to the standard orb: $out"
  case "$out" in "$std_banner"$'\n'*) ;; *) fail "theatrical banner must keep the standard orb: $out" ;; esac
  pass "the session-start closing and orb banner scale from plain to a small orb plus one incantation"
}

t_scry_headings_keep_contract_order() {
  local level cfg out plain
  for level in subtle standard theatrical; do
    cfg=$(config_with "h-$level" "$level")
    out=$(voice "$cfg" scry-headings)
    [ "$(lines "$out")" -eq 4 ] || fail "$level headings are not exactly four: $out"
    printf '%s\n' "$out" | awk '
      NR == 1 && /Wizard.s Call$/ { n++ }
      NR == 2 && /Recently Landed$/ { n++ }
      NR == 3 && /Afoot$/ { n++ }
      NR == 4 && /Foreseen Next$/ { n++ }
      END { exit n == 4 ? 0 : 1 }
    ' || fail "$level headings are not the four sections in contract order: $out"
  done
  plain=$(voice "$(config_with h-plain subtle)" scry-headings)
  [ "$plain" = "$(printf '%s\n' "Wizard's Call" "Recently Landed" "Afoot" "Foreseen Next")" ] \
    || fail "subtle headings are not the plain section names: $plain"
  [ "$(voice "$(config_with h-std2 standard)" scry-headings)" != "$plain" ] || fail "standard headings carry no spellbook styling"
  pass "scry headings keep the four contract sections in order at every intensity and are plain at subtle"
}

t_flavor_keeps_persona_intensity_inherited() {
  local tree="$TMP_ROOT/upstream-tree" once twice
  if ! command -v python3 >/dev/null 2>&1; then
    pass "flavor hook skipped: python3 not found"
    return 0
  fi
  mkdir -p "$tree/bin"
  git init -q "$tree"
  # An upstream-shaped list, including an item upstream may add after ours.
  # shellcheck disable=SC2016
  printf '%s\n' 'FM_INHERITABLE_CONFIG="${FM_INHERITABLE_CONFIG:-coven-harness keep-ai-trailers firstmate-role new-upstream-item}"' \
    > "$tree/bin/fm-config-inherit-lib.sh"
  git -C "$tree" add -A
  python3 "$ROOT/bin/fm-pondorb-flavor.py" "$tree" >/dev/null || fail "the flavor layer failed on an upstream-shaped tree"
  once=$(cat "$tree/bin/fm-config-inherit-lib.sh")
  # shellcheck disable=SC2016
  [ "$once" = 'FM_INHERITABLE_CONFIG="${FM_INHERITABLE_CONFIG:-coven-harness keep-ai-trailers pondorb-role new-upstream-item persona-intensity}"' ] \
    || fail "the flavored snapshot does not inherit persona-intensity: $once"
  python3 "$ROOT/bin/fm-pondorb-flavor.py" "$tree" >/dev/null || fail "a second flavor run failed"
  twice=$(cat "$tree/bin/fm-config-inherit-lib.sh")
  [ "$twice" = "$once" ] || fail "a second flavor run changed the list again: $twice"
  pass "the flavor layer adds persona-intensity to an upstream inherited-config list exactly once"
}

t_inherited_set_declares_persona_intensity() {
  local items
  # shellcheck disable=SC2016
  items=$(env -u FM_INHERITABLE_CONFIG bash -c '. "$1/bin/fm-config-inherit-lib.sh" && fm_config_inherit_items' _ "$ROOT") \
    || fail "fm_config_inherit_items failed"
  printf '%s\n' "$items" | grep -qx 'config/persona-intensity' \
    || fail "config/persona-intensity is not in the inherited set: $items"
  pass "config/persona-intensity is part of the primary-authoritative inherited set"
}

fm_test_run \
  t_intensity_resolution \
  t_outcome_lines_carry_the_plain_fact \
  t_outcome_refuses_a_line_without_its_fact \
  t_closing_and_banner_scale_with_intensity \
  t_scry_headings_keep_contract_order \
  t_flavor_keeps_persona_intensity_inherited \
  t_inherited_set_declares_persona_intensity
