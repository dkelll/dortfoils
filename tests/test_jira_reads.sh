#!/usr/bin/env bash
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib.sh"
JIRA="$HERE/../.local/scripts/jira"

T=$(mktmp); MOCK_PID=""
cleanup() { [ -n "$MOCK_PID" ] && kill "$MOCK_PID" 2>/dev/null; rm -rf "$T" /tmp/PWNED /tmp/PWNED_SPRINT; }
trap cleanup EXIT

TOKEN="SEKRET-TOKEN-do-not-leak-123"
start_mock() {  # kind
  [ -n "$MOCK_PID" ] && kill "$MOCK_PID" 2>/dev/null
  python3 "$HERE/jira_fixtures.py" "$1" > "$T/routes.json"
  : > "$T/log"; rm -f "$T/port"
  python3 "$HERE/mock_jira.py" "$T/port" "$T/routes.json" "$T/log" & MOCK_PID=$!
  for _ in $(seq 1 50); do [ -s "$T/port" ] && break; sleep 0.1; done
  export JIRA_BASE_URL="http://127.0.0.1:$(cat "$T/port")"
}
export JIRA_EMAIL="dev@example.com" JIRA_API_TOKEN="$TOKEN" JIRA_BOARD_ID=42 JIRA_ACCOUNT_ID=acct JIRA_PROJECT_KEY=CEO
unset JIRA_CLOUD_ID
run() { OUT=$("$@" 2>"$T/err"); RC=$?; ERRTXT=$(cat "$T/err"); ALL="$OUT
$ERRTXT"; }

echo "-- view --rich: strikethrough and structure"
start_mock base
run "$JIRA" view CEO-1 --rich
assert_rc 0 $RC "rich view succeeds"
assert_contains "$ALL" "~~Old requirement removed~~" "fully struck paragraph shown as ~~text~~"
assert_contains "$ALL" "Keep this ~~but not this~~" "partial strike shown inline"
assert_contains "$ALL" "[STRUCK - rejected, ignore]" "struck block classified"
assert_contains "$ALL" "[PARTIAL" "partially struck block classified"
assert_contains "$ALL" "[ACTIVE]  AC1 stays active" "active AC clause classified"
assert_contains "$ALL" "active block(s) not listed" "description lists struck blocks plus an active count"
assert_contains "$ALL" "~~AC2 was rejected~~" "AC strike preserved"
assert_contains "$ALL" "## Overview" "heading preserved"
assert_contains "$ALL" "- Top item" "bullet preserved"
assert_contains "$ALL" "  - Nested child" "nested bullet indented"
assert_contains "$ALL" "- [x] Done thing" "checked task shown as [x]"
assert_contains "$ALL" "- [ ] Todo thing" "unchecked task shown as [ ]"
assert_contains "$ALL" "| Col A | Col B |" "table header preserved"
assert_contains "$ALL" "| a1 | b1 |" "table row preserved"
assert_contains "$ALL" "[Docs](https://example.com/x)" "link label and URL preserved"
assert_contains "$ALL" "Use field X ~~not field Y~~" "comment strike preserved"
assert_contains "$ALL" "Reviewer" "all comments shown (author)"
assert_contains "$ALL" "mock.png" "attachments listed"
assert_contains "$ALL" "blocks CEO-7" "linked items listed"
assert_contains "$ALL" "Parent: EP-9" "parent shown"
assert_contains "$ALL" "Retrieval: GET /rest/api/3/issue/CEO-1?expand=renderedFields" "retrieval method stated"
assert_contains "$ALL" "cross-check description: ADF strike nodes=2, rendered strike tags=1 -> agree" "ADF vs rendered cross-check agrees"
assert_not_contains "$ALL" "$TOKEN" "token never printed"

echo "-- view --rich: ADF/rendered disagreement is flagged"
run "$JIRA" view CEO-3 --rich
assert_contains "$ALL" "DISAGREE" "disagreement flagged when rendered HTML lacks strike"
echo "-- view --rich: clean issue"
run "$JIRA" view CEO-2 --rich
assert_not_contains "$ALL" "STRUCK" "no false strike on clean issue"
assert_contains "$ALL" "-> agree" "clean issue cross-check agrees"

echo "-- plain view still warns about struck text"
run "$JIRA" view CEO-1
assert_rc 0 $RC "plain view succeeds"
assert_contains "$ALL" "~~Old requirement removed~~" "plain view keeps strike markers (old CLI dropped them)"
assert_contains "$ALL" "NOTICE" "plain view warns that struck text is rejected"
run "$JIRA" view "CEO-1;rm -rf"
assert_rc 1 $RC "malformed key rejected before any request"
assert_eq "0" "$(grep -c rm "$T/log" || true)" "malformed key never reached the server"

echo "-- transitions"
run "$JIRA" status CEO-1
assert_contains "$OUT" "11: Ready For Dev" "lists transitions"
run "$JIRA" status CEO-1 "Ready For Dev"; assert_rc 0 $RC "available transition succeeds"
assert_contains "$(grep '"POST"' "$T/log" | grep transitions)" '{\"transition\": {\"id\": \"11\"}}' "POST carries the transition id"
run "$JIRA" status CEO-1 "ready for dev"; assert_rc 0 $RC "name match is case-insensitive"
run "$JIRA" status CEO-1 "Code Review"
assert_rc 71 $RC "unavailable transition exits 71 (SOFT_BLOCK)"
assert_contains "$ALL" "SOFT_BLOCK" "SOFT_BLOCK announced"
assert_contains "$ALL" "as if it were In Progress" "says to keep working"
assert_contains "$ALL" "Available transitions: Ready For Dev" "lists what IS available"
assert_not_contains "$ALL" "JIRA_HARD_STOP" "soft block is not a hard stop"
run "$JIRA" status CEO-1 "x'; import os; os.system('touch /tmp/PWNED')#"
assert_rc 71 $RC "hostile target text is just 'unavailable'"
assert_no_file /tmp/PWNED "hostile target text executed nothing (old CLI interpolated it into Python)"

echo "-- sprint output is data, not code"
run "$JIRA" sprint
assert_rc 0 $RC "sprint succeeds"
assert_contains "$OUT" 'Sprint: Sprint $(touch /tmp/PWNED_SPRINT) "q" '"'a'" "hostile sprint name printed literally"
assert_no_file /tmp/PWNED_SPRINT "hostile sprint name executed nothing (old CLI used eval)"
assert_contains "$OUT" "CEO-1 | Story | Open | Sample story" "issue line format unchanged"

echo "-- feature: linkage fallback and error handling"
start_mock feature
run "$JIRA" feature CEO-1
assert_rc 0 $RC "feature succeeds"
assert_contains "$OUT" "CEO-5 | Story | Open | Child" "falls through to the next linkage field after a 400"
start_mock feature-auth-fail
run "$JIRA" feature CEO-1
assert_rc 70 $RC "auth failure during child search is a HARD STOP (old CLI hid it behind '2>/dev/null')"
assert_contains "$ALL" "JIRA_HARD_STOP" "says so"
assert_not_contains "$ALL" "no child work items found" "does not pretend there are no children"

echo "-- hard stops"
for code in 401 403 404 500; do
  start_mock $code
  run "$JIRA" view CEO-1
  assert_rc 70 $RC "HTTP $code is JIRA_HARD_STOP (exit 70)"
  assert_contains "$ALL" "JIRA_HARD_STOP" "HTTP $code announces JIRA_HARD_STOP"
  assert_contains "$ALL" "Do not work around this" "HTTP $code forbids workarounds"
  assert_not_contains "$ALL" "$TOKEN" "HTTP $code output is scrubbed of the token (server echoed it)"
done
start_mock html
run "$JIRA" view CEO-1; assert_rc 70 $RC "HTML login page instead of JSON is a hard stop"
start_mock base; kill "$MOCK_PID"; MOCK_PID=""; sleep 0.3
run "$JIRA" view CEO-1; assert_rc 70 $RC "connection refused is a hard stop"
assert_contains "$ALL" "cannot reach Jira" "network failure named"
(unset JIRA_API_TOKEN; run "$JIRA" view CEO-1; [ "$RC" = 70 ] && echo yes > "$T/m" ; echo "$ALL" > "$T/m2")
assert_eq "yes" "$(cat "$T/m" 2>/dev/null)" "missing JIRA_API_TOKEN is a hard stop"
assert_contains "$(cat "$T/m2")" "JIRA_API_TOKEN" "names the missing variable"

echo "-- preflight"
start_mock base
run "$JIRA" preflight; assert_rc 0 $RC "preflight ok"
assert_contains "$OUT" "authenticated as Dev Person" "preflight names the user"
assert_contains "$OUT" "project CEO readable" "preflight checks the project"
start_mock 401
run "$JIRA" preflight; assert_rc 70 $RC "preflight with bad token is a hard stop"

echo "-- help and unknown"
run "$JIRA" help; assert_rc 0 $RC "help works with no env"
assert_contains "$OUT" "preflight" "help lists preflight"
run "$JIRA" nonsense; assert_rc 1 $RC "unknown command exits 1"

finish
