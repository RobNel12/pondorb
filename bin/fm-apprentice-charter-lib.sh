#!/usr/bin/env bash
# Shared extraction of apprentice registry summary and scope from a charter.
# Source only. FM_APPRENTICE_CHARTER and FM_APPRENTICE_SCOPE remain explicit
# caller overrides; otherwise the named sections in the filled brief are used.
# Summary and scope keep their semicolons and parentheses: the registry parser
# (bin/fm-apprentice-registry-lib.sh) anchors on the generated suffix markers,
# so only line breaks and whitespace runs are collapsed onto the one route line.
# An optional display name (FM_APPRENTICE_NAME, else a "# Display name"
# section) leads the summary as a "[name: <display name>] " marker;
# bin/fm-pondorb-voice.sh owns its validation and reading.

normalize_registry_text() {
  awk '
    {
      gsub(/[[:space:]]+/, " ")
      sub(/^ /, "")
      sub(/ $/, "")
      if ($0 != "") out = out (out == "" ? "" : " ") $0
    }
    END { print out }
  '
}

brief_section_text() {
  local brief=$1 heading=$2
  awk -v heading="# $heading" '
    $0 == heading { in_section=1; next }
    in_section && /^# / { exit }
    in_section { print }
  ' "$brief"
}

registry_summary_for_brief() {
  local brief=$1 name summary
  if [ -n "${FM_APPRENTICE_NAME:-}" ]; then
    name=$(printf '%s\n' "$FM_APPRENTICE_NAME" | normalize_registry_text)
  elif [ -f "$brief" ]; then
    name=$(brief_section_text "$brief" "Display name" | normalize_registry_text)
  else
    name=
  fi
  if [ -n "$name" ]; then
    "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/fm-pondorb-voice.sh" check-name "$name" || return 1
  fi
  if [ -n "${FM_APPRENTICE_CHARTER:-}" ]; then
    summary=$(printf '%s\n' "$FM_APPRENTICE_CHARTER" | normalize_registry_text)
  else
    summary=$(brief_section_text "$brief" "Charter" | normalize_registry_text)
  fi
  # A name with no summary stays empty, so the callers' empty-charter refusal holds.
  if [ -n "$name" ] && [ -n "$summary" ]; then
    printf '[name: %s] %s\n' "$name" "$summary"
  else
    printf '%s\n' "$summary"
  fi
}

registry_scope_for_brief() {
  local brief=$1
  if [ -n "${FM_APPRENTICE_SCOPE:-}" ]; then
    printf '%s\n' "$FM_APPRENTICE_SCOPE" | normalize_registry_text
  else
    brief_section_text "$brief" "Routing scope" | normalize_registry_text
  fi
}
