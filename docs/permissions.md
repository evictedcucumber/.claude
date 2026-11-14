# Permissions

`permissions.deny` in `settings.json` applies to the main session and every subagent:

- It blocks the Read tool on well-known secret files (`~/.ssh`, `~/.aws`, `~/.gnupg`, `~/.kube`, `~/.config/gcloud`, `~/.azure`, token files such as `~/.netrc`, `~/.pgpass`, `~/.cargo/credentials`, `~/.config/gh/hosts.yml`, sops and age keys under `~/.config/sops` and `~/.config/age`, `~/.config/nix/nix.conf`, `~/.claude/.credentials.json`, and `.env` / `.env.local` / `.env.development` / `.env.staging` / `.env.test` / `.env.production`). `.env.example` stays readable.
- It blocks every `git push`, including `git -C dir push`. Other forms such as `git -c key=value push` or a push from a script aren't covered, so treat this as a guard against mistakes; the agents and the orchestrator style also tell Claude never to push.
- `.env` rules appear twice: `**/.env` covers the working directory and `//**/.env` covers absolute paths anywhere.

Read rules don't stop `cat` through Bash in the main session, so they are a guard against accidents and prompt injection, not a sandbox.
