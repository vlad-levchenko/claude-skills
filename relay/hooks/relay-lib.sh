#!/usr/bin/env bash
# relay-lib — shared helpers for the relay bundle (SOURCED, not executed).
#
# Single source of truth for context-token math + formatting, so relay-watch
# (the nudge hook) and relay-statusline (the meter) always report the SAME
# number. Same "they always agree" principle as relay-path.sh.
#
#   relay_human  <tokens>           -> "132.7k" / "1.0M" / "0"   (period decimal)
#   relay_tokens <transcript_path>  -> latest context occupancy in tokens (int)

relay_human() {  # tokens -> 132.7k / 1.0M (matches the Claude desktop meter)
  LC_NUMERIC=C awk -v n="${1:-0}" 'BEGIN{
    if (n+0 >= 1000000) printf "%.1fM", n/1000000;
    else if (n+0 >= 1000) printf "%.1fk", n/1000;
    else printf "%d", n+0;
  }'
}

relay_tokens() {  # newest .message.usage: input + cache_read + cache_creation
  local transcript="$1" latest=""
  if [ -n "$transcript" ] && [ -f "$transcript" ]; then
    latest="$(jq -c 'select(.message.usage) | .message.usage
        | ((.input_tokens // 0) + (.cache_read_input_tokens // 0) + (.cache_creation_input_tokens // 0))' \
        "$transcript" 2>/dev/null | tail -1)"
  fi
  printf '%s' "${latest:-0}"
}

relay_pick_handoff() {  # <cwd> <window_secs> -> echo freshest FRESH handoff path for the repo, else return 1
  # Hybrid keying via relay-path.sh: this dir's own slot first, then any same-repo handoff.
  # "fresh" = mtime within <window_secs> (default 1800). Pure lookup — the caller consumes
  # (archives) it. Shared by relay-watch (resume-on-prompt) and relay-session-start so the
  # two resume paths can never disagree on which handoff is current.
  local cwd="$1" window="${2:-1800}" hooks now best bestm f m own glob
  hooks="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  now="$(date +%s)"; best=""; bestm=0
  if [ -n "$cwd" ]; then
    own="$(bash "$hooks/relay-path.sh" write "$cwd" 2>/dev/null)"
    glob="$(bash "$hooks/relay-path.sh" repo-glob "$cwd" 2>/dev/null)"
  else
    own="$(bash "$hooks/relay-path.sh" write 2>/dev/null)"
    glob="$(bash "$hooks/relay-path.sh" repo-glob 2>/dev/null)"
  fi
  for f in "$own" $glob; do
    [ -n "$f" ] && [ -f "$f" ] || continue
    m="$(stat -f %m "$f" 2>/dev/null || stat -c %Y "$f" 2>/dev/null || echo 0)"
    [ "$m" -gt "$bestm" ] && { bestm="$m"; best="$f"; }
  done
  [ -n "$best" ] && [ $(( now - bestm )) -le "$window" ] && { printf '%s' "$best"; return 0; }
  return 1
}
