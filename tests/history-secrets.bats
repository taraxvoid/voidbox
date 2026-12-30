# A private key pasted at the prompt runs line by line; neither zsh nor atuin may save it.
load assert

setup() {
  command -v zsh >/dev/null || skip "zsh not installed"
  root=$BATS_TEST_DIRNAME/..
  sed -n '/^_no_key_history() {/,/^}/p' "$root/.zshrc" >"$BATS_TEST_TMPDIR/f.zsh"
  b64=$(printf 'aB3/%.0s' {1..16})
  dashes=$(printf -- '-%.0s' {1..5})
}

# saved <command>: 0 when the zshaddhistory hook lets it through (zsh passes it
# with the trailing newline)
saved() { zsh -fc 'source "$1"; _no_key_history "$2"$'"'\n'" zsh "$BATS_TEST_TMPDIR/f.zsh" "$1"; }

@test "zsh drops the lines of a pasted private key" {
  for l in "${dashes}BEGIN RSA PRIVATE KEY$dashes" "${dashes}END PRIVATE KEY$dashes" \
    "${dashes}END OPENSSH PRIVATE KEY$dashes" "$b64" "${b64}abcdef" "${b64}ab==" \
    "cat <<E"$'\n'"${dashes}BEGIN EC PRIVATE KEY$dashes"$'\n'E; do
    run saved "$l"
    [ "$status" -eq 1 ] || { echo "saved: $l"; return 1; }
  done
}

@test "zsh keeps ordinary commands" {
  for l in "gs" "echo $b64" "git show 0123456789abcdef0123456789abcdef01234567" \
    "/usr/local/bin/tool" "openssl x509 -in cert.pem" "rg 'PRIVATE KEY'"; do
    run saved "$l"
    [ "$status" -eq 0 ] || { echo "dropped: $l"; return 1; }
  done
}

@test "atuin filters the same patterns" {
  for v in key b64; do
    re=$(sed -n "s/^  local key='\(.*\)' b64='\(.*\)'$/\1\n\2/p" "$BATS_TEST_TMPDIR/f.zsh" | sed -n "$([ $v = key ] && echo 1 || echo 2)p")
    [ -n "$re" ]
    grep -qF "\"$re\"" "$root/.config/atuin/config.toml"
  done
}
