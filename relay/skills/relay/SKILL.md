---
name: relay
description: Hand off the current session to a fresh one. Writes a context-stable handoff at a repo-keyed path that the SessionStart hook auto-ingests after /clear, folding in any offloaded subagent results. Use when relay-watch nudges that context is high, before you /clear to rotate the session, or to snapshot session state mid-task.
argument-hint: "What should the next session focus on?"
---

Write a handoff so a fresh session can continue this work, then hand control back to the user to `/clear` and resume. This is the path-stable sibling of `handoff` — same discipline, but it writes to a predictable location the SessionStart hook can find.

## 1. Resolve the path — do not invent it

Run `"${CLAUDE_CONFIG_DIR:-$HOME/.claude}/hooks/relay-path.sh"` to get the canonical handoff path for this session (the `CLAUDE_CONFIG_DIR` fallback keeps it correct when the user runs a custom Claude config dir). It is **hybrid-keyed**: `~/.claude/handoffs/<repo>-<repohash>--<cwdhash>.md`. The `<repo>-<repohash>` prefix is the main git repo root (shared by every worktree of the repo); the `<cwdhash>` suffix is this working directory. So your write lands in a slot **isolated from other concurrent windows of the same repo** — no silent overwrite of a sibling window's handoff — while the shared prefix still lets the SessionStart hook find it across the repo. Outside a git repo it degrades to a per-directory slot. If a file already exists at the path (a previous, un-consumed handoff from THIS directory), overwrite it — the newest handoff wins.

## 2. Write the handoff

Frontmatter:

```
---
created: <ISO 8601 timestamp>
origin_session: <session id if known, otherwise omit>
cwd: <absolute working directory>
focus: <the $ARGUMENTS, if the user passed any>
---
```

Body — specific and skimmable. Do NOT duplicate content that already lives elsewhere (PRDs, ADRs, issues, commits, diffs, plans); reference it by path or URL. Cover:

- **Goal** — what we are ultimately trying to achieve.
- **Done** — what is complete and verified this session.
- **In flight** — what is half-done, with exact `file:line` and current state.
- **Next steps** — concrete, ordered actions for the next session.
- **Open decisions** — anything unresolved or awaiting the user.
- **Gotchas** — traps, dead ends, environment quirks worth not rediscovering.
- **Offloaded work** — the conclusions returned by any subagents / spawn_tasks dispatched this session, so that work survives the rotation.
- **Skills** — which skills the next session should use.

If the user passed arguments, treat them as the focus of the next session and tailor the doc accordingly.

## 3. Hand back to the user

End your turn with three things, in this order:

1. **The handoff path** — the file you just wrote.
2. **A prominent next step** — `/clear` is the user's action; you cannot run it. Make it unmissable, on its own line, e.g.:
   `→ Next: run /clear to rotate — auto-resume will pick this handoff up.`
3. **A copy/paste manual-resume block** — a fenced block the user can paste into any fresh session to resume by hand if auto-resume doesn't fire (e.g. on a surface that doesn't run the SessionStart hook). Use the **absolute** handoff path:

   ```
   Resume the relay handoff for this repo: read <ABSOLUTE_HANDOFF_PATH> and continue the work it describes.
   ```

After `/clear`, the SessionStart hook auto-resumes when the handoff is **fresh** (written within the resume window), archiving it on read (consume-once). It prefers this directory's own handoff; if that's gone (e.g. a restart into a fresh worktree of the same repo) it falls back to the freshest same-repo handoff. The copy/paste block is the fallback for when the hook can't run or the handoff is older than the window.
