#!/usr/bin/env bash
# Local-only landing routes: one local apprentice works a single designated
# existing checkout and lands its own task there only after main records that
# task's exact-head approval; every other path keeps local-only work main-owned.
# Every case drives the real seed, handoff, approval, and landing entrypoints
# against disposable repositories.
set -u
# shellcheck source=tests/apprentice-helpers.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/apprentice-helpers.sh"
# shellcheck source=bin/fm-dod-lib.sh
. "$ROOT/bin/fm-dod-lib.sh"

TMP_ROOT=$(fm_test_tmproot fm-apprentice-landing)
fm_git_identity fmtest fmtest@example.invalid

# A main home whose projects/Sandbox links to the play copy, as a local-only
# project with no remote, plus one pre-created apprentice home.
make_tower() {
  T="$TMP_ROOT/$1"
  MAIN="$T/main"
  PLAY="$T/play"
  KAR="$T/kar"
  mkdir -p "$MAIN/data" "$MAIN/state" "$MAIN/projects"
  fm_git_init_commit "$PLAY"
  PLAY=$(cd "$PLAY" && pwd -P)
  BASE=$(git -C "$PLAY" rev-parse HEAD)
  ln -s "$PLAY" "$MAIN/projects/Sandbox"
  printf '%s\n' '- Sandbox [local-only] - walkable ship sandbox (added 2026-12-16)' > "$MAIN/data/projects.md"
  make_home "$KAR"
}

make_home() {
  mark_pondorb_home "$1"
  printf '#!/bin/sh\nexit 0\n' > "$1/bin/fm-guard.sh"
  chmod +x "$1/bin/fm-guard.sh"
}

seed() {  # <id> <home> <project-arg>...
  local id=$1 home=$2
  shift 2
  FM_HOME="$MAIN" FM_APPRENTICE_CHARTER="Sandbox work for $id" FM_APPRENTICE_SCOPE='ship sandbox features' \
    bash "$ROOT/bin/fm-home-seed.sh" "$id" "$home" "$@"
}

# A ready local-only task in <home> whose ship branch lives in the play copy.
make_task() {  # <home> <task> <project-path> [spawn-gen]
  local home=$1 task=$2 project=$3 gen=${4:-fixture-1}
  WT="$T/wt-$task"
  git -C "$PLAY" worktree add -q -b "fm/$task" "$WT"
  printf '%s work\n' "$task" > "$WT/$task.txt"
  git -C "$WT" add "$task.txt"
  git -C "$WT" commit -q -m "$task"
  X=$(git -C "$WT" rev-parse HEAD)
  META="$home/state/$task.meta"
  mkdir -p "$home/state"
  printf 'kind=ship\nmode=local-only\nbranch=fm/%s\nproject=%s\nworktree=%s\nspawn_gen=%s\n' \
    "$task" "$project" "$WT" "$gen" > "$META"
  FM_HOME="$home" fm_dod_accept_ship_done ship local-only "$WT" "$project" \
    "done [at=1790000000]: ready in branch fm/$task" "$home/state" "$task" "$META" \
    || fail "fixture task $task was not accepted as ready"
}

# <task>'s worker in <home> reports ready again with the [at=] stamp <at>.
report_ready() {  # <home> <task> <project-path> <at>
  FM_HOME="$1" fm_dod_accept_ship_done ship local-only "$T/wt-$2" "$3" \
    "done [at=$4]: ready in branch fm/$2" "$1/state" "$2" "$1/state/$2.meta"
}

approve() {  # <apprentice-id> <task> <head>
  FM_HOME="$MAIN" bash "$ROOT/bin/fm-apprentice-land-approve.sh" "$@"
}

land() {  # <home> <task>
  FM_ROOT_OVERRIDE="$1" FM_HOME="$1" FM_STATE_OVERRIDE="$1/state" bash "$ROOT/bin/fm-merge-local.sh" "$2"
}

