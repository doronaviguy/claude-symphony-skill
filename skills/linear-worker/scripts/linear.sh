#!/usr/bin/env bash
# linear.sh — Safe, portable Linear GraphQL CLI helper for linear-worker.
# Compatible with Bash 3.2+ (macOS default) and Linux. Requires curl and jq.

set -euo pipefail

LINEAR_API_URL="${LINEAR_API_URL:-https://api.linear.app/graphql}"
LINEAR_CURL_CMD="${LINEAR_CURL_CMD:-curl}"

# ---------------------------------------------------------------------------
# Logging & error helpers
# ---------------------------------------------------------------------------
die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

to_lower() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

is_uuid() {
  printf '%s' "$1" | grep -Eq '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
}

# ---------------------------------------------------------------------------
# Repo root, .env, and .linear-worker.json discovery
# ---------------------------------------------------------------------------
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

# Safely read a KEY=VALUE from a .env file without executing it as shell code.
read_dotenv_var() {
  local file="$1"
  local key="$2"
  [ -f "$file" ] || return 1

  local line val found=0
  while IFS= read -r line || [ -n "$line" ]; do
    # Strip trailing CR
    line="${line%$'\r'}"
    # Trim leading whitespace
    line="${line#"${line%%[![:space:]]*}"}"
    case "$line" in
      ''|\#*) continue ;;
      export\ *) line="${line#export }" ;;
    esac
    case "$line" in
      "${key}="*)
        val="${line#*=}"
        # Trim surrounding single or double quotes if matched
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
  if [ -f "${root}/.linear-worker.json" ]; then
    printf '%s' "${root}/.linear-worker.json"
    return
  fi
  printf '%s' "${root}/.linear-worker.json"
}

resolve_env_file() {
  if [ -n "${LINEAR_ENV_FILE:-}" ]; then
    printf '%s' "$LINEAR_ENV_FILE"
    return
  fi
  if [ -f "./.env" ]; then
    printf '%s' "./.env"
    return
  fi
  local root
  root="$(find_repo_root)"
  printf '%s' "${root}/.env"
}

load_env_defaults() {
  local env_file
  env_file="$(resolve_env_file)"
  [ -f "$env_file" ] || return 0

  local val
  if [ -z "${LINEAR_API_KEY:-}" ]; then
    if val="$(read_dotenv_var "$env_file" "LINEAR_API_KEY")"; then
      LINEAR_API_KEY="$val"
    fi
  fi
  if [ -z "${LINEAR_TEAM_KEY:-}" ]; then
    if val="$(read_dotenv_var "$env_file" "LINEAR_TEAM_KEY")"; then
      LINEAR_TEAM_KEY="$val"
    fi
  fi
  if [ -z "${LINEAR_TEAM_ID:-}" ]; then
    if val="$(read_dotenv_var "$env_file" "LINEAR_TEAM_ID")"; then
      LINEAR_TEAM_ID="$val"
    fi
  fi
  if [ -z "${LINEAR_PROJECT_ID:-}" ]; then
    if val="$(read_dotenv_var "$env_file" "LINEAR_PROJECT_ID")"; then
      LINEAR_PROJECT_ID="$val"
    fi
  fi
  if [ -z "${LINEAR_BASE_BRANCH:-}" ]; then
    if val="$(read_dotenv_var "$env_file" "LINEAR_BASE_BRANCH")"; then
      LINEAR_BASE_BRANCH="$val"
    fi
  fi
}

cfg_get() {
  local jq_expr="$1"
  local cfg
  cfg="$(resolve_config_file)"
  if [ -f "$cfg" ]; then
    jq -r "${jq_expr} // empty" "$cfg" 2>/dev/null || true
  fi
}

require_api_key() {
  load_env_defaults
  if [ -z "${LINEAR_API_KEY:-}" ]; then
    die "LINEAR_API_KEY is not set. Add it to .env or run skills/linear-worker/scripts/setup.sh"
  fi
}

# ---------------------------------------------------------------------------
# GraphQL transport (always encodes query + variables safely via jq)
# ---------------------------------------------------------------------------
build_graphql_payload() {
  local query="$1"
  local variables="${2:-}"
  [ -n "$variables" ] || variables='{}'
  jq -n \
    --arg query "$query" \
    --argjson variables "$variables" \
    '{query: $query, variables: $variables}'
}

gql_request() {
  local query="$1"
  local variables="${2:-}"
  [ -n "$variables" ] || variables='{}'
  require_api_key

  local payload
  payload="$(build_graphql_payload "$query" "$variables")"

  local response http_code body
  if [ "$LINEAR_CURL_CMD" = "curl" ]; then
    response="$(curl -sS -w '\n%{http_code}' -X POST "$LINEAR_API_URL" \
      -H "Content-Type: application/json" \
      -H "Authorization: ${LINEAR_API_KEY}" \
      --data-binary "$payload")" || die "failed to contact Linear API at ${LINEAR_API_URL}"
    http_code="${response##*$'\n'}"
    body="${response%$'\n'*}"
  else
    # Custom transport hook (used by tests) receives payload on stdin and URL as $1.
    body="$(printf '%s' "$payload" | "$LINEAR_CURL_CMD" "$LINEAR_API_URL")" || die "Linear API transport failed"
    http_code="200"
  fi

  if [ "$http_code" -lt 200 ] || [ "$http_code" -ge 300 ]; then
    printf 'error: Linear API returned HTTP %s\n%s\n' "$http_code" "$body" >&2
    exit 1
  fi

  if ! printf '%s' "$body" | jq -e . >/dev/null 2>&1; then
    printf 'error: Linear API returned invalid JSON:\n%s\n' "$body" >&2
    exit 1
  fi

  if printf '%s' "$body" | jq -e '(.errors // []) | length > 0' >/dev/null 2>&1; then
    local err_msg
    err_msg="$(printf '%s' "$body" | jq -r '.errors | map(.message) | join("; ")')"
    printf 'error: Linear GraphQL error: %s\n%s\n' "$err_msg" "$body" >&2
    exit 1
  fi

  printf '%s\n' "$body"
}

