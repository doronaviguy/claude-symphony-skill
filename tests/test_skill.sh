#!/usr/bin/env bash
# tests/test_skill.sh — Automated verification suite for linear-worker.
# Compatible with Bash 3.2+ (macOS default) and Linux.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SKILL_DIR="${REPO_ROOT}/skills/linear-worker"
LINEAR_SH="${SKILL_DIR}/scripts/linear.sh"
SETUP_SH="${SKILL_DIR}/scripts/setup.sh"
REVIEW_SH="${SKILL_DIR}/scripts/review.sh"
INSTALL_SH="${REPO_ROOT}/install.sh"

PASS_COUNT=0
FAIL_COUNT=0

TMP_ROOT="$(mktemp -d)"
cleanup() {
  rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf '  [PASS] %s\n' "$1"
}

fail() {
  FAIL_COUNT=$((FAIL_COUNT + 1))
  printf '  [FAIL] %s\n' "$1" >&2
}

assert_eq() {
  local expected="$1"
  local actual="$2"
  local label="$3"
  if [ "$expected" = "$actual" ]; then
    pass "$label"
  else
    fail "${label} (expected: '${expected}', got: '${actual}')"
  fi
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  local label="$3"
  if printf '%s' "$haystack" | grep -qF -- "$needle"; then
    pass "$label"
  else
    fail "${label} (expected to contain: '${needle}')"
  fi
}

assert_file_contains() {
  local path="$1"
  local needle="$2"
  local label="$3"
  if grep -qF -- "$needle" "$path"; then
    pass "$label"
  else
    fail "${label} (expected ${path} to contain: '${needle}')"
  fi
}

assert_file() {
  local path="$1"
  local label="$2"
  if [ -f "$path" ]; then
    pass "$label"
  else
    fail "${label} (missing file: ${path})"
  fi
}

assert_not_exists() {
  local path="$1"
  local label="$2"
  if [ ! -e "$path" ] && [ ! -L "$path" ]; then
    pass "$label"
  else
    fail "${label} (expected absent: ${path})"
  fi
}

# ===========================================================================
# 1. Skill Structure, Syntax & Frontmatter
# ===========================================================================
printf '\n1. Skill structure, syntax, and frontmatter\n'

assert_file "${SKILL_DIR}/SKILL.md" "canonical SKILL.md exists"
assert_file "${LINEAR_SH}" "scripts/linear.sh exists"
assert_file "${SETUP_SH}" "scripts/setup.sh exists"
assert_file "${REVIEW_SH}" "scripts/review.sh exists"
assert_file "${SKILL_DIR}/references/agents.md" "references/agents.md exists"
assert_file "${INSTALL_SH}" "install.sh exists"
assert_file "${REPO_ROOT}/LICENSE" "LICENSE exists"
assert_file "${REPO_ROOT}/.env.example" ".env.example exists"
assert_file "${REPO_ROOT}/AGENTS.md" "AGENTS.md exists"
assert_file "${REPO_ROOT}/CLAUDE.md" "CLAUDE.md exists"

if [ -x "$LINEAR_SH" ] && [ -x "$SETUP_SH" ] && [ -x "$REVIEW_SH" ] && [ -x "$INSTALL_SH" ]; then
  pass "helper and installer scripts are executable"
else
  fail "one or more scripts are not executable"
fi

for script in "$LINEAR_SH" "$SETUP_SH" "$REVIEW_SH" "$INSTALL_SH" "${REPO_ROOT}/tests/test_skill.sh"; do
  if /bin/bash -n "$script"; then
    pass "bash -n syntax valid: $(basename "$script")"
  else
    fail "bash -n syntax invalid: ${script}"
  fi
done

# Frontmatter checks (Agent Skills open standard)
first_line="$(head -n 1 "${SKILL_DIR}/SKILL.md")"
assert_eq "---" "$first_line" "SKILL.md starts with YAML frontmatter delimiter"

frontmatter="$(awk 'NR==1 && /^---$/ {in_fm=1; next} in_fm && /^---$/ {exit} in_fm {print}' "${SKILL_DIR}/SKILL.md")"
fm_name="$(printf '%s\n' "$frontmatter" | sed -n 's/^name:[[:space:]]*//p' | head -n 1)"
fm_desc="$(printf '%s\n' "$frontmatter" | sed -n 's/^description:[[:space:]]*//p' | head -n 1)"
fm_license="$(printf '%s\n' "$frontmatter" | sed -n 's/^license:[[:space:]]*//p' | head -n 1)"

assert_eq "linear-worker" "$fm_name" "frontmatter name matches skill directory (linear-worker)"
if printf '%s' "$fm_name" | grep -Eq '^[a-z0-9]+(-[a-z0-9]+)*$'; then
  pass "frontmatter name matches agentskills.io regex"
else
  fail "frontmatter name fails regex: ${fm_name}"
fi
if [ -n "$fm_desc" ] && [ "${#fm_desc}" -le 1024 ]; then
  pass "frontmatter description is non-empty and <= 1024 chars (${#fm_desc} chars)"
else
  fail "frontmatter description missing or > 1024 chars"
fi
assert_eq "MIT" "$fm_license" "frontmatter license is MIT"

# Required workflow modes documented in SKILL.md
skill_body="$(cat "${SKILL_DIR}/SKILL.md")"
for keyword in "Interactive pick" "Auto-pick" "Specific ticket" "Parallel batch" "Bugfix / hotfix" "Cross-Model PR Review" "PR review follow-up" "Plan-only / dry-run" "Track conversation" "Filtered queue"; do
  assert_contains "$skill_body" "$keyword" "SKILL.md documents mode: ${keyword}"
done

# Out-of-the-box symlinks & legacy cleanup
for link_path in "${REPO_ROOT}/.agents/skills/linear-worker" "${REPO_ROOT}/.claude/skills/linear-worker"; do
  if [ -L "$link_path" ] && [ -f "${link_path}/SKILL.md" ]; then
    pass "symlink resolves cleanly: ${link_path#${REPO_ROOT}/}"
  else
    fail "broken or missing symlink: ${link_path}"
  fi
done

assert_not_exists "${REPO_ROOT}/.claude/skills/linear-worker.md" "legacy .claude/skills/linear-worker.md removed"
assert_not_exists "${REPO_ROOT}/.claude/commands/linear-worker.md" "legacy .claude/commands/linear-worker.md removed"
assert_not_exists "${REPO_ROOT}/.claude/settings.local.json" "personal .claude/settings.local.json removed"

# .gitignore hygiene (must ignore secrets, must NOT ignore demo assets)
gitignore_content="$(cat "${REPO_ROOT}/.gitignore")"
assert_contains "$gitignore_content" ".env" ".gitignore ignores .env"
assert_contains "$gitignore_content" ".linear-worker.json" ".gitignore ignores .linear-worker.json"
assert_contains "$gitignore_content" ".worktrees/" ".gitignore ignores .worktrees/"
if printf '%s' "$gitignore_content" | grep -Eq 'demo/.*\.(mp4|gif|png)'; then
  fail ".gitignore must NOT ignore demo media assets"
else
  pass ".gitignore does not ignore demo media assets"
fi

# ===========================================================================
# 2. Zero Leaked Personal UUIDs, Slugs, or Claude-Only Attribution
# ===========================================================================
printf '\n2. Secret, UUID, and attribution hygiene\n'

scan_files=(
  "${SKILL_DIR}/SKILL.md"
  "${SKILL_DIR}/scripts/linear.sh"
  "${SKILL_DIR}/scripts/setup.sh"
  "${SKILL_DIR}/scripts/review.sh"
  "${SKILL_DIR}/references/agents.md"
  "${REPO_ROOT}/install.sh"
  "${REPO_ROOT}/AGENTS.md"
  "${REPO_ROOT}/CLAUDE.md"
  "${REPO_ROOT}/.env.example"
)

if grep -En '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}' "${scan_files[@]}" >/dev/null 2>&1; then
  fail "found hardcoded UUID in repository files"
else
  pass "zero hardcoded UUIDs in canonical skill, scripts, and docs"
fi

if grep -En 'a74f83e9f4e4|CLA-5|CLA-XX|claude-symphony/issue|Co-Authored-By: Claude|Generated with \[Claude Code\]' "${scan_files[@]}" >/dev/null 2>&1; then
  fail "found legacy personal slug, CLA key, or Claude-only attribution"
else
  pass "zero legacy slugs, CLA team keys, or Claude-only attribution"
fi

# ===========================================================================
# 3. linear.sh Unit Tests (Mocked GraphQL Transport)
# ===========================================================================
printf '\n3. linear.sh JSON construction & mocked GraphQL handling\n'

MOCK_DIR="${TMP_ROOT}/linear_mock"
mkdir -p "$MOCK_DIR"
MOCK_LOG="${MOCK_DIR}/requests.jsonl"
MOCK_CURL="${MOCK_DIR}/mock_curl.sh"

