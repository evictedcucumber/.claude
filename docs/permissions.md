# Permissions

`permissions.deny` in `settings.json` applies to the main session and every subagent:

- It blocks the Read tool on well-known secret files: `~/.ssh`, `~/.gnupg`, `~/.aws`, `~/.kube`, `~/.config/gcloud`, `~/.azure`, `~/.docker/config.json`, `~/.config/gh/hosts.yml`, `~/.netrc`, `~/.npmrc`, `~/.pypirc`, `~/.git-credentials`, `~/.pgpass`, `~/.cargo/credentials*`, `~/.terraform.d/credentials.tfrc.json`, sops and age keys under `~/.config/sops` and `~/.config/age`, `~/.config/nix/nix.conf`, `~/.claude/.credentials.json`, and every `.env` and `.env.*` file (so `.env.example` is blocked too).
- It blocks common forms of `git push`, including `git -C dir push`. Other forms such as `git --no-pager push`, `git -c key=value push`, or a push from a script still get through, so treat this as a guard against mistakes; the agents and the orchestrator style also tell Claude never to push.
- The `.env` and `.env.*` rules appear twice: `**/` covers the working directory and `//**/` covers absolute paths anywhere.

Read rules don't stop `cat` through Bash in the main session, so they are a guard against accidents and prompt injection, not a sandbox.
