# linear-worker

Pick a Linear issue, implement it in an isolated git worktree, run your test suite, open a GitHub PR, have a **second AI model** review the diff, and move the ticket to **In Review** — without touching your working directory.

Built on the [Agent Skills open standard](https://agentskills.io), so one skill definition connects **Claude Code**, **OpenAI Codex**, **Google Antigravity**, **OpenCode**, and **Pi** — letting one agent build while another reviews.

<p align="center">
  <a href="demo/linear-worker-demo.mp4">
    <img src="demo/linear-worker-demo.gif" alt="linear-worker demo — multi-agent onboarding, picking a Linear issue, implementing in an isolated git worktree, second-model PR review with auto-fix, and syncing Linear to In Review" width="860">
  </a>
</p>

<p align="center">
  <a href="https://doronaviguy.github.io/claude-symphony-skill/"><strong>Website</strong></a>
  &nbsp;·&nbsp;
  <a href="https://doronaviguy.github.io/claude-symphony-skill/docs.html"><strong>Documentation</strong></a>
  &nbsp;·&nbsp;
  <a href="demo/linear-worker-demo.mp4"><strong>Watch 1080p HD demo (MP4, 46.5s)</strong></a>
  &nbsp;·&nbsp;
  <a href="demo/poster.png">Poster frame</a>
</p>

---

## Why This Exists

Switching branches to knock out a small ticket usually means stashing half-finished work, waiting on builds, manually updating Linear, and asking teammates to review preventable edge cases.

`linear-worker` splits the workflow cleanly:
- **Isolated execution:** Your main agent session handles triage while all edits, test runs, commits, and PR creation happen inside a clean git worktree branched off `origin/main`. Your primary checkout stays untouched.
- **Cross-model PR review:** Connect two or more coding agents during onboarding (`setup.sh`) so once the builder opens a PR, a **second model** reviews the diff in read-only mode against Linear acceptance criteria and your repo rules — catching bugs before a human teammate ever opens the PR.

## Supported Agents

One canonical skill at [`skills/linear-worker/SKILL.md`](skills/linear-worker/SKILL.md) drives all five agents. This repo wires it out of the box via `.agents/skills/linear-worker` and `.claude/skills/linear-worker` symlinks, and `./install.sh` installs it into any project or global config.

| Agent | Project Path | Global Path | How to Invoke | Worktree Isolation |
|---|---|---|---|---|
| **Claude Code** | `.claude/skills/linear-worker/` | `~/.claude/skills/linear-worker/` | `/linear-worker [args]` | Native `Agent` tool (`isolation: "worktree"`) |
| **OpenAI Codex CLI** | `.agents/skills/linear-worker/` | `~/.agents/skills/linear-worker/` | `$linear-worker [args]` or `/skills` | Native `spawn_agent` / managed worktrees, or `git worktree add` |
| **Google Antigravity** | `.agents/skills/linear-worker/` | `~/.gemini/config/skills/linear-worker/` | `/linear-worker [args]` or natural prompt | Native `invoke_subagent` (`Workspace: "share"` / `"branch"`) or `git worktree add` |
| **OpenCode** | `.opencode/skills/linear-worker/` *(also reads `.agents/skills/` & `.claude/skills/`)* | `~/.config/opencode/skills/linear-worker/` | Built-in `skill` tool or natural prompt | Native subagent delegation + `git worktree add` |
| **Pi** (`pi.dev`) | `.pi/skills/linear-worker/` *(also reads `.agents/skills/`)* | `~/.pi/agent/skills/linear-worker/` *(also reads `~/.agents/skills/`)* | `/skill:linear-worker [args]` or `--skill <path>` | Portable `git worktree add` (`pi -p` for parallel runs) |

Connecting two or more agents in `setup.sh` enables automatic cross-model PR review out of the box. See [`skills/linear-worker/references/agents.md`](skills/linear-worker/references/agents.md) for per-agent discovery, CLI flags, and isolation notes.

---

## Quick Start

### Prerequisites

| Tool | Purpose | Install |
|---|---|---|
| **One or more coding agents** | Runs the skill (connect 2+ for second-model PR review) | Claude Code (`claude`), Codex (`codex`), Antigravity (`agy`), OpenCode (`opencode`), or Pi (`pi`) |
| [`git`](https://git-scm.com/) | Branching and `git worktree` isolation | Built-in / `brew install git` |
| [GitHub CLI](https://cli.github.com/) (`gh`) | Opens PRs, fetches diffs, and posts reviews | `brew install gh && gh auth login` |
| [`jq`](https://jqlang.github.io/jq/) | Parses Linear responses and safely builds GraphQL JSON | `brew install jq` |
| `curl` | Talks to the Linear GraphQL API | Built-in on macOS and Linux |

You also need a Linear account and a personal API key (starts with `lin_api_`) — see [Create a Linear API Key](#2-create-a-linear-api-key) below.

### 1. Install the Skill or Plugin

**Option A — Vercel Skills Finder (`skills.sh` — works across all 5 agents):**

```bash
npx skills add doronaviguy/claude-symphony-skill --skill linear-worker
```

Add `-g` to install globally across repositories.

**Option B — Native Plugin Marketplaces (Claude Code, Codex, Antigravity):**

```bash
# Claude Code (one-step marketplace install on Claude Code 2.1.275+)
/plugin install linear-worker --marketplace doronaviguy/claude-symphony-skill

# OpenAI Codex CLI
codex plugin marketplace add doronaviguy/claude-symphony-skill
codex plugin add linear-worker@linear-worker-marketplace

# Google Antigravity
agy plugin install https://github.com/doronaviguy/claude-symphony-skill
```

**Option C — Clone and run `./install.sh`:**

```bash
git clone https://github.com/doronaviguy/claude-symphony-skill.git
cd claude-symphony-skill

# Install for all 5 agents into your target repository
./install.sh --agent all --scope project --target /path/to/your-repo
```

Useful installer options:

```bash
# Install for specific agents only (comma-separated)
./install.sh --agent claude,codex,antigravity --scope project --target /path/to/your-repo

# Install globally for one agent using a symlink (stays in sync with git pull)
./install.sh --agent claude --scope global --symlink

# Preview changes without writing files
./install.sh --agent all --scope project --target /path/to/your-repo --dry-run

# Remove an installation
./install.sh --agent all --scope project --target /path/to/your-repo --uninstall
```

### 2. Create a Linear API Key

**Don't have a Linear account yet?**
1. Sign up for a free workspace at [linear.app/signup](https://linear.app/signup) and create a team (for example, `ENG`).
2. You do not need to create a project board manually — `setup.sh --create-project` or `/linear-worker track` can create one for you automatically.

**Already have a Linear account (or just created one)?**
1. Open [New Linear API Key](https://linear.app/settings/account/security/api-keys/new) (which redirects to `https://linear.app/<your-workspace>/settings/account/security/api-keys/new`), or navigate to **Settings → Account → Security & access → Personal API keys → New API key**.
2. Enter a label (such as `linear-worker`), choose permissions (full workspace access or read/write issues & projects), and click **Create**.
3. Copy the key right away (it starts with `lin_api_` and is only shown once). Keep it local — never commit it to git.

### 3. Onboarding: Connect Linear & Multiple AIs (`setup.sh`)

Run the bundled setup script from your target repository and paste your `lin_api_...` key when prompted (or add `LINEAR_API_KEY=lin_api_...` to `.env` beforehand):

```bash
# Path depends on where you installed the skill (.agents/skills/... or .claude/skills/...)
./.agents/skills/linear-worker/scripts/setup.sh
```

`setup.sh` validates your Linear API key, resolves your team, project, and workflow state UUIDs automatically, **detects installed coding agent CLIs on your `PATH`** (`claude`, `codex`, `agy`, `opencode`, `pi`), lets you connect multiple AIs together, assigns a **Primary Builder** and a **Second-Model PR Reviewer**, and writes `.linear-worker.json` + `.env`.

Example interactive session:

```text
$ ./.agents/skills/linear-worker/scripts/setup.sh
Authenticated as: Alex Rivera (alex@acme.dev)
Team: ENG — Engineering
Project: API Platform
Base branch: main

Detected coding agent CLIs:
  1) claude       (claude  ) [installed]
  2) codex        (codex   ) [installed]
  3) antigravity  (agy     ) [installed]
  4) opencode     (opencode) [not found]
  5) pi           (pi      ) [not found]
Connect AI agents (comma-separated names/numbers or "all") [default: claude,codex,antigravity]: claude,codex,antigravity
Primary builder agent (claude,codex,antigravity) [default: claude]: claude
Second-model PR reviewer agent (or "none") [default: codex]: codex
Optional reviewer model override for codex [default: CLI default]:
Enable builder auto-fix loop when codex requests changes? [Y/n]: Y
Max review/fix rounds [default: 2]: 2
Install linear-worker skill files into this repo for (claude,codex,antigravity)? [y/N]: y

Agents connected: claude,codex,antigravity (builder: claude, reviewer: codex)
Wrote .linear-worker.json and .env
```

For scripted or non-interactive onboarding, pass flags directly:

```bash
./.agents/skills/linear-worker/scripts/setup.sh \
  --api-key "$LINEAR_API_KEY" \
  --team ENG \
  --project "API Platform" \
  --base-branch main \
  --agents claude,codex,antigravity \
  --builder claude \
  --reviewer codex \
  --auto-fix \
  --max-review-rounds 2 \
  --install-agents \
  --non-interactive
```

Two gitignored files are created at your repository root:
- `.linear-worker.json` — Team, project, base branch, workflow state UUIDs, connected agents, and second-model review policy
- `.env` — Stores `LINEAR_API_KEY=lin_api_...` (preserves existing variables)

Passing `--reviewer none` disables automatic PR review if you only run a single agent. Make sure `.env` and `.linear-worker.json` are listed in your repository's `.gitignore` (see [`.env.example`](.env.example)).

### 4. Run It

Start any connected agent in your repository and invoke `linear-worker`:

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

## Cross-Model PR Review

When two or more agents are connected in `.linear-worker.json`, `linear-worker` automatically inserts an independent **second-model PR review gate** right after `gh pr create` and before moving the Linear ticket to **In Review**.

### How the Handoff Works

1. **Builder ships the PR:** The active agent (for example, **Claude Code**) implements the issue in an isolated worktree, runs tests until green, pushes the branch, and opens a GitHub PR.
2. **Second model reviews in read-only mode:** `scripts/review.sh` fetches the PR diff, Linear issue description and acceptance criteria, and repo rules (`AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md`), then invokes a distinct reviewer CLI in read-only mode (`claude -p --permission-mode plan`, `codex exec -s read-only`, `agy -p --mode plan`, `opencode run`, or `pi -p --no-session --no-tools`). If the active builder matches `review.agent`, `review.sh` automatically selects another distinct agent from `agents.connected`.
3. **Structured review posted to GitHub & Linear:** The reviewer returns a structured verdict (`APPROVE` or `REQUEST_CHANGES`) with concrete file/line findings and posts it to the GitHub PR and Linear issue.
4. **Builder auto-fix loop (when `review.autoFix: true`):** If the reviewer flags blocking issues, the builder applies targeted fixes in the same worktree, adds regression tests, pushes a follow-up commit, and re-runs `review.sh` (up to `review.maxRounds`, default `2`) until approved.
5. **Clean handoff to humans:** Once approved, the ticket moves to **In Review** with both the PR link and second-model review status attached.

### Concrete Agent Pairings

Mix any installed CLIs as builder and reviewer:

| Builder | Second-Model Reviewer | Read-Only Reviewer Invocation | Typical Setup |
|---|---|---|---|
| **Claude Code** | **OpenAI Codex** | `codex exec -s read-only -o <out> -` | `--agents claude,codex --builder claude --reviewer codex` |
| **Google Antigravity** | **Claude Code** | `claude -p --permission-mode plan` | `--agents antigravity,claude --builder antigravity --reviewer claude` |
| **OpenAI Codex** | **Google Antigravity** | `agy -p --mode plan --output-format text` | `--agents codex,antigravity --builder codex --reviewer antigravity` |
| **OpenCode** | **Claude Code** or **Codex** | `claude -p --permission-mode plan` / `codex exec -s read-only` | `--agents opencode,claude --builder opencode --reviewer claude` |
| **Pi** | **Codex** or **Antigravity** | `codex exec -s read-only` / `agy -p --mode plan` | `--agents pi,codex --builder pi --reviewer codex` |

### On-Demand Review & Per-Run Modifiers

Run a second-model review on any existing PR at any time, or override review behavior for a single ticket:

```text
# Review an open PR with a specific second model
> /linear-worker pr-review #87 --reviewer codex

# Find the open PR for a Linear ticket and review it
> /linear-worker pr-review ENG-142

# Override the reviewer for a single implementation run
> /linear-worker ENG-142 --reviewer antigravity

# Force review on (or skip it for trivial copy edits)
> /linear-worker go --with-review
> /linear-worker ENG-151 --no-review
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
3. The builder reads `AGENTS.md` / `CLAUDE.md`, implements the feature with focused commits, and runs the test suite and linter.
4. Once green, it pushes the branch, opens `PR #87`, runs the configured second-model PR review (fixing any blocking findings and re-verifying if `autoFix` is enabled), posts the PR link as a Linear comment, moves the ticket to `In Review`, and cleans up the worktree.

### 2. Independent Cross-Model PR Review on Any PR

You already opened `PR #87` (manually or in another session) and want a fresh second model to audit the diff against the Linear ticket before pinging teammates:

```text
> /linear-worker pr-review #87 --reviewer codex
> /linear-worker pr-review ENG-142 --reviewer antigravity
```

**What happens end-to-end:**
- Resolves the PR number (from `#87` or by searching open PRs for `ENG-142`).
- Runs `scripts/review.sh` in read-only mode with the requested second model against the PR diff, Linear acceptance criteria, and repo conventions.
- Posts structured findings to GitHub and Linear and prints the verdict (`APPROVE` or `REQUEST_CHANGES`).
- If blocking findings are reported and you ask to fix them, switches into an isolated worktree, applies fixes, re-runs tests, pushes, and re-verifies with the reviewer.

### 3. Hands-Off Auto-Pick ("Just Ship the Top Todo")

When you know the queue is already prioritized and you do not want to babysit issue selection:

```text
> /linear-worker go
```

Also accepts `auto` or `next`. It skips the interactive table, picks the highest-priority `Todo` issue, and runs the full build → test → second-model review → PR workflow. If no `Todo` issues exist, it stops and asks before pulling from `Backlog`.

### 4. Parallel Sprint Crunch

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
- Every worker tests, pushes, opens its own PR, runs second-model review (when enabled), and updates its own Linear ticket, ending with a single summary table of PR links, review verdicts, and test statuses.

### 5. Rapid Bugfix or Hotfix From a Linear Bug Report

Turn a bug report into a regression test and verified fix:

```text
> /linear-worker bugfix ENG-188
> /linear-worker hotfix ENG-191
```

**What happens end-to-end:**
- Uses a `fix/ENG-188-...` or `hotfix/ENG-191-...` branch prefix and `fix(ENG-188): ...` commits.
- Writes a failing test that reproduces the reported bug **first**, confirms it fails, then implements the minimal root-cause fix and verifies the suite passes.

### 6. Addressing PR Review Comments Without Losing Context

You are deep in another branch when a teammate leaves feedback on PR #87. Handle the review without touching your current work:

```text
> /linear-worker review #87
> /linear-worker review ENG-142
```

**What happens end-to-end:**
- Fetches the PR metadata and inline review threads via `gh`.
- Checks out `origin/<headRefName>` in a dedicated worktree (`.worktrees/review-87`).
- Addresses each valid comment in focused commits, re-runs tests, pushes (never force-pushes), posts a concise reply on the PR summarizing what changed, updates the Linear issue, and removes the worktree.

### 7. Plan-First / Dry-Run for Ambiguous or High-Risk Tickets

Before touching code on a migration, schema change, or underspecified ticket:

```text
> /linear-worker plan ENG-205
> /linear-worker ENG-205 --dry-run
```

**What happens end-to-end:**
- Fetches the full ticket description, comments, and sub-issues from Linear.
- Inspects the relevant files in the codebase and prints a file-by-file implementation plan, edge cases, and test strategy.
- Makes **zero** mutations — Linear stays untouched, no branch or worktree is created, and no files are edited.

### 8. Mixed-Agent Engineering Teams

If half your team uses Claude Code, two engineers prefer Codex or Antigravity, and someone lives in OpenCode or Pi, you do not need five diverging prompt templates.

Check the canonical skill into your repo once (`./install.sh --agent all --scope project`), and every engineer gets the same workflow:
- Same Linear GraphQL client (`scripts/linear.sh`), cross-model reviewer (`scripts/review.sh`), and `.linear-worker.json` config format
- Same branch naming (`feat/`, `fix/`, `hotfix/`) and conventional commits
- Same test-before-PR gate, second-model review, and Linear status transitions

### 9. Filtered Queues (Tech Debt Fridays, Onboarding, Current Cycle)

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

Supported filter flags: `--label <name>`, `--cycle current`, `--assignee me|unassigned`, `--team <KEY>`, `--project <ID>`, `--all-projects`, plus review overrides `--with-review`, `--no-review`, `--reviewer <agent>`.

### 10. Track Current Conversation (Auto-Create Board & Ticket)

Already deep into debugging or building something in your chat session and realize it is not tracked in Linear yet — or working in a brand-new repo with no Linear board?

```text
# Ensure a board exists, match an existing ticket or create a new one from this chat
> /linear-worker track

# Append current conversation progress directly to an existing ticket
> /linear-worker track ENG-142

# Force a brand-new ticket on a specific board (creates the board if it doesn't exist)
> /linear-worker track --new --board "Payments API"
```

**What happens end-to-end:**
- Runs `scripts/linear.sh ensure-board`: reuses your configured board, matches an existing team project named after the repository, or **creates a new Linear project board automatically** and saves it to `.linear-worker.json`.
- Checks the current git branch, open PR, and `scripts/linear.sh search` for an existing matching ticket.
- If a matching ticket exists, appends a structured progress update (decisions, files touched, PR link, next steps) and syncs workflow state; otherwise creates a cleanly scoped ticket with context, plan, and acceptance criteria.

---

## How It Works

```text
Main Conversation (your checkout stays untouched)
  │
  ├─ 1. scripts/linear.sh config & issues    ──► Show table / auto-pick / plan
  ├─ 2. scripts/linear.sh set-state inProgress
  │
  ▼
Isolated Worktree Builder (native worktree subagent or git worktree add)
  │
  ├─ 3. Branch from latest origin/<base-branch>
  ├─ 4. Read AGENTS.md / CLAUDE.md, implement scoped changes
  ├─ 5. Run tests, linter, typechecker (must pass; up to 3 fix attempts)
  ├─ 6. Commit incrementally, git push -u origin <branch>, gh pr create
  │
  ▼
Second-Model PR Reviewer (distinct read-only agent via scripts/review.sh)
  │
  ├─ 7. Audit diff vs Linear issue & repo rules ──► Post GitHub + Linear review
  │     └─ If REQUEST_CHANGES & autoFix: builder fixes, re-tests, pushes, re-verifies (up to maxRounds)
  │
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
Review:   Approved by codex (1 fix applied)
Status:   In Review
Tests:    25 passed, 0 failed
```

### Safety Guarantees

- **Primary working tree untouched:** All code edits, installs, and test runs happen in an isolated worktree.
- **No destructive git commands:** Never runs `git push --force`, `--force-with-lease`, `git reset --hard` on your primary checkout, or remote branch deletions.
- **Read-only second-model reviews:** `scripts/review.sh` always invokes the reviewer CLI in read-only / plan / no-tools mode so the reviewer can inspect diffs and comment without modifying your repository.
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
│   │   ├── review.sh            # Read-only second-model PR reviewer CLI
│   │   └── setup.sh             # Multi-agent onboarding & config generator
│   └── references/
│       └── agents.md            # Per-agent discovery, invocation & isolation guide
├── .agents/skills/linear-worker -> ../../skills/linear-worker
├── .claude/skills/linear-worker -> ../../skills/linear-worker
├── install.sh                   # Multi-agent project/global installer
├── tests/test_skill.sh          # Automated verification suite
├── site/                        # Website & documentation hub (GitHub Pages)
│   ├── index.html               # Landing page, HD demo player & pairing configurator
│   ├── docs.html                # Full 9-section searchable documentation hub
│   ├── styles.css               # Shared design system (dark-first + light theme)
│   ├── docs.css                 # Documentation 3-column layout & search styling
│   └── app.js                   # Theme toggle, copy buttons & interactive widgets
├── .github/workflows/pages.yml  # GitHub Pages build & deploy workflow
└── demo/
    ├── linear-worker-demo.mp4   # Full 1080p HD demo video (46.5s)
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
  },
  "agents": {
    "connected": ["claude", "codex", "antigravity"],
    "builder": "claude",
    "reviewer": "codex"
  },
  "review": {
    "enabled": true,
    "agent": "codex",
    "model": "",
    "autoFix": true,
    "maxRounds": 2,
    "postToGithub": true,
    "postToLinear": true
  }
}
```

- Set `"project": null` to pull across the entire team instead of a single project.
- To disable second-model PR review (or when running `setup.sh --reviewer none`), set `"agents.reviewer": null`, `"review.enabled": false`, `"review.agent": ""`, and `"review.autoFix": false`.

### Environment Overrides (`.env`)

`scripts/linear.sh` loads `.env` from the repository root automatically. Environment variables override `.linear-worker.json` when set:

```bash
LINEAR_API_KEY=lin_api_your_key_here

# Optional Linear overrides
# LINEAR_TEAM_KEY=ENG
# LINEAR_PROJECT_ID=
# LINEAR_BASE_BRANCH=main

# Optional second-model PR review overrides
# LINEAR_WORKER_BUILDER=claude
# LINEAR_WORKER_REVIEWER=codex
# LINEAR_WORKER_REVIEWER_MODEL=
# LINEAR_WORKER_MAX_DIFF_BYTES=60000
```

### Using `linear.sh` and `review.sh` Directly

You can run the bundled CLIs directly from your terminal to inspect Linear or trigger a second-model PR review outside an agent session:

```bash
# Linear GraphQL helper
./skills/linear-worker/scripts/linear.sh config
./skills/linear-worker/scripts/linear.sh issues --format table
./skills/linear-worker/scripts/linear.sh issues --label bug --cycle current
./skills/linear-worker/scripts/linear.sh issue ENG-142
./skills/linear-worker/scripts/linear.sh search "webhook" --format table
./skills/linear-worker/scripts/linear.sh ensure-board --name "API Platform"
./skills/linear-worker/scripts/linear.sh create-project --name "Payments API" --team ENG --save
./skills/linear-worker/scripts/linear.sh set-state ENG-142 inReview
./skills/linear-worker/scripts/linear.sh update-issue ENG-142 --priority 2 --state inProgress
./skills/linear-worker/scripts/linear.sh comment ENG-142 "PR ready: https://github.com/..."
./skills/linear-worker/scripts/linear.sh create-issue --title "Follow-up: add metrics" --parent ENG-142

# Second-model PR reviewer
./skills/linear-worker/scripts/review.sh 87 --issue ENG-142 --reviewer codex --post-github --post-linear
./skills/linear-worker/scripts/review.sh 87 --builder claude --reviewer antigravity --format json
./skills/linear-worker/scripts/review.sh 87 --reviewer claude --model sonnet --dry-run
```

`review.sh` exit codes: `0` when the verdict is `APPROVE` (or on `--dry-run`), `2` when the verdict is `REQUEST_CHANGES`, and `1` on runtime or configuration errors.

### Tailoring `SKILL.md` to Your Team

The worker automatically reads your repo's `AGENTS.md`, `CLAUDE.md`, and `CONTRIBUTING.md`, so most repo-specific rules (test commands, style guides, architecture notes) already live where they belong.

If you want to customize the workflow itself — such as enforcing `feature/` instead of `feat/` branches, adding a PR checklist section, or changing how follow-up sub-issues are filed — edit `SKILL.md` in your installed skill directory (or fork this repo and install with `./install.sh --symlink`).

---

## Troubleshooting & FAQ

**`linear.sh config` shows `apiKey: "unset"` or returns a 401 error**
Check that `.env` exists at the repository root and contains `LINEAR_API_KEY=lin_api_...`, or export `LINEAR_API_KEY` in your shell. Re-run `setup.sh` to validate the key against Linear's `viewer` endpoint.

**GitHub rejects the second-model PR review because both builder and reviewer use my GitHub account**
GitHub blocks `--approve` and `--request-changes` on your own pull requests. When `review.sh --post-github` encounters a self-review rejection, it automatically falls back to `gh pr review --comment` so the structured review is still posted on the PR — while still returning exit code `0` (`APPROVE`) or `2` (`REQUEST_CHANGES`) so the builder auto-fix loop works normally.

**The configured reviewer CLI is not installed, or matches the agent I am currently running**
- If `--builder` matches `review.agent`, `review.sh` automatically selects another distinct agent from `agents.connected` in `.linear-worker.json`.
- If the reviewer CLI (`claude`, `codex`, `agy`, `opencode`, or `pi`) is missing from `PATH`, install that CLI, pass a different one with `--reviewer <agent>`, skip review for a single run with `--no-review`, or re-run `setup.sh` to update your connected agents.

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
