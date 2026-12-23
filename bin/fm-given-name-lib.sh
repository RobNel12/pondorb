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
# Icons (fm_given_name_icon_valid): an apprentice also has an icon, one emoji
# shown before its name in its terminal tab ("🧙 Circe"). FM_GIVEN_ICON_DEFAULT
# (🧙, U+1F9D9 mage) applies whenever none is recorded. A valid icon is 1-4
# elements joined by U+200D (zero-width joiner), at most 10 code points and
# FM_GIVEN_ICON_MAX_BYTES bytes of well-formed UTF-8. Each element is one emoji
# of the Unicode 15 emoji data, optionally followed by U+FE0F or, on an emoji
# that takes one (Emoji_Modifier_Base), a skin tone (U+1F3FB-U+1F3FF). An emoji
# from U+1F000-U+1FAFF that is drawn as text by default (🛡), and any symbol from
# U+2600-U+27BF or U+2B00-U+2BFF, is refused without that follower, because many
# of them are one column wide bare; the symbol blocks are refused whole, so the
# always-wide ✨ is too. FM_GIVEN_ICON_RULE is the wording every refusal shows.
# Every element is therefore a two-column emoji, and
# the icon holds no ASCII byte, control, C1, bidi, or separator character, which
# keeps it one line and safe in a terminal title, a shell command line, and a
# JSON string. The icon is recorded only in the charter, as an `Icon: <icon>`
# line under the name line. An apprentice's terminal tab title is
# fm_given_name_tab_title: "<icon> <name>", or "<icon> <id>" when it has no
# name. Homunculi have no icon.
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
#     it in every registry read. bin/fm-brief.sh --apprentice writes the
#     section, defaulting the name from the apprentice id like a homunculus's
#     and refusing an id that gives none; bin/fm-apprentice-charter-lib.sh
#     writes the marker at seed; bin/fm-given-name.sh set changes the name and
#     set-icon the icon later. bin/fm-spawn.sh also records the name as
#     `given_name=` in the apprentice's task meta and passes the tab title to a
#     harness with a verified mechanism on every launch. For an apprentice
#     seeded before names were required, the launch uses fm_given_name_default
#     of its id without writing it to the charter or registry, or the bare id
#     when that gives no name.
#
# Consumers: bin/fm-spawn.sh (record, launch-brief identity, OSC 7501 label),
# bin/fm-osc7501.sh (fm_given_name_app), bin/fm-parent-channel-lib.sh
# (fm_given_name_label), bin/fm-tower-snapshot.sh, bin/fm-brief.sh,
# bin/fm-apprentice-charter-lib.sh, and bin/fm-composer-lib.sh
# (fm_given_name_icon_valid, to size a titled composer rule).
#
# Source only; no side effects on source and no other library dependency.

FM_GIVEN_NAME_MAX=32
FM_GIVEN_NAME_SECTION='# Given name'
FM_GIVEN_ICON_DEFAULT='🧙'
# shellcheck disable=SC2034 # Read by the scripts that refuse an icon after sourcing.
FM_GIVEN_ICON_RULE='the icon must be one emoji that is always drawn two columns wide, such as 🧙, 🧙‍♀️, or 🔮; some symbols, such as ✨, ⭐, and ⚡, are refused as typed'
FM_GIVEN_ICON_MAX_BYTES=32
FM_GIVEN_ICON_LINE_PREFIX='Icon: '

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

