#!/usr/bin/env bash
# merge-settings.sh <fragment.json> <settings.json>
# Merge a tracked settings fragment into a machine's Claude settings.json:
# statusLine is replaced, sandbox.enabled is set (plus allowUnsandboxedCommands=false
# when the fragment asks for strict mode, allowLocalBinding=true when it asks for local
# servers, enableWeakerNetworkIsolation=true when it asks for trustd,
# failIfUnavailable=true when it asks for no session without a sandbox) and its
# allowlists (excluded commands, write dirs and
# their denied subdirs, domains, unix socket paths, credential files by path, env vars by name) are unioned with what is
# there (existing entries win), each hook entry is appended to its event unless one of
# its commands is already registered there (that hook then takes the fragment
# hook's fields, such as a new timeout), permissions.allow, permissions.deny and permissions.ask rules
# missing from settings are appended, autoMode.environment is replaced (it describes
# this setup as a whole; the other autoMode lists stay), the fragment's obsolete.excludedCommands and
# obsolete.allowWrite entries (once added, now unsafe) and obsolete.ask rules (since
# narrowed; ask beats allow) are removed, the fragment's
# env entries are set (the fragment value wins), its gitConfig entries become
# GIT_CONFIG_* env vars (see below), and every other
# key is left alone.
# Backs settings.json up to settings.json.bak.<timestamp> before changing it and
# does nothing when it is already up to date, so re-running is safe.
set -euo pipefail

