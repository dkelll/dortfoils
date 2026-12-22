#!/usr/bin/env bash
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib.sh"
GATE="$HERE/../.kiro/hooks/jira-gate.py"
STORY="$HERE/../.local/scripts/kiro-story"
AGENT="$HERE/../.kiro/agents/jira-agent.json"

T=$(mktmp); trap 'rm -rf "$T"' EXIT
export STORY_RUNS_DIR="$T/runs"

echo "-- kiro-story"
python3 "$STORY" active >/dev/null 2>&1; assert_rc 1 $? "no active story at first"
python3 "$STORY" start "not a key" >/dev/null 2>&1; assert_rc 2 $? "bad key rejected"
out=$(python3 "$STORY" start ceo-12 --project bod); assert_rc 0 $? "start works"
assert_eq "CEO-12" "$(python3 "$STORY" active)" "key upper-cased and active"
assert_file "$T/runs/CEO-12/story.json" "story.json written"
[ -d "$T/runs/CEO-12/shots" ] && pass "shots dir created" || fail "shots dir created"
assert_contains "$(cat "$T/runs/CEO-12/story.json")" '"project": "bod"' "project recorded"
assert_eq "$T/runs/CEO-12" "$(python3 "$STORY" dir)" "dir of active story"
python3 "$STORY" end >/dev/null; python3 "$STORY" active >/dev/null 2>&1; assert_rc 1 $? "end clears active"
assert_file "$T/runs/CEO-12/story.json" "end keeps the evidence directory"

echo "-- jira-gate"
gate() { python3 - "$1" <<'PY' | python3 "$GATE" 2>"$T/err"
import json,sys
print(json.dumps({"hook_event_name":"preToolUse","tool_name":"shell","tool_tags":["shell","@builtin"],"tool_input":{"command":sys.argv[1]}}))
PY
RC=${PIPESTATUS[1]}; ERR=$(cat "$T/err"); }
export GATE

