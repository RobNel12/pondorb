#!/usr/bin/env bash
# fm-pondorb-voice.sh - pondorb's runtime voice: persona intensity, themed
# outcome lines, the session-start orb banner, /scry spellbook headings, and
# apprentice display names.
#
# Usage:
#   fm-pondorb-voice.sh intensity
#   fm-pondorb-voice.sh status
#   fm-pondorb-voice.sh outcome <pr-ready|merged|blocked|failed|serious> <fact>
#   fm-pondorb-voice.sh banner
#   fm-pondorb-voice.sh scry-headings
#   fm-pondorb-voice.sh name <apprentice-id>
#   fm-pondorb-voice.sh names
#   fm-pondorb-voice.sh check-name <display-name>
#
# This is the runtime half of pondorb's flavor layer. bin/fm-pondorb-flavor.py
# retells upstream firstmate text in tower vocabulary; this file owns the voice
# that has no upstream counterpart, so an upstream sync never rewrites it.
# Flavor here is for wizard-facing chat and script output only, never for
# commits, PR or issue text, code, or briefs.
#
# intensity      Print the home's persona intensity: subtle, standard, or
#                theatrical. It comes from config/persona-intensity (one word on
#                the first line, surrounding whitespace ignored); an absent,
#                empty, or unreadable file means standard, and an unrecognized
#                value also means standard. docs/configuration.md "Persona
#                intensity" owns the operator-facing schema.
# status         Print one line for the session-start digest:
#                "persona-intensity: <level> (<source>)", where source is
#                default, config/persona-intensity, or the unrecognized value.
# outcome        Print one wizard-facing outcome line that ALWAYS carries the
#                plain fact. pr-ready needs the full https:// PR URL as the fact;
#                every other kind needs a non-empty fact (the merged work, the
#                actual blocker reason, the failure, the finding). subtle prints
#                the plain line, standard adds the theme, theatrical adds a
#                little more. failed and serious are bad news: they print the
#                plain line at every intensity. Exit 2 refuses a missing fact or
#                a pr-ready fact that is not a full https:// URL.
# banner         Print the small session-start orb banner: nothing at subtle,
#                a four-line orb at standard, plus one incantation line at
#                theatrical. bin/fm-session-start.sh prints it only after a
#                session that holds the tower lock completes its digest.
# scry-headings  Print the four /scry chat-digest section headings, in the
#                order the scry skill's chat-response contract fixes, styled as
#                spellbook headings for this intensity (plain at subtle).
# name           Print the apprentice's display name from its
#                data/apprentices.md route, or the id itself when the route has
#                no valid display name. The id stays the key everywhere else.
# names          Print "<id><TAB><display name>" for every route with a valid
#                display name.
# check-name     Exit 0 when <display-name> is a valid display name: 1-32
#                characters, starting with a letter, using only letters,
#                digits, spaces, hyphens, and apostrophes, with no trailing
#                space. Exit 1 with a reason otherwise.
#
# A display name is an optional leading "[name: <display name>] " marker on
# the route's summary, written by bin/fm-apprentice-charter-lib.sh from
# FM_APPRENTICE_NAME or a charter "# Display name" section at seed time:
#   - <id> - [name: Ember] <summary> (home: ...; scope: ...; ...)
# The marker sits inside the free summary text, so every registry parser keeps
# reading the route exactly as before.
#
# Exit codes: 0 success; 1 check-name refused; 2 usage error or refused fact.
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
CONFIG="${FM_CONFIG_OVERRIDE:-$FM_HOME/config}"
DATA="${FM_DATA_OVERRIDE:-$FM_HOME/data}"
INTENSITY_FILE="$CONFIG/persona-intensity"
REG="$DATA/apprentices.md"

usage() {
  sed -n '2,/^set -eu/{/^set -eu/d;s/^# \{0,1\}//;p;}' "$0" >&2
  exit 2
}

# Sets RAW_INTENSITY to the file's trimmed first line (empty when absent or
# unreadable) and LEVEL to the effective intensity.
read_intensity() {
  RAW_INTENSITY=
  if [ -f "$INTENSITY_FILE" ] && [ -r "$INTENSITY_FILE" ]; then
    RAW_INTENSITY=$(awk 'NR == 1 { gsub(/^[[:space:]]+|[[:space:]]+$/, ""); print; exit }' "$INTENSITY_FILE" 2>/dev/null || true)
  fi
  case "$RAW_INTENSITY" in
    subtle|standard|theatrical) LEVEL=$RAW_INTENSITY ;;
    *) LEVEL=standard ;;
  esac
}

require_fact() {  # <kind> <fact>
  case "$2" in
    *[![:space:]]*) ;;
    *) echo "fm-pondorb-voice: $1 needs its plain fact; refusing a themed line without one" >&2; exit 2 ;;
  esac
}

