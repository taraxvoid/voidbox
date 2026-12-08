# gdl/gde/gdv from .zsh_aliases, with gh stubbed to filter canned GraphQL JSON
load assert

setup() {
  command -v zsh >/dev/null || skip "zsh not installed"
  export JSON='{"data":{"repository":{"deployments":{"nodes":[
    {"databaseId":9,"environment":"prod","ref":{"name":"main"},"commit":{"abbreviatedOid":"abc1234"},"creator":{"login":"me"},"createdAt":"2026-11-29T10:00:00Z","latestStatus":{"state":"IN_PROGRESS"}},
    {"databaseId":8,"environment":"staging","ref":{"name":"main"},"commit":{"abbreviatedOid":"abc1234"},"creator":{"login":"me"},"createdAt":"2026-11-29T09:00:00Z","latestStatus":null},
    {"databaseId":7,"environment":"prod","ref":{"name":"main"},"commit":{"abbreviatedOid":"def5678"},"creator":{"login":"me"},"createdAt":"2026-11-28T09:00:00Z","latestStatus":{"state":"SUCCESS"}}]}}}}'
}

d() {
  zsh -fc 'gh() { local a; for a in "$@"; do [[ $a == *.data.repository* ]] && { print -r -- "$JSON" | jq -r "$a"; return; }; done; return 1 }
    source "$0"; '"$1" "$BATS_TEST_DIRNAME/../.zsh_aliases"
}

@test "gdl lists deployments with lowercase state" {
  run d gdl
  [ "$status" -eq 0 ]
  assert_output --regexp '9.*prod.*in_progress'
  assert_output --regexp '8.*staging.*none'
  assert_output --regexp '7.*prod.*success'
}

@test "gde shows only the latest deployment per environment" {
  run d gde
  [ "$status" -eq 0 ]
  assert_output --partial "in_progress"
  refute_output --partial "def5678"
}

@test "gdl does not claim there are none when gh fails" {
  run zsh -fc 'gh() { return 1 }; source "$0"; gdl' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "gdv needs an id off a terminal" {
  run d gdv
  [ "$status" -eq 1 ]
}

@test "gdl -l prints the table off a terminal" {
  run d 'gdl -l prod'
  [ "$status" -eq 0 ]
  assert_output --regexp '^ID.*ENV.*STATE'
}

@test "gdl -l aligns columns and leaves color off a terminal" {
  run d 'gdl -l'
  [ "$status" -eq 0 ]
  refute_output --partial $'\e'
  refute_output --partial $'\t'
  assert_line --index 1 --regexp '^9   prod     main'
  assert_line --index 2 --regexp '^8   staging  main'
}

@test "gdv with an id prints a summary, then the history oldest first" {
  run env TZ=UTC zsh -fc 'gh() {
      case $2 in
        repos/*/deployments/42) print -r -- "{\"id\":42,\"environment\":\"prod\",\"ref\":\"main\",\"sha\":\"abc1234def\",\"creator\":{\"login\":\"me\"},\"created_at\":\"2026-11-29T10:00:00Z\"}" ;;
        repos/*/deployments/42/statuses*) print -r -- "[
          {\"id\":2,\"created_at\":\"2026-11-29T10:12:30Z\",\"state\":\"success\",\"description\":\"done\",\"log_url\":\"https://x/run/1\"},
          {\"id\":1,\"created_at\":\"2026-11-29T10:00:05Z\",\"state\":\"in_progress\",\"description\":\"\",\"log_url\":\"https://x/run/1\"}]" ;;
        *) return 1 ;;
      esac }
    source "$0"; gdv 42' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 0 ]
  refute_output --partial $'\e'
  assert_line --index 0 "deployment 42  prod  main @ abc1234  by me"
  assert_output --partial "state    success  after 12m30s"
  [ "$(grep -c 'https://x/run/1' <<<"$output")" -eq 1 ]
  assert_output --regexp '10:00:05  \+5s.*in_progress.*10:12:30  \+12m30s  success     done'
}
