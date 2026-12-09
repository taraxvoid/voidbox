# Cross-repo shortcuts (gde, gre) from .zsh_aliases: repo discovery against real
# git checkouts, and the tables with `gh api graphql` stubbed to canned JSON
# ($Q1 for gde's first request, $Q2 for its second, $QR for gre). Each query
# sent is appended to $QLOG.
load assert

setup() {
  command -v zsh >/dev/null || skip "zsh not installed"
  export GIT_CONFIG_GLOBAL=$BATS_TEST_TMPDIR/gitconfig GIT_CONFIG_NOSYSTEM=1
  export QLOG=$BATS_TEST_TMPDIR/queries
  export GWS_ROOTS=$BATS_TEST_TMPDIR/projects
  checkout personal/one git@github.com:me/one.git
  checkout personal/two https://github.com/me/two
  checkout work/three ssh://git@github.com/org/three.git
  checkout work/one-again https://github.com/me/one.git
  checkout work/elsewhere https://gitlab.com/me/elsewhere.git
  mkdir -p "$GWS_ROOTS/work/not-a-repo"
  export Q1='{"data":{
    "r0":{"nameWithOwner":"me/one","isArchived":false,"defaultBranchRef":{"name":"main"},"environments":{"nodes":[{"name":"prod"},{"name":"preview"}]}},
    "r1":{"nameWithOwner":"me/two","isArchived":true,"defaultBranchRef":{"name":"main"},"environments":{"nodes":[{"name":"prod"}]}},
    "r2":{"nameWithOwner":"org/three","isArchived":false,"defaultBranchRef":{"name":"trunk"},"environments":{"nodes":[{"name":"prod"}]}},
    "r3":null}}'
  export Q2='{"data":{
    "r0":{"nameWithOwner":"me/one","defaultBranchRef":{"name":"main"},
      "e0":{"nodes":[
        {"databaseId":12,"environment":"prod","ref":{"name":"main"},"commit":{"abbreviatedOid":"aaa1111"},"creator":{"login":"me"},"createdAt":"2026-11-29T10:00:00Z","state":"ACTIVE","latestStatus":{"state":"SUCCESS"}},
        {"databaseId":11,"environment":"prod","ref":{"name":"main"},"commit":{"abbreviatedOid":"bbb2222"},"creator":{"login":"me"},"createdAt":"2026-11-28T10:00:00Z","state":"ERROR","latestStatus":{"state":"ERROR"}}]},
      "e1":{"nodes":[
        {"databaseId":13,"environment":"preview","ref":{"name":"feature"},"commit":{"abbreviatedOid":"ccc3333"},"creator":{"login":"me"},"createdAt":"2026-11-29T11:00:00Z","state":"ACTIVE","latestStatus":{"state":"SUCCESS"}}]}},
    "r1":{"nameWithOwner":"org/three","defaultBranchRef":{"name":"trunk"},
      "e0":{"nodes":[
        {"databaseId":21,"environment":"prod","ref":{"name":"trunk"},"commit":{"abbreviatedOid":"ddd4444"},"creator":{"login":"bot"},"createdAt":"2026-11-29T09:00:00Z","state":"ABANDONED","latestStatus":null}]}}}}'
  export QR='{"data":{
    "r0":{"nameWithOwner":"me/one","isArchived":false,"defaultBranchRef":{"target":{"history":{"nodes":[
      {"abbreviatedOid":"aaa1111","checkSuites":{"nodes":[
        {"status":"QUEUED","conclusion":null,"workflowRun":null},
        {"status":"COMPLETED","conclusion":"SUCCESS","workflowRun":{"databaseId":102,"createdAt":"2026-11-29T10:00:00Z","event":"push","workflow":{"databaseId":1,"name":"CI"}}}]}},
      {"abbreviatedOid":"bbb2222","checkSuites":{"nodes":[
        {"status":"COMPLETED","conclusion":"FAILURE","workflowRun":{"databaseId":101,"createdAt":"2026-11-28T10:00:00Z","event":"push","workflow":{"databaseId":1,"name":"CI"}}},
        {"status":"COMPLETED","conclusion":"FAILURE","workflowRun":{"databaseId":100,"createdAt":"2026-11-28T09:00:00Z","event":"schedule","workflow":{"databaseId":2,"name":"Nightly"}}}]}}]}}}},
    "r1":{"nameWithOwner":"org/three","isArchived":false,"defaultBranchRef":{"target":{"history":{"nodes":[
      {"abbreviatedOid":"ddd4444","checkSuites":{"nodes":[
        {"status":"IN_PROGRESS","conclusion":null,"workflowRun":{"databaseId":300,"createdAt":"2026-11-29T12:00:00Z","event":"push","workflow":{"databaseId":3,"name":"Deploy"}}}]}}]}}}},
    "r2":{"nameWithOwner":"me/two","isArchived":true,"defaultBranchRef":{"target":{"history":{"nodes":[
      {"abbreviatedOid":"eee5555","checkSuites":{"nodes":[
        {"status":"COMPLETED","conclusion":"FAILURE","workflowRun":{"databaseId":200,"createdAt":"2026-11-29T12:00:00Z","event":"push","workflow":{"databaseId":4,"name":"CI"}}}]}}]}}}},
    "r3":null}}'
}

