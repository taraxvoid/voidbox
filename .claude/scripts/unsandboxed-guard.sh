#!/usr/bin/env bash
# Claude Code PreToolUse hook for Bash. gh, depot, gws and `git push|fetch|ls-remote`
# run outside the sandbox with real credentials (sandbox.excludedCommands).
# bare-call-guard.sh checks the shape of such a call; this checks its arguments,
# since several of their flags run a program, or read or write any file:
#   - git: known flags only, a configured remote or a https://github.com/ URL, and
#     no push that forces, deletes or lands on the default branch;
#   - gh: files it reads must be in this checkout or Claude's temp dirs, files it
#     writes in the temp dirs; the cwd must be a trusted checkout, since gh runs git;
#   - gh and depot subcommands not listed here ask first.
# Words are split the way the shell does it, so quoting can't hide a flag. A word
# whose start only the shell can know ($VAR, a glob) is refused, and so is a comment.
# tests/guard-words.py checks the splitting against real shells.
#
# Each call is logged with the decision to
# ${XDG_STATE_HOME:-~/.local/state}/claude-unsandboxed/<year-month>.jsonl, which
# the sandbox can't write. `unsandboxed-guard.sh --report [n]` sums up the last n
# (default 1000) calls.
# Escape hatch: CLAUDE_ALLOW_UNSANDBOXED_ARGS=1 (still logged).
set -uo pipefail
logdir=${XDG_STATE_HOME:-$HOME/.local/state}/claude-unsandboxed

