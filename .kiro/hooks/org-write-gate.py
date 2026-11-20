#!/usr/bin/env python3
"""org-write-gate: preToolUse hook for the shell tool. Enforces the data policy from projects.json on `sf` / `sfdx` commands.

exit 0 = allow, exit 2 = block (stderr goes back to the model). Fails closed on any internal error.

Command classes
  WRITE   deploys, data writes, anonymous Apex, permission-set assignment, package installs, publishes   (changes an org)
  EXEC    `sf apex run test`                                                                             (runs code in an org)
  READ    everything else (data query, org display, project retrieve, apex get, ...)                     (always allowed)

Policy by the org's environment (looked up in the registry; --target-org is mandatory for WRITE and EXEC)
  dev    WRITE and EXEC allowed.
  qa/uat deploys blocked (Gearset does those). Other WRITE and EXEC need a grant: the user runs `kiro-unlock --org ALIAS`.
  prod   WRITE and EXEC always blocked. No grant exists.
  unknown alias (or no --target-org) -> WRITE and EXEC blocked.
Grants are time-limited and use-counted, and work even in --trust-all-tools mode.
Env: KIRO_PROJECTS (registry path), KIRO_LOCK_DIR (grant dir), KIRO_SCRIPTS (where kiro_git.py lives).
"""
import json
import os
import re
import shlex
import sys
import time

HOME = os.path.expanduser("~")
for d in (os.environ.get("KIRO_SCRIPTS"), f"{HOME}/.local/scripts", f"{HOME}/dev-env/.local/scripts"):
    if d:
        sys.path.insert(0, d)
try:
    import kiro_git as K
except Exception as e:
    sys.stderr.write(f"ORG GATE: cannot load kiro_git ({e}). Failing closed.\n")
    sys.exit(2)

LOCK_DIR = os.environ.get("KIRO_LOCK_DIR", os.path.join(HOME, ".kiro-locks"))
WRAPPERS = {"bash", "sh", "zsh"}
ORG_FLAGS = ("-o", "--target-org", "-u", "--targetusername", "--target-dev-hub", "-v")

# (topic, command) prefixes. Matching is on the words of the subcommand, ignoring flags.
WRITE = [
    ("project", "deploy"), ("project", "delete"), ("package", "install"), ("package", "uninstall"),
    ("data", "create"), ("data", "update"), ("data", "delete"), ("data", "upsert"), ("data", "import"), ("data", "bulk"), ("data", "resume"),
    ("apex", "run"),   # anonymous Apex (apex run test is carved out below)
    ("org", "assign"), ("org", "create"), ("org", "delete"), ("community", "publish"), ("flow", "run"), ("agent", "activate"),
    ("project", "deploy", "quick"), ("lightning", "generate"),
]
SFDX_WRITE = re.compile(r"force:(source:(deploy|push|delete)|mdapi:deploy|data:(record|bulk|tree)|apex:(execute|test:run)|user:permset:assign|package:install)", re.I)


def block(msg):
    sys.stderr.write("ORG GATE: " + msg + "\n")
    sys.exit(2)


def words_and_org(toks):
    """Split sf args into (non-flag words, org alias or None). Flag values are skipped when they follow a known value flag."""
    words, org, i = [], None, 0
    value_flags = set(ORG_FLAGS) | {"-d", "--source-dir", "-x", "--manifest", "-t", "--tests", "-n", "--class-names", "-l", "--test-level", "-w", "--wait",
                                    "-q", "--query", "-s", "--sobject", "-v", "--values", "-w", "--where", "-f", "--file", "--json-file", "--result-format", "-r",
                                    "--output-dir", "--api-version", "-i", "--sobject-id", "--permission-set-name", "-b", "--use-most-recent"}
    while i < len(toks):
        t = toks[i]
        if t.startswith("--") and "=" in t:
            name, val = t.split("=", 1)
            if name in ORG_FLAGS:
                org = val
        elif t in ORG_FLAGS and i + 1 < len(toks):
            org = toks[i + 1]; i += 1
        elif t in value_flags and i + 1 < len(toks):
            i += 1
        elif t.startswith("-"):
            pass
        else:
            words.append(t)
        i += 1
    return words, org


def classify(words, toks):
    w = [x.lower() for x in words]
    if w[:3] == ["apex", "run", "test"]:
        return "EXEC"
    for pref in WRITE:
        if tuple(w[: len(pref)]) == pref:
            # `project deploy` read-only variants that never touch an org
            if pref == ("project", "deploy") and len(w) > 2 and w[2] in ("report", "cancel"):
                return "READ"
            return "WRITE"
    if w[:2] == ["apex", "run"]:
        return "WRITE"
    return "READ"


