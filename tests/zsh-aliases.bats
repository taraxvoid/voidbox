# gwc, gpo and the gwl/gwo rows from .zsh_aliases, run in zsh with gh and the worktree hook stubbed
load assert

setup() {
  load helpers
  setup_env
  command -v zsh >/dev/null || skip "zsh not installed"
  export HOME=$BATS_TEST_TMPDIR/home
  mkdir -p "$HOME/.claude/scripts"
  HOME=$(cd "$HOME" && pwd -P)
  # stub hook: records its input, makes the dir, prints it
  cat >"$HOME/.claude/scripts/worktree-create.sh" <<'EOF'
#!/usr/bin/env bash
in=$(cat); printf '%s\n' "$in" >"$HOME/hook-input"
d=$HOME/worktrees/personal/app/$(jq -r .name <<<"$in"); mkdir -p "$d"; printf '%s\n' "$d"
EOF
  chmod +x "$HOME/.claude/scripts/worktree-create.sh"
}

# z <code>: run code in zsh with the aliases loaded and gh/git stubbed
z() {
  zsh -fc '
    gh() {
      case "$1 $2" in
        "issue view") print -r -- "$GH_TITLE" ;;
        "pr view") print -r -- "feat-branch	$GH_AUTHOR" ;;
        "pr checkout") print -r -- "checked out $3" ;;
        "api user") print -r -- me ;;
      esac
    }
    source "$0"
    git() { case $1 in push) return 0 ;; branch) print worktree-x ;; rev-parse) print -r -- "$GIT_TOP" ;; worktree) ;; esac }
    '"$1" "$BATS_TEST_DIRNAME/../.zsh_aliases"
}

@test "gwc names the worktree <N>-<slug of the issue title>" {
  GH_TITLE='Fix: the "sbx" sandbox, again!!' run z 'gwc 42 && print -r -- $PWD'
  [ "$status" -eq 0 ]
  [ "$(jq -r .name "$HOME/hook-input")" = "42-fix-the-sbx-sandbox-again" ]
  assert_output --regexp "$(re_quote "$HOME/worktrees/personal/app/42-fix-the-sbx-sandbox-again")\$"
}

@test "gwc caps the slug at 40 chars without a trailing dash" {
  # the 40th char is the dash after the d's
  GH_TITLE='aaaaaaaaaa bbbbbbbbbb cccccccccc dddddd eeeeeeeeee' run z 'gwc "#7"'
  [ "$status" -eq 0 ]
  [ "$(jq -r .name "$HOME/hook-input")" = "7-aaaaaaaaaa-bbbbbbbbbb-cccccccccc-dddddd" ]
}

@test "gwc takes an explicit slug and rejects a non-number" {
  run z 'gwc 9 My-Slug'
  [ "$(jq -r .name "$HOME/hook-input")" = "9-my-slug" ]
  run z 'gwc abc'
  [ "$status" -eq 2 ]
}

@test "gpo asks before checking out someone else's PR in a trusted tree, default no" {
  GIT_TOP=$HOME/projects/personal/app GH_AUTHOR=stranger run z 'gpo 5 </dev/null'
  [ "$status" -eq 1 ]
  assert_output --partial "#5 is by stranger"
  refute_output --partial "checked out"
}

@test "every first-party tree, worktrees too, counts as trusted; others don't" {
  for d in projects/foxlight/app worktrees/foxlight/app/x projects/ravenflight/app; do
    run z "_in_trusted_tree \$HOME/$d"
    [ "$status" -eq 0 ] || { echo "untrusted: $d"; return 1; }
  done
  for d in projects/untrusted/app projects/personal projects/foxlight2/app personal/app; do
    run z "_in_trusted_tree \$HOME/$d"
    [ "$status" -ne 0 ] || { echo "trusted: $d"; return 1; }
  done
}

@test "gpo trusts a PR by your own agent app, but no other app" {
  mkdir -p "$HOME/.config/agent-gh/me"
  echo 'my-agent[bot]' >"$HOME/.config/agent-gh/me/bot"
  GIT_TOP=$HOME/projects/personal/app run z '_pr_trust_ok app/my-agent 5'
  [ "$status" -eq 0 ]
  GIT_TOP=$HOME/projects/personal/app run z '_pr_trust_ok app/other 5 </dev/null'
  [ "$status" -eq 1 ]
}

@test "gpo checks out your own PR, or any PR outside the trusted tiers, without asking" {
  GIT_TOP=$HOME/projects/personal/app GH_AUTHOR=me run z 'gpo 5'
  assert_output --partial "checked out 5"
  GIT_TOP=$HOME/projects/untrusted/app GH_AUTHOR=stranger run z 'gpo 5'
  assert_output --partial "checked out 5"
}

@test "every entry in the gps action menu runs something" {
  run zsh -fc '
    source "$0"
    menu=$1
    fzf() { cat >$menu; print -r -- $pick }
    for f in gh _gh_paged _gh_pr_checks gpt _gh_pr_logs _gh_pr_checkout gpqs gpdq _gh_pr_automerge _gh_pr_rerun; do
      functions[$f]="print ran"
    done
    _page() { cat }
    read() { return 0 }
    pick= && _gh_pr_act 5
    for pick in ${(f)"$(<$menu)"}; do
      [[ $(_gh_pr_act 5) == *ran* ]] || { print "dead entry: $pick"; rc=1 }
    done
    exit ${rc:-0}' "$BATS_TEST_DIRNAME/../.zsh_aliases" "$BATS_TEST_TMPDIR/menu"
  echo "$output"
  [ "$status" -eq 0 ]
  [ -s "$BATS_TEST_TMPDIR/menu" ]
}

@test "bare gpo checks out the PR picked in the gps picker, no action menu" {
  GIT_TOP=$HOME/projects/untrusted/app run z '_gh_pr_pick() { print -u2 "prompt: $1"; print 5 }; _gh_pr_act() { print menu }; gpo'
  assert_output --partial "prompt: PR checkout> "
  assert_output --partial "checked out 5"
  refute_output --partial "menu"
}

@test "_gh_pr_pick prints the picked PR number, most recently updated first" {
  run zsh -fc '
    gh() { case "$1 $2" in
      "api user") print me ;;
      "pr list") print -r -- "[{\"number\":3,\"title\":\"t\",\"author\":{\"login\":\"me\"},\"updatedAt\":\"2026-01-01T00:00:00Z\"},{\"number\":8,\"title\":\"u\",\"author\":{\"login\":\"x\"},\"updatedAt\":\"2026-02-01T00:00:00Z\"}]" ;;
    esac }
    fzf() { head -1 }
    source "$0"; _gh_pr_pick "PR> " ""' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 0 ]
  [ "$output" = 8 ]
}

@test "gpl shows each PR's open review thread count, and skips it if the lookup fails" {
  run zsh -fc '
    gh() { case "$1 $2" in
      "api user") print me ;;
      "repo view") print o/r ;;
      "api graphql") [[ -n $FAIL ]] && return 1; print -r -- "{\"data\":{\"repository\":{\"pullRequests\":{\"nodes\":[{\"number\":3,\"reviewThreads\":{\"nodes\":[{\"isResolved\":false},{\"isResolved\":true},{\"isResolved\":false}]}},{\"number\":8,\"reviewThreads\":{\"nodes\":[{\"isResolved\":true}]}}]}}}}" ;;
      "pr list") print -r -- "[{\"number\":3,\"title\":\"t\",\"author\":{\"login\":\"x\"},\"headRefName\":\"b\",\"baseRefName\":\"main\",\"updatedAt\":\"2026-01-01T00:00:00Z\"},{\"number\":8,\"title\":\"u\",\"author\":{\"login\":\"me\"},\"headRefName\":\"c\",\"baseRefName\":\"main\",\"updatedAt\":\"2026-01-01T00:00:00Z\"}]" ;;
    esac }
    source "$0"; gpl; echo ---; FAIL=1 gpl' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 0 ]
  [ "$(grep -c '2 open threads' <<<"$output")" -eq 1 ]
  [ "$(grep -c 'open thread' <<<"$output")" -eq 1 ]
  assert_output --partial "#8"
}

