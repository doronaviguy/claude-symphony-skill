---
name: linear-worker
description: Pick Linear issues, implement them in isolated git worktrees, run tests, open GitHub pull requests, and move tickets to In Review. Supports interactive pick, auto-pick, specific ticket, parallel batch, bugfix/hotfix, PR review follow-up, plan-only dry-run, and filtered queues across Claude Code, Codex, Antigravity, OpenCode, and Pi.
license: MIT
compatibility: Requires git, gh (GitHub CLI), jq, curl, and a LINEAR_API_KEY in .env or environment.
metadata:
  author: doronaviguy
  version: "2.0.0"
---

# Linear Worker

End-to-end Linear-to-PR execution workflow. Keeps your primary working tree untouched by doing all code edits, test runs, commits, and PR creation inside an isolated git worktree.

## Configuration & Helper Scripts

This skill ships with two portable helper scripts located alongside this `SKILL.md`:

- `scripts/linear.sh` — Safe Linear GraphQL CLI (loads `LINEAR_API_KEY` from environment or `.env`, reads `.linear-worker.json`, builds all JSON safely via `jq`, and resolves teams/issues/states dynamically).
- `scripts/setup.sh` — Validates `LINEAR_API_KEY`, discovers your Linear team/project/workflow states, and writes `.linear-worker.json` + `.env`.

Resolve `SKILL_DIR` to the directory containing this `SKILL.md` (for example `skills/linear-worker`, `.agents/skills/linear-worker`, or `.claude/skills/linear-worker`), and invoke scripts via `"$SKILL_DIR/scripts/linear.sh"`.

**First-run check:** Before querying Linear, run `"$SKILL_DIR/scripts/linear.sh" config`.
- If `apiKey` is `"unset"` or `.linear-worker.json` is missing (and neither `LINEAR_TEAM_ID` nor `LINEAR_TEAM_KEY` is set), tell the user to run `"$SKILL_DIR/scripts/setup.sh"` (or help them run it) before continuing.
- Never print, echo, or commit `LINEAR_API_KEY`, `.env`, or `.linear-worker.json`.

## Workflow Modes

Parse the user's invocation arguments or natural-language request into one of these modes:

| Mode | Trigger Examples | Behavior |
|---|---|---|
| **Interactive pick** (default) | `/linear-worker`, `$linear-worker`, `/skill:linear-worker` | List open issues in a table and ask which one to work on. |
| **Auto-pick** | `go`, `auto`, `next` | Automatically select the highest-priority `Todo` (`unstarted`) issue and ship it end-to-end. |
| **Specific ticket** | `ENG-42` | Fetch `ENG-42` directly and execute it. |
| **Parallel batch** | `batch 3`, `ENG-42 ENG-43 ENG-44` | Select up to `N` independent issues (or the named list) and run one isolated worktree worker per issue concurrently (confirm selection first unless `auto` was specified). |
| **Bugfix / hotfix** | `bugfix ENG-42`, `hotfix ENG-42`, `--label bug` | Use `fix/` (or `hotfix/`) branch prefix. Write a failing reproduction test first, then fix the root cause and verify the test passes. |
| **PR review follow-up** | `review ENG-42`, `review #87` | Check out the existing PR branch in an isolated worktree, inspect all unresolved review comments (`gh pr view` / `gh api`), fix each item with focused commits, re-run tests, push, and reply on the PR and Linear issue. |
| **Plan-only / dry-run** | `plan ENG-42`, `--dry-run` | Fetch the issue, inspect the codebase, and output a concrete file-by-file plan and test strategy. Do **not** change Linear status, create branches, or edit code. |
| **Filtered queue** | `--label tech-debt`, `--cycle current`, `--assignee me`, `--assignee unassigned`, `--team ENG`, `--all-projects` | Pass filter flags to `scripts/linear.sh issues` before presenting or auto-picking. |

## Isolation Strategy (Agent-Aware)

The main conversation handles issue discovery, selection, planning, and final reporting. All implementation happens in an isolated git worktree so the user's working tree stays clean.

Choose the isolation mechanism supported by your runtime (see `references/agents.md` for details):

