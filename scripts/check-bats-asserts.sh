#!/usr/bin/env bash
# check-bats-asserts.sh [file...]: fail on test lines that can never fail a test
# (default: tests/*.bats).
#   [[ ... ]]   bash before 4.1 (macOS's /bin/bash) ignores a failing [[ ]]
#               under set -e, so bats only catches it as a test's last line
#   ! cmd       never trips set -e in any bash
# Assert with bats-assert (tests/assert.bash) or a plain [ ... ] instead.
set -euo pipefail
if [ $# -eq 0 ]; then set -- tests/*.bats; fi
if grep -nE '^[[:space:]]*(\[\[ .* \]\]|! .*)[[:space:]]*$' "$@"; then
  echo "check-bats-asserts: the lines above never fail a test on macOS bash; use assert_output, assert_regex, refute and friends (tests/assert.bash)" >&2
  exit 1
fi
