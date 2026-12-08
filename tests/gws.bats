load assert

setup() {
  load helpers
  setup_env
}

state_of() { item_for "$1" | jq -r '.state + "|" + .reason'; }

@test "unpushed worktree is orphaned: never pushed" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat)
  run gws --json
  [ "$status" -eq 0 ]
  [ "$(state_of "$wt")" = "orphaned|never pushed" ]
  [ "$(item_for "$wt" | jq -r .repo)" = "personal/app" ]
}

@test "pushed worktree with no PR or issue is orphaned" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat --push)
  gws --json >/dev/null
  [ "$(state_of "$wt")" = "orphaned|pushed, no PR/issue" ]
}

@test "pushed worktree with an open PR is tracked" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat --push)
  set_prs "$main" '[{"headRefName":"worktree-feat","state":"OPEN","headRefOid":"x","number":12}]'
  gws --json >/dev/null
  [ "$(state_of "$wt")" = "tracked|" ]
  [ "$(item_for "$wt" | jq -r .pr)" = 12 ]
}

@test "branch with a slash and an open PR is tracked" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" feat/x --push)
  set_prs "$main" '[{"headRefName":"feat/x","state":"OPEN","headRefOid":"x","number":3}]'
  gws --json >/dev/null
  [ "$(state_of "$wt")" = "tracked|" ]
}

@test "merged PR at HEAD is done even after the remote branch is deleted" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat --push)
  head=$(git -C "$wt" rev-parse HEAD)
  set_prs "$main" "[{\"headRefName\":\"worktree-feat\",\"state\":\"MERGED\",\"headRefOid\":\"$head\",\"number\":5}]"
  git -C "$main" push -q origin --delete worktree-feat
  git -C "$main" fetch -q --prune origin
  gws --json >/dev/null
  [ "$(state_of "$wt")" = "done|" ]
}

@test "new commits after a merged PR are orphaned" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat --push)
  head=$(git -C "$wt" rev-parse HEAD)
  set_prs "$main" "[{\"headRefName\":\"worktree-feat\",\"state\":\"MERGED\",\"headRefOid\":\"$head\",\"number\":5}]"
  git -C "$main" push -q origin --delete worktree-feat
  git -C "$main" fetch -q --prune origin
  git -C "$wt" commit -q --allow-empty -m more
  gws --json >/dev/null
  [ "$(state_of "$wt")" = "orphaned|commits after merged PR" ]
}

@test "pushed worktree-<N>-* with issue N open is tracked" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-7-feat --push)
  set_issue "$main" 7 OPEN
  gws --json >/dev/null
  [ "$(state_of "$wt")" = "tracked|" ]
  [ "$(item_for "$wt" | jq -r .issue)" = 7 ]
}

@test "pushed worktree-<N>-* with issue N closed is orphaned" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-7-feat --push)
  set_issue "$main" 7 CLOSED
  gws --json >/dev/null
  [ "$(state_of "$wt")" = "orphaned|issue #7 closed" ]
}

@test "detached HEAD worktree is orphaned" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat)
  git -C "$wt" checkout -q --detach
  gws --json >/dev/null
  [ "$(state_of "$wt")" = "orphaned|detached HEAD" ]
}

@test "tracked worktree with uncommitted changes notes local changes" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat --push)
  set_prs "$main" '[{"headRefName":"worktree-feat","state":"OPEN","headRefOid":"x","number":12}]'
  touch "$wt/new-file"
  gws --json >/dev/null
  [ "$(item_for "$wt" | jq -r '.state + "|" + (.local_changes|tostring)')" = "tracked|true" ]
}

@test "unpushed branch with no worktree is listed, fully pushed one is not" {
  main=$(make_repo personal/app)
  git -C "$main" branch pushed-already main
  git -C "$main" checkout -q -b local-only
  echo wip >"$main/wip.txt"
  git -C "$main" add wip.txt
  git -C "$main" commit -q -m wip
  git -C "$main" checkout -q main
  gws --json >/dev/null
  [ "$(jq -r '.items[] | select(.path == "") | .branch + "|" + .reason' "$GWS_CACHE")" = "local-only|never pushed" ]
}

@test "main checkout is not an item" {
  make_repo personal/app >/dev/null
  gws --json >/dev/null
  [ "$(jq '.items | length' "$GWS_CACHE")" = 0 ]
}

