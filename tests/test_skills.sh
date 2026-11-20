#!/usr/bin/env bash
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib.sh"
SK="$HERE/../.kiro/skills"
REG="$HERE/../.kiro/projects.json"

echo "-- one skill per registered project, frontmatter valid"
projects=$(python3 -c "import json;print(' '.join(p['skill'] for p in json.load(open('$REG'))['projects'].values()))")
for sk in $projects; do
  f="$SK/$sk/SKILL.md"
  assert_file "$f" "registry skill '$sk' exists"
  python3 - "$f" "$sk" <<'PY'
import re,sys
t=open(sys.argv[1]).read(); name=sys.argv[2]
m=re.match(r"^---\nname: (.+)\ndescription: (.+)\n---\n",t)
assert m, "frontmatter must be exactly name + description"
assert m.group(1)==name, f"name {m.group(1)!r} must equal the folder/registry name {name!r}"
d=m.group(2)
assert 60<len(d)<600, f"description length {len(d)} (it is always in context: keep it a one-paragraph trigger)"
assert "Use for" in d or "Use when" in d, "description should say when to use the skill"
PY
  assert_rc 0 $? "$sk: frontmatter valid, name matches, description is a usable trigger"
done

echo "-- descriptions discriminate between projects"
python3 - "$SK" <<'PY'
import re,sys,glob,os
desc={os.path.basename(os.path.dirname(f)):re.search(r"description: (.+)",open(f).read()).group(1) for f in glob.glob(sys.argv[1]+"/*/SKILL.md")}
def hits(d,words): return sum(w.lower() in d.lower() for w in words)
checks={"bod":["BOD_","allocations","carryover"],"moments":["Moments","EIA","dashboard"],"sgv-emp":["employee org","Submit My Organization","Log Hours"],"sgv-comm":["comm org","IndividualApplication","partner"]}
for k,w in checks.items():
    assert hits(desc[k],w)>=2,(k,desc[k])
    for other,d in desc.items():
        if other!=k: assert hits(d,w)<hits(desc[k],w),(k,"is not distinctive vs",other)
PY
assert_rc 0 $? "each description is more specific to its own project than to any other"

echo "-- skills carry only what they should"
python3 - "$SK" <<'PY'
import glob,re,sys
bad=[]
for f in glob.glob(sys.argv[1]+"/*/SKILL.md"):
    t=open(f).read()
    for pat in (r"sid=[A-Za-z0-9]{10,}", r"00D[A-Za-z0-9]{12,15}!", r"Bearer [A-Za-z0-9._-]{20,}", r"(?=[A-Za-z0-9+/]*[A-Z])(?=[A-Za-z0-9+/]*[a-z])(?=[A-Za-z0-9+/]*\d)[A-Za-z0-9+/]{32,}={0,2}", r"api[_-]?token\s*[:=]\s*\S{8,}"):
        if re.search(pat,t): bad.append((f,pat))
sys.exit(1 if bad else 0)
PY
assert_rc 0 $? "no tokens, session ids, or long secrets in any skill"

echo "-- 'to confirm' items are explicit where facts are missing"
assert_contains "$(cat "$SK/moments/SKILL.md")" "ask the user, then write them here" "moments: factory gap is flagged, not invented"
assert_contains "$(cat "$SK/sgv-emp/SKILL.md")" "To confirm with the user" "sgv-emp lists unverified items"
assert_contains "$(cat "$SK/sgv-comm/SKILL.md")" "To confirm with the user" "sgv-comm lists unverified items"
assert_contains "$(cat "$SK/bod/SKILL.md")" "not re-verified" "bod: carried-over facts are labelled as such"

echo "-- bod-docs content now reachable from the bod skill"
for d in requirements.md design.md BOD_README.md ADMIN_BOD_Site_Setup.md ADMIN_BOD_Sharing_Setup.md; do
  assert_contains "$(cat "$SK/bod/SKILL.md")" "$d" "bod skill points at $d"
done
finish
