#!/usr/bin/env bash
# review.sh — Independent second-model PR reviewer for linear-worker.
# Fetches PR metadata/diff, optional Linear issue context, and repo rules,
# runs a distinct coding agent CLI in read-only mode, formats structured
# findings, and optionally posts to GitHub and Linear.
# Compatible with Bash 3.2+ (macOS default) and Linux.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LINEAR_SH="${SCRIPT_DIR}/linear.sh"
GH_CMD="${LINEAR_WORKER_GH_CMD:-gh}"
MAX_DIFF_BYTES="${LINEAR_WORKER_MAX_DIFF_BYTES:-60000}"

TMP_DIR=""
cleanup() {
  if [ -n "$TMP_DIR" ] && [ -d "$TMP_DIR" ]; then
    rm -rf "$TMP_DIR"
  fi
}
trap cleanup EXIT

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

warn() {
  printf 'warning: %s\n' "$*" >&2
}

log_info() {
  printf 'info: %s\n' "$*" >&2
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

to_lower() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

find_repo_root() {
  local root=""
  if command -v git >/dev/null 2>&1; then
    root="$(git rev-parse --show-toplevel 2>/dev/null || true)"
  fi
  if [ -n "$root" ]; then
    printf '%s' "$root"
  else
    pwd
  fi
}

resolve_config_file() {
  if [ -n "${LINEAR_CONFIG_FILE:-}" ]; then
    printf '%s' "$LINEAR_CONFIG_FILE"
    return
  fi
  if [ -f "./.linear-worker.json" ]; then
    printf '%s' "./.linear-worker.json"
    return
  fi
  local root
  root="$(find_repo_root)"
  printf '%s' "${root}/.linear-worker.json"
}

cfg_get() {
  local jq_expr="$1"
  local cfg
  cfg="$(resolve_config_file)"
  if [ -f "$cfg" ]; then
    jq -r "${jq_expr} // empty" "$cfg" 2>/dev/null || true
  fi
}

normalize_agent() {
  local raw
  raw="$(to_lower "$1" | tr -d '[:space:]')"
  case "$raw" in
    claude|claude-code|claudecode) printf 'claude' ;;
    codex|openai-codex)            printf 'codex' ;;
    antigravity|agy)               printf 'antigravity' ;;
    opencode)                      printf 'opencode' ;;
    pi)                            printf 'pi' ;;
    *) return 1 ;;
  esac
}

agent_display_name() {
  case "$1" in
    claude)      printf 'Claude Code' ;;
    codex)       printf 'Codex' ;;
    antigravity) printf 'Antigravity' ;;
    opencode)    printf 'OpenCode' ;;
    pi)          printf 'Pi' ;;
    custom)      printf 'Custom Reviewer' ;;
    *)           printf '%s' "$1" ;;
  esac
}

truncate_bytes() {
  local max_bytes="$1"
  local input_file="$2"
  local label="$3"
  local total_bytes
  total_bytes="$(wc -c < "$input_file" | tr -d ' ')"
  if [ "$total_bytes" -le "$max_bytes" ]; then
    cat "$input_file"
  else
    head -c "$max_bytes" "$input_file"
    printf '\n\n... [%s truncated at %s bytes; full content is %s bytes] ...\n' "$label" "$max_bytes" "$total_bytes"
  fi
}

usage() {
  cat <<'EOF'
Usage: review.sh <PR_NUMBER_OR_URL> [options]

Run an independent second-model PR review in read-only mode against the PR
diff, optional Linear issue acceptance criteria, and repository rules.

Options:
  --issue <ID>              Linear issue identifier (e.g. ENG-42) for acceptance criteria
  --builder <agent>         Builder agent that authored the PR (ensures a distinct reviewer)
  --reviewer <agent>        Reviewer agent: claude, codex, antigravity, opencode, pi
  --model <model>           Optional model override for the reviewer CLI
  --post-github             Post formatted review to GitHub via gh pr review
                            (auto-falls back to --comment on self-review restrictions)
  --post-linear             Post concise review summary comment on Linear (requires --issue)
  --dry-run                 Print resolved reviewer config and generated prompt without
                            invoking the reviewer CLI or posting
  --format <markdown|json>  Output format on stdout (default: markdown)
  -h, --help                Show this help message

Exit Codes:
  0  APPROVE (or --dry-run / --help)
  2  REQUEST_CHANGES (blocking findings identified)
  1  Error (invalid arguments, missing CLI, failed command, or unparseable output)

Environment:
  LINEAR_WORKER_REVIEWER         Default reviewer agent override
  LINEAR_WORKER_REVIEWER_MODEL   Default reviewer model override
  LINEAR_WORKER_BUILDER          Default builder agent override
  LINEAR_WORKER_REVIEW_CMD       Custom reviewer command override (reads prompt on stdin)
  LINEAR_WORKER_MAX_DIFF_BYTES   Max PR diff bytes included in prompt (default: 60000)
  LINEAR_CONFIG_FILE             Override path to .linear-worker.json
EOF
}

