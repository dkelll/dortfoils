---
inclusion: manual
---

# Git workflow (Salesforce project repos)

This file is LOCKED. Do not edit it. See `~/dev-env/.kiro/LOCKED.md`.
Applies to the repos in `~/.kiro/projects.json` (`~/Projects/comm-org`, `~/Projects/emp-org`).
It does NOT apply to `~/dev-env` (a personal dotfiles repo with no commit-message rule).

## Branches
- One short-lived branch per story: `feature/<KEY>` (for example `feature/CEO-2325`), always cut from the latest
  `origin/master`. Sync often: `git fetch` before starting and before committing.
- Use `kiro-branch start <KEY>`. It fetches and creates the branch from `origin/master`. If tracked files have
  uncommitted changes it refuses and lists them. Re-run with `--stash` to park changes that are not this story's
  (it labels the stash and prints how to restore it), or `--carry` to bring the story's own changes onto its branch.
- You may stash, reset, restore, clean and check out in the working tree when the story needs it. Before throwing
  away changes you did not make, prefer `--stash` (it is recoverable), and say in your summary what you stashed or
  discarded and on which branch.
- `gs-pipeline/*` branches are made by Gearset. Do not touch them.

## During development
- Do not commit while iterating in the test loop. Commit once, when the story gate passes.
- Auto-generated files that keep showing up as untracked may be added to `.gitignore`. Do that as its own commit
  (`chore: <KEY> Ignore generated <thing>`). Never `git rm --cached` or otherwise edit the index without asking.

## Commit and push
- Use `kiro-commit --type <type> --key <KEY> --msg "<description>" [--scope "<scope>"]`. It builds the message,
  checks it against the commit regex, checks the branch name and that the branch is based on current `master`,
  commits, and pushes the feature branch.
- Message shape: `<type>[(scope)][!]: <KEY> <description>`, for example `fix: CEO-2163 Remove duplicate field from index`.
  Types: breaking, bug, build, chore, ci, docs, feat, fix, major, minor, patch, perf, refactor, revert, style, test.
- The regex is enforced by the GitLab server and by `kiro-commit`. The authoritative copy is `commit-regex.txt`;
  print it with `kiro-project regex`. Do not weaken or bypass the local check, even if the server rule is switched off.
- Separate refactors get their own commits on the branch.
- Raw `git commit` and `git push` are blocked by a hook. Do not try to route around it.

## Never
- Force-push (`--force`, `-f`, `--force-with-lease`, `+refspec`).
- Open or merge a merge request. The user opens it through Gearset.
- Commit or push to `master`, or to any branch you did not create for this story.
- Rewrite history on a pushed branch.
