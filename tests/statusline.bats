load assert

setup() {
  load helpers
  setup_env
}

line() { jq -cn --arg d "$1" '{workspace: {current_dir: $d}}' | statusline.sh; }
cache() { # cache <path> <state> <reason> <pr|null> <issue|null> <orphans>
  mkdir -p "$(dirname "$GWS_CACHE")"
  jq -n --arg p "$1" --arg s "$2" --arg r "$3" --argjson pr "$4" --argjson is "$5" --argjson o "$6" \
    '{scanned_at: "x", items: [{repo: "personal/app", path: $p, branch: "b", state: $s, reason: $r,
      pr: $pr, issue: $is, local_changes: false}],
      totals: {done: 0, tracked: 0, orphaned: $o, unknown: 0}}' >"$GWS_CACHE"
}

@test "tracked worktree with issue and PR" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-42-feat)
  cache "$wt" tracked "" 20 42 3
  [ "$(line "$wt")" = "app/worktree-42-feat - #42 tracked (PR #20)" ]
}

@test "orphaned worktree shows its reason" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat)
  cache "$wt" orphaned "never pushed" null null 1
  [ "$(line "$wt")" = "app/worktree-feat - orphan: never pushed" ]
}

@test "uncommitted changes are appended" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat)
  cache "$wt" orphaned "never pushed" null null 1
  touch "$wt/x"
  [ "$(line "$wt")" = "app/worktree-feat - orphan: never pushed, local changes" ]
}

@test "a repo that is not trusted gets no git status, which could run its fsmonitor" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat)
  git init -q "$BATS_TEST_TMPDIR/planted"
  printf '#!/bin/sh\ntouch "%s"\n' "$BATS_TEST_TMPDIR/ran" >"$BATS_TEST_TMPDIR/fsm"
  chmod +x "$BATS_TEST_TMPDIR/fsm"
  git -C "$BATS_TEST_TMPDIR/planted" config core.fsmonitor "$BATS_TEST_TMPDIR/fsm"
  printf 'gitdir: %s\n' "$BATS_TEST_TMPDIR/planted/.git" >"$wt/.git"
  touch "$wt/x"
  [ "$(line "$wt" | grep -c "local changes")" = 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "main checkout shows just the branch" {
  main=$(make_repo personal/app)
  cache /elsewhere tracked "" null null 2
  [ "$(line "$main")" = "app (main)" ]
}

@test "missing cache says not scanned" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat)
  [ "$(line "$wt")" = "app/worktree-feat - not scanned" ]
}

@test "old cache adds its age" {
  main=$(make_repo personal/app)
  cache /elsewhere tracked "" null null 2
  touch -t 202001010000 "$GWS_CACHE"
  assert_regex "$(line "$main")" '^app \(main\) - scan [0-9]+d old$'
}

@test "empty cache file does not break the line" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat)
  : >"$GWS_CACHE"
  [ "$(line "$wt")" = "app/worktree-feat - not scanned" ]
}

@test "outside git shows the directory" {
  mkdir -p "$BATS_TEST_TMPDIR/plain dir"
  [ "$(line "$BATS_TEST_TMPDIR/plain dir")" = "$BATS_TEST_TMPDIR/plain dir" ]
}

@test "a worktree pushed since the scan is not shown as never pushed" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat)
  cache "$wt" orphaned "never pushed" null null 1
  git -C "$wt" push -q -u origin worktree-feat
  [ "$(line "$wt")" = "app/worktree-feat - pushed since scan" ]
}

@test "context and rate limit usage are appended, rounded" {
  main=$(make_repo personal/app)
  out=$(jq -cn --arg d "$main" '{workspace: {current_dir: $d},
    context_window: {used_percentage: 42}, rate_limits: {five_hour: {used_percentage: 60.7}}}' | statusline.sh)
  [ "$out" = "app (main) - ctx 42% - 5h 61%" ]
}

@test "null context and missing rate limits are left out" {
  main=$(make_repo personal/app)
  out=$(jq -cn --arg d "$main" '{workspace: {current_dir: $d}, context_window: {used_percentage: null}}' | statusline.sh)
  [ "$out" = "app (main)" ]
}

@test "zero usage still shows, and rate limits show without context" {
  main=$(make_repo personal/app)
  out=$(jq -cn --arg d "$main" '{workspace: {current_dir: $d},
    rate_limits: {five_hour: {used_percentage: 0}}}' | statusline.sh)
  [ "$out" = "app (main) - 5h 0%" ]
}
