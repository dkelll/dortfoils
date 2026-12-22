#!/usr/bin/env bash
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib.sh"
JIRA="$HERE/../.local/scripts/jira"

T=$(mktmp); MOCK_PID=""
cleanup() { [ -n "$MOCK_PID" ] && kill "$MOCK_PID" 2>/dev/null; rm -rf "$T"; }
trap cleanup EXIT
TOKEN="SEKRET-TOKEN-do-not-leak-123"
start_mock() {
  [ -n "$MOCK_PID" ] && kill "$MOCK_PID" 2>/dev/null
  python3 "$HERE/jira_fixtures.py" "$1" > "$T/routes.json"; : > "$T/log"; rm -f "$T/port"
  python3 "$HERE/mock_jira.py" "$T/port" "$T/routes.json" "$T/log" & MOCK_PID=$!
  for _ in $(seq 1 50); do [ -s "$T/port" ] && break; sleep 0.1; done
  export JIRA_BASE_URL="http://127.0.0.1:$(cat "$T/port")"
}
export JIRA_EMAIL="dev@example.com" JIRA_API_TOKEN="$TOKEN" JIRA_PROJECT_KEY=CEO
unset JIRA_CLOUD_ID
run() { OUT=$("$@" 2>"$T/err"); RC=$?; ERRTXT=$(cat "$T/err"); ALL="$OUT
$ERRTXT"; }
# last logged request body for METHOD+path-substring, as compact JSON
last_body() { python3 - "$T/log" "$1" "$2" <<'PY'
import json,sys
rows=[json.loads(l) for l in open(sys.argv[1]) if l.strip()]
rows=[r for r in rows if r["method"]==sys.argv[2] and sys.argv[3] in r["path"]]
print(rows[-1]["body"] if rows else "")
PY
}
# evaluate a python expression against the last comment's ADF doc: prints True/False
adf() { python3 - "$T/log" "$1" <<'PY'
import json,sys
rows=[json.loads(l) for l in open(sys.argv[1]) if l.strip() and '"POST"' in l and '/comment' in l]
doc=json.loads(rows[-1]["body"])["body"]
def walk(n):
    yield n
    for c in n.get("content",[]) if isinstance(n,dict) else []:
        yield from walk(c)
nodes=list(walk(doc))
print(bool(eval(sys.argv[2])))
PY
}

start_mock writes

echo "-- markdown comment -> ADF"
cat > "$T/c.md" <<'EOF'
## Results

AC1 passes: field `new_request__c` and snake_case_name stay literal. ~~Old text~~ is struck. **Bold** and _italic_ and [link](https://example.com).

| AC | Verdict |
|---|---|
| AC1 | pass |
| AC2 | pass |

- top
  - nested
1. first
2. second

- [x] done
- [ ] todo

```apex
System.debug('x');
```
EOF
run "$JIRA" comment CEO-1 --file "$T/c.md"
assert_rc 0 $RC "rich comment posts"
assert_contains "$OUT" "Comment added to CEO-1" "confirms"
assert_eq "True" "$(adf 'any(n["type"]=="heading" and n["attrs"]["level"]==2 for n in nodes)')" "heading level 2"
assert_eq "True" "$(adf 'any(n["type"]=="table" for n in nodes)')" "table node"
assert_eq "True" "$(adf 'sum(n["type"]=="tableHeader" for n in nodes)==2 and sum(n["type"]=="tableCell" for n in nodes)==2*2' )" "table header row + 2 body rows"
assert_eq "True" "$(adf 'any(n.get("type")=="text" and n["text"]=="Old text" and any(m["type"]=="strike" for m in n.get("marks",[])) for n in nodes)')" "strike mark on the struck text only"
assert_eq "True" "$(adf 'any(n.get("type")=="text" and n["text"]=="Bold" and n["marks"][0]["type"]=="strong" for n in nodes)')" "bold mark"
assert_eq "True" "$(adf 'any(n.get("type")=="text" and "new_request__c" in n["text"] and n["marks"][0]["type"]=="code" for n in nodes)')" "field name in code mark"
assert_eq "True" "$(adf 'any(n.get("type")=="text" and "snake_case_name" in n["text"] and not n.get("marks") for n in nodes)')" "snake_case_name NOT turned into italics"
assert_eq "True" "$(adf 'any(n.get("type")=="text" and n["text"]=="italic" and n["marks"][0]["type"]=="em" for n in nodes)')" "bounded _italic_ is italic"
assert_eq "True" "$(adf 'any(m["type"]=="link" and m["attrs"]["href"]=="https://example.com" for n in nodes for m in n.get("marks",[]))')" "link mark"
assert_eq "True" "$(adf 'any(n["type"]=="bulletList" and any(c["type"]=="listItem" and any(g["type"]=="bulletList" for g in c["content"]) for c in n["content"]) for n in nodes)')" "nested bullet list"
assert_eq "True" "$(adf 'any(n["type"]=="orderedList" for n in nodes)')" "ordered list"
assert_eq "True" "$(adf '[n["attrs"]["state"] for n in nodes if n["type"]=="taskItem"]==["DONE","TODO"]')" "task items DONE then TODO"
assert_eq "True" "$(adf 'any(n["type"]=="codeBlock" and n["attrs"]["language"]=="apex" for n in nodes)')" "code block with language"
assert_not_contains "$ALL" "$TOKEN" "token not printed"

echo "-- comment variants"
run "$JIRA" comment CEO-1 "a *plain* line"; assert_rc 0 $RC "inline message arg works"
: > "$T/log"
printf 'from stdin\n\n- one\n' | "$JIRA" comment CEO-1 --stdin >/dev/null 2>&1; assert_rc 0 $? "--stdin works"
assert_eq "True" "$(adf 'any(n["type"]=="bulletList" for n in nodes)')" "stdin markdown converted"
"$JIRA" comment CEO-1 "| not | a table |" --plain >/dev/null 2>&1
assert_eq "True" "$(adf 'all(n["type"]!="table" for n in nodes)')" "--plain skips markdown"
run "$JIRA" comment CEO-1 "   "; assert_rc 1 $RC "empty comment refused"
run "$JIRA" comment CEO-1; assert_rc 1 $RC "comment with no message refused"
: > "$T/log"; "$JIRA" comment CEO-1 '![screen](shot.png)' >/dev/null 2>&1
assert_eq "True" "$(adf 'any(n.get("type")=="text" and "shot.png" in n["text"] for n in nodes)')" "image line becomes a filename reference (no broken embed)"
assert_eq "True" "$(adf 'all(n["type"]!="media" for n in nodes)')" "no media node without --embed"

echo "-- embed: text stand-in only when the image could not be embedded"
python3 - "$HERE/../.local/scripts" <<'PY'
import sys; sys.path.insert(0, sys.argv[1]); import jira_writes as W
md = "before\n![a](x/one.png)\n![b](two.png)\nafter"
out = W.replace_images(md, {"one.png": "11111111-1111-1111-1111-111111111111", "two.png": None})
assert "one.png" not in out, out                         # resolved -> no text stand-in
assert "[attachment] b (file: two.png)" in out, out      # unresolved -> filename reference stays
doc = W.with_embeds(W.md_to_adf(out), md, {"one.png": "11111111-1111-1111-1111-111111111111"})
media = [n for n in doc["content"] if n["type"] == "mediaSingle"]
assert len(media) == 1 and media[0]["content"][0]["attrs"]["id"].startswith("1111"), doc
PY
assert_rc 0 $? "resolved embeds drop the text stand-in; unresolved ones keep it"

echo "-- comment failures are loud"
run "$JIRA" comment CEO-9 "hello"
assert_rc 70 $RC "403 on comment is a HARD STOP"
assert_contains "$ALL" "JIRA_HARD_STOP" "announced"
assert_not_contains "$ALL" "$TOKEN" "server-echoed token scrubbed"
run "$JIRA" comment CEO-404 "hello"; assert_rc 70 $RC "unknown issue (mock 404) is a HARD STOP"

echo "-- attach"
printf 'PNGDATA!' > "$T/shot.png"
: > "$T/log"
run "$JIRA" attach CEO-1 "$T/shot.png"
assert_rc 0 $RC "attach succeeds"
assert_contains "$OUT" "attached shot.png" "confirms the filename"
row=$(grep attachments "$T/log" | tail -1)
assert_contains "$row" '"x_atlassian_token": "no-check"' "sends X-Atlassian-Token: no-check"
assert_contains "$row" 'multipart/form-data; boundary=' "multipart content type"
assert_contains "$row" 'filename=\"shot.png\"' "multipart carries the filename"
assert_contains "$row" 'PNGDATA!' "multipart carries the bytes"
run "$JIRA" attach CEO-9 "$T/shot.png"; assert_rc 70 $RC "403 on attach is a HARD STOP"
run "$JIRA" attach CEO-1 "$T/nope.png"; assert_rc 1 $RC "missing file is a plain error"
mkdir -p "$T/.ssh"; printf 'KEY' > "$T/.ssh/id_rsa"
run "$JIRA" attach CEO-1 "$T/.ssh/id_rsa"; assert_rc 1 $RC "refuses credential files"
assert_contains "$ALL" "credential or secret" "says why"
printf 'x' > "$T/.zshrc.local"; run "$JIRA" attach CEO-1 "$T/.zshrc.local"; assert_rc 1 $RC "refuses .zshrc.local"
JIRA_MAX_ATTACH_MB=0 run "$JIRA" attach CEO-1 "$T/shot.png"; assert_rc 1 $RC "size limit enforced"

echo "-- acceptance criteria"
run "$JIRA" ac-get CEO-1
assert_contains "$OUT" "AC1 stays active" "ac-get shows active clause"
assert_contains "$OUT" "~~AC2 was rejected~~" "ac-get keeps strike"
run "$JIRA" ac-get CEO-4; assert_rc 0 $RC "issue type with no AC field (Jira omits 'fields'): no crash"
assert_contains "$OUT" "(Acceptance Criteria is empty)" "says the field is empty"
run "$JIRA" ac-get CEO-4 --from-description
assert_rc 0 $RC "--from-description reads the description's Acceptance Criteria section"
assert_contains "$OUT" "AC1 – Field is read-only" "includes the section's criteria"
assert_contains "$OUT" "~~AC2: Old idea~~" "keeps strike in the section"
assert_not_contains "$OUT" "not under the AC heading" "excludes text before the heading"
assert_not_contains "$OUT" "Not a criterion" "stops at the next heading of the same level"
assert_contains "$ERRTXT" "from the description" "says where the criteria came from"
run "$JIRA" ac-get CEO-4 --json --from-description; assert_rc 0 $RC "--json with --from-description"
assert_eq "doc" "$(printf '%s' "$OUT" | python3 -c 'import json,sys;print(json.load(sys.stdin)["type"])')" "outputs an ADF doc"
run "$JIRA" ac-get CEO-5 --from-description
assert_contains "$OUT" "(Acceptance Criteria is empty)" "no AC heading in the description: still empty, nothing guessed"
printf -- '- AC1 stays active\n- ~~AC2 was rejected~~\n- AC3 new clause\n' > "$T/ac.md"
: > "$T/log"
run "$JIRA" ac-set CEO-1 --md-file "$T/ac.md"
assert_rc 0 $RC "dry run succeeds"
assert_contains "$OUT" "DRY RUN" "dry run says nothing was written"
assert_contains "$OUT" "+- AC3 new clause" "diff shows the added clause"
assert_eq "0" "$(grep -c '"PUT"' "$T/log" || true)" "dry run sent no PUT"
printf -- '- AC1 stays active\n- AC3 new clause\n' > "$T/ac2.md"
run "$JIRA" ac-set CEO-1 --md-file "$T/ac2.md"
assert_contains "$OUT" "WARNING: the new content drops struck-through" "warns when strike text would be silently dropped"
run "$JIRA" ac-set CEO-1 --md-file "$T/ac.md" --apply
assert_rc 0 $RC "apply succeeds"
assert_contains "$OUT" "read back identical" "verifies by reading back"
put=$(grep '"PUT"' "$T/log" | tail -1)
assert_contains "$put" 'customfield_10054' "PUT targets the AC field"
assert_contains "$put" 'strike' "PUT carries the strike mark"
run "$JIRA" ac-get CEO-1
assert_contains "$OUT" "AC3 new clause" "new AC visible on re-read"
assert_contains "$OUT" "~~AC2 was rejected~~" "strike survived the round trip"
run "$JIRA" ac-set CEO-1 --md-file "$T/ac.md" --json-file "$T/ac.md"; assert_rc 1 $RC "md+json together refused"
run "$JIRA" ac-set CEO-1; assert_rc 1 $RC "ac-set with no content refused"
echo '{"type":"paragraph"}' > "$T/bad.json"; run "$JIRA" ac-set CEO-1 --json-file "$T/bad.json"; assert_rc 1 $RC "non-doc JSON refused"

echo "-- ac-get -> ac-set round trip keeps structure"
start_mock writes
"$JIRA" ac-get CEO-1 > "$T/rt.md" 2>/dev/null
run "$JIRA" ac-set CEO-1 --md-file "$T/rt.md"
assert_contains "$OUT" "(no textual change)" "unedited ac-get output round-trips with no change"
python3 - "$HERE/../.local/scripts" "$HERE" <<'PY'
import sys, json
sys.path.insert(0, sys.argv[1]); sys.path.insert(0, sys.argv[2])
import jira_core as C, jira_writes as W, subprocess
fx = json.loads(subprocess.check_output([sys.executable, sys.argv[2] + "/jira_fixtures.py", "writes"]))
import importlib.util
spec = importlib.util.spec_from_file_location("fx", sys.argv[2] + "/jira_fixtures.py")
src = open(sys.argv[2] + "/jira_fixtures.py").read().split("def issue(")[0]
ns = {}; exec(src, ns)
orig = ns["AC"]
md = C.render_adf(orig)[0]
back = W.md_to_adf(md)
paras = lambda d: [b["type"] for b in d["content"]]
ok = paras(orig) == paras(back) and C.render_adf(back)[0] == md
sys.exit(0 if ok else 1)
PY
assert_rc 0 $? "ADF -> markdown -> ADF keeps the same block structure (paragraph count and types)"

echo "-- read commands unaffected"
run "$JIRA" help; assert_contains "$OUT" "ac-set" "help lists the write commands"

finish