invoke_reviewer() {
  local agent="$1"
  local model="$2"
  local prompt_file="$3"
  local out_file="$4"
  local pr_num="$5"
  local issue_ref="$6"

  # Custom command override for wrappers or deterministic tests
  if [ -n "${LINEAR_WORKER_REVIEW_CMD:-}" ]; then
    if [ -x "${LINEAR_WORKER_REVIEW_CMD}" ]; then
      REVIEW_AGENT="$agent" REVIEW_MODEL="$model" REVIEW_PR="$pr_num" REVIEW_ISSUE="$issue_ref" \
        "${LINEAR_WORKER_REVIEW_CMD}" < "$prompt_file" > "$out_file"
    else
      REVIEW_AGENT="$agent" REVIEW_MODEL="$model" REVIEW_PR="$pr_num" REVIEW_ISSUE="$issue_ref" \
        sh -c "${LINEAR_WORKER_REVIEW_CMD}" < "$prompt_file" > "$out_file"
    fi
    return $?
  fi

  local prompt_text=""
  case "$agent" in
    claude)
      require_cmd claude
      if [ -n "$model" ]; then
        claude -p --permission-mode plan --model "$model" < "$prompt_file" > "$out_file"
      else
        claude -p --permission-mode plan < "$prompt_file" > "$out_file"
      fi
      ;;
    codex)
      require_cmd codex
      local codex_out="${TMP_DIR}/codex_final.txt"
      local codex_stdout="${TMP_DIR}/codex_stdout.txt"
      if [ -n "$model" ]; then
        codex exec -s read-only -m "$model" -o "$codex_out" - < "$prompt_file" > "$codex_stdout"
      else
        codex exec -s read-only -o "$codex_out" - < "$prompt_file" > "$codex_stdout"
      fi
      if [ -s "$codex_out" ]; then
        cat "$codex_out" > "$out_file"
      else
        cat "$codex_stdout" > "$out_file"
      fi
      ;;
    antigravity)
      require_cmd agy
      prompt_text="$(cat "$prompt_file")"
      if [ -n "$model" ]; then
        agy -p --mode plan --model "$model" --output-format text "$prompt_text" > "$out_file"
      else
        agy -p --mode plan --output-format text "$prompt_text" > "$out_file"
      fi
      ;;
    opencode)
      require_cmd opencode
      prompt_text="$(cat "$prompt_file")"
      if [ -n "$model" ]; then
        opencode run -m "$model" "$prompt_text" > "$out_file"
      else
        opencode run "$prompt_text" > "$out_file"
      fi
      ;;
    pi)
      require_cmd pi
      prompt_text="$(cat "$prompt_file")"
      if [ -n "$model" ]; then
        pi -p --no-session --no-tools --model "$model" "$prompt_text" > "$out_file"
      else
        pi -p --no-session --no-tools "$prompt_text" > "$out_file"
      fi
      ;;
    *)
      die "unsupported reviewer agent: ${agent}"
      ;;
  esac
}