refused() {  # <label> <command>...
  local label=$1 rc=0
  shift
  REFUSAL=$("$@" 2>&1) || rc=$?
  [ "$rc" -ne 0 ] || fail "$label unexpectedly succeeded: $REFUSAL"
}

assert_play_untouched() {  # <expected-main> <msg>
  [ "$(git -C "$PLAY" rev-parse refs/heads/main)" = "$1" ] || fail "$2: the play copy's main moved"
  [ "$(git -C "$PLAY" symbolic-ref --short HEAD)" = main ] || fail "$2: the play copy left main"
  [ -z "$(git -C "$PLAY" status --porcelain)" ] || fail "$2: the play copy is dirty: $(git -C "$PLAY" status --porcelain)"
}

test_seed_grants_only_the_single_designated_checkout() {
  local routes before
  make_tower seed
  seed kar "$KAR" "Sandbox=$PLAY" >/dev/null || fail 'seeding the landing route failed'
  routes="$MAIN/data/apprentice-landing.md"
  [ -L "$KAR/projects/Sandbox" ] || fail 'the apprentice project is not a link to the designated checkout'
  [ "$(cd "$KAR/projects/Sandbox" && pwd -P)" = "$PLAY" ] || fail 'the apprentice link points elsewhere'
  assert_grep "- Sandbox (apprentice: kar; checkout: $PLAY; added " "$routes" 'the landing route was not recorded'
  assert_grep 'projects: Sandbox;' "$MAIN/data/apprentices.md" 'the registry does not list the project'
  assert_grep '- Sandbox [local-only]' "$KAR/data/projects.md" 'the apprentice home lost the local-only posture'
  FM_HOME="$MAIN" bash "$ROOT/bin/fm-home-seed.sh" validate || fail 'a valid landing route failed validation'
  assert_play_untouched "$BASE" 'seeding'
  [ "$(git -C "$PLAY" worktree list | wc -l | tr -d ' ')" = 1 ] || fail 'seeding created a checkout of the play copy'

  before=$(cksum < "$routes")
  refused 'a bare local-only project' seed bare "$T/bare" Sandbox
  assert_contains "$REFUSAL" 'unless main grants a landing route' 'bare local-only refusal did not explain the route'
  git clone -q "$PLAY" "$T/copy"
  refused 'a separate clone' seed copy "$T/copyhome" "Sandbox=$T/copy"
  assert_contains "$REFUSAL" 'is not the checkout this home designates' 'arbitrary checkout refusal unclear'
  refused 'a relative checkout' seed rel "$T/relhome" 'Sandbox=play'
  assert_contains "$REFUSAL" 'must be an absolute path' 'relative checkout refusal unclear'
  refused 'a second owner' seed rival "$T/rival" "Sandbox=$PLAY"
  assert_contains "$REFUSAL" 'already lands through apprentice kar' 'single-ownership refusal unclear'
  fm_git_init_commit "$MAIN/projects/alpha"
  printf '%s\n' '- alpha [direct-PR] - alpha project (added 2026-12-16)' >> "$MAIN/data/projects.md"
  refused 'a designated checkout for a PR project' seed pr "$T/prhome" "alpha=$MAIN/projects/alpha"
  assert_contains "$REFUSAL" 'only a local-only project takes a designated checkout' 'PR-project refusal unclear'
  [ "$(cksum < "$routes")" = "$before" ] || fail 'a refused seed changed the landing routes'
  [ "$(grep -c '^- ' "$MAIN/data/apprentices.md")" = 1 ] || fail 'a refused seed registered an apprentice'
  local home
  for home in bare copyhome relhome rival prhome; do
    assert_absent "$T/$home" "a refused seed created $home"
  done
  pass 'seeding links one apprentice to the single designated checkout and refuses every other path, owner, or mode'
}

