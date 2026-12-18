#!/usr/bin/env bash
# shellcheck disable=SC2034 # parsed fields are output globals for sourcing callers.
# Local apprentice landing routes for local-only projects.
#
# By default a local-only project stays main-owned: only the main home spawns
# and lands its work. A landing route is the main home's explicit grant of ONE
# local-only project to ONE local apprentice, which then works that project in
# a single designated existing checkout and lands each task there itself after
# main relays an exact-head approval. This library is the single owner of the
# route record, the approval record, and the ownership checks that
# bin/fm-home-seed.sh, bin/fm-backlog-handoff.sh,
# bin/fm-apprentice-land-approve.sh, bin/fm-merge-local.sh, and
# bin/fm-teardown.sh share.
#
# Route record, in the main home: data/apprentice-landing.md, one line per
# project:
#   - <project> (apprentice: <id>; checkout: <absolute-path>; added YYYY-MM-DD)
# Only bin/fm-home-seed.sh writes a route, from an explicit
# <project>=<checkout> argument naming the existing checkout the main home's own
# projects/<project> already resolves to; it never clones or accepts another
# path, and links the apprentice home's projects/<project> to that checkout.
# A project has at most one route and a checkout serves at most one project, so
# each checkout has a single apprentice landing owner. The route never names a
# remote apprentice. Main keeps landing the tasks it owns itself; the route only
# lets the apprentice land the tasks its own home owns. Retiring the apprentice
# drops its routes, approvals, and links.
#
# Approval record, in the main home:
#   state/apprentice-landing/<apprentice-id>/<task-id>.approval
# with exactly one each of schema=fm-apprentice-landing-approval.v1,
# apprentice=, task=, checkout= (canonical), head= (full commit id), and
# spawn_gen= (possibly empty). bin/fm-apprentice-land-approve.sh writes it only
# for the task's recorded local done head. The apprentice's
# bin/fm-merge-local.sh resolves its parent through the local
# .fm-apprentice-parent binding and lands only when the route and every
# approval field match the task it is about to land, before and after its
# wizard-hold read; its own exact-head, branch, clean-tree, and fast-forward
# guards still apply. A later done report, relaunch, or branch move makes an
# approval stale rather than transferable.

_FM_LANDING_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=bin/fm-apprentice-registry-lib.sh
. "$_FM_LANDING_LIB_DIR/fm-apprentice-registry-lib.sh"
# shellcheck source=bin/fm-apprentice-parent-lib.sh
. "$_FM_LANDING_LIB_DIR/fm-apprentice-parent-lib.sh"

FM_LANDING_APPROVAL_SCHEMA=fm-apprentice-landing-approval.v1
FM_LANDING_PROJECT=
FM_LANDING_APPRENTICE=
FM_LANDING_CHECKOUT=
FM_LANDING_ERROR=

fm_landing_routes_path() { printf '%s/apprentice-landing.md\n' "$1"; }  # <data-dir>
fm_landing_approval_dir() { printf '%s/apprentice-landing/%s\n' "$1" "$2"; }  # <state-dir> <apprentice-id>
fm_landing_approval_path() { printf '%s/apprentice-landing/%s/%s.approval\n' "$1" "$2" "$3"; }  # <state-dir> <apprentice-id> <task-id>

fm_landing_canonical_dir() {  # <path>
  [ -d "$1" ] || return 1
  (CDPATH='' cd -- "$1" 2>/dev/null && pwd -P)
}

fm_landing_route_parse_line() {  # <line>
  local re='^- (.+) \(apprentice:[[:space:]]*([A-Za-z0-9._-]+);[[:space:]]*checkout:[[:space:]]*(/[^;)]*);[[:space:]]*added[[:space:]]+[0-9]{4}-[0-9]{2}-[0-9]{2}\)[[:space:]]*$'
  FM_LANDING_PROJECT=
  FM_LANDING_APPRENTICE=
  FM_LANDING_CHECKOUT=
  [[ "$1" =~ $re ]] || return 1
  FM_LANDING_PROJECT=${BASH_REMATCH[1]}
  FM_LANDING_APPRENTICE=${BASH_REMATCH[2]}
  FM_LANDING_CHECKOUT=${BASH_REMATCH[3]}
}

