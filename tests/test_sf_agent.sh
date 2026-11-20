#!/usr/bin/env bash
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib.sh"
A="$HERE/../.kiro/agents/sf-agent.json"
LOCKED="$HERE/../.kiro/LOCKED.md"

echo "-- sf-agent.json"
kiro-cli agent validate --path "$A" >/dev/null 2>&1; assert_rc 0 $? "kiro-cli agent validate passes"
python3 - "$A" <<'PY'
import json,sys,re
a=json.load(open(sys.argv[1]))
h=a["hooks"]
def norm(h):
    """-> {trigger: [(matcher, command)]} from the v2 object form or the universal array form."""
    out={}
    if isinstance(h,dict):
        for t,v in h.items():
            for x in v: out.setdefault(t,[]).append((x.get("matcher"),x["command"]))
    else:
        for x in h: out.setdefault(x["trigger"][0].lower()+x["trigger"][1:],[]).append((x.get("matcher"),x["action"]["command"]))
    return out
H=norm(h)
def cmds(trig, matcher=None): return [c for m,c in H.get(trig,[]) if matcher is None or m==matcher]
need_pre={"*":["guard-paths.py"],"execute_bash":["jira-gate.py","git-gate.py","org-write-gate.py"]}
for m,files in need_pre.items():
    for f in files:
        assert any(f in c for c in cmds("preToolUse",m)), f"missing preToolUse hook {f} for matcher {m}"
assert any("notify.py" in c for c in cmds("userPromptSubmit")), "notify on userPromptSubmit"
assert any("notify.py" in c for c in cmds("stop")), "notify on stop"
assert any("kiro-project" in c and "hook" in c for c in cmds("userPromptSubmit")), "project resolver on userPromptSubmit (agentSpawn output was not seen reaching the model)"
assert not cmds("agentSpawn"), "no agentSpawn hook (silent in headless runs)"
res=" ".join(a["resources"])
for r in ("sf-base.md","git-workflow.md","skills/*/SKILL.md"): assert r in res, f"resource {r}"
assert "skill://" in res
assert "mcpServers" not in a, "the duplicate GitLab/headless-360 server blocks must be gone (gitlab-mcp owns GitLab)"
assert "gitlab-mcp" in a["toolsSettings"]["subagent"]["trustedAgents"] and "jira-agent" in a["toolsSettings"]["subagent"]["trustedAgents"]
for gone in ("bod-dev","sf-dev"): assert gone not in a["toolsSettings"]["subagent"]["trustedAgents"]
PY
assert_rc 0 $? "carries all five hooks, the three resources, no MCP server blocks, and trusts the right sub-agents"

echo "-- auto-approved commands (v3 permissions globs): what is and is not allowed without asking"
python3 - "$A" <<'PY'
import json,fnmatch,sys
a=json.load(open(sys.argv[1])); rules=a["permissions"]["rules"]
allow=[m for r in rules if r.get("capability")=="shell" and r.get("effect")=="allow" for m in r.get("match",[])]
deny=[m for r in rules if r.get("capability")=="shell" and r.get("effect")=="deny" for m in r.get("match",[])]
def verdict(c):   # v3: a deny rule beats an allow rule (verified live); otherwise allow only if matched
    if any(fnmatch.fnmatchcase(c,p) for p in deny): return "deny"
    return "allow" if any(fnmatch.fnmatchcase(c,p) for p in allow) else "ask"
yes=["kiro-project resolve --cwd . --text 'Tax ID modal'","kiro-story start CEO-2345","kiro-story active","kiro-branch start CEO-2345 --repo ~/Projects/emp-org","kiro-branch sync",
 "story-evidence init CEO-2345","story-evidence check CEO-2345","story-evidence post CEO-2345","story-evidence transition CEO-2345 --repo ~/Projects/emp-org",
 "sf-loop run CEO-2345 --project moments --tests FooTest,BarTest --source-dir force-app/x --pmd-ruleset ~/Projects/comm-org/pmd_gearset_standard_ruleset.xml --pmd-changed --repo ~/Projects/emp-org",
 "sf-loop status CEO-2345","ui-shot CEO-2345 --project sgv-emp --steps ~/story-runs/CEO-2345/steps.json --login password --login-url https://x.my.site.com/s/login --user-var SGV_EMP_TEST_USER --pass-var SGV_EMP_TEST_PASSWORD",
 "kiro-cred-reset SGV_EMP_TEST_PASSWORD","sf org list","sf alias list","sf data query -q 'SELECT Id FROM Account LIMIT 1' -o dev-moments","sf apex get test --test-run-id 707","pmd check -d x.cls -R rules.xml -f text",
 "git status","git diff HEAD","git log --oneline -5","git fetch origin",
 "git stash","git stash push -m 'kiro: x'","git stash pop","git reset","git reset --hard","git reset --soft HEAD~1","git restore .","git clean -fd",
 "git checkout -- .","git checkout feature/CEO-1","git switch feature/CEO-1","kiro-branch start CEO-2345 --repo ~/Projects/emp-org --stash"]
