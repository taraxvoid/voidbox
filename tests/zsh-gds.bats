# gds/gdp/gda/gdx from .zsh_aliases, with gh stubbed: `gh api` answers from
# canned REST JSON ($RUNS for runs, $PD for pending_deployments keyed by run id)
# and `gh review-deploy` logs its args to $LOG and prints $REVIEW_OUT.
load assert

setup() {
  command -v zsh >/dev/null || skip "zsh not installed"
  export LOG=$BATS_TEST_TMPDIR/review.log
  export RUNS='{"workflow_runs":[
    {"id":123,"name":"Deploy","head_branch":"main","head_sha":"abc1234def","triggering_actor":{"login":"octo"},"created_at":"2026-11-29T10:00:00Z","display_title":"Release v2","html_url":"https://github.com/o/r/actions/runs/123"},
    {"id":124,"name":"Deploy","head_branch":"fix","head_sha":"def5678abc","actor":{"login":"bot"},"created_at":"2026-11-29T11:00:00Z","display_title":"","html_url":"https://github.com/o/r/actions/runs/124"}]}'
  export PD='{"123":[{"environment":{"name":"prod"},"current_user_can_approve":true},{"environment":{"name":"eu"},"current_user_can_approve":true}],
    "124":[{"environment":{"name":"*"},"current_user_can_approve":false}]}'
  export REVIEW_OUT=$'prod\t901\neu\t902'
}

z() {
  zsh -fc 'gh() {
      local last=${@[-1]}
      case $1:$2 in
        review-deploy:*) print -r -- "${@[2,-1]}" >>$LOG; [[ -n $REVIEW_OUT ]] && print -r -- $REVIEW_OUT; return ${REVIEW_RC:-0} ;;
        api:--paginate) [[ $3 == *"runs?status=waiting"* ]] && print -r -- $RUNS | jq -r $last ;;
        api:*/pending_deployments) print -r -- $PD | jq -c --arg r ${${2%/pending_deployments}##*/} ".[\$r] // []" | jq -r $last ;;
        api:*/actions/runs/<->) print -r -- $RUNS | jq -c --argjson r ${2##*/} ".workflow_runs[] | select(.id == \$r)" | jq -r $last ;;
        *) return 1 ;;
      esac }
    source "$0"; '"$1" "$BATS_TEST_DIRNAME/../.zsh_aliases"
}

@test "gdp prints one row per waiting environment with run details" {
  run z gdp
  [ "$status" -eq 0 ]
  assert_line --index 0 --regexp '^RUN.*ENV.*ACCESS.*WORKFLOW.*BRANCH.*SHA.*BY.*AGE.*TITLE$'
  assert_output --regexp '123.*prod.*can-approve.*Deploy.*main.*abc1234.*octo.*Release v2'
  assert_output --regexp '123.*eu.*can-approve'
  assert_output --regexp '124.*\*.*no-access.*fix.*def5678.*bot'
  refute_output --partial $'\e'
  refute_output --partial "https://"
}

@test "gds off a terminal prints the same table" {
  run z gds
  [ "$status" -eq 0 ]
  [ "$output" = "$(z gdp)" ]
}

@test "gdp says so when nothing is waiting" {
  RUNS='{"workflow_runs":[]}' run z gdp
  [ "$status" -eq 0 ]
  [ "$output" = "No deployments are waiting for review." ]
}