@test "_gw_rows feeds gwl and gwo: path and branch, then gwl's colored row" {
  r=$BATS_TEST_TMPDIR/repo
  git init -q -b main "$r"
  git -C "$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
  git -C "$r" worktree add -q -b feat "$BATS_TEST_TMPDIR/wt"
  echo x >"$BATS_TEST_TMPDIR/wt/f"
  cd "$BATS_TEST_TMPDIR/wt"
  run zsh -fc 'gh() { return 1 }; source "$0"; _gw_rows' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 0 ]
  wt=$(pwd -P)
  assert_line --index 1 --regexp "^$(re_quote "$wt")"$'\tfeat\t''\* .*feat.*1 dirty.*no PR'
  run zsh -fc 'gh() { return 1 }; source "$0"; gwl' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  assert_line --index 1 --regexp '^\* .*feat'
  refute_line --index 1 --partial $'\t'
}

@test "_gw_rows -t lists the worktree with the newest commit first" {
  r=$BATS_TEST_TMPDIR/repo
  git init -q -b main "$r"
  GIT_COMMITTER_DATE="2026-01-01T00:00:00Z" git -C "$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
  git -C "$r" worktree add -q -b feat "$BATS_TEST_TMPDIR/wt"
  GIT_COMMITTER_DATE="2026-06-01T00:00:00Z" git -C "$BATS_TEST_TMPDIR/wt" -c user.name=t -c user.email=t@t commit -q --allow-empty -m two
  cd "$r"
  run zsh -fc 'gh() { return 1 }; source "$0"; _gw_rows -t' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 0 ]
  assert_line --index 0 --partial $'\tfeat\t'
  assert_line --index 1 --partial $'\tmain\t'
}

# gwl_cache_repo: a repo with one worktree on branch feat, cwd inside it
gwl_cache_repo() {
  r=$BATS_TEST_TMPDIR/repo
  git init -q -b main "$r"
  git -C "$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
  git -C "$r" worktree add -q -b feat "$BATS_TEST_TMPDIR/wt"
  cd "$BATS_TEST_TMPDIR/wt"
  export XDG_CACHE_HOME=$BATS_TEST_TMPDIR/cache GWL_CALLS=$BATS_TEST_TMPDIR/calls
}

# gh stub: counts calls, answers "open" lists with PR #7 on feat, "all" lists with nothing
gwl_gh_stub='gh() {
  print x >>"$GWL_CALLS"
  case "$*" in
    *"--state open"*) print -r -- "[{\"number\":7,\"title\":\"t\",\"author\":{\"login\":\"x\"},\"headRefName\":\"feat\",\"headRefOid\":\"abc\",\"state\":\"OPEN\",\"isDraft\":true,\"updatedAt\":\"2026-01-01T00:00:00Z\"}]" ;;
    *) print -r -- "[]" ;;
  esac
}'

@test "gwl caches the PR lookup: a second run within the TTL makes no gh call, -r refetches" {
  gwl_cache_repo
  run zsh -fc "$gwl_gh_stub"'; source "$0"; gwl; wc -l <"$GWL_CALLS"' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 0 ]
  assert_output --regexp '#7.*draft'
  assert_equal "${lines[${#lines[@]}-1]}" 2
  run zsh -fc "$gwl_gh_stub"'; source "$0"; gwl; wc -l <"$GWL_CALLS"' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  assert_output --regexp '#7.*draft'
  assert_equal "${lines[${#lines[@]}-1]}" 2
  run zsh -fc "$gwl_gh_stub"'; source "$0"; gwl -r; wc -l <"$GWL_CALLS"' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  assert_equal "${lines[${#lines[@]}-1]}" 4
}

@test "gwl serves a stale cache at once and refreshes it in the background" {
  gwl_cache_repo
  run zsh -fc "$gwl_gh_stub"'; source "$0"; gwl >/dev/null' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  f=$(echo "$XDG_CACHE_HOME"/zsh/gwl-*.json)
  touch -t 200001010000 "$f"
  run zsh -fc "$gwl_gh_stub"'; source "$0"; gwl' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  assert_output --regexp '#7.*draft'
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    [ "$(wc -l <"$GWL_CALLS")" -ge 4 ] && [ "$(find "$f" -newermt 2001-01-01 | wc -l)" -eq 1 ] && [ ! -e "$f.lock" ] && break
    sleep 0.2
  done
  [ "$(wc -l <"$GWL_CALLS")" -eq 4 ]
  [ -z "$(find "$f.lock" 2>/dev/null)" ]
}

@test "gwl reports dirty files, ahead and behind from one status call per worktree" {
  gwl_cache_repo
  echo x >f
  run zsh -fc 'gh() { return 1 }; source "$0"; gwl' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  assert_line --index 1 --partial "1 dirty"
  git add f
  git -c user.name=t -c user.email=t@t commit -q -m c
  git branch -q --set-upstream-to=main
  run zsh -fc 'gh() { return 1 }; source "$0"; gwl' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  assert_line --index 1 --partial "ahead 1"
  refute_line --index 1 --partial "dirty"
}

@test "fdsd replaces a literal string in files matching the glob, hidden ones only with --hidden" {
  command -v fd >/dev/null && command -v sd >/dev/null || skip "fd and sd not installed"
  d=$BATS_TEST_TMPDIR/proj; mkdir -p "$d/.hid"
  echo 'a: foo.x' >"$d/one.yaml"; echo 'a: foo.x' >"$d/.hid/two.yaml"; echo 'a: foo.x' >"$d/three.txt"
  cd "$d"
  run zsh -fc 'source "$0"; fdsd foo.x bar "*yaml"' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 0 ]
  [ "$(cat one.yaml)" = "a: bar" ]
  [ "$(cat .hid/two.yaml)" = "a: foo.x" ]
  # eval parses after the sourcing, so the noglob alias keeps *yaml from expanding
  run zsh -fc 'source "$0"; eval "fdsd foo.x bar *yaml --hidden"' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 0 ]
  [ "$(cat .hid/two.yaml)" = "a: bar" ]
  [ "$(cat three.txt)" = "a: foo.x" ]
}

@test "fdsd -a replaces in every non-hidden file, hidden ones too with --hidden" {
  command -v fd >/dev/null && command -v sd >/dev/null || skip "fd and sd not installed"
  d=$BATS_TEST_TMPDIR/proj; mkdir -p "$d/.hid" "$d/sub"
  echo 'foo' >"$d/one.yaml"; echo 'foo' >"$d/sub/two.txt"; echo 'foo' >"$d/.hid/three"; echo 'foo' >"$d/.dot"
  cd "$d"
  run zsh -fc 'source "$0"; fdsd foo bar -a' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 0 ]
  [ "$(cat one.yaml)" = "bar" ]
  [ "$(cat sub/two.txt)" = "bar" ]
  [ "$(cat .hid/three)" = "foo" ]
  [ "$(cat .dot)" = "foo" ]
  run zsh -fc 'source "$0"; fdsd --hidden foo bar --all' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 0 ]
  [ "$(cat .hid/three)" = "bar" ]
  [ "$(cat .dot)" = "bar" ]
}

@test "fdsd needs exactly one of a glob or -a" {
  run zsh -fc 'source "$0"; fdsd foo bar' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 2 ]
  run zsh -fc 'source "$0"; fdsd foo bar "*yaml" -a' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 2 ]
}

@test "re-sourcing .zsh_aliases (sz) does not trip over the fdsd alias" {
  run zsh -fc 'source "$0"; source "$0"' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  refute_output --partial "parse error"
}