# Find one route by project name or by canonical checkout, validating the whole
# record on the way. Returns 0 with the FM_LANDING_* fields set, 1 when no route
# matches, and 2 with FM_LANDING_ERROR when the record is unsafe or malformed or
# names a project or checkout twice.
fm_landing_route_find() {  # <routes-file> project|checkout <value>
  local file=$1 by=$2 want=$3 line key canon seen_projects=$'\n' seen_checkouts=$'\n'
  local found=0 found_project='' found_apprentice='' found_checkout=''
  FM_LANDING_ERROR=
  if [ -L "$file" ] || { [ -e "$file" ] && [ ! -f "$file" ]; }; then
    FM_LANDING_ERROR="landing route record is not a regular file: $file"
    return 2
  fi
  [ -e "$file" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in "- "*) ;; *) continue ;; esac
    if ! fm_landing_route_parse_line "$line"; then
      FM_LANDING_ERROR="malformed landing route in $file: $line"
      return 2
    fi
    canon=$(fm_landing_canonical_dir "$FM_LANDING_CHECKOUT" || printf '%s' "$FM_LANDING_CHECKOUT")
    case "$seen_projects" in *$'\n'"$FM_LANDING_PROJECT"$'\n'*)
      FM_LANDING_ERROR="project $FM_LANDING_PROJECT has more than one landing route in $file"
      return 2
      ;;
    esac
    case "$seen_checkouts" in *$'\n'"$canon"$'\n'*)
      FM_LANDING_ERROR="checkout $canon has more than one landing route in $file"
      return 2
      ;;
    esac
    seen_projects="$seen_projects$FM_LANDING_PROJECT"$'\n'
    seen_checkouts="$seen_checkouts$canon"$'\n'
    case "$by" in
      project) key=$FM_LANDING_PROJECT ;;
      checkout) key=$canon ;;
      *) FM_LANDING_ERROR="unknown landing route lookup: $by"; return 2 ;;
    esac
    if [ "$key" = "$want" ]; then
      found=1
      found_project=$FM_LANDING_PROJECT
      found_apprentice=$FM_LANDING_APPRENTICE
      found_checkout=$canon
    fi
  done < "$file"
  FM_LANDING_PROJECT=$found_project
  FM_LANDING_APPRENTICE=$found_apprentice
  FM_LANDING_CHECKOUT=$found_checkout
  [ "$found" -eq 1 ] || return 1
}

# Validate every route against the apprentice registry: each line parses, names
# a registered LOCAL apprentice, and no project or checkout repeats.
fm_landing_routes_validate() {  # <routes-file> <apprentice-registry>
  local file=$1 reg=$2 line project id rc=0
  fm_landing_route_find "$file" project '' || rc=$?
  [ "$rc" -ne 2 ] || return 1
  [ -e "$file" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in "- "*) ;; *) continue ;; esac
    fm_landing_route_parse_line "$line"
    project=$FM_LANDING_PROJECT
    id=$FM_LANDING_APPRENTICE
    if ! apprentice_registry_line_for_id "$reg" "$id"; then
      FM_LANDING_ERROR="landing route for $project names apprentice $id, which is not registered once in $reg"
      return 1
    fi
    if [ "$APPRENTICE_REGISTRY_REMOTE" -eq 1 ]; then
      FM_LANDING_ERROR="landing route for $project names remote apprentice $id; only a local apprentice may land a local-only project"
      return 1
    fi
  done < "$file"
}

# Record <project> as landed by <apprentice-id> in <canonical-checkout>. An
# identical route is kept; a project or checkout owned by any other route
# refuses, so ownership only changes by retiring the owner first.
fm_landing_route_put() {  # <routes-file> <project> <apprentice-id> <canonical-checkout>
  local file=$1 project=$2 id=$3 checkout=$4 rc tmp
  rc=0; fm_landing_route_find "$file" project "$project" || rc=$?
  case "$rc" in
    0)
      if [ "$FM_LANDING_APPRENTICE" = "$id" ] && [ "$FM_LANDING_CHECKOUT" = "$checkout" ]; then
        return 0
      fi
      FM_LANDING_ERROR="project $project already lands through apprentice $FM_LANDING_APPRENTICE at $FM_LANDING_CHECKOUT; retire that route first"
      return 1
      ;;
    1) ;;
    *) return 1 ;;
  esac
  rc=0; fm_landing_route_find "$file" checkout "$checkout" || rc=$?
  case "$rc" in
    0)
      FM_LANDING_ERROR="checkout $checkout already serves project $FM_LANDING_PROJECT through apprentice $FM_LANDING_APPRENTICE"
      return 1
      ;;
    1) ;;
    *) return 1 ;;
  esac
  tmp="$file.tmp.$$"
  {
    [ ! -f "$file" ] || cat "$file"
    printf -- '- %s (apprentice: %s; checkout: %s; added %s)\n' "$project" "$id" "$checkout" "$(date +%F)"
  } > "$tmp" && mv -f -- "$tmp" "$file"
}

