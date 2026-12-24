load assert

setup() {
  load helpers
  setup_env
}

hook() { jq -cn --arg c "$1" '{tool_name: "Bash", tool_input: {command: $c, description: "d"}}' | git-push-no-verify.sh; }
rewritten() { jq -r '.hookSpecificOutput.updatedInput.command' <<<"$output"; }

@test "fallback without the dispatcher: adds --no-verify right after git push" {
  run hook "git push"
  [ "$status" -eq 0 ] && [ "$(rewritten)" = "git push --no-verify" ]
  run hook "git push -u origin worktree-1-x"
  [ "$(rewritten)" = "git push --no-verify -u origin worktree-1-x" ]
}

@test "keeps the other tool_input fields" {
  run hook "git push"
  [ "$(jq -r '.hookSpecificOutput.updatedInput.description' <<<"$output")" = d ]
}

@test "keeps tail-anchored deny patterns matching" {
  run hook "git push origin main"
  assert_regex "$(rewritten)" '^git push .* main$'
}

@test "leaves a push that already skips hooks alone" {
  run hook "git push --no-verify origin x"
  [ "$status" -eq 0 ] && [ -z "$output" ]
  run hook "git push origin x --no-verify"
  [ -z "$output" ]
}

@test "ignores other commands and tools" {
  for c in "git status" "git pushx" "echo git push" "cd x && git push"; do
    run hook "$c"
    [ "$status" -eq 0 ] && [ -z "$output" ]
  done
  run bash -c 'echo "{\"tool_name\":\"Edit\"}" | git-push-no-verify.sh'
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

in_repo() { jq -cn --arg c "$1" --arg d "$2" '{tool_name: "Bash", cwd: $d, tool_input: {command: $c}}' | git-push-no-verify.sh; }

# repo_with_hook <exit code> [extra hook line]: worktree whose pre-push hook logs
# its args, stdin and env
repo_with_hook() {
  local main wt
  main=$(make_repo personal/p)
  wt=$(add_worktree "$main" feat --push)
  git -C "$wt" commit -q --allow-empty -m more
  printf '#!/usr/bin/env bash\necho "args $*" >"%s/hook.log"\ncat >>"%s/hook.log"\necho "$TMPDIR" >"%s/hook.tmpdir"\necho "$LEFTHOOK_EXCLUDE" >"%s/hook.exclude"\n%s\necho hook-says-no\nexit %s\n' \
    "$FAKE_SRT_DIR" "$FAKE_SRT_DIR" "$FAKE_SRT_DIR" "$FAKE_SRT_DIR" "${2:-:}" "$1" >"$main/.git/hooks/pre-push"
  chmod +x "$main/.git/hooks/pre-push"
  printf '%s\n' "$wt"
}

setup_srt() {
  export FAKE_SRT_DIR=$BATS_TEST_TMPDIR/srt SRT_BIN=$BATS_TEST_DIRNAME/fake-srt/srt
  export ZDOTDIR=$BATS_TEST_TMPDIR CLAUDE_SETTINGS=$BATS_TEST_TMPDIR/settings.json
  export CLAUDE_PUSH_CHECK_DIR=$BATS_TEST_TMPDIR/stamps
  mkdir -p "$FAKE_SRT_DIR"
  echo '{"sandbox":{"network":{"allowedDomains":["github.com"]},"filesystem":{"allowWrite":["~/.cache/sandbox"],"denyWrite":["~/x"]},"credentials":{"envVars":[{"name":"GH_TOKEN","mode":"deny"}]},"enableWeakerNetworkIsolation":true}}' >"$CLAUDE_SETTINGS"
}

@test "runs the pre-push hook through srt with git's args and stdin, then rewrites" {
  setup_srt
  wt=$(repo_with_hook 0)
  run in_repo "git push" "$wt"
  [ "$status" -eq 0 ] && [ "$(rewritten)" = "git push --no-verify" ]
  head -n 1 "$FAKE_SRT_DIR/hook.log" | grep -q "^args origin .*/origins/personal/p.git$"
  sha=$(git -C "$wt" rev-parse HEAD) rsha=$(git -C "$wt" rev-parse origin/feat)
  [ "$(sed -n 2p "$FAKE_SRT_DIR/hook.log")" = "refs/heads/feat $sha refs/heads/feat $rsha" ]
}

@test "srt gets the Claude sandbox's rules plus the worktree, git dir and a fresh TMPDIR" {
  setup_srt
  wt=$(repo_with_hook 0)
  run in_repo "git push -u origin feat" "$wt"
  [ "$status" -eq 0 ]
  c=$FAKE_SRT_DIR/cfg.json tmp=$(sed -n 1p "$FAKE_SRT_DIR/env")
  [ "$(jq -r '.network.allowedDomains[0]' "$c")" = github.com ]
  [ "$(jq -r '.filesystem.denyWrite[0]' "$c")" = "~/x" ]
  [ "$(jq -r '.credentials.envVars[0].name' "$c")" = GH_TOKEN ]
  [ "$(jq '.enableWeakerNetworkIsolation' "$c")" = true ]
  [ "$(jq --arg w "$wt" '.filesystem.allowWrite | index($w) != null' "$c")" = true ]
  [ "$(jq --arg t "$tmp" '.filesystem.allowWrite | index($t) != null' "$c")" = true ]
  [ "$(sed -n 2p "$FAKE_SRT_DIR/env")" = 1 ]
  # srt hands the child CLAUDE_CODE_TMPDIR as TMPDIR; it must be the fresh dir
  [ "$(cat "$FAKE_SRT_DIR/hook.tmpdir")" = "$tmp" ]
  # Claude exports TMPPREFIX=/tmp/claude-<uid>/zsh for zsh; it must move too
  [ "$(sed -n 3p "$FAKE_SRT_DIR/env")" = "$tmp/zsh" ]
  [ ! -e "$tmp" ]
}

@test "a failing pre-push hook blocks the push with its output" {
  setup_srt
  wt=$(repo_with_hook 1)
  run in_repo "git push" "$wt"
  [ "$status" -eq 2 ] && [[ $output == *"pre-push hook failed"* ]] && [[ $output == *hook-says-no* ]]
}

@test "the hook runs with LEFTHOOK_EXCLUDE=ci, added to any value already set" {
  setup_srt
  wt=$(repo_with_hook 0)
  unset LEFTHOOK_EXCLUDE
  run in_repo "git push" "$wt"
  [ "$status" -eq 0 ] && [ "$(cat "$FAKE_SRT_DIR/hook.exclude")" = ci ]
  git -C "$wt" commit -q --allow-empty -m again
  LEFTHOOK_EXCLUDE=slow run in_repo "git push" "$wt"
  [ "$status" -eq 0 ] && [ "$(cat "$FAKE_SRT_DIR/hook.exclude")" = slow,ci ]
}

@test "a failure leads with failing lines, flags permission errors and saves the full log" {
  setup_srt
  noise='for i in $(seq 1 60); do echo "noise $i"; done'
  wt=$(repo_with_hook 1 "echo '(fail) cli > parses flags'; echo 'open x: permission denied'; $noise")
  run in_repo "git push" "$wt"
  [ "$status" -eq 2 ]
  assert_output --partial "LEFTHOOK_EXCLUDE=ci"
  assert_output --regexp 'Lines that look like failures:.*\(fail\) cli > parses flags.*Last 40 lines:'
  assert_output --partial "may be the sandbox"
  log=$(sed -n 's/^Full log: //p' <<<"$output")
  [ -f "$log" ] && grep -q '^noise 1$' "$log" && grep -q '(fail) cli' "$log"
  [ "$(stat -c %a "$log" 2>/dev/null || stat -f %Lp "$log")" = 600 ]
}

@test "a plain failure has no permission note" {
  setup_srt
  wt=$(repo_with_hook 1)
  run in_repo "git push" "$wt"
  [ "$status" -eq 2 ] && [[ $output != *"may be the sandbox"* ]] && [[ $output == *"Full log: "* ]]
}

@test "no pre-push hook: rewrites without running srt" {
  setup_srt
  main=$(make_repo personal/q)
  run in_repo "git push" "$main"
  [ "$status" -eq 0 ] && [ "$(rewritten)" = "git push --no-verify" ] && [ ! -e "$FAKE_SRT_DIR/cfg.json" ]
}

@test "an explicit --no-verify is still checked, and not rewritten" {
  setup_srt
  wt=$(repo_with_hook 1)
  run in_repo "git push --no-verify" "$wt"
  [ "$status" -eq 2 ] && [[ $output == *hook-says-no* ]]
}

@test "a commit that already passed is not checked again" {
  setup_srt
  wt=$(repo_with_hook 0)
  run in_repo "git push" "$wt"
  [ "$status" -eq 0 ] && [ -e "$FAKE_SRT_DIR/hook.log" ]
  rm "$FAKE_SRT_DIR/hook.log"
  run in_repo "git push --no-verify" "$wt"
  [ "$status" -eq 0 ] && [ -z "$output" ] && [ ! -e "$FAKE_SRT_DIR/hook.log" ]
  # a new commit is checked again
  git -C "$wt" commit -q --allow-empty -m again
  run in_repo "git push --no-verify" "$wt"
  [ "$status" -eq 0 ] && [ -e "$FAKE_SRT_DIR/hook.log" ]
}

@test "blocks when srt is missing and a hook exists" {
  setup_srt
  wt=$(repo_with_hook 0)
  SRT_BIN=no-such-srt run in_repo "git push" "$wt"
  [ "$status" -eq 2 ] && [[ $output == *"srt (sandbox-runtime) not found"* ]]
}

@test "escape hatch" {
  CLAUDE_ALLOW_PUSH_HOOKS=1 run hook "git push"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

# with_dispatcher: Claude's settings env, pointing core.hooksPath at the dispatcher
with_dispatcher() {
  export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=commit.gpgsign GIT_CONFIG_VALUE_0=false \
    GIT_CONFIG_KEY_1=core.hooksPath GIT_CONFIG_VALUE_1=$BATS_TEST_DIRNAME/../.claude/git-hooks
}

@test "with the dispatcher set: checks, then leaves the push as written, and git skips the repo hook" {
  setup_srt
  wt=$(repo_with_hook 0)
  with_dispatcher
  run in_repo "git push" "$wt"
  [ "$status" -eq 0 ] && [ -z "$output" ] && [ -e "$FAKE_SRT_DIR/hook.log" ]
  rm "$FAKE_SRT_DIR/hook.log"
  # the real push: the dispatcher's pre-push passes on the stamp, the repo hook doesn't run
  run git -C "$wt" push -q
  [ "$status" -eq 0 ] && [ ! -e "$FAKE_SRT_DIR/hook.log" ]
  [ "$(git -C "$wt" rev-parse HEAD)" = "$(git -C "$wt" rev-parse origin/feat)" ]
}

@test "the checked hook sees the repo's own hooks dir, not the dispatcher" {
  setup_srt
  wt=$(repo_with_hook 0 "git config core.hooksPath >\"$FAKE_SRT_DIR/hook.hookspath\"")
  with_dispatcher
  run in_repo "git push" "$wt"
  [ "$status" -eq 0 ]
  [ "$(cat "$FAKE_SRT_DIR/hook.hookspath")" = "$(git -C "$wt" rev-parse --path-format=absolute --git-common-dir)/hooks" ]
}

@test "the dispatcher blocks a push whose commit was never checked" {
  setup_srt
  wt=$(repo_with_hook 0)
  with_dispatcher
  run git -C "$wt" push -q
  [ "$status" -ne 0 ] && [[ $output == *"have not passed this repo's pre-push checks"*"  refs/heads/feat"* ]]
  [ ! -e "$FAKE_SRT_DIR/hook.log" ]
  # a changed hook needs a new check too
  run in_repo "git push" "$wt"
  [ "$status" -eq 0 ]
  echo '# changed' >>"$(git -C "$wt" rev-parse --path-format=absolute --git-common-dir)/hooks/pre-push"
  run git -C "$wt" push -q
  [ "$status" -ne 0 ]
}

@test "the dispatcher passes a push when the repo has no pre-push hook" {
  main=$(make_repo personal/q)
  git -C "$main" commit -q --allow-empty -m more
  with_dispatcher
  run git -C "$main" push -q
  [ "$status" -eq 0 ]
}

@test "the dispatcher's escape hatch runs the repo's pre-push" {
  setup_srt
  wt=$(repo_with_hook 0)
  with_dispatcher
  CLAUDE_ALLOW_PUSH_HOOKS=1 run git -C "$wt" push -q
  [ "$status" -eq 0 ] && [ -e "$FAKE_SRT_DIR/hook.log" ]
}

@test "the dispatcher forwards other hooks with their args and stdin, and skips reference-transaction" {
  main=$(make_repo personal/r)
  hooks=$main/.git/hooks log=$BATS_TEST_TMPDIR/hooks.log
  printf '#!/usr/bin/env bash\necho "commit-msg $(head -n 1 "$1") $(git config core.hooksPath)" >>%q\n' "$log" >"$hooks/commit-msg"
  printf '#!/usr/bin/env bash\necho pre-commit >>%q; exit ${FAIL:-0}\n' "$log" >"$hooks/pre-commit"
  printf '#!/usr/bin/env bash\necho reference-transaction >>%q\n' "$log" >"$hooks/reference-transaction"
  chmod +x "$hooks/commit-msg" "$hooks/pre-commit" "$hooks/reference-transaction"
  with_dispatcher
  git -C "$main" commit -q --allow-empty -m hello
  grep -qx pre-commit "$log"
  grep -qx "commit-msg hello $hooks" "$log"
  run grep -q reference-transaction "$log"
  [ "$status" -ne 0 ]
  # nor pre-auto-gc, which an unsandboxed fetch's auto maintenance can fire
  [ ! -e "$BATS_TEST_DIRNAME/../.claude/git-hooks/pre-auto-gc" ]
  mkdir -p "$BATS_TEST_TMPDIR/hooks"
  # names outside the dispatcher's allowlist never reach the repo's copy
  for h in pre-auto-gc post-fetch; do
    printf '#!/usr/bin/env bash\necho %s >>%q\n' "$h" "$log" >"$hooks/$h"
    chmod +x "$hooks/$h"
    ln -s "$BATS_TEST_DIRNAME/../.claude/scripts/git-hook-dispatch.sh" "$BATS_TEST_TMPDIR/hooks/$h"
    (cd "$main" && "$BATS_TEST_TMPDIR/hooks/$h")
    run grep -q "$h" "$log"
    [ "$status" -ne 0 ]
  done
  # every entry in .claude/git-hooks is on the allowlist (else git would run it for nothing)
  for f in "$BATS_TEST_DIRNAME"/../.claude/git-hooks/*; do
    grep -q "[ |]${f##*/}[ |)]" "$BATS_TEST_DIRNAME/../.claude/scripts/git-hook-dispatch.sh"
  done
  # a failing hook still fails the commit
  FAIL=1 run git -C "$main" commit -q --allow-empty -m nope
  [ "$status" -ne 0 ]
  # a repo-set core.hooksPath (relative to the worktree) is honoured
  mkdir -p "$main/.githooks"
  printf '#!/usr/bin/env bash\necho custom-pre-commit >>%q\n' "$log" >"$main/.githooks/pre-commit"
  chmod +x "$main/.githooks/pre-commit"
  git -C "$main" config core.hooksPath .githooks
  git -C "$main" commit -q --allow-empty -m again
  grep -qx custom-pre-commit "$log"
}

@test "srt also hides the logins Claude's sandbox hides by default" {
  setup_srt
  wt=$(repo_with_hook 0)
  export HOME=$BATS_TEST_TMPDIR/home
  mkdir -p "$HOME/.aws"
  run in_repo "git push" "$wt"
  [ "$status" -eq 0 ]
  [ "$(jq -c '.filesystem.denyRead' "$FAKE_SRT_DIR/cfg.json")" = "[\"$HOME/.aws\"]" ]
}