# _gh_me with a gh stub that counts its `api user` calls in $HOME/calls
gh_me() {
  zsh -fc '
    gh() { print x >>"$HOME/calls"; print -r -- "${GH_LOGIN-me}"; [[ -n ${GH_FAIL-} ]] && return 1 || return 0 }
    source "$0"
    '"$1" "$BATS_TEST_DIRNAME/../.zsh_aliases"
}

@test "_gh_me asks gh once, then answers from the cache" {
  run gh_me '_gh_me; _gh_me'
  [ "$status" -eq 0 ]
  [ "$output" = $'me\nme' ]
  [ "$(wc -l <"$HOME/calls")" -eq 1 ]
}

@test "_gh_me refetches when gh's hosts.yml is newer than the cache" {
  export GH_CONFIG_DIR="$HOME/ghcfg" # CI may set XDG_CONFIG_HOME, which moves hosts.yml
  gh_me '_gh_me' >/dev/null
  mkdir -p "$GH_CONFIG_DIR"
  touch -t 203001010000 "$GH_CONFIG_DIR/hosts.yml"
  GH_LOGIN=other run gh_me '_gh_me'
  [ "$output" = other ]
  [ "$(wc -l <"$HOME/calls")" -eq 2 ]
}

@test "_gh_me caches nothing when the lookup fails" {
  GH_FAIL=1 run gh_me '_gh_me'
  [ "$status" -ne 0 ]
  [ ! -e "$HOME/.cache/zsh/gh-login" ]
}

@test "lg launches lazygit" {
  run zsh -fc 'source "$0"; lazygit() { print -r -- "lazygit $*"; }; eval "lg -p /x"' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 0 ]
  [ "$output" = "lazygit -p /x" ]
}

# stub_yazi <body>: a yazi on PATH that y's guard sees; $1 is the dir, $2 --cwd-file=<f>
stub_yazi() {
  mkdir -p "$HOME/bin"
  printf '#!/bin/sh\n%s\n' "$1" >"$HOME/bin/yazi"
  chmod +x "$HOME/bin/yazi"
}

@test "y cds to the dir yazi was left in" {
  mkdir -p "$HOME/there"
  stub_yazi 'printf %s "$1" >"${2#--cwd-file=}"'
  run env PATH="$HOME/bin:$PATH" zsh -fc 'source "$0"; cd /; y "$1"; print -r -- $PWD' "$BATS_TEST_DIRNAME/../.zsh_aliases" "$HOME/there"
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/there" ]
}

@test "y stays put when yazi quits without writing a cwd (Q)" {
  stub_yazi ':'
  run env PATH="$HOME/bin:$PATH" zsh -fc 'source "$0"; cd /; y; print -r -- $PWD' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$output" = / ]
}

@test "git shortcut aliases are defined" {
  run zsh -fc 'source "$0"; for a in gs gb gd gl ga gci gma; do print -r -- "$a=$aliases[$a]"; done' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "gs=git status" ]
  [ "${lines[3]}" = "gl=git log -5" ]
  [ "${lines[6]}" = "gma=git merge --abort" ]
}

# zns <code>: run code in zsh with the aliases loaded and npm stubbed. npm calls
# are logged to $HOME/npm-calls; `stage list --json` prints $NS_LIST, `stage
# view <id> --json` prints {"status": <$NS_STATUS_<id>, default ready>}.
zns() {
  : >"$HOME/npm-calls"
  zsh -fc '
    source "$0"
    npm() {
      print -r -- "npm $*" >>"$HOME/npm-calls"
      case "$2 ${@[-1]}" in
        "list --json") print -r -- "${NS_LIST:-[]}" ;;
        "view --json") local v="NS_STATUS_$3"; print -r -- "{\"status\":\"${(P)v:-ready}\",\"packageName\":\"pkg-$3\",\"version\":\"1.0.0\"}" ;;
        *) print -r -- "npm $*" ;;
      esac
    }
    '"$1" "$BATS_TEST_DIRNAME/../.zsh_aliases"
}

NS_TWO='[{"id":"a1","packageName":"voidflow","version":"1.6.5","tag":"latest","status":"validating","createdAt":"2026-11-27T17:05:30.830Z"},
{"id":"b2","packageName":"@x/voidflow","version":"1.6.5","tag":"latest","status":"ready","createdAt":"2026-11-27T17:05:26.563Z"}]'

@test "nsl prints one line per staged publish with its status" {
  NS_LIST=$NS_TWO run zns nsl
  [ "$status" -eq 0 ]
  assert_line --index 0 --regexp '^voidflow@1\.6\.5 +latest +validating +2026-11-27 17:05$'
  assert_line --index 1 --regexp '^@x/voidflow@1\.6\.5.*ready'
}

@test "nsl says so when nothing is staged" {
  run zns nsl
  [ "$status" -eq 0 ]
  [ "$output" = "No staged publishes" ]
}

@test "nsl replaces an old nsl alias when re-sourced" {
  run zsh -fc 'alias nsl="npm stage list"; source "$0"; whence -w nsl' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$output" = "nsl: function" ]
}

@test "nsv/nsa/nsd pass explicit ids to npm stage (nsd rejects)" {
  run zns 'nsv a-1; nsa b-2; nsd c-3 d-4'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "npm stage view a-1" ]
  [ "${lines[1]}" = "npm stage approve b-2" ]
  [ "${lines[2]}" = "npm stage reject c-3" ]
  [ "${lines[3]}" = "npm stage reject d-4" ]
}

@test "nsa skips a validating publish without calling approve, and approves the rest" {
  NS_STATUS_a1=validating run zns 'nsa a1 b2'
  [ "$status" -eq 1 ]
  assert_output --regexp "pkg-a1@1\\.0\\.0 is still in npm's automated review.*nsa -w"
  assert_output --partial "npm stage approve b2"
  refute grep -q "approve a1" "$HOME/npm-calls"
}

@test "nsa -w polls until the review finishes, then approves" {
  # view runs in a subshell, so count the calls in the log: validating twice
  run zns '
    functions[_npm_stub]=$functions[npm]
    npm() {
      [[ $2 == view && $(grep -c "stage view" "$HOME/npm-calls") -lt 2 ]] && local NS_STATUS_a1=validating
      _npm_stub "$@"
    }
    NS_WAIT_STEP=0 nsa -w a1'
  [ "$status" -eq 0 ]
  assert_output --partial "waiting for npm's automated review of pkg-a1@1.0.0"
  [ "$(grep -c "stage view a1" "$HOME/npm-calls")" -eq 3 ]
  [ "$(grep -c "stage approve a1" "$HOME/npm-calls")" -eq 1 ]
}

@test "nsa -w gives up after NS_WAIT_MAX" {
  NS_STATUS_a1=validating run zns 'NS_WAIT_STEP=1 NS_WAIT_MAX=0 nsa -w a1'
  [ "$status" -eq 1 ]
  assert_output --partial "still validating after 0s, giving up"
  refute grep -q "approve a1" "$HOME/npm-calls"
}

@test "nsd with no id and no terminal runs bare npm stage reject (no picker)" {
  run zns nsd
  [ "$output" = "npm stage reject" ]
}

@test "_ns_pick offers the rows from npm stage list --json and passes fzf flags" {
  NS_LIST=$NS_TWO run zns 'fzf() { print -r -- "fzf $*" >&2; head -1; }; _ns_pick -m'
  [ "$status" -eq 0 ]
  assert_output --regexp 'fzf -m .*--with-nth=2\.\.'
  assert_output --partial $'a1\tvoidflow@1.6.5\tlatest\tvalidating\t2026-11-27 17:05'
}

@test "_ns_pick says so when nothing is staged" {
  run zns _ns_pick
  [ "$status" -eq 1 ]
  assert_output --partial "No staged publishes"
}

