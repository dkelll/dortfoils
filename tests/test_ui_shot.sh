#!/usr/bin/env bash
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib.sh"
S="$HERE/../.local/scripts"
UI="$S/ui-shot"
RESET="$S/kiro-cred-reset"

T=$(mktmp); SRV_PID=""
cleanup() { [ -n "$SRV_PID" ] && kill "$SRV_PID" 2>/dev/null; rm -rf "$T"; }
trap cleanup EXIT
export STORY_RUNS_DIR="$T/runs" KIRO_ZSHRC_LOCAL="$T/zshrc.local"
unset KIRO_PROJECTS

echo "== kiro-cred-reset"
cat > "$KIRO_ZSHRC_LOCAL" <<'EOF'
# my machine settings
export JIRA_API_TOKEN="tok-keep-me"
export SGV_EMP_TEST_USER="tester@example.com"
export SGV_EMP_TEST_PASSWORD="old-secret-pw"   # rotates monthly
OTHER_PASSWORD=untouched
alias ll="ls -l"
EOF
chmod 600 "$KIRO_ZSHRC_LOCAL"
out=$(python3 "$RESET" SGV_EMP_TEST_PASSWORD 2>&1); assert_rc 0 $? "blanks the variable"
assert_contains "$out" "SGV_EMP_TEST_PASSWORD is now blank" "names the variable"
assert_contains "$out" "Do not retry" "tells the agent not to retry"
assert_not_contains "$out" "old-secret-pw" "never prints the value"
assert_contains "$(cat "$KIRO_ZSHRC_LOCAL")" 'export SGV_EMP_TEST_PASSWORD=""   # rotates monthly' "blank keeps export prefix and trailing comment"
assert_contains "$(cat "$KIRO_ZSHRC_LOCAL")" 'export JIRA_API_TOKEN="tok-keep-me"' "other secrets untouched"
assert_contains "$(cat "$KIRO_ZSHRC_LOCAL")" 'OTHER_PASSWORD=untouched' "other password variables untouched"
assert_contains "$(cat "$KIRO_ZSHRC_LOCAL")" 'alias ll="ls -l"' "other lines untouched"
assert_eq "600" "$(stat -f %Lp "$KIRO_ZSHRC_LOCAL")" "file mode preserved"
out=$(python3 "$RESET" SGV_EMP_TEST_PASSWORD 2>&1); assert_contains "$out" "already blank" "second run is a harmless no-op"
python3 "$RESET" JIRA_API_TOKEN >/dev/null 2>&1; assert_rc 2 $? "refuses a variable that is not password-style"
assert_contains "$(cat "$KIRO_ZSHRC_LOCAL")" 'tok-keep-me' "...and left the token alone"
python3 "$RESET" 'X; rm -rf /' >/dev/null 2>&1; assert_rc 2 $? "refuses a malformed name"
python3 "$RESET" >/dev/null 2>&1; assert_rc 2 $? "needs an argument"
KIRO_ZSHRC_LOCAL=/nonexistent/file python3 "$RESET" X_PASSWORD >/dev/null 2>&1; assert_rc 70 $? "missing file is an environment error"

