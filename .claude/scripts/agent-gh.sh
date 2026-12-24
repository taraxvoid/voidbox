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

# token <app dir>: an installation token with at least 5 minutes left
token() {
  local dir=$1 j out tmp
  out=$(jq -r 'select((.expires_at | fromdateiso8601) > now + 300) | .token' "$dir/token.json" 2>/dev/null)
  if [ -n "$out" ]; then printf '%s' "$out"; return 0; fi
  [ -r "$dir/key.pem" ] || die "can't read $dir/key.pem. In Claude, gh has to be the whole Bash call to run outside the sandbox."
  j=$(jwt "$(cat "$dir/client-id")" "$dir/key.pem") || die "$dir/key.pem is not a private key openssl can sign with"
  out=$(call "$j" POST "/app/installations/$(cat "$dir/installation-id")/access_tokens") ||
    die "GitHub gave no token for the app in $dir: $(jq -r '.message // empty' <<<"$out" 2>/dev/null)"
  jq -e '.token and .expires_at' <<<"$out" >/dev/null 2>&1 || die "unexpected answer from GitHub for the app in $dir"
  # a new file moved into place, since calls run in parallel
  tmp=$(umask 077 && mktemp "$dir/token.XXXXXX") && printf '%s\n' "$out" >"$tmp" && mv -f "$tmp" "$dir/token.json"
  jq -r .token <<<"$out"
}

check() {
  local dir t
  dir=$(app_dir "$1")
  [ -d "$dir" ] || die "no app is set up for $1"
  rm -f "$dir/token.json"
  t=$(token "$dir") || exit 1
  jq -r --arg o "$1" --arg b "$(cat "$dir/bot")" '"\($o): \($b), token good until \(.expires_at)",
    "repos: \(.repository_selection // "unknown")",
    "permissions: \(.permissions // {} | to_entries | map("\(.key)=\(.value)") | join(" "))"' "$dir/token.json"
  [ -n "$t" ]
}

setup() {
  local owner=$1 id=$2 pem=$3 dir j apps app inst
  owner_ok "$owner" || die "$owner is not a GitHub login"
  j=$(jwt "$id" "$pem") || die "$pem is not a private key openssl can sign with"
  app=$(call "$j" GET /app) || die "GitHub refused the client ID and key: $(jq -r '.message // empty' <<<"$app" 2>/dev/null)"
  apps=$(call "$j" GET "/app/installations?per_page=100") || die "can't list the app's installations"
  inst=$(jq -r --arg o "$owner" 'first(.[] | select((.account.login | ascii_downcase) == ($o | ascii_downcase)) | .id) // empty' <<<"$apps")
  [ -n "$inst" ] || die "the app is not installed on $owner. Install it from $(jq -r .html_url <<<"$app")"
  dir=$(app_dir "$owner")
  (umask 077 && mkdir -p "$dir" && chmod 700 "$root" "$dir" &&
    printf '%s\n' "$id" >"$dir/client-id" && printf '%s\n' "$inst" >"$dir/installation-id" &&
    jq -r '"\(.slug)[bot]"' <<<"$app" >"$dir/bot" &&
    { [ "$pem" -ef "$dir/key.pem" ] || install -m 600 "$pem" "$dir/key.pem"; }) || die "can't write $dir"
  check "$owner"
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
    check "$2"
    exit
    ;;
esac

if [ -z "${CLAUDECODE:-}" ] || [ "${CLAUDE_GH_AS_TARA:-}" = 1 ] || [ ! -d "$root" ]; then exec gh "$@"; fi

# whose repo is it? What the call names (--repo, an api path, the URL git asks
# credentials for), else GH_REPO, else origin
owner='' creds=''
if [ "${1:-} ${2:-} ${3:-}" = "auth git-credential get" ]; then
  creds=$(cat)
  owner=$(sed -n 's|^path=/*\([^/]*\)/.*|\1|p' <<<"$creds")
elif [ "${1:-}" = auth ]; then
  # storing or erasing a credential, or Tara's own login: not the app's
  exec gh "$@"
fi
repo_re='^(github\.com/)?([A-Za-z0-9][A-Za-z0-9-]*)/[A-Za-z0-9._-]+$'
api_re='^/?(repos|orgs|users)/([A-Za-z0-9][A-Za-z0-9-]*)(/|$)'
prev=''
for a in "$@"; do
  [ -z "$owner" ] || break
  case $prev in -R | --repo) if [[ $a =~ $repo_re ]]; then owner=${BASH_REMATCH[2]}; fi ;; esac
  case $a in --repo=*) if [[ ${a#--repo=} =~ $repo_re ]]; then owner=${BASH_REMATCH[2]}; fi ;; esac
  if [ "$1 $prev" = "api api" ] && [[ $a =~ $api_re ]]; then owner=${BASH_REMATCH[2]}; fi
  prev=$a
done
if [ -z "$owner" ] && [[ ${GH_REPO:-} =~ $repo_re ]]; then owner=${BASH_REMATCH[2]}; fi
if [ -z "$owner" ]; then
  url=$(git config --get remote.origin.url 2>/dev/null)
  url_re='github\.com[:/]+([A-Za-z0-9][A-Za-z0-9-]*)/'
  if [[ $url =~ $url_re ]]; then owner=${BASH_REMATCH[1]}; fi
fi

if [ -n "$owner" ] && owner_ok "$owner"; then
  dir=$(app_dir "$owner")
  if [ -d "$dir" ]; then
    # GITHUB_TOKEN is only read when GH_TOKEN is not set
    GH_TOKEN=$(token "$dir") || exit 1
    export GH_TOKEN
  fi
fi
if [ -n "$creds" ]; then printf '%s\n\n' "$creds" | gh "$@"; else exec gh "$@"; fi
