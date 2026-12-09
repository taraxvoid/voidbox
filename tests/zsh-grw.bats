# grw takes a run or job id (or nothing), with gh stubbed. Calls land in $HOME/gh-calls.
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
  assert_output --partial "not a run or job id: my-branch"
  [ ! -s "$HOME/gh-calls" ]
}

@test "grv, grl and grb act on a job id" {
  local cmd want
  for cmd in "grv: --log" "grl:" "grb: --web"; do
    want=${cmd#*:}
    JOB_STATUS=completed run zc "_page() { cat }; ${cmd%:*} 123"
    [ "$status" -eq 0 ]
    grep -qx -- "gh run view --job 123$want" "$HOME/gh-calls"
  done
}

@test "grs lists a run's jobs, or only the job given" {
  NOT_A_JOB=1 run zc 'grs 55'
  [ "$status" -eq 0 ]
  grep -q -- '^gh run view 55 --json jobs' "$HOME/gh-calls"
  run grep -c 'select' "$HOME/gh-calls"
  [ "$output" = 0 ]
  JOB_STATUS=completed run zc 'grs 123'
  grep -q -- 'select(.databaseId == 123)' "$HOME/gh-calls"
}

@test "the gps menu logs entry turns a PR into its latest failed run" {
  run zc '_gh_pr_run_id() { print -r -- "$*" >"$HOME/asked"; print 55 }; grf() { print "grf $1" }; _gh_pr_logs 7'
  [ "$output" = "grf 55" ]
  [ "$(cat "$HOME/asked")" = "7 failure" ]
}

# grf_run <code>: a run with a passing job (1) and a failed one (123)
grf_run() {
  zsh -fc '
    source "$0"
    _page() { cat }
    gh() {
      case "$*" in
        *annotations*) print -r -- "    src/a.ts:3: boom" ;;
        *actions/jobs/*) print "55 completed" ;;
        *--log-failed*)
          printf "lint\tUNKNOWN STEP\t2026-01-01T00:00:00.0Z %s\n" \
            "##[group]Run make" "make" "##[endgroup]" "a.c: undefined thing" \
            "##[error]Process completed with exit code 2." "Post job cleanup." ;;
        *"--json workflowName"*)
          print -r -- "{\"workflowName\":\"CI\",\"displayTitle\":\"my change\",\"headBranch\":\"feat\",\"event\":\"push\",\"url\":\"https://x/runs/55\",\"jobs\":[
            {\"databaseId\":1,\"name\":\"ok-job\",\"conclusion\":\"success\",\"steps\":[]},
            {\"databaseId\":123,\"name\":\"lint\",\"conclusion\":\"${CONCLUSION:-failure}\",\"steps\":[
              {\"number\":1,\"name\":\"setup\",\"conclusion\":\"success\"},
              {\"number\":2,\"name\":\"shellcheck\",\"conclusion\":\"${CONCLUSION:-failure}\"}]}]}" ;;
        *) print "run summary" ;;
      esac
    }
    '"$1" "$BATS_TEST_DIRNAME/../.zsh_aliases"
}

@test "grf shows the failed run, step, annotations and error lines" {
  command -v jq >/dev/null || skip "jq not installed"
  run grf_run 'grf 123'
  assert_success
  assert_output --partial "FAILED RUN: CI - my change"
  assert_output --partial "JOB: lint (failure)"
  assert_output --partial "failed step 2: shellcheck"
  assert_output --partial "src/a.ts:3: boom"
  assert_output --partial $'    a.c: undefined thing\n    error: Process completed with exit code 2.'
  assert_output --partial "full log: grv 123"
  refute_output --partial "ok-job"
  refute_output --partial "setup"
  refute_output --partial "Post job cleanup"
}

@test "grf shows the run summary when no job failed" {
  command -v jq >/dev/null || skip "jq not installed"
  CONCLUSION=success run grf_run 'grf 123'
  assert_success
  assert_output "run summary"
}

@test "grl --failed lists only failed runs, keeping other args" {
  run zc 'git() { print feat }; grl --failed --limit 5'
  assert_success
  grep -qx -- "gh run list --branch feat --status=failure --limit 5" "$HOME/gh-calls"
}

@test "grl with an id and --failed shows that run's failure report" {
  run zc 'grf() { print "grf $1" }; grl 123 --failed'
  assert_output "grf 123"
}
