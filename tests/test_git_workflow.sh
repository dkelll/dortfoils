#!/usr/bin/env bash
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib.sh"
S="$HERE/../.local/scripts"
GATE="$HERE/../.kiro/hooks/git-gate.py"
KB() { python3 "$S/kiro-branch" "$@"; }
KC() { python3 "$S/kiro-commit" "$@"; }

T=$(mktmp); trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

git init -q --bare -b master "$T/bare.git"
git clone -q "$T/bare.git" "$T/seed" 2>/dev/null
( cd "$T/seed" && git switch -q -c master 2>/dev/null; echo base > a.txt; git add a.txt; git commit -q -m "Initial commit"; git push -q origin master )
git clone -q "$T/bare.git" "$T/repo" 2>/dev/null
R="$(cd "$T/repo" && pwd -P)"
mkdir -p "$T/other"; git init -q "$T/other/dotfiles"; OTHER="$(cd "$T/other/dotfiles" && pwd -P)"

python3 - "$HERE/../.kiro/projects.json" "$T" "$R" <<'PY'
import json,sys,shutil
reg=json.load(open(sys.argv[1])); t,r=sys.argv[2],sys.argv[3]
for p in reg["projects"].values(): p["repo"]=r
json.dump(reg,open(t+"/reg.json","w"))
shutil.copy(sys.argv[1].replace("projects.json","commit-regex.txt"), t+"/commit-regex.txt")
PY
export KIRO_PROJECTS="$T/reg.json"
export STORY_RUNS_DIR="$T/runs"
mkgate() {  # KEY [passed=true] [fingerprint-override]: write a gate.json for the CURRENT state of the working tree
  python3 - "$S" "$R" "$1" "${2:-true}" "${3:-}" <<'PY'
import sys, os, json
sys.path.insert(0, sys.argv[1]); import kiro_git as K
top, key, passed, over = sys.argv[2], sys.argv[3], sys.argv[4] == "true", sys.argv[5]
d = os.path.join(os.environ["STORY_RUNS_DIR"], key); os.makedirs(d, exist_ok=True)
g = {"passed": False, "code_tested": passed, "fingerprint": over or K.tree_fingerprint(top, "origin/master")}
if over == "NONE": g.pop("fingerprint")
json.dump(g, open(d + "/gate.json", "w"))
PY
}
advance_master() { ( cd "$T/seed" && echo "$1" >> a.txt && git commit -qam "$1" && git push -q origin master ); }

echo "-- kiro-branch start"
out=$(KB start CEO-10 --repo "$R" 2>&1); rc=$?
assert_rc 0 $rc "start succeeds"; assert_contains "$out" "on feature/CEO-10 (created from origin/master)" "created from origin/master"
assert_eq "feature/CEO-10" "$(git -C "$R" rev-parse --abbrev-ref HEAD)" "now on the story branch"
assert_eq "" "$(git -C "$R" config --get branch.feature/CEO-10.merge)" "new branch does not track master"
KB start "bad key" --repo "$R" >/dev/null 2>&1; assert_rc 1 $? "bad key refused"
KB start CEO-10 --repo "$OTHER" >/dev/null 2>&1; assert_rc 1 $? "unregistered repo refused"
assert_contains "$(KB start CEO-10 --repo "$OTHER" 2>&1)" "not a registered project repo" "says why"
KB start CEO-10 --repo "$T" >/dev/null 2>&1; assert_rc 1 $? "non-git dir refused"

echo "   uses the LATEST master"
advance_master "master moved on"
out=$(KB start CEO-11 --repo "$R" 2>&1); assert_rc 0 $? "start second story"
assert_eq "$(git -C "$R" rev-parse origin/master)" "$(git -C "$R" rev-parse HEAD)" "new branch sits exactly on the freshly fetched origin/master"
assert_contains "$(cat "$R/a.txt")" "master moved on" "and contains master's newest commit"