# Extract a valid JSON object containing a verdict from raw model output.
extract_review_json() {
  local raw_file="$1"

  # 1. Direct JSON object
  if jq -e 'type == "object" and (.verdict != null)' "$raw_file" >/dev/null 2>&1; then
    cat "$raw_file"
    return 0
  fi

  # 2. Strip markdown code fences (```json ... ```)
  local stripped="${TMP_DIR}/stripped.txt"
  sed '/^[[:space:]]*```/d' "$raw_file" > "$stripped"
  if jq -e 'type == "object" and (.verdict != null)' "$stripped" >/dev/null 2>&1; then
    cat "$stripped"
    return 0
  fi

  # 3. Extract substring from first '{' to last '}' (portable BSD/GNU awk)
  local sliced="${TMP_DIR}/sliced.txt"
  awk '
    { lines[NR] = $0 }
    END {
      start = 0; end = 0
      for (i = 1; i <= NR; i++) {
        if (start == 0 && index(lines[i], "{") > 0) start = i
        if (index(lines[i], "}") > 0) end = i
      }
      if (start > 0 && end >= start) {
        for (i = start; i <= end; i++) {
          line = lines[i]
          if (i == start) {
            pos = index(line, "{")
            line = substr(line, pos)
          }
          if (i == end) {
            # Trim after last }
            rpos = 0
            for (c = length(line); c >= 1; c--) {
              if (substr(line, c, 1) == "}") { rpos = c; break }
            }
            if (rpos > 0) line = substr(line, 1, rpos)
          }
          print line
        }
      }
    }
  ' "$raw_file" > "$sliced"

  if [ -s "$sliced" ] && jq -e 'type == "object" and (.verdict != null)' "$sliced" >/dev/null 2>&1; then
    cat "$sliced"
    return 0
  fi

  # 4. Fallback for cleanly delimited plain-text VERDICT lines
  local plain_verdict=""
  if grep -Eiq 'VERDICT:[[:space:]]*(REQUEST_CHANGES|CHANGES_REQUESTED)' "$raw_file"; then
    plain_verdict="REQUEST_CHANGES"
  elif grep -Eiq 'VERDICT:[[:space:]]*(APPROVE|APPROVED)' "$raw_file"; then
    plain_verdict="APPROVE"
  fi
  if [ -n "$plain_verdict" ]; then
    local raw_summary
    raw_summary="$(head -c 2000 "$raw_file")"
    jq -n --arg verdict "$plain_verdict" --arg summary "$raw_summary" \
      '{verdict: $verdict, summary: $summary, findings: []}'
    return 0
  fi

  return 1
}

