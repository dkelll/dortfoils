"""kiro_git: shared helpers for kiro-branch, kiro-commit and hooks/git-gate.py.

Reads the locked project registry (projects.json). Only repos listed there are gated; any other repo
(for example the personal ~/dev-env dotfiles repo) is exempt.
Env: KIRO_PROJECTS overrides the registry path (tests).
"""
import hashlib
import json
import os
import re
import subprocess
import sys

HOME = os.path.expanduser("~")
KEY_RX = re.compile(r"[A-Za-z][A-Za-z0-9]+-\d+")
TYPES = ["breaking", "bug", "build", "chore", "ci", "docs", "feat", "fix", "major", "minor", "patch", "perf",
         "refactor", "revert", "style", "test"]
SCOPE_RX = re.compile(r"\w+( \w+)*")
# Staged paths that must never be committed (credentials, org auth, local config).
SECRET_PATHS = re.compile(
    r"(^|/)(\.env(\..*)?|\.zshrc\.local|\.netrc|secrets?\.json|id_rsa|id_ed25519|\.sfdx|\.sf|\.npmrc|\.pypirc)(/|$)"
    r"|\.(pem|key|p12|pfx|jks)$|(^|/)(auth|sfdx-auth)[^/]*\.(json|txt)$|\.sfdx?/orgs/", re.I)


class GitError(Exception):
    pass


def registry_path():
    if os.environ.get("KIRO_PROJECTS"):
        return os.environ["KIRO_PROJECTS"]
    for p in (f"{HOME}/.kiro/projects.json", f"{HOME}/dev-env/.kiro/projects.json"):
        if os.path.isfile(p):
            return p
    return f"{HOME}/.kiro/projects.json"


def load_registry():
    try:
        with open(registry_path(), encoding="utf-8") as fh:
            return json.load(fh)
    except (OSError, ValueError) as e:
        raise GitError(f"cannot read the project registry {registry_path()}: {e}")


def real(p):
    return os.path.realpath(os.path.expanduser(p))


def git(repo, *args, check=False):
    r = subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True)
    if check and r.returncode != 0:
        raise GitError(f"git {' '.join(args[:2])} failed: {(r.stderr or r.stdout).strip()[:400]}")
    return r


def toplevel(path):
    r = subprocess.run(["git", "-C", path, "rev-parse", "--show-toplevel"], capture_output=True, text=True)
    return real(r.stdout.strip()) if r.returncode == 0 else None


def registered_projects(top, reg=None):
    reg = reg or load_registry()
    return [pid for pid, p in reg["projects"].items() if real(p["repo"]) == top]


def inside_registered_repo(path, reg=None):
    """True if `path` is inside any registered project repo (a gated repo)."""
    try:
        reg = reg or load_registry()
    except GitError:
        return True        # cannot tell: treat as gated (fail closed)
    rp = real(path)
    return any(rp == real(p["repo"]) or rp.startswith(real(p["repo"]).rstrip("/") + "/") for p in reg["projects"].values())


def need_registered_repo(path):
    top = toplevel(path)
    if not top:
        raise GitError(f"{path} is not inside a git repository")
    reg = load_registry()
    if not registered_projects(top, reg):
        names = ", ".join(real(p["repo"]) for p in reg["projects"].values())
        raise GitError(f"{top} is not a registered project repo (registered: {names}). These tools only run in project repos.")
    return top, reg


def valid_key(key):
    if not key or not KEY_RX.fullmatch(key):
        raise GitError(f"'{key}' is not a Jira issue key like CEO-1234")
    return key.upper()


def commit_regex():
    reg = load_registry()
    path = os.path.join(os.path.dirname(registry_path()), reg["commit_regex_file"])
    try:
        with open(path, encoding="utf-8") as fh:
            return fh.read().rstrip("\n")
    except OSError as e:
        raise GitError(f"cannot read the commit regex {path}: {e}")


def regex_check(msg, timeout=5):
    """Returns (ok, reason). Runs in a subprocess so a pathological regex cannot hang the caller (fails closed on timeout)."""
    code = "import re,sys,json; d=json.load(sys.stdin); sys.exit(0 if re.fullmatch(d['rx'], d['msg']) else 1)"
    try:
        r = subprocess.run([sys.executable, "-c", code], input=json.dumps({"rx": commit_regex(), "msg": msg.rstrip("\n")}),
                           capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return False, f"commit-message regex check timed out after {timeout}s (treated as a failure)"
    if r.returncode == 0:
        return True, ""
    if r.returncode == 1:
        return False, "message does not match the commit regex"
    return False, f"regex check errored: {r.stderr.strip()[:200]}"


def tracked_changes(repo):
    out = git(repo, "status", "--porcelain", "--untracked-files=no", check=True).stdout
    return [ln for ln in out.splitlines() if ln.strip()]


def untracked(repo):
    out = git(repo, "status", "--porcelain", check=True).stdout
    return [ln[3:] for ln in out.splitlines() if ln.startswith("??")]


def current_branch(repo):
    r = git(repo, "rev-parse", "--abbrev-ref", "HEAD", check=True).stdout.strip()
    return None if r == "HEAD" else r


def is_ancestor(repo, a, b):
    return git(repo, "merge-base", "--is-ancestor", a, b).returncode == 0


def fetch(repo):
    r = git(repo, "fetch", "origin")
    if r.returncode != 0:
        raise GitError("git fetch origin failed (network, VPN or SSH access). Stop and tell the user; do not work from a stale master. "
                       + (r.stderr or "").strip()[:300])


def story_branch(reg, key):
    return f"{reg['branch_prefix']}{key}"


_RESTRICT = {"prod": 3, "uat": 2, "qa": 2, "dev": 1}


def org_env(reg, alias):
    """dev|qa|uat|prod for a registered org alias (the most restrictive if an alias were shared across envs), else None."""
    envs = {env for p in reg["projects"].values() for env, a in p["orgs"].items() if a == alias}
    return max(envs, key=lambda e: _RESTRICT[e]) if envs else None


def tree_fingerprint(top, base):
    """Hash of every file that differs from `base` (changed, staged, or untracked), by path and working-tree content.
    Staging a file does not change it. `.gitignore` is excluded (editing it must not invalidate a green test run)."""
    def z(*args):
        r = subprocess.run(["git", "-C", top, *args], capture_output=True)
        return [x.decode("utf-8", "surrogateescape") for x in r.stdout.split(b"\0") if x]
    paths = set(z("diff", "--name-only", "-z", base)) | set(z("ls-files", "--others", "--exclude-standard", "-z"))
    paths.discard(".gitignore")
    h = hashlib.sha256()
    for p in sorted(paths):
        fp = os.path.join(top, p)
        try:
            with open(fp, "rb") as fh:
                content = hashlib.sha256(fh.read()).hexdigest()
        except OSError:
            content = "<absent>"
        h.update(p.encode("utf-8", "surrogateescape") + b"\0" + content.encode() + b"\n")
    return h.hexdigest()


def story_gate(key):
    """The story's gate.json (written by story-evidence) or {}."""
    root = os.environ.get("STORY_RUNS_DIR", os.path.expanduser("~/story-runs"))
    try:
        with open(os.path.join(root, key, "gate.json"), encoding="utf-8") as fh:
            return json.load(fh)
    except (OSError, ValueError):
        return {}
