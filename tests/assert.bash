# bats-assert and bats-support, vendored under tests/lib from github.com/bats-core
# (CC0): bats-assert v2.2.4, bats-support v0.3.0. Every .bats file loads this.
#
# Assert with these (assert_output, assert_line, assert_regex, refute, ...) or
# plain `[ ... ]`, never a bare `[[ ... ]]` or `! cmd`: bash before 4.1 (macOS's
# /bin/bash) ignores a failing `[[ ]]` under set -e, and `! cmd` never fails a
# test in any bash. scripts/check-bats-asserts.sh enforces this.

load lib/bats-support/load
load lib/bats-assert/load

# re_quote <text>: text with ERE metacharacters escaped, to splice a runtime
# value (a path, say) into an --regexp pattern
re_quote() { printf '%s' "$1" | sed 's/[][\.*^$+?(){}|]/\\&/g'; }
