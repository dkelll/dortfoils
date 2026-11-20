#!/usr/bin/env python3
"""git-gate: preToolUse hook for the shell tool. Funnels git writes in project repos through kiro-branch / kiro-commit.

exit 0 = allow, exit 2 = block (stderr goes back to the model). Fails closed on an unparseable event.

Gated repos are the ones in projects.json (comm-org, emp-org). Every other repo, including the personal ~/dev-env
dotfiles repo, is exempt. The repo is taken from the event cwd, `cd DIR`, and `git -C DIR`.

Also blocked in a gated repo: `git config` writes, inline `-c alias.x=...`, shell aliases (!cmd), and aliases are resolved (so `git ci` = commit is judged as commit);
GIT_DIR / GIT_WORK_TREE env prefixes count as the repo.
Blocked in a gated repo: git commit / commit-tree / push / stash / rebase / cherry-pick / revert / am / merge (use kiro-branch sync),
reset --hard|--merge|--keep, clean -f, update-ref, filter-branch, branch -D|-d, checkout -f, `checkout -- PATH` and `restore` (discard work),
and merge-request creation or merging through glab / gh.
Allowed: everything read-only (status, diff, log, show, fetch, branch --list, switch/checkout of a branch, add, restore --staged, ...).
"""
import json
import os
import re
import shlex
import sys

sys.path.insert(0, os.path.join(os.path.expanduser("~"), ".local", "scripts"))
sys.path.insert(0, os.path.join(os.path.expanduser("~"), "dev-env", ".local", "scripts"))
if os.environ.get("KIRO_SCRIPTS"):
    sys.path.insert(0, os.environ["KIRO_SCRIPTS"])
try:
    import kiro_git as K
except Exception as e:        # a missing helper must not turn into 'allow'
    sys.stderr.write(f"GIT GATE: cannot load kiro_git ({e}). Failing closed.\n")
    sys.exit(2)

BUILTIN = {"reset", "clean", "branch", "checkout", "switch", "restore", "tag", "worktree", "config", "status", "diff", "log", "show", "fetch",
           "add", "rev-parse", "ls-files", "blame", "remote", "init", "clone", "grep", "describe", "reflog", "submodule", "apply"}
CONFIG_READ = {"--get", "--get-all", "--get-regexp", "--list", "-l", "--show-origin", "--show-scope", "--name-only", "--get-urlmatch", "-h", "--help"}
ALWAYS = {"commit", "commit-tree", "push", "stash", "rebase", "cherry-pick", "revert", "am", "update-ref", "filter-branch", "merge", "pull"}
WRAPPERS = {"bash", "sh", "zsh"}


def block(msg):
    sys.stderr.write("GIT GATE: " + msg + "\n")
    sys.exit(2)


def advice(sub):
    if sub in ("commit", "commit-tree", "push"):
        return "Commit and push only through `kiro-commit --type T --key KEY --msg \"...\"` after the story gate passes. Never force-push."
    if sub in ("merge", "pull"):
        return "Use `kiro-branch sync` to bring the latest origin/master into the story branch. Never pull or merge by hand."
    return "That command can lose work or rewrite history. Tell the user what you need instead of doing it."


def destructive(sub, args):
    flags = [a for a in args if a.startswith("-")]
    has = lambda *names: any(f in names or any(f.startswith(n) for n in names if n.startswith("--")) for f in flags)
    if sub == "reset":
        return has("--hard", "--merge", "--keep")
    if sub == "clean":
        return any(re.fullmatch(r"-[a-zA-Z]*f[a-zA-Z]*", f) for f in flags) or has("--force")
    if sub == "branch":
        return any(f in ("-D", "-d", "--delete", "-M", "-m", "--move") for f in flags)
    if sub == "checkout":
        return has("-f", "--force", "-B") or "--" in args
    if sub == "switch":
        return has("-f", "--force", "--discard-changes")
    if sub == "restore":
        return "--staged" not in flags and "-S" not in flags
    if sub == "tag":
        return any(f in ("-d", "--delete", "-f", "--force") for f in flags)
    if sub == "worktree":
        return bool(args) and args[0] in ("remove", "prune")
    return False


def alias_of(target, name):
    """The expansion of git alias `name` in the repo at `target`, or None."""
    import subprocess
    r = subprocess.run(["git", "-C", target, "config", "--get-regexp", r"^alias\."], capture_output=True, text=True)
    for ln in r.stdout.splitlines():
        k, _, v = ln.partition(" ")
        if k.lower() == "alias." + name.lower():
            return v
    return None


def effective_dir(cwd, cd_dir, c_dirs):
    d = cwd
    for step in ([cd_dir] if cd_dir else []) + c_dirs:
        d = step if os.path.isabs(os.path.expanduser(step)) else os.path.join(d, step)
        d = os.path.expanduser(d)
    return d