@test "gdp does not claim nothing is waiting when gh fails" {
  run zsh -fc 'gh() { return 1 }; source "$0"; gdp' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "gda with a run approves it and reports run, ref, environments and deployments" {
  run z 'gda 123 "ship it"'
  [ "$status" -eq 0 ]
  [ "$(cat "$LOG")" = "approved 123 ship it" ]
  assert_line --index 0 "approved  run 123  Deploy  main @ abc1234  by octo"
  assert_line --index 1 "  Release v2"
  assert_output --partial "  prod  deployment 901  (gdv 901)"
  assert_output --partial "  eu  deployment 902  (gdv 902)"
  assert_output --partial "  https://github.com/o/r/actions/runs/123"
  assert_output --partial "watch: gh run watch 123"
}

@test "gdx with a run rejects it, falling back to env names when gh returns none" {
  REVIEW_OUT= run z 'gdx 123'
  [ "$status" -eq 0 ]
  [ "$(cat "$LOG")" = "rejected 123 " ]
  assert_line --index 0 --regexp '^rejected  run 123'
  assert_output --partial "  prod"
  assert_output --partial "  eu"
  refute_output --partial "watch:"
}

@test "gda reports a failed review and exits 1" {
  REVIEW_OUT= REVIEW_RC=1 run z 'gda 123'
  [ "$status" -eq 1 ]
  assert_output --partial "approve failed: run 123"
}

@test "bare gda off a terminal needs a run" {
  run z gda
  [ "$status" -eq 2 ]
  assert_output "usage: gda <run> [comment]"
  [ ! -e "$LOG" ]
}

@test "the confirm step shows what a run covers and stops on no" {
  ANSWER=n run z '_confirm() { print -u2 -- "$1 [y/N]"; [[ $ANSWER == y ]] }; rows=$(_gdr_rows); _gd_review approved 1 "" "$rows" 123'
  [ "$status" -eq 1 ]
  [ ! -e "$LOG" ]
  assert_output --regexp '123.*prod'
  assert_output --regexp '123.*eu'
  refute_output --partial "124"
  assert_output --partial "Approve deployment to prod, eu (1 run)? [y/N]"
}

@test "the confirm step goes ahead on yes" {
  ANSWER=y run z '_confirm() { print -u2 -- "$1 [y/N]"; [[ $ANSWER == y ]] }; rows=$(_gdr_rows); _gd_review approved 1 "" "$rows" 123'
  [ "$status" -eq 0 ]
  [ "$(cat "$LOG")" = "approved 123 " ]
  assert_output --partial "deployment 901"
}

# fzf stub: logs its args to $FZFLOG and its input to $FZFIN, then picks the
# input lines matching the ERE $FZF_PICK
FZF_STUB='fzf() { print -r -- "$*" >>$FZFLOG; tee -a $FZFIN | grep -E -- "$FZF_PICK"; }; _confirm() { print -u2 -- "$1 [y/N]"; [[ $ANSWER == y ]] }; '

@test "_gdr_pick passes multi-select flags and maps picks back to the full rows" {
  export FZFLOG=$BATS_TEST_TMPDIR/fzf.log FZFIN=$BATS_TEST_TMPDIR/fzf.in FZF_PICK=$'^123\teu\t|^124\t'
  run z "$FZF_STUB"'rows=$(_gdr_rows); _gdr_pick "approve> " hdr "$rows" --multi --bind=ctrl-a:toggle-all'
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  assert_line --index 0 --regexp $'^123\teu\tcan-approve\tDeploy\tmain\tabc1234\tocto\t.*\tRelease v2\thttps://github\\.com/o/r/actions/runs/123$'
  assert_line --index 1 --regexp $'^124\t\\*\tno-access\t'
  grep -Fq -- '--multi --bind=ctrl-a:toggle-all' "$FZFLOG"
  grep -Fq -- '--header-lines=1' "$FZFLOG"
  grep -Fq -- 'gh run view {1}' "$FZFLOG"
  # the picker shows colored rows keyed by run and env
  grep -q $'^123\tprod\t.*can-approve' "$FZFIN"
  grep -Fq $'\e[32mcan-approve' "$FZFIN"
}

@test "_gdr_pick fails when nothing is picked" {
  export FZFLOG=$BATS_TEST_TMPDIR/fzf.log FZFIN=$BATS_TEST_TMPDIR/fzf.in FZF_PICK='^nothing$'
  run z "$FZF_STUB"'rows=$(_gdr_rows); _gdr_pick "review> " hdr "$rows"'
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "the gds action menu approves after a yes" {
  export FZFLOG=$BATS_TEST_TMPDIR/fzf.log FZFIN=$BATS_TEST_TMPDIR/fzf.in FZF_PICK='^approve$' ANSWER=y
  run z "$FZF_STUB"'rows=$(_gdr_rows); _gdr_act "${${(f)rows}[1]}" "$rows"'
  [ "$status" -eq 0 ]
  [ "$(cat "$LOG")" = "approved 123 " ]
  assert_output --partial "Approve deployment to prod, eu (1 run)? [y/N]"
  assert_output --partial "deployment 901"
  [ "$(head -2 "$FZFIN")" = $'approve\nreject' ]
  grep -Fxq 'deployments to prod (gdl)' "$FZFIN"
}

@test "the gds action menu leaves out approve and reject without access" {
  export FZFLOG=$BATS_TEST_TMPDIR/fzf.log FZFIN=$BATS_TEST_TMPDIR/fzf.in FZF_PICK='^nothing$'
  run z "$FZF_STUB"'rows=$(_gdr_rows); _gdr_act "${${(f)rows}[3]}" "$rows"'
  [ "$status" -eq 1 ]
  refute grep -Eq '^(approve|reject)$' "$FZFIN"
  grep -Fxq 'view' "$FZFIN"
  [ ! -e "$LOG" ]
}
