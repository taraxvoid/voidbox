load assert

setup() {
  export PATH=$BATS_TEST_DIRNAME/../.claude/scripts:$PATH
  export CLAUDE_SETTINGS=$BATS_TEST_TMPDIR/settings.json
  unset CLAUDE_ALLOW_ANY_CALL_SHAPE
  jq -n '{sandbox: {excludedCommands: ["depot *", "git ls-remote *", "git push *", "git fetch *", "gh *", "gws", "gws *"]}}' >"$CLAUDE_SETTINGS"
}

hook() { jq -cn --arg c "$1" '{tool_name: "Bash", tool_input: {command: $c}}' | bare-call-guard.sh; }

allows() {
  local c
  for c in "$@"; do
    run hook "$c"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "blocked: $c"$'\n'"$output"; return 1; }
  done
}

# blocks <command> <text the message must hold>
blocks() {
  run hook "$1"
  [ "$status" -eq 2 ] || { echo "allowed: $1"; return 1; }
  [[ $output == *"$2"* ]] || { echo "message for $1 lacks '$2':"$'\n'"$output"; return 1; }
}

@test "allows bare excluded calls" {
  allows "gh pr view" "git push" "git push -u origin worktree-1-x" "gws" "gws --refresh" \
    "git fetch origin pull/3/head:pr-3" "  gh run view 12 --log-failed  " "depot ci status"
}

@test "ignores separators, redirects and substitutions inside quotes" {
  allows 'gh pr create --title "a | b && c > d" --body-file f' \
    "gh api repos/o/r/pulls --jq '.[] | .title'" \
    $'gh pr comment 1 --body "line one\nline two; more"' \
    'gh issue create --title a\|b'
}

@test "allows commands that only mention an excluded one" {
  allows "ls | rg gh" "echo git push" "git status && git log" "cd x && git commit -m y" \
    "rg -n 'gh pr' . | head" "mygh pr view | cat" "git-push-no-verify.sh"
}

@test "allows fd duplication" {
  allows "gh pr checks 2>&1" "git push >&2"
}

@test "blocks pipes, chains and newlines" {
  blocks "gh run view 1 --log-failed | rg error" "own Bash call"
  blocks "cd ~/x && gh pr view" "own Bash call"
  blocks "git fetch; git status" "own Bash call"
  blocks $'git status\ngit push' "own Bash call"
  blocks "(gh pr view)" "own Bash call"
}

@test "blocks git global options before the subcommand" {
  blocks "git -C /some/repo push" "plain \`git push\`"
  blocks "git -c core.sshCommand=x fetch origin" "-c core.sshCommand=x"
  blocks "git --git-dir=/x/.git ls-remote origin" "global options"
}

@test "blocks prefixes and wrappers" {
  blocks "GH_PAGER=cat gh pr view" "VAR=value"
  blocks "env GH_PAGER=cat gh pr view" "\`env\`"
  blocks "command gh pr view" "\`command\`"
}

@test "blocks redirects and heredocs, leading ones too" {
  blocks "gh run view 1 --log-failed > log.txt" "redirect"
  blocks "gh pr create --body-file - <<EOF" "redirect"
  blocks ">log gh pr view" "redirect"
  blocks "2>err git push" "redirect"
}

@test "sees through wrapper options" {
  blocks "env -u GH_PAGER gh pr view" "\`env\`"
  blocks "env -i gh pr view" "\`env\`"
  blocks "time -p git push" "\`time\`"
}

@test "finds excluded commands run by a substitution" {
  blocks 'echo "$(gh api user --jq .login)"' "own Bash call"
  blocks 'echo "x `gh pr view`"' "own Bash call"
  blocks 'echo `gh pr view`' "own Bash call"
  blocks 'echo $(gh pr view)' "own Bash call"
  allows 'echo "$(date)" | cat'
}

@test "blocks substitution anywhere in the call" {
  blocks 'gh pr create --body "$(cat f)"' "backticks"
  blocks 'gh pr view `cat n`' "backticks"
}

@test "allows literal backticks and substitutions in quotes and escapes" {
  allows 'gh pr create --title "t" --body "Fixes \`gpp\` when | and \$(x) show up"' \
    "gh pr create --body 'Runs \`mise install\` and \$(date)'" \
    'gh pr comment 1 --body $'"'"'it\'"'"'s `code`'"'" \
    'gh issue create --title \`gpp\`' \
    $'gh pr create --body "## What\n\n- \\`a\\` && \\`b\\`\n"'
}

@test "blocks live substitution next to literal backticks" {
  blocks 'gh pr create --body "\`a\` and `cat n`"' "backticks"
  blocks 'gh pr create --body "\`a\` and $(cat f)"' "backticks"
  blocks 'gh pr create --body "$(cat $(ls))"' "backticks"
  blocks 'gh pr create --body "$(cat "f")"' "backticks"
  blocks 'gh pr create --body "$((1 + 2))"' "backticks"
  blocks "gh pr create --body 'lit \`a\`' --title \`cat n\`" "backticks"
  # an escaped backslash leaves the backtick after it live
  blocks 'gh pr create --body "\\`cat n\\`"' "backticks"
}

@test "names the misleading error and hides quoted text in the example" {
  blocks 'gh pr create --title "x" | cat' "not a sandbox limit"
  assert_output --partial '`gh pr ...`'
}

@test "follows the settings' exclusion list" {
  jq -n '{sandbox: {excludedCommands: ["tool *"]}}' >"$CLAUDE_SETTINGS"
  allows "gh pr view | cat"
  blocks "tool x | cat" "own Bash call"
}

@test "passes without settings, with the escape hatch, and for other tools" {
  CLAUDE_SETTINGS=$BATS_TEST_TMPDIR/missing.json allows "gh pr view | cat"
  CLAUDE_ALLOW_ANY_CALL_SHAPE=1 allows "gh pr view | cat"
  run bash -c 'echo "{\"tool_name\":\"Edit\"}" | bare-call-guard.sh'
  [ "$status" -eq 0 ] && [ -z "$output" ]
}
