#!/usr/bin/env bash
# Claude Code PreToolUse hook. Blocks file edits (Edit|Write|NotebookEdit) and
# `git commit` (Bash) when the target is a repo's main checkout, so Claude must
# EnterWorktree first. Other Bash commands and paths outside git repos are
# allowed. Escape hatch: CLAUDE_ALLOW_MAIN_EDITS=1.
set -uo pipefail
[ "${CLAUDE_ALLOW_MAIN_EDITS:-}" = 1 ] && exit 0

# resolve <base> <path>: path with quotes stripped, ~ and $HOME expanded, made
# absolute against base
resolve() {
  local p=$2
  p=${p#[\"\']} p=${p%[\"\']}
  case $p in
    \~ | \$HOME | \$\{HOME\}) p=$HOME ;;
    \~/* | \$HOME/* | \$\{HOME\}/*) p=$HOME/${p#*/} ;;
  esac
  case $p in /*) printf '%s' "$p" ;; *) printf '%s/%s' "$1" "$p" ;; esac
}

# one jq for every field (each start costs milliseconds); @sh quotes them for eval
tool='' file='' notebook='' cmd='' cwd=''
eval "$(jq -r '@sh "tool=\(.tool_name // "" | tostring) file=\(.tool_input.file_path // "" | tostring)
  notebook=\(.tool_input.notebook_path // "" | tostring) cmd=\(.tool_input.command // "" | tostring)
  cwd=\(.cwd // "" | tostring)"')"
case $tool in
  Edit | Write) target=$file ;;
  NotebookEdit) target=$notebook ;;
  Bash)
    # Only `git commit` is gated; read-only commands run anywhere. Checked here as
    # well as by the settings.json `if` filter, which doesn't reliably narrow it.
    # git, its global options (-C <dir>, -c <k=v>, --flags), then commit
    re='(^|[;&|(]|[[:space:]])git(([[:space:]]+-[Cc][[:space:]]+[^[:space:]]+|[[:space:]]+-[^[:space:]]+)*)[[:space:]]+commit([[:space:]]|$)'
    [[ $cmd =~ $re ]] || exit 0
    opts=${BASH_REMATCH[2]} before=${cmd%%"${BASH_REMATCH[0]}"*}
    # the commit runs where the last `cd <dir>` before it went, else the cwd...
    target=$cwd
    re_cd='(^|[;&|(])[[:space:]]*cd[[:space:]]+([^;&|[:space:]]+)'
    while [[ $before =~ $re_cd ]]; do
      target=$(resolve "$target" "${BASH_REMATCH[2]}")
      before=${before#*"${BASH_REMATCH[0]}"}
    done
    # ...then each git -C <dir> applies on top
    read -r -a words <<<"$opts"
    for ((i = 0; i < ${#words[@]}; i++)); do
      if [ "${words[i]}" = -C ] && [ $((i + 1)) -lt ${#words[@]} ]; then
        target=$(resolve "$target" "${words[i + 1]}")
      fi
    done
    ;;
  *) exit 0 ;;
esac
[ -n "$target" ] || exit 0

dir=$target
[ "$tool" = Bash ] || dir=$(dirname "$target")
while [ ! -d "$dir" ] && [ "$dir" != / ]; do dir=$(dirname "$dir"); done

# one git for both paths, a line each: starting git is most of this hook's time.
# They are the same only in a main checkout. Compared as halves, not lines, since a
# path can hold a newline.
dirs=$(git -C "$dir" rev-parse --path-format=absolute --git-dir --git-common-dir 2>/dev/null) || exit 0
half=$((${#dirs} / 2))
[ "${dirs:0:half}" = "${dirs:half+1}" ] || exit 0

cat >&2 <<MSG
Blocked: $target is in a repo's main checkout. Call EnterWorktree (short
kebab-case name) first, make changes there, and commit freely on the worktree
branch. Set CLAUDE_ALLOW_MAIN_EDITS=1 only if the operator explicitly asks for edits in place.
MSG
exit 2