# zb <code>: run code in zsh with the aliases loaded, on branch $BRANCH (default
# worktree-12-x) whose open PR is $PR (none if unset). gh calls go to
# $HOME/gh-calls; fzf prints "picker" and cancels. tty_gpd is gpd as if stdout
# were a terminal.
zb() {
  : >"$HOME/gh-calls"
  zsh -fc '
    source "$0"
    gh() {
      print -r -- "gh $*" >>"$HOME/gh-calls"
      case "$1 $2" in
        "pr view") [[ -n ${PR-} ]] && print -r -- $PR || return 1 ;;
        "api user") print me ;;
        "pr list") print "[]" ;;
      esac
    }
    git() { [[ $1 == branch ]] && print -r -- "${BRANCH-worktree-12-x}" }
    fzf() { print -u2 picker; return 1 }
    commands[fzf]=/usr/bin/true
    _page() { cat }
    functions[tty_gpd]=${functions[gpd]/"[[ ! -t 1 ]]"/false}
    '"$1" "$BATS_TEST_DIRNAME/../.zsh_aliases"
}

@test "bare gpd pages the current branch's PR diff without a picker" {
  PR=7 run zb 'tty_gpd'
  [ "$status" -eq 0 ]
  refute_output --partial "picker"
  [ "$(tail -1 "$HOME/gh-calls")" = "gh pr diff --color=always" ]
}

@test "gpd opens the picker when the branch has no PR, or with -p" {
  run zb 'tty_gpd'
  assert_output --partial "picker"
  PR=7 run zb 'tty_gpd -p'
  assert_output --partial "picker"
  run grep -c 'pr diff' "$HOME/gh-calls"
  [ "$output" = 0 ]
}

@test "gpx asks before closing the current branch's PR, default no; -y skips it" {
  PR=7 run zb 'gpx </dev/null'
  [ "$status" -eq 1 ]
  assert_output --partial "Close #7 and delete its branch?"
  run grep -c 'pr close' "$HOME/gh-calls"
  [ "$output" = 0 ]
  PR=7 run zb 'gpx <<<y'
  [ "$status" -eq 1 ]
  run grep -c 'pr close' "$HOME/gh-calls"
  [ "$output" = 0 ]
  PR=7 run zb 'gpx -y; cat "$HOME/gh-calls"'
  assert_output --partial "gh pr close 7 --delete-branch"
  run zb 'gpx --yes -c bye 9; cat "$HOME/gh-calls"'
  assert_output --partial "gh pr close 9 --delete-branch -c bye"
  run zb 'gpx -y'
  [ "$status" -eq 1 ]
  assert_output --partial "no open PR"
}

# zm <code>: like zb for gpm. The branch's open PR is 7 ($STATE is its merge
# state, default BLOCKED); the repo allows auto-merge when $AUTO is true. gh
# calls go to $HOME/gh-calls.
zm() {
  : >"$HOME/gh-calls"
  zsh -fc '
    source "$0"
    gh() {
      print -r -- "gh $*" >>"$HOME/gh-calls"
      case "$1 $2" in
        "pr view") [[ $* == *mergeStateStatus* ]] \
          && print -r -- "https://github.com/o/r/pull/7	${STATE-BLOCKED}	main" || print 7 ;;
        "api repos/o/r") print -r -- "${AUTO-false}" ;;
        "api repos/o/r/rules/branches/main") print -r -- "${QUEUE-false}" ;;
      esac
    }
    '"$1" "$BATS_TEST_DIRNAME/../.zsh_aliases"
}

@test "gpm enables auto-merge without asking when the repo allows it and the PR is blocked" {
  AUTO=true run zm 'gpm </dev/null; cat "$HOME/gh-calls"'
  [ "$status" -eq 0 ]
  assert_output --partial "Enabling auto-merge for #7 (merge state BLOCKED)"
  assert_output --partial "gh pr merge 7 --squash --auto"
  refute_output --partial "[y/N]"
  AUTO=true STATE=BEHIND run zm 'gpm -R o/r 7 </dev/null; cat "$HOME/gh-calls"'
  assert_output --partial "gh pr view 7 -R o/r --json url,mergeStateStatus"
  assert_output --partial "gh pr merge 7 --squash --auto -R o/r"
}

@test "gpm falls back to a confirmed merge when auto-merge is off, the PR is mergeable, or --no-auto/--admin" {
  for case in false:BLOCKED true:CLEAN true:DIRTY; do
    AUTO=${case%:*} STATE=${case#*:} run zm 'gpm </dev/null'
    [ "$status" -eq 1 ]
    assert_output --partial "Squash-merge #7?"
    run grep -c 'pr merge' "$HOME/gh-calls"
    [ "$output" = 0 ]
  done
  AUTO=true run zm 'gpm -y --no-auto; cat "$HOME/gh-calls"'
  assert_output --partial "gh pr merge 7 --squash"
  refute_output --partial -- "--auto"
  refute_output --partial "mergeStateStatus"
  AUTO=true run zm 'gpm -y --admin; cat "$HOME/gh-calls"'
  assert_output --partial "gh pr merge 7 --squash --admin"
  refute_output --partial -- "--auto"
}

@test "gpm --approve approves before merging or enabling auto-merge" {
  AUTO=true run zm 'gpm -R o/r 7 --approve; cat "$HOME/gh-calls"'
  [ "$status" -eq 0 ]
  assert_output --regexp 'gh pr review 7 --approve -R o/r.*gh pr merge 7 --squash --auto -R o/r'
  run zm 'gpm -y --approve --no-auto; cat "$HOME/gh-calls"'
  assert_output --regexp 'gh pr review 7 --approve.*gh pr merge 7 --squash'
  refute_output --partial "squash --approve"
  # a declined confirm approves nothing
  run zm 'gpm --approve --no-auto </dev/null; print rc=$?; cat "$HOME/gh-calls"'
  assert_output --partial "Approve and squash-merge #7?"
  assert_output --partial "rc=1"
  refute_output --partial "pr review"
  # a failed approval skips that PR's merge and stops an unattended run
  run zm 'gh() { print -r -- "gh $*" >>"$HOME/gh-calls"; [[ $* != "pr review 3 "* ]] }
    gpm -y --approve --no-auto 3 4; print rc=$?; cat "$HOME/gh-calls"'
  assert_output --partial "rc=1"
  refute_output --partial "pr merge"
  refute_output --partial "pr review 4"
}

@test "gpm --auto passes through without asking or probing" {
  run zm 'gpm --auto; cat "$HOME/gh-calls"'
  assert_output --partial "gh pr merge 7 --squash --auto"
  refute_output --partial "mergeStateStatus"
}

@test "bare giv and gic use the worktree-<N> branch's issue, else (or with -p) pick" {
  run zb 'giv; gic; cat "$HOME/gh-calls"'
  assert_output --partial "gh issue view 12"
  assert_output --partial "gh issue comment 12"
  BRANCH=main run zb 'giv'
  assert_output --partial "picker"
  run zb 'giv -p'
  assert_output --partial "picker"
}

@test "gib opens a given issue or this branch's in the browser" {
  run zb 'gib 7; gib; cat "$HOME/gh-calls"'
  assert_output --partial "gh issue view --web 7"
  assert_output --partial "gh issue view --web 12"
}

@test "gdb opens the deployments page, or one environment's" {
  run zsh -fc 'source "$0"
    (( $+functions[gdb] )) || { print no-gdb; exit }
    gh() { print https://github.com/o/r }
    open() { print -r -- "$1" }; xdg-open() { open "$@" }
    gdb; gdb "my env"' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [[ $output == no-gdb ]] && skip "the GNU debugger is installed"
  [ "$output" = $'https://github.com/o/r/deployments\nhttps://github.com/o/r/deployments/my%20env' ]
}

@test "gix always asks before closing (branch issue or a number), -y skips it" {
  run zb 'gix </dev/null'
  [ "$status" -eq 1 ]
  assert_output --partial "Close #12"
  run zb 'gix 4 </dev/null'
  [ "$status" -eq 1 ]
  assert_output --partial "Close #4?"
  run zb 'gix -y; gix -y 4; cat "$HOME/gh-calls"'
  assert_output --partial "gh issue close 12"
  assert_output --partial "gh issue close 4"
  refute_output --partial "[y/N]"
}

@test "gix passes the issue number to gh once, wherever it sits among the options" {
  run zb 'gix -y 4; gix -y --comment done 5; gix -y --reason completed "#6"; cat "$HOME/gh-calls"'
  assert_output --partial "gh issue close 4"
  assert_output --partial "gh issue close 5 --comment done"
  assert_output --partial "gh issue close 6 --reason completed"
  refute_output --partial "close 4 4"
  refute_output --partial "close 5 5"
}

@test "gix takes a plain argument as the closing comment" {
  run zb 'gix -y 4 "some comment"; gix -y "branch note"; gix -y -r completed "#6" "see #5"; cat "$HOME/gh-calls"'
  assert_output --partial "gh issue close 4 --comment some comment"
  assert_output --partial "gh issue close 12 --comment branch note"
  assert_output --partial "gh issue close 6 -r completed --comment see #5"
}

@test "gix rejects an unquoted comment without closing anything" {
  run zb 'gix -y 4 some comment'
  [ "$status" -eq 1 ]
  assert_output --partial "quote it"
  run cat "$HOME/gh-calls"
  refute_output --partial "issue close"
}

@test "gix confirms the issue it will close when an option precedes the number" {
  run zb 'gix --reason completed 9 </dev/null'
  [ "$status" -eq 1 ]
  assert_output --partial "Close #9?"
}

@test "bare gix multi-selects issues, confirms them together, and closes each" {
  BRANCH=main run zb 'gh() { print -r -- "gh $*" >>"$HOME/gh-calls" }
    fzf() { print -r -- "fzf $*" >&2; print "3\tx"; print "5\ty" }
    gix -y --reason completed; cat "$HOME/gh-calls"'
  assert_output --partial "fzf --multi "
  assert_output --regexp 'gh issue close 3 --reason completed.*gh issue close 5 --reason completed'
  BRANCH=main run zb 'gh() { print -r -- "gh $*" >>"$HOME/gh-calls" }
    fzf() { print "3\tx"; print "5\ty" }
    gix </dev/null'
  [ "$status" -eq 1 ]
  assert_output --partial "Close #3, #5?"
}

# zi <code>: gis with gh issue list/view answering canned issues, you are "me",
# and a local worktree-5-x branch.
zi() {
  : >"$HOME/gh-calls"
  zsh -fc '
    source "$0"
    _gh_me() { print me }
    _page() { cat }
    git() { [[ $1 == for-each-ref ]] && print -l main worktree-5-x worktree-x }
    gh() {
      print -r -- "gh $*" >>"$HOME/gh-calls"
      local now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
      local a="{\"number\":3,\"title\":\"old\",\"author\":{\"login\":\"me\"},\"assignees\":[],\"labels\":[],\"comments\":[],\"updatedAt\":\"$now\"}"
      local b="{\"number\":5,\"title\":\"mine\",\"author\":{\"login\":\"x\"},\"assignees\":[{\"login\":\"me\"}],\"labels\":[{\"name\":\"bug\"}],\"comments\":[{}],\"updatedAt\":\"$now\"}"
      local d="{\"number\":9,\"title\":\"theirs\",\"author\":{\"login\":\"x\"},\"assignees\":[{\"login\":\"y\"}],\"labels\":[],\"comments\":[],\"updatedAt\":\"$now\"}"
      case "$1 $2" in
        "issue list") print -r -- "[$a,$d,$b]" ;;
        "issue view") print -r -- "$b" ;;
      esac
    }
    '"$1" "$BATS_TEST_DIRNAME/../.zsh_aliases"
}

