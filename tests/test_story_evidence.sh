#!/usr/bin/env bash
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib.sh"
S="$HERE/../.local/scripts"
SE="$S/story-evidence"

T=$(mktmp); MOCK_PID=""
cleanup() { [ -n "$MOCK_PID" ] && kill "$MOCK_PID" 2>/dev/null; rm -rf "$T"; }
trap cleanup EXIT
export STORY_RUNS_DIR="$T/runs"
unset KIRO_PROJECTS

# fake jira CLI: logs its args, exit code configurable per subcommand
cat > "$T/jira" <<'EOF'
#!/bin/bash
echo "$*" >> "$FAKE_JIRA_LOG"
case "$1" in
  attach)  [ -n "${FAKE_ATTACH_RC:-}" ] && { echo "JIRA_HARD_STOP: attach failed" >&2; exit "$FAKE_ATTACH_RC"; }; echo "OK: attached $(basename "$3")" ;;
  comment) [ -n "${FAKE_COMMENT_RC:-}" ] && { echo "JIRA_HARD_STOP: comment failed" >&2; exit "$FAKE_COMMENT_RC"; }; echo "OK: Comment added to $2"; cp "$4" "$FAKE_JIRA_COMMENT_COPY" ;;
  status)  [ -n "${FAKE_STATUS_RC:-}" ] && { echo "SOFT_BLOCK: cannot move" >&2; exit "$FAKE_STATUS_RC"; }; echo "OK: $2 transitioned to '$3'" ;;
