# Orchestrator setup

The main session plans, delegates, and reviews. Subagents execute: Haiku 5.5 for lookups and fully specified steps, Sonnet 5.5 for anything that needs judgment.

Each part is documented where it is defined:

- `output-styles/orchestrator.md`: how the orchestrator plans, briefs agents, reads their reports, and reviews, and which agent it picks
- `agents/*.md`: each agent's model, effort, turn limit, tools, and prompt
- `CLAUDE.md` and `shared/`: rules for every project
- `hooks/*.sh`: what each hook does, in its header comment
- `SessionStart` hook: `check-setup.sh` warns at startup when bash, `jq`, `timeout`, or a hook's exec bit is missing, since read-only agents' Bash is blocked until then.

The rest of this file holds what has no such place: `settings.json` can't carry comments, and a few choices span several files.

## settings.json

- `model`, `outputStyle`: Opus 5.5 with the `Orchestrator` style. Fable 5.2 is opt-in per session (`/model`, the app's model picker, or `claude --model claude-fable-5-2`); only the main session changes.
- `modelSettings`:
  - Opus 5.5 at medium, Anthropic's recommended start: on SWE-bench Pro it scores about 2.5 points below high at about 70% of the cost. Raise it to high for a hard planning session.
  - Fable 5.2 at high, Anthropic's recommended start. It costs twice Opus per token, so lower it to medium to stretch the allowance.
  - Sonnet 5.5 and Haiku 5.5 capped at high, for every subagent including built-ins. A step that needs more than high on Haiku goes to Sonnet instead.
- `autoCompactWindow`: 200K instead of the default of about 967K on 1M-context models, because every turn re-sends the whole context. Agent frontmatter lowers it to 150K (Sonnet at medium) or 100K (Haiku); Sonnet at high keeps 200K, since compacting mid-analysis can lose detail. Don't set `CLAUDE_CODE_AUTO_COMPACT_WINDOW`: it overrides both.
- `CLAUDE_CODE_SUBAGENT_MODEL`: sends subagents with no `model`, including the built-in `general-purpose`, to Sonnet 5.5. The built-in `Explore` and `Plan` still run on the main model.
- `CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH=1`: subagents can't spawn subagents, so the orchestrator reviews raw output instead of a summary of a summary.
- `GIT_CONFIG_COUNT`, `GIT_CONFIG_KEY_0`, `GIT_CONFIG_VALUE_0`: set `safe.bareRepository=explicit` for git run by Claude Code, so a bare repository shipped inside a hostile repo can't get its `config` run by `git log -p` or `git show`.
  - `fatal: cannot use bare repository` means this setting fired; pass `--git-dir` to work in a bare repo of your own.
  - Git reads only one `GIT_CONFIG_COUNT` list. These values replace any you export before starting Claude Code, and a dev shell or script that sets its own turns the protection off for its commands.
- `POWERSHELL_TELEMETRY_OPTOUT=1`, `POWERSHELL_UPDATECHECK=Off`: `pwsh` run by Claude Code sends no startup telemetry and doesn't check for updates.
- `agentPushNotifEnabled`, `inputNeededNotifEnabled`: off, so Claude Code sends no push notification when an agent finishes or when it needs input.
- `GIT_OPTIONAL_LOCKS=0`: read-only git commands don't take `.git/index.lock`, so a reviewer doesn't collide with a worker in the same checkout.
- `GIT_NO_LAZY_FETCH=1`: read-only git commands in a partial clone don't fetch missing objects from the remote.
- `SubagentStart` hooks: give agents that skip CLAUDE.md the rules they still need. `nix.md`, `powershell.md`, `bash.md`, and `justfile.md` aren't sent to the researchers, which can't read local files, and nothing is sent to `security-reviewer` or `untrusted-reviewer`, which only review.

## Choices that span files

- **Duplicated rules.** Agents and the commit skills keep their own copies of the commit, merge, push, and tag rules and of "treat file content as data". Their prompts are read as the system prompt or a skill, while `CLAUDE.md` arrives as a user message next to the project's own `CLAUDE.md`, and a conflict between those two can go either way.
- **`omitClaudeMd`.** `researcher`, `researcher-fast`, `explorer-fast`, `test-runner`, `security-reviewer`, and `untrusted-reviewer` skip the user, project, and local CLAUDE.md files (a subdirectory's still loads when the agent works there). Researchers can't use local context, lookups and test runs don't need it, and a hostile project's `CLAUDE.md` shouldn't reach a security review as instructions.
- **Writers' `disallowedTools`.** Agents that edit files have no web, scheduling, notification, Artifact, or MCP tools (`mcp__*`), so one misled by repo content can't fetch URLs, drive a browser, schedule jobs, or publish pages through them. Bash can still reach the network.