cat > "$MOCK_CURL" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
payload="$(cat)"
# Validate every outbound payload is valid JSON and log compact single-line JSONL
printf '%s' "$payload" | jq -e '.query and .variables' >/dev/null
printf '%s' "$payload" | jq -c . >> "$MOCK_LOG_FILE"

if [ "${MOCK_FORCE_ERROR:-0}" = "1" ]; then
  printf '{"errors":[{"message":"Authentication required"}]}'
  exit 0
fi

query="$(printf '%s' "$payload" | jq -r '.query')"
case "$query" in
  *"viewer {"*)
    cat <<'JSON'
{"data":{"viewer":{"id":"11111111-1111-1111-1111-111111111111","name":"Alex Dev","email":"alex@example.com","displayName":"Alex"},"organization":{"id":"22222222-2222-2222-2222-222222222222","name":"Acme Corp","urlKey":"acme"}}}
JSON
    ;;
  *"teams(filter:"*)
    cat <<'JSON'
{"data":{"teams":{"nodes":[{"id":"33333333-3333-3333-3333-333333333333","key":"ENG","name":"Engineering"}]}}}
JSON
    ;;
  *"teams {"*)
    cat <<'JSON'
{"data":{"teams":{"nodes":[{"id":"33333333-3333-3333-3333-333333333333","key":"ENG","name":"Engineering"},{"id":"33333333-3333-3333-3333-333333333334","key":"OPS","name":"Operations"}]}}}
JSON
    ;;
  *"projects("*)
    cat <<'JSON'
{"data":{"projects":{"nodes":[{"id":"44444444-4444-4444-4444-444444444444","name":"Web App","slugId":"web-app","state":"started"}]}}}
JSON
    ;;
  *"workflowStates("*)
    cat <<'JSON'
{"data":{"workflowStates":{"nodes":[
  {"id":"55555555-5555-5555-5555-555555555501","name":"Backlog","type":"backlog","position":1},
  {"id":"55555555-5555-5555-5555-555555555502","name":"Todo","type":"unstarted","position":2},
  {"id":"55555555-5555-5555-5555-555555555503","name":"In Progress","type":"started","position":3},
  {"id":"55555555-5555-5555-5555-555555555504","name":"In Review","type":"started","position":4},
  {"id":"55555555-5555-5555-5555-555555555505","name":"Done","type":"completed","position":5},
  {"id":"55555555-5555-5555-5555-555555555506","name":"Canceled","type":"canceled","position":6}
]}}}
JSON
    ;;
  *"number: { eq: \$num }"*)
    cat <<'JSON'
{"data":{"issues":{"nodes":[{"id":"66666666-6666-6666-6666-666666666642","identifier":"ENG-42","title":"Verify webhook signatures","description":"Validate HMAC-SHA256 header","url":"https://linear.app/acme/issue/ENG-42","priority":2,"priorityLabel":"High","branchName":"feat/eng-42-verify-webhook-signatures","createdAt":"2026-01-02T00:00:00Z","updatedAt":"2026-01-03T00:00:00Z","state":{"id":"55555555-5555-5555-5555-555555555502","name":"Todo","type":"unstarted"},"team":{"id":"33333333-3333-3333-3333-333333333333","key":"ENG","name":"Engineering"},"project":{"id":"44444444-4444-4444-4444-444444444444","name":"Web App","slugId":"web-app"},"assignee":null,"labels":{"nodes":[{"id":"l1","name":"security"}]},"cycle":null,"parent":null,"children":{"nodes":[]},"comments":{"nodes":[]}}]}}}
JSON
    ;;
  *"issues(filter:"*)
    cat <<'JSON'
{"data":{"issues":{"nodes":[
  {"id":"66666666-6666-6666-6666-666666666601","identifier":"ENG-10","title":"Backlog urgent","description":"","url":"https://linear.app/acme/issue/ENG-10","priority":1,"priorityLabel":"Urgent","createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-01T00:00:00Z","state":{"id":"55555555-5555-5555-5555-555555555501","name":"Backlog","type":"backlog"},"team":{"id":"33333333-3333-3333-3333-333333333333","key":"ENG","name":"Engineering"},"assignee":null,"labels":{"nodes":[]},"cycle":null},
  {"id":"66666666-6666-6666-6666-666666666602","identifier":"ENG-43","title":"Todo no priority","description":"","url":"https://linear.app/acme/issue/ENG-43","priority":0,"priorityLabel":"No priority","createdAt":"2026-01-01T00:00:00Z","updatedAt":"2026-01-01T00:00:00Z","state":{"id":"55555555-5555-5555-5555-555555555502","name":"Todo","type":"unstarted"},"team":{"id":"33333333-3333-3333-3333-333333333333","key":"ENG","name":"Engineering"},"assignee":null,"labels":{"nodes":[]},"cycle":null},
  {"id":"66666666-6666-6666-6666-666666666642","identifier":"ENG-42","title":"Verify webhook | signatures","description":"","url":"https://linear.app/acme/issue/ENG-42","priority":2,"priorityLabel":"High","createdAt":"2026-01-02T00:00:00Z","updatedAt":"2026-01-02T00:00:00Z","state":{"id":"55555555-5555-5555-5555-555555555502","name":"Todo","type":"unstarted"},"team":{"id":"33333333-3333-3333-3333-333333333333","key":"ENG","name":"Engineering"},"assignee":null,"labels":{"nodes":[{"name":"security"}]},"cycle":null}
]}}}
JSON
    ;;
  *"issueUpdate("*)
    cat <<'JSON'
{"data":{"issueUpdate":{"success":true,"issue":{"id":"66666666-6666-6666-6666-666666666642","identifier":"ENG-42","title":"Verify webhook signatures","state":{"id":"55555555-5555-5555-5555-555555555504","name":"In Review","type":"started"}}}}}
JSON
    ;;
  *"commentCreate("*)
    cat <<'JSON'
{"data":{"commentCreate":{"success":true,"comment":{"id":"77777777-7777-7777-7777-777777777777","url":"https://linear.app/acme/issue/ENG-42#comment-1","createdAt":"2026-01-03T00:00:00Z"}}}}
JSON
    ;;
  *"issueCreate("*)
    cat <<'JSON'
{"data":{"issueCreate":{"success":true,"issue":{"id":"88888888-8888-8888-8888-888888888888","identifier":"ENG-44","title":"Follow-up rotation","url":"https://linear.app/acme/issue/ENG-44","state":{"name":"Todo"}}}}}
JSON
    ;;
  *"projectCreate("*)
    proj_name="$(printf '%s' "$payload" | jq -r '.variables.input.name // "New Board"')"
    jq -n --arg name "$proj_name" '{data:{projectCreate:{success:true,project:{id:"99999999-9999-9999-9999-999999999999",name:$name,slugId:"new-board",url:"https://linear.app/acme/project/new-board",state:"planned"}}}}'
    ;;
  *)
    printf '{"errors":[{"message":"Unhandled mock query"}]}'
    ;;
esac
EOF
chmod +x "$MOCK_CURL"

# Test .env parsing (with quotes, comments, export prefix, and = inside value)
ENV_TEST_FILE="${MOCK_DIR}/.env"
CFG_TEST_FILE="${MOCK_DIR}/.linear-worker.json"
cat > "$ENV_TEST_FILE" <<'EOF'
# Comment line
export LINEAR_API_KEY="lin_api_test=secret_value"
EOF

cfg_out="$(LINEAR_ENV_FILE="$ENV_TEST_FILE" LINEAR_CONFIG_FILE="$CFG_TEST_FILE" "$LINEAR_SH" config)"
if printf '%s' "$cfg_out" | grep -qF "lin_api_test=secret_value"; then
  fail "linear.sh config leaked raw LINEAR_API_KEY"
else
  pass "linear.sh config redacts LINEAR_API_KEY"
fi
assert_contains "$cfg_out" "set (25 chars)" "linear.sh safely parses quoted export .env value containing '='"

# Test whoami
whoami_out="$(MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_ENV_FILE="$ENV_TEST_FILE" LINEAR_CONFIG_FILE="$CFG_TEST_FILE" "$LINEAR_SH" whoami)"
assert_eq "acme" "$(printf '%s' "$whoami_out" | jq -r '.organization.urlKey')" "linear.sh whoami returns organization urlKey"

# Test issues sorting & filter variables
issues_json="$(MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_ENV_FILE="$ENV_TEST_FILE" LINEAR_CONFIG_FILE="$CFG_TEST_FILE" "$LINEAR_SH" issues --team ENG --label security --cycle current --assignee me --format json)"
first_id="$(printf '%s' "$issues_json" | jq -r '.[0].identifier')"
second_id="$(printf '%s' "$issues_json" | jq -r '.[1].identifier')"
third_id="$(printf '%s' "$issues_json" | jq -r '.[2].identifier')"
assert_eq "ENG-42" "$first_id" "issues sort: Todo High ranked #1"
assert_eq "ENG-43" "$second_id" "issues sort: Todo No-priority ranked #2"
assert_eq "ENG-10" "$third_id" "issues sort: Backlog Urgent ranked #3 (Todo before Backlog)"