# 0 when <icon> is a valid icon (rules in the header). The UTF-8 is decoded
# from its bytes, so the verdict is the same in every locale.
fm_given_name_icon_valid() {  # <icon>
  local icon=${1-} LC_ALL=C
  [ "${#icon}" -ge 1 ] && [ "${#icon}" -le "$FM_GIVEN_ICON_MAX_BYTES" ] || return 1
  printf '%s' "$icon" | od -An -v -tu1 | awk '
    function in_ranges(cp, list,    r, count, k, ends) {
      count = split(list, r, " ")
      for (k = 1; k <= count; k++) {
        if (split(r[k], ends, "-") == 1) ends[2] = ends[1]
        if (cp >= ends[1] + 0 && cp <= ends[2] + 0) return 1
      }
      return 0
    }
    BEGIN {
      # U+1F000-U+1FAFF Emoji_Presentation, less regional indicators and skin tones.
      wide = "126980 127183 127374 127377-127386 127489 127514 127535 127538-127542 127544-127546 127568-127569 \
127744-127776 127789-127797 127799-127868 127870-127891 127904-127946 127951-127955 127968-127984 \
127988 127992-127994 128000-128062 128064 128066-128252 128255-128317 128331-128334 128336-128359 \
128378 128405-128406 128420 128507-128591 128640-128709 128716 128720-128722 128725-128727 \
128732-128735 128747-128748 128756-128764 128992-129003 129008 129292-129338 129340-129349 \
129351-129535 129648-129660 129664-129672 129680-129725 129727-129733 129742-129755 129760-129768 \
129776-129784"
      # The other Emoji there, and every Emoji in the two symbol blocks.
      text = "9728-9732 9742 9745 9748-9749 9752 9757 9760 9762-9763 9766 9770 9774-9775 9784-9786 9792 9794 \
9800-9811 9823-9824 9827 9829-9830 9832 9851 9854-9855 9874-9879 9881 9883-9884 9888-9889 9895 \
9898-9899 9904-9905 9917-9918 9924-9925 9928 9934-9935 9937 9939-9940 9961-9962 9968-9973 9975-9978 \
9981 9986 9989 9992-9997 9999 10002 10004 10006 10013 10017 10024 10035-10036 10052 10055 10060 \
10062 10067-10069 10071 10083-10084 10133-10135 10145 10160 10175 11013-11015 11035-11036 11088 \
11093 127344-127345 127358-127359 127490 127543 127777 127780-127788 127798 127869 127894-127895 \
127897-127899 127902-127903 127947-127950 127956-127967 127987 127989 127991 128063 128065 128253 \
128329-128330 128367-128368 128371-128377 128391 128394-128397 128400 128421 128424 128433-128434 \
128444 128450-128452 128465-128467 128476-128478 128481 128483 128488 128495 128499 128506 128715 \
128717-128719 128736-128741 128745 128752 128755"
      # Emoji_Modifier_Base.
      skinnable = "9757 9977 9994-9997 127877 127938-127940 127943 127946-127948 128066-128067 128070-128080 \
128102-128120 128124 128129-128131 128133-128135 128143 128145 128170 128372-128373 128378 128400 \
128405-128406 128581-128583 128587-128591 128675 128692-128694 128704 128716 129292 129295 \
129304-129311 129318 129328-129337 129340-129342 129399 129461-129462 129464-129465 129467 \
129485-129487 129489-129501 129731-129733 129776-129784"
    }
    { for (f = 1; f <= NF; f++) b[n++] = $f + 0 }
    END {
      # state 0: expect an element; 1: an emoji that still needs U+FE0F or a
      # skin tone; 2: a complete element that may take one; 3: one that did.
      state = 0; elems = 0; cps = 0; i = 0
      while (i < n) {
        c = b[i]
        if (c >= 194 && c <= 223) { len = 2; cp = c - 192 }
        else if (c >= 224 && c <= 239) { len = 3; cp = c - 224 }
        else if (c >= 240 && c <= 244) { len = 4; cp = c - 240 }
        else exit 1
        if (i + len > n) exit 1
        for (k = 1; k < len; k++) {
          d = b[i + k]
          if (d < 128 || d > 191) exit 1
          cp = cp * 64 + (d - 128)
        }
        if (len == 3 && cp < 2048) exit 1
        if (len == 4 && (cp < 65536 || cp > 1114111)) exit 1
        if (cp >= 55296 && cp <= 57343) exit 1
        i += len
        if (++cps > 10) exit 1
        skin = (cp >= 127995 && cp <= 127999)
        vs = (cp == 65039)
        zwj = (cp == 8205)
        if (state == 0) {
          if (in_ranges(cp, wide)) state = 2
          else if (in_ranges(cp, text)) state = 1
          else exit 1
          if (++elems > 4) exit 1
          base = cp
        } else if (state < 3 && (vs || (skin && in_ranges(base, skinnable)))) {
          state = 3
        } else if (state >= 2 && zwj) {
          state = 0
        } else exit 1
      }
      exit (state >= 2 ? 0 : 1)
    }
  '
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

# The icon recorded in <charter>'s `# Given name` section: its first
# `Icon: <icon>` line, printed when valid. Returns 1 when there is none (the
# caller then uses FM_GIVEN_ICON_DEFAULT) and 2 when it is invalid.
fm_given_name_charter_icon() {  # <charter>
  local icon
  [ -f "$1" ] || return 1
  icon=$(awk -v heading="$FM_GIVEN_NAME_SECTION" -v prefix="$FM_GIVEN_ICON_LINE_PREFIX" '
    $0 == heading { in_section = 1; next }
    in_section && /^# / { exit }
    in_section && index($0, prefix) == 1 { print "=" substr($0, length(prefix) + 1); exit }
  ' "$1" 2>/dev/null) || return 1
  [ -n "$icon" ] || return 1
  icon=${icon#=}
  fm_given_name_icon_valid "$icon" || return 2
  printf '%s\n' "$icon"
}

# 0 when <charter> has a `# Given name` section at all, valid or not.
fm_given_name_charter_has_section() {  # <charter>
  [ -f "$1" ] && grep -qxF -- "$FM_GIVEN_NAME_SECTION" "$1" 2>/dev/null
}

# The complete `# Given name` charter section for apprentice <id>, without a
# trailing blank line. <icon> defaults to FM_GIVEN_ICON_DEFAULT.
fm_given_name_charter_section() {  # <id> <name> [icon]
  printf '%s\n%s\n%s%s\n\n' "$FM_GIVEN_NAME_SECTION" "$2" "$FM_GIVEN_ICON_LINE_PREFIX" "${3:-$FM_GIVEN_ICON_DEFAULT}"
  printf 'Introduce and sign yourself as %s, never as Pondorb.\n' "$2"
  # shellcheck disable=SC2016 # The backticks are literal Markdown.
  printf 'Your apprentice id `%s` stays the key in every record, route, and command.\n' "$1"
}

# Replace <charter>'s `# Given name` section with one naming <name> and
# <icon>, or insert it before the charter's first `# ` heading. Without <icon>
# the charter's recorded icon is kept, else the default is written. The file
# is replaced atomically.
fm_given_name_charter_write() {  # <charter> <id> <name> [icon]
  local charter=$1 id=$2 name=$3 icon=${4:-} section tmp
  fm_given_name_valid "$name" || return 1
  fm_given_name_valid_id "$id" || return 1
  [ -f "$charter" ] && [ ! -L "$charter" ] || return 1
  [ -n "$icon" ] || icon=$(fm_given_name_icon_of "$charter")
  fm_given_name_icon_valid "$icon" || return 1
  section=$(fm_given_name_charter_section "$id" "$name" "$icon")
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

# The icon of the apprentice with <charter>: the recorded one, else
# FM_GIVEN_ICON_DEFAULT, so an apprentice always has one.
fm_given_name_icon_of() {  # <charter>
  fm_given_name_charter_icon "$1" || printf '%s\n' "$FM_GIVEN_ICON_DEFAULT"
}

# The terminal tab title of apprentice <id>: "<icon> <name>", or "<icon> <id>"
# when it has no name. Fails when <icon>, <name>, or <id> is not valid.
fm_given_name_tab_title() {  # <icon> <name-or-empty> <id>
  local label=${2:-$3}
  fm_given_name_icon_valid "$1" || return 1
  if [ -n "${2:-}" ]; then
    fm_given_name_valid "$2" || return 1
  else
    fm_given_name_valid_id "$3" || return 1
  fi
  printf '%s %s\n' "$1" "$label"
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
