# CLAUDE.md

This file provides guidance to Claude Code when working in this repository. For full cross-agent repository guidelines, see `AGENTS.md`.

## What This Repo Is

The canonical repository for the `linear-worker` cross-agent skill — a workflow that picks Linear issues, implements them in isolated git worktrees, runs tests, opens GitHub PRs, runs automated second-model PR reviews with an optional auto-fix loop, and moves tickets to In Review across Claude Code, OpenAI Codex, Google Antigravity, OpenCode, and Pi.

## Key Files

- `skills/linear-worker/SKILL.md` — Canonical skill definition (Agent Skills open standard)
- `skills/linear-worker/scripts/linear.sh` — Safe Bash/`jq` Linear GraphQL CLI
- `skills/linear-worker/scripts/setup.sh` — Interactive/CLI multi-agent setup helper generating `.linear-worker.json` + `.env`
- `skills/linear-worker/scripts/review.sh` — Second-model read-only PR reviewer (Claude Code, Codex, Antigravity, OpenCode, Pi)
- `skills/linear-worker/references/agents.md` — Per-agent discovery, isolation, and second-model reviewer CLI guide
- `.claude/skills/linear-worker` — Symlink to `../../skills/linear-worker` (native Claude Code discovery)
- `.agents/skills/linear-worker` — Symlink to `../../skills/linear-worker` (Codex, Antigravity, OpenCode, Pi)
- `install.sh` — Multi-agent installer (`--agent`, `--scope`, `--copy|--symlink`, `--dry-run`, `--uninstall`)
- `tests/test_skill.sh` — Automated verification suite

## Working on This Repo

- Edit only the canonical files inside `skills/linear-worker/` (never duplicate them into `.claude/`).
- Never commit personal Linear UUIDs, workspace slugs, `.env`, `.linear-worker.json`, or `.claude/settings.local.json`.
- Keep all shell scripts compatible with macOS `/bin/bash` (Bash 3.2+) and run `./tests/test_skill.sh` before committing.

## Architecture

The workflow keeps the main conversation lightweight (issue triage, selection, status update, and final summary) and runs implementation, testing, commits, and PR creation inside an isolated git worktree (`Agent` tool with `isolation: "worktree"` in Claude Code, or native/git worktree isolation on other agents).
