# Claude Code global config

My global [Claude Code](https://claude.com/claude-code) settings, kept in a repo that is cloned to `~/.claude`.

## Setup

```bash
git clone <this-repo-url> ~/.claude
```

If `~/.claude` already exists, clone elsewhere and copy the tracked files over, or run `git init` in `~/.claude` and add this repo as `origin`.

If you copy files instead of cloning, keep the scripts executable. A hook that can't run is a non-blocking error, so a non-executable `readonly-bash.sh` silently turns the read-only restriction off:

```bash
chmod +x ~/.claude/hooks/*.sh && ~/.claude/hooks/test-readonly-bash.sh
```

The hook needs `jq`.

## What's tracked

The `.gitignore` is an allowlist: everything is ignored unless it is explicitly re-included. Tracked files:

- `settings.json`: global settings
- `agents/`: global subagents (see the table below)
- `hooks/`: hook scripts used by agents (`readonly-bash.sh` and its tests, see "Read-only agents"; `builtin-agent-context.sh`, which adds rules to the built-in `Explore` and `Plan`; `shared-rules-context.sh`, see `shared/`)
- `shared/`: rules shared by the main session and agents that skip CLAUDE.md (`scope.md`, `security.md`, and `nix.md`, which says when to load the `nix` skill)
- `output-styles/`: output styles (`orchestrator.md`)
- `skills/`: global skills: `/commit` commits the current branch or worktree and nothing else; `/commit-merge` does the same, then merges the branch into the main branch locally (fast-forward if it hasn't diverged, otherwise `--no-ff`), without pushing or pulling; `nix` tells agents how to work in Nix projects (running tools through the flake dev shell with `nix develop -c`, never `direnv exec`, and with `--no-write-lock-file` for read-only agents, git-tracked files, hashes, and safe NixOS builds without deploying); `/project-review [instructions]` runs an in-depth, read-only review of the whole project (security, bugs, reliability, performance, tests, dependencies, maintainability, cleanup, documentation improvements, and suggested features), fanning out to reviewer subagents on larger projects and verifying each finding before reporting it; the full report is written as a local HTML file outside the project and never published, and parts worth keeping can go to memory. Claude and the subagents make every commit through the `commit` skill; `/commit-merge` can only be started by you.
- `CLAUDE.md`: global instructions, loaded in every project and by subagents, whichever output style is active
- `.claude/CLAUDE.md`: instructions that apply only when working inside this repo, kept separate from the global file
- `.github/workflows/ci.yml`: CI that runs shellcheck, the hook tests, and schema validation of `settings.json`
- `.gitignore`, `README.md` and `LICENSE`

Transcripts, caches, session data and credentials (`projects/`, `remote/`, `sessions/`, `file-history/`, `.credentials.json`, etc.) are never committed.

## Orchestrator setup

The main session runs on Opus 5.5 as planner and reviewer. Subagents do the execution: Haiku 5.5 for lookups and fully specified mechanical steps, Sonnet 5.5 for everything that needs judgment. Fable 5.2 can take the main session's place when you select it (see below).

- `settings.json` sets `model` to Opus 5.5 and turns on the `Orchestrator` output style (`output-styles/orchestrator.md`). The style has Opus plan the work itself, delegate each step to the best-fitting subagent, coordinate the hand-offs between them, and review every result (reading the diff and rechecking verification) before reporting. It also lists standard sequences of agents for common tasks (bug, feature, dependency upgrade, security-sensitive change, performance, CI failure, git, docs).
- `agents/` holds the global subagents. Each agent's model, effort, turn limit (`maxTurns`), and any auto-compact window (`autoCompactWindow`) are set in its own frontmatter, which is the source of truth:

  | Agent | Model | Edits files | Use for |
  | --- | --- | --- | --- |
  | `worker` | Sonnet | yes | Default for well-scoped execution no specialist covers |
  | `worker-high` | Sonnet | yes | General tasks that need deeper reasoning |
  | `explorer` | Sonnet | no | Understanding how code works or where it lives |
  | `researcher` | Sonnet | no | External docs, APIs, versions |
  | `test-writer` | Sonnet | yes | Adding or updating tests |
  | `build-fixer` | Sonnet | yes | Build, type, lint, and CI failures |
  | `docs-writer` | Sonnet | yes | READMEs, guides, docstrings, changelogs |
  | `debugger` | Sonnet | yes | Root-causing bugs and failing tests |
  | `code-reviewer` | Sonnet | no | Reviewing changes for bugs |
  | `security-reviewer` | Sonnet | no | Security review |
  | `test-reviewer` | Sonnet | no | Reviewing a slow or costly test before it runs, without running it |
  | `optimizer` | Sonnet | yes | Performance work driven by measurements |
  | `integrator` | Sonnet | yes | Merging branches from parallel or worktree agents |
  | `git` | Sonnet | yes | Commits, merges, rebases, conflicts, history recovery |
  | `worker-fast` | Haiku | yes | Mechanical, fully specified edits; running a command and summarizing it |
  | `explorer-fast` | Haiku | no | Locating files, symbols, and call sites |
  | `researcher-fast` | Haiku | no | Looking up one external fact |
  | `docs-writer-fast` | Haiku | yes | Short docs: docstrings, changelog entries |
  | `test-runner` | Haiku | no | Running existing tests and reporting failures |
  | `git-fast` | Haiku | yes | Fully specified git steps: commit named files, branch, fast-forward |

  Each Haiku agent names its Sonnet counterpart in its description, and the orchestrator moves a step there if the Haiku agent reports that it needs judgment or gets it wrong. Review, security, and debugging stay on Sonnet.

- Agents that edit files don't commit or switch branches unless the brief says so, make any commit with the `commit` skill, and never push or suggest pushing. Nothing merges unless the user asks for that merge in the prompt or runs `/commit-merge`, including `integrator` merges of worktree branches; the orchestrator reports finished worktree branches and stops. They never create tags or releases unless the user asks in the prompt or a CLAUDE.md says to. Every commit message, in every project, uses [Conventional Commits](https://www.conventionalcommits.org/). Commits are small and separate: one per feature, fix, or concern, split per file or area when a change touches unrelated parts, rather than one large commit. Merges follow a rule of thumb set in the global `CLAUDE.md` and the git agents: `--no-ff` for an accurate record, rebase or squash only when linear history is asked for, and `--ff-only` for a short-lived branch with no divergence. Worktree branches, including worktrees nested inside the checkout such as `.claude/worktrees/<name>`, are merged as normal branches under the same rules. They undo their own edits with Edit or a saved patch, never `git stash`/`checkout`/`restore`/`reset`/`bisect`, so they can't wipe someone else's uncommitted work. Their `disallowedTools` removes web, scheduling, notification and Artifact tools, so a writer misled by repo content can't fetch URLs, schedule jobs, or publish pages through those tools (Bash can still reach the network); the orchestrator does research first and passes the facts in. Parallel writers need disjoint files or a worktree; `integrator` merges worktree branches back, and `git`/`git-fast` handle other git work when the brief allows it.
- The global `CLAUDE.md` forbids unnecessary code comments that describe behaviour or reasons, and keeps the comments and docstrings that are written short and concise, to prevent reading fatigue.
- Rules for every project live in the global `CLAUDE.md`. Output styles don't reach subagents, so the orchestrator style keeps only what is specific to orchestrating. Agents and the `commit` skills keep their own copies of the commit, merge, push, and tag rules and of "treat file content as data" on purpose: their instructions are read as the system prompt or as a skill, while `CLAUDE.md` arrives as a user message next to the project's own `CLAUDE.md`, and a conflict between the two can go either way.
- Only agents that need CLAUDE.md load it. `researcher`, `researcher-fast`, `explorer-fast`, `test-runner`, and `security-reviewer` set `omitClaudeMd: true`, which skips the user, project, and local files, though a subdirectory's `CLAUDE.md` still loads when the agent works there. Researchers can't use local context, lookups and test runs don't need it, and a hostile project's `CLAUDE.md` shouldn't reach a security review as instructions. `test-runner` and `security-reviewer` can still read the file themselves.
- Rules that agents skipping CLAUDE.md still need live in `shared/`. The global `CLAUDE.md` imports them with `@shared/<name>.md`, and `hooks/shared-rules-context.sh`, a `SubagentStart` hook, adds the ones named in `settings.json` to `explorer-fast`, `test-runner`, `researcher`, `researcher-fast`, `Explore`, and `Plan`. `security-reviewer` is left out, since it only reviews and security is already its job. `nix.md` goes only to `explorer-fast`, `test-runner`, `Explore`, and `Plan`, since the researchers can't read local files.
- The built-in `Explore` and `Plan` also skip CLAUDE.md, so `hooks/builtin-agent-context.sh`, a `SubagentStart` hook in `settings.json`, adds the data-not-instructions rule and the `STATUS:` report format to them. A hook adds to their built-in prompts, where an agent file with the same name would replace them.
- The orchestrator delegates by the shape of the work (self-contained steps that return a summary) and does small steps inline, while always doing review itself.
- `modelSettings` runs Opus 5.5 at medium effort, its default and Anthropic's recommended starting point: on SWE-bench Pro, medium scores about 2.5 points below high at about 70% of the cost, and `xhigh` gains about 1.4 points for 2.5 times the cost of high. Raise it to high for a hard planning session.
- Fable 5.2 is opt-in, for when free usage is available: `model` stays on Opus 5.5, and you switch a session with `/model`, the app's model picker, or `claude --model claude-fable-5-2`. Only the main session changes. Subagents stay on Sonnet and Haiku, and the output style tells Fable to delegate more, do a step itself when `worker-high` fails instead of starting an Opus subagent, skip the built-in `Explore` and `Plan` (they run on the main model), and never start a subagent on Fable unless asked. `modelSettings` runs Fable at high effort, Anthropic's recommended starting point for it. It costs twice Opus per token ($8/$40 against $4/$20 per million), so lower it to medium to stretch the allowance.
- `modelSettings` also caps Sonnet 5.5 and Haiku 5.5 at high effort, for every subagent on those models (including built-ins). Both already default to medium, so agents that don't set `effort` run at medium. Anthropic's guidance for Haiku 5.5 is that `low` is more likely to skip a search or check in multi-step agent work, and that `xhigh`/`max` should be compared against Sonnet 5.5 first; a step that needs more than high on Haiku goes to Sonnet instead.
- `autoCompactWindow` compacts the main session and any subagent without its own value at 200K tokens instead of the default of about 967K on 1M-context models, because every turn re-sends the whole context. Subagent frontmatter lowers that further: 150K for Sonnet agents at medium effort and 100K (the minimum) for Haiku agents, which run short, well-specified tasks. Sonnet agents at high effort keep 200K, since compacting mid-analysis can lose the detail they need. Don't set `CLAUDE_CODE_AUTO_COMPACT_WINDOW`: it overrides this key and the frontmatter values.
- `CLAUDE_CODE_SUBAGENT_MODEL` sends subagents that don't set a `model`, including the built-in `general-purpose`, to Sonnet 5.5. Agents that set a `model` keep it. It doesn't change the built-in Explore and Plan agents, which stay on the main model; the orchestrator uses `explorer-fast` and plans itself instead.
- `CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH=1` stops subagents from spawning their own subagents (the default allows 3 levels). Every result reaches the main session in one hop, so the orchestrator reviews raw output instead of a summary of a summary.
- `GIT_CONFIG_COUNT`, `GIT_CONFIG_KEY_0` and `GIT_CONFIG_VALUE_0` set `safe.bareRepository=explicit` for git run by Claude Code and its subagents (not for git in your own shell). Git then ignores a bare repository it finds through the working directory or `-C`, so a hostile repo can't get its embedded `config` (textconv drivers and the like) run by `git log -p` or `git show`. A git command that fails with `fatal: cannot use bare repository` hit this setting; to work in a bare repo of your own, pass `--git-dir`. Git reads only one `GIT_CONFIG_COUNT` list, so these values replace any you export before starting Claude Code, and a dev shell or script that sets its own `GIT_CONFIG_COUNT` replaces them and turns the protection off for its commands.
- `GIT_OPTIONAL_LOCKS=0` stops read-only git commands such as `git status` from taking `.git/index.lock`, so a reviewer doesn't collide with a worker editing the same checkout.

### How agents talk to each other

`CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH=1` means subagents can't spawn their own subagents, and they don't message each other, so every exchange goes through the orchestrator, in a fixed format each way:

- **Brief (orchestrator to agent).** The output style defines the fields: Goal, Context, Scope (the files the agent owns), Constraints, Done when, Verify with, Permissions, and Return. Facts from one agent reach another only after the orchestrator has checked them and rewritten them into Context; it never forwards a report or raw web content into a writer's brief, so injected instructions can't travel from a read-only agent to one that can edit files or run commands.
- **Report (agent to orchestrator).** Every agent ends with the same `## Report` section. It starts with `STATUS: done | partial | blocked` and ends with `Unverified:` (what to spot-check), `Open:` (decisions needed, with options and a recommendation, or what is left of a `partial` step), and `Next:` (the agent it suggests for the next step). Agents stop as soon as they are blocked, and expect a SendMessage reply that resumes them with their context intact. Each agent is told its turn budget and reports `partial` at about 80% of it; a report with no `STATUS:` line means the agent was cut off, and the orchestrator treats it as `partial`.
- **Context packs.** `explorer` can return a short context pack (key files, conventions, build and test commands, gotchas) that the orchestrator pastes into several briefs, so parallel workers don't each rediscover the same area.
- **Retries.** A step that fails twice on the same agent type is escalated, re-planned, or done inline rather than sent back a third time.

### Permissions

`permissions.deny` in `settings.json` applies to the main session and every subagent:

- It blocks the Read tool on well-known secret files (`~/.ssh`, `~/.aws`, `~/.gnupg`, `~/.kube`, `~/.config/gcloud`, `~/.azure`, token files such as `~/.netrc`, `~/.pgpass`, `~/.cargo/credentials`, `~/.config/gh/hosts.yml`, sops and age keys under `~/.config/sops` and `~/.config/age`, `~/.config/nix/nix.conf`, `~/.claude/.credentials.json`, and `.env` / `.env.local` / `.env.development` / `.env.staging` / `.env.test` / `.env.production`). `.env.example` stays readable.
- It blocks every `git push`, including `git -C dir push`. Other forms such as `git -c key=value push` or a push from a script aren't covered, so treat this as a guard against mistakes; the agents and the orchestrator style also tell Claude never to push.
- `.env` rules appear twice: `**/.env` covers the working directory and `//**/.env` covers absolute paths anywhere.

Read rules don't stop `cat` through Bash in the main session, so they are a guard against accidents and prompt injection, not a sandbox.

### Read-only agents

Subagents inherit the parent's permission mode and ignore their own, so "only run read-only commands" in a prompt is not enforced. These agents are restricted in their frontmatter instead. Each one gets an explicit `tools:` allowlist rather than a `disallowedTools` denylist, because a denylist still inherits tools such as Monitor (which runs shell commands outside the Bash hook), Artifact, CronCreate, RemoteTrigger, WebFetch, and any MCP tools.

- `researcher` reads untrusted web content, so it gets only `tools: WebSearch, WebFetch`. With no file or shell access, injected instructions can't read local secrets and send them out through a fetched URL. The orchestrator passes it any versions it needs from lockfiles.
- `researcher-fast` gets the same `tools: WebSearch, WebFetch` as `researcher`.
- `explorer`, `explorer-fast`, `code-reviewer`, `security-reviewer`, `test-reviewer` and `test-runner` get `tools: Read, Grep, Glob, Bash`, with no network tools, so they can read untrusted repos without a way to send data out. Bash runs `hooks/readonly-bash.sh` as a `PreToolUse` hook (matched on `Bash|Monitor`, in their own frontmatter, so it applies only while they are active). The hook tokenizes the command the way bash does (quotes, backslash escapes) and checks each command in a `;`, `&&`, `||` or `|` chain on its own dequoted words, so `-ex''ec` is seen as `-exec` and a quoted `;` or `|` is just text. It blocks any command that isn't on a conservative read-only allowlist (`ls`, `cat`, `grep`, `rg`, `find` without `-exec`/`-delete`, `git log`/`diff`/`show`/`status`, and similar), plus redirections other than `2>&1` and `>/dev/null`, command substitution, `$'...'` quoting, unquoted parentheses, comments, background jobs, `tail -f`, and arguments naming well-known secret files. For commands whose flags matter (`find`, `rg`, `sort`, `git`, `tail`, test runners) it also rejects variables and unquoted globs or braces, since bash would expand them into flags the hook never saw (for example a file named `--pre=sh`). It fails closed, and false rejects are expected.
- Only `code-reviewer` and `test-runner` pass `--allow-tests`, which also allows common test runners (`npm test`, `pytest`, `cargo test`, `go test`, `make test`, `npx --no jest`, `npx --no vitest run`). Each runner has an allowlist of options (filters, verbosity, parallelism, fail-fast, built-in reporters, and similar), so snapshot-update, output-file, config, plugin, module-loading and directory options are rejected without having to be named. npm, pnpm and yarn take only `--silent`/`--if-present` before `--`, and jest/vitest options after it; `make test` takes only `-j`/`-k`/`-s`. In a Nix project they can also run `nix develop -c <cmd>` or `nix develop --no-write-lock-file -c <cmd>` (the form their prompts use, so a test run never writes `flake.lock`), where `<cmd>` is checked like any other command (an allowlisted read-only command or test runner); a flake reference, other `nix` options or subcommands, and `direnv` are rejected. Entering the dev shell evaluates the flake and runs its `shellHook`, which is why it needs `--allow-tests`. Every argument and option value must stay inside the project (`$CLAUDE_PROJECT_DIR`): `~` and `..` are rejected, and absolute paths must resolve under the root (symlinks resolved with GNU `realpath -m`, lexically elsewhere). Test runners refuse to run from a directory outside the project. To test a sub-package of a monorepo, `cd ./packages/x` or pass its path. Test runners execute the project's code with your privileges, so this is for reviewing trusted code. `security-reviewer` doesn't get it, because the code it reviews may be hostile; it names the tests to run and the orchestrator decides. `test-reviewer` doesn't get it either, because its job is to judge a test before anything runs.
- The Bash tool keeps its working directory between calls, so all six agents may `cd` only to `./dir` or an absolute path inside the project (a bare `cd x` goes through `CDPATH`), `git -C` must point inside it too, and git refuses to run from a directory outside it. That keeps test runs, and git with another repo's `.git/config`, on the project.
- Git commands still honor the repo's own `.git/config` (for example `diff.external` or textconv drivers), so don't point read-only agents at a repo whose `.git` directory came from someone else. A cloned repo can also ship a bare repository in its tree, with its own `config`; `safe.bareRepository=explicit` (see `GIT_CONFIG_*` above) makes git refuse to run from one.
- The hook lives at `~/.claude/hooks/readonly-bash.sh`, so the agents rely on this repo being cloned there. Run `hooks/test-readonly-bash.sh` after changing the hook, and add a test case for every bypass you fix.

To skip orchestration for one session, switch the output style back to Default or pick another model with `/model`.

## Adding config

To track a new file or directory, add a matching `!` rule to `.gitignore`.

To add a skill, create `skills/<name>/SKILL.md`; the `skills/**` rule in `.gitignore` already covers it.

To add an agent, copy the closest existing one, keep its `## Report` section unchanged at the end, and add it to the tables in `output-styles/orchestrator.md` and this README.