esac
EOF
chmod +x "$T/jira"
export JIRA_BIN="$T/jira" FAKE_JIRA_LOG="$T/jira.log" FAKE_JIRA_COMMENT_COPY="$T/comment.md"
SEC() { OUT=$(python3 "$SE" "$@" 2>"$T/err"); RC=$?; ERR=$(cat "$T/err"); ALL="$OUT
$ERR"; }

# build a fully valid story state under $STORY_RUNS_DIR/KEY
mk() {
  local k="$1" d="$T/runs/$1"; rm -rf "$d"; mkdir -p "$d/loop-2" "$d/shots"
  printf 'PNG-BYTES-%s' "$k" > "$d/shots/$k-AC1-case-list.png"
  printf 'PNG-BYTES-AC2-%s' "$k" > "$d/shots/$k-AC2-record.png"
  python3 - "$d" "$k" <<'PY'
import json,sys,hashlib,os
d,k=sys.argv[1:]
json.dump({"iteration":2,"cap":5,"alias":"dev-sgv-comm","project":"bod","green":True,
  "deploy":{"ok":True},"tests":{"ok":True,"ran":3,"passing":3,"failing":0,"run_coverage":"88%"},"pmd":{"ok":True,"violations":0}},open(d+"/loop-latest.json","w"))
json.dump({"result":{"tests":[{"FullName":"FooTest.a","Outcome":"Pass"},{"FullName":"FooTest.b","Outcome":"Pass"},{"FullName":"BarTest.x","Outcome":"Pass"}]}},open(d+"/loop-2/tests.json","w"))
def shot(name,ac,ok=True):
    p=d+"/shots/"+name; return {"file":p,"ac":ac,"slug":"s","sha256":hashlib.sha256(open(p,"rb").read()).hexdigest(),"assertions":[{"text":"x","ok":ok}]}
json.dump({"key":k,"shots":[shot(k+"-AC1-case-list.png",1),shot(k+"-AC2-record.png",2)]},open(d+"/shots/manifest.json","w"))
json.dump({"key":k,"struck_not_required":["Old rejected clause"],"acs":[
 {"n":1,"text":"List shows cases | with a pipe","verdict":"pass","ui":True,"tests":["FooTest.a"],"shots":[k+"-AC1-case-list.png"],"note":""},
 {"n":2,"text":"Clicking opens the record","verdict":"pass","ui":True,"tests":["BarTest"],"shots":[k+"-AC2-record.png"],"note":""}]},open(d+"/acs.json","w"))
PY
}
patch() { python3 - "$T/runs/$1/$2" "$3" <<'PY'
import json,sys
p,expr=sys.argv[1:]
d=json.load(open(p)); exec(expr); json.dump(d,open(p,"w"))
PY
}

echo "-- gate passes on complete evidence"
mk CEO-1
SEC check CEO-1; assert_rc 0 $RC "complete evidence passes"
assert_contains "$OUT" "GATE PASSED" "says so"
assert_contains "$(cat "$T/runs/CEO-1/gate.json")" '"passed": true' "gate.json written"
assert_contains "$(cat "$T/runs/CEO-1/gate.json")" '"code_tested": true' "code_tested recorded"
mk CEO-2; patch CEO-2 loop-latest.json 'd["fingerprint"]="abc123"'; SEC check CEO-2
assert_contains "$(cat "$T/runs/CEO-2/gate.json")" '"fingerprint": "abc123"' "gate.json carries the sf-loop fingerprint (kiro-commit compares it)"

echo "-- gate fails, one reason each"
fails() {  # name  prefix-of-key  expected-substring  python-edit-spec: "file|expr"
  local name="$1" key="$2" want="$3" file="${4%%|*}" expr="${4#*|}"
  mk "$key"; patch "$key" "$file" "$expr"; SEC check "$key"
  assert_rc 1 $RC "$name: blocked"; assert_contains "$OUT" "$want" "$name: reason names the problem"
  assert_contains "$(cat "$T/runs/$key/gate.json")" '"passed": false' "$name: gate.json says not passed"
}
fails "red sf-loop"            CEO-10 "is NOT green"                      'loop-latest.json|d["green"]=False'
assert_contains "$(cat "$T/runs/CEO-10/gate.json")" '"code_tested": false' "red loop: code_tested false"
fails "AC unverified (code is tested)" CEO-9 "AC2: verdict is 'unverified'" 'acs.json|d["acs"][1]["verdict"]="unverified"'
assert_contains "$(cat "$T/runs/CEO-9/gate.json")" '"code_tested": true' "unverified AC: gate fails but code_tested stays true, so the commit is allowed and In Code Review is not"
fails "zero tests ran"         CEO-11 "ran zero tests"                    'loop-latest.json|d["tests"]["ran"]=0'
fails "AC unverified"          CEO-12 "AC2: verdict is 'unverified'"      'acs.json|d["acs"][1].update(verdict="unverified", note="needs an email")'
fails "AC failed"              CEO-13 "AC1: verdict is 'fail'"            'acs.json|d["acs"][0]["verdict"]="fail"'
fails "pass without evidence"  CEO-14 "cites no test and no screenshot"   'acs.json|d["acs"][0].update(tests=[], shots=[])'
fails "UI AC without shot"     CEO-15 "UI criterion but cites no screenshot" 'acs.json|d["acs"][0].update(shots=[])'
fails "claimed test not in log" CEO-16 "test FooTest.nope is not a passing test" 'acs.json|d["acs"][0]["tests"]=["FooTest.nope"]'
fails "claimed class not in log" CEO-17 "test class GhostTest has no passing tests" 'acs.json|d["acs"][1]["tests"]=["GhostTest"]'
fails "shot not in manifest"   CEO-18 "not in the ui-shot manifest"      'acs.json|d["acs"][0]["shots"]=["CEO-18-hand-made.png"]'
fails "shot for the wrong AC"  CEO-19 "was captured for AC2, not AC1"     'acs.json|d["acs"][0]["shots"]=["CEO-19-AC2-record.png"]'
fails "failed text assertion"  CEO-20 "failed text assertion"            'shots/manifest.json|d["shots"][0]["assertions"][0]["ok"]=False'
fails "duplicate AC numbers"   CEO-21 "must be unique integers"           'acs.json|d["acs"][1]["n"]=1'
fails "no ACs listed"          CEO-22 "lists no acceptance criteria"      'acs.json|d["acs"]=[]'
mk CEO-23; echo "edited later" >> "$T/runs/CEO-23/shots/CEO-23-AC1-case-list.png"; SEC check CEO-23
assert_rc 1 $RC "edited screenshot: blocked"; assert_contains "$OUT" "changed after capture" "edited screenshot: checksum mismatch named"
mk CEO-24; rm "$T/runs/CEO-24/shots/CEO-24-AC1-case-list.png"; SEC check CEO-24
assert_rc 1 $RC "deleted screenshot: blocked"; assert_contains "$OUT" "missing on disk" "deleted screenshot named"
mk CEO-25; rm "$T/runs/CEO-25/acs.json"; SEC check CEO-25
assert_rc 1 $RC "missing acs.json: blocked"; assert_contains "$OUT" "story-evidence init CEO-25" "tells how to create it"
mk CEO-26; rm "$T/runs/CEO-26/loop-latest.json"; SEC check CEO-26
assert_rc 1 $RC "no sf-loop result: blocked"; assert_contains "$OUT" "run sf-loop" "says to run it"
mk CEO-27; patch CEO-27 loop-2/tests.json 'd["result"]["tests"].append({"FullName":"BarTest.broken","Outcome":"Fail"})'; SEC check CEO-27
assert_rc 1 $RC "a class cited by name that has a failing method: blocked"; assert_contains "$OUT" "has no passing tests in the sf-loop log, or has failures" "reason given"
mk CEO-28; patch CEO-28 acs.json 'd["acs"][0].update(verdict="fail"); d["acs"][1].update(verdict="unverified")'; SEC check CEO-28
assert_contains "$OUT" "AC1" "all problems are listed, not just the first (AC1)"; assert_contains "$OUT" "AC2" "(AC2)"
assert_contains "$OUT" "Do not mark a criterion as pass" "closing instruction present"

echo "-- post"
mk CEO-30; : > "$FAKE_JIRA_LOG"
SEC post CEO-30; assert_rc 0 $RC "post succeeds when the gate passes"
log=$(cat "$FAKE_JIRA_LOG")
assert_eq "2" "$(grep -c '^attach' "$FAKE_JIRA_LOG")" "both screenshots attached"
assert_contains "$log" "attach CEO-30 $T/runs/CEO-30/shots/CEO-30-AC1-case-list.png" "AC1 screenshot attached from the story dir"
assert_contains "$log" "comment CEO-30 --file $T/runs/CEO-30/evidence-comment.md --embed" "comment posted from file with --embed"
assert_eq "attach attach comment" "$(cut -d' ' -f1 "$FAKE_JIRA_LOG" | tr '\n' ' ' | sed 's/ $//')" "attachments are uploaded before the comment that references them"
c=$(cat "$T/comment.md")
assert_contains "$c" "## Verification for CEO-30" "comment heading"
assert_contains "$c" "dev-sgv-comm" "comment names the dev org"
assert_contains "$c" "3 tests ran, 0 failing, run coverage 88%" "comment carries the test numbers"
assert_contains "$c" "| AC | Criterion | Evidence | Verdict |" "evidence table header"
assert_contains "$c" "| 1 | List shows cases \\| with a pipe |" "pipe in criterion text is escaped"
assert_contains "$c" "Tests: FooTest.a; Screenshots: CEO-30-AC1-case-list.png" "evidence column lists tests and screenshots"
assert_contains "$c" "~~Old rejected clause~~" "struck criteria listed as struck, not tested"
assert_contains "$c" "![CEO-30-AC2-record.png](CEO-30-AC2-record.png)" "image references for embedding"
assert_contains "$(cat "$T/runs/CEO-30/posted.json")" '"comment": true' "posted.json records it"
: > "$FAKE_JIRA_LOG"; SEC post CEO-30; assert_rc 0 $RC "second post is a no-op"
assert_contains "$OUT" "already posted" "says so"; assert_eq "0" "$(wc -l < "$FAKE_JIRA_LOG" | tr -d ' ')" "and makes no Jira calls"
SEC post CEO-30 --force; assert_eq "1" "$(grep -c '^comment' "$FAKE_JIRA_LOG")" "--force posts the comment again"
assert_eq "0" "$(grep -c '^attach' "$FAKE_JIRA_LOG")" "...without re-attaching files already attached"

echo "-- post: refuses when the gate fails, and survives failures"
mk CEO-31; patch CEO-31 acs.json 'd["acs"][0]["verdict"]="unverified"'; : > "$FAKE_JIRA_LOG"
SEC post CEO-31; assert_rc 1 $RC "gate failure blocks posting"; assert_eq "0" "$(wc -l < "$FAKE_JIRA_LOG" | tr -d ' ')" "no Jira call at all"
mk CEO-32; : > "$FAKE_JIRA_LOG"; FAKE_ATTACH_RC=70 SEC post CEO-32
assert_rc 70 $RC "a hard stop from Jira passes through (exit 70)"; assert_eq "0" "$(grep -c '^comment' "$FAKE_JIRA_LOG")" "no comment after a failed attach"
assert_contains "$ALL" "JIRA_HARD_STOP" "error shown"
mk CEO-33; : > "$FAKE_JIRA_LOG"; FAKE_COMMENT_RC=70 SEC post CEO-33
assert_rc 70 $RC "failed comment passes the hard stop through"
assert_contains "$(cat "$T/runs/CEO-33/posted.json")" '"comment": false' "and is not recorded as posted"
: > "$FAKE_JIRA_LOG"; SEC post CEO-33; assert_rc 0 $RC "re-running completes the post"
assert_eq "0" "$(grep -c '^attach' "$FAKE_JIRA_LOG")" "attachments that already went up are not repeated"

echo "-- transition"
git init -q --bare -b master "$T/bare.git"; git clone -q "$T/bare.git" "$T/repo" 2>/dev/null
( cd "$T/repo" && export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e
  git switch -q -c master 2>/dev/null; echo a > a; git add a; git commit -qm "Initial commit"; git push -q origin master
  git switch -q -c feature/CEO-30; echo b > b; git add b; git commit -qm "fix: CEO-30 x" )
R="$(cd "$T/repo" && pwd -P)"
python3 - "$HERE/../.kiro/projects.json" "$T" "$R" <<'PY'
import json,sys,shutil
reg=json.load(open(sys.argv[1])); t,r=sys.argv[2],sys.argv[3]
for p in reg["projects"].values(): p["repo"]=r
json.dump(reg,open(t+"/reg.json","w")); shutil.copy(sys.argv[1].replace("projects.json","commit-regex.txt"),t+"/commit-regex.txt")
PY
export KIRO_PROJECTS="$T/reg.json"
: > "$FAKE_JIRA_LOG"
SEC transition CEO-30 --repo "$R"; assert_rc 1 $RC "unpushed branch refused"; assert_contains "$ERR" "is not pushed" "says why"
assert_eq "0" "$(wc -l < "$FAKE_JIRA_LOG" | tr -d ' ')" "no Jira call"
git -C "$R" push -q origin feature/CEO-30
SEC transition CEO-30 --repo "$R"; assert_rc 0 $RC "pushed + gate passed + posted -> transitions"
assert_contains "$(cat "$FAKE_JIRA_LOG")" 'status CEO-30 In Code Review' "calls jira status ... In Code Review"
FAKE_STATUS_RC=71 SEC transition CEO-30 --repo "$R"; assert_rc 71 $RC "SOFT_BLOCK (71) passes through so the agent can report it"
echo x >> "$R/b"; ( cd "$R" && GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e git commit -qam "fix: CEO-30 more" )
SEC transition CEO-30 --repo "$R"; assert_rc 1 $RC "a new unpushed commit after the check is refused again"
git -C "$R" push -q origin feature/CEO-30
mk CEO-34; ( cd "$R" && git branch -q feature/CEO-34 && git push -q origin feature/CEO-34 ); : > "$FAKE_JIRA_LOG"
SEC transition CEO-34 --repo "$R"; assert_rc 1 $RC "no gate file refused"; assert_contains "$ERR" "gate has not passed" "says so"
SEC check CEO-34 >/dev/null; SEC transition CEO-34 --repo "$R"; assert_rc 1 $RC "gate passed but not posted refused"; assert_contains "$ERR" "not been posted" "says so"
SEC post CEO-34 >/dev/null; : > "$FAKE_JIRA_LOG"; SEC transition CEO-34 --repo "$R"; assert_rc 0 $RC "after post it goes through"
mk CEO-35; patch CEO-35 acs.json 'd["acs"][0]["verdict"]="fail"'; SEC check CEO-35 >/dev/null
SEC transition CEO-35 --repo "$R"; assert_rc 1 $RC "failed gate refused"

echo "-- check: the files must still match what the latest sf-loop tested"
fp() { python3 -c "import sys; sys.path.insert(0, sys.argv[1]); import kiro_git as K; print(K.tree_fingerprint(sys.argv[2], 'origin/master'))" "$S" "$R"; }
mk CEO-37; patch CEO-37 loop-latest.json "d['fingerprint']='$(fp)'"
SEC check CEO-37 --repo "$R"; assert_rc 0 $RC "files unchanged since the green sf-loop: passes"
echo c > "$R/c"
SEC check CEO-37 --repo "$R"; assert_rc 1 $RC "a file added after the green sf-loop: blocked"
assert_contains "$OUT" "the files changed (or the base moved) since sf-loop iteration 2" "reason names the stale run"
assert_contains "$(cat "$T/runs/CEO-37/gate.json")" '"passed": false' "gate.json says not passed"
SEC post CEO-37 --repo "$R"; assert_rc 1 $RC "post refuses on stale files too"
rm "$R/c"; echo edited >> "$R/b"
SEC check CEO-37 --repo "$R"; assert_rc 1 $RC "an edited file after the green sf-loop: blocked"
git -C "$R" checkout -q -- b
SEC check CEO-37 --repo "$R"; assert_rc 0 $RC "back to the tested files: passes again"
( cd "$R" && python3 "$SE" check CEO-37 >/dev/null ); assert_rc 0 $? "--repo defaults to the current directory"
SEC check CEO-37 --repo "$T"; assert_rc 1 $RC "fingerprint recorded but not run from a project repo: blocked"
assert_contains "$OUT" "cannot confirm the files match" "says it cannot confirm, and how to fix it"
unset KIRO_PROJECTS

echo "-- init (reads the real Acceptance Criteria through the jira CLI)"
python3 "$HERE/jira_fixtures.py" writes > "$T/routes.json"; : > "$T/log"; rm -f "$T/port"
python3 "$HERE/mock_jira.py" "$T/port" "$T/routes.json" "$T/log" & MOCK_PID=$!
for _ in $(seq 1 50); do [ -s "$T/port" ] && break; sleep 0.1; done
export JIRA_BASE_URL="http://127.0.0.1:$(cat "$T/port")" JIRA_EMAIL=d@e.com JIRA_API_TOKEN=tok
JIRA_BIN="$S/jira" SEC init CEO-1
assert_rc 0 $RC "init succeeds"; assert_contains "$OUT" "1 active criteria, 1 struck-through" "counts active vs struck"
assert_contains "$OUT" "AC1: AC1 stays active" "lists the active clause"
j=$(cat "$T/runs/CEO-1/acs.json")
assert_contains "$j" '"verdict": "unverified"' "every criterion starts unverified (never pre-passed)"
assert_contains "$j" 'AC2 was rejected' "struck clause recorded as not required"
assert_eq "1" "$(python3 -c "import json;print(len(json.load(open('$T/runs/CEO-1/acs.json'))['acs']))")" "struck clause is NOT an AC to test"
python3 - "$T/runs/CEO-1/acs.json" <<'PY'
import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["acs"][0].update(verdict="pass",ui=True,tests=["FooTest.a"]); json.dump(d,open(p,"w"))
PY
JIRA_BIN="$S/jira" SEC init CEO-1
assert_contains "$(cat "$T/runs/CEO-1/acs.json")" '"verdict": "pass"' "re-running init keeps verdicts the agent already filled in"
kill "$MOCK_PID"; MOCK_PID=""; sleep 0.3
JIRA_BIN="$S/jira" SEC init CEO-1; assert_rc 70 $RC "Jira unreachable during init: hard stop passes through"

echo "-- init: a Defect with criteria in the description"
python3 "$HERE/mock_jira.py" "$T/port" "$T/routes.json" "$T/log" & MOCK_PID=$!
rm -f "$T/port"; for _ in $(seq 1 50); do [ -s "$T/port" ] && break; sleep 0.1; done
export JIRA_BASE_URL="http://127.0.0.1:$(cat "$T/port")"
JIRA_BIN="$S/jira" SEC init CEO-4
assert_rc 0 $RC "init falls back to the description's Acceptance Criteria section"
assert_contains "$OUT" "2 active criteria, 1 struck-through" "AC1 and AC3 active, struck AC2 not required"
python3 - "$T/runs/CEO-4/acs.json" > "$T/acs4.txt" <<'PY'
import json,sys; d=json.load(open(sys.argv[1]))
print(d["source"]); [print(a["text"].replace("\n", " | ")) for a in d["acs"]]; print("IGNORED", d.get("ignored_description_text"))
PY
a4=$(cat "$T/acs4.txt")
assert_contains "$a4" "jira-description" "acs.json records the description as the source"
assert_contains "$a4" "AC1 – Field is read-only | Given a user opens the form | Then the field is read-only" "AC1 keeps its Given/Then lines as one criterion"
assert_contains "$a4" "AC3: Remove the field | Given a user creates a record | Then the field is not shown" "AC3 joins its bullet list"
assert_contains "$a4" "Writing approach: kept it short." "non-criterion text is set aside, not made an AC"
assert_contains "$a4" "Given an old clause" "lines under a struck title are set aside, not attached to another AC"
assert_contains "$OUT" "set aside" "init tells the agent what it set aside"
JIRA_BIN="$S/jira" SEC init CEO-5; assert_rc 1 $RC "no AC field and no AC heading: init stops"
assert_contains "$ALL" "Ask the user how it should be verified" "and says to ask"
kill "$MOCK_PID"; MOCK_PID=""

echo "-- a change with no Apex (sf-loop --no-tests) passes without a test run"
mk CEO-36; patch CEO-36 loop-latest.json 'd["tests"]={"ok":True,"ran":0,"skipped":"no Apex in the change (--no-tests)","no_apex":True}'
patch CEO-36 acs.json '[a.update(tests=[]) for a in d["acs"]]'; rm "$T/runs/CEO-36/loop-2/tests.json"
SEC check CEO-36; assert_rc 0 $RC "no-Apex change with screenshot evidence passes"
assert_contains "$(cat "$T/runs/CEO-36/gate.json")" '"code_tested": true' "code_tested is true, so kiro-commit can proceed"
patch CEO-36 acs.json 'd["acs"][0]["tests"]=["FooTest.a"]'; SEC check CEO-36
assert_rc 1 $RC "citing a test when no tests ran is blocked"
patch CEO-36 acs.json 'd["acs"][0]["tests"]=[]'; : > "$FAKE_JIRA_LOG"; SEC post CEO-36
assert_contains "$(cat "$T/comment.md")" "no Apex in the change" "evidence comment says why no tests ran"

echo "-- usage"
SEC; assert_rc 0 $RC "no args prints help"
SEC bogus CEO-1; assert_rc 2 $RC "unknown subcommand"
SEC check "bad key"; assert_rc 2 $RC "bad key refused"

finish
