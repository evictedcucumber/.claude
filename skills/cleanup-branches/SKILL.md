---
name: cleanup-branches
description: Clean up a repository's local branches and worktrees without losing work. Commits uncommitted changes, merges unmerged branches into the main branch locally, then removes the worktrees and deletes the branches, asking about anything unclear. No push, pull, fetch, or rebase.
argument-hint: "[--into <branch>]"
disable-model-invocation: true
allowed-tools: Bash(git status:*), Bash(git diff:*), Bash(git log:*), Bash(git add:*), Bash(git commit:*), Bash(git rev-parse:*), Bash(git branch --show-current), Bash(git branch --list:*), Bash(git branch -d:*), Bash(git branch -D:*), Bash(git worktree remove:*), Bash(git for-each-ref:*), Bash(git worktree list:*), Bash(git worktree prune), Bash(git ls-files:*), Bash(git symbolic-ref:*), Bash(git merge-base:*), Bash(git merge-tree:*), Bash(git rev-list:*), Bash(git merge:*), Bash(git switch:*), Bash(git -C * status *), Bash(git -C * diff *), Bash(git -C * log *), Bash(git -C * add *), Bash(git -C * commit *), Bash(git -C * merge *), Bash(git -C * rev-parse *), Read, Edit, AskUserQuestion
---

Run this only because the user typed `/cleanup-branches`. Never start it on your own or from a brief. Typing it is the user's request for the commits, merges, and deletions below. Do this yourself, without subagents.

Arguments: `$ARGUMENTS`. `--into <branch>` sets the target branch.

## Scope

- Only this repository's local branches and worktrees. Never touch remote branches, tags, or stashes.
- Never lose work. Remove a worktree or delete a branch only once everything in it is in the target or the target's upstream, or the user chose to drop it.
- Not allowed: `push`, `pull`, `fetch`, `rebase`, `cherry-pick`, `tag`, `commit --amend`, `reset`, `restore`, `checkout --` over files, `stash`, `clean`, `worktree remove --force`, or `--no-verify`. Don't suggest pushing or any other follow-up afterwards.
- Leave in place, and report: the target branch, the current checkout's worktree and branch (you may still commit and merge them), locked worktrees, detached worktrees, and worktrees with a merge, rebase, or cherry-pick in progress.

## 1. Survey

Read-only.

1. Find the target as `/commit-merge` step 2.1 does (read `${CLAUDE_SKILL_DIR}/../commit-merge/SKILL.md`). Note its upstream, if any, with `git rev-parse --abbrev-ref <target>@{upstream}`, as last fetched.
2. List branches with `git for-each-ref refs/heads --format='%(refname:short)'` and worktrees with `git worktree list --porcelain`.
3. For each branch other than the target, record:
   - **Changes**: its worktree, if any, and `git -C <path> status --porcelain` there.
   - **Merged**: for `<ref>` as the target and then its upstream, `git merge-base --is-ancestor <branch> <ref>` succeeds, or `git merge-tree --write-tree <ref> <branch>` exits 0 and prints the tree of `git rev-parse <ref>^{tree}`. The second test catches squash, rebase, and PR merges.
   - **Unmerged commits**: `git log --oneline <target>..<branch>`, and whether they conflict: `git merge-tree --write-tree --name-only --no-messages <target> <branch>` exits 1.
   - **In use**: a file in its worktree changed in the last hour, or its latest commit is under an hour old. Another session may be working there.
   - **Ignored files**: `git -C <path> status --ignored --porcelain` lines starting `!!`. `git worktree remove` deletes these. Build output and caches can go; anything that can't be regenerated (env files, local settings, notes, data) counts as work.
4. Check the target's checkout with `git -C <path> status --porcelain`. Uncommitted changes there block every merge.

## 2. Decide

Give each branch one action:

- **Remove**: merged, no uncommitted changes, no irreplaceable ignored files, not in use.
- **Merge and remove**: unmerged commits or uncommitted changes that look finished (coherent and complete, sensible commit messages), merge without conflicts, not in use.
- **Ask**: everything else. This includes changes that look half-done or experimental (WIP, fixup, or temp commits, conflict markers, debug leftovers, stubs), merges that would conflict, worktrees in use, irreplaceable ignored files, uncommitted changes in the target's checkout, and anything you're unsure about.

Show the user a table of branch, worktree, state, and action. Then ask about each Ask item with AskUserQuestion, up to four questions per call, each naming the branch and summarizing what's in it. Offer: merge (committing first), keep as is, and, only when it has no uncommitted or untracked changes, delete without merging. An item without an answer is kept.

## 3. Clean up

Handle one branch at a time. Merge a branch based on another branch after that one.

1. **Commit**: if its worktree has uncommitted changes, follow `/commit` steps 2–6 (read `${CLAUDE_SKILL_DIR}/../commit/SKILL.md`), running each git command with `git -C <worktree>` (the current checkout needs no `-C`). If it stops, keep the branch and go on to the next.
2. **Merge**: if it has unmerged commits, follow `/commit-merge` steps 2.2–5 with this branch as the source and its worktree as the source checkout. A branch with no worktree can't take step 4, so keep it if it conflicts. If the merge stops for any reason, keep the branch and go on to the next.
3. **Check**: rerun the Merged test from step 1.3. If it fails, keep the branch.
4. **Remove**: skip this for the current checkout's branch. Note the branch's SHA, then remove its worktree with `git worktree remove <path>`; if git refuses, keep the branch and report why. Delete the branch with `git branch -d <branch>`, or with `git branch -D <branch>` when `-d` refuses because the content arrived by squash, rebase, or upstream, or the user chose to delete it.

Finally run `git worktree prune` to drop records of worktrees whose directories are gone.

## Report

A table with one row per branch: commits made (short SHA and subject), the merge (strategy and resulting target SHA), whether its worktree was removed, and the deleted branch's last SHA (restore with `git branch <name> <sha>`), or why it was kept. Then the final `git worktree list` and `git branch`.
