#!/usr/bin/env bash
# Benchmark cases for CodSpeed (codspeed.yml runs one per entry). Each case is
# a path that runs often: shell startup on every new terminal and zsh process,
# and the Claude Code hooks and status line that run on every tool call or
# refresh. Fixtures (a throwaway HOME, a repo with a worktree, a gws cache,
# hook payloads) live in .bench/, which `setup` rebuilds; it must run first.
#
#   scripts/bench.sh setup     rebuild .bench/ and warm the zsh caches
#   scripts/bench.sh <case>    run one case once (codspeed.yml lists them)
#   mise run bench             setup, then all cases under CodSpeed
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
b=$root/.bench

# the same minimal environment for every zsh case, so the caller's PATH, tools
# and HOME don't change what gets measured
zsh_env() { env -i HOME="$b/home" PATH=/usr/local/bin:/usr/bin:/bin TERM=xterm-256color "$@"; }

setup() {
  # everything but the antidote and plugin clones, which only change with their pins
  if [ -d "$b" ]; then
    find "$b" -mindepth 1 -maxdepth 1 ! -name home -exec rm -rf {} +
    find "$b/home" -mindepth 1 -maxdepth 1 ! -name .zsh ! -name .cache -exec rm -rf {} +
  fi
  mkdir -p "$b/home" "$b/payloads" "$b/projects" "$b/worktrees/app"
  for f in .zshrc .zshenv .zsh_aliases .zsh_plugins.txt; do ln -s "$root/$f" "$b/home/$f"; done

  # antidote at install.sh's pin; its first `antidote load` clones the plugins
  local sha antidote=$b/home/.zsh/antidote
  sha=$(sed -n 's/^ANTIDOTE_SHA=\([0-9a-f]*\).*/\1/p' "$root/install.sh")
  if [ "$(git -C "$antidote" rev-parse HEAD 2>/dev/null)" != "$sha" ]; then
    rm -rf "$antidote"
    git clone -q https://github.com/mattmc3/antidote "$antidote"
    git -C "$antidote" -c advice.detachedHead=false checkout -q "$sha"
  fi

  # main checkout with one commit, plus a worktree on an issue branch
  local main=$b/projects/app wt=$b/worktrees/app/12-feat
  git init -q -b main "$main"
  git -C "$main" -c user.name=bench -c user.email=bench@example.com commit -q --allow-empty -m init
  git -C "$main" worktree add -q -b worktree-12-feat "$wt" main

  jq -n --arg p "$wt" '{scanned_at: "x", items: [{repo: "personal/app", path: $p,
    branch: "worktree-12-feat", state: "tracked", reason: "", pr: 34, issue: 12,
    local_changes: false}], totals: {done: 0, tracked: 1, orphaned: 0, unknown: 0}}' >"$b/gws.json"

  local p=$b/payloads
  jq -n --arg d "$wt" '{workspace: {current_dir: $d}, cwd: $d}' >"$p/statusline.json"
  jq -n --arg d "$wt" '{tool_name: "Edit", cwd: $d, tool_input: {file_path: ($d + "/src/app.ts")}}' >"$p/edit.json"
  # no sandbox-excluded command: the guard's early exit
  jq -n --arg d "$wt" '{tool_name: "Bash", cwd: $d, tool_input: {command: "ls -la src | head -20"}}' >"$p/bash-plain.json"
  # mentions git, so the guard parses every segment; none is excluded, so it passes
  jq -n --arg d "$wt" '{tool_name: "Bash", cwd: $d,
    tool_input: {command: "cd src && git status --short && git log --oneline -5 | head -3; git diff --stat \"a | b\" 2>&1"}}' >"$p/bash-git-chain.json"
  # git commit in a worktree: require-worktree resolves the target and allows it
  jq -n --arg d "$wt" '{tool_name: "Bash", cwd: $d, tool_input: {command: "git commit -m \"feat: x\""}}' >"$p/bash-commit.json"

  # first starts write the compinit dump and its fpath signature
  zsh_env zsh -i -c exit >/dev/null 2>&1
  zsh_env zsh -i -c exit >/dev/null 2>&1
}

[ -d "$b" ] || [ "${1:-}" = setup ] || { echo "bench.sh: run '$0 setup' first" >&2; exit 1; }
case ${1:-} in
  setup) setup ;;
  zsh-interactive) zsh_env zsh -i -c exit >/dev/null 2>&1 ;;
  zsh-noninteractive) zsh_env zsh -c true ;;
  bare-call-guard-plain) CLAUDE_SETTINGS=$root/.claude/settings.fragment.json "$root/.claude/scripts/bare-call-guard.sh" <"$b/payloads/bash-plain.json" ;;
  bare-call-guard-git-chain) CLAUDE_SETTINGS=$root/.claude/settings.fragment.json "$root/.claude/scripts/bare-call-guard.sh" <"$b/payloads/bash-git-chain.json" ;;
  require-worktree-edit) "$root/.claude/scripts/require-worktree.sh" <"$b/payloads/edit.json" ;;
  require-worktree-commit) "$root/.claude/scripts/require-worktree.sh" <"$b/payloads/bash-commit.json" ;;
  statusline) GWS_CACHE=$b/gws.json "$root/.claude/scripts/statusline.sh" <"$b/payloads/statusline.json" >/dev/null ;;
  git-hook-dispatch) cd "$b/worktrees/app/12-feat" && "$root/.claude/git-hooks/post-checkout" ;;
  *) echo "bench.sh: unknown case '${1:-}'" >&2; exit 2 ;;
esac