# ---------------------------------------------------------------------------
# Resolution helpers (team, issue, workflow state)
# ---------------------------------------------------------------------------
resolve_team_id() {
  local input="${1:-}"
  if [ -z "$input" ]; then
    input="${LINEAR_TEAM_ID:-$(cfg_get '.team.id')}"
  fi
  if [ -z "$input" ]; then
    input="${LINEAR_TEAM_KEY:-$(cfg_get '.team.key')}"
  fi
  [ -n "$input" ] || return 0

  if is_uuid "$input"; then
    printf '%s' "$input"
    return 0
  fi

  local key_upper
  key_upper="$(printf '%s' "$input" | tr '[:lower:]' '[:upper:]')"
  local query='query($key: String!) { teams(filter: { key: { eq: $key } }) { nodes { id key name } } }'
  local vars resp id
  vars="$(jq -n --arg key "$key_upper" '{key: $key}')"
  resp="$(gql_request "$query" "$vars")"
  id="$(printf '%s' "$resp" | jq -r '.data.teams.nodes[0].id // empty')"
  [ -n "$id" ] || die "team not found for key: ${input}"
  printf '%s' "$id"
}

fetch_issue_json() {
  local ref="$1"
  local query vars resp

  if is_uuid "$ref"; then
    query='query($id: String!) {
      issue(id: $id) {
        id identifier title description url priority priorityLabel branchName createdAt updatedAt
        state { id name type }
        team { id key name }
        project { id name slugId }
        assignee { id name email displayName }
        labels { nodes { id name } }
        cycle { id number name }
        parent { id identifier title }
        children { nodes { id identifier title state { name type } } }
        comments(first: 20) { nodes { id body createdAt user { name } } }
      }
    }'
    vars="$(jq -n --arg id "$ref" '{id: $id}')"
    resp="$(gql_request "$query" "$vars")"
    printf '%s' "$resp" | jq -e '.data.issue != null' >/dev/null || die "issue not found: ${ref}"
    printf '%s' "$resp" | jq '.data.issue'
    return 0
  fi

  # Parse IDENTIFIER like ENG-42 -> team key + issue number
  if printf '%s' "$ref" | grep -Eq '^[A-Za-z][A-Za-z0-9]*-[0-9]+$'; then
    local team_key issue_num
    team_key="$(printf '%s' "${ref%-*}" | tr '[:lower:]' '[:upper:]')"
    issue_num="${ref##*-}"
    query='query($teamKey: String!, $num: Float!) {
      issues(filter: { team: { key: { eq: $teamKey } }, number: { eq: $num } }, first: 1) {
        nodes {
          id identifier title description url priority priorityLabel branchName createdAt updatedAt
          state { id name type }
          team { id key name }
          project { id name slugId }
          assignee { id name email displayName }
          labels { nodes { id name } }
          cycle { id number name }
          parent { id identifier title }
          children { nodes { id identifier title state { name type } } }
          comments(first: 20) { nodes { id body createdAt user { name } } }
        }
      }
    }'
    vars="$(jq -n --arg teamKey "$team_key" --argjson num "$issue_num" '{teamKey: $teamKey, num: $num}')"
    resp="$(gql_request "$query" "$vars")"
    printf '%s' "$resp" | jq -e '.data.issues.nodes[0] != null' >/dev/null || die "issue not found: ${ref}"
    printf '%s' "$resp" | jq '.data.issues.nodes[0]'
    return 0
  fi

  die "invalid issue reference '${ref}': expected identifier (e.g. ENG-42) or UUID"
}

resolve_state_id() {
  local target="$1"
  local team_id="${2:-}"

  if is_uuid "$target"; then
    printf '%s' "$target"
    return 0
  fi

  local norm
  norm="$(to_lower "$target" | tr -d ' _-')"

  # Map common aliases to canonical config keys
  local cfg_key=""
  case "$norm" in
    backlog) cfg_key="backlog" ;;
    todo|unstarted) cfg_key="unstarted" ;;
    inprogress|progress|started|working) cfg_key="inProgress" ;;
    inreview|review|pr) cfg_key="inReview" ;;
    done|completed|complete) cfg_key="done" ;;
    canceled|cancelled) cfg_key="canceled" ;;
  esac

  # 1. Try .linear-worker.json first (if team matches or no team specified)
  local cfg_team_id
  cfg_team_id="$(cfg_get '.team.id')"
  if [ -n "$cfg_key" ] && { [ -z "$team_id" ] || [ -z "$cfg_team_id" ] || [ "$team_id" = "$cfg_team_id" ]; }; then
    local from_cfg
    from_cfg="$(cfg_get ".states.${cfg_key}.id")"
    if [ -n "$from_cfg" ]; then
      printf '%s' "$from_cfg"
      return 0
    fi
  fi

  # 2. Fall back to querying Linear workflowStates for the team
  if [ -z "$team_id" ]; then
    team_id="$(resolve_team_id "")"
  fi
  [ -n "$team_id" ] || die "cannot resolve workflow state '${target}': no team configured or provided"

  local query='query($teamId: ID!) { workflowStates(filter: { team: { id: { eq: $teamId } } }) { nodes { id name type } } }'
  local vars resp matched
  vars="$(jq -n --arg teamId "$team_id" '{teamId: $teamId}')"
  resp="$(gql_request "$query" "$vars")"

  # Match by normalized name first, then by Linear state type
  matched="$(printf '%s' "$resp" | jq -r --arg norm "$norm" --arg key "$cfg_key" '
    def normalize: ascii_downcase | gsub("[ _-]"; "");
    .data.workflowStates.nodes as $nodes
    | (
        ($nodes | map(select((.name | normalize) == $norm)) | .[0].id)
        // (if $key == "inReview" then ($nodes | map(select((.name | ascii_downcase) | test("review"))) | .[0].id) else null end)
        // (if $key == "inProgress" then ($nodes | map(select((.name | ascii_downcase) | test("progress|doing|active"))) | .[0].id) else null end)
        // (if $key == "unstarted" then ($nodes | map(select(.type == "unstarted")) | .[0].id) else null end)
        // (if $key == "backlog" then ($nodes | map(select(.type == "backlog")) | .[0].id) else null end)
        // (if $key == "inProgress" then ($nodes | map(select(.type == "started")) | .[0].id) else null end)
        // (if $key == "done" then ($nodes | map(select(.type == "completed")) | .[0].id) else null end)
        // (if $key == "canceled" then ($nodes | map(select(.type == "canceled")) | .[0].id) else null end)
      ) // empty
  ')"

  [ -n "$matched" ] || die "could not resolve workflow state '${target}' for team ${team_id}"
  printf '%s' "$matched"
}

