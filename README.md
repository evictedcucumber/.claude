# Claude Code global config

My global [Claude Code](https://claude.com/claude-code) settings, kept in a repo that is cloned to `~/.claude`.

## Setup

```bash
git clone <this-repo-url> ~/.claude
```

If `~/.claude` already exists, clone elsewhere and copy the tracked files over, or initialize in place without overwriting existing files:

```bash
cd ~/.claude && git init -b main
git remote add origin <this-repo-url>
git fetch origin main
git checkout main
```

`git checkout` stops with an error if a tracked file would be overwritten; move that file aside and retry.

If you copy files instead of cloning, keep the scripts executable. A read-only agent whose hook can't run has its Bash commands blocked, and a startup check warns about it:

```bash
chmod +x ~/.claude/hooks/*.sh && ~/.claude/hooks/test-readonly-bash.sh && ~/.claude/hooks/test-turn-budget.sh
```

Requirements:

- `jq` and bash 4.4 or later: the read-only hook and `shared-rules-context.sh` need both.
- The repo cloned to `~/.claude` with `hooks/*.sh` executable. A missing or non-executable hook blocks read-only agents from running Bash.

## Usage

Start Claude Code in any project and this config loads. The main session plans, delegates to subagents, and reviews their work. To skip orchestration for one session, switch the output style back to Default or pick another model with `/model`.

`just check` runs the same checks as CI and needs `just`, `shellcheck`, `jq` and `pipx`; `just --list` shows the individual checks.

Skills:

- `/commit`: commits the current branch or worktree and nothing else
- `/commit-merge`: commits, then merges the branch into the main branch locally, without pushing or pulling
- `/cleanup-branches`: commits and merges leftover work into the main branch, then removes merged worktrees and branches, asking about anything unclear
- `/project-review [instructions]`: read-only review of the whole project
- `/research <prompt>`: read-only research grounded in the current project; reports findings, implements nothing
- `/bash [task]`: research, write, check, run, and document Bash; also loaded by Claude when it works on shell scripts
- `/justfile [task]`: write, run, and document justfiles, preferred over Makefiles; also loaded by Claude in projects with a justfile
- `nix`: loaded by Claude in Nix projects; not run by hand
- `/powershell`: researching, writing, running, testing, and documenting PowerShell; loaded by Claude or run by hand

## Docs

- [Orchestrator setup](docs/orchestrator.md): why `settings.json` is set the way it is
- [Permissions](docs/permissions.md): what `permissions.deny` blocks
- [Read-only agents](docs/read-only-agents.md): how `hooks/readonly-bash.sh` restricts them
- [Repo layout](docs/layout.md): what's tracked and how to add config
