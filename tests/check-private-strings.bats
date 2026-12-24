load assert

setup() {
  load helpers
  setup_env
  repo=$(make_repo personal/site)
  cd "$repo"
  export DOTFILES_PRIVATE_STRINGS=$BATS_TEST_TMPDIR/private-strings
  printf '# comment\n\nhunter-secret\n' >"$DOTFILES_PRIVATE_STRINGS"
  check=$BATS_TEST_DIRNAME/../scripts/check-private-strings.sh
}

@test "passes a clean change, and does nothing without a list" {
  echo fine >a.txt && git add a.txt
  run "$check"
  assert_success
  echo hunter-secret >b.txt && git add b.txt
  DOTFILES_PRIVATE_STRINGS=$BATS_TEST_TMPDIR/none run "$check"
  assert_success
}

@test "fails on a listed string in any case, without printing it" {
  echo "by Hunter-Secret" >a.txt && git add a.txt
  run "$check"
  assert_failure 1
  assert_output --partial "a.txt adds a string"
  refute_output --regexp "hunter|Hunter"
}

@test "fails on a match near the top of a big file" {
  { echo hunter-secret; seq 1 100000; } >big.txt && git add big.txt
  run "$check"
  assert_failure 1
}

@test "fails on a listed string in a path" {
  echo x >hunter-secret.txt && git add .
  run "$check"
  assert_failure 1
}

@test "reads files whose names git would quote or glob" {
  for f in café.txt '[a].txt'; do
    echo hunter-secret >"$f" && git add --all
    run "$check"
    assert_failure 1
    git --literal-pathspecs rm -q --cached -- "$f" && rm -- "$f"
  done
}

@test "passes when the change only removes a listed string" {
  echo hunter-secret >a.txt && git add a.txt && git commit -q -m add
  echo fine >a.txt && git add a.txt
  run "$check"
  assert_success
}

@test "a non-UTF-8 text file does not break the scan" {
  printf 'ol\351\n' >latin1.txt && git add latin1.txt
  run "$check"
  assert_success
}
