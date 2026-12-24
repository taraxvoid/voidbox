load assert

# A real key and openssl, a fake curl (answers from files, logs what it was sent) and
# a fake gh that prints the token it was given.
setup() {
  load helpers
  setup_env
  export HOME=$BATS_TEST_TMPDIR/home AGENT_GH_DIR=$BATS_TEST_TMPDIR/apps CLAUDECODE=1
  export WEB=$BATS_TEST_TMPDIR/web
  unset GH_TOKEN GH_REPO CLAUDE_GH_AS_TARA
  mkdir -p "$HOME" "$WEB" "$BATS_TEST_TMPDIR/bin"
  cat >"$BATS_TEST_TMPDIR/bin/curl" <<'EOF'
#!/usr/bin/env bash
cat >"$WEB/stdin"
printf '%s\n' "$*" >>"$WEB/args"
[ ! -e "$WEB/fail" ] || { echo '{"message":"Bad credentials"}'; exit 22; }
case "$*" in
  *access_tokens*) jq -cn --argjson s "${TOKEN_LIFE:-3600}" --arg t "tok-$(wc -l <"$WEB/args" | tr -d ' ')" \
    '{token: $t, expires_at: (now + $s | todate), repository_selection: "selected", permissions: {contents: "write"}}' ;;
  */app/installations*) echo '[{"id":7,"account":{"login":"Else"}},{"id":42,"account":{"login":"Taraxvoid"}}]' ;;
  */app) echo '{"slug":"my-agent","html_url":"https://github.com/apps/my-agent"}' ;;
esac
EOF
  cat >"$BATS_TEST_TMPDIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "gh token=${GH_TOKEN:-none} args=$*"
[ "$2" != git-credential ] || cat
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/"*
  export PATH=$BATS_TEST_TMPDIR/bin:$PATH
  openssl genrsa -out "$BATS_TEST_TMPDIR/k.pem" 2048 2>/dev/null
  repo=$BATS_TEST_TMPDIR/repo
  git init -q "$repo"
  git -C "$repo" remote add origin git@github.com:taraxvoid/app.git
  cd "$repo"
}

app() { agent-gh.sh --setup taraxvoid Iv1.abc "$BATS_TEST_TMPDIR/k.pem" >/dev/null; }

@test "setup stores the app privately, for the installation on that owner" {
  run agent-gh.sh --setup TaraXvoid Iv1.abc "$BATS_TEST_TMPDIR/k.pem"
  assert_success
  assert_output --partial "my-agent[bot]"
  assert_output --partial "contents=write"
  d=$AGENT_GH_DIR/taraxvoid
  [ "$(cat "$d/installation-id")" = 42 ]
  [ -z "$(find "$AGENT_GH_DIR" -perm -040 -o -perm -004)" ]
}

