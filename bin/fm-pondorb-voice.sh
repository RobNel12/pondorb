#!/usr/bin/env bash
# fm-pondorb-voice.sh - pondorb's runtime voice: persona intensity, themed
# outcome lines, the session-start orb banner, and the /scry spellbook headings.
#
# Usage:
#   fm-pondorb-voice.sh intensity
#   fm-pondorb-voice.sh status
#   fm-pondorb-voice.sh outcome <pr-ready|merged|blocked|failed|serious> <fact>
#   fm-pondorb-voice.sh closing
#   fm-pondorb-voice.sh banner
#   fm-pondorb-voice.sh scry-headings
#
# This is the runtime half of pondorb's flavor layer. bin/fm-pondorb-flavor.py
# retells upstream firstmate text in tower vocabulary; this file owns the voice
# that has no upstream counterpart, so an upstream sync never rewrites it.
# Flavor here is for wizard-facing chat and script output only, never for
# commits, PR or issue text, code, or briefs. Given names are not voice:
# bin/fm-given-name-lib.sh owns them.
#
# intensity      Print the home's persona intensity: subtle, standard, or
#                theatrical. It comes from config/persona-intensity (one word on
#                the first line, surrounding whitespace ignored); an absent,
#                empty, or unreadable file means standard, and an unrecognized
#                value also means standard. docs/configuration.md "Persona
#                intensity" owns the operator-facing description.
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
# closing        Print the one-line session-start closing: "The digest is read."
#                at subtle, "The orb is read; as you will." otherwise.
#                bin/fm-session-start.sh prints it to close a context re-emit.
# banner         Print the small orb banner that closes a full session start:
#                the closing line alone at subtle, a small orb beside it at
#                standard, plus one incantation line at theatrical.
#                bin/fm-session-start.sh prints it only after a session that
#                holds the tower lock completes a full digest.
# scry-headings  Print the four /scry digest section headings, one per line, in
#                the order the scry skill's chat-response contract fixes, styled
#                as spellbook headings for this intensity (plain at subtle).
#
# Exit codes: 0 success; 2 usage error or refused fact.
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
CONFIG="${FM_CONFIG_OVERRIDE:-$FM_HOME/config}"
INTENSITY_FILE="$CONFIG/persona-intensity"

print_help() {
  sed -n '2,/^set -eu/{/^set -eu/d;s/^# \{0,1\}//;p;}' "$0"
}

usage() {
  print_help >&2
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
        https://*[[:space:]]*|https://) echo "fm-pondorb-voice: pr-ready needs the full https:// PR URL as its fact" >&2; exit 2 ;;
        https://*) ;;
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

closing_line() {
  if [ "$LEVEL" = subtle ]; then
    printf '%s\n' 'The digest is read.'
  else
    printf '%s\n' 'The orb is read; as you will.'
  fi
}

cmd_banner() {
  read_intensity
  [ "$LEVEL" != subtle ] || { closing_line; return 0; }
  cat <<'EOF'
   .-"""-.
  /  * .  \
  \ .   * /   The orb is read; as you will.
   '-...-'
   /_____\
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

cmd_status() {
  read_intensity
  if [ -z "$RAW_INTENSITY" ]; then
    printf 'persona-intensity: %s (default)\n' "$LEVEL"
  elif [ "$RAW_INTENSITY" = "$LEVEL" ]; then
    printf 'persona-intensity: %s (config/persona-intensity)\n' "$LEVEL"
  else
    printf 'persona-intensity: %s (unrecognized value "%s" in config/persona-intensity)\n' "$LEVEL" "$RAW_INTENSITY"
  fi
}

[ "$#" -ge 1 ] || usage
cmd=$1
shift
case "$cmd" in
  intensity) [ "$#" -eq 0 ] || usage; read_intensity; printf '%s\n' "$LEVEL" ;;
  status) [ "$#" -eq 0 ] || usage; cmd_status ;;
  outcome) cmd_outcome "$@" ;;
  closing) [ "$#" -eq 0 ] || usage; read_intensity; closing_line ;;
  banner) [ "$#" -eq 0 ] || usage; cmd_banner ;;
  scry-headings) [ "$#" -eq 0 ] || usage; cmd_scry_headings ;;
  -h|--help) print_help ;;
  *) usage ;;
esac
