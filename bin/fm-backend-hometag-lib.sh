#!/usr/bin/env bash
# bin/fm-backend-hometag-lib.sh - shared per-installation home-tag derivation
# for session-provider backends whose container has ONE namespace shared by
# every pondorb home on the machine, with no native per-home split (cmux's
# one app-global workspace list, zellij's one shared "pondorb" session's
# tab bar, tern's one window-global session list). Without a per-home
# discriminator embedded in the actual title/name, two pondorb homes (two
# apprentices, a primary plus an apprentice, or two independent primary
# installations) whose task ids
# happen to collide can send/peek/close each other's tabs - the gap a
# wizard-directed no-mistakes review gate caught for cmux
# (docs/cmux-backend.md) and this same tag mechanism was later ported to
# zellij to close for the same reason (docs/zellij-backend.md "Home-scoped
# tab titles").
#
# fm_backend_hometag() derives a short, stable tag: a readable prefix
# ("pondorb" for the primary home, "2ndmate-<id>" for an apprentice home
# carrying .fm-apprentice-home) plus a short hash of the resolved FM_ROOT
# path, so distinct installations - including multiple primaries on one
# machine - never collide even though they share one backend-global
# namespace. Callers source this file AFTER resolving their own
# FM_HOME/FM_ROOT fallbacks (every adapter already does this for its own
# purposes before any other function runs).
#
# Moving/relocating a pondorb installation changes its FM_ROOT path and
# therefore its tag; titles created under the old tag simply stop matching -
# an accepted limitation, no worse than the existing fact that a task's
# recorded absolute worktree path does not survive a move either.

FM_BACKEND_HOMETAG_APPRENTICE_MARKER=".fm-apprentice-home"

fm_backend_hometag() {
  local marker="$FM_HOME/$FM_BACKEND_HOMETAG_APPRENTICE_MARKER" id prefix root hash
  if [ -f "$marker" ]; then
    id=$(tr -d '[:space:]' < "$marker" 2>/dev/null)
    if [ -n "$id" ]; then
      prefix="2ndmate-$id"
    else
      prefix="pondorb"
    fi
  else
    prefix="pondorb"
  fi
  root=$(cd "$FM_ROOT" 2>/dev/null && pwd -P) || root=$FM_ROOT
  hash=$(fm_backend_short_hash "$root")
  printf '%s-%s' "$prefix" "$hash"
}

# fm_backend_short_hash: eight lowercase hex digits identifying <text>; the
# leading SHA-256 digits where a SHA-256 tool exists, else the cksum CRC.
fm_backend_short_hash() {  # <text>
  if command -v shasum >/dev/null 2>&1; then
    printf '%s' "$1" | shasum -a 256 | awk '{print substr($1,1,8)}'
  elif command -v sha256sum >/dev/null 2>&1; then
    printf '%s' "$1" | sha256sum | awk '{print substr($1,1,8)}'
  else
    printf '%s' "$1" | cksum | awk '{printf "%08x", $1}'
  fi
}
