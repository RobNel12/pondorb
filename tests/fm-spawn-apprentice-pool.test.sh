#!/usr/bin/env bash
# Regression tests for which Treehouse pool a ship or scout spawn draws from.
#
# Treehouse names a pool from the repository basename and origin URL alone, so a
# apprentice home's standalone clone of a project resolves to the same default
# pool as the root home's clone, and that pool's slots are worktrees of the root
# home's clone. An apprentice spawn that took one was refused at Claude trust
# registration as "not a worktree of project". These tests drive the real spawn
# path with a fake terminal that answers the typed `treehouse get` the way
# Treehouse resolves pools: the default root hands out the shared pool's slot,
# and an explicit --root grows a slot from the pane's clone under that root.
set -u

# shellcheck source=tests/fixtures.sh
. "$(dirname "${BASH_SOURCE[0]}")/fixtures.sh"

TMP_ROOT=$(fm_test_tmproot fm-spawn-apprentice-pool)

make_pool_fakebin() {
  local dir=$1 fakebin
  fakebin=$(fm_fakebin "$dir")
  cat > "$fakebin/tmux" <<'SH'
#!/usr/bin/env bash
set -u
case "$*" in
  *"#{pane_current_path}"*)
    if [ -s "$FM_FAKE_PANE_FILE" ]; then
      cat "$FM_FAKE_PANE_FILE"
    else
      printf '%s\n' "$FM_FAKE_PANE_PATH"
    fi
    exit 0
    ;;
esac
window_file="$(dirname "$0")/.spawn-window"
case "${1:-}" in
  display-message) printf 'pondorb\n'; exit 0 ;;
  list-windows)
    [ ! -s "$window_file" ] || cat "$window_file"
    exit 0
    ;;
  new-window)
    name=
    previous=
    for arg in "$@"; do
      [ "$previous" = -n ] && name=$arg
      previous=$arg
    done
    printf '%s\n' "$name" > "$window_file"
    exit 0
    ;;
  kill-window)
    : > "$window_file"
    exit 0
    ;;
  send-keys)
    text=${4:-}
    case "$text" in
      'treehouse get')
        printf '%s\n' "$text" >> "$FM_FAKE_TREEHOUSE_LOG"
        printf '%s\n' "$FM_FAKE_DEFAULT_SLOT" > "$FM_FAKE_PANE_FILE"
        ;;
      "treehouse --root '"*"' get")
        printf '%s\n' "$text" >> "$FM_FAKE_TREEHOUSE_LOG"
        root=${text#"treehouse --root '"}
        root=${root%"' get"}
        pool="$root/.treehouse/project-pool"
        slot="$pool/1/project"
        mkdir -p "$pool"
        printf '{"worktrees":[]}\n' > "$pool/treehouse-state.json"
        git -C "$FM_FAKE_PANE_PATH" worktree add --quiet --detach "$slot" >/dev/null 2>&1 || exit 1
        printf '%s\n' "$slot" > "$FM_FAKE_PANE_FILE"
        ;;
    esac
    exit 0
    ;;
esac
exit 0
SH
  chmod +x "$fakebin/tmux"
  fm_test_fake_sleep_noop "$fakebin"
  printf '%s\n' "$fakebin"
}

make_main_home() {  # <case-dir>
  local case_dir=$1 main pool slot
  main="$case_dir/main-home"
  pool="$case_dir/treehouse/project-pool"
  slot="$pool/1/project"
  fm_test_spawn_home "$main" claude
  fm_git_init_commit "$main/projects/project"
  fm_git_add_origin "$main/projects/project" "$case_dir/origin.git"
  mkdir -p "$pool"
  printf '{"worktrees":[]}\n' > "$pool/treehouse-state.json"
  git -C "$main/projects/project" worktree add --quiet --detach "$slot"
}

make_mate_home() {  # <case-dir> <route>
  local case_dir=$1 route=$2 mate
  mate="$case_dir/mate-home"
  fm_test_spawn_home "$mate" claude
  git clone --quiet "file://$case_dir/origin.git" "$mate/projects/project"
  if [ "$route" = local ]; then
    printf 'schema=fm-apprentice-parent.v1\nroute=local\nparent_home=%s\n' \
      "$case_dir/main-home" > "$mate/.fm-apprentice-parent"
  else
    printf 'schema=fm-apprentice-parent.v1\nroute=remote\nparent_host=parent-machine\n' \
      > "$mate/.fm-apprentice-parent"
  fi
}

run_pool_spawn() {  # <case-dir> <home> <id>
  local case_dir=$1 home=$2 id=$3
  fm_test_spawn_brief "$home" "$id"
  : > "$case_dir/treehouse.log"
  rm -f "$case_dir/pane"
  FM_FAKE_PANE_FILE="$case_dir/pane" \
    FM_FAKE_TREEHOUSE_LOG="$case_dir/treehouse.log" \
    FM_FAKE_DEFAULT_SLOT="$case_dir/treehouse/project-pool/1/project" \
    fm_test_run_spawn "$home" "$home/projects/project" "$case_dir/fake/fakebin" \
    "$id" "$home/projects/project" --scout
}

