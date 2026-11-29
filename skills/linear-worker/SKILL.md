---
name: linear-worker
description: Multi-agent project workflow for Linear and GitHub. Use when picking or auto-picking Linear issues, tracking a conversation into a new or existing Linear ticket (creating a project board automatically if none exists), implementing features or bugfixes in isolated git worktrees, running tests, opening GitHub PRs, or running automated second-model PR reviews with an auto-fix loop across Claude Code, Codex, Antigravity, OpenCode, and Pi coding agents.
license: MIT
compatibility: Requires git, gh (GitHub CLI), jq, curl, and a LINEAR_API_KEY in .env or environment. Second-model PR review uses a second installed coding agent CLI (claude, codex, agy, opencode, or pi).
metadata:
  author: doronaviguy
  version: "2.2.0"
  category: project-workflow
  tags: "project, workflow, agents, multi-agent, linear, git-worktree, pull-request, code-review"
---

# Linear Worker

End-to-end Linear-to-PR execution workflow with optional cross-model PR review. Keeps your primary working tree untouched by doing all code edits, test runs, commits, and PR creation inside an isolated git worktree.

## Configuration & Helper Scripts

This skill ships with three portable helper scripts located alongside this `SKILL.md`:

- `scripts/linear.sh` — Safe Linear GraphQL CLI (loads `LINEAR_API_KEY` from environment or `.env`, reads `.linear-worker.json`, builds all JSON safely via `jq`, and resolves teams/issues/states dynamically).
- `scripts/setup.sh` — Validates `LINEAR_API_KEY`, discovers your Linear team/project/workflow states, detects installed coding agent CLIs, configures multi-agent builder + second-model reviewer pairings, and writes `.linear-worker.json` + `.env`.
- `scripts/review.sh` — Runs an independent second-model PR review in read-only mode against the PR diff, Linear acceptance criteria, and repo rules, then optionally posts structured findings to GitHub (`gh pr review`) and Linear.

Resolve `SKILL_DIR` to the directory containing this `SKILL.md` (for example `skills/linear-worker`, `.agents/skills/linear-worker`, or `.claude/skills/linear-worker`), and invoke scripts via `"$SKILL_DIR/scripts/linear.sh"` and `"$SKILL_DIR/scripts/review.sh"`.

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
| **Cross-Model PR Review** | `pr-review #87`, `pr-review ENG-142 --reviewer codex` | Run an independent second-model review on an existing PR via `scripts/review.sh`, post structured findings to GitHub & Linear, and optionally fix blocking items. |
| **PR review follow-up** | `review ENG-42`, `review #87` | Check out the existing PR branch in an isolated worktree, inspect all unresolved review comments (`gh pr view` / `gh api`), fix each item with focused commits, re-run tests, push, and reply on the PR and Linear issue. |
| **Plan-only / dry-run** | `plan ENG-42`, `--dry-run` | Fetch the issue, inspect the codebase, and output a concrete file-by-file plan and test strategy. Do **not** change Linear status, create branches, or edit code. |
| **Track conversation** | `track`, `track ENG-42`, `track --new`, `track --board "Web App"` | Ensure a Linear project board exists (creating one automatically if none is configured), match the current conversation/branch to an existing ticket to update it, or create a well-scoped new ticket on the board. |
| **Filtered queue** | `--label tech-debt`, `--cycle current`, `--assignee me`, `--assignee unassigned`, `--team ENG`, `--all-projects` | Pass filter flags to `scripts/linear.sh issues` before presenting or auto-picking. |

