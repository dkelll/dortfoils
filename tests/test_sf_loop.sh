#!/usr/bin/env bash
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib.sh"
S="$HERE/../.local/scripts"
GATE="$HERE/../.kiro/hooks/org-write-gate.py"
LOOP="$S/sf-loop"
UNLOCK="$S/kiro-unlock"

T=$(mktmp); trap 'rm -rf "$T"' EXIT
export KIRO_LOCK_DIR="$T/locks" STORY_RUNS_DIR="$T/runs"
unset KIRO_PROJECTS

echo "== org-write-gate"
gate() { python3 - "$1" <<'PY' | python3 "$GATE" 2>"$T/err"
import json,sys
print(json.dumps({"hook_event_name":"preToolUse","tool_name":"shell","tool_tags":["shell","@builtin"],"tool_input":{"command":sys.argv[1]}}))
PY
RC=${PIPESTATUS[1]}; ERR=$(cat "$T/err"); }

echo "-- reads are always allowed, in every org"
for org in dev-sgv-comm qa-commdata uat-fc3swa prod-communities prod-employee unknown-org; do
  gate "sf data query --query \"SELECT Id FROM Account LIMIT 1\" --target-org $org"; assert_rc 0 $RC "query on $org"
done
for ok in "sf org list" "sf org display --target-org prod-employee" "sf project retrieve start --target-org prod-employee --source-dir x" \
          "sf apex get test --test-run-id 707 --target-org prod-employee" "sf project deploy report --job-id 0Af -o prod-employee" \
          "sf data query -q \"SELECT Id FROM Case\" -o prod-communities --use-tooling-api" "git status" "ls"; do
  gate "$ok"; assert_rc 0 $RC "allowed: $ok"
done

echo "-- dev: writes and test runs allowed"
for ok in "sf project deploy start --source-dir force-app --target-org dev-sgv-comm" "sf project deploy start -d x -o dev-moments --test-level RunSpecifiedTests --tests A" \
          "sf project deploy validate -o dev-sgv-emp -d x" "sf data create record --sobject Account --values \"Name=x\" --target-org dev-sgv-comm" \
          "sf data delete record -s Account -i 001 -o dev-moments" "sf apex run --file x.apex --target-org dev-sgv-comm" \
          "sf apex run test --tests FooTest --target-org dev-sgv-comm --result-format json" "sf data import tree -p plan.json -o dev-moments"; do
  gate "$ok"; assert_rc 0 $RC "dev allowed: $ok"
done

echo "-- prod: every write and test run blocked, no grant can change that"
for bad in "sf project deploy start -d x -o prod-communities" "sf data create record -s Account -v \"Name=x\" -o prod-employee" "sf data update record -s Account -i 001 -v \"Name=y\" -o prod-communities" \
           "sf data delete record -s Account -i 001 -o prod-employee" "sf apex run --file x.apex -o prod-communities" "sf apex run test -n FooTest -o prod-employee" \
           "sf data upsert bulk -s Account -f a.csv -i Id -o prod-communities" "sf org assign permset -n P -o prod-employee" "sf project deploy validate -o prod-employee -d x"; do
  gate "$bad"; assert_rc 2 $RC "prod blocked: $bad"
done
gate "sf data create record -s Account -v x -o prod-employee"; assert_contains "$ERR" "PRODUCTION" "says it is production"
python3 "$S/../../.kiro/hooks/guard-paths.py" --unlock-org prod-employee --minutes 60 >/dev/null 2>&1
gate "sf data create record -s Account -v x -o prod-employee"; assert_rc 2 $RC "a grant file for prod is ignored"
rm -rf "$KIRO_LOCK_DIR"

echo "-- qa/uat: deploys blocked outright; other writes need a grant"
for env in qa-commdata uat-commdata qa-empinsight uat-fc3swa; do
  gate "sf project deploy start -d x -o $env"; assert_rc 2 $RC "deploy to $env blocked"
  assert_contains "$ERR" "Gearset" "$env: says Gearset does deploys"
  gate "sf data create record -s Account -v \"Name=x\" -o $env"; assert_rc 2 $RC "record write to $env blocked without a grant"
  assert_contains "$ERR" "kiro-unlock --org $env" "$env: tells how to get approval"
