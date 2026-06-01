# relay — session-continuity bundle

A homegrown answer to context exhaustion. Instead of letting a Claude Code session balloon until autocompact mangles it, **rotate**: snapshot the work into a handoff, `/clear`, and resume from the handoff in a clean session. `relay` automates everything around the rotation that Claude *can* automate — the one thing it can't is `/clear` itself (a built-in CLI command is a user action).

Inspired by [Matt Pocock's `handoff` skill](https://github.com/mattpocock/skills/tree/main/skills/productivity/handoff) — the same handoff discipline (reference artifacts, don't duplicate them), turned into a continuous rotation loop with a context meter and zero-typing resume.

## The rotation loop

```
relay-watch nudges (live context past threshold)
   → Claude offers /relay
   → user approves → relay skill writes a repo-keyed handoff
   → user runs /clear                 (only the user can)
   → relay-session-start finds a FRESH handoff for the repo,
     injects "read it and continue", archives it (consume-once)
   → work resumes in a fresh session, context reset
```

**Why freshness, not the event source?** We want `/clear` (an in-session rotation) to auto-resume, but a cold launch to stay a clean session. The platform gives no reliable way to tell them apart — on some surfaces `/clear` reports `source=startup`, identical to a cold launch. So the hook gates on **handoff freshness** instead: a startup/clear event resumes only if the repo's handoff was written within `RELAY_RESUME_WINDOW` (default 30 min); `resume`/`compact` always skip (they already have context). `/relay → /clear` happens in one sitting (handoff seconds old → resumes); a cold launch with a stale handoff stays clean. ("New session = new session unless I ask to resume.")

## Components

| File | Role |
|------|------|
| `skills/relay/SKILL.md` | The `/relay` skill — writes a good handoff and drives the loop. |
| `hooks/relay-watch.sh` | `UserPromptSubmit` hook. Reads live context from the transcript, logs every turn, injects a `/relay?` nudge once past the threshold. |
| `hooks/relay-session-start.sh` | `SessionStart` hook. On startup/clear, auto-resumes a **fresh** handoff (`RELAY_RESUME_WINDOW`, default 30 min) — this directory's own, or the freshest same-repo one if that's gone; skips `resume`/`compact`. Injects "read it and continue", archives on consume. Logs every invocation. |
| `hooks/relay-statusline.sh` | Status line. Prints `ctx 132.7k / 1.0M (13%)`, appends ` · /relay?` at/over the threshold. |
| `hooks/relay-path.sh` | Shared helper: prints **hybrid-keyed** handoff paths — `<repo>-<repohash>--<cwdhash>.md` (per-window writes; repo-wide `repo-glob`/`repo-key` for reads). Used by the skill (writes), the SessionStart hook (reads), and `relay-dream` (archive glob) so they always agree. |
| `hooks/relay-lib.sh` | Shared sourced helper: `relay_human` (token → `132.7k`) + `relay_tokens` (live context occupancy). Sourced by relay-watch and the status line so the meter and the nudge can't drift. |

## Install

```bash
./install.sh        # from this directory, or: ~/Documents/github/claude-skills/relay/install.sh
```

Requires `jq`. The script:

1. **symlinks** `~/.claude/skills/relay` and the five `~/.claude/hooks/relay-*.sh` into this repo;
2. **prompts for the nudge threshold** (`200000 / 250000 / 300000 / custom`) and writes it to `~/.claude/relay/relay.conf` (skip the prompt non-interactively or with `RELAY_THRESHOLD=300000 ./install.sh`);
3. **wires `settings.json`** (backing it up first) — `statusLine` → `relay-statusline.sh`, a `UserPromptSubmit` hook → `relay-watch.sh`, a `SessionStart` hook → `relay-session-start.sh`. Idempotent; never clobbers a different existing `statusLine`.

Restart Claude Code afterward — hooks and the status line snapshot at launch. The skill is invocable immediately.

Uninstall with `./uninstall.sh` (removes symlinks, unwires `settings.json`; leaves handoffs + memory).

