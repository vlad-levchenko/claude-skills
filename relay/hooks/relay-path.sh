#!/usr/bin/env bash
# relay-path — print canonical handoff paths/keys for a working directory.
#
# Single source of truth shared by the `relay` skill (which WRITES the handoff),
# the SessionStart hook (which READS/resolves it), and relay-dream (which globs the
# archive). Keeping the keying here means those three can never disagree.
#
# HYBRID keying — filename is  <repo>-<rrhash>--<cwdhash>.md :
#   <repo>-<rrhash>  main git repo root (its basename + a hash of the full path).
#                    All worktrees of a repo share this prefix.
#   <cwdhash>        a hash of THIS working directory — distinct per worktree/window.
# So a /relay WRITE lands in a slot isolated from other concurrent windows of the same
# repo (no silent overwrite / wrong-context auto-consume), while the shared prefix lets
# the SessionStart read-fallback and relay-dream glob every handoff of the same repo.
# The trade-off: a restart into a *fresh* worktree won't match the exact <cwdhash>, so
# the read side falls back to the freshest same-repo handoff (see relay-session-start).
# Outside any git repo, repo root == cwd (rrhash == cwdhash) → degrades to per-dir.
#
# Subcommands (first arg; default = write):
#   write      [dir]   the cwd-specific handoff path   <H>/<repo>-<rrhash>--<cwdhash>.md
#   repo-glob  [dir]   glob matching ALL same-repo handoffs   <H>/<repo>-<rrhash>--*.md
#   repo-key   [dir]   the shared repo prefix string   <repo>-<rrhash>   (for relay-dream)
# A leading path (anything not a known subcommand) is treated as [dir] with the default
# 'write' action, so old `relay-path.sh /some/dir` callers keep working.
#
# Usage: relay-path.sh [write|repo-glob|repo-key] [dir]   (dir defaults to $PWD)
# Env:   RELAY_HANDOFFS   handoffs home (default <CLAUDE_CONFIG_DIR or ~/.claude>/handoffs)

sub="write"
case "$1" in
  write|repo-glob|repo-key) sub="$1"; shift ;;
esac

dir="${1:-$PWD}"
abs="$(cd "$dir" 2>/dev/null && pwd -P)" || abs="$dir"   # canonicalize (resolve symlinks, drop trailing /)

# Main repo root = parent of the shared (common) git dir. The common dir may be returned
# relative (".git") or absolute; cd into it from $abs to resolve either. Stable across
# worktrees, so every worktree of a repo produces the same <repo>-<rrhash> prefix.
rroot="$abs"
if common="$(cd "$abs" 2>/dev/null && git rev-parse --git-common-dir 2>/dev/null)" && [ -n "$common" ]; then
  cabs="$(cd "$abs" 2>/dev/null && cd "$common" 2>/dev/null && pwd -P)"
  [ -n "$cabs" ] && rroot="$(dirname "$cabs")"
fi

H="${RELAY_HANDOFFS:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/handoffs}"
repokey="$(basename "$rroot")-$(printf '%s' "$rroot" | shasum -a 256 | cut -c1-8)"
cwdhash="$(printf '%s' "$abs" | shasum -a 256 | cut -c1-8)"

case "$sub" in
  write)     printf '%s/%s--%s.md\n' "$H" "$repokey" "$cwdhash" ;;
  repo-glob) printf '%s/%s--*.md\n'  "$H" "$repokey" ;;
  repo-key)  printf '%s\n' "$repokey" ;;
esac