echo "   dirty tree: refuse without a flag, --stash parks it, --carry brings it along"
echo wip >> "$R/a.txt"
out=$(KB start CEO-12 --repo "$R" 2>&1); assert_rc 1 $? "dirty tracked file blocks the switch without a flag"
assert_contains "$out" "uncommitted changes" "says why"
assert_contains "$out" "--stash" "and offers --stash"
assert_contains "$out" "--carry" "and offers --carry"
assert_eq "feature/CEO-11" "$(git -C "$R" rev-parse --abbrev-ref HEAD)" "branch unchanged"
assert_contains "$(cat "$R/a.txt")" "wip" "work-in-progress preserved"
KB start CEO-12 --repo "$R" --stash --carry >/dev/null 2>&1; assert_rc 1 $? "--stash and --carry together refused"
out=$(KB start CEO-12 --repo "$R" --stash 2>&1); assert_rc 0 $? "--stash switches"
assert_eq "feature/CEO-12" "$(git -C "$R" rev-parse --abbrev-ref HEAD)" "now on the new story branch"
assert_eq "" "$(git -C "$R" status --porcelain --untracked-files=no)" "new branch starts clean"
assert_contains "$(git -C "$R" stash list)" "kiro: feature/CEO-11 before CEO-12" "stash is labelled with the old branch and the story"
assert_contains "$out" "git switch feature/CEO-11 && git stash pop" "prints how to restore"
git -C "$R" switch -q feature/CEO-11; git -C "$R" stash pop -q
assert_contains "$(cat "$R/a.txt")" "wip" "the stashed work comes back with stash pop"
out=$(KB start CEO-14 --repo "$R" --carry 2>&1); assert_rc 0 $? "--carry switches"
assert_eq "feature/CEO-14" "$(git -C "$R" rev-parse --abbrev-ref HEAD)" "on the carried-to branch"
assert_contains "$(cat "$R/a.txt")" "wip" "the change came along"
assert_contains "$out" "carried: 1" "says it carried it"
out=$(KB start CEO-14 --repo "$R" 2>&1); assert_rc 0 $? "already on feature/KEY with its own changes: no flag needed"
assert_contains "$out" "already on it" "says so"
assert_contains "$(cat "$R/a.txt")" "wip" "and leaves the changes in place"
git -C "$R" checkout -q -- a.txt; git -C "$R" switch -q feature/CEO-11
echo scratch > "$R/untracked.tmp"
KB start CEO-12 --repo "$R" >"$T/o" 2>&1; assert_rc 0 $? "untracked files do not block"
assert_contains "$(cat "$T/o")" "untracked file(s) are present (not touched)" "mentions them"
assert_file "$R/untracked.tmp" "untracked file left alone"

echo "   unpushed work is reported, not lost"
( cd "$R" && git switch -q feature/CEO-11 && echo c >> a.txt && git commit -qam "local only" )
out=$(KB start CEO-13 --repo "$R" 2>&1); assert_rc 0 $? "switching away from a branch with commits works"
assert_contains "$out" "left 'feature/CEO-11', which has 1 commit(s) not on any remote" "warns about unpushed commits"
assert_eq "local only" "$(git -C "$R" log -1 --format=%s feature/CEO-11)" "the unpushed commit still sits on its branch"

echo "   resume"
out=$(KB start CEO-13 --repo "$R" 2>&1); assert_contains "$out" "on feature/CEO-13 (already on it)" "re-running on the story branch is a no-op"
git -C "$R" switch -q feature/CEO-10
out=$(KB start CEO-13 --repo "$R" 2>&1); assert_contains "$out" "resumed existing local branch" "starting an existing local story branch resumes it"
git -C "$R" push -q origin feature/CEO-13 2>/dev/null
git -C "$R" switch -q feature/CEO-10; git -C "$R" branch -q -D feature/CEO-13
out=$(KB start CEO-13 --repo "$R" 2>&1); assert_contains "$out" "resumed existing branch from origin" "resumes from origin when only remote has it"

echo "-- kiro-branch sync / status"
KB start CEO-20 --repo "$R" >/dev/null 2>&1
advance_master "m2"
out=$(KB status --repo "$R" 2>&1); assert_contains "$out" "branch: feature/CEO-20" "status shows branch"
out=$(KB sync --repo "$R" 2>&1); assert_rc 0 $? "sync succeeds"; assert_contains "$out" "merged the latest origin/master" "merged"
assert_contains "$(cat "$R/a.txt")" "m2" "branch now has master's commit"
out=$(KB sync --repo "$R" 2>&1); assert_contains "$out" "already contains" "second sync is a no-op"
# conflict: same line changed on both sides
( cd "$R" && echo "branch edit" > a.txt && git commit -qam "branch edit" )
advance_master "x"; ( cd "$T/seed" && echo "master edit" > a.txt && git commit -qam "master edit" && git push -q origin master )
out=$(KB sync --repo "$R" 2>&1); assert_rc 1 $? "conflicting sync refused"
assert_contains "$out" "Merge aborted" "aborts the merge"
assert_eq "" "$(git -C "$R" status --porcelain --untracked-files=no)" "tree is clean after the abort"
assert_eq "branch edit" "$(cat "$R/a.txt")" "branch content untouched"
git -C "$R" switch -q master 2>/dev/null; KB sync --repo "$R" >/dev/null 2>&1; assert_rc 1 $? "sync on master refused"
git -C "$R" switch -q feature/CEO-20

