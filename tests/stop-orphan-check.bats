load assert

setup() {
  load helpers
  setup_env
}

hook() { jq -cn --arg cwd "$1" --argjson active "${2:-false}" '{cwd: $cwd, stop_hook_active: $active}' | stop-orphan-check.sh; }

@test "blocks once for an orphan holding unpushed commits" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat)
  run hook "$wt"
  [ "$status" -eq 0 ]
  [ "$(jq -r .decision <<<"$output")" = block ]
  assert_regex "$(jq -r .reason <<<"$output")" '^gws: worktree-feat: orphaned \(never pushed\)\.'
  run hook "$wt"
  [ -z "$output" ]
}

@test "a new commit nudges again" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat)
  hook "$wt" >/dev/null
  git -C "$wt" commit -q --allow-empty -m more
  run hook "$wt"
  [ "$(jq -r .decision <<<"$output")" = block ]
}

@test "passes when stop_hook_active" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat)
  run hook "$wt" true
  [ -z "$output" ]
}

@test "blocks once for an open PR's branch with unpushed commits" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat --push)
  set_prs "$main" '[{"headRefName":"worktree-feat","state":"OPEN","headRefOid":"x","number":4}]'
  git -C "$wt" commit -q --allow-empty -m more
  git -C "$wt" commit -q --allow-empty -m again
  run hook "$wt"
  [ "$status" -eq 0 ]
  [ "$(jq -r .decision <<<"$output")" = block ]
  reason=$(jq -r .reason <<<"$output")
  assert_regex "$reason" '^gws: worktree-feat: tracked.*, but 2 commit\(s\) at HEAD are on no remote\. Push them'
  assert_regex "$reason" 'only if the operator asked'
  run hook "$wt"
  [ -z "$output" ]
}

@test "blocks for a pushed issue branch with unpushed commits" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-7-feat --push)
  set_issue "$main" 7 OPEN
  git -C "$wt" commit -q --allow-empty -m more
  run hook "$wt"
  [ "$(jq -r .decision <<<"$output")" = block ]
  assert_regex "$(jq -r .reason <<<"$output")" '^gws: worktree-7-feat: tracked.*if the branch has no PR yet, open one\.'
}

@test "the orphan message no longer offers staying local as a peer option" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat)
  run hook "$wt"
  reason=$(jq -r .reason <<<"$output")
  refute_regex "$reason" 'tell the operator why'
  assert_regex "$reason" 'Leave it unpushed only if the operator asked for that'
}

@test "passes when nothing is at risk (no commits off the remotes)" {
  main=$(make_repo personal/app)
  wt=$BATS_TEST_TMPDIR/fresh
  git -C "$main" worktree add -q -b worktree-fresh "$wt" main
  touch "$wt/scratch"
  run hook "$wt"
  [ -z "$output" ]
}

@test "passes in a main checkout and outside git" {
  main=$(make_repo personal/app)
  git -C "$main" commit -q --allow-empty -m local
  run hook "$main"
  [ -z "$output" ]
  run hook "$BATS_TEST_TMPDIR"
  [ -z "$output" ]
}

@test "passes when gh fails" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat --push)
  git -C "$wt" commit -q --allow-empty -m more
  touch "$FAKE_GH/app/fail"
  run hook "$wt"
  [ -z "$output" ]
}

@test "a hanging gh is cut off well under the hook timeout and not retried at the same HEAD" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat --push)
  git -C "$wt" commit -q --allow-empty -m more
  echo 30 >"$FAKE_GH/app/sleep"
  start=$(date +%s)
  run env GWS_HOOK_TIMEOUT=2 bash -c "jq -cn --arg cwd '$wt' '{cwd: \$cwd}' | stop-orphan-check.sh"
  [ -z "$output" ]
  [ $(($(date +%s) - start)) -lt 10 ]
  calls=$(gh_calls)
  run hook "$wt"
  [ -z "$output" ]
  [ "$(gh_calls)" = "$calls" ]
}
