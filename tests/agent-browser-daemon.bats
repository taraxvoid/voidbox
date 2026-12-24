load assert

setup() {
  root=$(cd "$BATS_TEST_DIRNAME/.." && pwd -P)
  export HOME="$BATS_TEST_TMPDIR/home with spaces"
  bin=$BATS_TEST_TMPDIR/bin
  mkdir -p "$HOME" "$bin"

  daemon=$root/.local/bin/agent-browser-daemon
  source_plist=$root/.config/launchd/agent-browser-daemon.plist
  label=local.dotfiles.agent-browser-daemon
  domain=gui/$(id -u)
  plist=$HOME/Library/LaunchAgents/$label.plist
  export LAUNCHCTL_LOG=$BATS_TEST_TMPDIR/launchctl.log
  export LAUNCHCTL_LOADED=$BATS_TEST_TMPDIR/launchctl.loaded
  export LAUNCHCTL_SOURCE=$source_plist
  : >"$LAUNCHCTL_LOG"
}

browser_stub() {
  mkdir -p "$(dirname "$1")"
  cat >"$1" <<'SH'
#!/bin/sh
[ "$1" != --version ] || { echo 'agent-browser 1.2.3'; exit 0; }
printf 'socket=%s\nidle=%s\n' "$AGENT_BROWSER_SOCKET_DIR" "$AGENT_BROWSER_IDLE_TIMEOUT_MS"
printf 'arg=%s\n' "$@"
exit "${BROWSER_EXIT:-0}"
SH
  chmod +x "$1"
}

setup_launcher() {
  # Record the mkdir request without writing to the real /tmp socket directory.
  cat >"$bin/mkdir" <<'SH'
#!/bin/sh
printf 'mkdir=%s\n' "$*"
SH
  chmod +x "$bin/mkdir"
  browser_stub "$HOME/.bun/bin/agent-browser"
  # no daemon listening unless a test says so, whatever this machine runs
  mkdir -p "$HOME/.local/bin"
  printf '%s\n' '#!/bin/sh' 'exit "${NC_EXIT:-1}"' >"$HOME/.local/bin/nc"
  chmod +x "$HOME/.local/bin/nc"
}

# A copy of the launcher whose socket directory is the test's own, holding the
# version a listening daemon recorded (none when $1 is empty)
listening_daemon() {
  setup_launcher
  sockets=$BATS_TEST_TMPDIR/ab
  command mkdir -p "$sockets"
  [ -z "$1" ] || printf '%s' "$1" >"$sockets/dev.version"
  sed "s|/tmp/claude/ab|$sockets|" "$daemon" >"$BATS_TEST_TMPDIR/launcher"
  chmod +x "$BATS_TEST_TMPDIR/launcher"
  run env -i HOME="$HOME" PATH="$bin" NC_EXIT=0 "$BATS_TEST_TMPDIR/launcher"
}

@test "launcher leaves a listening daemon of the installed version alone" {
  listening_daemon 1.2.3
  assert_success
  refute_line --partial 'arg='
}

@test "launcher replaces a listening daemon of another version" {
  listening_daemon 1.2.2
  assert_success
  assert_line 'arg=about:blank'
}

@test "launcher replaces a listening daemon with no recorded version" {
  listening_daemon ''
  assert_success
  assert_line 'arg=about:blank'
}

@test "launcher finds Bun's browser on a bare PATH and prepares the shared dev socket" {
  setup_launcher
  run env -i HOME="$HOME" PATH="$bin" AGENT_BROWSER_SOCKET_DIR=/wrong AGENT_BROWSER_IDLE_TIMEOUT_MS=1 "$daemon"
  assert_success
  assert_output "$(printf '%s\n' 'mkdir=-p /tmp/claude/ab' 'socket=/tmp/claude/ab' 'idle=0' \
    'arg=--session' 'arg=dev' 'arg=open' 'arg=about:blank')"
}

@test "launcher returns the browser's startup failure" {
  setup_launcher
  run env -i HOME="$HOME" PATH="$bin" BROWSER_EXIT=37 "$daemon"
  assert_failure 37
  assert_line 'arg=about:blank'
}

@test "LaunchAgent runs the linked launcher at login and on a timer, and leaves its daemon running" {
  command -v python3 >/dev/null || skip "python3 not installed"
  setup_launcher
  ln -s "$daemon" "$HOME/.local/bin/agent-browser-daemon"

  run python3 - "$source_plist" "$label" "$bin" <<'PY'
import os
import plistlib
import subprocess
import sys

path, label, bin_dir = sys.argv[1:]
with open(path, "rb") as stream:
    job = plistlib.load(stream)
assert job["Label"] == label, job
assert job["RunAtLoad"] is True, job
assert job["StartInterval"] == 300, job
assert job["AbandonProcessGroup"] is True, job
assert not job.get("KeepAlive"), job
subprocess.run(job["ProgramArguments"], check=True,
               env={"HOME": os.environ["HOME"], "PATH": bin_dir})
PY
  assert_success
  assert_line 'arg=about:blank'
}

