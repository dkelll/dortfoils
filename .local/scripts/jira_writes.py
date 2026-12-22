#!/usr/bin/env python3
"""jira_writes: Jira write commands for the `jira` CLI (loaded by jira_core.main()).

  comment KEY [MESSAGE | --file F | --stdin] [--plain] [--embed]   rich comment (markdown subset -> ADF)
  attach KEY FILE [FILE...]                                          upload attachments
  ac-get KEY [--json] [--from-description]                           print the Acceptance Criteria (markdown, or raw ADF); if the field is empty,
                                                                     --from-description reads the description's "Acceptance Criteria" section
  ac-set KEY (--md-file F | --json-file F) [--apply]                 replace the AC. Without --apply: diff only, nothing written.

Markdown subset: # headings, paragraphs, - / 1. / - [ ] lists (2-space nesting), | tables |, ``` code ```, > quotes, ---,
inline **bold**, ~~strike~~, `code`, [text](url), _italic_ (only when bounded by non-word characters, so field_names_like_this stay literal).
Images: ![alt](file.png) is a text reference to the attachment by default; with --embed the CLI tries to embed the uploaded
file (UNVERIFIED against live Jira until the attachment spike has run on a test issue).
"""
import difflib
import json
import mimetypes
import os
import re
import sys
import urllib.error
import urllib.request
import uuid

import jira_core as C

MAX_MB = int(os.environ.get("JIRA_MAX_ATTACH_MB", "25"))
NEVER_ATTACH_NAMES = {".zshrc.local", "secrets.json", ".netrc", ".env", "credentials", "id_rsa", "id_ed25519"}
NEVER_ATTACH_DIRS = (".ssh", ".aws", ".kiro-locks")


# ----------------------------------------------------------------------------- markdown -> ADF
INLINE = [
    ("code", re.compile(r"`([^`]+)`")),
    ("link", re.compile(r"\[([^\]]+)\]\(([^)\s]+)\)")),
    ("bold", re.compile(r"\*\*(.+?)\*\*")),
    ("strike", re.compile(r"~~(.+?)~~")),
    ("em", re.compile(r"(?<![A-Za-z0-9_])_(?!\s)(.+?)(?<!\s)_(?![A-Za-z0-9_])")),
]


def inline(s, marks=()):
    out, pos = [], 0
    while pos < len(s):
        best = None
        for prio, (kind, rx) in enumerate(INLINE):
            m = rx.search(s, pos)
            if m and (best is None or m.start() < best[1].start()):
                best = (kind, m)
        if not best:
            out.append(text(s[pos:], marks))
            break
        kind, m = best
        if m.start() > pos:
            out.append(text(s[pos:m.start()], marks))
        if kind == "code":
            out.append(text(m.group(1), marks + ({"type": "code"},)))
        elif kind == "link":
            out += inline(m.group(1), marks + ({"type": "link", "attrs": {"href": m.group(2)}},))
        else:
            mk = {"bold": "strong", "strike": "strike", "em": "em"}[kind]
            out += inline(m.group(1), marks + ({"type": mk},))
        pos = m.end()
    return [n for n in out if n["text"] != ""]


def text(s, marks):
    n = {"type": "text", "text": s}
    if marks:
        n["marks"] = [dict(m) for m in marks]
    return n


def para_nodes(lines):
    nodes = []
    for i, ln in enumerate(lines):
        if i:
            nodes.append({"type": "hardBreak"})
        nodes += inline(ln.strip())
    return nodes


LIST_RX = re.compile(r"^(\s*)([-*]|\d+\.)\s+(\[[ xX]\]\s+)?(.*)$")


