#!/usr/bin/env bash
# setup.sh — Interactive & CLI multi-agent setup helper for linear-worker.
# Validates LINEAR_API_KEY, discovers Linear team/project/workflow states,
# detects installed coding agent CLIs, configures builder + second-model
# PR reviewer pairings, and writes .linear-worker.json + .env.
# Compatible with Bash 3.2+ (macOS default) and Linux.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LINEAR_SH="${SCRIPT_DIR}/linear.sh"

ALL_AGENTS=(claude codex antigravity opencode pi)

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

info() {
  printf '%s\n' "$*"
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

detect_base_branch() {
  local branch=""
  if command -v git >/dev/null 2>&1 && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    branch="$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's|^origin/||' || true)"
    if [ -z "$branch" ]; then
      if git show-ref --verify --quiet refs/heads/main; then
        branch="main"
      elif git show-ref --verify --quiet refs/heads/master; then
        branch="master"
      else
        branch="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
      fi
    fi
  fi
  printf '%s' "${branch:-main}"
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

agent_cli_name() {
  case "$1" in
    claude)      printf 'claude' ;;
    codex)       printf 'codex' ;;
    antigravity) printf 'agy' ;;
    opencode)    printf 'opencode' ;;
    pi)          printf 'pi' ;;
    *)           printf '%s' "$1" ;;
  esac
}

agent_display_name() {
  case "$1" in
    claude)      printf 'Claude Code' ;;
    codex)       printf 'OpenAI Codex' ;;
    antigravity) printf 'Google Antigravity' ;;
    opencode)    printf 'OpenCode' ;;
    pi)          printf 'Pi' ;;
    *)           printf '%s' "$1" ;;
  esac
}

list_contains() {
  local needle="$1"
  shift
  local item
  for item in "$@"; do
    if [ "$item" = "$needle" ]; then
      return 0
    fi
  done
  return 1
}

join_by_comma() {
  local out=""
  local item
  for item in "$@"; do
    if [ -z "$out" ]; then
      out="$item"
    else
      out="${out},${item}"
    fi
  done
  printf '%s' "$out"
}

# Detect installed agent CLIs in canonical order.
# Honors LINEAR_WORKER_DETECTED_AGENTS (even if set to empty string) for deterministic testing.
detect_installed_agents() {
  local found=()
  if [ "${LINEAR_WORKER_DETECTED_AGENTS+set}" = "set" ]; then
    local raw_list="${LINEAR_WORKER_DETECTED_AGENTS}"
    if [ -n "$raw_list" ]; then
      local cleaned old_ifs="$IFS" token norm
      cleaned="$(printf '%s' "$raw_list" | tr ' ' ',')"
      IFS=','
      for token in $cleaned; do
        [ -n "$token" ] || continue
        if norm="$(normalize_agent "$token")"; then
          if [ "${#found[@]}" -eq 0 ] || ! list_contains "$norm" "${found[@]}"; then
            found+=("$norm")
          fi
        fi
      done
      IFS="$old_ifs"
    fi
  else
    local agent cli
    for agent in "${ALL_AGENTS[@]}"; do
      cli="$(agent_cli_name "$agent")"
      if command -v "$cli" >/dev/null 2>&1; then
        found+=("$agent")
      fi
    done
  fi

  if [ "${#found[@]}" -gt 0 ]; then
    join_by_comma "${found[@]}"
  fi
}

# Parse comma-separated agent names, numbers (1..5), or "all". Prints normalized CSV.
parse_agent_selection() {
  local spec="$1"
  local allow_numbers="${2:-0}"
  local out=()
  local cleaned old_ifs="$IFS" token norm
  cleaned="$(printf '%s' "$spec" | tr ' ' ',')"
  IFS=','
  for token in $cleaned; do
    token="$(to_lower "$token" | tr -d '[:space:]')"
    [ -n "$token" ] || continue
    if [ "$token" = "all" ]; then
      IFS="$old_ifs"
      join_by_comma "${ALL_AGENTS[@]}"
      return 0
    fi
    if [ "$allow_numbers" -eq 1 ]; then
      case "$token" in
        1) token="claude" ;;
        2) token="codex" ;;
        3) token="antigravity" ;;
        4) token="opencode" ;;
        5) token="pi" ;;
      esac
    fi
    norm="$(normalize_agent "$token")" || {
      IFS="$old_ifs"
      die "unsupported agent '${token}'. Choose from: claude, codex, antigravity, opencode, pi, all"
    }
    if [ "${#out[@]}" -eq 0 ] || ! list_contains "$norm" "${out[@]}"; then
      out+=("$norm")
    fi
  done
  IFS="$old_ifs"

  [ "${#out[@]}" -gt 0 ] || die "no valid agents specified in '${spec}'"
  join_by_comma "${out[@]}"
}

