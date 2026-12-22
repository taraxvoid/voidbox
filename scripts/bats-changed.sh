#!/usr/bin/env bash
# bats-changed.sh <file...>: run the bats tests matching the changed files
# (lefthook pre-push): each changed tests/*.bats, plus every test that names a
# changed file. A change to the shared test support runs them all. CI runs the
# whole suite regardless.
set -euo pipefail

# git hooks export GIT_DIR and friends, which would point the tests' temp repos
# at this one
# shellcheck disable=SC2046 # a list of variable names
unset $(git rev-parse --local-env-vars)

tests=()
for f in "$@"; do
  case $f in
    tests/*.bats) tests+=("$f") ;;
    tests/helpers.bash | tests/assert.bash | tests/lib/*) tests=(tests/*.bats) && break ;;
    *.md) ;;
    *)
      while IFS= read -r t; do tests+=("$t"); done \
        < <(grep -lwF -- "${f##*/}" tests/*.bats || true)
      ;;
  esac
done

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