# A seed that fails after linking rolls back only its own link and route, never
# anything under the designated checkout.
test_failed_seed_removes_only_its_link() {
  make_tower rollback
  fm_git_init_commit "$MAIN/projects/beta"
  git -C "$MAIN/projects/beta" remote add origin "file://$T/missing-origin.git"
  printf '%s\n' '- beta [direct-PR] - beta project (added 2026-12-16)' >> "$MAIN/data/projects.md"
  refused 'a seed whose later clone fails' seed kar "$KAR" "Sandbox=$PLAY" beta
  [ ! -e "$KAR/projects/Sandbox" ] && [ ! -L "$KAR/projects/Sandbox" ] || fail 'rollback left the landing link behind'
  [ ! -s "$MAIN/data/apprentice-landing.md" ] || fail 'rollback left the landing route behind'
  [ ! -s "$MAIN/data/apprentices.md" ] || fail 'rollback left the registry entry behind'
  assert_present "$PLAY/README.md" 'rollback removed files from the designated checkout'
  assert_play_untouched "$BASE" 'rollback'
  pass 'a failed seed removes only the link and route it made, never the designated checkout'
}

test_main_approval_lets_the_apprentice_land_the_exact_head() {
  local out
  make_tower land
  seed kar "$KAR" "Sandbox=$PLAY" >/dev/null || fail 'seed failed'
  make_task "$KAR" t1 "$KAR/projects/Sandbox"
  refused 'landing before approval' land "$KAR" t1
  assert_contains "$REFUSAL" 'no main approval is recorded' 'unapproved landing refusal unclear'
  assert_play_untouched "$BASE" 'unapproved landing'
  refused 'an abbreviated head' approve kar t1 "${X:0:12}"
  refused 'a head that is not the ready head' approve kar t1 "$BASE"
  assert_contains "$REFUSAL" "is ready at $X" 'wrong-head approval refusal unclear'
  out=$(approve kar t1 "$X") || fail "approving the ready head failed: $out"
  assert_play_untouched "$BASE" 'approval'
  out=$(land "$KAR" t1 2>&1) || fail "the approved landing failed: $out"
  assert_contains "$out" 'merged fm/t1 into local main' 'landing did not report the fast-forward'
  [ "$(git -C "$PLAY" rev-parse refs/heads/main)" = "$X" ] || fail 'the play copy did not land exactly X'
  [ "$(cat "$PLAY/t1.txt")" = 't1 work' ] || fail 'the play copy files were not updated'
  [ -z "$(git -C "$PLAY" status --porcelain)" ] || fail 'the landing left the play copy dirty'
  pass 'main approves the exact ready head and the apprentice fast-forwards the play copy itself'
}

test_stale_approval_refuses() {
  local y
  make_tower stale
  seed kar "$KAR" "Sandbox=$PLAY" >/dev/null || fail 'seed failed'
  make_task "$KAR" t1 "$KAR/projects/Sandbox"
  approve kar t1 "$X" >/dev/null || fail 'approval failed'
  git -C "$WT" commit -q --allow-empty -m 'after approval'
  y=$(git -C "$WT" rev-parse HEAD)
  sed "s/^local_done_head=.*/local_done_head=$y/" "$META" > "$META.new" && mv "$META.new" "$META"
  refused 'a stale head approval' land "$KAR" t1
  assert_contains "$REFUSAL" 'stale or for other work' 'stale-head refusal unclear'
  assert_play_untouched "$BASE" 'stale head'
  refused 're-approving the old head' approve kar t1 "$X"
  approve kar t1 "$y" >/dev/null || fail 'approving the new ready head failed'
  sed 's/^spawn_gen=.*/spawn_gen=fixture-2/' "$META" > "$META.new" && mv "$META.new" "$META"
  refused 'an approval from before a relaunch' land "$KAR" t1
  assert_contains "$REFUSAL" 'spawn_gen' 'relaunch staleness refusal unclear'
  assert_play_untouched "$BASE" 'relaunched task'
  approve kar t1 "$y" >/dev/null || fail 'approving the relaunched task failed'
  land "$KAR" t1 >/dev/null 2>&1 || fail 'the re-approved landing failed'
  [ "$(git -C "$PLAY" rev-parse refs/heads/main)" = "$y" ] || fail 'the re-approved landing did not land the new head'
  pass 'a newer ready head or a relaunch makes an approval stale until main approves again'
}