format_markdown_review() {
  local result_json="$1"
  local reviewer_agent="$2"
  local reviewer_model="$3"
  local builder_agent="$4"

  local reviewer_label builder_label model_label verdict summary
  local blocking_cnt suggestion_cnt nit_cnt findings_len
  reviewer_label="$(agent_display_name "$reviewer_agent")"
  model_label="${reviewer_model:-default}"
  verdict="$(printf '%s' "$result_json" | jq -r '.verdict')"
  summary="$(printf '%s' "$result_json" | jq -r '.summary')"
  blocking_cnt="$(printf '%s' "$result_json" | jq -r '.blockingCount')"
  suggestion_cnt="$(printf '%s' "$result_json" | jq -r '.suggestionCount')"
  nit_cnt="$(printf '%s' "$result_json" | jq -r '.nitCount')"
  findings_len="$(printf '%s' "$result_json" | jq '.findings | length')"

  printf '## Second-Model PR Review — %s (`%s`)\n\n' "$reviewer_label" "$reviewer_agent"
  printf '**Verdict:** `%s` (%s blocking, %s suggestion, %s nit)\n' "$verdict" "$blocking_cnt" "$suggestion_cnt" "$nit_cnt"
  if [ -n "$builder_agent" ]; then
    builder_label="$(agent_display_name "$builder_agent")"
    printf '**Reviewer:** %s (`%s`, model: `%s`) | **Builder:** %s (`%s`)\n\n' \
      "$reviewer_label" "$reviewer_agent" "$model_label" "$builder_label" "$builder_agent"
  else
    printf '**Reviewer:** %s (`%s`, model: `%s`)\n\n' \
      "$reviewer_label" "$reviewer_agent" "$model_label"
  fi

  printf '### Summary\n%s\n\n' "$summary"
  printf '### Findings\n'
  if [ "$findings_len" -eq 0 ]; then
    printf 'No blocking issues or findings.\n'
  else
    printf '%s' "$result_json" | jq -r '
      .findings[]
      | (
          if .severity == "blocking" then "BLOCKING"
          elif .severity == "suggestion" then "SUGGESTION"
          else "NIT"
          end
        ) as $sev
      | (
          if (.file // "") != "" and (.line != null and (.line | tostring) != "") then
            "`\(.file):\(.line)`"
          elif (.file // "") != "" then
            "`\(.file)`"
          else
            "general"
          end
        ) as $loc
      | "- **[\($sev)]** \($loc) — \(.message)" + (if (.fix // "") != "" then "\n  - *Suggested fix:* \(.fix)" else "" end)
    '
  fi
}

main() {
  require_cmd jq
  if [ "$GH_CMD" = "gh" ]; then
    require_cmd gh
  fi

  local pr_ref=""
  local issue_ref=""
  local builder_arg=""
  local reviewer_arg=""
  local reviewer_explicit=0
  local model_arg=""
  local model_explicit=0
  local post_github=0
  local post_linear=0
  local dry_run=0
  local output_format="markdown"

  while [ $# -gt 0 ]; do
    case "$1" in
      --issue) shift; [ $# -gt 0 ] || die "--issue requires a Linear issue identifier"; issue_ref="$1" ;;
      --builder) shift; [ $# -gt 0 ] || die "--builder requires an agent name"; builder_arg="$1" ;;
      --reviewer) shift; [ $# -gt 0 ] || die "--reviewer requires an agent name"; reviewer_arg="$1"; reviewer_explicit=1 ;;
      --model) shift; [ $# -gt 0 ] || die "--model requires a model name"; model_arg="$1"; model_explicit=1 ;;
      --post-github) post_github=1 ;;
      --post-linear) post_linear=1 ;;
      --dry-run) dry_run=1 ;;
      --format) shift; [ $# -gt 0 ] || die "--format requires markdown or json"; output_format="$1" ;;
      -h|--help) usage; exit 0 ;;
      -*) die "unknown option: $1 (run review.sh --help)" ;;
      *)
        if [ -z "$pr_ref" ]; then
          pr_ref="$1"
        else
          die "unexpected positional argument: $1 (run review.sh --help)"
        fi
        ;;
    esac
    shift
  done

  [ -n "$pr_ref" ] || die "PR number or URL is required (run review.sh --help)"
  pr_ref="${pr_ref#\#}"

  case "$output_format" in
    markdown|json) ;;
    *) die "invalid --format '${output_format}'. Expected 'markdown' or 'json'." ;;
  esac

  TMP_DIR="$(mktemp -d)"

  # 1. Resolve builder, reviewer, and model
  local raw_builder=""
  if [ -n "$builder_arg" ]; then
    raw_builder="$builder_arg"
  elif [ -n "${LINEAR_WORKER_BUILDER:-}" ]; then
    raw_builder="${LINEAR_WORKER_BUILDER}"
  else
    raw_builder="$(cfg_get '.agents.builder')"
  fi

  local builder=""
  if [ -n "$raw_builder" ]; then
    builder="$(normalize_agent "$raw_builder")" || die "unsupported builder agent '${raw_builder}'"
  fi

  local raw_reviewer=""
  if [ "$reviewer_explicit" -eq 1 ]; then
    raw_reviewer="$reviewer_arg"
  elif [ -n "${LINEAR_WORKER_REVIEWER:-}" ]; then
    raw_reviewer="${LINEAR_WORKER_REVIEWER}"
  else
    raw_reviewer="$(cfg_get '.review.agent')"
    if [ -z "$raw_reviewer" ]; then
      raw_reviewer="$(cfg_get '.agents.reviewer')"
    fi
  fi

  local reviewer=""
  if [ -n "$raw_reviewer" ]; then
    local lower_rev
    lower_rev="$(to_lower "$raw_reviewer")"
    if [ "$lower_rev" != "none" ]; then
      reviewer="$(normalize_agent "$raw_reviewer")" || die "unsupported reviewer agent '${raw_reviewer}'"
    fi
  fi

  local model=""
  if [ "$model_explicit" -eq 1 ]; then
    model="$model_arg"
  elif [ -n "${LINEAR_WORKER_REVIEWER_MODEL:-}" ]; then
    model="${LINEAR_WORKER_REVIEWER_MODEL}"
  else
    model="$(cfg_get '.review.model')"
  fi

  # Read agents.connected from config for distinct-reviewer selection
  local connected_agents=()
  local cfg_path
  cfg_path="$(resolve_config_file)"
  if [ -f "$cfg_path" ]; then
    local line norm_a
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      if norm_a="$(normalize_agent "$line")"; then
        connected_agents+=("$norm_a")
      fi
    done < <(jq -r '(.agents.connected // [])[]' "$cfg_path" 2>/dev/null || true)
  fi

  local auto_switched=0
  if [ -z "$reviewer" ]; then
    # Pick first connected agent distinct from builder
    if [ "${#connected_agents[@]}" -gt 0 ]; then
      local a
      for a in "${connected_agents[@]}"; do
        if [ -z "$builder" ] || [ "$a" != "$builder" ]; then
          reviewer="$a"
          break
        fi
      done
      if [ -z "$reviewer" ]; then
        reviewer="${connected_agents[0]}"
        warn "only one agent ('${reviewer}') is configured in agents.connected; reviewing with the same agent as builder"
      fi
    fi
  elif [ -n "$builder" ] && [ "$reviewer" = "$builder" ]; then
    if [ "$reviewer_explicit" -eq 0 ]; then
      local alt=""
      if [ "${#connected_agents[@]}" -gt 0 ]; then
        local a
        for a in "${connected_agents[@]}"; do
          if [ "$a" != "$builder" ]; then
            alt="$a"
            break
          fi
        done
      fi
      if [ -n "$alt" ]; then
        log_info "builder (${builder}) matches configured reviewer (${reviewer}); switching to distinct agent '${alt}'"
        reviewer="$alt"
        auto_switched=1
      else
        warn "builder (${builder}) matches configured reviewer (${reviewer}) and no other agent is configured in agents.connected"
      fi
    else
      warn "explicit --reviewer (${reviewer}) matches --builder (${builder}); cross-model review works best with a distinct second agent"
    fi
  fi

  # Avoid forwarding a model configured for a different agent if we auto-switched
  if [ "$auto_switched" -eq 1 ] && [ "$model_explicit" -eq 0 ] && [ -z "${LINEAR_WORKER_REVIEWER_MODEL:-}" ]; then
    model=""
  fi

  if [ -z "$reviewer" ]; then
    if [ -n "${LINEAR_WORKER_REVIEW_CMD:-}" ]; then
      reviewer="custom"
    else
      die "no reviewer agent configured. Pass --reviewer <claude|codex|antigravity|opencode|pi> or run setup.sh"
    fi
  fi

  # 2. Fetch PR metadata and diff
  local pr_json_file="${TMP_DIR}/pr.json"
  "$GH_CMD" pr view "$pr_ref" --json number,title,body,url,baseRefName,headRefName,author,files,additions,deletions > "$pr_json_file" \
    || die "failed to fetch PR metadata for '${pr_ref}' via ${GH_CMD} pr view"

  jq -e 'type == "object"' "$pr_json_file" >/dev/null 2>&1 || die "gh pr view returned invalid JSON"

  local pr_number pr_title pr_url pr_base pr_head pr_additions pr_deletions pr_body pr_files
  pr_number="$(jq -r '.number // empty' "$pr_json_file")"
  pr_title="$(jq -r '.title // ""' "$pr_json_file")"
  pr_url="$(jq -r '.url // ""' "$pr_json_file")"
  pr_base="$(jq -r '.baseRefName // ""' "$pr_json_file")"
  pr_head="$(jq -r '.headRefName // ""' "$pr_json_file")"
  pr_additions="$(jq -r '.additions // 0' "$pr_json_file")"
  pr_deletions="$(jq -r '.deletions // 0' "$pr_json_file")"
  pr_body="$(jq -r '.body // ""' "$pr_json_file")"
  pr_files="$(jq -r '(.files // []) | map("- \(.path) (+\(.additions // 0)/-\(.deletions // 0))") | join("\n")' "$pr_json_file")"

  local diff_raw_file="${TMP_DIR}/pr.diff"
  "$GH_CMD" pr diff "$pr_ref" > "$diff_raw_file" \
    || die "failed to fetch PR diff for '${pr_ref}' via ${GH_CMD} pr diff"

  # 3. Fetch optional Linear issue details
  local issue_section=""
  if [ -n "$issue_ref" ]; then
    if [ -f "$LINEAR_SH" ]; then
      local issue_json_file="${TMP_DIR}/issue.json"
      if bash "$LINEAR_SH" issue "$issue_ref" > "$issue_json_file" 2>/dev/null; then
        local i_id i_title i_url i_priority i_state i_desc
        i_id="$(jq -r '.identifier // ""' "$issue_json_file")"
        i_title="$(jq -r '.title // ""' "$issue_json_file")"
        i_url="$(jq -r '.url // ""' "$issue_json_file")"
        i_priority="$(jq -r '.priorityLabel // ""' "$issue_json_file")"
        i_state="$(jq -r '.state.name // ""' "$issue_json_file")"
        i_desc="$(jq -r '.description // ""' "$issue_json_file")"
        issue_section="$(printf '## Linear Issue Acceptance Criteria\n- Identifier: %s\n- Title: %s\n- Priority: %s | State: %s\n- URL: %s\n\n### Description\n%s\n' \
          "$i_id" "$i_title" "$i_priority" "$i_state" "$i_url" "${i_desc:-"(no description)"}")"
      else
        warn "could not fetch Linear issue '${issue_ref}'; continuing review with PR context only"
      fi
    fi
  fi

  # 4. Collect repository rules (AGENTS.md / CLAUDE.md)
  local repo_root rules_section=""
  repo_root="$(find_repo_root)"
  local rule_file rule_content
  for rule_file in "${repo_root}/AGENTS.md" "${repo_root}/CLAUDE.md"; do
    if [ -f "$rule_file" ]; then
      rule_content="$(truncate_bytes 6000 "$rule_file" "$(basename "$rule_file")")"
      rules_section="${rules_section}$(printf '\n### %s\n%s\n' "$(basename "$rule_file")" "$rule_content")"
    fi
  done

  # 5. Build structured review prompt
  local prompt_file="${TMP_DIR}/prompt.txt"
  {
    cat <<'EOF'
You are performing an independent, read-only second-model pull request review.
Do NOT modify files, create commits, or execute destructive commands.

Review the pull request carefully for:
1. Correctness, edge cases, and regressions
2. Security vulnerabilities, secret leakage, and unsafe input handling
3. Adherence to Linear issue acceptance criteria (when provided) and repository rules
4. Adequate automated test coverage

Respond with ONLY a single valid JSON object (no markdown fences, no commentary outside the JSON) matching this exact schema:
{
  "verdict": "APPROVE" | "REQUEST_CHANGES",
  "summary": "Concise 1-3 sentence overall assessment.",
  "findings": [
    {
      "severity": "blocking" | "suggestion" | "nit",
      "file": "path/to/file",
      "line": 42,
      "message": "Clear description of the issue.",
      "fix": "Concrete suggested fix."
    }
  ]
}

Verdict rules:
- Use "REQUEST_CHANGES" if there is at least one "blocking" finding (bugs, security issues, broken contracts, missing critical tests, or violated acceptance criteria).
- Use "APPROVE" if there are zero "blocking" findings (suggestions or nits may still be listed).

EOF
    printf '## Pull Request Metadata\n'
    printf -- '- PR: #%s — %s\n' "${pr_number:-$pr_ref}" "$pr_title"
    printf -- '- URL: %s\n' "${pr_url:-"(unknown)"}"
    printf -- '- Branches: %s -> %s\n' "${pr_head:-"?"}" "${pr_base:-"?"}"
    printf -- '- Diff Size: +%s / -%s\n' "$pr_additions" "$pr_deletions"
    if [ -n "$pr_files" ]; then
      printf '\n### Changed Files\n%s\n' "$pr_files"
    fi
    if [ -n "$pr_body" ]; then
      printf '\n### PR Description\n%s\n' "$pr_body"
    fi
    if [ -n "$issue_section" ]; then
      printf '\n%s\n' "$issue_section"
    fi
    if [ -n "$rules_section" ]; then
      printf '\n## Repository Guidelines%s\n' "$rules_section"
    fi
    printf '\n## Pull Request Diff\n```diff\n'
    truncate_bytes "$MAX_DIFF_BYTES" "$diff_raw_file" "PR diff"
    printf '\n```\n'
  } > "$prompt_file"

  # 6. Handle --dry-run
  if [ "$dry_run" -eq 1 ]; then
    if [ "$output_format" = "json" ]; then
      jq -n \
        --arg prNumber "${pr_number:-$pr_ref}" \
        --arg prUrl "$pr_url" \
        --arg prTitle "$pr_title" \
        --arg issue "$issue_ref" \
        --arg builder "$builder" \
        --arg reviewer "$reviewer" \
        --arg model "$model" \
        --argjson postGithub "$([ "$post_github" -eq 1 ] && echo true || echo false)" \
        --argjson postLinear "$([ "$post_linear" -eq 1 ] && echo true || echo false)" \
        --rawfile prompt "$prompt_file" \
        '{
          dryRun: true,
          pr: {number: $prNumber, url: $prUrl, title: $prTitle},
          issue: (if $issue == "" then null else $issue end),
          builder: (if $builder == "" then null else $builder end),
          reviewer: {agent: $reviewer, model: $model},
          postToGithub: $postGithub,
          postToLinear: $postLinear,
          prompt: $prompt
        }'
    else
      printf '[dry-run] Second-Model PR Review Configuration\n'
      printf '  PR:           #%s — %s\n' "${pr_number:-$pr_ref}" "$pr_title"
      [ -n "$issue_ref" ] && printf '  Issue:        %s\n' "$issue_ref"
      printf '  Builder:      %s\n' "${builder:-"(unspecified)"}"
      printf '  Reviewer:     %s (model: %s)\n' "$reviewer" "${model:-default}"
      printf '  Post GitHub:  %s\n' "$([ "$post_github" -eq 1 ] && echo yes || echo no)"
      printf '  Post Linear:  %s\n' "$([ "$post_linear" -eq 1 ] && echo yes || echo no)"
      printf '\n--- Generated Review Prompt ---\n'
      cat "$prompt_file"
    fi
    exit 0
  fi

  # 7. Invoke the selected second-model reviewer
  local raw_out_file="${TMP_DIR}/reviewer_raw.txt"
  invoke_reviewer "$reviewer" "$model" "$prompt_file" "$raw_out_file" "${pr_number:-$pr_ref}" "$issue_ref" \
    || die "reviewer CLI '${reviewer}' failed"

  [ -s "$raw_out_file" ] || die "reviewer '${reviewer}' produced empty output"

  # 8. Extract & normalize structured review JSON
  local parsed_json=""
  if ! parsed_json="$(extract_review_json "$raw_out_file")"; then
    local snippet
    snippet="$(head -c 300 "$raw_out_file")"
    die "could not parse structured JSON review from '${reviewer}' output: ${snippet}"
  fi

  local normalized_json
  normalized_json="$(printf '%s' "$parsed_json" | jq \
    --arg prNumber "${pr_number:-$pr_ref}" \
    --arg prUrl "$pr_url" \
    --arg prTitle "$pr_title" \
    --arg issue "$issue_ref" \
    --arg builder "$builder" \
    --arg reviewer "$reviewer" \
    --arg model "$model" '
    def norm_sev:
      ((. // "suggestion") | tostring | ascii_downcase) as $s
      | if ($s == "blocking" or $s == "error" or $s == "critical" or $s == "high") then "blocking"
        elif ($s == "nit" or $s == "minor" or $s == "style") then "nit"
        else "suggestion" end;
    def norm_verdict($blocking):
      ((. // "") | tostring | ascii_upcase | gsub("[ -]"; "_")) as $v
      | if $blocking > 0 then "REQUEST_CHANGES"
        elif ($v == "REQUEST_CHANGES" or $v == "CHANGES_REQUESTED" or $v == "REJECT") then "REQUEST_CHANGES"
        elif ($v == "APPROVE" or $v == "APPROVED") then "APPROVE"
        else "INVALID" end;
    ((.findings // []) | map({
      severity: (.severity | norm_sev),
      file: ((.file // "") | tostring),
      line: (if .line == null or .line == "" then null else .line end),
      message: ((.message // "") | tostring),
      fix: ((.fix // "") | tostring)
    })) as $findings
    | ($findings | map(select(.severity == "blocking")) | length) as $blocking
    | ($findings | map(select(.severity == "suggestion")) | length) as $suggestions
    | ($findings | map(select(.severity == "nit")) | length) as $nits
    | (.verdict | norm_verdict($blocking)) as $verdict
    | {
        pr: {number: $prNumber, url: $prUrl, title: $prTitle},
        issue: (if $issue == "" then null else $issue end),
        builder: (if $builder == "" then null else $builder end),
        reviewer: {agent: $reviewer, model: $model},
        verdict: $verdict,
        summary: ((.summary // "No summary provided.") | tostring),
        findings: $findings,
        blockingCount: $blocking,
        suggestionCount: $suggestions,
        nitCount: $nits
      }
  ')"

  local verdict
  verdict="$(printf '%s' "$normalized_json" | jq -r '.verdict')"
  if [ "$verdict" != "APPROVE" ] && [ "$verdict" != "REQUEST_CHANGES" ]; then
    die "reviewer returned unrecognized verdict '${verdict}' (expected APPROVE or REQUEST_CHANGES)"
  fi

  local review_md
  review_md="$(format_markdown_review "$normalized_json" "$reviewer" "$model" "$builder")"

  # 9. Emit requested output format to stdout
  if [ "$output_format" = "json" ]; then
    printf '%s\n' "$normalized_json"
  else
    printf '%s\n' "$review_md"
  fi

  # 10. Optionally post review to GitHub (with automatic self-review fallback to --comment)
  if [ "$post_github" -eq 1 ]; then
    local gh_flag="--comment"
    if [ "$verdict" = "APPROVE" ]; then
      gh_flag="--approve"
    elif [ "$verdict" = "REQUEST_CHANGES" ]; then
      gh_flag="--request-changes"
    fi

    local gh_err_file="${TMP_DIR}/gh_review_err.txt"
    if ! "$GH_CMD" pr review "$pr_ref" "$gh_flag" --body "$review_md" >/dev/null 2>"$gh_err_file"; then
      if [ "$gh_flag" != "--comment" ]; then
        local gh_err
        gh_err="$(cat "$gh_err_file")"
        warn "gh pr review ${gh_flag} failed (${gh_err}); falling back to gh pr review --comment"
        "$GH_CMD" pr review "$pr_ref" --comment --body "$review_md" >/dev/null \
          || die "failed to post fallback GitHub review comment on PR ${pr_ref}"
      else
        die "failed to post GitHub review on PR ${pr_ref}: $(cat "$gh_err_file")"
      fi
    fi
  fi

  # 11. Optionally post concise summary comment on Linear
  if [ "$post_linear" -eq 1 ]; then
    if [ -z "$issue_ref" ]; then
      warn "--post-linear requires --issue <ID>; skipping Linear comment"
    else
      local reviewer_label summary b_cnt s_cnt n_cnt linear_comment
      reviewer_label="$(agent_display_name "$reviewer")"
      summary="$(printf '%s' "$normalized_json" | jq -r '.summary')"
      b_cnt="$(printf '%s' "$normalized_json" | jq -r '.blockingCount')"
      s_cnt="$(printf '%s' "$normalized_json" | jq -r '.suggestionCount')"
      n_cnt="$(printf '%s' "$normalized_json" | jq -r '.nitCount')"

      linear_comment="$(printf '**Second-Model PR Review (%s):** `%s` on PR #%s%s\n\n%s\n\nFindings: %s blocking, %s suggestion, %s nit' \
        "$reviewer_label" "$verdict" "${pr_number:-$pr_ref}" "${pr_url:+ (${pr_url})}" "$summary" "$b_cnt" "$s_cnt" "$n_cnt")"
      bash "$LINEAR_SH" comment "$issue_ref" "$linear_comment" >/dev/null \
        || die "failed to post review summary comment on Linear issue ${issue_ref}"
    fi
  fi

  if [ "$verdict" = "REQUEST_CHANGES" ]; then
    exit 2
  fi
  exit 0
}

main "$@"
