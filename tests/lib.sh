#!/usr/bin/env bash
# Tiny assertion helpers for the plain-bash test suite. Sourced by test_*.sh files.

PASS=0
FAIL=0

pass() { PASS=$((PASS + 1)); echo "  ok   - $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL - $1"; [ -n "${2:-}" ] && echo "         $2"; }

assert_eq() {  # expected actual name
  if [ "$1" = "$2" ]; then pass "$3"; else fail "$3" "expected [$1] got [$2]"; fi
}
assert_contains() {  # haystack needle name
  case "$1" in *"$2"*) pass "$3" ;; *) fail "$3" "missing [$2] in [$1]" ;; esac
}
assert_not_contains() {  # haystack needle name
  case "$1" in *"$2"*) fail "$3" "unexpected [$2] in [$1]" ;; *) pass "$3" ;; esac
}
assert_file() { [ -f "$1" ] && pass "$2" || fail "$2" "no file $1"; }
assert_no_file() { [ ! -e "$1" ] && pass "$2" || fail "$2" "unexpected $1"; }
assert_rc() {  # expected_rc actual_rc name
  [ "$1" = "$2" ] && pass "$3" || fail "$3" "expected rc $1 got $2"
}

mktmp() { mktemp -d "${TMPDIR:-/tmp}/kirotest.XXXXXX"; }

finish() {
  echo "  -> $PASS passed, $FAIL failed"
  [ "$FAIL" -eq 0 ]
}