last_req="$(tail -n 1 "$MOCK_LOG")"
assert_eq "security" "$(printf '%s' "$last_req" | jq -r '.variables.filter.labels.name.eqIgnoreCase')" "issues passes --label filter in GraphQL variables"
assert_eq "true" "$(printf '%s' "$last_req" | jq -r '.variables.filter.cycle.isActive.eq')" "issues passes --cycle current filter in GraphQL variables"
assert_eq "true" "$(printf '%s' "$last_req" | jq -r '.variables.filter.assignee.isMe.eq')" "issues passes --assignee me filter in GraphQL variables"

issues_table="$(MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_ENV_FILE="$ENV_TEST_FILE" LINEAR_CONFIG_FILE="$CFG_TEST_FILE" "$LINEAR_SH" issues --team ENG --format table)"
assert_contains "$issues_table" "| 1 | ENG-42 | Verify webhook / signatures | High | Todo | security |" "issues table escapes pipes and formats cleanly"

# Test issue lookup by identifier
issue_out="$(MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_ENV_FILE="$ENV_TEST_FILE" LINEAR_CONFIG_FILE="$CFG_TEST_FILE" "$LINEAR_SH" issue ENG-42)"
assert_eq "https://linear.app/acme/issue/ENG-42" "$(printf '%s' "$issue_out" | jq -r '.url')" "linear.sh issue ENG-42 resolves issue details"

# Test set-state (resolving state dynamically via API when config file does not exist)
set_out="$(MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_ENV_FILE="$ENV_TEST_FILE" LINEAR_CONFIG_FILE="$CFG_TEST_FILE" "$LINEAR_SH" set-state ENG-42 inReview)"
assert_eq "true" "$(printf '%s' "$set_out" | jq -r '.success')" "linear.sh set-state ENG-42 inReview succeeds dynamically"
last_req="$(tail -n 1 "$MOCK_LOG")"
assert_eq "55555555-5555-5555-5555-555555555504" "$(printf '%s' "$last_req" | jq -r '.variables.stateId')" "set-state resolved In Review state UUID dynamically"

# Test comment with special characters (quotes, newlines, backticks, backslashes, $())
tricky_body=$'PR ready: "feat(ENG-42)"\nLine 2 with `backticks`, \\backslash, and $(not_executed)!'
comment_out="$(MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_ENV_FILE="$ENV_TEST_FILE" LINEAR_CONFIG_FILE="$CFG_TEST_FILE" "$LINEAR_SH" comment ENG-42 "$tricky_body")"
assert_eq "true" "$(printf '%s' "$comment_out" | jq -r '.success')" "linear.sh comment succeeds with special characters"
last_req="$(tail -n 1 "$MOCK_LOG")"
assert_eq "$tricky_body" "$(printf '%s' "$last_req" | jq -r '.variables.body')" "comment preserves exact special characters in JSON payload"

# Test create-issue with --parent sub-issue
create_out="$(MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_ENV_FILE="$ENV_TEST_FILE" LINEAR_CONFIG_FILE="$CFG_TEST_FILE" "$LINEAR_SH" create-issue --team ENG --title "Follow-up rotation" --parent ENG-42 --priority 3 --state Todo)"
assert_eq "ENG-44" "$(printf '%s' "$create_out" | jq -r '.issue.identifier')" "linear.sh create-issue creates sub-issue"
last_req="$(tail -n 1 "$MOCK_LOG")"
assert_eq "66666666-6666-6666-6666-666666666642" "$(printf '%s' "$last_req" | jq -r '.variables.input.parentId')" "create-issue resolved parentId from ENG-42"

# Test GraphQL error handling
if MOCK_FORCE_ERROR=1 MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_ENV_FILE="$ENV_TEST_FILE" LINEAR_CONFIG_FILE="$CFG_TEST_FILE" "$LINEAR_SH" whoami >/dev/null 2>&1; then
  fail "linear.sh should exit non-zero on GraphQL errors"
else
  pass "linear.sh exits non-zero on GraphQL errors"
fi

# Test create-issue --description-file, update-issue, search, create-project, and ensure-board
desc_out="$(printf 'Line 1\n"Quoted" & $special' | MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_ENV_FILE="$ENV_TEST_FILE" LINEAR_CONFIG_FILE="$CFG_TEST_FILE" "$LINEAR_SH" create-issue --title "Tracked from chat" --team ENG --description-file -)"
assert_eq "true" "$(printf '%s' "$desc_out" | jq -r '.success')" "linear.sh create-issue supports --description-file -"
last_desc="$(tail -n 1 "$MOCK_LOG" | jq -r '.variables.input.description')"
assert_contains "$last_desc" '"Quoted" & $special' "create-issue --description-file preserves special chars"

upd_out="$(MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_ENV_FILE="$ENV_TEST_FILE" LINEAR_CONFIG_FILE="$CFG_TEST_FILE" "$LINEAR_SH" update-issue ENG-42 --title "Updated title" --priority 2 --state inReview)"
assert_eq "true" "$(printf '%s' "$upd_out" | jq -r '.success')" "linear.sh update-issue updates existing ticket"
last_upd_title="$(tail -n 1 "$MOCK_LOG" | jq -r '.variables.input.title')"
assert_eq "Updated title" "$last_upd_title" "update-issue sends updated title in GraphQL variables"

search_json="$(MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_ENV_FILE="$ENV_TEST_FILE" LINEAR_CONFIG_FILE="$CFG_TEST_FILE" "$LINEAR_SH" search "webhook" --team ENG --format json)"
assert_eq "3" "$(printf '%s' "$search_json" | jq 'length')" "linear.sh search returns matching issues JSON"
last_search_q="$(tail -n 1 "$MOCK_LOG" | jq -r '.variables.filter.or[0].title.containsIgnoreCase')"
assert_eq "webhook" "$last_search_q" "linear.sh search passes case-insensitive query filter"

search_tbl="$(MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_ENV_FILE="$ENV_TEST_FILE" LINEAR_CONFIG_FILE="$CFG_TEST_FILE" "$LINEAR_SH" search "webhook" --team ENG --format table)"
assert_contains "$search_tbl" "ENG-42" "linear.sh search table formats matching issues"

# Test create-project --save updates .linear-worker.json
BOARD_CFG="${MOCK_DIR}/board.json"
cp_out="$(MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_ENV_FILE="$ENV_TEST_FILE" LINEAR_CONFIG_FILE="$BOARD_CFG" "$LINEAR_SH" create-project --name "Payments API" --team ENG --description "Tracked board" --save)"
assert_eq "true" "$(printf '%s' "$cp_out" | jq -r '.success')" "linear.sh create-project creates Linear project board"
assert_eq "Payments API" "$(jq -r '.project.name' "$BOARD_CFG")" "linear.sh create-project --save persists board to config"

# Test ensure-board: reuses already-configured board
eb_cfg="$(MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_ENV_FILE="$ENV_TEST_FILE" LINEAR_CONFIG_FILE="$BOARD_CFG" "$LINEAR_SH" ensure-board)"
assert_eq "configured" "$(printf '%s' "$eb_cfg" | jq -r '.status')" "ensure-board reuses configured project board"
assert_eq "false" "$(printf '%s' "$eb_cfg" | jq -r '.created')" "ensure-board does not recreate configured board"

# Test ensure-board: matches existing project by name and saves to config
BOARD_MATCH_CFG="${MOCK_DIR}/board_match.json"
eb_match="$(MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_ENV_FILE="$ENV_TEST_FILE" LINEAR_CONFIG_FILE="$BOARD_MATCH_CFG" "$LINEAR_SH" ensure-board --name "Web App" --team ENG)"
assert_eq "matched" "$(printf '%s' "$eb_match" | jq -r '.status')" "ensure-board matches existing team project by name"
assert_eq "web-app" "$(jq -r '.project.slugId' "$BOARD_MATCH_CFG")" "ensure-board saves matched board to config"

# Test ensure-board --no-create reports missing without creating
BOARD_MISS_CFG="${MOCK_DIR}/board_miss.json"
eb_miss="$(MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_ENV_FILE="$ENV_TEST_FILE" LINEAR_CONFIG_FILE="$BOARD_MISS_CFG" "$LINEAR_SH" ensure-board --name "Brand New Board" --team ENG --no-create)"
assert_eq "missing" "$(printf '%s' "$eb_miss" | jq -r '.status')" "ensure-board --no-create reports missing board"
assert_not_exists "$BOARD_MISS_CFG" "ensure-board --no-create does not write config"

# Test ensure-board creates new board when none matches and persists it
BOARD_NEW_CFG="${MOCK_DIR}/board_new.json"
eb_new="$(MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_ENV_FILE="$ENV_TEST_FILE" LINEAR_CONFIG_FILE="$BOARD_NEW_CFG" "$LINEAR_SH" ensure-board --name "Brand New Board" --team ENG)"
assert_eq "created" "$(printf '%s' "$eb_new" | jq -r '.status')" "ensure-board creates new Linear board when missing"
assert_eq "true" "$(printf '%s' "$eb_new" | jq -r '.created')" "ensure-board sets created=true on new board"
assert_eq "Brand New Board" "$(jq -r '.project.name' "$BOARD_NEW_CFG")" "ensure-board saves newly created board to config"