done
gate "sf apex run test -n FooTest -o uat-fc3swa"; assert_rc 2 $RC "test run on uat needs a grant"
bash "$UNLOCK" --org qa-commdata --uses 2 --minutes 5 >/dev/null 2>&1; assert_rc 0 $? "kiro-unlock --org works"
gate "sf data create record -s Account -v \"Name=x\" -o qa-commdata"; assert_rc 0 $RC "write on the granted org allowed (use 1 of 2)"
assert_contains "$ERR" "grant used" "and says a grant was used"
gate "sf data update record -s Account -i 001 -v \"Name=y\" -o qa-commdata"; assert_rc 0 $RC "(use 2 of 2)"
gate "sf data create record -s Account -v \"Name=x\" -o qa-commdata"; assert_rc 2 $RC "grant is use-counted: third write blocked"
bash "$UNLOCK" --org qa-commdata >/dev/null 2>&1
gate "sf data create record -s Account -v x -o uat-commdata"; assert_rc 2 $RC "a grant for one org does not unlock another"
gate "sf project deploy start -d x -o qa-commdata"; assert_rc 2 $RC "a grant never unlocks deploys to qa"
python3 - <<PY
import json,os,time
os.makedirs("$KIRO_LOCK_DIR",exist_ok=True)
json.dump({"org":"uat-fc3swa","uses":5,"expires":time.time()-5},open("$KIRO_LOCK_DIR/org-uat-fc3swa.json","w"))
PY
gate "sf data create record -s Account -v x -o uat-fc3swa"; assert_rc 2 $RC "expired grant does not work"
bash "$UNLOCK" --org 'bad alias;rm' >/dev/null 2>&1; assert_rc 2 $? "kiro-unlock --org rejects a malformed alias"
rm -rf "$KIRO_LOCK_DIR"

echo "-- unknown orgs and missing --target-org"
gate "sf data create record -s Account -v x -o hack"; assert_rc 2 $RC "alias not in the registry blocked"
assert_contains "$ERR" "not in the project registry" "says why"
gate "sf data create record -s Account -v x -o someone@example.com.sandbox"; assert_rc 2 $RC "raw username blocked"
gate "sf project deploy start -d x"; assert_rc 2 $RC "deploy with no --target-org blocked"
assert_contains "$ERR" "--target-org" "says to pass it"
gate "sf apex run --file x.apex"; assert_rc 2 $RC "anonymous apex with no --target-org blocked"
gate "sf data create record -s Account -v x --target-org=dev-sgv-comm"; assert_rc 0 $RC "--target-org=alias form parsed"
gate "sf data create record -s Account -v x --target-org=prod-employee"; assert_rc 2 $RC "--target-org=prod form blocked"

echo "-- hidden forms"
gate "sf org list && sf data create record -s A -v x -o prod-employee"; assert_rc 2 $RC "write chained after a read"
gate "echo hi | sf apex run -o prod-communities"; assert_rc 2 $RC "after a pipe"
gate $'ls\nsf data delete record -s A -i 1 -o prod-employee'; assert_rc 2 $RC "after a real newline"
gate "bash -c 'sf data create record -s A -v x -o prod-employee'"; assert_rc 2 $RC "inside bash -c"
gate 'eval "sf project deploy start -d x -o prod-employee"'; assert_rc 2 $RC "inside eval"
gate "FOO=1 sf data create record -s A -v x -o prod-employee"; assert_rc 2 $RC "env-prefixed"
gate "/usr/local/bin/sf data create record -s A -v x -o prod-employee"; assert_rc 2 $RC "path-qualified sf"
gate "sf data create record -s A -v 'unbalanced -o prod-employee"; assert_rc 2 $RC "unparseable sf command"
gate "sfdx force:source:deploy -p x -u prod-employee"; assert_rc 2 $RC "legacy sfdx write blocked"
gate "sfdx force:data:record:create -s A -v x -u dev-sgv-comm"; assert_rc 2 $RC "legacy sfdx write blocked even for dev (use sf)"
gate "sfdx force:org:list"; assert_rc 0 $RC "legacy sfdx read allowed"
gate "sf-loop run CEO-1 --project bod --tests A --source-dir x"; assert_rc 0 $RC "sf-loop is allowed (it enforces dev-only itself)"
gate "echo sfx"; assert_rc 0 $RC "word merely containing sf is ignored"