if [ "${1:-}" = --report ]; then
  shopt -s nullglob
  logs=("$logdir"/*.jsonl)
  [ ${#logs[@]} -gt 0 ] || { echo "no calls logged in $logdir"; exit 0; }
  cat "${logs[@]}" | tail -n "${2:-1000}" |
    jq -r '(.cmd | split(" ")) as $w
      | [.decision, ($w[0:(if $w[0] == "gh" or $w[0] == "depot" then 3 else 2 end)] | join(" "))] | @tsv' |
    sort | uniq -c | sort -rn
  exit 0
fi

# shellcheck disable=SC1091 # git-trust-lib.sh, next to the real script
. "$(dirname "$(readlink -f "$0")")/git-trust-lib.sh" ||
  { echo "Blocked: git-trust-lib.sh is missing next to unsandboxed-guard.sh (re-run install.sh)." >&2; exit 2; }

# one jq for every field (each start costs milliseconds); @sh quotes them for eval
tool='' cmd='' cwd='' session=''
eval "$(jq -r '@sh "tool=\(.tool_name // "" | tostring) cmd=\(.tool_input.command // "" | tostring) cwd=\(.cwd // "" | tostring) session=\(.session_id // "" | tostring)"')"
[ "$tool" = Bash ] || exit 0
re='^[[:space:]]*["'\''\]?(git|gh|depot|gws|gwclean)([^[:alnum:]_.-]|$)'
[[ $cmd =~ $re ]] || exit 0

# Split the command: T holds the words, unquoted, C a class per word, and SEP is 1
# when the call holds more than one command. Classes: p plain, g has an unquoted
# glob or brace, d has an expansion after its start, u can't be judged.
T=() C=() SEP=''
# shellcheck disable=SC2016 # perl code, not shell
eval "$(CMD=$cmd perl -e '
  my $s = $ENV{CMD};
  my ($w, $in, $c, $sep) = ("", 0, "p", 0);
  my (@t, @c);
  my %rank = (p => 0, g => 1, d => 2, u => 3);
  sub up { my $n = shift; $c = $n if $rank{$n} > $rank{$c} }
  sub flush { if ($in) { push @t, $w; push @c, $c } ($w, $in, $c) = ("", 0, "p") }
  sub shq { my $x = shift; $x =~ s/\x27/\x27\\\x27\x27/g; "\x27$x\x27" }
  while ($s ne "") {
    if ($s =~ s/^\\\n//) { next }
    # space around the command; an escaped space or newline is no part of it
    if ($s =~ /^[ \t\n]+\z/) { last }
    if (!@t && !$in && $s =~ s/^\n//) { next }
    if ($s =~ s/^[ \t]+//) { flush(); next }
    # fd duplication (2>&1)
    if (!$in && $s =~ s/^[0-9]*>&([0-9]+|-)(?=\s|$)//) { next }
    if ($s =~ /^[\n;|&()<>]/) { $sep = 1; last }
    if ($s =~ s/^\x27([^\x27]*)\x27//) { $in = 1; $w .= $1; next }
    if ($s =~ s/^\$\x27((?:[^\x27\\]|\\.)*)\x27//s) {
      my $q = $1;
      up($w eq "" && $q =~ /^\\/ ? "u" : "d") if $q =~ /\\/;
      $in = 1; $w .= $q; next;
    }
    if ($s =~ s/^"((?:[^"\\]|\\.)*)"//s) {
      my $q = $1;
      (my $live = $q) =~ s/\\.//gs;
      up($w eq "" && $q =~ /^[\$`]/ ? "u" : "d") if $live =~ /[\$`]/;
      # a backslash-newline disappears here too
      $q =~ s/\\([\\"\$`\n])/$1 eq "\n" ? "" : $1/ge;
      $in = 1; $w .= $q; next;
    }
    if ($s =~ s/^\\(.)//s) { $in = 1; $w .= $1; next }
    # an unclosed quote, a backslash with nothing after it, or an unquoted
    # expansion (which may split into words; zsh has more, such as $=X and $^X)
    if ($s =~ /^["\x27`\\]/ || $s =~ /^\$[^ \t\n]/) { up("u") }
    # a comment: the shell drops the rest of the line
    elsif (!$in && $s =~ /^#/) { up("u") }
    elsif ($s =~ /^[*?\[{]/) { up($w eq "" || $w =~ /^-/ ? "u" : "g") }
    elsif (!$in && $s =~ s/^~(?=\/|\s|$)//) { $in = 1; $w = $ENV{HOME}; next }
    elsif (!$in && $s =~ /^[~=]/) { up("u") }
    $in = 1; $w .= substr($s, 0, 1, "");
  }
  flush();
  print "T=(", join(" ", map { shq($_) } @t), ") C=(", join(" ", @c), ") SEP=", ($sep ? 1 : ""), "\n";
' || echo 'T=("") C=(u)')"

# more than one command: it runs sandboxed, and bare-call-guard.sh says so
[ -z "$SEP" ] || exit 0
sub=${T[1]:-}

# record <decision> <reason>. Values given to gh secret/variable stay out of it.
record() {
  local shown=${cmd:0:300}
  case "${T[0]} $sub" in "gh secret" | "gh variable") shown="gh $sub ${T[2]:-} ..." ;; esac
  (umask 077 && mkdir -p "$logdir" &&
    jq -cn --arg s "$session" --arg d "$1" --arg r "$2" --arg w "$cwd" --arg c "$shown" \
      '{ts: (now | todate), session: $s, decision: $d, reason: $r, cwd: $w, cmd: $c}' \
      >>"$logdir/$(date +%Y-%m).jsonl") 2>/dev/null
  return 0
}
block() {
  if [ "${CLAUDE_ALLOW_UNSANDBOXED_ARGS:-}" = 1 ]; then record overridden "$1"; exit 0; fi
  record block "$1"
  echo "Blocked: $1. This command runs outside the sandbox with real credentials, so its arguments are limited (unsandboxed-guard.sh)." >&2
  exit 2
}
asking=''
ask() { asking=${asking:-$1}; }

for ((i = 0; i < ${#T[@]}; i++)); do
  [ "${C[i]}" != u ] ||
    block "the word \`${T[i]:0:60}\` starts with, or holds unquoted, something only the shell can expand (\$VAR, a glob, a brace), or starts a # comment. Put the literal value in, or use --body-file for text; drop a comment, or quote the #"
done

# real <path>: absolute real path of a file (which may not exist; its dir must)
real() {
  local p=$1 dir
  case $p in /*) ;; *) p=$cwd/$p ;; esac
  if [ -e "$p" ] || [ -L "$p" ]; then realpath "$p" 2>/dev/null; return; fi
  dir=$(cd "$(dirname "$p")" 2>/dev/null && pwd -P) || return 1
  printf '%s/%s' "$dir" "$(basename "$p")"
}
under() { # under <real path> <dir>...
  local p=$1 d
  shift
  for d in "$@"; do
    d=$(cd "$d" 2>/dev/null && pwd -P) || continue
    case $p in "$d" | "$d"/*) return 0 ;; esac
  done
  return 1
}
tmp=${CLAUDE_CODE_TMPDIR:-/tmp/claude-$(id -u)} # holds $TMPDIR and the scratchpad

# may_read, may_write <class> <path>: block unless gh may read, or write, it there
may_read() {
  local p
  [ "$2" != - ] || return 0
  p=$(real "$2")
  [ "$1" = p ] && [ -n "$p" ] || block "can't tell which file \`$2\` is"
  # only a trusted repo: one made in a scratch dir can claim any dir as its worktree
  if git_trust "$cwd" && under "$p" "$GT_TOP"; then return 0; fi
  under "$p" "$tmp" "$HOME/.claude/plans" ||
    block "it would read $p. Only files in this checkout or Claude's temp dir (\$TMPDIR, the scratchpad) may be sent"
}
may_write() {
  local p
  [ "$2" != - ] || return 0
  p=$(real "$2")
  [ "$1" = p ] && [ -n "$p" ] || block "can't tell where \`$2\` is"
  under "$p" "$tmp" ||
    block "it would write to $p. Download into Claude's temp dir (\$TMPDIR, the scratchpad), then copy what you need"
}

# git_args <bool longs> <value longs> <bool shorts> <value shorts>: check the flags
# after the subcommand; positionals end up in POS. git takes any unique prefix of a
# long flag, so only full names pass.
POS=()
git_args() {
  local longs=" $1 " vlongs=" $2 " shorts=$3 vshorts=$4 i j a name ch rest=''
  for ((i = 2; i < ${#T[@]}; i++)); do
    a=${T[i]}
    [ "${C[i]}" = p ] || block "\`$a\` has an expansion or an unquoted glob in it. Write it out"
    if [ -n "$rest" ] || [[ $a != -?* ]]; then POS+=("$a"); continue; fi
    if [ "$a" = -- ]; then
      rest=1
    elif [[ $a == --* ]]; then
      name=${a%%=*}
      if [[ $vlongs == *" $name "* ]]; then
        [ "$name" != "$a" ] || i=$((i + 1))
      elif [[ $longs != *" $a "* ]]; then
        block "\`git $sub $name\` is not on the list of allowed flags"
      fi
    else
      for ((j = 1; j < ${#a}; j++)); do
        ch=${a:j:1}
        if [ -n "$vshorts" ] && [[ $vshorts == *"$ch"* ]]; then
          [ $((j + 1)) -lt ${#a} ] || i=$((i + 1))
          break
        fi
        [[ $shorts == *"$ch"* ]] || block "\`git $sub -$ch\` is not on the list of allowed flags"
      done
    fi
  done
}
# git_remote <name or URL, or nothing>: a path would run that repo's hooks and config
git_remote() {
  [ -n "$1" ] || return 0
  if [[ $1 =~ ^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/?$ ]]; then return 0; fi
  if [[ $1 =~ ^[A-Za-z0-9_][A-Za-z0-9_./-]*$ ]] &&
    git -C "$cwd" config --get "remote.$1.url" >/dev/null 2>&1; then return 0; fi
  block "\`$1\` is neither a configured remote nor a https://github.com/<owner>/<repo> URL"
}
git_push_target() { # <refspec>
  local ref=$1 dst def
  case $ref in
    +*) block "\`$ref\` is a forced push" ;;
    *\**) block "\`$ref\` pushes several branches" ;;
    :*) block "\`$ref\` deletes a remote branch, or pushes every matching one" ;;
  esac
  dst=${ref#*:}
  case $dst in HEAD | @ | '') dst=$(git -C "$cwd" symbolic-ref -q --short HEAD) || return 0 ;; esac
  dst=${dst#refs/} dst=${dst#heads/}
  def=$(git -C "$cwd" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)
  case $dst in
    main | master | "${def#origin/}") block "it pushes to $dst. Push a branch and open a PR" ;;
  esac
}

check_git() {
  local w r quiet="--quiet --verbose --progress --no-progress --ipv4 --ipv6"
  if [[ $sub == -* ]]; then
    for w in "${T[@]}"; do
      case $w in push | fetch | pull | ls-remote)
        block "git's global options come before \`$w\`. Run \`cd <repo>\` as its own call, then plain \`git $w\` (for a pull: fetch, then merge)" ;;
      esac
    done
    exit 0
  fi
  case $sub in
    push)
      git_args "$quiet --set-upstream --dry-run --no-verify --verify --porcelain --tags --follow-tags --no-follow-tags --atomic --no-atomic --thin --no-thin" \
        "" uqvn46 ""
      git_remote "${POS[0]:-}"
      if [ ${#POS[@]} -gt 1 ]; then
        for r in "${POS[@]:1}"; do git_push_target "$r"; done
      else
        git_push_target HEAD
      fi
      ;;
    fetch)
      git_args "$quiet --all --append --atomic --dry-run --force --multiple --no-auto-gc --no-auto-maintenance --no-recurse-submodules --no-tags --no-write-fetch-head --porcelain --prune --prune-tags --refetch --set-upstream --tags --unshallow --update-shallow" \
        "--deepen --depth --filter --jobs --negotiation-tip --refmap --shallow-exclude --shallow-since" \
        aqvptnPf46 j
      if [[ " ${T[*]} " == *" --multiple "* ]]; then
        for r in ${POS[@]+"${POS[@]}"}; do git_remote "$r"; done
      else
        git_remote "${POS[0]:-}"
      fi
      # a submodule's git dir has a config of its own
      if git_trust "$cwd" && [ -e "$GT_COMMON/modules" ] &&
        [[ " ${T[*]} " != *" --no-recurse-submodules "* ]]; then
        block "this repo has submodules, whose git config is not checked. Add --no-recurse-submodules"
      fi
      ;;
    ls-remote)
      git_args "$quiet --heads --branches --tags --refs --get-url --symref --exit-code" --sort htqb ""
      git_remote "${POS[0]:-}"
      ;;
    *) exit 0 ;; # runs sandboxed
  esac
}

check_depot() {
  case "$sub ${T[2]:-} ${T[3]:-}" in
    "ci status "* | "ci logs "* | "ci diagnose "* | "ci summary "* | "ci metrics "*) ;;
    "ci run list" | "ci run show" | "ci workflow list" | "ci workflow show" | "ci artifacts list") ;;
    "org list "* | "org show "* | "projects list "* | "projects get "* | "list builds "* | "list projects "*) ;;
    "usage "* | "tests list "* | "tests analytics "*) ;;
    "version "* | "--version "* | "help "* | "--help "* | "  ") ;;
    *) ask "\`depot $sub ${T[2]:-}\` is not on the list of read-only depot commands" ;;
  esac
}

# path_arg <r|w> <class> <value>
path_arg() {
  local v=$3
  if [ "$sub $act" = "workflow run" ]; then # -F key=@file
    [[ $v == *=@* ]] || return 0
    v=${v#*=@}
  fi
  if [ "$1" = w ]; then wrote=1; may_write "$2" "$v"; else may_read "$2" "$v"; fi
}

check_gh() {
  local i j a c ch v name mode w pos=0
  # the flags that name a file gh reads, or writes, for this subcommand
  local rlong='' rshort='' wlong='' wshort=''
  wrote=''
  git_trust "$cwd"
  [ $? -ne 1 ] || block "$GT_WHY, and gh runs git there. cd to a checkout under ~/projects or one of its worktrees"
  case $sub in
    --help | --version) return 0 ;;
    -*) block "put gh's subcommand first and its flags after it" ;;
  esac
  act=${T[2]:-}
  [[ $act != -* ]] || act=''
  case "$sub $act" in
    "pr create") rlong="--body-file --attach --recover --template" rshort=FT ;;
    "pr edit" | "pr comment" | "pr review" | "pr merge" | "issue edit" | "issue comment")
      rlong="--body-file --attach" rshort=F ;;
    "issue create") rlong="--body-file --attach --recover" rshort=F ;;
    "release create") rlong="--notes-file" rshort=F ;;
    "run download" | "release download") wlong="--dir --output" wshort=DO ;;
    "workflow run") rlong="--field" rshort=F ;;
    "pr view" | "pr checks" | "pr list" | "pr diff" | "pr status" | "pr close" | "pr reopen" | "pr ready" | "pr update-branch") ;;
    "issue view" | "issue list" | "issue status" | "issue close" | "issue reopen") ;;
    "run view" | "run list" | "run watch" | "run rerun" | "run cancel") ;;
    "workflow list" | "workflow view" | "release list" | "release view" | "repo view" | "repo list") ;;
    "label list" | "label create" | "cache list" | "org list") ;;
    "ruleset list" | "ruleset view" | "ruleset check" | "secret list" | "variable list" | "variable get") ;;
    "aw compile" | "aw version" | "aw status" | "aw list") ;;
    "search "* | "api "* | "reply-thread "* | "resolve-thread "* | "coderabbit-review "* | "pending-deploys "* | "status "* | "actions-lock "*) ;;
    "help "* | "version "* | " ") ;;
    "auth status")
      for w in "${T[@]:3}"; do
        case $w in --show-token* | -[!-]*t* | -t*) block "it prints the GitHub token" ;; esac
      done
      return 0
      ;;
    "auth "* | "alias "* | "config "* | "extension "* | "ext "* | "co "* | "pr checkout" | "repo clone" | "repo fork" | "codespace "* | "cs "*)
      block "\`gh $sub $act\` handles the token, installs code or checks code out unsandboxed. Use git fetch and a sandboxed checkout, or hand the command to Tara" ;;
    *) ask "\`gh $sub $act\` is not on the list of known gh commands" ;;
  esac
  for ((i = 2; i < ${#T[@]}; i++)); do
    a=${T[i]} c=${C[i]}
    case $a in
      # these take a value in every command above, so the next word is no flag
      --title | --body | --notes | --subject | --description | --search | --jq | --json | --repo | --limit | -t | -b | -q | -R | -L)
        i=$((i + 1))
        continue
        ;;
    esac
    case "$sub $act $a" in "release create -n" | "release create --target") i=$((i + 1)); continue ;; esac
    if [[ $a != -?* ]]; then
      pos=$((pos + 1))
      # gh release create <tag> <files>: position 1 is "create"
      if [ "$sub $act" = "release create" ] && [ "$pos" -gt 2 ]; then may_read "$c" "${a%%#*}"; fi
      continue
    fi
    [ "$c" != d ] || block "the flag \`${a%%=*}\` is joined to a value with an expansion. Put a space between them, or use --body-file"
    mode=''
    if [[ $a == --* ]]; then
      name=${a%%=*}
      [[ " $rlong " != *" $name "* ]] || mode=r
      [[ " $wlong " != *" $name "* ]] || mode=w
      [ -n "$mode" ] || continue
      if [ "$name" != "$a" ]; then v=${a#*=}; else i=$((i + 1)) v=${T[i]:-} c=${C[i]:-p}; fi
      [ "$name" != --attach ] || v=${v%%#*}
      path_arg "$mode" "$c" "$v"
      continue
    fi
    # bundled short flags: one that takes a value ends the bundle
    case $a in -[tbRLqBH]*) continue ;; esac
    for ((j = 1; j < ${#a}; j++)); do
      ch=${a:j:1}
      [ -n "$rshort" ] && [[ $rshort == *"$ch"* ]] && mode=r
      [ -n "$wshort" ] && [[ $wshort == *"$ch"* ]] && mode=w
      [ -n "$mode" ] || continue
      v=${a:j+1} v=${v#=}
      [ -n "$v" ] || { i=$((i + 1)) v=${T[i]:-} c=${C[i]:-p}; }
      path_arg "$mode" "$c" "$v"
      break
    done
  done
  # without -D or -O a download lands in the cwd
  if [ -n "$wlong" ] && [ -z "$wrote" ]; then may_write p "$cwd"; fi
}

case ${T[0]} in
  git) check_git ;;
  gh) check_gh ;;
  depot) check_depot ;;
  gws | gwclean)
    for w in "${T[@]}"; do
      case $w in --yes | --confirm | -y | __*) block "\`${T[0]} $w\` removes worktrees or pushes branches, which is Tara's to run" ;; esac
    done
    ;;
  *) exit 0 ;;
esac

if [ -n "$asking" ] && [ "${CLAUDE_ALLOW_UNSANDBOXED_ARGS:-}" != 1 ]; then
  record ask "$asking"
  jq -cn --arg r "$asking (it runs outside the sandbox)" \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: $r}}'
else
  record pass ""
fi
exit 0