# ===========================================================================
# 4. setup.sh Dry-Run, Validation & Config Generation
# ===========================================================================
printf '\n4. setup.sh validation, dry-run, and config generation\n'

SETUP_TMP="${TMP_ROOT}/setup_test"
mkdir -p "$SETUP_TMP"

setup_help="$("$SETUP_SH" --help)"
assert_contains "$setup_help" "--dry-run" "setup.sh --help documents --dry-run"
assert_contains "$setup_help" "--agents" "setup.sh --help documents --agents"
assert_contains "$setup_help" "--builder" "setup.sh --help documents --builder"
assert_contains "$setup_help" "--reviewer" "setup.sh --help documents --reviewer"
assert_contains "$setup_help" "--reviewer-model" "setup.sh --help documents --reviewer-model"
assert_contains "$setup_help" "--auto-fix" "setup.sh --help documents --auto-fix"
assert_contains "$setup_help" "--max-review-rounds" "setup.sh --help documents --max-review-rounds"
assert_contains "$setup_help" "--install-agents" "setup.sh --help documents --install-agents"
assert_contains "$setup_help" "--create-project" "setup.sh --help documents --create-project"

# Non-interactive without API key must fail cleanly
if LINEAR_API_KEY="" "$SETUP_SH" --non-interactive --env-file "${SETUP_TMP}/missing.env" --config "${SETUP_TMP}/cfg.json" >/dev/null 2>&1; then
  fail "setup.sh should fail in --non-interactive mode when LINEAR_API_KEY is missing"
else
  pass "setup.sh fails cleanly without LINEAR_API_KEY in --non-interactive mode"
fi

# Dry-run validates & prints config without writing files
dry_out="$(MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_WORKER_DETECTED_AGENTS="claude,codex,antigravity" "$SETUP_SH" \
  --api-key "lin_api_mock_key_12345" \
  --team ENG \
  --project web-app \
  --base-branch main \
  --config "${SETUP_TMP}/.linear-worker.json" \
  --env-file "${SETUP_TMP}/.env" \
  --dry-run \
  --non-interactive)"

assert_contains "$dry_out" '"workspaceSlug": "acme"' "setup.sh --dry-run resolves workspaceSlug"
assert_contains "$dry_out" '"key": "ENG"' "setup.sh --dry-run resolves team"
assert_contains "$dry_out" '"slugId": "web-app"' "setup.sh --dry-run resolves project"
assert_contains "$dry_out" '"builder": "claude"' "setup.sh --dry-run selects detected builder"
assert_contains "$dry_out" '"reviewer": "codex"' "setup.sh --dry-run selects distinct second-model reviewer"
assert_not_exists "${SETUP_TMP}/.linear-worker.json" "setup.sh --dry-run does not create .linear-worker.json"
assert_not_exists "${SETUP_TMP}/.env" "setup.sh --dry-run does not create .env"

# Real run preserves existing .env entries and writes valid .linear-worker.json with multi-agent config
printf 'OTHER_VAR=keep_me\n' > "${SETUP_TMP}/.env"
MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_WORKER_DETECTED_AGENTS="claude,codex,antigravity" "$SETUP_SH" \
  --api-key "lin_api_mock_key_12345" \
  --team ENG \
  --project web-app \
  --base-branch main \
  --config "${SETUP_TMP}/.linear-worker.json" \
  --env-file "${SETUP_TMP}/.env" \
  --non-interactive >/dev/null

assert_file "${SETUP_TMP}/.linear-worker.json" "setup.sh writes .linear-worker.json"
assert_eq "55555555-5555-5555-5555-555555555503" "$(jq -r '.states.inProgress.id' "${SETUP_TMP}/.linear-worker.json")" "setup.sh maps In Progress state ID"
assert_eq "55555555-5555-5555-5555-555555555504" "$(jq -r '.states.inReview.id' "${SETUP_TMP}/.linear-worker.json")" "setup.sh maps In Review state ID"
assert_eq "claude,codex,antigravity" "$(jq -r '.agents.connected | join(",")' "${SETUP_TMP}/.linear-worker.json")" "setup.sh persists detected agents.connected"
assert_eq "claude" "$(jq -r '.agents.builder' "${SETUP_TMP}/.linear-worker.json")" "setup.sh persists agents.builder"
assert_eq "codex" "$(jq -r '.agents.reviewer' "${SETUP_TMP}/.linear-worker.json")" "setup.sh persists agents.reviewer"
assert_eq "true" "$(jq -r '.review.enabled' "${SETUP_TMP}/.linear-worker.json")" "setup.sh enables review by default with 2+ agents"
assert_eq "codex" "$(jq -r '.review.agent' "${SETUP_TMP}/.linear-worker.json")" "setup.sh persists review.agent"
assert_eq "true" "$(jq -r '.review.autoFix' "${SETUP_TMP}/.linear-worker.json")" "setup.sh enables review.autoFix by default"
assert_eq "2" "$(jq -r '.review.maxRounds' "${SETUP_TMP}/.linear-worker.json")" "setup.sh sets review.maxRounds=2 by default"
assert_eq "true" "$(jq -r '.review.postToGithub' "${SETUP_TMP}/.linear-worker.json")" "setup.sh sets review.postToGithub=true"
assert_eq "true" "$(jq -r '.review.postToLinear' "${SETUP_TMP}/.linear-worker.json")" "setup.sh sets review.postToLinear=true"
env_after="$(cat "${SETUP_TMP}/.env")"
assert_contains "$env_after" "OTHER_VAR=keep_me" "setup.sh preserves existing .env variables"
assert_contains "$env_after" "LINEAR_API_KEY=lin_api_mock_key_12345" "setup.sh saves LINEAR_API_KEY to .env"

# Explicit multi-agent CLI flags (--agents, --builder, --reviewer, --reviewer-model, --auto-fix, --max-review-rounds)
MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" "$SETUP_SH" \
  --api-key "lin_api_mock_key_12345" \
  --team ENG \
  --project none \
  --agents "claude,codex,antigravity,pi" \
  --builder antigravity \
  --reviewer claude \
  --reviewer-model claude-sonnet-4-6 \
  --auto-fix \
  --max-review-rounds 3 \
  --config "${SETUP_TMP}/multi.json" \
  --env-file "${SETUP_TMP}/multi.env" \
  --non-interactive >/dev/null

assert_eq "claude,codex,antigravity,pi" "$(jq -r '.agents.connected | join(",")' "${SETUP_TMP}/multi.json")" "setup.sh respects --agents CSV"
assert_eq "antigravity" "$(jq -r '.agents.builder' "${SETUP_TMP}/multi.json")" "setup.sh respects --builder"
assert_eq "claude" "$(jq -r '.agents.reviewer' "${SETUP_TMP}/multi.json")" "setup.sh respects --reviewer"
assert_eq "claude-sonnet-4-6" "$(jq -r '.review.model' "${SETUP_TMP}/multi.json")" "setup.sh respects --reviewer-model"
assert_eq "3" "$(jq -r '.review.maxRounds' "${SETUP_TMP}/multi.json")" "setup.sh respects --max-review-rounds"

# Single detected agent disables review by default; empty detection falls back to claude,codex,antigravity
MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_WORKER_DETECTED_AGENTS="pi" "$SETUP_SH" \
  --api-key "lin_api_mock_key_12345" \
  --team ENG \
  --project none \
  --config "${SETUP_TMP}/single.json" \
  --env-file "${SETUP_TMP}/single.env" \
  --non-interactive >/dev/null

assert_eq "pi" "$(jq -r '.agents.connected | join(",")' "${SETUP_TMP}/single.json")" "setup.sh uses single detected agent"
assert_eq "false" "$(jq -r '.review.enabled' "${SETUP_TMP}/single.json")" "setup.sh disables review when only 1 agent detected"
assert_eq "null" "$(jq -r '.agents.reviewer' "${SETUP_TMP}/single.json")" "setup.sh sets agents.reviewer to null when disabled"

MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_WORKER_DETECTED_AGENTS="" "$SETUP_SH" \
  --api-key "lin_api_mock_key_12345" \
  --team ENG \
  --project none \
  --config "${SETUP_TMP}/fallback.json" \
  --env-file "${SETUP_TMP}/fallback.env" \
  --non-interactive >/dev/null

assert_eq "claude,codex,antigravity" "$(jq -r '.agents.connected | join(",")' "${SETUP_TMP}/fallback.json")" "setup.sh falls back to claude,codex,antigravity when none detected"

# setup.sh --create-project creates a new board during onboarding (dry-run and real)
create_dry="$(MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_WORKER_DETECTED_AGENTS="claude,codex" "$SETUP_SH" \
  --api-key "lin_api_mock_key_12345" \
  --team ENG \
  --create-project "Fresh Repo Board" \
  --config "${SETUP_TMP}/created_dry.json" \
  --env-file "${SETUP_TMP}/created_dry.env" \
  --dry-run \
  --non-interactive)"
