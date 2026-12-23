#!/usr/bin/env bash
# Shared extraction of apprentice registry summary and scope from a charter.
# Source only. FM_APPRENTICE_CHARTER and FM_APPRENTICE_SCOPE remain explicit
# caller overrides; otherwise the named sections in the filled brief are used.
# Summary and scope keep their semicolons and parentheses: the registry parser
# (bin/fm-apprentice-registry-lib.sh) anchors on the generated suffix markers,
# so only line breaks and whitespace runs are collapsed onto the one route line.
# A charter whose `# Given name` section names the apprentice leads the summary
# with a `[name: <name>] ` marker, followed by an `[icon: <icon>] ` marker when
# the section records an icon; bin/fm-given-name-lib.sh owns the name and icon
# rules and the markers, and an invalid name or icon refuses the summary
# (return 1).

_FM_APPRENTICE_CHARTER_LIB_DIR="$(d=${BASH_SOURCE[0]%/*}; [ "$d" != "${BASH_SOURCE[0]}" ] || d=.; cd "${d:-/}" && pwd)"
# shellcheck source=bin/fm-given-name-lib.sh
. "$_FM_APPRENTICE_CHARTER_LIB_DIR/fm-given-name-lib.sh"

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
  local brief=$1 name='' icon='' marker summary
  if fm_given_name_charter_has_section "$brief"; then
    name=$(fm_given_name_charter "$brief") || {
      echo "error: apprentice charter $brief has an invalid # Given name; use 1-32 letters, digits, single spaces, hyphens, or apostrophes, starting with a letter" >&2
      return 1
    }
    icon=$(fm_given_name_charter_icon "$brief") || {
      [ "$?" -eq 1 ] || {
        echo "error: apprentice charter $brief has an invalid icon in its # Given name section; use one emoji such as $FM_GIVEN_ICON_DEFAULT (bin/fm-given-name.sh check-icon)" >&2
        return 1
      }
      icon=
    }
  fi
  if [ -n "${FM_APPRENTICE_CHARTER:-}" ]; then
    summary=$(printf '%s\n' "$FM_APPRENTICE_CHARTER" | normalize_registry_text)
  else
    summary=$(brief_section_text "$brief" "Charter" | normalize_registry_text)
  fi
  # A name with no summary stays empty, so the callers' empty-charter refusal holds.
  if [ -n "$name" ] && [ -n "$summary" ]; then
    marker="[name: $name] "
    [ -z "$icon" ] || marker="${marker}[icon: $icon] "
    printf '%s%s\n' "$marker" "$summary"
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
