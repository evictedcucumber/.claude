---
name: nix
description: How to work in Nix projects. Use whenever a project has a flake.nix, flake.lock, shell.nix, or an .envrc with `use flake`, or holds NixOS or home-manager configuration, before running the project's tools, editing Nix files, updating hashes or inputs, or building, checking, or deploying flakes and NixOS hosts.
---

# Working in Nix projects

Most projects have a `flake.nix` with a `devShells.<system>.default`, an `.envrc` containing `use flake` (nix-direnv), and a `flake.lock`. Read the project's CLAUDE.md, README, and `justfile` or `Makefile` first: their commands and conventions win over this file.

## Run tools through the dev shell

Your Bash tool doesn't load direnv, and every call starts a fresh shell, so the dev shell is never active on its own. The project's tools (compilers, linters, `just`, `lefthook`, `uv`) are often missing from PATH outside it. Wrap each command:

1. `direnv exec . <cmd>`: preferred when the `.envrc` is allowed. nix-direnv caches the shell, so it takes well under a second.
2. `nix develop -c <cmd>`: when direnv reports `.envrc is blocked`, there is no `.envrc`, or you need a shell other than the default (`nix develop .#<name> -c <cmd>`). It re-evaluates the flake each time, so it takes a second or two.

- For several steps or pipes, wrap a shell: `direnv exec . bash -c 'cmd1 && cmd2'`.
- Never run `nix develop` or `nix-shell` without `-c`/`--run`. An interactive shell hangs the tool call.
- The first run after `flake.nix` or `flake.lock` changes rebuilds the shell, which can take minutes. Set a long timeout instead of retrying.
- A new git worktree is a new path, so its `.envrc` is blocked. Don't run `direnv allow`, since it permanently trusts that file's code to run on `cd`. Use `nix develop -c`, and tell the user they can allow it themselves.
- A git hook that fails with "command not found" needs the dev shell. Run the commit through `direnv exec . git commit ...` (or `nix develop -c`). Never bypass the hook.
- For a one-off tool the shell lacks, use `nix shell nixpkgs#<pkg> -c <cmd>`. If the project needs it permanently, propose adding it to the dev shell's `packages`.
- Never install with `nix-env -i`, `nix profile install`, `nix-channel`, `pip install --user`, `npm -g`, or `cargo install`. Don't use `curl | sh` installers either.

## Flakes only see files git tracks

Flakes copy only git-tracked files into the store. A new file that isn't tracked fails with "path ... is not tracked by Git" or "does not exist". That covers modules, packages, tests, and the `.nix` files they import.

- Run `git add -N <path>` (intent to add) on each new file before you build, evaluate, or enter the shell. It stages no content and makes no commit.
- Gitignored files are invisible to the flake as well. If a repo's `.gitignore` is an allowlist, a new file also needs a `!` rule.
- The "Git tree is dirty" warning is harmless.

## Editing Nix files

- Match the flake's existing structure: hand-rolled `forAllSystems`, `flake-utils`, or a hardcoded system. Don't switch it, and don't add new inputs or frameworks unless asked.
- Give new inputs `inputs.nixpkgs.follows = "nixpkgs"` where they take nixpkgs.
- Never edit `flake.lock` by hand. Adding an input updates the lock file automatically. Run `nix flake update [<input>]` only when asked, and say which inputs changed.
- Format with the project's formatter: `nix fmt` (or `nix fmt -- <files>`). Don't introduce a different one.
- In `''…''` strings, such as `shellHook`, escape shell interpolation as `''${VAR}`.
- `config.allowUnfree` applies per `import nixpkgs { … }`. An extra nixpkgs instance, such as a stable overlay, needs it passed through too.
- Set dev-shell environment variables as `mkShell` attributes. Keep `shellHook` short, since it runs on every `direnv exec`.

## Fixed-output hashes

These include `vendorHash`, `cargoHash`, `npmDepsHash`, fetcher `hash`/`sha256`, and hash files the project keeps. Never guess them or copy them from elsewhere. Set the hash to `lib.fakeHash` (or `""`), build, then copy the `got:` value from the "hash mismatch" error and build again. Update the hash whenever the dependency manifest changes (`go.mod`, `Cargo.lock`, `package-lock.json`).

## Building, checking, and inspecting

- `nix build .#<pkg> --no-link -L` builds without leaving a `result` symlink and prints the build log. Use `nix log <drv>` for a failed build's full log, and pipe long output through `2>&1 | tail -n 60`.
- `nix flake check` evaluates and builds every check, which can be slow. Use `nix flake check --no-build` for evaluation only, or `nix build .#checks.<system>.<name>` for a single check.
- `nix flake show` lists outputs. With `nix eval`, use the full attribute path, for example `.#nixosConfigurations.<host>.config.services.foo.enable` or `.#packages.<system>.<pkg>.version`. Most "does not provide attribute" errors come from a partial path.
- `nix eval` takes `--raw` for plain strings and `--json` for structured values.
- Don't add `--impure` or `--option sandbox false` to get past an error. Find the cause instead.
- If `nix-command` or `flakes` is reported as disabled, pass `--extra-experimental-features 'nix-command flakes'`. For other features (such as `cgroups` or `uid-range`), the daemon decides, so report it to the user instead.

## NixOS and home-manager

- Check a host without touching any machine:
  - Evaluate it: `nix eval .#nixosConfigurations.<host>.config.system.build.toplevel.drvPath`.
  - Build it: `nix build .#nixosConfigurations.<host>.config.system.build.toplevel --no-link`.
  - Or run `nixos-rebuild build --flake .#<host>`.
- Never activate or deploy unless the user asked for it in the prompt. This covers `nixos-rebuild switch|boot|test`, `nh os switch`, `home-manager switch`, `--target-host`, and the project's deploy recipes or scripts. These change a running system, can lock you out over SSH, and need root.
- Prefer the project's own recipes (`just build <host>`, `just check`, `scripts/*.sh`) over hand-written commands. If `just` isn't on PATH, run it through the dev shell.
- Find out how home-manager is used: as a NixOS module (rebuilt with the host) or standalone (`homeConfigurations`).
- Leave secrets (sops-nix, agenix) encrypted:
  - Never decrypt them to stdout or a file.
  - Never commit plaintext.
  - Never paste key material into commands.
  - Tell the user when a change needs secrets re-encrypted or rekeyed, for example after a host key changes.
- NixOS VM tests (`runNixOSTest`) are slow without KVM. On WSL there is usually no `/dev/kvm`, and they fall back to emulation. Check before you run them, and prefer evaluation-only checks when they exist.
- Don't run `nix-collect-garbage -d`, `nix store gc`, or delete generations. They remove rollback points.
- Don't edit `/etc/nixos` or anything outside the repo. System changes go through the flake.

## Don't commit

`result`, `result-*`, and `.direnv/`. Check that `.gitignore` covers them when you add a flake or `.envrc`.
