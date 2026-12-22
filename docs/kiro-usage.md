# Kiro usage reference

Reference for the Kiro setup in this repo: what it covers, which agent to run, what every script and hook does, and the options each one takes.
For the story flow step by step and the "what blocks, how do I unblock it" table, see [kiro-workflow.md](kiro-workflow.md).
For a briefing to hand a cold session (state, open items, verified Kiro v3 facts), see [kiro-handoff.md](kiro-handoff.md).

Not deployed: `docs/`, `tests/` and `archive/` stay in the repo. Everything under `.kiro/` and `.local/scripts/` is deployed by `./dev-env`.

## 1. Scope

The setup exists so you can hand an agent a Jira story and get back verified work: read the story, resolve the project and org, build, test in dev, capture
evidence per acceptance criterion (AC), commit and push a feature branch, and move the story to In Code Review. Rules that matter are enforced by
hooks and scripts. The agent prompt only describes the flow.

| Project id | What | Repo | Dev / QA / UAT / Prod orgs |
|---|---|---|---|
| `bod` | Board of Directors Guest & Giving Travel Portal (comm org) | `~/Projects/comm-org` | `dev-sgv-comm` / `qa-commdata` / `uat-commdata` / `prod-communities` |
| `sgv-comm` | Southwest Gives, business and customer actions (comm org) | `~/Projects/comm-org` | same as `bod` |
| `sgv-emp` | Southwest Gives, employee actions (employee org) | `~/Projects/emp-org` | `dev-sgv-emp` / `qa-empinsight` / `uat-fc3swa` / `prod-employee` |
| `moments` | Moments (EIA), employee org | `~/Projects/emp-org` | `dev-moments` / `qa-empinsight` / `uat-fc3swa` / `prod-employee` |

The registry is `.kiro/projects.json` (locked). Default branch is `master`. Branches are `feature/<KEY>`. One Jira project (`CEO`) covers all four.

Data policy (enforced by `org-write-gate`):

| Env | Deploy | Record writes |
|---|---|---|
| dev | yes | yes (test records only) |
| qa, uat | never | only after you run `kiro-unlock --org <alias>` |
| prod | never | never (read-only, investigations only) |

## 2. Where things live

| Path | Purpose |
|---|---|
| `~/dev-env/.kiro/` | Source of truth for agents, steering, hooks, skills, `projects.json`, `LOCKED.md`, `commit-regex.txt`. Edit here, never in `~/.kiro` |
| `~/dev-env/.local/scripts/` | Source for the scripts below. Deployed to `~/.local/scripts` (on `PATH`) |
| `~/.kiro/` | Deployed copy. Kiro also keeps its own files here (`sessions/`, `settings/cli.json`) and `kiro-sync` leaves them alone |
| `~/story-runs/<KEY>/` | Per-story state: loop logs, screenshots, `acs.json`, `gate.json`. `~/story-runs/ACTIVE` points at the active story. Outside every repo |
| `~/story-runs/_mining/` | Session digests and proposed knowledge entries awaiting your review |
| `~/.kiro-locks/` | Grants you create with `kiro-unlock`. Never read or written by agents |
| `~/.kiro-notify/` | Notification timing state |
| `~/dev-env/.zshrc.local` | Secrets (Jira token, test-user passwords). Gitignored, not deployed, never read by agents |
| `~/dev-env/tests/` | Plain-bash tests |

After editing anything under `~/dev-env/.kiro` or `~/dev-env/.local/scripts`, deploy with `./dev-env` (or `kiro-sync` for `.kiro` only).
New Kiro sessions pick up the deployed files. A running session does not.

## 3. Agents

Start the story agent with:

```
kiro-cli chat --agent sf-agent        # or /agent inside a session
kiro-cli agent set-default sf-agent   # optional: make it the default (changes a global setting; you run it)
```