assert_contains "$create_dry" '"name": "Fresh Repo Board"' "setup.sh --create-project --dry-run previews new board"
assert_not_exists "${SETUP_TMP}/created_dry.json" "setup.sh --create-project --dry-run writes no files"

MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" LINEAR_WORKER_DETECTED_AGENTS="claude,codex" "$SETUP_SH" \
  --api-key "lin_api_mock_key_12345" \
  --team ENG \
  --create-project "Fresh Repo Board" \
  --config "${SETUP_TMP}/created.json" \
  --env-file "${SETUP_TMP}/created.env" \
  --non-interactive >/dev/null
assert_eq "Fresh Repo Board" "$(jq -r '.project.name' "${SETUP_TMP}/created.json")" "setup.sh --create-project creates and saves new board"
assert_eq "99999999-9999-9999-9999-999999999999" "$(jq -r '.project.id' "${SETUP_TMP}/created.json")" "setup.sh --create-project persists returned board ID"

# Explicit --reviewer none --no-auto-fix
MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" "$SETUP_SH" \
  --api-key "lin_api_mock_key_12345" \
  --team ENG \
  --project none \
  --agents claude,codex \
  --reviewer none \
  --no-auto-fix \
  --config "${SETUP_TMP}/noreview.json" \
  --env-file "${SETUP_TMP}/noreview.env" \
  --non-interactive >/dev/null

assert_eq "false" "$(jq -r '.review.enabled' "${SETUP_TMP}/noreview.json")" "setup.sh --reviewer none sets review.enabled=false"
assert_eq "false" "$(jq -r '.review.autoFix' "${SETUP_TMP}/noreview.json")" "setup.sh --no-auto-fix sets review.autoFix=false"

# --install-agents --dry-run invokes install.sh in dry-run mode
inst_dry_out="$(cd "$SETUP_TMP" && MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" "$SETUP_SH" \
  --api-key "lin_api_mock_key_12345" \
  --team ENG \
  --project none \
  --agents claude,codex \
  --install-agents \
  --config "${SETUP_TMP}/inst.json" \
  --env-file "${SETUP_TMP}/inst.env" \
  --dry-run \
  --non-interactive)"
assert_contains "$inst_dry_out" "[dry-run] copy (claude):" "setup.sh --install-agents --dry-run invokes install.sh dry-run"
assert_not_exists "${SETUP_TMP}/.claude/skills/linear-worker" "setup.sh --install-agents --dry-run creates no skill dirs"

# ===========================================================================
# 5. install.sh Tests Across All 5 Agents (Project & Global Scopes)
# ===========================================================================
printf '\n5. install.sh across all 5 agents (project & global)\n'

install_help="$("$INSTALL_SH" --help)"
assert_contains "$install_help" "--agent" "install.sh --help documents --agent"
assert_contains "$install_help" "--uninstall" "install.sh --help documents --uninstall"

PROJ_TMP="${TMP_ROOT}/project_repo"
HOME_TMP="${TMP_ROOT}/fake_home"
mkdir -p "$PROJ_TMP" "$HOME_TMP"

# Dry-run should not create any directories
"$INSTALL_SH" --agent all --scope project --target "$PROJ_TMP" --dry-run >/dev/null
assert_not_exists "${PROJ_TMP}/.claude/skills/linear-worker" "install.sh --dry-run does not create .claude path"
assert_not_exists "${PROJ_TMP}/.agents/skills/linear-worker" "install.sh --dry-run does not create .agents path"

# Project copy install for all 5 agents
"$INSTALL_SH" --agent all --scope project --target "$PROJ_TMP" --copy >/dev/null
for rel in ".claude/skills/linear-worker" ".agents/skills/linear-worker" ".opencode/skills/linear-worker" ".pi/skills/linear-worker"; do
  assert_file "${PROJ_TMP}/${rel}/SKILL.md" "project copy installed: ${rel}/SKILL.md"
  if [ -x "${PROJ_TMP}/${rel}/scripts/linear.sh" ] && [ -x "${PROJ_TMP}/${rel}/scripts/setup.sh" ] && [ -x "${PROJ_TMP}/${rel}/scripts/review.sh" ]; then
    pass "project copy preserves executable scripts (linear, setup, review): ${rel}"
  else
    fail "project copy missing executable scripts: ${rel}"
  fi
done

# Project uninstall removes all installed paths
"$INSTALL_SH" --agent all --scope project --target "$PROJ_TMP" --uninstall >/dev/null
for rel in ".claude/skills/linear-worker" ".agents/skills/linear-worker" ".opencode/skills/linear-worker" ".pi/skills/linear-worker"; do
  assert_not_exists "${PROJ_TMP}/${rel}" "project uninstall removed: ${rel}"
done

# Global symlink install for all 5 agents
HOME="$HOME_TMP" "$INSTALL_SH" --agent all --scope global --symlink >/dev/null
for rel in \
  ".claude/skills/linear-worker" \
  ".agents/skills/linear-worker" \
  ".gemini/config/skills/linear-worker" \
  ".config/opencode/skills/linear-worker" \
  ".pi/agent/skills/linear-worker"; do
  full="${HOME_TMP}/${rel}"
  if [ -L "$full" ] && [ -f "${full}/SKILL.md" ]; then
    pass "global symlink installed & resolves: ~/${rel}"
  else
    fail "global symlink missing or broken: ~/${rel}"
  fi
done

# Global uninstall removes all 5 symlinks without touching canonical source
HOME="$HOME_TMP" "$INSTALL_SH" --agent all --scope global --uninstall >/dev/null
for rel in \
  ".claude/skills/linear-worker" \
  ".agents/skills/linear-worker" \
  ".gemini/config/skills/linear-worker" \
  ".config/opencode/skills/linear-worker" \
  ".pi/agent/skills/linear-worker"; do
  assert_not_exists "${HOME_TMP}/${rel}" "global uninstall removed: ~/${rel}"
done
assert_file "${SKILL_DIR}/SKILL.md" "global uninstall leaves canonical SKILL.md intact"

# Individual & comma-separated agent install
HOME="$HOME_TMP" "$INSTALL_SH" --agent codex,pi --scope global --copy >/dev/null
assert_file "${HOME_TMP}/.agents/skills/linear-worker/SKILL.md" "comma-separated install created codex skill"
assert_file "${HOME_TMP}/.pi/agent/skills/linear-worker/SKILL.md" "comma-separated install created pi skill"
assert_not_exists "${HOME_TMP}/.claude/skills/linear-worker" "comma-separated install did not touch unselected agent (claude)"

# Error validation
if "$INSTALL_SH" --agent unknown-agent --scope project --target "$PROJ_TMP" >/dev/null 2>&1; then
  fail "install.sh should fail on unknown --agent"
else
  pass "install.sh rejects unknown --agent"
fi
if "$INSTALL_SH" --agent claude --scope invalid >/dev/null 2>&1; then
  fail "install.sh should fail on invalid --scope"
else
  pass "install.sh rejects invalid --scope"
fi

# ===========================================================================
# 6. review.sh Second-Model PR Review Tests
# ===========================================================================
printf '\n6. review.sh second-model PR review, CLI dispatch, and posting\n'

REV_TMP="${TMP_ROOT}/review_test"
REV_BIN="${REV_TMP}/bin"
mkdir -p "$REV_TMP" "$REV_BIN"

review_help="$("$REVIEW_SH" --help)"
assert_contains "$review_help" "--reviewer" "review.sh --help documents --reviewer"
assert_contains "$review_help" "--post-github" "review.sh --help documents --post-github"
assert_contains "$review_help" "--post-linear" "review.sh --help documents --post-linear"
assert_contains "$review_help" "--dry-run" "review.sh --help documents --dry-run"
assert_contains "$review_help" "--format" "review.sh --help documents --format"

# Mock gh CLI
GH_LOG="${REV_TMP}/gh_calls.log"
MOCK_GH="${REV_BIN}/gh"
cat > "$MOCK_GH" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$GH_LOG_FILE"

if [ "${1:-}" = "pr" ] && [ "${2:-}" = "view" ]; then
  cat <<'JSON'
{"number":87,"title":"feat(ENG-42): verify webhook signatures","body":"Adds HMAC-SHA256 verification for incoming webhooks.","url":"https://github.com/acme/web/pull/87","baseRefName":"main","headRefName":"feat/eng-42-verify-webhook-signatures","author":{"login":"alexdev"},"files":[{"path":"src/webhook.ts","additions":45,"deletions":3},{"path":"tests/webhook.test.ts","additions":60,"deletions":0}],"additions":105,"deletions":3}
JSON
  exit 0
fi

