#!/usr/bin/env python3
"""jira_core: engine behind the `jira` CLI. Python stdlib only.

Exit codes:  0 ok   1 error (bad input / bad request)   70 JIRA_HARD_STOP   71 SOFT_BLOCK
JIRA_HARD_STOP means Jira access failed (auth, permission, not found, network, server error, missing config).
The caller must stop and tell the user. It must not try another route.
SOFT_BLOCK means a transition is simply not available. Keep working, report it, comments still allowed.
The API token is scrubbed from everything printed.
"""
import base64
import html
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request

EXIT_ERROR, EXIT_HARD, EXIT_SOFT = 1, 70, 71
AC_FIELD = os.environ.get("JIRA_AC_FIELD", "customfield_10054")
TIMEOUT = int(os.environ.get("JIRA_TIMEOUT", "30"))


# ----------------------------------------------------------------------------- errors / output
class JiraError(Exception):
    def __init__(self, kind, summary, detail="", hint=""):
        super().__init__(summary)
        self.kind, self.summary, self.detail, self.hint = kind, summary, detail, hint


def secrets():
    out = []
    tok, email = os.environ.get("JIRA_API_TOKEN", ""), os.environ.get("JIRA_EMAIL", "")
    if tok:
        out.append(tok)
        if email:
            out.append(base64.b64encode(f"{email}:{tok}".encode()).decode())
    return out


def scrub(text):
    for s in secrets():
        if s:
            text = text.replace(s, "***")
    return text


def say(text="", err=False):
    (sys.stderr if err else sys.stdout).write(scrub(str(text)) + "\n")


def hard_stop(e):
    say(f"JIRA_HARD_STOP: {e.summary}", err=True)
    if e.detail:
        say(f"  detail: {e.detail[:600]}", err=True)
    say(f"  fix: {e.hint or 'Tell the user what failed and wait.'}", err=True)
    say("  action: STOP. Do not work around this (no curl, no other tool or agent for the same data). Report it to the user.", err=True)
    return EXIT_HARD


# ----------------------------------------------------------------------------- config / http
def need(*names):
    missing = [n for n in names if not os.environ.get(n)]
    if missing:
        raise JiraError("config", "missing configuration: " + ", ".join(missing),
                        "These environment variables are not set in this shell.",
                        "Ask the user to set them in ~/dev-env/.zshrc.local and open a new shell. Never print their values.")


def api_base():
    need("JIRA_BASE_URL", "JIRA_EMAIL", "JIRA_API_TOKEN")
    cloud = os.environ.get("JIRA_CLOUD_ID")
    return f"https://api.atlassian.com/ex/jira/{cloud}" if cloud else os.environ["JIRA_BASE_URL"].rstrip("/")


def auth_header():
    raw = f"{os.environ['JIRA_EMAIL']}:{os.environ['JIRA_API_TOKEN']}".encode()
    return "Basic " + base64.b64encode(raw).decode()


def request(method, path, body=None, headers=None, data=None):
    """JSON request. `body` is JSON-encoded; `data` is raw bytes (multipart). Returns parsed JSON (or None if empty)."""
    url = api_base() + path
    h = {"Authorization": auth_header(), "Accept": "application/json"}
    payload = None
    if body is not None:
        payload = json.dumps(body).encode()
        h["Content-Type"] = "application/json"
    if data is not None:
        payload = data
    h.update(headers or {})
    req = urllib.request.Request(url, data=payload, headers=h, method=method)
    try:
        with urllib.request.urlopen(req, timeout=TIMEOUT) as r:
            raw = r.read()
    except urllib.error.HTTPError as e:
        raw = e.read().decode("utf-8", "replace")
        st = e.code
        where = f"{method} {path.split('?')[0]}"
        if st == 401:
            raise JiraError("auth", f"authentication failed (HTTP 401) on {where}", raw,
                            "The API token or email is wrong or expired. Ask the user to update JIRA_API_TOKEN / JIRA_EMAIL in ~/dev-env/.zshrc.local.")
        if st == 403:
            raise JiraError("auth", f"permission denied (HTTP 403) on {where}", raw,
                            "The token lacks access or scope for this call (scoped tokens need read:jira-work, write:jira-work, read:jira-user). Tell the user.")
        if st == 404:
            raise JiraError("auth", f"not found (HTTP 404) on {where}", raw,
                            "Jira returns 404 for both a wrong key and an issue the token cannot see. Confirm the key with the user, then check access.")
        if st >= 500 or st == 429:
            raise JiraError("auth", f"Jira server error or rate limit (HTTP {st}) on {where}", raw, "Tell the user. Retrying later is their call.")
        raise JiraError("request", f"request rejected (HTTP {st}) on {where}", raw, "")
    except (urllib.error.URLError, TimeoutError, OSError) as e:
        raise JiraError("auth", "cannot reach Jira", str(getattr(e, "reason", e)), "Check the network / VPN and JIRA_BASE_URL / JIRA_CLOUD_ID. Tell the user.")
    if not raw:
        return None
    try:
        return json.loads(raw)
    except ValueError:
        raise JiraError("auth", f"Jira returned a non-JSON response on {method} {path.split('?')[0]}", raw[:300].decode("utf-8", "replace"),
                        "Often an SSO or login page: the base URL or token type is wrong. Tell the user.")


