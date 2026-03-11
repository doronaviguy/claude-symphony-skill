# Claude Symphony Skill: Linear Worker

A demonstration of how to build a **Claude Code Skill** that orchestrates an end-to-end development workflow — from picking a Linear issue to shipping a PR.

## What This Does

When you type `/linear-worker` in Claude Code, it:

```
Linear (Backlog/Todo) → Pick Issue → In Progress → Create Branch → Implement → Test → PR → In Review
```

1. Fetches open issues from your Linear project
2. Lets you pick one (or auto-picks highest priority)
3. Moves the ticket to "In Progress"
4. Spawns an isolated subagent in a git worktree
5. The subagent creates a feature branch, implements the ticket, runs tests
6. Pushes the branch, creates a GitHub PR
7. Moves the ticket to "In Review" and comments the PR link

Your working directory is never touched — all work happens in an isolated worktree.

## Architecture

```
Main Conversation                    Subagent (worktree)
─────────────────                    ───────────────────
1. Fetch Linear issues
2. User picks issue
3. Move to "In Progress"
4. Launch Agent tool ──────────────→ 5. Create feature branch
                                     6. Implement the feature
                                     7. Run tests
                                     8. Commit & push
                                     9. Create PR (gh)
                                    10. Move to "In Review"
                     ←────────────── Return summary
11. Print completion report
```

The split matters: steps 1-3 happen interactively in the main conversation (user picks the issue). Steps 5-10 run autonomously in a worktree subagent, so Claude can do heavy implementation work without polluting your context window or working directory.

## Setup Guide

### Prerequisites

- [Claude Code](https://docs.anthropic.com/en/docs/claude-code) installed and authenticated
- [GitHub CLI](https://cli.github.com/) (`gh`) installed and authenticated
- A [Linear](https://linear.app) account with an API key
- A GitHub repository to work in

### Step 1: Create a Linear Project

1. Go to [Linear](https://linear.app) and create a new workspace (or use an existing one)
2. Create a **Team** (e.g., "My Team" with key `MYTEAM`)
3. Create a **Project** under that team (e.g., "Todo App")
4. Note down your **Team key** — it's the prefix for issues (e.g., `MYTEAM-1`)

### Step 2: Get Your Linear API Key

1. Go to **Settings → API** in Linear (or visit `https://linear.app/settings/api`)
2. Click **Create Key**
3. Give it a label (e.g., "Claude Code")
4. Copy the key — it starts with `lin_api_`

### Step 3: Collect Linear IDs

You need several IDs to configure the skill. Use the Linear GraphQL API explorer at `https://studio.apollographql.com` or run these curl commands:

**Get your Team ID:**

```bash
curl -s -X POST https://api.linear.app/graphql \
  -H "Content-Type: application/json" \
  -H "Authorization: YOUR_API_KEY" \
  -d '{"query": "{ teams { nodes { id name key } } }"}' | jq .
```

**Get your Project ID and slug:**

```bash
curl -s -X POST https://api.linear.app/graphql \
  -H "Content-Type: application/json" \
  -H "Authorization: YOUR_API_KEY" \
  -d '{"query": "{ projects(filter: { name: { contains: \"YOUR_PROJECT_NAME\" } }) { nodes { id name slugId } } }"}' | jq .
```

**Get Workflow State IDs (for your team):**

```bash
curl -s -X POST https://api.linear.app/graphql \
  -H "Content-Type: application/json" \
  -H "Authorization: YOUR_API_KEY" \
  -d '{"query": "{ workflowStates(filter: { team: { key: { eq: \"YOUR_TEAM_KEY\" } } }) { nodes { id name type } } }"}' | jq .
```

This returns states like Backlog, Todo, In Progress, In Review, Done, Canceled — each with an ID and type.

### Step 4: Install the Skill

Copy the skill file into your target repository:

```bash
# In your project repo
mkdir -p .claude/skills
cp path/to/linear-worker.md .claude/skills/linear-worker.md
```

Then edit `.claude/skills/linear-worker.md` and replace the placeholder values with your actual IDs:

| Placeholder | Replace With |
|-------------|-------------|
| `LINEAR_API_KEY` | Your `lin_api_...` key |
| `YOUR_PROJECT_ID` | Project UUID from Step 3 |
| `YOUR_PROJECT_SLUG` | Project slug from Step 3 |
| `YOUR_TEAM_ID` | Team UUID from Step 3 |
| `YOUR_TEAM_KEY` | Team key (e.g., `MYTEAM`) |
| `BACKLOG_STATE_ID` | Backlog workflow state UUID |
| `TODO_STATE_ID` | Todo workflow state UUID |
| `IN_PROGRESS_STATE_ID` | In Progress workflow state UUID |
| `IN_REVIEW_STATE_ID` | In Review workflow state UUID |
| `DONE_STATE_ID` | Done workflow state UUID |
| `CANCELED_STATE_ID` | Canceled workflow state UUID |

### Step 5: Create Issues in Linear

Create a few issues in your Linear project. For best results, write detailed descriptions that serve as implementation plans. Example:

> **Title:** Add user authentication with JWT
>
> **Description:**
> 1. Install `jsonwebtoken` and `bcrypt` packages
> 2. Create `src/auth/` module with login/register handlers
> 3. Add JWT middleware to protect routes
> 4. Add tests for auth flows
> 5. Update README with auth documentation

The more detail in the description, the better Claude can implement it autonomously.

### Step 6: Run It

```bash
claude
> /linear-worker
```

Claude will fetch your open issues, you pick one, and it handles the rest.

## Demo: Todo App

This repository includes a simple todo app used to demonstrate the workflow. See the [demo video](./demo/) for a walkthrough of:

1. Setting up Linear with todo app tickets
2. Running `/linear-worker` to pick and implement an issue
3. Watching Claude create a branch, implement, test, and PR — all autonomously

## File Structure

```
.claude/
  skills/
    linear-worker.md    # The skill definition (template — fill in your IDs)
README.md               # This file
```

## Security Notes

- The skill file contains your Linear API key in plaintext. Add `.claude/skills/linear-worker.md` to `.gitignore` if the repo is public, or use a private repository.
- The API key only needs read/write access to issues and comments — no admin permissions required.
- The subagent runs in an isolated git worktree. It cannot modify your working directory.

## How Skills Work

Claude Code Skills are markdown files in `.claude/skills/` that define reusable workflows. When you type `/skill-name`, Claude reads the skill file and follows its instructions.

Key concepts used in this skill:
- **Frontmatter** (`name`, `description`): Registers the skill as a slash command
- **Agent tool with worktree isolation**: Spawns a subprocess with its own copy of the repo
- **Multi-step orchestration**: Main conversation handles interactive parts, subagent handles autonomous work
- **External API integration**: Uses `curl` to interact with Linear's GraphQL API
- **GitHub CLI**: Uses `gh` for PR creation

## License

MIT