1. **Claude Code** — Spawn a `general-purpose` subagent with the `Agent` tool and `isolation: "worktree"`. Pass the full issue JSON/summary, branch name, base branch, mode, and `SKILL_DIR` path.
2. **Google Antigravity** — Delegate with `invoke_subagent` using an isolated workspace (`Workspace: "share"` or `"branch"`), or create a git worktree directly if running inline.
3. **OpenAI Codex CLI** — Use native `spawn_agent` / managed worktrees when available; otherwise use the standard `git worktree` fallback below.
4. **OpenCode & Pi (and portable fallback for any agent)** — Create an isolated worktree directly:
   ```bash
   BASE_BRANCH="${LINEAR_BASE_BRANCH:-$(jq -r '.defaultBaseBranch // "main"' .linear-worker.json 2>/dev/null || echo main)}"
   git fetch origin "$BASE_BRANCH"
   mkdir -p .worktrees
   git worktree add ".worktrees/${BRANCH_SLUG}" -b "$BRANCH_NAME" "origin/${BASE_BRANCH}"
   ```
   Perform all edits, tests, commits, pushes, and `gh pr create` inside `.worktrees/${BRANCH_SLUG}`. After the PR is created and Linear is updated, clean up the worktree with:
   ```bash
   git worktree remove ".worktrees/${BRANCH_SLUG}"
   ```

When executing **Parallel batch** mode, give every issue its own distinct branch and worktree directory (`.worktrees/<issue-slug>` or native worktree subagent). Never let two workers touch the same worktree or branch.

## Execution Steps

### Step 1: Select Issue(s) (Main Conversation)

- For **Specific ticket** (`ENG-42`), fetch full details:
  ```bash
  "$SKILL_DIR/scripts/linear.sh" issue ENG-42
  ```
- For **PR review follow-up** (`review ENG-42` or `review #87`), locate the open PR via `gh pr list --search "ENG-42"` or `gh pr view 87 --json number,headRefName,url,title,reviews,comments` and jump to the **PR Review Follow-Up** flow below.
- Otherwise, list open issues (supports `--label`, `--cycle`, `--assignee`, `--team`, `--project`, `--all-projects`, `--limit`):
  ```bash
  "$SKILL_DIR/scripts/linear.sh" issues --format table
  ```
  - Always prioritize `Todo` (`unstarted`) over `Backlog`, then highest priority (`Urgent` -> `High` -> `Medium` -> `Low` -> `None`), then oldest created first. (`linear.sh issues` sorts in this exact order.)
  - In **Interactive pick** mode, show the table and ask the user to pick an issue number or identifier.
  - In **Auto-pick** mode, pick the top `Todo` issue (if none are `Todo`, inform the user before pulling from `Backlog`).
  - Fetch full issue details (including description, comments, sub-issues, and URL) via `"$SKILL_DIR/scripts/linear.sh" issue <IDENTIFIER>`.
  - If the issue description is ambiguous or missing critical acceptance criteria, ask concise clarifying questions before implementing.

If in **Plan-only / dry-run** mode: inspect the relevant codebase files, present a clear implementation plan (files to modify, key design choices, edge cases, and tests to run), and stop here.

### Step 2: Move Issue to "In Progress"

```bash
"$SKILL_DIR/scripts/linear.sh" set-state "<IDENTIFIER>" inProgress
```

### Step 3: Create Isolated Branch & Worktree

Derive a clean branch name from the issue identifier, mode, and title:
- Standard feature/chore: `feat/<IDENTIFIER>-<short-kebab-title>` (or `feature/<IDENTIFIER>-<short-kebab-title>` if the repo uses `feature/`)
- Bugfix: `fix/<IDENTIFIER>-<short-kebab-title>`
- Hotfix: `hotfix/<IDENTIFIER>-<short-kebab-title>`
- If Linear provides a non-empty `branchName` field and no mode prefix overrides it, you may use it or standardize to the format above.