# ---------------------------------------------------------------------------
# Subcommands
# ---------------------------------------------------------------------------
cmd_whoami() {
  local query='query { viewer { id name email displayName } organization { id name urlKey } }'
  local resp
  resp="$(gql_request "$query")"
  printf '%s' "$resp" | jq '.data'
}

cmd_teams() {
  local query='query { teams { nodes { id key name } } }'
  local resp
  resp="$(gql_request "$query")"
  printf '%s' "$resp" | jq '.data.teams.nodes'
}

cmd_projects() {
  local team_arg=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --team) shift; team_arg="${1:-}" ;;
      *) die "unknown option for projects: $1" ;;
    esac
    shift || true
  done

  local query vars resp
  if [ -n "$team_arg" ]; then
    local team_id
    team_id="$(resolve_team_id "$team_arg")"
    query='query($teamId: ID!) { projects(filter: { accessibleTeams: { id: { eq: $teamId } } }, first: 50) { nodes { id name slugId state } } }'
    vars="$(jq -n --arg teamId "$team_id" '{teamId: $teamId}')"
    resp="$(gql_request "$query" "$vars")"
  else
    query='query { projects(first: 50) { nodes { id name slugId state } } }'
    resp="$(gql_request "$query")"
  fi
  printf '%s' "$resp" | jq '.data.projects.nodes'
}

cmd_states() {
  local team_arg=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --team) shift; team_arg="${1:-}" ;;
      *) die "unknown option for states: $1" ;;
    esac
    shift || true
  done

  local team_id
  team_id="$(resolve_team_id "$team_arg")"
  [ -n "$team_id" ] || die "states requires --team <key-or-id> or a configured team in .linear-worker.json"

  local query='query($teamId: ID!) { workflowStates(filter: { team: { id: { eq: $teamId } } }) { nodes { id name type position } } }'
  local vars resp
  vars="$(jq -n --arg teamId "$team_id" '{teamId: $teamId}')"
  resp="$(gql_request "$query" "$vars")"
  printf '%s' "$resp" | jq '.data.workflowStates.nodes | sort_by(.position)'
}