common_dir_of() {
  CDPATH='' cd -- "$(git -C "$1" rev-parse --path-format=absolute --git-common-dir)" && pwd -P
}

meta_worktree() {  # <home> <id>
  sed -n 's/^worktree=//p' "$1/state/$2.meta"
}

spawn_root_for() {  # <home> [<project>]
  local home=$1
  FM_HOME="$home" /bin/bash -c '. "$1" && fm_treehouse_spawn_root "$2" "$3"' \
    _ "$ROOT/bin/fm-wake-lib.sh" "$home" "${2:-}"
}

test_local_apprentice_pool_root_is_outside_the_home() {
  local case_dir mate home_real root slot dir
  case_dir="$TMP_ROOT/outside-home"
  make_main_home "$case_dir"
  make_mate_home "$case_dir" local
  mate="$case_dir/mate-home"
  printf '%s\n' '@AGENTS.md' > "$mate/CLAUDE.md"
  printf '%s\n' '# apprentice supervisor contract' > "$mate/AGENTS.md"
  home_real=$(CDPATH='' cd -- "$mate" && pwd -P)
  root=$(spawn_root_for "$mate")
  [ -n "$root" ] || fail "a local apprentice spawn root was empty"
  case "$root" in
    "$home_real"|"$home_real"/*) fail "spawn root $root is inside the pondorb home $home_real" ;;
  esac
  slot="$root/.treehouse/project-pool/1/project"
  case "$slot" in
    "$home_real"|"$home_real"/*) fail "slot $slot is inside the pondorb home $home_real" ;;
  esac
  dir=$slot
  while [ -n "$dir" ] && [ "$dir" != / ]; do
    if [ -e "$dir/CLAUDE.md" ] || [ -L "$dir/CLAUDE.md" ]; then
      case "$dir" in
        "$home_real"|"$home_real"/*) fail "ancestor $dir of $slot contains the home's CLAUDE.md" ;;
      esac
    fi
    if [ -e "$dir/AGENTS.md" ] || [ -L "$dir/AGENTS.md" ]; then
      case "$dir" in
        "$home_real"|"$home_real"/*) fail "ancestor $dir of $slot contains the home's AGENTS.md" ;;
      esac
    fi
    [ "$(dirname "$dir")" != "$dir" ] || break
    dir=$(dirname "$dir")
  done
  pass "a local apprentice pool root and slot sit outside the home's CLAUDE.md and AGENTS.md"
}

test_local_apprentice_spawns_from_its_own_clone_pool() {
  local case_dir id out status wt mate root
  case_dir="$TMP_ROOT/local-mate"
  id='mate-pool-own-clone-s1'
  make_pool_fakebin "$case_dir/fake" >/dev/null
  make_main_home "$case_dir"
  make_mate_home "$case_dir" local
  mate="$case_dir/mate-home"
  root=$(spawn_root_for "$mate")
  [ -n "$root" ] || fail "a local apprentice spawn root was empty"

  out=$(run_pool_spawn "$case_dir" "$mate" "$id")
  status=$?
  expect_code 0 "$status" "a local apprentice spawn should launch from its own clone's pool"$'\n'"$out"
  assert_contains "$out" "spawned $id" "the apprentice spawn did not report success"
  assert_not_contains "$out" "not a worktree of project" \
    "the apprentice spawn was handed another clone's slot"
  [ "$(cat "$case_dir/treehouse.log")" = "treehouse --root '$root' get" ] \
    || fail "the apprentice spawn did not root its pool outside the home: $(cat "$case_dir/treehouse.log")"
  wt=$(meta_worktree "$mate" "$id")
  case "$wt" in
    "$root/"*) ;;
    *) fail "the apprentice spawn recorded a worktree outside its own pool: $wt" ;;
  esac
  [ "$(common_dir_of "$wt")" = "$(common_dir_of "$mate/projects/project")" ] \
    || fail "the apprentice slot is not a worktree of the apprentice's own clone"
  [ -f "$(dirname "$wt")/.fm-slot-owner" ] \
    || fail "the apprentice spawn did not claim its own pool slot"
  pass "a local apprentice spawn takes its slot from a pool of its own clone"
}

test_root_home_keeps_the_default_pool() {
  local case_dir id out status main
  case_dir="$TMP_ROOT/root-home"
  id='main-pool-default-s2'
  make_pool_fakebin "$case_dir/fake" >/dev/null
  make_main_home "$case_dir"
  main="$case_dir/main-home"

  out=$(run_pool_spawn "$case_dir" "$main" "$id")
  status=$?
  expect_code 0 "$status" "a root-home spawn should launch from the default pool"$'\n'"$out"
  [ "$(cat "$case_dir/treehouse.log")" = "treehouse get" ] \
    || fail "the root-home spawn changed its pool command: $(cat "$case_dir/treehouse.log")"
  assert_grep "worktree=$case_dir/treehouse/project-pool/1/project" "$main/state/$id.meta" \
    "the root-home spawn did not take the default pool's slot"
  [ ! -e "$main/state/treehouse" ] || fail "the root-home spawn created a home-scoped pool root"
  pass "a root-home spawn keeps Treehouse's default pool"
}

test_remote_seeded_home_keeps_the_default_pool() {
  local case_dir id out status mate
  case_dir="$TMP_ROOT/remote-mate"
  id='remote-pool-default-s3'
  make_pool_fakebin "$case_dir/fake" >/dev/null
  make_main_home "$case_dir"
  make_mate_home "$case_dir" remote
  mate="$case_dir/mate-home"

  out=$(run_pool_spawn "$case_dir" "$mate" "$id")
  status=$?
  [ "$(cat "$case_dir/treehouse.log")" = "treehouse get" ] \
    || fail "a remote-seeded home, the root of its own machine, left the default pool: $(cat "$case_dir/treehouse.log")"
  [ ! -e "$mate/state/treehouse" ] || fail "a remote-seeded home created a home-scoped pool root"
  [ "$status" -ne 0 ] || fail "the shared default slot here belongs to another clone and must still be refused"
  assert_contains "$out" "not a worktree of project" \
    "a slot of another clone was not refused by the worktree-of-project check"
  pass "a remote-seeded home keeps the default pool and the worktree-of-project check stays intact"
}

test_relative_treehouse_root_is_ignored() {
  local case_dir mate home_real user root
  case_dir="$TMP_ROOT/relative-root"
  make_main_home "$case_dir"
  make_mate_home "$case_dir" local
  mate="$case_dir/mate-home"
  user="$case_dir/user-home"
  mkdir -p "$user"
  home_real=$(CDPATH='' cd -- "$mate" && pwd -P)
  root=$(HOME="$user" TREEHOUSE_ROOT=. spawn_root_for "$mate")
  [ -n "$root" ] || fail "a relative TREEHOUSE_ROOT left the spawn root empty"
  case "$root" in
    "$user/.treehouse/fm-apprentice/"*) ;;
    *) fail "relative TREEHOUSE_ROOT was not ignored: $root" ;;
  esac
  case "$root" in
    "$home_real"|"$home_real"/*) fail "ignored relative TREEHOUSE_ROOT still sat under the home: $root" ;;
  esac
  pass "a relative TREEHOUSE_ROOT is ignored in favor of \$HOME/.treehouse"
}

test_treehouse_root_under_the_home_is_refused() {
  local case_dir mate root status
  case_dir="$TMP_ROOT/under-home-root"
  make_main_home "$case_dir"
  make_mate_home "$case_dir" local
  mate="$case_dir/mate-home"
  mkdir -p "$mate/inside"
  root=
  status=0
  root=$(TREEHOUSE_ROOT="$mate/inside" spawn_root_for "$mate") || status=$?
  [ "$status" -ne 0 ] || fail "absolute TREEHOUSE_ROOT under the home was accepted: $root"
  [ -z "$root" ] || fail "a refused spawn root still printed: $root"
  pass "an absolute TREEHOUSE_ROOT under the home is refused"
}

test_root_home_leaves_a_pool_grown_by_another_clone() {
  local case_dir other root other_real
  case_dir="$TMP_ROOT/sibling-root-home"
  make_main_home "$case_dir"
  other="$case_dir/other-root-home"
  fm_test_spawn_home "$other" claude
  git clone --quiet "file://$case_dir/origin.git" "$other/projects/project"
  git -C "$other/projects/project" remote set-url origin \
    "$(git -C "$case_dir/main-home/projects/project" remote get-url origin)"
  root=$(TREEHOUSE_ROOT="$case_dir/treehouse" spawn_root_for "$case_dir/main-home" "$case_dir/main-home/projects/project")
  [ -z "$root" ] || fail "the root home whose own clone grew the default pool left it: $root"
  other_real=$(CDPATH='' cd -- "$case_dir/treehouse" && pwd -P)
  root=$(TREEHOUSE_ROOT="$case_dir/treehouse" spawn_root_for "$other" "$other/projects/project")
  case "$root" in
    "$other_real/fm-home/"?*) ;;
    *) fail "a second root home sharing the origin kept another clone's default pool: '$root'" ;;
  esac
  pass "a root home leaves a default pool grown by another clone of the same origin"
}

test_root_home_leaves_a_pool_grown_by_another_clone
test_local_apprentice_pool_root_is_outside_the_home
test_relative_treehouse_root_is_ignored
test_treehouse_root_under_the_home_is_refused
test_local_apprentice_spawns_from_its_own_clone_pool
test_root_home_keeps_the_default_pool
test_remote_seeded_home_keeps_the_default_pool

echo "# all fm-spawn-apprentice-pool tests passed"
