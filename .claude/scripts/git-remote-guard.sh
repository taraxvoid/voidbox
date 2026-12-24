#!/usr/bin/env bash
# Claude Code PreToolUse hook for Bash `git push|fetch|ls-remote`. Those run outside
# the sandbox, and git reads its config (core.sshCommand, credential helpers,
# url.*.insteadOf, remote.*.receivepack, core.hooksPath, ...) from the repo's git
# dir. The sandbox protects those of the checkouts, but a sandboxed command can make
# a repo of its own in any dir it may write. So before the call runs, this checks that:
#   - the repo is one of Tara's checkouts or its worktree (git-trust-lib.sh);
#   - every config file git reads is one of the expected ones (system, global,
#     ~/.gitconfig.local, <common>/config), so no include or config.worktree
#     pulls in a writable file.
# Otherwise it blocks (exit 2). Escape hatch: CLAUDE_ALLOW_GIT_REMOTE_ANYWHERE=1.
set -uo pipefail
# shellcheck disable=SC1091 # git-trust-lib.sh, next to the real script
. "$(dirname "$(readlink -f "$0")")/git-trust-lib.sh" ||
  { echo "Blocked: git-trust-lib.sh is missing next to git-remote-guard.sh (re-run install.sh)." >&2; exit 2; }
[ "${CLAUDE_ALLOW_GIT_REMOTE_ANYWHERE:-}" = 1 ] && exit 0

# one jq for every field (each start costs milliseconds); @sh quotes them for eval
tool='' cmd='' cwd=''
eval "$(jq -r '@sh "tool=\(.tool_name // "" | tostring) cmd=\(.tool_input.command // "" | tostring) cwd=\(.cwd // "" | tostring)"')"
[ "$tool" = Bash ] || exit 0
re='^[[:space:]]*git[[:space:]]+(push|fetch|ls-remote)([[:space:]]|$)'
[[ $cmd =~ $re ]] || exit 0

block() { echo "Blocked: $1. Unsandboxed git would read config from it." >&2; exit 2; }

[ -n "$cwd" ] && cd "$cwd" 2>/dev/null || exit 0
# outside a repo (ls-remote <url>) there is no repo config to worry about
git_trust .
case $? in
  1) block "$GT_WHY" ;;
  2) exit 0 ;;
esac

# every config file git reads must be an expected one
home=$(cd "$HOME" && pwd -P)
# realpath of a file's directory plus its name (keeps a symlinked file's own name)
realfile() { (cd "$(dirname "$1")" 2>/dev/null && printf '%s/%s' "$(pwd -P)" "$(basename "$1")") || printf '%s' "$1"; }
dotfiles=$(cd "$HOME/.dotfiles" 2>/dev/null && pwd -P) || dotfiles=/nonexistent
global=/nonexistent
[ -n "${GIT_CONFIG_GLOBAL:-}" ] && global=$(realfile "$GIT_CONFIG_GLOBAL")
while IFS= read -r origin; do
  case $origin in
    command\ line:* | "" ) continue ;;
    file:*) f=${origin#file:} ;;
    *) block "git config origin $origin is unexpected" ;;
  esac
  case $f in /*) ;; *) f=$PWD/$f ;; esac
  real=$(realfile "$f")
  case $real in
    /etc/gitconfig | /private/etc/gitconfig | /opt/homebrew/etc/gitconfig | /usr/local/etc/gitconfig) ;;
    /Library/Developer/CommandLineTools/* | /Applications/Xcode*.app/*) ;;
    "$home"/.gitconfig | "$home"/.gitconfig.local | "$home"/.config/git/config) ;;
    "$global") ;;
    # ~/.gitconfig links into the dotfiles checkout (sandbox denyWrite)
    "$dotfiles"/.gitconfig) ;;
    "$GT_COMMON"/config) ;;
    *) block "git reads config from $real" ;;
  esac
done < <(git config --list --show-origin --name-only 2>/dev/null | cut -f1 | sort -u)
exit 0