@test "repo with no origin remote is unknown" {
  mkdir -p "$GWS_ROOTS/personal/bare"
  git init -q "$GWS_ROOTS/personal/bare"
  gws --json >/dev/null
  [ "$(jq -r '.items[0].state + "|" + .items[0].reason' "$GWS_CACHE")" = "unknown|no origin remote" ]
}

@test "gh failure makes the repo unknown, not skipped" {
  main=$(make_repo personal/app)
  add_worktree "$main" worktree-feat >/dev/null
  touch "$FAKE_GH/app/fail"
  gws --json >/dev/null
  [ "$(jq -r '.items[0].state + "|" + .items[0].reason' "$GWS_CACHE")" = "unknown|gh pr list failed" ]
}

@test "one gh pr list call per repo" {
  main=$(make_repo personal/app)
  add_worktree "$main" a >/dev/null
  add_worktree "$main" b --push >/dev/null
  add_worktree "$main" c --push >/dev/null
  gws --json >/dev/null
  [ "$(gh_calls 'pr list')" = 1 ]
}

@test "worktree whose directory was deleted is still listed" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-gone)
  rm -rf "$wt"
  run gws --json
  [ "$status" -eq 0 ]
  [ "$(state_of "$wt")" = "orphaned|never pushed" ]
}

@test "worktree path with a space works" {
  main=$(make_repo personal/app)
  wt="$BATS_TEST_TMPDIR/with space/feat"
  mkdir -p "$BATS_TEST_TMPDIR/with space"
  git -C "$main" worktree add -q -b worktree-sp "$wt" main
  git -C "$wt" commit -q --allow-empty -m w
  wt=$(cd "$wt" && pwd -P)
  gws --json >/dev/null
  [ "$(state_of "$wt")" = "orphaned|never pushed" ]
}

@test "repos in several tiers are all scanned" {
  a=$(make_repo personal/app)
  b=$(make_repo ravenflight/site)
  add_worktree "$a" x >/dev/null
  add_worktree "$b" y >/dev/null
  gws --json >/dev/null
  [ "$(jq -r '[.items[].repo] | sort | join(",")' "$GWS_CACHE")" = "personal/app,ravenflight/site" ]
  [ "$(jq -r .totals.orphaned "$GWS_CACHE")" = 2 ]
}
@test "table lists orphans and a totals line, hides tracked without -a" {
  main=$(make_repo personal/app)
  add_worktree "$main" lost >/dev/null
  add_worktree "$main" kept --push >/dev/null
  set_prs "$main" '[{"headRefName":"kept","state":"OPEN","headRefOid":"x","number":1}]'
  run gws
  [ "$status" -eq 0 ]
  assert_output --regexp 'lost.*never pushed'
  refute_output --partial "kept"
  assert_output --partial "1 orphaned, 0 unknown, 1 tracked, 0 done"
  run gws -a
  assert_output --partial "kept"
}

@test "table suggests gwclean when items are done" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" fin --push)
  set_prs "$main" "[{\"headRefName\":\"fin\",\"state\":\"MERGED\",\"headRefOid\":\"$(git -C "$wt" rev-parse HEAD)\",\"number\":2}]"
  run gws
  assert_output --partial "gwclean"
}

@test "no repos gives zero totals" {
  run gws --json
  [ "$status" -eq 0 ]
  [ "$(jq -c .totals "$GWS_CACHE")" = '{"done":0,"tracked":0,"orphaned":0,"unknown":0}' ]
}

@test "--refresh writes the cache quietly and skips a fresh one" {
  export GWS_MAX_AGE=900
  main=$(make_repo personal/app)
  add_worktree "$main" a >/dev/null
  run gws --refresh
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -f "$GWS_CACHE" ]
  [ "$(gh_calls 'pr list')" = 1 ]
  gws --refresh
  [ "$(gh_calls 'pr list')" = 1 ]
  gws --refresh -f
  [ "$(gh_calls 'pr list')" = 2 ]
}

@test "table and --json reuse a fresh cache; -f rescans" {
  export GWS_MAX_AGE=900
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" lost)
  run gws
  [ "$(gh_calls 'pr list')" = 1 ]
  assert_output --partial "gws -f rescans"
  gws --json >/dev/null
  gws -a >/dev/null
  [ "$(gh_calls 'pr list')" = 1 ]
  gws -f >/dev/null
  [ "$(gh_calls 'pr list')" = 2 ]
  gws --json -f >/dev/null
  [ "$(gh_calls 'pr list')" = 3 ]
}

