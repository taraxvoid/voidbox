# The zsh-style up/down widgets in .zshrc. ZLE is not available in a script, so
# the widget function is extracted and run with a stub `zle` and a fake atuin.

load assert

setup() {
  zshrc=$BATS_TEST_DIRNAME/../.zshrc
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  # prints matches NUL-separated, oldest first like atuin (one duplicate, one
  # multi-word), and logs its args
  cat >"$BATS_TEST_TMPDIR/bin/atuin" <<'SH'
#!/bin/sh
printf '%s\n' "$*" >>"$ATUIN_LOG"
printf 'git stash list\0git status\0git stash\0git status\0'
SH
  chmod +x "$BATS_TEST_TMPDIR/bin/atuin"
  export ATUIN_LOG=$BATS_TEST_TMPDIR/atuin.log
  sed -n '/^  _atuin_nav() {/,/^  }/p' "$zshrc" >"$BATS_TEST_TMPDIR/nav.zsh"
}

# nav <buffer> <widget>...: press the widgets in order, print the buffer after each
nav() {
  PATH=$BATS_TEST_TMPDIR/bin:$PATH BUF=$1 KEYS="${*:2}" NAV=$BATS_TEST_TMPDIR/nav.zsh zsh -f -c '
    zle() { [[ $1 == beep ]] && print -r -- "<beep>"; [[ $1 == *-line-or-history ]] && print -r -- "<$1>"; return 0 }
    source $NAV
    BUFFER=$BUF
    for w in ${=KEYS}; do
      _atuin_nav $w
      LASTWIDGET=atuin-prefix-$w
      print -r -- "$BUFFER"
    done'
}

@test "init disables atuin's own up-arrow" {
  run grep -F 'atuin init zsh --disable-up-arrow' "$zshrc"
  [ "$status" -eq 0 ]
}

@test "up asks atuin for prefix matches scoped to the directory" {
  run nav "git s" up
  [ "$status" -eq 0 ]
  run grep -F -- '--cmd-only --print0' "$ATUIN_LOG"
  assert_output --partial -- "--search-mode prefix"
  assert_output --partial -- "--filter-mode directory"
  assert_output --regexp -- '-- git s$'
}

@test "up walks matches newest first without duplicates, down walks back and restores the prefix" {
  run nav "git s" up up up down down down down
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "git status" ]
  [ "${lines[1]}" = "git stash" ]
  [ "${lines[2]}" = "git stash list" ]
  [ "${lines[3]}" = "git stash" ]
  [ "${lines[4]}" = "git status" ]
  [ "${lines[5]}" = "git s" ]
  [ "${lines[6]}" = "<beep>" ]
}

@test "up stops at the oldest match" {
  run nav "git s" up up up up
  [ "${lines[3]}" = "<beep>" ]
  [ "${lines[4]}" = "git stash list" ]
}

@test "down with no search in progress and multi-line buffers use zsh's own movement" {
  run nav "git s" down
  [ "${lines[0]}" = "<down-line-or-history>" ]
  run nav $'echo a\necho b' up
  [ "${lines[0]}" = "<up-line-or-history>" ]
  [ ! -s "$ATUIN_LOG" ]
}
