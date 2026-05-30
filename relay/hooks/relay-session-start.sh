#!/usr/bin/env bash
# relay-session-start — auto-resume a relay handoff on session start (SessionStart hook).
#
# We want /clear (an in-session rotation) to auto-resume the handoff, but a cold launch
# to stay a CLEAN session. The platform gives us no reliable way to tell those apart —
# on some builds/surfaces /clear reports source="startup", identical to a cold launch.
# So instead of gating on source, we gate on FRESHNESS:
#   - resume/compact -> skip (the session already carries its context)
#   - startup/clear  -> resume ONLY if THIS repo's handoff was written recently
#                       (RELAY_RESUME_WINDOW seconds, default 1800 = 30 min).
#
# SURFACE NOTE (important): this hook is the CANONICAL resume path on BOTH the terminal CLI
# and the desktop app. A real /clear or session-open fires SessionStart with the project cwd
# in the payload, so it locates THIS repo's fresh handoff and auto-resumes (verified on the
# desktop app: session-start.log shows `handoff=fresh -> resume` with the correct cwd, no
# fallback). The desktop app ALSO emits phantom home-rooted SessionStart events (a separate
# $HOME-cwd session, .cwd and .transcript_path both at $HOME) — those find no project handoff
# and SKIP. That skip is DELIBERATE: a home-rooted firing must never consume the handoff via
# some cwd-less global fallback (it would rob the real session, and earlier it "resumed" into
# a phantom $HOME session the user never sees). Resolve strictly by the payload cwd; if it's
# home-rooted, find nothing and skip. relay-watch's opt-in resume-on-prompt is a secondary
# fallback for surfaces where even the real firing misses. Never blocks (always exits 0).
#
# Logs every invocation to ~/.claude/logs/relay-session-start.log (source + action).
# Raw-payload debug dump is opt-in: `touch ~/.claude/relay/ss-debug.on` (or set RELAY_SS_DEBUG).
#
#   RELAY_RESUME_WINDOW  max handoff age in seconds to still auto-resume (default 1800)

CONF="${RELAY_CONF:-$HOME/.claude/relay/relay.conf}"
[ -f "$CONF" ] && . "$CONF"
RESUME_WINDOW="${RELAY_RESUME_WINDOW:-1800}"

LOG="${RELAY_SS_LOG:-$HOME/.claude/logs/relay-session-start.log}"
mkdir -p "$(dirname "$LOG")" 2>/dev/null
log() { printf '%s  source=%-8s  dir=%-24s  %s\n' "$(date '+%H:%M:%S')" "${1:-?}" "$(basename "${2:-?}")" "$3" >> "$LOG"; }

[ -t 0 ] && { printf 'relay-session-start: SessionStart hook; expects hook JSON on stdin\n'; exit 0; }

payload="$(cat)"
src="$(printf '%s' "$payload" | jq -r '.source // empty' 2>/dev/null)"
cwd="$(printf '%s' "$payload" | jq -r '.cwd // empty' 2>/dev/null)"

# opt-in raw-payload capture (sentinel file or env) — for diagnosing what /clear sends.
if [ -f "$HOME/.claude/relay/ss-debug.on" ] || [ -n "${RELAY_SS_DEBUG:-}" ]; then
  DBG="${RELAY_SS_DEBUG_LOG:-$HOME/.claude/logs/relay-session-start.debug.log}"
  printf '%s  %s\n' "$(date '+%H:%M:%S')" "$payload" >> "$DBG" 2>/dev/null
  tail -n 50 "$DBG" > "$DBG.tmp" 2>/dev/null && mv "$DBG.tmp" "$DBG" 2>/dev/null
fi

# resume/compact already carry their context — never inject a handoff there.
case "$src" in
  resume|compact) log "$src" "$cwd" "-> skip ($src already has context)"; exit 0 ;;
esac

HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/relay-lib.sh"   # relay_pick_handoff (shared with relay-watch)

# Resolve by the payload cwd only. If cwd is wrong (desktop /clear -> home), the lookup
# finds nothing and we skip — leaving the handoff for the relay-watch resume path.
path=""
if [ -n "$cwd" ]; then
  hp="$(relay_pick_handoff "$cwd" "$RESUME_WINDOW")" && [ -n "$hp" ] && path="$hp"
fi

if [ -z "$path" ]; then
  log "$src" "$cwd" "handoff=none/stale -> skip"
  exit 0
fi

archive="${RELAY_HANDOFFS:-$HOME/.claude/handoffs}/archive"
mkdir -p "$archive" 2>/dev/null
name="$(basename "$path")"
dest="$archive/${name%.md}.$(date +%Y%m%d-%H%M%S).md"
mv "$path" "$dest" 2>/dev/null || dest="$path"   # if archiving fails, read it in place

log "$src" "$cwd" "handoff=fresh -> resume ($name)"
msg="relay: a fresh handoff for this repo was found (left by a previous session) and archived to ${dest}. Read that file now and continue the work it describes; briefly tell the user you're resuming from it. If they clearly want something else, follow them instead."
jq -nc --arg c "$msg" '{hookSpecificOutput:{hookEventName:"SessionStart", additionalContext:$c}}'
exit 0
