load assert

setup() {
  load helpers
  setup_env
  export HOME=$BATS_TEST_TMPDIR/home
  mkdir -p "$HOME/dots" "$HOME/.claude/agents" "$HOME/.claude/scripts" "$BATS_TEST_TMPDIR/bin"
  ln -s "$HOME/dots" "$HOME/.dotfiles"
  touch "$HOME/.claude/CLAUDE.md" "$HOME/.claude/agents/crow.md"
  export PATH=$BATS_TEST_TMPDIR/bin:$PATH
  unset CLAUDE_CODE_EXECPATH AGENT_DOCTOR_MIN_CLAUDE
}

# fake_claude <path> <version output>
fake_claude() { printf '#!/bin/sh\necho "%s"\n' "$2" >"$1" && chmod +x "$1"; }

@test "silent at or above the minimum Claude Code version" {
  for v in 2.1.341 2.1.1000 2.2.0 3.0.0; do
    fake_claude "$BATS_TEST_TMPDIR/bin/claude" "$v (Claude Code)"
    run agent-doctor.sh --links
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
}

@test "reports a malformed minimum instead of calling the version old" {
  fake_claude "$BATS_TEST_TMPDIR/bin/claude" "2.1.400 (Claude Code)"
  for v in 2.2 v2.1.341; do
    AGENT_DOCTOR_MIN_CLAUDE=$v run agent-doctor.sh --links
    assert_output --partial "AGENT_DOCTOR_MIN_CLAUDE=$v is not a version"
    refute_output --partial "is older than"
  done
}

@test "warns below the minimum, comparing numbers and not text" {
  for v in 2.1.340 2.1.99 2.0.999 1.9.9; do
    fake_claude "$BATS_TEST_TMPDIR/bin/claude" "$v (Claude Code)"
    run agent-doctor.sh --links
    [ "$status" -eq 1 ]
    assert_output --partial "Claude Code $v is older than 2.1.341"
  done
}

@test "checks the running binary before the one on PATH" {
  fake_claude "$BATS_TEST_TMPDIR/bin/claude" "2.1.400 (Claude Code)"
  fake_claude "$BATS_TEST_TMPDIR/running" "2.1.300 (Claude Code)"
  CLAUDE_CODE_EXECPATH=$BATS_TEST_TMPDIR/running run agent-doctor.sh --links
  assert_output --partial "Claude Code 2.1.300 is older"
}

@test "skips an exec path that is not Claude Code, and an unreadable version" {
  fake_claude "$BATS_TEST_TMPDIR/node" "v22.1.0"
  fake_claude "$BATS_TEST_TMPDIR/bin/claude" "2.1.300 (Claude Code)"
  CLAUDE_CODE_EXECPATH=$BATS_TEST_TMPDIR/node run agent-doctor.sh --links
  assert_output --partial "Claude Code 2.1.300 is older"
  fake_claude "$BATS_TEST_TMPDIR/bin/claude" "garbage"
  run agent-doctor.sh --links
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "warns when rtk rewrites a sandbox-excluded command" {
  fake_claude "$BATS_TEST_TMPDIR/bin/claude" "2.1.400 (Claude Code)"
  # rewrites gh and git push; nothing else
  cat >"$BATS_TEST_TMPDIR/bin/rtk" <<'SH'
#!/bin/sh
case $2 in gh*|"git push"*) echo "rtk $2"; exit 3 ;; esac
exit 1
SH
  chmod +x "$BATS_TEST_TMPDIR/bin/rtk"
  jq -n '{sandbox: {excludedCommands: ["gh *", "git push *", "gws", "gws *"]}}' >"$HOME/.claude/settings.json"
  run agent-doctor.sh --links
  [ "$status" -eq 0 ] && [ -z "$output" ] # the hook is not registered
  jq '.hooks.PreToolUse = [{matcher: "Bash", hooks: [{type: "command", command: "rtk hook claude"}]}]' \
    "$HOME/.claude/settings.json" >"$HOME/s" && mv "$HOME/s" "$HOME/.claude/settings.json"
  run agent-doctor.sh --links
  [ "$status" -eq 1 ]
  assert_output --partial "outside the sandbox (gh, git push), so they fail"
}

@test "the tracked rtk config covers every excluded command in the settings fragment" {
  local c
  while IFS= read -r c; do
    case $c in
      gh | "git push" | "git fetch") grep -q "^exclude_commands = .*\"$c\"" "$BATS_TEST_DIRNAME/../.config/rtk/config.toml" ;;
      # rtk has no rule for these
      depot | "git ls-remote" | gws | gwclean) ;;
      *) echo "new excluded command $c: check 'rtk rewrite' and .config/rtk/config.toml"; return 1 ;;
    esac || { echo "rtk config lacks $c"; return 1; }
  done < <(jq -r '.sandbox.excludedCommands[] | sub(" \\*$"; "")' "$BATS_TEST_DIRNAME/../.claude/settings.fragment.json")
}
