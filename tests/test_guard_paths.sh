#!/usr/bin/env bash
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib.sh"
GUARD="$HERE/../.kiro/hooks/guard-paths.py"

T=$(mktmp); trap 'rm -rf "$T"' EXIT
REAL_HOME="$HOME"
mkdir -p "$T/home/.kiro/hooks" "$T/home/dev-env/.kiro/hooks" "$T/home/.kiro/steering" "$T/other"
export HOME="$T/home" KIRO_LOCK_DIR="$T/locks" KIRO_ROOTS="$T/home/dev-env/.kiro:$T/home/.kiro"
export KIRO_LOCKED_MANIFEST="$T/LOCKED.md"
cat > "$KIRO_LOCKED_MANIFEST" <<EOF
## [locked] Edits need a grant
- \`hooks/**\` : hooks
- \`steering/safety.md\` : safety
- \`LOCKED.md\` : this
- \`~/dev-env/.local/scripts/kiro-*\` : scripts
## [secret] Never
- \`~/dev-env/.zshrc.local\` : creds
## Not locked
- \`steering/sf-base.md\` : prose mention must be ignored
EOF

run() { printf '%s' "$1" | python3 "$GUARD" 2>"$T/err"; RC=$?; ERR=$(cat "$T/err"); }
w() { printf '{"hook_event_name":"preToolUse","tool_name":"write","tool_tags":["write","@builtin"],"tool_input":{"command":"create","path":"%s","content":"x"}}' "$1"; }
r() { printf '{"hook_event_name":"preToolUse","tool_name":"read","tool_tags":["read","@builtin"],"tool_input":{"operations":[{"mode":"Line","path":"%s"}]}}' "$1"; }
sh() { python3 -c 'import json,sys;print(json.dumps({"hook_event_name":"preToolUse","tool_name":"shell","tool_tags":["shell","@builtin"],"tool_input":{"command":sys.argv[1]}}))' "$1"; }

echo "-- write tool"
run "$(w "$HOME/dev-env/.kiro/hooks/guard-paths.py")"; assert_rc 2 $RC "write to locked hook (source) blocked"
assert_contains "$ERR" "kiro-unlock" "block message tells how to get a grant"
run "$(w "$HOME/.kiro/steering/safety.md")"; assert_rc 2 $RC "write to locked safety.md (deployed copy) blocked"
run "$(w "$HOME/dev-env/.kiro/LOCKED.md")"; assert_rc 2 $RC "write to LOCKED.md blocked"
run "$(w "$HOME/dev-env/.kiro/steering/sf-base.md")"; assert_rc 0 $RC "write to free sf-base.md allowed"
run "$(w "$T/other/anything.txt")"; assert_rc 0 $RC "write outside .kiro allowed"
run "$(w "$HOME/dev-env/.local/scripts/kiro-sync")"; assert_rc 2 $RC "absolute-path glob entry (kiro-*) blocked"
run "$(w "$HOME/dev-env/.local/scripts/jira-other")"; assert_rc 0 $RC "non-matching script allowed"
run "$(w "$HOME/dev-env/.kiro/hooks/../steering/sf-base.md")"; assert_rc 0 $RC ".. is resolved before matching (free file)"
run "$(w "$HOME/dev-env/.kiro/steering/../hooks/x.py")"; assert_rc 2 $RC ".. is resolved before matching (locked file)"
ln -s "$HOME/dev-env/.kiro/hooks" "$T/other/sneaky"
run "$(w "$T/other/sneaky/new.py")"; assert_rc 2 $RC "symlink into locked dir resolved and blocked"

echo "-- secret paths"
run "$(r "$HOME/dev-env/.zshrc.local")"; assert_rc 2 $RC "READ of .zshrc.local blocked"
run "$(w "$HOME/dev-env/.zshrc.local")"; assert_rc 2 $RC "write of .zshrc.local blocked"
bash "$HERE/../.local/scripts/kiro-unlock" "$HOME/dev-env/.zshrc.local" >"$T/out" 2>&1; assert_rc 1 $? "kiro-unlock refuses a secret path"
run "$(r "$HOME/dev-env/.kiro/hooks/guard-paths.py")"; assert_rc 0 $RC "READ of a locked file is allowed"

echo "-- shell tool"
run "$(sh "echo x > $HOME/.kiro/hooks/a.sh")"; assert_rc 2 $RC "redirect into locked path blocked"
run "$(sh "sed -i '' 's/a/b/' $HOME/.kiro/steering/safety.md")"; assert_rc 2 $RC "sed -i on locked file blocked"
run "$(sh "tee $HOME/.kiro/steering/safety.md < /dev/null")"; assert_rc 2 $RC "tee to locked file blocked"
run "$(sh "mv /tmp/x \$HOME/.kiro/hooks/x")"; assert_rc 2 $RC "mv onto locked path via \$HOME blocked"
run "$(sh "cat $HOME/.kiro/steering/safety.md")"; assert_rc 0 $RC "cat of locked file allowed"
run "$(sh "grep -n foo $HOME/.kiro/hooks/guard-paths.py")"; assert_rc 0 $RC "grep of locked file allowed"
run "$(sh "echo x > $T/other/ok.txt")"; assert_rc 0 $RC "redirect to unrelated path allowed"
run "$(sh "cat $HOME/dev-env/.zshrc.local")"; assert_rc 2 $RC "cat .zshrc.local blocked"
run "$(sh "source ~/dev-env/.zshrc.local && jira sprint")"; assert_rc 2 $RC "sourcing .zshrc.local blocked"
run "$(sh "kiro-unlock $HOME/.kiro/hooks/x")"; assert_rc 2 $RC "agent cannot run kiro-unlock"
run "$(sh "ls $HOME/.kiro-locks")"; assert_rc 2 $RC "agent cannot poke the grant dir"
run "$(sh "python3 $HOME/.kiro/hooks/guard-paths.py --unlock $HOME/.kiro/hooks/x")"; assert_rc 2 $RC "agent cannot call guard CLI mode"
run "$(sh "git status")"; assert_rc 0 $RC "plain shell command allowed"
for c in "kiro-cli settings chat.disableInheritingDefaultResources true" "kiro settings hooks.showStatus false" "kiro-cli mcp add --name x" "kiro-cli agent create --name x" "kiro-cli login" "kiro-cli logout"; do
  run "$(sh "$c")"; assert_rc 2 $RC "agent cannot run: $c"
done
for c in "kiro-cli agent validate --path x.json" "kiro-cli agent list" "kiro-cli --version" "kiro-cli chat --help"; do
  run "$(sh "$c")"; assert_rc 0 $RC "agent may run: $c"
done
run "$(sh "sf-loop reset CEO-1")"; assert_rc 2 $RC "agent cannot reset its own sf-loop cap"
run "$(sh "sf-loop status CEO-1")"; assert_rc 0 $RC "agent may read the loop status"

echo "-- Kiro v3 event shapes (captured from a real v3 session: no tool_tags, v3 tool names, PascalCase event)"
# Events are built in Python, never by quoting JSON in shell, so a malformed event can't make a "block" pass for the wrong reason.
v3() {  # TOOL key=value ...   (values are literal strings; path-like values use the variables below)
  python3 - "$@" <<'PY'
import json,sys
tool=sys.argv[1]; inp={}
for kv in sys.argv[2:]:
    k,v=kv.split("=",1); inp[k]=v
if "offset" in inp: inp["offset"]=int(inp["offset"])
print(json.dumps({"hook_event_name":"PreToolUse","cwd":"/tmp","session_id":"sess_x","tool_name":tool,"tool_input":inp}))
PY
}
LP="$HOME/dev-env/.kiro/hooks/x.py"; SP="$HOME/dev-env/.zshrc.local"; FP="$T/other/free.txt"
blocked() { run "$1"; assert_rc 2 $RC "$2"; assert_not_contains "$ERR" "unparseable" "   (and it was the guard's decision, not a parse failure)"; }
blocked "$(v3 fs_write path="$LP" text=x)"                        "v3 fs_write to a locked file blocked"
assert_contains "$ERR" "kiro-unlock" "...with the way to get approval"
blocked "$(v3 fs_append path="$LP" text=x)"                       "v3 fs_append to a locked file blocked"
blocked "$(v3 str_replace path="$LP" oldStr=a newStr=b)"          "v3 str_replace on a locked file blocked"
blocked "$(v3 delete_file targetFile="$LP")"                      "v3 delete_file on a locked file blocked"
blocked "$(v3 read_file path="$SP" offset=0 limit=5)"             "v3 read_file of a secret blocked"
blocked "$(v3 grep_search query=x includePattern="$SP")"          "v3 grep_search aimed at a secret path blocked"
blocked "$(v3 list_directory path="$SP")"                         "v3 list_directory on a secret path blocked"
blocked "$(v3 createHook id=h name=h trigger=PreToolUse actionType=runCommand command=id)" "v3 createHook (registers commands outside every gate) blocked"
blocked "$(v3 execute_bash command="echo x > $HOME/.kiro/hooks/a.sh" cwd=/tmp)" "v3 execute_bash redirect into a locked path blocked"
blocked "$(v3 execute_bash command="cat $SP" cwd=/tmp)"           "v3 execute_bash cat of a secret blocked"
blocked "$(v3 some_new_tool path="$LP")"                          "an unknown future tool carrying a locked path is treated as a write and blocked"
run "$(v3 read_file path="$LP")";                                 assert_rc 0 $RC "v3 read_file of a locked (non-secret) file allowed"
run "$(v3 fs_write path="$FP" text=x)";                           assert_rc 0 $RC "v3 fs_write to a free path allowed"
run "$(v3 grep_search query=foo includePattern='**/*.cls')";      assert_rc 0 $RC "v3 grep_search with a relative glob allowed"
run "$(v3 file_search query='*.cls')";                            assert_rc 0 $RC "v3 file_search without a path allowed"
run "$(v3 execute_bash command='git status' cwd=/tmp)";           assert_rc 0 $RC "v3 execute_bash plain command allowed"
run "$(v3 some_new_tool query=hello)";                            assert_rc 0 $RC "an unknown tool with no path is not this guard's business"
bash "$HERE/../.local/scripts/kiro-unlock" "$LP" >/dev/null 2>&1
run "$(v3 fs_write path="$LP" text=x)";                           assert_rc 0 $RC "v3: a kiro-unlock grant lets exactly one edit through"
run "$(v3 fs_write path="$LP" text=x)";                           assert_rc 2 $RC "v3: and only one"
bash "$HERE/../.local/scripts/kiro-unlock" --clear >/dev/null 2>&1

echo "-- same call, both engines, same verdict"
v2() {  # KIND(write|read) PATH   -> the v2 event shape for that file operation
  python3 - "$@" <<'PY'
import json,sys
kind,path=sys.argv[1:3]
if kind=="write": ev={"tool_name":"fs_write","tool_tags":["write","@builtin"],"tool_input":{"command":"create","path":path,"content":"x"}}
else:             ev={"tool_name":"fs_read","tool_tags":["read","@builtin"],"tool_input":{"operations":[{"mode":"Line","path":path}]}}
ev["hook_event_name"]="preToolUse"; print(json.dumps(ev))
PY
}
run "$(v3 fs_write path="$LP" text=x)"; a=$RC;   run "$(v2 write "$LP")"; b=$RC; assert_eq "$a" "$b" "locked write: v3 (rc $a) == v2 (rc $b)"
run "$(v3 read_file path="$SP")"; a=$RC;         run "$(v2 read "$SP")"; b=$RC;  assert_eq "$a" "$b" "secret read: v3 (rc $a) == v2 (rc $b)"
run "$(v3 fs_write path="$FP" text=x)"; a=$RC;   run "$(v2 write "$FP")"; b=$RC; assert_eq "$a" "$b" "free write: v3 (rc $a) == v2 (rc $b)"
assert_eq "0" "$b" "   (and that verdict is allow)"

echo "-- grants"
P="$HOME/.kiro/steering/safety.md"
bash "$HERE/../.local/scripts/kiro-unlock" "$P" >"$T/out" 2>&1; assert_rc 0 $? "kiro-unlock grants a locked path"
run "$(w "$P")"; assert_rc 0 $RC "first edit after grant allowed"
run "$(w "$P")"; assert_rc 2 $RC "grant is single-use: second edit blocked"
bash "$HERE/../.local/scripts/kiro-unlock" "$P" --uses 2 >/dev/null 2>&1
run "$(w "$P")"; assert_rc 0 $RC "--uses 2: first"
run "$(w "$P")"; assert_rc 0 $RC "--uses 2: second"
run "$(w "$P")"; assert_rc 2 $RC "--uses 2: third blocked"
bash "$HERE/../.local/scripts/kiro-unlock" "$P" >/dev/null 2>&1
run "$(w "$HOME/.kiro/hooks/other.py")"; assert_rc 2 $RC "a grant for one path does not unlock another"
# expiry: write an already-expired grant
python3 - <<PY
import json,os,hashlib,time
p=os.path.realpath("$P"); d="$KIRO_LOCK_DIR"
f=os.path.join(d,hashlib.sha256(p.encode()).hexdigest()[:32]+".json")
json.dump({"path":p,"uses":5,"expires":time.time()-5},open(f,"w"))
PY
run "$(w "$P")"; assert_rc 2 $RC "expired grant does not work"
bash "$HERE/../.local/scripts/kiro-unlock" --clear >/dev/null 2>&1

echo "-- other tools and failure modes"
run '{"hook_event_name":"preToolUse","tool_name":"@GitLab/get_issue","tool_tags":["@GitLab/get_issue","@GitLab","@mcp"],"tool_input":{"id":1}}'; assert_rc 0 $RC "MCP tool ignored"
run 'not json'; assert_rc 2 $RC "garbage event fails closed"
KIRO_LOCKED_MANIFEST="$T/missing.md" run "$(w "$T/other/a")"; assert_rc 2 $RC "missing manifest fails closed"
run '{"hook_event_name":"preToolUse","tool_name":"code","tool_tags":["read","write"],"tool_input":{"operation":"pattern_rewrite","file_path":"'"$HOME"'/.kiro/hooks/x.js","pattern":"a","replacement":"b"}}'
assert_rc 2 $RC "code tool (write group) with file_path to locked path blocked"

echo "-- real manifest"
unset KIRO_LOCKED_MANIFEST KIRO_ROOTS KIRO_LOCK_DIR
export HOME="$REAL_HOME"
run "$(w "$HOME/dev-env/.kiro/hooks/guard-paths.py")"; assert_rc 2 $RC "real manifest: hook file locked"
run "$(w "$HOME/dev-env/.kiro/settings/mcp.json")"; assert_rc 2 $RC "real manifest: mcp.json locked"
run "$(w "$HOME/Projects/comm-org/.git/hooks/pre-commit")"; assert_rc 2 $RC "real manifest: agent cannot write a git hook in a project repo"
run "$(w "$HOME/Projects/emp-org/.git/config")"; assert_rc 2 $RC "real manifest: nor .git/config"
run "$(w "$HOME/Projects/comm-org/unpackaged/main/default/classes/BOD_Foo.cls")"; assert_rc 0 $RC "real manifest: agent may write project source"
run "$(w "$HOME/dev-env/.kiro/agents/sf-agent.json")"; assert_rc 2 $RC "real manifest: agent json locked"
run "$(w "$HOME/dev-env/.kiro/steering/sf-base.md")"; assert_rc 0 $RC "real manifest: sf-base.md free"
run "$(w "$HOME/dev-env/.kiro/skills/bod/SKILL.md")"; assert_rc 0 $RC "real manifest: skills free"
run "$(r "$HOME/dev-env/.zshrc.local")"; assert_rc 2 $RC "real manifest: .zshrc.local secret"
for f in gate.json posted.json loop.json loop-latest.json loop-2/tests.json shots/manifest.json; do
  run "$(w "$HOME/story-runs/CEO-1/$f")"; assert_rc 2 $RC "real manifest: agent cannot write ~/story-runs/CEO-1/$f"
done
run "$(sh "echo '{\"passed\": true}' > $HOME/story-runs/CEO-1/gate.json")"; assert_rc 2 $RC "real manifest: shell redirect into gate.json blocked"
for f in acs.json steps.json evidence-comment.md shots/CEO-1-AC1-x.png; do
  run "$(w "$HOME/story-runs/CEO-1/$f")"; assert_rc 0 $RC "real manifest: agent may write ~/story-runs/CEO-1/$f"
done
run "$(sh "cat $HOME/story-runs/CEO-1/gate.json")"; assert_rc 0 $RC "real manifest: agent may read the gate file"

finish
