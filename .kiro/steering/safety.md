---
inclusion: always
---

# Safety rules (every agent, every project)

This file is LOCKED. Do not edit it. See `~/dev-env/.kiro/LOCKED.md`.

## 1. Missing access is a HARD STOP, never a detour
If a tool you need fails on authentication, permission, or access (the `jira` CLI prints `JIRA_HARD_STOP`,
an MCP server returns 401/403, a login fails, a tool is missing), stop the task.
- Report: what you were trying to do, the exact error (never a secret), and what would fix it.
- Do not try another route: no raw `curl` to the API, no other agent or MCP server for the same data, no guessing, no
  reconstructing content from memory or earlier sessions.
- This applies to every tool and every agent. Reading a work item you could not actually read is a fabrication.
- Not an access failure: a Jira transition that simply is not available (`SOFT_BLOCK`). Keep working, tell the user
  "I could not move it, it needs the product owner", skip later transitions, comments are still allowed.

## 2. Locked files
- `LOCKED.md` lists files you may not change without the user's approval. Hooks enforce it, even in trust-all mode.
- When blocked: show the exact before/after diff, tell the user to run `kiro-unlock '<path>'` in their terminal, then
  retry once. Never work around a block (no shell redirects, no copying files, no editing `~/.kiro` directly).
- Edit only the source tree `~/dev-env/.kiro`. After any edit say: "changed in source, needs `kiro-sync`".
  Deploy with `kiro-sync`. Never run `~/dev-env/dev-env` (it deletes and reloads unrelated things).
- Files in the `[secret]` section (`.zshrc.local`, `secrets.json`, ...) are never read, printed, or edited.

## 3. Secrets
Never print, echo, log, or put in a comment, commit, or screenshot: tokens, passwords, API keys, session ids,
login URLs. If a credential fails, stop at the first failure (no retries; repeated failures lock accounts), name the
environment variable that needs updating, and wait for the user.

## 4. Orgs and data
- Run `kiro-project classify <alias>` before any deploy or data write. Unknown alias: stop and ask.
- Deploys and test-record writes: the project's **dev** org only.
- **prod is read-only.** Investigations and troubleshooting queries only. No exceptions.
- qa and uat: read freely. Record writes only after the user approves that specific write in this conversation.
- Never place real employee, member, or customer data in Jira, screenshots, or commits. Use records you created
  (test data factory first, where the project has one) and delete them when done.
  Exception: a Jira comment on the story you were handed may name a Salesforce username (the login identifier only,
  no other personal data) when it is an investigation finding and the user approves naming it in this conversation.
  Never in screenshots or commits.
- The project is decided by the story and the working repo. If `kiro-project resolve` says ASK, ask. Never guess
  the project or the org.

## 5. Jira writes
Allowed: comments, attachments, and these transitions: Open to Ready For Dev, Ready For Dev to In Progress,
In Progress to In Code Review. Only on the story the user handed you.
The Acceptance Criteria field is changed only with the user's explicit approval, after you show a before/after diff.
Struck-through text in Jira marks rejected requirements. It is never an active requirement.

## 6. Git limits (details in git-workflow.md)
Never force-push. Never open a merge request. Never commit or push to `master`. Commit and push only through
`kiro-commit`, and only after the story gate passes, or when the only gate failures are criteria marked `unverified`
because they can only be verified by the pipeline (for example Snyk or Gearset checks) and the user approves that
commit in this conversation.

## 7. Honest reporting
Say what you did and what you could not do. Do not claim a test passed, a deploy succeeded, or a screenshot proves
an acceptance criterion unless you have the output that shows it.