def build_list(items, i, indent):
    """items: [(indent, marker, checked|None, text)]. Returns (node, next_index)."""
    first = items[i]
    kind = "task" if first[2] is not None else ("ordered" if first[1][0].isdigit() else "bullet")
    node = {"type": {"task": "taskList", "ordered": "orderedList", "bullet": "bulletList"}[kind], "content": []}
    if kind == "task":
        node["attrs"] = {"localId": str(uuid.uuid4())}
    while i < len(items) and items[i][0] == indent:
        ind, mark, chk, txt = items[i]
        k2 = "task" if chk is not None else ("ordered" if mark[0].isdigit() else "bullet")
        if k2 != kind:
            break
        i += 1
        child = None
        if i < len(items) and items[i][0] > indent:
            child, i = build_list(items, i, items[i][0])
        if kind == "task":
            node["content"].append({"type": "taskItem", "attrs": {"localId": str(uuid.uuid4()), "state": "DONE" if chk else "TODO"}, "content": inline(txt)})
            if child:
                node["content"].append(child)
        else:
            content = [{"type": "paragraph", "content": inline(txt)}]
            if child:
                content.append(child)
            node["content"].append({"type": "listItem", "content": content})
    return node, i


def split_row(ln):
    ln = ln.strip()
    if ln.startswith("|"):
        ln = ln[1:]
    if ln.endswith("|") and not ln.endswith("\\|"):
        ln = ln[:-1]
    return [c.strip().replace("\\|", "|") for c in re.split(r"(?<!\\)\|", ln)]


def build_table(rows):
    sep = len(rows) > 1 and all(re.fullmatch(r":?-{3,}:?|-+", c.strip()) for c in split_row(rows[1]))
    body = [split_row(r) for i, r in enumerate(rows) if not (sep and i == 1)]
    w = max(len(r) for r in body)
    out = []
    for ri, r in enumerate(body):
        kind = "tableHeader" if sep and ri == 0 else "tableCell"
        out.append({"type": "tableRow", "content": [
            {"type": kind, "attrs": {}, "content": [{"type": "paragraph", "content": inline(c)}]} for c in r + [""] * (w - len(r))]})
    return {"type": "table", "attrs": {"isNumberColumnEnabled": False, "layout": "default"}, "content": out}


def starts_block(ln):
    return bool(re.match(r"^(#{1,6}\s|```|\||>|-{3,}\s*$)", ln) or LIST_RX.match(ln))


def md_to_adf(md):
    lines = md.replace("\r\n", "\n").split("\n")
    blocks, i = [], 0
    while i < len(lines):
        ln = lines[i]
        if not ln.strip():
            i += 1
        elif ln.startswith("```"):
            lang, j, buf = ln[3:].strip(), i + 1, []
            while j < len(lines) and not lines[j].startswith("```"):
                buf.append(lines[j]); j += 1
            node = {"type": "codeBlock", "content": [{"type": "text", "text": "\n".join(buf)}]} if buf else {"type": "codeBlock"}
            if lang:
                node["attrs"] = {"language": lang}
            blocks.append(node); i = j + 1
        elif re.match(r"^#{1,6}\s", ln):
            lvl = len(ln) - len(ln.lstrip("#"))
            blocks.append({"type": "heading", "attrs": {"level": lvl}, "content": inline(ln[lvl:].strip())}); i += 1
        elif ln.startswith("|"):
            j = i
            while j < len(lines) and lines[j].startswith("|"):
                j += 1
            blocks.append(build_table(lines[i:j])); i = j
        elif re.fullmatch(r"-{3,}\s*", ln):
            blocks.append({"type": "rule"}); i += 1
        elif ln.startswith(">"):
            j, buf = i, []
            while j < len(lines) and lines[j].startswith(">"):
                buf.append(lines[j].lstrip(">").strip()); j += 1
            blocks.append({"type": "blockquote", "content": [{"type": "paragraph", "content": para_nodes(buf)}]}); i = j
        elif LIST_RX.match(ln):
            items, j = [], i
            while j < len(lines):
                m = LIST_RX.match(lines[j])
                if not m:
                    break
                ind = len(m.group(1).replace("\t", "  "))
                chk = None if m.group(3) is None else m.group(3).strip().lower() == "[x]"
                items.append((ind, m.group(2), chk, m.group(4))); j += 1
            k = 0
            while k < len(items):
                node, k = build_list(items, k, items[k][0])
                blocks.append(node)
            i = j
        else:
            # One line = one paragraph. The renderer prints one ADF paragraph per line, so this makes
            # ac-get -> edit -> ac-set round-trip without silently merging paragraphs into one block.
            blocks.append({"type": "paragraph", "content": inline(ln.strip())}); i += 1
    return {"type": "doc", "version": 1, "content": blocks or [{"type": "paragraph", "content": []}]}