cmd_outcome() {
  [ "$#" -eq 2 ] || usage
  local kind=$1 fact=$2 line
  require_fact "$kind" "$fact"
  read_intensity
  case "$kind" in
    pr-ready)
      case "$fact" in
        https://?*) ;;
        *) echo "fm-pondorb-voice: pr-ready needs the full https:// PR URL as its fact" >&2; exit 2 ;;
      esac
      case "$LEVEL" in
        subtle) line="PR ready for your review: $fact" ;;
        standard) line="The scroll awaits your seal: $fact" ;;
        theatrical) line="Hark - the scroll awaits your seal: $fact" ;;
      esac
      ;;
    merged)
      case "$LEVEL" in
        subtle) line="Merged: $fact" ;;
        standard) line="So it is woven: $fact" ;;
        theatrical) line="So it is woven, the spell made fast: $fact" ;;
      esac
      ;;
    blocked)
      case "$LEVEL" in
        subtle) line="Blocked: $fact" ;;
        standard) line="A ward bars the way: $fact" ;;
        theatrical) line="Hark - a ward bars the way: $fact" ;;
      esac
      ;;
    # Bad news and serious findings carry no flavor at any intensity.
    failed) line="Failed: $fact" ;;
    serious) line="Serious finding: $fact" ;;
    *) usage ;;
  esac
  printf '%s\n' "$line"
}

cmd_banner() {
  read_intensity
  [ "$LEVEL" != subtle ] || return 0
  cat <<'EOF'
   .-~~-.
  ( *  . )   pondorb
   `-..-'    the orb is clear
   /____\
EOF
  [ "$LEVEL" != theatrical ] || printf '%s\n' '  ~ by candle and crystal, the tower wakes ~'
}

cmd_scry_headings() {
  read_intensity
  case "$LEVEL" in
    subtle)
      printf '%s\n' "Wizard's Call" "Recently Landed" "Afoot" "Foreseen Next" ;;
    standard)
      printf '%s\n' "📜 Wizard's Call" "✦ Recently Landed" "🔮 Afoot" "☾ Foreseen Next" ;;
    theatrical)
      printf '%s\n' "📜 Folio I · Wizard's Call" "✦ Folio II · Recently Landed" \
        "🔮 Folio III · Afoot" "☾ Folio IV · Foreseen Next" ;;
  esac
}

valid_name() {  # <name>
  printf '%s' "$1" | LC_ALL=C grep -Eqx "[A-Za-z][A-Za-z0-9' -]{0,31}" || return 1
  case "$1" in *' ') return 1 ;; esac
}

# Print "<id><TAB><raw marker name>" for each route line carrying a marker.
registry_markers() {
  [ -f "$REG" ] || return 0
  LC_ALL=C sed -n 's/^- \([A-Za-z0-9._-]\{1,\}\) - \[name: \([^]]*\)\] .*/\1	\2/p' "$REG" 2>/dev/null || true
}

cmd_name() {
  [ "$#" -eq 1 ] || usage
  local id=$1 rid rname
  while IFS='	' read -r rid rname; do
    if [ "$rid" = "$id" ] && valid_name "$rname"; then
      printf '%s\n' "$rname"
      return 0
    fi
  done <<EOF
$(registry_markers)
EOF
  printf '%s\n' "$id"
}

cmd_names() {
  local rid rname
  while IFS='	' read -r rid rname; do
    [ -n "$rid" ] && valid_name "$rname" || continue
    printf '%s\t%s\n' "$rid" "$rname"
  done <<EOF
$(registry_markers)
EOF
}

[ "$#" -ge 1 ] || usage
cmd=$1
shift
case "$cmd" in
  intensity) [ "$#" -eq 0 ] || usage; read_intensity; printf '%s\n' "$LEVEL" ;;
  status)
    [ "$#" -eq 0 ] || usage
    read_intensity
    if [ -z "$RAW_INTENSITY" ]; then
      printf 'persona-intensity: %s (default)\n' "$LEVEL"
    elif [ "$RAW_INTENSITY" = "$LEVEL" ]; then
      printf 'persona-intensity: %s (config/persona-intensity)\n' "$LEVEL"
    else
      printf 'persona-intensity: %s (unrecognized value "%s" in config/persona-intensity)\n' "$LEVEL" "$RAW_INTENSITY"
    fi
    ;;
  outcome) cmd_outcome "$@" ;;
  banner) [ "$#" -eq 0 ] || usage; cmd_banner ;;
  scry-headings) [ "$#" -eq 0 ] || usage; cmd_scry_headings ;;
  name) cmd_name "$@" ;;
  names) [ "$#" -eq 0 ] || usage; cmd_names ;;
  check-name)
    [ "$#" -eq 1 ] || usage
    valid_name "$1" || {
      echo "fm-pondorb-voice: invalid display name '$1': use 1-32 letters, digits, spaces, hyphens, or apostrophes, starting with a letter" >&2
      exit 1
    }
    ;;
  -h|--help) sed -n '2,/^set -eu/{/^set -eu/d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  *) usage ;;
esac
