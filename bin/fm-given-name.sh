#!/usr/bin/env bash
# fm-given-name.sh - check, show, and change the given names homunculi and
# apprentices go by, and the icons apprentices show before their names in
# their terminal tabs. bin/fm-given-name-lib.sh owns the name and icon rules
# and where each is recorded; this command is the operator surface over it.
#
# Usage:
#   fm-given-name.sh check <name>
#       Exit 0 when <name> is a valid given name, else 1 with the reason.
#   fm-given-name.sh default <task-id>
#       Print the name a homunculus spawned without --name gets (the task id's
#       first word, capitalized), or exit 1 when that word is not a valid name.
#   fm-given-name.sh show <id>
#       Print the recorded given name of the task or apprentice <id> in this
#       home, or exit 1 when none is recorded (it is then shown by its id).
#   fm-given-name.sh set <apprentice-id> <name>
#       Give a registered apprentice a new or changed name without re-seeding:
#       under the apprentice registry lock, rewrite the `[name: <name>]` marker
#       on its data/apprentices.md route, the `# Given name` section of the
#       parent charter data/<id>/brief.md, and, for a local route, the home's
#       own data/charter.md. The running apprentice reads its charter at
#       launch, so the name reaches its self-introduction and its terminal
#       label at its next restart. A remote home's charter is republished by
#       a same-route fm-remote-home-seed.sh rerun, which this reminds you of.
#       The recorded icon is kept.
#   fm-given-name.sh check-icon <icon>
#       Exit 0 when <icon> is a valid apprentice icon, else 1 with the reason.
#   fm-given-name.sh show-icon <apprentice-id>
#       Print the icon of apprentice <id>: its charter's, else its registry
#       route's, else the default (🧙).
#   fm-given-name.sh set-icon <apprentice-id> <icon>
#       Change a named apprentice's icon, keeping its name, in the same records
#       and under the same lock as set. Its terminal tab shows "<icon> <name>"
#       from its next restart. An unnamed apprentice is refused: name it with
#       set first.
#
# Exit codes: 0 success; 1 refused or not found; 2 usage error.
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
DATA="${FM_DATA_OVERRIDE:-$FM_HOME/data}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
REG="$DATA/apprentices.md"

# shellcheck source=bin/fm-given-name-lib.sh
. "$SCRIPT_DIR/fm-given-name-lib.sh"

usage() {
  sed -n '2,/^set -eu/{/^set -eu/d;s/^# \{0,1\}//;p;}' "$0"
}

die() { printf 'error: %s\n' "$1" >&2; exit 1; }

check_name() {  # <name>
  fm_given_name_valid "$1" ||
    die "invalid given name '$1': use 1-32 letters, digits, single spaces, hyphens, or apostrophes, starting with a letter"
}

check_icon() {  # <icon>
  fm_given_name_icon_valid "$1" ||
    die "invalid icon: use one emoji such as $FM_GIVEN_ICON_DEFAULT, 🧙‍♀️, or 🧙‍♂️ (a pictograph, optionally joined with others by a zero-width joiner)"
}

