#!/usr/bin/env bash
# gh, as the GitHub App that agents act as. Inside Claude Code, `gh` (a function in
# .zshenv) and git's credential helper (.gitconfig) run this in place of gh. For a
# repo whose owner has an app set up it gets a one-hour installation token and runs
# the real gh with it, so the PR, comment or push is by <app>[bot]. For any other
# owner, and outside Claude Code, it runs gh with Tara's login, as before.
#
#   agent-gh.sh --setup <owner> <client-id> <key.pem>   store an app (see README)
#   agent-gh.sh --check <owner>                         mint a token, print its access
#   agent-gh.sh <gh args>
#
# One private app per owner, since a private app can only be installed on the account
# that owns it. Each has a dir ~/.config/agent-gh/<owner>/ (lowercase) holding
# client-id, installation-id, bot, key.pem and token.json, none of which the sandbox
# may read. When an app is set up but no token can be had, this fails: it never falls
# back to Tara's login.
# Escape hatch: CLAUDE_GH_AS_TARA=1.
# Overrides, for tests: AGENT_GH_DIR, AGENT_GH_API.
set -uo pipefail
root=${AGENT_GH_DIR:-$HOME/.config/agent-gh}
api=${AGENT_GH_API:-https://api.github.com}

die() { echo "agent-gh: $1" >&2; exit 1; }
b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }

# owner_ok <owner>: a GitHub login, so it can't be a path
owner_ok() { [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9-]*$ ]]; }
app_dir() { printf '%s/%s' "$root" "$(tr '[:upper:]' '[:lower:]' <<<"$1")"; }

# jwt <client-id> <key.pem>: the app's own token, good for 9 minutes
# https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/generating-a-json-web-token-jwt-for-a-github-app
jwt() {
  local now body sig
  now=$(date +%s)
  body=$(printf '{"alg":"RS256","typ":"JWT"}' | b64url).$(jq -cnj --arg iss "$1" --argjson now "$now" \
    '{iat: ($now - 60), exp: ($now + 540), iss: $iss}' | b64url)
  sig=$(printf '%s' "$body" | openssl dgst -sha256 -sign "$2" 2>/dev/null | b64url)
  [ -n "$sig" ] || return 1
  printf '%s.%s' "$body" "$sig"
}

# call <jwt> <method> <path>: the response body. curl gets the JWT on stdin, so it
# never shows up in the process list.
call() {
  printf 'header = "Authorization: Bearer %s"\n' "$1" |
    curl -sS --fail-with-body --max-time 20 -K - -X "$2" -H "Accept: application/vnd.github+json" \
      -H "X-GitHub-Api-Version: 2022-11-28" "$api$3"
}

# token <app dir>: an installation token with at least 5 minutes left. The cached one
# names its app and installation, so one from before a new --setup is never used.
token() {
  local dir=$1 id inst j out tmp
  id=$(cat "$dir/client-id" 2>/dev/null) inst=$(cat "$dir/installation-id" 2>/dev/null)
  out=$(jq -r --arg a "$id/$inst" 'select(.app == $a and (.expires_at | fromdateiso8601) > now + 300) | .token' \
    "$dir/token.json" 2>/dev/null)
  if [ -n "$out" ]; then printf '%s' "$out"; return 0; fi
  [ -r "$dir/key.pem" ] || die "can't read $dir/key.pem. In Claude, gh has to be the whole Bash call to run outside the sandbox."
  j=$(jwt "$id" "$dir/key.pem") || die "$dir/key.pem is not a private key openssl can sign with"
  out=$(call "$j" POST "/app/installations/$inst/access_tokens") ||
    die "GitHub gave no token for the app in $dir: $(jq -r '.message // empty' <<<"$out" 2>/dev/null)"
  jq -e '.token and .expires_at' <<<"$out" >/dev/null 2>&1 || die "unexpected answer from GitHub for the app in $dir"
  # a new file moved into place, since calls run in parallel
  tmp=$(umask 077 && mktemp "$dir/token.XXXXXX") &&
    jq -c --arg a "$id/$inst" '. + {app: $a}' <<<"$out" >"$tmp" && mv -f "$tmp" "$dir/token.json"
  jq -r .token <<<"$out"
}