# A worker that rebases its ready branch and reports ready again moves the
# ready head, so main approves the rebased commit without a new task; the old
# head's approval never lands it, and the approval still binds that exact head.
test_rebased_ready_report_replaces_the_ready_head() {
  local a b c moved out
  make_tower rebase
  seed kar "$KAR" "Sandbox=$PLAY" >/dev/null || fail 'seed failed'
  make_task "$KAR" t1 "$KAR/projects/Sandbox"
  a=$X
  approve kar t1 "$a" >/dev/null || fail 'approving the first ready head failed'
  git -C "$PLAY" commit -q --allow-empty -m 'main moved on'
  moved=$(git -C "$PLAY" rev-parse HEAD)
  git -C "$WT" rebase -q main || fail 'the fixture rebase failed'
  b=$(git -C "$WT" rev-parse HEAD)
  [ "$b" != "$a" ] || fail 'the rebase did not produce a new head'

  refused 'a re-read of the first ready report' report_ready "$KAR" t1 "$KAR/projects/Sandbox" 1790000000
  [ "$(fm_dod_local_done_head "$META")" = "$a" ] || fail 're-reading the first ready report moved the ready head'
  out=$(report_ready "$KAR" t1 "$KAR/projects/Sandbox" 1790000100) || fail "the rebased ready report was refused: $out"
  [ "$(fm_dod_local_done_head "$META")" = "$b" ] || fail 'the rebased ready report did not record the new head'
  [ "$(grep -c '^local_done_head=' "$META")" = 1 ] || fail 'the ready record holds more than one head'

  refused 'landing on the old head approval' land "$KAR" t1
  assert_contains "$REFUSAL" 'stale or for other work' 'old-approval refusal unclear'
  assert_play_untouched "$moved" 'old-head approval'
  refused 'approving the old head after the re-report' approve kar t1 "$a"
  assert_contains "$REFUSAL" "is ready at $b" 'old-head approval refusal unclear'
  out=$(approve kar t1 "$b") || fail "approving the rebased head failed: $out"

  git -C "$WT" commit -q --allow-empty -m 'after approval'
  c=$(git -C "$WT" rev-parse HEAD)
  refused 'a branch moved after approval' land "$KAR" t1
  assert_play_untouched "$moved" 'moved branch'
  [ "$(fm_dod_local_done_head "$META")" = "$b" ] || fail 'a branch move changed the ready head'
  [ "$c" != "$b" ] || fail 'the post-approval commit did not move the branch'
  git -C "$WT" reset -q --hard "$b"

  out=$(land "$KAR" t1 2>&1) || fail "the approved rebased landing failed: $out"
  [ "$(git -C "$PLAY" rev-parse refs/heads/main)" = "$b" ] || fail 'the play copy did not land exactly the rebased head'
  [ -z "$(git -C "$PLAY" status --porcelain)" ] || fail 'the landing left the play copy dirty'
  pass 'a rebased ready report replaces the ready head; only an approval of that exact head lands it'
}

# A repeated ready report at the same head is the newest accepted report, so
# reading it again after an unreported commit never moves the ready head.
test_repeated_ready_report_never_adopts_an_unreported_commit() {
  local a b out
  make_tower repeat
  seed kar "$KAR" "Sandbox=$PLAY" >/dev/null || fail 'seed failed'
  make_task "$KAR" t1 "$KAR/projects/Sandbox"
  a=$X
  out=$(report_ready "$KAR" t1 "$KAR/projects/Sandbox" 1790000100) || fail "the repeated ready report was refused: $out"
  out=$(report_ready "$KAR" t1 "$KAR/projects/Sandbox" 1790000000) || fail "re-reading the first ready report was refused: $out"
  git -C "$WT" commit -q --allow-empty -m 'unreported work'
  b=$(git -C "$WT" rev-parse HEAD)
  refused 'a re-read of the repeated ready report' report_ready "$KAR" t1 "$KAR/projects/Sandbox" 1790000100
  [ "$(fm_dod_local_done_head "$META")" = "$a" ] || fail 'an unreported commit replaced the ready head'
  out=$(report_ready "$KAR" t1 "$KAR/projects/Sandbox" 1790000200) || fail "reporting the new commit was refused: $out"
  [ "$(fm_dod_local_done_head "$META")" = "$b" ] || fail 'a newer ready report did not record the new commit'
  pass 'a repeated ready report keeps its head until the worker reports the next commit'
}