setup_installer() {
  # Run the real installer with a closed PATH: no package managers, network
  # clients, interactive shell, or real launchctl can run.
  local tool
  for tool in awk bash cat chmod cmp cp date dirname git id jq ln mkdir mv readlink rm; do
    ln -s "$(command -v "$tool")" "$bin/$tool"
  done
  for tool in mise uv bun; do
    printf '%s\n' '#!/bin/sh' '[ "$1" != which ]' >"$bin/$tool"
  done
  printf '%s\n' '#!/bin/sh' 'echo Darwin' >"$bin/uname"
  cat >"$bin/launchctl" <<'SH'
#!/bin/sh
printf '%s\n' "$*" >>"$LAUNCHCTL_LOG"
case $1 in
  bootout)
    if [ -f "$LAUNCHCTL_LOADED" ]; then
      if cmp -s "$LAUNCHCTL_SOURCE" "$3"; then
        echo 'bootout saw the new plist before unloading the old job' >>"$LAUNCHCTL_LOG"
      fi
      rm "$LAUNCHCTL_LOADED"
    else
      exit 3
    fi
    ;;
  print) [ -f "$LAUNCHCTL_LOADED" ] ;;
  bootstrap)
    [ "${LAUNCHCTL_FAIL_BOOTSTRAP:-0}" = 0 ] &&
      [ ! -f "$LAUNCHCTL_LOADED" ] &&
      cmp -s "$LAUNCHCTL_SOURCE" "$3" &&
      : >"$LAUNCHCTL_LOADED"
    ;;
  *) exit 64 ;;
esac
SH
  chmod +x "$bin/mise" "$bin/uv" "$bin/bun" "$bin/uname" "$bin/launchctl"
}

run_installer() {
  # no brew: an empty prefix keeps install.sh from finding this machine's
  run env -i HOME="$HOME" PATH="$bin" HOMEBREW_PREFIX="$BATS_TEST_TMPDIR/no-brew" LAUNCHCTL_LOG="$LAUNCHCTL_LOG" \
    LAUNCHCTL_LOADED="$LAUNCHCTL_LOADED" LAUNCHCTL_SOURCE="$LAUNCHCTL_SOURCE" \
    LAUNCHCTL_FAIL_BOOTSTRAP="${LAUNCHCTL_FAIL_BOOTSTRAP:-0}" \
    "$root/install.sh" --from-here "$@"
}

assert_plist_copy() {
  [ -f "$plist" ]
  [ ! -L "$plist" ]
  cmp "$source_plist" "$plist"
}

@test "link only installs the executable launcher without loading a LaunchAgent" {
  setup_installer
  browser_stub "$bin/agent-browser"
  run_installer --link-only -y
  assert_success
  assert_equal "$(readlink "$HOME/.local/bin/agent-browser-daemon")" "$HOME/.dotfiles/.local/bin/agent-browser-daemon"
  [ -x "$HOME/.local/bin/agent-browser-daemon" ]
  [ ! -e "$plist" ]
  [ ! -s "$LAUNCHCTL_LOG" ]
}

@test "first macOS install copies and loads the LaunchAgent when only Bun has the browser" {
  setup_installer
  browser_stub "$HOME/.bun/bin/agent-browser"
  run_installer -y
  assert_success
  assert_output --partial "installed $plist"
  assert_plist_copy
  [ -f "$LAUNCHCTL_LOADED" ]
  assert_equal "$(cat "$LAUNCHCTL_LOG")" "$(printf '%s\n' \
    "bootout $domain $plist" "print $domain/$label" "bootstrap $domain $plist")"
}

@test "an unchanged loaded LaunchAgent is left alone on a rerun" {
  setup_installer
  browser_stub "$bin/agent-browser"
  mkdir -p "$(dirname "$plist")"
  cp "$source_plist" "$plist"
  : >"$LAUNCHCTL_LOADED"

  run_installer -y
  assert_success
  assert_equal "$(cat "$LAUNCHCTL_LOG")" "print $domain/$label"
  assert_plist_copy
  [ -f "$LAUNCHCTL_LOADED" ]
}

@test "a changed LaunchAgent is unloaded before its replacement is loaded" {
  setup_installer
  browser_stub "$bin/agent-browser"
  mkdir -p "$(dirname "$plist")"
  printf 'old plist\n' >"$plist"
  : >"$LAUNCHCTL_LOADED"

  run_installer -y
  assert_success
  assert_plist_copy
  [ -f "$LAUNCHCTL_LOADED" ]
  assert_equal "$(cat "$LAUNCHCTL_LOG")" "$(printf '%s\n' \
    "bootout $domain $plist" "print $domain/$label" "bootstrap $domain $plist")"
}

@test "failed bootstrap is reported and retried without unloading the unchanged plist" {
  setup_installer
  browser_stub "$bin/agent-browser"

  LAUNCHCTL_FAIL_BOOTSTRAP=1 run_installer -y
  assert_success
  assert_output --partial "could not load $plist"
  assert_plist_copy
  [ ! -e "$LAUNCHCTL_LOADED" ]

  : >"$LAUNCHCTL_LOG"
  run_installer -y
  assert_success
  assert_output --partial "installed $plist"
  [ -f "$LAUNCHCTL_LOADED" ]
  assert_equal "$(cat "$LAUNCHCTL_LOG")" "$(printf '%s\n' \
    "print $domain/$label" "bootstrap $domain $plist")"
}

@test "macOS install skips the LaunchAgent when the browser is absent" {
  setup_installer

  run_installer -y
  assert_success
  [ ! -e "$plist" ]
  [ ! -s "$LAUNCHCTL_LOG" ]
}

@test "declining Claude setup skips the LaunchAgent even when the browser is installed" {
  setup_installer
  browser_stub "$bin/agent-browser"
  run_installer -n
  assert_success
  [ ! -e "$plist" ]
  [ ! -s "$LAUNCHCTL_LOG" ]
}
