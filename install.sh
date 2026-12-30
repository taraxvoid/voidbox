#!/usr/bin/env bash
# Idempotent setup for these dotfiles on macOS or Debian/Ubuntu (incl. ChromeOS
# Crostini). Safe to re-run, from any checkout or worktree of this repo.
#
#   ./install.sh              link dotfiles, install zsh plugins, generate completions
#   ./install.sh --chsh       also make zsh the login shell
#   ./install.sh -y           answer yes to every prompt (also: --yes)
#   ./install.sh -n        answer no to every prompt without asking (also: --no)
#   ./install.sh --from-here  back ~ with this checkout instead of the main one
#   ./install.sh --link-only  only (re)link, install nothing
#
# Every link in ~ goes through one symlink, ~/.dotfiles, which points at the
# repo's main checkout. Worktrees come and go (cleanup-worktrees.sh removes them),
# so one only backs ~ when --from-here asks for it, and a run without the flag
# switches back.
#
# It asks (default no) before linking the Claude files in .claude/ into ~/.claude;
# anything already there is moved aside to <name>.pre-dotfiles first. With no
# terminal on stdin it assumes no unless -y is given.
#
# What it deliberately does NOT touch: ~/.config/gh/hosts.yml, ~/.config/poolside
# (they hold per-machine auth state) and the rest of ~/.claude. settings.json is
# machine-specific; the Claude step only merges .claude/settings.fragment.json
# into it (backed up first). ~/.config/gh/config.yml has no secrets, so it is
# linked.
#
# Stays bash (not POSIX sh) for arrays and [[ ]]; keep it bash 3.2 compatible,
# that is what macOS ships.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
OS=$(uname -s)
LINKROOT=$HOME/.dotfiles # the one path every link in ~ points through

# Pinned like .zsh_plugins.txt: bump on purpose (review the diff, change the SHA).
ANTIDOTE_URL=https://github.com/mattmc3/antidote
ANTIDOTE_SHA=9bb69ab99c6f05d6e6ae237f7ce222eeeb5b4a14 # v2.3.0
NERDFONT_VERSION=3.5.1
NERDFONT_SHA256=04d5e8f903693f9dd13e16f867e994834e681eb3c72c0d337a770dcda09010cf # JetBrainsMono.tar.xz

CHSH=0
YES=0
NO=0
FROM_HERE=0
LINK_ONLY=0
for arg in "$@"; do
  case $arg in
    --chsh) CHSH=1 ;;
    -y | --yes) YES=1 ;;
    -n | --no) NO=1 ;;
    --from-here) FROM_HERE=1 ;;
    --link-only) LINK_ONLY=1 ;;
    *) echo "usage: $0 [--chsh] [-y|--yes|-n|--no] [--from-here] [--link-only]" >&2; exit 2 ;;
  esac
done
if [ "$YES" = 1 ] && [ "$NO" = 1 ]; then echo "$0: --yes and --no conflict" >&2; exit 2; fi

# DOTFILES is the checkout ~ ends up using: the main checkout (parent of the
# shared git dir) unless --from-here, or this dir when it is not a git checkout
DOTFILES=$HERE
if [ "$FROM_HERE" = 0 ] && common=$(git -C "$HERE" rev-parse --path-format=absolute --git-common-dir 2>/dev/null); then
  DOTFILES=$(dirname "$common")
fi
cd "$DOTFILES"

say() { printf '==> %s\n' "$*"; }

ask() { # ask <question>: default no; -y answers yes, -n no; no tty means no
  [ "$YES" = 1 ] && return 0
  [ "$NO" = 1 ] && return 1
  [ -t 0 ] || return 1
  local reply
  read -r -p "$1 [y/N] " reply
  [[ $reply == [yY] || $reply == [yY][eE][sS] ]]
}

