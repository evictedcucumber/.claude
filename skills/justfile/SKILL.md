---
name: justfile
description: How to write, run, and document justfiles for the `just` command runner. Use when a project has a `justfile` or `.justfile`, before adding, editing, or running recipes, and whenever a project needs a task runner or a place for its commands. Prefer a justfile over a Makefile.
argument-hint: "[task or question]"
---

# Working with justfiles

Task from the user, if any: `$ARGUMENTS`

Read the project's CLAUDE.md, README, and justfile first: their conventions win over this file. Recipe bodies are shell, so load the `bash` skill too. In a Nix project, load the `nix` skill and run `just` through the dev shell: `nix develop -c just <recipe>`.

## Prefer just over Make

- For project commands or a new task runner, add a `justfile`, not a `Makefile`. I don't use Make as a build system.
- Use Make only when I ask for it or the project already builds with it. Don't convert an existing Makefile unless I ask.

## Reading and running

- `just --list` shows recipes and their descriptions, `just --show <recipe>` prints one, and `just --dry-run <recipe>` prints its commands without running them. `--list` and `--show` never run backticks. `--dry-run` doesn't either, unless the justfile sets `dry-run`, so read its settings first.
- Running any recipe, or `just --evaluate`, runs every top-level backtick assignment, even ones the recipe doesn't use. Read them before running anything in an untrusted justfile.
- `just` finds the justfile in the current or a parent directory and runs recipes from the justfile's directory.
- `[confirm]` recipes fail without a terminal. Pass `--yes` only for a recipe the user approved.

## Writing recipes

Start a new justfile with:

```just
set shell := ["bash", "-euo", "pipefail", "-c"]
set positional-arguments

# List recipes
default:
    @just --list
```

- Always set `shell`. just defaults to `sh`, which is bash on NixOS, so bash syntax works locally and breaks elsewhere.
- Each recipe line runs in its own shell, so `cd` and variables don't carry to the next line. For multi-line logic, make the first line `#!/usr/bin/env bash` and the second `set -euo pipefail`. `set shell` doesn't apply to these recipes.
- Pass arguments as `"$1"` and `"$@"` (with `positional-arguments`) or `{{ quote(arg) }}`. Never put a bare `{{ arg }}` in a command: just pastes it in unquoted, so spaces split it and shell characters run.
- `$` needs no escaping. `{{ … }}` is just's interpolation; write `{{{{` for a literal `{{`.
- Parameters take defaults (`name="x"`), `+files` for one or more, and `*flags` for zero or more. List dependencies after the colon: `check: lint test`.
- Prefix a line with `@` to stop just echoing it. Don't prefix with `-`, which ignores the line's failure, unless the failure really doesn't matter.
- Start helper recipe names with `_` so `--list` hides them.
- Add `[confirm]` to recipes that delete, deploy, or overwrite.
- Don't add `set dotenv-load` unless asked: it loads `.env`, which may hold secrets, into every recipe.

## Checking

- `just --fmt --check` reports formatting differences, and `just --fmt` rewrites the file. Older versions need `--unstable` as well.
- `just --list` fails on a syntax error, so run it after every edit.

## Documenting

- Put a `# comment` on the line above each public recipe. `just --list` shows it as the description.
- In the README's usage section, point to `just --list` and name only the recipes users run.
