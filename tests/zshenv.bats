# uv/bun dirs in .zshenv: moved into sandbox-only caches only inside Claude's sandbox
load assert

setup() {
  command -v zsh >/dev/null || skip "zsh not installed"
  export HOME=$BATS_TEST_TMPDIR/home
  mkdir -p "$HOME"
  unset UV_TOOL_DIR UV_CACHE_DIR BUN_INSTALL_CACHE_DIR SANDBOX_RUNTIME \
    AUBE_STORE_DIR AUBE_CACHE_DIR PNPM_HOME \
    pnpm_config_store_dir pnpm_config_cache_dir pnpm_config_state_dir CARGO_HOME GOPATH GOCACHE CLOUDFLARE_DEV_REGISTRY_PATH WRANGLER_REGISTRY_PATH
}

zenv() { # <var>: its value in a fresh zsh that read our .zshenv
  ZDOTDIR=$BATS_TEST_DIRNAME/.. zsh -c 'print -r -- "${(P)1:-unset}"' zsh "$1"
}

tooldir() { zenv UV_TOOL_DIR; }

@test "outside the sandbox UV_TOOL_DIR is left alone" {
  run tooldir
  [ "$output" = unset ]
}

@test "inside the sandbox UV_TOOL_DIR moves into the sandbox uv cache" {
  SANDBOX_RUNTIME=1 run tooldir
  [ "$output" = "$HOME/.cache/sandbox/uv/tools" ]
}

@test "inside the sandbox UV_TOOL_DIR follows UV_CACHE_DIR" {
  SANDBOX_RUNTIME=1 UV_CACHE_DIR=/c/uv run tooldir
  [ "$output" = /c/uv/tools ]
}

@test "an explicit UV_TOOL_DIR wins" {
  SANDBOX_RUNTIME=1 UV_TOOL_DIR=/mine run tooldir
  [ "$output" = /mine ]
}

@test "outside the sandbox the uv and bun caches are left alone" {
  run zenv UV_CACHE_DIR
  [ "$output" = unset ]
  run zenv BUN_INSTALL_CACHE_DIR
  [ "$output" = unset ]
}

@test "inside the sandbox uv and bun get caches apart from the shared ones" {
  SANDBOX_RUNTIME=1 run zenv UV_CACHE_DIR
  [ "$output" = "$HOME/.cache/sandbox/uv" ]
  SANDBOX_RUNTIME=1 run zenv BUN_INSTALL_CACHE_DIR
  [ "$output" = "$HOME/.cache/sandbox/bun" ]
}

@test "inside the sandbox aube and pnpm get stores and caches apart from the shared ones" {
  for kv in AUBE_STORE_DIR=aube/store AUBE_CACHE_DIR=aube/cache PNPM_HOME=pnpm/home \
    pnpm_config_store_dir=pnpm/store pnpm_config_cache_dir=pnpm/cache \
    pnpm_config_state_dir=pnpm/state; do
    SANDBOX_RUNTIME=1 run zenv "${kv%%=*}"
    [ "$output" = "$HOME/.cache/sandbox/${kv#*=}" ] || { echo "$kv: $output"; return 1; }
    run zenv "${kv%%=*}"
    [ "$output" = unset ]
  done
}

@test "inside the sandbox cargo and go get homes and caches apart from the shared ones" {
  for kv in CARGO_HOME=cargo GOPATH=go GOCACHE=go-build \
    CLOUDFLARE_DEV_REGISTRY_PATH=cloudflare/dev-registry WRANGLER_REGISTRY_PATH=wrangler/registry; do
    SANDBOX_RUNTIME=1 run zenv "${kv%%=*}"
    [ "$output" = "$HOME/.cache/sandbox/${kv#*=}" ] || { echo "$kv: $output"; return 1; }
  done
}

@test "inside the sandbox an explicit cache dir wins" {
  SANDBOX_RUNTIME=1 BUN_INSTALL_CACHE_DIR=/b run zenv BUN_INSTALL_CACHE_DIR
  [ "$output" = /b ]
}

@test "gh is agent-gh.sh inside Claude Code only" {
  mkdir -p "$HOME/.claude/scripts"
  printf '#!/bin/sh\necho "agent $*"\n' >"$HOME/.claude/scripts/agent-gh.sh"
  chmod +x "$HOME/.claude/scripts/agent-gh.sh"
  CLAUDECODE=1 ZDOTDIR=$BATS_TEST_DIRNAME/.. run zsh -c 'gh pr view 1'
  assert_output --partial "agent pr view 1"
  CLAUDECODE='' ZDOTDIR=$BATS_TEST_DIRNAME/.. run zsh -c 'whence -w gh'
  refute_output --partial function
}

@test "atuin reads the linked config even when ~/.atuin/config.toml exists" {
  run zenv ATUIN_CONFIG_DIR
  [ "$output" = "$HOME/.config/atuin" ]
}
