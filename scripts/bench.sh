#!/usr/bin/env bash
# Time what runs all day on this machine: zsh startup, and the Claude Code hooks
# and status line that run on tool calls. Wall-clock time via hyperfine, local
# only (CI runners are too noisy, and this is about the delay felt here).
#
#   scripts/bench.sh          time this checkout's hooks, and zsh startup
#   scripts/bench.sh <ref>    also time the hooks as of <ref> (say main), side by side
#
# zsh is timed as installed (the live ~/.zshrc, plugins and PATH), not from this
# checkout. Hooks run against fixtures in a temp dir: a repo with a worktree, a
# gws cache and hook payloads. Hooks on the same call run in parallel, so the
# slowest one is the delay, not the sum. BENCH_RUNS sets the runs per case (40).
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
ref=${1:-}
for c in hyperfine jq; do
  command -v "$c" >/dev/null || { echo "bench.sh: $c not found (mise install)" >&2; exit 1; }
done

t=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$t"' EXIT
new=$root/.claude/scripts old=''
if [ -n "$ref" ]; then
  mkdir "$t/ref"
  git -C "$root" archive "$ref" .claude/scripts | tar -x -C "$t/ref"
  old=$t/ref/.claude/scripts
fi

main=$t/projects/app wt=$t/worktrees/12-feat
git init -q -b main "$main"
git -C "$main" -c user.name=bench -c user.email=bench@example.com -c commit.gpgsign=false \
  commit -q --allow-empty --no-verify -m init
git -C "$main" worktree add -q -b worktree-12-feat "$wt" main

export CLAUDE_SETTINGS=$root/.claude/settings.fragment.json GWS_CACHE=$t/gws.json
jq -n --arg p "$wt" '{items: [{path: $p, state: "tracked", pr: 34, issue: 12}], totals: {tracked: 1}}' >"$GWS_CACHE"

bash_call() { jq -n --arg d "$wt" --arg c "$2" '{tool_name: "Bash", cwd: $d, tool_input: {command: $c}}' >"$t/$1.json"; }
bash_call plain 'ls -la src | head -20'
bash_call chain 'cd src && git status --short && git log --oneline -5 | head -3; git diff --stat "a | b" 2>&1'
bash_call commit 'git commit -m "feat: x"'
bash_call ghapi 'gh api repos/o/r/pulls'
jq -n --arg d "$wt" '{tool_name: "Edit", cwd: $d, tool_input: {file_path: ($d + "/app.ts"), old_string: "a", new_string: "b"}}' >"$t/edit.json"
jq -n --arg d "$wt" '{workspace: {current_dir: $d}, cwd: $d}' >"$t/status.json"

runs=${BENCH_RUNS:-40}
# bench <name> <stdin file> <command>...: one table row, the median of each command
bench() {
  local name=$1 input=$2
  shift 2
  hyperfine --shell=none --style=none --warmup 5 --runs "$runs" --input "$input" \
    --export-json "$t/out.json" "$@" >"$t/log" 2>&1 || { cat "$t/log" >&2; exit 1; }
  jq -r --arg n "$name" 'def r: . * 10 | round / 10;
    [.results[].summary.time_wall_clock.median * 1000] | [$n, (.[] | "\(r) ms"), (if length > 1 then "\((.[1] / .[0] - 1) * 100 | round)%" else empty end)] | @tsv' \
    "$t/out.json" | awk -F'\t' '{ printf "%-38s", $1; for (i = 2; i <= NF; i++) printf "%12s", $i; print "" }'
}
hook() { bench "$1" "$t/$3.json" ${old:+"$old/$2"} "$new/$2"; }

if [ -n "$old" ]; then printf '%-38s%12s%12s%12s\n' "median of $runs" "$ref" checkout change; fi
hook "bare-call-guard, plain command" bare-call-guard.sh plain
hook "bare-call-guard, git chain" bare-call-guard.sh chain
hook "require-worktree, Edit" require-worktree.sh edit
hook "require-worktree, git commit" require-worktree.sh commit
hook "gh-aw-frontmatter-guard, Edit" gh-aw-frontmatter-guard.sh edit
hook "git-remote-guard, git commit" git-remote-guard.sh commit
hook "gh-api-guard, gh api" gh-api-guard.sh ghapi
hook "statusline, worktree" statusline.sh status
bench "zsh interactive startup" /dev/null "zsh -i -c exit"
bench "zsh non-interactive startup" /dev/null "zsh -c true"
