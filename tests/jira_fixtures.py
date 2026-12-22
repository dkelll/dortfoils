#!/usr/bin/env python3
"""Route fixtures for mock_jira.py.  usage: jira_fixtures.py KIND  -> JSON on stdout"""
import json
import sys

def t(text, *marks, **attrs):
    n = {"type": "text", "text": text}
    if marks:
        n["marks"] = [{"type": m} if m != "link" else {"type": "link", "attrs": {"href": attrs["href"]}} for m in marks]
    return n

def p(*kids):
    return {"type": "paragraph", "content": list(kids)}

DESC = {"type": "doc", "version": 1, "content": [
    {"type": "heading", "attrs": {"level": 2}, "content": [t("Overview")]},
    p(t("Active requirement one.")),
    p(t("Old requirement removed", "strike")),
    p(t("Keep this "), t("but not this", "strike")),
    {"type": "bulletList", "content": [
        {"type": "listItem", "content": [p(t("Top item")), {"type": "bulletList", "content": [
            {"type": "listItem", "content": [p(t("Nested child"))]}]}]}]},
    {"type": "taskList", "attrs": {"localId": "x"}, "content": [
        {"type": "taskItem", "attrs": {"localId": "1", "state": "DONE"}, "content": [t("Done thing")]},
        {"type": "taskItem", "attrs": {"localId": "2", "state": "TODO"}, "content": [t("Todo thing")]}]},
    {"type": "table", "content": [
        {"type": "tableRow", "content": [{"type": "tableHeader", "content": [p(t("Col A"))]}, {"type": "tableHeader", "content": [p(t("Col B"))]}]},
        {"type": "tableRow", "content": [{"type": "tableCell", "content": [p(t("a1"))]}, {"type": "tableCell", "content": [p(t("b1"))]}]}]},
    p(t("Docs", "link", href="https://example.com/x")),
]}
AC = {"type": "doc", "version": 1, "content": [p(t("AC1 stays active")), p(t("AC2 was rejected", "strike"))]}
CLEAN = {"type": "doc", "version": 1, "content": [p(t("Nothing struck here."))]}

def h(level, text):
    return {"type": "heading", "attrs": {"level": level}, "content": [t(text)]}

def bl(*items):
    return {"type": "bulletList", "content": [{"type": "listItem", "content": [p(*i)]} for i in items]}

# a Defect: no AC field, criteria live under an "Acceptance Criteria" heading in the description
DEFECT_DESC = {"type": "doc", "version": 1, "content": [
    p(t("Users can edit a field they should not.")),
    h(3, "Expected Result"), p(t("Given this is not under the AC heading")),
    h(3, "Acceptance Criteria"),
    p(t("AC1 – Field is read-only", "strong")),
    p(t("Given", "strong"), t(" a user opens the form"), {"type": "hardBreak"}, t("Then", "strong"), t(" the field is read-only")),
    p(t("Writing approach:", "strong"), t(" kept it short.")),
    p(t("AC2: Old idea", "strike")),
    p(t("Given an old clause")),
    p(t("AC3: Remove the field", "strong")),
    bl([t("Given a user creates a record")], [t("Then the field is not shown")]),
    h(3, "Notes"), p(t("Not a criterion.")),
]}

def issue(key="CEO-1", status="Ready for dev", desc=DESC, ac=AC, rendered_desc="<p>x <del>y</del></p>", rendered_ac="<p><del>AC2</del></p>"):
    return {"key": key, "fields": {
        "summary": "Sample story", "status": {"name": status}, "issuetype": {"name": "Story"},
        "priority": {"name": "Medium"}, "assignee": {"displayName": "Dev Person"},
        "description": desc, "customfield_10054": ac,
        "comment": {"comments": []}, "labels": ["bod"],
        "parent": {"key": "EP-9", "fields": {"summary": "Parent feature"}},
        "fixVersions": [{"name": "2026.5"}],
        "attachment": [{"filename": "mock.png", "mimeType": "image/png", "size": 123, "content": "http://x/mock.png"}],
        "issuelinks": [{"type": {"outward": "blocks", "inward": "is blocked by"}, "outwardIssue": {"key": "CEO-7", "fields": {"summary": "Other", "status": {"name": "Open"}}}}],
    }, "renderedFields": {"description": rendered_desc, "customfield_10054": rendered_ac}}

COMMENTS = {"total": 2, "comments": [
    {"id": "1", "created": "2026-11-01T10:00:00.000+0000", "author": {"displayName": "Reviewer"},
     "body": {"type": "doc", "version": 1, "content": [p(t("Use field X"), t(" not field Y", "strike"))]},
     "renderedBody": "<p>Use field X <del>not field Y</del></p>"},
    {"id": "2", "created": "2026-11-02T10:00:00.000+0000", "author": {"displayName": "PO"},
     "body": {"type": "doc", "version": 1, "content": [p(t("Looks good"))]}, "renderedBody": "<p>Looks good</p>"}]}