Hooks belong to the agent that carries them. Only `sf-agent` and `jira-agent` carry any, so the default agent (`kiro_default` / `vibe`) and the other agents
run without the gates. When `sf-agent` delegates to a sub-agent, `sf-agent`'s hooks fire for that sub-agent's tool calls.

| Agent | Use it for | Hooks |
|---|---|---|
| `sf-agent` | Whole story flow for BOD, SGV (comm and employee) and Moments. Delegates to the four below | all five gates, notifications, project resolver |
| `jira-agent` | Jira reads and the allowed writes through the `jira` CLI. Writes: comments, attachments, and three transitions on the active story only | `guard-paths`, `jira-gate` |
| `confluence-agent` | Confluence reads. Writes only to the CE space and the Moments Application EIA page tree, with your approval before each write | none |
| `gitlab-mcp` | GitLab reads (work items, merge requests, pipelines, repository) | none |
| `figma-agent` | Figma reads. Every write asks first | none |
| `hackathon` | Hackathon app work (Salesforce, minimal code) | none |
| `idea-generator` | Brainstorming app ideas | none |

`bod-dev` and `sf-dev` are retired and kept in `archive/kiro-agents/`.

### Talking to `sf-agent`

- **Run a story:** give it a key. "Work CEO-2345."
- **Morning list:** "what's on the list for today?" runs the read-only triage (`morning-triage`, section 5). It starts nothing.
- **Skeptical review:** say "put on skeptical goggles" to switch to the audit mode in `sf-base.md`.
- **If you did not name a project,** it asks. It never guesses a project or an org.

## 4. Steering and skills

| File | Loaded | Notes |
|---|---|---|
| `steering/safety.md` | always | Locked. Hard stop on missing access, locked files, secrets, orgs and data, Jira writes, git limits, honest reporting |
| `steering/git-workflow.md` | manual (`sf-agent` lists it) | Locked. Branches, commit and push rules, "never" list |
| `steering/sf-base.md` | manual (`sf-agent` lists it) | Free to edit. Operating style, Apex conventions, mobile-first LWC, PMD and Gearset, knowledge rules, skeptical goggles |
| `steering/bod-docs.md`, `cdp-console-debugging.md`, `release-prep.md` | manual | Reference material, load when needed |
| `skills/{bod,sgv-comm,sgv-emp,moments}/SKILL.md` | on demand | Project knowledge. The description decides when it loads. Each has a "To confirm with the user" section for known gaps |

Add a project: add it to `projects.json` (locked, so run `kiro-unlock` on it first), add `skills/<name>/SKILL.md`, then deploy. `tests/test_skills.sh` and
`tests/test_kiro_project.sh` check that the registry and skills agree.

## 5. Commands

All commands print usage with `--help` except `kiro-unlock` (run it with no arguments). Exit codes are listed where a caller needs them.

### `kiro-sync [--dry] [--prune]`
Deploys `~/dev-env/.kiro` to `~/.kiro` without `rm -rf` and without touching Kiro's own files.
- `--dry` show what would change, change nothing
- `--prune` also delete deployed files that no longer exist in the source. `./dev-env` runs it with `--prune`
- Env: `KIRO_SRC`, `KIRO_DEST` (tests)

### `kiro-unlock` (you run this, the agent cannot)
Grants approval for a locked edit or a QA/UAT write.
```
kiro-unlock <path>... [--uses N] [--minutes M]     locked file(s). Default 1 use, 15 minutes
kiro-unlock --org ALIAS [--uses N] [--minutes M]   qa/uat record writes. Default 3 uses, 30 minutes
kiro-unlock --list                                 show active grants
kiro-unlock --clear                                remove all grants
```
Prod cannot be unlocked. Secret files (`.zshrc.local`, `secrets.json`, `~/.ssh/**`...) have no grant at all.