def consume_grant(alias):
    gf = os.path.join(LOCK_DIR, "org-" + alias + ".json")
    try:
        with open(gf) as fh:
            g = json.load(fh)
    except (OSError, ValueError):
        return False
    if g.get("org") != alias or time.time() > g.get("expires", 0) or g.get("uses", 0) < 1:
        return False
    g["uses"] -= 1
    if g["uses"] < 1:
        os.remove(gf)
    else:
        with open(gf, "w") as fh:
            json.dump(g, fh)
    return True


def decide(cls, org, what):
    reg = K.load_registry()
    if org is None:
        block(f"`{what}` changes or runs code in an org but has no --target-org. Always pass --target-org <alias> explicitly; the default org may be anything. "
              f"Look the alias up with `kiro-project org <project> dev`.")
    env = K.org_env(reg, org)
    if env is None:
        block(f"org '{org}' is not in the project registry, so `{what}` is blocked. Check `kiro-project classify {org}`. "
              "If it is a real project org, the user must add it to projects.json.")
    if env == "prod":
        block(f"'{org}' is PRODUCTION. It is read-only: no deploys, data writes, anonymous Apex, or test runs. Use `sf data query` for investigations.")
    if env == "dev":
        return
    # qa / uat
    if cls == "WRITE" and what.startswith(("project deploy", "project delete", "package install", "package uninstall")):
        block(f"'{org}' is {env}. Metadata changes to {env} go through Gearset, not the CLI.")
    if consume_grant(org):
        sys.stderr.write(f"org-write-gate: grant used for {env} org {org}\n")
        return
    block(f"'{org}' is {env}. `{what}` there needs the user's approval for this specific action. Tell the user exactly what you want to run and why, "
          f"and ask them to run `kiro-unlock --org {org}` (default 3 uses, 30 minutes) in their terminal. Do not work around this.")


def check_sf(toks):
    words, org = words_and_org(toks)
    if not words:
        return
    cls = classify(words, toks)
    if cls == "READ":
        return                      # reads never need the registry
    try:
        decide(cls, org, " ".join(words[:3]))
    except K.GitError as e:
        block(f"{e}. Failing closed.")


def check(command, depth=0):
    if depth > 3:
        block("command nesting too deep to verify.")
    for seg in [s for s in re.split(r"&&|\|\||;|\||\n", command) if s.strip()]:
        try:
            toks = shlex.split(seg)
        except ValueError:
            if re.search(r"\b(sf|sfdx)\b", seg):
                block("could not parse a command that mentions sf/sfdx (unbalanced quotes?). Rewrite it plainly.")
            continue
        while toks and (re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*=.*", toks[0]) or toks[0] in ("command", "exec", "time", "nohup", "env")):
            toks = toks[1:]
        if not toks:
            continue
        if toks[0] in WRAPPERS and "-c" in toks:
            i = toks.index("-c")
            if i + 1 < len(toks):
                check(toks[i + 1], depth + 1)
            continue
        if toks[0] == "eval":
            check(" ".join(toks[1:]), depth + 1)
            continue
        base = os.path.basename(toks[0])
        if base == "sf":
            check_sf(toks[1:])
        elif base == "sfdx":
            if SFDX_WRITE.search(" ".join(toks[1:])):
                block("legacy `sfdx` write commands are blocked. Use `sf` with an explicit --target-org so the data policy can be checked.")
        elif base in ("sf-loop",):
            continue


def main():
    try:
        ev = json.load(sys.stdin)
    except ValueError:
        block("unparseable hook event. Failing closed.")
    tags = set(ev.get("tool_tags") or [])
    if "shell" not in tags and ev.get("tool_name") not in ("shell", "execute_bash", "execute_cmd"):
        sys.exit(0)
    inp = ev.get("tool_input") or {}
    command = inp.get("command", "") if isinstance(inp, dict) else ""
    if not isinstance(command, str):
        block("unexpected command shape in the hook event. Failing closed.")
    if not re.search(r"\b(sf|sfdx)\b", command):
        sys.exit(0)
    check(command)
    sys.exit(0)


if __name__ == "__main__":
    try:
        main()
    except SystemExit:
        raise
    except BaseException as e:      # any bug = block (an exit code other than 2 would let the tool run)
        sys.stderr.write(f"ORG GATE: internal error ({type(e).__name__}: {e}). Failing closed.\n")
        sys.exit(2)
