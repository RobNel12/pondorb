#!/usr/bin/env bash
# fm-given-name-lib.sh - the one owner of given names for homunculi and
# apprentices.
#
# A given name ("Merlin") is display and self-identity only. The technical id
# stays the key in every record, route, path, and command; nothing here is
# ever used to look a task or route up.
#
# Rules (fm_given_name_valid): 1-32 ASCII characters, starting with a letter,
# using only letters, digits, single spaces, hyphens, and apostrophes, with no
# leading, trailing, or doubled space. That keeps a name one line, safe inside
# a terminal title or label, a JSON string, and the apprentice registry line.
#
# Where a name is recorded:
#   - homunculus: `given_name=` in state/<id>.meta, written by bin/fm-spawn.sh
#     from its `--name` or, when absent, fm_given_name_default of the task id
#     (task `hemlock-arcane-voice` -> "Hemlock"). A task spawned before names
#     existed has none and is shown by its id.
#   - apprentice: a `# Given name` section in its charter (the parent's
#     data/<id>/brief.md, copied to the home's data/charter.md at seed, so the
#     apprentice reads its own name), mirrored as a leading `[name: <name>] `
#     marker on its data/apprentices.md route summary so the main pondorb sees
#     it in every registry read. bin/fm-apprentice-charter-lib.sh writes the
#     marker at seed; bin/fm-given-name.sh set changes both later. bin/fm-spawn.sh
#     also records it as `given_name=` in the apprentice's task meta. An
#     unnamed apprentice keeps working and is shown by its id.
#
# Consumers: bin/fm-spawn.sh (record, launch-brief identity, OSC 7501 label),
# bin/fm-osc7501.sh (fm_given_name_app), bin/fm-parent-channel-lib.sh
# (fm_given_name_label), bin/fm-tower-snapshot.sh, bin/fm-brief.sh, and
# bin/fm-apprentice-charter-lib.sh.
#
# Source only; no side effects on source and no other library dependency.

FM_GIVEN_NAME_MAX=32
FM_GIVEN_NAME_SECTION='# Given name'

# 0 when <id> is a path-safe task or apprentice id.
fm_given_name_valid_id() {  # <id>
  local LC_ALL=C
  case "${1-}" in '' | .* | *[!A-Za-z0-9._-]*) return 1 ;; esac
}