echo "-- kiro-commit: message checks"
git -C "$R" reset -q --hard origin/master 2>/dev/null; git -C "$R" switch -q master; git -C "$R" reset -q --hard origin/master
KB start CEO-30 --repo "$R" >/dev/null 2>&1
echo "work" > "$R/f.cls"
KC --type bogus --key CEO-30 --msg "x" --repo "$R" >/dev/null 2>&1; assert_rc 1 $? "unknown type refused"
KC --type fix --key nope --msg "x" --repo "$R" >/dev/null 2>&1; assert_rc 1 $? "bad key refused"
KC --type fix --key CEO-30 --msg "" --repo "$R" >/dev/null 2>&1; assert_rc 1 $? "empty message refused"
KC --type fix --key CEO-30 --msg $'two\nlines' --repo "$R" >/dev/null 2>&1; assert_rc 1 $? "multi-line message refused"
KC --type fix --key CEO-30 --scope 'bad;scope' --msg "x" --repo "$R" >/dev/null 2>&1; assert_rc 1 $? "scope with punctuation refused"
KC --type fix --repo "$R" >/dev/null 2>&1; assert_rc 1 $? "missing args refused"
KC --type fix --key CEO-30 --msg x --bogus --repo "$R" >/dev/null 2>&1; assert_rc 1 $? "unknown flag refused"
mkgate CEO-30
out=$(KC --type fix --key CEO-30 --msg "Add guard" --add f.cls --dry-run --repo "$R" 2>&1); assert_rc 0 $? "dry run passes"
assert_contains "$out" "message: fix: CEO-30 Add guard" "builds the exact message"
assert_contains "$out" "DRY RUN" "and does not commit"
assert_eq "0" "$(git -C "$R" rev-list --count origin/master..HEAD)" "dry run made no commit"
mkgate CEO-30
out=$(KC --type feat --key CEO-30 --scope "bod allocations" --breaking --msg "Rework" --add f.cls --dry-run --repo "$R" 2>&1)
assert_contains "$out" "message: feat(bod allocations)!: CEO-30 Rework" "scope and breaking marker"
git -C "$R" reset -q

echo "-- kiro-commit: branch checks"
git -C "$R" add f.cls
KC --type fix --key CEO-31 --msg x --repo "$R" >/dev/null 2>&1; assert_rc 1 $? "key for a different story than the branch refused"
assert_contains "$(KC --type fix --key CEO-31 --msg x --repo "$R" 2>&1)" "belongs on 'feature/CEO-31'" "names the right branch"
git -C "$R" stash -q 2>/dev/null; git -C "$R" switch -q master 2>/dev/null; git -C "$R" stash pop -q 2>/dev/null; git -C "$R" add f.cls 2>/dev/null
KC --type fix --key CEO-30 --msg x --repo "$R" >/dev/null 2>&1; assert_rc 1 $? "commit from master refused"
git -C "$R" reset -q; git -C "$R" switch -q feature/CEO-30
git -C "$R" reset -q
advance_master "stale-base"
KC --type fix --key CEO-30 --msg x --add f.cls --repo "$R" >/dev/null 2>&1; assert_rc 1 $? "branch behind origin/master refused"
assert_contains "$(KC --type fix --key CEO-30 --msg x --add f.cls --repo "$R" 2>&1)" "kiro-branch sync" "tells to sync"
git -C "$R" reset -q; KB sync --repo "$R" >/dev/null 2>&1