find_install_sh() {
  local repo_root="$1"
  if [ -n "${LINEAR_WORKER_INSTALL_SH:-}" ] && [ -f "${LINEAR_WORKER_INSTALL_SH}" ]; then
    printf '%s' "${LINEAR_WORKER_INSTALL_SH}"
    return 0
  fi
  local candidate
  for candidate in \
    "${SCRIPT_DIR}/../../../install.sh" \
    "${repo_root}/install.sh" \
    "${PWD}/install.sh"; do
    if [ -f "$candidate" ]; then
      printf '%s' "$candidate"
      return 0
    fi
  done
  return 1
}

read_dotenv_key() {
  local file="$1"
  local key="$2"
  [ -f "$file" ] || return 1
  local line val found=0
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    line="${line#"${line%%[![:space:]]*}"}"
    case "$line" in
      ''|\#*) continue ;;
      export\ *) line="${line#export }" ;;
    esac
    case "$line" in
      "${key}="*)
        val="${line#*=}"
        case "$val" in
          \"*\") val="${val#\"}"; val="${val%\"}" ;;
          \'*\') val="${val#\'}"; val="${val%\'}" ;;
        esac
        found=1
        ;;
    esac
  done < "$file"
  if [ "$found" -eq 1 ]; then
    printf '%s' "$val"
    return 0
  fi
  return 1
}

upsert_dotenv_var() {
  local file="$1"
  local key="$2"
  local value="$3"

  local tmp
  tmp="$(mktemp)"
  local replaced=0
  if [ -f "$file" ]; then
    local line
    while IFS= read -r line || [ -n "$line" ]; do
      case "$line" in
        "${key}="*|"export ${key}="*)
          if [ "$replaced" -eq 0 ]; then
            printf '%s=%s\n' "$key" "$value" >> "$tmp"
            replaced=1
          fi
          ;;
        *)
          printf '%s\n' "$line" >> "$tmp"
          ;;
      esac
    done < "$file"
  fi
  if [ "$replaced" -eq 0 ]; then
    printf '%s=%s\n' "$key" "$value" >> "$tmp"
  fi
  mv "$tmp" "$file"
  chmod 600 "$file" 2>/dev/null || true
}

usage() {
  cat <<'EOF'
Usage: setup.sh [options]

Validate your Linear API key, select a team and optional project, detect and
connect one or more coding agent CLIs (builder + second-model PR reviewer),
resolve workflow state IDs automatically, and write .linear-worker.json + .env.

Options:
  --api-key <key>            Linear API key (starts with lin_api_). If omitted,
                             reads LINEAR_API_KEY from env, .env, or prompts.
  --team <key|id>            Linear team key (e.g. ENG) or UUID
  --project <name|id|none>   Linear project name, slugId, UUID, or "none" for team-wide
  --create-project <name>    Create a new Linear project board for the team if needed
  --base-branch <branch>     Default git base branch (auto-detected if omitted)
  --agents <csv|all>         AI agents to connect (claude,codex,antigravity,opencode,pi, or all)
                             Defaults to detected CLIs on PATH (or claude,codex,antigravity)
  --builder <agent>          Primary builder agent (default: first connected agent)
  --reviewer <agent|none>    Second-model PR reviewer agent, or "none" to disable review
                             (default: distinct second connected agent when 2+ agents connected)
  --reviewer-model <model>   Optional model override for the reviewer CLI
  --auto-fix                 Enable builder auto-fix loop on REQUEST_CHANGES (default when review enabled)
  --no-auto-fix              Disable builder auto-fix loop
  --max-review-rounds <N>    Max review/fix rounds before stopping (default: 2)
  --install-agents           Install skill files for connected agents via install.sh
  --config <path>            Path to write JSON config (default: <repo>/.linear-worker.json)
  --env-file <path>          Path to .env file (default: <repo>/.env)
  --dry-run                  Validate and print generated config without writing files
  --non-interactive          Do not prompt; fail if required selections are ambiguous
  -h, --help                 Show this help message

Environment:
  LINEAR_API_KEY                  Linear personal API key
  LINEAR_WORKER_DETECTED_AGENTS   Override detected agent CLIs (CSV, e.g. claude,codex)
EOF
}