# checkout <tier/name> <origin url>: a main checkout under $GWS_ROOTS
checkout() {
  git init -q "$GWS_ROOTS/$1"
  git -C "$GWS_ROOTS/$1" remote add origin "$2"
}

# x <dir> <command>: run command in dir with gh stubbed; a null repo makes gh
# exit 1 after printing the data, as it does on partial GraphQL errors
x() {
  (cd "$1" && zsh -fc 'gh() {
      [[ "$1 $2" == "api graphql" ]] || return 1
      local q=${4#query=} out
      print -r -- $q >>$QLOG
      if [[ $q == *"environments(first"* ]]; then out=$Q1
      elif [[ $q == *deployments* ]]; then out=$Q2
      else out=$QR; fi
      print -r -- $out
      [[ $out != *null}* ]] }
    source "$0"; '"$2" "$BATS_TEST_DIRNAME/../.zsh_aliases")
}

@test "_gx_repos lists GitHub origins of the checkouts below the cwd, deduped" {
  run x "$GWS_ROOTS" _gx_repos
  [ "$status" -eq 0 ]
  assert_output "$(printf '%s\n' me/one me/two org/three)"
}

@test "_gx_repos below a tier covers only that tier" {
  run x "$GWS_ROOTS/personal" _gx_repos
  assert_output "$(printf '%s\n' me/one me/two)"
}

@test "_gx_repos from inside a repo covers every project" {
  mkdir -p "$GWS_ROOTS/work/three/sub"
  run x "$GWS_ROOTS/work/three/sub" _gx_repos
  assert_output "$(printf '%s\n' me/one me/two org/three)"
}

@test "gde -l shows the default branch's latest deployment per repo and environment" {
  run x "$GWS_ROOTS" 'gde -l'
  [ "$status" -eq 0 ]
  refute_output --partial $'\e'
  assert_line --index 0 --regexp '^REPO +ID +ENV +SHA +STATE +BY +AGE$'
  # the abandoned one (rank 1) sorts before the successful one
  assert_line --index 1 --regexp '^org/three +21 +prod +ddd4444 +abandoned +bot'
  assert_line --index 2 --regexp '^me/one +12 +prod +aaa1111 +success +me'
  # older deployments and branch deployments drop out
  refute_output --partial "bbb2222"
  refute_output --partial "preview"
  [ "${#lines[@]}" -eq 3 ]
}

@test "gde asks only unarchived repos with environments for their deployments" {
  x "$GWS_ROOTS" 'gde -l' >/dev/null
  run sed -n 2p "$QLOG"
  assert_output --regexp 'repository\(owner: "me", name: "one"\).*environments: \["prod"\].*environments: \["preview"\]'
  assert_output --partial 'repository(owner: "org", name: "three")'
  refute_output --partial 'name: "two"'
}

@test "gde -l with an environment keeps only that one" {
  Q2=$(jq -c '.data.r1.e0.nodes[0].environment = "staging"' <<<"$Q2") run x "$GWS_ROOTS" 'gde -l staging'
  [ "$status" -eq 0 ]
  assert_line --index 1 --regexp '^org/three +21 +staging'
  [ "${#lines[@]}" -eq 2 ]
}

@test "gde says so when there is nothing deployed" {
  Q1='{"data":{"r0":{"nameWithOwner":"me/one","isArchived":false,"defaultBranchRef":{"name":"main"},"environments":{"nodes":[]}}}}' \
    run x "$GWS_ROOTS" gde
  [ "$status" -eq 0 ]
  assert_output "No deployments of a default branch."
}

@test "gde does not claim nothing is deployed when gh fails" {
  run zsh -fc 'gh() { return 1 }; source "$0"; cd "$GWS_ROOTS"; gde' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 1 ]
  assert_output "GitHub query failed"
}

@test "gre -l shows each workflow's latest default-branch run, failures first" {
  run x "$GWS_ROOTS" 'gre -l'
  [ "$status" -eq 0 ]
  refute_output --partial $'\e'
  assert_line --index 0 --regexp '^REPO +RUN +STATE +WORKFLOW +SHA +EVENT +AGE$'
  # Nightly skipped the newest commit, so its last (failed) run still counts
  assert_line --index 1 --regexp '^me/one +100 +failure +Nightly +bbb2222 +schedule'
  assert_line --index 2 --regexp '^org/three +300 +in_progress +Deploy +ddd4444 +push'
  # CI's newer success replaces its older failure
  assert_line --index 3 --regexp '^me/one +102 +success +CI +aaa1111 +push'
  refute_output --partial " 101 "
  # archived repos drop out
  refute_output --partial "me/two"
  [ "${#lines[@]}" -eq 4 ]
}