echo "-- fail closed"
python3 "$GATE" <<< 'garbage' 2>/dev/null; assert_rc 2 $? "garbage event"
python3 "$GATE" <<< '{"tool_name":"write","tool_tags":["write"],"tool_input":{"path":"/tmp/x"}}'; assert_rc 0 $? "non-shell tool ignored"
KIRO_PROJECTS=/nonexistent gate "sf data create record -s A -v x -o dev-sgv-comm"; assert_rc 2 $RC "unreadable registry blocks writes"
KIRO_PROJECTS=/nonexistent gate "sf org list"; assert_rc 0 $RC "...but reads still pass"
printf '{"tool_name":"shell","tool_tags":["shell"],"tool_input":{"command":["sf","x"]}}' | python3 "$GATE" >/dev/null 2>&1; assert_rc 2 $? "a non-string command shape fails closed"

echo "== sf-loop"
FAKE="$T/fake"; mkdir -p "$FAKE"
cat > "$FAKE/sf" <<'EOF'
#!/usr/bin/env python3
import sys, json, os
a = sys.argv[1:]
open(os.environ["FAKE_LOG"], "a").write(json.dumps(a) + "\n")
mode = os.environ.get("FAKE_SF_MODE", "green")
if a[:2] == ["alias", "list"]:
    print(json.dumps({"status": 0, "result": [{"alias": x, "value": "u@x"} for x in os.environ.get("FAKE_ALIASES", "dev-sgv-comm,dev-moments,dev-sgv-emp").split(",")]})); sys.exit(0)
if a[:3] == ["project", "deploy", "start"]:
    if mode == "deploy-fail":
        print(json.dumps({"status": 1, "name": "DeployFailed", "result": {"success": False, "status": "Failed", "details": {"componentFailures": [
            {"fullName": "BOD_Foo", "lineNumber": 12, "problem": "Variable does not exist: x"}]}}})); sys.exit(1)
    print(json.dumps({"status": 0, "result": {"success": True, "status": "Succeeded", "numberComponentsDeployed": 3}})); sys.exit(0)
if a[:3] == ["apex", "run", "test"]:
    if mode == "tests-fail":
        print(json.dumps({"status": 100, "result": {"summary": {"outcome": "Failed", "testsRan": 2, "passing": 1, "failing": 1, "testRunCoverage": "62%", "orgWideCoverage": "80%"},
            "tests": [{"FullName": "FooTest.ok", "Outcome": "Pass"}, {"FullName": "FooTest.bad", "Outcome": "Fail", "Message": "System.AssertException: expected 1 got 2"}],
            "coverage": {"coverage": [{"name": "BOD_Foo", "percentage": "62%"}, {"name": "BOD_Bar", "percentage": "91%"}]}}})); sys.exit(100)
    if mode == "no-tests":
        print(json.dumps({"status": 0, "result": {"summary": {"outcome": "Passed", "testsRan": 0}, "tests": []}})); sys.exit(0)
    print(json.dumps({"status": 0, "result": {"summary": {"outcome": "Passed", "testsRan": 2, "passing": 2, "failing": 0, "testRunCoverage": "88%", "orgWideCoverage": "80%"},
        "tests": [{"FullName": "FooTest.a", "Outcome": "Pass"}, {"FullName": "FooTest.b", "Outcome": "Pass"}],
        "coverage": {"coverage": [{"name": "BOD_Foo", "percentage": "88%"}]}}})); sys.exit(0)
sys.exit(0)
EOF
cat > "$FAKE/pmd" <<'EOF'
#!/usr/bin/env python3
import sys, json, os
open(os.environ["FAKE_LOG"], "a").write(json.dumps(["PMD"] + sys.argv[1:]) + "\n")
if os.environ.get("FAKE_PMD_MODE") == "findings":
    print(json.dumps({"files": [{"filename": "/x/BOD_Foo.cls", "violations": [{"beginline": 7, "rule": "ApexCRUDViolation", "description": "Validate CRUD"}]}]})); sys.exit(4)
if os.environ.get("FAKE_PMD_MODE") == "crash":
    sys.stderr.write("boom\n"); sys.exit(1)