def g(path, body, status=200, q=""):
    return {"method": "GET", "path": path, "body": body, "status": status, "query_contains": q}

def base_routes():
    return [
        g("/rest/api/3/myself", {"displayName": "Dev Person"}),
        g("/rest/api/3/project/CEO", {"key": "CEO"}),
        g("/rest/api/3/issue/CEO-1", issue(), q="expand=renderedFields"),
        g("/rest/api/3/issue/CEO-1", issue()),
        g("/rest/api/3/issue/CEO-1/comment", COMMENTS),
        g("/rest/api/3/issue/CEO-1/transitions", {"transitions": [{"id": "11", "name": "Ready For Dev"}]}),
        {"method": "POST", "path": "/rest/api/3/issue/CEO-1/transitions", "status": 204, "body": None},
        {"method": "POST", "path": "/rest/api/3/issue/CEO-1/comment", "status": 201, "body": {"id": "55"}},
        g("/rest/api/3/issue/CEO-2", issue("CEO-2", desc=CLEAN, ac=CLEAN, rendered_desc="<p>ok</p>", rendered_ac="<p>ok</p>"), q="expand=renderedFields"),
        g("/rest/api/3/issue/CEO-2/comment", {"total": 0, "comments": []}),
        g("/rest/api/3/issue/CEO-3", issue("CEO-3", rendered_desc="<p>no tags</p>", rendered_ac="<p>no tags</p>"), q="expand=renderedFields"),
        g("/rest/api/3/issue/CEO-3/comment", {"total": 0, "comments": []}),
        g("/rest/agile/1.0/board/42/sprint", {"values": [{"id": 7, "name": "Sprint $(touch /tmp/PWNED_SPRINT) \"q\" 'a'", "goal": "G"}]}),
        g("/rest/agile/1.0/sprint/7/issue", {"total": 1, "issues": [{"key": "CEO-1", "fields": {"summary": "Sample story", "status": {"name": "Open"}, "issuetype": {"name": "Story"}}}]}),
    ]

def writes_routes():
    ac_issue = {"key": "CEO-1", "fields": {"customfield_10054": AC}}
    return [
        {"method": "POST", "path": "/rest/api/3/issue/CEO-1/comment", "status": 201, "body": {"id": "55"}},
        {"method": "POST", "path": "/rest/api/3/issue/CEO-1/attachments", "status": 200,
         "body": [{"id": "900", "filename": "shot.png", "size": 8, "content": "http://127.0.0.1/none"}]},
        {"method": "PUT", "path": "/rest/api/3/issue/CEO-1", "status": 204, "body": None, "store": True},
        {"method": "GET", "path": "/rest/api/3/issue/CEO-1", "status": 200, "body": ac_issue, "overlay": True},
        # Jira omits "fields" entirely when the only requested field is not on the issue type
        g("/rest/api/3/issue/CEO-4", {"key": "CEO-4"}, q="fields=customfield_10054"),
        g("/rest/api/3/issue/CEO-4", {"key": "CEO-4", "fields": {"description": DEFECT_DESC}}, q="fields=description"),
        g("/rest/api/3/issue/CEO-5", {"key": "CEO-5"}, q="fields=customfield_10054"),
        g("/rest/api/3/issue/CEO-5", {"key": "CEO-5", "fields": {"description": CLEAN}}, q="fields=description"),
        {"method": "POST", "path": "/rest/api/3/issue/CEO-9/comment", "status": 403, "body": {"errorMessages": ["no write scope {{TOKEN}}"]}},
        {"method": "POST", "path": "/rest/api/3/issue/CEO-9/attachments", "status": 403, "body": {"errorMessages": ["no attach scope"]}},
    ]

kind = sys.argv[1]
if kind == "base":
    r = base_routes()
elif kind == "feature":
    r = base_routes() + [
        g("/rest/api/3/search/jql", {"errorMessages": ["Field 'Parent Link' does not exist"]}, 400, q="Parent+Link"),
        g("/rest/api/3/search/jql", {"issues": [{"key": "CEO-5", "fields": {"summary": "Child", "status": {"name": "Open"}, "issuetype": {"name": "Story"}}}], "isLast": True}),
    ]
    r.insert(0, g("/rest/api/3/search/jql", {"issues": [], "isLast": True}, q="parent+%3D"))
elif kind == "feature-auth-fail":
    r = base_routes() + [g("/rest/api/3/search/jql", {"message": "bad token"}, 401)]
elif kind in ("401", "403", "404", "500"):
    r = [g(f"/rest/api/3/issue/CEO-1", {"errorMessages": ["echo {{TOKEN}} in body"]}, int(kind)),
         g("/rest/api/3/myself", {"errorMessages": ["echo {{TOKEN}}"]}, int(kind))]
elif kind == "writes":
    r = writes_routes()
elif kind == "html":
    r = [g("/rest/api/3/issue/CEO-1", "<html>Log in with SSO</html>")]
else:
    raise SystemExit("unknown kind " + kind)
print(json.dumps(r))
