load assert

setup() {
  load helpers
  setup_env
  frag=$BATS_TEST_DIRNAME/../.claude/settings.fragment.json
  s=$BATS_TEST_TMPDIR/settings.json
}

@test "every host sbx allows for untrusted code is also in the fragment allowlist" {
  # sbx keeps its own, stricter list on purpose; this only catches a registry
  # added to sbx but forgotten in the fragment
  sbx=$BATS_TEST_DIRNAME/../.local/bin/sbx
  doms=$(sed -n 's/^ *doms="\(.*\) \${SBX_DOMAINS:-}"$/\1/p' "$sbx")
  [ -n "$doms" ]
  for d in $doms; do
    run jq -e --arg d "$d" '.sandbox.network.allowedDomains | index($d) != null' "$frag"
    [ "$status" -eq 0 ] || { echo "missing from fragment: $d"; return 1; }
  done
}

@test "fills an empty settings file" {
  echo '{}' >"$s"
  run merge-settings.sh "$frag" "$s"
  [ "$status" -eq 0 ]
  [ "$(jq -r .statusLine.command "$s")" = '$HOME/.claude/scripts/statusline.sh' ]
  [ "$(jq '.hooks.SessionStart | length' "$s")" = 2 ]
  [ "$(jq '.hooks.Stop[0].hooks[0].timeout' "$s")" = 20 ]
}

@test "keeps unrelated keys and hooks" {
  echo '{"model":"x","hooks":{"Stop":[{"hooks":[{"type":"command","command":"other"}]}],"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"p"}]}]}}' >"$s"
  merge-settings.sh "$frag" "$s"
  [ "$(jq -r .model "$s")" = x ]
  [ "$(jq '.hooks.Stop | length' "$s")" = 2 ]
  [ "$(jq -r '.hooks.PreToolUse[0].hooks[0].command' "$s")" = p ]
}

@test "second run changes nothing and makes no backup" {
  echo '{}' >"$s"
  merge-settings.sh "$frag" "$s"
  before=$(cat "$s")
  rm -f "$s".bak.*
  run merge-settings.sh "$frag" "$s"
  assert_output --partial "already up to date"
  [ "$(cat "$s")" = "$before" ]
  [ -z "$(ls "$s".bak.* 2>/dev/null)" ]
}

@test "backs up before changing and replaces statusLine" {
  echo '{"statusLine":{"type":"command","command":"old"}}' >"$s"
  merge-settings.sh "$frag" "$s"
  [ "$(jq -r .statusLine.command "$s")" = '$HOME/.claude/scripts/statusline.sh' ]
  [ "$(jq -r .statusLine.command "$s".bak.*)" = old ]
}

@test "prints usage and exits 2 without both arguments" {
  run merge-settings.sh "$frag"
  [ "$status" -eq 2 ]
  assert_output --regexp '^usage:'
}

@test "creates a missing settings file" {
  merge-settings.sh "$frag" "$s"
  [ "$(jq '.hooks.Stop | length' "$s")" = 1 ]
}

@test "adds every guardrail hook and the worktree deny rules to a fresh file" {
  echo '{}' >"$s"
  merge-settings.sh "$frag" "$s"
  [ "$(jq '.hooks.PreToolUse | length' "$s")" = 9 ]
  [ "$(jq -r '.hooks.PreToolUse[1].hooks[0].if' "$s")" = 'Bash(git commit*)' ]
  [ "$(jq -r '.hooks.PreToolUse[2].hooks[0].command' "$s")" = '$HOME/.claude/scripts/gh-aw-frontmatter-guard.sh' ]
  [ "$(jq -r '.hooks.PreToolUse[3].hooks[0].command' "$s")" = '$HOME/.claude/scripts/gh-aw-pre-push.sh' ]
  [ "$(jq -r '.hooks.PreToolUse[4].hooks[0].command' "$s")" = '$HOME/.claude/scripts/git-push-no-verify.sh' ]
  [ "$(jq -r '.hooks.PreToolUse[5].hooks[0].command' "$s")" = '$HOME/.claude/scripts/git-remote-guard.sh' ]
  [ "$(jq -r '.hooks.PreToolUse[6].hooks[0].command' "$s")" = '$HOME/.claude/scripts/gh-api-guard.sh' ]
  [ "$(jq -r '.hooks.PreToolUse[7].hooks[0].command' "$s")" = '$HOME/.claude/scripts/bare-call-guard.sh' ]
  [ "$(jq -r '.hooks.PreToolUse[8].hooks[0].command' "$s")" = '$HOME/.claude/scripts/unsandboxed-guard.sh' ]
  [ "$(jq -r '.hooks.WorktreeCreate[0].hooks[0].command' "$s")" = '$HOME/.claude/scripts/worktree-create.sh' ]
  [ "$(jq '.hooks.WorktreeRemove | length' "$s")" = 1 ]
  [ "$(jq -r '.permissions.deny[0]' "$s")" = 'Bash(git worktree remove*)' ]
}