### `kiro-project`
Resolves the project, repo and orgs from `projects.json`.
```
kiro-project resolve [--cwd DIR] [--text TEXT | --text-file FILE | --text-stdin] [--project ID]
                                  exit 0 RESOLVED, exit 3 ASK (candidates and why)
kiro-project show ID              one project block
kiro-project list                 project ids
kiro-project org ID ENV           org alias for dev|qa|uat|prod
kiro-project classify ALIAS       env of an org alias and the projects using it (exit 1 if unknown)
kiro-project policy ENV           data policy JSON
kiro-project regex                commit regex, verbatim
kiro-project hook                 userPromptSubmit hook: prints project context once per session
```
Env: `KIRO_PROJECTS` overrides the registry path.

### `kiro-story`
Per-story state and the active-story pointer that the Jira write gate checks.
```
kiro-story start KEY [--project ID]   create ~/story-runs/KEY/ and make it active
kiro-story active                     print the active key (exit 1 if none)
kiro-story dir [KEY]                  print the story directory
kiro-story end                        clear the active story (evidence stays)
```

### `jira`
```
jira preflight                          config, auth and project access. Run first
jira sprint | upcoming                  your stories in the current / next sprint
jira view KEY [--rich]                  --rich: all comments, struck-through check, attachments, links
jira feature KEY [--rich]               a feature and its child work items
jira releases | release VERSION         fix versions, and the work items in one
jira status KEY [STATUS]                list transitions, or move the issue
jira comment KEY MESSAGE                markdown subset (tables, lists, [x] tasks, ~~strike~~, code)
        [--file F | --stdin] [--plain] [--embed]
jira attach KEY FILE...                 refuses credential-looking files
jira ac-get KEY [--json]                show the Acceptance Criteria field
jira ac-set KEY --md-file F | --json-file F [--apply]
                                        dry run with a diff by default. --apply only after you approved that exact diff
```
Exit codes: `0` ok, `1` error, `70` `JIRA_HARD_STOP` (access failed, stop and fix), `71` `SOFT_BLOCK` (transition unavailable, keep working, tell the user it needs the product owner).
Config comes from `.zshrc.local`: `JIRA_BASE_URL`, `JIRA_EMAIL`, `JIRA_API_TOKEN`, `JIRA_BOARD_ID`, `JIRA_ACCOUNT_ID`, `JIRA_PROJECT_KEY`.

### `morning-triage [--upcoming] [--cwd DIR]`
Read-only. Lists your sprint stories in Jira's order (it never re-ranks), each with status, project and dev org. It also lists stories that cannot start,
the questions to answer first, and stories that share a dev org and so must run one at a time. `--upcoming` adds the next sprint. Exit `70` on a Jira hard stop.

### `kiro-branch`
```
kiro-branch start KEY [--repo DIR] [--stash | --carry]
                                     fetch, then create feature/KEY from the latest origin/master (or resume it)
kiro-branch sync [--repo DIR]        merge latest origin/master into the feature branch (aborts cleanly on conflict)
kiro-branch status [--repo DIR]      branch and how it relates to origin/master
```
With uncommitted tracked changes, `start` refuses and lists them unless you are already on `feature/KEY`.
`--stash` parks them as `kiro: <branch> before KEY <time>` and prints the restore command. `--carry` brings them onto the story branch.
Untracked files are never touched. `sync` needs a clean tree. Never rebases or forces. Exit `0` ok, `1` refused, `2` usage.

### `sf-loop`
One dev-only iteration: deploy, run named Apex tests with coverage, run PMD. Never commits.
```
sf-loop run KEY --project ID --tests A,B [--source-dir PATH ...] [--manifest FILE] [--no-deploy]
            [--pmd-ruleset FILE [--pmd-changed | --pmd-files F,F]] [--repo DIR]
sf-loop status KEY       iterations used and latest result
sf-loop reset KEY        clear the iteration counter (you run this, not the agent)
```
Results go to `~/story-runs/KEY/loop-N/` and `loop-latest.json`. Cap is 5 (`SF_LOOP_CAP`). Zero tests run is not green.
Exit `0` green, `1` not green, `2` usage or refused, `3` cap reached, `70` environment problem (org not authenticated, `sf` missing).

