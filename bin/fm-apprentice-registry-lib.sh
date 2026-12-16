#!/usr/bin/env bash
# shellcheck disable=SC2034 # parsed fields are output globals for sourcing callers.
# Shared parser for data/apprentices.md records.
#
# A generated local record ends with this explicit structured suffix:
#   (home: ...; scope: ...; projects: ...; added YYYY-MM-DD)
# A remote record adds its host placement before the existing fields:
#   (host: ...; root: ...; home: ...; scope: ...; projects: ...; added YYYY-MM-DD)
# Summary text and scope text are natural language and may contain parentheses
# and semicolons, so field boundaries are anchored to the suffix markers rather
# than to the first incidental punctuation.

APPRENTICE_REGISTRY_ID=
APPRENTICE_REGISTRY_SUMMARY=
APPRENTICE_REGISTRY_HOST=
APPRENTICE_REGISTRY_ROOT=
APPRENTICE_REGISTRY_HOME=
APPRENTICE_REGISTRY_SCOPE=
APPRENTICE_REGISTRY_PROJECTS=
APPRENTICE_REGISTRY_ADDED=
APPRENTICE_REGISTRY_REMOTE=0
APPRENTICE_REGISTRY_LINE=
APPRENTICE_REGISTRY_MATCH_HOST=
APPRENTICE_REGISTRY_MATCH_ROOT=
APPRENTICE_REGISTRY_MATCH_HOME=
APPRENTICE_REGISTRY_MATCH_HOME_KEY=
APPRENTICE_REGISTRY_MATCH_PROJECTS=
APPRENTICE_REGISTRY_MATCH_REMOTE=0
APPRENTICE_REGISTRY_ERROR=

apprentice_registry_lock_path() { printf '%s/.apprentice-registry.lock\n' "$1"; }
apprentice_reply_lifecycle_lock_path() { printf '%s/.remote-reply-lifecycle-%s.lock\n' "$1" "$2"; }

apprentice_registry_parse_line() {
  local line=$1
  local local_re='^- ([A-Za-z0-9._-]+) - (.+) \(home:[[:space:]]*([^;)]*);[[:space:]]*scope:[[:space:]]*(.*);[[:space:]]*projects:[[:space:]]*([^;)]*);[[:space:]]*added[[:space:]]+([0-9]{4}-[0-9]{2}-[0-9]{2})\)[[:space:]]*$'
  local remote_re='^- ([A-Za-z0-9._-]+) - (.+) \(host:[[:space:]]*([^;)]*);[[:space:]]*root:[[:space:]]*([^;)]*);[[:space:]]*home:[[:space:]]*([^;)]*);[[:space:]]*scope:[[:space:]]*(.*);[[:space:]]*projects:[[:space:]]*([^;)]*);[[:space:]]*added[[:space:]]+([0-9]{4}-[0-9]{2}-[0-9]{2})\)[[:space:]]*$'
  APPRENTICE_REGISTRY_ID=
  APPRENTICE_REGISTRY_SUMMARY=
  APPRENTICE_REGISTRY_HOST=
  APPRENTICE_REGISTRY_ROOT=
  APPRENTICE_REGISTRY_HOME=
  APPRENTICE_REGISTRY_SCOPE=
  APPRENTICE_REGISTRY_PROJECTS=
  APPRENTICE_REGISTRY_ADDED=
  APPRENTICE_REGISTRY_REMOTE=0
  # Parse the legacy local form first so summary prose that happens to mention
  # remote field names cannot change an existing route's placement semantics.
  if [[ "$line" =~ $local_re ]]; then
    APPRENTICE_REGISTRY_ID=${BASH_REMATCH[1]}
    APPRENTICE_REGISTRY_SUMMARY=${BASH_REMATCH[2]}
    APPRENTICE_REGISTRY_HOME=${BASH_REMATCH[3]}
    APPRENTICE_REGISTRY_SCOPE=${BASH_REMATCH[4]}
    APPRENTICE_REGISTRY_PROJECTS=${BASH_REMATCH[5]}
    APPRENTICE_REGISTRY_ADDED=${BASH_REMATCH[6]}
  elif [[ "$line" =~ $remote_re ]]; then
    APPRENTICE_REGISTRY_ID=${BASH_REMATCH[1]}
    APPRENTICE_REGISTRY_SUMMARY=${BASH_REMATCH[2]}
    APPRENTICE_REGISTRY_HOST=${BASH_REMATCH[3]}
    APPRENTICE_REGISTRY_ROOT=${BASH_REMATCH[4]}
    APPRENTICE_REGISTRY_HOME=${BASH_REMATCH[5]}
    APPRENTICE_REGISTRY_SCOPE=${BASH_REMATCH[6]}
    APPRENTICE_REGISTRY_PROJECTS=${BASH_REMATCH[7]}
    APPRENTICE_REGISTRY_ADDED=${BASH_REMATCH[8]}
    APPRENTICE_REGISTRY_REMOTE=1
  else
    return 1
  fi
  [ -n "$APPRENTICE_REGISTRY_HOME" ] || return 1
  [ -n "$APPRENTICE_REGISTRY_SCOPE" ] || return 1
  if [ "$APPRENTICE_REGISTRY_REMOTE" -eq 1 ]; then
    [ -n "$APPRENTICE_REGISTRY_HOST" ] || return 1
    [ -n "$APPRENTICE_REGISTRY_ROOT" ] || return 1
  fi
  return 0
}

