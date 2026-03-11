# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What This Repo Is

A demonstration repository for the `linear-worker` Claude Code skill — an end-to-end workflow that picks Linear issues, implements them in isolated worktrees, runs tests, creates PRs, and moves tickets to review.

## Key Files

- `.claude/skills/linear-worker.md` — The skill definition (template with placeholder IDs)
- `README.md` — Setup guide and architecture explanation

## Working With the Skill

The skill template in `.claude/skills/linear-worker.md` uses placeholder values. When installing into a real project, all `LINEAR_API_KEY`, `*_STATE_ID`, `*_PROJECT_ID`, `*_TEAM_ID`, and `*_TEAM_KEY` placeholders must be replaced with actual Linear values.

## Architecture

The skill splits work between the main conversation (interactive issue selection) and an isolated subagent (autonomous implementation). This is intentional — the main conversation stays lightweight while heavy coding work happens in a worktree that doesn't affect the user's working directory.
