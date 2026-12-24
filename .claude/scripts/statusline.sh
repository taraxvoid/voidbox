#!/usr/bin/env bash
# Claude Code status line: repo/worktree - this worktree's gws state - context and
# 5-hour rate limit used. Reads only the payload, local git and the gws cache and
# never calls gh, so it stays fast.
set -o pipefail
# shellcheck disable=SC1091 # git-trust-lib.sh, next to the real script
. "$(dirname "$(readlink -f "$0")")/git-trust-lib.sh"

# one jq reads the payload, one value per line; a percentage is blank when missing
# (context before the first reply, rate limits outside Pro/Max plans)
{
  IFS= read -r cwd
  read -r ctx
  read -r five
} < <(jq -r 'def pct: if type == "number" then round else "" end;
  (.workspace.current_dir // .cwd // ""),
  (.context_window.used_percentage | pct),
  (.rate_limits.five_hour.used_percentage | pct)' 2>/dev/null)
cwd=${cwd:-$PWD}
cache=${GWS_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/gws.json}
top=$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null)

# one jq reads the cache: "1" if it is valid, then this worktree's state
valid=0 st=''
if [ -s "$cache" ]; then
  {
    read -r valid
    read -r st
  } < <(jq -r --arg p "$top" 'if .totals then 1 else 0 end,
    (first(.items[]? | select(.path == $p))
      | if .state == "tracked" then
          (if .issue then "#\(.issue) " else "" end) + "tracked" + (if .pr then " (PR #\(.pr))" else "" end)
        elif .state == "orphaned" then "orphan: \(.reason)"
        else .state end)' "$cache" 2>/dev/null)
  [ "$valid" = 1 ] || valid=0 st=''
fi

parts=()
if [ -n "$top" ]; then
  main=$(dirname "$(git -C "$cwd" rev-parse --path-format=absolute --git-common-dir)")
  if [ "$top" = "$main" ]; then
    parts+=("$(basename "$main") ($(git -C "$top" symbolic-ref -q --short HEAD || echo detached))")
  else
    parts+=("$(basename "$main")/$(basename "$top")")
    st=${st:-not scanned}
    # the cache only refreshes at session start; a push since then shows here
    if [ "$st" = "orphan: never pushed" ] && b=$(git -C "$top" symbolic-ref -q --short HEAD) &&
      git -C "$top" rev-parse -q --verify "refs/remotes/origin/$b" >/dev/null; then
      st="pushed since scan"
    fi
    # status can run what the repo's config names, so only in a trusted one
    if git_trust "$top" && [ -n "$(trusted_status --porcelain 2>/dev/null | head -1)" ]; then st="$st, local changes"; fi
    parts+=("$st")
  fi
else
  tilde='~'
  case $cwd in
    "$HOME"/*) parts+=("$tilde${cwd#"$HOME"}") ;;
    *) parts+=("$cwd") ;;
  esac
fi

if [ "$valid" = 1 ]; then
  age=$((($(date +%s) - $(date -r "$cache" +%s)) / 86400))
  if [ "$age" -ge 1 ]; then parts+=("scan ${age}d old"); fi
fi

if [ -n "$ctx" ]; then parts+=("ctx $ctx%"); fi
if [ -n "$five" ]; then parts+=("5h $five%"); fi

out=${parts[0]}
for p in "${parts[@]:1}"; do out="$out - $p"; done
printf '%s' "$out"