@test "gis -l lists issues assigned to you first, then yours, with labels and worktrees" {
  run zi 'gis -l --label bug | sed "s/\x1b\[[0-9;]*m//g"'
  [ "$status" -eq 0 ]
  assert_output --regexp '^#5 mine.*x \| assigned to you \| bug \| worktree.*1 comments.*#3 old.*you \| unassigned.*#9 theirs.*assigned y'
  assert_regex "$(cat "$HOME/gh-calls")" 'gh issue list --limit 100 --label bug --json'
}

@test "gis N prints that issue's block; on a terminal the picker leads to the action menu" {
  run zi 'gis "#5" | sed "s/\x1b\[[0-9;]*m//g"'
  assert_output --regexp '^#5 mine.*assigned to you'
  run zi 'commands[fzf]=/usr/bin/true
    functions[gis]=${functions[gis]//"[[ ! -t 1 ]]"/false}
    fzf() { if [[ $* == *issue\>* ]]; then grep "^9	"; else print "assign me"; fi }
    gis'
  [ "$status" -eq 0 ]
  assert_regex "$(cat "$HOME/gh-calls")" 'gh issue edit 9 --add-assignee @me'
}

@test "gix and gic fall back to the picker off a worktree branch" {
  BRANCH=main run zb 'gix -y'
  assert_output --partial "picker"
  BRANCH=main run zb 'gic'
  assert_output --partial "picker"
}

@test "every git/gh shortcut has a #: line for ghelp" {
  run zsh -fc 'source "$0"
    setopt extendedglob
    documented=(${${(M)${(f)"$(<$0)"}:#\#: *}//(#b)\#: ([^ ]##)*/$match[1]})
    for a in ${(k)aliases}; do
      [[ $a == g* && $aliases[$a] == (git|gh|_gh)* ]] && (( ! ${documented[(Ie)$a]} )) && print -r -- "undocumented alias $a"
    done
    for f in ${(k)functions}; do
      [[ $f == g[a-z]## ]] && (( ! ${documented[(Ie)$f]} )) && print -r -- "undocumented function $f"
    done
    true' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "ghelp lists usage and description, and filters by word" {
  run zsh -fc 'source "$0"; ghelp' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 0 ]
  assert_output --regexp 'gpv \[pr\].*view a PR'
  [ "${#lines[@]}" -gt 50 ]
  run zsh -fc 'source "$0"; ghelp MERGE' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  assert_output --partial "gpm [pr...]"
  refute_output --partial "gpv [pr]"
}

# gid <code>: run code in an empty scratch project dir with the package managers stubbed to echo their args
gid() {
  local d=$BATS_TEST_TMPDIR/proj
  rm -rf "$d"
  mkdir -p "$d"
  cd "$d" || return
  zsh -fc '
    for pm in pnpm yarn npm bun aube; do eval "$pm() { print -r -- \"$pm \$*\"; return \${FAIL:-0}; }"; done
    source "$0"
    '"$1" "$BATS_TEST_DIRNAME/../.zsh_aliases"
}

@test "_install_js_deps picks the installer from the lockfile, else packageManager, else bun" {
  run gid 'echo {} >package.json; : >pnpm-lock.yaml; _install_js_deps'
  assert_output --partial "pnpm install --frozen-lockfile"
  run gid 'echo {} >package.json; : >yarn.lock; _install_js_deps'
  assert_output --partial "yarn install --frozen-lockfile"
  run gid 'echo {} >package.json; : >npm-shrinkwrap.json; _install_js_deps'
  assert_output --partial "npm ci"
  run gid 'echo {} >package.json; : >bun.lock; _install_js_deps'
  assert_output --partial "bun install --frozen-lockfile"
  run gid 'echo "{\"packageManager\":\"pnpm@9.1.0\"}" >package.json; _install_js_deps'
  assert_output --partial "pnpm install"
  run gid 'echo {} >package.json; _install_js_deps'
  assert_output --partial "bun install"
  run gid 'echo "{\"packageManager\":\"aube@1.0.0\"}" >package.json; : >pnpm-lock.yaml; _install_js_deps'
  assert_output --partial "aube install --frozen-lockfile"
  run gid 'echo {} >package.json; : >aube-lock.yaml; _install_js_deps'
  assert_output --partial "aube install --frozen-lockfile"
}

@test "_install_js_deps runs the installer behind its prefix" {
  run gid 'mx() { print -r -- "mx $*" }; echo {} >package.json; : >bun.lock; _install_js_deps mx exec --'
  assert_output --partial "mx exec -- bun install --frozen-lockfile"
}

# deps <code>: like gid, in a real git repo at ~/<dir>, with mise stubbed too. The
# stub PATH has a mise so $+commands[mise] is set; installs make node_modules
deps() {
  local d=$HOME/$1 bin=$BATS_TEST_TMPDIR/depbin
  mkdir -p "$d" "$bin"
  printf '#!/bin/sh\nexit 1\n' >"$bin/mise" && chmod +x "$bin/mise"
  [ -d "$d/.git" ] || git init -q -b main "$d"
  cd "$d" || return
  PATH=$bin:$PATH zsh -fc '
    source "$0"
    mise() { print -r -- "mise $*"; [[ $1 != exec ]] || { shift 2; "$@" } }
    for pm in pnpm yarn npm bun aube; do eval "$pm() { print -r -- \"$pm \$*\"; [[ -n \$NO_NM ]] || mkdir -p node_modules; return \${FAIL:-0}; }"; done
    '"$2" "$BATS_TEST_DIRNAME/../.zsh_aliases" 2>&1
}

@test "_deps_sync installs once, then only when a lockfile or mise.toml changes" {
  mkdir -p "$HOME/projects/personal/app/sub"
  echo '{}' >"$HOME/projects/personal/app/package.json"
  : >"$HOME/projects/personal/app/bun.lock"
  : >"$HOME/projects/personal/app/mise.toml"
  run deps projects/personal/app 'cd sub; _deps_sync'
  [ "$status" -eq 0 ]
  assert_output --partial "mise install"
  assert_output --partial "mise exec -- bun install --frozen-lockfile"
  [ -d "$HOME/projects/personal/app/node_modules" ]
  run deps projects/personal/app '_deps_sync'
  [ -z "$output" ]
  echo x >"$HOME/projects/personal/app/bun.lock"
  run deps projects/personal/app '_deps_sync'
  assert_output --partial "bun install --frozen-lockfile"
  rm -r "$HOME/projects/personal/app/node_modules"
  run deps projects/personal/app '_deps_sync'
  assert_output --partial "bun install --frozen-lockfile"
}

@test "_deps_sync keeps to the first-party trees, and skips repos with nothing to install" {
  mkdir -p "$HOME/projects/untrusted/app" "$HOME/projects/personal/empty"
  echo '{}' >"$HOME/projects/untrusted/app/package.json"
  run deps projects/untrusted/app '_deps_sync'
  [ "$status" -eq 0 ] && [ -z "$output" ]
  run deps projects/personal/empty '_deps_sync'
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "_deps_sync warns on a failed install and tries again next time" {
  mkdir -p "$HOME/projects/personal/app"
  echo '{}' >"$HOME/projects/personal/app/package.json"
  FAIL=1 run deps projects/personal/app '_deps_sync'
  [ "$status" -eq 0 ]
  assert_output --partial "install failed"
  run deps projects/personal/app '_deps_sync'
  assert_output --partial "bun install"
  refute_output --partial "failed"
}

@test "_deps_sync does not repeat an install that makes no node_modules" {
  mkdir -p "$HOME/projects/personal/app"
  echo '{}' >"$HOME/projects/personal/app/package.json"
  NO_NM=1 run deps projects/personal/app '_deps_sync'
  assert_output --partial "bun install"
  run deps projects/personal/app '_deps_sync'
  [ -z "$output" ]
}

@test "gfm and gfp sync packages after the merge, not after a failed one" {
  run zsh -fc 'source "$0"; git() { print -r -- "git $*"; [[ $1 != $BAD ]] }; _deps_sync() { print synced }
    gfm --no-edit; gfp; BAD=merge; gfm; BAD=pull; gfp; true' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$output" = "$(printf '%s\n' "git fetch --all" "git merge origin/main --no-edit" synced \
    "git fetch --all" "git pull" synced \
    "git fetch --all" "git merge origin/main" "git fetch --all" "git pull")" ]
}

@test "gpo syncs packages for your own PR only" {
  GIT_TOP=$HOME/projects/untrusted/app GH_AUTHOR=me run z '_deps_sync() { print synced }; gpo 5'
  assert_output --partial "synced"
  GIT_TOP=$HOME/projects/untrusted/app GH_AUTHOR=stranger run z '_deps_sync() { print synced }; gpo 5'
  [ "$status" -eq 0 ]
  refute_output --partial "synced"
}

# vfr <code>: run code in a scratch repo with bun, bunx and fnox stubbed to echo their args
vfr() {
  local d=$BATS_TEST_TMPDIR/vf
  mkdir -p "$d/sub" "$d/.git"
  cd "$d/sub" || return
  zsh -fc 'source "$0"
    for f in bun bunx fnox; do eval "$f() { print -r -- \"$f \$*\" }"; done
    '"$1" "$BATS_TEST_DIRNAME/../.zsh_aliases"
}

@test "vf runs the project's voidflow, else @next, and proxies the token verbs" {
  run vfr 'vf check'
  [ "$output" = "bunx --package @taraxvoid/voidflow@next voidflow check" ]
  printf '[[proxy.rules]]\nsecret = "X"\n' >"$BATS_TEST_TMPDIR/vf/fnox.toml"
  run vfr 'vf plan tokens'
  [ "$status" -eq 1 ]
  assert_output --partial "not installed here"
  mkdir -p "$BATS_TEST_TMPDIR/vf/node_modules/.bin"
  : >"$BATS_TEST_TMPDIR/vf/node_modules/.bin/voidflow"
  run vfr 'vf plan tokens; vf check tokens --recorded; vf check'
  [ "$output" = "$(printf '%s\n' "fnox proxy run -- bun run voidflow plan tokens" \
    "bun run voidflow check tokens --recorded" "bun run voidflow check")" ]
  : >"$BATS_TEST_TMPDIR/vf/fnox.toml"
  run vfr 'vf plan tokens'
  [ "$output" = "bun run voidflow plan tokens" ]
}

@test "rgh and fdh find hidden files but not .git or lockfiles" {
  command -v rg >/dev/null && command -v fd >/dev/null || skip "rg or fd not installed"
  local d=$BATS_TEST_TMPDIR/hid
  mkdir -p "$d/.github" "$d/.git" "$d/.wrangler"
  for f in .github/ci.yml .git/x.yml .wrangler/y.yml bun.lock; do echo needle >"$d/$f"; done
  cd "$d"
  run zsh -fc 'source "$0"; eval "rgh -l needle ."; print fd; eval "fdh -t f . | sort"' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$output" = $'./.github/ci.yml\nfd\n.github/ci.yml\nbun.lock' ]
}

@test "_gh_pr_threads_jq lists only unresolved threads with every comment's full text" {
  run jq -r "$(zsh -fc 'source "$0"; print -r -- $_gh_pr_threads_jq' "$BATS_TEST_DIRNAME/../.zsh_aliases")" <<'JSON'
{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":[
 {"isResolved":false,"isOutdated":false,"path":"a.sh","line":4,"originalLine":4,"comments":{"nodes":[{"body":"\n  Use quotes\nmore","author":{"login":"codacy-production"}},{"body":"ok\r\n","author":{"login":"me"}}]}},
 {"isResolved":true,"isOutdated":false,"path":"b.sh","line":9,"originalLine":9,"comments":{"nodes":[{"body":"done","author":{"login":"x"}}]}},
 {"isResolved":false,"isOutdated":true,"path":"c.sh","line":null,"originalLine":2,"comments":{"nodes":[{"body":"old","author":null}]}}
]}}}}}
JSON
  [ "$status" -eq 0 ]
  expected=$'a.sh:4\n  @codacy-production\n      Use quotes\n    more\n  @me\n    ok\n\nc.sh:2  (outdated)\n  @ghost\n    old'
  [ "$output" = "$expected" ]
}

@test "_gh_pr_threads fails when gh api fails, instead of printing nothing" {
  run zsh -fc 'gh() { case "$1 $2" in "repo view") print o/r ;; *) return 1 ;; esac }; source "$0"; _gh_pr_threads 5' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -ne 0 ]
  run zsh -fc 'gh() { case "$1 $2" in "repo view") print o/r ;; *) return 1 ;; esac }; source "$0"; gpt 5' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -ne 0 ]
  refute_output --partial "no open review threads"
}