echo "-- kiro-commit: staging checks"
KC --type fix --key CEO-30 --msg x --repo "$R" >/dev/null 2>&1; assert_rc 1 $? "nothing staged refused"
assert_contains "$(KC --type fix --key CEO-30 --msg x --repo "$R" 2>&1)" "nothing is staged" "says so"
for bad in .env .zshrc.local server.pem secrets.json .sfdx/orgs/x.json auth-url.txt; do
  mkdir -p "$R/$(dirname "$bad")"; echo s > "$R/$bad"
  KC --type fix --key CEO-30 --msg x --add "$bad" --repo "$R" >/dev/null 2>&1; assert_rc 1 $? "--add of $bad refused"
done
echo s > "$R/.env"; git -C "$R" add -f .env
KC --type fix --key CEO-30 --msg x --repo "$R" >/dev/null 2>&1; assert_rc 1 $? "already-staged credential file refused"
assert_contains "$(KC --type fix --key CEO-30 --msg x --repo "$R" 2>&1)" "look like credentials" "says why"
git -C "$R" reset -q; rm -rf "$R/.env" "$R/.zshrc.local" "$R/server.pem" "$R/secrets.json" "$R/.sfdx" "$R/auth-url.txt"

echo "-- kiro-commit: the evidence gate must match exactly what is being committed"
rm -f "$T/runs/CEO-30/gate.json"
out=$(KC --type fix --key CEO-30 --msg x --add f.cls --dry-run --repo "$R" 2>&1); assert_rc 1 $? "no gate.json: refused"
assert_contains "$out" "no green sf-loop result recorded for CEO-30" "says so"
mkgate CEO-30 false; KC --type fix --key CEO-30 --msg x --add f.cls --dry-run --repo "$R" >/dev/null 2>&1; assert_rc 1 $? "code_tested false (red loop): refused"
mkgate CEO-30 true NONE; out=$(KC --type fix --key CEO-30 --msg x --add f.cls --dry-run --repo "$R" 2>&1); assert_rc 1 $? "gate with no fingerprint (loop ran outside the repo): refused"
assert_contains "$out" "did not record what it tested" "says why"
mkgate CEO-30 true deadbeef; KC --type fix --key CEO-30 --msg x --add f.cls --dry-run --repo "$R" >/dev/null 2>&1; assert_rc 1 $? "fingerprint of different code: refused"
mkgate CEO-30; echo "edited after the green run" >> "$R/f.cls"
out=$(KC --type fix --key CEO-30 --msg x --add f.cls --dry-run --repo "$R" 2>&1); assert_rc 1 $? "a tested file edited afterwards: refused"
assert_contains "$out" "did not run against what you are about to commit" "explains tested code != committed code"
git -C "$R" reset -q; mkgate CEO-30; echo "new" > "$R/new_untracked.cls"
KC --type fix --key CEO-30 --msg x --add f.cls --dry-run --repo "$R" >/dev/null 2>&1; assert_rc 1 $? "a new untracked file added after the green run: refused"
rm -f "$R/new_untracked.cls"; git -C "$R" reset -q; mkgate CEO-30
echo "generated/" >> "$R/.gitignore"
KC --type fix --key CEO-30 --msg x --add f.cls --dry-run --repo "$R" >/dev/null 2>&1; assert_rc 0 $? ".gitignore edits do not invalidate a green run"
git -C "$R" reset -q; rm -f "$R/.gitignore"; mkgate CEO-30
KC --type fix --key CEO-30 --msg x --add f.cls --dry-run --repo "$R" >/dev/null 2>&1; assert_rc 0 $? "gate computed for the current files: accepted"
python3 - "$S" "$R" <<'PY'
import sys; sys.path.insert(0, sys.argv[1]); import kiro_git as K
a = K.tree_fingerprint(sys.argv[2], "origin/master")
assert len(a) == 64 and a == K.tree_fingerprint(sys.argv[2], "origin/master"), "fingerprint must be stable"
PY
assert_rc 0 $? "fingerprint is a stable 64-hex hash"
git -C "$R" reset -q

