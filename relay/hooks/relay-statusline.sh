#!/usr/bin/env bash
# relay-statusline — live context meter for the Claude Code status line.
#
# Reads the statusLine JSON on stdin and prints ONE line:
#   ctx 132.7k / 1.0M (13%)            normal
#   ctx 268.0k / 1.0M (27%) · /relay?  at/over the relay nudge threshold
#
# Shares token math + formatting with relay-watch via relay-lib.sh, so the
# meter and the nudge always agree on the number. Read-only; never blocks.
#
# TUNABLES (env, or hardcode in the settings.json statusLine.command)
#   RELAY_WINDOW     context window in tokens   (default 1000000)
#   RELAY_THRESHOLD  handoff-due hint at/above  (default 250000)

# Shared token math + formatting AND the Claude-config-dir resolver. Source first so we
# can resolve the active config dir from the transcript before reading its relay.conf.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/relay-lib.sh"

payload="$(cat)"
transcript="$(printf '%s' "$payload" | jq -r '.transcript_path // empty' 2>/dev/null)"
CLAUDE_DIR="$(relay_claude_dir "$transcript")"

# install-time config (shared with relay-watch so the meter and the nudge always use the
# same threshold/window), read from the resolved Claude config dir.
CONF="${RELAY_CONF:-$CLAUDE_DIR/relay/relay.conf}"
[ -f "$CONF" ] && . "$CONF"
WINDOW="${RELAY_WINDOW:-1000000}"
THRESHOLD="${RELAY_THRESHOLD:-250000}"

tokens="$(relay_tokens "$transcript")"
pct="$(LC_NUMERIC=C awk -v t="$tokens" -v w="$WINDOW" 'BEGIN{ if (w>0) printf "%.0f", (t/w)*100; else printf "0" }')"

hint=""
[ "$tokens" -ge "$THRESHOLD" ] 2>/dev/null && hint=" · /relay?"
printf 'ctx %s / %s (%s%%)%s' "$(relay_human "$tokens")" "$(relay_human "$WINDOW")" "$pct" "$hint"