# A newer ready report whose head is not the task branch's tip never moves the
# ready head, even in a routed apprentice home.
test_ready_report_off_the_task_branch_keeps_the_ready_head() {
  local a
  make_tower offbranch
  seed kar "$KAR" "Sandbox=$PLAY" >/dev/null || fail 'seed failed'
  make_task "$KAR" t1 "$KAR/projects/Sandbox"
  a=$X
  git -C "$WT" checkout -q -b side
  git -C "$WT" commit -q --allow-empty -m 'side work'
  refused 'a ready report from another branch' report_ready "$KAR" t1 "$KAR/projects/Sandbox" 1790000100
  assert_contains "$REFUSAL" 'differs from the recorded head' 'off-branch refusal unclear'
  [ "$(fm_dod_local_done_head "$META")" = "$a" ] || fail 'an off-branch report moved the ready head'
  refused 'approving the off-branch head' approve kar t1 "$(git -C "$WT" rev-parse HEAD)"
  assert_play_untouched "$BASE" 'off-branch report'
  pass 'a ready report at a head off the task branch keeps the recorded ready head'
}

test_dirty_wrong_branch_and_diverged_targets_refuse() {
  local diverged
  make_tower guards
  seed kar "$KAR" "Sandbox=$PLAY" >/dev/null || fail 'seed failed'
  make_task "$KAR" t1 "$KAR/projects/Sandbox"
  approve kar t1 "$X" >/dev/null || fail 'approval failed'

  printf 'wizard edit\n' > "$PLAY/wip.txt"
  refused 'a dirty play copy' land "$KAR" t1
  assert_contains "$REFUSAL" 'dirty working tree' 'dirty refusal unclear'
  [ "$(cat "$PLAY/wip.txt")" = 'wizard edit' ] || fail 'the refusal touched the wizard edit'
  rm -f "$PLAY/wip.txt"

  git -C "$PLAY" checkout -q -b scratch
  refused 'a play copy on another branch' land "$KAR" t1
  assert_contains "$REFUSAL" "is on 'scratch'" 'wrong-branch refusal unclear'
  git -C "$PLAY" checkout -q main
  git -C "$PLAY" branch -q -D scratch

  git -C "$PLAY" commit -q --allow-empty -m 'played on main'
  diverged=$(git -C "$PLAY" rev-parse HEAD)
  refused 'a diverged play copy' land "$KAR" t1
  assert_contains "$REFUSAL" 'not a fast-forward' 'diverged refusal unclear'
  assert_play_untouched "$diverged" 'diverged target'
  pass 'an approved landing still refuses a dirty, wrong-branch, or diverged play copy'
}