def get(path):
    return request("GET", path)


def search_issues(jql, fields):
    issues, token = [], None
    while True:
        q = {"jql": jql, "fields": fields, "maxResults": "100"}
        if token:
            q["nextPageToken"] = token
        d = get("/rest/api/3/search/jql?" + urllib.parse.urlencode(q))
        issues += d.get("issues", [])
        if d.get("isLast", True) or not d.get("nextPageToken"):
            return issues
        token = d["nextPageToken"]


# ----------------------------------------------------------------------------- ADF rendering
class Ctx:
    def __init__(self):
        self.blocks = []        # (state, text, struck_spans) per text block
        self.strike_nodes = 0
        self.unknown = set()


def text_of(nodes):
    return "".join(n.get("text", "") if n.get("type") == "text" else text_of(n.get("content", [])) for n in nodes)


def inline(nodes, ctx):
    out = []
    for n in nodes or []:
        t = n.get("type")
        if t == "text":
            s = n.get("text", "")
            marks = {m.get("type"): m for m in n.get("marks", [])}
            lead, core, trail = s[: len(s) - len(s.lstrip())], s.strip(), s[len(s.rstrip()):]
            if not core:
                out.append(s)
                continue
            s = core
            if "code" in marks:
                s = f"`{s}`"
            if "strong" in marks:
                s = f"**{s}**"
            if "em" in marks:
                s = f"_{s}_"
            if "strike" in marks:
                ctx.strike_nodes += 1
                s = f"~~{s}~~"
            if "link" in marks:
                s = f"[{s}]({marks['link'].get('attrs', {}).get('href', '')})"
            out.append(lead + s + trail)
        elif t == "hardBreak":
            out.append("\n")
        elif t == "mention":
            out.append("@" + n.get("attrs", {}).get("text", "?").lstrip("@"))
        elif t == "emoji":
            out.append(n.get("attrs", {}).get("text") or n.get("attrs", {}).get("shortName", ""))
        elif t == "inlineCard":
            out.append(n.get("attrs", {}).get("url", "[card]"))
        elif t == "status":
            out.append("[" + n.get("attrs", {}).get("text", "") + "]")
        elif t == "date":
            out.append(str(n.get("attrs", {}).get("timestamp", "")))
        elif t == "media":
            out.append("[media:" + str(n.get("attrs", {}).get("alt") or n.get("attrs", {}).get("id", "")) + "]")
        else:
            ctx.unknown.add(t)
            out.append(inline(n.get("content", []), ctx))
    return re.sub(r"~~(\s*)~~", r"\1", "".join(out))


def record(nodes, ctx):
    """Classify one text block as STRUCK / PARTIAL / ACTIVE."""
    full = text_of_inline(nodes)
    if not full.strip():
        return
    struck = [s for s in struck_runs(nodes)]
    st = "".join(struck).strip()
    if st and st == full.strip():
        state = "STRUCK"
    elif st:
        state = "PARTIAL"
    else:
        state = "ACTIVE"
    ctx.blocks.append((state, full.strip(), [s.strip() for s in struck if s.strip()]))


