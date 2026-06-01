---
name: relay-dream
description: Consolidate this repo's archived relay handoffs into durable auto-memory. Reads the consumed handoffs under ~/.claude/handoffs/archive/, distills only the lasting typed facts, proposes a reviewable diff, and on your approval merges it into auto-memory and deep-archives the consumed handoffs. The batch/distilled tier of the relay bundle — run it periodically (or via /schedule) to turn accumulated rotation snapshots into lasting cross-session memory. Use when archived handoffs have piled up, after a stretch of relay rotations, or when you want memory enriched from past sessions.
argument-hint: "optional steering note; or --all to sweep every repo"
---

A local analog of the Managed-Agents **Dreaming** primitive: read past "transcripts" (here, the consumed relay handoffs), distill them, and write the result into the persistent memory store — but **never mutate in place**. Like Dreaming writes a *new* store you review and swap in, this writes a *proposal* you approve before it touches real memory, and snapshots the old memory for rollback.

This is the path-stable companion of `relay` (which writes handoffs) and complements `consolidate-memory` (which only reflects over *existing* memory files — this one extracts *new* facts from the handoff corpus).

The whole point is to **save context**: the heavy read+distill runs in a **background subagent**, not the main thread, so consolidating a pile of handoffs doesn't itself bloat the session.

## 1. Resolve scope and the corpus queue — do not invent paths

- **Repo handoff key:** `KEY="$("${CLAUDE_CONFIG_DIR:-$HOME/.claude}/hooks/relay-path.sh" repo-key)"` (e.g. `myrepo-3f2a1b9c`). This is the shared repo prefix `relay` writes under — the `<repo>-<repohash>` part, *before* the per-worktree `--<cwdhash>` suffix — so the queue captures handoffs from **every** worktree/window of the repo, not just the current one.
- **The queue** = `"${CLAUDE_CONFIG_DIR:-$HOME/.claude}/handoffs/archive/$KEY--*.md"` (note the `--`; top level only — **exclude** `archive/dreamed/`, which holds already-dreamed files). The directory *is* the not-yet-dreamed queue; there is no per-file flag.
- **Target memory dir** = this project's auto-memory directory — the same one you already read/write memories in this session. (Derivation if you need it: repo root `git rev-parse --show-toplevel`, then `/`→`-`, then `~/.claude/projects/<that>/memory/`. The project key follows the **main repo root**, so worktrees resolve to the same dir as the handoff key.) Confirm `MEMORY.md` exists there before proceeding.
- `--all`: repeat the whole flow once per distinct `<repo>-<repohash>` prefix (the part before `--`) present in `archive/`, each into its own project memory dir. Otherwise: current repo only.
- If the queue is empty → report "nothing to consolidate (no consumed handoffs queued for <repo>)" and stop. The queue only fills after handoffs are consumed on `/clear`.

## 2. Distill — dispatch a background subagent (keep the main thread lean)

Dispatch a **background** general-purpose subagent (**Sonnet** is plenty — the corpus is small and already once-distilled; tunable to Opus for a deep pass). Hand it, in a self-contained prompt:

- the full text of every queued handoff (with filenames, for provenance),
- the current contents of `memory/*.md` and `MEMORY.md` (so it dedups and *updates* rather than re-adding),
- the user's steering note from `$ARGUMENTS`, if any (this is the workshop's "instructions" lever — let it focus the pass),
- the auto-memory discipline below.

**The steering filter (this is the lever — apply it strictly):**
- Extract **only durable, typed** facts → `user` / `feedback` / `project` / `reference`, in the exact frontmatter + `**Why:** / **How to apply:**` shape auto-memory uses.
- **Drop by design** the ephemeral parts of a handoff: `In flight`, `Next steps`, the rotation-specific state, anything tied to one session's task.
- **Never extract** what auto-memory forbids: code patterns, conventions, architecture, file paths, project structure, git history, debugging fix-recipes, or anything already in a CLAUDE.md.
- For each candidate, decide **add** (genuinely new), **update** (an existing memory is now stale or should be widened — name the file), or **skip** (already captured). Prefer updating an existing memory over adding a near-duplicate.

The subagent **writes** `memory/_dream-proposals.md` (full proposals: for each, `action | target file | type | content | source handoff(s)`), and **returns only a short summary** to the main thread: counts (adds / updates / skips) and one-line headlines. Do not pull the full handoff text back into the main context.

## 3. Review — propose, then let the user decide (the "swap" gate)

Present the subagent's summary. Offer to show the full `_dream-proposals.md`. Let the user **accept all / accept a subset / edit / reject**. Nothing below this line happens without explicit approval — this mirrors Dreaming's review-before-swap.

## 4. On accept — snapshot, merge, prune

In this order:

1. **Snapshot (rollback path):** copy the current memory dir to `memory/.dream-snapshots/<UTC-timestamp>/`. Then **keep only the last 5** snapshots: `ls -1dt memory/.dream-snapshots/*/ | tail -n +6 | xargs rm -rf` (no-op if fewer).
2. **Merge:** apply the approved adds/updates to `memory/*.md` and add/update the one-line pointers in `MEMORY.md`. Link related memories with `[[name]]`.
3. **Deep-archive the consumed handoffs:** `mkdir -p "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/handoffs/archive/dreamed/<timestamp>/"` and **move** (never delete) the queued `$KEY--*.md` files into it. This is the prune step — source always survives a bad distillation.
4. **Clean up:** delete `memory/_dream-proposals.md`.
5. **Report:** what was added/updated, how many handoffs were dreamed, the snapshot path (for rollback), and the dreamed/ destination.

## 5. On reject

Delete `memory/_dream-proposals.md`, leave the handoffs in the queue, leave memory untouched. A later re-run sees the same corpus.

## Guardrails

- **Reversible by construction:** every accepted merge is recoverable from `memory/.dream-snapshots/`; every dreamed handoff still exists under `archive/dreamed/`.
- **No prune before merge** — the queue only drains on accept, so a rejected or interrupted run loses nothing.
- **Idempotent before accept** — re-running over the same queue reproduces the same proposals.
- **Durable-only** — if in doubt whether a fact is ephemeral, leave it out; the handoff stays queued and can be re-dreamed.
- **Tidy afterwards (optional):** `consolidate-memory` is the natural follow-up — it merges duplicates and prunes the index across the now-larger memory set.