@test "every fragment hook is a runnable entry, not a nested group" {
  run jq -c '[.hooks[][].hooks[] | select((.type | type) != "string" or (.command | type) != "string")]' "$frag"
  assert_output '[]'
}

@test "a machine with only the gws SessionStart hook gains agent-doctor" {
  echo '{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"$HOME/.local/bin/gws --refresh --bg"}]}]}}' >"$s"
  merge-settings.sh "$frag" "$s"
  run jq -r '.hooks.SessionStart[].hooks[].command' "$s"
  assert_output '$HOME/.local/bin/gws --refresh --bg
$HOME/.claude/scripts/agent-doctor.sh'
}

@test "a nested agent-doctor entry from an earlier merge is replaced by a real one" {
  echo '{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"$HOME/.local/bin/gws --refresh --bg"},{"hooks":[{"type":"command","command":"$HOME/.claude/scripts/agent-doctor.sh","timeout":20}]}]}]}}' >"$s"
  merge-settings.sh "$frag" "$s"
  [ "$(jq -c .hooks.SessionStart "$s")" = "$(jq -c .hooks.SessionStart "$frag")" ]
}

@test "the credential guards also cover skills' inline shell and fail closed" {
  echo '{}' >"$s"
  merge-settings.sh "$frag" "$s"
  run jq -r '.hooks.PreSkillShellCommand[].hooks[] | "\(.command | split("/") | last) \(.onFailure)"' "$s"
  assert_output 'git-push-no-verify.sh block
git-remote-guard.sh block
gh-api-guard.sh block
unsandboxed-guard.sh block'
}

@test "write-block and deny-instead-of-prompt stay out of the attended fragment" {
  # they remove EnterWorktree and AskUserQuestion (README, sandbox boundaries)
  [ "$(jq '.permissions | has("blockWritesOutsideWorkingDirectories") or has("denyInsteadOfPrompting")' "$frag")" = false ]
}

