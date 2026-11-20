#!/usr/bin/env python3
"""Local web fixture for ui-shot tests: a login page (password 'good-pass'), an app page with an open shadow root.
usage: ui_fixture_server.py PORTFILE LOGFILE      Logs every request path; login attempts are the /attempt?result=... beacons."""
import http.server
import sys

portfile, logfile = sys.argv[1:3]
LOG = open(logfile, "a")

LOGIN = """<!doctype html><html><head><title>Login</title></head><body>
<h1>Log In</h1><input id="username" type="text"><input id="password" type="password"><input id="Login" type="button" value="Log In">
<div id="err" style="color:red"></div>
<script>
document.getElementById('Login').onclick = function(){
  var good = document.getElementById('password').value === 'good-pass';
  fetch('/attempt?result=' + (good ? 'good' : 'bad')).then(function(){
    if (good) { location.href = '/app'; }
    else { document.getElementById('err').textContent = 'Your login attempt has failed. Make sure the username and password are correct.'; }
  });
};
</script></body></html>"""

APP = """<!doctype html><html><head><title>Case List</title></head><body>
<h1>Welcome Case List</h1><p id="plain">Cases: 3</p><div id="host"></div>
<script>
var root = document.getElementById('host').attachShadow({mode:'open'});
root.innerHTML = '<button id="inner">Open record</button><span id="msg"></span>';
root.getElementById('inner').onclick = function(){ root.getElementById('msg').textContent = 'Opened record 001'; };
</script></body></html>"""


class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_GET(self):
        LOG.write(self.path + "\n")
        LOG.flush()
        if self.path.startswith("/attempt"):
            self.send_response(204); self.end_headers(); return
        body = {"/login": LOGIN}.get(self.path.split("?")[0], APP if self.path.split("?")[0] == "/app" else "").encode()
        if not body:
            self.send_response(404); self.end_headers(); return
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
open(portfile, "w").write(str(srv.server_address[1]))
srv.serve_forever()