# check <app dir>: what a fresh token can reach, as GitHub tells it
check() {
  local dir=$1 t repos
  rm -f "$dir/token.json"
  t=$(token "$dir") || exit 1
  repos=$(call "$t" GET "/installation/repositories?per_page=100") || die "can't list the repos the app reaches"
  jq -r --argjson r "$repos" '"token good until \(.expires_at)",
    "permissions: \(.permissions // {} | to_entries | map("\(.key)=\(.value)") | join(" "))",
    "repos (\($r.total_count)\(if .repository_selection == "all" then ", all of the account" else "" end)):",
    ($r.repositories[] | "  \(.full_name)"),
    (if $r.total_count > ($r.repositories | length) then "  ..." else empty end)' "$dir/token.json" ||
    die "can't read the answer from GitHub"
}

# Everything is checked in a staging dir that then replaces the owner's dir, so a
# failed setup leaves what was there. `bot` is what gpo trusts PRs by.
setup() {
  local owner=$1 id=$2 pem=$3 j apps app inst new
  owner_ok "$owner" || die "$owner is not a GitHub login"
  j=$(jwt "$id" "$pem") || die "$pem is not a private key openssl can sign with"
  app=$(call "$j" GET /app) || die "GitHub refused the client ID and key: $(jq -r '.message // empty' <<<"$app" 2>/dev/null)"
  apps=$(call "$j" GET "/app/installations?per_page=100") || die "can't list the app's installations"
  inst=$(jq -r --arg o "$owner" 'first(.[] | select((.account.login | ascii_downcase) == ($o | ascii_downcase)) | .id) // empty' <<<"$apps")
  [ -n "$inst" ] || die "the app is not installed on $owner. Install it from $(jq -r .html_url <<<"$app")"
  umask 077
  { mkdir -p "$root" && chmod 700 "$root" && new=$(mktemp -d "$root/.new.XXXXXX"); } || die "can't write $root"
  # shellcheck disable=SC2064 # expand now: the dir is fixed
  trap "rm -rf '$new'" EXIT
  { printf '%s\n' "$id" >"$new/client-id" && printf '%s\n' "$inst" >"$new/installation-id" &&
    jq -r '"\(.slug)[bot]"' <<<"$app" >"$new/bot" && install -m 600 "$pem" "$new/key.pem"; } || die "can't write $new"
  echo "$owner: $(cat "$new/bot")"
  check "$new"
  local dir
  dir=$(app_dir "$owner")
  if [ -d "$dir" ]; then { mkdir "$new/old" && mv "$dir" "$new/old/"; } || die "can't replace $dir"; fi
  { mkdir "$dir" && mv "$new"/{client-id,installation-id,bot,key.pem,token.json} "$dir/"; } || die "can't write $dir"
  [ "$pem" -ef "$dir/key.pem" ] || echo "The key is now in $dir. Delete the downloaded copy: $pem"
}