apprentice_registry_line_for_id() {
  local reg=$1 id=$2 line count=0
  case "$id" in ''|*[!A-Za-z0-9._-]*) return 1 ;; esac
  [ -f "$reg" ] && [ ! -L "$reg" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    [ "$line" = "- $id" ] || case "$line" in "- $id "*) ;; *) continue ;; esac
    count=$((count + 1))
    [ "$count" -eq 1 ] || return 1
    APPRENTICE_REGISTRY_LINE=$line
  done < "$reg"
  [ "$count" -eq 1 ] || return 1
  apprentice_registry_parse_line "$APPRENTICE_REGISTRY_LINE"
}

apprentice_registry_field() {
  local reg=$1 id=$2 key=$3
  apprentice_registry_line_for_id "$reg" "$id" || return 1
  case "$key" in
    host) printf '%s\n' "$APPRENTICE_REGISTRY_HOST" ;;
    root) printf '%s\n' "$APPRENTICE_REGISTRY_ROOT" ;;
    home) printf '%s\n' "$APPRENTICE_REGISTRY_HOME" ;;
    scope) printf '%s\n' "$APPRENTICE_REGISTRY_SCOPE" ;;
    projects) printf '%s\n' "$APPRENTICE_REGISTRY_PROJECTS" ;;
    remote) printf '%s\n' "$APPRENTICE_REGISTRY_REMOTE" ;;
    *) return 1 ;;
  esac
}