main() {
  require_cmd jq
  if [ "${LINEAR_CURL_CMD:-curl}" = "curl" ]; then
    require_cmd curl
  fi
  [ -x "$LINEAR_SH" ] || [ -f "$LINEAR_SH" ] || die "linear.sh not found at ${LINEAR_SH}"

  local repo_root
  repo_root="$(find_repo_root)"

  local api_key="${LINEAR_API_KEY:-}"
  local team_selector=""
  local project_selector=""
  local project_explicit=0
  local create_project_name=""
  local base_branch=""
  local agents_arg=""
  local agents_explicit=0
  local builder_arg=""
  local builder_explicit=0
  local reviewer_arg=""
  local reviewer_explicit=0
  local reviewer_model=""
  local reviewer_model_explicit=0
  local auto_fix_arg=""
  local max_review_rounds="2"
  local max_rounds_explicit=0
  local install_agents=0
  local config_file="${repo_root}/.linear-worker.json"
  local env_file="${repo_root}/.env"
  local dry_run=0
  local non_interactive=0

  while [ $# -gt 0 ]; do
    case "$1" in
      --api-key) shift; [ $# -gt 0 ] || die "--api-key requires a value"; api_key="$1" ;;
      --team) shift; [ $# -gt 0 ] || die "--team requires a value"; team_selector="$1" ;;
      --project) shift; [ $# -gt 0 ] || die "--project requires a value"; project_selector="$1"; project_explicit=1 ;;
      --create-project) shift; [ $# -gt 0 ] || die "--create-project requires a board name"; create_project_name="$1" ;;
      --base-branch) shift; [ $# -gt 0 ] || die "--base-branch requires a value"; base_branch="$1" ;;
      --agents) shift; [ $# -gt 0 ] || die "--agents requires a value"; agents_arg="$1"; agents_explicit=1 ;;
      --builder) shift; [ $# -gt 0 ] || die "--builder requires a value"; builder_arg="$1"; builder_explicit=1 ;;
      --reviewer) shift; [ $# -gt 0 ] || die "--reviewer requires a value"; reviewer_arg="$1"; reviewer_explicit=1 ;;
      --reviewer-model) shift; [ $# -gt 0 ] || die "--reviewer-model requires a value"; reviewer_model="$1"; reviewer_model_explicit=1 ;;
      --auto-fix) auto_fix_arg="true" ;;
      --no-auto-fix) auto_fix_arg="false" ;;
      --max-review-rounds) shift; [ $# -gt 0 ] || die "--max-review-rounds requires a positive integer"; max_review_rounds="$1"; max_rounds_explicit=1 ;;
      --install-agents) install_agents=1 ;;
      --config) shift; [ $# -gt 0 ] || die "--config requires a path"; config_file="$1" ;;
      --env-file) shift; [ $# -gt 0 ] || die "--env-file requires a path"; env_file="$1" ;;
      --dry-run) dry_run=1 ;;
      --non-interactive) non_interactive=1 ;;
      -h|--help) usage; exit 0 ;;
      *) die "unknown option: $1 (run setup.sh --help)" ;;
    esac
    shift
  done

  if ! printf '%s' "$max_review_rounds" | grep -Eq '^[1-9][0-9]*$'; then
    die "--max-review-rounds must be a positive integer (got: '${max_review_rounds}')"
  fi

  if [ -z "$base_branch" ]; then
    base_branch="$(detect_base_branch)"
  fi

  # 1. Obtain LINEAR_API_KEY
  if [ -z "$api_key" ] && [ -f "$env_file" ]; then
    api_key="$(read_dotenv_key "$env_file" "LINEAR_API_KEY" || true)"
  fi

  if [ -z "$api_key" ]; then
    if [ "$non_interactive" -eq 1 ] || [ ! -t 0 ]; then
      die "LINEAR_API_KEY is required. Pass --api-key, export LINEAR_API_KEY, or add it to ${env_file}"
    fi
    info "Need a Linear account? Sign up free at: https://linear.app/signup"
    info "Create a Linear API key at: https://linear.app/settings/account/security/api-keys/new"
    printf 'Enter your LINEAR_API_KEY: '
    stty -echo 2>/dev/null || true
    IFS= read -r api_key || true
    stty echo 2>/dev/null || true
    printf '\n'
    [ -n "$api_key" ] || die "LINEAR_API_KEY cannot be empty"
  fi

  # 2. Validate API key against Linear
  info "Validating Linear API key..."
  local whoami_json
  whoami_json="$(LINEAR_API_KEY="$api_key" bash "$LINEAR_SH" whoami)" || die "Linear API key validation failed"

  local viewer_name viewer_email org_name org_slug
  viewer_name="$(printf '%s' "$whoami_json" | jq -r '.viewer.name // .viewer.displayName // "unknown"')"
  viewer_email="$(printf '%s' "$whoami_json" | jq -r '.viewer.email // ""')"
  org_name="$(printf '%s' "$whoami_json" | jq -r '.organization.name // "unknown"')"
  org_slug="$(printf '%s' "$whoami_json" | jq -r '.organization.urlKey // ""')"
  info "Authenticated as ${viewer_name} (${viewer_email}) in workspace ${org_name} (${org_slug})"

  # 3. Select team
  local teams_json team_count
  teams_json="$(LINEAR_API_KEY="$api_key" bash "$LINEAR_SH" teams)"
  team_count="$(printf '%s' "$teams_json" | jq 'length')"
  [ "$team_count" -gt 0 ] || die "no Linear teams found for this API key"

  local selected_team_json=""
  if [ -n "$team_selector" ]; then
    selected_team_json="$(printf '%s' "$teams_json" | jq --arg sel "$team_selector" '
      map(select(.id == $sel or (.key | ascii_downcase) == ($sel | ascii_downcase) or (.name | ascii_downcase) == ($sel | ascii_downcase))) | .[0] // empty
    ')"
    [ -n "$selected_team_json" ] || die "team not found matching '${team_selector}'"
  elif [ "$team_count" -eq 1 ]; then
    selected_team_json="$(printf '%s' "$teams_json" | jq '.[0]')"
  else
    if [ "$non_interactive" -eq 1 ] || [ ! -t 0 ]; then
      die "multiple teams found; specify one with --team <key|id>"
    fi
    info ""
    info "Available Linear teams:"
    printf '%s' "$teams_json" | jq -r 'to_entries[] | "  \(.key + 1)) [\(.value.key)] \(.value.name)"'
    printf 'Select team [1-%s]: ' "$team_count"
    local team_idx
    IFS= read -r team_idx
    if ! printf '%s' "$team_idx" | grep -Eq '^[0-9]+$' || [ "$team_idx" -lt 1 ] || [ "$team_idx" -gt "$team_count" ]; then
      die "invalid team selection: ${team_idx}"
    fi
    selected_team_json="$(printf '%s' "$teams_json" | jq --argjson idx "$((team_idx - 1))" '.[$idx]')"
  fi

  local team_id team_key team_name
  team_id="$(printf '%s' "$selected_team_json" | jq -r '.id')"
  team_key="$(printf '%s' "$selected_team_json" | jq -r '.key')"
  team_name="$(printf '%s' "$selected_team_json" | jq -r '.name')"
  info "Team: [${team_key}] ${team_name}"

  # 4. Select optional project (or create a new board)
  local projects_json project_count selected_project_json="null"
  projects_json="$(LINEAR_API_KEY="$api_key" bash "$LINEAR_SH" projects --team "$team_id")"
  project_count="$(printf '%s' "$projects_json" | jq 'length')"

  if [ -n "$create_project_name" ]; then
    local existing_proj
    existing_proj="$(printf '%s' "$projects_json" | jq --arg sel "$create_project_name" '
      map(select((.name | ascii_downcase) == ($sel | ascii_downcase) or (.slugId | ascii_downcase) == ($sel | ascii_downcase))) | .[0] // empty
    ')"
    if [ -n "$existing_proj" ]; then
      info "Found existing project board: ${create_project_name}"
      selected_project_json="$existing_proj"
    elif [ "$dry_run" -eq 1 ]; then
      info "[dry-run] Would create Linear project board: ${create_project_name}"
      selected_project_json="$(jq -n --arg name "$create_project_name" '{id: "<to-be-created>", slugId: "<to-be-created>", name: $name}')"
    else
      info "Creating Linear project board: ${create_project_name}..."
      local created_proj_resp
      created_proj_resp="$(LINEAR_API_KEY="$api_key" bash "$LINEAR_SH" create-project --name "$create_project_name" --team "$team_id")"
      selected_project_json="$(printf '%s' "$created_proj_resp" | jq '.project')"
      info "Created board: $(printf '%s' "$selected_project_json" | jq -r '.name')"
    fi
  elif [ "$project_explicit" -eq 1 ]; then
    local lower_proj
    lower_proj="$(to_lower "$project_selector")"
    if [ "$lower_proj" = "none" ] || [ -z "$project_selector" ]; then
      selected_project_json="null"
    else
      selected_project_json="$(printf '%s' "$projects_json" | jq --arg sel "$project_selector" '
        map(select(.id == $sel or .slugId == $sel or (.name | ascii_downcase) == ($sel | ascii_downcase))) | .[0] // empty
      ')"
      [ -n "$selected_project_json" ] || die "project not found matching '${project_selector}'"
    fi
  elif [ "$project_count" -eq 1 ] && [ "$non_interactive" -eq 1 ]; then
    selected_project_json="$(printf '%s' "$projects_json" | jq '.[0]')"
  elif [ "$non_interactive" -eq 0 ] && [ -t 0 ]; then
    local default_board_name
    default_board_name="$(basename "$repo_root")"
    info ""
    info "Available projects (boards) for team ${team_key}:"
    info "  0) All projects (team-wide queue)"
    if [ "$project_count" -gt 0 ]; then
      printf '%s' "$projects_json" | jq -r 'to_entries[] | "  \(.key + 1)) \(.value.name) (\(.value.state // "active"))"'
    fi
    info "  c) Create a new Linear project board (default name: ${default_board_name})"
    printf 'Select project [0-%s, or c] (default 0): ' "$project_count"
    local proj_idx
    IFS= read -r proj_idx
    proj_idx="${proj_idx:-0}"
    if [ "$proj_idx" = "c" ] || [ "$proj_idx" = "C" ]; then
      printf 'New board name [default: %s]: ' "$default_board_name"
      local new_board_name
      IFS= read -r new_board_name || true
      new_board_name="${new_board_name:-$default_board_name}"
      if [ "$dry_run" -eq 1 ]; then
        info "[dry-run] Would create Linear project board: ${new_board_name}"
        selected_project_json="$(jq -n --arg name "$new_board_name" '{id: "<to-be-created>", slugId: "<to-be-created>", name: $name}')"
      else
        local created_proj_resp
        created_proj_resp="$(LINEAR_API_KEY="$api_key" bash "$LINEAR_SH" create-project --name "$new_board_name" --team "$team_id")"
        selected_project_json="$(printf '%s' "$created_proj_resp" | jq '.project')"
        info "Created board: $(printf '%s' "$selected_project_json" | jq -r '.name')"
      fi
    else
      if ! printf '%s' "$proj_idx" | grep -Eq '^[0-9]+$' || [ "$proj_idx" -lt 0 ] || [ "$proj_idx" -gt "$project_count" ]; then
        die "invalid project selection: ${proj_idx}"
      fi
      if [ "$proj_idx" -gt 0 ]; then
        selected_project_json="$(printf '%s' "$projects_json" | jq --argjson idx "$((proj_idx - 1))" '.[$idx]')"
      fi
    fi
  fi

  # 5. Resolve workflow states for the team
  local states_json mapped_states
  states_json="$(LINEAR_API_KEY="$api_key" bash "$LINEAR_SH" states --team "$team_id")"
  mapped_states="$(printf '%s' "$states_json" | jq '
    def pick_state(cond): (map(select(cond)) | .[0]) // null;
    def slim: if . == null then null else {id: .id, name: .name, type: .type} end;
    {
      backlog:    (pick_state(.type == "backlog") | slim),
      unstarted:  (pick_state(.type == "unstarted") | slim),
      inProgress: ((pick_state(.type == "started" and ((.name | ascii_downcase) | test("progress|doing|active"))) // pick_state(.type == "started")) | slim),
      inReview:   ((pick_state((.name | ascii_downcase) | test("review")) // pick_state(.type == "started" and ((.name | ascii_downcase) | test("progress") | not))) | slim),
      done:       (pick_state(.type == "completed") | slim),
      canceled:   (pick_state(.type == "canceled") | slim)
    }
  ')"

  # 6. Detect and connect coding agent CLIs (multi-agent onboarding)
  local detected_csv default_agents_csv
  detected_csv="$(detect_installed_agents)"
  if [ -n "$detected_csv" ]; then
    default_agents_csv="$detected_csv"
  else
    default_agents_csv="claude,codex,antigravity"
  fi

  local connected_csv=""
  if [ "$agents_explicit" -eq 1 ]; then
    connected_csv="$(parse_agent_selection "$agents_arg" 0)"
  elif [ "$non_interactive" -eq 0 ] && [ -t 0 ]; then
    info ""
    info "Detected coding agent CLIs:"
    local idx=1 a cli status_label
    for a in "${ALL_AGENTS[@]}"; do
      cli="$(agent_cli_name "$a")"
      if printf ',%s,' "$detected_csv" | grep -qF ",${a},"; then
        status_label="[installed]"
      else
        status_label="[not found]"
      fi
      printf '  %d) %-12s (%-8s) %s\n' "$idx" "$a" "$cli" "$status_label"
      idx=$((idx + 1))
    done
    printf 'Connect AI agents (comma-separated names/numbers or "all") [default: %s]: ' "$default_agents_csv"
    local agents_input
    IFS= read -r agents_input || true
    agents_input="${agents_input:-$default_agents_csv}"
    connected_csv="$(parse_agent_selection "$agents_input" 1)"
  else
    connected_csv="$default_agents_csv"
  fi

  # Split connected_csv into array (Bash 3.2 safe)
  local connected_agents=()
  local old_ifs="$IFS" item
  IFS=','
  for item in $connected_csv; do
    [ -n "$item" ] && connected_agents+=("$item")
  done
  IFS="$old_ifs"

  # 7. Select primary builder agent
  local builder=""
  if [ "$builder_explicit" -eq 1 ]; then
    builder="$(normalize_agent "$builder_arg")" || die "unsupported --builder '${builder_arg}'. Choose from: claude, codex, antigravity, opencode, pi"
  elif [ "$non_interactive" -eq 0 ] && [ -t 0 ] && [ "${#connected_agents[@]}" -gt 1 ]; then
    local default_builder="${connected_agents[0]}"
    printf 'Primary builder agent (%s) [default: %s]: ' "$connected_csv" "$default_builder"
    local builder_input
    IFS= read -r builder_input || true
    builder_input="${builder_input:-$default_builder}"
    builder="$(normalize_agent "$builder_input")" || die "unsupported builder agent '${builder_input}'"
  else
    builder="${connected_agents[0]}"
  fi

  if ! list_contains "$builder" "${connected_agents[@]}"; then
    connected_agents+=("$builder")
    connected_csv="$(join_by_comma "${connected_agents[@]}")"
  fi

  # 8. Select second-model PR reviewer agent
  local default_reviewer=""
  local cand
  for cand in "${connected_agents[@]}"; do
    if [ "$cand" != "$builder" ]; then
      default_reviewer="$cand"
      break
    fi
  done

  local reviewer=""
  local review_enabled="false"
  if [ "$reviewer_explicit" -eq 1 ]; then
    local lower_rev
    lower_rev="$(to_lower "$reviewer_arg" | tr -d '[:space:]')"
    if [ -z "$lower_rev" ] || [ "$lower_rev" = "none" ] || [ "$lower_rev" = "off" ] || [ "$lower_rev" = "disabled" ]; then
      reviewer=""
      review_enabled="false"
    else
      reviewer="$(normalize_agent "$lower_rev")" || die "unsupported --reviewer '${reviewer_arg}'. Choose from: claude, codex, antigravity, opencode, pi, none"
      review_enabled="true"
    fi
  elif [ "$non_interactive" -eq 0 ] && [ -t 0 ]; then
    local rev_prompt_default="${default_reviewer:-none}"
    printf 'Second-model PR reviewer agent (or "none") [default: %s]: ' "$rev_prompt_default"
    local rev_input
    IFS= read -r rev_input || true
    rev_input="${rev_input:-$rev_prompt_default}"
    local lower_rev
    lower_rev="$(to_lower "$rev_input" | tr -d '[:space:]')"
    if [ -z "$lower_rev" ] || [ "$lower_rev" = "none" ] || [ "$lower_rev" = "off" ] || [ "$lower_rev" = "disabled" ]; then
      reviewer=""
      review_enabled="false"
    else
      reviewer="$(normalize_agent "$lower_rev")" || die "unsupported reviewer agent '${rev_input}'"
      review_enabled="true"
    fi
  else
    if [ -n "$default_reviewer" ]; then
      reviewer="$default_reviewer"
      review_enabled="true"
    else
      reviewer=""
      review_enabled="false"
    fi
  fi

  if [ -n "$reviewer" ] && ! list_contains "$reviewer" "${connected_agents[@]}"; then
    connected_agents+=("$reviewer")
    connected_csv="$(join_by_comma "${connected_agents[@]}")"
  fi

  # Interactive follow-up for reviewer model & auto-fix loop
  if [ "$review_enabled" = "true" ] && [ "$non_interactive" -eq 0 ] && [ -t 0 ]; then
    if [ "$reviewer_model_explicit" -eq 0 ]; then
      printf 'Optional reviewer model override for %s [default: CLI default]: ' "$reviewer"
      local model_input
      IFS= read -r model_input || true
      reviewer_model="$model_input"
    fi
    if [ -z "$auto_fix_arg" ]; then
      printf 'Enable builder auto-fix loop when %s requests changes? [Y/n]: ' "$reviewer"
      local af_input
      IFS= read -r af_input || true
      case "$(to_lower "$af_input")" in
        n|no|false|0) auto_fix_arg="false" ;;
        *) auto_fix_arg="true" ;;
      esac
    fi
    if [ "$max_rounds_explicit" -eq 0 ] && [ "$auto_fix_arg" = "true" ]; then
      printf 'Max review/fix rounds [default: %s]: ' "$max_review_rounds"
      local rounds_input
      IFS= read -r rounds_input || true
      if [ -n "$rounds_input" ]; then
        if ! printf '%s' "$rounds_input" | grep -Eq '^[1-9][0-9]*$'; then
          die "max review rounds must be a positive integer (got: '${rounds_input}')"
        fi
        max_review_rounds="$rounds_input"
      fi
    fi
  fi

  local auto_fix="false"
  if [ -n "$auto_fix_arg" ]; then
    auto_fix="$auto_fix_arg"
  elif [ "$review_enabled" = "true" ]; then
    auto_fix="true"
  fi

  # Interactive prompt for installing skill files across connected agents
  if [ "$install_agents" -eq 0 ] && [ "$non_interactive" -eq 0 ] && [ -t 0 ]; then
    printf 'Install linear-worker skill files into this repo for (%s)? [y/N]: ' "$connected_csv"
    local inst_input
    IFS= read -r inst_input || true
    case "$(to_lower "$inst_input")" in
      y|yes) install_agents=1 ;;
    esac
  fi

  info "Agents connected: ${connected_csv} (builder: ${builder}, reviewer: ${reviewer:-none})"

  # 9. Assemble .linear-worker.json
  local connected_json
  connected_json="$(printf '%s' "$connected_csv" | jq -R 'split(",")')"

  local reviewer_agent_json="null"
  if [ -n "$reviewer" ]; then
    reviewer_agent_json="$(jq -n --arg r "$reviewer" '$r')"
  fi

  local config_json
  config_json="$(jq -n \
    --arg workspaceSlug "$org_slug" \
    --arg defaultBaseBranch "$base_branch" \
    --argjson team "$selected_team_json" \
    --argjson project "$selected_project_json" \
    --argjson states "$mapped_states" \
    --argjson connected "$connected_json" \
    --arg builder "$builder" \
    --argjson agentsReviewer "$reviewer_agent_json" \
    --argjson reviewEnabled "$review_enabled" \
    --arg reviewAgent "$reviewer" \
    --arg reviewModel "$reviewer_model" \
    --argjson autoFix "$auto_fix" \
    --argjson maxRounds "$max_review_rounds" \
    '{
      workspaceSlug: $workspaceSlug,
      defaultBaseBranch: $defaultBaseBranch,
      team: {id: $team.id, key: $team.key, name: $team.name},
      project: (if $project == null then null else {id: $project.id, slugId: $project.slugId, name: $project.name} end),
      states: $states,
      agents: {
        connected: $connected,
        builder: $builder,
        reviewer: $agentsReviewer
      },
      review: {
        enabled: $reviewEnabled,
        agent: $reviewAgent,
        model: $reviewModel,
        autoFix: $autoFix,
        maxRounds: $maxRounds,
        postToGithub: true,
        postToLinear: true
      }
    }'
  )"

  local install_sh_path=""
  install_sh_path="$(find_install_sh "$repo_root" || true)"

  if [ "$dry_run" -eq 1 ]; then
    info ""
    info "[dry-run] Would write ${config_file}:"
    printf '%s\n' "$config_json"
    info ""
    info "[dry-run] Would update LINEAR_API_KEY in ${env_file} (redacted)"
    if [ "$install_agents" -eq 1 ]; then
      if [ -n "$install_sh_path" ]; then
        info ""
        bash "$install_sh_path" --agent "$connected_csv" --scope project --target "$PWD" --dry-run
      else
        info "[dry-run] Would run: ./install.sh --agent ${connected_csv} --scope project --target \"${PWD}\""
      fi
    fi
    exit 0
  fi

  mkdir -p "$(dirname "$config_file")" "$(dirname "$env_file")"
  printf '%s\n' "$config_json" > "$config_file"
  upsert_dotenv_var "$env_file" "LINEAR_API_KEY" "$api_key"

  if [ "$install_agents" -eq 1 ]; then
    info ""
    if [ -n "$install_sh_path" ]; then
      bash "$install_sh_path" --agent "$connected_csv" --scope project --target "$PWD"
    else
      info "install.sh not found locally. Install for connected agents with:"
      info "  ./install.sh --agent ${connected_csv} --scope project --target \"${PWD}\""
    fi
  fi

  info ""
  info "Setup complete!"
  info "  Config written:  ${config_file}"
  info "  API key saved:   ${env_file}"
  info "  Agents:          ${connected_csv}"
  info "  Builder:         ${builder}"
  if [ "$review_enabled" = "true" ]; then
    info "  PR Reviewer:     ${reviewer}${reviewer_model:+ (model: ${reviewer_model})} (autoFix: ${auto_fix}, maxRounds: ${max_review_rounds})"
  else
    info "  PR Reviewer:     disabled"
  fi
  if [ "$install_agents" -eq 0 ]; then
    if [ -n "$install_sh_path" ]; then
      info "  Install agents:  ./install.sh --agent ${connected_csv} --scope project --target \"${PWD}\""
    else
      info "  Install agents:  npx skills add doronaviguy/claude-symphony-skill --skill linear-worker"
    fi
  fi
  if [ -f "${repo_root}/.gitignore" ]; then
    if ! grep -qxF ".env" "${repo_root}/.gitignore" 2>/dev/null || ! grep -qxF ".linear-worker.json" "${repo_root}/.gitignore" 2>/dev/null; then
      info "  Note: make sure .env and .linear-worker.json are listed in .gitignore."
    fi
  fi
}

main "$@"
