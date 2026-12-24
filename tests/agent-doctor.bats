load assert

setup() {
  load helpers
  setup_env
  export HOME=$BATS_TEST_TMPDIR/home AGENT_DOCTOR_REPOS=''
  mkdir -p "$HOME/dots" "$HOME/.claude/agents" "$HOME/.claude/scripts" "$BATS_TEST_TMPDIR/bin"
  ln -s "$HOME/dots" "$HOME/.dotfiles"
  touch "$HOME/.claude/CLAUDE.md" "$HOME/.claude/agents/a.md"
  export PATH=$BATS_TEST_TMPDIR/bin:$PATH
  claude_version 2.1.341
}

claude_version() {
  printf '#!/bin/sh\necho "%s (Claude Code)"\n' "$1" >"$BATS_TEST_TMPDIR/bin/claude"
  chmod +x "$BATS_TEST_TMPDIR/bin/claude"
}

@test "silent when all is well, on a newer Claude Code too" {
  run agent-doctor.sh
  assert_success
  assert_output ''
  claude_version 2.2.0
  run agent-doctor.sh
  assert_output ''
}

@test "reports a Claude Code older than the minimum, but not to install.sh" {
  claude_version 2.1.99
  run agent-doctor.sh
  assert_success
  assert_output --partial "Claude Code 2.1.99 is older than 2.1.341"
  run agent-doctor.sh --links
  assert_success
  assert_output ''
}

@test "reports a hook whose script is missing" {
  echo '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"$HOME/.claude/scripts/gone.sh"}]}]}}' >"$HOME/.claude/settings.json"
  run agent-doctor.sh --links
  assert_failure
  assert_output --partial "gone.sh"
}
