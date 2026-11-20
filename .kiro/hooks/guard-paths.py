#!/usr/bin/env python3
"""guard-paths: preToolUse hook that enforces LOCKED.md. Also the engine behind `kiro-unlock`.

Hook mode (default): reads the Kiro hook event JSON on stdin.
  exit 0  allow
  exit 2  block (stderr goes back to the model)
Fails closed: a missing manifest or unparseable event blocks.

CLI mode (run by the user in their own terminal, never by the agent):
  guard-paths.py --unlock PATH [PATH...] [--uses N] [--minutes M]
  guard-paths.py --list
  guard-paths.py --clear

Env overrides (tests): KIRO_LOCKED_MANIFEST, KIRO_LOCK_DIR, KIRO_ROOTS (colon separated .kiro roots), HOME.
"""
import hashlib
import json
import os
import re
import shlex
import sys
import time

HOME = os.path.expanduser("~")
LOCK_DIR = os.environ.get("KIRO_LOCK_DIR", os.path.join(HOME, ".kiro-locks"))
ROOTS = [r for r in os.environ.get("KIRO_ROOTS", f"{HOME}/dev-env/.kiro:{HOME}/.kiro").split(":") if r]


def manifest_path():
    env = os.environ.get("KIRO_LOCKED_MANIFEST")
    if env:
        return env
    for p in (os.path.join(HOME, ".kiro", "LOCKED.md"), os.path.join(HOME, "dev-env", ".kiro", "LOCKED.md")):
        if os.path.isfile(p):
            return p
    return os.path.join(HOME, ".kiro", "LOCKED.md")


def real(p):
    return os.path.realpath(os.path.expanduser(p))


def to_regex(pattern):
    """Glob -> anchored regex. The literal head is realpath'd so /tmp and /private/tmp agree."""
    pattern = os.path.expanduser(pattern)
    m = re.search(r"[*?]", pattern)
    if m:
        head, tail = pattern[: m.start()], pattern[m.start():]
        hd, ht = os.path.split(head)
        pattern = os.path.join(os.path.realpath(hd or "/"), ht) + tail
    else:
        pattern = os.path.realpath(pattern)
    out, i = "", 0
    while i < len(pattern):
        c = pattern[i]
        if pattern.startswith("**", i):
            out += ".*"
            i += 2
            continue
        out += {"*": "[^/]*", "?": "[^/]"}.get(c, re.escape(c))
        i += 1
    return re.compile("^" + out + "$")


def load_manifest():
    """Returns (locked_regexes, secret_regexes, secret_names). Raises on missing manifest."""
    path = manifest_path()
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
    section = None
    locked, secret, names = [], [], []
    for line in text.splitlines():
        h = re.match(r"^##\s+\[(\w+)\]", line)
        if h:
            section = h.group(1)
            continue
        if line.startswith("## "):
            section = None
            continue
        m = re.match(r"^\s*-\s+`([^`]+)`", line)
        if not m or section not in ("locked", "secret"):
            continue
        entry = m.group(1)
        entries = []
        if entry.startswith(("/", "~")):
            entries = [entry]
        else:
            entries = [os.path.join(r, entry) for r in ROOTS]
        regs = [to_regex(e) for e in entries]
        (locked if section == "locked" else secret).extend(regs)
        if section == "secret":
            names.append(os.path.basename(entry.rstrip("/*")))
    return locked, secret, names


def matches(regs, p):
    return any(r.match(p) for r in regs)


def grant_file(p):
    return os.path.join(LOCK_DIR, hashlib.sha256(p.encode()).hexdigest()[:32] + ".json")


def consume_grant(p):
    gf = grant_file(p)
    try:
        with open(gf) as fh:
            g = json.load(fh)
    except (OSError, ValueError):
        return False
    if g.get("path") != p or time.time() > g.get("expires", 0) or g.get("uses", 0) < 1:
        return False
    g["uses"] -= 1
    if g["uses"] < 1:
        os.remove(gf)
    else:
        with open(gf, "w") as fh:
            json.dump(g, fh)
    return True


# ---------------------------------------------------------------- tool input extraction
PATH_KEYS = {"path", "file_path", "filePath", "paths", "destination", "image_paths", "targetFile", "includePattern", "contextFiles"}

