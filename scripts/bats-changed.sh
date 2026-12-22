#!/usr/bin/env bash
# bats-changed.sh [file...]: run the bats tests matching the changed files:
# the given ones, else those in the refs on stdin, as git gives them to pre-push.
# It runs each changed tests/*.bats, plus every test that names a
# changed file. A change to the shared test support runs them all. CI runs the
# whole suite regardless.
set -euo pipefail

# git hooks export GIT_DIR and friends, which would point the tests' temp repos
# at this one
# shellcheck disable=SC2046 # a list of variable names
unset $(git rev-parse --local-env-vars)

# changed_files: paths (deleted ones too) changed by the pushed refs. Only the
# checked-out commit can be tested, so other refs are left to CI.
changed_files() {
  local ref sha _ remote_sha base head
  head=$(git rev-parse HEAD)
  while read -r ref sha _ remote_sha; do
    case $sha in *[!0]*) ;; *) continue ;; esac # a delete
    if [ "$(git rev-parse "$sha^{commit}")" != "$head" ]; then
      echo "bats-changed: $ref is not checked out, leaving it to CI" >&2
      continue
    fi
    # a new branch has no remote commit, and a rewritten one may not be local
    git cat-file -e "$remote_sha^{commit}" 2>/dev/null && base=$remote_sha ||
      base=$(git merge-base origin/main "$sha")
    # two dots: a force push also drops what only the remote commit has
    git diff --name-only --no-renames "$base" "$sha"
  done
}

if [ $# -gt 0 ]; then
  files=$(printf '%s\n' "$@")
else
  files=$(changed_files)
fi

tests=()
while IFS= read -r f; do
  case $f in
    '') ;;
    tests/*.bats) tests+=("$f") ;;
    tests/helpers.bash | tests/assert.bash | tests/lib/*) tests=(tests/*.bats) && break ;;
    *.md) ;;
    *)
      while IFS= read -r t; do tests+=("$t"); done \
        < <(grep -lwF -- "${f##*/}" tests/*.bats || true)
      ;;
  esac
done <<<"$files"

run=()
while IFS= read -r t; do
  [ -f "$t" ] || continue # deleted
  # sbx starts its own sandbox, which fails inside Claude's push check
  if [ "$t" = tests/sbx.bats ] && [ -n "${SANDBOX_RUNTIME:-}" ]; then
    echo "bats-changed: skipping $t inside a sandbox (CI runs it)"
    continue
  fi
  run+=("$t")
done < <(printf '%s\n' ${tests[@]+"${tests[@]}"} | sort -u)

[ ${#run[@]} -gt 0 ] || exit 0
exec bats "${run[@]}" </dev/null
