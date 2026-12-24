# Cross-repo shortcuts (gde, gre, gpe, gme, gie) from .zsh_aliases: repo discovery against real
# git checkouts, and the tables with `gh api graphql` stubbed to canned JSON
# ($Q1 for gde's first request, $Q2 for its second, $QR for gre, $QP for gpe, $QI for gie). Each query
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
  export QP='{"data":{"viewer":{"login":"me"},
    "r0":{"nameWithOwner":"me/one","isArchived":false,"pullRequests":{"nodes":[
      {"number":7,"title":"green\tone","isDraft":false,"author":{"login":"me"},"reviewDecision":"APPROVED","updatedAt":"2026-11-29T10:00:00Z",
        "commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"SUCCESS"}}}]}},
      {"number":5,"title":"red one","isDraft":false,"author":{"login":"renovate"},"reviewDecision":"CHANGES_REQUESTED","updatedAt":"2026-11-28T10:00:00Z",
        "commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"FAILURE"}}}]}}]}},
    "r1":{"nameWithOwner":"me/two","isArchived":true,"pullRequests":{"nodes":[
      {"number":1,"title":"archived","isDraft":false,"author":{"login":"me"},"reviewDecision":null,"updatedAt":"2026-11-28T10:00:00Z",
        "commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"FAILURE"}}}]}}]}},
    "r2":{"nameWithOwner":"org/three","isArchived":false,"pullRequests":{"nodes":[
      {"number":9,"title":"waiting","isDraft":true,"author":{"login":"bot"},"reviewDecision":"REVIEW_REQUIRED","updatedAt":"2026-11-29T09:00:00Z",
        "commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"EXPECTED"}}}]}},
      {"number":8,"title":"no checks","isDraft":false,"author":null,"reviewDecision":null,"updatedAt":"2026-11-29T09:00:00Z",
        "commits":{"nodes":[{"commit":{"statusCheckRollup":null}}]}}]}},
    "r3":null}}'
  export QI='{"data":{"viewer":{"login":"me"},
    "r0":{"nameWithOwner":"me/one","isArchived":false,"issues":{"nodes":[
      {"number":3,"title":"newest, not mine","author":{"login":"other"},"assignees":{"nodes":[]},"labels":{"nodes":[]},"updatedAt":"2026-11-29T12:00:00Z"},
      {"number":2,"title":"by me","author":{"login":"me"},"assignees":{"nodes":[]},"labels":{"nodes":[{"name":"bug"},{"name":"ux"}]},"updatedAt":"2026-11-20T10:00:00Z"}]}},
    "r1":{"nameWithOwner":"org/three","isArchived":false,"issues":{"nodes":[
      {"number":4,"title":"assigned to me","author":{"login":"other"},"assignees":{"nodes":[{"login":"pal"},{"login":"me"}]},"labels":{"nodes":[]},"updatedAt":"2026-11-01T10:00:00Z"},
      {"number":1,"title":"older","author":{"login":"other"},"assignees":{"nodes":[{"login":"pal"}]},"labels":{"nodes":[]},"updatedAt":"2026-11-02T10:00:00Z"}]}},
    "r2":null}}'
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
      if [[ $q == *"pullRequests("* ]]; then out=$QP
      elif [[ $q == *"issues("* ]]; then out=$QI
      elif [[ $q == *"environments(first"* ]]; then out=$Q1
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

@test "gde -l also shows older deployments still unfinished since the last success" {
  # newest to oldest: blocked, waiting on a review, failed, success, forgotten review
  Q2=$(jq -c '.data.r1.e0.nodes = [
      [35, "PENDING", null], [34, "WAITING", "WAITING"], [33, "ERROR", "ERROR"],
      [32, "ACTIVE", "SUCCESS"], [31, "WAITING", "WAITING"]
    ] | .data.r1.e0.nodes |= map({databaseId: .[0], environment: "prod", ref: {name: "trunk"},
      commit: {abbreviatedOid: "ddd44\(.[0])"}, creator: {login: "bot"}, createdAt: "2026-11-29T09:00:00Z",
      state: .[1], latestStatus: (if .[2] then {state: .[2]} else null end)})' <<<"$Q2") \
    run x "$GWS_ROOTS" 'gde -l'
  [ "$status" -eq 0 ]
  assert_line --index 1 --regexp '^org/three +35 +prod +ddd4435 +pending '
  assert_line --index 2 --regexp '^org/three +34 +prod +ddd4434 +waiting '
  assert_line --index 3 --regexp '^me/one +12 '
  [ "${#lines[@]}" -eq 4 ]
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

@test "a query that gets no data is retried once" {
  run zsh -fc 'gh() {
      print x >>$QLOG
      if [[ $(wc -l <$QLOG) -eq 1 ]]; then print -u2 "gh: HTTP 504"; return 1; fi
      print -r -- "$QP" }
    source "$0"; cd "$GWS_ROOTS"; gpe -l' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 0 ]
  assert_line --index 0 --regexp '^REPO +PR '
  refute_output --partial "failed"
  [ "$(wc -l <"$QLOG")" -eq 2 ]
}

@test "a query that fails twice says why and leaves no temp file" {
  export TMPDIR=$BATS_TEST_TMPDIR/tmp
  mkdir "$TMPDIR"
  run zsh -fc 'gh() { print x >>$QLOG; print -u2 "gh: HTTP 504"; return 1 }
    source "$0"; cd "$GWS_ROOTS"; gpe -l' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 1 ]
  assert_output "GitHub query failed: HTTP 504"
  [ "$(wc -l <"$QLOG")" -eq 2 ]
  [ -z "$(ls -A "$TMPDIR")" ]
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
  export REVIEWS=$'55\tprod\tcan-approve\tDeploy\ttrunk\tddd4444\n56\tprod\tcan-approve\tDeploy\ttrunk\tddd4444\n57\tstaging\tcan-approve\tDeploy\ttrunk\tddd4444\n58\tprod\tcan-approve\tDeploy\ttrunk\teee5555'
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

@test "gpe -l shows open PRs across repos, failing checks first" {
  run x "$GWS_ROOTS" 'gpe -l'
  [ "$status" -eq 0 ]
  refute_output --partial $'\e'
  assert_line --index 0 --regexp '^REPO +PR +CHECKS +REVIEW +BY +AGE +TITLE$'
  assert_line --index 1 --regexp '^me/one +5 +failure +changes_requested +renovate +[0-9]+d +red one$'
  # EXPECTED (a required check not reported yet) counts as pending; drafts say so
  assert_line --index 2 --regexp '^org/three +9 +pending +draft +bot +'
  # your own PR says "you", tabs in a title become spaces
  assert_line --index 3 --regexp '^me/one +7 +success +approved +you +[0-9]+d +green one$'
  assert_line --index 4 --regexp '^org/three +8 +none +none +ghost +'
  # archived repos drop out
  refute_output --partial "me/two"
  [ "${#lines[@]}" -eq 5 ]
}

@test "gpe asks for the viewer and every repo in one request" {
  x "$GWS_ROOTS" 'gpe -l' >/dev/null
  [ "$(wc -l <"$QLOG")" -ge 1 ]
  run cat "$QLOG"
  assert_output --partial 'viewer { login }'
  assert_output --partial 'repository(owner: "me", name: "two")'
  assert_output --partial 'repository(owner: "org", name: "three")'
  [ "$(grep -c 'viewer' "$QLOG")" -eq 1 ]
}

@test "gpe says so when nothing is open" {
  QP='{"data":{"viewer":{"login":"me"},"r0":{"nameWithOwner":"me/one","isArchived":false,"pullRequests":{"nodes":[]}}}}' \
    run x "$GWS_ROOTS" gpe
  [ "$status" -eq 0 ]
  assert_output "No open PRs."
}

@test "gie -l shows open issues across repos, assigned to you first, then yours, then by update" {
  run x "$GWS_ROOTS" 'gie -l'
  [ "$status" -eq 0 ]
  refute_output --partial $'\e'
  assert_line --index 0 --regexp '^REPO +ISSUE +BY +ASSIGNED +LABELS +AGE +TITLE$'
  assert_line --index 1 --regexp '^org/three +4 +other +pal,you +- +[0-9]+d +assigned to me$'
  assert_line --index 2 --regexp '^me/one +2 +you +- +bug,ux +[0-9]+d +by me$'
  assert_line --index 3 --regexp '^me/one +3 +other +- +- +'
  assert_line --index 4 --regexp '^org/three +1 +other +pal +- +'
  [ "${#lines[@]}" -eq 5 ]
}

@test "gie off a terminal prints the same table" {
  run x "$GWS_ROOTS" gie
  [ "$status" -eq 0 ]
  [ "$output" = "$(x "$GWS_ROOTS" 'gie -l')" ]
}

@test "the gpe pick opens the gps action menu from that repo's checkout, then comes back" {
  export FZFLOG=$BATS_TEST_TMPDIR/fzf.log FZFIN=$BATS_TEST_TMPDIR/fzf.in FZF_PICK=$'^org/three\t9\t' LOG=$BATS_TEST_TMPDIR/act.log
  run x "$GWS_ROOTS" "$FZF_STUB"'[[ -t 1 ]] || { _gx_list() { return 1 } }
    _gh_pr_act() { print -r -- "$GH_REPO $PWD $*" >>$LOG }
    gpe; print -r -- "back in $PWD"'
  [ "$status" -eq 0 ]
  [ "$(cat "$LOG")" = "org/three $(cd "$GWS_ROOTS" && pwd -P)/work/three 9" ]
  assert_output --partial "org/three#9"
  assert_output --partial "back in $GWS_ROOTS"
  grep -Fq -- 'gh pr checks {2} -R {1}' "$FZFLOG"
}

@test "_gx_in stays in the checkout when the action moved on" {
  export LOG=$BATS_TEST_TMPDIR/act.log
  git -C "$GWS_ROOTS/personal/one" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
  run x "$GWS_ROOTS" '_gx_in me/one git switch -q -c feature; print -r -- "now in $PWD"'
  [ "$status" -eq 0 ]
  assert_output "now in $(cd "$GWS_ROOTS" && pwd -P)/personal/one"
}

@test "the gie pick opens the gis action menu in that repo" {
  export FZFLOG=$BATS_TEST_TMPDIR/fzf.log FZFIN=$BATS_TEST_TMPDIR/fzf.in FZF_PICK=$'^me/one\t2\t' LOG=$BATS_TEST_TMPDIR/act.log
  run x "$GWS_ROOTS" "$FZF_STUB"'[[ -t 1 ]] || { _gx_list() { return 1 } }
    _gh_issue_act() { print -r -- "$GH_REPO $PWD $*" >>$LOG }
    gie'
  [ "$status" -eq 0 ]
  [ "$(cat "$LOG")" = "me/one $(cd "$GWS_ROOTS" && pwd -P)/personal/one 2" ]
}

@test "the gps action menu offers edit" {
  export FZFLOG=$BATS_TEST_TMPDIR/fzf.log FZFIN=$BATS_TEST_TMPDIR/fzf.in FZF_PICK='^edit$' LOG=$BATS_TEST_TMPDIR/gh.log
  run zsh -fc "$FZF_STUB"'gh() { print -r -- "$*" >>$LOG }; source "$0"; _gh_pr_act 12' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 0 ]
  [ "$(cat "$LOG")" = "pr edit 12" ]
}

# gme needs a terminal and an fzf binary (CI has none): GME swaps out the terminal
# check, fakes the binary, and stubs gpm to log its args and fail for repo $FAIL
GME='functions[gme]=${functions[gme]/-t 1/-n 1}
  commands[fzf]=/usr/bin/false
  gpm() { print -r -- "$*" >>$LOG; [[ $2 != ${FAIL:-} ]] }
'

@test "gme runs gpm once per picked repo, with that repo's PRs and the flags" {
  export FZFLOG=$BATS_TEST_TMPDIR/fzf.log FZFIN=$BATS_TEST_TMPDIR/fzf.in LOG=$BATS_TEST_TMPDIR/gpm.log
  export FZF_PICK=$'^(me/one\t(5|7)|org/three\t9)\t'
  run x "$GWS_ROOTS" "$FZF_STUB$GME"'gme --no-auto -t "a subject"'
  [ "$status" -eq 0 ]
  [ "$(cat "$LOG")" = "$(printf '%s\n' '-R me/one 5 7 --no-auto -t a subject' '-R org/three 9 --no-auto -t a subject')" ]
  grep -Fq -- '--multi' "$FZFLOG"
}

@test "gme carries on after a failed repo, but stops there with -y" {
  export FZFLOG=$BATS_TEST_TMPDIR/fzf.log FZFIN=$BATS_TEST_TMPDIR/fzf.in LOG=$BATS_TEST_TMPDIR/gpm.log
  export FZF_PICK=$'^(me/one\t5|org/three\t9)\t' FAIL=me/one
  run x "$GWS_ROOTS" "$FZF_STUB$GME"'gme'
  [ "$status" -eq 1 ]
  [ "$(wc -l <"$LOG")" -eq 2 ]
  rm "$LOG"
  run x "$GWS_ROOTS" "$FZF_STUB$GME"'gme -y'
  [ "$status" -eq 1 ]
  [ "$(cat "$LOG")" = "-R me/one 5 -y" ]
  # gpm reads --auto as a flag even where it is another flag's value
  rm "$LOG"
  run x "$GWS_ROOTS" "$FZF_STUB$GME"'gme -t --auto'
  [ "$(cat "$LOG")" = "-R me/one 5 -t --auto" ]
}

@test "gme merges nothing when the pick is cancelled, a PR is named or there is no terminal" {
  export FZFLOG=$BATS_TEST_TMPDIR/fzf.log FZFIN=$BATS_TEST_TMPDIR/fzf.in LOG=$BATS_TEST_TMPDIR/gpm.log FZF_PICK='^nothing$'
  run x "$GWS_ROOTS" "$FZF_STUB$GME"'gme'
  [ "$status" -eq 1 ]
  run x "$GWS_ROOTS" "$FZF_STUB$GME"'gme 5'
  [ "$status" -eq 2 ]
  run x "$GWS_ROOTS" "$FZF_STUB$GME"'gme -R me/one'
  [ "$status" -eq 2 ]
  run x "$GWS_ROOTS" 'gpm() { print x >>$LOG }; gme -y'
  [ "$status" -eq 1 ]
  assert_output --partial "needs a terminal"
  [ ! -e "$LOG" ]
}
