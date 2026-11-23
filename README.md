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

## Usage

Start Claude Code in any project and this config loads. The main session plans, delegates to subagents, and reviews their work. To skip orchestration for one session, switch the output style back to Default or pick another model with `/model`.

Skills:

- `/commit`: commits the current branch or worktree and nothing else
- `/commit-merge`: commits, then merges the branch into the main branch locally, without pushing or pulling
- `/project-review [instructions]`: read-only review of the whole project
- `/bash [task]`: research, write, check, run, and document Bash; also loaded by Claude when it works on shell scripts
- `/justfile [task]`: write, run, and document justfiles, preferred over Makefiles; also loaded by Claude in projects with a justfile
- `nix`: loaded by Claude in Nix projects; not run by hand
- `/powershell`: researching, writing, running, testing, and documenting PowerShell; loaded by Claude or run by hand

## What's tracked

The `.gitignore` is an allowlist: everything is ignored unless it is explicitly re-included.

- `settings.json`: global settings
- `CLAUDE.md`: global instructions, loaded in every project and by subagents
- `.claude/CLAUDE.md`: instructions for working inside this repo only
- `agents/`: global subagents
- `hooks/`: hook scripts used by agents
- `shared/`: rules shared by the main session and agents that skip CLAUDE.md
- `output-styles/`: output styles (`orchestrator.md`)
- `skills/`: global skills
- `docs/`: detailed docs
- `.github/workflows/ci.yml`: CI that runs shellcheck, the hook tests, and schema validation of `settings.json`

Transcripts, caches, session data and credentials (`projects/`, `remote/`, `sessions/`, `file-history/`, `.credentials.json`, etc.) are never committed.

## Docs

- [Orchestrator setup](docs/orchestrator.md): why `settings.json` is set the way it is
- [Permissions](docs/permissions.md): what `permissions.deny` blocks
- [Read-only agents](docs/read-only-agents.md): how `hooks/readonly-bash.sh` restricts them

## Adding config

To track a new file or directory, add a matching `!` rule to `.gitignore`.

To add a skill, create `skills/<name>/SKILL.md`; the `skills/**` rule in `.gitignore` already covers it.

To add an agent, copy the closest existing one, keep its `## Report` section unchanged at the end, and add it to the tables in `output-styles/orchestrator.md`.
