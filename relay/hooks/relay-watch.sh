#!/usr/bin/env bash
# relay-watch — context watcher (UserPromptSubmit hook)
#
# Fires on every prompt. Reads the live context size from the session transcript
# and (a) logs it, (b) once usage crosses a threshold, injects a reminder asking
# Claude to offer a /relay handoff, and (c) — opt-in, OFF by default — on a FRESH
# session folds a recent repo handoff into the first prompt (a fallback resume path;
# see below). Never blocks a prompt (always exits 0).
#
# RESUME IS NORMALLY SessionStart'S JOB. The canonical resume path is relay-session-start.sh
# (SessionStart hook): a real /clear or session-open fires it with the correct project cwd
# — on the terminal CLI AND the desktop app — and it auto-resumes silently before the first
# prompt (verified on desktop: session-start.log shows `handoff=fresh -> resume` with the
# right cwd). The desktop app also emits PHANTOM home-rooted SessionStart events (a separate
# $HOME-cwd session); those find no project handoff and correctly skip.
#
# The block below is an OPT-IN FALLBACK (RELAY_RESUME_ON_PROMPT=1, default 0) for any surface
# where that correct-cwd SessionStart firing somehow doesn't happen: UserPromptSubmit always
# fires in the real session with the correct cwd, so it can fold the handoff into the first
# prompt instead. Left off by default because SessionStart already covers the rotation loop.
#
# CONTROLS
#   ~/.claude/hooks/relay-watch.sh --status   show state, window, threshold, log
#   touch ~/.claude/relay-watch.off           DISABLE instantly (no restart)
#   rm    ~/.claude/relay-watch.off           re-enable
#
# TUNABLES (env / ~/.claude/relay/relay.conf)
#   RELAY_WINDOW            context window in tokens        (default 1000000)
#   RELAY_THRESHOLD         nudge at/above this many tokens (default 250000)
#   RELAY_LOG               log file                        (default ~/.claude/logs/relay-watch.log)
#   RELAY_OFF               kill-switch file                (default ~/.claude/relay-watch.off)
#   RELAY_RESUME_ON_PROMPT  1 = enable resume-on-first-prompt (default 0 / off)
#   RELAY_RESUME_CTX_FLOOR  treat a session below this many tokens as "fresh" (default 15000)
#   RELAY_RESUME_WINDOW     max handoff age in seconds to still resume (default 1800)

# Shared helpers — token math, formatting, and the Claude-config-dir resolver. Pure
# function definitions (single source of truth with relay-statusline), safe to source
# before we know which invocation mode we're in.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/relay-lib.sh"
human() { relay_human "$@"; }  # back-compat shim for the call sites below

# Invocation mode. Human (terminal or --status) prints the manual and never reads stdin,
# so it resolves the Claude config dir from env/default. The hook reads the JSON payload
# and derives the dir from the transcript path — the reliable runtime signal, since
# CLAUDE_CONFIG_DIR isn't guaranteed to be exported into hook subprocesses.
human_mode=0
case "${1:-}" in --status|--help|-h|status|help) human_mode=1 ;; esac
[ -t 0 ] && human_mode=1

payload=""; transcript=""; cwd=""; session=""
if [ "$human_mode" = 1 ]; then
  CLAUDE_DIR="$(relay_claude_dir)"
else
  payload="$(cat)"
  transcript="$(printf '%s' "$payload" | jq -r '.transcript_path // empty' 2>/dev/null)"
  cwd="$(printf '%s' "$payload" | jq -r '.cwd // empty' 2>/dev/null)"
  session="$(printf '%s' "$payload" | jq -r '.session_id // empty' 2>/dev/null)"
  CLAUDE_DIR="$(relay_claude_dir "$transcript")"
fi

# install-time config (RELAY_THRESHOLD / RELAY_WINDOW) + all paths, based on the resolved
# Claude config dir so a custom CLAUDE_CONFIG_DIR instance reads/writes only its own files.
CONF="${RELAY_CONF:-$CLAUDE_DIR/relay/relay.conf}"
[ -f "$CONF" ] && . "$CONF"
WINDOW="${RELAY_WINDOW:-1000000}"
THRESHOLD="${RELAY_THRESHOLD:-250000}"
LOG="${RELAY_LOG:-$CLAUDE_DIR/logs/relay-watch.log}"
OFF="${RELAY_OFF:-$CLAUDE_DIR/relay-watch.off}"
RESUME_ON_PROMPT="${RELAY_RESUME_ON_PROMPT:-0}"
RESUME_CTX_FLOOR="${RELAY_RESUME_CTX_FLOOR:-15000}"
RESUME_WINDOW="${RELAY_RESUME_WINDOW:-1800}"
export RELAY_HANDOFFS="${RELAY_HANDOFFS:-$CLAUDE_DIR/handoffs}"
mkdir -p "$(dirname "$LOG")" 2>/dev/null

