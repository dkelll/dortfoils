#!/usr/bin/env bash
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib.sh"
S="$HERE/../.local/scripts"
MT="$S/morning-triage"
T=$(mktmp); trap 'rm -rf "$T"' EXIT
unset KIRO_PROJECTS

# fake jira: sprint/upcoming/view from fixture files; logs every call
cat > "$T/jira" <<'EOF'
#!/bin/bash
echo "$*" >> "$FAKE_LOG"
case "$1" in
  sprint)   [ -n "${FAKE_HARD:-}" ] && { echo "JIRA_HARD_STOP: authentication failed (HTTP 401)" >&2; exit 70; }; cat "$FAKE_DIR/sprint.txt" ;;
  upcoming) cat "$FAKE_DIR/upcoming.txt" ;;
  view)     cat "$FAKE_DIR/$2.txt" 2>/dev/null || { echo "JIRA_HARD_STOP: not found" >&2; exit 70; } ;;
  *)        echo "UNEXPECTED jira $*" >> "$FAKE_LOG"; exit 9 ;;
esac
EOF
chmod +x "$T/jira"; export JIRA_BIN="$T/jira" FAKE_LOG="$T/log" FAKE_DIR="$T"
story() { printf 'Key: %s\nType: Story\nStatus: x\nSummary: %s\n\nDescription:\n%s\n' "$1" "$2" "$3" > "$T/$1.txt"; }
MTR() { OUT=$(python3 "$MT" "$@" 2>"$T/err"); RC=$?; ERR=$(cat "$T/err"); : ; }

cat > "$T/sprint.txt" <<'EOF'
Sprint: PI2026.5 Sprint 2
Goal: ship it
---
CEO-101 | Story | Ready for dev | BOD | Carryover for retired directors
CEO-102 | Story | Ready for dev | Moments | Filter all events by location
CEO-103 | Story | Ready for dev | SWAGives | Automate T4T Approvals
CEO-104 | Defect | Desk Check | BoD | Email links expire too late
CEO-105 | Story | Open | BOD | Allocation refresh for new directors
CEO-106 | Story | Ready for dev | BOD | Another BOD allocation fix
CEO-107 | Spike | Waiting on vendor | Moments | Investigate dashboard
EOF
story CEO-101 "BOD carryover" "Update the BOD allocation carryover for retired board member directors."
story CEO-102 "Moments filter" "In Moments, the all events dashboard needs a location filter. EIA airport code."
story CEO-103 "T4T approvals" "SWAGives. Automate approvals. Southwest Gives volunteer program."
story CEO-105 "BOD allocation" "BOD allocation refresh batch for board member directors."
story CEO-106 "BOD fix" "BOD allocation issuance for director guest pass."
story CEO-107 "Moments dashboard" "Investigate the Moments dashboard EIA event stream."
: > "$FAKE_LOG"

echo "-- the plan"
MTR; assert_rc 0 $RC "triage succeeds"
assert_contains "$OUT" "TODAY: PI2026.5 Sprint 2 (Jira's order; not re-ranked)" "names the sprint and says it does not re-rank"
order=$(printf '%s\n' "$OUT" | grep -oE '^[0-9]+\. CEO-[0-9]+' | tr '\n' ' ')
assert_eq "1. CEO-101 2. CEO-102 3. CEO-103 4. CEO-104 5. CEO-105 6. CEO-106 7. CEO-107 " "$order" "stories are listed in exactly Jira's order"
assert_contains "$OUT" "CEO-101 | Story | Ready for dev | BOD | Carryover for retired directors" "story line carried through unchanged"
assert_contains "$OUT" "-> bod  |  dev org dev-sgv-comm  |  ready" "BOD story resolves to bod and its dev org"
assert_contains "$OUT" "-> moments  |  dev org dev-moments" "Moments story resolves"
assert_contains "$OUT" "CEO-103" "ambiguous story is listed"
assert_contains "$(printf '%s\n' "$OUT" | sed -n '/CEO-103/,/CEO-104/p')" "project: ASK" "T4T approvals story asks instead of guessing"
assert_contains "$OUT" "CEO-103: which project is this for?" "and lists it under QUESTIONS FIRST"
assert_contains "$(printf '%s\n' "$OUT" | sed -n '/CEO-104/,/CEO-105/p')" "already past development (Desk Check); skipping" "a story in Desk Check is not started"
assert_contains "$OUT" "CEO-105: it is Open. I will try Open -> Ready For Dev -> In Progress" "Open story: explains the transition plan"
assert_contains "$OUT" "needs the product owner" "...and the soft-block outcome"
assert_contains "$OUT" "CEO-107: status 'Waiting on vendor' is not one I know how to start" "unrecognized status becomes a question"

