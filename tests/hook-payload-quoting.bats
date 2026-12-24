load assert

# The hooks eval jq's @sh output, so no payload value may ever run as code.
@test "payload values are never run as shell code" {
  load helpers
  setup_env
  mark=$BATS_TEST_TMPDIR/ran
  export CLAUDE_SETTINGS=$BATS_TEST_TMPDIR/settings.json
  jq -n --arg x "x'; touch $mark; '" '{sandbox: {excludedCommands: [$x, "gh *"]}}' >"$CLAUDE_SETTINGS"
  for hook in bare-call-guard gh-api-guard gh-aw-frontmatter-guard gh-aw-pre-push \
    git-remote-guard require-worktree stop-orphan-check; do
    for v in "'; touch $mark; '" "\$(touch $mark)" "\`touch $mark\`" $'\n'"touch $mark"$'\n'; do
      for tool in Bash Edit NotebookEdit "$v"; do
        # strings, and arrays, which @sh would otherwise split into words
        jq -cn --arg v "$v" --arg t "$tool" '{tool_name: $t, cwd: $v, stop_hook_active: $v,
          tool_input: {command: $v, file_path: $v, notebook_path: $v}}' | "$hook.sh" >/dev/null 2>&1 || true
        jq -cn --arg m "$mark" --arg t "$tool" '["x", "touch", $m] as $v | {tool_name: $t, cwd: $v, stop_hook_active: $v,
          tool_input: {command: $v, file_path: $v, notebook_path: $v}}' | "$hook.sh" >/dev/null 2>&1 || true
        [ ! -e "$mark" ] || { echo "$hook ran code from the payload: $v"; return 1; }
      done
    done
  done
}