def image_refs(md):
    return re.findall(r"^!\[([^\]]*)\]\(([^)\s]+)\)\s*$", md, flags=re.M)


def replace_images(md, media):
    """media: {basename: media_uuid or None}. Returns (md_without_image_lines, [mediaSingle nodes at end]) per-line replace."""
    def sub(m):
        alt, name = m.group(1), os.path.basename(m.group(2))
        if media.get(name):
            return ""                       # the image will be embedded; no text stand-in needed
        return f"[attachment] {alt or name} (file: {name})"
    return re.sub(r"^!\[([^\]]*)\]\(([^)\s]+)\)\s*$", sub, md, flags=re.M)


def with_embeds(doc, md, media):
    """Append mediaSingle nodes for images whose media id is known; text refs stay for the rest."""
    for alt, path in image_refs(md):
        mid = media.get(os.path.basename(path))
        if mid:
            doc["content"].append({"type": "mediaSingle", "attrs": {"layout": "center"},
                                   "content": [{"type": "media", "attrs": {"type": "file", "id": mid, "collection": "", "alt": alt}}]})
    return doc


# ----------------------------------------------------------------------------- attachments
def refuse_secret_file(path):
    rp = os.path.realpath(os.path.expanduser(path))
    parts = rp.split(os.sep)
    if os.path.basename(rp) in NEVER_ATTACH_NAMES or any(d in parts for d in NEVER_ATTACH_DIRS):
        raise C.JiraError("request", f"refusing to attach {os.path.basename(rp)}: it looks like a credential or secret file", "", "")
    return rp


def multipart(filename, data, ctype):
    b = "----kiro" + uuid.uuid4().hex
    head = (f"--{b}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"{filename}\"\r\n"
            f"Content-Type: {ctype}\r\n\r\n").encode()
    return b, head + data + f"\r\n--{b}--\r\n".encode()


def upload(key, path):
    rp = refuse_secret_file(path)
    if not os.path.isfile(rp):
        raise C.JiraError("request", f"file not found: {path}")
    size = os.path.getsize(rp)
    if size > MAX_MB * 1024 * 1024:
        raise C.JiraError("request", f"{os.path.basename(rp)} is {size // (1024 * 1024)} MB, over the {MAX_MB} MB limit (JIRA_MAX_ATTACH_MB)")
    ctype = mimetypes.guess_type(rp)[0] or "application/octet-stream"
    with open(rp, "rb") as fh:
        boundary, body = multipart(os.path.basename(rp), fh.read(), ctype)
    res = C.request("POST", f"/rest/api/3/issue/{key}/attachments", data=body,
                    headers={"Content-Type": f"multipart/form-data; boundary={boundary}", "X-Atlassian-Token": "no-check"})
    if not isinstance(res, list) or not res:
        raise C.JiraError("auth", "attachment upload returned no attachment record", str(res)[:300], "Tell the user. Do not retry blindly.")
    return res[0]


def cmd_attach(args):
    if len(args) < 2:
        raise C.JiraError("request", "usage: jira attach <ISSUE-KEY> <FILE> [FILE...]")
    key = C.valid_key(args[0])
    for f in args[1:]:
        a = upload(key, f)
        C.say(f"OK: attached {a.get('filename')} (id {a.get('id')}, {a.get('size')} bytes) to {key}")


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None


def media_id(att):
    """Best effort: the media-services UUID is in the redirect Location of the attachment content URL. None if unresolved."""
    url = att.get("content")
    if not url:
        return None
    try:
        op = urllib.request.build_opener(_NoRedirect)
        req = urllib.request.Request(url, headers={"Authorization": C.auth_header()})
        op.open(req, timeout=C.TIMEOUT)
    except urllib.error.HTTPError as e:
        m = re.search(r"/file/([0-9a-fA-F-]{36})", e.headers.get("Location", "") or "")
        return m.group(1) if m else None
    except Exception:
        return None
    return None


