# Kiro story workflow (Salesforce)

Source of truth: `~/dev-env/.kiro` and `~/dev-env/.local/scripts`. Never edit `~/.kiro` directly: `./dev-env` deploys both
(`.kiro` through `kiro-sync --prune`: no `rm -rf`, Kiro's own files such as `settings/cli.json` are spared).
Tests: `~/dev-env/tests/run` (plain bash, no framework, about 1000 checks, ~5 minutes; `tests/run <name>` runs one file).
This file is not deployed.

## One story, start to finish
Hand `sf-agent` a story key. It does the following; hooks enforce the rules, the prompt only describes the flow.

| Step | Tool | What stops a mistake |
|---|---|---|
| Read the story | `jira-agent` -> `jira preflight`, `jira view KEY --rich` | access failure = `JIRA_HARD_STOP`, no workaround. Struck-through text is shown as ~~rejected~~ |
| Pick project and org | `kiro-project resolve` | unclear = ASK (needs a clear margin; it never guesses) |
| Move status | `jira status` (Open > Ready For Dev > In Progress) | unavailable transition = `SOFT_BLOCK`: keep working, tell the user it needs the PO |
| Branch | `kiro-branch start KEY` | dirty tree = refuse and list it; `--stash` parks other work, `--carry` keeps the story's own; cut from latest `origin/master` |
| Test in dev | `sf-loop run KEY ...` | dev org only, capped at 5, zero tests = not green; records a fingerprint of the files tested |
| Screenshots | `ui-shot KEY ...` | dev only; first rejected login = stop, blank the password variable, no retry |
| Verdicts | edit `~/story-runs/KEY/acs.json`, `story-evidence check KEY` | a "pass" must cite a test that is passing in the log, or a checksummed screenshot for that AC |
| Commit + push | `kiro-commit` | needs a green loop for exactly these files; commit regex; branch name; based on latest master; never `--no-verify`, never force |
| Evidence + status | `story-evidence post`, `story-evidence transition` | In Code Review only if every AC passed, evidence posted, branch pushed |
| Done | summary (about six lines) + system notification | |

State per story lives in `~/story-runs/KEY/` (logs, screenshots, `acs.json`, `gate.json`). Tools write the evidence files; the agent cannot.

## What blocks, and how you unblock it
| You see | Meaning | You do |
|---|---|---|
| `LOCKED: <path>` | a locked file (see `LOCKED.md`) | review the diff the agent showed; run `kiro-unlock '<path>'` (1 use, 15 min), tell it to retry |
| `ORG GATE: ... needs the user's approval` | write or test run on a qa/uat org | run `kiro-unlock --org <alias>` (3 uses, 30 min). Deploys to qa/uat and anything on prod are never allowed |
| `JIRA_HARD_STOP` | Jira access broke | fix the token/permission in `~/dev-env/.zshrc.local`, open a new shell |
| `SOFT_BLOCK` | a status transition is unavailable | usually the parent feature; take it to the PO. Work continues |
| `LOGIN REJECTED` / `CREDENTIAL MISSING` | test-user password wrong | set the named variable in `.zshrc.local`, say "updated" |
| `CAP REACHED` | 5 sf-loop iterations used | decide how to proceed; `sf-loop reset KEY` is yours to run |
| `GIT GATE` | raw commit/push/merge/rebase, branch deletes, MR | the message names the tool to use instead |

## Common changes
- **Add a project:** edit `.kiro/projects.json` (locked: `kiro-unlock` it), add `.kiro/skills/<name>/SKILL.md`, then `./dev-env`. Tests in `test_skills.sh` and `test_kiro_project.sh` check the registry and skills agree.
- **Change a rule:** the rules live in `steering/safety.md` and `steering/git-workflow.md` (locked). Hooks in `.kiro/hooks/` do the enforcing; add a test with it.
- **Add knowledge:** the agent may edit `skills/*` and `steering/sf-base.md` on its own and reports it. Mined suggestions wait in `~/story-runs/_mining/*-PROPOSED.md` until you approve them.
- **Mine more history:** `session-digest --cwd-contains comm-org --limit 15` (reads only your prompts and my answers, never tool output).
- **Silence notifications:** `KIRO_NOTIFY_OFF=1`; change the threshold with `KIRO_NOTIFY_SECONDS` (default 60).

## Kiro v3 (what changed, what we did)
Kiro auto-upgraded to v3 (`chat.agentEngine: v3`, `chat.enableAutoAgentUpgrade: true` in `~/.kiro/settings/cli.json`). Verified findings:
- **Prompts:** v3 rejects `file://~/...` in `prompt` and silently skips the agent. Every agent now uses `file://./<name>.txt`, resolved next to the JSON. `kiro-cli agent validate` accepts both forms, so `tests/test_sf_agent.sh` checks it.
- **Agent files** are in the universal format (`kiro-cli agent upgrade`), which v2 and v3 both load. Re-running the upgrade is a no-op, so `./dev-env` no longer churns `*.json.bak` files. `kiro-sync` leaves Kiro's `*.bak` and `agent_config.json.example` alone.
- **Hooks** under v3 get no `tool_tags`, different tool names (`fs_write`, `str_replace`, `read_file`, `execute_bash`...), a `Stop` event without `assistant_response`, and `fs_write` takes `text` not `content`. The guard classifies by name or tag; `notify.py` reads the reply from `~/.kiro/sessions/<workspace>/sess_<id>/messages.jsonl`. `createHook` (a v3 tool that registers commands) is blocked.
- **`permissions` rules** replace regex `allowedCommands`. A `deny` rule beats an allow rule and holds under `--trust-all-tools` (v2's `deniedPaths` did not). Shell rules match the whole command, so `;`, `&&`, `|` and `$(...)` do not slip through. Our "never" commands (commit, push, reset, `kiro-unlock`, `sf org display`, `Done`, `--apply`...) are deny rules.
- **Delegation:** a sub-agent does not use its own `permissions` allow list or its own hooks. The parent's hooks do fire for the sub-agent's tool calls, so `sf-agent`'s gates cover delegated Jira work. Headless, a delegated shell command needs `--trust-all-tools` on the parent.
- **Agent discovery:** use `/agent` or `kiro-cli chat --agent sf-agent`; the default agent in v3 is not `sf-agent`, and the default agent carries none of our hooks.

## Limits you should know about
- Enforcement is in hooks that run before each tool call. They stop mistakes and an agent that wanders; they are not a sandbox against a determined user of a shell.
- `ac-set --apply` (changing the Acceptance Criteria) is guarded by a dry-run diff, the Jira write gate and Kiro's own prompt. Under `--trust-all-tools` the prompt disappears.
- Mid-turn approval-prompt notifications are not implemented (cannot be observed headlessly). Notifications fire at the end of a turn.
- `ui-shot` cannot get past SSO/MFA. The SGV employee site needs a test user with a password variable.
- Hooks only protect agents that carry them: `sf-agent` and `jira-agent`. The default agent (`kiro_default`, and v3's `vibe`) has none.
- Under v3, a delegated sub-agent skips its own hooks; the parent's hooks cover it. Run `jira-agent` directly only when you want its own hooks.

## Proposed additions to `LOCKED.md` (each one closes a way to weaken the checks)
1. `~/Projects/*/pmd_gearset_standard_ruleset.xml`: `sf-loop` runs PMD with the repo's ruleset. An agent that edits the ruleset can turn findings off and get a green run.
2. `~/Projects/*/.gitlab-ci.yml` and `~/Projects/*/sfdx-project.json`: pipeline and package definitions.
3. `~/dev-env/.zshrc`, `.zsh_profile`, `.gitconfig` and their `~/` copies: shell startup files could define an alias or function that wraps `git` or `sf` and hides what runs.
4. Existing Apex test files. Path rules cannot say "edit but not delete or weaken". Better: a `kiro-commit` check that refuses when an existing `*Test.cls` is modified or removed unless you pass an explicit flag. Not built yet.

## Open questions
- Which Moments repo is current: `emp-org` (`master`) or `swa-ee-org` (`SWA-EIA-develop`, still on disk, its Husky hook is broken)?
- EIA test-data factory: class name and how to run it. Which test user per use case (for example Rachel Loudermilk)?
- SGV employee site login: URL, test user, and password variable name.
- Experience Cloud "Login As" selectors for the comm org (the `sf-vim-motions` extension has a working URL pattern).