# 0 when <name> is a valid given name.
fm_given_name_valid() {  # <name>
  local name=${1-} LC_ALL=C
  [ "${#name}" -ge 1 ] && [ "${#name}" -le "$FM_GIVEN_NAME_MAX" ] || return 1
  case "$name" in
    [!A-Za-z]* | *[!A-Za-z0-9\'\ -]* | *' ' | *'  '*) return 1 ;;
  esac
  return 0
}

# The default given name for a task id: its first word (up to the first `-`,
# `_`, or `.`) with the first letter capitalized. Fails, printing nothing,
# when that word is not itself a valid name (for example it starts with a
# digit); the caller then records no name.
fm_given_name_default() {  # <task-id>
  local id=${1-} word first LC_ALL=C
  word=${id%%[-_.]*}
  first=$(printf '%s' "${word:0:1}" | tr '[:lower:]' '[:upper:]')
  word="$first${word:1}"
  fm_given_name_valid "$word" || return 1
  printf '%s\n' "$word"
}

# <name> in the OSC 7501 `app` alphabet (letters, digits, `_ . + -`, at most
# 32 bytes): spaces become hyphens and apostrophes are dropped. Fails for a
# name that is not valid.
fm_given_name_app() {  # <name>
  local name=${1-} app
  fm_given_name_valid "$name" || return 1
  app=${name// /-}
  app=${app//\'/}
  printf '%s\n' "${app:0:32}"
}

# The given name recorded in <charter>'s `# Given name` section: its first
# non-empty line, printed when valid. Fails when the section is absent, empty,
# or invalid.
fm_given_name_charter() {  # <charter>
  local name
  [ -f "$1" ] || return 1
  name=$(awk -v heading="$FM_GIVEN_NAME_SECTION" '
    $0 == heading { in_section = 1; next }
    in_section && /^# / { exit }
    in_section && $0 ~ /[^[:space:]]/ { sub(/^[[:space:]]+/, ""); sub(/[[:space:]]+$/, ""); print; exit }
  ' "$1" 2>/dev/null) || return 1
  fm_given_name_valid "$name" || return 1
  printf '%s\n' "$name"
}

# 0 when <charter> has a `# Given name` section at all, valid or not.
fm_given_name_charter_has_section() {  # <charter>
  [ -f "$1" ] && grep -qxF -- "$FM_GIVEN_NAME_SECTION" "$1" 2>/dev/null
}

# The complete `# Given name` charter section for apprentice <id>, without a
# trailing blank line.
fm_given_name_charter_section() {  # <id> <name>
  printf '%s\n%s\n\n' "$FM_GIVEN_NAME_SECTION" "$2"
  printf 'Introduce and sign yourself as %s, never as Pondorb.\n' "$2"
  # shellcheck disable=SC2016 # The backticks are literal Markdown.
  printf 'Your apprentice id `%s` stays the key in every record, route, and command.\n' "$1"
}

# Replace <charter>'s `# Given name` section with one naming <name>, or insert
# it before the charter's first `# ` heading. The file is replaced atomically.
fm_given_name_charter_write() {  # <charter> <id> <name>
  local charter=$1 id=$2 name=$3 section tmp
  fm_given_name_valid "$name" || return 1
  fm_given_name_valid_id "$id" || return 1
  [ -f "$charter" ] && [ ! -L "$charter" ] || return 1
  section=$(fm_given_name_charter_section "$id" "$name")
  tmp="$charter.given-name.$$"
  # cp -p first so the replacement keeps the charter's mode.
  cp -p -- "$charter" "$tmp" || { rm -f -- "$tmp"; return 1; }
  FM_GIVEN_NAME_NEW_SECTION=$section awk -v heading="$FM_GIVEN_NAME_SECTION" '
    BEGIN { section = ENVIRON["FM_GIVEN_NAME_NEW_SECTION"] }
    $0 == heading { print section; print ""; skipping = 1; done = 1; next }
    skipping && /^# / { skipping = 0 }
    skipping { next }
    !done && /^# / { print section; print ""; done = 1 }
    { print }
    END { if (!done) { print ""; print section } }
  ' "$charter" >"$tmp" || { rm -f -- "$tmp"; return 1; }
  mv -f -- "$tmp" "$charter"
}

# The given name on <id>'s data/apprentices.md route: the summary's leading
# `[name: <name>] ` marker, printed when valid.
fm_given_name_registry() {  # <registry> <id>
  local name
  [ -f "$1" ] || return 1
  name=$(awk -v id="$2" '
    index($0, "- " id " - [name: ") == 1 {
      rest = substr($0, length("- " id " - [name: ") + 1)
      end = index(rest, "] ")
      if (end > 0) print substr(rest, 1, end - 1)
      exit
    }
  ' "$1" 2>/dev/null) || return 1
  fm_given_name_valid "$name" || return 1
  printf '%s\n' "$name"
}

# <route-line> with its summary's name marker set to <name>, replacing an
# existing marker or inserting one after `- <id> - `.
fm_given_name_registry_line() {  # <route-line> <id> <name>
  local line=$1 prefix="- $2 - " rest
  case "$line" in "$prefix"*) ;; *) return 1 ;; esac
  rest=${line#"$prefix"}
  case "$rest" in
    '[name: '*'] '*) rest=${rest#*'] '} ;;
  esac
  printf '%s[name: %s] %s\n' "$prefix" "$3" "$rest"
}

# The recorded given name of task or apprentice <id>: the registry marker for
# an apprentice route, else `given_name=` in its task meta. Fails when none is
# recorded.
fm_given_name_of() {  # <state-dir> <data-dir> <id>
  local name
  if name=$(fm_given_name_registry "$2/apprentices.md" "$3"); then
    printf '%s\n' "$name"
    return 0
  fi
  [ -f "$1/$3.meta" ] || return 1
  name=$(grep '^given_name=' "$1/$3.meta" 2>/dev/null | tail -n 1 | cut -d= -f2-)
  fm_given_name_valid "$name" || return 1
  printf '%s\n' "$name"
}

# "<name> (<id>)" for wizard-facing text naming <id>, or the bare id when no
# name is recorded, so the id commands need is always present.
fm_given_name_label() {  # <state-dir> <data-dir> <id>
  local name
  if name=$(fm_given_name_of "$1" "$2" "$3") && [ "$name" != "$3" ]; then
    printf '%s (%s)\n' "$name" "$3"
  else
    printf '%s\n' "$3"
  fi
}