print(json.dumps({"files": []})); sys.exit(0)
EOF
chmod +x "$FAKE/sf" "$FAKE/pmd"
export SF_BIN="$FAKE/sf" PMD_BIN="$FAKE/pmd" FAKE_LOG="$T/calls.log"
echo "x" > "$T/ruleset.xml"; echo "class BOD_Foo {}" > "$T/BOD_Foo.cls"
L() { OUT=$(python3 "$LOOP" "$@" 2>&1); RC=$?; }
calls() { cat "$FAKE_LOG" 2>/dev/null; }

echo "-- green iteration"
: > "$FAKE_LOG"
L run CEO-1 --project bod --tests FooTest,BarTest --source-dir force-app/main/default/classes --pmd-ruleset "$T/ruleset.xml" --pmd-files "$T/BOD_Foo.cls"
assert_rc 0 $RC "green iteration exits 0"
assert_contains "$OUT" "GREEN" "reports GREEN"
assert_contains "$OUT" "iteration 1/5" "counts the iteration"
assert_contains "$OUT" "ran 2, passing 2, failing 0; run coverage 88%" "test numbers shown"
assert_contains "$OUT" "pmd:    ok" "pmd ok"
assert_file "$T/runs/CEO-1/loop-1/deploy.json" "deploy log kept"
assert_file "$T/runs/CEO-1/loop-1/tests.json" "tests log kept"
assert_file "$T/runs/CEO-1/loop-latest.json" "loop-latest.json written for the evidence gate"
assert_contains "$(cat "$T/runs/CEO-1/loop-latest.json")" '"green": true' "latest says green"
c=$(calls)
assert_contains "$c" '"--target-org", "dev-sgv-comm"' "deployed to the project's DEV alias"
assert_not_contains "$c" "qa-commdata" "never touched qa"
assert_not_contains "$c" "prod-" "never touched prod"
assert_contains "$c" '"--tests", "FooTest", "--tests", "BarTest"' "ran the named test classes"
assert_contains "$c" '"--source-dir", "force-app/main/default/classes"' "deployed the named source dir"
assert_contains "$c" '"--code-coverage"' "asked for coverage"
assert_not_contains "$c" "git" "no git commands from the loop"

echo "-- other projects use their own dev org"
: > "$FAKE_LOG"; L run CEO-2 --project moments --tests FooTest --source-dir x; assert_rc 0 $RC "moments iteration"
assert_contains "$(calls)" '"dev-moments"' "moments -> dev-moments"
: > "$FAKE_LOG"; L run CEO-3 --project sgv-emp --tests FooTest --source-dir x; assert_contains "$(calls)" '"dev-sgv-emp"' "sgv-emp -> dev-sgv-emp"

echo "-- failures are specific"
FAKE_SF_MODE=deploy-fail L run CEO-4 --project bod --tests FooTest --source-dir x
assert_rc 1 $RC "deploy failure -> exit 1"; assert_contains "$OUT" "BOD_Foo:12 - Variable does not exist: x" "shows the component failure with line"
assert_contains "$OUT" "tests:  skipped (deploy failed)" "does not run tests after a failed deploy"
FAKE_SF_MODE=tests-fail L run CEO-5 --project bod --tests FooTest --source-dir x
assert_rc 1 $RC "test failure -> exit 1"; assert_contains "$OUT" "FooTest.bad: System.AssertException: expected 1 got 2" "shows the failing test and message"
assert_contains "$OUT" "classes under 75% coverage: BOD_Foo 62%" "flags low-coverage classes"
FAKE_SF_MODE=no-tests L run CEO-6 --project bod --tests Missing --source-dir x
assert_rc 1 $RC "zero tests ran is NOT green"; assert_contains "$OUT" "no tests ran" "says so"
FAKE_PMD_MODE=findings L run CEO-7 --project bod --tests FooTest --source-dir x --pmd-ruleset "$T/ruleset.xml" --pmd-files "$T/BOD_Foo.cls"
assert_rc 1 $RC "PMD findings -> not green"; assert_contains "$OUT" "BOD_Foo.cls:7 ApexCRUDViolation" "lists the finding"
FAKE_PMD_MODE=crash L run CEO-8 --project bod --tests FooTest --source-dir x --pmd-ruleset "$T/ruleset.xml" --pmd-files "$T/BOD_Foo.cls"
assert_rc 1 $RC "PMD crash -> not green (never silently passes)"; assert_contains "$OUT" "PMD failed to run" "says so"

