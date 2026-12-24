#!/usr/bin/env bash
# Pre-commit guard against linking identities: fails if a staged change adds any
# string listed (one per line, case-insensitive, fixed strings) in
# ~/.config/dotfiles/private-strings. That list is per-machine and never
# committed, since publishing it would leak exactly what it protects. CI has no
# copy, so this only runs locally.
#
#   scripts/check-private-strings.sh   scan added lines and paths of the staged diff
set -euo pipefail

list=${DOTFILES_PRIVATE_STRINGS:-$HOME/.config/dotfiles/private-strings}
[ -s "$list" ] || exit 0

patterns=$(grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$list" || true)
[ -n "$patterns" ] || exit 0

fail=0
# names of staged files whose path or added lines match (the match is not printed)
while IFS= read -r -d '' f; do
  # Not `git diff | grep -q`: grep -q exits at the first match, and under
  # pipefail the SIGPIPE that gives git makes a match in a big diff look like none.
  added=$(git --literal-pathspecs diff --cached --no-ext-diff --no-color -U0 -- "$f" | LC_ALL=C sed -n 's/^+//p')
  if grep -qiF -- "$patterns" <<<"$f" || grep -qiF -- "$patterns" <<<"$added"; then
    echo "check-private-strings: $f adds a string listed in $list" >&2
    fail=1
  fi
done < <(git diff --cached --name-only -z --diff-filter=d) # -z: other output quotes non-ASCII names
exit "$fail"