if [ "${1:-}" = "pr" ] && [ "${2:-}" = "diff" ]; then
  if [ "${MOCK_LARGE_DIFF:-0}" = "1" ]; then
    printf 'diff --git a/src/webhook.ts b/src/webhook.ts\n'
    # Generate > 300 bytes of diff content for truncation test
    i=0
    while [ "$i" -lt 20 ]; do
      printf '+const line_%d = "abcdefghijklmnopqrstuvwxyz0123456789";\n' "$i"
      i=$((i + 1))
    done
    exit 0
  fi
  cat <<'DIFF'
diff --git a/src/webhook.ts b/src/webhook.ts
--- a/src/webhook.ts
+++ b/src/webhook.ts
@@ -1,3 +1,12 @@
+import crypto from "crypto";
+export function verifySignature(payload: string, sig: string, secret: string): boolean {
+  const expected = crypto.createHmac("sha256", secret).update(payload).digest("hex");
+  return crypto.timingSafeEqual(Buffer.from(sig), Buffer.from(expected));
+}
DIFF
  exit 0
fi

if [ "${1:-}" = "pr" ] && [ "${2:-}" = "review" ]; then
  if [ "${MOCK_SELF_REVIEW_ERROR:-0}" = "1" ]; then
    case " $* " in
      *" --approve "*|*" --request-changes "*)
        printf 'GraphQL: Review Can not approve your own pull request\n' >&2
        exit 1
        ;;
    esac
  fi
  exit 0
fi

printf 'unexpected mock gh command: %s\n' "$*" >&2
exit 1
EOF
chmod +x "$MOCK_GH"

# Mock reviewer responses (APPROVE, REQUEST_CHANGES, fenced JSON)
MOCK_APPROVE="${REV_TMP}/mock_approve.sh"
cat > "$MOCK_APPROVE" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
cat <<'JSON'
{"verdict":"APPROVE","summary":"Clean HMAC-SHA256 verification with constant-time comparison and thorough tests.","findings":[]}
JSON
EOF
chmod +x "$MOCK_APPROVE"

MOCK_FENCED_APPROVE="${REV_TMP}/mock_fenced_approve.sh"
cat > "$MOCK_FENCED_APPROVE" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
cat <<'TXT'
```json
{"verdict":"APPROVE","summary":"Looks solid after fenced JSON extraction.","findings":[{"severity":"nit","file":"src/webhook.ts","line":4,"message":"Consider naming constant.","fix":"Extract DIGEST_ALG"}]}
```
TXT
EOF
chmod +x "$MOCK_FENCED_APPROVE"

MOCK_REQ_CHANGES="${REV_TMP}/mock_req_changes.sh"
cat > "$MOCK_REQ_CHANGES" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
cat <<'JSON'
{"verdict":"REQUEST_CHANGES","summary":"Missing timestamp freshness check leaves endpoint open to replay attacks.","findings":[{"severity":"blocking","file":"src/webhook.ts","line":3,"message":"Reject timestamps older than 5 minutes to prevent replay attacks.","fix":"Validate Math.abs(Date.now()/1000 - timestamp) <= 300 before HMAC check."}]}
JSON
EOF
chmod +x "$MOCK_REQ_CHANGES"

# Config with 3 connected agents (builder=claude, reviewer=codex)
REV_CFG="${REV_TMP}/.linear-worker.json"
cat > "$REV_CFG" <<'JSON'
{
  "workspaceSlug": "acme",
  "defaultBaseBranch": "main",
  "team": {"id": "33333333-3333-3333-3333-333333333333", "key": "ENG", "name": "Engineering"},
  "project": null,
  "states": {},
  "agents": {
    "connected": ["claude", "codex", "antigravity"],
    "builder": "claude",
    "reviewer": "codex"
  },
  "review": {
    "enabled": true,
    "agent": "codex",
    "model": "gpt-5.4",
    "autoFix": true,
    "maxRounds": 2,
    "postToGithub": true,
    "postToLinear": true
  }
}
JSON

# 6a. Dry-run resolves configured reviewer & generates prompt without invoking AI or posting
: > "$GH_LOG"
rev_dry="$(GH_LOG_FILE="$GH_LOG" LINEAR_WORKER_GH_CMD="$MOCK_GH" LINEAR_CONFIG_FILE="$REV_CFG" \
  LINEAR_ENV_FILE="$ENV_TEST_FILE" MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" \
  "$REVIEW_SH" "#87" --issue ENG-42 --dry-run)"
assert_contains "$rev_dry" "Reviewer:     codex (model: gpt-5.4)" "review.sh --dry-run resolves configured reviewer and model"
assert_contains "$rev_dry" "Validate HMAC-SHA256 header" "review.sh --dry-run embeds Linear issue description"
assert_contains "$rev_dry" "verifySignature" "review.sh --dry-run embeds PR diff"
if grep -q "pr review" "$GH_LOG"; then
  fail "review.sh --dry-run must not call gh pr review"
else
  pass "review.sh --dry-run does not post to GitHub"
fi

# 6b. Distinct reviewer auto-selection when --builder equals configured reviewer (codex -> claude)
rev_switch_json="$(GH_LOG_FILE="$GH_LOG" LINEAR_WORKER_GH_CMD="$MOCK_GH" LINEAR_CONFIG_FILE="$REV_CFG" \
  "$REVIEW_SH" 87 --builder codex --dry-run --format json 2>"${REV_TMP}/switch.stderr")"
assert_eq "claude" "$(printf '%s' "$rev_switch_json" | jq -r '.reviewer.agent')" "review.sh auto-selects distinct agent when --builder matches configured reviewer"
assert_eq "" "$(printf '%s' "$rev_switch_json" | jq -r '.reviewer.model')" "review.sh clears mismatched configured model when auto-switching agent"

# 6c. Warning when only 1 agent is configured and --builder matches reviewer
REV_SINGLE_CFG="${REV_TMP}/single.json"
cat > "$REV_SINGLE_CFG" <<'JSON'
{
  "agents": {"connected": ["codex"], "builder": "codex", "reviewer": "codex"},
  "review": {"enabled": true, "agent": "codex", "model": ""}
}
JSON
GH_LOG_FILE="$GH_LOG" LINEAR_WORKER_GH_CMD="$MOCK_GH" LINEAR_CONFIG_FILE="$REV_SINGLE_CFG" \
  "$REVIEW_SH" 87 --builder codex --dry-run >/dev/null 2>"${REV_TMP}/single_warn.stderr"
assert_contains "$(cat "${REV_TMP}/single_warn.stderr")" "warning:" "review.sh warns when only one agent is configured and matches builder"

# 6d. Diff truncation when diff exceeds LINEAR_WORKER_MAX_DIFF_BYTES
rev_trunc="$(MOCK_LARGE_DIFF=1 LINEAR_WORKER_MAX_DIFF_BYTES=120 GH_LOG_FILE="$GH_LOG" LINEAR_WORKER_GH_CMD="$MOCK_GH" \
  LINEAR_CONFIG_FILE="$REV_CFG" "$REVIEW_SH" 87 --dry-run)"
assert_contains "$rev_trunc" "PR diff truncated at 120 bytes" "review.sh truncates oversized PR diffs cleanly"

# 6e. APPROVE verdict (exit 0) + GitHub --approve + Linear comment posting
: > "$GH_LOG"
: > "$MOCK_LOG"
rev_approve_md="$(GH_LOG_FILE="$GH_LOG" LINEAR_WORKER_GH_CMD="$MOCK_GH" LINEAR_WORKER_REVIEW_CMD="$MOCK_APPROVE" \
  LINEAR_CONFIG_FILE="$REV_CFG" LINEAR_ENV_FILE="$ENV_TEST_FILE" MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" \
  "$REVIEW_SH" 87 --issue ENG-42 --post-github --post-linear)"
assert_contains "$rev_approve_md" "**Verdict:** \`APPROVE\`" "review.sh markdown output includes APPROVE verdict"
assert_contains "$rev_approve_md" "Codex (\`codex\`)" "review.sh markdown output attributes Codex reviewer"
assert_contains "$(cat "$GH_LOG")" "pr review 87 --approve" "review.sh posts GitHub approval via gh pr review --approve"
last_linear_req="$(tail -n 1 "$MOCK_LOG")"
assert_contains "$(printf '%s' "$last_linear_req" | jq -r '.variables.body')" "Second-Model PR Review (Codex)" "review.sh posts concise review summary to Linear"

# 6f. Fenced JSON parsing + --format json output
rev_fenced_json="$(GH_LOG_FILE="$GH_LOG" LINEAR_WORKER_GH_CMD="$MOCK_GH" LINEAR_WORKER_REVIEW_CMD="$MOCK_FENCED_APPROVE" \
  LINEAR_CONFIG_FILE="$REV_CFG" "$REVIEW_SH" 87 --format json)"
assert_eq "APPROVE" "$(printf '%s' "$rev_fenced_json" | jq -r '.verdict')" "review.sh extracts JSON wrapped in markdown fences"
assert_eq "1" "$(printf '%s' "$rev_fenced_json" | jq -r '.nitCount')" "review.sh counts nit findings accurately in JSON output"

