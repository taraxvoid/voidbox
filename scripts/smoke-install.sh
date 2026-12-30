#!/usr/bin/env bash
# Smoke test for install.sh on a fresh machine (CI runs it in a clean Debian
# container and on Ubuntu VMs): run it twice, then start an interactive zsh.
#
#   - the first run must succeed
#   - the second must change nothing: no relinks, backups, installs or pins
#   - the main dotfiles must be links that resolve
#   - an interactive zsh must start with nothing on stderr
#   - with SMOKE_SANDBOX=1 (a container can't): srt, the sandbox Claude Code uses, must
#     run a command and keep it from writing outside its dirs and from the network
#
#   scripts/smoke-install.sh   (destructive to ~: only for a throwaway machine)
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { printf 'smoke-install: %s\n' "$*" >&2; exit 1; }

echo "--- first run"
./install.sh -y || fail "first run failed"

echo "--- second run"
second=$(./install.sh -y 2>&1) || { printf '%s\n' "$second"; fail "second run failed"; }
printf '%s\n' "$second"
if changed=$(grep -E 'linked |backed up|installing |installed |pinned at|apt install|completion: ' <<<"$second"); then
  fail "second run was not a no-op:"$'\n'"$changed"
fi

echo "--- links"
for f in .zshrc .zshenv .zsh_aliases .gitconfig .ssh/config .config/mise/config.toml .local/bin/gws; do
  [ -L "$HOME/$f" ] || fail "$HOME/$f is not a link"
  [ -e "$HOME/$f" ] || fail "$HOME/$f is a dangling link"
done

echo "--- interactive zsh"
# from $HOME: in this checkout mise would rightly warn that its mise.toml is not
# trusted. Without a terminal, zsh warns that it cannot enable zle; also expected.
cd "$HOME"
err=$(zsh -i -c 'exit' 2>&1 >/dev/null | grep -v "can't change option: zle" || true)
[ -z "$err" ] || fail "zsh startup wrote to stderr:"$'\n'"$err"
zsh -i -c 'whence antidote compinit >/dev/null' 2>/dev/null || fail "antidote or compinit missing in zsh"

if [ "${SMOKE_SANDBOX:-}" = 1 ]; then
  echo "--- sandbox"
  # the PATH install.sh leaves a zsh with; srt also needs rg from mise
  box() { zsh -c 'srt -s "$1" -c "$2"' box "$cfg" "$1"; }
  work=$(mktemp -d) cfg=$(mktemp)
  jq -n --arg w "$work" '{network: {allowedDomains: ["github.com"], deniedDomains: []},
    filesystem: {denyRead: [], allowWrite: [$w], denyWrite: []}}' >"$cfg"
  box "echo in >'$work/f'" || fail "srt can't run a command"
  [ "$(cat "$work/f")" = in ] || fail "a sandboxed command can't write to its own dir"
  if box "echo out >'$HOME/escaped'" 2>/dev/null || [ -e "$HOME/escaped" ]; then fail "a sandboxed command wrote to ~"; fi
  box "curl -fsS -m 20 -o /dev/null https://github.com" || fail "a sandboxed command can't reach an allowed domain"
  if box "curl -fsS -m 20 -o /dev/null https://example.com" 2>/dev/null; then fail "a sandboxed command reached a domain that is not allowed"; fi
fi

if [ "$(uname -s)" = Darwin ]; then
  [ -x "$(brew --prefix)/bin/git" ] || fail "brew's git is missing"
  zsh -i -c 'timeout --version' 2>/dev/null | grep coreutils >/dev/null || fail "timeout is not from coreutils"
fi

echo "smoke-install: ok"