test_wrong_owner_cannot_be_approved_or_land() {
  local other="$TMP_ROOT/owner/other" solo="$TMP_ROOT/owner/solo" lone gen_x
  make_tower owner
  seed kar "$KAR" "Sandbox=$PLAY" >/dev/null || fail 'seed failed'
  make_home "$other"
  seed other "$other" --no-projects >/dev/null || fail 'seeding a second apprentice failed'

  make_task "$other" t2 "$PLAY"
  refused 'approving a non-owner' approve other t2 "$X"
  assert_contains "$REFUSAL" 'lands through apprentice kar, not other' 'non-owner approval refusal unclear'
  mkdir -p "$MAIN/state/apprentice-landing/other"
  printf 'schema=fm-apprentice-landing-approval.v1\napprentice=other\ntask=t2\ncheckout=%s\nhead=%s\nspawn_gen=fixture-1\n' \
    "$PLAY" "$X" > "$MAIN/state/apprentice-landing/other/t2.approval"
  refused 'a non-owner landing with a forged approval' land "$other" t2
  assert_contains "$REFUSAL" 'lands through apprentice kar, not other' 'non-owner landing refusal unclear'
  assert_play_untouched "$BASE" 'non-owner landing'

  # A kar approval is bound to kar's task, so it never lands other work.
  make_task "$KAR" t3 "$KAR/projects/Sandbox"
  gen_x=$X
  approve kar t3 "$gen_x" >/dev/null || fail 'approving the owner task failed'
  refused 'approving an unknown task' approve kar t2 "$gen_x"

  # With no route at all an apprentice home lands nothing: main-owned by default.
  make_home "$solo"
  seed solo "$solo" --no-projects >/dev/null || fail 'seeding a route-less apprentice failed'
  fm_git_init_commit "$T/lone"
  lone=$(cd "$T/lone" && pwd -P)
  git -C "$lone" worktree add -q -b fm/t4 "$T/wt-t4"
  git -C "$T/wt-t4" commit -q --allow-empty -m t4
  printf 'kind=ship\nmode=local-only\nbranch=fm/t4\nproject=%s\nworktree=%s\nspawn_gen=fixture-1\n' \
    "$lone" "$T/wt-t4" > "$solo/state/t4.meta"
  FM_HOME="$solo" fm_dod_accept_ship_done ship local-only "$T/wt-t4" "$lone" \
    'done [at=1790000000]: ready in branch fm/t4' "$solo/state" t4 "$solo/state/t4.meta" \
    || fail 'route-less fixture was not accepted'
  refused 'a route-less apprentice landing' land "$solo" t4
  assert_contains "$REFUSAL" 'main has designated no landing route' 'route-less refusal unclear'
  [ "$(git -C "$lone" rev-list --count main)" = 1 ] || fail 'a route-less apprentice moved its checkout'
  pass 'only the route owner can be approved or land, and an apprentice without a route lands nothing'
}

# A link the seed cannot make stops it before any route or registry entry.
test_seed_refuses_when_the_landing_link_cannot_be_made() {
  if [ "$(id -u)" = 0 ]; then
    pass 'unwritable projects directory (skipped: running as root)'
    return
  fi
  make_tower nolink
  mkdir -p "$KAR/projects"
  chmod 555 "$KAR/projects"
  refused 'a seed that cannot link the checkout' seed kar "$KAR" "Sandbox=$PLAY"
  chmod 755 "$KAR/projects"
  assert_contains "$REFUSAL" 'could not link' 'link failure refusal unclear'
  [ ! -s "$MAIN/data/apprentice-landing.md" ] || fail 'a failed link still granted the landing route'
  [ ! -s "$MAIN/data/apprentices.md" ] || fail 'a failed link still registered the apprentice'
  pass 'a seed that cannot link the designated checkout grants nothing'
}