# cmd_set <apprentice-id> <name-or-empty> [icon]: an empty name keeps the
# recorded one (set-icon), an empty icon keeps the recorded icon (set).
cmd_set() {
  local id=$1 name=$2 icon=${3:-} lock line new_line brief home tmp
  fm_given_name_valid_id "$id" || die "invalid apprentice id: $id"
  [ -z "$name" ] || check_name "$name"
  [ -z "$icon" ] || check_icon "$icon"
  # shellcheck source=bin/fm-apprentice-registry-lib.sh
  . "$SCRIPT_DIR/fm-apprentice-registry-lib.sh"
  # shellcheck source=bin/fm-wake-lib.sh
  . "$SCRIPT_DIR/fm-wake-lib.sh"
  lock=$(apprentice_registry_lock_path "$STATE")
  fm_lock_acquire_wait "$lock" || die "cannot lock the apprentice registry"
  # shellcheck disable=SC2064 # Bind this lock path now.
  trap "fm_lock_release '$lock'" EXIT
  apprentice_registry_line_for_id "$REG" "$id" || die "no single registered apprentice route for $id in $REG"
  line=$APPRENTICE_REGISTRY_LINE
  home=$APPRENTICE_REGISTRY_HOME
  brief="$DATA/$id/brief.md"
  if [ -z "$name" ]; then
    name=$(fm_given_name_charter "$brief" || fm_given_name_registry "$REG" "$id") ||
      die "apprentice $id has no given name to show an icon beside; name it first with: fm-given-name.sh set $id <name>"
  fi
  new_line=$(fm_given_name_registry_line "$line" "$id" "$name" "$icon") || die "cannot rewrite the route for $id"
  apprentice_registry_parse_line "$new_line" && [ "$APPRENTICE_REGISTRY_ID" = "$id" ] ||
    die "the renamed route for $id would not parse; registry unchanged"
  if [ -f "$brief" ]; then
    fm_given_name_charter_write "$brief" "$id" "$name" "$icon" || die "cannot write the given name into $brief"
  fi
  tmp="$REG.given-name.$$"
  cp -p -- "$REG" "$tmp" || die "cannot stage $REG"
  NEW_LINE=$new_line OLD_LINE=$line awk '
    $0 == ENVIRON["OLD_LINE"] { print ENVIRON["NEW_LINE"]; next }
    { print }
  ' "$REG" >"$tmp" || { rm -f -- "$tmp"; die "cannot stage $REG"; }
  mv -f -- "$tmp" "$REG"
  if [ "$APPRENTICE_REGISTRY_REMOTE" -eq 1 ]; then
    if [ -n "$icon" ]; then
      printf 'gave %s the icon %s' "$id" "$icon"
    else
      printf 'named %s %s' "$id" "$name"
    fi
    printf '; its remote home on %s keeps its old charter until a same-route bin/fm-remote-home-seed.sh rerun republishes it\n' \
      "$APPRENTICE_REGISTRY_HOST"
    return 0
  fi
  if [ -f "$home/data/charter.md" ]; then
    fm_given_name_charter_write "$home/data/charter.md" "$id" "$name" "$icon" ||
      die "registry renamed, but $home/data/charter.md could not be updated"
  fi
  if [ -n "$icon" ]; then
    printf 'gave %s the icon %s; its tab shows "%s %s" from its next restart\n' "$id" "$icon" "$icon" "$name"
  else
    printf 'named %s %s; it introduces itself by that name from its next restart\n' "$id" "$name"
  fi
}

[ "$#" -ge 1 ] || { usage >&2; exit 2; }
cmd=$1
shift
case "$cmd" in
  check)
    [ "$#" -eq 1 ] || { usage >&2; exit 2; }
    check_name "$1"
    ;;
  default)
    [ "$#" -eq 1 ] || { usage >&2; exit 2; }
    fm_given_name_default "$1" || die "task id $1 gives no valid default name; pass --name at spawn"
    ;;
  show)
    [ "$#" -eq 1 ] || { usage >&2; exit 2; }
    fm_given_name_valid_id "$1" || die "invalid id: $1"
    fm_given_name_of "$STATE" "$DATA" "$1" || exit 1
    ;;
  set)
    [ "$#" -eq 2 ] || { usage >&2; exit 2; }
    check_name "$2"
    cmd_set "$1" "$2"
    ;;
  check-icon)
    [ "$#" -eq 1 ] || { usage >&2; exit 2; }
    check_icon "$1"
    ;;
  show-icon)
    [ "$#" -eq 1 ] || { usage >&2; exit 2; }
    fm_given_name_valid_id "$1" || die "invalid apprentice id: $1"
    fm_given_name_icon_of "$DATA/$1/brief.md" "$REG" "$1"
    ;;
  set-icon)
    [ "$#" -eq 2 ] || { usage >&2; exit 2; }
    check_icon "$2"
    cmd_set "$1" "" "$2"
    ;;
  -h | --help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac
