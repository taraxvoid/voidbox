# Non-secret environment only. 
# NEVER put API keys or tokens in this file,
# since every process (including package install scripts) inherits it.

# telemetry off
export ORI_TELEMETRY=0
export DO_NOT_TRACK=1
export _ZO_EXCLUDE_DIRS=$HOME:$HOME/worktrees/*
# atuin ignores ~/.config/atuin when a ~/.atuin/config.toml exists, and it wrote
# one with only defaults there on this Mac
export ATUIN_CONFIG_DIR=$HOME/.config/atuin

# force Devin chatbot to use sandbox, similar to Claude's setup (/.config/devin/config.json)
# Linux needs bubblewrap+socat or devin hard-fails at startup; macOS uses seatbelt
if [[ $OSTYPE == darwin* ]] || { command -v bwrap >/dev/null && command -v socat >/dev/null }; then
  export DEVIN_SANDBOX=1
fi

# Inside Claude's Bash sandbox, uv, bun, aube and pnpm get stores and caches of
# their own. A shared one would let a sandboxed command plant or edit a package
# that a later unsandboxed install or run (yours, in a normal shell) picks up; aube
# even runs packages straight from its cache's global virtual store. The sandbox
# may write only ~/.cache/sandbox. pnpm 12 reads pnpm_config_*, not npm_config_*.
if [[ -n $SANDBOX_RUNTIME ]]; then
  () {
    local s=$HOME/.cache/sandbox
    : "${UV_CACHE_DIR:=$s/uv}" "${BUN_INSTALL_CACHE_DIR:=$s/bun}"
    : "${AUBE_STORE_DIR:=$s/aube/store}" "${AUBE_CACHE_DIR:=$s/aube/cache}"
    : "${pnpm_config_store_dir:=$s/pnpm/store}" "${pnpm_config_cache_dir:=$s/pnpm/cache}"
    : "${pnpm_config_state_dir:=$s/pnpm/state}" "${PNPM_HOME:=$s/pnpm/home}"
    # cargo keeps its registry (crate sources whose build.rs runs on build) in
    # CARGO_HOME; ~/.cargo/bin stays on PATH, rustup still finds ~/.rustup
    : "${CARGO_HOME:=$s/cargo}" "${GOPATH:=$s/go}" "${GOCACHE:=$s/go-build}"
    # miniflare/wrangler's dev registry (local workers find each other through it)
    # defaults to ~/Library/Preferences/cloudflare; a sandbox one of its own keeps
    # sandboxed dev servers from redirecting your unsandboxed ones
    : "${CLOUDFLARE_DEV_REGISTRY_PATH:=$s/cloudflare/dev-registry}"
    : "${WRANGLER_REGISTRY_PATH:=$s/wrangler/registry}"
  }
  export UV_CACHE_DIR BUN_INSTALL_CACHE_DIR AUBE_STORE_DIR AUBE_CACHE_DIR \
    pnpm_config_store_dir pnpm_config_cache_dir pnpm_config_state_dir PNPM_HOME \
    CARGO_HOME GOPATH GOCACHE CLOUDFLARE_DEV_REGISTRY_PATH WRANGLER_REGISTRY_PATH
fi

# Claude's Bash sandbox can't write uv's tool dir (~/.local/share/uv/tools), and
# uvx takes a lock and temp file there on every run, even for one-off tools. Point
# it at the writable uv cache instead, so sandboxed tools can't touch the installed
# tool envs that run unsandboxed (the real ones stay on PATH via ~/.local/bin)
[[ -n $SANDBOX_RUNTIME && -z $UV_TOOL_DIR ]] && export UV_TOOL_DIR="${UV_CACHE_DIR:-$HOME/.cache/uv}/tools"

# rustup/cargo (cargo/env is idempotent; it prepends, reordered below)
[[ -r "$HOME/.cargo/env" ]] && . "$HOME/.cargo/env"

# mise shims so non-interactive shells (scripts, tool runners) find mise-managed tools;
# interactive shells get the full `mise activate` in .zshrc, which takes precedence
# mise may come from the vendor installer (~/.local/bin) or brew; .zshrc reuses $_mise_bin
_mise_bin=
for _mise_bin in "$HOME/.local/bin/mise" /opt/homebrew/bin/mise /usr/local/bin/mise /home/linuxbrew/.linuxbrew/bin/mise ""; do
  [[ -x $_mise_bin ]] && break
done
[[ -n $_mise_bin ]] && eval "$("$_mise_bin" activate zsh --shims)"

# PATH order: user-writable tool dirs go after the system dirs so a package that
# drops a fake `git` or `ls` into one of them can't shadow the real binary. mise's
# shims and installs stay first: mise only puts the tools it manages there.
# Applied here for every shell (scripts, Claude's Bash tool) and again at the end
# of .zshrc, after interactive-only setup has prepended more.
_path_user_dirs_last() {
  local -a user_dirs=("$HOME/.local/bin" "$HOME/.bun/bin" "$HOME/.cargo/bin" "$HOME/.turso")
  path=(${path:|user_dirs} $user_dirs)
}
_path_user_dirs_last

# Inside Claude Code, gh acts as the GitHub App set up for the repo's owner, if any
# (agent-gh.sh). A function, since mise puts gh's own dir first on PATH.
if [[ -n $CLAUDECODE && -x $HOME/.claude/scripts/agent-gh.sh ]]; then
  gh() { "$HOME/.claude/scripts/agent-gh.sh" "$@" }
fi