test_remote_routes_never_take_local_only_work() {
  local remote="$TMP_ROOT/remote/far-home" out sha
  make_tower remote
  seed kar "$KAR" "Sandbox=$PLAY" >/dev/null || fail 'seed failed'

  refused 'a remote seed of the local-only project' env FM_HOME="$MAIN" FM_APPRENTICE_CHARTER='far work' \
    FM_APPRENTICE_SCOPE='far work' bash "$ROOT/bin/fm-remote-home-seed.sh" far farhost /srv/root /srv/far Sandbox
  assert_contains "$REFUSAL" 'is local-only and cannot be provisioned remotely' 'remote seed refusal unclear'
  printf -- '- far - remote work (host: farhost; root: /srv/root; home: /srv/far; scope: remote work; projects: ; added 2026-12-18)\n' \
    >> "$MAIN/data/apprentices.md"

  printf -- '- Deck (apprentice: far; checkout: %s; added 2026-12-18)\n' "$T" >> "$MAIN/data/apprentice-landing.md"
  refused 'validating a route to a remote apprentice' env FM_HOME="$MAIN" bash "$ROOT/bin/fm-home-seed.sh" validate
  assert_contains "$REFUSAL" 'names remote apprentice far' 'remote route validation refusal unclear'
  grep -v '^- Deck ' "$MAIN/data/apprentice-landing.md" > "$T/routes" && mv "$T/routes" "$MAIN/data/apprentice-landing.md"

  sha=$(printf '%040d' 0)
  refused 'approving a remote apprentice' approve far t9 "$sha"
  assert_contains "$REFUSAL" 'is on a remote route' 'remote approval refusal unclear'

  if command -v tasks-axi >/dev/null 2>&1; then
    printf '%s\n' '- Reef [local-only forge=external] - unresolvable posture (added 2026-12-18)' >> "$MAIN/data/projects.md"
    printf '## Queued\n- [ ] sandbox-far - sandbox work (repo: Sandbox)\n- [ ] reef-far - reef work (repo: Reef)\n\n## Done\n' > "$MAIN/data/backlog.md"
    refused 'handing unresolvable work to a remote apprentice' env FM_HOME="$MAIN" bash "$ROOT/bin/fm-backlog-handoff.sh" far reef-far
    assert_contains "$REFUSAL" 'does not resolve to a delivery posture' 'remote posture refusal unclear'
    assert_grep 'reef-far' "$MAIN/data/backlog.md" 'a refused posture moved the item to a remote apprentice'
    refused 'handing local-only work to a remote apprentice' env FM_HOME="$MAIN" bash "$ROOT/bin/fm-backlog-handoff.sh" far sandbox-far
    assert_contains "$REFUSAL" 'remote apprentices never take local-only work' 'remote handoff refusal unclear'
    assert_grep 'sandbox-far' "$MAIN/data/backlog.md" 'a refused remote handoff moved the item'
    assert_absent "$MAIN/data/handoff/far.outbox.md" 'a refused remote handoff staged an outbox'
  fi

  # A home bound to its parent by a remote route lands nothing, even approved.
  seed_apprentice_home_marker "$remote" far
  printf '#!/bin/sh\nexit 0\n' > "$remote/bin/fm-guard.sh"
  chmod +x "$remote/bin/fm-guard.sh"
  printf 'schema=fm-apprentice-parent.v1\nroute=remote\nparent_host=mainhost\n' > "$remote/.fm-apprentice-parent"
  make_task "$remote" t9 "$PLAY"
  mkdir -p "$MAIN/state/apprentice-landing/far"
  printf 'schema=fm-apprentice-landing-approval.v1\napprentice=far\ntask=t9\ncheckout=%s\nhead=%s\nspawn_gen=fixture-1\n' \
    "$PLAY" "$X" > "$MAIN/state/apprentice-landing/far/t9.approval"
  refused 'a remote-bound landing' land "$remote" t9
  assert_contains "$REFUSAL" 'remote apprentices never land local-only work' 'remote landing refusal unclear'
  assert_play_untouched "$BASE" 'remote landing'
  out=$(FM_HOME="$MAIN" bash "$ROOT/bin/fm-home-seed.sh" validate 2>&1) || fail "the tower stopped validating: $out"
  pass 'remote seeding, routes, approvals, handoffs, and landings never take local-only work'
}

