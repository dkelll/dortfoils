#!/usr/bin/env python3
"""jira-gate: preToolUse hook for the shell tool. Enforces the Jira rules from steering/safety.md.

Reads the Kiro hook event on stdin. exit 0 = allow, exit 2 = block (stderr goes back to the model).

Rules
  - Jira is reached only through the `jira` CLI. Raw HTTP to Atlassian and reading Jira credentials are blocked.
  - Reads (view, feature, sprint, upcoming, releases, release, preflight, help, ac-get, status KEY, ac-set without --apply): allowed.
  - Writes (comment, attach, status KEY <target>, ac-set --apply) only on the ACTIVE story (see kiro-story).
  - status targets allowed: Ready For Dev, In Progress, In Code Review (In Code Review also needs ~/story-runs/KEY/gate.json with passed=true).
  - ac-set --apply is allowed here only because Kiro's own approval prompt must also be answered (it is not in allowedCommands).
Env: STORY_RUNS_DIR overrides ~/story-runs (tests).
"""
import json
import os
import re
import shlex
import sys

ROOT = os.environ.get("STORY_RUNS_DIR", os.path.expanduser("~/story-runs"))
READ_CMDS = {"view", "feature", "sprint", "upcoming", "releases", "release", "preflight", "help", "ac-get"}
WRITE_CMDS = {"comment", "attach", "status", "ac-set"}
ALLOWED_TARGETS = {"ready for dev", "in progress", "in code review"}
KEY_RX = re.compile(r"[A-Za-z][A-Za-z0-9]+-\d+")
WRAPPERS = {"bash", "sh", "zsh"}


def active():
    try:
        return open(os.path.join(ROOT, "ACTIVE"), encoding="utf-8").read().strip().upper() or None
    except OSError:
        return None


def block(msg):
    sys.stderr.write("JIRA GATE: " + msg + "\n")
    sys.exit(2)


def segments(command):
    return [s for s in re.split(r"&&|\|\||;|\||\n", command) if s.strip()]


def strip_prefix(toks):
    while toks and (re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*=.*", toks[0]) or toks[0] in ("command", "exec", "time", "nohup")):
        toks = toks[1:]
    return toks


def check_jira(args):
    if not args:
        return
    cmd, rest = args[0], args[1:]
    if cmd in READ_CMDS:
        return
    if cmd not in WRITE_CMDS:
        block(f"unknown jira subcommand '{cmd}'. Allowed: {', '.join(sorted(READ_CMDS | WRITE_CMDS))}.")
    positional = [a for a in rest if not a.startswith("--")]
    key = next((a for a in rest if KEY_RX.fullmatch(a)), None)
    if cmd == "status" and len(positional) < 2:
        return                                            # listing transitions is a read
    if cmd == "ac-set" and "--apply" not in rest:
        return                                            # dry run prints a diff and writes nothing
    if not key:
        block(f"jira {cmd} needs an issue key like CEO-1234.")
    act = active()
    if not act:
        block("no active story. Writes are limited to the story the user handed you. Run `kiro-story start <KEY>` with that key first.")
    if key.upper() != act:
        block(f"write to {key.upper()} refused: the active story is {act}. Writes are limited to the story you were handed. If the user really wants {key.upper()}, run `kiro-story start {key.upper()}`.")
    if cmd == "status":
        target = " ".join(positional[1:]).strip().lower()
        if target not in ALLOWED_TARGETS:
            block(f"transition to '{target}' is not allowed. Allowed targets: Ready For Dev, In Progress, In Code Review.")
        if target == "in code review":
            try:
                gate = json.load(open(os.path.join(ROOT, key.upper(), "gate.json"), encoding="utf-8"))
            except (OSError, ValueError):
                gate = {}
            if not gate.get("passed"):
                block(f"{key.upper()} cannot move to In Code Review: the evidence gate has not passed. Run `story-evidence check {key.upper()}`, fix what it lists, "
                      "then `story-evidence post` and `story-evidence transition`. If it cannot pass, report the gaps to the user instead.")
    if cmd == "ac-set":
        sys.stderr.write("jira-gate: ac-set --apply changes the Acceptance Criteria. It needs the user's explicit approval of the diff shown by the dry run.\n")


def check(command, depth=0):
    if depth > 3:
        block("command nesting too deep to verify.")
    if re.search(r"\bJIRA_(API_TOKEN|EMAIL)\b", command) or re.search(r"\bprintenv\b", command):
        block("never read Jira credentials or dump the environment. If access is broken, run `jira preflight` and report the result.")
    if re.search(r"\b(curl|wget|http\.client|urllib|requests|httpx|nc)\b", command) and re.search(r"atlassian\.(net|com)|JIRA_BASE_URL|JIRA_CLOUD_ID|/rest/api/", command):
        block("raw HTTP to Jira is not allowed. Use the `jira` CLI. If the CLI cannot do it, stop and tell the user (no workaround).")
    for seg in segments(command):
        try:
            toks = strip_prefix(shlex.split(seg))
        except ValueError:
            if re.search(r"\bjira\b", seg):
                block("could not parse a command that mentions jira (unbalanced quotes?). Rewrite it plainly.")
            continue
        if not toks:
            continue
        if toks[0] in WRAPPERS and "-c" in toks:
            idx = toks.index("-c")
            if idx + 1 < len(toks):
                check(toks[idx + 1], depth + 1)
            continue
        if toks[0] == "eval":
            check(" ".join(toks[1:]), depth + 1)
            continue
        if toks[0] in ("python", "python3") and len(toks) > 1 and os.path.basename(toks[1]) == "jira_core.py":
            check_jira(toks[2:])
            continue
        if os.path.basename(toks[0]) == "jira":
            check_jira(toks[1:])


def main():
    try:
        ev = json.load(sys.stdin)
    except ValueError:
        block("unparseable hook event. Failing closed.")
    tags = set(ev.get("tool_tags") or [])
    if "shell" not in tags and ev.get("tool_name") not in ("shell", "execute_bash", "execute_cmd"):
        sys.exit(0)
    inp = ev.get("tool_input") or {}
    check(inp.get("command", "") if isinstance(inp, dict) else "")
    sys.exit(0)


if __name__ == "__main__":
    try:
        main()
    except SystemExit:
        raise
    except BaseException as e:      # any bug = block (an exit code other than 2 would let the tool run)
        sys.stderr.write(f"JIRA GATE: internal error ({type(e).__name__}: {e}). Failing closed.\n")
        sys.exit(2)