## Configuration

- **Threshold** — chosen at install (menu: `200000 / 250000 / 300000 / custom`) and written to `~/.claude/relay/relay.conf` as `RELAY_THRESHOLD=`. Both `relay-watch` and `relay-statusline` source this conf, so the nudge and the meter always agree. Re-run the installer to change it. The default (250000, 25% of a 1M window) sits below where output quality degrades (~200K) with an autocompact buffer reserved.
- **Resume window** — `RELAY_RESUME_WINDOW` (default `1800` seconds = 30 min): how recently a handoff must have been written for a startup/clear to auto-resume it.
- **Kill-switch** — `touch ~/.claude/relay-watch.off` to silence the nudge instantly (runtime check, no restart); `rm` it to re-enable.
- **Custom Claude config dir** — [`CLAUDE_CONFIG_DIR`](https://docs.claude.com/en/docs/claude-code/settings) is honoured both at install (`CLAUDE_CONFIG_DIR=~/claude-personal ./install.sh` — picked up automatically, no need to also set `CLAUDE_DIR`) and at runtime. The hooks derive the active config dir from the session transcript path (`<config-dir>/projects/…`) rather than relying on the env var being exported into the hook subprocess, so a **single symlinked hook set serves multiple instances** — e.g. a corporate `~/.claude` and a personal `~/claude-personal` — each sourcing its own `relay.conf`, writing its own logs, and resolving its own handoffs. Falls back to `~/.claude` when unset. (`relay-path.sh`, which has no transcript, honours the `CLAUDE_CONFIG_DIR` env var directly; hook callers also export `RELAY_HANDOFFS` so it's covered both ways.)

## Handoff storage & keying

Handoffs live in `~/.claude/handoffs/`, **hybrid-keyed** by filename `<repo>-<repohash>--<cwdhash>.md` — *not* by `session_id` (which `/clear` rolls). The two parts pull in opposite directions on purpose:

- **`<repo>-<repohash>`** — the main git repo root, shared by every worktree of a repo. It's the *read* anchor: the SessionStart hook and `relay-dream` glob `<repo>-<repohash>--*` to find handoffs across the repo.
- **`<cwdhash>`** — this working directory, distinct per worktree/window. It's the *write* isolator: two concurrent windows of the same repo write to different slots, so neither silently overwrites (or, on restart, auto-consumes) the other's handoff.

On resume, the SessionStart hook prefers **this directory's own** handoff; only if it's absent (e.g. a restart into a fresh ephemeral worktree of the same repo) does it fall back to the **freshest same-repo** handoff. That fallback is a graceful degradation: the handoff still exists on disk and the `/relay` hand-back prints a paste-able manual-resume block. Outside a git repo, repo root == cwd, so it degrades to a per-directory slot. Consumed handoffs are archived to `~/.claude/handoffs/archive/<name>.<ts>.md` (this archive is what [`relay-dream`](../relay-dream/) later consolidates).

## Surface caveat — the status line is terminal-CLI only

A custom `statusLine.command` renders **only in the terminal `claude` CLI**. The **desktop app** shows its own native footer and ignores it, so the `ctx … / 1.0M (…%)` meter won't appear there. The script is fine — the surface just has no slot for it. The **nudge still works on the desktop app**, though: `relay-watch` fires on the GUI surface and injects the `/relay?` prompt as `additionalContext`, which is the real safety net there.

## Verifying

- `printf '{"transcript_path":"<jsonl>"}' | ~/.claude/hooks/relay-statusline.sh` should match the last line of `~/.claude/logs/relay-watch.log`.
- After a `/relay` then `/clear`, `~/.claude/logs/relay-session-start.log` should show a `handoff=fresh(…s) -> resume` line, and the live handoff should move to `~/.claude/handoffs/archive/`. (If it shows `handoff=stale(…) -> skip`, the handoff was older than `RELAY_RESUME_WINDOW` — resume it manually.)