@test "deny rules are appended once, keeping existing ones and their order" {
  echo '{"permissions":{"deny":["Bash(curl*)","Bash(git worktree prune*)"],"allow":["Read"]}}' >"$s"
  merge-settings.sh "$frag" "$s"
  merge-settings.sh "$frag" "$s"
  # existing rules first, then the fragment's in its order, each rule once
  want=$(jq -c '["Bash(curl*)","Bash(git worktree prune*)"] as $old
    | reduce .permissions.deny[] as $d ($old; if index([$d]) then . else . + [$d] end)' "$frag")
  [ "$(jq -c '.permissions.deny' "$s")" = "$want" ]
  [ "$(jq '.permissions.deny | length' "$s")" = "$(jq '.permissions.deny | unique | length' "$s")" ]
  [ "$(jq -r '.permissions.deny[2]' "$s")" = 'Bash(git worktree remove*)' ]
  # allow rules merge the same way: existing first, fragment's appended once
  [ "$(jq -r '.permissions.allow[0]' "$s")" = Read ]
  [ "$(jq '.permissions.allow | index("Bash(gh api repos/*)") != null' "$s")" = true ]
  [ "$(jq '.permissions.allow | length' "$s")" = "$(jq '.permissions.allow | unique | length' "$s")" ]
}

@test "a machine that already wired the hooks by hand gets no duplicates" {
  jq '{hooks: {PreToolUse: .hooks.PreToolUse, WorktreeCreate: .hooks.WorktreeCreate}}' "$frag" >"$s"
  merge-settings.sh "$frag" "$s"
  [ "$(jq '.hooks.PreToolUse | length' "$s")" = 9 ]
  [ "$(jq '.hooks.WorktreeCreate | length' "$s")" = 1 ]
}

@test "an already registered hook takes the fragment's new fields, others untouched" {
  echo '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"$HOME/.claude/scripts/git-push-no-verify.sh","if":"Bash(git push*)"}]},{"matcher":"Bash","hooks":[{"type":"command","command":"mine","timeout":5}]}]}}' >"$s"
  merge-settings.sh "$frag" "$s"
  [ "$(jq '[.hooks.PreToolUse[].hooks[] | select(.command | endswith("git-push-no-verify.sh"))] | length' "$s")" = 1 ]
  [ "$(jq '.hooks.PreToolUse[0].hooks[0].timeout' "$s")" = 600 ]
  [ "$(jq '.hooks.PreToolUse[1].hooks[0].timeout' "$s")" = 5 ]
}

@test "gitConfig entries become GIT_CONFIG_* env, appended after existing ones, once" {
  echo '{"env":{"GIT_CONFIG_COUNT":"1","GIT_CONFIG_KEY_0":"commit.gpgsign","GIT_CONFIG_VALUE_0":"false","FOO":"bar"}}' >"$s"
  merge-settings.sh "$frag" "$s"
  merge-settings.sh "$frag" "$s"
  [ "$(jq -c '.env | with_entries(select(.key | startswith("AGENT_BROWSER_") | not))' "$s")" = '{"GIT_CONFIG_COUNT":"3","GIT_CONFIG_KEY_0":"commit.gpgsign","GIT_CONFIG_VALUE_0":"false","FOO":"bar","GIT_CONFIG_KEY_1":"core.hooksPath","GIT_CONFIG_VALUE_1":"~/.dotfiles/.claude/git-hooks","GIT_CONFIG_KEY_2":"url.https://github.com/.insteadOf","GIT_CONFIG_VALUE_2":"git@github.com:"}' ]
  # a fresh file, and a key already there takes the fragment value
  echo '{"env":{"GIT_CONFIG_COUNT":"1","GIT_CONFIG_KEY_0":"core.hooksPath","GIT_CONFIG_VALUE_0":"/old"}}' >"$s"
  merge-settings.sh "$frag" "$s"
  [ "$(jq -r '.env.GIT_CONFIG_COUNT + " " + .env.GIT_CONFIG_VALUE_0' "$s")" = "2 ~/.dotfiles/.claude/git-hooks" ]
  echo '{}' >"$s"
  merge-settings.sh "$frag" "$s"
  [ "$(jq -r '.env.GIT_CONFIG_COUNT + " " + .env.GIT_CONFIG_KEY_0' "$s")" = "2 core.hooksPath" ]
}

@test "Claude's git reaches github.com over HTTPS (gh credential helper), not SSH" {
  echo '{}' >"$s"
  merge-settings.sh "$frag" "$s"
  # export the merged GIT_CONFIG_* env the way Claude Code would
  while IFS='=' read -r k v; do export "$k=$v"; done < <(jq -r '.env | to_entries[] | select(.key | startswith("GIT_CONFIG_")) | "\(.key)=\(.value)"' "$s")
  [ "$(git ls-remote --get-url git@github.com:taraxvoid/voidbox.git)" = https://github.com/taraxvoid/voidbox.git ]
  # other hosts keep their URL
  [ "$(git ls-remote --get-url git@gitlab.com:a/b.git)" = git@gitlab.com:a/b.git ]
}

@test "turns on trustd access when the fragment asks" {
  echo '{}' >"$s"
  merge-settings.sh "$frag" "$s"
  [ "$(jq '.sandbox.enableWeakerNetworkIsolation' "$s")" = true ]
}

@test "obsolete sandbox entries from an earlier merge are removed, the rest kept" {
  echo '{"sandbox":{"excludedCommands":["git pull *","mine *"],"filesystem":{"allowWrite":["~/.local/share/mise","~/mine"]}}}' >"$s"
  merge-settings.sh "$frag" "$s"
  [ "$(jq '.sandbox.excludedCommands | index("git pull *")' "$s")" = null ]
  [ "$(jq '.sandbox.excludedCommands | index("mine *") != null' "$s")" = true ]
  [ "$(jq '.sandbox.filesystem.allowWrite | index("~/.local/share/mise")' "$s")" = null ]
  [ "$(jq '.sandbox.filesystem.allowWrite | index("~/mine") != null' "$s")" = true ]
  # the fragment never lists what it marks obsolete
  [ "$(jq '[.obsolete.excludedCommands[] as $x | .sandbox.excludedCommands | index($x)] | all(. == null)' "$frag")" = true ]
  [ "$(jq '[.obsolete.allowWrite[] as $x | .sandbox.filesystem.allowWrite | index($x)] | all(. == null)' "$frag")" = true ]
}

@test "gh secret and variable reads are allowed, writes ask, and the old broad ask rules go" {
  echo '{"permissions":{"ask":["Bash(gh secret *)","Bash(gh variable *)","Bash(mine *)"]}}' >"$s"
  merge-settings.sh "$frag" "$s"
  # ask rules beat allow rules, so a leftover broad one would still prompt
  [ "$(jq -c '[.permissions.ask[] | select(. == "Bash(gh secret *)" or . == "Bash(gh variable *)")]' "$s")" = '[]' ]
  [ "$(jq '.permissions.ask | index("Bash(mine *)") != null' "$s")" = true ]
  for r in 'Bash(gh secret list*)' 'Bash(gh variable list*)' 'Bash(gh variable get *)'; do
    [ "$(jq --arg r "$r" '.permissions.allow | index($r) != null' "$s")" = true ]
  done
  for c in secret variable; do
    for a in 'set*' 'delete*' 'remove*' '-*'; do
      [ "$(jq --arg r "Bash(gh $c $a)" '.permissions.ask | index($r) != null' "$s")" = true ]
    done
  done
}

@test "the fragment denies the gh and push spellings that escape the sandbox" {
  for r in 'Bash(gh auth status*--show-token*)' 'Bash(gh alias set*)' 'Bash(gh extension *)' \
    'Bash(gh config set*)' 'Bash(gh pr checkout*)' 'Bash(gh repo clone*)' \
    'Bash(git push *refs/heads/main*)' 'Bash(git push *--mirror*)' 'Bash(git push *:master)'; do
    [ "$(jq --arg r "$r" '.permissions.deny | index($r) != null' "$frag")" = true ]
  done
  [ "$(jq '.permissions.ask | index("Edit(**/.github/workflows/**)") != null' "$frag")" = true ]
  [ "$(jq '.permissions.ask | index("Bash(gh pr create*--repo*)") != null' "$frag")" = true ]
  [ "$(jq '.permissions.ask | index("Bash(gh gist *)") != null' "$frag")" = true ]
  for v in GH_TOKEN CF_TOKEN_ADMIN; do
    [ "$(jq --arg v "$v" '[.sandbox.credentials.envVars[].name] | index($v) != null' "$frag")" = true ]
  done
}

@test "the fragment hides private data from sandboxed commands and the Read tool" {
  while IFS='|' read -r path rule; do
    [ "$(jq -r --arg p "$path" '.sandbox.credentials.files[] | select(.path == $p) | .mode' "$frag")" = deny ]
    [ "$(jq --arg r "Read($rule)" '.permissions.deny | index($r) != null' "$frag")" = true ]
  done <<'EOF'
~/.config/sops|~/.config/sops/**
~/Library/Application Support/sops|~/Library/Application Support/sops/**
~/.config/depot|~/.config/depot/**
~/Library/Application Support/depot|~/Library/Application Support/depot/**
~/.config/google-chrome|~/.config/google-chrome/**
~/Library/Application Support/Google/Chrome|~/Library/Application Support/Google/Chrome/**
~/Library/Messages|~/Library/Messages/**
~/.zsh_history|~/.zsh_history
~/.local/share/atuin|~/.local/share/atuin/**
EOF
}

@test "turns the sandbox on and adds its allowlists to a fresh file" {
  echo '{}' >"$s"
  merge-settings.sh "$frag" "$s"
  [ "$(jq .sandbox.enabled "$s")" = true ]
  [ "$(jq '.sandbox.network.allowedDomains | index("github.com") != null' "$s")" = true ]
  [ "$(jq '.sandbox.filesystem.allowWrite | index("~/.claude/plans") != null' "$s")" = true ]
  [ "$(jq '.sandbox.filesystem.allowWrite | index("~/Library/Preferences/.wrangler") != null' "$s")" = true ]
  # aube/pnpm stores the sandbox writes are its own too (.zshenv)
  [ "$(jq '.sandbox.filesystem.allowWrite | index("~/Library/pnpm") == null' "$s")" = true ]
  [ "$(jq '.sandbox.filesystem.allowWrite | index("~/.local/share/aube") == null' "$s")" = true ]
  [ "$(jq '.sandbox.filesystem.allowWrite | index("~/.cache/aube") == null' "$s")" = true ]
  # mise installs run unsandboxed (gh among them), so the sandbox must not write them
  [ "$(jq '.sandbox.filesystem.allowWrite | index("~/.local/share/mise") == null' "$s")" = true ]
  # the dotfiles main checkout is live config behind ~/.dotfiles
  # (its real path: the parent of this repo's shared git dir)
  dot=$(cd "$(dirname "$(git -C "$BATS_TEST_DIRNAME" rev-parse --path-format=absolute --git-common-dir)")" && pwd -P)
  home=$(cd "$HOME" && pwd -P)
  case $dot in "$home"/*) dot="~/${dot#"$home"/}" ;; esac
  [ "$(jq --arg d "$dot/.claude" '.sandbox.filesystem.denyWrite | index($d) != null' "$s")" = true ]
  [ "$(jq '[.. | strings | select(contains("{{dotfiles}}"))] | length' "$s")" = 0 ]
  # pull merges in the unsandboxed process, running post-merge/post-checkout hooks
  [ "$(jq '.sandbox.excludedCommands | index("git pull *") == null' "$s")" = true ]
  # the session's own worktree is added by Claude Code; other sessions' stay read-only
  [ "$(jq '.sandbox.filesystem.allowWrite | index("~/worktrees") == null' "$s")" = true ]
  # uv/bun caches the sandbox writes are its own (.zshenv), not the ones used unsandboxed
  [ "$(jq '.sandbox.filesystem.allowWrite | index("~/.cache/sandbox") != null' "$s")" = true ]
  [ "$(jq '.sandbox.filesystem.allowWrite | index("~/.cache/uv") == null' "$s")" = true ]
  [ "$(jq '.sandbox.filesystem.denyWrite | index("~/**/.zshenv") != null' "$s")" = true ]
  [ "$(jq .sandbox.network.allowLocalBinding "$s")" = true ]
  [ "$(jq -r '.sandbox.credentials.files[] | select(.path == "~/.ssh") | .mode' "$s")" = deny ]
  # cf OAuth logins can mint API tokens
  [ "$(jq -r '.sandbox.credentials.files[] | select(.path == "~/Library/Preferences/cloudflare/config") | .mode' "$s")" = deny ]
  [ "$(jq -r '.sandbox.credentials.envVars[] | select(.name == "GITHUB_TOKEN") | .mode' "$s")" = deny ]
}

@test "{{dotfiles}} becomes the given checkout, with ~ for paths under HOME" {
  echo '{}' >"$s"
  MERGE_SETTINGS_DOTFILES=/srv/dots merge-settings.sh "$frag" "$s"
  [ "$(jq '.sandbox.filesystem.denyWrite | index("/srv/dots/.local/bin") != null' "$s")" = true ]
  echo '{}' >"$s"
  MERGE_SETTINGS_DOTFILES=$(cd "$HOME" && pwd -P)/src/dots merge-settings.sh "$frag" "$s"
  [ "$(jq '.sandbox.filesystem.denyWrite | index("~/src/dots/.gitconfig") != null' "$s")" = true ]
}

@test "allowLocalBinding is set without dropping existing network keys" {
  echo '{"sandbox":{"network":{"allowedDomains":["example.com"],"httpProxyPort":8080}}}' >"$s"
  merge-settings.sh "$frag" "$s"
  [ "$(jq .sandbox.network.allowLocalBinding "$s")" = true ]
  [ "$(jq .sandbox.network.httpProxyPort "$s")" = 8080 ]
}

@test "fragment env entries are set and other env is kept" {
  echo '{"env":{"FOO":"1","AGENT_BROWSER_SESSION":"old"}}' >"$s"
  merge-settings.sh "$frag" "$s"
  [ "$(jq -r .env.FOO "$s")" = 1 ]
  [ "$(jq -r .env.AGENT_BROWSER_SESSION "$s")" = dev ]
  [ "$(jq -r .env.AGENT_BROWSER_SOCKET_DIR "$s")" = /tmp/claude/ab ]
  [ "$(jq '.permissions.allow | index("Bash(agent-browser *)") != null' "$s")" = true ]
}

@test "allowUnixSockets is unioned once and existing sockets are kept" {
  echo '{"sandbox":{"network":{"allowUnixSockets":["/tmp/claude/other.sock","/tmp/claude/ab/dev.sock"]}}}' >"$s"
  merge-settings.sh "$frag" "$s"
  [ "$(jq -r '.sandbox.network.allowUnixSockets[0]' "$s")" = /tmp/claude/other.sock ]
  [ "$(jq '[.sandbox.network.allowUnixSockets[] | select(. == "/tmp/claude/ab/dev.sock")] | length' "$s")" = 1 ]
  echo '{}' >"$s"
  merge-settings.sh "$frag" "$s"
  [ "$(jq -r '.sandbox.network.allowUnixSockets[0]' "$s")" = /tmp/claude/ab/dev.sock ]
}

@test "sandbox lists are unioned once and other sandbox keys are kept" {
  echo '{"sandbox":{"enabled":false,"allowUnsandboxedCommands":false,"network":{"allowedDomains":["example.com","github.com"]},"credentials":{"files":[{"path":"~/.ssh","mode":"mask"}]}}}' >"$s"
  merge-settings.sh "$frag" "$s"
  [ "$(jq .sandbox.enabled "$s")" = true ]
  [ "$(jq .sandbox.allowUnsandboxedCommands "$s")" = false ]
  [ "$(jq -r '.sandbox.network.allowedDomains[0]' "$s")" = example.com ]
  [ "$(jq '[.sandbox.network.allowedDomains[] | select(. == "github.com")] | length' "$s")" = 1 ]
  [ "$(jq '[.sandbox.credentials.files[] | select(.path == "~/.ssh")] | length' "$s")" = 1 ]
  [ "$(jq -r '.sandbox.credentials.files[] | select(.path == "~/.ssh") | .mode' "$s")" = mask ]
}

@test "autoMode.environment is replaced, the other autoMode lists kept" {
  echo '{"autoMode":{"soft_deny":["mine"],"environment":["old repo"]}}' >"$s"
  merge-settings.sh "$frag" "$s"
  [ "$(jq -c .autoMode.soft_deny "$s")" = '["mine"]' ]
  [ "$(jq -c .autoMode.environment "$s")" = "$(jq -c .autoMode.environment "$frag")" ]
  # without it the built-in entries would be lost
  [ "$(jq -r '.autoMode.environment[0]' "$frag")" = '$defaults' ]
}

@test "no session without a sandbox, and logins are off limits to the Read tool" {
  echo '{}' >"$s"
  merge-settings.sh "$frag" "$s"
  [ "$(jq .sandbox.failIfUnavailable "$s")" = true ]
  for r in 'Read(~/.ssh/**)' 'Read(~/.aws/**)' 'Read(~/.config/gh/hosts.yml)'; do
    [ "$(jq --arg r "$r" '.permissions.deny | index($r) != null' "$s")" = true ]
  done
}