def text_of_inline(nodes):
    out = []
    for n in nodes or []:
        if n.get("type") == "text":
            out.append(n.get("text", ""))
        elif n.get("type") == "hardBreak":
            out.append("\n")
        elif n.get("type") == "mention":
            out.append(n.get("attrs", {}).get("text", ""))
        else:
            out.append(text_of_inline(n.get("content", [])))
    return "".join(out)


def struck_runs(nodes):
    for n in nodes or []:
        if n.get("type") == "text" and any(m.get("type") == "strike" for m in n.get("marks", [])):
            yield n.get("text", "")
        elif n.get("content"):
            yield from struck_runs(n["content"])


def block(node, ctx, depth=0):
    t = node.get("type")
    c = node.get("content", [])
    pad = "  " * depth
    if t == "paragraph":
        record(c, ctx)
        return pad + inline(c, ctx) + "\n"
    if t == "heading":
        record(c, ctx)
        return "#" * int(node.get("attrs", {}).get("level", 1)) + " " + inline(c, ctx) + "\n"
    if t in ("bulletList", "orderedList"):
        out = []
        for i, item in enumerate(c, 1):
            mark = "- " if t == "bulletList" else f"{i}. "
            out.append(list_item(item, mark, ctx, depth))
        return "".join(out)
    if t == "taskList":
        out = []
        for it in c:
            if it.get("type") == "taskList":        # nested task list
                out.append(block(it, ctx, depth + 1))
                continue
            kids = it.get("content", [])
            record(kids, ctx)
            box = "- [x] " if it.get("attrs", {}).get("state") == "DONE" else "- [ ] "
            out.append(pad + box + inline(kids, ctx) + "\n")
        return "".join(out)
    if t == "table":
        return table(node, ctx)
    if t == "codeBlock":
        return pad + "```\n" + text_of(c) + "\n" + pad + "```\n"
    if t == "blockquote":
        return "".join("> " + ln + "\n" for ln in "".join(block(x, ctx) for x in c).rstrip("\n").split("\n"))
    if t == "rule":
        return "---\n"
    if t == "panel":
        return f"[panel:{node.get('attrs', {}).get('panelType', '')}]\n" + "".join(block(x, ctx, depth) for x in c)
    if t in ("mediaSingle", "mediaGroup"):
        return pad + " ".join(inline(c, ctx).split()) + "\n"
    if t == "expand" or t == "nestedExpand":
        return "▸ " + node.get("attrs", {}).get("title", "") + "\n" + "".join(block(x, ctx, depth) for x in c)
    ctx.unknown.add(t)
    return "".join(block(x, ctx, depth) for x in c)


def list_item(item, mark, ctx, depth):
    kids = item.get("content", [])
    first, rest, pad = True, [], "  " * depth
    out = ""
    for k in kids:
        if k.get("type") in ("bulletList", "orderedList", "taskList"):
            out += block(k, ctx, depth + 1)
        elif first:
            kc = k.get("content", [])
            if k.get("type") in ("paragraph", "heading"):
                record(kc, ctx)
                out += pad + mark + inline(kc, ctx) + "\n"
            else:
                out += pad + mark + block(k, ctx).rstrip("\n") + "\n"
            first = False
        else:
            out += block(k, ctx, depth + 1)
    if first and not out:
        out = pad + mark + "\n"
    return out


def table(node, ctx):
    rows = []
    for r in node.get("content", []):
        cells = []
        for cell in r.get("content", []):
            parts = []
            for b in cell.get("content", []):
                parts.append(" ".join(block(b, ctx).split()))
            cells.append(" ".join(p for p in parts if p).replace("|", "\\|"))
        rows.append(cells)
    if not rows:
        return ""
    w = max(len(r) for r in rows)
    rows = [r + [""] * (w - len(r)) for r in rows]
    lines = ["| " + " | ".join(r) + " |" for r in rows]
    lines.insert(1, "|" + "---|" * w)
    return "\n".join(lines) + "\n"


def render_adf(doc, ctx=None):
    ctx = ctx or Ctx()
    if not isinstance(doc, dict):
        return (str(doc) if doc else ""), ctx
    return "".join(block(b, ctx) for b in doc.get("content", [])).rstrip("\n") + "\n", ctx


def html_strikes(h):
    h = h or ""
    return len(re.findall(r"<del[\s>]|<s[\s>]|<strike[\s>]|line-through", h, flags=re.I))