Always branch from the latest `origin/<base-branch>` inside the isolated worktree (never directly on the user's checkout).

### Step 4: Implement & Verify

1. Read repository instructions (`AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md`, or equivalent) and follow existing code style and architecture.
2. Keep changes strictly scoped to the Linear issue. Do not refactor unrelated code.
3. In **Bugfix / hotfix** mode, write a regression test that reproduces the bug first, confirm it fails, then implement the fix and confirm it passes.
4. Make small, focused, logical commits as you complete distinct pieces of work.
5. Run the relevant test suite, linter, and typechecker (if configured in the repo). All checks must pass with zero failures before opening a PR.
   - If tests fail, diagnose and fix (up to 3 attempts). If still failing after 3 attempts, stop, leave the worktree intact, and report the failure details to the user.

### Step 5: Commit & Push

Stage only intended files (never `.env`, `.linear-worker.json`, or temporary worktree artifacts). Use clear conventional commit messages referencing the Linear issue:

```bash
git add <specific-files>
git commit -m "$(cat <<'EOF'
feat(<IDENTIFIER>): <concise summary>

<optional explanation of key decisions>

Linear: <IDENTIFIER>
EOF
)"
git push -u origin "<BRANCH_NAME>"
```

Use `fix(<IDENTIFIER>): ...` for bugfixes/hotfixes, `chore(...)`, `docs(...)`, or `refactor(...)` as appropriate. Do not add agent-specific marketing banners or hardcoded model co-author footers unless the repository explicitly requires them.

### Step 6: Open Pull Request

Use the issue's actual `.url` returned by Linear (never hardcode a workspace URL):

```bash
gh pr create \
  --base "<BASE_BRANCH>" \
  --title "<type>(<IDENTIFIER>): <short description>" \
  --body "$(cat <<'EOF'
## Summary
- <Key change 1>
- <Key change 2>

## Linear Issue
[<IDENTIFIER>](<ISSUE_URL>)

## Verification
- <Exact test / lint / build commands run and their results>
EOF
)"
```

Capture the created PR URL from `gh pr create`.

### Step 7: Move Issue to "In Review" & Comment PR Link

```bash
"$SKILL_DIR/scripts/linear.sh" set-state "<IDENTIFIER>" inReview
"$SKILL_DIR/scripts/linear.sh" comment "<IDENTIFIER>" "Pull request ready for review: ${PR_URL}"
```

If you discovered follow-up work that is out of scope for the current ticket, you can optionally file a linked sub-issue with `"$SKILL_DIR/scripts/linear.sh" create-issue --parent "<IDENTIFIER>" --title "..."` (only when helpful and clearly noted in the summary).

### Step 8: Clean Up & Report Summary

If you created a manual git worktree under `.worktrees/`, remove it once pushed and verified:
```bash
git worktree remove ".worktrees/${BRANCH_SLUG}"
```

Print a concise completion summary:

```text
Linear Worker Complete
━━━━━━━━━━━━━━━━━━━━━━━
Issue:    <IDENTIFIER> — <Title>
Branch:   <BRANCH_NAME>
PR:       <PR_URL>
Status:   In Review
Tests:    <summary of tests passed>
```

For **Parallel batch** mode, print one compact summary table covering every processed issue, its PR link, test status, and any issue that needs manual attention.

## PR Review Follow-Up Flow (`review <ID|#PR>`)

1. Find the PR (`gh pr view <PR> --json number,headRefName,baseRefName,url,title`) and inspect both PR comments and inline review threads (`gh api repos/{owner}/{repo}/pulls/<PR>/comments`).
2. Fetch and check out `origin/<headRefName>` in an isolated worktree (`git worktree add .worktrees/review-<PR> -B <headRefName> origin/<headRefName>`).
3. Address each valid review comment cleanly with focused commits; note any questions or disagreements clearly instead of guessing.
4. Run the full relevant test suite and push to `<headRefName>` (never force-push).
5. Post a concise summary comment on the PR (`gh pr comment`) listing what changed, add a brief update on the Linear issue via `linear.sh comment`, and clean up the worktree.

## Safety & Error Handling

- **No destructive git commands**: Never force-push (`--force`, `--force-with-lease`), never run `git reset --hard` on the user's primary worktree, and never delete unmerged remote branches.
- **No secret leakage**: Never print `LINEAR_API_KEY`, never commit `.env` or `.linear-worker.json`.
- **Linear API errors**: If `scripts/linear.sh` exits non-zero, surface the exact error message and stop — do not fabricate state transitions.
- **Empty queue**: If no matching issues are returned, report the active filters and stop cleanly.
- **Push conflicts**: If `git push` is rejected because the branch already exists remotely, inform the user and suggest pulling/rebasing or choosing a new branch name rather than force-pushing.