@test "gpt reports the count, or that none are open" {
  run z '_gh_pr_threads() { print -r -- "a.sh:4\n  @c\n    msg" }; gpt 5'
  assert_output --partial "#5: 1 open review thread(s)"
  assert_output --partial "a.sh:4"
  run z '_gh_pr_threads() { :; }; gpt "#5"'
  assert_output --partial "#5: no open review threads"
}

@test "gpm merges every PR given, expands A-B ranges, and stops at a failure when unattended" {
  AUTO=true run zm 'gpm 3 "#5" 8-10; cat "$HOME/gh-calls"'
  [ "$status" -eq 0 ]
  for n in 3 5 8 9 10; do [[ "$output" == *"gh pr merge $n --squash --auto"* ]]; done
  refute_output --partial "pr merge 7 "
  # declined confirmations skip that PR and make gpm exit 1
  run zm 'gpm 3 4 </dev/null; print rc=$?; cat "$HOME/gh-calls"'
  assert_output --regexp 'Squash-merge #3\?.*Squash-merge #4\?.*rc=1'
  refute_output --partial "pr merge"
  run zm 'gpm -y --no-auto -R o/r 3 4; cat "$HOME/gh-calls"'
  assert_output --regexp 'gh pr merge 3 --squash -R o/r.*gh pr merge 4 --squash -R o/r'
  # unattended (-y/--confirm), a failed merge stops the rest and gpm exits 1
  for flag in -y --confirm; do
    run zm 'gh() { print -r -- "gh $*" >>"$HOME/gh-calls"; [[ $* != "pr merge 3 "* ]] }
      gpm '$flag' --no-auto 3 4; print rc=$?; cat "$HOME/gh-calls"'
    assert_output --regexp 'rc=1.*gh pr merge 3 --squash'
    refute_output --partial "pr merge 4"
  done
}

