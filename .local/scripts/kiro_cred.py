"""kiro_cred: read and blank test-user credentials in ~/dev-env/.zshrc.local without ever printing a value.

Used by ui-shot (reads at run time, so an edit the user just made is picked up without restarting Kiro)
and by kiro-cred-reset (blanks exactly one variable). The agent itself is blocked from reading that file.
Env: KIRO_ZSHRC_LOCAL overrides the file path (tests).
"""
import os
import re

PATH = os.environ.get("KIRO_ZSHRC_LOCAL") or os.path.expanduser("~/dev-env/.zshrc.local")
NAME_RX = re.compile(r"[A-Z][A-Z0-9_]*_(PASSWORD|PASS|PWD)")
USER_RX = re.compile(r"[A-Z][A-Z0-9_]*")


class CredError(Exception):
    pass


def _line_rx(var):
    return re.compile(r"^(\s*(?:export\s+)?" + re.escape(var) + r"=)(.*?)(\s*(?:#.*)?)$")


def read_var(var):
    """Value of VAR from the file, or None if missing or blank. Never logs the value."""
    if not USER_RX.fullmatch(var):
        raise CredError(f"'{var}' is not a valid variable name")
    try:
        with open(PATH, encoding="utf-8") as fh:
            lines = fh.read().splitlines()
    except OSError:
        raise CredError(f"cannot read the credentials file ({PATH}); tell the user")
    val = None
    for ln in lines:
        m = _line_rx(var).match(ln)
        if m:
            raw = m.group(2).strip()
            if len(raw) >= 2 and raw[0] == raw[-1] and raw[0] in "\"'":
                raw = raw[1:-1]
            val = raw
    return val or None


def blank_var(var):
    """Set VAR to an empty string in place (every other byte of the file is preserved). Returns True if a line changed."""
    if not NAME_RX.fullmatch(var):
        raise CredError(f"refusing to blank '{var}': only password-style variables (…_PASSWORD, …_PASS, …_PWD) can be reset this way")
    with open(PATH, encoding="utf-8", newline="") as fh:
        text = fh.read()
    changed, out = False, []
    for ln in text.splitlines(keepends=True):
        body = ln.rstrip("\r\n")
        eol = ln[len(body):]
        m = _line_rx(var).match(body)
        if m and m.group(2).strip() not in ('""', "''", ""):
            out.append(f'{m.group(1)}""{m.group(3)}{eol}')
            changed = True
        else:
            out.append(ln)
    if changed:
        tmp = PATH + ".kirotmp"
        with open(tmp, "w", encoding="utf-8", newline="") as fh:
            fh.write("".join(out))
        os.chmod(tmp, os.stat(PATH).st_mode & 0o777)
        os.replace(tmp, PATH)
    return changed
