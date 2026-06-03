#!/usr/bin/env bash
# Install the relay-dream skill into ~/.claude (symlink).
# Depends on the 'relay' skill: it uses ~/.claude/hooks/relay-path.sh and reads the
# handoff archive that relay produces. Install relay first.
# Targets $CLAUDE_CONFIG_DIR if set, else ~/.claude; CLAUDE_DIR=/path overrides. Skills load immediately (no restart).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLAUDE_DIR="${CLAUDE_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}}"
SKILLS_DIR="$CLAUDE_DIR/skills"

mkdir -p "$SKILLS_DIR"
ln -sfn "$HERE/skills/relay-dream" "$SKILLS_DIR/relay-dream"
echo "✓ relay-dream installed ($SKILLS_DIR/relay-dream -> $HERE/skills/relay-dream)"

if [ ! -e "$CLAUDE_DIR/hooks/relay-path.sh" ]; then
  echo "  ! relay-path.sh not found — install the 'relay' skill first; relay-dream depends on it."
fi
echo "  Skills load immediately; no restart needed. Invoke with /relay-dream."
