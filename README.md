# claude-skills

A personal, version-controlled home for my [Claude Code](https://claude.com/claude-code) skills, hooks, and the glue that wires them together.

Each skill is **self-contained and separately installable** — you clone the repo once and run only the install scripts for the skills you want. The repo stays the single source of truth: installs are symlink-based, so editing a skill here is instantly live in `~/.claude`.

## Why this exists

Skills, hooks, and status lines normally live loose under `~/.claude/` — undocumented, unversioned, and easy to lose or break. This repo gives them:

- **a documented home** — every skill has a README explaining what it does, why it exists, and how to install it;
- **version control** — changes are tracked; a bad edit is a `git revert` away;
- **reproducible installs** — set up a fresh machine by cloning and running install scripts, instead of hand-copying files and editing `settings.json` from memory.

## Inspirations

This collection started with the **relay** bundle, which stands on two shoulders:

- **[Matt Pocock's `handoff` skill](https://github.com/mattpocock/skills/tree/main/skills/productivity/handoff)** — the discipline of compacting a session into a focused handoff document (reference artifacts, don't duplicate them) so a fresh session can pick the work up cleanly. `relay` turns that one-shot handoff into a *rotation loop*.
- **[Anthropic's "Agents that Remember" workshop](https://github.com/anthropics/cwc-workshops/tree/main/agents-that-remember)** (Managed Agents · Memory stores + Dreaming) — the three-tier memory model (live session → persistent store → batch *Dreaming* that consolidates past transcripts). `relay-dream` is a local, file-based analog of **Dreaming**: it distils consumed handoffs into durable auto-memory.

## Skills

| Skill | What it does | Installable | Depends on |
|-------|--------------|-------------|------------|
| [**relay**](relay/) | Session-continuity bundle: watches live context, nudges for a handoff near a threshold, and auto-resumes that handoff after `/clear`. Skill + 5 hooks + status line. | `relay/install.sh` | — |
| [**relay-dream**](relay-dream/) | Consolidates archived relay handoffs into durable auto-memory — the batch/distilled tier (a local *Dreaming* analog). | `relay-dream/install.sh` | `relay` (for `relay-path.sh` + the handoff archive) |

## Install

```bash
git clone https://github.com/vlad-levchenko/claude-skills.git ~/Documents/github/claude-skills
cd ~/Documents/github/claude-skills

./relay/install.sh          # symlinks the skill + hooks, wires settings.json (backs it up)
./relay-dream/install.sh    # symlinks the skill (install relay first)
```

Requirements: `bash`, `jq`, `git`. Installs are **symlink-based** — `~/.claude/skills/...` and `~/.claude/hooks/...` point back into this repo.

> **Note:** hooks and the status line are snapshotted by Claude Code at launch, so they go live on the next **full restart**. Skills load immediately. Each install script is idempotent and re-runnable; override the target with `CLAUDE_DIR=/path ./relay/install.sh`.

> **Custom Claude config dir:** if you run Claude Code against a non-default config dir via [`CLAUDE_CONFIG_DIR`](https://docs.claude.com/en/docs/claude-code/settings) — e.g. a second, personal instance at `~/claude-personal` alongside a corporate `~/.claude` — the bundle honours it automatically. At **install time** the scripts pick it up (`CLAUDE_CONFIG_DIR=~/claude-personal ./relay/install.sh`); at **runtime** the symlinked hooks derive the active config dir from the session transcript path, so one shared hook set follows whichever instance invoked it (each reads/writes its own conf, logs, and handoffs). Falls back to `~/.claude` when unset.

To remove a skill, run its `uninstall.sh` where provided (e.g. `relay/uninstall.sh`) — it removes the symlinks and unwires `settings.json`, leaving your handoffs and memory untouched.

## Layout

```
claude-skills/
├── README.md              # you are here
├── relay/                 # the relay bundle (separately installable)
│   ├── README.md
│   ├── install.sh
│   ├── uninstall.sh
│   ├── skills/relay/SKILL.md
│   └── hooks/             # relay-watch, relay-session-start, relay-statusline, relay-path, relay-lib
└── relay-dream/           # the relay-dream skill (separately installable)
    ├── README.md
    ├── install.sh
    └── skills/relay-dream/SKILL.md
```

**Convention:** each top-level directory is one installable unit with its own `README.md` and `install.sh`. A unit holds its skill(s) under `skills/<name>/SKILL.md` and any hook scripts under `hooks/`. New skills follow the same shape.

## License

[MIT](LICENSE) © Vlad Levchenko
