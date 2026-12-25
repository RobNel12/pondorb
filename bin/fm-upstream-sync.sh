#!/usr/bin/env bash
# fm-upstream-sync.sh - merge upstream firstmate into this pondorb fork, already
# retold in pondorb's wizard's-tower vocabulary. An optional manual tool:
# pondorb keeps up with upstream through manual syncs, and a sync conflicts
# wherever files have diverged; resolve those conflicts in pondorb's favor.
#
# Usage:
#   fm-upstream-sync.sh [--remote <name>] [--ref <branch>] [--no-merge]
#   fm-upstream-sync.sh --bootstrap <upstream-commit>
#
# Fetches <remote>/<ref> (default upstream/main; a missing `upstream` remote is
# added for https://github.com/kunchenguid/firstmate), then records a flavored
# snapshot commit on the local `upstream-flavored` branch. A snapshot's tree is
# the upstream tree after bin/fm-pondorb-flavor.py; its parents are the previous
# snapshot and the upstream commit itself, so the fork's history keeps
# upstream's lineage. The snapshot is then merged into the current branch.
# Because the merge base is the previous snapshot, only upstream's new changes
# arrive, already flavored, on top of the fork's own hand-written lore.
#
# --bootstrap records the snapshot of an upstream commit the current branch
# already contains in flavored form and merges it with `-s ours`, so the
# current tree is kept and later syncs have a correct merge base. Run it once.
# --no-merge only refreshes the upstream-flavored branch.
#
# The flavor script always comes from the current checkout, never from
# upstream. The work tree must be clean. Pushing stays manual:
#   git push origin HEAD upstream-flavored
#
# Exit codes: 0 up to date or merged cleanly; 1 merge conflict left for
# resolution (fix, `git commit`, then push); 2 usage or precondition error.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
ROOT=$(cd "$SCRIPT_DIR/.." && pwd -P)
FLAVOR="$SCRIPT_DIR/fm-pondorb-flavor.py"
BRANCH=upstream-flavored
UPSTREAM_URL=https://github.com/kunchenguid/firstmate

die() { printf 'fm-upstream-sync: %s\n' "$1" >&2; exit "${2:-2}"; }

remote=upstream ref=main merge=1 bootstrap=
while [ $# -gt 0 ]; do
  case "$1" in
    --remote) [ $# -ge 2 ] || die "--remote needs a value"; remote=$2; shift 2 ;;
    --ref) [ $# -ge 2 ] || die "--ref needs a value"; ref=$2; shift 2 ;;
    --no-merge) merge=0; shift ;;
    --bootstrap) [ $# -ge 2 ] || die "--bootstrap needs an upstream commit"; bootstrap=$2; shift 2 ;;
    -h|--help) sed -n '2,/^set -euo/{/^set -euo/d;s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

cd "$ROOT"
command -v python3 >/dev/null 2>&1 || die "python3 is required"
if ! git diff --quiet || ! git diff --cached --quiet; then
  die "the work tree has uncommitted changes; commit or stash them first"
fi

if ! git remote get-url "$remote" >/dev/null 2>&1; then
  [ "$remote" = upstream ] || die "remote '$remote' does not exist"
  git remote add upstream "$UPSTREAM_URL"
fi

if [ -n "$bootstrap" ]; then
  up=$(git rev-parse --verify -q "$bootstrap^{commit}") || die "unknown commit: $bootstrap"
else
  git fetch -q "$remote" "$ref" || die "could not fetch $remote/$ref"
  up=$(git rev-parse --verify "FETCH_HEAD^{commit}")
fi
short=$(git rev-parse --short "$up")

# Prefer the published snapshot branch when this clone has none yet.
if ! git rev-parse -q --verify "refs/heads/$BRANCH" >/dev/null \
  && git ls-remote --exit-code --heads origin "$BRANCH" >/dev/null 2>&1; then
  git fetch -q origin "$BRANCH:$BRANCH"
fi
prev=$(git rev-parse -q --verify "refs/heads/$BRANCH^{commit}" || true)

if [ -n "$bootstrap" ] && [ -n "$prev" ]; then
  die "$BRANCH already exists; --bootstrap is only for the first sync"
fi

snapshot=
if [ -n "$prev" ] && git merge-base --is-ancestor "$up" "$prev"; then
  printf 'fm-upstream-sync: %s already holds upstream %s\n' "$BRANCH" "$short"
  snapshot=$prev
else
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-upstream-sync.XXXXXX")
  cleanup() { git worktree remove --force "$tmp/tree" >/dev/null 2>&1 || true; rm -rf "$tmp"; }
  trap cleanup EXIT
  git worktree add -q --detach "$tmp/tree" "$up"
  python3 "$FLAVOR" "$tmp/tree" >/dev/null
  git -C "$tmp/tree" add -A
  tree=$(git -C "$tmp/tree" write-tree)
  parents=()
  [ -z "$prev" ] || parents+=(-p "$prev")
  parents+=(-p "$up")
  snapshot=$(printf 'flavor: upstream firstmate %s\n\nUpstream-Commit: %s\n' "$short" "$up" \
    | git commit-tree "$tree" "${parents[@]}")
  git update-ref "refs/heads/$BRANCH" "$snapshot" ${prev:+"$prev"}
  printf 'fm-upstream-sync: recorded %s %s (upstream %s)\n' "$BRANCH" "$(git rev-parse --short "$snapshot")" "$short"
fi

[ "$merge" -eq 1 ] || exit 0
if git merge-base --is-ancestor "$snapshot" HEAD; then
  printf 'fm-upstream-sync: current branch already contains upstream %s\n' "$short"
  exit 0
fi

if [ -n "$bootstrap" ]; then
  git merge -q -s ours --no-edit -m "sync: adopt flavored upstream firstmate $short as the merge base" "$snapshot"
  printf 'fm-upstream-sync: bootstrapped; push with: git push origin HEAD %s\n' "$BRANCH"
  exit 0
fi

if ! git merge -q --no-ff --no-edit -m "sync: merge upstream firstmate $short, pondorb-flavored" "$snapshot"; then
  printf 'fm-upstream-sync: merge conflicts in:\n' >&2
  git diff --name-only --diff-filter=U | sed 's/^/  /' >&2
  printf 'fm-upstream-sync: resolve them in pondorb vocabulary, run git commit, then: git push origin HEAD %s\n' "$BRANCH" >&2
  exit 1
fi
printf 'fm-upstream-sync: merged upstream %s; push with: git push origin HEAD %s\n' "$short" "$BRANCH"