# ----------------------------------------------------------------------------- commands
def issue_fields(rich):
    f = f"summary,description,status,issuetype,assignee,comment,priority,{AC_FIELD}"
    return f + (",attachment,labels,parent,fixVersions,issuelinks" if rich else "")


def classification(ctx, title, list_active=True):
    lines = [f"  {title}:"]
    struck = [b for b in ctx.blocks if b[0] in ("STRUCK", "PARTIAL")]
    active = [b for b in ctx.blocks if b[0] == "ACTIVE"]
    for state, text, spans in ctx.blocks:
        if state == "ACTIVE":
            if list_active:
                lines.append(f"    [ACTIVE]  {text[:160]}")
        elif state == "STRUCK":
            lines.append(f"    [STRUCK - rejected, ignore]  ~~{text[:160]}~~")
        else:
            lines.append(f"    [PARTIAL - struck: {'; '.join(spans)[:120]}]  {text[:160]}")
    if not ctx.blocks:
        lines.append("    (no text)")
    elif not list_active:
        lines.append(f"    {len(active)} active block(s) not listed; {len(struck)} struck/partial block(s) listed above")
    return lines, bool(struck)


def render_issue(data, rich, comments=None, rendered=None):
    f = data.get("fields", {})
    out = [
        f"Key: {data['key']}",
        f"Type: {f.get('issuetype', {}).get('name', '?')}",
        f"Status: {f.get('status', {}).get('name', '?')}",
        f"Priority: {f.get('priority', {}).get('name', '?')}",
        f"Assignee: {f['assignee']['displayName'] if f.get('assignee') else 'Unassigned'}",
        f"Summary: {f.get('summary', '?')}",
    ]
    if rich:
        if f.get("parent"):
            p = f["parent"]
            out.append(f"Parent: {p.get('key')} | {p.get('fields', {}).get('summary', '')}")
        if f.get("fixVersions"):
            out.append("Fix versions: " + ", ".join(v.get("name", "?") for v in f["fixVersions"]))
        if f.get("labels"):
            out.append("Labels: " + ", ".join(f["labels"]))
    out.append("")
    cx_d, cx_a = Ctx(), Ctx()
    desc = f.get("description")
    d_txt, _ = render_adf(desc, cx_d) if desc else ("", cx_d)
    out.append("Description:" if desc else "Description: (none)")
    if desc:
        out.append(d_txt.rstrip("\n"))
    out.append("")
    ac = f.get(AC_FIELD)
    a_txt = ""
    if ac and isinstance(ac, dict) and ac.get("type") == "doc":
        a_txt, _ = render_adf(ac, cx_a)
        out += ["Acceptance Criteria:", a_txt.rstrip("\n"), ""]
    elif ac:
        out += ["Acceptance Criteria:", str(ac), ""]

    all_comments = comments if comments is not None else f.get("comment", {}).get("comments", [])
    shown = all_comments if rich else all_comments[-5:]
    cx_c = Ctx()
    if all_comments:
        out.append(f"Comments ({len(all_comments)}{'' if rich or len(all_comments) <= 5 else ', showing last 5'}):")
        for c in shown:
            body, _ = render_adf(c.get("body", {}), cx_c)
            out.append(f"  [{c.get('created', '?')[:10]}] {c.get('author', {}).get('displayName', '?')}: {body.strip()}")
    strikes = cx_d.strike_nodes + cx_a.strike_nodes + cx_c.strike_nodes
    if not rich:
        if strikes:
            out.append("")
            out.append(f"NOTICE: {strikes} struck-through span(s) above are shown as ~~text~~. Struck text is REJECTED, not a requirement. Use --rich for the full check.")
        return "\n".join(out)

    # ---- rich extras
    att = f.get("attachment") or []
    if att:
        out += ["", f"Attachments ({len(att)}):"]
        for a in att:
            out.append(f"  {a.get('filename')} | {a.get('mimeType')} | {a.get('size')} bytes | {a.get('content')}")
    links = f.get("issuelinks") or []
    if links:
        out += ["", "Linked work items:"]
        for l in links:
            other = l.get("outwardIssue") or l.get("inwardIssue") or {}
            kind = l.get("type", {}).get("outward" if l.get("outwardIssue") else "inward", "")
            out.append(f"  {kind} {other.get('key')} | {other.get('fields', {}).get('status', {}).get('name', '?')} | {other.get('fields', {}).get('summary', '')}")

    rf = (rendered or {})
    r_desc, r_ac = html_strikes(rf.get("description")), html_strikes(rf.get(AC_FIELD))
    r_cm = sum(html_strikes(c.get("renderedBody")) for c in (comments or []))
    out += ["", "FORMATTING CHECK (strikethrough = rejected content)"]
    for title, cx, la in (("Description", cx_d, False), ("Acceptance Criteria (each clause is binding unless struck)", cx_a, True)):
        lines, _ = classification(cx, title, la)
        out += lines
    for label, adf, rend in (("description", cx_d.strike_nodes, r_desc), ("acceptance criteria", cx_a.strike_nodes, r_ac), ("comments", cx_c.strike_nodes, r_cm)):
        ok = (adf > 0) == (rend > 0)
        out.append(f"  cross-check {label}: ADF strike nodes={adf}, rendered strike tags={rend} -> {'agree' if ok else 'DISAGREE - treat the struck text as rejected and tell the user'}")
    if cx_c.strike_nodes:
        out.append(f"  comments contain {cx_c.strike_nodes} struck-through span(s); shown as ~~text~~ above")
    unk = sorted((cx_d.unknown | cx_a.unknown | cx_c.unknown) - {None})
    if unk:
        out.append(f"  WARNING: unrendered ADF node types (content may be incomplete): {', '.join(unk)}")
    out.append(f"  Retrieval: GET /rest/api/3/issue/{data['key']}?expand=renderedFields (raw ADF, cross-checked against rendered HTML); "
               f"comments via GET /rest/api/3/issue/{data['key']}/comment?expand=renderedBody")
    return "\n".join(out)