# Drop every route held by <apprentice-id>; other lines stay byte-identical.
fm_landing_routes_drop_apprentice() {  # <routes-file> <apprentice-id>
  local file=$1 id=$2 line tmp
  [ -f "$file" ] && [ ! -L "$file" ] || return 0
  tmp="$file.tmp.$$"
  while IFS= read -r line || [ -n "$line" ]; do
    if fm_landing_route_parse_line "$line" && [ "$FM_LANDING_APPRENTICE" = "$id" ]; then
      continue
    fi
    printf '%s\n' "$line"
  done < "$file" > "$tmp" && mv -f -- "$tmp" "$file"
}

# Print each project routed to <apprentice-id>, one per line.
fm_landing_routes_for_apprentice() {  # <routes-file> <apprentice-id>
  local file=$1 id=$2 line
  [ -f "$file" ] && [ ! -L "$file" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    fm_landing_route_parse_line "$line" || continue
    [ "$FM_LANDING_APPRENTICE" = "$id" ] && printf '%s\n' "$FM_LANDING_PROJECT"
  done < "$file"
  return 0
}

# Set FM_LANDING_CHECKOUT to the canonical top level of an existing, non-bare
# Git checkout at the absolute <path>, or fail with FM_LANDING_ERROR.
fm_landing_designated_checkout() {  # <path>
  local path=$1 canon top
  FM_LANDING_ERROR=
  FM_LANDING_CHECKOUT=
  case "$path" in /*) ;; *) FM_LANDING_ERROR="designated checkout must be an absolute path: $path"; return 1 ;; esac
  canon=$(fm_landing_canonical_dir "$path") || {
    FM_LANDING_ERROR="designated checkout does not exist: $path"
    return 1
  }
  if [ "$(git -C "$canon" rev-parse --is-bare-repository 2>/dev/null)" != false ]; then
    FM_LANDING_ERROR="designated checkout is not a Git working tree: $path"
    return 1
  fi
  top=$(git -C "$canon" rev-parse --show-toplevel 2>/dev/null) && top=$(fm_landing_canonical_dir "$top") || top=
  if [ "$top" != "$canon" ]; then
    FM_LANDING_ERROR="designated checkout must be the top level of its Git working tree: $path"
    return 1
  fi
  FM_LANDING_CHECKOUT=$canon
}

fm_landing_approval_write() {  # <file> <apprentice-id> <task-id> <checkout> <head> <spawn-gen>
  local file=$1 tmp
  (umask 077; mkdir -p "$(dirname "$file")") || return 1
  tmp="$file.tmp.$$"
  {
    printf 'schema=%s\n' "$FM_LANDING_APPROVAL_SCHEMA"
    printf 'apprentice=%s\n' "$2"
    printf 'task=%s\n' "$3"
    printf 'checkout=%s\n' "$4"
    printf 'head=%s\n' "$5"
    printf 'spawn_gen=%s\n' "$6"
  } > "$tmp" && mv -f -- "$tmp" "$file"
}

# Succeed only when <file> is a well-formed approval whose every field equals
# the expected value; otherwise set FM_LANDING_ERROR to the first mismatch.
fm_landing_approval_matches() {  # <file> <apprentice-id> <task-id> <checkout> <head> <spawn-gen>
  local file=$1 key want got count
  FM_LANDING_ERROR=
  if [ ! -f "$file" ] || [ -L "$file" ]; then
    FM_LANDING_ERROR="no main approval is recorded for this task at $file"
    return 1
  fi
  for key in schema apprentice task checkout head spawn_gen; do
    case "$key" in
      schema) want=$FM_LANDING_APPROVAL_SCHEMA ;;
      apprentice) want=$2 ;;
      task) want=$3 ;;
      checkout) want=$4 ;;
      head) want=$5 ;;
      spawn_gen) want=$6 ;;
    esac
    count=$(awk -F= -v k="$key" '$1 == k { n++ } END { print n + 0 }' "$file" 2>/dev/null) || count=0
    if [ "$count" != 1 ]; then
      FM_LANDING_ERROR="main approval $file is malformed (field $key)"
      return 1
    fi
    got=$(awk -v k="$key" 'index($0, k "=") == 1 { print substr($0, length(k) + 2) }' "$file")
    if [ "$got" != "$want" ]; then
      FM_LANDING_ERROR="main approval is stale or for other work: its $key is '${got}', this landing needs '${want}'"
      return 1
    fi
  done
}

# The apprentice side of landing: <home> must be a local seeded apprentice home
# whose parent registers it, whose parent's route grants this apprentice the
# checkout <proj> resolves to, and whose parent approved exactly <head> for
# <task-id> at <spawn-gen>. Fails with FM_LANDING_ERROR naming the first gap.
fm_landing_apprentice_gate() {  # <home> <task-id> <proj> <head> <spawn-gen>
  local home=$1 task=$2 proj=$3 head=$4 gen=$5 marker id parent canon_home canon_proj rc
  FM_LANDING_ERROR=
  marker="$home/.fm-apprentice-home"
  if [ ! -f "$marker" ] || [ -L "$marker" ]; then
    FM_LANDING_ERROR="$home is not a seeded apprentice home"
    return 1
  fi
  id=$(sed -n '1p' "$marker")
  case "$id" in ''|*[!A-Za-z0-9._-]*) FM_LANDING_ERROR="apprentice identity marker $marker is invalid"; return 1 ;; esac
  if ! fm_apprentice_parent_record_parse "$home/.fm-apprentice-parent"; then
    FM_LANDING_ERROR="apprentice $id has no valid parent binding, so no main landing route can be read"
    return 1
  fi
  if [ "$FM_APPRENTICE_PARENT_ROUTE" != local ]; then
    FM_LANDING_ERROR="apprentice $id is a remote home; remote apprentices never land local-only work"
    return 1
  fi
  parent=$(fm_landing_canonical_dir "$FM_APPRENTICE_PARENT_HOME") || {
    FM_LANDING_ERROR="apprentice $id's parent home is unreachable: $FM_APPRENTICE_PARENT_HOME"
    return 1
  }
  canon_home=$(fm_landing_canonical_dir "$home") || return 1
  if ! apprentice_registry_validate_bindings "$parent/data/apprentices.md" apprentice_registry_path_key "$id" "$canon_home"; then
    FM_LANDING_ERROR="the parent registry does not bind apprentice $id to this home: $APPRENTICE_REGISTRY_ERROR"
    return 1
  fi
  if [ "$APPRENTICE_REGISTRY_MATCH_REMOTE" -ne 0 ]; then
    FM_LANDING_ERROR="apprentice $id is registered on a remote route; remote apprentices never land local-only work"
    return 1
  fi
  canon_proj=$(fm_landing_canonical_dir "$proj") || {
    FM_LANDING_ERROR="task $task's project checkout is unreachable: $proj"
    return 1
  }
  rc=0; fm_landing_route_find "$(fm_landing_routes_path "$parent/data")" checkout "$canon_proj" || rc=$?
  case "$rc" in
    0)
      if [ "$FM_LANDING_APPRENTICE" != "$id" ]; then
        FM_LANDING_ERROR="checkout $canon_proj lands through apprentice $FM_LANDING_APPRENTICE, not $id"
        return 1
      fi
      ;;
    1)
      FM_LANDING_ERROR="main has designated no landing route for checkout $canon_proj to apprentice $id; local-only work there lands from the main home"
      return 1
      ;;
    *) return 1 ;;
  esac
  fm_landing_approval_matches "$(fm_landing_approval_path "$parent/state" "$id" "$task")" \
    "$id" "$task" "$canon_proj" "$head" "$gen"
}