echo "-- kiro-commit: commit + push"
mkgate CEO-30
out=$(KC --type fix --key CEO-30 --msg "Add guard" --add f.cls --repo "$R" 2>&1); rc=$?
assert_rc 0 $rc "commit and push succeed"; assert_contains "$out" "pushed feature/CEO-30" "pushed"
assert_contains "$out" "No merge request was opened" "no MR"
assert_eq "fix: CEO-30 Add guard" "$(git -C "$R" log -1 --format=%s)" "commit subject is exact"
assert_eq "$(git -C "$R" rev-parse HEAD)" "$(git -C "$T/bare.git" rev-parse feature/CEO-30)" "remote branch == local HEAD"
assert_eq "origin" "$(git -C "$R" config --get branch.feature/CEO-30.remote)" "upstream tracking set"
python3 -c "
import re,sys
sys.path.insert(0,'$S'); import kiro_git as K
assert re.fullmatch(K.commit_regex(), 'fix: CEO-30 Add guard')"; assert_rc 0 $? "committed message satisfies the registry regex"
assert_eq "$(git -C "$T/seed" rev-parse HEAD)" "$(git -C "$T/bare.git" rev-parse master)" "remote master is exactly what the seed last pushed (kiro-commit never touched it)"

echo "   --no-push"
echo more > "$R/g.cls"
mkgate CEO-30
out=$(KC --type chore --key CEO-30 --msg "Second" --add g.cls --no-push --repo "$R" 2>&1); assert_rc 0 $? "--no-push commits"
assert_contains "$out" "not pushed" "and says it did not push"
assert_eq "1" "$(git -C "$R" rev-list --count origin/feature/CEO-30..HEAD)" "commit is local only"

echo "   push rejected: never forced"
cat > "$T/bare.git/hooks/pre-receive" <<'EOF'
#!/bin/sh
echo "remote: GitLab: Commit message does not follow the pattern" >&2
exit 1
EOF
chmod +x "$T/bare.git/hooks/pre-receive"
echo more2 > "$R/h.cls"
mkgate CEO-30
before=$(git -C "$T/bare.git" rev-parse feature/CEO-30)
out=$(KC --type chore --key CEO-30 --msg "Third" --add h.cls --repo "$R" 2>&1); rc=$?
assert_rc 1 $rc "rejected push is a failure"
assert_contains "$out" "will not force-push" "says it will not force"
assert_contains "$out" "the push failed" "and that the commit stays local"
assert_eq "$before" "$(git -C "$T/bare.git" rev-parse feature/CEO-30)" "remote branch unchanged"
rm -f "$T/bare.git/hooks/pre-receive"

echo "   repo hooks are respected (no --no-verify)"
cat > "$R/.git/hooks/pre-commit" <<'EOF'
#!/bin/sh
echo "pre-commit: lint failed" >&2
exit 1
EOF
chmod +x "$R/.git/hooks/pre-commit"
echo more3 > "$R/i.cls"
mkgate CEO-30
out=$(KC --type chore --key CEO-30 --msg "Fourth" --add i.cls --no-push --repo "$R" 2>&1); assert_rc 1 $? "failing pre-commit hook blocks the commit"
assert_contains "$out" "do not use --no-verify" "and says it does not bypass it"
rm -f "$R/.git/hooks/pre-commit"; git -C "$R" reset -q; rm -f "$R/i.cls"

echo "-- regex: real-world messages, timeout, equivalence"
python3 - "$S" <<'PY'
import sys,time,re,random
sys.path.insert(0,sys.argv[1]); import kiro_git as K
good=["fix: CEO-2163 Remove lowercase new_request__c duplicate from git index","chore: CEO-2163 Move items to their proper homes",
      "minor(release): 2026.3.0 Release","feat(bod allocations)!: CEO-12 Rework allocation refresh","Merge branch 'a' into 'b'","Initial commit",
      "fix: CEO-1 first line\n\nbody paragraph\nmore body"]
bad=["fix CEO-2163 no colon","feat: no key here","Fix: CEO-1 capital type","wip","feat: ceo-1 lower case key","fix:CEO-1 no space","fix: CEO-1"]
for m in good:
    ok,why=K.regex_check(m); assert ok,(m,why)
for m in bad:
    ok,why=K.regex_check(m); assert not ok,m
