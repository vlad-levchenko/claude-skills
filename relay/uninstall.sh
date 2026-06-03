#!/usr/bin/env bash
# Uninstall the relay bundle: remove the symlinks and unwire settings.json.
# Leaves your handoffs (~/.claude/handoffs) and auto-memory untouched.
# Targets $CLAUDE_CONFIG_DIR if set, else ~/.claude; CLAUDE_DIR=/path overrides. Requires bash, jq.
set -euo pipefail

CLAUDE_DIR="${CLAUDE_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}}"
SKILLS_DIR="$CLAUDE_DIR/skills"
HOOKS_DIR="$CLAUDE_DIR/hooks"
SETTINGS="$CLAUDE_DIR/settings.json"

command -v jq >/dev/null || { echo "error: jq is required" >&2; exit 1; }

echo "› remove symlinks"
rm -f "$SKILLS_DIR/relay"
for h in relay-watch relay-session-start relay-statusline relay-path relay-lib; do
  rm -f "$HOOKS_DIR/$h.sh"
done

if [ -f "$SETTINGS" ]; then
  echo "› unwire settings.json (backup first)"
  cp "$SETTINGS" "$SETTINGS.bak.$(date +%Y%m%d-%H%M%S)"
  jq '
    (if ((.statusLine.command // "") | test("relay-statusline\\.sh$")) then del(.statusLine) else . end)
    | (if .hooks.UserPromptSubmit then
         .hooks.UserPromptSubmit |= map(select((any(.hooks[]?; (.command // "") | test("relay-watch\\.sh$"))) | not))
       else . end)
    | (if .hooks.SessionStart then
         .hooks.SessionStart |= map(select((any(.hooks[]?; (.command // "") | test("relay-session-start\\.sh$"))) | not))
       else . end)
  ' "$SETTINGS" > "$SETTINGS.tmp"
  jq empty "$SETTINGS.tmp" && mv "$SETTINGS.tmp" "$SETTINGS"
fi

echo "✓ relay uninstalled. Restart Claude Code. (handoffs + memory left in place)"
