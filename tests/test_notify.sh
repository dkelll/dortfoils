#!/usr/bin/env bash
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib.sh"
N="$HERE/../.kiro/hooks/notify.py"

T=$(mktmp); trap 'rm -rf "$T"' EXIT
export KIRO_NOTIFY_DIR="$T/state" KIRO_NOTIFY_CMD="$T/fake" KIRO_SESSION_ID=sess1
unset KIRO_NOTIFY_OFF KIRO_NOTIFY_SECONDS
cat > "$T/fake" <<'EOF'
#!/bin/bash
printf '%s|%s|%s\n' "$1" "$2" "$3" >> "$FAKE_LOG"
EOF
chmod +x "$T/fake"; export FAKE_LOG="$T/calls.log"

ev_start() { printf '{"hook_event_name":"userPromptSubmit","cwd":"/x/comm-org","prompt":"p"}'; }
ev_stop()  { python3 -c 'import json,sys;print(json.dumps({"hook_event_name":"stop","cwd":"/x/comm-org","assistant_response":sys.argv[1]}))' "$1"; }
age() { python3 -c "import time,sys;open('$KIRO_NOTIFY_DIR/sess1.start','w').write(str(time.time()-$1))"; }
calls() { cat "$FAKE_LOG" 2>/dev/null; }
reset() { : > "$FAKE_LOG"; }

echo "-- userPromptSubmit"
out=$(ev_start | python3 "$N"); rc=$?
assert_rc 0 $rc "exits 0"; assert_eq "" "$out" "prints nothing (stdout would go into the model's context)"
assert_file "$KIRO_NOTIFY_DIR/sess1.start" "start time recorded"
assert_eq "700" "$(stat -f %Lp "$KIRO_NOTIFY_DIR")" "state dir is private (700)"

echo "-- stop: quick turn that is simply done -> silent"
reset; ev_start | python3 "$N"; ev_stop "Fixed the typo in the label. Tests pass." | python3 "$N"
assert_eq "" "$(calls)" "a quick, finished turn does not notify"

echo "-- stop: long turn -> notifies with the duration"
reset; age 75; ev_stop "Deployed and ran the tests. All green." | python3 "$N"
assert_contains "$(calls)" "Kiro finished (1m 15s)|comm-org|Deployed and ran the tests. All green." "long turn notifies with elapsed time, folder, last line"
reset; age 59; ev_stop "Done." | python3 "$N"; assert_eq "" "$(calls)" "59s is under the 60s default"
reset; age 60; ev_stop "Done." | python3 "$N"; assert_contains "$(calls)" "Kiro finished" "60s is at the threshold"
reset; age 12; KIRO_NOTIFY_SECONDS=10 bash -c "$(declare -f ev_stop); ev_stop 'Done.' | python3 '$N'"; assert_contains "$(calls)" "Kiro finished (12s)" "KIRO_NOTIFY_SECONDS is honored"

echo "-- stop: waiting on the user -> notifies even when the turn was quick"
for r in "I found two candidates. Which project is this story for?" "Does this plan look right?" "Ready to go. Should I deploy to dev now?" \
         "JIRA_HARD_STOP: authentication failed (HTTP 401). Update JIRA_API_TOKEN." "CAP REACHED: 5 of 5 iterations used." \
         "LOGIN REJECTED for dev-sgv-emp. Set a new value and tell me when it is updated." "CREDENTIAL MISSING: SGV_EMP_TEST_PASSWORD is empty." \
         "I need your approval to write to qa-commdata. Run kiro-unlock --org qa-commdata." "I could not move CEO-1 (SOFT_BLOCK). It likely needs the product owner."; do
  reset; age 3; ev_stop "$r" | python3 "$N"
  assert_contains "$(calls)" "Kiro needs you|comm-org" "needs-you: ${r:0:50}"
done
reset; age 3; ev_stop $'Summary of the change.\n\n```\nwhat is x?\n```\nAll done.' | python3 "$N"
assert_eq "" "$(calls)" "a question mark inside a code block does not count when the reply ends in a statement"
reset; age 3; ev_stop $'Here is the plan.\n\n**Does that look right?**' | python3 "$N"; assert_contains "$(calls)" "Kiro needs you|comm-org|Does that look right?" "markdown around the final question is stripped"
reset; age 3; ev_stop "" | python3 "$N"; assert_eq "" "$(calls)" "empty reply does not notify"