@test "table rescans a stale cache" {
  export GWS_MAX_AGE=900
  make_repo personal/app >/dev/null
  gws >/dev/null
  touch -t 202001010000 "$GWS_CACHE"
  gws >/dev/null
  [ "$(gh_calls 'pr list')" = 2 ]
}

@test "--refresh exits quietly while another scan holds the lock" {
  make_repo personal/app >/dev/null
  mkdir -p "$GWS_CACHE.lock"
  run gws --refresh -f
  [ "$status" -eq 0 ]
  [ ! -f "$GWS_CACHE" ]
}

@test "--refresh takes over a stale lock" {
  make_repo personal/app >/dev/null
  mkdir -p "$GWS_CACHE.lock"
  touch -t 202001010000 "$GWS_CACHE.lock"
  run gws --refresh -f
  [ "$status" -eq 0 ]
  [ -f "$GWS_CACHE" ]
  [ ! -d "$GWS_CACHE.lock" ]
}

@test "--refresh --bg returns at once and the scan lands" {
  make_repo personal/app >/dev/null
  run gws --refresh --bg
  [ "$status" -eq 0 ]
  for _ in 1 2 3 4 5 6 7 8 9 10; do [ -f "$GWS_CACHE" ] && break; sleep 0.5; done
  [ -f "$GWS_CACHE" ]
}

@test "unknown argument exits 64" {
  run gws --nope
  [ "$status" -eq 64 ]
}
@test "--here on an orphan prints the reason and exits 2" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat)
  run gws --here "$wt"
  [ "$status" -eq 2 ]
  [ "$output" = "worktree-feat: orphaned (never pushed)" ]
}

@test "--here on a tracked worktree exits 0" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat --push)
  set_prs "$main" '[{"headRefName":"worktree-feat","state":"OPEN","headRefOid":"x","number":4}]'
  run gws --here "$wt"
  [ "$status" -eq 0 ]
  [ "$output" = "worktree-feat: tracked" ]
}

@test "--here defaults to the current directory" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat)
  cd "$wt"
  run gws --here
  [ "$status" -eq 2 ]
}

@test "--here in a main checkout exits 0" {
  main=$(make_repo personal/app)
  run gws --here "$main"
  [ "$status" -eq 0 ]
  [ "$output" = "main checkout" ]
}

@test "--here outside git exits 0 silently" {
  run gws --here "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "--here fails open when gh fails" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-feat --push)
  touch "$FAKE_GH/app/fail"
  run gws --here "$wt"
  [ "$status" -eq 0 ]
  assert_output --partial "unknown"
}

@test "--here handles a path with a space" {
  main=$(make_repo personal/app)
  wt="$BATS_TEST_TMPDIR/with space/feat"
  mkdir -p "$BATS_TEST_TMPDIR/with space"
  git -C "$main" worktree add -q -b worktree-sp "$wt" main
  git -C "$wt" commit -q --allow-empty -m w
  run gws --here "$wt"
  [ "$status" -eq 2 ]
  [ "$output" = "worktree-sp: orphaned (never pushed)" ]
}

@test "a repo with bad gh output is unknown and the rest of the scan lands" {
  a=$(make_repo personal/app)
  b=$(make_repo personal/other)
  add_worktree "$a" x >/dev/null
  wt=$(add_worktree "$b" y)
  touch "$FAKE_GH/app/garbage"
  run gws --json
  [ "$status" -eq 0 ]
  [ "$(jq -r '.items[] | select(.repo == "personal/app") | .state + "|" + .reason' "$GWS_CACHE")" = "unknown|gh pr list returned bad JSON" ]
  [ "$(item_for "$wt" | jq -r .state)" = orphaned ]
  [ -z "$(ls "$GWS_CACHE".?????? 2>/dev/null)" ]
}

# merged <main> <branch> <head>: a merged PR whose head is <head>
merged() { set_prs "$1" "[{\"headRefName\":\"$2\",\"state\":\"MERGED\",\"headRefOid\":\"$3\",\"number\":9}]"; }

@test "items carry head and last commit time; table shows age" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" lost)
  gws --json >/dev/null
  [ "$(item_for "$wt" | jq -r .head)" = "$(git -C "$wt" rev-parse HEAD)" ]
  [ "$(item_for "$wt" | jq -r '.last_commit | type')" = number ]
  run gws
  assert_output --regexp '^orphaned  0d.*lost'
}

@test "gwclean without --yes changes nothing" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" fin --push)
  merged "$main" fin "$(git -C "$wt" rev-parse HEAD)"
  run gwclean
  [ "$status" -eq 0 ]
  assert_output --partial "would remove personal/app $wt fin"
  [ -d "$wt" ]
  git -C "$main" rev-parse -q --verify refs/heads/fin
}