link() { # link <repo-relative path> [dest]: dest -> ~/.dotfiles/<path>
  local src="$LINKROOT/$1" dest="${2:-$HOME/$1}" cur bak
  mkdir -p "$(dirname "$dest")"
  cur=$(readlink "$dest" 2>/dev/null || true)
  [ "$cur" = "$src" ] && return
  if [ -n "$cur" ] && [[ $cur == */"$1" ]]; then
    # points straight into a checkout of this repo (the layout from before
    # ~/.dotfiles): nothing to keep, just repoint
    ln -sfn "$src" "$dest"
    say "relinked $dest -> $src"
    return
  fi
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    bak="$dest.pre-dotfiles"
    if [ -e "$bak" ] || [ -L "$bak" ]; then bak="$bak.$(date +%Y%m%d%H%M%S)"; fi
    mv "$dest" "$bak"
    say "backed up $dest -> $bak"
  fi
  ln -s "$src" "$dest"
  say "linked $dest -> $src"
}

pinned_clone() { # pinned_clone <url> <sha> <dest>
  local url=$1 sha=$2 dest=$3
  if [ -d "$dest/.git" ] && [ "$(git -C "$dest" rev-parse HEAD)" = "$sha" ]; then
    return
  fi
  if [ ! -d "$dest/.git" ]; then
    git clone --quiet "$url" "$dest"
  else
    git -C "$dest" fetch --quiet origin
  fi
  git -C "$dest" -c advice.detachedHead=false checkout --quiet "$sha"
  say "$dest pinned at ${sha:0:12}"
}

# --- dotfiles ---------------------------------------------------------------
# ~/.dotfiles itself: (re)point it when it is a link or missing; anything else
# there is not ours to move
if [ -L "$LINKROOT" ] || [ ! -e "$LINKROOT" ]; then
  if [ "$(readlink "$LINKROOT" 2>/dev/null || true)" != "$DOTFILES" ]; then
    ln -sfn "$DOTFILES" "$LINKROOT"
    say "$LINKROOT -> $DOTFILES"
  fi
else
  echo "$LINKROOT exists and is not a symlink; move it aside and re-run" >&2
  exit 1
fi
[ "$DOTFILES" = "$HERE" ] || say "using the main checkout; pass --from-here to use $HERE"

# a real ~/.gitconfig is about to be moved aside: keep its identity (used below)
old_name='' old_email=''
if [ -f "$HOME/.gitconfig" ] && [ ! -L "$HOME/.gitconfig" ]; then
  old_name=$(git config --file "$HOME/.gitconfig" --includes user.name || true)
  old_email=$(git config --file "$HOME/.gitconfig" --includes user.email || true)
fi
for f in .zshrc .zshenv .zsh_aliases .zsh_plugins.txt .bunfig.toml .gitconfig .config/git/ignore .config/git/attributes .config/starship.toml .config/gh/config.yml .config/herdr/config.toml .config/ghostty/config \
  .config/yazi/yazi.toml .config/yazi/keymap.toml .config/yazi/init.lua .config/yazi/package.toml .config/devin/config.json .config/atuin/config.toml \
  .zsh/completions/_claude; do
  link "$f"
done
# Who commits: the tracked .gitconfig names nobody, ~/.gitconfig.local does.
git_identity() { # git_identity <name|email> <value from the old ~/.gitconfig>
  local f=$HOME/.gitconfig.local val=$2
  [ -z "$(git config --file "$f" --includes "user.$1" 2>/dev/null || true)" ] || return 0
  if [ -z "$val" ] && [ "$YES$NO" = 00 ] && [ -t 0 ]; then
    read -r -p "git user.$1 for your commits (empty to skip): " val || true
  fi
  if [ -n "$val" ]; then
    git config --file "$f" "user.$1" "$val"
    say "user.$1 = $val in $f"
  else
    say "no user.$1: git won't commit until you run: git config --file ~/.gitconfig.local user.$1 <$1>"
  fi
}
git_identity name "$old_name"
git_identity email "$old_email"
# ssh refuses a config that others can write; ~/.ssh itself must be private.
# Other accounts and private hosts go in the untracked ~/.ssh/config.local.
mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
link .ssh/config
# dx reads these (references to Dashlane entries, not secrets). Link the dir if
# this machine has none of its own (a link means it is already ours); otherwise
# link only the groups it lacks, leaving its files alone.
if [ -L "$HOME/.config/dashlane" ] || [ ! -e "$HOME/.config/dashlane" ]; then
  link .config/dashlane
