# Handoff: Kiro story-workflow harness (as of 2026-11-05 ~11:00 CT)

Feed this whole file to the next session. It is written so a cold reader can continue without the previous conversation.
Companion doc for the user-facing description: `docs/kiro-workflow.md` (flow table, how to unblock, limits, v3 notes).

## 0. First five minutes for the next session
1. **Which agent am I?** If you are `sf-agent` or `jira-agent`, the guard hooks are active: edits to anything in `LOCKED.md` need the user to run `kiro-unlock '<path>'` first (show the diff, ask, retry once). If you are the default agent (`kiro_default` / `vibe`) you have no hooks, so you can edit locked files directly. **Say which situation you are in before editing harness files.**
2. Read section 6 (open items) and ask the user which to do. Do not start CEO-2345 or any story unless asked: the user runs the first real story themselves.
3. Never print or read `~/dev-env/.zshrc.local` (secrets). Tokens were rotated on 2026-11-05; the user reviewed the diffs of `safety.md`, `jira-agent.json/.txt` and `LOCKED.md` and approved them.
4. Verify before trusting: run `cd ~/dev-env && tests/run` (about 5 minutes, expect `ALL PASSED`, 1,090 checks). `tests/run <name>` runs one file.

## 1. The goal and the user
- The user is a Salesforce dev/lead working stories for four projects under one Jira project (`CEO`): **BOD**, **SGV comm org**, **SGV employee org**, **Moments (EIA)**.
- Goal: hand over a story key, get verified work back: Jira read -> project context -> questions -> implement -> unattended dev test loop with AC-mapped screenshots -> short summary -> proper branch/commit/push -> Jira to In Code Review. Higher goal: in the morning say "what's on the list for today?" and have it worked. The single-story loop must prove itself first ("work the whole list" mode comes later).
- Style the user wants: short, plain, no filler; honest about what was and was not verified; ask when unclear; hard-stop (do not detour) when Jira/tool access fails; show a diff before changing locked files; dislikes stray files at the root of `~/dev-env` (it is his dotfiles repo; docs live in `docs/`, archived agents in `archive/`).
- The user will run the first real story himself, in a **new** session with `sf-agent`, after running `./dev-env`. That story is **CEO-2345** ("SWAGives | Automate T4T Approvals", Ready for Dev, 10 ACs, none struck, parent EP-2421). Expect the project resolver to return **ASK** (see 6).

## 2. Hard rules the harness enforces (do not weaken)
- **Jira:** access failure = `JIRA_HARD_STOP` (exit 70), stop, no other route. Transition unavailable = `SOFT_BLOCK` (exit 71): keep working as if In Progress, tell the user it needs the PO (Bethany), skip later transitions, comments still allowed. Writes only on the active story (`kiro-story start KEY`). Transitions allowed: Open -> Ready For Dev -> In Progress -> In Code Review, and In Code Review needs `~/story-runs/KEY/gate.json` with `passed:true`. Acceptance Criteria (`customfield_10054`) changed only after a dry-run diff the user approved (`jira ac-set` dry run, then `--apply`). Struck-through text = rejected requirement.
- **Orgs:** deploys and test-record writes in the project's **dev** org only. Prod read-only, always. QA/UAT: reads fine; record writes/test runs need the user to run `kiro-unlock --org <alias>` (3 uses, 30 min); deploys to QA/UAT go through Gearset, never the CLI. Unregistered aliases (prod-commdata, empinsdev1, empuat1, hack, corgprtsbx...) are blocked for writes.
- **Git (project repos only; `~/dev-env` is exempt):** branch `feature/<KEY>` per story from latest `origin/master`; commit/push only via `kiro-commit` (regex, branch, base-is-latest-master, no `--no-verify`, never force, never open MRs: the user does MRs in Gearset). `kiro-commit` also requires a green `sf-loop` recorded for exactly the files being committed (fingerprint). Unverified ACs block In Code Review, not the push.
- **Locked files:** `LOCKED.md` lists them (hooks, agents/*.json, projects.json, commit-regex.txt, steering/safety.md, steering/git-workflow.md, the jira/kiro-*/sf-loop/ui-shot/story-evidence scripts, `~/Projects/*/.git/**`, and the evidence files in `~/story-runs/*/`). `[secret]` paths (`.zshrc.local`, secrets.json, ssh, aws creds, `.kiro-locks`) are never read or written. Agents cannot run `kiro-unlock`, `sf-loop reset`, `kiro-cli settings|mcp|login|agent create`.
- **Data:** never put real employee/member/customer data into Jira, screenshots or commits. Use test records (EIA test data factory first for Moments) and delete them.
- **Free-edit tier (agent edits, then reports):** `skills/*`, `steering/sf-base.md`, `agents/sf-agent.txt`.

