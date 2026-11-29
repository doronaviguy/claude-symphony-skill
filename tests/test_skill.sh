#!/usr/bin/env bash
# tests/test_skill.sh — Automated verification suite for linear-worker.
# Compatible with Bash 3.2+ (macOS default) and Linux.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SKILL_DIR="${REPO_ROOT}/skills/linear-worker"
LINEAR_SH="${SKILL_DIR}/scripts/linear.sh"
SETUP_SH="${SKILL_DIR}/scripts/setup.sh"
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
assert_file "${SKILL_DIR}/references/agents.md" "references/agents.md exists"
assert_file "${INSTALL_SH}" "install.sh exists"
assert_file "${REPO_ROOT}/LICENSE" "LICENSE exists"
assert_file "${REPO_ROOT}/.env.example" ".env.example exists"
assert_file "${REPO_ROOT}/AGENTS.md" "AGENTS.md exists"
assert_file "${REPO_ROOT}/CLAUDE.md" "CLAUDE.md exists"

if [ -x "$LINEAR_SH" ] && [ -x "$SETUP_SH" ] && [ -x "$INSTALL_SH" ]; then
  pass "helper and installer scripts are executable"
else
  fail "one or more scripts are not executable"
fi

for script in "$LINEAR_SH" "$SETUP_SH" "$INSTALL_SH" "${REPO_ROOT}/tests/test_skill.sh"; do
  if bash -n "$script"; then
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
for keyword in "Interactive pick" "Auto-pick" "Specific ticket" "Parallel batch" "Bugfix / hotfix" "PR review follow-up" "Plan-only / dry-run" "Filtered queue"; do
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

# ===========================================================================
# 4. setup.sh Dry-Run, Validation & Config Generation
# ===========================================================================
printf '\n4. setup.sh validation, dry-run, and config generation\n'

SETUP_TMP="${TMP_ROOT}/setup_test"
mkdir -p "$SETUP_TMP"

setup_help="$("$SETUP_SH" --help)"
assert_contains "$setup_help" "--dry-run" "setup.sh --help documents --dry-run"

# Non-interactive without API key must fail cleanly
if LINEAR_API_KEY="" "$SETUP_SH" --non-interactive --env-file "${SETUP_TMP}/missing.env" --config "${SETUP_TMP}/cfg.json" >/dev/null 2>&1; then
  fail "setup.sh should fail in --non-interactive mode when LINEAR_API_KEY is missing"
else
  pass "setup.sh fails cleanly without LINEAR_API_KEY in --non-interactive mode"
fi

# Dry-run validates & prints config without writing files
dry_out="$(MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" "$SETUP_SH" \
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
assert_not_exists "${SETUP_TMP}/.linear-worker.json" "setup.sh --dry-run does not create .linear-worker.json"
assert_not_exists "${SETUP_TMP}/.env" "setup.sh --dry-run does not create .env"

# Real run preserves existing .env entries and writes valid .linear-worker.json
printf 'OTHER_VAR=keep_me\n' > "${SETUP_TMP}/.env"
MOCK_LOG_FILE="$MOCK_LOG" LINEAR_CURL_CMD="$MOCK_CURL" "$SETUP_SH" \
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
env_after="$(cat "${SETUP_TMP}/.env")"
assert_contains "$env_after" "OTHER_VAR=keep_me" "setup.sh preserves existing .env variables"
assert_contains "$env_after" "LINEAR_API_KEY=lin_api_mock_key_12345" "setup.sh saves LINEAR_API_KEY to .env"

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
  if [ -x "${PROJ_TMP}/${rel}/scripts/linear.sh" ] && [ -x "${PROJ_TMP}/${rel}/scripts/setup.sh" ]; then
    pass "project copy preserves executable scripts: ${rel}"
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
# Summary
# ===========================================================================
printf '\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n'
printf 'Results: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
printf '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n'

[ "$FAIL_COUNT" -eq 0 ]