apprentice_registry_path_key() {
  local path=$1 parent base
  case "$path" in /*) ;; *) return 1 ;; esac
  if [ -d "$path" ]; then
    cd "$path" && pwd -P
  else
    parent=$(dirname "$path")
    base=$(basename "$path")
    cd "$parent" && printf '%s/%s\n' "$(pwd -P)" "$base"
  fi
}

apprentice_registry_validate_bindings() {
  local reg=$1 resolver=$2 expected_id=${3:-} expected_home=${4:-}
  local tmp snapshot bindings line id host root home home_key duplicate_homes duplicate_ids overlaps expected_home_key
  APPRENTICE_REGISTRY_MATCH_HOST=
  APPRENTICE_REGISTRY_MATCH_ROOT=
  APPRENTICE_REGISTRY_MATCH_HOME=
  APPRENTICE_REGISTRY_MATCH_HOME_KEY=
  APPRENTICE_REGISTRY_MATCH_PROJECTS=
  APPRENTICE_REGISTRY_MATCH_REMOTE=0
  APPRENTICE_REGISTRY_ERROR=
  case "$expected_id" in *[!A-Za-z0-9._-]*) APPRENTICE_REGISTRY_ERROR="invalid apprentice id: $expected_id"; return 1 ;; esac
  if [ ! -f "$reg" ] || [ -L "$reg" ]; then
    APPRENTICE_REGISTRY_ERROR="apprentice registry is unavailable or unsafe: $reg"
    return 1
  fi
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-apprentice-registry.XXXXXX") || {
    APPRENTICE_REGISTRY_ERROR="could not create apprentice registry validation state"
    return 1
  }
  snapshot="$tmp/registry"
  bindings="$tmp/bindings"
  if ! cat "$reg" > "$snapshot" 2>/dev/null || ! : > "$bindings"; then
    rm -rf -- "$tmp"
    APPRENTICE_REGISTRY_ERROR="apprentice registry is unavailable or unsafe: $reg"
    return 1
  fi
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      "- "*)
        if ! apprentice_registry_parse_line "$line"; then
          rm -rf -- "$tmp"
          APPRENTICE_REGISTRY_ERROR="malformed apprentice registry entry: $line"
          return 1
        fi
        id=$APPRENTICE_REGISTRY_ID
        host=$APPRENTICE_REGISTRY_HOST
        root=$APPRENTICE_REGISTRY_ROOT
        home=$APPRENTICE_REGISTRY_HOME
        case "$home" in
          /*) ;;
          *)
            rm -rf -- "$tmp"
            APPRENTICE_REGISTRY_ERROR="unsafe non-absolute apprentice home for $id: $home"
            return 1
            ;;
        esac
        case "$home$host$root" in
          *$'\t'*|*$'\n'*|*$'\r'*)
            rm -rf -- "$tmp"
            APPRENTICE_REGISTRY_ERROR="unsafe apprentice route for $id"
            return 1
            ;;
        esac
        if [ "$APPRENTICE_REGISTRY_REMOTE" -eq 1 ]; then
          case "$host" in ''|-*|*[!A-Za-z0-9._-]*)
            rm -rf -- "$tmp"
            APPRENTICE_REGISTRY_ERROR="unsafe SSH host alias for $id: $host"
            return 1
            ;;
          esac
          case "$root" in /*) ;; *)
            rm -rf -- "$tmp"
            APPRENTICE_REGISTRY_ERROR="unsafe non-absolute remote root for $id: $root"
            return 1
            ;;
          esac
          case "/$root/" in */../*|*/./*)
            rm -rf -- "$tmp"
            APPRENTICE_REGISTRY_ERROR="remote code root contains traversal components for $id: $root"
            return 1
            ;;
          esac
          case "/$home/" in */../*|*/./*)
            rm -rf -- "$tmp"
            APPRENTICE_REGISTRY_ERROR="remote home contains traversal components for $id: $home"
            return 1
            ;;
          esac
          case "$root$home" in *'//'*)
            rm -rf -- "$tmp"
            APPRENTICE_REGISTRY_ERROR="remote route contains an empty path component for $id"
            return 1
            ;;
          esac
          if [ "$root" = "$home" ]; then
            rm -rf -- "$tmp"
            APPRENTICE_REGISTRY_ERROR="overlapping remote root and home for $id: $root"
            return 1
          fi
          case "$home/" in "$root/"*)
            rm -rf -- "$tmp"
            APPRENTICE_REGISTRY_ERROR="remote home for $id is inside its code root: $home"
            return 1
            ;;
          esac
          case "$root/" in "$home/"*)
            rm -rf -- "$tmp"
            APPRENTICE_REGISTRY_ERROR="remote code root for $id is inside its home: $root"
            return 1
            ;;
          esac
          home_key="ssh:$host:$home"
        else
          home_key=$("$resolver" "$home" 2>/dev/null || true)
          if [ -z "$home_key" ]; then
            rm -rf -- "$tmp"
            APPRENTICE_REGISTRY_ERROR="unresolvable apprentice home for $id: $home"
            return 1
          fi
          home_key="local:$home_key"
        fi
        printf '%s\t%s\n' "$home_key" "$id" >> "$bindings"
        if [ -n "$expected_id" ] && [ "$id" = "$expected_id" ]; then
          APPRENTICE_REGISTRY_MATCH_HOST=$host
          APPRENTICE_REGISTRY_MATCH_ROOT=$root
          APPRENTICE_REGISTRY_MATCH_HOME=$home
          APPRENTICE_REGISTRY_MATCH_HOME_KEY=$home_key
          APPRENTICE_REGISTRY_MATCH_PROJECTS=$APPRENTICE_REGISTRY_PROJECTS
          APPRENTICE_REGISTRY_MATCH_REMOTE=$APPRENTICE_REGISTRY_REMOTE
        fi
        ;;
    esac
  done < "$snapshot"
  duplicate_homes=$(awk -F '\t' '
    {
      if ($1 in owner) {
        print $1 ": " owner[$1] ", " $2
        bad=1
      } else {
        owner[$1]=$2
      }
    }
    END { exit bad ? 1 : 0 }
  ' "$bindings" 2>/dev/null) || {
    rm -rf -- "$tmp"
    APPRENTICE_REGISTRY_ERROR="duplicate apprentice home assignment: $duplicate_homes"
    return 1
  }
  duplicate_ids=$(awk -F '\t' '
    {
      if ($2 in home) {
        print $2 ": " home[$2] ", " $1
        bad=1
      } else {
        home[$2]=$1
      }
    }
    END { exit bad ? 1 : 0 }
  ' "$bindings" 2>/dev/null) || {
    rm -rf -- "$tmp"
    APPRENTICE_REGISTRY_ERROR="duplicate apprentice id assignment: $duplicate_ids"
    return 1
  }
  overlaps=$(awk -F '\t' '
    function ancestor(a, b) { return a != b && index(b, a "/") == 1 }
    {
      for (i = 1; i <= count; i++) {
        if (ancestor($1, path[i])) {
          print $1 " (" $2 ") contains " path[i] " (" id[i] ")"
          bad=1
        } else if (ancestor(path[i], $1)) {
          print path[i] " (" id[i] ") contains " $1 " (" $2 ")"
          bad=1
        }
      }
      count++
      path[count]=$1
      id[count]=$2
    }
    END { exit bad ? 1 : 0 }
  ' "$bindings" 2>/dev/null) || {
    rm -rf -- "$tmp"
    APPRENTICE_REGISTRY_ERROR="overlapping apprentice home assignment: $overlaps"
    return 1
  }
  rm -rf -- "$tmp"
  if [ -n "$expected_id" ] && [ -z "$APPRENTICE_REGISTRY_MATCH_HOME" ]; then
    APPRENTICE_REGISTRY_ERROR="no registry binding for apprentice $expected_id"
    return 1
  fi
  if [ -n "$expected_home" ]; then
    if [ "$APPRENTICE_REGISTRY_MATCH_REMOTE" -eq 1 ]; then
      expected_home_key="ssh:$APPRENTICE_REGISTRY_MATCH_HOST:$expected_home"
    else
      expected_home_key=$("$resolver" "$expected_home" 2>/dev/null || true)
      [ -z "$expected_home_key" ] || expected_home_key="local:$expected_home_key"
    fi
    if [ -z "$expected_home_key" ] || [ "$expected_home_key" != "$APPRENTICE_REGISTRY_MATCH_HOME_KEY" ]; then
      APPRENTICE_REGISTRY_ERROR="apprentice $expected_id is registered at $APPRENTICE_REGISTRY_MATCH_HOME, not $expected_home"
      return 1
    fi
  fi
  return 0
}
