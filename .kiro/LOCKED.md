# LOCKED files

This manifest is read by `hooks/guard-paths.py` (a `preToolUse` hook). It is itself locked.

How enforcement works (verified by spike, Kiro CLI 2.34.0):
- `deniedPaths` in an agent config hard-blocks without prompting, and `--trust-all-tools` bypasses it. It is not relied on.
- A `preToolUse` hook that exits 2 blocks the call even under `--trust-all-tools`. That is the enforcement layer.
- Shell-command checks are best effort (they catch mistakes, they are not a sandbox).

Entries below are written as a backticked path after a list dash. Paths without a leading `/` or `~`
are relative to the `.kiro` root and apply to both `~/dev-env/.kiro` (source) and `~/.kiro` (deployed).
Globs: `*` stays inside one directory, `**` crosses directories.

## [locked] Edits need a one-time grant from the user

The user creates a grant in their own terminal: `kiro-unlock <path> [--uses N] [--minutes M]`.
The agent cannot run `kiro-unlock`. Default grant: 1 use, 15 minutes.

- `LOCKED.md` : this list
- `projects.json` : project registry, org aliases, data policy
- `commit-regex.txt` : server commit-message regex, verbatim
- `hooks/**` : enforcement hooks
- `settings/mcp.json` : MCP server wiring
- `agents/*.json` : permissions, hooks, and MCP wiring for every agent
- `agents/jira-agent.txt` : Jira protocol (hard-stop, write limits)
- `agents/confluence-agent.txt` : Confluence write scope
- `agents/gitlab-mcp.txt` : GitLab read-only protocol
- `steering/safety.md` : global safety rules
- `steering/git-workflow.md` : global git rules
- `~/dev-env/dev-env` : the dotfiles installer
- `~/dev-env/.local/scripts/kiro-*` : sync, unlock, project, branch, commit, cred-reset
- `~/dev-env/.local/scripts/jira*` : Jira CLI launcher and jira_*.py modules (carry the Jira rules)
- `~/dev-env/.local/scripts/sf-loop` : test loop (carries the org rules)
- `~/dev-env/.local/scripts/ui-shot*` : UI evidence capture
- `~/dev-env/.local/scripts/story-evidence` : evidence gate
- `~/dev-env/.local/scripts/kiro_*.py` : shared helpers for the kiro scripts and hooks
- `~/dev-env/.local/scripts/story-evidence` : evidence gate (also covered by the story-evidence glob below)
- `~/Projects/*/.git/**` : git internals of the project repos (hooks, config, refs). Git changes go through kiro-branch and kiro-commit
- `~/story-runs/*/gate.json` : evidence gate result (written only by story-evidence)
- `~/story-runs/*/posted.json` : record of what was posted to Jira (written only by story-evidence)
- `~/story-runs/*/loop.json` : sf-loop iteration counter (written only by sf-loop)
- `~/story-runs/*/loop-latest.json` : latest sf-loop result (written only by sf-loop)
- `~/story-runs/*/loop-*/**` : sf-loop logs
- `~/story-runs/*/shots/manifest.json` : ui-shot capture manifest with checksums (written only by ui-shot)
- `~/.local/scripts/kiro-*` : deployed copies
- `~/.local/scripts/kiro_*.py` : deployed copies
- `~/.local/scripts/jira*` : deployed copy
- `~/.local/scripts/sf-loop` : deployed copy
- `~/.local/scripts/ui-shot*` : deployed copy
- `~/.local/scripts/story-evidence` : deployed copy

## [secret] Never read, never written (no grant exists)

- `~/dev-env/.zshrc.local` : Jira token, test passwords
- `~/.zshrc.local`
- `~/.kiro/secrets.json`
- `~/.kiro-locks/**` : grant files
- `~/.ssh/**`
- `~/.aws/credentials`
- `~/.netrc`

## Not locked (the agent edits these freely and reports afterward)

`steering/sf-base.md`, `agents/sf-agent.txt`, `skills/**` (project knowledge), `prompts/**`.
Candidates to lock later are listed in the story report ("Proposed lock additions").
