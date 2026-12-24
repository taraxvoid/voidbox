#!/usr/bin/env bash
# Shared by the hooks and the status line, which run git outside the sandbox.
# Sourced, not run.
#
# git runs programs its config names (core.fsmonitor on `git status`,
# core.sshCommand on fetch, filters, credential helpers), and a sandboxed command
# can make a repo with any config it likes in a dir it may write. So before
# unsandboxed git (or gh, which runs git) works in a dir, check that the dir
# belongs to one of Tara's checkouts: its shared git dir is
# <root>/<tier>/<repo>/.git, whose config the sandbox keeps read-only. This is an
# allowlist of places, not a list of scratch dirs, since every new writable dir
# would be a hole in the latter.
# Root: GIT_TRUST_ROOT, default ~/projects.

# git_trust <dir>: 0 when dir is in a trusted repo, 2 when it is in no repo, 1
# otherwise. Sets GT_TOP, GT_DIR, GT_COMMON (real paths) and, on 1, GT_WHY.
# shellcheck disable=SC2034 # GT_WHY is for the caller
git_trust() {
  local out root rel
  GT_TOP='' GT_DIR='' GT_COMMON='' GT_WHY=''
  # rev-parse only locates the repo; it runs nothing the config names
  git -C "$1" rev-parse --git-dir >/dev/null 2>&1 || return 2
  if ! out=$(git -C "$1" rev-parse --path-format=absolute --show-toplevel --git-dir --git-common-dir 2>/dev/null); then
    GT_WHY="$1 is inside a git dir or a bare repo"
    return 1
  fi
  if [ "$(wc -l <<<"$out")" -ne 3 ]; then
    GT_WHY="a path of the repo at $1 has a newline in it"
    return 1
  fi
  { read -r GT_TOP; read -r GT_DIR; read -r GT_COMMON; } <<<"$out"
  GT_TOP=$(cd "$GT_TOP" 2>/dev/null && pwd -P)
  GT_DIR=$(cd "$GT_DIR" 2>/dev/null && pwd -P)
  GT_COMMON=$(cd "$GT_COMMON" 2>/dev/null && pwd -P)
  root=${GIT_TRUST_ROOT:-$HOME/projects}
  root=$(cd "$root" 2>/dev/null && pwd -P) || root=/nonexistent
  rel=${GT_COMMON#"$root"/}
  if ! [[ $rel =~ ^[^/]+/[^/]+/\.git$ ]]; then
    GT_WHY="git common dir $GT_COMMON is not $root/<tier>/<repo>/.git"
    return 1
  fi
  case $GT_DIR in
    "$GT_COMMON" | "$GT_COMMON"/worktrees/*) return 0 ;;
  esac
  GT_WHY="git dir $GT_DIR is not $GT_COMMON or one of its worktrees"
  return 1
}

# trusted_status <args...>: `git status` in the repo the last git_trust call
# accepted. The dirs are passed as found, so a .git or commondir file swapped
# after the check changes nothing.
trusted_status() {
  GIT_DIR=$GT_DIR GIT_COMMON_DIR=$GT_COMMON GIT_WORK_TREE=$GT_TOP git -C "$GT_TOP" status "$@"
}
