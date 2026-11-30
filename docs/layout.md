# Repo layout

The `.gitignore` is an allowlist: everything is ignored unless it is explicitly re-included.

- `settings.json`: global settings
- `CLAUDE.md`: global instructions, loaded in every project and by subagents
- `.claude/CLAUDE.md`: instructions for working inside this repo only
- `agents/`: global subagents
- `hooks/`: hook scripts used by agents and the startup setup check
- `scripts/`: `lint-config.sh`, which checks agents and skills for drift
- `justfile`: `just check` runs the same checks as CI
- `shared/`: rules shared by the main session and agents that skip CLAUDE.md
- `output-styles/`: output styles (`orchestrator.md`)
- `skills/`: global skills
- `LICENSE`: license
- `docs/`: detailed docs
- `.github/workflows/ci.yml`: CI that runs shellcheck, the hook tests, the config lint, and schema validation of `settings.json`

Transcripts, caches, session data and credentials (`projects/`, `remote/`, `sessions/`, `file-history/`, `.credentials.json`, etc.) are never committed.

## Adding config

To track a new file or directory, add a matching `!` rule to `.gitignore`.

To add a skill, create `skills/<name>/SKILL.md`; the `skills/**` rule in `.gitignore` already covers it.

To add an agent, copy the closest existing one, keep its `## Report` section at the end (identical across agents except the turn count; `researcher*` cite source URLs and `test-reviewer` has its own `Next:` list), and give its `turn-budget.sh` hooks the same number as `maxTurns` (checked by `hooks/test-turn-budget.sh`), and add it to the tables in `output-styles/orchestrator.md`.

An agent with `omitClaudeMd: true` also needs its name added to the matching `SubagentStart` matchers in `settings.json`, so it still gets the shared rules.