# a very long message must still be fast (no catastrophic backtracking in this engine)
t=time.time(); ok,_=K.regex_check("fix: CEO-1 "+"word  \n "*40000); dt=time.time()-t
assert ok and dt<3,("slow",dt)
# the nested quantifier (.*\s*)* accepts exactly what [\s\S]* accepts
rx=K.commit_regex(); alt=rx.replace(r"(.*\s*)*",r"[\s\S]*")
assert alt!=rx
random.seed(7); alpha="ab \n\t\u2028é!#"
prefixes=["fix: CEO-1 ","feat(x y)!: AB-12 ","minor: 1.2.3 ","Merge ","Initial commit","Notes added by 'git notes add'","fix: CEO-1","wip ","fix:CEO-1 x"]
n=0
for _ in range(600):
    m=random.choice(prefixes)+"".join(random.choice(alpha) for _ in range(random.randint(0,40)))
    a=bool(re.fullmatch(rx,m)); b=bool(re.fullmatch(alt,m)); n+=1
    assert a==b,(repr(m),a,b)
print("equivalent on",n,"random messages; 40k-line message in %.2fs"%dt)
PY
assert_rc 0 $? "regex accepts/rejects as expected, is fast on huge input, and (.*\\s*)* == [\\s\\S]*"
python3 - "$S" "$T" <<'PY'
import sys; sys.path.insert(0,sys.argv[1]); import kiro_git as K, os
open(sys.argv[2]+"/commit-regex.txt","w").write("^(a+)+$")      # a catastrophic pattern
ok,why=K.regex_check("a"*40+"!",timeout=1)
assert not ok and "timed out" in why,(ok,why)
PY
assert_rc 0 $? "a pathological regex times out and fails closed"
cp "$HERE/../.kiro/commit-regex.txt" "$T/commit-regex.txt"

echo "-- git-gate hook"
gate() { python3 - "$1" "${2:-$R}" <<'PY' | python3 "$GATE" 2>"$T/err"
import json,sys
print(json.dumps({"hook_event_name":"preToolUse","cwd":sys.argv[2],"tool_name":"shell","tool_tags":["shell","@builtin"],"tool_input":{"command":sys.argv[1]}}))
PY
RC=${PIPESTATUS[1]}; ERR=$(cat "$T/err"); }
for ok in "git status" "git diff HEAD" "git log --oneline -5" "git fetch origin" "git add -A" "git add src/a.cls" "git restore --staged f" \
          "git switch feature/CEO-1" "git checkout feature/CEO-1" "git branch --list" "git branch -a" "git show HEAD" "git rev-parse HEAD" \
          "git diff --stat | head" "kiro-commit --type fix --key CEO-1 --msg x" "kiro-branch start CEO-1" "ls -la" \
          "git stash" "git stash push -m x" "git stash pop" "git stash list" "git stash drop" "git stash clear" \
          "git reset" "git reset --soft HEAD~1" "git reset --hard" "git reset --hard HEAD~1" "git reset --keep HEAD" \
          "git clean -fd" "git clean -f" "git restore ." "git checkout -- ." "git checkout -f master" "git switch -f master" \
          "git switch --discard-changes master" "git worktree add ../wt feature/CEO-1" "git worktree remove x" "git worktree prune"; do
  gate "$ok"; assert_rc 0 $RC "allowed in project repo: $ok"
done
for bad in "git commit -m x" "git commit --amend" "git push" "git push origin feature/CEO-1" "git push --force" "git push -f" "git push origin +feature/CEO-1" \
           "git rebase origin/master" "git merge origin/master" "git pull" "git cherry-pick abc" "git branch -D feature/CEO-1" "git checkout -B master" \
           "git tag -d v1" "git update-ref -d refs/heads/x" "glab mr create" "glab mr merge 12" "gh pr create" "git commit-tree HEAD^{tree} -m x"; do
  gate "$bad"; assert_rc 2 $RC "blocked in project repo: $bad"
