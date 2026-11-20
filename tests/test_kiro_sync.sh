#!/usr/bin/env bash
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/lib.sh"
SYNC="$HERE/../.local/scripts/kiro-sync"

T=$(mktmp); trap 'rm -rf "$T"' EXIT
export KIRO_SRC="$T/src" KIRO_DEST="$T/dest"
mkdir -p "$KIRO_SRC/steering" "$KIRO_SRC/agents" "$KIRO_SRC/settings" "$KIRO_DEST/settings" "$KIRO_DEST/sessions" "$KIRO_DEST/steering"
echo "v1" > "$KIRO_SRC/steering/a.md"
echo '{}' > "$KIRO_SRC/agents/x.json"
echo '{"mcpServers":{}}' > "$KIRO_SRC/settings/mcp.json"
echo "LOCKED" > "$KIRO_SRC/LOCKED.md"
# app-owned + unmanaged files already in dest
echo 'APPCLI' > "$KIRO_DEST/settings/cli.json"
echo 'FEED' > "$KIRO_DEST/settings/feed_state.json"
echo 'SESSION' > "$KIRO_DEST/sessions/s1.json"
echo 'stale' > "$KIRO_DEST/steering/removed.md"
# a source file with the same name as an app-owned file must not clobber it
echo 'SRC-CLI' > "$KIRO_SRC/settings/cli.json"

out=$(bash "$SYNC" --dry 2>&1)
assert_contains "$out" "DRY RUN" "dry run announces itself"
assert_no_file "$KIRO_DEST/steering/a.md" "dry run copies nothing"

bash "$SYNC" >/dev/null 2>&1
assert_rc 0 $? "sync exits 0"
assert_eq "v1" "$(cat "$KIRO_DEST/steering/a.md")" "steering file deployed"
assert_file "$KIRO_DEST/agents/x.json" "agent deployed"
assert_file "$KIRO_DEST/settings/mcp.json" "mcp.json deployed"
assert_file "$KIRO_DEST/LOCKED.md" "top-level file deployed"
assert_eq "APPCLI" "$(cat "$KIRO_DEST/settings/cli.json")" "app-owned cli.json untouched"
assert_eq "FEED" "$(cat "$KIRO_DEST/settings/feed_state.json")" "app-owned feed_state untouched"
assert_eq "SESSION" "$(cat "$KIRO_DEST/sessions/s1.json")" "unmanaged sessions dir untouched"
assert_file "$KIRO_DEST/steering/removed.md" "default sync never deletes"

echo "v2" > "$KIRO_SRC/steering/a.md"
bash "$SYNC" >/dev/null 2>&1
assert_eq "v2" "$(cat "$KIRO_DEST/steering/a.md")" "updated source propagates"

bash "$SYNC" --prune >/dev/null 2>&1
assert_no_file "$KIRO_DEST/steering/removed.md" "--prune removes files gone from source"
assert_eq "APPCLI" "$(cat "$KIRO_DEST/settings/cli.json")" "--prune still spares cli.json"
assert_eq "SESSION" "$(cat "$KIRO_DEST/sessions/s1.json")" "--prune still spares sessions"

# Kiro writes <agent>.json.bak when it auto-upgrades an agent, and ships agent_config.json.example. Neither is ours to delete.
echo '{}' > "$KIRO_DEST/agents/x.json.bak"; echo '{}' > "$KIRO_DEST/agents/x.json.bak.1"; echo '{}' > "$KIRO_DEST/agents/agent_config.json.example"
bash "$SYNC" --prune >/dev/null 2>&1
assert_file "$KIRO_DEST/agents/x.json.bak" "--prune spares Kiro's agent backup (.bak)"
assert_file "$KIRO_DEST/agents/x.json.bak.1" "--prune spares numbered backups (.bak.1)"
assert_file "$KIRO_DEST/agents/agent_config.json.example" "--prune spares agent_config.json.example"
echo '{}' > "$KIRO_SRC/agents/y.json"; echo '{}' > "$KIRO_SRC/agents/y.json.bak"; bash "$SYNC" >/dev/null 2>&1
assert_no_file "$KIRO_DEST/agents/y.json.bak" "a .bak in the source is never deployed"
rm -f "$KIRO_SRC/agents/y.json" "$KIRO_SRC/agents/y.json.bak"

bash "$SYNC" --bogus >/dev/null 2>&1
assert_rc 2 $? "unknown flag rejected"

finish
