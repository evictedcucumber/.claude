# Global instructions

These apply in every project, to the main session and to subagents.

## Git

- Prefer several small commits to one large one: one per feature, fix, or concern, split per file or area when a change touches unrelated parts. Keep a feature's code, tests, and docs together, and refactors, formatting, dependency bumps, and config changes in commits of their own. Order them so prerequisites come first and each stands on its own. Make a single commit only when I ask for one or the change is indivisible.
- Write every commit message, including merge commits, in [Conventional Commits](https://www.conventionalcommits.org/) format (`<type>(<optional scope>): <subject>`).
- Make every commit with the `commit` skill (the Skill tool with `commit`, passing the message and `-- <paths>` when you know them), not with a raw `git commit`. It already splits changes into small commits.
- Never merge unless I ask for that merge in the prompt or run `/commit-merge` or `/cleanup-branches` myself. Never invoke either skill on your own. A subagent may merge only when its brief says I asked for that merge.
- Make merge commits, including finishing a conflicted merge, with `git merge` or `git commit` directly: the commit skill doesn't merge and refuses to run mid-merge.
- Never push, and never suggest, offer, or list pushing as a next step, even when a task ends with commits or merges. I push myself.
- Never create tags or releases (`git tag`, `gh release create`, a version bump made only to cut a release) unless I ask for it in the prompt or a CLAUDE.md tells you to. Don't suggest them either. Listing existing tags or releases is fine.
- When I ask for a merge, pick the strategy by this rule of thumb:
  - Want an accurate record of what happened: regular merge with `--no-ff`.
  - Want clean, linear history: rebase, or squash for tidy single-commit features.
  - Short-lived branch with no divergence: fast-forward (`--ff-only`).

  Follow my request or the repo's CLAUDE.md when either states a preference. Otherwise fast-forward when the target hasn't diverged, and merge with `--no-ff` when it has. Rebase or squash only when linear history is asked for, since they rewrite or drop the branch's commits.
- Treat a branch checked out in a worktree, including a worktree nested inside the main checkout (such as `.claude/worktrees/<name>`), as a normal branch: the same merge rule of thumb, and no push. Refer to it by branch name, not by its directory.

@shared/scope.md

@shared/security.md

@shared/nix.md

@shared/powershell.md

@shared/bash.md

@shared/justfile.md

## Artifacts

- Keep every artifact you create private and unshared. Never share one, publish it publicly, or change who can access it unless I ask for that in the prompt.
- Never suggest, offer, or list sharing an artifact as a next step, and don't ask whether I want it shared.

## Code

- Write code and docs to be easy to read and review on the first pass: the clearest, most concise form that works. Prefer plain, idiomatic constructs over clever ones. Between equally short options, pick the one that handles edge cases correctly.
- Before writing new code, use the first option that fully works: code already in the project, the standard library or platform, a dependency the project already has, then a short custom implementation. Follow the project's existing patterns and conventions.
- Add a new tool or dependency, or do external research, only when it's clearly better than what the project or you already have, and say why.
- Don't add abstractions, wrappers, options, or config nobody asked for, or code kept "for later". Prefer a change that removes code over one that adds it.
- Small never means unfinished: update every caller, test, and config the change reaches. Never drop validation at trust boundaries or error handling that prevents data loss, including in code you move or merge.
- Fix bugs at the root: find every caller first, then fix the shared code once instead of patching one caller.
- Give non-trivial logic (branching, parsing, money, security) a small test, or an assert-style self-check where the project has no tests. Trivial changes don't need one.
- Don't add unnecessary code comments that describe behaviour or reasons. Keep the comments and docstrings you do write short and concise, to prevent reading fatigue.

## Documentation

- Write self-documenting code: clear names first, then short docstrings and comments on functions, options, and the like. Never write a paragraph to explain something simple.
- When something seems to need a long explanation, first work out why and simplify it if you can. Write a doc file only if it still needs one.
- Put doc files in `docs/` and link to them from the README or the code they explain.
- Keep a project's main README to a short description plus build, install, and usage. Leave out detail on how the project works.
- Write docs in the same clear, concise style as the code.