gate "jira view CEO-5 --rich"; assert_rc 0 $RC "read allowed with no active story"
gate "jira preflight && jira sprint"; assert_rc 0 $RC "chained reads allowed"
gate "jira status CEO-5"; assert_rc 0 $RC "listing transitions is a read"
gate "jira ac-set CEO-5 --md-file /tmp/x.md"; assert_rc 0 $RC "ac-set dry run is a read"
gate "git status"; assert_rc 0 $RC "non-jira command ignored"
gate 'jira comment CEO-5 "hi"'; assert_rc 2 $RC "write with no active story blocked"
assert_contains "$ERR" "kiro-story start" "tells how to set the active story"
python3 "$STORY" start CEO-5 >/dev/null
gate 'jira comment CEO-5 "hi"'; assert_rc 0 $RC "comment on the active story allowed"
gate 'jira comment ceo-5 --file /tmp/x.md'; assert_rc 0 $RC "key match is case-insensitive"
gate 'jira attach CEO-5 /tmp/a.png'; assert_rc 0 $RC "attach on the active story allowed"
gate 'jira comment CEO-6 "hi"'; assert_rc 2 $RC "comment on a different story blocked"
assert_contains "$ERR" "active story is CEO-5" "names the active story"
gate 'jira attach CEO-6 /tmp/a.png'; assert_rc 2 $RC "attach on a different story blocked"
gate 'jira status CEO-5 "Ready For Dev"'; assert_rc 0 $RC "-> Ready For Dev allowed"
gate 'jira status CEO-5 "in progress"'; assert_rc 0 $RC "-> In Progress allowed (case-insensitive)"
gate "jira status CEO-5 'In Code Review'"; assert_rc 2 $RC "-> In Code Review blocked without a gate file"
assert_contains "$ERR" "story-evidence check CEO-5" "and says how to get there"
mkdir -p "$T/runs/CEO-5"; echo '{"passed": false}' > "$T/runs/CEO-5/gate.json"
gate "jira status CEO-5 'In Code Review'"; assert_rc 2 $RC "-> In Code Review blocked when the gate did not pass"
echo '{"passed": true}' > "$T/runs/CEO-5/gate.json"
gate "jira status CEO-5 'In Code Review'"; assert_rc 0 $RC "-> In Code Review allowed once the gate passed"
gate 'jira status CEO-5 "In Progress"'; assert_rc 0 $RC "-> In Progress never needs the gate"
echo 'not json' > "$T/runs/CEO-5/gate.json"; gate "jira status CEO-5 'In Code Review'"; assert_rc 2 $RC "corrupt gate file blocks"
rm -f "$T/runs/CEO-5/gate.json"
echo '{"passed": true}' > "$T/runs/CEO-5/gate.json"; gate "jira status CEO-5 'Code Review'"; assert_rc 2 $RC "old status name 'Code Review' is no longer a target"
rm -f "$T/runs/CEO-5/gate.json"
gate 'jira status CEO-5 Done'; assert_rc 2 $RC "-> Done blocked"
assert_contains "$ERR" "Allowed targets" "lists the allowed targets"
gate 'jira status CEO-5 Closed'; assert_rc 2 $RC "-> Closed blocked"
gate 'jira status CEO-6 "In Progress"'; assert_rc 2 $RC "transition on a different story blocked"
gate 'jira ac-set CEO-5 --md-file /tmp/x.md --apply'; assert_rc 0 $RC "ac-set --apply passes the hook (Kiro's prompt is the second gate)"
assert_contains "$ERR" "explicit approval" "and says approval is required"
gate 'jira ac-set CEO-6 --md-file /tmp/x.md --apply'; assert_rc 2 $RC "ac-set --apply on a different story blocked"
gate 'jira delete CEO-5'; assert_rc 2 $RC "unknown subcommand blocked"
gate 'jira view CEO-5; jira comment CEO-6 x'; assert_rc 2 $RC "write hidden after a read in a chain blocked"
gate 'jira view CEO-5 | jira comment CEO-6 x'; assert_rc 2 $RC "write after a pipe blocked"
gate $'echo hi\njira comment CEO-6 x'; assert_rc 2 $RC "write after a real newline blocked"
gate "bash -c 'jira comment CEO-6 x'"; assert_rc 2 $RC "write inside bash -c blocked"
gate "sh -c \"jira status CEO-6 'In Progress'\""; assert_rc 2 $RC "write inside sh -c blocked"
gate 'eval "jira comment CEO-6 x"'; assert_rc 2 $RC "write inside eval blocked"
gate 'FOO=1 jira comment CEO-6 x'; assert_rc 2 $RC "env-prefixed write blocked"
gate 'python3 ~/.local/scripts/jira_core.py comment CEO-6 x'; assert_rc 2 $RC "calling jira_core.py directly is gated too"
gate '~/.local/scripts/jira comment CEO-6 x'; assert_rc 2 $RC "path-qualified jira is gated too"
gate 'jira comment CEO-5 "unbalanced'; assert_rc 2 $RC "unparseable jira command blocked"

echo "-- raw API and credential access"
gate 'curl -s -u a:b https://southwest.atlassian.net/rest/api/3/issue/CEO-5'; assert_rc 2 $RC "curl to atlassian.net blocked"
gate 'curl -H "Authorization: Basic $X" "$JIRA_BASE_URL/rest/api/3/myself"'; assert_rc 2 $RC "curl with JIRA_BASE_URL blocked"
gate 'python3 -c "import urllib.request as u; u.urlopen(\"https://x.atlassian.net/rest/api/3/issue/1\")"'; assert_rc 2 $RC "python urllib to atlassian blocked"
gate 'echo $JIRA_API_TOKEN'; assert_rc 2 $RC "echo token blocked"
gate 'env | grep JIRA_EMAIL'; assert_rc 2 $RC "reading JIRA_EMAIL blocked"
gate 'printenv'; assert_rc 2 $RC "printenv blocked"
gate 'curl -s https://example.com/api'; assert_rc 0 $RC "curl to unrelated host is not this gate's business"

