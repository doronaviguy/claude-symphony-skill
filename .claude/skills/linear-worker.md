---
name: linear-worker
description: Pick a Linear issue, implement it on a branch, run tests, create a PR, and move the ticket to review.
---

## Linear API Configuration

**IMPORTANT:** Before running any curl commands, read the API key from `.env` in the repo root:
```bash
LINEAR_API_KEY=$(grep LINEAR_API_KEY .env | cut -d= -f2)
```

```
LINEAR_PROJECT_SLUG=a74f83e9f4e4
LINEAR_PROJECT_ID=5f554543-2fd4-48a3-88e6-43bf5b737c98
LINEAR_TEAM_ID=3be81303-5716-4681-a21a-c8746e1555bc
LINEAR_TEAM_KEY=CLA
```

### Workflow State IDs

| State | ID | Type |
|-------|----|------|
| Backlog | `353db2d7-5e30-4ce2-9065-58c31703732a` | backlog |
| Todo | `64e8ce8a-65f7-4b28-bdb7-c06c7fb57df6` | unstarted |
| In Progress | `2c4e31d0-4cf3-415c-a852-9083906230cd` | started |
| In Review | `d3e639c6-0099-4e67-bd8e-107e7be399a6` | started |
| Done | `63fdc354-d5cd-4465-8dee-e9a191a2a2cb` | completed |
| Canceled | `c9cb5dcc-7ed0-411c-b729-6a6d18a9e8d9` | canceled |

## Execution Model

**This skill MUST be run as a subagent using the Agent tool.** The main conversation handles Steps 1-3 (issue selection, status update, branch creation), then launches a subagent in a worktree to do the heavy implementation work (Steps 4-8).

## Instructions

### Step 1: Fetch open issues from Linear (main conversation)

Query the Linear GraphQL API for unstarted/backlog issues in the project, sorted by priority (highest first), then by creation date (oldest first):

```bash
curl -s -X POST https://api.linear.app/graphql \
  -H "Content-Type: application/json" \
  -H "Authorization: $LINEAR_API_KEY" \
  -d '{"query": "{ project(id: \"5f554543-2fd4-48a3-88e6-43bf5b737c98\") { issues(filter: { state: { type: { in: [\"unstarted\", \"backlog\"] } } }, orderBy: updatedAt, first: 10) { nodes { id identifier title state { id name } description priority labels { nodes { name } } } } } }"}'
```

Present the issues to the user in a table:

| # | Identifier | Title | Priority | State |
|---|------------|-------|----------|-------|

Ask the user which issue to work on, or auto-pick the highest priority "Todo" issue if the user said to just go.

### Step 2: Move issue to "In Progress" (main conversation)

```bash
curl -s -X POST https://api.linear.app/graphql \
  -H "Content-Type: application/json" \
  -H "Authorization: $LINEAR_API_KEY" \
  -d '{"query": "mutation { issueUpdate(id: \"ISSUE_ID\", input: { stateId: \"2c4e31d0-4cf3-415c-a852-9083906230cd\" }) { success issue { identifier title state { name } } } }"}'
```

### Step 3: Launch subagent (main conversation)

Use the **Agent tool** to spawn a `general-purpose` subagent with `isolation: "worktree"`. Pass the following context in the prompt:

- The issue identifier (e.g., `CLA-5`)
- The issue title
- The full issue description (the plan)
- The branch name to create: `feature/CLA-XX-short-kebab-description`
- The Linear issue ID (UUID) for status updates
- All Linear API configuration from this skill

The subagent prompt should instruct it to execute Steps 4-8 below.

### Step 4: Create a feature branch (subagent)

Derive a branch name from the issue identifier and title:
- Format: `feature/CLA-XX-short-kebab-description`
- Example: `feature/CLA-5-init-nextjs-project`

```bash
git fetch origin main
git checkout -b feature/CLA-XX-description origin/main
```

### Step 5: Implement the feature (subagent)

Read the issue description carefully — it should contain a plan or requirements.

- If the description contains a detailed plan, follow it step by step
- If the description is high-level, plan first then implement
- Make focused, incremental commits as you go
- Follow all architectural rules from CLAUDE.md

### Step 6: Run tests (subagent)

Run the full test suite for the areas changed. All tests must pass with zero failures. If tests fail, fix them before proceeding.

### Step 7: Commit and push (subagent)

Stage and commit all changes with a descriptive message referencing the Linear issue:

```bash
git add <specific files>
git commit -m "$(cat <<'EOF'
feat(CLA-XX): short description of what was done

Longer explanation if needed.

Linear: CLA-XX

Co-Authored-By: Claude Opus 4.6 <noreply@anthropic.com>
EOF
)"
git push -u origin feature/CLA-XX-description
```

### Step 8: Create a Pull Request (subagent)

Create a PR using `gh`:

```bash
gh pr create --title "feat(CLA-XX): short description" --body "$(cat <<'EOF'
## Summary
- What was implemented and why

## Linear Issue
[CLA-XX](https://linear.app/claude-symphony/issue/CLA-XX)

## Test plan
- [ ] Unit tests pass
- [ ] E2E tests pass (if applicable)

🤖 Generated with [Claude Code](https://claude.ai/code)
EOF
)"
```

### Step 9: Move issue to "In Review" (subagent)

```bash
curl -s -X POST https://api.linear.app/graphql \
  -H "Content-Type: application/json" \
  -H "Authorization: $LINEAR_API_KEY" \
  -d '{"query": "mutation { issueUpdate(id: \"ISSUE_ID\", input: { stateId: \"d3e639c6-0099-4e67-bd8e-107e7be399a6\" }) { success issue { identifier title state { name } } } }"}'
```

Also add a comment on the Linear issue with a link to the PR:

```bash
curl -s -X POST https://api.linear.app/graphql \
  -H "Content-Type: application/json" \
  -H "Authorization: $LINEAR_API_KEY" \
  -d '{"query": "mutation { commentCreate(input: { issueId: \"ISSUE_ID\", body: \"PR created: PR_URL\" }) { success } }"}'
```

### Step 10: Report completion (subagent returns to main, main prints)

The subagent should return a summary. The main conversation then prints:

```
Linear Worker Complete
━━━━━━━━━━━━━━━━━━━━━━━
Issue:    CLA-XX — Title
Branch:   feature/CLA-XX-description
PR:       https://github.com/...
Status:   In Review
Tests:    XX passed, 0 failed
```

## Error Handling

- If the Linear API returns an error, print the full response and stop
- If no open issues are found, inform the user
- If tests fail after implementation, fix and re-run (up to 3 attempts), then ask the user
- If git push fails (e.g., branch exists), inform the user and suggest next steps
- Never force-push or use destructive git operations

## Guidelines

- Pick "Todo" issues before "Backlog" issues (Todo = triaged and ready)
- Keep the implementation focused on what the ticket describes
- Follow CLAUDE.md architectural rules strictly
- Make multiple small commits rather than one giant commit
- If the ticket's plan is unclear or incomplete, ask the user before implementing
- The subagent runs in a worktree for isolation — changes won't affect the user's working directory
