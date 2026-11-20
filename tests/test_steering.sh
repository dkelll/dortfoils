#!/usr/bin/env bash
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib.sh"
S="$HERE/../.kiro/steering"

inclusion() { sed -n '2,5p' "$1" | grep -m1 '^inclusion:' | awk '{print $2}'; }

echo "-- every steering file declares inclusion (no frontmatter = loads into EVERY agent)"
for f in "$S"/*.md; do
  n=$(basename "$f")
  assert_eq "---" "$(head -1 "$f")" "$n starts with frontmatter"
  case "$(inclusion "$f")" in always|manual) pass "$n has valid inclusion" ;; *) fail "$n has valid inclusion" "got [$(inclusion "$f")]" ;; esac
done

echo "-- only safety.md is always-loaded"
for f in "$S"/*.md; do
  n=$(basename "$f")
  if [ "$n" = "safety.md" ]; then assert_eq "always" "$(inclusion "$f")" "safety.md is always"
  else assert_eq "manual" "$(inclusion "$f")" "$n is manual"; fi
done

echo "-- always-loaded file stays small (it costs context in every agent)"
sz=$(wc -c < "$S/safety.md" | tr -d ' ')
[ "$sz" -lt 6000 ] && pass "safety.md is ${sz} bytes (< 6000)" || fail "safety.md too large" "$sz bytes"

echo "-- safety.md carries the rules that must reach every agent"
sf=$(cat "$S/safety.md")
assert_contains "$sf" "HARD STOP" "hard-stop rule present"
assert_contains "$sf" "SOFT_BLOCK" "soft-block distinction present"
assert_contains "$sf" "kiro-unlock" "locked-file procedure present"
assert_contains "$sf" "prod is read-only" "prod read-only rule present"
assert_contains "$sf" "Never force-push" "no force-push rule present"
assert_contains "$sf" "Struck-through" "strikethrough rule present"

echo "-- git-workflow.md matches the registry"
gw=$(cat "$S/git-workflow.md")
for t in breaking bug build chore ci docs feat fix major minor patch perf refactor revert style test; do
  case "$gw" in *"$t"*) ;; *) fail "git-workflow lists type $t"; continue ;; esac
done
pass "git-workflow lists the commit types"
assert_contains "$gw" "feature/<KEY>" "branch convention present"
assert_contains "$gw" "origin/master" "cut from master"
assert_contains "$gw" "does NOT apply to \`~/dev-env\`" "dev-env exemption stated"

finish