cmd_issues() {
  local project_id="${LINEAR_PROJECT_ID:-$(cfg_get '.project.id')}"
  local team_arg=""
  local state_types="unstarted,backlog"
  local label=""
  local cycle=""
  local assignee=""
  local limit="20"
  local format="table"
  local all_projects=0

  while [ $# -gt 0 ]; do
    case "$1" in
      --project) shift; project_id="${1:-}" ;;
      --all-projects) all_projects=1; project_id="" ;;
      --team) shift; team_arg="${1:-}" ;;
      --state-type) shift; state_types="${1:-}" ;;
      --label) shift; label="${1:-}" ;;
      --cycle) shift; cycle="${1:-}" ;;
      --assignee) shift; assignee="${1:-}" ;;
      --limit) shift; limit="${1:-20}" ;;
      --format) shift; format="${1:-table}" ;;
      *) die "unknown option for issues: $1" ;;
    esac
    shift || true
  done

  if [ "$all_projects" -eq 1 ]; then
    project_id=""
  fi

  local team_id=""
  if [ -n "$team_arg" ] || [ -z "$project_id" ]; then
    team_id="$(resolve_team_id "$team_arg")"
  fi

  # Build dynamic Linear IssueFilter JSON via jq
  local filter="{}"
  if [ -n "$project_id" ]; then
    filter="$(printf '%s' "$filter" | jq --arg pid "$project_id" '. + {project: {id: {eq: $pid}}}')"
  fi
  if [ -n "$team_id" ]; then
    filter="$(printf '%s' "$filter" | jq --arg tid "$team_id" '. + {team: {id: {eq: $tid}}}')"
  fi
  if [ -n "$state_types" ] && [ "$state_types" != "all" ]; then
    filter="$(printf '%s' "$filter" | jq --arg csv "$state_types" '. + {state: {type: {in: ($csv | split(","))}}}')"
  fi
  if [ -n "$label" ]; then
    filter="$(printf '%s' "$filter" | jq --arg lbl "$label" '. + {labels: {name: {eqIgnoreCase: $lbl}}}')"
  fi
  if [ -n "$cycle" ]; then
    case "$(to_lower "$cycle")" in
      current|active)
        filter="$(printf '%s' "$filter" | jq '. + {cycle: {isActive: {eq: true}}}')"
        ;;
      *)
        filter="$(printf '%s' "$filter" | jq --arg cid "$cycle" '. + {cycle: {id: {eq: $cid}}}')"
        ;;
    esac
  fi
  if [ -n "$assignee" ]; then
    case "$(to_lower "$assignee")" in
      me)
        filter="$(printf '%s' "$filter" | jq '. + {assignee: {isMe: {eq: true}}}')"
        ;;
      unassigned|none)
        filter="$(printf '%s' "$filter" | jq '. + {assignee: {null: true}}')"
        ;;
      *@*)
        filter="$(printf '%s' "$filter" | jq --arg email "$assignee" '. + {assignee: {email: {eqIgnoreCase: $email}}}')"
        ;;
      *)
        filter="$(printf '%s' "$filter" | jq --arg name "$assignee" '. + {assignee: {name: {containsIgnoreCase: $name}}}')"
        ;;
    esac
  fi

  local query='query($filter: IssueFilter, $first: Int!) {
    issues(filter: $filter, first: $first, orderBy: updatedAt) {
      nodes {
        id identifier title description url priority priorityLabel createdAt updatedAt
        state { id name type }
        team { id key name }
        assignee { name displayName email }
        labels { nodes { name } }
        cycle { id number name }
      }
    }
  }'
  local vars resp sorted
  vars="$(jq -n --argjson filter "$filter" --argjson first "$limit" '{filter: $filter, first: $first}')"
  resp="$(gql_request "$query" "$vars")"

  # Sort: unstarted (Todo) before backlog, then priority 1..4 (0=None last), then oldest createdAt first
  sorted="$(printf '%s' "$resp" | jq '
    .data.issues.nodes
    | sort_by([
        (if .state.type == "unstarted" then 0 elif .state.type == "started" then 1 elif .state.type == "backlog" then 2 else 3 end),
        (if (.priority // 0) == 0 then 99 else .priority end),
        .createdAt
      ])
  ')"

  if [ "$format" = "json" ]; then
    printf '%s\n' "$sorted"
    return 0
  fi

  local count
  count="$(printf '%s' "$sorted" | jq 'length')"
  if [ "$count" -eq 0 ]; then
    printf 'No matching Linear issues found.\n'
    return 0
  fi

  printf '| # | Identifier | Title | Priority | State | Labels |\n'
  printf '|---|------------|-------|----------|-------|--------|\n'
  printf '%s' "$sorted" | jq -r '
    to_entries[]
    | [
        (.key + 1 | tostring),
        .value.identifier,
        (.value.title | gsub("\\|"; "/") | gsub("\n"; " ")),
        (.value.priorityLabel // (if .value.priority == 1 then "Urgent" elif .value.priority == 2 then "High" elif .value.priority == 3 then "Medium" elif .value.priority == 4 then "Low" else "None" end)),
        .value.state.name,
        ((.value.labels.nodes // []) | map(.name) | join(", "))
      ]
    | "| " + join(" | ") + " |"
  '
}

cmd_issue() {
  [ $# -ge 1 ] || die "usage: linear.sh issue <IDENTIFIER|UUID>"
  fetch_issue_json "$1"
}

cmd_set_state() {
  [ $# -ge 2 ] || die "usage: linear.sh set-state <IDENTIFIER|UUID> <state-name|key|UUID>"
  local ref="$1"
  local target_state="$2"

  local issue_id team_id=""
  if is_uuid "$ref"; then
    issue_id="$ref"
  else
    local issue_json
    issue_json="$(fetch_issue_json "$ref")"
    issue_id="$(printf '%s' "$issue_json" | jq -r '.id')"
    team_id="$(printf '%s' "$issue_json" | jq -r '.team.id // empty')"
  fi

  local state_id
  state_id="$(resolve_state_id "$target_state" "$team_id")"

  local query='mutation($id: String!, $stateId: String!) {
    issueUpdate(id: $id, input: { stateId: $stateId }) {
      success
      issue { id identifier title state { id name type } }
    }
  }'
  local vars resp
  vars="$(jq -n --arg id "$issue_id" --arg stateId "$state_id" '{id: $id, stateId: $stateId}')"
  resp="$(gql_request "$query" "$vars")"
  printf '%s' "$resp" | jq '.data.issueUpdate'
}

cmd_comment() {
  [ $# -ge 1 ] || die "usage: linear.sh comment <IDENTIFIER|UUID> [body | --body-file <path|- >]"
  local ref="$1"
  shift

  local body=""
  if [ $# -eq 0 ]; then
    die "comment requires a body string or --body-file <path|->"
  elif [ "$1" = "--body-file" ]; then
    shift
    local src="${1:-}"
    [ -n "$src" ] || die "--body-file requires a path or -"
    if [ "$src" = "-" ]; then
      body="$(cat)"
    else
      [ -f "$src" ] || die "body file not found: ${src}"
      body="$(cat "$src")"
    fi
  else
    body="$*"
  fi

  local issue_id
  if is_uuid "$ref"; then
    issue_id="$ref"
  else
    issue_id="$(fetch_issue_json "$ref" | jq -r '.id')"
  fi

  local query='mutation($issueId: String!, $body: String!) {
    commentCreate(input: { issueId: $issueId, body: $body }) {
      success
      comment { id url createdAt }
    }
  }'
  local vars resp
  vars="$(jq -n --arg issueId "$issue_id" --arg body "$body" '{issueId: $issueId, body: $body}')"
  resp="$(gql_request "$query" "$vars")"
  printf '%s' "$resp" | jq '.data.commentCreate'
}

cmd_create_issue() {
  local title=""
  local description=""
  local team_arg=""
  local project_id="${LINEAR_PROJECT_ID:-$(cfg_get '.project.id')}"
  local priority=""
  local state_arg=""
  local parent_ref=""
  local no_project=0

  while [ $# -gt 0 ]; do
    case "$1" in
      --title) shift; title="${1:-}" ;;
      --description) shift; description="${1:-}" ;;
      --description-file)
        shift
        local dsrc="${1:-}"
        [ -n "$dsrc" ] || die "--description-file requires a path or -"
        if [ "$dsrc" = "-" ]; then
          description="$(cat)"
        else
          [ -f "$dsrc" ] || die "description file not found: ${dsrc}"
          description="$(cat "$dsrc")"
        fi
        ;;
      --team) shift; team_arg="${1:-}" ;;
      --project) shift; project_id="${1:-}" ;;
      --no-project) no_project=1; project_id="" ;;
      --priority) shift; priority="${1:-}" ;;
      --state) shift; state_arg="${1:-}" ;;
      --parent) shift; parent_ref="${1:-}" ;;
      *) die "unknown option for create-issue: $1" ;;
    esac
    shift || true
  done

  [ -n "$title" ] || die "create-issue requires --title <title>"
  if [ "$no_project" -eq 1 ]; then
    project_id=""
  fi

  local team_id
  team_id="$(resolve_team_id "$team_arg")"
  [ -n "$team_id" ] || die "create-issue requires --team <key-or-id> or a configured team in .linear-worker.json"

  local input
  input="$(jq -n --arg teamId "$team_id" --arg title "$title" '{teamId: $teamId, title: $title}')"

  if [ -n "$description" ]; then
    input="$(printf '%s' "$input" | jq --arg desc "$description" '. + {description: $desc}')"
  fi
  if [ -n "$project_id" ]; then
    input="$(printf '%s' "$input" | jq --arg pid "$project_id" '. + {projectId: $pid}')"
  fi
  if [ -n "$priority" ]; then
    input="$(printf '%s' "$input" | jq --argjson p "$priority" '. + {priority: $p}')"
  fi
  if [ -n "$state_arg" ]; then
    local state_id
    state_id="$(resolve_state_id "$state_arg" "$team_id")"
    input="$(printf '%s' "$input" | jq --arg sid "$state_id" '. + {stateId: $sid}')"
  fi
  if [ -n "$parent_ref" ]; then
    local parent_id
    if is_uuid "$parent_ref"; then
      parent_id="$parent_ref"
    else
      parent_id="$(fetch_issue_json "$parent_ref" | jq -r '.id')"
    fi
    input="$(printf '%s' "$input" | jq --arg pid "$parent_id" '. + {parentId: $pid}')"
  fi

  local query='mutation($input: IssueCreateInput!) {
    issueCreate(input: $input) {
      success
      issue { id identifier title url state { name } }
    }
  }'
  local vars resp
  vars="$(jq -n --argjson input "$input" '{input: $input}')"
  resp="$(gql_request "$query" "$vars")"
  printf '%s' "$resp" | jq '.data.issueCreate'
}

