#!/usr/bin/env bash
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib.sh"
KP="$HERE/../.local/scripts/kiro-project"
REG="$HERE/../.kiro/projects.json"

T=$(mktmp); trap 'rm -rf "$T"' EXIT
export KIRO_PROJECTS="$REG"

echo "-- registry data (real file)"
for p in bod sgv-comm sgv-emp moments; do
  python3 "$KP" show "$p" >/dev/null 2>&1; assert_rc 0 $? "project $p present"
done
assert_eq "dev-sgv-comm"    "$(python3 "$KP" org bod dev)"        "bod dev alias"
assert_eq "qa-commdata"     "$(python3 "$KP" org bod qa)"         "bod qa alias"
assert_eq "uat-commdata"    "$(python3 "$KP" org sgv-comm uat)"   "sgv-comm uat alias"
assert_eq "prod-communities" "$(python3 "$KP" org sgv-comm prod)" "sgv-comm prod alias"
assert_eq "dev-sgv-emp"     "$(python3 "$KP" org sgv-emp dev)"    "sgv-emp dev alias"
assert_eq "qa-empinsight"   "$(python3 "$KP" org sgv-emp qa)"     "sgv-emp qa alias"
assert_eq "uat-fc3swa"      "$(python3 "$KP" org sgv-emp uat)"    "sgv-emp uat alias"
assert_eq "prod-employee"   "$(python3 "$KP" org sgv-emp prod)"   "sgv-emp prod alias"
assert_eq "dev-moments"     "$(python3 "$KP" org moments dev)"    "moments dev alias"
assert_eq "qa-empinsight"   "$(python3 "$KP" org moments qa)"     "moments qa alias"
assert_eq "prod-employee"   "$(python3 "$KP" org moments prod)"   "moments prod alias"

echo "-- classify"
assert_contains "$(python3 "$KP" classify dev-moments)" "dev (moments)" "dev-moments is dev"
assert_contains "$(python3 "$KP" classify prod-communities)" "prod" "prod-communities is prod"
assert_contains "$(python3 "$KP" classify uat-fc3swa)" "uat" "uat-fc3swa is uat"
assert_contains "$(python3 "$KP" classify qa-empinsight)" "sgv-emp, moments" "shared alias lists both projects"
python3 "$KP" classify some-random-alias >/dev/null 2>&1; assert_rc 1 $? "unknown alias exits 1"

echo "-- data policy"
assert_contains "$(python3 "$KP" policy prod)" '"record_writes": false' "prod is read-only"
assert_contains "$(python3 "$KP" policy qa)" '"record_writes": "ask"' "qa writes need approval"
assert_contains "$(python3 "$KP" policy dev)" '"deploy": true' "dev allows deploy"

echo "-- commit regex"
RX="$(python3 "$KP" regex)"
assert_eq "1" "$(printf '%s\n' "$RX" | wc -l | tr -d ' ')" "regex is one line"
python3 - "$RX" <<'PY'
import re,sys
rx=re.compile(sys.argv[1])
good=["fix: CEO-2163 Remove lowercase new_request__c duplicate from git index","minor(release): 2026.3.0 Release","feat(bod allocations)!: CEO-12 big","Merge branch 'a' into b","Initial commit"]
bad=["fix CEO-2163 no colon","feat: no key","Fix: CEO-1 caps","wip","feat: ceo-1 lower"]
ok=all(rx.match(m) for m in good) and not any(rx.match(m) for m in bad)
sys.exit(0 if ok else 1)
PY
assert_rc 0 $? "regex accepts known-good and rejects known-bad"

echo "-- resolver (temp registry with temp repos)"
mkdir -p "$T/comm" "$T/emp" "$T/elsewhere"
python3 - "$REG" "$T" <<'PY'
import json,sys
reg=json.load(open(sys.argv[1])); t=sys.argv[2]
for p in reg["projects"].values():
    p["repo"]= t + ("/comm" if p["family"]=="comm" else "/emp")
json.dump(reg,open(t+"/reg.json","w"))
PY
cp "$HERE/../.kiro/commit-regex.txt" "$T/commit-regex.txt"
export KIRO_PROJECTS="$T/reg.json"

