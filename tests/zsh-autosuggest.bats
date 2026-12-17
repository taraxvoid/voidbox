# zsh-autosuggestions overrides in .zshrc. ZLE is not available in a script, so
# the function is extracted and run with BUFFER/POSTDISPLAY as plain parameters.

load assert

setup() {
  zshrc=$BATS_TEST_DIRNAME/../.zshrc
  sed -n '/^  _zsh_autosuggest_suggest() {/,/^  }/p' "$zshrc" >"$BATS_TEST_TMPDIR/suggest.zsh"
}

# suggest <buffer> <suggestion>: print the POSTDISPLAY the override sets
suggest() {
  BUF=$1 SUG=$2 F=$BATS_TEST_TMPDIR/suggest.zsh zsh -f -c '
    source $F
    BUFFER=$BUF POSTDISPLAY=stale
    _zsh_autosuggest_suggest "$SUG"
    print -r -- "[$POSTDISPLAY]"'
}

@test "a suggestion that extends the buffer shows the rest" {
  run suggest "cat " "cat package.json"
  assert_output "[package.json]"
}

@test "a stale suggestion that does not extend the buffer is dropped" {
  run suggest "cat wrangler.jsonc" "cat package.json"
  assert_output "[]"
}

@test "glob characters in the buffer are matched literally" {
  run suggest "ls *" "ls *.json"
  assert_output "[.json]"
  run suggest "ls *" "ls foo"
  assert_output "[]"
}

@test "empty buffer or empty suggestion clears it" {
  run suggest "" "cat package.json"
  assert_output "[]"
  run suggest "cat " ""
  assert_output "[]"
}

@test "atuin up/down widgets clear the suggestion instead of keeping it" {
  run grep -F 'ZSH_AUTOSUGGEST_CLEAR_WIDGETS+=(_atuin_up _atuin_down)' "$zshrc"
  [ "$status" -eq 0 ]
}