**Review Modifiers (combinable with any execution mode):**
- `--with-review` — Force the second-model PR review step after opening the PR, even if `review.enabled` is `false` in `.linear-worker.json`.
- `--no-review` — Skip the second-model PR review step for this run, even if `review.enabled` is `true`.
- `--reviewer <agent>` — Override the reviewer agent (`claude`, `codex`, `antigravity`, `opencode`, `pi`) for this run (implies `--with-review`).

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
   Perform all edits, tests, commits, pushes, and `gh pr create` inside `.worktrees/${BRANCH_SLUG}`. After the PR is created, reviewed, and Linear is updated, clean up the worktree with:
   ```bash
   git worktree remove ".worktrees/${BRANCH_SLUG}"
   ```

When executing **Parallel batch** mode, give every issue its own distinct branch and worktree directory (`.worktrees/<issue-slug>` or native worktree subagent). Never let two workers touch the same worktree or branch.

## Execution Steps

### Step 1: Select Issue(s) (Main Conversation)

- For **Track conversation** (`track`, `track ENG-42`, `track --new`, `track --board "<Name>"`), jump directly to the **Track Conversation Flow** below.
- For **Cross-Model PR Review** (`pr-review #87` or `pr-review ENG-142 --reviewer codex`), jump directly to the **Cross-Model PR Review Flow** below.
- For **PR review follow-up** (`review ENG-42` or `review #87`), locate the open PR via `gh pr list --search "ENG-42"` or `gh pr view 87 --json number,headRefName,url,title,reviews,comments` and jump to the **PR Review Follow-Up Flow** below.
- For **Specific ticket** (`ENG-42`), fetch full details:
  ```bash
  "$SKILL_DIR/scripts/linear.sh" issue ENG-42
  ```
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

Capture the created PR URL and PR number from `gh pr create`.

### Step 7: Second-Model PR Review & Auto-Fix Loop

Check whether cross-model review should run:
- Run if `--with-review` or `--reviewer <agent>` was passed, OR if `.linear-worker.json` has `review.enabled == true` (unless `--no-review` was passed).
- Skip cleanly (recording `Review: Skipped`) if disabled or `--no-review` was passed.

When enabled:
1. Run `scripts/review.sh` passing the PR number, Linear issue identifier, and current runtime agent as `--builder` so `review.sh` automatically guarantees a distinct second-model reviewer:
   ```bash
   "$SKILL_DIR/scripts/review.sh" "<PR_NUMBER>" \
     --issue "<IDENTIFIER>" \
     --builder "<CURRENT_AGENT>" \
     --post-github \
     --post-linear
   ```
   (Omit `--post-github` or `--post-linear` if `.linear-worker.json` sets `review.postToGithub: false` or `review.postToLinear: false`; add `--reviewer <agent>` if the user passed an override.)
2. Check the exit code of `scripts/review.sh`:
   - **Exit `0` (`APPROVE`)**: Record `Approved by <reviewer>` and proceed to Step 8.
   - **Exit `2` (`REQUEST_CHANGES`)**:
     - Read the `blocking` findings from the review output.
     - If `review.autoFix` is `true` in `.linear-worker.json` and the current round is less than `review.maxRounds` (default `2`):
       1. Stay inside the isolated worktree and fix every `blocking` finding (plus any high-value suggestions that clearly prevent bugs).
       2. Add or update tests covering each fix and re-run the test suite until all tests pass.
       3. Commit with a focused fix message (`fix(<IDENTIFIER>): address <reviewer> review findings`) and push to `<BRANCH_NAME>` (never force-push).
       4. Re-run `scripts/review.sh` to verify the fix.
     - If `blocking` findings remain after `review.maxRounds` (or `review.autoFix` is `false`): leave the PR open with findings posted on GitHub/Linear, report the remaining items clearly in the summary, and ask the user how to proceed.
   - **Exit `1` (error)**: Surface the exact error (for example, missing reviewer CLI) without fabricating an approval; inform the user and proceed according to their preference.

### Step 8: Move Issue to "In Review" & Comment PR Link

```bash
"$SKILL_DIR/scripts/linear.sh" set-state "<IDENTIFIER>" inReview
"$SKILL_DIR/scripts/linear.sh" comment "<IDENTIFIER>" "Pull request ready for review: ${PR_URL}"
```

