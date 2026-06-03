#!/usr/bin/env bash
# Install the relay bundle into ~/.claude — SYMLINK based, so this repo stays the
# single source of truth (edit a file here and it is instantly live).
#
# Symlinks the relay skill + its five hooks into ~/.claude, then wires settings.json
# (statusLine + UserPromptSubmit + SessionStart) idempotently, backing it up first.
# Re-runnable. Targets $CLAUDE_CONFIG_DIR if set, else ~/.claude; CLAUDE_DIR=/path overrides (handy for testing).
#
# Requires: bash, jq. The hooks + status line go live on the next FULL Claude Code
# start (config snapshots at launch); the skill itself is invocable immediately.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLAUDE_DIR="${CLAUDE_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}}"
SKILLS_DIR="$CLAUDE_DIR/skills"
HOOKS_DIR="$CLAUDE_DIR/hooks"
SETTINGS="$CLAUDE_DIR/settings.json"

command -v jq >/dev/null || { echo "error: jq is required (brew install jq / apt-get install jq)" >&2; exit 1; }
mkdir -p "$SKILLS_DIR" "$HOOKS_DIR"

echo "› symlink skill"
ln -sfn "$HERE/skills/relay" "$SKILLS_DIR/relay"
echo "  $SKILLS_DIR/relay -> $HERE/skills/relay"

echo "› symlink hooks"
for h in relay-watch relay-session-start relay-statusline relay-path relay-lib; do
  ln -sfn "$HERE/hooks/$h.sh" "$HOOKS_DIR/$h.sh"
  echo "  $HOOKS_DIR/$h.sh"
done

echo "› context-nudge threshold (install-time only)"
# Precedence: env RELAY_THRESHOLD > interactive choice > default 250000. Written to a
# conf that BOTH relay-watch and relay-statusline source, so the meter and the nudge agree.
TH="${RELAY_THRESHOLD:-}"
if [ -z "$TH" ]; then
  if [ -t 0 ]; then
    echo "  Nudge for a /relay handoff when context reaches how many tokens? (window ~1,000,000)"
    echo "    1) 200000     2) 250000 (default)     3) 300000     4) custom"
    printf "  Selection [2]: "; read -r choice
    case "$choice" in
      1) TH=200000 ;; 3) TH=300000 ;;
      4) printf "  Custom threshold (integer tokens): "; read -r TH ;;
      *) TH=250000 ;;
    esac
  else
    TH=250000
  fi
fi
case "$TH" in ''|*[!0-9]*) echo "  ! '$TH' is not an integer — using 250000"; TH=250000 ;; esac
mkdir -p "$CLAUDE_DIR/relay"
printf 'RELAY_THRESHOLD=%s\n' "$TH" > "$CLAUDE_DIR/relay/relay.conf"
echo "  threshold = $TH tokens  ->  $CLAUDE_DIR/relay/relay.conf"

echo "› wire settings.json (backup first)"
[ -f "$SETTINGS" ] || echo '{}' > "$SETTINGS"
cp "$SETTINGS" "$SETTINGS.bak.$(date +%Y%m%d-%H%M%S)"

STATUSLINE="$HOOKS_DIR/relay-statusline.sh"
WATCH="$HOOKS_DIR/relay-watch.sh"
SESSIONSTART="$HOOKS_DIR/relay-session-start.sh"

jq \
  --arg statusline "$STATUSLINE" \
  --arg watch "$WATCH" \
  --arg sessionstart "$SESSIONSTART" '
  # status line: set only if absent/empty or already ours — never clobber a different one
  (if (.statusLine.command // "") == "" or (.statusLine.command // "") == $statusline
   then .statusLine = {type:"command", command:$statusline, padding:0} else . end)
  | .hooks //= {}
  | .hooks.UserPromptSubmit //= []
  | .hooks.SessionStart //= []
  | (if any(.hooks.UserPromptSubmit[]?.hooks[]?; .command == $watch) then .
     else .hooks.UserPromptSubmit += [{hooks:[{type:"command", command:$watch}]}] end)
  | (if any(.hooks.SessionStart[]?.hooks[]?; .command == $sessionstart) then .
     else .hooks.SessionStart += [{hooks:[{type:"command", command:$sessionstart}]}] end)
' "$SETTINGS" > "$SETTINGS.tmp"

jq empty "$SETTINGS.tmp" && mv "$SETTINGS.tmp" "$SETTINGS"

if [ "$(jq -r '.statusLine.command // ""' "$SETTINGS")" != "$STATUSLINE" ]; then
  echo "  ! a different statusLine is already set — left it untouched."
  echo "    To use the relay meter (terminal CLI only), set .statusLine.command = $STATUSLINE"
fi

echo "✓ relay installed. Restart Claude Code for the hooks + status line to go live."
echo "  Kill-switch: 'touch $CLAUDE_DIR/relay-watch.off' to disable the nudge (instant)."
echo "  Threshold: $CLAUDE_DIR/relay/relay.conf (re-run the installer to change it)."
echo "  Resume window: RELAY_RESUME_WINDOW (default 1800s) — how fresh a handoff must be to auto-resume."
