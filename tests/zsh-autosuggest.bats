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

# Binds the real plugin over the widgets .zshrc defines. A grep of the config is
# not enough: the plugin silently skips some widget names (_*).
@test "the plugin wraps the atuin up/down widgets to clear the suggestion" {
  plugin=
  for f in /opt/homebrew/share/zsh-autosuggestions/zsh-autosuggestions.zsh \
    /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh; do
    [ -r "$f" ] && plugin=$f && break
  done
  [ -n "$plugin" ] || skip "zsh-autosuggestions is not installed"

  widgets=$BATS_TEST_TMPDIR/widgets.zsh
  grep -E '^  (zle -N [a-z_-]*(up|down)|ZSH_AUTOSUGGEST_CLEAR_WIDGETS\+=)' "$zshrc" >"$widgets"
  keys=$(sed -n 's/.*do bindkey \$_k \([a-z_-]*atuin[a-z_-]*\); done$/\1/p' "$zshrc")
  [ -n "$keys" ]

  PLUGIN=$plugin F=$widgets KEYS=$keys run zsh -f -c '
    zmodload zsh/zle
    source $PLUGIN
    source $F
    _zsh_autosuggest_bind_widgets
    for w in ${=KEYS}; do
      print -r -- "$w ${${widgets[$w]}%%_[0-9]*}"
    done'
  assert_success
  assert_output "atuin-prefix-up user:_zsh_autosuggest_bound
atuin-prefix-down user:_zsh_autosuggest_bound"
  run grep -F 'CLEAR_WIDGETS+=(atuin-prefix-up atuin-prefix-down)' "$zshrc"
  assert_success
}