@test "gwclean --yes removes done worktrees and done bare branches" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" fin --push)
  git -C "$main" checkout -q -b bare
  git -C "$main" commit -q --allow-empty -m b
  git -C "$main" checkout -q main
  set_prs "$main" "[{\"headRefName\":\"fin\",\"state\":\"MERGED\",\"headRefOid\":\"$(git -C "$wt" rev-parse HEAD)\",\"number\":1},
    {\"headRefName\":\"bare\",\"state\":\"CLOSED\",\"headRefOid\":\"$(git -C "$main" rev-parse bare)\",\"number\":2}]"
  run gwclean --yes
  [ "$status" -eq 0 ]
  assert_output --partial "2 removed, 0 kept"
  [ ! -d "$wt" ]
  run git -C "$main" rev-parse -q --verify refs/heads/fin
  [ "$status" -ne 0 ]
  run git -C "$main" rev-parse -q --verify refs/heads/bare
  [ "$status" -ne 0 ]
  [ "$(jq .totals.done "$GWS_CACHE")" = 0 ]
}

@test "gwclean --yes never touches orphans, however old" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" lost)
  GIT_COMMITTER_DATE="2020-01-01T00:00:00Z" git -C "$wt" commit -q --allow-empty -m old
  wt2=$(add_worktree "$main" pushed-only --push)
  run gwclean --yes
  [ "$status" -eq 0 ]
  assert_output --partial "0 removed, 0 kept"
  [ -d "$wt" ]
  [ -d "$wt2" ]
}

@test "gwclean --yes keeps a done worktree with uncommitted files" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" fin --push)
  merged "$main" fin "$(git -C "$wt" rev-parse HEAD)"
  touch "$wt/notes.txt"
  run gwclean --yes
  assert_output --partial "keep    personal/app $wt fin (local changes)"
  [ -f "$wt/notes.txt" ]
}

@test "gwclean --yes keeps a branch with commits after the merged PR" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" fin --push)
  merged "$main" fin "$(git -C "$wt" rev-parse HEAD)"
  git -C "$wt" commit -q --allow-empty -m more
  run gwclean --yes
  assert_output --partial "0 removed"
  [ -d "$wt" ]
  [ "$(item_for "$wt" | jq -r .state)" = orphaned ]
}

@test "gwclean --yes removes a locked done worktree" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" fin --push)
  merged "$main" fin "$(git -C "$wt" rev-parse HEAD)"
  git -C "$main" worktree lock "$wt"
  run gwclean --yes
  assert_output --partial "1 removed"
  [ ! -d "$wt" ]
}

@test "gwclean rejects unknown arguments; gws no longer takes --clean" {
  run gwclean --nope
  [ "$status" -eq 64 ]
  run gws --clean
  [ "$status" -eq 64 ]
}

# squash <main> <wt>: land wt's changes on origin/main as one new commit, as a
# squash merge does, so wt's own commits are not ancestors of main
squash() {
  git -C "$1" merge -q --squash "$(git -C "$2" rev-parse HEAD)" >/dev/null
  git -C "$1" commit -q -m squashed
  git -C "$1" push -q origin main
}

@test "squash-merged worktree with no matching PR is done once old enough" {
  export GWS_MIN_AGE=0
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" feat)
  squash "$main" "$wt"
  gws --json >/dev/null
  [ "$(state_of "$wt")" = "done|already in origin/main" ]
  [ "$(item_for "$wt" | jq -c '[.in_base, .remote, .dirty, .base]')" = '[true,false,false,"origin/main"]' ]
}

@test "work already in main stays orphaned while the worktree is new" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" feat)
  squash "$main" "$wt"
  gws --json >/dev/null
  [ "$(state_of "$wt")" = "orphaned|never pushed" ]
  [ "$(item_for "$wt" | jq .in_base)" = true ]
}

@test "work already in main with uncommitted changes is not done" {
  export GWS_MIN_AGE=0
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" feat)
  squash "$main" "$wt"
  touch "$wt/wip"
  gws --json >/dev/null
  [ "$(item_for "$wt" | jq -r .state)" = orphaned ]
}

@test "worktree-<N>-* already in main with issue N open stays tracked" {
  export GWS_MIN_AGE=0
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-7-feat)
  squash "$main" "$wt"
  set_issue "$main" 7 OPEN
  gws --json >/dev/null
  [ "$(state_of "$wt")" = "tracked|" ]
}

