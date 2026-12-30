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

@test "missing personas matter only where rookery is checked out or was linked" {
  fake_claude "$BATS_TEST_TMPDIR/bin/claude" "2.1.400 (Claude Code)"
  rm -r "$HOME/.claude/agents"
  run agent-doctor.sh --links
  [ "$status" -eq 0 ] && [ -z "$output" ]
  mkdir -p "$HOME/projects/personal/rookery"
  run agent-doctor.sh --links
  assert_output --partial "rookery personas are not available"
  rmdir "$HOME/projects/personal/rookery"
  ln -s "$HOME/gone" "$HOME/.claude/agents"
  run agent-doctor.sh --links
  assert_output --partial "rookery personas are not available"
}

@test "chore repos come from ~/.gitconfig.local, and none are asked about by default" {
  fake_claude "$BATS_TEST_TMPDIR/bin/claude" "2.1.400 (Claude Code)"
  export XDG_CACHE_HOME=$BATS_TEST_TMPDIR/cache
  printf '#!/bin/sh\necho "$4#1 [aw] broken"\n' >"$BATS_TEST_TMPDIR/bin/gh" && chmod +x "$BATS_TEST_TMPDIR/bin/gh"
  run agent-doctor.sh
  [ -z "$output" ]
  rm -r "$XDG_CACHE_HOME"
  git config --file "$HOME/.gitconfig.local" --add voidbox.choreRepo me/a
  git config --file "$HOME/.gitconfig.local" --add voidbox.choreRepo me/b
  run agent-doctor.sh
  assert_output --partial "agent chore failing: me/a#1 [aw] broken"
  assert_output --partial "agent chore failing: me/b#1 [aw] broken"
}
