# AGENTS.md

Repository instructions for coding agents (Claude Code, OpenAI Codex CLI, Google Antigravity, OpenCode, Pi) and contributors working on `linear-worker`.

## Repository Layout

- `skills/linear-worker/` — **Canonical skill** following the [Agent Skills open standard](https://agentskills.io):
  - `SKILL.md` — Workflow instructions and mode definitions (including cross-model PR review)
  - `scripts/linear.sh` — Portable Linear GraphQL helper (Bash 3.2+, `curl`, `jq`)
  - `scripts/setup.sh` — Interactive/CLI Linear discovery, multi-agent CLI detection, and `.linear-worker.json` + `.env` generator
  - `scripts/review.sh` — Portable second-model PR reviewer (read-only CLI dispatch for all 5 agents, GitHub & Linear posting)
  - `references/agents.md` — Per-agent discovery, invocation, isolation, and second-model reviewer CLI reference
- `.agents/skills/linear-worker` — Symlink to `../../skills/linear-worker` (out-of-the-box discovery for Codex, Antigravity, OpenCode, and Pi)
- `.claude/skills/linear-worker` — Symlink to `../../skills/linear-worker` (out-of-the-box discovery for Claude Code)
- `install.sh` — One-command installer for all 5 agents (`project` or `global` scope, `--copy` or `--symlink`, `--dry-run`, `--uninstall`)
- `tests/test_skill.sh` — Automated test suite verifying skill structure, secret/UUID hygiene, `linear.sh`, `setup.sh`, `review.sh`, and `install.sh`
- `demo/` — Demo video, animated GIF, and poster image embedded in `README.md`

## Rules & Conventions

1. **Single source of truth**: Edit only `skills/linear-worker/`. Do not duplicate `SKILL.md` or scripts into `.claude/` or `.agents/`; keep them wired via symlinks.
2. **Zero hardcoded personal IDs or secrets**: Never commit Linear API keys, workspace slugs, team keys, project IDs, workflow state UUIDs, `.env`, or `.linear-worker.json`.
3. **Agent-neutral instructions**: Keep `SKILL.md` portable across all 5 agents. Put agent-specific details in `skills/linear-worker/references/agents.md`. Do not add agent-specific commit trailers or PR footers.
4. **Bash 3.2 compatibility**: All shell scripts must run cleanly under macOS's default `/bin/bash` (3.2) as well as modern Linux bash. Avoid Bash 4+ features (`declare -A`, `${var,,}`, `mapfile`). Always construct JSON with `jq -n --arg`.
5. **Preserve demo assets**: Do not ignore or delete `demo/linear-worker-demo.mp4`, `demo/linear-worker-demo.gif`, or `demo/poster.png`.

## Verification

Run the automated test suite after making changes:

```bash
./tests/test_skill.sh
```
