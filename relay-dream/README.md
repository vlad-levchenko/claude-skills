# relay-dream — consolidate handoffs into memory

The batch/distilled tier of the [relay](../relay/) bundle, and a local, file-based analog of the **Dreaming** primitive from [Anthropic's "Agents that Remember" workshop](https://github.com/anthropics/cwc-workshops/tree/main/agents-that-remember).

`relay` carries *one* session's work into the next. But consumed handoffs then pile up in `~/.claude/handoffs/archive/` and rot. `relay-dream` closes that loop: it mines the archive for the **durable** facts worth keeping and folds them into your auto-memory, so knowledge accrues across sessions instead of evaporating with each rotation.

## The three-tier memory model (borrowed from the workshop)

```
   cheap, live  ◀───────────────────────────────────────────▶  batch, distilled

   SESSION              AUTO-MEMORY                RELAY-DREAM
   + relay handoff      (~/.claude/projects/       reads the archived
   one rotation's        <proj>/memory/*.md)        handoffs, distils the
   snapshot, consumed    persistent typed facts     durable residue, proposes
   on /clear             across all sessions        a memory diff to merge
```

| Workshop primitive | relay-bundle equivalent |
|---|---|
| **Session** — nothing persists | a Claude Code session |
| **Memory store** — persistent, steered by a prompt | **auto-memory** — typed (`user`/`feedback`/`project`/`reference`), linked, indexed |
| **Dreaming** — batch reads transcripts → new store → review → swap → archive old | **relay-dream** — reads archived handoffs → proposal → review → merge → snapshot old for rollback |

Two patterns lifted straight from Dreaming:

- **Never mutate in place.** Dreaming writes a *new* store you compare and swap in; relay-dream writes a `_dream-proposals.md` you approve before anything touches real memory, and snapshots the pre-merge memory for rollback.
- **Instructions are the lever.** The workshop's resource `prompt` shapes *how* memory is organised. Here that lever is the auto-memory taxonomy + "what NOT to save" filter, plus an optional free-text steering note to `/relay-dream`.

## The flow

```
/relay-dream  (manual; wrap in /schedule for a cadence)
   → background subagent reads the queued handoffs + current memory
   → distils durable typed facts (add / update / skip, with provenance)
   → writes memory/_dream-proposals.md, returns only a summary  (main thread stays lean)
   → user reviews → accepts
   → snapshot memory (keep last 5) → merge into memory/*.md + MEMORY.md
     → move consumed handoffs to archive/dreamed/<ts>/   (deep-archive, never delete)
```

The distil filter extracts **only durable, typed** facts and drops the ephemeral parts of a handoff (In flight, Next steps) plus anything auto-memory forbids (code, file paths, git history). It dedups against existing memory — preferring an *update* over a near-duplicate.

## Install

```bash
./install.sh        # symlinks ~/.claude/skills/relay-dream into this repo
```

**Depends on `relay`** — it uses `~/.claude/hooks/relay-path.sh` (to resolve the repo-keyed archive) and reads the handoff archive that `relay` produces. Install `relay` first; the script warns if `relay-path.sh` is missing. Skills load immediately — no restart, invoke with `/relay-dream`.

Like the rest of the bundle, this **honours [`CLAUDE_CONFIG_DIR`](https://docs.claude.com/en/docs/claude-code/settings)**: install against a custom config dir with `CLAUDE_CONFIG_DIR=~/claude-personal ./install.sh`, and the skill resolves the handoff archive and the project memory dir under whichever config dir is active (falling back to `~/.claude`).

## Design decisions

- **Corpus = archived handoffs only** (not raw transcripts) — already once-distilled, high signal, cheap.
- **Propose-then-review** — faithful to Dreaming's write-new-then-swap; guards against polluting memory.
- **Deep-archive, not delete** — consumed handoffs move to `archive/dreamed/<ts>/`; source always survives a bad pass.
- **Snapshots: keep last 5** — bounded rollback history under `memory/.dream-snapshots/`.
- **Per-repo by default** (`--all` to sweep); the handoff key and the project memory dir both derive from the main repo root, so they pair up automatically.
- **Distil in a background subagent** (Sonnet) — the point is to *save* context, so the heavy read never enters the main thread.
- **Complements, doesn't replace, `consolidate-memory`** — that reflects over *existing* memory files; relay-dream extracts *new* facts from the handoff corpus. Natural pairing: dream, then consolidate.

## Guardrails

- Reversible by construction (snapshots + `dreamed/`).
- No prune before merge — a rejected/interrupted run loses nothing; the queue drains only on accept.
- Idempotent before accept — same queue ⇒ same proposals.
- Durable-only — when unsure a fact is ephemeral, leave it out; it stays queued and can be re-dreamed.