## 3. Project registry (`.kiro/projects.json`, locked)
| Project | Repo | dev / qa / uat / prod |
|---|---|---|
| bod | `~/Projects/comm-org` | dev-sgv-comm / qa-commdata / uat-commdata / prod-communities |
| sgv-comm | `~/Projects/comm-org` | same as bod |
| sgv-emp | `~/Projects/emp-org` | dev-sgv-emp / qa-empinsight / uat-fc3swa / prod-employee |
| moments | `~/Projects/emp-org` | dev-moments / qa-empinsight / uat-fc3swa / prod-employee |
Business/customer actions are comm org; employee actions are emp org. Both repos' default branch is `master`. Data quality: BOD qa/uat ok; SGV and Moments prod = source of truth (read-only), uat good, dev/qa junk. Commit regex lives verbatim in `.kiro/commit-regex.txt` (server-side push rule; keep the local check even if the server rule is off).

## 4. What exists (all in `~/dev-env`, none committed to git yet)
**Scripts** (`.local/scripts/`, deployed to `~/.local/scripts`, on PATH): `jira` (launcher) + `jira_core.py` + `jira_writes.py`; `kiro-project`, `kiro-story`, `kiro-branch`, `kiro-commit`, `kiro_git.py` (shared helpers incl. `tree_fingerprint`, `org_env`), `kiro-unlock`, `kiro-sync`, `kiro-cred-reset` + `kiro_cred.py`, `sf-loop`, `ui-shot` + `ui-shot-engine.js` (Chrome DevTools Protocol, no Playwright), `story-evidence`, `morning-triage` (read-only), `session-digest` (mining; reads v2 and v3 session layouts).
**Hooks** (`.kiro/hooks/`): `guard-paths.py` (locked/secret paths; engine-agnostic), `jira-gate.py`, `git-gate.py`, `org-write-gate.py`, `notify.py` (macOS notification: turn over 60s or waiting on the user; confirmed working with the Glass chime). All fail closed on internal errors (exit 1 would mean "allow" in Kiro).
**Agents** (`.kiro/agents/`): `sf-agent` (the story agent), `jira-agent`, `confluence-agent`, `gitlab-mcp`, `figma-agent`, `hackathon`, `idea-generator`. `bod-dev` and `sf-dev` are archived in `archive/kiro-agents/`. All are in Kiro's universal format with `file://./<name>.txt` prompts.
**Steering** (`.kiro/steering/`): `safety.md` (always loaded, locked), `git-workflow.md` and `sf-base.md` (manual; `sf-agent` lists them in resources), `bod-docs.md`, `cdp-console-debugging.md`, `release-prep.md` (manual).
**Skills** (`.kiro/skills/{bod,sgv-comm,sgv-emp,moments}/SKILL.md`): loaded on demand via `skill://`; each has a "To confirm with the user" section for gaps.
**Tests** (`tests/`, plain bash, run via `tests/run`): one `test_*.sh` per component plus `mock_jira.py`, `jira_fixtures.py`, `ui_fixture_server.py`, `lib.sh`.
**Docs:** `docs/kiro-workflow.md`, this file. **Not deployed:** `docs/`, `tests/`, `archive/`.
**Runtime state** (outside the repo): `~/story-runs/<KEY>/` (logs, screenshots, `acs.json`, `gate.json`), `~/story-runs/_mining/` (session digests; `moments-batch1-PROPOSED.md`), `~/.kiro-locks/` (grants), `~/.kiro-notify/`.

## 5. Kiro v3 facts (verified by experiment, kiro-cli 2.37.1; the user's settings have `chat.agentEngine: v3`, `chat.enableAutoAgentUpgrade: true`)
- `prompt` must be `file://./x.txt` (relative to the agent JSON); `file://~/...` makes v3 skip the agent. `resources` accept `file://~/`, absolute and cwd-relative, and `skill://~/.kiro/skills/*/SKILL.md`.
- Hook events: PascalCase `hook_event_name`, **no `tool_tags`**, tool names `fs_write` (input `path`,`text`), `fs_append`, `str_replace`, `delete_file`, `read_file`, `grep_search`, `file_search`, `list_directory`, `execute_bash`, `code`, `invoke_sub_agent`, `createHook`. `Stop` has no `assistant_response`: read the reply from `~/.kiro/sessions/<workspace>/sess_<id>/messages.jsonl` (`payload.type == "assistant"`). `agentSpawn` stdout reaches the model under v3 (it did not under v2), but project context is printed from `userPromptSubmit` once per session, which works on both.
- `permissions.rules` (capability `shell`/`fs_write`/`fs_read`/`subagent`/`skill`, effect `allow`/`deny`): shell globs match the **whole** command (compounds with `;`, `&&`, `|`, `$()` are not auto-approved); **deny beats allow and holds under `--trust-all-tools`**. A hand-edited `permissions` block is left alone by `kiro-cli agent upgrade` ("out of sync (not rebuilt)"). `kiro-cli agent validate` does not catch bad prompt URIs.
- A **delegated sub-agent does not use its own hooks or its own allow list**; the **parent's hooks do fire** for its tool calls (proved: `sf-agent`'s `jira-gate` blocked a delegated write to a non-active story). Headless delegation needs `--trust-all-tools` on the parent.
- Local agents resolve from the **cwd**: a drill must `cd` into the sandbox directory that holds `.kiro/agents/`, otherwise the old deployed agent loads.

