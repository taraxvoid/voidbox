load assert

setup() {
  load helpers
  setup_env
}

guard() { jq -cn --arg c "$1" '{tool_name: "Bash", tool_input: {command: $c}}' | gh-api-guard.sh; }

@test "ignores commands that are not gh api" {
  run guard "gh pr view 3"
  [ "$status" -eq 0 ] && [ -z "$output" ]
  run guard "curl -X POST https://example.com -f"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "ignores non-Bash tools" {
  run bash -c 'echo "{\"tool_name\":\"Edit\"}" | gh-api-guard.sh'
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "lets plain reads through silently" {
  run guard "gh api repos/o/r/pulls/1/comments --paginate --jq '.[].body'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
  run guard "gh api -H 'Accept: application/vnd.github+json' repos/o/r"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "allows an explicit GET in any spelling" {
  for c in "-X GET" "-XGET" "--method GET" "--method=get"; do
    run guard "gh api $c repos/o/r"
    [ "$status" -eq 0 ]
  done
}

@test "denies non-GET methods in every spelling" {
  for c in "-X POST" "-XPOST" "-X DELETE" "--method PATCH" "--method=PUT"; do
    run guard "gh api repos/o/r $c"
    [ "$status" -eq 2 ]
    run guard "gh api $c repos/o/r"
    [ "$status" -eq 2 ]
  done
}

@test "denies body flags, which turn the call into a POST" {
  for c in "-f a=b" "-fa=b" "-F a=@file" "--field a=b" "--field=a=b" "--raw-field a=b" "--input body.json"; do
    run guard "gh api repos/o/r/issues $c"
    [ "$status" -eq 2 ]
    run guard "gh api $c repos/o/r/issues"
    [ "$status" -eq 2 ]
  done
}

@test "asks for graphql mutations instead of denying their -f query" {
  run guard "gh api graphql -f id=X -f query='mutation(\$id:ID!){resolveReviewThread(input:{threadId:\$id}){thread{id}}}'"
  [ "$status" -eq 0 ]
  [ "$(jq -r .hookSpecificOutput.permissionDecision <<<"$output")" = ask ]
  run guard "gh api graphql -f query='MUTATION{x}'"
  [ "$(jq -r .hookSpecificOutput.permissionDecision <<<"$output")" = ask ]
}

@test "allows a lone read-only graphql query" {
  run guard "gh api graphql -f query='{viewer{login}}'"
  [ "$status" -eq 0 ]
  [ "$(jq -r .hookSpecificOutput.permissionDecision <<<"$output")" = allow ]
  run guard "gh api graphql -F owner='{owner}' -f query='query { repository { pullRequests { nodes { id } } } }' --jq '.data | length'"
  [ "$(jq -r .hookSpecificOutput.permissionDecision <<<"$output")" = allow ]
}

@test "asks for graphql it cannot prove read-only" {
  for c in \
    "gh api graphql -f query='{viewer{login}}' && rm -rf x" \
    "gh api graphql -f query='{viewer{login}}'; echo hi" \
    "gh api graphql -f query='{viewer{login}}' | cat" \
    "gh api graphql -f query='{viewer{login}}' > out" \
    "gh api graphql -F query=@q.graphql" \
    "gh api graphql --input q.json" \
    "gh api graphql -f query=\"\$(cat q)\"" \
    "echo hi && gh api graphql -f query='{viewer{login}}'"; do
    run guard "$c"
    [ "$status" -eq 0 ]
    [ "$(jq -r .hookSpecificOutput.permissionDecision <<<"$output")" = ask ]
  done
}

@test "finds gh api after other commands and on later lines" {
  run guard "cd x && gh api repos/o/r -X POST"
  [ "$status" -eq 2 ]
  run guard $'echo hi\ngh api repos/o/r --input b.json'
  [ "$status" -eq 2 ]
}

@test "checks every gh api in a chain" {
  run guard "gh api repos/o/r; gh api repos/o/r -f a=b"
  [ "$status" -eq 2 ]
}

@test "does not blame flags that belong to another command" {
  run guard "gh api repos/o/r; git commit -F msg.txt"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

rewritten() { jq -r '.hookSpecificOutput.updatedInput.command // empty' <<<"$output"; }

@test "quotes bare {owner}/{repo} placeholders so the sandbox exclusion still matches" {
  run guard "gh api repos/{owner}/{repo}/pulls -q '.[0].number'"
  [ "$status" -eq 0 ]
  [ "$(rewritten)" = "gh api 'repos/{owner}/{repo}/pulls' -q '.[0].number'" ]
}

@test "leaves already-quoted placeholders and literal repos alone" {
  run guard "gh api 'repos/{owner}/{repo}/pulls' -q '.[0].number'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
  run guard "gh api repos/o/r/pulls -q '.[0].number'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "does not rewrite placeholders outside gh api" {
  run guard "echo repos/{owner}/{repo}"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "keeps the graphql decision when it also rewrites" {
  run guard "gh api graphql -f query='{viewer{login}}' -f o={owner}"
  [ "$status" -eq 0 ]
  [ "$(jq -r .hookSpecificOutput.permissionDecision <<<"$output")" = allow ]
  [ "$(rewritten)" = "gh api graphql -f query='{viewer{login}}' -f 'o={owner}'" ]
  run guard "gh api graphql -f query='mutation{x}' -f o={owner}"
  [ "$(jq -r .hookSpecificOutput.permissionDecision <<<"$output")" = ask ]
}

@test "CLAUDE_ALLOW_GH_API_WRITES=1 lifts the block" {
  CLAUDE_ALLOW_GH_API_WRITES=1 run guard "gh api repos/o/r -X POST"
  [ "$status" -eq 0 ]
}

@test "leaves the reply-thread and resolve-thread aliases alone" {
  run guard "gh reply-thread 12 345 'looks fixed in abc123'"
  [ "$status" -eq 0 ] && [ -z "$output" ]
  run guard "gh resolve-thread PRRT_kwDOabc"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "the review-thread aliases are allowed in the fragment and defined in gh config" {
  frag="$BATS_TEST_DIRNAME/../.claude/settings.fragment.json"
  cfg="$BATS_TEST_DIRNAME/../.config/gh/config.yml"
  for a in reply-thread resolve-thread; do
    [ "$(jq --arg r "Bash(gh $a *)" '.permissions.allow | index($r) != null' "$frag")" = true ]
    [ "$(yq ".aliases.\"$a\" | test(\"^!.*gh api \")" "$cfg")" = true ]
  done
  # the graphql alias is pinned to the one resolve mutation
  [ "$(yq '.aliases."resolve-thread" | test("resolveReviewThread")' "$cfg")" = true ]
}

# alias_run <alias> args...: run the alias body the way gh does (sh -c body -- args)
# with a stub gh that records its argv, one per line, in $BATS_TEST_TMPDIR/argv
alias_run() {
  local a=$1 body
  shift
  body=$(yq ".aliases.\"$a\"" "$BATS_TEST_DIRNAME/../.config/gh/config.yml")
  body=${body#!}
  mkdir -p "$BATS_TEST_TMPDIR/stub"
  printf '#!/bin/sh\nprintf "%%s\\n" "$@" > "%s/argv"\n' "$BATS_TEST_TMPDIR" >"$BATS_TEST_TMPDIR/stub/gh"
  chmod +x "$BATS_TEST_TMPDIR/stub/gh"
  rm -f "$BATS_TEST_TMPDIR/argv"
  PATH=$BATS_TEST_TMPDIR/stub:$PATH run sh -c "$body" -- "$@"
}

@test "reply-thread posts to the reply endpoint with numeric ids" {
  alias_run reply-thread 12 345 'looks fixed'
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$BATS_TEST_TMPDIR/argv")" = api ]
  [ "$(sed -n 2p "$BATS_TEST_TMPDIR/argv")" = 'repos/{owner}/{repo}/pulls/12/comments/345/replies' ]
  grep -Fxq 'body=looks fixed' "$BATS_TEST_TMPDIR/argv"
}

@test "reply-thread refuses ids that could reroute the request" {
  for bad in '123/reviews#' '1?x=2' '12/../3' '' 'abc' '1 2'; do
    alias_run reply-thread "$bad" 345 body
    [ "$status" -eq 2 ]
    [ ! -e "$BATS_TEST_TMPDIR/argv" ]
    alias_run reply-thread 12 "$bad" body
    [ "$status" -eq 2 ]
    [ ! -e "$BATS_TEST_TMPDIR/argv" ]
  done
}

@test "resolve-thread sends the fixed mutation with the id as a variable" {
  alias_run resolve-thread PRRT_kwDOabc
  [ "$status" -eq 0 ]
  grep -Fxq 'id=PRRT_kwDOabc' "$BATS_TEST_TMPDIR/argv"
  grep -Fq 'resolveReviewThread(input:{threadId:$id})' "$BATS_TEST_TMPDIR/argv"
}

@test "coderabbit-review is allowed and posts only the fixed comment" {
  frag="$BATS_TEST_DIRNAME/../.claude/settings.fragment.json"
  [ "$(jq '.permissions.allow | index("Bash(gh coderabbit-review *)") != null' "$frag")" = true ]
  alias_run coderabbit-review 12
  [ "$status" -eq 0 ]
  [ "$(cat "$BATS_TEST_TMPDIR/argv")" = "$(printf '%s\n' pr comment 12 --body '@coderabbitai review')" ]
  alias_run coderabbit-review 12 some-org/my.repo_1
  [ "$status" -eq 0 ]
  [ "$(cat "$BATS_TEST_TMPDIR/argv")" = "$(printf '%s\n' pr comment 12 --repo some-org/my.repo_1 --body '@coderabbitai review')" ]
}

@test "coderabbit-review refuses bad numbers, bad repos and extra arguments" {
  for bad in '' abc '--body=x' '1 2' 'https://github.com/a/b/pull/1'; do
    alias_run coderabbit-review "$bad"
    [ "$status" -eq 2 ]
    [ ! -e "$BATS_TEST_TMPDIR/argv" ]
  done
  for bad in '' repo '--body=a/b' '/a' 'a/' 'a/b/c' 'a/b c'; do
    alias_run coderabbit-review 12 "$bad"
    [ "$status" -eq 2 ]
    [ ! -e "$BATS_TEST_TMPDIR/argv" ]
  done
  alias_run coderabbit-review 12 a/b --body=other
  [ "$status" -eq 2 ]
  [ ! -e "$BATS_TEST_TMPDIR/argv" ]
}

@test "pending-deploys is allowed, review-deploy is defined but not allowed" {
  frag="$BATS_TEST_DIRNAME/../.claude/settings.fragment.json"
  cfg="$BATS_TEST_DIRNAME/../.config/gh/config.yml"
  [ "$(jq '.permissions.allow | index("Bash(gh pending-deploys*)") != null' "$frag")" = true ]
  [ "$(jq '[.permissions.allow[] | select(test("review-deploy"))] | length' "$frag")" = 0 ]
  [ "$(yq '.aliases | has("review-deploy")' "$cfg")" = true ]
}

# deploy_stub <pending-json>: gh stub answering the pending_deployments read with
# the json and recording the POST body (stdin) and argv of the write
deploy_stub() {
  mkdir -p "$BATS_TEST_TMPDIR/stub"
  cat >"$BATS_TEST_TMPDIR/stub/gh" <<STUB
#!/bin/sh
case "\$*" in
  *"--method POST"*) printf '%s\n' "\$@" >"$BATS_TEST_TMPDIR/argv"; cat >"$BATS_TEST_TMPDIR/body"; for a in "\$@"; do l=\$a; done; echo '[{"environment":"prod","id":77}]' | jq -r "\$l" ;;
  *) echo '$1' | jq -c "\${*##*--jq }" 2>/dev/null || echo '$1' | jq -c '[.[] | select(.current_user_can_approve) | .environment.id]' ;;
esac
STUB
  chmod +x "$BATS_TEST_TMPDIR/stub/gh"
}

review_run() {
  local body
  body=$(yq '.aliases."review-deploy"' "$BATS_TEST_DIRNAME/../.config/gh/config.yml")
  rm -f "$BATS_TEST_TMPDIR/argv" "$BATS_TEST_TMPDIR/body"
  PATH=$BATS_TEST_TMPDIR/stub:$PATH run sh -c "${body#!}" -- "$@"
}

@test "review-deploy posts the reviewable environment ids with state and comment" {
  deploy_stub '[{"environment":{"id":5},"current_user_can_approve":true},{"environment":{"id":6},"current_user_can_approve":false}]'
  review_run approved 99 'ship it'
  [ "$status" -eq 0 ]
  grep -Fxq 'repos/{owner}/{repo}/actions/runs/99/pending_deployments' "$BATS_TEST_TMPDIR/argv"
  [ "$(jq -c . "$BATS_TEST_TMPDIR/body")" = '{"environment_ids":[5],"state":"approved","comment":"ship it"}' ]
  [ "$output" = "$(printf 'prod\t77')" ]
}

@test "review-deploy defaults the comment and refuses bad state or run id" {
  deploy_stub '[{"environment":{"id":5},"current_user_can_approve":true}]'
  review_run rejected 99
  [ "$(jq -r .comment "$BATS_TEST_TMPDIR/body")" = 'rejected via gh' ]
  for bad in 'approve' '' 'x'; do
    review_run "$bad" 99
    [ "$status" -eq 2 ]
  done
  for bad in '' 'abc' '1/../2' '1 2'; do
    review_run approved "$bad"
    [ "$status" -eq 2 ]
  done
}

@test "review-deploy fails without posting when nothing is reviewable" {
  deploy_stub '[{"environment":{"id":6},"current_user_can_approve":false}]'
  review_run approved 99
  [ "$status" -eq 1 ]
  [ ! -e "$BATS_TEST_TMPDIR/argv" ]
}

@test "on PreSkillShellCommand, denies writes but never rewrites a read (a rewrite blocks it)" {
  skill() { jq -cn --arg c "$1" '{hook_event_name: "PreSkillShellCommand", tool_name: "Bash", tool_input: {command: $c}}' | gh-api-guard.sh; }
  run skill "gh api repos/o/r -X POST"
  [ "$status" -eq 2 ]
  run guard "gh api repos/{owner}/{repo}/pulls"
  assert_output --partial updatedInput
  run skill "gh api repos/{owner}/{repo}/pulls"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}