deny_or_ask=["sf org display -o dev-moments","sf data create record -s Account -v Name=x -o dev-moments","sf apex run -f x.apex -o dev-moments","sf project deploy start -d x -o dev-moments","sf apex run test -n T -o dev-moments",
 "sf-loop reset CEO-1","kiro-unlock x","kiro-commit --type fix --key CEO-1 --msg x","git commit -m x","git push","git push --force","git rebase origin/master","git merge origin/master","git config alias.ci commit",
 "kiro-cred-reset JIRA_API_TOKEN","curl https://x.atlassian.net","jira comment CEO-1 hi","jira status CEO-1 Done","rm -rf ~/Projects","cat ~/dev-env/.zshrc.local","kiro-cli settings chat.x true","glab mr create","printenv","sfdx force:source:deploy"]
bad=[(c,verdict(c)) for c in yes if verdict(c)!="allow"]+[(c,"allow") for c in deny_or_ask if verdict(c)=="allow"]
never=["git commit -m x","git push --force","kiro-unlock x","sf-loop reset CEO-1","sf org display -o x","kiro-cli settings chat.x true","glab mr create","printenv"]
bad+=[(c,verdict(c)) for c in never if verdict(c)!="deny"]
if bad: print("MISMATCH:",bad); sys.exit(1)
PY
assert_rc 0 $? "approves exactly the intended commands; never-allowed ones are explicitly DENIED (a v3 deny rule holds even under trust-all); the rest ask"

echo "-- write scope"
python3 - "$A" <<'PY'
import json,sys
a=json.load(open(sys.argv[1])); w=a["toolsSettings"]["fs_write"]["allowedPaths"]
joined=" ".join(w)
assert "~/story-runs/**" in w and "~/dev-env/.kiro/skills/**" in w
for locked in ("hooks","agents/*.json","projects.json","LOCKED.md","safety.md","git-workflow.md","settings"):
    assert locked not in joined.replace("sf-agent.txt",""), f"auto-approved write path touches locked area: {locked}"
PY
assert_rc 0 $? "auto-approved write paths cover project source, story runs, skills, sf-base.md and sf-agent.txt only"

echo "-- the files it may auto-edit are not in LOCKED.md; the safety files are"
for free in "steering/sf-base.md" "agents/sf-agent.txt" "skills/"; do
  python3 - "$LOCKED" "$free" <<'PY'
import sys,re
t=open(sys.argv[1]).read().split("## [locked]")[1].split("## [secret]")[0]
entries=re.findall(r"^\s*-\s+`([^`]+)`",t,re.M)
free=sys.argv[2]
hit=[e for e in entries if e==free or (e.endswith("/**") and free.startswith(e[:-2])) or (e.endswith("*.json") and free.endswith(".json"))]
sys.exit(1 if hit else 0)
PY
  assert_rc 0 $? "$free is free-edit (not locked)"
done
for locked in "steering/safety.md" "steering/git-workflow.md" "hooks/guard-paths.py" "agents/sf-agent.json" "projects.json"; do
  python3 - "$LOCKED" "$locked" <<'PY'
import sys,re,fnmatch
t=open(sys.argv[1]).read().split("## [locked]")[1].split("## [secret]")[0]
entries=re.findall(r"^\s*-\s+`([^`]+)`",t,re.M)
p=sys.argv[2]
sys.exit(0 if any(fnmatch.fnmatch(p,e) or (e.endswith("/**") and p.startswith(e[:-2])) for e in entries) else 1)
PY
  assert_rc 0 $? "$locked is locked"
done

echo "-- prompt"
txt=$(cat "$HERE/../.kiro/agents/sf-agent.txt")
for tool in kiro-story kiro-project kiro-branch sf-loop ui-shot story-evidence kiro-commit "jira-agent" "SOFT_BLOCK" "JIRA_HARD_STOP" "kiro-unlock" "skeptical goggles"; do
  assert_contains "$txt" "$tool" "prompt covers $tool"
done
for cmd in kiro-story kiro-project kiro-branch sf-loop ui-shot story-evidence kiro-commit; do
  assert_contains "$(ls "$HERE/../.local/scripts")" "$cmd" "tool referenced in the prompt exists: $cmd"
done
assert_not_contains "$txt" "github-mcp" "no stale github-mcp reference"
assert_not_contains "$txt" "hack" "no placeholder org aliases"

echo "-- every agent prompt loads under Kiro v3 (v3 rejects absolute file:// URIs; relative to the agent file is accepted)"
python3 - "$HERE/../.kiro/agents" <<'PY'
import json,glob,os,re,sys
d=sys.argv[1]; bad=[]
for f in sorted(glob.glob(d+"/*.json")):
    n=os.path.basename(f)[:-5]; p=json.load(open(f)).get("prompt","")
    if not re.fullmatch(r"file://\./"+re.escape(n)+r"\.txt",p): bad.append((n,"prompt is "+p))
    elif not os.path.isfile(f"{d}/{n}.txt"): bad.append((n,"prompt file missing"))
sys.exit(1 if bad else 0) if not bad else (print(bad),sys.exit(1))
PY
assert_rc 0 $? "all agent prompts use file://./<name>.txt and the file sits beside the JSON"

echo "-- retired agents"
assert_no_file "$HERE/../.kiro/agents/bod-dev.json" "bod-dev is out of the synced tree"
assert_no_file "$HERE/../.kiro/agents/sf-dev.json" "sf-dev is out of the synced tree"
assert_file "$HERE/../archive/kiro-agents/bod-dev.txt" "bod-dev archived, not deleted"
assert_file "$HERE/../archive/kiro-agents/sf-dev.json" "sf-dev archived, not deleted"
finish