print_status() {
  local state="ENABLED"; [ -f "$OFF" ] && state="DISABLED"
  local last; last="$(tail -1 "$LOG" 2>/dev/null)"
  printf '\nrelay-watch — context watcher (UserPromptSubmit hook)\n'
  printf '  state:        %s\n' "$state"
  printf '  window:       %s tokens\n' "$(human "$WINDOW")"
  printf '  nudge at:     %s tokens\n' "$(human "$THRESHOLD")"
  printf '  log:          %s\n' "$LOG"
  printf '  kill-switch:  %s   (present = disabled)\n' "$OFF"
  [ -n "$last" ] && printf '  last log:     %s\n' "$last"
  printf '\n  disable:  touch %s\n' "$OFF"
  printf '  enable:   rm    %s\n\n' "$OFF"
}

# Human invocation (an arg, or run bare in a terminal): print the manual, don't act.
if [ "$human_mode" = 1 ]; then print_status; exit 0; fi

# Kill switch: present = no-op. Leave one self-explaining breadcrumb, then stay quiet.
if [ -f "$OFF" ]; then
  case "$(tail -1 "$LOG" 2>/dev/null)" in
    *DISABLED*) : ;;
    *) printf '%s  relay-watch DISABLED via %s -- rm to re-enable\n' "$(date '+%H:%M:%S')" "$OFF" >> "$LOG" ;;
  esac
  exit 0
fi

# Latest context occupancy = input + cache_read + cache_creation from the newest usage block.
# (payload/transcript/cwd/session were read up top, before resolving the Claude config dir.)
tokens="$(relay_tokens "$transcript")"

pct="$(LC_NUMERIC=C awk -v t="$tokens" -v w="$WINDOW" 'BEGIN{ if (w>0) printf "%.0f", (t/w)*100; else printf "0" }')"

# Log every turn (a NUDGE marker makes threshold crossings obvious when tailing).
flag=""; [ "$tokens" -ge "$THRESHOLD" ] 2>/dev/null && flag="  <-- NUDGE"
printf '%s  session=%-8.8s  dir=%-24s  ctx=%8s (%3s%% of %s)%s\n' \
  "$(date '+%H:%M:%S')" "${session:-?}" "$(basename "${cwd:-?}")" "$(human "$tokens")" "$pct" "$(human "$WINDOW")" "$flag" >> "$LOG"

# Resume-on-first-prompt (opt-in fallback, default off). On a FRESH session (ctx below the
# floor), if a recent handoff exists for THIS repo, fold it into this prompt and consume it
# once (archive). Redundant with SessionStart resume when that fires (SessionStart wins the
# race — it consumes the handoff before the first prompt); kept as a safety net for surfaces
# where the correct-cwd SessionStart firing doesn't happen.
if [ "$RESUME_ON_PROMPT" = "1" ] && [ "${tokens:-0}" -lt "$RESUME_CTX_FLOOR" ] 2>/dev/null; then
  if hp="$(relay_pick_handoff "$cwd" "$RESUME_WINDOW")" && [ -n "$hp" ]; then
    HOFF="$RELAY_HANDOFFS"; arch="$HOFF/archive"; mkdir -p "$arch" 2>/dev/null
    base="$(basename "$hp")"; dest="$arch/${base%.md}.$(date +%Y%m%d-%H%M%S).md"
    mv "$hp" "$dest" 2>/dev/null || dest="$hp"   # consume-once
    printf '%s  session=%-8.8s  dir=%-24s  RESUME via prompt -> %s\n' \
      "$(date '+%H:%M:%S')" "${session:-?}" "$(basename "${cwd:-?}")" "$base" >> "$LOG"
    msg="relay: a recent handoff for this repo was found (left by your previous session) and archived to ${dest}. Start your reply by telling the user you're resuming from it, then read that file and continue the work it describes — unless the message above clearly asks for something else, in which case follow that instead."
    jq -nc --arg c "$msg" '{hookSpecificOutput:{hookEventName:"UserPromptSubmit", additionalContext:$c}}'
    exit 0
  fi
fi

# Over threshold: inject a reminder. UserPromptSubmit additionalContext reaches Claude,
# who then offers the handoff to the user (the hook never acts on its own).
if [ "$tokens" -ge "$THRESHOLD" ] 2>/dev/null; then
  msg="relay-watch: context is ~$(human "$tokens") (${pct}% of $(human "$WINDOW")), past the $(human "$THRESHOLD") nudge threshold. Offer the user a /relay handoff now — write the handoff, then they /clear and resume. Mention it once this turn; don't nag."
  jq -nc --arg c "$msg" '{hookSpecificOutput:{hookEventName:"UserPromptSubmit", additionalContext:$c}}'
fi

exit 0