echo "== ui-shot"
if ! command -v node >/dev/null || [ ! -d "/Applications/Google Chrome.app" ]; then echo "  (skipping browser tests: node or Chrome missing)"; finish; exit $?; fi
python3 "$HERE/ui_fixture_server.py" "$T/port" "$T/server.log" & SRV_PID=$!
for _ in $(seq 1 50); do [ -s "$T/port" ] && break; sleep 0.1; done
BASE="http://127.0.0.1:$(cat "$T/port")"
attempts() { grep -c '^/attempt' "$T/server.log" 2>/dev/null || true; }
U() { OUT=$(python3 "$UI" "$@" 2>"$T/err"); RC=$?; ERR=$(cat "$T/err"); ALL="$OUT
$ERR"; }

cat > "$T/steps.json" <<'EOF'
[{"goto": "/app"},
 {"assert_text": "Welcome Case List"},
 {"shot": {"ac": 1, "slug": "case-list", "desc": "list renders"}},
 {"click": "#inner"},
 {"assert_text": "Opened record 001"},
 {"shot": {"ac": 2, "slug": "record-opened", "desc": "shadow DOM click works"}}]
EOF
cat > "$KIRO_ZSHRC_LOCAL" <<'EOF'
export SGV_EMP_TEST_USER="tester@example.com"
export SGV_EMP_TEST_PASSWORD="good-pass"
EOF

echo "-- password login success, shadow DOM, manifest"
U CEO-1 --project sgv-emp --login password --login-url "$BASE/login" --user-var SGV_EMP_TEST_USER --pass-var SGV_EMP_TEST_PASSWORD --steps "$T/steps.json"
assert_rc 0 $RC "run succeeds"
assert_file "$T/runs/CEO-1/shots/CEO-1-AC1-case-list.png" "AC1 screenshot saved with the AC-mapped name"
assert_file "$T/runs/CEO-1/shots/CEO-1-AC2-record-opened.png" "AC2 screenshot saved"
assert_eq "89504e47" "$(head -c 4 "$T/runs/CEO-1/shots/CEO-1-AC1-case-list.png" | xxd -p)" "file is a real PNG"
[ "$(stat -f %z "$T/runs/CEO-1/shots/CEO-1-AC1-case-list.png")" -gt 2000 ] && pass "PNG is not trivially empty" || fail "PNG is not trivially empty"
m=$(cat "$T/runs/CEO-1/shots/manifest.json")
assert_contains "$m" '"ac": 2' "manifest records the AC number"
assert_contains "$m" '"sha256"' "manifest records a checksum"
assert_contains "$m" '"alias": "dev-sgv-emp"' "manifest records the dev org alias"
assert_contains "$m" '"path": "/app"' "manifest records the page path"
assert_contains "$m" 'Opened record 001' "manifest records the passed text assertion"
assert_not_contains "$ALL$m" "good-pass" "password never printed or stored"
assert_eq "1" "$(attempts)" "exactly one login attempt"
rm -rf "$T/runs"

echo "-- wrong password: stop at the first rejection, blank the variable, no retry"
sed -i '' 's/good-pass/stale-pass/' "$KIRO_ZSHRC_LOCAL"; : > "$T/server.log"
U CEO-2 --project sgv-emp --login password --login-url "$BASE/login" --user-var SGV_EMP_TEST_USER --pass-var SGV_EMP_TEST_PASSWORD --steps "$T/steps.json"
assert_rc 5 $RC "rejected login exits 5"
assert_contains "$ALL" "LOGIN REJECTED" "says so"
assert_contains "$ALL" "SGV_EMP_TEST_PASSWORD was blanked" "names the variable it blanked"
assert_contains "$ALL" "Do not retry the login until they do" "tells the agent to wait"
assert_eq "1" "$(attempts)" "the server saw exactly ONE login attempt (no retry, no lockout risk)"
assert_contains "$(cat "$KIRO_ZSHRC_LOCAL")" 'SGV_EMP_TEST_PASSWORD=""' "variable is blank in the file"
assert_contains "$(cat "$KIRO_ZSHRC_LOCAL")" 'SGV_EMP_TEST_USER="tester@example.com"' "username untouched"
assert_not_contains "$ALL" "stale-pass" "stale password never printed"
assert_no_file "$T/runs/CEO-2/shots/CEO-2-AC1-case-list.png" "no screenshots were taken"

echo "-- blank variable: no browser, no attempt"
: > "$T/server.log"
U CEO-3 --project sgv-emp --login password --login-url "$BASE/login" --user-var SGV_EMP_TEST_USER --pass-var SGV_EMP_TEST_PASSWORD --steps "$T/steps.json"
assert_rc 5 $RC "blank credential exits 5"; assert_contains "$ALL" "CREDENTIAL MISSING: SGV_EMP_TEST_PASSWORD" "names the variable"
assert_eq "0" "$(wc -l < "$T/server.log" | tr -d ' ')" "the browser never even loaded the login page"
echo "   user fixes it and says 'updated' -> next run picks it up with no restart"
sed -i '' 's/SGV_EMP_TEST_PASSWORD=""/SGV_EMP_TEST_PASSWORD="good-pass"/' "$KIRO_ZSHRC_LOCAL"
U CEO-3 --project sgv-emp --login password --login-url "$BASE/login" --user-var SGV_EMP_TEST_USER --pass-var SGV_EMP_TEST_PASSWORD --steps "$T/steps.json"
assert_rc 0 $RC "the new value is read at run time"

echo "-- a failed assertion stops the run before any later screenshot"
cat > "$T/bad.json" <<'EOF'
[{"goto": "/app"}, {"assert_text": "Text that is not on the page", "timeout": 1500},
 {"shot": {"ac": 1, "slug": "should-not-exist"}}]
EOF
U CEO-4 --project moments --login password --login-url "$BASE/login" --username t@e.com --pass-var SGV_EMP_TEST_PASSWORD --steps "$T/bad.json"
assert_rc 1 $RC "failed assert_text exits 1"; assert_contains "$ALL" 'assert_text failed: "Text that is not on the page"' "names the failed assertion"
assert_no_file "$T/runs/CEO-4/shots/CEO-4-AC1-should-not-exist.png" "no screenshot of a failing state"
cat > "$T/missing.json" <<'EOF'
[{"goto": "/app"}, {"click": "#nope", "timeout": 1000}, {"shot": {"ac": 1, "slug": "nope"}}]
EOF
U CEO-4 --project moments --login password --login-url "$BASE/login" --username t@e.com --pass-var SGV_EMP_TEST_PASSWORD --steps "$T/missing.json"
assert_rc 1 $RC "a missing element is a failure, not a silent skip"; assert_contains "$ALL" "could not click #nope" "says which"

echo "-- org login (single-use URL) never printed"
cat > "$T/sf" <<EOF
#!/usr/bin/env python3
import sys,json
print(json.dumps({"status":0,"result":{"url":"$BASE/app?sid=SESSION-SECRET-123"}}))
EOF
chmod +x "$T/sf"
SF_BIN="$T/sf" U CEO-5 --project bod --page /app --ac 1 --slug via-org
assert_rc 0 $RC "org login mode works"; assert_not_contains "$ALL" "SESSION-SECRET-123" "login URL token not printed"
assert_not_contains "$(cat "$T/runs/CEO-5/shots/manifest.json")" "SESSION-SECRET-123" "nor stored in the manifest"
assert_contains "$(cat "$T/runs/CEO-5/shots/manifest.json")" '"alias": "dev-sgv-comm"' "bod -> dev-sgv-comm"
printf '#!/bin/sh\necho "{}"; exit 1\n' > "$T/sf2"; chmod +x "$T/sf2"
SF_BIN="$T/sf2" U CEO-5 --project bod --page /app --ac 1 --slug x; assert_rc 70 $RC "no login URL -> environment problem"
assert_contains "$ALL" "sf org login web --alias dev-sgv-comm" "says how to fix it"

echo "-- refusals"
U CEO-6 --project bod --env qa --page /app --ac 1 --slug x; assert_rc 2 $RC "non-dev environment refused"; assert_contains "$ALL" "DEV org only" "says why"
U CEO-6 --project bod --env prod --page /app --ac 1 --slug x; assert_rc 2 $RC "prod refused"
U CEO-6 --page /app --ac 1 --slug x; assert_rc 2 $RC "no --project refused"
U CEO-6 --project nope --page /app --ac 1 --slug x; assert_rc 2 $RC "unknown project refused"
U CEO-6 --project bod --login none; assert_rc 2 $RC "no steps and no page refused"
U "bad key" --project bod --login none --page /app --ac 1 --slug x; assert_rc 2 $RC "bad story key refused"
U CEO-6 --project bod --login none --page /app --ac 1 --slug 'a/../b'; assert_rc 2 $RC "path-like slug refused"
U CEO-6 --project bod --login password --page /app --ac 1 --slug x; assert_rc 2 $RC "password mode without its flags refused"
U CEO-6 --project bod --login nonsense --page /app --ac 1 --slug x; assert_rc 2 $RC "unknown login mode refused"
U CEO-6 --project bod --login none --page /app --ac 1 --slug x --bogus; assert_rc 2 $RC "unknown flag refused"

finish