@test "gre off a terminal prints the same table" {
  run x "$GWS_ROOTS" gre
  [ "$status" -eq 0 ]
  [ "$output" = "$(x "$GWS_ROOTS" 'gre -l')" ]
}

@test "gre with no repos in scope says so" {
  empty=$BATS_TEST_TMPDIR/empty
  mkdir -p "$empty"
  GWS_ROOTS=$empty run x "$empty" gre
  [ "$status" -eq 0 ]
  assert_output "No workflow runs on a default branch."
  [ ! -e "$QLOG" ]
}

# fzf stub: logs its args to $FZFLOG and its input to $FZFIN, then picks the
# input lines matching the ERE $FZF_PICK
FZF_STUB='fzf() { print -r -- "$*" >>$FZFLOG; tee -a $FZFIN | grep -E -- "$FZF_PICK"; }; '

@test "_gx_pick shows the rows keyed by repo and id and maps the pick back" {
  export FZFLOG=$BATS_TEST_TMPDIR/fzf.log FZFIN=$BATS_TEST_TMPDIR/fzf.in FZF_PICK=$'^me/one\t12\t'
  run x "$GWS_ROOTS" "$FZF_STUB"'rows=$(_gde_rows); _gx_pick "deployed> " $_gde_head $_gde_spec "preview {1} {2}" "$rows"'
  [ "$status" -eq 0 ]
  assert_output --regexp $'^me/one\t12\tprod\taaa1111\tsuccess\tme\t'
  [ "${#lines[@]}" -eq 1 ]
  grep -Fq -- '--with-nth=3..' "$FZFLOG"
  grep -Fq -- 'preview {1} {2}' "$FZFLOG"
  grep -Fq $'\e[32msuccess' "$FZFIN"
}

@test "the gde action menu offers approve on a waiting deployment and reviews in its repo" {
  export FZFLOG=$BATS_TEST_TMPDIR/fzf.log FZFIN=$BATS_TEST_TMPDIR/fzf.in FZF_PICK='^approve$' LOG=$BATS_TEST_TMPDIR/review.log
  export REVIEWS=$'55\tprod\tcan-approve\tDeploy\n56\tprod\tcan-approve\tDeploy\n57\tstaging\tcan-approve\tDeploy'
  export ROW=$'org/three\t21\tprod\tddd4444\twaiting\tbot\t1h'
  run x "$GWS_ROOTS" "$FZF_STUB"'
    _gdr_rows() { print -r -- "$GH_REPO" >>$LOG; print -r -- $REVIEWS }
    _gd_review() { print -r -- "$GH_REPO $1 $2 ${@[5,-1]}" >>$LOG }
    _gde_act $ROW'
  [ "$status" -eq 0 ]
  [ "$(head -2 "$FZFIN")" = $'summary and history\napprove' ]
  grep -Fxq 'reject' "$FZFIN"
  grep -Fxq 'deployments to prod (gdl)' "$FZFIN"
  [ "$(cat "$LOG")" = $'org/three\norg/three approved 1 55 56' ]
}

@test "the gde action menu leaves out approve and reject when nothing waits" {
  export FZFLOG=$BATS_TEST_TMPDIR/fzf.log FZFIN=$BATS_TEST_TMPDIR/fzf.in FZF_PICK='^nothing$'
  export ROW=$'me/one\t12\tprod\taaa1111\tsuccess\tme\t1h'
  run x "$GWS_ROOTS" "$FZF_STUB"'_gdr_rows() { return 1 }; _gde_act $ROW'
  [ "$status" -eq 1 ]
  refute grep -Eq '^(approve|reject)$' "$FZFIN"
  grep -Fxq 'browser' "$FZFIN"
}

@test "the gre action menu shows a failed run's logs in its repo" {
  export FZFLOG=$BATS_TEST_TMPDIR/fzf.log FZFIN=$BATS_TEST_TMPDIR/fzf.in FZF_PICK='^failed logs' LOG=$BATS_TEST_TMPDIR/grf.log
  export ROW=$'me/one\t100\tfailure\tNightly\tbbb2222\tschedule\t1d'
  run x "$GWS_ROOTS" "$FZF_STUB"'grf() { print -r -- "$GH_REPO $*" >>$LOG }; _gre_act $ROW'
  [ "$status" -eq 0 ]
  [ "$(head -2 "$FZFIN")" = $'failed logs (grf)\nrerun failed' ]
  [ "$(cat "$LOG")" = "me/one 100" ]
}

@test "the gre action menu offers watch, not failed logs, on a running run" {
  export FZFLOG=$BATS_TEST_TMPDIR/fzf.log FZFIN=$BATS_TEST_TMPDIR/fzf.in FZF_PICK='^nothing$'
  export ROW=$'org/three\t300\tin_progress\tDeploy\tddd4444\tpush\t1h'
  run x "$GWS_ROOTS" "$FZF_STUB"'_gre_act $ROW'
  [ "$status" -eq 1 ]
  [ "$(head -1 "$FZFIN")" = 'watch (grw)' ]
  refute grep -q '^failed logs' "$FZFIN"
}