If you discovered follow-up work that is out of scope for the current ticket, you can optionally file a linked sub-issue with `"$SKILL_DIR/scripts/linear.sh" create-issue --parent "<IDENTIFIER>" --title "..."` (only when helpful and clearly noted in the summary).

### Step 9: Clean Up & Report Summary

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
Review:   Approved by <reviewer> (or Skipped / Changes requested)
Status:   In Review
Tests:    <summary of tests passed>
```

For **Parallel batch** mode, print one compact summary table covering every processed issue, its PR link, review verdict, test status, and any issue that needs manual attention.

## Track Conversation Flow (`track [ID | --new | --board <name>]`)

Use this flow whenever the user runs `track` (e.g., `/linear-worker track`, `$linear-worker track ENG-142`, `/skill:linear-worker track --new`) to capture the current conversation's work in Linear — either by updating an existing ticket or creating the right new ticket, bootstrapping a Linear board first if none is known yet.

1. **Ensure a Linear board (project) exists**:
   - Run `ensure-board` (pass `--name "<Name>"` if the user specified `--board` or `--create-board`; otherwise it uses the configured `.linear-worker.json` project, matches an existing project named after the repository, or creates a new Linear project board automatically and saves it into `.linear-worker.json`):
     ```bash
     "$SKILL_DIR/scripts/linear.sh" ensure-board [--name "<BoardName>"]
     ```
   - If `LINEAR_API_KEY` is missing, prompt the user to set `.env` or run `"$SKILL_DIR/scripts/setup.sh"` first.
   - Note whether `status` returned `"configured"`, `"matched"`, or `"created"` so you can report it clearly.

2. **Collect current conversation & repo context**:
   - Summarize what is happening in the current conversation: the goal or bug, key decisions made, plan/acceptance criteria, and remaining work.
   - Inspect lightweight git state (read-only): current branch (`git branch --show-current`), changed files (`git status -s`), recent commits on the branch (`git log -n 5 --oneline`), and any open PR for the current branch (`gh pr view --json number,url,state 2>/dev/null || true`).

3. **Find an existing matching ticket (unless `--new` was passed)**:
   - **Explicit ID**: If the user passed an identifier (e.g., `track ENG-142`), fetch it via `"$SKILL_DIR/scripts/linear.sh" issue ENG-142`.
   - **Branch ID**: If the current git branch contains a Linear key (e.g., `feat/ENG-142-...`), fetch it via `"$SKILL_DIR/scripts/linear.sh" issue ENG-142`.
   - **Topic search**: Otherwise search open tickets on the board via:
     ```bash
     "$SKILL_DIR/scripts/linear.sh" search "<concise keywords>" --format json
     ```
     and check recent open issues (`"$SKILL_DIR/scripts/linear.sh" issues --state-type backlog,unstarted,started --format json`) to avoid creating a duplicate.
   - If there is an ambiguous close match, briefly confirm with the user whether to update it or create a new ticket; if the match is clear (same branch/PR/topic), update it directly.

4. **Update the existing ticket OR create the right new ticket**:
   - **When updating an existing ticket (`<ID>`)**:
     - Post a concise, structured progress update via stdin so markdown/quotes are safely escaped:
       ```bash
       "$SKILL_DIR/scripts/linear.sh" comment "<ID>" --body-file - <<'EOF'
       ## Progress Update
       - Summary of what was discussed or implemented
       - Files / commits touched (if any)
       - PR link (if open)
       - Next steps
       EOF
       ```
     - If the user asked to expand or rewrite the ticket scope, update it via `"$SKILL_DIR/scripts/linear.sh" update-issue "<ID>" --description-file -`.
     - Sync workflow state if appropriate (`inProgress` when code changes are underway locally, `inReview` when a PR is open).
   - **When creating a new ticket**:
     - Choose an accurate initial state (`inReview` if a PR is already open, `inProgress` if edits/commits already started in this conversation, otherwise `Todo`).
     - Create the ticket on the ensured board using `--description-file -`:
       ```bash
       "$SKILL_DIR/scripts/linear.sh" create-issue \
         --title "<concise actionable title>" \
         --state "<Todo|inProgress|inReview>" \
         --priority "<1-4>" \
         --description-file - <<'EOF'
       ## Context
       <Why this work matters / summary from conversation>

       ## Scope & Plan
       - <Concrete item 1>
       - <Concrete item 2>

       ## Acceptance Criteria
       - [ ] <Verifiable outcome>
       EOF
       ```
     - If a PR is already open for this work, attach its link via `"$SKILL_DIR/scripts/linear.sh" comment "<NEW_ID>" "Pull request: ${PR_URL}"`.

5. **Report concise summary**:
   ```text
   Linear Worker Tracked
   ━━━━━━━━━━━━━━━━━━━━━
   Board:    <Project Name> (configured | matched | created)
   Action:   Created <ID> — <Title>  (or: Updated <ID> — <Title>)
   Status:   <State Name>
   URL:      <ISSUE_URL>
   ```

## Cross-Model PR Review Flow (`pr-review <#PR|ID>`)