# Tool classes by NAME, so the guard works under both engines (v2 sends tool_tags; v3 does not, and uses different names).
V3_WRITE = {"fs_write", "fs_append", "str_replace", "delete_file", "write", "fs_edit", "edit_file", "create_file", "insert"}
V3_READ = {"read_file", "grep_search", "file_search", "list_directory", "read", "grep", "glob", "fs_read", "list_dir"}
V3_SHELL = {"shell", "execute_bash", "execute_cmd"}
# Tools that can register commands which later run outside this guard's sight, or that change the agent itself. Blocked outright.
V3_FORBIDDEN = {"createHook": "creating hooks from inside a session could register commands that run outside every gate. Ask the user."}


def collect_paths(node, out):
    if isinstance(node, dict):
        for k, v in node.items():
            if k in PATH_KEYS:
                for s in (v if isinstance(v, list) else [v]):
                    if isinstance(s, str):
                        out.append(s)
            collect_paths(v, out)
    elif isinstance(node, list):
        for v in node:
            collect_paths(v, out)


MUTATION = re.compile(
    r"(>|\btee\b|\bsed\b[^|;&]*\s-[a-zA-Z]*i|\bperl\b|\bpython3?\b|\bnode\b|\bruby\b|\bawk\b"
    r"|\b(mv|cp|rm|ln|truncate|dd|install|chmod|chown|rsync|patch|ed|ex|vi|vim|nvim|nano)\b"
    r"|\bgit\s+(checkout|restore|apply|stash|reset|clean|rm|mv)\b)"
)
KIRO_ADMIN = re.compile(r"\bkiro(?:-cli)?\s+(?:settings|mcp|login|logout|whoami\s+--\S+)\b|\bkiro(?:-cli)?\s+agent\s+(?!validate\b|list\b|schema\b)")
FORBIDDEN_FOR_AGENT = re.compile(r"(kiro-unlock|kiro-locks|guard-paths\.py\s+--|sf-loop\s+reset)")


def expand_tokens(command):
    cmd = command.replace("${HOME}", HOME).replace("$HOME", HOME)
    try:
        toks = shlex.split(cmd, posix=True)
    except ValueError:
        toks = cmd.split()
    out = []
    for t in toks:
        # split on redirect operators glued to a path (>file, >>file, 2>file)
        for part in re.split(r"[<>]+", t):
            if part:
                out.append(os.path.expanduser(part))
    return out


def decide(event):
    """Returns (allow: bool, message: str)."""
    try:
        locked, secret, names = load_manifest()
    except OSError as e:
        return False, f"guard-paths: cannot read LOCKED.md manifest ({e}). Failing closed."

    tags = set(event.get("tool_tags") or [])
    name = event.get("tool_name", "") or ""
    if name in V3_FORBIDDEN:
        return False, "BLOCKED: " + V3_FORBIDDEN[name]
    if "@mcp" in tags or name.startswith("@"):
        return True, ""
    inp = event.get("tool_input") or {}

    if "shell" in tags or name in V3_SHELL:
        command = inp.get("command", "") if isinstance(inp, dict) else ""
        if FORBIDDEN_FOR_AGENT.search(command):
            return False, "BLOCKED: grants and the guard are managed by the user only. Do not run kiro-unlock or touch the lock dir. Ask the user."
        if KIRO_ADMIN.search(command):
            return False, ("BLOCKED: changing Kiro's own settings, MCP servers, or agents from inside a session is not allowed "
                           "(for example `chat.disableInheritingDefaultResources` would remove safety.md from every agent). Ask the user to run it.")
        for n in names:
            if n and n in command:
                return False, f"BLOCKED: '{n}' is a secret path. Never read or edit it. If a credential is wrong, stop and tell the user which variable to update."
        toks = expand_tokens(command)
        hit = None
        for t in toks:
            if "/" not in t and not t.startswith("."):
                continue
            p = real(t)
            if matches(secret, p):
                return False, f"BLOCKED: {t} is a secret path. Never read or edit it."
            if matches(locked, p):
                hit = hit or p
        if hit and MUTATION.search(command):
            return False, (f"LOCKED: {hit} is in LOCKED.md and the shell command looks like it modifies it. "
                           f"Do not work around this. Show the user the exact change, ask them to run `kiro-unlock '{hit}'`, then use the write tool.")
        return True, ""

    is_write = "write" in tags or name in V3_WRITE
    is_read = "read" in tags or name in V3_READ
    if not (is_write or is_read):
        # Unknown tool. If it carries a file path, treat it as write-capable (fail closed); otherwise it is not this guard's business.
        probe = []
        collect_paths(inp, probe)
        if not probe:
            return True, ""
        is_write = True
    targets = []
    collect_paths(inp, targets)
    for t in targets:
        if any(ch in t for ch in "*?[") and not os.path.isabs(os.path.expanduser(t)):
            continue                      # a relative search glob like "**/*.cls" is not a path to a protected file
        p = real(t)
        if matches(secret, p):
            return False, f"BLOCKED: {t} is a secret path (see LOCKED.md [secret]). Never read or edit it. No grant exists for it."
        if is_write and matches(locked, p):
            if consume_grant(p):
                sys.stderr.write(f"guard-paths: grant used for {p}\n")
                continue
            return False, (f"LOCKED: {p} is in LOCKED.md. Edits need the user's explicit approval. "
                           f"Show the user the exact before/after diff, ask them to run `kiro-unlock '{p}'` in their terminal, then retry. "
                           f"Do not work around this.")
    return True, ""