cmd_update_issue() {
  [ $# -ge 1 ] || die "usage: linear.sh update-issue <IDENTIFIER|UUID> [--title <t>] [--description <d>|--description-file <path|->] [--priority <0-4>] [--state <state>] [--project <id>]"
  local ref="$1"
  shift

  local title="" has_title=0
  local description="" has_desc=0
  local priority="" has_priority=0
  local state_arg="" has_state=0
  local project_id="" has_project=0

  while [ $# -gt 0 ]; do
    case "$1" in
      --title) shift; title="${1:-}"; has_title=1 ;;
      --description) shift; description="${1:-}"; has_desc=1 ;;
      --description-file)
        shift
        local dsrc="${1:-}"
        [ -n "$dsrc" ] || die "--description-file requires a path or -"
        if [ "$dsrc" = "-" ]; then
          description="$(cat)"
        else
          [ -f "$dsrc" ] || die "description file not found: ${dsrc}"
          description="$(cat "$dsrc")"
        fi
        has_desc=1
        ;;
      --priority) shift; priority="${1:-}"; has_priority=1 ;;
      --state) shift; state_arg="${1:-}"; has_state=1 ;;
      --project) shift; project_id="${1:-}"; has_project=1 ;;
      *) die "unknown option for update-issue: $1" ;;
    esac
    shift || true
  done

  if [ "$has_title" -eq 0 ] && [ "$has_desc" -eq 0 ] && [ "$has_priority" -eq 0 ] && [ "$has_state" -eq 0 ] && [ "$has_project" -eq 0 ]; then
    die "update-issue requires at least one field (--title, --description, --description-file, --priority, --state, --project)"
  fi

  local issue_id team_id=""
  if is_uuid "$ref"; then
    issue_id="$ref"
  else
    local issue_json
    issue_json="$(fetch_issue_json "$ref")"
    issue_id="$(printf '%s' "$issue_json" | jq -r '.id')"
    team_id="$(printf '%s' "$issue_json" | jq -r '.team.id // empty')"
  fi

  local input='{}'
  if [ "$has_title" -eq 1 ]; then
    input="$(printf '%s' "$input" | jq --arg t "$title" '. + {title: $t}')"
  fi
  if [ "$has_desc" -eq 1 ]; then
    input="$(printf '%s' "$input" | jq --arg d "$description" '. + {description: $d}')"
  fi
  if [ "$has_priority" -eq 1 ]; then
    input="$(printf '%s' "$input" | jq --argjson p "$priority" '. + {priority: $p}')"
  fi
  if [ "$has_project" -eq 1 ]; then
    input="$(printf '%s' "$input" | jq --arg pid "$project_id" '. + {projectId: $pid}')"
  fi
  if [ "$has_state" -eq 1 ]; then
    local state_id
    state_id="$(resolve_state_id "$state_arg" "$team_id")"
    input="$(printf '%s' "$input" | jq --arg sid "$state_id" '. + {stateId: $sid}')"
  fi

  local query='mutation($id: String!, $input: IssueUpdateInput!) {
    issueUpdate(id: $id, input: $input) {
      success
      issue { id identifier title url priority state { id name type } }
    }
  }'
  local vars resp
  vars="$(jq -n --arg id "$issue_id" --argjson input "$input" '{id: $id, input: $input}')"
  resp="$(gql_request "$query" "$vars")"
  printf '%s' "$resp" | jq '.data.issueUpdate'
}