@test "a worktree with no commits of its own is done; a changed one is not" {
  export GWS_MIN_AGE=0
  main=$(make_repo personal/app)
  empty=$BATS_TEST_TMPDIR/wt/app/empty
  mkdir -p "$(dirname "$empty")"
  git -C "$main" worktree add -q -b empty "$empty" main
  empty=$(cd "$empty" && pwd -P)
  wt=$(add_worktree "$main" feat)
  gws --json >/dev/null
  [ "$(state_of "$empty")" = "done|already in origin/main" ]
  [ "$(item_for "$wt" | jq -c '[.state, .in_base, .unpushed]')" = '["orphaned",false,1]' ]
}

@test "a branch that conflicts with main is not in main" {
  export GWS_MIN_AGE=0
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" feat)
  echo other >"$main/feat.txt"
  git -C "$main" add feat.txt
  git -C "$main" commit -q -m clash
  git -C "$main" push -q origin main
  gws --json >/dev/null
  [ "$(item_for "$wt" | jq .in_base)" = false ]
}

@test "gwclean fetches the default branch before judging" {
  export GWS_MIN_AGE=0
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" feat)
  other=$BATS_TEST_TMPDIR/other
  git clone -q "$BATS_TEST_TMPDIR/origins/personal/app.git" "$other"
  echo feat >"$other/feat.txt"
  git -C "$other" add feat.txt
  git -C "$other" commit -q -m "landed elsewhere"
  git -C "$other" push -q origin main
  gws --json >/dev/null
  [ "$(item_for "$wt" | jq -r .state)" = orphaned ]
  run gwclean
  assert_output --partial "would remove personal/app $wt feat"
}

@test "gwclean -y and --confirm remove an already-merged worktree" {
  export GWS_MIN_AGE=0
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" feat)
  squash "$main" "$wt"
  run gwclean -y
  [ "$status" -eq 0 ]
  assert_output --partial "1 removed, 0 kept"
  [ ! -d "$wt" ]
  wt=$(add_worktree "$main" feat2)
  squash "$main" "$wt"
  run gwclean --confirm
  assert_output --partial "1 removed, 0 kept"
  [ ! -d "$wt" ]
}

@test "gwclean dry run counts what it would remove and summarizes the rest" {
  main=$(make_repo personal/app)
  fin=$(add_worktree "$main" fin --push)
  merged "$main" fin "$(git -C "$fin" rev-parse HEAD)"
  lost=$(add_worktree "$main" lost)
  touch "$lost/dirty"
  ahead=$(add_worktree "$main" ahead --push)
  git -C "$ahead" commit -q --allow-empty -m more
  run gwclean
  [ "$status" -eq 0 ]
  assert_output --partial "3 items: 1 done, 0 tracked, 2 orphaned, 0 unknown"
  assert_output --partial "orphaned: 1 never pushed; 1 pushed, no PR/issue"
  assert_output --partial "1 without a remote branch, 2 with unpushed commits, 1 with uncommitted changes, 3 with work not in the default branch"
  assert_output --partial "dry run: 1 to remove (1 worktrees, 0 branches), 0 kept"
  assert_output --partial "2 orphaned branches have work not in the default branch"
}

@test "gwclean --push lists, and with -y pushes, orphans with unpushed work" {
  main=$(make_repo personal/app)
  lost=$(add_worktree "$main" lost)
  ahead=$(add_worktree "$main" ahead --push)
  git -C "$ahead" commit -q --allow-empty -m more
  same=$(add_worktree "$main" same --push)
  run gwclean --push
  assert_output --partial "would push personal/app $lost lost"
  assert_output --partial "would push personal/app $ahead ahead"
  refute_output --partial "push personal/app $same"
  run git -C "$main" rev-parse -q --verify refs/remotes/origin/lost
  [ "$status" -ne 0 ]
  run gwclean --push -y
  [ "$status" -eq 0 ]
  assert_output --partial "2 pushed, 0 PRs opened, 0 failed"
  git -C "$main" fetch -q origin
  [ "$(git -C "$main" rev-parse origin/lost)" = "$(git -C "$lost" rev-parse HEAD)" ]
  [ "$(git -C "$main" rev-parse origin/ahead)" = "$(git -C "$ahead" rev-parse HEAD)" ]
  [ "$(gh_calls 'pr create')" = 0 ]
}

