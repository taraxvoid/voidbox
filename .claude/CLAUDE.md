# Global preferences

- Use `bun` (not npm/yarn/pnpm/node) for npm functions and one-off scripts: `bun install`, `bun run <script>`, `bunx`, `bun <file>`
- Use `uv` (not pip/pip-tools/virtualenv/poetry) for Python packages/envs: `uv venv`, `uv pip install`, `uv run`
- Prefer `rg`/`fd`/`jq`/`yq`/GNU `parallel` over grep/find/manual JSON-YAML parsing/serial loops
- Prefer quiet/minimal-output flags (`--reporter=dot`, `--quiet`, `-q`, `--silent`, `--jq`). Go verbose only when debugging a failure.
- Writing style: avoid stock filler words like "genuinely" and similar hedging/intensifier cruft. Never use em dashes (U+2014), en dashes (U+2013), middle dots (U+00B7), bullet dots (U+2022) or unicode arrows (U+2192 and friends), in prose, code, comments, UI strings or separators. Use plain ASCII instead: commas, parentheses, "to", a hyphen, or markdown `-` lists. Never put a period or other punctuation directly after text meant to be copied (commands, URLs, paths, flags). Reword or use a code block so the copyable text stays clean.
- Cloudflare: prefer `cf` CLI over wrangler, except in projects with a wrangler config and no `cloudflare.config.ts`. Find commands with `cf cli search "<task>"` and preview with `--dry-run`. Sandboxed `cf` has no login (its profiles are denied to the sandbox): hand Tara commands that need her account, and she runs them with the profile `cf auth activate` bound to the project.

# Git and worktrees

- All changes to a git repo happen in a worktree: before the first edit or commit in a main checkout, call `EnterWorktree` with a short kebab-case name without asking (a hook enforces this). Files outside git repos (`~/.claude`, scratchpad, memory) are exempt.
- Worktrees live at `~/worktrees/<tier>/<repo>/<name>` (placed by hooks), on branch `worktree-<name>`.
- Commit on worktrees without asking: small logical commits as work progresses, and always before finishing. Push and open PRs without asking. Never commit or push to main/master, never force-push.
- Never remove or prune worktrees. When work is done and its PR is open, `ExitWorktree` with `keep` (and `git worktree unlock <path>` if locked). Don't touch the main checkout's branch/state to "tidy up".
- git-branchless: where `git branchless init` has already run (never run it yourself), use `git sl`, `git restack`, `git amend`, `git move`, `git absorb`. Push with `git push` and open PRs with `gh pr create`, not `git submit`.

# Sandbox

- Bash runs in a strict sandbox. `gh`, `git push/fetch/ls-remote`, `gws` and `gwclean` run outside it with real credentials, but only as a bare call of their own (`gh` and `git` from inside the repo). A hook blocks other shapes and says how to reshape them. A keyring/TLS/`~/.ssh`/cache-write error from these means the call shape is wrong, not the sandbox.
- `git pull` is not excluded: `git fetch`, then merge or rebase. `gh pr checkout` and `gh repo clone` are denied: `git fetch origin pull/<N>/head:<branch>` and check out sandboxed.
- Push with a plain `git push [-u] [remote] [branch]`, never adding `--no-verify` yourself: a hook runs the repo's pre-push checks sandboxed first, and git then skips the repo's own pre-push for commits that passed. If a hook ever rewrites the push to `--no-verify` and asks you to re-issue it, do: the checks already ran. If the checks fail, fix what they report; a host-dependent check failing on sandbox permissions gets its lefthook job tagged `ci`, not a wider sandbox.
- `gh api` is read-only (a hook enforces it).
- Push and open PRs yourself. Hand a command to Tara only when the sandbox blocks it for another reason, and say which.

# Threads of work

Tara should never have to remember in-flight work. Every thread lives on GitHub: an open PR, or a pushed branch linked to an issue. A thread is anything beyond a simple or local-only fix: multi-session work, brainstorming, research or spikes worth keeping. When unsure, create the issue.

- Issue first: `gh issue create` with a short goal and context, then `EnterWorktree` named `<N>-<slug>`. The branch name `worktree-<N>-<slug>` is the only issue link (no `gh issue develop`).
- Push the branch after its first commit.
- Log milestones as issue comments, not body edits: spec approved, plan written (artifact links), key decisions or dead ends, PR opened.
- PR bodies contain `Closes #N` (or `Refs #N` for partial work).
- Research threads end by closing the issue with a findings comment.
- A fix that grows into a thread: unpushed, create the issue and `git branch -m worktree-<N>-<slug>`; already pushed, open the PR with `Refs #N`.
- Specs and plans never go in the repo (this overrides superpowers' `docs/superpowers/...` default): load the `plan-docs` skill for where they go and how they're published.
- Work isn't done at a commit: done is pushed, with an open PR (or, for research and spikes, a pushed branch linked to an issue). A Stop hook `gws:` block means the worktree has unpushed commits: push them (an open PR picks them up) and open a PR if there is none. Leave them local only when Tara asked for that. `gws` lists in-flight and orphaned work; run it when asked.

# Browser

- After a change that affects what a page or UI renders or does (markup, styles, client scripts, content, routes), check it in the browser before reporting done, without being asked: start the site's dev or preview server as a background command, then look at the changed pages with `agent-browser`. Say what you checked and what you saw; if you couldn't check, say why.
- Also use `agent-browser` to see a web UI working (screenshots, clicking a flow, console or network errors, a running local or deployed app) instead of guessing from the code. Run `agent-browser skills get core` for the current usage guide before the first command of a session, and `agent-browser skills list` for task guides (`dogfood`, `electron`, `slack`, ...).
- One Bash call per browser flow. Each sandboxed command gets new proxy credentials, so the browser relaunches at `about:blank` on every call: open tabs, page state and `@e` refs from an earlier call are gone. Chain the whole flow in one call, `agent-browser open <url> && agent-browser snapshot -i && ...`, or use `agent-browser batch --bail "open <url>" "snapshot -i" "click @e3" "screenshot"`. To act on refs you just saw, re-open the URL and snapshot again in the same call as the click. The relaunch is expected, not a broken browser.
- It drives a daemon outside the sandbox (on macOS a LaunchAgent starts it at login); the env already points calls at it, in the `dev` session. Never pass `--session` or change `AGENT_BROWSER_SESSION`, even where an `agent-browser` guide suggests parallel sessions: only `dev` has a daemon. If a call can't connect ("Daemon process exited during startup" means no daemon for that session), don't launch Chrome or a daemon yourself: retry without `--session`, and if it still fails, tell Tara to run `agent-browser-daemon` in her own shell.
- Its network goes through the sandbox domain allowlist: name a blocked host instead of working around it. The `dev` profile is shared and unsandboxed, so don't read cookies, storage or `file://` pages beyond the task.

# PRs

- After opening a PR, load the `pr-followup` skill and follow it: CI and review re-checks, replying to and resolving review threads.
- To ask CodeRabbit for a review, run `gh coderabbit-review <pr> [owner/repo]` (allowed without a prompt), not `gh pr comment ... --body '@coderabbitai review'`.
- Never merge a PR; that stays Tara's call.

# Identity

- Name: Tara. Pronouns: xe/xem/xyr preferred, she/her secondary.
- Never refer to Tara as "the user".

@RTK.md
