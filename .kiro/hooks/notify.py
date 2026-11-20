#!/usr/bin/env python3
"""notify: macOS notification hook. One script, two events (it reads hook_event_name from the event JSON on stdin).

  userPromptSubmit  records when the turn started. Prints NOTHING (a userPromptSubmit hook's stdout goes into the model's context).
  stop              notifies when the turn ran longer than the threshold, OR the reply is waiting on the user
                    (ends with a question, or reports a hard stop / cap / rejected login / missing credential).

It never blocks and never fails: it always exits 0. It is not a gate.
Mid-turn approval prompts are NOT covered: whether a preToolUse hook fires before Kiro's approval prompt cannot be observed
headlessly, so this is intentionally best-effort and limited to the end of a turn.
Env: KIRO_SESSIONS_ROOT (tests), KIRO_NOTIFY_SECONDS (default 60), KIRO_NOTIFY_DIR (state dir), KIRO_NOTIFY_CMD (replaces osascript; tests), KIRO_NOTIFY_OFF=1 (silence).
"""
import json
import os
import re
import subprocess
import sys
import time

DIR = os.environ.get("KIRO_NOTIFY_DIR", os.path.expanduser("~/.kiro-notify"))
THRESHOLD = int(os.environ.get("KIRO_NOTIFY_SECONDS", "60") or 60)
WAITING = re.compile(r"(JIRA_HARD_STOP|HARD STOP|CAP REACHED|LOGIN REJECTED|LOGIN UNCERTAIN|CREDENTIAL MISSING|SOFT_BLOCK|"
                     r"need(s)? your (approval|answer|input|decision|go-ahead)|waiting (for|on) you|kiro-unlock|tell me when)", re.I)


def session_id(ev):
    sid = os.environ.get("KIRO_SESSION_ID") or ev.get("session_id") or "default"
    return re.sub(r"[^A-Za-z0-9._-]", "_", str(sid))[:80]


def tail_line(text):
    for ln in reversed([l.strip() for l in (text or "").splitlines()]):
        ln = re.sub(r"[`*_#>|]+", "", ln).strip()
        if ln and not re.fullmatch(r"[-=\s]+", ln):
            return ln
    return ""


def needs_user(text):
    t = (text or "").strip()
    if not t:
        return False
    if WAITING.search(t[-1200:]):
        return True
    last = tail_line(t)
    return last.endswith("?")


def reply_from_transcript(sid):
    """Kiro v3 does not send assistant_response on Stop. The reply is already in the session transcript when Stop fires:
    ~/.kiro/sessions/<workspace>/<session id>/messages.jsonl, records {payload: {type: user|assistant, content: str}}.
    Returns the assistant text written since the last user message ('' if nothing can be found)."""
    root = os.environ.get("KIRO_SESSIONS_ROOT", os.path.expanduser("~/.kiro/sessions"))
    sid = str(sid or "")
    if not re.fullmatch(r"[A-Za-z0-9._-]+", sid):
        return ""
    try:
        for ws in os.listdir(root):
            path = os.path.join(root, ws, sid, "messages.jsonl")
            if os.path.isfile(path):
                break
        else:
            return ""
        parts = []
        with open(path, encoding="utf-8") as fh:
            for line in fh:
                try:
                    p = json.loads(line).get("payload") or {}
                except ValueError:
                    continue
                if p.get("type") == "user":
                    parts = []
                elif p.get("type") == "assistant" and isinstance(p.get("content"), str) and p["content"].strip():
                    parts.append(p["content"])
        return "\n\n".join(parts)
    except OSError:
        return ""


def fmt(sec):
    m, s = divmod(int(sec), 60)
    return f"{m}m {s:02d}s" if m else f"{s}s"


def notify(title, subtitle, message):
    cmd = os.environ.get("KIRO_NOTIFY_CMD")
    try:
        if cmd:
            subprocess.run([cmd, title, subtitle, message], timeout=10)
        else:
            # text goes in as argv, never spliced into the script: nothing in a model reply can become AppleScript
            script = ('on run argv\n display notification (item 3 of argv) with title (item 1 of argv) '
                      'subtitle (item 2 of argv) sound name "Glass"\nend run')
            subprocess.run(["osascript", "-e", script, "--", title, subtitle, message], timeout=10,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except Exception:
        pass


def main():
    if os.environ.get("KIRO_NOTIFY_OFF") == "1":
        return
    try:
        ev = json.load(sys.stdin)
    except ValueError:
        return
    sid, kind = session_id(ev), ev.get("hook_event_name", "")
    os.makedirs(DIR, mode=0o700, exist_ok=True)
    path = os.path.join(DIR, sid + ".start")
    if kind.lower() == "userpromptsubmit":
        with open(path, "w") as fh:
            fh.write(str(time.time()))
        cutoff = time.time() - 86400                      # tidy up state from dead sessions
        for f in os.listdir(DIR):
            fp = os.path.join(DIR, f)
            if f.endswith(".start") and os.path.getmtime(fp) < cutoff:
                os.remove(fp)
        return                                            # print nothing
    if kind.lower() != "stop":
        return
    try:
        start = float(open(path).read())
        elapsed = max(0.0, time.time() - start)
    except (OSError, ValueError):
        elapsed = 0.0
    resp = ev.get("assistant_response", "") or reply_from_transcript(ev.get("session_id") or os.environ.get("KIRO_SESSION_ID"))
    waiting = needs_user(resp)
    long_turn = elapsed >= THRESHOLD
    if not (waiting or long_turn):
        return
    where = os.path.basename((ev.get("cwd") or "").rstrip("/")) or "kiro"
    last = tail_line(resp)[:140] or "Done."
    if waiting:
        notify("Kiro needs you", where, last)
    else:
        notify(f"Kiro finished ({fmt(elapsed)})", where, last)


if __name__ == "__main__":
    try:
        main()
    except BaseException:
        pass
    sys.exit(0)