cmd_search() {
  [ $# -ge 1 ] || die "usage: linear.sh search <query> [--team <key|id>] [--project <id>] [--all-projects] [--include-done] [--limit <N>] [--format table|json]"
  local search_term="$1"
  shift

  local project_id="${LINEAR_PROJECT_ID:-$(cfg_get '.project.id')}"
  local all_projects=0
  local team_arg=""
  local include_done=0
  local limit="15"
  local format="table"

  while [ $# -gt 0 ]; do
    case "$1" in
      --project) shift; project_id="${1:-}" ;;
      --all-projects) all_projects=1; project_id="" ;;
      --team) shift; team_arg="${1:-}" ;;
      --include-done) include_done=1 ;;
      --limit) shift; limit="${1:-15}" ;;
      --format) shift; format="${1:-table}" ;;
      *) die "unknown option for search: $1" ;;
    esac
    shift || true
  done

  if [ "$all_projects" -eq 1 ]; then
    project_id=""
  fi

  local filter='{}'
  filter="$(printf '%s' "$filter" | jq --arg q "$search_term" '. + {or: [{title: {containsIgnoreCase: $q}}, {description: {containsIgnoreCase: $q}}]}')"

  if [ -n "$project_id" ]; then
    filter="$(printf '%s' "$filter" | jq --arg pid "$project_id" '. + {project: {id: {eq: $pid}}}')"
  else
    local team_id
    team_id="$(resolve_team_id "$team_arg")"
    if [ -n "$team_id" ]; then
      filter="$(printf '%s' "$filter" | jq --arg tid "$team_id" '. + {team: {id: {eq: $tid}}}')"
    fi
  fi

  if [ "$include_done" -eq 0 ]; then
    filter="$(printf '%s' "$filter" | jq '. + {state: {type: {in: ["backlog", "unstarted", "started"]}}}')"
  fi

  local query='query($filter: IssueFilter, $first: Int!) {
    issues(filter: $filter, first: $first, orderBy: updatedAt) {
      nodes {
        id identifier title description url priority priorityLabel createdAt updatedAt
        state { id name type }
        team { id key name }
        labels { nodes { name } }
      }
    }
  }'
  local vars resp nodes
  vars="$(jq -n --argjson filter "$filter" --argjson first "$limit" '{filter: $filter, first: $first}')"
  resp="$(gql_request "$query" "$vars")"
  nodes="$(printf '%s' "$resp" | jq '.data.issues.nodes // []')"

  if [ "$format" = "json" ]; then
    printf '%s\n' "$nodes"
    return 0
  fi

  local count
  count="$(printf '%s' "$nodes" | jq 'length')"
  if [ "$count" -eq 0 ]; then
    printf 'No matching Linear issues found for "%s".\n' "$search_term"
    return 0
  fi

  printf '| # | Identifier | Title | Priority | State | Labels |\n'
  printf '|---|------------|-------|----------|-------|--------|\n'
  printf '%s' "$nodes" | jq -r '
    to_entries[]
    | [
        (.key + 1 | tostring),
        .value.identifier,
        (.value.title | gsub("\\|"; "/") | gsub("\n"; " ")),
        (.value.priorityLabel // (if .value.priority == 1 then "Urgent" elif .value.priority == 2 then "High" elif .value.priority == 3 then "Medium" elif .value.priority == 4 then "Low" else "None" end)),
        .value.state.name,
        ((.value.labels.nodes // []) | map(.name) | join(", "))
      ]
    | "| " + join(" | ") + " |"
  '
}

save_project_to_config() {
  local project_json="$1"
  local team_id="${2:-}"
  local cfg
  cfg="$(resolve_config_file)"
  local slim_proj
  slim_proj="$(printf '%s' "$project_json" | jq '{id: .id, slugId: (.slugId // ""), name: .name}')"

  if [ -f "$cfg" ] && jq -e . "$cfg" >/dev/null 2>&1; then
    local tmp
    tmp="$(mktemp)"
    jq --argjson project "$slim_proj" '.project = $project' "$cfg" > "$tmp"
    mv "$tmp" "$cfg"
    return 0
  fi

  # Bootstrap a minimal .linear-worker.json if none exists yet.
  local whoami_json org_slug teams_json team_json states_json mapped_states base_branch="main"
  whoami_json="$(cmd_whoami)"
  org_slug="$(printf '%s' "$whoami_json" | jq -r '.organization.urlKey // ""')"
  teams_json="$(cmd_teams)"
  if [ -n "$team_id" ]; then
    team_json="$(printf '%s' "$teams_json" | jq --arg tid "$team_id" 'map(select(.id == $tid)) | .[0] // empty')"
  else
    team_json="$(printf '%s' "$teams_json" | jq '.[0] // empty')"
  fi
  [ -n "$team_json" ] || die "unable to resolve team while saving board config"
  team_id="$(printf '%s' "$team_json" | jq -r '.id')"

  states_json="$(cmd_states --team "$team_id")"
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

  if command -v git >/dev/null 2>&1; then
    local symref
    symref="$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || true)"
    if [ -n "$symref" ]; then
      base_branch="${symref#origin/}"
    fi
  fi

  local cfg_dir
  cfg_dir="$(dirname "$cfg")"
  mkdir -p "$cfg_dir"
  jq -n \
    --arg workspaceSlug "$org_slug" \
    --arg defaultBaseBranch "$base_branch" \
    --argjson team "$(printf '%s' "$team_json" | jq '{id: .id, key: .key, name: .name}')" \
    --argjson project "$slim_proj" \
    --argjson states "$mapped_states" \
    '{
      workspaceSlug: $workspaceSlug,
      defaultBaseBranch: $defaultBaseBranch,
      team: $team,
      project: $project,
      states: $states
    }' > "$cfg"
}

cmd_create_project() {
  local name=""
  local description=""
  local team_arg=""
  local save_cfg=0

  while [ $# -gt 0 ]; do
    case "$1" in
      --name) shift; name="${1:-}" ;;
      --description) shift; description="${1:-}" ;;
      --team) shift; team_arg="${1:-}" ;;
      --save) save_cfg=1 ;;
      *) die "unknown option for create-project: $1" ;;
    esac
    shift || true
  done

  [ -n "$name" ] || die "create-project requires --name <project-name>"

  local team_id
  team_id="$(resolve_team_id "$team_arg")"
  if [ -z "$team_id" ]; then
    local teams_json team_count
    teams_json="$(cmd_teams)"
    team_count="$(printf '%s' "$teams_json" | jq 'length')"
    if [ "$team_count" -eq 1 ]; then
      team_id="$(printf '%s' "$teams_json" | jq -r '.[0].id')"
    else
      die "create-project requires --team <key|id> or a configured team in .linear-worker.json"
    fi
  fi

  local input
  input="$(jq -n --arg name "$name" --arg tid "$team_id" '{name: $name, teamIds: [$tid]}')"
  if [ -n "$description" ]; then
    input="$(printf '%s' "$input" | jq --arg desc "$description" '. + {description: $desc}')"
  fi

  local query='mutation($input: ProjectCreateInput!) {
    projectCreate(input: $input) {
      success
      project { id name slugId url state }
    }
  }'
  local vars resp result proj_json
  vars="$(jq -n --argjson input "$input" '{input: $input}')"
  resp="$(gql_request "$query" "$vars")"
  result="$(printf '%s' "$resp" | jq '.data.projectCreate')"

  if [ "$save_cfg" -eq 1 ]; then
    proj_json="$(printf '%s' "$result" | jq '.project')"
    save_project_to_config "$proj_json" "$team_id"
  fi

  printf '%s\n' "$result"
}