# ----------------------------------------------------------------------------- comment
def read_message(args):
    flags = {"--plain", "--embed", "--stdin", "--file"}
    rest, msg_file, use_stdin, plain, embed, i = [], None, False, False, False, 0
    while i < len(args):
        a = args[i]
        if a == "--file":
            msg_file = args[i + 1]; i += 2
        elif a == "--stdin":
            use_stdin = True; i += 1
        elif a == "--plain":
            plain = True; i += 1
        elif a == "--embed":
            embed = True; i += 1
        else:
            rest.append(a); i += 1
    if not rest:
        raise C.JiraError("request", "usage: jira comment <ISSUE-KEY> [MESSAGE | --file F | --stdin] [--plain] [--embed]")
    key, rest = rest[0], rest[1:]
    if msg_file:
        msg = open(msg_file, encoding="utf-8").read()
    elif use_stdin:
        msg = sys.stdin.read()
    elif rest:
        msg = " ".join(rest)
    else:
        raise C.JiraError("request", "comment needs a MESSAGE, --file, or --stdin")
    if not msg.strip():
        raise C.JiraError("request", "refusing to post an empty comment")
    return C.valid_key(key), msg, plain, embed


def cmd_comment(args):
    key, msg, plain, embed = read_message(args)
    if plain:
        doc = {"type": "doc", "version": 1, "content": [{"type": "paragraph", "content": [{"type": "text", "text": msg}]}]}
    else:
        media = {}
        if embed:
            atts = (C.get(f"/rest/api/3/issue/{key}?fields=attachment")["fields"].get("attachment") or [])
            for a in atts:
                media[a.get("filename")] = media_id(a)
        doc = with_embeds(md_to_adf(replace_images(msg, media)), msg, media)
        if embed:
            missing = [os.path.basename(p) for _, p in image_refs(msg) if not media.get(os.path.basename(p))]
            if missing:
                C.say(f"note: could not embed {', '.join(missing)}; referenced by filename instead (attach it first, or the embed route is not verified yet)", err=True)
    C.request("POST", f"/rest/api/3/issue/{key}/comment", body={"body": doc})
    C.say(f"OK: Comment added to {key}")


# ----------------------------------------------------------------------------- acceptance criteria
def current_ac(key):
    d = C.get(f"/rest/api/3/issue/{key}?fields={C.AC_FIELD}") or {}
    return (d.get("fields") or {}).get(C.AC_FIELD)       # Jira omits "fields" when the issue type has no AC field


AC_HEADING = re.compile(r"\s*acceptance\s+criteria\s*:?\s*", re.I)
SECTION_LABEL = re.compile(r"\s*[A-Za-z][A-Za-z /&()-]{0,40}:\s*")   # a short "Expected:"-style paragraph label
DECORATION = re.compile(r"^\s*[│|>]\s?")                              # a pasted quote bar in front of a line


def _lines(n):
    """Split a top-level paragraph at hard breaks into one paragraph per line. Other blocks pass through."""
    if n.get("type") != "paragraph":
        return [n]
    lines, cur = [], []
    for c in n.get("content", []):
        if c.get("type") == "hardBreak":
            lines.append(cur); cur = []
        else:
            cur.append(c)
    lines.append(cur)
    return [{"type": "paragraph", "content": p} for p in lines if C.text_of(p).strip()]


def _undecorate(n):
    """Drop a leading quote bar (│ | >) pasted in front of a criterion line."""
    c = n.get("content", [])
    if n.get("type") == "paragraph" and c and c[0].get("type") == "text":
        return dict(n, content=[dict(c[0], text=DECORATION.sub("", c[0]["text"]))] + c[1:])
    return n


