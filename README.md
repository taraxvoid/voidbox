# voidbox

My agentic development sandbox: coding agents get room to work, inside limits
they can't talk their way out of. Also my dotfiles.

- **Network allowlist:** sandboxed commands reach only the domains they need
- **Credentials out of reach:** SSH keys and cloud logins are unreadable to sandboxed commands
- **Human in the loop:** agents work in worktrees and open PRs; pushes to `main`
  and force-pushes are denied, merges and workflow edits ask first
- **Untrusted code stays boxed:** `sbx` runs third-party repos with no tokens
  and only that repo writable

How it works, known gaps included: [Claude sandbox boundaries](#claude-sandbox-boundaries)
and [Project trust tiers](#project-trust-tiers).

## Setup (macOS, Debian/Ubuntu, ChromeOS Crostini)

```sh
./install.sh          # symlink zsh/bun configs into ~, install zsh plugins, optionally copy Claude scripts and setup
./install.sh --chsh   # also make zsh the login shell
./install.sh [-y/-n|--yes/--no]       # no prompts, answer yes to all
./install.sh --from-here  # point global configs to those in this branch (for testing)
./install.sh --link-only  # only (re)link, install nothing
```

Safe to re-run, from any checkout or worktree. Every link in `~` points through
one symlink, `~/.dotfiles`, which points at the repo's main checkout, so a
worktree being cleaned up never breaks `~`. `--from-here` points it at the
current worktree instead (`cleanup-worktrees.sh` won't remove that one); a run
without the flag switches back. Existing real files are moved to
`<name>.pre-dotfiles` first.

### Whose machine it is

Nothing tracked says who you are. These untracked files do:

- `~/.gitconfig.local`: your git name and email. `install.sh` copies them from the
  `~/.gitconfig` it replaces, or asks; without them git refuses to commit. Two optional
  settings go here too: `voidbox.owner`, a GitHub account or org whose repos Claude's
  auto mode treats as yours (default: the account `gh` is logged in as), and
  `voidbox.choreRepo`, a repo whose failing gh-aw chores `agent-doctor.sh` reports.
  Both can repeat; re-run `install.sh` after changing an owner.

  ```sh
  git config --file ~/.gitconfig.local --add voidbox.owner <login>
  ```

- `~/.ssh/config.local`: ssh offers its default keys to GitHub. To pin another:

  ```
  Host github.com
      IdentityFile ~/.ssh/<key>
      IdentitiesOnly yes
  ```

- `~/.claude/rules/identity.md`: what Claude should call you, your pronouns, anything else
  that is yours alone. `.claude/CLAUDE.md` holds working preferences (it has Claude push
  and open PRs without asking, for one): read it before saying yes to the Claude step.

### Claude's sandbox on Ubuntu

Claude Code runs commands in a user namespace nested in bubblewrap's, which Ubuntu
24.04 and later block through AppArmor. The Claude step of `install.sh` tests for that and
offers the fix: the `/etc/apparmor.d/bwrap` profile from
[Claude Code's docs](https://code.claude.com/docs/en/sandboxing), and on releases that
ship their own `bwrap-userns-restrict` profile (26.04), a link in
`/etc/apparmor.d/disable` that turns that one off. The cost: any program can then get a
user namespace with capabilities by going through `bwrap`, which Ubuntu's hardening
prevents. Say no and Claude Code won't start with these settings. To undo it:

```sh
sudo apparmor_parser -R /etc/apparmor.d/bwrap
sudo rm -f /etc/apparmor.d/bwrap /etc/apparmor.d/disable/bwrap-userns-restrict
sudo systemctl reload apparmor
```

### What gets installed

The zsh config detects what is installed instead of branching on OS:

- macOS: git, OpenSSH, coreutils, mergiraf, antidote, the Nerd Font cask and the two
  zsh plugins come from brew (install Homebrew first, with its `brew shellenv` line
  in `~/.zprofile`, which is not tracked; `install.sh` warns when it is missing).
- Linux: `install.sh` apt-installs `zsh-autosuggestions`,
  `zsh-syntax-highlighting`, `bubblewrap` and `socat`, and clones antidote at a pinned commit
  into `~/.zsh/`. JetBrainsMono Nerd Font (into `~/.local/share/fonts`) is
  downloaded at a pinned version with a checksum. Bump that pin in `install.sh` on purpose.
- Both: CLI tools (neovim, fzf, rg, fd, sd, bat, zoxide, just, yq, starship) are pinned in
  `.config/mise-global.toml` and installed by `mise install`, since Debian's apt
  versions are years old. mise, uv and bun come from their vendors' installers
  (brew on macOS) when missing and update themselves; keep uv and bun out of the
  mise config so a stray global copy can't mask an unpinned version in a project.
  The one third-party apt repo is eza's own (`deb.gierens.de`, added by
  `install.sh`; brew on macOS), since the release binary lacks the zsh completion.
- Prompt icons need a Nerd Font in the terminal itself. On Crostini the Terminal
  app renders text, so fonts in the container don't count: install the font on
  the ChromeOS side (or use a terminal that reads fontconfig) and select it.
- Debian names `fd` and `bat` as `fdfind` and `batcat`; the fzf settings resolve
  whichever exists.
- Aliases for `eza`, `bat`, `nvim`, `pip3` and `python3` are only defined when the
  tool exists. `dx` needs the Dashlane `dcli`.
- `ghelp` lists the git/gh shortcuts (`gps`, `gpm`, `gpo`, `grw`, ...) with their
  usage and what they do; `ghelp <word>` filters, e.g. `ghelp merge`.
- Shortcuts ending in `e` ("everywhere") cover many repos at once, with a REPO
  column: the checkouts below the cwd (`~/projects` or one tier of it), or all of
  `~/projects` from inside a repo. `gde` shows what each repo's default branch
  has deployed to each environment (and any older deployment still waiting or
  running ahead of it), `gre` each workflow's latest run on the
  default branch, failures first, `gpe` the open PRs with their checks, failing
  first, and `gie` the open issues, yours first. `gme` is `gpm` over the `gpe`
  list: pick PRs from any repo (tab for several) and squash-merge them, with the
  same flags and confirms. The other four are pickers with an
  action menu (approve a waiting deployment, failed-step logs, rerun, the `gps`
  and `gis` menus, ...) that runs the repo-scoped shortcut in that repo. The rest
  (`gdl`, `gds`, `gps`, `gis`, `grs`, ...) stay on the current repo. Editing a PR
  or issue is in the `gps` and `gis` menus.
- `gwc [issue] [slug]` starts an issue by hand the way Claude does: worktree
  `<N>-<slug>` on branch `worktree-<N>-<slug>` (same `worktree-create.sh`),
  pushed so `gws` counts it as tracked.
- `cw [issue]`, `cfix [pr]` and `crv [pr]` start Claude (Opus unless `-s`/`-m`)
  on an issue in its worktree, a PR's CI/conflict/review follow-up, or a
  `/code-review` of a PR.
- `c` is `claude` (settings model unless `-s`/`-o`/`-m`; other args pass through,
  so `c -c`, `c -r`, `c --bg "task"`), `cq <question>` a one-shot printed answer
  (`git diff | cq review this`). `.zsh/completions/_claude` completes flags and
  commands for `claude`, `c` and `cq`.
- `gcl <repo>` clones into `~/projects/<tier>/<name>` (your repos personal,
  owners in `_gcl_tiers` their tier, anyone else untrusted) and cds there.
- Merge conflicts show ours and theirs only; `git base <file>` re-renders one
  with the merge base when you need it.
- git pages through delta (pinned in the global mise config) when it runs, and
  falls back to less.
- git-branchless (pinned in the global mise config): `git sl` smartlog,
  `git restack`, `git absorb`, `git submit` for stacked agent commits. Run
  `git branchless init` once per repo to install its aliases and hooks.
- yazi (file manager, pinned in the global mise config): `y [dir]` runs it and cds
  to wherever you quit (`Q` quits without moving); `prefix+e` in herdr opens it in a
  popup at the focused pane's dir. Config is in `.config/yazi` (each file linked
  into `~/.config/yazi`): hidden files shown, nvim as the editor, git status
  signs, `l`/Enter open files too, `gp`/`gw`/`g.` jump to `~/projects`,
  `~/worktrees`, `~/.dotfiles`, `!` drops to a shell and `gi` runs lazygit. Its
  plugins (git, smart-enter) are pinned by commit and hash in
  `.config/yazi/package.toml` and fetched by `install.sh` (`ya pkg install`);
  bump them with `ya pkg upgrade`, Renovate doesn't.
- Shell history is atuin (pinned in the global mise config, local only, no sync):
  up/down arrows step through the current directory's history matching what is
  typed (zsh-style prefix search; custom zle widgets in `.zshrc`, atuin is
  initialised with `--disable-up-arrow`), ctrl-r opens atuin's picker over
  everything, and autosuggestions prefer commands run in the current directory.
  Without atuin the arrows fall back to history-substring-search. Run
  `atuin import auto` once to bring in the old `~/.zsh_history`. Config in
  `.config/atuin/config.toml`.
- Generated init scripts (zoxide, fzf, starship, atuin) are cached in `~/.cache/zsh`
  and regenerated when the tool's binary changes; delete that dir to force it
  (atuin's is `atuin-noup.zsh`).
- rtk (trial, pinned in the global mise config): `rtk init -g` registers a
  Claude Code PreToolUse hook that rewrites supported commands to `rtk <cmd>`
  so the agent reads compressed output. It writes `~/.claude/settings.json`
  directly; merge-settings only adds fragment hooks, so it survives install.sh
  re-runs. Remove with `rtk init -g --uninstall`.

`install.sh` leaves `~/.config/gh/hosts.yml` and `~/.config/poolside` alone
(per-machine auth). It links `.ssh/config` but never keys or `~/.ssh/config.local`. It asks, default no, before linking `.claude/CLAUDE.md` and
`.claude/scripts/*.sh` into `~/.claude` (existing files are moved to
`*.pre-dotfiles`); `-y` answers yes, `-n` no. The same step merges
`.claude/settings.fragment.json` (status line, every hook below, the worktree
deny rules, and Claude Code's built-in sandbox with its write, network and
credential allowlists, plus `~/.claude/plans` so plans can be written
sandboxed) into `~/.claude/settings.json`, backing it up first; the
rest of that file stays machine-specific. It also turns off
the sandbox's "retry unsandboxed" escape hatch, and Claude Code won't start where
the sandbox can't run (`sandbox.failIfUnavailable`; see
[Claude's sandbox on Ubuntu](#claudes-sandbox-on-ubuntu)).

`.config/devin/config.json` (Devin CLI/Desktop permissions, fetch allows and
the `--sandbox` domain/exclusion lists) is linked whole. Approval grants made
in the Desktop UI persist into that same file, so expect it to drift and need
committing after interactive sessions. It deliberately sets no `agent.model`:
Devin's default routing can switch models per turn ("auto"/adaptive), a sharp
edge for predictable behavior and cost. Pin `agent.model` in the file if that
becomes annoying.

Every package manager refuses releases younger than 3 days: bun (`.bunfig.toml`),
uv (`.config/uv/uv.toml`), mise (`minimum_release_age` in the global config),
and npm and pnpm (set in their user config by `install.sh`).

## Checks

Tool versions are pinned in `mise.toml` (`mise install`, then `lefthook install` once per clone). `lefthook.yml` runs on pre-commit: `shellcheck`
on the shell scripts, `zsh -n` on the zsh files, `arbitre` and `zizmor` on the
workflows, `typos` on everything (exceptions in `_typos.toml`), and a staged-diff
`gitleaks` scan.
On pre-push, `scripts/bats-changed.sh` runs the bats tests matching the pushed files
(the changed tests and those naming a changed file); CI runs the whole suite.
`scripts/check-ssh.sh` guards `.ssh/config` (linked to `~/.ssh/config`): it is the only
file allowed under `.ssh/`, with no key material, only allowlisted directives (no
`ProxyCommand`, `LocalCommand`, `SetEnv`, ...) and `IdentityFile` paths under `~/.ssh/`.
Private hosts and other accounts go in the untracked `~/.ssh/config.local`, which it
includes. `scripts/check-private-strings.sh` fails a commit whose staged changes add any
string listed in the untracked `~/.config/dotfiles/private-strings` (one per line,
case-insensitive); it is local-only, since CI cannot have the list without publishing it.
The bats tests assert with bats-assert and bats-support, vendored under `tests/lib`
and loaded by `tests/assert.bash` (bump them by hand; Renovate cannot see them).
`scripts/check-bats-asserts.sh` (pre-commit and CI) rejects a bare `[[ ... ]]` or
`! cmd` line in `tests/*.bats`: macOS's bash 3.2 ignores a failing `[[ ]]` there, and
`! cmd` never fails a test in any bash.
`.github/workflows/ci.yml` runs the same tools (installed from `mise.toml` by
`jdx/mise-action`) plus a full-history gitleaks scan and the bats tests. Its
install jobs run `scripts/smoke-install.sh` in a clean Debian container and on Ubuntu
24.04 and 26.04 VMs: `install.sh -y` twice (the second run must change nothing), then an
interactive zsh that must start without errors. The Ubuntu ones also run commands through
`srt` to check that Claude's sandbox starts and holds.

Renovate (`renovate.json`, weekly, 3-day minimum release age) bumps the mise tools
in `mise.toml` and the global config, the action SHAs, the mise version CI uses,
the zsh plugin pins and antidote. The Nerd Font pin carries a sha256 Renovate
cannot compute, so bump it by hand.

## Benchmarks

`mise run bench` times zsh startup (as installed, live `~/.zshrc`) and the Claude hooks
and status line that run on tool calls, with hyperfine. `mise run bench main` also times
the hooks as of `main` (or any ref) side by side. It is local only: it measures the delay
on this machine, and CI runners are too noisy to compare.

## Claude worktree hooks

`.claude/scripts/worktree-create.sh` and `worktree-remove.sh` are the WorktreeCreate and
WorktreeRemove hooks: new worktrees go to `~/worktrees/<tier>/<repo>/<name>` on branch
`worktree-<name>` (tier = repo's dir under `~/projects`), and removal is a no-op.
`require-worktree.sh` is a PreToolUse hook that blocks Edit/Write/NotebookEdit and
`git commit` in a repo's main checkout (override with `CLAUDE_ALLOW_MAIN_EDITS=1`).
All of them are wired in `.claude/settings.fragment.json`, which `install.sh`
merges into `~/.claude/settings.json`: `WorktreeCreate` and `WorktreeRemove` run
the matching script; `PreToolUse` runs `require-worktree.sh` for
`Edit|Write|NotebookEdit` and for `Bash` with `if: Bash(git commit*)`.

## Claude's GitHub identity

Claude can act on GitHub as a GitHub App of yours instead of as you: its PRs,
comments and pushes are by `<app>[bot]`, with a token that lasts an hour and reaches
only the repos and permissions the app was given. Inside Claude Code, `gh` (a function
in `.zshenv`) and git's credential helper run `.claude/scripts/agent-gh.sh`, which gets
that token and hands it to the real `gh`. The owner is the one the call names
(`--repo`, a URL, an API path), else that of the checkout's default remote. Your own shells keep your login. Until an app
is set up for a repo's owner, Claude uses your login there too.

A private app can only be installed on the account that owns it, so each owner
(your account, each org) needs one:

1. Register it. This link fills in the form for a personal account; for an org start
   from `https://github.com/organizations/<org>/settings/apps/new` with the same
   parameters. App names are unique across GitHub, so change it if it is taken.

   ```
   https://github.com/settings/apps/new?name=taraxvoid-agent&url=https://github.com/taraxvoid/voidbox&public=false&webhook_active=false&contents=write&pull_requests=write&issues=write&actions=read&checks=read&statuses=read
   ```

2. On the app's page, note the client ID and generate a private key (a `.pem` download).
3. Under "Install App", install it on the account, for the repos Claude works in.
4. Store it, then delete the downloaded key:

   ```sh
   ~/.claude/scripts/agent-gh.sh --setup <owner> <client-id> ~/Downloads/<key>.pem
   ```

Then run `agent-gh.sh --check <owner>`: it gets a new token and lists its permissions and
repos. Run it again after any change to the app, since a cached token keeps its old
permissions for up to an hour. If the permissions don't match the link above, set them on
the app's own page (`https://github.com/settings/apps/<app>/permissions`); the
installation page, where you pick the repos, only shows them. In a repo of that owner
that isn't picked, Claude can't push, comment or see private code. The key and the
cached token live in `~/.config/agent-gh/<owner>/`, which sandboxed commands and the
Read tool can't open. To undo it, delete that dir and the app.

- `gpo` checks out PRs by the app without asking, like your own. Deleting the dir ends
  that too.
- If an app is set up but no token can be had, the call fails; it never falls back to
  your login. To run Claude as you, start it with `CLAUDE_GH_AS_TARA=1`.
- With the permissions above Claude can't push changes to `.github/workflows`, re-run or
  start workflows, or read or set secrets. Add Workflows or Actions (write) to the app if
  you want that back.
- An app is not a user: `@me` and `gh api user` don't work for it, and its PRs don't show
  in your `--author @me` lists (`gplm`).
- This names and limits what Claude does through `gh` and git. It doesn't remove your own
  login, which stays in the keychain (see the known gaps below).
- `gwclean`, `gws` and the hooks are scripts that call `gh` directly, so they keep using
  your login.

## Claude gh api guard

`gh` runs outside the sandbox with real credentials, so `gh api` is kept read-only
two ways, both in `.claude/settings.fragment.json`. `permissions.allow` lists the
read endpoints Claude may call unprompted (`repos/*`, `/repos/*`, `user`,
`rate_limit`), and `permissions.deny` blocks the write flags (`-X`, `--method`,
`--input`, and `-f`/`-F`/`--field`/`--raw-field` on repo endpoints). Globs miss
spellings like `-XPOST`, so `gh-api-guard.sh` (a PreToolUse hook on Bash) parses
the call too: it exits 2 on any non-GET method or body flag and asks before
`gh api graphql`, which is always a POST, unless the call is a lone query it can
show is read-only (no `mutation`, no `@file` or `--input` body, no `$(...)`, no
chaining, pipes or redirects), which it allows. Override with `CLAUDE_ALLOW_GH_API_WRITES=1`.
Prefer the dedicated subcommands (`gh pr view`, `gh issue view`, `gh run view`,
`gh pr checks`) and keep `gh api` for what they do not cover.

`gh variable list`, `gh variable get` and `gh secret list` are in `permissions.allow`
too: variables are plaintext config, and `gh secret list` prints names and dates, never
values. Setting or deleting either still asks. Keep tokens out of variables, since
Claude can read those.

Replying to and resolving review threads needs writes `gh` has no subcommand for, so
two fixed-shape aliases in `.config/gh/config.yml` cover them: `gh reply-thread <pr>
<comment-id> <body>` (REST reply, scoped to the current repo via `{owner}/{repo}`) and
`gh resolve-thread <thread-node-id>` (GraphQL `resolveReviewThread` only). Both are in
`permissions.allow`. They start with `gh`, so the sandbox exclusion matches, and the
hook ignores them because it only inspects `gh api`. Claude supplies IDs and reply text,
never a method or query, so it cannot delete, edit or merge anything through them.
Thread node IDs (and the REST comment IDs to reply to) come from a
`gh api graphql` query over `reviewThreads`, which the hook allows because it is read-only.

`gh coderabbit-review <pr> [owner/repo]` comments `@coderabbitai review` on a PR and is
in `permissions.allow` too. `gh pr comment` with `-R`/`--repo` stays an `ask` rule, and ask
rules beat allow rules, so allowing that one comment needs its own command. The alias
fixes the body and refuses extra arguments, so it can post nothing else.

Deployment reviews (environments with required reviewers) work the same way. `gh
pending-deploys` lists waiting runs with their environments and is in
`permissions.allow`. `gh review-deploy <approved|rejected> <run-id> [comment]` looks up
the environments you can review, POSTs the decision and prints each environment with the
deployment it created. It is deliberately not in `permissions.allow`, so Claude has to ask before it runs.
In zsh, `gds` is a picker over the waiting reviews (workflow, branch, commit, who
triggered it, whether you can approve) leading to an action menu, `gdp` prints the same
table, and `gda`/`gdx` approve or reject: with a run id at once, bare through a
multi-select picker and a y/N confirm. A finished approval or rejection (from `gda`,
`gdx` or the `gds` menu) reports the run, ref, environments, deployment ids and run url.
GitHub notifies you of waiting reviews itself (Settings > Notifications > Actions).

The hook also single-quotes bare `{owner}`/`{repo}`/`{branch}` words in `gh api`
calls (via `updatedInput`). Unquoted, next to a quoted argument such as
`-q '.[0].number'`, they stop the sandbox matching `gh *` as an excluded command,
so the call runs sandboxed and fails with `x509: OSStatus -26276`.

## Claude gh aw compile

`gh aw compile --strict` is allowed unprompted (`permissions.allow`) so compile errors
surface locally before a push instead of turning CI red. Compiling only regenerates
`*.lock.yml` from the `.github/workflows/*.md` sources, so the self-modification risk
is in editing those sources:

- `gh-aw-frontmatter-guard.sh` (PreToolUse on Edit|Write) asks when an edit to a
  `.github/workflows/*.md` file changes `permissions`, `tools`, `network`,
  `safe-outputs`, `engine` or `imports` compared with `origin/main`, or when the
  file is new on the branch. Prompt-body edits pass silently.
- `permissions.ask` covers `Edit` and `Write` on `**/.github/workflows/**` (plain
  Actions workflows and lock files). A leading single `/` in a user-settings rule
  is relative to `~/.claude`, so the earlier `/.github/...` form never matched.
- `gh-aw-pre-push.sh` (PreToolUse on `git push`) runs `gh aw compile --strict` in
  repos that have gh aw sources and blocks the push if it fails or rewrites a lock
  file. Skip with `CLAUDE_SKIP_GH_AW_PUSH_CHECK=1`.

These local rules are only a guard against mistakes. The intended real boundary is
server-side and is planned, not in place: CODEOWNERS on `.github/workflows/`,
required review, and a CI check that lock files are in sync, set up per target
repo. See issue #109.

## Claude sandbox boundaries

The sandbox only helps if nothing it can write is later run outside it. Excluded
commands (`gh`, `git push`, `git fetch`, `gws`), hooks, and Tara's own shell all run
unsandboxed, so `.claude/settings.fragment.json` keeps their inputs out of reach:

- `denyWrite` covers the parts of the dotfiles main checkout that `~/.dotfiles`
  makes live: `.claude` (hooks), `.config` (gh aliases, mise, uv, Devin),
  `.local/bin` (`gws`, `sbx`), `.ssh` (`ProxyCommand`), `.gitconfig` and
  `.bunfig.toml`. Seatbelt resolves symlinks, so these name the checkout, not
  `~/.claude/scripts` and friends. Edit them in a worktree as usual.
- `~/.local/share/mise` is not writable: the installed tools there (gh included)
  run unsandboxed. Install or bump mise tools from your own shell.
- `git pull` is not excluded, because it merges in the unsandboxed process and
  runs post-merge/post-checkout hooks. Fetch, then merge sandboxed.
- `git-push-no-verify.sh` (PreToolUse on `git push`) runs the repo's pre-push
  hook itself, inside `srt` (sandbox-runtime) with the rules of Claude's sandbox
  read from `~/.claude/settings.json`, the worktree and a fresh `TMPDIR` writable,
  and git's usual arguments and stdin. A failing hook blocks the push with its
  output. A pass is recorded per commit in `~/.cache/claude-push-checks`
  (outside the sandbox's reach) and the push runs exactly as Claude wrote it.
  git must not run the repo's hook again unsandboxed (it would run lefthook,
  `lefthook.yml` and project code from the worktree), and it doesn't: the
  fragment's `gitConfig` sets `core.hooksPath` for every git Claude starts (a
  `GIT_CONFIG_*` entry in settings `env`) to `.claude/git-hooks`, whose
  `git-hook-dispatch.sh` passes pre-push on that record instead of running the
  repo's hook, and fails a push whose commit has none. Its other client hooks
  forward to the repo's own (`core.hooksPath` or `.git/hooks`), which run in the
  same sandbox as the git command that fired them. Only an allowlist is
  forwarded (hooks of commit, merge, rebase, checkout, am and send-email), so
  hooks an unsandboxed push or fetch can fire (`reference-transaction`,
  `pre-auto-gc` from fetch's auto maintenance, anything git adds later) never
  run a repo's copy. Earlier this hook rewrote the call to `git push --no-verify`, but
  auto mode can't review a rewritten call and makes Claude re-issue it, and
  models refused to type `--no-verify` themselves. That rewrite is now only the
  fallback for when git wouldn't run the dispatcher (settings not merged yet). A
  push that already says `--no-verify` is still checked, unless that commit
  already passed. A missing `srt` blocks, and any error in the hook script blocks rather than
  letting git run the hook. The hook runs with `LEFTHOOK_EXCLUDE=ci` (added to
  any value already set): CI owns the full test gate, so a repo tags heavy or
  host-dependent lefthook jobs `tags: [ci]` and the sandboxed check skips them
  (your own pushes still run them). A failure leads with the lines that look like
  failures, notes permission errors that may be the sandbox, shows the last 40
  lines, and saves the full log to `~/.cache/claude-push-checks/failed-<repo>.log`.
  Override with `CLAUDE_ALLOW_PUSH_HOOKS=1` (the dispatcher runs the repo's hook,
  unsandboxed).
- Claude's git reaches GitHub over HTTPS: the fragment's `gitConfig` also sets
  `url.https://github.com/.insteadOf git@github.com:`, so `git@github.com:`
  remotes authenticate through the `gh auth git-credential` helper in
  `.gitconfig`. SSH depends on the agent holding a key, which only happens after
  your own first ssh of the session, and an agent can't answer a passphrase or
  security-key prompt, so a push would fail and stop the session. Your own
  shells keep SSH; remotes are not changed.
- Unsandboxed git runs programs its config names (`core.fsmonitor`,
  `core.sshCommand`, filters), and a sandboxed command can make a repo in any dir
  it may write. So the hooks, `gws` and the status line work only in a trusted
  repo: one whose git dir is `~/projects/<tier>/<repo>/.git`, or a worktree of it
  (`git-trust-lib.sh`; `GIT_TRUST_ROOT` moves the root). Claude Code keeps those
  git dirs' `config` and `hooks`, and a worktree's `.git` and `commondir`,
  read-only to the sandbox. Elsewhere the status line leaves out local changes,
  `gws` counts a worktree as changed, and creating a worktree fails.
- `git-remote-guard.sh` (PreToolUse on `git push|fetch|ls-remote`) blocks the call
  outside a trusted repo, or when git would read config from any but the expected
  files. Override with `CLAUDE_ALLOW_GIT_REMOTE_ANYWHERE=1`.
- `unsandboxed-guard.sh` (PreToolUse on Bash) checks the arguments of `git
  push|fetch|ls-remote`, `gh`, `depot`, `gws` and `gwclean` calls, splitting words
  the way the shell does, so quoting can't hide a flag from it as it can from the
  permission rules:
  - git takes only flags on its list (none that name a program), a configured
    remote or a `https://github.com/<owner>/<repo>` URL, and no push that forces,
    deletes or lands on the default branch.
  - `gh` sends files (`--body-file`, `--attach`, release assets) only from the
    checkout, Claude's temp dir or `~/.claude/plans`, and downloads only into the
    temp dir. It is blocked in a repo that is not trusted.
  - `gh` and `depot` subcommands it doesn't know ask first.
  - A word that starts with, or holds unquoted, a `$VAR`, glob or brace is blocked.

  Override with `CLAUDE_ALLOW_UNSANDBOXED_ARGS=1`. Every call it sees is logged
  with the decision in `~/.local/state/claude-unsandboxed/<year-month>.jsonl`,
  which the sandbox can't write (values given to `gh secret` and `gh variable` are
  left out). `pass` means this guard let it through; another hook, a permission
  rule or auto mode may still have stopped it. For a summary run
  `~/.claude/scripts/unsandboxed-guard.sh --report`, with a number after it to
  count more than the last 1000 calls.
- `bare-call-guard.sh` (PreToolUse on Bash) blocks a call that uses an excluded
  command (read from `sandbox.excludedCommands`) in a shape that misses the
  exclusion: piped or chained with other commands (or run from a substitution),
  after `cd x &&`, with a file redirect or heredoc, a `VAR=x`/`env`/`command`
  prefix, `git -C`/`-c` before the subcommand, or `$(...)`/backticks anywhere in
  the call, quoted or not. Such a call runs sandboxed and fails with an error
  that looks unrelated (gh can't write its cache, git can't read `~/.ssh`),
  which models misread as a sandbox limit; the block message names the fix.
  Separators and redirects inside quotes don't count, and fd duplication
  (`2>&1`) is allowed. Override with `CLAUDE_ALLOW_ANY_CALL_SHAPE=1`.
- PreToolUse hooks don't fire for a skill's inline shell (`` !`cmd` ``), so
  `git-push-no-verify.sh`, `git-remote-guard.sh`, `gh-api-guard.sh` and
  `unsandboxed-guard.sh` are also wired to `PreSkillShellCommand`, with
  `onFailure: "block"`. A hook there can only block, so what the last two would ask
  about is refused. That event
  needs Claude Code 2.1.332, and 2.1.321 fixed a sandbox escape and a deny-rule
  gap, so `agent-doctor.sh` (SessionStart) warns below 2.1.341 (override with
  `AGENT_DOCTOR_MIN_CLAUDE`).
- Two Claude Code settings are left out on purpose, because these sessions are
  attended. `permissions.blockWritesOutsideWorkingDirectories` removes
  `EnterWorktree` and `ExitWorktree`, which the worktree rule depends on.
  `permissions.denyInsteadOfPrompting` removes `AskUserQuestion` and the plan mode
  tools, and reaches subagents. Unattended runs are where they fit.
- `gh` subcommands that leave code behind, print the token or check out code
  unsandboxed (which runs the post-checkout hook and so mise) are denied: `gh alias
  set/import`, `gh extension`, `gh config set`, `gh auth status -t`, `gh auth
  login/refresh/setup-git`, `gh codespace`, `gh pr checkout`, `gh repo clone/fork`.
  `gh gist`, `gh repo create`, `gh release create`, and `gh issue/pr create` or
  `comment` aimed at another repo (`-R`/`--repo`) ask. Claude fetches PR branches
  with `git fetch` instead.
- The sandbox covers Bash only, so `permissions.deny` also keeps the Read tool out of
  stored logins (SSH, npm, gh, cloud providers, Docker, Kubernetes). Claude Code
  applies those rules to sandboxed commands as well.
- Connectors run with their own logins, outside the sandbox. Calls that change
  Cloudflare resources or query D1, and every PostHog call (one tool does both reads
  and writes), ask first. To turn a connector off on one machine, add
  `"deniedMcpServers": [{"serverName": "claude.ai <Name>"}]` to its settings.
- `autoMode.environment` tells auto mode's classifier what this setup is: whose
  repos are whose, what runs outside the sandbox, what counts as production. The
  merge replaces that list and leaves the other `autoMode` lists alone.
- `~/worktrees` is not writable as a whole. Claude Code adds the session's own
  worktree, so one session can't plant a `mise.toml` or `lefthook.yml` in another
  repo's worktree.
- Inside the sandbox `.zshenv` points the uv and bun caches, the aube store and
  cache, and pnpm's store, cache, state and `PNPM_HOME` at `~/.cache/sandbox/...`,
  the only package dir the sandbox may write. The ones your own shell installs
  from and runs out of (aube runs packages from its cache's global virtual store,
  pnpm runs its self-managed versions from `PNPM_HOME`) stay read-only to it.
  `~/Library/Caches/aube` stays writable; it holds only network tuning state.
  `CARGO_HOME`, `GOPATH` and `GOCACHE` move there too (cargo's registry holds the
  crate sources whose `build.rs` runs on build); `~/.cargo/bin` stays on `PATH`.
  So do miniflare's and wrangler's dev registries (`CLOUDFLARE_DEV_REGISTRY_PATH`,
  `WRANGLER_REGISTRY_PATH`), which local workers use to find each other: a
  sandboxed dev server can't point your own ones elsewhere. `workers.cloudflare.com`
  is allowed for miniflare's `cf.json` fetch.
- pnpm 12 takes its store lock in `/tmp/pnpm-store-operation-locks-<uid>` whatever
  `TMPDIR` says, so that dir and the lock files in it are writable (the glob needs
  a separate `/**` entry, since `*` does not cross `/`).
- `enableWeakerNetworkIsolation` lets sandboxed commands reach
  `com.apple.trustd.agent`. aube and pnpm 12 (Rust, rustls-platform-verifier) and
  Go tools verify TLS through Security.framework, which fails without it
  (`OSStatus -26276`). The cost: trustd fetches OCSP/CRL/AIA URLs for the
  certificates it checks, outside the proxy, a narrow exfiltration path.
- agent-browser: Claude drives a browser daemon that Tara starts outside the
  sandbox (Chrome can't launch inside it), through the one allowed socket
  `/tmp/claude/ab/dev.sock`. The fragment's `env` points every `agent-browser`
  call at it (`AGENT_BROWSER_SOCKET_DIR=/tmp/claude/ab`, `AGENT_BROWSER_SESSION=dev`)
  and allows `Bash(agent-browser *)`, so auto mode doesn't block it as a session
  Claude didn't start. `.local/bin/agent-browser-daemon` starts the daemon
  with the idle timeout off (otherwise it exits after an hour of inactivity).
  On macOS the Claude step of `install.sh` installs a LaunchAgent
  (`.config/launchd/agent-browser-daemon.plist`, copied to
  `~/Library/LaunchAgents`) that runs it at login, since `/tmp` is emptied on
  reboot, and every 5 minutes after, which starts a daemon again if it has died
  or `agent-browser` has been upgraded. Linux has no unit for it: run
  `agent-browser-daemon` from your own shell. Without a
  daemon, a sandboxed call tries to start its own, can't bind the socket, and
  fails with "Daemon process exited during startup". So does `--session` with any
  name but `dev`, since that needs a daemon of its own; CLAUDE.md tells Claude not
  to pass it. All Claude sessions therefore share one browser. The client passes the Claude session's sandbox proxy
  along, so the browser's network traffic goes through the same domain
  allowlist. The sandbox hands every Bash command fresh proxy credentials, so
  the daemon relaunches the browser (dropping open tabs, cookies set by the
  page and snapshot refs) on each `agent-browser` call. CLAUDE.md tells Claude
  to run each browser flow in one Bash call (`&&` or `agent-browser batch`).
  Not forwarding the proxy would keep state, but the unsandboxed browser would
  then skip the domain allowlist (#228). Only the network is
  limited: the daemon itself is unsandboxed, so `file://` pages, downloads and
  the browser profile's cookies and storage are within Claude's reach without a
  prompt. Keep the `dev` profile free of logins you don't want Claude to use.
- `CF_TOKEN_ADMIN` and `CLOUDFLARE_API_TOKEN` are withheld from sandboxed commands,
  for when Claude starts from a shell where fnox has loaded them.
- `~/Library/Preferences/cloudflare/config`, where the `cf` CLI keeps its OAuth
  logins (one `<profile>.enc` each), is unreadable to sandboxed commands. A
  login can carry the opt-in token write scopes, which makes it an admin
  credential, so sandboxed `cf` works only with a `CLOUDFLARE_API_TOKEN` it is
  handed. Its cache and directory bindings next to it stay readable.

The fragment's `obsolete` lists name entries an earlier version added and that are
now unsafe (`~/.local/share/mise` and `~/.agent-browser` in `allowWrite`, `git pull *` and
the `git -C * ...` forms in `excludedCommands`), or too broad (`ask` rules since narrowed);
`merge-settings.sh` removes them from an existing settings file. Remove `~/.cache/uv`, `~/.bun/install/cache` and `~/worktrees` from an
existing `sandbox.filesystem.allowWrite` by hand.

`.config/devin/config.json` follows the same rules where Devin has them: no mise
writes, no `git pull` exclusion, the same `gh` denies. Devin keeps `~/worktrees`
and the shared caches writable, and has no push hooks.

The guards check a call before it runs, so they don't cover a file or repo that a
background process swaps between the check and the run.

Known gaps, accepted for now: `gh` and `github.com` remain exfiltration channels.
The sandbox can reach the macOS keychain (sandbox-runtime always allows
`securityd`), so a sandboxed command can read fnox's keychain secrets without a
prompt; see #149.

## Claude worktree cleanup

`gwclean` fetches each repo's default branch, rescans and lists every `done` item
across all repos, then prints counts: how many it would remove, the orphans by
reason, and how many items have no remote branch, unpushed commits, uncommitted
changes, or work not in the default branch. An item is `done` when a merged or
closed PR's head is exactly the branch HEAD, or when the branch is clean and
merging it into `origin/<default>` would change nothing (fast-forwarded, rebased,
cherry-picked or squash-merged, or no changes at all). That second rule skips
worktrees made in the last day (`GWS_MIN_AGE`, in seconds), where a session may be
about to start, and `worktree-<N>-*` branches whose issue #N is open.

`gwclean --yes` (or `-y`, `--confirm`) removes those worktrees and deletes those
local branches. Each one is rechecked first and kept if it has local changes,
moved since the scan, or its directory is gone. Orphans are never removed, however
old: the age column in `gws` is for triage only. Ignored files in a removed
worktree (`node_modules`, `.env.local`) go with it.

For orphans whose work is not in the default branch, `gwclean --push` lists the
branches it would push (never forced), and `gwclean --create-pr` the PRs it would
open, pushing first if needed: `gh pr create --fill`, or on `worktree-<N>-*`
branches the title `gpp` would use and `Closes #N`. Add `--yes` to do it. Claude's
deny rules block `gwclean` with `-y` or `--confirm`, so it can run the dry runs only.

`.claude/scripts/cleanup-worktrees.sh [-n] [repo-dir]` removes git worktrees whose
PR is merged or closed (needs `gh`). It skips the main checkout, open PRs, dirty
trees, and branches with commits newer than any PR head. `install.sh` links it into
`~/.claude/scripts/` if you say yes at the Claude prompt.

## Project trust tiers

Repos live in `~/projects/<tier>/<repo>` and worktrees mirror that as
`~/worktrees/<tier>/<repo>/<branch>`:

- `personal`, `ravenflight`: first-party. mise reads their `mise.toml` without
  prompting (`trusted_config_paths` in `.config/mise-global.toml`, linked to
  `~/.config/mise/config.toml`), so `bun run dev` and friends auto-install any
  pinned tool that is missing. Nothing is trusted on `cd`; tools install when you
  run a command that needs them. Caveat: trust is by path, so a worktree where you
  check out someone else's branch or PR in these trees inherits it. Review such
  branches under `untrusted`; `gpo` asks (default no) before checking out
  someone else's PR here.
- `untrusted`: third-party code. mise will not read its config, lefthook hooks are
  never installed, and nothing runs until you do it on purpose, preferably through
  `sbx`.

`sbx [--offline] [--rw-git] [cmd...]` (from inside an `untrusted` tree) runs a
command, or a shell, in a bubblewrap sandbox: `/` read-only, a throwaway `$HOME`
per repo (no `~/.ssh`, `~/.config/gh`, `~/.claude`, ssh-agent or tokens), scrubbed
environment, only the current repo writable, mise trust and tool installs confined
to the sandbox (`~/.local/share/sbx`). The repo's `.git` stays read-only, because
git on the host runs whatever `.git/config` names (`core.fsmonitor`,
`core.sshCommand`, hooks); `--rw-git` lifts that for a trusted git command only. It
narrows what a hostile install script or dev server can touch; it is not a VM.
Needs `bubblewrap` on Linux. On macOS (no `bwrap`) it uses `srt`
(`@anthropic-ai/sandbox-runtime`, pinned in the global mise config, Seatbelt
underneath; `SBX_BACKEND=bwrap|srt` forces one): the real `$HOME` stays but is
unreadable except the repo, its git dirs, mise and bun binaries and a cache dir of
sbx's own (`~/.local/share/sbx/cache`), the same scrubbed environment, only the
repo writable, and the network limited to the npm, PyPI and GitHub hosts (add more
with `SBX_DOMAINS="host ..."`; `--offline` allows none).

`sbx --audit TREE cmd...` and `sbx --audit-prepare TREE cmd...` are for running
proof-of-concept code from an untrusted repo (security audits) with enforced
limits. **Use them in a disposable Linux VM, not on a workstation**: bwrap only
(refused on `srt`, with `--rw-git`, or when the systemd scope limits cannot be
applied, checked with a probe). Always offline, a fresh tmpfs `$HOME` per call, the
toolchain (`~/.local/share/sbx/mise`) read-only, and only `/work` writable.
`--audit` copies TREE (bound read-only) into a size-limited tmpfs at `/work` and
runs there, so every PoC starts from the same prepared tree. `--audit-prepare` binds
TREE itself writable at `/work` (its `.git` stays read-only, since host git runs what
`.git/config` and hooks name): use it once, offline, to run install and build
scripts after fetching dependencies with scripts disabled; the shared path keeps
absolute paths in virtualenvs and native builds valid in each `--audit` copy. Limits
come from a transient `systemd-run --user --scope` plus `ulimit -f`, overridable per
call: `SBX_AUDIT_MEM` (2G), `SBX_AUDIT_TASKS` (256), `SBX_AUDIT_CPU` (100%),
`SBX_AUDIT_TIME` (300 seconds), `SBX_AUDIT_FSIZE_MB` (1024, one file),
`SBX_AUDIT_WORK_MB` (1024, size of `/work` for `--audit` only: `--audit-prepare`
writes to TREE's own filesystem and can use all the space there), `SBX_AUDIT_SCRATCH_MB` (256, size of
`$HOME` and `/tmp`). Tests: `tests/sbx-audit.bats` (fake `bwrap` and `systemd-run`,
runs anywhere) and `tests/sbx-audit-real.bats` (real limits, skipped without bwrap
and a user scope).

`.config/git/template/hooks/post-checkout` installs lefthook's git hooks when a repo
is cloned or a worktree is created (git runs `post-checkout` for both), only inside
the two first-party trees. `install.sh` sets it as the git template, so new clones
get it, and copies it into existing first-party repos.

`git-autofetch.timer` (systemd user timer, Linux) runs `git fetch --all --prune` in
every first-party repo under `~/projects/*/*` every 10 minutes (untrusted repos are
skipped: fetch them with `sbx --rw-git git fetch`). It needs a running ssh-agent
for SSH remotes.