echo "-- contention by dev org"
assert_contains "$OUT" "dev-sgv-comm: CEO-101 -> CEO-105 -> CEO-106   (must run one after another)" "three BOD stories share dev-sgv-comm and are serialized, in Jira order"
assert_contains "$OUT" "dev-moments: CEO-102 -> CEO-107" "Moments stories share dev-moments"
assert_contains "$OUT" "Different orgs could run side by side later" "different orgs noted as parallelizable later"

echo "-- read-only"
assert_contains "$OUT" "Nothing has been started: no branch, no Jira change." "says nothing started"
calls=$(cut -d' ' -f1 "$FAKE_LOG" | sort -u | tr '\n' ' ')
assert_eq "sprint view " "$calls" "only 'jira sprint' and 'jira view' were called"
assert_not_contains "$(cat "$FAKE_LOG")" "UNEXPECTED" "no write or unknown jira command"
assert_eq "0" "$(grep -cE '^(status|comment|attach|ac-set)' "$FAKE_LOG")" "no status / comment / attach / ac-set"
assert_no_file "$T/runs" "no story directory was created"
STORY_RUNS_DIR="$T/runs2" python3 "$MT" >/dev/null 2>&1; assert_no_file "$T/runs2" "(STORY_RUNS_DIR also untouched)"

echo "-- options and edge cases"
printf 'Sprint: Next\n---\nCEO-201 | Story | Ready for dev | BOD | later work\n' > "$T/upcoming.txt"; story CEO-201 "later" "BOD allocation director."
: > "$FAKE_LOG"; MTR --upcoming
assert_contains "$OUT" "CEO-201" "--upcoming adds the next sprint's stories"; assert_contains "$OUT" "(upcoming sprint)" "...marked as upcoming"
assert_contains "$(cat "$FAKE_LOG")" "upcoming" "and calls jira upcoming"
MTR; assert_not_contains "$OUT" "CEO-201" "without --upcoming they are not included"
printf 'Sprint: S\n---\nNo issues assigned to you.\n' > "$T/sprint.txt"; MTR
assert_rc 0 $RC "empty sprint is fine"; assert_contains "$OUT" "Nothing assigned to you" "says so"
printf 'No active sprint found.\n' > "$T/sprint.txt"; MTR; assert_contains "$OUT" "Nothing assigned to you" "no active sprint is fine too"

echo "-- Jira failures are a hard stop, not a detour"
printf 'Sprint: S\n---\nCEO-301 | Story | Ready for dev | BOD | x\n' > "$T/sprint.txt"
FAKE_HARD=1 MTR; assert_rc 70 $RC "jira sprint hard stop -> exit 70"; assert_contains "$OUT$ERR" "JIRA_HARD_STOP" "message passed through"
assert_not_contains "$OUT" "TODAY" "no partial plan is printed"
: > "$FAKE_LOG"; MTR; assert_rc 70 $RC "a story that cannot be read (hard stop on view) -> exit 70"
printf 'Sprint: S\n---\nCEO-302 | Story | Ready for dev | BOD | y\n' > "$T/sprint.txt"; story CEO-302 y "BOD allocation director"
MTR --cwd "$HOME/Projects/comm-org"; assert_rc 0 $RC "--cwd is accepted"
assert_contains "$OUT" "CEO-302" "story listed with a cwd hint"
python3 "$MT" --help | grep -q "Read-only" ; assert_rc 0 $? "help says read-only"
finish