case ${1:-} in
  --setup)
    [ $# -eq 4 ] || die "usage: agent-gh.sh --setup <owner> <client-id> <key.pem>"
    setup "$2" "$3" "$4"
    exit
    ;;
  --check)
    { [ $# -eq 2 ] && owner_ok "$2"; } || die "usage: agent-gh.sh --check <owner>"
    dir=$(app_dir "$2")
    [ -d "$dir" ] || die "no app is set up for $2"
    echo "$2: $(cat "$dir/bot")"
    check "$dir"
    exit
    ;;
esac

if [ -z "${CLAUDECODE:-}" ] || [ "${CLAUDE_GH_AS_TARA:-}" = 1 ] || [ ! -d "$root" ]; then exec gh "$@"; fi

repo_re='^(https://)?(github\.com/)?([A-Za-z0-9][A-Za-z0-9-]*)/[A-Za-z0-9._-]+$'
url_re='^https://github\.com/([A-Za-z0-9][A-Za-z0-9-]*)/'
api_re='^(https://api\.github\.com)?/?(repos|orgs|users)/([A-Za-z0-9][A-Za-z0-9-]*)(/|$)'

# named_owner <gh args>: the owner of the repo the call names, by --repo, by an api
# path, or by its first argument (a PR or issue URL; owner/repo for gh repo). Values of
# other flags are skipped, so a comment's text can't name one.
named_owner() {
  local cmd=$1 sub=${2:-} a v first='' repo=''
  # the subcommand is not an argument
  shift
  [ "$cmd" = api ] || [ $# -eq 0 ] || shift
  while [ $# -gt 0 ]; do
    a=$1 v=''
    shift
    case $a in
      -R | --repo) v=${1:-}; [ $# -eq 0 ] || shift ;;
      -R*) v=${a#-R} v=${v#=} ;;
      --repo=*) v=${a#--repo=} ;;
      --body | -b | --body-file | --title | -t | --subject | --notes | --notes-file | --description | --search | \
        --jq | -q | --json | --template | --field | -f | -F | --raw-field | --header | -H | --method | -X | \
        --input | --cache | --preview | --label | -l | --limit | -L | --state | --author | -A | --assignee | \
        --head | --base | -B | --branch | --milestone | -m | --reviewer | --workflow | -w)
        # booleans in some commands: only skip a value that is not a flag itself, or
        # is text for sure
        case $a:${1:-} in
          --body:* | -b:* | --title:* | -t:* | --subject:* | --notes:* | --description:* | --search:* | --jq:* | -q:*) ;;
          *:-*) continue ;;
        esac
        [ $# -eq 0 ] || shift
        ;;
      -*) ;;
      *) first=${first:-$a} ;;
    esac
    [ -z "$v" ] || repo=$v
  done
  if [ -n "$repo" ]; then
    [[ $repo =~ $repo_re ]] && echo "${BASH_REMATCH[3]}"
  elif [ "$cmd" = api ]; then
    [[ $first =~ $api_re ]] && echo "${BASH_REMATCH[3]}"
  elif [[ $first =~ $url_re ]]; then
    echo "${BASH_REMATCH[1]}"
  elif [ "$cmd" = repo ]; then
    if [[ $first =~ $repo_re ]]; then echo "${BASH_REMATCH[3]}"
    elif [ "$sub" = list ]; then echo "$first"; fi
  fi
}

# default_url: the remote gh takes for this checkout: the one `gh repo set-default`
# marked, else upstream, github or origin, in that order, else any
default_url() {
  local key val name
  while read -r key val; do
    name=${key#remote.} name=${name%.gh-resolved}
    if [ "$val" = base ]; then git config --get "remote.$name.url"; else echo "https://github.com/$val"; fi
    return
  done < <(git config --get-regexp '^remote\..*\.gh-resolved$' 2>/dev/null)
  for name in upstream github origin $(git remote 2>/dev/null); do
    val=$(git config --get "remote.$name.url" 2>/dev/null) || continue
    case $val in *github.com[:/]*) echo "$val"; return ;; esac
  done
}

# whose repo is it? What the call names (for git, the URL it asks credentials for),
# else GH_REPO, else the checkout's
owner='' creds=''
if [ "${1:-} ${2:-} ${3:-}" = "auth git-credential get" ]; then
  creds=$(cat)
  owner=$(sed -n 's|^path=/*\([^/]*\)/.*|\1|p' <<<"$creds")
elif [ "${1:-}" = auth ]; then
  # storing or erasing a credential, or Tara's own login: not the app's
  exec gh "$@"
elif [ $# -gt 0 ]; then
  owner=$(named_owner "$@")
fi
if [ -z "$owner" ] && [[ ${GH_REPO:-} =~ $repo_re ]]; then owner=${BASH_REMATCH[3]}; fi
if [ -z "$owner" ]; then
  remote_re='github\.com[:/]+([A-Za-z0-9][A-Za-z0-9-]*)/'
  if [[ $(default_url) =~ $remote_re ]]; then owner=${BASH_REMATCH[1]}; fi
fi

if [ -n "$owner" ] && owner_ok "$owner"; then
  dir=$(app_dir "$owner")
  if [ -d "$dir" ]; then
    # quit: git must not go on to another helper, or ask, with Tara's login
    GH_TOKEN=$(token "$dir") || { [ -z "$creds" ] || echo quit=true; exit 1; }
    export GH_TOKEN
  fi
fi
if [ -n "$creds" ]; then printf '%s\n\n' "$creds" | gh "$@"; else exec gh "$@"; fi