def fetch_issue(key, rich):
    key = valid_key(key)
    exp = "&expand=renderedFields" if rich else ""
    return get(f"/rest/api/3/issue/{key}?fields={issue_fields(rich)}{exp}")


def all_comments(key):
    out, start = [], 0
    while True:
        d = get(f"/rest/api/3/issue/{key}/comment?startAt={start}&maxResults=100&expand=renderedBody")
        out += d.get("comments", [])
        start += len(d.get("comments", []))
        if not d.get("comments") or start >= d.get("total", 0):
            return out


def valid_key(key):
    if not re.fullmatch(r"[A-Za-z][A-Za-z0-9]+-\d+", key or ""):
        raise JiraError("request", f"'{key}' is not a Jira issue key", "", "")
    return key.upper()


def cmd_view(args):
    rich = "--rich" in args
    keys = [a for a in args if not a.startswith("--")]
    if len(keys) != 1:
        raise JiraError("request", "usage: jira view <ISSUE-KEY> [--rich]")
    key = valid_key(keys[0])
    data = fetch_issue(key, rich)
    comments = all_comments(key) if rich else None
    say(render_issue(data, rich, comments, data.get("renderedFields")))


def cmd_feature(args):
    rich = "--rich" in args
    keys = [a for a in args if not a.startswith("--")]
    if len(keys) != 1:
        raise JiraError("request", "usage: jira feature <FEATURE-KEY> [--rich]")
    key = valid_key(keys[0])
    data = fetch_issue(key, rich)
    say(render_issue(data, rich, all_comments(key) if rich else None, data.get("renderedFields")))
    say("\nChild Work Items:\n---")
    issues = []
    for jql in (f'parent = "{key}"', f'"Parent Link" = "{key}"', f'"Epic Link" = "{key}"'):
        try:
            issues = search_issues(jql + " ORDER BY key", "summary,status,issuetype")
        except JiraError as e:
            if e.kind == "request":     # JQL field does not exist in this project: try the next linkage field
                continue
            raise                       # auth / network / server errors are never swallowed
        if issues:
            break
    say(list_issues(issues) if issues else "  (no child work items found via parent / Parent Link / Epic Link)")


def list_issues(issues):
    if not issues:
        return "  (none)"
    lines = [f"{i.get('key','?')} | {i.get('fields',{}).get('issuetype',{}).get('name','?')} | "
             f"{i.get('fields',{}).get('status',{}).get('name','?')} | {i.get('fields',{}).get('summary','?')}" for i in issues]
    return "\n".join(lines) + f"\n\nTotal: {len(issues)} work item(s)"