@test "gwclean --create-pr pushes and opens PRs; Closes #N on issue branches" {
  main=$(make_repo personal/app)
  plain=$(add_worktree "$main" plain)
  issue=$(add_worktree "$main" worktree-12-thing --push)
  set_issue "$main" 12 CLOSED
  run gwclean --create-pr
  assert_output --partial "would push personal/app $plain plain"
  assert_output --partial "would open PR personal/app $plain plain into main"
  assert_output --partial "would open PR personal/app $issue worktree-12-thing into main"
  [ "$(gh_calls 'pr create')" = 0 ]
  run gwclean --create-pr --confirm
  [ "$status" -eq 0 ]
  assert_output --partial "opened  personal/app $plain plain: https://github.com/fake/app/pull/99"
  assert_output --partial "1 pushed, 2 PRs opened, 0 failed"
  grep -qx -- 'pr create --fill --base main --head plain' "$FAKE_GH/calls"
  grep -q -- 'pr create --base main --head worktree-12-thing --title work on worktree-12-thing --body Closes #12' "$FAKE_GH/calls"
}

@test "gwclean --create-pr reports a failed PR" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" plain --push)
  touch "$FAKE_GH/app/create-fail"
  run gwclean --create-pr -y
  assert_output --partial "PR failed personal/app $wt plain"
  assert_output --partial "0 pushed, 0 PRs opened, 1 failed"
}

@test "gwclean judges nothing in main when the fetch fails" {
  export GWS_MIN_AGE=0
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" feat)
  squash "$main" "$wt"
  git -C "$main" remote set-url origin "$BATS_TEST_TMPDIR/gone.git"
  run gwclean
  [ "$status" -eq 0 ]
  refute_output --partial "would remove personal/app $wt"
  [ "$(item_for "$wt" | jq -c '[.state, .in_base]')" = '["orphaned",null]' ]
}

@test "gwclean --push pushes a branch whose tip only another remote branch has" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" feat --push)
  git -C "$wt" commit -q --allow-empty -m more
  git -C "$wt" push -q origin feat:refs/heads/other
  run gwclean --push
  assert_output --partial "would push personal/app $wt feat"
  run gwclean --push -y
  assert_output --partial "1 pushed, 0 PRs opened, 0 failed"
  git -C "$main" fetch -q origin
  [ "$(git -C "$main" rev-parse origin/feat)" = "$(git -C "$wt" rev-parse HEAD)" ]
}

@test "gwclean --create-pr retries a PR that failed after its push" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" plain)
  git -C "$main" worktree remove "$wt"
  touch "$FAKE_GH/app/create-fail"
  run gwclean --create-pr -y
  assert_output --partial "pushed  personal/app (no worktree) plain"
  assert_output --partial "PR failed personal/app (no worktree) plain"
  rm "$FAKE_GH/app/create-fail"
  run gwclean --create-pr
  assert_output --partial "would open PR personal/app (no worktree) plain into main"
  refute_output --partial "would push"
  run gwclean --create-pr -y
  assert_output --partial "0 pushed, 1 PRs opened, 0 failed"
  run gwclean --create-pr
  refute_output --partial "would open PR"
}

@test "gwclean records a failed PR past a stale pending-list lock" {
  main=$(make_repo personal/app)
  add_worktree "$main" plain >/dev/null
  mkdir "$GWS_CACHE.pending-pr.lock"
  touch -t 202001010000 "$GWS_CACHE.pending-pr.lock"
  touch "$FAKE_GH/app/create-fail"
  run gwclean --create-pr -y
  [ "$status" -eq 0 ]
  grep -qx "personal/app"$'\t'"plain" "$GWS_CACHE.pending-pr"
  [ ! -d "$GWS_CACHE.pending-pr.lock" ]
}

@test "gwclean --create-pr retries a failed PR on a branch whose issue is open" {
  main=$(make_repo personal/app)
  wt=$(add_worktree "$main" worktree-12-thing)
  git -C "$main" worktree remove "$wt"
  set_issue "$main" 12 OPEN
  touch "$FAKE_GH/app/create-fail"
  run gwclean --create-pr -y
  assert_output --partial "PR failed personal/app (no worktree) worktree-12-thing"
  [ "$(jq -r '.items[] | select(.branch == "worktree-12-thing") | .state' "$GWS_CACHE")" = tracked ]
  rm "$FAKE_GH/app/create-fail"
  run gwclean --create-pr -y
  assert_output --partial "0 pushed, 1 PRs opened, 0 failed"
  [ "$(gh_calls 'pr create')" = 2 ]
}
