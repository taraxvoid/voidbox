#!/usr/bin/env bash
# Claude Code WorktreeCreate hook. Reads {"cwd","name",...} JSON on stdin,
# creates ~/worktrees/<tier>/<repo>/<name> on branch worktree-<name> and prints
# its absolute path (and nothing else) on stdout. <tier> is the repo's dir
# under ~/projects (personal, ravenflight, foxlight, untrusted). Idempotent.
set -euo pipefail
# shellcheck disable=SC1091 # git-trust-lib.sh, next to the real script
. "$(dirname "$(readlink -f "$0")")/git-trust-lib.sh"

input=$(cat)
cwd=$(jq -r '.cwd // empty' <<<"$input")
name=$(jq -r '.name // empty' <<<"$input")
if [ -z "$cwd" ] || [ -z "$name" ]; then
  echo "worktree-create: missing cwd or name" >&2
  exit 1
fi
name=${name//\//-}

# this hook runs unsandboxed, and the fetch and checkout below run what the repo's
# config names
if ! git_trust "$cwd"; then
  echo "worktree-create: ${GT_WHY:-$cwd is not in a git repo}" >&2
  exit 1
fi
main=$(dirname "$GT_COMMON")
repo=$(basename "$main")
tier=$(basename "$(dirname "$main")")

dest="$HOME/worktrees/$tier/$repo/$name"
branch="worktree-$name"

if [ ! -e "$dest" ]; then
  mkdir -p "$(dirname "$dest")"
  git -C "$main" fetch -q origin >/dev/null 2>&1 || true
  base=$(git -C "$main" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || true)
  if [ -z "$base" ]; then
    for b in origin/main origin/master; do
      git -C "$main" rev-parse -q --verify "$b" >/dev/null && { base=$b; break; }
    done
  fi
  base=${base:-HEAD}
  if git -C "$main" rev-parse -q --verify "refs/heads/$branch" >/dev/null; then
    git -C "$main" worktree add -q "$dest" "$branch" >&2
  else
    git -C "$main" worktree add -q --no-track -b "$branch" "$dest" "$base" >&2
  fi
fi

printf '%s\n' "$dest"
