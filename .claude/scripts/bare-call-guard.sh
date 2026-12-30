#!/usr/bin/env bash
# Claude Code PreToolUse hook for Bash. Commands listed in sandbox.excludedCommands
# (gh, git push/fetch/ls-remote, gws, ...) run outside the sandbox with real
# credentials, but only when the whole Bash call is that one command. Anything
# around it (a pipe, `&&`/`;` chain, `cd x &&` first, a redirect, a `VAR=x` or
# `env` prefix, `git -C <dir>`/`git -c k=v`, `$(...)` or backticks) makes the call
# miss the exclusion, so it runs sandboxed and fails with an error that looks
# unrelated (gh can't write its cache, git can't read ~/.ssh). Models then read
# that as a sandbox limit instead of a call-shape mistake.
#
# So this blocks (exit 2) a call that uses an excluded command in a shape that
# misses the exclusion, and says how to reshape it. Quoted text is ignored, so a
# `--title "a | b"` doesn't count as a pipe, nor '`code`' as a substitution. Calls
# without an excluded command, and bare ones, pass silently.
# Escape hatch: CLAUDE_ALLOW_ANY_CALL_SHAPE=1. Override, for tests: CLAUDE_SETTINGS.
set -uo pipefail
[ "${CLAUDE_ALLOW_ANY_CALL_SHAPE:-}" = 1 ] && exit 0