cmd_ensure_board() {
  local board_name=""
  local board_name_explicit=0
  local description=""
  local team_arg=""
  local allow_create=1
  local save_cfg=1

  while [ $# -gt 0 ]; do
    case "$1" in
      --name) shift; board_name="${1:-}"; board_name_explicit=1 ;;
      --description) shift; description="${1:-}" ;;
      --team) shift; team_arg="${1:-}" ;;
      --create) allow_create=1 ;;
      --no-create) allow_create=0 ;;
      --save) save_cfg=1 ;;
      --no-save) save_cfg=0 ;;
      *) die "unknown option for ensure-board: $1" ;;
    esac
    shift || true
  done

  if [ -z "$board_name" ]; then
    board_name="$(basename "$(find_repo_root)")"
  fi

  # 1. If a project board is already configured (and caller didn't request a different named board), reuse it.
  local cfg configured_proj configured_id configured_name
  cfg="$(resolve_config_file)"
  if [ -f "$cfg" ] && jq -e '.project.id != null and (.project.id | length) > 0' "$cfg" >/dev/null 2>&1; then
    configured_proj="$(jq '.project' "$cfg")"
    configured_id="$(printf '%s' "$configured_proj" | jq -r '.id')"
    configured_name="$(printf '%s' "$configured_proj" | jq -r '.name // ""')"
    if [ "$board_name_explicit" -eq 0 ] || [ "$(to_lower "$configured_name")" = "$(to_lower "$board_name")" ]; then
      jq -n \
        --arg status "configured" \
        --argjson created false \
        --argjson project "$configured_proj" \
        '{status: $status, created: $created, project: $project}'
      return 0
    fi
  fi

  # 2. Resolve team ID (configured, --team, or single accessible team)
  local team_id
  team_id="$(resolve_team_id "$team_arg")"
  if [ -z "$team_id" ]; then
    local teams_json team_count
    teams_json="$(cmd_teams)"
    team_count="$(printf '%s' "$teams_json" | jq 'length')"
    if [ "$team_count" -eq 1 ]; then
      team_id="$(printf '%s' "$teams_json" | jq -r '.[0].id')"
    else
      die "multiple teams found and none configured; pass --team <key|id> or run setup.sh"
    fi
  fi

  # 3. Check existing projects on this team for a name/slug match
  local projects_json matched_proj
  projects_json="$(cmd_projects --team "$team_id")"
  matched_proj="$(printf '%s' "$projects_json" | jq --arg name "$board_name" '
    map(select((.name | ascii_downcase) == ($name | ascii_downcase) or (.slugId | ascii_downcase) == ($name | ascii_downcase)))
    | .[0] // empty
  ')"

  if [ -n "$matched_proj" ]; then
    if [ "$save_cfg" -eq 1 ]; then
      save_project_to_config "$matched_proj" "$team_id"
    fi
    jq -n \
      --arg status "matched" \
      --argjson created false \
      --argjson project "$matched_proj" \
      '{status: $status, created: $created, project: $project}'
    return 0
  fi

  # 4. No known board found — create one unless --no-create was passed
  if [ "$allow_create" -eq 0 ]; then
    jq -n \
      --arg status "missing" \
      --argjson created false \
      --arg suggestedName "$board_name" \
      '{status: $status, created: $created, project: null, suggestedName: $suggestedName}'
    return 0
  fi

  local created_resp created_proj
  if [ -n "$description" ]; then
    created_resp="$(cmd_create_project --name "$board_name" --team "$team_id" --description "$description")"
  else
    created_resp="$(cmd_create_project --name "$board_name" --team "$team_id")"
  fi
  created_proj="$(printf '%s' "$created_resp" | jq '.project')"
  if [ "$save_cfg" -eq 1 ]; then
    save_project_to_config "$created_proj" "$team_id"
  fi
  jq -n \
    --arg status "created" \
    --argjson created true \
    --argjson project "$created_proj" \
    '{status: $status, created: $created, project: $project}'
}