def sprint_issues(state, show_goal):
    need("JIRA_BOARD_ID", "JIRA_ACCOUNT_ID")
    sprints = get(f"/rest/agile/1.0/board/{os.environ['JIRA_BOARD_ID']}/sprint?state={state}").get("values", [])
    if not sprints:
        say("No active sprint found." if state == "active" else "No future sprints found.")
        return
    for sp in sprints:
        say(f"Sprint: {sp.get('name')}")
        if show_goal and sp.get("goal"):
            say(f"Goal: {sp['goal']}")
        say("---")
        got, start = [], 0
        while True:
            q = urllib.parse.urlencode({"jql": f"assignee={os.environ['JIRA_ACCOUNT_ID']}", "fields": "summary,status,issuetype",
                                        "startAt": start, "maxResults": 50})
            d = get(f"/rest/agile/1.0/sprint/{sp['id']}/issue?{q}")
            got += d.get("issues", [])
            start += len(d.get("issues", []))
            if not d.get("issues") or start >= d.get("total", 0):
                break
        if not got:
            say("No issues assigned to you.")
        for i in got:
            f = i["fields"]
            say(f"{i['key']} | {f.get('issuetype',{}).get('name','?')} | {f.get('status',{}).get('name','?')} | {f.get('summary','?')}")
        if state != "active":
            say()


def cmd_sprint(args):
    sprint_issues("active", True)


def cmd_upcoming(args):
    sprint_issues("future", False)


def cmd_releases(args):
    need("JIRA_PROJECT_KEY")
    vs = get(f"/rest/api/3/project/{os.environ['JIRA_PROJECT_KEY']}/versions")
    if not vs:
        say("No fix versions found for project.")
        return
    vs.sort(key=lambda v: (v.get("released", False), v.get("releaseDate", "")))
    state = lambda v: "archived" if v.get("archived") else ("released" if v.get("released") else "unreleased")
    say("ID | STATE | NAME | RELEASE DATE")
    for v in vs:
        say(f"{v.get('id','?')} | {state(v)} | {v.get('name','?')} | {v.get('releaseDate','')}")
    say(f"\nTotal: {len(vs)} version(s). Drill in with:  jira release <ID|NAME>")


def cmd_release(args):
    need("JIRA_PROJECT_KEY")
    if len(args) != 1:
        raise JiraError("request", "usage: jira release <VERSION-ID|NAME>")
    ver, pk = args[0], os.environ["JIRA_PROJECT_KEY"]
    clause = ver if ver.isdigit() else '"' + ver.replace("\\", "\\\\").replace('"', '\\"') + '"'
    say(f"Fix Version: {ver}\n---")
    say(list_issues(search_issues(f'project = "{pk}" AND fixVersion = {clause} ORDER BY key', "summary,status,issuetype")))


def transitions(key):
    return get(f"/rest/api/3/issue/{key}/transitions").get("transitions", [])


def current_status(key):
    return get(f"/rest/api/3/issue/{key}?fields=status")["fields"]["status"]["name"]


def do_transition(key, target):
    """Returns (ok, message). ok False means SOFT_BLOCK (transition not available)."""
    avail = transitions(key)
    tid = next((t["id"] for t in avail if t["name"].lower() == target.lower() or t.get("to", {}).get("name", "").lower() == target.lower()), None)
    if not tid:
        names = ", ".join(t["name"] for t in avail) or "(none)"
        return False, (f"SOFT_BLOCK: {key} cannot move to '{target}' from '{current_status(key)}'. Available transitions: {names}.\n"
                       f"  Keep working the story as if it were In Progress. Tell the user it could not be moved and likely needs the product owner "
                       f"(usually a parent feature setting). Skip later transitions. Comments are still allowed.")
    request("POST", f"/rest/api/3/issue/{key}/transitions", body={"transition": {"id": tid}})
    return True, f"OK: {key} transitioned to '{target}'"