@test "gpm updates a later BEHIND PR after an earlier one merged now; --no-update skips it" {
  run zm 'gh() { print -r -- "gh $*" >>"$HOME/gh-calls"
      [[ $* == *mergeStateStatus\ -q* ]] && print BEHIND; return 0 }
    gpm -y --no-auto 3 4; cat "$HOME/gh-calls"'
  [ "$status" -eq 0 ]
  assert_output --regexp 'gh pr merge 3 --squash.*gh pr update-branch 4.*gh pr merge 4 --squash'
  refute_output --partial "update-branch 3"
  run zm 'gh() { print -r -- "gh $*" >>"$HOME/gh-calls"
      [[ $* == *mergeStateStatus\ -q* ]] && print BEHIND; return 0 }
    gpm -y --no-auto --no-update 3 4; cat "$HOME/gh-calls"'
  refute_output --partial "update-branch"
  # an update that fails (conflicts) stops an unattended run before the merge
  run zm 'gh() { print -r -- "gh $*" >>"$HOME/gh-calls"
      [[ $* == *mergeStateStatus\ -q* ]] && print BEHIND
      [[ $* != "pr update-branch"* ]] }
    gpm -y --no-auto 3 4 5; print rc=$?; cat "$HOME/gh-calls"'
  assert_output --regexp 'rc=1.*update-branch 4'
  refute_output --partial "pr merge 4"
  refute_output --partial "pr merge 5"
}

# zc <code>: run code with gh (calls to $HOME/gh-calls) and claude (prints its
# args) stubbed; you are "me", the branch is $BRANCH, this branch's PR is $PR.
zc() {
  : >"$HOME/gh-calls"
  zsh -fc '
    source "$0"
    _gh_me() { print me }
    gh() {
      print -r -- "gh $*" >>"$HOME/gh-calls"
      case "$1 $2" in
        "repo clone") mkdir -p "$4/.git" ;;
        # moved/* stands in for a repo GitHub redirects to another owner
        "repo view") [[ $3 == moved/* ]] && print -r -- "someone/${3#*/}" || print -r -- $3 ;;
        "pr view") [[ -n ${PR:-} ]] && print -r -- $PR || return 1 ;;
      esac
    }
    git() { case $1 in branch) print -r -- "${BRANCH-main}" ;; esac }
    claude() { print -r -- "claude $*" }
    gwc() { print -r -- "gwc $*"; BRANCH=worktree-${1:-99}-x }
    gpo() { print -r -- "gpo $*"; PR=${1:-77} }
    '"$1" "$BATS_TEST_DIRNAME/../.zsh_aliases"
}

@test "gcl clones into the owner's tier and cds there" {
  run zc 'gcl dotfiles && print -r -- $PWD; gcl https://github.com/ravenflight/flock.git; gcl someone/thing; cat "$HOME/gh-calls"'
  [ "$status" -eq 0 ]
  assert_output --partial "$HOME/projects/personal/dotfiles"
  assert_output --partial "gh repo clone me/dotfiles $HOME/projects/personal/dotfiles"
  assert_output --partial "gh repo clone ravenflight/flock $HOME/projects/ravenflight/flock"
  assert_output --partial "gh repo clone someone/thing $HOME/projects/untrusted/thing"
}

@test "gcl takes the tier from the repo's current owner after a transfer" {
  run zc '_gcl_tiers[moved]=ravenflight; gcl moved/app; cat "$HOME/gh-calls"'
  assert_output --partial "gh repo clone someone/app $HOME/projects/untrusted/app"
  refute_output --partial "projects/ravenflight"
}

@test "gcl cds to an existing clone without cloning again, and refuses a non-repo dir" {
  mkdir -p "$HOME/projects/personal/app/.git" "$HOME/projects/untrusted/junk"
  run zc 'gcl me/app && print -r -- $PWD; cat "$HOME/gh-calls"'
  assert_output --partial "already cloned"
  assert_output --partial "$HOME/projects/personal/app"
  refute_output --partial "repo clone"
  run zc 'gcl x/junk'
  [ "$status" -eq 1 ]
  assert_output --partial "not a git checkout"
}

@test "cw runs Opus on the issue, in this worktree or a new gwc one; -s picks Sonnet" {
  BRANCH=worktree-12-thing run zc 'cw'
  [ "$output" = "claude --model opus Work on issue #12." ]
  run zc 'cw 42 -s keep it small'
  assert_output --partial "gwc 42"
  assert_output --partial "claude --model sonnet Work on issue #42. keep it small"
  run zc 'cw "#7" -m haiku'
  assert_output --partial "claude --model haiku Work on issue #7."
}

@test "cfix checks out the PR and asks Opus to follow it up; bare uses this branch's PR" {
  run zc 'cfix https://github.com/o/r/pull/31 also bump deps'
  assert_output --partial "gpo 31"
  assert_output --regexp 'claude --model opus Follow up on PR #31: .* also bump deps$'
  PR=5 run zc 'cfix'
  refute_output --partial "gpo"
  assert_output --partial "Follow up on PR #5:"
}

@test "c passes everything to claude, adding --model only when asked" {
  run zc 'c'
  [ "$output" = "claude " ]
  run zc 'c -c'
  [ "$output" = "claude -c" ]
  run zc 'c -s -r auth'
  [ "$output" = "claude --model sonnet -r auth" ]
  run zc 'c -m haiku "fix the build"'
  [ "$output" = "claude --model haiku fix the build" ]
  run zc 'c -o -- -s'
  [ "$output" = "claude --model opus -s" ]
  run zc 'c -p "q" -s'
  [ "$output" = "claude --model sonnet -p q" ]
}