test_handoff_moves_local_only_work_only_to_the_route_owner() {
  local other="$TMP_ROOT/handoff/other" fakebin out
  if ! command -v tasks-axi >/dev/null 2>&1; then
    pass 'local-only handoff scoping (skipped: tasks-axi not found)'
    return
  fi
  make_tower handoff
  seed kar "$KAR" "Sandbox=$PLAY" >/dev/null || fail 'seed failed'
  make_home "$other"
  seed other "$other" --no-projects >/dev/null || fail 'seeding a second apprentice failed'
  printf '%s\n' '- Deck [local-only] - unrouted local project (added 2026-12-16)' \
    '- Reef [local-only forge=external] - unresolvable posture (added 2026-12-16)' >> "$MAIN/data/projects.md"
  cat > "$MAIN/data/backlog.md" <<'EOF'
## In flight
- [ ] sandbox-live - live main work stays put (repo: Sandbox)

## Queued
- [ ] sandbox-a - sandbox work (repo: Sandbox)
  body line stays with its item
- [ ] deck-a - deck work (repo: Deck)
- [ ] reef-a - reef work (repo: Reef)

## Done
EOF
  printf '## In flight\n\n## Queued\n\n## Done\n' > "$KAR/data/backlog.md"

  refused 'handing route work to a non-owner' env FM_HOME="$MAIN" bash "$ROOT/bin/fm-backlog-handoff.sh" other sandbox-a
  assert_contains "$REFUSAL" 'lands through apprentice kar, not other' 'non-owner handoff refusal unclear'
  refused 'handing unrouted local-only work' env FM_HOME="$MAIN" bash "$ROOT/bin/fm-backlog-handoff.sh" kar deck-a
  assert_contains "$REFUSAL" 'grants apprentice kar no landing route' 'unrouted handoff refusal unclear'
  refused 'handing work with an unresolvable posture' env FM_HOME="$MAIN" bash "$ROOT/bin/fm-backlog-handoff.sh" kar reef-a
  assert_contains "$REFUSAL" 'is registered local-only with forge=external' 'the posture refusal reason was dropped'
  assert_grep 'reef-a' "$MAIN/data/backlog.md" 'a refused posture moved the item'
  refused 'handing live main work' env FM_HOME="$MAIN" bash "$ROOT/bin/fm-backlog-handoff.sh" kar sandbox-live
  assert_grep 'sandbox-a' "$MAIN/data/backlog.md" 'a refused handoff moved the routed item'
  assert_grep 'sandbox-live' "$MAIN/data/backlog.md" 'a refused handoff moved the live item'

  cat > "$MAIN/state/kar.meta" <<EOF
window=pondorb:fm-kar
kind=apprentice
harness=claude
backend=tmux
home=$KAR
worktree=$KAR
EOF
  fakebin=$(make_fake_tmux "$T/fake")
  out=$(FM_HOME="$MAIN" FM_ROOT_OVERRIDE="$ROOT" PATH="$fakebin:$PATH" \
    FM_FAKE_TMUX_WINDOW='pondorb:fm-kar' FM_FAKE_TMUX_LOG="$T/tmux.log" \
    FM_FAKE_TMUX_CAPTURE="$T/fake/pane.txt" FM_SEND_SETTLE=0 FM_SEND_SLEEP=0 FM_SEND_RETRIES=1 \
    bash "$ROOT/bin/fm-backlog-handoff.sh" kar sandbox-a 2>&1) || fail "handing route work to its owner failed: $out"
  assert_grep 'sandbox-a' "$KAR/data/backlog.md" 'the route owner did not receive the item'
  assert_grep 'body line stays with its item' "$KAR/data/backlog.md" 'the item body did not move with it'
  assert_no_grep 'sandbox-a' "$MAIN/data/backlog.md" 'the handed-off item stayed in main'
  assert_grep 'sandbox-live' "$MAIN/data/backlog.md" 'the live main item moved'
  pass 'local-only queued work moves only to its route owner and live main work stays put'
}

fm_test_run test_seed_grants_only_the_single_designated_checkout test_failed_seed_removes_only_its_link \
  test_main_approval_lets_the_apprentice_land_the_exact_head test_stale_approval_refuses \
  test_rebased_ready_report_replaces_the_ready_head test_ready_report_off_the_task_branch_keeps_the_ready_head \
  test_repeated_ready_report_never_adopts_an_unreported_commit test_seed_refuses_when_the_landing_link_cannot_be_made \
  test_dirty_wrong_branch_and_diverged_targets_refuse test_wrong_owner_cannot_be_approved_or_land \
  test_remote_routes_never_take_local_only_work test_handoff_moves_local_only_work_only_to_the_route_owner