echo "-- Kiro v3: Stop carries no assistant_response; the reply comes from the session transcript"
export KIRO_SESSIONS_ROOT="$T/sessions"; mkdir -p "$KIRO_SESSIONS_ROOT/ws1/sess_v3a"
v3rec() { python3 -c 'import json,sys;print(json.dumps({"id":"x","timestamp":"t","payload":{"type":sys.argv[1],"content":sys.argv[2]}}))' "$1" "$2"; }
tx() { { v3rec user "first question"; v3rec assistant "old answer from an earlier turn."; v3rec user "$1"; shift; for a in "$@"; do v3rec assistant "$a"; done; } > "$KIRO_SESSIONS_ROOT/ws1/sess_v3a/messages.jsonl"; }
stopv3() { printf '{"hook_event_name":"Stop","session_id":"%s","cwd":"/x/comm-org"}' "$1"; }
unset KIRO_SESSION_ID
reset; ev_start >/dev/null; age_sid() { python3 -c "import time;open('$KIRO_NOTIFY_DIR/$1.start','w').write(str(time.time()-$2))"; }
tx "go" "I looked at it." "Which project is this story for?"; age_sid sess_v3a 3; stopv3 sess_v3a | python3 "$N"
assert_contains "$(calls)" "Kiro needs you|comm-org|Which project is this story for?" "v3: a question in the final turn notifies, read from messages.jsonl"
reset; tx "go" "All done. Tests pass."; age_sid sess_v3a 3; stopv3 sess_v3a | python3 "$N"
assert_eq "" "$(calls)" "v3: a finished quick turn stays silent"
reset; tx "go" "JIRA_HARD_STOP: authentication failed (HTTP 401)"; age_sid sess_v3a 3; stopv3 sess_v3a | python3 "$N"
assert_contains "$(calls)" "Kiro needs you" "v3: a hard stop notifies"
reset; { v3rec user "earlier"; v3rec assistant "Is this right?"; v3rec user "yes"; v3rec assistant "Done, thanks."; } > "$KIRO_SESSIONS_ROOT/ws1/sess_v3a/messages.jsonl"; age_sid sess_v3a 3; stopv3 sess_v3a | python3 "$N"
assert_eq "" "$(calls)" "v3: only the final turn counts (an old question does not re-notify)"
reset; age_sid sess_v3a 90; stopv3 sess_v3a | python3 "$N"; assert_contains "$(calls)" "Kiro finished (1m 30s)" "v3: a long turn still notifies with the duration"
reset; age_sid sess_nope 3; stopv3 sess_nope | python3 "$N"; assert_rc 0 $? "v3: a missing transcript is harmless"; assert_eq "" "$(calls)" "...and silent"
reset; age_sid sess_v3a 3; stopv3 '../../etc' | python3 "$N"; assert_rc 0 $? "v3: a hostile session id cannot escape the sessions directory"
unset KIRO_SESSIONS_ROOT; export KIRO_SESSION_ID=sess1

echo "-- input handling"
reset; age 200; ev_stop "Done." | python3 "$N" ; assert_contains "$(calls)" "Kiro finished" "(sanity) long turn"
reset; rm -f "$KIRO_NOTIFY_DIR/sess1.start"; ev_stop "Done." | python3 "$N"; assert_eq "" "$(calls)" "no recorded start -> treated as a quick turn, no crash"
echo 'garbage' | python3 "$N"; assert_rc 0 $? "garbage input exits 0"
python3 "$N" < /dev/null; assert_rc 0 $? "empty input exits 0"
printf '{"hook_event_name":"preToolUse","tool_name":"shell"}' | python3 "$N"; assert_rc 0 $? "unrelated event ignored"
reset; age 200; KIRO_NOTIFY_OFF=1 bash -c "$(declare -f ev_stop); ev_stop 'Done.' | python3 '$N'"; assert_eq "" "$(calls)" "KIRO_NOTIFY_OFF silences it"
KIRO_NOTIFY_CMD=/nonexistent/binary bash -c "$(declare -f ev_stop); ev_stop 'Which one?' | python3 '$N'"; assert_rc 0 $? "a broken notifier command never fails the hook"
reset; age 200; KIRO_SESSION_ID=other ev_start | KIRO_SESSION_ID=other python3 "$N"; KIRO_SESSION_ID=other bash -c "$(declare -f ev_stop); ev_stop 'Done.' | python3 '$N'"
assert_eq "" "$(calls)" "sessions are tracked separately (a fresh session is not charged for another's age)"

echo "-- stale state cleanup"
touch -t 202001010000 "$KIRO_NOTIFY_DIR/dead-session.start"; ev_start | python3 "$N"
assert_no_file "$KIRO_NOTIFY_DIR/dead-session.start" "state from long-dead sessions is removed"

echo "-- AppleScript injection safety (real osascript argv path, nothing displayed)"
python3 - "$N" <<'PY'
import sys, importlib.util, subprocess
spec = importlib.util.spec_from_file_location("n", sys.argv[1]); n = importlib.util.module_from_spec(spec); spec.loader.exec_module(n)
calls = []
orig = subprocess.run
subprocess.run = lambda *a, **k: calls.append(a[0]) or None
import os; os.environ.pop("KIRO_NOTIFY_CMD", None)
n.notify('T"; do shell script "touch /tmp/PWNED_NOTIFY"; "', 'sub', 'msg" & (do shell script "id") & "')
cmd = calls[0]
script = cmd[2]
assert "touch" not in script and "PWNED" not in script and "do shell script" not in script, script   # hostile text is in argv, not in the script
assert cmd[-3].startswith('T"; do shell script'), cmd
PY
assert_rc 0 $? "hostile reply text travels as argv and never becomes AppleScript"
assert_no_file /tmp/PWNED_NOTIFY "and nothing was executed"
python3 - "$N" <<'PY'
import sys; src = open(sys.argv[1]).read()
assert '"osascript"' in src and 'display notification' in src
PY
assert_rc 0 $? "the production path really calls osascript display notification"
finish
