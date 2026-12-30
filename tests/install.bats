load assert

setup() {
  load helpers
  setup_env
  # a scratch HOME with a clone of this repo as its main checkout and one worktree
  export HOME=$BATS_TEST_TMPDIR/home
  mkdir -p "$HOME"
  repo=$HOME/projects/personal/dotfiles
  git clone -q "$BATS_TEST_DIRNAME/.." "$repo"
  repo=$(cd "$repo" && pwd -P)
  wt=$HOME/worktrees/personal/dotfiles/feat
  git -C "$repo" worktree add -q -b worktree-feat "$wt"
  wt=$(cd "$wt" && pwd -P)
  # stage the working-tree install.sh in both, so the test runs the code under test
  cp "$BATS_TEST_DIRNAME/../install.sh" "$repo/install.sh"
  cp "$BATS_TEST_DIRNAME/../install.sh" "$wt/install.sh"
}

@test "links go through ~/.dotfiles to the main checkout, even when run from a worktree" {
  run "$wt/install.sh" --link-only
  [ "$status" -eq 0 ]
  [ "$(readlink "$HOME/.dotfiles")" = "$repo" ]
  [ "$(readlink "$HOME/.zshrc")" = "$HOME/.dotfiles/.zshrc" ]
  [ "$(readlink "$HOME/.config/mise/config.toml")" = "$HOME/.dotfiles/.config/mise-global.toml" ]
  [ "$(readlink "$HOME/.config/herdr/config.toml")" = "$HOME/.dotfiles/.config/herdr/config.toml" ]
  [ "$(readlink "$HOME/.config/ghostty/config")" = "$HOME/.dotfiles/.config/ghostty/config" ]
  [ "$(readlink "$HOME/.config/yazi/yazi.toml")" = "$HOME/.dotfiles/.config/yazi/yazi.toml" ]
  [ "$(readlink "$HOME/.config/yazi/package.toml")" = "$HOME/.dotfiles/.config/yazi/package.toml" ]
  [ "$(readlink "$HOME/.config/atuin/config.toml")" = "$HOME/.dotfiles/.config/atuin/config.toml" ]
  [ -r "$HOME/.zshrc" ]
}

@test "--from-here backs ~ with the worktree, and a plain run switches back" {
  "$wt/install.sh" --link-only --from-here >/dev/null
  [ "$(readlink "$HOME/.dotfiles")" = "$wt" ]
  "$wt/install.sh" --link-only >/dev/null
  [ "$(readlink "$HOME/.dotfiles")" = "$repo" ]
}

@test "old direct links into a checkout are repointed through ~/.dotfiles" {
  ln -s "$wt/.gitconfig" "$HOME/.gitconfig"
  "$repo/install.sh" --link-only >/dev/null
  [ "$(readlink "$HOME/.gitconfig")" = "$HOME/.dotfiles/.gitconfig" ]
  [ ! -e "$HOME/.gitconfig.pre-dotfiles" ]
}

@test "a real file is backed up before linking" {
  echo mine >"$HOME/.zshenv"
  "$repo/install.sh" --link-only >/dev/null
  [ "$(cat "$HOME/.zshenv.pre-dotfiles")" = mine ]
}

@test "refuses when ~/.dotfiles is a real directory" {
  mkdir "$HOME/.dotfiles"
  run "$repo/install.sh" --link-only
  [ "$status" -eq 1 ]
  assert_output --partial "not a symlink"
}

@test "cleanup-worktrees skips the worktree ~/.dotfiles points at" {
  git -C "$wt" checkout -q -- install.sh # clean, so only the link guard can skip it
  mkdir -p "$FAKE_GH/dotfiles"
  head=$(git -C "$wt" rev-parse HEAD)
  printf '[{"headRefName":"worktree-feat","state":"MERGED","headRefOid":"%s"}]\n' "$head" >"$FAKE_GH/dotfiles/prs.json"
  ln -s "$wt" "$HOME/.dotfiles"
  run cleanup-worktrees.sh -n "$repo"
  assert_output --partial "~/.dotfiles points here"
  rm "$HOME/.dotfiles"
  run cleanup-worktrees.sh -n "$repo"
  assert_output --partial "would remove $wt"
}

@test "a machine's own dashlane dir gets only the groups it lacks" {
  mkdir -p "$HOME/.config/dashlane"
  echo 'MINE=1' >"$HOME/.config/dashlane/infra.env"
  "$repo/install.sh" --link-only >/dev/null
  [ ! -L "$HOME/.config/dashlane" ]
  [ ! -L "$HOME/.config/dashlane/infra.env" ]
  [ "$(cat "$HOME/.config/dashlane/infra.env")" = 'MINE=1' ]
  [ "$(readlink "$HOME/.config/dashlane/ghcr.env")" = "$HOME/.dotfiles/.config/dashlane/ghcr.env" ]
}

# local_id <key>: what ~/.gitconfig.local says
local_id() { git config --file "$HOME/.gitconfig.local" "$1"; }

@test "the identity in a replaced ~/.gitconfig moves to ~/.gitconfig.local" {
  printf '[user]\n\tname = Sam Doe\n\temail = sam@example.com\n' >"$HOME/.gitconfig"
  "$repo/install.sh" --link-only >/dev/null
  [ -L "$HOME/.gitconfig" ]
  [ "$(local_id user.name)" = "Sam Doe" ]
  [ "$(local_id user.email)" = sam@example.com ]
}

@test "an identity already in ~/.gitconfig.local is kept" {
  printf '[user]\n\tname = Old\n\temail = old@example.com\n' >"$HOME/.gitconfig"
  printf '[user]\n\tname = Mine\n\temail = mine@example.com\n' >"$HOME/.gitconfig.local"
  "$repo/install.sh" --link-only >/dev/null
  [ "$(local_id user.name)" = Mine ]
  [ "$(local_id user.email)" = mine@example.com ]
}

@test "with no identity it says so, and git refuses to commit" {
  run "$repo/install.sh" --link-only
  [ "$status" -eq 0 ]
  assert_output --partial "no user.email"
  [ ! -e "$HOME/.gitconfig.local" ]
  cp "$BATS_TEST_DIRNAME/../.gitconfig" "$BATS_TEST_TMPDIR/tracked"
  git init -q "$BATS_TEST_TMPDIR/r"
  GIT_CONFIG_GLOBAL=$BATS_TEST_TMPDIR/tracked run git -C "$BATS_TEST_TMPDIR/r" commit -q --allow-empty -m x
  [ "$status" -ne 0 ]
}