@test "the JWT is signed by the key, names the client, and stays out of curl's arguments" {
  app
  jwt=$(sed -n 's/^header = "Authorization: Bearer \(.*\)"$/\1/p' "$WEB/stdin")
  refute grep -q "$jwt" "$WEB/args"
  un() { local s; s=$(tr -- '-_' '+/' <<<"$1"); while [ $((${#s} % 4)) -ne 0 ]; do s=$s=; done; openssl base64 -d -A <<<"$s"; }
  IFS=. read -r h p s <<<"$jwt"
  [ "$(un "$h" | jq -r .alg)" = RS256 ]
  [ "$(un "$p" | jq -r .iss)" = Iv1.abc ]
  [ "$(un "$p" | jq '.exp - .iat <= 600')" = true ]
  un "$s" >"$BATS_TEST_TMPDIR/sig"
  openssl rsa -in "$BATS_TEST_TMPDIR/k.pem" -pubout -out "$BATS_TEST_TMPDIR/pub" 2>/dev/null
  printf '%s.%s' "$h" "$p" | openssl dgst -sha256 -verify "$BATS_TEST_TMPDIR/pub" -signature "$BATS_TEST_TMPDIR/sig"
}

@test "setup refuses an owner the app is not installed on, and a bad key" {
  run agent-gh.sh --setup nobody Iv1.abc "$BATS_TEST_TMPDIR/k.pem"
  assert_failure
  assert_output --partial "not installed on nobody"
  echo junk >"$BATS_TEST_TMPDIR/bad.pem"
  run agent-gh.sh --setup taraxvoid Iv1.abc "$BATS_TEST_TMPDIR/bad.pem"
  assert_failure
  run agent-gh.sh --setup ../x Iv1.abc "$BATS_TEST_TMPDIR/k.pem"
  assert_failure
  [ ! -e "$AGENT_GH_DIR" ]
}

@test "gh gets the app's token, reused until it is about to expire" {
  app
  first=$(agent-gh.sh pr view 1)
  assert_regex "$first" '^gh token=tok-[0-9]+ args=pr view 1$'
  [ "$(agent-gh.sh pr view 1)" = "$first" ]
  jq '.expires_at = (now + 60 | todate)' "$AGENT_GH_DIR/taraxvoid/token.json" >"$BATS_TEST_TMPDIR/t"
  cp "$BATS_TEST_TMPDIR/t" "$AGENT_GH_DIR/taraxvoid/token.json"
  [ "$(agent-gh.sh pr view 1)" != "$first" ]
}

@test "outside Claude Code, with the hatch, and for other owners gh keeps Tara's login" {
  app
  [ "$(CLAUDECODE='' agent-gh.sh pr list)" = "gh token=none args=pr list" ]
  [ "$(CLAUDE_GH_AS_TARA=1 agent-gh.sh pr list)" = "gh token=none args=pr list" ]
  [ "$(agent-gh.sh pr list -R other/x)" = "gh token=none args=pr list -R other/x" ]
  [ "$(agent-gh.sh pr list --repo=other/x)" = "gh token=none args=pr list --repo=other/x" ]
  [ "$(agent-gh.sh api repos/other/x/pulls)" = "gh token=none args=api repos/other/x/pulls" ]
  git remote set-url origin https://github.com/other/x.git
  [ "$(agent-gh.sh pr list)" = "gh token=none args=pr list" ]
  assert_regex "$(agent-gh.sh pr list -R taraxvoid/x)" '^gh token=tok-'
}

@test "text that looks like a repo flag does not change the owner" {
  app
  assert_regex "$(agent-gh.sh pr comment 1 --body '-R other/x')" '^gh token=tok-'
  assert_regex "$(agent-gh.sh pr comment 1 --body 'see repos/other/x')" '^gh token=tok-'
}

@test "no token means failure, never Tara's login" {
  app
  rm "$AGENT_GH_DIR/taraxvoid/token.json"
  touch "$WEB/fail"
  run agent-gh.sh pr view 1
  assert_failure
  assert_output --partial "Bad credentials"
  refute_output --partial "gh token="
}

@test "git's credential request uses the app of the repo git asks about" {
  app
  ask() { printf 'protocol=https\nhost=github.com\npath=%s\n\n' "$1" | agent-gh.sh auth git-credential get; }
  run ask Taraxvoid/app.git
  assert_output --partial "gh token=tok-"
  assert_output --partial "host=github.com"
  run ask other/x.git
  assert_output --partial "gh token=none"
}

@test "git reaches agent-gh.sh through the tracked .gitconfig" {
  app
  mkdir -p "$HOME/.claude"
  ln -s "$BATS_TEST_DIRNAME/../.claude/scripts" "$HOME/.claude/scripts"
  cat >"$BATS_TEST_TMPDIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
printf 'username=x-access-token\npassword=%s\n' "${GH_TOKEN:-taras-login}"
EOF
  fill() { printf 'url=https://github.com/%s\n\n' "$1" | GIT_CONFIG_GLOBAL=$BATS_TEST_DIRNAME/../.gitconfig git credential fill; }
  assert_regex "$(fill taraxvoid/app.git)" 'password=tok-'
  assert_regex "$(fill other/x.git)" 'password=taras-login'
}