done
gate "git commit -m x"; assert_contains "$ERR" "kiro-commit" "commit block points to kiro-commit"
gate "git merge x"; assert_contains "$ERR" "kiro-branch sync" "merge block points to kiro-branch sync"
gate "git push --force"; assert_contains "$ERR" "Never force-push" "force-push block says never"
echo "   hidden forms"
gate "git status && git commit -m x"; assert_rc 2 $RC "commit chained after a read"
gate "echo hi | git commit -F -"; assert_rc 2 $RC "commit after a pipe"
gate $'git status\ngit push'; assert_rc 2 $RC "push after a real newline"
gate "bash -c 'git push'"; assert_rc 2 $RC "push inside bash -c"
gate "sh -c \"git commit -m x\""; assert_rc 2 $RC "commit inside sh -c"
gate 'eval "git push"'; assert_rc 2 $RC "push inside eval"
gate "FOO=1 git push"; assert_rc 2 $RC "env-prefixed push"
gate "/usr/bin/git commit -m x"; assert_rc 2 $RC "path-qualified git"
gate "git -c core.hooksPath=/dev/null commit -m x"; assert_rc 2 $RC "git -c ... commit"
gate "git -C $R push"; assert_rc 2 $RC "git -C <project repo> push (from anywhere)" 
gate "git -C $R push" "$OTHER"; assert_rc 2 $RC "git -C <project repo> push even when cwd is an exempt repo"
gate "cd $R && git commit -m x" "$OTHER"; assert_rc 2 $RC "cd <project repo> && git commit"
gate "git commit -m 'unbalanced"; assert_rc 2 $RC "unparseable git command"
echo "   bypasses through git itself"
git -C "$R" config alias.ci commit; git -C "$R" config alias.pu "push"; git -C "$R" config alias.sh '!echo hi'; git -C "$R" config alias.lg "log --oneline"
gate "git ci -m x"; assert_rc 2 $RC "alias.ci = commit is judged as a commit"
gate "git pu origin feature/CEO-1"; assert_rc 2 $RC "alias.pu = push is judged as a push"
gate "git sh"; assert_rc 2 $RC "a shell alias (!cmd) cannot be verified, so it is blocked"
gate "git lg"; assert_rc 0 $RC "a harmless alias (log --oneline) still works"
gate "git config alias.zz commit"; assert_rc 2 $RC "defining an alias in a project repo is blocked"
gate "git config core.hooksPath /dev/null"; assert_rc 2 $RC "changing hooksPath is blocked"
gate "git config --unset alias.ci"; assert_rc 2 $RC "even config edits that look like cleanup are blocked"
gate "git config --get remote.origin.url"; assert_rc 0 $RC "reading config is fine"
gate "git config --list"; assert_rc 0 $RC "git config --list is fine"
gate "git -c alias.x=commit x -m y"; assert_rc 2 $RC "inline -c alias is blocked"
gate "git -c user.name=x status"; assert_rc 0 $RC "other inline -c settings are fine"
gate "GIT_DIR=$R/.git git commit -m x" "$OTHER"; assert_rc 2 $RC "GIT_DIR=<project repo> from an exempt cwd is still the project repo"
gate "GIT_DIR=$R/.git GIT_WORK_TREE=$R git push" "$OTHER"; assert_rc 2 $RC "GIT_DIR + GIT_WORK_TREE push"
gate "git --git-dir=$R/.git commit -m x" "$OTHER"; assert_rc 2 $RC "--git-dir=<project repo> glued form is parsed as the repo"
gate "git --work-tree=$R push" "$OTHER"; assert_rc 2 $RC "--work-tree=<project repo> glued form is parsed as the repo"
git -C "$R" config --unset alias.ci; git -C "$R" config --unset alias.pu; git -C "$R" config --unset alias.sh; git -C "$R" config --unset alias.lg

echo "   exempt and other cases"
gate "git commit -m x" "$OTHER"; assert_rc 0 $RC "dotfiles-style repo is exempt: git commit"
gate "git push" "$OTHER"; assert_rc 0 $RC "dotfiles-style repo is exempt: git push"
gate "git -C $OTHER commit -m x" "$R"; assert_rc 0 $RC "git -C <exempt repo> commit works even when cwd is a project repo"
gate "git commit -m x" "$HOME/dev-env"; assert_rc 0 $RC "the real ~/dev-env repo is exempt"
gate "git commit -m x" "$R/sub/dir"; assert_rc 2 $RC "subdirectory of a project repo is gated"
python3 "$GATE" <<< '{"hook_event_name":"preToolUse","tool_name":"write","tool_tags":["write"],"tool_input":{"path":"/tmp/x"}}'; assert_rc 0 $? "non-shell tool ignored"
python3 "$GATE" <<< 'garbage' 2>/dev/null; assert_rc 2 $? "garbage event fails closed"
KIRO_PROJECTS=/nonexistent gate "git commit -m x"; assert_rc 2 $RC "unreadable registry fails closed (treated as gated)"
KIRO_PROJECTS=/nonexistent gate "git status"; assert_rc 0 $RC "...but plain reads still pass"

finish
