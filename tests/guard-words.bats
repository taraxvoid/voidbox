# unsandboxed-guard.sh splits words like the shells do; see guard-words.py.

@test "unsandboxed-guard.sh reads commands the way zsh and bash do" {
  # CI has zsh, so a missing one there is a broken setup
  command -v zsh >/dev/null || [ -n "${CI:-}" ] || skip "needs zsh"
  # uv is not in mise.toml: that copy would shadow the vendor's. CI only has mise.
  local uv=(uv)
  command -v uv >/dev/null || uv=(mise exec uv@0.14.0 -- uv)
  "${uv[@]}" run --quiet --locked --script "$BATS_TEST_DIRNAME/guard-words.py"
}