def description_ac(key):
    """The description's "Acceptance Criteria" section, for issue types without an AC field (Defect).
    The label is a heading, or a paragraph line that is only "Acceptance Criteria" (optional colon, any marks).
    After a heading the section runs to the next heading of the same or higher level; after a paragraph label it runs
    to the next heading or the next short "Label:" line (e.g. "Expected:"). Paragraphs are split at hard breaks and a
    pasted leading quote bar is dropped, so each line is one criterion. None if there is no such label."""
    d = C.get(f"/rest/api/3/issue/{key}?fields=description") or {}
    desc = (d.get("fields") or {}).get("description")
    nodes = [p for n in (desc.get("content", []) if isinstance(desc, dict) else []) for p in _lines(n)]
    for i, n in enumerate(nodes):
        t = n.get("type")
        if t not in ("heading", "paragraph") or not AC_HEADING.fullmatch(C.text_of(n.get("content", []))):
            continue
        level = int(n.get("attrs", {}).get("level", 1)) if t == "heading" else 7   # 7: any heading ends a paragraph label
        out = []
        for m in nodes[i + 1:]:
            if m.get("type") == "heading" and int(m.get("attrs", {}).get("level", 1)) <= level:
                break
            if t == "paragraph" and m.get("type") == "paragraph" and SECTION_LABEL.fullmatch(C.text_of(m.get("content", []))):
                break
            out.append(_undecorate(m))
        return {"type": "doc", "version": 1, "content": out} if out else None
    return None


def cmd_ac_get(args):
    if not args:
        raise C.JiraError("request", "usage: jira ac-get <ISSUE-KEY> [--json] [--from-description]")
    key = C.valid_key(args[0])
    ac = current_ac(key)
    if not ac and "--from-description" in args:
        ac = description_ac(key)
        if ac:
            C.say("note: the Acceptance Criteria field is empty; these criteria are from the description's 'Acceptance Criteria' section", err=True)
    if not ac:
        C.say("(Acceptance Criteria is empty)")
    elif "--json" in args:
        C.say(json.dumps(ac, indent=2))
    else:
        C.say(C.render_adf(ac)[0].rstrip("\n"))


def strikes(doc):
    return C.render_adf(doc)[1].strike_nodes if doc else 0


def cmd_ac_set(args):
    key, md_file, json_file, apply_ = None, None, None, "--apply" in args
    i = 0
    while i < len(args):
        a = args[i]
        if a == "--md-file":
            md_file = args[i + 1]; i += 2
        elif a == "--json-file":
            json_file = args[i + 1]; i += 2
        elif a == "--apply":
            i += 1
        elif key is None and not a.startswith("--"):
            key = C.valid_key(a); i += 1
        else:
            raise C.JiraError("request", f"unexpected argument: {a}")
    if not key or bool(md_file) == bool(json_file):
        raise C.JiraError("request", "usage: jira ac-set <ISSUE-KEY> (--md-file F | --json-file F) [--apply]")
    new = json.load(open(json_file, encoding="utf-8")) if json_file else md_to_adf(open(md_file, encoding="utf-8").read())
    if not (isinstance(new, dict) and new.get("type") == "doc"):
        raise C.JiraError("request", "new Acceptance Criteria must be an ADF document (type: doc)")
    before = current_ac(key)
    b_txt = C.render_adf(before)[0].splitlines() if before else []
    a_txt = C.render_adf(new)[0].splitlines()
    diff = list(difflib.unified_diff(b_txt, a_txt, "AC before", "AC after", lineterm="", n=2))
    C.say(f"Acceptance Criteria change for {key}:")
    C.say("\n".join(diff) if diff else "(no textual change)")
    C.say(f"struck-through spans: before={strikes(before)} after={strikes(new)}")
    if strikes(before) > strikes(new):
        C.say("WARNING: the new content drops struck-through (rejected) text. Confirm that is intended before applying.")
    if not diff:
        C.say("Nothing to write.")
        return
    if not apply_:
        C.say("DRY RUN: nothing was written. Re-run with --apply only after the user has approved this exact diff.")
        return
    C.request("PUT", f"/rest/api/3/issue/{key}", body={"fields": {C.AC_FIELD: new}})
    after = current_ac(key)
    if C.render_adf(after)[0] != C.render_adf(new)[0]:
        C.say("WARNING: the stored Acceptance Criteria differs from what was sent. Re-read it with: jira ac-get " + key, err=True)
        return C.EXIT_ERROR
    C.say(f"OK: Acceptance Criteria updated on {key} and read back identical")


WRITE_COMMANDS = {"comment": cmd_comment, "attach": cmd_attach, "ac-get": cmd_ac_get, "ac-set": cmd_ac_set}
