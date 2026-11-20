#!/usr/bin/env python3
"""Tiny mock Jira server for tests. Never talks to the network beyond 127.0.0.1.

  mock_jira.py PORTFILE ROUTES.json LOGFILE

ROUTES.json is a list of {method, path, query_contains?, status?, body?}. First match wins; no match -> 404.
`body` may be an object (sent as JSON) or a string (sent raw). The string "{{TOKEN}}" in a body is replaced by the
token the client authenticated with, so tests can check that the CLI scrubs it from its output.
Every request is appended to LOGFILE as one JSON line (the Authorization value is never logged).
"""
import base64
import http.server
import json
import sys
import urllib.parse

portfile, routes_file, logfile = sys.argv[1:4]
ROUTES = json.load(open(routes_file))
LOG = open(logfile, "a")
STORE = {}   # fields written by routes with "store": true, returned by routes with "overlay": true


class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _do(self):
        n = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(n) if n else b""
        u = urllib.parse.urlsplit(self.path)
        auth = self.headers.get("Authorization", "")
        tok = ""
        if auth.startswith("Basic "):
            try:
                tok = base64.b64decode(auth[6:]).decode().split(":", 1)[-1]
            except Exception:
                pass
        LOG.write(json.dumps({
            "method": self.command, "path": u.path, "query": u.query,
            "content_type": self.headers.get("Content-Type"),
            "x_atlassian_token": self.headers.get("X-Atlassian-Token"),
            "has_auth": bool(auth), "body": body.decode("utf-8", "replace")[:50000],
        }) + "\n")
        LOG.flush()
        for r in ROUTES:
            if r["method"] == self.command and r["path"] == u.path and r.get("query_contains", "") in u.query:
                b = r.get("body")
                if r.get("store") and body:
                    STORE.update(json.loads(body).get("fields", {}))
                if r.get("overlay") and isinstance(b, dict):
                    b = json.loads(json.dumps(b))
                    b.setdefault("fields", {}).update(STORE)
                payload = "" if b is None else (b if isinstance(b, str) else json.dumps(b))
                payload = payload.replace("{{TOKEN}}", tok).encode()
                self.send_response(r.get("status", 200))
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(payload)))
                self.end_headers()
                self.wfile.write(payload)
                return
        self.send_response(404)
        self.send_header("Content-Length", "0")
        self.end_headers()

    do_GET = do_POST = do_PUT = do_DELETE = _do


srv = http.server.HTTPServer(("127.0.0.1", 0), H)
open(portfile, "w").write(str(srv.server_address[1]))
srv.serve_forever()
