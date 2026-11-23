---
name: bash
description: How to research, write, check, run, and document Bash. Use before writing or editing a shell script (`*.sh`, `*.bash`, a `bash` or `sh` shebang) or shell embedded in a justfile, Makefile, CI step, or Nix `shellHook`; when debugging or reviewing one; and when looking up how a builtin, option, or expansion behaves.
argument-hint: "[task or question]"
---

# Working with Bash

Task from the user, if any: `$ARGUMENTS`

Read the project's CLAUDE.md, README, and existing scripts first: their shebang, `set` options, formatter, and style win over this file. In a Nix project, also load the `nix` skill and run project tools through the dev shell.

## Research

- Check behaviour on the bash that will run the script, not from memory: `bash --version`, `help <builtin>`, `type -a <cmd>`, `<cmd> --help`. Settle quoting and expansion questions with a quick test, such as `bash -c 'set -- "a b" c; printf "[%s]\n" "$@"'`, in the scratchpad.
- Note which platforms the script must support. GNU, BSD/macOS, and busybox tools differ on `sed -i`, `date -d`, `readlink -f`, `grep -P`, `stat -c`, and `xargs -r`.
- Trust these sources, in order: the GNU Bash manual, the POSIX shell spec (for `sh` scripts), Greg's Wiki (BashFAQ, BashPitfalls), and the ShellCheck wiki (`SC####` pages). Check forum answers against them before using them.
- Agents without web tools list what they need looked up under `Open:` instead of guessing.

## Writing scripts

- Write Bash. Bash is my standard shell. Don't use `sh`, `zsh`, `fish`, or another shell unless I ask for it, or you're editing an existing script written for it. If a target can only run `sh` (dash, busybox), tell me and ask before writing POSIX `sh`.
- Shebang `#!/usr/bin/env bash`; `/bin/bash` isn't guaranteed to exist, for example on NixOS.
- Start with `set -euo pipefail`, and know its gaps:
  - `-e` doesn't fire inside `if`, `while`, `&&`, or `||` conditions, or in functions called from them.
  - `local x=$(cmd)` and `export x=$(cmd)` hide `cmd`'s failure. Declare first, then assign.
  - A command allowed to fail needs `|| true`. Under `pipefail`, that includes `grep` with no match.
- Quote every expansion: `"$var"`, `"$@"`, `"$(cmd)"`. Keep argument lists in arrays (`args+=(--flag "$v")`, `"${args[@]}"`), never in a space-separated string.
- Use `[[ ]]` for tests, `$(…)` for substitution, and `$((…))` for arithmetic.
- Put `--` before arguments that come from input: `rm -- "$f"`, `grep -- "$pattern" "$file"`.
- Read lines with `while IFS= read -r line; do …; done < "$file"`. Pass file names with `find … -print0` and `xargs -0` or `read -r -d ''`. Never parse `ls`.
- Print data with `printf '%s\n'`, not `echo`. Send errors to stderr and exit non-zero: `echo "error: …" >&2; exit 1`.
- Make temp files with `tmp=$(mktemp -d)` and `trap 'rm -rf -- "$tmp"' EXIT`. Never use fixed names in `/tmp`.
- Find the script's directory with `here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)`. Write `cd -- "$dir" || exit` or use a subshell, so a failed `cd` never runs commands in the wrong place.
- Use `local` in functions, lowercase names for script variables, and uppercase only for exported environment variables.
- Never use `eval` or build commands from strings. Never put secrets in arguments (visible in `ps`) or in `set -x` output; read them from a file or the environment.
- Make scripts executable with `chmod +x`, and check that git records the mode (`git ls-files -s <file>` shows `100755`).
- Format with the project's formatter (often `shfmt`) if it has one. Don't introduce one.
- When a script needs data structures, parsing, or more than a page of logic, tell the user and ask whether to move it to another language.

## Shell in other files

- justfile: load the `justfile` skill.
- Makefile, only when the project already uses Make: recipes run in `/bin/sh`, and Make ignores `$SHELL` from the environment. Switch to bash at the top:

  ```make
  SHELL := bash
  .SHELLFLAGS := -euo pipefail -c
  ```

  Each recipe line runs in its own shell unless `.ONESHELL:` is set, and `$` is written `$$`. macOS ships GNU Make 3.81, which lacks `.SHELLFLAGS` and `.ONESHELL`.
- GitHub Actions: set `shell: bash` on a `run:` step to get `-eo pipefail`; the default is only `-e`. Pass `${{ … }}` values that come from users (titles, branch names, inputs) through `env:` and quote them, never inline them into the script.
- Nix: escape interpolation in `''…''` strings as `''${var}`.

## Checking

- `bash -n <script>` checks syntax.
- `shellcheck <files>` (`-s sh` for `sh` scripts). If it's not on PATH, use the dev shell or `nix shell github:evictedcucumber/nixpkgs#shellcheck -c shellcheck <files>`.
- Fix warnings instead of silencing them. When a disable is right, put `# shellcheck disable=SC#### # <reason>` on the line above the one it covers, never file-wide.
- Test the inputs that break scripts: empty values, spaces, glob characters, a leading `-`, newlines in file names, missing files, and failing commands. If the project has script tests (bats, a table-driven test script), add a case.

## Running

- Read a script before running it, including what it sources and calls. Never run a downloaded script you haven't read, and never pipe the network into a shell (`curl … | sh`).
- Each Bash tool call is a new non-interactive shell: variables, functions, and `set` options don't carry over. Keep dependent steps in one call or in a script.
- Interactive commands hang the tool call. Avoid anything that prompts or opens a pager or editor: use `--no-pager` or `PAGER=cat`, and `< /dev/null`. Pass `-y` or `--force` only for actions the user approved.
- Before a command that deletes, moves, or overwrites, list what it will touch (`find … -print`, `ls`, or `echo` the command) and check it. Try risky scripts on a copy in the scratchpad first.
- Trace with `bash -x <script>`, or `PS4='+ ${BASH_SOURCE}:${LINENO}: ' bash -x <script>` for file and line numbers. Don't leave `set -x` in.
- Pipe long output through `2>&1 | tail -n 60`. Set a long timeout, or run in the background, for slow scripts instead of retrying.

## Documenting

- Put a header under the shebang: one line on what the script does, then usage, required tools, and environment variables:

  ```bash
  #!/usr/bin/env bash
  # Rebuilds the docs index. Needs jq.
  # Usage: build-index.sh [-n] <dir>...
  ```

- Give scripts with options a `-h` that prints usage to stdout and exits 0. On a bad argument, print usage to stderr and exit 2. Parse options with `getopts`, or a `while`/`case` loop for long options.
- Comment only what the code can't say: a workaround, a `set -e` gap you rely on, a ShellCheck disable.
- List the scripts a user runs in the README's usage section. Leave how they work to the header and the code.
