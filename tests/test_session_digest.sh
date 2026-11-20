#!/usr/bin/env bash
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib.sh"
SD="$HERE/../.local/scripts/session-digest"
T=$(mktmp); trap 'rm -rf "$T"' EXIT
export KIRO_SESSIONS_DIR="$T/sess"; mkdir -p "$KIRO_SESSIONS_DIR"
export KIRO_SESSIONS_ROOT="$T/empty-v3-root"; mkdir -p "$KIRO_SESSIONS_ROOT"   # never read the real ~/.kiro/sessions in tests

mk() {  # id cwd updated title prompt answer
  python3 - "$KIRO_SESSIONS_DIR" "$@" <<'PY'
import json,sys
d,i,cwd,upd,title,prompt,ans=sys.argv[1:8]
json.dump({"session_id":i,"cwd":cwd,"created_at":upd,"updated_at":upd,"title":title},open(f"{d}/{i}.json","w"))
rows=[{"version":"v1","kind":"Prompt","data":{"message_id":"1","content":[{"kind":"text","data":prompt}]}},
 {"version":"v1","kind":"AssistantMessage","data":{"message_id":"2","content":[{"kind":"text","data":"intermediate thinking"}]}},
 {"version":"v1","kind":"ToolResults","data":{"message_id":"3","content":[{"kind":"toolResult","data":"TOOLSECRET-should-never-appear"}],"results":{"x":{"tool":"t","result":"RESULTSECRET-never"}}}},
 {"version":"v1","kind":"AssistantMessage","data":{"message_id":"4","content":[{"kind":"text","data":ans}]}}]
open(f"{d}/{i}.jsonl","w").write("\n".join(json.dumps(r) for r in rows)+"\ngarbage line\n")
PY
}
mk s1 /Users/x/Projects/moments-sorting 2026-10-01T10:00:00Z "Sort fix" "Why is the sort wrong across pages?" "Root cause: getWCAReportees returns data for only the first 30. password=hunter2abc and Bearer abcdefghijklmnop1234"
mk s2 /Users/x/Projects/moments 2026-10-05T10:00:00Z "Newer moments" "second ask" "second answer https://x.my.salesforce.com/lightning/r/Case/500?sid=ABCDEFGHIJKLMNOP1234"
mk s3 /Users/x/Projects/comm-org 2026-10-03T10:00:00Z "BOD thing" "bod ask" "bod answer"
mk s4 /Users/x/Projects/moments 2026-08-01T10:00:00Z "Old one" "old ask" "old answer"
echo '{"not":"a session"}' > "$KIRO_SESSIONS_DIR/junk.json"; echo 'garbage' > "$KIRO_SESSIONS_DIR/bad.json"

echo "-- list"
out=$(python3 "$SD" --list); assert_contains "$out" "moments" "lists folders"; assert_contains "$out" "comm-org" "lists comm-org"
echo "-- digest"
python3 "$SD" --cwd-contains moments --out "$T/o.md" > "$T/stdout"; assert_rc 0 $? "digest runs"
assert_contains "$(cat "$T/stdout")" "3 of 3 sessions" "matches by folder-name substring"
d=$(cat "$T/o.md")
assert_contains "$d" "Why is the sort wrong across pages?" "first user ask included"
assert_contains "$d" "Root cause: getWCAReportees returns data for only the first 30." "final assistant answer included"
assert_not_contains "$d" "intermediate thinking" "earlier assistant turns are not included"
assert_not_contains "$d" "TOOLSECRET" "tool results are never read (content)"
assert_not_contains "$d" "RESULTSECRET" "tool results are never read (results map)"
assert_not_contains "$d" "BOD thing" "other projects excluded"
assert_not_contains "$d" "hunter2abc" "password masked"
assert_not_contains "$d" "abcdefghijklmnop1234" "bearer token masked"
assert_not_contains "$d" "sid=ABCDEF" "org session id in a URL masked"
assert_contains "$d" "[org-url-with-query]" "org URLs with query strings replaced"
first=$(grep -n '^## ' "$T/o.md" | head -1); assert_contains "$first" "2026-10-05" "newest session first"
python3 "$SD" --cwd-contains moments --since 2026-09-01 --out "$T/o2.md" >/dev/null; assert_not_contains "$(cat "$T/o2.md")" "Old one" "--since filters older sessions"
python3 "$SD" --cwd-contains moments --limit 1 --out "$T/o3.md" > "$T/s3"; assert_contains "$(cat "$T/s3")" "1 of 3 sessions" "--limit caps the output"
python3 "$SD" --cwd-contains comm-org --cwd-contains moments --out "$T/o4.md" > "$T/s4"; assert_contains "$(cat "$T/s4")" "4 of 4" "several --cwd-contains combine"
python3 "$SD" >/dev/null 2>&1; assert_rc 2 $? "no filter prints usage"
python3 "$SD" --cwd-contains nothing-matches --out "$T/o5.md" > "$T/s5"; assert_contains "$(cat "$T/s5")" "0 of 0" "no match is harmless"
echo "-- Kiro v3 layout (sessions/<workspace>/sess_<id>/{session.json,messages.jsonl})"
V3ROOT="$T/v3root"; mkdir -p "$V3ROOT/wsA/sess_new1"; export KIRO_SESSIONS_ROOT="$V3ROOT"
python3 - "$V3ROOT/wsA/sess_new1" <<'PY'
import json,sys
d=sys.argv[1]
json.dump({"schemaVersion":"1.0.0","id":"sess_new1","title":"v3 moments work","workspacePaths":["/Users/x/Projects/moments-v3"],"createdAt":"2026-11-05T10:00:00.000Z","lastModifiedAt":"2026-11-05T10:30:00.000Z"},open(d+"/session.json","w"))
recs=[("agent_note","ignored note"),("user","v3 first ask password=hunter3xyz"),("assistant","v3 interim"),("tool_result_like","TOOLSECRET-v3"),("user","a second ask"),("assistant","v3 final answer https://x.my.site.com/s/?sid=ABCDEFGHIJKLMNOP9999")]
open(d+"/messages.jsonl","w").write("\n".join(json.dumps({"id":str(i),"timestamp":"t","payload":{"type":t,"content":c}}) for i,(t,c) in enumerate(recs))+"\nnot json\n")
PY
python3 "$SD" --cwd-contains moments --out "$T/v3.md" > "$T/v3out"; d=$(cat "$T/v3.md")
assert_contains "$(cat "$T/v3out")" "4 of 4 sessions" "v3 sessions are found alongside the 3 v2 ones"
assert_contains "$d" "v3 moments work" "v3 title shown"
assert_contains "$d" "v3 first ask" "v3 first user ask included"
assert_contains "$d" "v3 final answer" "v3 final assistant text included"
assert_not_contains "$d" "v3 interim" "earlier assistant text not included"
assert_not_contains "$d" "TOOLSECRET-v3" "other record types never read"
assert_not_contains "$d" "ignored note" "agent notes never read"
assert_not_contains "$d" "hunter3xyz" "v3 password masked"
assert_not_contains "$d" "sid=ABCDEF" "v3 org session id masked"
first=$(grep -n '^## ' "$T/v3.md" | head -1); assert_contains "$first" "2026-11-05" "newest (v3) session first"
export KIRO_SESSIONS_ROOT="$T/empty-v3-root"

echo "-- default output location is outside every repo"
HOME="$T/home" python3 "$SD" --cwd-contains comm-org >/dev/null 2>&1; assert_file "$T/home/story-runs/_mining/commorg.md" "defaults to ~/story-runs/_mining/"
finish