settings=${CLAUDE_SETTINGS:-$HOME/.claude/settings.json}
# This runs on every Bash call, so one jq reads the payload (stdin) and the
# settings: each start costs milliseconds. @sh quotes the values for eval. alt is
# the excluded commands' first words, joined for the regex below. No settings
# file or no excluded commands: jq fails or pats is empty, and the call passes.
tool='' cmd='' alt='' pats=()
eval "$(jq -r --slurpfile s "$settings" '
  [$s[0].sandbox.excludedCommands // [] | .[] | tostring | select(. != "")] as $p |
  @sh "tool=\(.tool_name // "" | tostring) cmd=\(.tool_input.command // "" | tostring)",
  @sh "alt=\($p | map(split(" ")[0]) | unique | join("|")) pats=(\($p))"' 2>/dev/null)"
[ "$tool" = Bash ] && [ ${#pats[@]} -gt 0 ] || exit 0

# cheap exit: none of the excluded commands' first words appear at all
[[ $cmd =~ (^|[^[:alnum:]_.-])($alt)([^[:alnum:]_.-]|$) ]] || exit 0

Q=__Q__
# Quoted strings become $Q and escaped characters `_`, so the separators,
# redirects and substitutions left are the shell's own; a backslash-newline is a
# space. A double-quoted string still runs its unescaped $(...) and backticks, so
# their contents stay, as $(...) after the $Q ("$(" alone when they nest). Backticks
# outside quotes become $( too. So any "$(" left in $bare is live, while a literal
# one (single quotes, or \` in a markdown --body) is gone.
# (perl: a bash loop over characters takes seconds on a long --body.)
# shellcheck disable=SC2016 # perl code, not shell
bare=$(perl -0777 -pe '
  sub dq { my $s = shift; $s =~ s/\\./_/gs;
    my @in = grep { defined } $s =~ /\$\(([^()]*)\)|`([^`]*)`/g;
    "__Q__" . (@in ? join("", map { "\$($_)" } @in) : $s =~ /\$\(|`/ ? "\$(" : "") }
  s{\$\x27(?:[^\x27\\]|\\.)*\x27|\x27[^\x27]*\x27|"(?:[^"\\]|\\.)*"|\\\n|\\.}{ my $m = $&; $m =~ /^\$?\x27/ ? "__Q__" : $m =~ /^"/ ? dq($m) : $m eq "\\\n" ? " " : "_" }gse;
  s/`/\$(/g' <<<"$cmd")
# fd duplications (2>&1, >&2) write no file; drop them before `&` splits segments
bare=$(sed -E 's/[0-9]*>&([0-9]+|-)//g' <<<"$bare")

t=${bare#"${bare%%[![:space:]]*}"} t=${t%"${t##*[![:space:]]}"}
multi=''
[[ $t == *[\|\&\;\(\)]* || $t == *$'\n'* ]] && multi=1
segs=()
while IFS= read -r s; do
  s=${s#"${s%%[![:space:]]*}"} s=${s%"${s##*[![:space:]]}"}
  [ -n "$s" ] && segs+=("$s")
done < <(sed -E 's/[|&;()]/\n/g' <<<"$bare")

matches() {
  local p
  for p in "${pats[@]}"; do
    # shellcheck disable=SC2053 # the pattern is a glob on purpose
    [[ $1 == $p ]] && return 0
    # `git push *` stands for a bare `git push` too
    [[ $p == *' *' && $1 == "${p% \*}" ]] && return 0
  done
  return 1
}

for s in ${segs[@]+"${segs[@]}"}; do
  reasons=() norm=$s pre='' wrap=''
  # leading assignments, redirects, wrappers and the wrappers' options, in any
  # order (`env -u X gh`, `A=1 command gh`, `>log gh`)
  while :; do
    if [[ $norm =~ ^[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*([[:space:]]+(.*))?$ ]]; then
      norm=${BASH_REMATCH[2]} pre=1
    elif [[ $norm =~ ^[0-9]*(\>\>?|\<\<?)[[:space:]]*[^[:space:]]+([[:space:]]+(.*))?$ ]]; then
      norm=${BASH_REMATCH[3]}
    elif [[ $norm =~ ^(command|builtin|env|exec|nohup|time|xargs)([[:space:]]+(.*))?$ ]]; then
      wrap=${BASH_REMATCH[1]} norm=${BASH_REMATCH[3]}
    elif [ -n "$wrap" ] && [[ $norm =~ ^-u[[:space:]]+[^[:space:]]+([[:space:]]+(.*))?$ ]]; then
      norm=${BASH_REMATCH[2]}
    elif [ -n "$wrap" ] && [[ $norm =~ ^-[^[:space:]]*([[:space:]]+(.*))?$ ]]; then
      norm=${BASH_REMATCH[2]}
    else
      break
    fi
  done
  # git's global options (-C dir, -c k=v, --git-dir=...) before the subcommand
  gitopts=''
  read -r -a w <<<"$norm"
  if [ "${w[0]:-}" = git ]; then
    i=1
    while [[ ${w[i]:-} == -* ]]; do
      case ${w[i]} in -C | -c | --git-dir | --work-tree | --namespace) gitopts+=" ${w[i]} ${w[i + 1]:-}" i=$((i + 2)) ;; *) gitopts+=" ${w[i]}" i=$((i + 1)) ;; esac
    done
    [ -n "$gitopts" ] && norm="git ${w[*]:i}"
  fi
  matches "$norm" || continue

  [ -n "$multi" ] && reasons+=("it shares the call with other commands (a pipe, &&, ;, a newline or a subshell). Run it as its own Bash call; trim gh output with --jq, -q or --json fields instead of piping it")
  [ -n "$pre" ] && reasons+=("it starts with a VAR=value assignment. Drop it")
  [ -n "$wrap" ] && reasons+=("it runs through \`$wrap\`. Call it directly")
  [ -n "$gitopts" ] && reasons+=("git global options (${gitopts# }) come before the subcommand. Drop them: run \`cd <repo>\` as its own call first (the shell's directory carries over), then plain \`$norm\`")
  [[ $s == *[\<\>]* ]] && reasons+=("it has a redirect or heredoc. Drop it; pass text with --body-file or --input from a file written beforehand")
  # shellcheck disable=SC2016 # a literal $( is what we look for
  [[ $bare == *'$('* ]] && reasons+=("it uses \$(...) or backticks. Write the value to a file first and pass the file (--body-file, -F field=@file), or put the literal value in")

  [ ${#reasons[@]} -gt 0 ] || continue
  shown=$norm
  [[ $shown == *$Q* ]] && shown="$(cut -d' ' -f1-2 <<<"$shown") ..."
  {
    echo "Blocked: \`$shown\` is sandbox-excluded (it runs outside the sandbox, with real credentials) only when the whole Bash call is that command alone. In this shape it would run sandboxed and fail with a misleading error (gh can't write its cache, git can't read ~/.ssh). That is the call shape, not a sandbox limit. Reshape it:"
    printf -- '- %s\n' "${reasons[@]}"
  } >&2
  exit 2
done
exit 0