@test "cq prints a one-shot answer; flags inside the question stay put" {
  run zc 'cq what does ls -s do'
  [ "$output" = "claude -p what does ls -s do" ]
  run zc 'cq -s why'
  [ "$output" = "claude --model sonnet -p why" ]
  run zc 'cq'
  [ "$status" -eq 2 ]
  assert_output --partial "usage: cq"
  run zc 'cq --effort high review'
  [ "$status" -eq 2 ]
  assert_output --partial "only -s, -o and -m"
  run zc 'cq -- -x means what'
  [ "$output" = "claude -p -x means what" ]
}

@test "crv runs /code-review on the PR, or bare on this branch" {
  run zc 'crv 9 focus on auth'
  [ "$output" = "claude --model opus /code-review high 9 focus on auth" ]
  run zc 'crv'
  [ "$output" = "claude --model opus /code-review high" ]
}

@test "gpma and the popup automerge drop --delete-branch when the repo has a merge queue" {
  run zm 'gh() { print -r -- "gh $*" >>"$HOME/gh-calls"; [[ $2 == merge && $* == *--delete-branch* ]] && { print -u2 "X Cannot use -d or --delete-branch when merge queue enabled"; return 1 }; [[ $2 == view ]] && print 7; return 0 }; gpma </dev/null; gpma 9 -R o/r </dev/null; cat "$HOME/gh-calls"'
  [ "$status" -eq 0 ]
  assert_output --partial "gh pr merge 7 --squash --auto --delete-branch"
  assert_output --partial "gh pr merge 7 --squash --auto"$'\n'
  assert_output --partial "gh pr merge 9 --squash --auto -R o/r"
}

@test "gpm adds to the merge queue in any merge state when the base branch has one" {
  QUEUE=true STATE=CLEAN run zm 'gpm 7 </dev/null; cat "$HOME/gh-calls"'
  [ "$status" -eq 0 ]
  assert_output --partial "Adding #7 to the merge queue (merge state CLEAN)"
  assert_output --partial "gh pr merge 7 --squash --auto"
}

@test "gpqs reports queue position, auto-merge waiting, or neither" {
  local g='gh() { case "$1 $2" in "pr view") print "https://github.com/o/r/pull/7" ;; "api graphql") print -r -- "$OUT" ;; esac }; '
  OUT=$'queued\t2\tAWAITING_CHECKS\t300' run zm "$g"'gpqs 7'
  assert_output --partial "#7 is in the merge queue: position 2, AWAITING_CHECKS, about 5 min to merge"
  OUT=auto run zm "$g"'gpqs 7'
  assert_output --partial "#7 has auto-merge on and is not in the queue yet"
  OUT=none run zm "$g"'gpqs 7'
  assert_output --partial "#7 is not queued and has no auto-merge"
}

@test "gpdq disables auto-merge and warns when the PR is still queued" {
  local g='gh() { print -r -- "gh $*" >>"$HOME/gh-calls"; case "$1 $2" in "pr view") print "https://github.com/o/r/pull/7" ;; "api graphql") print -r -- "$OUT" ;; esac }; '
  OUT=none run zm "$g"'gpdq 7 -R o/r; cat "$HOME/gh-calls"'
  [ "$status" -eq 0 ]
  assert_output --partial "gh pr merge 7 --disable-auto -R o/r"
  OUT=$'queued\t1\tMERGEABLE\t' run zm "$g"'gpdq 7'
  [ "$status" -eq 1 ]
  assert_output --partial "still in the merge queue"
}

# gcm with real git: cd to the main checkout and put the default branch on it
@test "gcm checks out main in the main checkout, stashing a dirty tree when it must" {
  local r=$BATS_TEST_TMPDIR/repo
  git init -q -b main "$r"
  git -C "$r" -c user.email=a@b -c user.name=a commit -q --allow-empty -m i
  git -C "$r" checkout -q -b feat
  echo x >"$r/f"
  git -C "$r" add f
  git -C "$r" -c user.email=a@b -c user.name=a commit -q -m f
  echo dirty >>"$r/f"
  echo u >"$r/untracked"
  run zsh -fc 'source "$0"; cd "$1" && gcm && git branch --show-current && git stash list' "$BATS_TEST_DIRNAME/../.zsh_aliases" "$r"
  [ "$status" -eq 0 ]
  assert_output --partial "checked out main"
  assert_output --partial "gcm: auto-stash from feat"
  [ -z "$(git -C "$r" status --porcelain)" ]
}

@test "gpb opens a PR in the browser, never the create page" {
  run z 'gh() { print -r -- "gh $*" }; gpb 7; gpb'
  [ "$status" -eq 0 ]
  [ "$output" = $'gh pr view --web 7\ngh pr view --web' ]
}
# gr <code>: run code in zsh with the aliases loaded, gh stubbed to log its args
# and answer run list with $RUN_ID, PR views with branch pr-branch
gr() {
  zsh -fc '
    gh() {
      print -r -- "gh $*" >>"$HOME/gh-calls"
      case "$1 $2" in
        "pr view") print pr-branch ;;
        "run list") print -r -- "${RUN_ID:-}" ;;
      esac
    }
    git() { print this-branch }
    source "$0"
    '"$1" "$BATS_TEST_DIRNAME/../.zsh_aliases"
}

@test "grb off a terminal opens this branch's latest run in the browser" {
  RUN_ID=77 run gr 'grb </dev/null | cat'
  [ "$status" -eq 0 ]
  grep -q -- 'run list --branch this-branch --limit 1' "$HOME/gh-calls"
  grep -qx -- 'gh run view 77 --web' "$HOME/gh-calls"
}

@test "grb passes list args through" {
  RUN_ID=5 run gr 'grb --workflow ci.yml | cat'
  [ "$status" -eq 0 ]
  grep -q -- 'run list --branch this-branch --workflow ci.yml' "$HOME/gh-calls"
  grep -qx -- 'gh run view 5 --web' "$HOME/gh-calls"
}

@test "grb says so when the branch has no runs" {
  run gr 'grb >/dev/null'
  [ "$status" -eq 1 ]
  assert_output --partial "no runs found for branch this-branch"
  refute grep -q -- '--web' "$HOME/gh-calls"
}

@test "gd shows staged and unstaged changes, and passes args through" {
  r="$BATS_TEST_TMPDIR/gdrepo"
  git init -q "$r" && cd "$r"
  git -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
  echo a >f && git add f && git -c user.name=t -c user.email=t@t commit -q -m f
  echo staged >>f && git add f && echo unstaged >>f
  run zsh -fc 'source "$0"; gd' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  assert_output --partial "+staged"
  assert_output --partial "+unstaged"
  run zsh -fc 'source "$0"; gd --staged' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  assert_output --partial "+staged"
  refute_output --partial "+unstaged"
}
@test "gwr's picker lists the other worktrees newest commit first" {
  r=$BATS_TEST_TMPDIR/repo
  git init -q -b main "$r"
  GIT_COMMITTER_DATE="2026-01-01T00:00:00Z" git -C "$r" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
  git -C "$r" worktree add -q -b old "$BATS_TEST_TMPDIR/old"
  git -C "$r" worktree add -q -b new "$BATS_TEST_TMPDIR/new"
  GIT_COMMITTER_DATE="2026-06-01T00:00:00Z" git -C "$BATS_TEST_TMPDIR/new" -c user.name=t -c user.email=t@t commit -q --allow-empty -m two
  cd "$r"
  run zsh -fc 'fzf() { cat }; git() { if [[ $1 == worktree && $2 == remove ]]; then :; else command git "$@"; fi }; source "$0"; gwr' "$BATS_TEST_DIRNAME/../.zsh_aliases"
  [ "$status" -eq 0 ]
  assert_line --index 0 --partial "new"
  assert_line --index 1 --partial "old"
}
