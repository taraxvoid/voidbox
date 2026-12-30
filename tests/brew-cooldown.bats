# brew-cooldown with brew stubbed: what is outdated comes from $OUT, calls go to $CALLS
load assert

setup() {
  export HOME=$BATS_TEST_TMPDIR/home XDG_STATE_HOME=$BATS_TEST_TMPDIR/state
  export OUT=$BATS_TEST_TMPDIR/out.json CALLS=$BATS_TEST_TMPDIR/calls
  mkdir -p "$HOME" "$BATS_TEST_TMPDIR/bin"
  : >"$CALLS"
  cat >"$BATS_TEST_TMPDIR/bin/brew" <<'SH'
#!/bin/sh
echo "$*" >>"$CALLS"
case $1 in outdated) cat "$OUT" ;; upgrade) exit "${UPGRADE_RC:-0}" ;; esac
SH
  chmod +x "$BATS_TEST_TMPDIR/bin/brew"
  export PATH=$BATS_TEST_TMPDIR/bin:$BATS_TEST_DIRNAME/../.local/bin:$PATH
  state=$XDG_STATE_HOME/brew-cooldown.json
}

# outdated <formula=version>...: what brew reports; a "cask:" prefix makes it a cask
outdated() {
  local a k f='[]' c='[]'
  for a in "$@"; do
    k=${a#cask:}
    k=$(jq -cn --arg n "${k%%=*}" --arg v "${k#*=}" '{name: $n, current_version: $v, pinned: false}')
    if [[ $a == cask:* ]]; then c=$(jq -c ". + [$k]" <<<"$c"); else f=$(jq -c ". + [$k]" <<<"$f"); fi
  done
  jq -n --argjson f "$f" --argjson c "$c" '{formulae: $f, casks: $c}' >"$OUT"
}

# age <days>: pretend everything known so far was first seen that much earlier
age() {
  jq --argjson s "$(($1 * 86400))" 'map_values(.seen -= $s | .since -= $s)' "$state" >"$state.x"
  mv "$state.x" "$state"
}

@test "a new version waits, then is upgraded after the cooldown" {
  outdated git=2.99 cask:maccy=3.0
  run brew-cooldown
  [ "$status" -eq 0 ]
  assert_output --partial "wait   git 2.99 (day 0 of 3)"
  run grep upgrade "$CALLS"
  [ "$status" -eq 1 ]
  age 3
  run brew-cooldown
  [ "$status" -eq 0 ]
  assert_output --partial "ready  git 2.99"
  [ "$(grep upgrade "$CALLS")" = $'upgrade --quiet --formula git\nupgrade --quiet --cask maccy' ]
}

@test "only what waited long enough is upgraded" {
  outdated git=2.99
  brew-cooldown
  age 3
  outdated git=2.99 oven-sh/bun/bun=1.6.0
  brew-cooldown
  [ "$(grep upgrade "$CALLS")" = "upgrade --quiet --formula git" ]
}

@test "a newer version restarts the wait, but not forever" {
  outdated mise=1
  brew-cooldown
  age 2
  outdated mise=2
  brew-cooldown
  age 2
  run brew-cooldown -n
  assert_output --partial "wait   mise 2 (day 2 of 3)"
  for v in 3 4 5 6 7; do
    outdated mise=$v
    brew-cooldown
    age 2
  done
  run brew-cooldown -n
  assert_output --partial "ready  mise 7"
}

@test "-n upgrades nothing; pinned packages are left alone" {
  outdated git=2.99
  jq '.formulae[0].pinned = true' "$OUT" >"$OUT.x" && mv "$OUT.x" "$OUT"
  run brew-cooldown
  assert_output "brew-cooldown: everything is up to date"
  outdated git=2.99
  brew-cooldown
  age 9
  run brew-cooldown -n
  assert_output --partial "ready  git 2.99"
  run grep upgrade "$CALLS"
  [ "$status" -eq 1 ]
}

@test "a failed upgrade fails the run, and a bad flag is refused" {
  outdated git=2.99 cask:maccy=3.0
  brew-cooldown
  age 3
  UPGRADE_RC=1 run brew-cooldown
  [ "$status" -eq 1 ]
  # the casks are still tried
  grep -q "upgrade --quiet --cask maccy" "$CALLS"
  run brew-cooldown --help
  [ "$status" -eq 2 ]
}