# 6g. REQUEST_CHANGES verdict (exit 2) + GitHub --request-changes
: > "$GH_LOG"
set +e
rev_rc_out="$(GH_LOG_FILE="$GH_LOG" LINEAR_WORKER_GH_CMD="$MOCK_GH" LINEAR_WORKER_REVIEW_CMD="$MOCK_REQ_CHANGES" \
  LINEAR_CONFIG_FILE="$REV_CFG" "$REVIEW_SH" 87 --post-github)"
rev_rc_code=$?
set -e
assert_eq "2" "$rev_rc_code" "review.sh exits with code 2 on REQUEST_CHANGES"
assert_contains "$rev_rc_out" "**[BLOCKING]** \`src/webhook.ts:3\`" "review.sh formats blocking finding with file and line"
assert_contains "$(cat "$GH_LOG")" "pr review 87 --request-changes" "review.sh posts --request-changes to GitHub"

# 6h. GitHub self-review fallback (--approve fails -> retries with --comment and exits 0)
: > "$GH_LOG"
GH_LOG_FILE="$GH_LOG" MOCK_SELF_REVIEW_ERROR=1 LINEAR_WORKER_GH_CMD="$MOCK_GH" LINEAR_WORKER_REVIEW_CMD="$MOCK_APPROVE" \
  LINEAR_CONFIG_FILE="$REV_CFG" "$REVIEW_SH" 87 --post-github >/dev/null 2>"${REV_TMP}/fallback.stderr"
assert_contains "$(cat "$GH_LOG")" "pr review 87 --approve" "self-review fallback first attempts --approve"
assert_contains "$(cat "$GH_LOG")" "pr review 87 --comment" "self-review fallback retries with --comment"
assert_contains "$(cat "${REV_TMP}/fallback.stderr")" "falling back to gh pr review --comment" "self-review fallback logs clear warning"

# 6i. Verified real CLI flag dispatch for all 5 agents (claude, codex, agy, opencode, pi)
CLI_LOG="${REV_TMP}/cli_dispatch.log"
: > "$CLI_LOG"

cat > "${REV_BIN}/claude" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
printf 'claude:%s\n' "$*" >> "$CLI_LOG_FILE"
printf '{"verdict":"APPROVE","summary":"Claude review ok","findings":[]}\n'
EOF