### `ui-shot`
Headless Chrome (DevTools Protocol, no Playwright) screenshots of the dev org, one per acceptance criterion.
```
ui-shot KEY --project ID --steps FILE.json [--login org|password|none] [options]
ui-shot KEY --project ID --page /lightning/o/Case/list --ac 1 --slug case-list [--desc "..."] [options]
```
Login modes:
- `org` (default): `sf org open --url-only` admin session, no password. For Experience users add "Log in to Experience as User" click steps.
- `password`: `--login-url URL`, `--user-var NAME` or `--username U`, `--pass-var NAME_PASSWORD`, optional `--user-sel`, `--pass-sel`, `--submit-sel`.
  The password is read from `.zshrc.local` at run time. First rejected login blanks that variable and stops (no retry).
- `none`: the steps navigate on their own.

Steps file: a JSON array of `{"goto": path}`, `{"wait": css}`, `{"click": css}`, `{"type": {"selector": css, "text": "..."}}`, `{"sleep": ms}`,
`{"assert_text": "..."}`, `{"shot": {"ac": 1, "slug": "...", "desc": "...", "full": false}}`. Selectors pierce open shadow roots.
Output: `~/story-runs/KEY/shots/KEY-AC<n>-<slug>.png` plus `shots/manifest.json` with checksums.
Dev only. It cannot set a phone or tablet viewport yet, and it cannot pass SSO or MFA.
Exit `0` ok, `1` step failed, `2` usage or refused, `5` login rejected (variable blanked), `6` login uncertain (MFA or unknown page), `70` environment problem (Chrome, Node 22 or newer, or org auth).
Env: `CHROME_BIN`, `SF_BIN`, `STORY_RUNS_DIR`.

### `kiro-cred-reset VAR`
Blanks one password variable (`*_PASSWORD`, `*_PASS`, `*_PWD`) in `.zshrc.local` and changes nothing else. Used after a rejected login. Then you set the new value and tell the agent "updated".

### `story-evidence`
The gate between "I think it passes" and In Code Review.
```
story-evidence init KEY                       read the ACs from Jira, write ~/story-runs/KEY/acs.json (skeleton)
story-evidence check KEY                      verify evidence, write gate.json. Exit 0 passed, 1 not passed
story-evidence post KEY                       only if passed: attach screenshots, post the AC evidence table
story-evidence transition KEY [--repo DIR]    only if passed, posted and pushed: move to In Code Review
```
`gate.json` has two flags. `code_tested` (latest `sf-loop` green with at least one test, or a `--no-tests` run that sf-loop confirmed has no Apex) is what `kiro-commit` needs. `passed` (every AC passes with cited, verified evidence) is what In Code Review needs.
An unverifiable AC (email, async job, another system) blocks In Code Review, not the push.

### `kiro-commit`
The only way a story's work gets committed and pushed.
```
kiro-commit --type TYPE --key KEY --msg "description" [--scope "word word"] [--breaking]
            [--add PATH ...] [--repo DIR] [--no-push] [--dry-run]
```
Builds `TYPE[(scope)][!]: KEY description`. It checks, in order: registered repo, type and key and message against the commit regex, HEAD is on `feature/KEY`,
branch contains the latest `origin/master`, staged files exist and none look like credentials, and a green `sf-loop` was recorded for exactly these files.
It never force-pushes, never uses `--no-verify` and never opens a merge request. Types: `breaking bug build chore ci docs feat fix major minor patch perf refactor revert style test`.
`--add` stages exactly the listed paths. Exit `0` ok, `1` refused or failed, `2` usage.
`~/dev-env` itself is exempt from the regex and these gates.