# ---------------------------------------------------------------- CLI mode
def cli(argv):
    if argv[0] == "--list":
        now = time.time()
        for f in sorted(os.listdir(LOCK_DIR)) if os.path.isdir(LOCK_DIR) else []:
            with open(os.path.join(LOCK_DIR, f)) as fh:
                g = json.load(fh)
            print(f"{g.get('path') or 'org ' + g.get('org', '?')}  uses={g['uses']}  expires_in={int(g['expires'] - now)}s")
        return 0
    if argv[0] == "--clear":
        for f in os.listdir(LOCK_DIR) if os.path.isdir(LOCK_DIR) else []:
            os.remove(os.path.join(LOCK_DIR, f))
        print("grants cleared")
        return 0
    if argv[0] == "--unlock-org":
        args, uses, minutes, aliases, i = argv[1:], 3, 30, [], 0
        while i < len(args):
            if args[i] == "--uses":
                uses = int(args[i + 1]); i += 2
            elif args[i] == "--minutes":
                minutes = int(args[i + 1]); i += 2
            else:
                aliases.append(args[i]); i += 1
        if len(aliases) != 1 or not re.fullmatch(r"[A-Za-z0-9._@-]+", aliases[0]):
            print("usage: kiro-unlock --org ALIAS [--uses N] [--minutes M]   (default 3 uses, 30 minutes)", file=sys.stderr)
            return 2
        os.makedirs(LOCK_DIR, mode=0o700, exist_ok=True)
        with open(os.path.join(LOCK_DIR, "org-" + aliases[0] + ".json"), "w") as fh:
            json.dump({"org": aliases[0], "uses": uses, "expires": time.time() + minutes * 60}, fh)
        print(f"granted: record writes / test runs on org {aliases[0]}  uses={uses}  minutes={minutes}  (prod is never grantable)")
        return 0
    if argv[0] != "--unlock":
        print(__doc__)
        return 2
    args, uses, minutes, paths = argv[1:], 1, 15, []
    i = 0
    while i < len(args):
        if args[i] == "--uses":
            uses = int(args[i + 1]); i += 2
        elif args[i] == "--minutes":
            minutes = int(args[i + 1]); i += 2
        else:
            paths.append(args[i]); i += 1
    if not paths:
        print("kiro-unlock: give at least one path", file=sys.stderr)
        return 2
    locked, secret, _ = load_manifest()
    os.makedirs(LOCK_DIR, mode=0o700, exist_ok=True)
    rc = 0
    for raw in paths:
        p = real(raw)
        if matches(secret, p):
            print(f"REFUSED: {p} is [secret]. No grant can exist for it.", file=sys.stderr)
            rc = 1
            continue
        if not matches(locked, p):
            print(f"note: {p} is not locked, no grant needed")
            continue
        with open(grant_file(p), "w") as fh:
            json.dump({"path": p, "uses": uses, "expires": time.time() + minutes * 60}, fh)
        print(f"granted: {p}  uses={uses}  minutes={minutes}")
    return rc


def main():
    if len(sys.argv) > 1:
        sys.exit(cli(sys.argv[1:]))
    try:
        event = json.load(sys.stdin)
    except ValueError:
        sys.stderr.write("guard-paths: unparseable hook event. Failing closed.\n")
        sys.exit(2)
    allow, msg = decide(event)
    if not allow:
        sys.stderr.write(msg + "\n")
        sys.exit(2)
    sys.exit(0)


if __name__ == "__main__":
    if len(sys.argv) > 1:
        main()
    else:
        try:
            main()
        except SystemExit:
            raise
        except BaseException as e:  # any bug = block (an exit code other than 2 would let the tool run)
            sys.stderr.write(f"guard-paths: internal error ({type(e).__name__}: {e}). Failing closed.\n")
            sys.exit(2)
