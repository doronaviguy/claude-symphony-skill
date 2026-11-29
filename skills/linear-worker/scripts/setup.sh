#!/usr/bin/env bash
# setup.sh — Interactive & CLI setup helper for linear-worker.
# Validates LINEAR_API_KEY, discovers Linear team/project/workflow states,
# and writes .linear-worker.json + .env so you never have to hand-edit UUIDs.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LINEAR_SH="${SCRIPT_DIR}/linear.sh"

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

Validate your Linear API key, select a team and optional project, resolve
workflow state IDs automatically, and write .linear-worker.json + .env.

Options:
  --api-key <key>        Linear API key (starts with lin_api_). If omitted,
                         reads LINEAR_API_KEY from env, .env, or prompts.
  --team <key|id>        Linear team key (e.g. ENG) or UUID
  --project <name|id|none>
                         Linear project name, slugId, UUID, or "none" for team-wide
  --base-branch <branch> Default git base branch (auto-detected if omitted)
  --config <path>        Path to write JSON config (default: <repo>/.linear-worker.json)
  --env-file <path>      Path to .env file (default: <repo>/.env)
  --dry-run              Validate and print generated config without writing files
  --non-interactive      Do not prompt; fail if required selections are ambiguous
  -h, --help             Show this help message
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
  local base_branch=""
  local config_file="${repo_root}/.linear-worker.json"
  local env_file="${repo_root}/.env"
  local dry_run=0
  local non_interactive=0

  while [ $# -gt 0 ]; do
    case "$1" in
      --api-key) shift; api_key="${1:-}" ;;
      --team) shift; team_selector="${1:-}" ;;
      --project) shift; project_selector="${1:-}"; project_explicit=1 ;;
      --base-branch) shift; base_branch="${1:-}" ;;
      --config) shift; config_file="${1:-}" ;;
      --env-file) shift; env_file="${1:-}" ;;
      --dry-run) dry_run=1 ;;
      --non-interactive) non_interactive=1 ;;
      -h|--help) usage; exit 0 ;;
      *) die "unknown option: $1 (run setup.sh --help)" ;;
    esac
    shift || true
  done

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
    info "Create a Linear API key at: https://linear.app/settings/api"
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

  # 4. Select optional project
  local projects_json project_count selected_project_json="null"
  projects_json="$(LINEAR_API_KEY="$api_key" bash "$LINEAR_SH" projects --team "$team_id")"
  project_count="$(printf '%s' "$projects_json" | jq 'length')"

  if [ "$project_explicit" -eq 1 ]; then
    local lower_proj
    lower_proj="$(printf '%s' "$project_selector" | tr '[:upper:]' '[:lower:]')"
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
  elif [ "$project_count" -gt 0 ] && [ "$non_interactive" -eq 0 ] && [ -t 0 ]; then
    info ""
    info "Available projects for team ${team_key}:"
    info "  0) All projects (team-wide queue)"
    printf '%s' "$projects_json" | jq -r 'to_entries[] | "  \(.key + 1)) \(.value.name) (\(.value.state // "active"))"'
    printf 'Select project [0-%s] (default 0): ' "$project_count"
    local proj_idx
    IFS= read -r proj_idx
    proj_idx="${proj_idx:-0}"
    if ! printf '%s' "$proj_idx" | grep -Eq '^[0-9]+$' || [ "$proj_idx" -lt 0 ] || [ "$proj_idx" -gt "$project_count" ]; then
      die "invalid project selection: ${proj_idx}"
    fi
    if [ "$proj_idx" -gt 0 ]; then
      selected_project_json="$(printf '%s' "$projects_json" | jq --argjson idx "$((proj_idx - 1))" '.[$idx]')"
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

  # 6. Assemble .linear-worker.json
  local config_json
  config_json="$(jq -n \
    --arg workspaceSlug "$org_slug" \
    --arg defaultBaseBranch "$base_branch" \
    --argjson team "$selected_team_json" \
    --argjson project "$selected_project_json" \
    --argjson states "$mapped_states" \
    '{
      workspaceSlug: $workspaceSlug,
      defaultBaseBranch: $defaultBaseBranch,
      team: {id: $team.id, key: $team.key, name: $team.name},
      project: (if $project == null then null else {id: $project.id, slugId: $project.slugId, name: $project.name} end),
      states: $states
    }'
  )"

  if [ "$dry_run" -eq 1 ]; then
    info ""
    info "[dry-run] Would write ${config_file}:"
    printf '%s\n' "$config_json"
    info ""
    info "[dry-run] Would update LINEAR_API_KEY in ${env_file} (redacted)"
    exit 0
  fi

  mkdir -p "$(dirname "$config_file")" "$(dirname "$env_file")"
  printf '%s\n' "$config_json" > "$config_file"
  upsert_dotenv_var "$env_file" "LINEAR_API_KEY" "$api_key"

  info ""
  info "Setup complete!"
  info "  Config written: ${config_file}"
  info "  API key saved:  ${env_file}"
  if [ -f "${repo_root}/.gitignore" ]; then
    if ! grep -qxF ".env" "${repo_root}/.gitignore" 2>/dev/null || ! grep -qxF ".linear-worker.json" "${repo_root}/.gitignore" 2>/dev/null; then
      info "  Note: make sure .env and .linear-worker.json are listed in .gitignore."
    fi
  fi
}

main "$@"