[ $# -eq 2 ] || { echo "usage: ${0##*/} <fragment.json> <settings.json>" >&2; exit 2; }
frag=$1 settings=$2
[ -f "$settings" ] || echo '{}' >"$settings"

# {{dotfiles}} in the fragment is the dotfiles main checkout (the live config
# behind ~/.dotfiles): the parent of the fragment repo's shared git dir, as a real
# path (Seatbelt rules match resolved paths), written with ~ when under $HOME.
# MERGE_SETTINGS_DOTFILES overrides it, for tests.
dot=${MERGE_SETTINGS_DOTFILES:-}
if [ -z "$dot" ]; then
  fragdir=$(cd "$(dirname "$frag")" && pwd -P)
  if common=$(git -C "$fragdir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null); then
    dot=$(cd "$(dirname "$common")" && pwd -P)
  else
    dot=$(cd "$fragdir/.." && pwd -P)
  fi
fi
home=$(cd "$HOME" && pwd -P)
# shellcheck disable=SC2088 # a literal ~, for settings.json
case $dot in "$home"/*) dot="~/${dot#"$home"/}" ;; esac

# {{owners}} is whose GitHub repos count as the operator's own: every voidbox.owner in
# ~/.gitconfig.local (git config --file ~/.gitconfig.local --add voidbox.owner <login>)
owners=$({ git config --file "$HOME/.gitconfig.local" --get-all voidbox.owner 2>/dev/null || true; } |
  awk 'NF { s = s (s == "" ? "" : " or ") $0 } END { print s }')
[ -n "$owners" ] || owners="the GitHub account gh is logged in as"

new=$(jq --slurpfile f "$frag" --arg dot "$dot" --arg owners "$owners" '
  ($f[0] | walk(if type == "string" then gsub("\\{\\{dotfiles\\}\\}"; $dot) | gsub("\\{\\{owners\\}\\}"; $owners) else . end)) as $frag
  | (if $frag.statusLine then .statusLine = $frag.statusLine else . end)
  | (if $frag.sandbox then
      def merge($have; $add; f): (($have // []) + [$add[]? | select(. as $x | ($have // []) | all(f != ($x | f)))]);
      .sandbox.enabled = true
      | (if $frag.sandbox.network.allowLocalBinding == true then .sandbox.network.allowLocalBinding = true else . end)
      | (if $frag.sandbox.allowUnsandboxedCommands == false then .sandbox.allowUnsandboxedCommands = false else . end)
      | (if $frag.sandbox.enableWeakerNetworkIsolation == true then .sandbox.enableWeakerNetworkIsolation = true else . end)
      | (if $frag.sandbox.failIfUnavailable == true then .sandbox.failIfUnavailable = true else . end)
      | .sandbox.excludedCommands = merge(.sandbox.excludedCommands; $frag.sandbox.excludedCommands; .)
      | .sandbox.filesystem.allowWrite = merge(.sandbox.filesystem.allowWrite; $frag.sandbox.filesystem.allowWrite; .)
      | .sandbox.filesystem.denyWrite = merge(.sandbox.filesystem.denyWrite; $frag.sandbox.filesystem.denyWrite; .)
      | .sandbox.network.allowedDomains = merge(.sandbox.network.allowedDomains; $frag.sandbox.network.allowedDomains; .)
      | (if $frag.sandbox.network.allowUnixSockets then
          .sandbox.network.allowUnixSockets = merge(.sandbox.network.allowUnixSockets; $frag.sandbox.network.allowUnixSockets; .)
        else . end)
      | .sandbox.credentials.files = merge(.sandbox.credentials.files; $frag.sandbox.credentials.files; .path)
      | .sandbox.credentials.envVars = merge(.sandbox.credentials.envVars; $frag.sandbox.credentials.envVars; .name)
    else . end)
  # entries an earlier fragment added that are now unsafe or too broad; dropped wherever they are
  | (if $frag.obsolete.excludedCommands and .sandbox.excludedCommands then
      .sandbox.excludedCommands -= $frag.obsolete.excludedCommands else . end)
  | (if $frag.obsolete.allowWrite and .sandbox.filesystem.allowWrite then
      .sandbox.filesystem.allowWrite -= $frag.obsolete.allowWrite else . end)
  | (if $frag.obsolete.ask and .permissions.ask then
      .permissions.ask -= $frag.obsolete.ask else . end)
  | (if $frag.autoMode.environment then .autoMode.environment = $frag.autoMode.environment else . end)
  | (if $frag.env then .env = ((.env // {}) + $frag.env) else . end)
  # gitConfig {key: value}: git config for every git Claude runs, as GIT_CONFIG_*
  # env entries. A key already there gets the fragment value; a new one is
  # appended after the existing entries.
  | reduce (($frag.gitConfig // {}) | to_entries[]) as $g (.;
      (.env // {}) as $env
      | (($env.GIT_CONFIG_COUNT // "0") | tonumber) as $n
      | ([range(0; $n) | select($env["GIT_CONFIG_KEY_\(.)"] == $g.key)] | first) as $i
      | if $i != null then .env["GIT_CONFIG_VALUE_\($i)"] = $g.value
        else .env["GIT_CONFIG_KEY_\($n)"] = $g.key | .env["GIT_CONFIG_VALUE_\($n)"] = $g.value
          | .env.GIT_CONFIG_COUNT = "\($n + 1)" end)
  | reduce ("allow", "deny", "ask") as $k (.; if $frag.permissions[$k] then .permissions[$k] = (reduce $frag.permissions[$k][] as $d
      (.permissions[$k] // []; if any(.[]; . == $d) then . else . + [$d] end)) else . end)
  # an earlier fragment nested the agent-doctor group inside another group
  | (if .hooks.SessionStart then .hooks.SessionStart |= map(if .hooks then .hooks |= map(select(
      (.type == null and any(.hooks[]?; .command == "$HOME/.claude/scripts/agent-doctor.sh")) | not))
    else . end) else . end)
  | .hooks = (reduce (($frag.hooks // {}) | to_entries[]) as $e (.hooks // {};
      # a hook already registered under the same command takes the fragment'"'"'s
      # fields (if, timeout), so a changed timeout reaches machines merged before
      # (keyed by matcher and command: one script can be registered twice, under
      # Edit|Write and under Bash with an `if`)
      ([$e.value[] | (.matcher // "") as $m | .hooks[] | {key: ($m + " " + .command), value: .}]
        | from_entries) as $fh
      | (if .[$e.key] then .[$e.key] |= map((.matcher // "") as $m | if .hooks then .hooks |= map(
          if (.command | type) == "string" and $fh[$m + " " + .command] then . + $fh[$m + " " + .command]
          else . end) else . end)
        else . end)
      | ([.[$e.key][]?.hooks[]?.command]) as $have
      | .[$e.key] = ((.[$e.key] // []) + [$e.value[]
          | select(all(.hooks[].command; . as $c | ($have | any(.[]; . == $c)) | not))])))
' "$settings")

if [ "$(jq -S . "$settings")" = "$(jq -S . <<<"$new")" ]; then
  echo "$settings already up to date"
  exit 0
fi
cp "$settings" "$settings.bak.$(date +%Y%m%d%H%M%S)"
printf '%s\n' "$new" >"$settings.tmp"
mv "$settings.tmp" "$settings"
echo "merged $frag into $settings"