cat > "${REV_BIN}/codex" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
printf 'codex:%s\n' "$*" >> "$CLI_LOG_FILE"
out_file=""
while [ $# -gt 0 ]; do
  if [ "$1" = "-o" ]; then shift; out_file="$1"; fi
  shift || true
done
printf '{"verdict":"APPROVE","summary":"Codex review ok","findings":[]}\n' > "$out_file"
EOF

cat > "${REV_BIN}/agy" <<'EOF'
#!/usr/bin/env bash
printf 'agy:%s %s %s %s %s %s %s\n' "$1" "$2" "$3" "$4" "$5" "$6" "$7" >> "$CLI_LOG_FILE"
printf '{"verdict":"APPROVE","summary":"Antigravity review ok","findings":[]}\n'
EOF

cat > "${REV_BIN}/opencode" <<'EOF'
#!/usr/bin/env bash
printf 'opencode:%s %s %s\n' "$1" "$2" "$3" >> "$CLI_LOG_FILE"
printf '{"verdict":"APPROVE","summary":"OpenCode review ok","findings":[]}\n'
EOF

cat > "${REV_BIN}/pi" <<'EOF'
#!/usr/bin/env bash
printf 'pi:%s %s %s %s %s\n' "$1" "$2" "$3" "$4" "$5" >> "$CLI_LOG_FILE"
printf '{"verdict":"APPROVE","summary":"Pi review ok","findings":[]}\n'
EOF

chmod +x "${REV_BIN}/claude" "${REV_BIN}/codex" "${REV_BIN}/agy" "${REV_BIN}/opencode" "${REV_BIN}/pi"

for pair in \
  "claude:claude-sonnet-4-6" \
  "codex:o3" \
  "antigravity:gemini-2.5-pro" \
  "opencode:anthropic/claude-sonnet-4-6" \
  "pi:sonnet"; do
  ag="${pair%%:*}"
  mdl="${pair#*:}"
  bld="claude"
  [ "$ag" = "claude" ] && bld="codex"
  PATH="${REV_BIN}:${PATH}" CLI_LOG_FILE="$CLI_LOG" GH_LOG_FILE="$GH_LOG" LINEAR_WORKER_GH_CMD="$MOCK_GH" \
    LINEAR_CONFIG_FILE="$REV_CFG" "$REVIEW_SH" 87 --builder "$bld" --reviewer "$ag" --model "$mdl" >/dev/null
done

cli_log_text="$(cat "$CLI_LOG")"
assert_contains "$cli_log_text" "claude:-p --permission-mode plan --model claude-sonnet-4-6" "review.sh dispatches verified Claude Code flags"
assert_contains "$cli_log_text" "codex:exec -s read-only -m o3 -o " "review.sh dispatches verified Codex CLI flags"
assert_contains "$cli_log_text" "agy:-p --mode plan --model gemini-2.5-pro --output-format text" "review.sh dispatches verified Antigravity CLI flags"
assert_contains "$cli_log_text" "opencode:run -m anthropic/claude-sonnet-4-6" "review.sh dispatches verified OpenCode CLI flags"
assert_contains "$cli_log_text" "pi:-p --no-session --no-tools --model sonnet" "review.sh dispatches verified Pi CLI flags"

# ===========================================================================
# 7. Website, Documentation Hub & GitHub Pages Workflow
# ===========================================================================
printf '\n7. Website, documentation hub, and GitHub Pages workflow\n'

SITE_DIR="${REPO_ROOT}/site"
PAGES_YML="${REPO_ROOT}/.github/workflows/pages.yml"
DOCS_HTML="${SITE_DIR}/docs.html"
DOCS_CSS="${SITE_DIR}/docs.css"
INDEX_HTML="${SITE_DIR}/index.html"

assert_file "$DOCS_HTML" "site/docs.html exists"
assert_file "$DOCS_CSS" "site/docs.css exists"
assert_file "$PAGES_YML" ".github/workflows/pages.yml exists"

assert_file_contains "$DOCS_HTML" 'href="styles.css"' "docs.html links shared styles.css"
assert_file_contains "$DOCS_HTML" 'href="docs.css"' "docs.html links docs.css"
assert_file_contains "$DOCS_HTML" 'src="app.js"' "docs.html loads shared app.js"
assert_file_contains "$DOCS_HTML" 'href="favicon.svg"' "docs.html links favicon.svg"
assert_file_contains "$DOCS_HTML" 'href="index.html"' "docs.html links back to index.html"
assert_file_contains "$DOCS_HTML" 'data-theme-toggle' "docs.html includes shared theme toggle"
assert_file_contains "$DOCS_HTML" 'id="docs-search"' "docs.html includes client-side sidebar search filter"

for section_id in overview installation onboarding cross-model-review workflows cli-reference agents configuration troubleshooting; do
  assert_file_contains "$DOCS_HTML" "id=\"${section_id}\"" "docs.html contains section #${section_id}"
done

# Verify every internal #anchor href in docs.html resolves to an id in docs.html
docs_missing_anchors=""
while IFS= read -r anchor; do
  [ -n "$anchor" ] || continue
  if ! grep -qF "id=\"${anchor}\"" "$DOCS_HTML"; then
    docs_missing_anchors="${docs_missing_anchors} #${anchor}"
  fi
done < <(grep -Eo 'href="#[-a-zA-Z0-9_]+"' "$DOCS_HTML" | sed 's/href="#//; s/"$//' | sort -u)

if [ -z "$docs_missing_anchors" ]; then
  pass "all internal #anchor links in site/docs.html resolve cleanly"
else
  fail "broken internal anchor(s) in site/docs.html:${docs_missing_anchors}"
fi

# Verify GitHub Pages workflow configuration
assert_file_contains "$PAGES_YML" "workflow_dispatch" "pages.yml supports manual workflow_dispatch"
assert_file_contains "$PAGES_YML" "pages: write" "pages.yml grants pages: write permission"
assert_file_contains "$PAGES_YML" "id-token: write" "pages.yml grants id-token: write permission"
assert_file_contains "$PAGES_YML" "demo/linear-worker-demo.mp4" "pages.yml bundles demo MP4 into _site/media/"
assert_file_contains "$PAGES_YML" "demo/linear-worker-demo.gif" "pages.yml bundles demo GIF into _site/media/"
assert_file_contains "$PAGES_YML" "demo/poster.png" "pages.yml bundles poster.png into _site/media/"
assert_file_contains "$PAGES_YML" "_site/.nojekyll" "pages.yml ensures _site/.nojekyll exists"
assert_file_contains "$PAGES_YML" "actions/upload-pages-artifact@v3" "pages.yml uses actions/upload-pages-artifact@v3"
assert_file_contains "$PAGES_YML" "actions/deploy-pages@v4" "pages.yml uses actions/deploy-pages@v4"

# Verify README links to GitHub Pages website & docs
assert_file_contains "${REPO_ROOT}/README.md" "https://doronaviguy.github.io/claude-symphony-skill/" "README.md links to live GitHub Pages website"
assert_file_contains "${REPO_ROOT}/README.md" "https://doronaviguy.github.io/claude-symphony-skill/docs.html" "README.md links to live documentation hub"

# Landing page & shared site assets (checked when present / post-merge)
if [ -f "$INDEX_HTML" ]; then
  assert_file "${SITE_DIR}/styles.css" "site/styles.css exists"
  assert_file "${SITE_DIR}/app.js" "site/app.js exists"
  assert_file "${SITE_DIR}/favicon.svg" "site/favicon.svg exists"

  assert_file_contains "$INDEX_HTML" 'href="styles.css"' "index.html links styles.css"
  assert_file_contains "$INDEX_HTML" 'src="app.js"' "index.html loads app.js"
  assert_file_contains "$INDEX_HTML" 'docs.html' "index.html links to docs.html"
  assert_file_contains "$INDEX_HTML" 'media/linear-worker-demo.mp4' "index.html references media/linear-worker-demo.mp4"
  assert_file_contains "$INDEX_HTML" 'media/poster.png' "index.html references media/poster.png"

  # Verify relative asset references across both HTML files resolve on disk
  rel_missing=""
  for html_file in "$INDEX_HTML" "$DOCS_HTML"; do
    while IFS= read -r ref; do
      [ -n "$ref" ] || continue
      ref_path="${ref%%#*}"
      ref_path="${ref_path%%\?*}"
      [ -n "$ref_path" ] || continue
      case "$ref_path" in
        http://*|https://*|mailto:*|tel:*|javascript:*|data:*|media/*) continue ;;
      esac
      if [ ! -f "${SITE_DIR}/${ref_path}" ]; then
        rel_missing="${rel_missing} $(basename "$html_file")->${ref_path}"
      fi
    done < <(grep -Eo '(href|src)="[^"]+"' "$html_file" | sed 's/^[a-z]*="//; s/"$//' | sort -u)
  done

  if [ -z "$rel_missing" ]; then
    pass "all relative links in site/index.html and site/docs.html resolve cleanly"
  else
    fail "broken relative link(s) in site/:${rel_missing}"
  fi

  # Verify cross-page docs.html#<anchor> links from index.html resolve in docs.html
  cross_missing=""
  while IFS= read -r anchor; do
    [ -n "$anchor" ] || continue
    if ! grep -qF "id=\"${anchor}\"" "$DOCS_HTML"; then
      cross_missing="${cross_missing} docs.html#${anchor}"
    fi
  done < <(grep -Eo 'href="docs\.html#[-a-zA-Z0-9_]+"' "$INDEX_HTML" | sed 's/href="docs\.html#//; s/"$//' | sort -u)

  if [ -z "$cross_missing" ]; then
    pass "all docs.html#anchor links in site/index.html resolve in site/docs.html"
  else
    fail "broken cross-page anchor(s) from index.html:${cross_missing}"
  fi
fi

# Hygiene scan across all existing site/ files and pages.yml (zero leaked secrets/UUIDs)
site_scan_files=("$PAGES_YML")
for f in "${SITE_DIR}"/*.html "${SITE_DIR}"/*.css "${SITE_DIR}"/*.js "${SITE_DIR}"/*.svg; do
  [ -f "$f" ] && site_scan_files+=("$f")
done

if grep -En '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}' "${site_scan_files[@]}" >/dev/null 2>&1; then
  fail "found hardcoded UUID in site/ or pages.yml"
else
  pass "zero hardcoded UUIDs in site/ and .github/workflows/pages.yml"
fi

if grep -En 'lin_api_[A-Za-z0-9]{16,}|a74f83e9f4e4|CLA-5|CLA-XX|claude-symphony/issue' "${site_scan_files[@]}" >/dev/null 2>&1; then
  fail "found leaked secret or legacy slug in site/ or pages.yml"
else
  pass "zero leaked secrets or legacy slugs in site/ and .github/workflows/pages.yml"
fi

# ===========================================================================
# 8. Plugin Manifests, Marketplaces & Indexing Metadata
# ===========================================================================
printf '\n8. Plugin manifests, marketplaces, and indexing metadata\n'

AGY_PLUGIN_JSON="${REPO_ROOT}/plugin.json"
CLAUDE_PLUGIN_JSON="${REPO_ROOT}/.claude-plugin/plugin.json"
CLAUDE_MP_JSON="${REPO_ROOT}/.claude-plugin/marketplace.json"
CODEX_PLUGIN_JSON="${REPO_ROOT}/.codex-plugin/plugin.json"
CODEX_MP_JSON="${REPO_ROOT}/.agents/plugins/marketplace.json"
PLUGIN_LOGO="${REPO_ROOT}/assets/logo.svg"

assert_file "$AGY_PLUGIN_JSON" "Antigravity plugin.json exists"
assert_file "$CLAUDE_PLUGIN_JSON" "Claude Code .claude-plugin/plugin.json exists"
assert_file "$CLAUDE_MP_JSON" "Claude Code .claude-plugin/marketplace.json exists"
assert_file "$CODEX_PLUGIN_JSON" "Codex .codex-plugin/plugin.json exists"
assert_file "$CODEX_MP_JSON" "Codex .agents/plugins/marketplace.json exists"
assert_file "$PLUGIN_LOGO" "Plugin logo assets/logo.svg exists"

for jf in "$AGY_PLUGIN_JSON" "$CLAUDE_PLUGIN_JSON" "$CLAUDE_MP_JSON" "$CODEX_PLUGIN_JSON" "$CODEX_MP_JSON"; do
  if jq -e . "$jf" >/dev/null 2>&1; then
    pass "valid JSON: ${jf#${REPO_ROOT}/}"
  else
    fail "invalid JSON: ${jf#${REPO_ROOT}/}"
  fi
done

assert_eq "linear-worker" "$(jq -r '.name' "$AGY_PLUGIN_JSON")" "Antigravity plugin.json name is linear-worker"
assert_eq "3" "$(jq -r '.suggestedPrompts | length' "$AGY_PLUGIN_JSON")" "Antigravity plugin.json includes 3 suggestedPrompts"
assert_eq "linear-worker" "$(jq -r '.name' "$CLAUDE_PLUGIN_JSON")" "Claude plugin.json name is linear-worker"
assert_eq "linear-worker" "$(jq -r '.plugins[0].name' "$CLAUDE_MP_JSON")" "Claude marketplace.json registers linear-worker"
assert_eq "linear-worker" "$(jq -r '.name' "$CODEX_PLUGIN_JSON")" "Codex plugin.json name is linear-worker"
assert_eq "linear-worker" "$(jq -r '.plugins[0].name' "$CODEX_MP_JSON")" "Codex marketplace.json registers linear-worker"

# Verify indexing keywords for project, workflow, and agents across manifests & SKILL.md
for kw in "project" "workflow" "agents"; do
  assert_contains "$(cat "$AGY_PLUGIN_JSON")" "$kw" "Antigravity plugin.json indexed for keyword: ${kw}"
  assert_contains "$(cat "$CLAUDE_PLUGIN_JSON")" "$kw" "Claude plugin.json indexed for keyword: ${kw}"
  assert_contains "$(cat "$CODEX_PLUGIN_JSON")" "$kw" "Codex plugin.json indexed for keyword: ${kw}"
  assert_contains "$fm_desc" "$kw" "SKILL.md frontmatter indexed for keyword: ${kw}"
done

# Verify README includes one-step Claude, Codex, Antigravity, and skills.sh install commands
readme_now="$(cat "${REPO_ROOT}/README.md")"
assert_contains "$readme_now" "/plugin install linear-worker --marketplace doronaviguy/claude-symphony-skill" "README.md includes one-step Claude Code plugin install"
assert_contains "$readme_now" "codex plugin marketplace add doronaviguy/claude-symphony-skill" "README.md includes Codex plugin marketplace install"
assert_contains "$readme_now" "agy plugin install https://github.com/doronaviguy/claude-symphony-skill" "README.md includes Antigravity plugin install"
assert_contains "$readme_now" "npx skills add doronaviguy/claude-symphony-skill --skill linear-worker" "README.md includes Vercel skills.sh install"

if grep -En '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}|lin_api_[A-Za-z0-9]{16,}|a74f83e9f4e4' "$AGY_PLUGIN_JSON" "$CLAUDE_PLUGIN_JSON" "$CLAUDE_MP_JSON" "$CODEX_PLUGIN_JSON" "$CODEX_MP_JSON" >/dev/null 2>&1; then
  fail "found hardcoded UUID or secret in plugin manifests"
else
  pass "zero hardcoded UUIDs or secrets in plugin manifests"
fi

# ===========================================================================
# Summary
# ===========================================================================
printf '\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n'
printf 'Results: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
printf '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n'

[ "$FAIL_COUNT" -eq 0 ]
