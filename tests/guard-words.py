#!/usr/bin/env -S uv run --quiet --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["hypothesis>=6"]
#
# [tool.uv]
# exclude-newer = "3 days"
# ///
"""unsandboxed-guard.sh must read the same words as the shell that runs them.

The guard splits a command into words itself and judges those. Wherever the shell
would read it differently, a flag can hide. So this writes commands at random,
runs the guard's own splitter on them, and compares with zsh and bash. Words the
guard refuses, and calls it leaves to the sandbox, need no comparison.

A failure prints the shortest command that still fails. HYPOTHESIS_EXAMPLES sets
how many each test tries (300).
"""

import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from hypothesis import example, given, settings
from hypothesis import strategies as st

GUARD = Path(__file__).parent.parent / ".claude/scripts/unsandboxed-guard.sh"
SPLITTER = re.search(r"perl -e '\n(.*?)\n' \|\| echo", GUARD.read_text(), re.S)
assert SPLITTER, f"no perl splitter found in {GUARD}"

# The commands are nonsense, but a shell does read them: no PATH, an empty
# directory, and no startup files. bash is restricted on top.
SHELL_ENV = {"PATH": "/nonexistent", "HOME": "/home/x", "LC_ALL": "C"}
SHELLS = {"zsh": ["-f", "-c"], "bash": ["--norc", "-r", "-c"]}
SHELLS = {shutil.which(name): args for name, args in SHELLS.items()}
assert None not in SHELLS, "needs zsh and bash"

settings.register_profile(
    "guard",
    max_examples=int(os.environ.get("HYPOTHESIS_EXAMPLES", 300)),
    deadline=None,  # each example starts a few processes
    database=None,
)
settings.load_profile("guard")


def guard_words(command: str) -> list[str] | None:
    """The guard's words, or None if it refuses the command or leaves it to the sandbox."""
    env = {**os.environ, "CMD": command, "HOME": SHELL_ENV["HOME"]}
    assigned = subprocess.run(
        ["perl", "-e", SPLITTER[1]], env=env, capture_output=True, text=True, check=True
    ).stdout
    show = 'eval "$1"; printf "%s\\0" "$SEP" "${C[*]}" "${T[@]}"'
    out = subprocess.run(["bash", "-c", show, "_", assigned], capture_output=True, text=True, check=True).stdout
    several, classes, *words = out.split("\0")[:-1]
    return None if several or set(classes.split()) != {"p"} else words


def shell_words(shell: str, command: str) -> list[str] | None:
    """The shell's words, or None if it won't run the command."""
    with tempfile.TemporaryDirectory() as empty:
        result = subprocess.run(
            [shell, *SHELLS[shell], f"printf '%s\\0' {command}"],
            env=SHELL_ENV, cwd=empty, capture_output=True, text=True, timeout=10,
        )  # fmt: skip
    return None if result.returncode or result.stderr else result.stdout.split("\0")[:-1]


SPECIAL = list(" \t\n'\"\\$#~=*?[]{},!^%@:+-/&;|<>()`")
characters = st.lists(st.sampled_from(["a", "b", "--f", *SPECIAL]), max_size=9).map("".join)

QUOTES = [
    lambda t: t,
    lambda t: f"'{t}'",
    lambda t: f'"{t}"',
    lambda t: f"$'{t}'",
    lambda t: f'$"{t}"',
    lambda t: f"\\{t}",
    lambda t: f"\\\n{t}",
    lambda t: f'"\\\n{t}"',
]


@st.composite
def spellings(draw: st.DrawFn, word: str) -> str:
    """One of the many ways to write a word in a shell."""
    out = ""
    while word:
        size = draw(st.integers(1, len(word)))
        out += draw(st.sampled_from(QUOTES))(word[:size])
        word = word[size:]
    return out


class GuardWords(unittest.TestCase):
    def check(self, command: str) -> None:
        words = guard_words(command)
        if words is None:
            return
        for shell in SHELLS:
            real = shell_words(shell, command)
            if real is not None:
                self.assertEqual(words, real, f"{Path(shell).name} reads {command!r} differently")

    @given(characters)
    @example("a # b")
    @example("$=a")
    def test_random_characters(self, tail: str) -> None:
        self.check(f"x {tail}")

    @given(spellings("--body-file"))
    @example('"--body-\\\nfile"')
    def test_spellings_of_a_flag(self, flag: str) -> None:
        self.check(f"gh {flag} x")

    def test_plain_commands_are_compared(self) -> None:
        # or a guard that refused everything would pass
        self.assertEqual(guard_words("gh pr view 1 --json 'a b' \"c\""), ["gh", "pr", "view", "1", "--json", "a b", "c"])


if __name__ == "__main__":
    unittest.main()
