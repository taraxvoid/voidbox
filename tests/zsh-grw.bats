# grw takes a run or job id (or nothing), with gh stubbed. Calls land in $HOME/gh-calls.
setup() {
  command -v zsh >/dev/null || skip "zsh not installed"
  export HOME=$BATS_TEST_TMPDIR/home
  mkdir -p "$HOME"
}

zc() {
  : >"$HOME/gh-calls"
  zsh -fc '
    source "$0"
    gh() {
      print -r -- "gh $*" >>"$HOME/gh-calls"
      if [[ $1 == api ]]; then
        [[ -z ${NOT_A_JOB-} ]] || return 1
        print -r -- "55 $JOB_STATUS"
      elif [[ "$*" == *"--json status"* ]]; then
        print completed
      fi
    }
    '"$1" "$BATS_TEST_DIRNAME/../.zsh_aliases"
}

@test "grw with a finished job id shows that job, with no PR lookup" {
  JOB_STATUS=completed run zc 'grw 147038360984'
  [ "$status" -eq 0 ]
  [ "$(sed -n 2p "$HOME/gh-calls")" = "gh run view --job 147038360984" ]
  run grep -c 'gh pr' "$HOME/gh-calls"
  [ "$output" = 0 ]
}

@test "grw with a running job id watches the job's run" {
  JOB_STATUS=in_progress run zc 'grw 147038360984'
  [ "$status" -eq 0 ]
  [ "$(sed -n 2p "$HOME/gh-calls")" = "gh run watch 55 --exit-status" ]
}

@test "grw falls back to a run id when no job has that id" {
  NOT_A_JOB=1 run zc 'grw 47946011142'
  [ "$status" -eq 0 ]
  [ "$(sed -n 3p "$HOME/gh-calls")" = "gh run view 47946011142" ]
}

@test "grw rejects a non-numeric argument without calling gh" {
  run zc 'grw my-branch'
  [ "$status" -eq 1 ]
  [[ $output == *"usage: grw [run-id|job-id]"* ]]
  [ ! -s "$HOME/gh-calls" ]
}