echo "-- PMD scope: changed Apex files only"
git init -q --bare -b master "$T/bare.git"; git clone -q "$T/bare.git" "$T/repo" 2>/dev/null
( cd "$T/repo" && git -c user.email=t@e -c user.name=t switch -q -c master 2>/dev/null; mkdir -p classes; echo old > classes/Old.cls; git add .; git -c user.email=t@e -c user.name=t commit -qm "Initial commit"; git push -q origin master )
R="$(cd "$T/repo" && pwd -P)"
python3 - "$HERE/../.kiro/projects.json" "$T" "$R" <<'PY'
import json,sys,shutil
reg=json.load(open(sys.argv[1])); t,r=sys.argv[2],sys.argv[3]
for p in reg["projects"].values(): p["repo"]=r
json.dump(reg,open(t+"/reg.json","w")); shutil.copy(sys.argv[1].replace("projects.json","commit-regex.txt"),t+"/commit-regex.txt")
PY
echo new > "$R/classes/New.cls"; echo "m" >> "$R/classes/Old.cls"; echo "n" > "$R/readme.txt"
: > "$FAKE_LOG"
KIRO_PROJECTS="$T/reg.json" L run CEO-9 --project bod --tests FooTest --source-dir x --pmd-ruleset "$T/ruleset.xml" --pmd-changed --repo "$R"
fp=$(python3 -c "import json;print(json.load(open('$T/runs/CEO-9/loop-latest.json')).get('fingerprint') or '')")
assert_eq "64" "${#fp}" "loop-latest.json records a fingerprint of the tested files when run in a project repo"
pm=$(grep '"PMD"' "$FAKE_LOG")
assert_contains "$pm" "classes/New.cls" "untracked new Apex file analyzed"
assert_contains "$pm" "classes/Old.cls" "modified tracked Apex file analyzed"
assert_not_contains "$pm" "readme.txt" "non-Apex file not analyzed"
cat "$R/.git/info/exclude" >/dev/null; ( cd "$R" && git checkout -q -- . && rm -f classes/New.cls readme.txt )
: > "$FAKE_LOG"; KIRO_PROJECTS="$T/reg.json" L run CEO-10 --project bod --tests FooTest --source-dir x --pmd-ruleset "$T/ruleset.xml" --pmd-changed --repo "$R"
assert_contains "$OUT" "skipped (no changed Apex files to analyze)" "nothing changed -> PMD skipped, not run on the whole repo"
assert_not_contains "$(calls)" '"PMD"' "and not invoked"

echo "-- --no-tests: only for a change with no Apex"
echo "<x/>" > "$R/layout.xml"; : > "$FAKE_LOG"
KIRO_PROJECTS="$T/reg.json" L run CEO-40 --project bod --no-tests --source-dir x --pmd-ruleset "$T/ruleset.xml" --pmd-changed --repo "$R"
assert_rc 0 $RC "no-Apex change with --no-tests is green"
assert_contains "$OUT" "tests:  skipped (no Apex in the change (--no-tests))" "says tests were skipped and why"
assert_not_contains "$(calls)" '"apex", "run", "test"' "no test run requested"
assert_contains "$(calls)" '"project", "deploy", "start"' "still deploys"
assert_contains "$(cat "$T/runs/CEO-40/loop-latest.json")" '"no_apex": true' "recorded for the evidence gate"
echo "m" >> "$R/classes/Old.cls"
KIRO_PROJECTS="$T/reg.json" L run CEO-41 --project bod --no-tests --source-dir x --repo "$R"
assert_rc 2 $RC "--no-tests refused when Apex changed"; assert_contains "$OUT" "classes/Old.cls" "names the Apex file"
echo "trigger T on Account (before insert) {}" > "$R/classes/T.trigger"; ( cd "$R" && git checkout -q -- classes/Old.cls )
KIRO_PROJECTS="$T/reg.json" L run CEO-41 --project bod --no-tests --source-dir x --repo "$R"
assert_rc 2 $RC "--no-tests refused for an untracked new trigger"
rm -f "$R/classes/T.trigger"
KIRO_PROJECTS="$T/reg.json" L run CEO-42 --project bod --no-tests --no-deploy --repo "$R"; assert_rc 2 $RC "--no-tests with --no-deploy refused (nothing would be verified)"
KIRO_PROJECTS="$T/reg.json" L run CEO-43 --project bod --no-tests --tests FooTest --source-dir x --repo "$R"; assert_rc 2 $RC "--no-tests with --tests refused"
mkdir -p "$T/notrepo"; L run CEO-44 --project bod --no-tests --source-dir x --repo "$T/notrepo"; assert_rc 2 $RC "--no-tests outside a project repo refused"
assert_eq "" "$(ls "$T/runs/CEO-41" "$T/runs/CEO-42" "$T/runs/CEO-43" "$T/runs/CEO-44" 2>/dev/null | grep loop- )" "refused runs use no iteration"
rm -f "$R/layout.xml"