def check_git(toks, cwd, cd_dir, env_dirs=(), depth=0):
    """toks start after the word `git`."""
    if depth > 3:
        block("git alias nesting too deep to verify.")
    c_dirs, i, inline_cfg = list(env_dirs), 0, []
    while i < len(toks) and toks[i].startswith("-"):
        if toks[i] == "-C" and i + 1 < len(toks):
            c_dirs.append(toks[i + 1]); i += 2
        elif re.match(r"--(git-dir|work-tree)=", toks[i]):
            c_dirs.append(toks[i].split("=", 1)[1]); i += 1
        elif toks[i] in ("-c", "--git-dir", "--work-tree", "--namespace") and i + 1 < len(toks):
            if toks[i] in ("--git-dir", "--work-tree"):
                c_dirs.append(toks[i + 1])
            elif toks[i] == "-c":
                inline_cfg.append(toks[i + 1])
            i += 2
        else:
            i += 1
    if i >= len(toks):
        return
    sub, args = toks[i], toks[i + 1:]
    target = effective_dir(cwd, cd_dir, c_dirs)
    if "$" in target or "`" in target:
        target = cwd
    if not K.inside_registered_repo(target):
        return
    if any(c.lower().startswith("alias.") for c in inline_cfg):
        block("defining a git alias inline (-c alias.x=...) is blocked in project repos: it would hide which command runs.")
    if sub == "config" and not any(a in CONFIG_READ for a in args):
        block("`git config` changes are blocked in project repos (aliases and hooks paths could route around the git gate). Reading config is fine (--get, --list).")
    if sub not in BUILTIN and sub not in ALWAYS:
        exp = alias_of(target, sub)
        if exp is not None:
            if exp.lstrip().startswith("!"):
                block(f"git alias '{sub}' runs a shell command, which cannot be verified. Run the underlying commands directly.")
            try:
                inner = shlex.split(exp)
            except ValueError:
                block(f"could not parse git alias '{sub}'.")
            return check_git(inner + args, cwd, cd_dir, env_dirs, depth + 1)
    if sub in ALWAYS:
        block(f"`git {sub}` is blocked in project repos. {advice(sub)}")
    if destructive(sub, args):
        block(f"`git {sub} {' '.join(args[:3])}` is blocked in project repos. {advice(sub)}")


def check_mr(toks):
    s = " ".join(toks)
    if re.match(r"^(glab\s+mr|gh\s+pr)\s+(create|merge|approve|close|reopen|rebase|update|edit)\b", s):
        block("opening or changing merge requests is not allowed. The user opens them through Gearset. Tell the user the branch is pushed.")


def check(command, cwd, depth=0):
    if depth > 3:
        block("command nesting too deep to verify.")
    cd_dir = None
    for seg in [s for s in re.split(r"&&|\|\||;|\||\n", command) if s.strip()]:
        try:
            toks = shlex.split(seg)
        except ValueError:
            if re.search(r"\bgit\b", seg):
                block("could not parse a command that mentions git (unbalanced quotes?). Rewrite it plainly.")
            continue
        env_dirs = []
        while toks and (re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*=.*", toks[0]) or toks[0] in ("command", "exec", "time", "nohup", "env")):
            m = re.fullmatch(r"(GIT_DIR|GIT_WORK_TREE)=(.*)", toks[0])
            if m:
                env_dirs.append(m.group(2))
            toks = toks[1:]
        if not toks:
            continue
        if toks[0] == "cd" and len(toks) > 1:
            cd_dir = toks[1]
            continue
        if toks[0] in WRAPPERS and "-c" in toks:
            i = toks.index("-c")
            if i + 1 < len(toks):
                check(toks[i + 1], cwd if not cd_dir else effective_dir(cwd, cd_dir, []), depth + 1)
            continue
        if toks[0] == "eval":
            check(" ".join(toks[1:]), cwd, depth + 1)
            continue
        if os.path.basename(toks[0]) == "git":
            check_git(toks[1:], cwd, cd_dir, env_dirs)
        elif os.path.basename(toks[0]) in ("glab", "gh"):
            check_mr([os.path.basename(toks[0])] + toks[1:])


def main():
    try:
        ev = json.load(sys.stdin)
    except ValueError:
        block("unparseable hook event. Failing closed.")
    tags = set(ev.get("tool_tags") or [])
    if "shell" not in tags and ev.get("tool_name") not in ("shell", "execute_bash", "execute_cmd"):
        sys.exit(0)
    inp = ev.get("tool_input") or {}
    check(inp.get("command", "") if isinstance(inp, dict) else "", ev.get("cwd") or os.getcwd())
    sys.exit(0)


if __name__ == "__main__":
    try:
        main()
    except SystemExit:
        raise
    except BaseException as e:      # any bug = block (an exit code other than 2 would let the tool run)
        sys.stderr.write(f"GIT GATE: internal error ({type(e).__name__}: {e}). Failing closed.\n")
        sys.exit(2)