Use this flow when the user explicitly requests a second-model PR review on an existing pull request (e.g., `pr-review #87` or `pr-review ENG-142 --reviewer codex`):

1. Resolve the PR number: if given a Linear identifier like `ENG-142`, find the matching open PR via `gh pr list --search "ENG-142" --json number,url,title`.
2. Run `"$SKILL_DIR/scripts/review.sh" "<PR_NUMBER>" [--issue <IDENTIFIER>] --builder "<CURRENT_AGENT>" [--reviewer <agent>] [--model <model>] --post-github [--post-linear]`.
3. Report the reviewer verdict, summary, and any findings clearly to the user.
4. If the verdict is `REQUEST_CHANGES` and the user asked to auto-fix (or confirms they want fixes applied), switch into the **PR Review Follow-Up Flow** in an isolated worktree, push the fix commit, and re-run `scripts/review.sh` to confirm approval.

## PR Review Follow-Up Flow (`review <ID|#PR>`)

1. Find the PR (`gh pr view <PR> --json number,headRefName,baseRefName,url,title`) and inspect both PR comments and inline review threads (`gh api repos/{owner}/{repo}/pulls/<PR>/comments`).
2. Fetch and check out `origin/<headRefName>` in an isolated worktree (`git worktree add .worktrees/review-<PR> -B <headRefName> origin/<headRefName>`).
3. Address each valid review comment cleanly with focused commits; note any questions or disagreements clearly instead of guessing.
4. Run the full relevant test suite and push to `<headRefName>` (never force-push).
5. Post a concise summary comment on the PR (`gh pr comment`) listing what changed, add a brief update on the Linear issue via `linear.sh comment`, and clean up the worktree.

## Safety & Error Handling

- **No destructive git commands**: Never force-push (`--force`, `--force-with-lease`), never run `git reset --hard` on the user's primary worktree, and never delete unmerged remote branches.
- **No secret leakage**: Never print `LINEAR_API_KEY`, never commit `.env` or `.linear-worker.json`.
- **Read-only reviews**: `scripts/review.sh` always invokes the second-model reviewer in read-only / plan / no-tools mode and automatically falls back to `gh pr review --comment` if GitHub rejects self-review on the same account.
- **Linear API errors**: If `scripts/linear.sh` exits non-zero, surface the exact error message and stop — do not fabricate state transitions.
- **Empty queue**: If no matching issues are returned, report the active filters and stop cleanly.
- **Push conflicts**: If `git push` is rejected because the branch already exists remotely, inform the user and suggest pulling/rebasing or choosing a new branch name rather than force-pushing.