### `session-digest`
Condenses past Kiro sessions into a reviewable digest for knowledge mining. Reads only your prompts and the assistant's text, never tool output. Both v2 and v3 session layouts.
```
session-digest --cwd-contains moments [--cwd-contains X ...] [--since 2026-07-01] [--limit 40] [--out FILE]
session-digest --list                  sessions per working-directory name
```
Output goes to `~/story-runs/_mining/`. Nothing lands in a skill until you review it.

### `tests/run [name-filter]`
Runs `tests/test_*.sh` (about 1,000 checks, around 5 minutes). `tests/run sf_loop` runs one file.

## 6. Hooks

All hooks fail closed: an error blocks the call, because Kiro treats a hook exit code of 1 as "allow". Exit `2` blocks and holds under `--trust-all-tools`.

| Hook | Event | Blocks |
|---|---|---|
| `guard-paths.py` | preToolUse, every tool | Writes to anything in `LOCKED.md` without a grant. Any read or write of secret files. `kiro-unlock`. Shell redirects, `sed -i` and `tee` against locked paths. Kiro's `createHook` tool |
| `jira-gate.py` | preToolUse, shell | Jira writes to any story other than the active one. Transitions other than the three allowed. `ac-set --apply` without approval |
| `git-gate.py` | preToolUse, shell | In `comm-org` and `emp-org` only: `git commit`, `push`, `rebase`, `cherry-pick`, `revert`, `merge`, `pull`, branch and tag deletes, `checkout -B`, `git config` writes and aliases, and merge-request creation through `glab` or `gh`. Allowed: read-only git, `add`, `stash`, `reset` (any mode), `restore`, `clean`, `checkout`/`switch` (including `-f`) and `worktree`. `~/dev-env` is exempt |
| `org-write-gate.py` | preToolUse, shell | Prod writes. Deploys outside dev. QA/UAT writes without `kiro-unlock --org`. Unregistered org aliases |
| `notify.py` | `stop`, `userPromptSubmit` | Nothing. Posts a system notification when a turn runs over 60 seconds, or ends asking for input or on a hard stop |

Notification env: `KIRO_NOTIFY_SECONDS` (default 60), `KIRO_NOTIFY_OFF=1` to silence.
If no banner appears, allow your terminal app in System Settings > Notifications.

## 7. Locked, free and secret

Defined in `.kiro/LOCKED.md`.
- **Locked:** `LOCKED.md`, `projects.json`, `commit-regex.txt`, `hooks/**`, `settings/mcp.json`, `agents/*.json`, the Jira, Confluence and GitLab agent prompts, `safety.md`, `git-workflow.md`, the dotfiles installer,
  the `kiro-*`, `jira*`, `sf-loop`, `ui-shot*` and `story-evidence` scripts, project repos' `.git/**`, and the tool-written evidence files in `~/story-runs`.
  An agent edit needs a grant: review the diff it shows, run `kiro-unlock '<path>'`, tell it to retry.
- **Free (the agent edits and reports):** `steering/sf-base.md`, `agents/sf-agent.txt`, `skills/**`, `prompts/**`.
- **Secret (no grant exists):** `.zshrc.local`, `~/.kiro/secrets.json`, `~/.kiro-locks/**`, `~/.ssh/**`, `~/.aws/credentials`, `~/.netrc`.

## 8. Known limits

- Hooks stop mistakes and an agent that wanders. They are not a sandbox against someone with a shell.
- The default agent and `confluence-agent`, `gitlab-mcp`, `figma-agent`, `hackathon` and `idea-generator` run without the gates.
- Under `--trust-all-tools`, Kiro's own prompt for `ac-set --apply` disappears. The dry-run diff, the Jira gate and a `deny` rule remain.
- `sf-loop` against a real org and `ui-shot` against the real SGV and Moments sites have not been exercised yet. Expect to tune waits and selectors.
- Mid-turn approval-prompt notifications are not implemented.
