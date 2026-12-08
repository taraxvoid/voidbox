# _gh_pr_cmd and the PR shortcuts built on it (gpv, gpw, ...), with gh, the picker and
# the current-PR lookup stubbed. Calls land in $HOME/gh-calls; stdout is faked as a tty.
load assert

setup() {
  command -v zsh >/dev/null || skip "zsh not installed"
  export HOME=$BATS_TEST_TMPDIR/home
  mkdir -p "$HOME"
}

zc() {
  : >"$HOME/gh-calls"
  zsh -fc '
    source "$0"
    gh() { print -r -- "gh $*" >>"$HOME/gh-calls" }
    _gh_pr_current() { [[ -n ${PR-} ]] && print -r -- $PR }
    _gh_pr_pick() { print 9 }
    commands[fzf]=/usr/bin/true
    functions[_gh_pr_cmd]=${functions[_gh_pr_cmd]/"[[ -t 1 ]]"/true}
    '"$1" "$BATS_TEST_DIRNAME/../.zsh_aliases"
}

@test "bare shortcut on a branch with a PR passes through, no picker" {
  PR=7 run zc 'gpv'
  [ "$(cat "$HOME/gh-calls")" = "gh pr view" ]
}

@test "bare shortcut with no PR on the branch runs on the picked PR" {
  run zc 'gpv'
  [ "$(cat "$HOME/gh-calls")" = "gh pr view 9" ]
}

@test "flag-only call gets the picked number first, subcommand flags kept" {
  run zc 'gpw'
  [ "$(cat "$HOME/gh-calls")" = "gh pr checks --watch 9" ]
  run zc 'gpv --web'
  [ "$(cat "$HOME/gh-calls")" = "gh pr view 9 --web" ]
}

@test "an explicit PR or -R passes straight through" {
  run zc 'gpv 12'
  [ "$(cat "$HOME/gh-calls")" = "gh pr view 12" ]
  run zc 'gpv -R a/b'
  [ "$(cat "$HOME/gh-calls")" = "gh pr view -R a/b" ]
}

@test "attached -R, help and a selector after flags all skip the picker" {
  run zc 'gpv -Ra/b'
  [ "$(cat "$HOME/gh-calls")" = "gh pr view -Ra/b" ]
  run zc 'gpv --help'
  [ "$(cat "$HOME/gh-calls")" = "gh pr view --help" ]
  run zc 'gpv --web 12'
  [ "$(cat "$HOME/gh-calls")" = "gh pr view --web 12" ]
}

@test "on a terminal without fzf it is plain gh" {
  run zc 'unset "commands[fzf]"; gpv'
  [ "$(cat "$HOME/gh-calls")" = "gh pr view" ]
}

@test "without a terminal it is plain gh" {
  run zsh -fc '
    source "$0"
    gh() { print -r -- "gh $*" }
    _gh_pr_pick() { print 9 }
    gpdn' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$output" = "gh pr diff --name-only" ]
}

# zp <code>: like zc, but the picker prints $PICKS (one PR per line) and logs its
# args, and gpm, gpma and gpx also see a terminal.
zp() {
  : >"$HOME/gh-calls"
  zsh -fc '
    source "$0"
    gh() { print -r -- "gh $*" >>"$HOME/gh-calls" }
    _gh_pr_current() { [[ -n ${PR-} ]] && print -r -- $PR }
    _gh_pr_pick() { print -r -- "pick $*" >>"$HOME/gh-calls"; print -l ${=PICKS} }
    _gh_pr_auto_ok() { return 1 }
    commands[fzf]=/usr/bin/true
    for f in _gh_pr_cmd gpm gpma gpx; do
      functions[$f]=${functions[$f]//"[[ -t 1 ]]"/true}
      functions[$f]=${functions[$f]//"[[ ! -t 1 ]]"/false}
    done
    '"$1" "$BATS_TEST_DIRNAME/../.zsh_aliases"
}

@test "_gh_pr_pick -m runs fzf with --multi and prints every picked number" {
  run zsh -fc '
    source "$0"
    _gh_me() { print me }
    gh() { print "[]" }
    jq() { cat >/dev/null; print -r -- "3	a"; print -r -- "5	b" }
    fzf() { print -r -- "fzf $*" >&2; cat }
    _gh_pr_pick -m "PR> " ""' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 0 ]
  assert_output --regexp 'fzf --multi .*--header=tab: multi-select'
  assert_output --regexp $'\n3\n5$'
  run zsh -fc '
    source "$0"
    _gh_me() { print me }
    gh() { print "[]" }
    jq() { cat >/dev/null; print -r -- "3	a" }
    fzf() { print -r -- "fzf $*" >&2; cat }
    _gh_pr_pick "PR> " ""' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  refute_output --partial -- "--multi"
  assert_output --regexp $'\n3$'
}

@test "multi-select shortcuts run on each picked PR; interactive ones pick one" {
  PICKS="3 5" run zp 'gpa; gprd'
  assert_regex "$(cat "$HOME/gh-calls")" 'pick -m PR review> .*gh pr review --approve 3.*gh pr review --approve 5.*gh pr ready 3.*gh pr ready 5'
  PICKS=3 run zp 'gpv'
  assert_regex "$(cat "$HOME/gh-calls")" 'pick PR view> '
}

@test "bare gpm, gpma and gpx with no branch PR act on every picked PR" {
  PICKS="3 5" run zp 'gpm -y; gpma; gpx -y'
  calls=$(cat "$HOME/gh-calls")
  assert_regex "$calls" 'pick -m PR merge> .*gh pr merge 3 --squash.*gh pr merge 5 --squash'
  assert_regex "$calls" 'pick -m PR automerge> .*gh pr merge 3 --squash --auto --delete-branch.*gh pr merge 5 --squash --auto --delete-branch'
  assert_regex "$calls" 'pick -m PR close> .*gh pr close 3 --delete-branch.*gh pr close 5 --delete-branch'
  PR=7 PICKS="3 5" run zp 'gpx -y'
  [ "$(cat "$HOME/gh-calls")" = "gh pr close 7 --delete-branch" ]
}

@test "gpx and gpma take several PRs; gpx confirms once for the lot" {
  run zp 'gpx 3 "#5" </dev/null; print rc=$?'
  assert_output --regexp 'Close #3, #5 and delete their branches\?.*rc=1'
  refute_output --partial "Close #5 and"
  refute_regex "$(cat "$HOME/gh-calls")" 'pr close'
  run zp 'gpma -R o/r 3 5'
  assert_regex "$(cat "$HOME/gh-calls")" 'gh pr merge 3 --squash --auto --delete-branch -R o/r.*gh pr merge 5 --squash --auto --delete-branch -R o/r'
}