def cmd_status(args):
    if not args or len(args) > 2:
        raise JiraError("request", "usage: jira status <ISSUE-KEY> [target-status]")
    key = valid_key(args[0])
    if len(args) == 1:
        for t in transitions(key):
            say(f"{t['id']}: {t['name']}")
        return
    ok, msg = do_transition(key, args[1])
    say(msg)
    return 0 if ok else EXIT_SOFT


def cmd_preflight(args):
    need("JIRA_BASE_URL", "JIRA_EMAIL", "JIRA_API_TOKEN")
    me = get("/rest/api/3/myself")
    mode = "scoped token via api.atlassian.com" if os.environ.get("JIRA_CLOUD_ID") else "direct site"
    say(f"OK: authenticated as {me.get('displayName', '?')} ({mode})")
    pk = os.environ.get("JIRA_PROJECT_KEY")
    if pk:
        get(f"/rest/api/3/project/{pk}")
        say(f"OK: project {pk} readable")
    for name in ("JIRA_BOARD_ID", "JIRA_ACCOUNT_ID"):
        if not os.environ.get(name):
            say(f"note: {name} is not set (needed for sprint/upcoming only)")


def cmd_comment(args):
    if len(args) != 2:
        raise JiraError("request", "usage: jira comment <ISSUE-KEY> <message>")
    key = valid_key(args[0])
    doc = {"type": "doc", "version": 1, "content": [{"type": "paragraph", "content": [{"type": "text", "text": args[1]}]}]}
    request("POST", f"/rest/api/3/issue/{key}/comment", body={"body": doc})
    say(f"OK: Comment added to {key}")


HELP = """Usage: jira <command> [args]

Commands:
  preflight                       Check config + auth + project access (run this first)
  sprint                          List current sprint issues assigned to you
  upcoming                        List future sprint issues assigned to you
  view <ISSUE-KEY> [--rich]       Show issue details. --rich: all comments, struck-through check, attachments, links
  feature <FEATURE-KEY> [--rich]  Show feature details + its child work items
  releases                        List fix versions (releases) for JIRA_PROJECT_KEY
  release <VERSION-ID|NAME>       List work items in a fix version
  status <ISSUE-KEY> [status]     List transitions, or move the issue (exit 71 = SOFT_BLOCK, not available)
  comment <ISSUE-KEY> <message>   Add a comment. Markdown subset (tables, lists, [x] tasks, ~~strike~~, code). Also --file F, --stdin,
                                  --plain (no markdown), --embed (try to embed ![alt](file.png) images already attached)
  attach <ISSUE-KEY> <FILE>...    Upload attachments (refuses credential-looking files)
  ac-get <ISSUE-KEY> [--json]     Show the Acceptance Criteria field
  ac-set <ISSUE-KEY> --md-file F | --json-file F [--apply]
                                  Replace the Acceptance Criteria. Default is a DRY RUN that prints a diff.
                                  Only run with --apply after the user approved that exact diff.
  help                            Show this help

Exit codes: 0 ok, 1 error, 70 JIRA_HARD_STOP (access failed: stop, no workaround), 71 SOFT_BLOCK (transition unavailable)."""


def cmd_help(args):
    say(HELP)


COMMANDS = {
    "view": cmd_view, "feature": cmd_feature, "sprint": cmd_sprint, "upcoming": cmd_upcoming,
    "releases": cmd_releases, "release": cmd_release, "status": cmd_status, "preflight": cmd_preflight,
    "comment": cmd_comment, "help": cmd_help,
}


def main(argv):
    try:
        from jira_writes import WRITE_COMMANDS      # added in a later step; absent until then
        COMMANDS.update(WRITE_COMMANDS)
    except ImportError:
        pass
    cmd = argv[0] if argv else "help"
    if cmd not in COMMANDS:
        say("Unknown command: " + cmd, err=True)
        cmd_help([])
        return EXIT_ERROR
    try:
        rc = COMMANDS[cmd](argv[1:])
        return rc or 0
    except JiraError as e:
        if e.kind in ("auth", "config"):
            return hard_stop(e)
        say(f"ERROR: {e.summary}", err=True)
        if e.detail:
            say(f"  {e.detail[:600]}", err=True)
        return EXIT_ERROR


if __name__ == "__main__":
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import jira_core as _self      # one shared module instance, so jira_writes sees the same JiraError class
    sys.exit(_self.main(sys.argv[1:]))