echo "-- cap"
for i in 1 2 3 4 5; do L run CEO-11 --project bod --tests FooTest --source-dir x; done
assert_contains "$OUT" "iteration 5/5" "fifth iteration runs"
L run CEO-11 --project bod --tests FooTest --source-dir x
assert_rc 3 $RC "sixth iteration refused (exit 3)"; assert_contains "$OUT" "CAP REACHED" "says so"
assert_contains "$OUT" "ask the user" "tells the agent to ask"
before=$(wc -l < "$FAKE_LOG"); L run CEO-11 --project bod --tests FooTest --source-dir x; assert_eq "$before" "$(wc -l < "$FAKE_LOG")" "no sf call is made at the cap"
L status CEO-11; assert_contains "$OUT" "5 of 5 iterations used" "status shows usage"
L reset CEO-11; L run CEO-11 --project bod --tests FooTest --source-dir x; assert_rc 0 $RC "reset restores the budget"
SF_LOOP_CAP=1 L run CEO-12 --project bod --tests FooTest --source-dir x; SF_LOOP_CAP=1 L run CEO-12 --project bod --tests FooTest --source-dir x; assert_rc 3 $RC "SF_LOOP_CAP is honored"

echo "-- refusals"
L run CEO-13 --tests FooTest --source-dir x; assert_rc 2 $RC "no --project refused"
L run CEO-13 --project nope --tests FooTest --source-dir x; assert_rc 2 $RC "unknown project refused"
L run CEO-13 --project bod --source-dir x; assert_rc 2 $RC "no --tests refused"
L run CEO-13 --project bod --tests FooTest; assert_rc 2 $RC "no source and no --no-deploy refused"
L run CEO-13 --project bod --tests FooTest --no-deploy; assert_rc 0 $RC "--no-deploy runs tests only"
assert_contains "$OUT" "deploy: ok (--no-deploy)" "and says deploy was skipped"
L run "bad key" --project bod --tests FooTest --source-dir x; assert_rc 2 $RC "bad story key refused"
L run CEO-13 --project bod --tests FooTest --source-dir x --bogus; assert_rc 2 $RC "unknown flag refused"
FAKE_ALIASES="dev-moments" L run CEO-14 --project bod --tests FooTest --source-dir x
assert_rc 70 $RC "unauthenticated dev alias is an environment problem (exit 70)"; assert_contains "$OUT" "sf org login web --alias dev-sgv-comm" "says how to fix it"
# a registry that (wrongly) lists a prod alias as 'dev' must be refused
python3 - "$T" <<'PY'
import json,sys
reg=json.load(open(sys.argv[1]+"/reg.json")); reg["projects"]["bod"]["orgs"]["dev"]="prod-communities"
json.dump(reg,open(sys.argv[1]+"/badreg.json","w"))
PY
python3 - "$T" <<'PY'
import json,sys
reg=json.load(open(sys.argv[1]+"/badreg.json")); 
reg["projects"]["sgv-comm"]["orgs"]["prod"]="prod-communities"
json.dump(reg,open(sys.argv[1]+"/badreg.json","w"))
PY
SF_BIN="$FAKE/sf" KIRO_PROJECTS="$T/badreg.json" L run CEO-15 --project bod --tests FooTest --source-dir x
assert_rc 2 $RC "an alias the registry classifies as prod can never be used as the dev org"
assert_not_contains "$(calls | tail -1)" "prod-communities" "and no sf call mentions it"
SF_BIN=/nonexistent/sf L run CEO-16 --project bod --tests FooTest --source-dir x; assert_rc 70 $RC "missing sf binary is an environment problem"

finish