echo "-- other tools and bad input"
python3 "$GATE" <<< '{"hook_event_name":"preToolUse","tool_name":"write","tool_tags":["write"],"tool_input":{"path":"/tmp/x"}}'; assert_rc 0 $? "non-shell tool ignored"
python3 "$GATE" <<< 'garbage' 2>/dev/null; assert_rc 2 $? "garbage event fails closed"

echo "-- jira-agent.json"
python3 -c "import json;json.load(open('$AGENT'))"; assert_rc 0 $? "valid JSON"
python3 - "$AGENT" <<'PY'
import json,fnmatch,sys
a=json.load(open(sys.argv[1])); rules=a["permissions"]["rules"]
allow=[m for r in rules if r.get("capability")=="shell" and r.get("effect")=="allow" for m in r.get("match",[])]
deny=[m for r in rules if r.get("capability")=="shell" and r.get("effect")=="deny" for m in r.get("match",[])]
def v(c):
    if any(fnmatch.fnmatchcase(c,p) for p in deny): return "deny"
    return "allow" if any(fnmatch.fnmatchcase(c,p) for p in allow) else "ask"
yes=["jira sprint","jira upcoming","jira releases","jira preflight","jira help","jira view CEO-2150","jira view CEO-2150 --rich","jira feature EP-2189 --rich","jira ac-get CEO-1","jira ac-get CEO-1 --json",
 "jira release 81895","jira status CEO-1",'jira status CEO-1 "Ready For Dev"','jira status CEO-1 "In Progress"','jira status CEO-1 "In Code Review"',
 "jira comment CEO-1 --file ~/story-runs/CEO-1/comment.md","jira comment CEO-1 --file /Users/x/story-runs/CEO-1/c.md --embed",
 "jira attach CEO-1 ~/story-runs/CEO-1/shots/CEO-1-AC1-login.png","jira attach CEO-1 /Users/x/story-runs/CEO-1/shots/a.jpg"]
no=['jira status CEO-1 Done','jira status CEO-1 "Done"','jira status CEO-1 Closed',"jira ac-set CEO-1 --md-file ~/a.md --apply","jira ac-set CEO-1 --json-file x --apply","jira delete CEO-1"]
ask=["jira ac-set CEO-1 --md-file ~/story-runs/CEO-1/ac.md","jira comment CEO-1 hello world","jira comment CEO-1 --stdin","jira attach CEO-1 ~/.ssh/id_rsa","jira attach CEO-1 /Users/x/.zshrc.local"]
bad=[(c,v(c)) for c in yes if v(c)!="allow"]+[(c,v(c)) for c in no if v(c)!="deny"]+[(c,v(c)) for c in ask if v(c)=="allow"]
if bad: print("MISMATCH:",bad); sys.exit(1)
PY
assert_rc 0 $? "permissions: auto-approve exactly the intended jira commands; Done/Closed/--apply/delete are DENIED; ac-set dry run and free-text comments ask the user"
python3 - "$AGENT" <<'PY'
import json,sys
a=json.load(open(sys.argv[1])); h=a["hooks"]
h=[x for v in h.values() for x in v] if isinstance(h,dict) else h
cmds=" ".join(x.get("command") or x["action"]["command"] for x in h)
assert "guard-paths.py" in cmds and "jira-gate.py" in cmds
assert "subagent" not in a["tools"], a["tools"]
PY
assert_rc 0 $? "carries guard-paths + jira-gate hooks and cannot spawn sub-agents"
kiro-cli agent validate --path "$AGENT" >/dev/null 2>&1; assert_rc 0 $? "kiro-cli agent validate passes"
txt=$(cat "$HERE/../.kiro/agents/jira-agent.txt")
assert_contains "$txt" "JIRA_HARD_STOP" "protocol covers hard stop"
assert_contains "$txt" "SOFT_BLOCK" "protocol covers soft block"
assert_contains "$txt" "jira preflight" "protocol starts with preflight"
assert_contains "$txt" "--rich" "protocol uses rich reads"
assert_contains "$txt" "--apply" "protocol gates AC edits behind dry run + approval"

finish
