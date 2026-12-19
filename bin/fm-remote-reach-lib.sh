#!/usr/bin/env bash
# fm-remote-reach-lib.sh - one owner of the "can this machine reach that git
# remote" check and of the remedy it names when the answer is no.
#
# Sourced, never executed.
#
#   fm_remote_reach_check <repo-dir> <remote> <label>
#       Asks <remote> of the repository at <repo-dir> for its HEAD with a
#       bounded `git ls-remote` (FM_REMOTE_REACH_TIMEOUT seconds, default 20)
#       that never prompts for a password. Returns 0 when the remote answers.
#       Otherwise prints, on stderr, the remote's URL, git's own first error
#       line (or the bound it hit), and the exact remedy for that URL's
#       transport, then returns 1:
#         - SSH (git@host:path, ssh://...): register an SSH key for the host, or
#           switch the remote to HTTPS with gh as git's credential helper:
#             git -C <repo-dir> remote set-url <remote> https://<host>/<path>
#             git config --global credential.https://<host>.helper '!gh auth git-credential'
#         - HTTPS: gh auth login, then the same credential-helper line.
#         - anything else: point the remote at a reachable URL.
#       A missing remote prints that fact and returns 1.
#
# Callers run it up front, before a fetch whose plain failure would otherwise
# be the only report (bin/fm-ff-lib.sh's origin fetch for bin/fm-update.sh, the
# self-update source fetch), or to explain a failure that happened inside
# another tool (bin/fm-home-seed.sh after `treehouse get --lease`).

# shellcheck source=bin/fm-timeout-lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/fm-timeout-lib.sh"

fm_remote_reach_check() {  # <repo-dir> <remote> <label>
  local dir=$1 remote=$2 label=$3 url bound rc=0 err reason host path rest
  if ! url=$(git -C "$dir" remote get-url "$remote" 2>/dev/null) || [ -z "$url" ]; then
    printf 'error: %s has no %s remote at %s\n' "$label" "$remote" "$dir" >&2
    return 1
  fi
  bound=${FM_REMOTE_REACH_TIMEOUT:-20}
  case "$bound" in ''|*[!0-9]*|0) bound=20 ;; esac
  err=$(GIT_TERMINAL_PROMPT=0 fm_run_timed "$bound" git -C "$dir" ls-remote --quiet -- "$remote" HEAD 2>&1 >/dev/null < /dev/null) || rc=$?
  [ "$rc" -ne 0 ] || return 0

  if fm_timed_out "$rc"; then
    reason="no answer within ${bound}s"
  else
    reason=$(printf '%s\n' "$err" | awk 'NF { sub(/^[[:space:]]+/, ""); print; exit }')
    [ -n "$reason" ] || reason="git ls-remote exited $rc"
  fi
  printf 'error: %s cannot reach its %s remote %s: %s\n' "$label" "$remote" "$url" "$reason" >&2

  host=
  path=
  case "$url" in
    ssh://*|git+ssh://*|ssh+git://*)
      rest=${url#*://}
      rest=${rest#*@}
      host=${rest%%/*}
      host=${host%%:*}
      path=${rest#*/}
      ;;
    *://*) ;;
    *@*:*)
      rest=${url#*@}
      host=${rest%%:*}
      path=${rest#*:}
      ;;
  esac
  if [ -n "$host" ]; then
    path=${path#/}
    printf 'remedy: this machine has no working SSH key for %s. Register one (ssh -T git@%s must succeed), or switch to HTTPS with gh as the credential helper:\n' "$host" "$host" >&2
    printf '  git -C %s remote set-url %s https://%s/%s\n' "$dir" "$remote" "$host" "$path" >&2
    printf "  git config --global credential.https://%s.helper '!gh auth git-credential'\n" "$host" >&2
    return 1
  fi
  case "$url" in
    https://*|http://*)
      rest=${url#*://}
      rest=${rest#*@}
      host=${rest%%/*}
      printf 'remedy: authenticate git for %s over HTTPS with gh (gh auth login once), then:\n' "$host" >&2
      printf "  git config --global credential.https://%s.helper '!gh auth git-credential'\n" "$host" >&2
      printf '  and confirm this machine can reach %s.\n' "$host" >&2
      ;;
    *)
      printf 'remedy: point %s at a URL this machine can reach: git -C %s remote set-url %s <url>\n' "$remote" "$dir" "$remote" >&2
      ;;
  esac
  return 1
}
