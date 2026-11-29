# Supported Coding Agents — `linear-worker` Reference

`linear-worker` follows the [Agent Skills open standard](https://agentskills.io) so one canonical skill definition (`skills/linear-worker/SKILL.md`) works consistently across five coding agents.

## Summary Matrix

| Agent | Project Skill Path | Global Skill Path | How to Invoke | Worktree Isolation |
|---|---|---|---|---|
| **Claude Code** | `.claude/skills/linear-worker/` | `~/.claude/skills/linear-worker/` | `/linear-worker [args]` or natural prompt | Native `Agent` tool with `isolation: "worktree"` (`.claude/worktrees/`) |
| **OpenAI Codex CLI** | `.agents/skills/linear-worker/` | `~/.agents/skills/linear-worker/` | `$linear-worker`, `/skills`, or natural prompt | Native `spawn_agent` / managed worktrees, or `git worktree add` |
| **Google Antigravity** | `.agents/skills/linear-worker/` | `~/.gemini/config/skills/linear-worker/` | `/linear-worker` or natural prompt | Native `invoke_subagent` (`Workspace: "share"` / `"branch"`) or `git worktree add` |
| **OpenCode** | `.opencode/skills/linear-worker/` *(also reads `.agents/skills/` & `.claude/skills/`)* | `~/.config/opencode/skills/linear-worker/` | Built-in `skill` tool or natural prompt | Native subagent delegation + `git worktree add` |
| **Pi** (`pi.dev`) | `.pi/skills/linear-worker/` *(also reads `.agents/skills/`)* | `~/.pi/agent/skills/linear-worker/` *(also reads `~/.agents/skills/`)* | `/skill:linear-worker`, natural prompt, or `--skill <path>` | Portable `git worktree add` (and `pi -p` for parallel runs) |

---

## Per-Agent Details

### Claude Code

- **Discovery**: Reads `.claude/skills/<name>/SKILL.md` in the repository and `~/.claude/skills/<name>/SKILL.md` globally.
- **Invocation**: Type `/linear-worker`, `/linear-worker go`, `/linear-worker ENG-42`, or `/linear-worker batch 3` directly in the Claude Code prompt.
- **Execution & Isolation**:
  - Main conversation runs `scripts/linear.sh` to list/pick issues and move the chosen ticket to `In Progress`.
  - Spawns a `general-purpose` subagent via the `Agent` tool with `isolation: "worktree"`, keeping the primary checkout untouched while implementing, testing, and creating the PR.
  - For parallel batches, launch multiple `Agent` tool calls in a single turn — each gets its own isolated worktree under `.claude/worktrees/`.

### OpenAI Codex CLI

- **Discovery**: Walks from the current working directory up to the repository root looking for `.agents/skills/<name>/SKILL.md`, and checks `~/.agents/skills/<name>/SKILL.md` globally.
- **Invocation**: Reference `$linear-worker` explicitly (e.g., `$linear-worker ENG-42`), open `/skills`, or describe the task naturally.
- **Execution & Isolation**:
  - When Codex multi-agent orchestration (`spawn_agent`) or managed worktrees are enabled, delegate each ticket to an isolated worker.
  - Otherwise, use the portable `git worktree add .worktrees/<branch-slug> -b <branch> origin/<base>` workflow so your primary working directory stays clean.

### Google Antigravity

- **Discovery**: Walks upward from the current working directory to the repository root scanning `.agents/skills/<name>/SKILL.md` (as well as `.agent/skills/`), and checks `~/.gemini/config/skills/<name>/SKILL.md` globally.
- **Invocation**: Invoke `/linear-worker` or ask Antigravity to run the `linear-worker` skill (e.g., *"Use linear-worker to pick the top Todo issue"*).
- **Execution & Isolation**:
  - Delegate implementation to a subagent using `invoke_subagent` with `Workspace: "share"` or `"branch"` (or run parallel batches via `run_workflow` / `/swarm` workers in shared worktrees).
  - Alternatively, use standard `git worktree add` inside `.worktrees/`.

### OpenCode

- **Discovery**: Checks `.opencode/skills/<name>/SKILL.md`, `.agents/skills/<name>/SKILL.md`, and `.claude/skills/<name>/SKILL.md` in projects, plus `~/.config/opencode/skills/<name>/SKILL.md` globally.
- **Invocation**: OpenCode loads skills on demand via its built-in `skill` tool when you ask it to work on a Linear ticket (e.g., *"Run linear-worker on ENG-42"*).
- **Execution & Isolation**:
  - OpenCode supports subagent delegation, and uses the portable `git worktree add .worktrees/<branch-slug> -b <branch> origin/<base>` pattern for filesystem and git branch isolation.

### Pi (`@mariozechner/pi-coding-agent`)

- **Discovery**: Discovers skills from `.pi/skills/<name>/SKILL.md` and `.agents/skills/<name>/SKILL.md` walking up to the git root, plus `~/.pi/agent/skills/<name>/SKILL.md` and `~/.agents/skills/<name>/SKILL.md` globally. You can also load it ad-hoc with `pi --skill ./skills/linear-worker`.
- **Invocation**: Run `/skill:linear-worker` (with optional arguments like `/skill:linear-worker ENG-42`) or ask Pi naturally.
- **Execution & Isolation**:
  - Pi's minimalist core executes shell tools directly, so `linear-worker` isolates changes via `git worktree add .worktrees/<branch-slug> -b <branch> origin/<base>`.
  - For parallel batches in Pi, create one worktree per ticket and optionally run independent `pi -p` sessions inside each worktree (or use a subagent extension if installed).

---

## Installing Into Any Repository

Use the included installer from this repo:

```bash
# Install for all 5 agents into a target project
./install.sh --agent all --scope project --target /path/to/your-repo

# Or install globally for one specific agent
./install.sh --agent claude --scope global
./install.sh --agent codex --scope global
./install.sh --agent antigravity --scope global
./install.sh --agent opencode --scope global
./install.sh --agent pi --scope global
```

You can also install via the cross-agent `skills` CLI:

```bash
npx skills add doronaviguy/claude-symphony-skill --skill linear-worker
```
