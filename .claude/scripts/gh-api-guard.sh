#!/usr/bin/env bash
# Claude Code PreToolUse hook for Bash. Keeps `gh api` read-only:
#   - denies (exit 2) any call that writes: -X/--method other than GET, -f/-F/
#     --field/--raw-field (they turn the call into a POST), or --input;
#   - asks for `gh api graphql` (always a POST, and it takes -f query=...),
#     except a lone, mutation-free query call, which it allows (see gql_read_only);
#   - says nothing otherwise, so the permissions.allow/deny rules in
#     settings.fragment.json decide.
# Also runs on PreSkillShellCommand (a skill's inline shell), where "ask" blocks.
# Unlike glob rules it copes with -XPOST, --method=POST, -fname=x and flags
# placed before the endpoint. Escape hatch: CLAUDE_ALLOW_GH_API_WRITES=1.
set -uo pipefail
[ "${CLAUDE_ALLOW_GH_API_WRITES:-}" = 1 ] && exit 0

# one jq for every field (each start costs milliseconds); @sh quotes them for eval
tool='' cmd='' tool_input='' event=''
eval "$(jq -r '@sh "tool=\(.tool_name // "" | tostring) cmd=\(.tool_input.command // "" | tostring) tool_input=\(.tool_input | tojson) event=\(.hook_event_name // "" | tostring)"')"
[ "$tool" = Bash ] || exit 0
while [[ $cmd == *$'\n' ]]; do cmd=${cmd%$'\n'}; done
orig=$cmd
cmd=${cmd//$'\n'/ }

re='(^|[;&|(]|[[:space:]])gh[[:space:]]+api([[:space:]]+|$)'
deny=() ask=() gql=0

# gql_read_only: true when the whole command is one `gh api graphql` call that
# cannot mutate: no "mutation" anywhere, no query read from a file (-F x=@f) or
# --input, no command substitution, and no chaining/pipes/redirects outside
# quotes (so the allow decision covers nothing but this call).
gql_read_only() {
  local c=$cmd bare
  [[ $c =~ ^[[:space:]]*gh[[:space:]]+api[[:space:]]+graphql([[:space:]]|$) ]] || return 1
  shopt -s nocasematch
  [[ $c == *mutation* ]] && { shopt -u nocasematch; return 1; }
  shopt -u nocasematch
  # shellcheck disable=SC2016 # a literal $( and backtick are what we look for
  [[ $c == *'$('* || $c == *'`'* || $c == *'=@'* || $c == *--input* ]] && return 1
  bare=$(sed -E "s/'[^']*'//g; s/\"[^\"]*\"//g" <<<"$c")
  [[ $bare == *[';&|<>']* ]] && return 1
  return 0
}

# scan <args after "gh api">: sets deny/ask reasons
scan() {
  local -a t
  local i=0 a m endpoint='' bad=()
  read -r -a t <<<"$1"
  while ((i < ${#t[@]})); do
    a=${t[i]}
    # the next invocation is handled by the caller's loop
    if [ "$a" = gh ] && [ "${t[i + 1]:-}" = api ]; then break; fi
    case $a in
      -X | --method)
        m=$(tr "[:lower:]" "[:upper:]" <<<"${t[i + 1]:-}")
        [ "$m" = GET ] || bad+=("$a ${t[i + 1]:-} sets a non-GET method")
        ((i += 2))
        ;;
      -X?* | --method=*)
        m=$(tr "[:lower:]" "[:upper:]" <<<"${a#-X}")
        m=${m#--METHOD=}
        [ "$m" = GET ] || bad+=("$a sets a non-GET method")
        ((i += 1))
        ;;
      -f | -F | --field | --raw-field | --input)
        bad+=("$a sends a request body")
        ((i += 2))
        ;;
      -f?* | -F?* | --field=* | --raw-field=* | --input=*)
        bad+=("$a sends a request body")
        ((i += 1))
        ;;
      -H | --header | -q | --jq | -t | --template | --cache | --hostname | -p | --preview)
        ((i += 2))
        ;;
      -*) ((i += 1)) ;;
      *)
        a=${a//[\"\']/}
        endpoint=${endpoint:-$a}
        ((i += 1))
        ;;
    esac
    # stop at the end of this command (`;`, `&&`, `||`)
    case $a in *\; | '&&' | '||') break ;; esac
  done
  # graphql needs -f query=..., so its body flags are asked about, not denied
  if [ "${endpoint#/}" = graphql ]; then
    gql=1
    ask+=("gh api graphql is a POST and can mutate")
  elif [ ${#bad[@]} -gt 0 ]; then
    deny+=("${bad[0]}")
  fi
}

rest=$cmd
[[ $cmd =~ $re ]] || exit 0
while [[ $rest =~ $re ]]; do
  rest=${rest#*"${BASH_REMATCH[0]}"}
  scan "$rest"
done

if [ ${#deny[@]} -gt 0 ]; then
  {
    echo "Blocked: gh api must stay read-only (${deny[0]})."
    echo "Use a dedicated gh subcommand for writes (gh pr create, gh issue comment, ...)."
    echo "Set CLAUDE_ALLOW_GH_API_WRITES=1 only if the operator explicitly asks for a write via gh api."
  } >&2
  exit 2
fi

# Quote bare {owner}/{repo}/{branch} words. Unquoted next to another quoted
# argument they stop the sandbox matching `gh *` as an excluded command, so the
# call runs sandboxed and dies with a misleading keychain TLS error.
fixed=$(sed -E "s/(^|[[:space:]])([^[:space:]'\"]*\\{(owner|repo|branch)\\}[^[:space:]'\"]*)/\\1'\\2'/g" <<<"$orig")
fixed=${fixed%$'\n'}

out='{"hookEventName":"PreToolUse"}'
if [ ${#ask[@]} -gt 0 ] && [ ${#deny[@]} -eq 0 ] && [ "$gql" = 1 ] && [ ${#ask[@]} -eq 1 ] && gql_read_only; then
  out='{"hookEventName":"PreToolUse","permissionDecision":"allow","permissionDecisionReason":"read-only graphql query"}'
elif [ ${#ask[@]} -gt 0 ]; then
  out=$(jq -cn --arg r "${ask[0]}" '{hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: $r}')
fi
# PreSkillShellCommand treats any updatedInput as a block, so leave reads alone there
if [ "$fixed" != "$orig" ] && [ "$event" != PreSkillShellCommand ]; then
  out=$(jq -c --arg c "$fixed" --argjson i "$tool_input" '. + {updatedInput: ($i + {command: $c})}' <<<"$out")
fi
[ "$out" = '{"hookEventName":"PreToolUse"}' ] || jq -cn --argjson o "$out" '{hookSpecificOutput: $o}'
exit 0
