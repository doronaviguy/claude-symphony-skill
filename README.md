# linear-worker

Pick a Linear issue, implement it in an isolated git worktree, run your test suite, open a GitHub PR, and move the ticket to **In Review** — without touching your working directory.

Built on the [Agent Skills open standard](https://agentskills.io), so one skill definition works across **Claude Code**, **OpenAI Codex**, **Google Antigravity**, **OpenCode**, and **Pi**.

<p align="center">
  <a href="demo/linear-worker-demo.mp4">
    <img src="demo/linear-worker-demo.gif" alt="linear-worker demo — picking a Linear issue, implementing in an isolated git worktree, running tests, and opening a GitHub PR" width="860">
  </a>
</p>

<p align="center">
  <a href="demo/linear-worker-demo.mp4"><strong>Watch the full 1080p HD demo (MP4, 36s)</strong></a>
  &nbsp;·&nbsp;
  <a href="demo/poster.png">Poster frame</a>
</p>

---

## Why This Exists

Switching branches to knock out a small ticket usually means stashing half-finished work, waiting on builds, manually updating Linear, and copying PR links back into tickets.

`linear-worker` splits the job in two: your main agent session handles triage and selection, while all file edits, test runs, commits, and PR creation happen inside a clean git worktree branched off `origin/main`. Your primary checkout stays untouched the entire time.

## Supported Agents

One canonical skill at [`skills/linear-worker/SKILL.md`](skills/linear-worker/SKILL.md) drives all five agents. This repo wires it out of the box via `.agents/skills/linear-worker` and `.claude/skills/linear-worker` symlinks, and `./install.sh` installs it into any project or global config.

| Agent | Project Path | Global Path | How to Invoke | Worktree Isolation |
|---|---|---|---|---|
| **Claude Code** | `.claude/skills/linear-worker/` | `~/.claude/skills/linear-worker/` | `/linear-worker [args]` | Native `Agent` tool (`isolation: "worktree"`) |
| **OpenAI Codex CLI** | `.agents/skills/linear-worker/` | `~/.agents/skills/linear-worker/` | `$linear-worker [args]` or `/skills` | Native `spawn_agent` / managed worktrees, or `git worktree add` |
| **Google Antigravity** | `.agents/skills/linear-worker/` | `~/.gemini/config/skills/linear-worker/` | `/linear-worker [args]` or natural prompt | Native `invoke_subagent` (`Workspace: "share"` / `"branch"`) or `git worktree add` |
| **OpenCode** | `.opencode/skills/linear-worker/` *(also reads `.agents/skills/` & `.claude/skills/`)* | `~/.config/opencode/skills/linear-worker/` | Built-in `skill` tool or natural prompt | Native subagent delegation + `git worktree add` |
| **Pi** (`pi.dev`) | `.pi/skills/linear-worker/` *(also reads `.agents/skills/`)* | `~/.pi/agent/skills/linear-worker/` *(also reads `~/.agents/skills/`)* | `/skill:linear-worker [args]` or `--skill <path>` | Portable `git worktree add` (`pi -p` for parallel runs) |

See [`skills/linear-worker/references/agents.md`](skills/linear-worker/references/agents.md) for per-agent discovery and execution notes.

---

## Quick Start

### Prerequisites

| Tool | Purpose | Install |
|---|---|---|
| **Any supported coding agent** | Runs the skill | Claude Code, Codex CLI, Antigravity, OpenCode, or Pi |
| [`git`](https://git-scm.com/) | Branching and `git worktree` isolation | Built-in / `brew install git` |
| [GitHub CLI](https://cli.github.com/) (`gh`) | Opens PRs and reads review comments | `brew install gh && gh auth login` |
| [`jq`](https://jqlang.github.io/jq/) | Parses Linear responses and safely builds GraphQL JSON | `brew install jq` |
| `curl` | Talks to the Linear GraphQL API | Built-in on macOS and Linux |

You also need a [Linear API key](https://linear.app/settings/api) (starts with `lin_api_`).

### 1. Install the Skill

**Option A — Cross-agent `skills` CLI (fastest):**

```bash
npx skills add doronaviguy/claude-symphony-skill --skill linear-worker
```

Add `-g` to install globally across repositories.

**Option B — Clone and run `./install.sh`:**

```bash
git clone https://github.com/doronaviguy/claude-symphony-skill.git
cd claude-symphony-skill

# Install for all 5 agents into your target repository
./install.sh --agent all --scope project --target /path/to/your-repo
```

Useful installer options:

```bash
# Install for specific agents only (comma-separated)
./install.sh --agent claude,codex --scope project --target /path/to/your-repo

# Install globally for one agent using a symlink (stays in sync with git pull)
./install.sh --agent claude --scope global --symlink

# Preview changes without writing files
./install.sh --agent all --scope project --target /path/to/your-repo --dry-run

# Remove an installation
./install.sh --agent all --scope project --target /path/to/your-repo --uninstall
```

### 2. Configure Linear (`setup.sh`)

Create a personal API key in [Linear Settings → API](https://linear.app/settings/api), then run the bundled setup script from your target repository:

```bash
# Path depends on where you installed the skill (.agents/skills/... or .claude/skills/...)
./.agents/skills/linear-worker/scripts/setup.sh
```

`setup.sh` validates your API key against Linear, lets you pick a team and optional project, maps your workflow states (`Backlog`, `Todo`, `In Progress`, `In Review`, `Done`, `Canceled`) automatically, detects your default git base branch, and writes two gitignored files:

- `.linear-worker.json` — Team, project, base branch, and resolved workflow state UUIDs
- `.env` — Stores `LINEAR_API_KEY=lin_api_...` (preserves any existing variables)

You never have to copy UUIDs by hand. For scripted or CI-style setup, pass flags directly:

```bash
./.agents/skills/linear-worker/scripts/setup.sh \
  --api-key "$LINEAR_API_KEY" \
  --team ENG \
  --project "API Platform" \
  --base-branch main \
  --non-interactive
```

Make sure `.env` and `.linear-worker.json` are listed in your repository's `.gitignore` (see [`.env.example`](.env.example)).

### 3. Run It

Start your agent in your repository and invoke `linear-worker`:

```text
# Claude Code / Google Antigravity
/linear-worker

# OpenAI Codex CLI
$linear-worker

# Pi
/skill:linear-worker

# OpenCode (or any agent via natural language)
Run linear-worker and show me open Todo issues
```

---

## Use Cases

The examples below use `/linear-worker`, which maps directly to `$linear-worker` in Codex, `/skill:linear-worker` in Pi, or a natural-language prompt in OpenCode and Antigravity.

### 1. Daily Interactive Triage & Implementation

Start your morning by seeing what is ready to build, sorted with `Todo` above `Backlog`, highest priority first, then oldest first.

```text
> /linear-worker

ID       State   Priority  Title                                   Labels
ENG-142  Todo    High      Add webhook signature verification      security, api
ENG-145  Todo    Medium    Return 429 Retry-After on rate limit    api
ENG-151  Todo    Low       Export CSV with UTF-8 BOM               frontend
ENG-160  Backlog Medium    Add cursor pagination to /v1/events     api

Which issue would you like to work on? (number, ID, or "go" for top Todo)
> ENG-142
```

**What happens end-to-end:**
1. `ENG-142` moves from `Todo` to `In Progress` in Linear.
2. An isolated worktree spins up on `feat/ENG-142-add-webhook-signature-verification` from `origin/main`.
3. The worker reads `AGENTS.md` / `CLAUDE.md`, implements the feature with focused commits, and runs the test suite and linter.
4. Once green, it pushes the branch, opens a PR linking back to `ENG-142`, posts the PR link as a Linear comment, moves the ticket to `In Review`, and cleans up the worktree.

### 2. Hands-Off Auto-Pick ("Just Ship the Top Todo")

When you know the queue is already prioritized and you do not want to babysit issue selection:

```text
> /linear-worker go
```

Also accepts `auto` or `next`. It skips the interactive table, picks the highest-priority `Todo` issue, and runs the full workflow to PR. If no `Todo` issues exist, it stops and asks before pulling from `Backlog`.

### 3. Parallel Sprint Crunch

Knock out multiple independent tickets at once without branch collisions:

```text
> /linear-worker batch 3
```

Or name exact tickets:

```text
> /linear-worker ENG-142 ENG-145 ENG-151
```

**What happens end-to-end:**
- The main session confirms the selected issues are independent (unless `auto` was passed).
- Each ticket gets its own branch and isolated worktree (`.claude/worktrees/` in Claude Code, isolated subagent workspaces in Antigravity, or separate `.worktrees/<slug>` checkouts elsewhere).
- Every worker tests, pushes, opens its own PR, and updates its own Linear ticket, ending with a single summary table of all PR links and test statuses.

### 4. Rapid Bugfix or Hotfix From a Linear Bug Report

Turn a bug report into a regression test and verified fix:

```text
> /linear-worker bugfix ENG-188
> /linear-worker hotfix ENG-191
```

**What happens end-to-end:**
- Uses a `fix/ENG-188-...` or `hotfix/ENG-191-...` branch prefix and `fix(ENG-188): ...` commits.
- Writes a failing test that reproduces the reported bug **first**, confirms it fails, then implements the minimal root-cause fix and verifies the suite passes.

### 5. Addressing PR Review Comments Without Losing Context

You are deep in another branch when a teammate leaves feedback on PR #87. Handle the review without touching your current work:

```text
> /linear-worker review #87
> /linear-worker review ENG-142
```

**What happens end-to-end:**
- Fetches the PR metadata and inline review threads via `gh`.
- Checks out `origin/<headRefName>` in a dedicated worktree (`.worktrees/review-87`).
- Addresses each valid comment in focused commits, re-runs tests, pushes (never force-pushes), posts a concise reply on the PR summarizing what changed, updates the Linear issue, and removes the worktree.

### 6. Plan-First / Dry-Run for Ambiguous or High-Risk Tickets

Before touching code on a migration, schema change, or underspecified ticket:

```text
> /linear-worker plan ENG-205
> /linear-worker ENG-205 --dry-run
```

**What happens end-to-end:**
- Fetches the full ticket description, comments, and sub-issues from Linear.
- Inspects the relevant files in the codebase and prints a file-by-file implementation plan, edge cases, and test strategy.
- Makes **zero** mutations — Linear stays untouched, no branch or worktree is created, and no files are edited.

### 7. Mixed-Agent Engineering Teams

If half your team uses Claude Code, two engineers prefer Codex or Antigravity, and someone lives in OpenCode or Pi, you do not need five diverging prompt templates.

Check the canonical skill into your repo once (`./install.sh --agent all --scope project`), and every engineer gets the same workflow:
- Same Linear GraphQL client (`scripts/linear.sh`) and `.linear-worker.json` config format
- Same branch naming (`feat/`, `fix/`, `hotfix/`) and conventional commits
- Same test-before-PR gate and Linear status transitions

### 8. Filtered Queues (Tech Debt Fridays, Onboarding, Current Cycle)

Slice your Linear backlog by label, cycle, assignee, or team before picking or batching:

```text
# Tech debt Friday — pick from tech-debt tickets
> /linear-worker --label tech-debt

# Ship the top unassigned bug in the current cycle
> /linear-worker auto --cycle current --label bug --assignee unassigned

# Work through your own assigned queue across all projects
> /linear-worker --assignee me --all-projects

# Pull two onboarding-friendly tasks in parallel
> /linear-worker batch 2 --label good-first-issue
```

Supported filter flags: `--label <name>`, `--cycle current`, `--assignee me|unassigned`, `--team <KEY>`, `--project <ID>`, `--all-projects`.

---

## How It Works

```text
Main Conversation (your checkout stays untouched)
  │
  ├─ 1. scripts/linear.sh config & issues   ──► Show table / auto-pick / plan
  ├─ 2. scripts/linear.sh set-state inProgress
  │
  ▼
Isolated Worktree Worker (native worktree subagent or git worktree add)
  │
  ├─ 3. Branch from latest origin/<base-branch>
  ├─ 4. Read AGENTS.md / CLAUDE.md, implement scoped changes
  ├─ 5. Run tests, linter, typechecker (must pass; up to 3 fix attempts)
  ├─ 6. Commit incrementally & git push -u origin <branch>
  ├─ 7. gh pr create (links back to Linear issue URL)
  ├─ 8. scripts/linear.sh set-state inReview + comment PR URL
  └─ 9. Remove temporary worktree & print completion summary
```

Completion output:

```text
Linear Worker Complete
━━━━━━━━━━━━━━━━━━━━━━━
Issue:    ENG-142 — Add webhook signature verification
Branch:   feat/ENG-142-add-webhook-signature-verification
PR:       https://github.com/acme/api/pull/87
Status:   In Review
Tests:    24 passed, 0 failed
```

### Safety Guarantees

- **Primary working tree untouched:** All code edits, installs, and test runs happen in an isolated worktree.
- **No destructive git commands:** Never runs `git push --force`, `--force-with-lease`, `git reset --hard` on your primary checkout, or remote branch deletions.
- **Incremental, scoped commits:** Small logical commits using conventional messages (`feat(ENG-142): ...`, `fix(ENG-188): ...`) with no unrelated refactoring and no marketing footers.
- **Tests must pass before PR:** If tests, linting, or typechecking fail, the worker diagnoses and retries up to 3 times. If still red, it stops, preserves the worktree so you can inspect it, and reports the failure instead of opening a broken PR.
- **No secret leakage:** `LINEAR_API_KEY`, `.env`, and `.linear-worker.json` are never printed, echoed, or staged.
- **Safe GraphQL construction:** `scripts/linear.sh` builds all GraphQL payloads with `jq -n --arg`, preventing shell/JSON injection from issue titles, markdown, or quotes.

### Repository Layout

```text
.
├── skills/linear-worker/
│   ├── SKILL.md                 # Canonical Agent Skills standard definition
│   ├── scripts/
│   │   ├── linear.sh            # Portable Bash 3.2+ / jq Linear GraphQL CLI
│   │   └── setup.sh             # Interactive & non-interactive config generator
│   └── references/
│       └── agents.md            # Per-agent discovery, invocation & isolation guide
├── .agents/skills/linear-worker -> ../../skills/linear-worker
├── .claude/skills/linear-worker -> ../../skills/linear-worker
├── install.sh                   # Multi-agent project/global installer
├── tests/test_skill.sh          # Automated verification suite
└── demo/
    ├── linear-worker-demo.mp4   # Full 1080p HD demo video
    ├── linear-worker-demo.gif   # Inline README preview GIF
    ├── poster.png               # Hero poster image
    └── render/                  # Reproducible video renderer
```

---

## Manual Setup & Customization

### `.linear-worker.json` Reference

`setup.sh` writes `.linear-worker.json` in your repository root. You can edit it directly or create it manually if you prefer:

```json
{
  "workspaceSlug": "acme",
  "defaultBaseBranch": "main",
  "team": {
    "id": "00000000-0000-0000-0000-000000000001",
    "key": "ENG",
    "name": "Engineering"
  },
  "project": {
    "id": "00000000-0000-0000-0000-000000000002",
    "slugId": "api-platform",
    "name": "API Platform"
  },
  "states": {
    "backlog":    { "id": "...", "name": "Backlog",     "type": "backlog" },
    "unstarted":  { "id": "...", "name": "Todo",        "type": "unstarted" },
    "inProgress": { "id": "...", "name": "In Progress", "type": "started" },
    "inReview":   { "id": "...", "name": "In Review",   "type": "started" },
    "done":       { "id": "...", "name": "Done",        "type": "completed" },
    "canceled":   { "id": "...", "name": "Canceled",    "type": "canceled" }
  }
}
```

Set `"project": null` to pull across the entire team instead of a single project.

### Environment Overrides (`.env`)

`scripts/linear.sh` loads `.env` from the repository root automatically. Environment variables override `.linear-worker.json` when set:

```bash
LINEAR_API_KEY=lin_api_your_key_here

# Optional overrides
# LINEAR_TEAM_KEY=ENG
# LINEAR_PROJECT_ID=
# LINEAR_BASE_BRANCH=main
```

### Using `linear.sh` Directly

You can run the bundled CLI yourself to verify config or inspect Linear outside an agent session:

```bash
./skills/linear-worker/scripts/linear.sh config
./skills/linear-worker/scripts/linear.sh issues --format table
./skills/linear-worker/scripts/linear.sh issues --label bug --cycle current
./skills/linear-worker/scripts/linear.sh issue ENG-142
./skills/linear-worker/scripts/linear.sh set-state ENG-142 inReview
./skills/linear-worker/scripts/linear.sh comment ENG-142 "PR ready: https://github.com/..."
./skills/linear-worker/scripts/linear.sh create-issue --title "Follow-up: add metrics" --parent ENG-142
```

### Tailoring `SKILL.md` to Your Team

The worker automatically reads your repo's `AGENTS.md`, `CLAUDE.md`, and `CONTRIBUTING.md`, so most repo-specific rules (test commands, style guides, architecture notes) already live where they belong.

If you want to customize the workflow itself — such as enforcing `feature/` instead of `feat/` branches, adding a PR checklist section, or changing how follow-up sub-issues are filed — edit `SKILL.md` in your installed skill directory (or fork this repo and install with `./install.sh --symlink`).

---

## Troubleshooting & FAQ

**`linear.sh config` shows `apiKey: "unset"` or returns a 401 error**
Check that `.env` exists at the repository root and contains `LINEAR_API_KEY=lin_api_...`, or export `LINEAR_API_KEY` in your shell. Re-run `setup.sh` to validate the key against Linear's `viewer` endpoint.

**My team calls the review column "Ready for Review" or "QA" instead of "In Review"**
`setup.sh` matches any state containing `review` automatically. If your team uses a different name, run `./skills/linear-worker/scripts/linear.sh states --team ENG`, find the state UUID, and update `states.inReview` in `.linear-worker.json`.

**`gh pr create` fails with authentication or repository errors**
Run `gh auth status` to verify your GitHub CLI session, and make sure your `origin` remote points to the right GitHub repository (`git remote -v`).

**`git push` was rejected because the branch already exists on `origin`**
By design, `linear-worker` never force-pushes. Either fetch and rebase/merge the existing branch manually, or pick a fresh branch name if the old one is stale.

**An interrupted run left a worktree behind under `.worktrees/`**
List and remove stale worktrees with standard git commands:
```bash
git worktree list
git worktree remove .worktrees/<branch-slug>
git worktree prune
```

**Can I work across all projects in my Linear team?**
Yes. Select `0` (All projects) during `setup.sh`, pass `--project none` in non-interactive mode, or add `--all-projects` when invoking the skill.

**How do I run the skill's own test suite?**
From this repository's root:
```bash
./tests/test_skill.sh
```

---

## License

[MIT](LICENSE)