## 6. Open items
**User actions**
- Run `./dev-env` again (the last run, ~10:08, was before the v3 fixes), then start `kiro-cli chat --agent sf-agent` for CEO-2345. Optionally `kiro-cli agent set-default sf-agent` (a settings change the agent may not do).
- Delete the test attachment on CEO-2452 (a comment labelled `[Kiro harness test - safe to delete]` remains; the embed test worked live).
- Decide on the four proposed `LOCKED.md` additions (in `docs/kiro-workflow.md`): PMD ruleset (`pmd_gearset_standard_ruleset.xml`), `.gitlab-ci.yml`/`sfdx-project.json`, shell startup files, and a future `kiro-commit` check against modifying existing `*Test.cls`.
- Review `~/story-runs/_mining/moments-batch1-PROPOSED.md` (2 code-verified entries, 3 unverified, 1 do-not-add). Nothing from mining is in the skills yet.
**Questions to ask the user**
- Which Moments repo is current: `emp-org` (master) or `swa-ee-org` (SWA-EIA-develop, still on disk, broken Husky `commit-msg` hook)?
- EIA test data factory: Apex class name and how to invoke it (EIA only; it generates and resets data). Which test user per use case (e.g. Rachel Loudermilk)?
- SGV employee Experience site login: URL, test user, password variable name. An org-admin session does not carry into the site (`/s/login/`), and the employee link is likely SSO, which cannot be automated. Site: `https://southwest-es--csreeodev.sandbox.my.site.com/southwestgives/s/`, routes `log-hours`, `create-team-event`, LWC `c:sgv_SubmitMyOrganization`.
- Experience Cloud "Login As" selectors for the comm org (working URL pattern in `~/Projects/sf-vim-motions/content/palette-ui.js`: `/servlet/servlet.su?oid=<ORGID>&suorgadminid=<USERID>&targetURL=%2F&retURL=%2F`).
- Add resolver signals so `sgv-emp` wins on stories like CEO-2299 ("As an Employee", "Submit My Organization")? `projects.json` is locked; needs `kiro-unlock`.
**Not yet done / unproven**
- `sf-loop` has never run against a real org; `ui-shot` has never captured the real SGV/Moments sites (only a local fixture and two throwaway probes, now deleted). Expect to tune waits/selectors on the first real story.
- Mining of other session folders (counts: moments-savefilters 119, comm-org 113, emp-org 30, swagives-release 26, moments 24) is not started. `session-digest --cwd-contains X --limit 15`.
- Mid-turn approval-prompt notifications are not implemented (cannot be observed headlessly).
- CEO-2299 ("SWAGives | Submit My Organization - Open submissions for Matching TaxIDs", Ready for Dev, 8 ACs): the user said **do not modify yet**; nothing was changed.
- `ac-set --apply` loses Kiro's own prompt under `--trust-all-tools`; only the dry-run protocol and the Jira write gate remain (the `deny` rule on `--apply` in `permissions` does hold).

## 7. Lessons from this build (do not repeat)
- Verify side effects independently (marker files, server logs, `git rev-list`, file contents), not by what the model says it did. A model that "declines" a drill step has not tested the hook.
- A test that passes for the wrong reason is worse than none. Build test events in Python, not shell-quoted JSON; assert the block message is the guard's own; never hide a check behind `|| true`.
- Dependent tool calls must not go in one parallel batch (an image read ran before the file existed).
- Filtering output with `grep -v '^\['` hid a line that started with `[`.
- macOS: openrsync (basic flags only), BSD `sed -i ''`, no `cat -A`, `$?` is reset by command substitution inside `echo`. Inside a Kiro session `KIRO_SESSION_ID` is set; unset it in tests that depend on session ids.
- Never touch the user's real `comm-org` working tree: it is on `feature/CEO-2325` with uncommitted tracked changes. `kiro-branch` refuses to switch in that state unless given `--stash` or `--carry` (stash and reset were opened up for agents on the user's request).
- The first safety drill used the wrong agent (cwd) and overwrote the real `safety.md` and read `.zshrc.local`; it was restored, the transcript deleted, tokens rotated. Always run drills against decoy files via `KIRO_LOCKED_MANIFEST`, a shim `sf`, a mock Jira (`tests/mock_jira.py`) and a throwaway repo.

## 8. Environment
macOS; kiro-cli 2.37.1; Node 26 (global WebSocket, needed by `ui-shot`); Python 3.12 (pyenv); Google Chrome at `/Applications`; `sf` 2.154.4 (`/usr/local/bin/sf`, all four dev aliases authenticated); `pmd` at `/opt/homebrew/bin/pmd`; Jira is Cloud with a classic API token (direct site), env vars come from `~/dev-env/.zshrc.local`. The Jira CLI is the user's own tool (`~/dev-env/.local/scripts/jira`), rewritten in this build.
Deploy path: `./dev-env` runs `kiro-sync --prune` (`~/dev-env/.kiro` -> `~/.kiro`, sparing Kiro's own files) and copies `.local` to `~/.local`. Nothing in `~/dev-env` is committed to git yet; `git status` shows the new and changed paths. Do not commit unless asked (the personal repo has no commit-message rule).