cmd_config() {
  load_env_defaults
  local cfg env_file key_status
  cfg="$(resolve_config_file)"
  env_file="$(resolve_env_file)"
  if [ -n "${LINEAR_API_KEY:-}" ]; then
    key_status="set (${#LINEAR_API_KEY} chars)"
  else
    key_status="unset"
  fi
  jq -n \
    --arg apiUrl "$LINEAR_API_URL" \
    --arg apiKey "$key_status" \
    --arg envFile "$env_file" \
    --arg configFile "$cfg" \
    --argjson configExists "$( [ -f "$cfg" ] && echo true || echo false )" \
    --argjson config "$( [ -f "$cfg" ] && cat "$cfg" || echo 'null' )" \
    '{apiUrl: $apiUrl, apiKey: $apiKey, envFile: $envFile, configFile: $configFile, configExists: $configExists, config: $config}'
}

cmd_help() {
  cat <<'EOF'
Usage: linear.sh <command> [options]

Commands:
  whoami                        Verify LINEAR_API_KEY and show current user & workspace
  teams                         List accessible Linear teams
  projects [--team <key|id>]    List Linear projects
  states [--team <key|id>]      List workflow states for a team
  issues [options]              List issues (default: Todo & Backlog, priority sorted)
      --project <id>            Filter by project UUID (defaults to .linear-worker.json)
      --all-projects            Ignore configured project filter
      --team <key|id>           Filter by team key or UUID
      --state-type <csv|all>    Comma-separated state types (default: unstarted,backlog)
      --label <name>            Filter by label name (case-insensitive)
      --cycle <current|id>      Filter by active cycle or cycle UUID
      --assignee <me|unassigned|email|name>
      --limit <N>               Max issues to return (default: 20)
      --format <table|json>     Output format (default: table)
  issue <ID|UUID>               Fetch full details for one issue (e.g. ENG-42)
  search <query> [options]      Search issues by title/description (default: open issues)
      --project <id>            Filter by project UUID (defaults to .linear-worker.json)
      --all-projects            Ignore configured project filter
      --team <key|id>           Filter by team key or UUID
      --include-done            Include completed/canceled issues
      --limit <N>               Max issues to return (default: 15)
      --format <table|json>     Output format (default: table)
  set-state <ID|UUID> <state>   Move an issue (accepts key, name, or state UUID)
  comment <ID|UUID> <body>      Add a markdown comment (--body-file <path|-> supported)
  create-issue [options]        Create an issue or sub-issue
      --title <text>            Issue title (required)
      --description <text>      Markdown description (--description-file <path|-> supported)
      --team <key|id>           Team key or UUID
      --project <id>            Project UUID (--no-project to omit)
      --priority <0-4>          0=None, 1=Urgent, 2=High, 3=Medium, 4=Low
      --state <name|key|id>     Initial workflow state
      --parent <ID|UUID>        Parent issue for creating a sub-issue
  update-issue <ID|UUID> [opts] Update fields on an existing issue
      --title <text>            New issue title
      --description <text>      New description (--description-file <path|-> supported)
      --priority <0-4>          New priority (0-4)
      --state <name|key|id>     New workflow state
      --project <id>            Attach/move to project UUID
  create-project [options]      Create a new Linear project (board)
      --name <name>             Project board name (required)
      --team <key|id>           Team key or UUID
      --description <text>      Optional board description
      --save                    Save the new board to .linear-worker.json
  ensure-board [options]        Reuse configured/matching board or create one if missing
      --name <name>             Board name (defaults to repository directory name)
      --team <key|id>           Team key or UUID
      --description <text>      Optional description if creating a new board
      --no-create               Check only; do not create a new board if missing
      --no-save                 Do not update .linear-worker.json
  config                        Show resolved configuration (API key redacted)
  help                          Show this message

Environment:
  LINEAR_API_KEY                Linear personal API key (or loaded from .env)
  LINEAR_CONFIG_FILE            Override path to .linear-worker.json
  LINEAR_ENV_FILE               Override path to .env
  LINEAR_API_URL                Override GraphQL endpoint (default: https://api.linear.app/graphql)
EOF
}

# ---------------------------------------------------------------------------
# Entrypoint
# ---------------------------------------------------------------------------
main() {
  require_cmd jq
  if [ "$LINEAR_CURL_CMD" = "curl" ]; then
    require_cmd curl
  fi

  local cmd="${1:-help}"
  shift || true

  case "$cmd" in
    whoami)         cmd_whoami "$@" ;;
    teams)          cmd_teams "$@" ;;
    projects)       cmd_projects "$@" ;;
    states)         cmd_states "$@" ;;
    issues)         cmd_issues "$@" ;;
    issue)          cmd_issue "$@" ;;
    search)         cmd_search "$@" ;;
    set-state)      cmd_set_state "$@" ;;
    comment)        cmd_comment "$@" ;;
    create-issue)   cmd_create_issue "$@" ;;
    update-issue)   cmd_update_issue "$@" ;;
    create-project) cmd_create_project "$@" ;;
    ensure-board)   cmd_ensure_board "$@" ;;
    config)         cmd_config "$@" ;;
    help|-h|--help) cmd_help ;;
    *) die "unknown command: ${cmd}. Run 'linear.sh --help' for usage." ;;
  esac
}

main "$@"