out=$(python3 "$KP" resolve --cwd "$T/comm" --text "Update the BOD allocation refresh batch"); rc=$?
assert_rc 0 $rc "BOD text in comm repo resolves"; assert_contains "$out" "project: bod" "-> bod"
out=$(python3 "$KP" resolve --cwd "$T/comm/sub" --text "Nonprofit partner invite email for charitable applications"); rc=$?
assert_rc 0 $rc "SGV comm text resolves"; assert_contains "$out" "project: sgv-comm" "-> sgv-comm"
out=$(python3 "$KP" resolve --cwd "$T/emp" --text "Moments all events filter"); rc=$?
assert_rc 0 $rc "Moments text in emp repo resolves"; assert_contains "$out" "project: moments" "-> moments"
out=$(python3 "$KP" resolve --cwd "$T/emp" --text "SWA Gives employee giving payroll deduction"); rc=$?
assert_rc 0 $rc "SGV employee text resolves"; assert_contains "$out" "project: sgv-emp" "-> sgv-emp"
out=$(python3 "$KP" resolve --cwd "$T/comm"); rc=$?
assert_rc 3 $rc "comm repo with no text asks"; assert_contains "$out" "candidates: bod, sgv-comm" "ASK lists both comm candidates"
out=$(python3 "$KP" resolve --cwd "$T/emp" --text "fix a typo on the page"); rc=$?
assert_rc 3 $rc "no signal asks"; assert_contains "$out" "matches no project signal" "ASK says why"
out=$(python3 "$KP" resolve --cwd "$T/comm" --text "BOD allocation versus SGV nonprofit"); rc=$?
assert_rc 3 $rc "tie asks"; assert_contains "$out" "equally" "tie reason given"
out=$(python3 "$KP" resolve --cwd "$T/elsewhere" --text "SWA Gives volunteer hours"); rc=$?
assert_rc 3 $rc "outside a repo, a one-signal lead over a competing project is not enough (southwest gives is in both SGV projects)"
assert_contains "$out" "margin is too small" "says why"; assert_contains "$out" "signals found:" "shows the evidence for each candidate"
out=$(python3 "$KP" resolve --cwd "$T/elsewhere" --text "Automate approvals for the Southwest Gives volunteer program"); rc=$?
assert_rc 3 $rc "an approvals story that mentions the volunteer program asks (business actions are comm, employee actions are emp)"
out=$(python3 "$KP" resolve --cwd "$T/emp" --text "Moments"); rc=$?
assert_rc 0 $rc "a single clear signal with nothing for the other candidate resolves"; assert_contains "$out" "project: moments" "-> moments"
out=$(python3 "$KP" resolve --cwd "$T/elsewhere" --text "BOD allocation"); rc=$?
assert_rc 0 $rc "outside any repo, text still resolves"; assert_contains "$out" "project: bod" "-> bod from text alone"
out=$(python3 "$KP" resolve --cwd "$T/elsewhere"); rc=$?
assert_rc 3 $rc "outside any repo with no text asks"; assert_contains "$out" "sgv-emp" "all projects offered"
out=$(python3 "$KP" resolve --cwd "$T/comm" --project moments); rc=$?
assert_rc 0 $rc "explicit --project wins"; assert_contains "$out" "project: moments" "-> moments"
python3 "$KP" resolve --project nope >/dev/null 2>&1; assert_rc 2 $? "unknown --project errors"
out=$(python3 "$KP" resolve --cwd "$T/comm" --text "BOD_Case selector"); assert_contains "$out" "project: bod" "BOD_ class prefix counts as a signal"
out=$(python3 "$KP" resolve --cwd "$T/comm" --text "the abode of nonprofit"); assert_not_contains "$out" "project: bod" "'abode' does not match 'bod'"

echo "-- userPromptSubmit hook (prints once per session)"
export KIRO_STATE_DIR="$T/state"; unset KIRO_SESSION_ID
ev() { printf '{"hook_event_name":"userPromptSubmit","session_id":"%s","cwd":"%s","prompt":"p"}' "$1" "$2"; }
out=$(ev s1 "$T/comm" | python3 "$KP" hook); rc=$?
assert_rc 0 $rc "hook exits 0"; assert_contains "$out" "shared by: bod, sgv-comm" "first prompt: names the candidates"
assert_contains "$out" "Never guess" "first prompt: tells the model not to guess"
out=$(ev s1 "$T/comm" | python3 "$KP" hook); assert_eq "" "$out" "second prompt in the same session: silent (no context bloat)"
out=$(ev s2 "$T/emp" | python3 "$KP" hook); assert_contains "$out" "shared by: sgv-emp, moments" "a new session prints again"
out=$(printf '{"hook_event_name":"agentSpawn","session_id":"s3","cwd":"%s"}' "$T/comm" | python3 "$KP" hook); assert_eq "" "$out" "agentSpawn stays silent"
out=$(ev s4 "$T/elsewhere" | python3 "$KP" hook); assert_contains "$out" "not inside a registered repo" "handles an unregistered cwd"
out=$(ev s5 "$T/comm" | KIRO_STATE_DIR=/dev/null/nope python3 "$KP" hook); assert_contains "$out" "bod, sgv-comm" "if the state dir is unusable it prints (never drops the context)"
out=$(printf 'garbage' | KIRO_PROJECTS=/nonexistent python3 "$KP" hook); rc=$?
assert_rc 0 $rc "hook never fails, even with a broken registry"; assert_contains "$out" "Ask the user" "hook degrades to asking"

finish