else
  for f in .config/dashlane/*.env; do
    [ -e "$HOME/$f" ] || [ -L "$HOME/$f" ] || link "$f"
  done
fi

# --- dev tiers: sandbox, mise trust, git hooks, auto-fetch -------------------
# Repos live in ~/projects/{personal,ravenflight,untrusted} (worktrees mirror that
# under ~/worktrees). personal and ravenflight are trusted: mise auto-trusts their
# mise.toml and lefthook hooks install themselves. untrusted gets neither; use sbx.
link .config/mise-global.toml "$HOME/.config/mise/config.toml"
link .local/bin/sbx
link .local/bin/git-autofetch
link .local/bin/gws
link .local/bin/gwclean
link .local/bin/agent-browser-daemon
mkdir -p "$HOME"/projects/{personal,ravenflight,untrusted} "$HOME"/worktrees/{personal,ravenflight,untrusted}

if [ "$LINK_ONLY" = 1 ]; then
  # repoint what an earlier full run linked (the opt-in Claude files and the
  # systemd units only if they are links already), install nothing
  for f in .config/systemd/user/git-autofetch.service .config/systemd/user/git-autofetch.timer \
    .claude/CLAUDE.md .claude/scripts/*.sh; do
    if [ -L "$HOME/$f" ]; then link "$f"; fi
  done
  say "done (links only)"
  exit 0
fi

# --- Linux packages ---------------------------------------------------------
# Runs before anything below fetches from vendors: the bun installer needs unzip,
# the eza repo needs curl and gpg, the Nerd Font needs xz. A fresh Debian/Crostini
# can lack any of these. bsdextrautils is for column (gws), file for yazi's mime
# detection; libatomic1 because mise's node builds link it; bubblewrap and socat are
# what sbx, srt and Claude Code's sandbox run on.
if [ "$OS" = Linux ] && command -v apt-get >/dev/null; then
  need=()
  for p in bsdextrautils bubblewrap ca-certificates curl file git gpg libatomic1 socat unzip xz-utils; do
    dpkg -s "$p" >/dev/null 2>&1 || need+=("$p")
  done
  if [ ${#need[@]} -gt 0 ]; then
    say "apt install (base): ${need[*]}"
    sudo apt-get update -qq >/dev/null
    sudo apt-get install -y -qq "${need[@]}" >/dev/null
  fi
  need=()
  for p in zsh zsh-autosuggestions zsh-syntax-highlighting; do
    dpkg -s "$p" >/dev/null 2>&1 || need+=("$p")
  done
  # eza's own apt repo (https://github.com/eza-community/eza/blob/main/INSTALL.md)
  if [ ! -e /etc/apt/sources.list.d/gierens.list ]; then
    say "adding eza apt repo"
    sudo mkdir -p /etc/apt/keyrings
    curl -fsSL https://raw.githubusercontent.com/eza-community/eza/main/deb.asc \
      | sudo gpg --dearmor --yes -o /etc/apt/keyrings/gierens.gpg
    echo "deb [signed-by=/etc/apt/keyrings/gierens.gpg] https://deb.gierens.de stable main" \
      | sudo tee /etc/apt/sources.list.d/gierens.list >/dev/null
    sudo chmod 644 /etc/apt/keyrings/gierens.gpg /etc/apt/sources.list.d/gierens.list
    sudo apt-get update -qq >/dev/null
  elif grep -q 'http://deb.gierens.de' /etc/apt/sources.list.d/gierens.list; then
    # plain HTTP gets intercepted by filtering proxies, which apt reports as "not signed"
    say "switching eza apt repo to https"
    sudo sed -i 's|http://deb.gierens.de|https://deb.gierens.de|' /etc/apt/sources.list.d/gierens.list
    sudo apt-get update -qq >/dev/null
  fi
  dpkg -s eza >/dev/null 2>&1 || need+=(eza)
  if [ ${#need[@]} -gt 0 ]; then
    say "apt install: ${need[*]}"
    sudo apt-get install -y -qq "${need[@]}" >/dev/null
  fi
fi

# --- mise, uv, bun, and the CLI tools mise provides --------------------------
# mise, uv and bun come from their vendors and update themselves (`mise self-update`,
# `uv self update`, `bun upgrade`), so they are installed only when missing. They are
# deliberately not in the global mise config: a mise copy of uv/bun would shadow the
# vendor one and hide unpinned-version mistakes in projects. Everything else
# (neovim, fzf, rg, fd, sd, zoxide, just, jq, yq, starship) is pinned in
# .config/mise-global.toml and installed by `mise install`, because Debian's apt
# versions are years old.
# eza is the exception: the author's apt repo (Linux) or brew (macOS) is used
# because the release binary ships no zsh completion and the packages do.

# runs <tool>: it starts from $HOME. command -v is not enough for uv and bun: a
# project that pins one leaves a mise shim on PATH, which fails everywhere else.
runs() { (cd "$HOME" && "$1" --version) >/dev/null 2>&1; }
if [ "$OS" = Darwin ] && ! command -v brew >/dev/null; then
  # a fresh Homebrew is not on PATH until a login shell reads ~/.zprofile (on
  # Intel it is: /usr/local/bin is a default PATH dir)
  b=${HOMEBREW_PREFIX:-/opt/homebrew}/bin/brew
  if [ -x "$b" ]; then eval "$("$b" shellenv bash)"; fi
  command -v brew >/dev/null \
    || echo "warning: Homebrew not found; skipping git, coreutils, eza, openssh, the zsh plugins and the font. Install it from https://brew.sh and re-run" >&2
fi
if [ "$OS" = Darwin ] && command -v brew >/dev/null; then
  command -v mise >/dev/null || brew install --quiet mise
  runs uv || brew install --quiet uv
  runs bun || brew install --quiet oven-sh/bun/bun
  command -v eza >/dev/null || brew install --quiet eza
  # syntax-aware merge driver (.gitconfig); without it git merge-file does the merge
  command -v mergiraf >/dev/null || brew install --quiet mergiraf
  # Apple's ssh/ssh-keygen/ssh-agent are built without FIDO2, so -sk (YubiKey) keys
  # need brew's OpenSSH (which pulls in libfido2)
  brew list --formula openssh >/dev/null 2>&1 || brew install --quiet openssh
  # git: Apple's lags behind, and its xcrun wrapper makes each call about twice as slow
  # coreutils: GNU tools .zshrc puts on PATH, and timeout for git-autofetch
  # the rest: zsh plugins .zshrc sources from brew's prefix (Linux gets them from
  # apt and the pinned antidote clone below)
  for f in git coreutils antidote zsh-autosuggestions zsh-syntax-highlighting; do
    brew list --formula "$f" >/dev/null 2>&1 || brew install --quiet "$f"
  done
  # ~/.zprofile is not tracked here (Homebrew's installer says what to put in it);
  # without it /etc/zprofile leaves Apple's git and ssh ahead of brew's
  brew_prefix=$(brew --prefix)
  if [ "$(PATH=/usr/bin:/bin zsh -lc 'whence -p git' 2>/dev/null)" != "$brew_prefix/bin/git" ]; then
    # shellcheck disable=SC2016 # printed for the reader to paste, not expanded
    printf 'warning: login shells do not use brew'"'"'s git. Add this line to ~/.zprofile:\n  eval "$(%s/bin/brew shellenv zsh)"\n' "$brew_prefix" >&2
  fi
else
  PATH="$HOME/.local/bin:$HOME/.bun/bin:$PATH"
  if ! command -v mise >/dev/null; then
    say "installing mise"
    curl -fsSL https://mise.run | sh >/dev/null
  fi
  if ! runs uv; then
    say "installing uv"
    curl -LsSf https://astral.sh/uv/install.sh | env UV_NO_MODIFY_PATH=1 sh >/dev/null
  fi
  if ! runs bun; then
    say "installing bun"
    curl -fsSL https://bun.sh/install | SHELL=/bin/sh bash >/dev/null
  fi
fi
# install.sh runs under bash, so put the user tool dirs on PATH the way .zshenv
# does; the steps below need the mise tools (jq for the Claude settings merge)
PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:$HOME/.bun/bin:$HOME/.cargo/bin:$PATH"
if command -v mise >/dev/null; then
  say "mise install (global tools)"
  # from $HOME so mise reads only the global config: run inside this checkout it
  # would also read the repo's mise.toml, which it refuses (paranoid mode) unless
  # the clone happens to sit in a trusted tree
  (cd "$HOME" && mise install --yes --quiet) || echo "warning: mise install failed; re-run after fixing" >&2
  (cd "$HOME" && mise reshim)
fi
# yazi plugins, at the revs (and content hashes) pinned in .config/yazi/package.toml;
# it skips any already deployed at those revs
if command -v ya >/dev/null; then
  (cd "$HOME" && ya pkg install >/dev/null) || echo "warning: ya pkg install failed; yazi runs without its plugins" >&2
fi

# --- release cooldowns -------------------------------------------------------
# Every package manager refuses releases younger than 3 days, which blunts
# "publish a poisoned version and wait for installs" attacks: bun via the linked
# ~/.bunfig.toml, uv via ~/.config/uv/uv.toml, mise via its global config, npm
# and pnpm via their user config files here (~/.npmrc also holds the npm login
# token, so it is set in place rather than linked).
link .config/uv/uv.toml
PATH="$HOME/.local/share/mise/shims:$PATH"
if command -v npm >/dev/null && [ "$(npm config get min-release-age 2>/dev/null)" != 3 ]; then
  npm config set min-release-age 3 --location=user && say "npm: min-release-age 3 (days)"
fi
if command -v pnpm >/dev/null && [ "$(pnpm config get minimum-release-age 2>/dev/null)" != 4320 ]; then
  pnpm config set minimum-release-age 4320 --global >/dev/null && say "pnpm: minimum-release-age 4320 (minutes)"
fi

# post-checkout is copied, not linked: git copies it into every new repo's .git/hooks,
# and a link into a checkout of this repo would dangle when that checkout goes away.
# Only files carrying the managed-by marker are overwritten.
copy_hook() { # copy_hook <dest>
  local dest=$1
  if [ -e "$dest" ] && ! grep -q 'managed-by: dotfiles' "$dest"; then
    say "leaving $dest alone (not managed by dotfiles)"
    return
  fi
  cmp -s "$DOTFILES/.config/git/template/hooks/post-checkout" "$dest" 2>/dev/null && return
  mkdir -p "$(dirname "$dest")"
  cp "$DOTFILES/.config/git/template/hooks/post-checkout" "$dest"
  say "installed $dest"
}
copy_hook "$HOME/.config/git/template/hooks/post-checkout"
for d in "$HOME"/projects/personal/*/ "$HOME"/projects/ravenflight/*/; do
  [ -e "$d/.git" ] || continue
  # a repo with core.hooksPath (husky) never runs .git/hooks, so leave it alone
  [ -z "$(git -C "$d" config core.hooksPath)" ] || continue
  copy_hook "$(git -C "$d" rev-parse --path-format=absolute --git-common-dir)/hooks/post-checkout"
done

if [ "$OS" = Linux ] && systemctl --user show-environment >/dev/null 2>&1; then
  link .config/systemd/user/git-autofetch.service
  link .config/systemd/user/git-autofetch.timer
  systemctl --user daemon-reload
  systemctl --user enable --now git-autofetch.timer >/dev/null 2>&1 || say "could not enable git-autofetch.timer"
fi

# --- can Claude Code's sandbox start here (Linux) ----------------------------
# It runs commands in a user namespace inside bubblewrap's own, so a bare bwrap test
# is not enough. Ubuntu stops that through AppArmor: 24.04 for any program without a
# profile that allows it, 26.04 with a bwrap profile of its own (bwrap-userns-restrict)
# that takes capabilities from whatever bwrap starts. The fix is the profile from
# https://code.claude.com/docs/en/sandboxing in place of Ubuntu's. It loosens that
# hardening for anything run through bwrap, hence the question.
sandbox_ok() {
  bwrap --ro-bind / / --dev /dev --proc /proc --unshare-user --unshare-pid --unshare-net \
    unshare --user --map-root-user --mount true >/dev/null 2>&1
}
allow_bwrap_userns() {
  local d=/etc/apparmor.d
  if [ -e "$d/bwrap-userns-restrict" ] && [ ! -e "$d/disable/bwrap-userns-restrict" ]; then
    # unload first: the parser skips a file that is linked in disable/
    sudo apparmor_parser -R "$d/bwrap-userns-restrict" 2>/dev/null || true
    sudo mkdir -p "$d/disable"
    sudo ln -s "$d/bwrap-userns-restrict" "$d/disable/bwrap-userns-restrict"
  fi
  if [ ! -e "$d/bwrap" ]; then
    sudo tee "$d/bwrap" >/dev/null <<'PROFILE'
# managed-by: dotfiles (install.sh)
abi <abi/4.0>,
include <tunables/global>

profile bwrap /usr/bin/bwrap flags=(unconfined) {
  userns,
  include if exists <local/bwrap>
}
PROFILE
  fi
  sudo apparmor_parser -r "$d/bwrap"
}
check_sandbox() {
  if [ "$OS" != Linux ] || sandbox_ok; then return 0; fi
  if command -v apparmor_parser >/dev/null &&
    { [ "$(cat /proc/sys/kernel/apparmor_restrict_unprivileged_userns 2>/dev/null)" = 1 ] ||
      [ -e /etc/apparmor.d/bwrap-userns-restrict ]; } &&
    ask "AppArmor stops Claude Code's sandbox from starting. Allow user namespaces for bubblewrap, and so for anything run through it?"; then
    allow_bwrap_userns || true
    if sandbox_ok; then
      say "AppArmor now lets bubblewrap use user namespaces (/etc/apparmor.d/bwrap)"
      return 0
    fi
  fi
  echo "warning: bubblewrap can't nest user namespaces here, so Claude Code won't start with these settings (sandbox.failIfUnavailable). See Setup in README.md" >&2
}

# --- Claude files (opt-in) --------------------------------------------------
# link() backs up whatever is already at the destination. Scripts are linked one
# by one so other scripts in ~/.claude/scripts (e.g. hooks) are left alone.
# settings.json stays a per-machine file: only the tracked fragment (status line,
# gws hooks) is merged into it, with a backup first. herdr's own Claude integration
# is installed after that when herdr is present.
if ask "Link Claude files (.claude/CLAUDE.md, .claude/scripts/*) and merge .claude/settings.fragment.json into ~/.claude/settings.json?"; then
  check_sandbox
  link .claude/CLAUDE.md
  for f in .claude/scripts/*.sh; do link "$f"; done
  [ -e "$HOME/.claude/rules/identity.md" ] ||
    say "tell Claude who you are (name, pronouns) in ~/.claude/rules/identity.md"
  # not say "$(...)": set -e ignores a failure inside an argument
  merged=$("$DOTFILES/.claude/scripts/merge-settings.sh" "$DOTFILES/.claude/settings.fragment.json" "$HOME/.claude/settings.json")
  say "$merged"
  # after the merge: herdr adds its own hooks to settings.json, which the merge leaves alone
  # CLAUDE_CONFIG_DIR pinned so herdr targets the same ~/.claude this step merged into
  herdr_out=$(CLAUDE_CONFIG_DIR="$HOME/.claude" "$DOTFILES/.claude/scripts/herdr-claude-integration.sh")
  say "$herdr_out"
  command -v claude >/dev/null || say "claude not found: get Claude Code from https://claude.com/claude-code"
  # macOS: start the daemon Claude's agent-browser calls drive at login. Copied,
  # not linked; a changed plist is unloaded first, and an unloaded job (changed,
  # new, or a bootstrap that failed last run) is loaded. bootout leaves a running
  # daemon alone (the job abandons it), so the reload just reconnects to it.
  if [ "$OS" = Darwin ] && { [ -x "$HOME/.bun/bin/agent-browser" ] || command -v agent-browser >/dev/null; }; then
    label=local.dotfiles.agent-browser-daemon
    plist=$HOME/Library/LaunchAgents/$label.plist
    if ! cmp -s "$DOTFILES/.config/launchd/agent-browser-daemon.plist" "$plist"; then
      mkdir -p "$(dirname "$plist")"
      launchctl bootout "gui/$(id -u)" "$plist" 2>/dev/null || true
      cp "$DOTFILES/.config/launchd/agent-browser-daemon.plist" "$plist"
    fi
    if ! launchctl print "gui/$(id -u)/$label" >/dev/null 2>&1; then
      if launchctl bootstrap "gui/$(id -u)" "$plist"; then
        say "installed $plist"
      else
        say "could not load $plist"
      fi
    fi
  fi
else
  say "skipping ~/.claude (pass -y to link it)"
fi

# --- plugins brew provides on macOS (so only clone off-Mac) -----------------
if [ "$OS" != Darwin ]; then
  mkdir -p "$HOME/.zsh/completions"
  pinned_clone "$ANTIDOTE_URL" "$ANTIDOTE_SHA" "$HOME/.zsh/antidote"
fi

# --- Nerd Font ---------------------------------------------------
fetch_verified() { # fetch_verified <url> <sha256> <dest>
  curl -fsSL "$1" -o "$3"
  echo "$2  $3" | sha256sum -c --quiet - || { echo "checksum mismatch: $1" >&2; exit 1; }
}

if [ "$OS" = Darwin ]; then
  if command -v brew >/dev/null; then
    brew list --cask font-jetbrains-mono-nerd-font >/dev/null 2>&1 \
      || brew install --quiet --cask font-jetbrains-mono-nerd-font
  fi
else
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  fontdir=$HOME/.local/share/fonts/JetBrainsMonoNerd
  if [ ! -e "$fontdir/.v$NERDFONT_VERSION" ]; then
    say "installing JetBrainsMono Nerd Font $NERDFONT_VERSION"
    fetch_verified "https://github.com/ryanoasis/nerd-fonts/releases/download/v$NERDFONT_VERSION/JetBrainsMono.tar.xz" \
      "$NERDFONT_SHA256" "$tmp/font.tar.xz"
    rm -rf "$fontdir"; mkdir -p "$fontdir"
    tar -xJf "$tmp/font.tar.xz" -C "$fontdir" --wildcards '*.ttf'
    touch "$fontdir/.v$NERDFONT_VERSION"
    command -v fc-cache >/dev/null && fc-cache -f "$fontdir"
  fi
fi

# --- completions -----------------------------------------------------------
# Generated once here instead of `eval "$(tool completion zsh)"` in .zshrc, which
# costs a process spawn per tool on every shell start. Written to ~/.zsh/completions
# (first on fpath in .zshrc). Tools whose package already ships a completion (rg,
# eza, zoxide via apt/brew) are left alone. Re-run after upgrading a tool.
# Not covered: wrangler, astro, biome, vitest, playwright (per-project or no zsh
# generator), flux (sourced in .zshrc when installed). claude has none; its
# hand-written .zsh/completions/_claude is linked above.
comp_dir=$HOME/.zsh/completions
mkdir -p "$comp_dir"

# gen_completion <name> <command...>: write _name if the tool exists and its
# output looks like a zsh completion; keep the old file if generation fails.
gen_completion() {
  local name=$1; shift
  command -v "$1" >/dev/null || return 0
  local out
  # from $HOME, so mise shims resolve the global tool versions (see mise install)
  out=$(cd "$HOME" && "$@" 2>/dev/null) || return 0
  case $out in "#compdef"*) ;; *) return 0 ;; esac
  if [ "$out" != "$(cat "$comp_dir/_$name" 2>/dev/null)" ]; then
    printf '%s\n' "$out" >"$comp_dir/_$name"
    say "completion: $name"
  fi
}
gen_completion mise mise completion zsh
gen_completion gh gh completion -s zsh # mise's release tarball ships none
gen_completion uv uv generate-shell-completion zsh
gen_completion uvx uvx --generate-shell-completion zsh
gen_completion bun env SHELL=zsh bun completions
gen_completion pnpm pnpm completion zsh
gen_completion just just --completions zsh
gen_completion fd fd --gen-completions zsh
gen_completion lefthook lefthook completion zsh
gen_completion gitleaks gitleaks completion zsh
gen_completion typst typst completions zsh
gen_completion yq yq completion zsh
gen_completion starship starship completions zsh
gen_completion rustup rustup completions zsh rustup
gen_completion cargo rustup completions zsh cargo
gen_completion cf cf complete zsh # Cloudflare's cf CLI
# Some tools have no generator but ship #compdef files next to the binary in
# their release tarball; copy them into fpath like gen_completion output.
# ship_completion <name> <tool> <path-relative-to-binary-dir>
ship_completion() {
  local name=$1 tool=$2 rel=$3 bin src
  command -v mise >/dev/null || return 0
  bin=$(cd "$HOME" && mise which "$tool" 2>/dev/null) || return 0
  src=$(dirname "$bin")/$rel
  [ -r "$src" ] || return 0
  if ! cmp -s "$src" "$comp_dir/_$name"; then
    cp "$src" "$comp_dir/_$name"
    say "completion: $name"
  fi
}
ship_completion yazi yazi completions/_yazi
ship_completion ya yazi completions/_ya
ship_completion sd sd completions/_sd
ship_completion bat bat autocomplete/bat.zsh
ship_completion watchexec watchexec completions/zsh
# mise's completions call out to `usage` at tab time; pinned like the other tools
USAGE_VERSION=6.12.1
if command -v mise >/dev/null && [ "$(cd "$HOME" && mise ls --global --no-header usage 2>/dev/null | awk '{print $2}')" != "$USAGE_VERSION" ]; then
  say "installing usage $USAGE_VERSION"
  (cd "$HOME" && mise use -g "usage@$USAGE_VERSION" >/dev/null) || echo "warning: could not install usage; mise completions won't work" >&2
fi
# .zshrc trusts the cached ~/.zcompdump for a day and only notices fpath string
# changes, not completions added or removed (apt/brew installs, deleted files), so
# always drop it; the next shell rebuilds it.
rm -f "$HOME"/.zcompdump*

# --- login shell ------------------------------------------------------------
if [ "$CHSH" = 1 ]; then
  zsh_path=$(command -v zsh)
  if [ "$(getent passwd "$USER" | cut -d: -f7)" != "$zsh_path" ]; then
    grep -qx "$zsh_path" /etc/shells || echo "$zsh_path" | sudo tee -a /etc/shells >/dev/null
    sudo chsh -s "$zsh_path" "$USER"
    say "login shell set to $zsh_path (takes effect on next login)"
  fi
fi

# first interactive start lets antidote clone the pinned plugins from .zsh_plugins.txt
say "warming up antidote plugins"
zsh -i -c exit >/dev/null 2>&1 || true
say "done"
