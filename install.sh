#!/usr/bin/env bash
# install.sh — One-command installer for the linear-worker cross-agent skill.
# Supports Claude Code, OpenAI Codex CLI, Google Antigravity, OpenCode, and Pi.
# Compatible with Bash 3.2+ (macOS default) and Linux.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILL_NAME="linear-worker"
SKILL_SOURCE="${SCRIPT_DIR}/skills/${SKILL_NAME}"

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

info() {
  printf '%s\n' "$*"
}

usage() {
  cat <<'EOF'
Usage: install.sh [options]

Install or uninstall the linear-worker skill for one or more coding agents.

Options:
  --agent <name>      Target agent: claude, codex, antigravity, opencode, pi, or all
                      (also accepts comma-separated lists, e.g. claude,codex; default: all)
  --scope <scope>     Install scope: project or global (default: project)
  --target <dir>      Target project directory when --scope project (default: current directory)
  --copy              Copy the skill files (default; self-contained)
  --symlink           Install as a symlink to this repository's skills/linear-worker
  --dry-run           Show planned actions without modifying any files
  --uninstall         Remove installed linear-worker skill for the selected agent(s) and scope
  -h, --help          Show this help message

Verified target paths:
  Agent        Project (--scope project)            Global (--scope global)
  claude       .claude/skills/linear-worker         ~/.claude/skills/linear-worker
  codex        .agents/skills/linear-worker         ~/.agents/skills/linear-worker
  antigravity  .agents/skills/linear-worker         ~/.gemini/config/skills/linear-worker
  opencode     .opencode/skills/linear-worker       ~/.config/opencode/skills/linear-worker
  pi           .pi/skills/linear-worker             ~/.pi/agent/skills/linear-worker

Examples:
  ./install.sh --agent all --scope project --target /path/to/your-repo
  ./install.sh --agent claude --scope global --symlink
  ./install.sh --agent codex,antigravity --scope global
  ./install.sh --agent all --scope project --dry-run
  ./install.sh --agent all --scope global --uninstall
EOF
}

validate_agent() {
  case "$1" in
    claude|codex|antigravity|opencode|pi) return 0 ;;
    *) die "unsupported agent '${1}'. Choose from: claude, codex, antigravity, opencode, pi, all" ;;
  esac
}

dest_for_agent() {
  local agent="$1"
  local scope="$2"
  local target_dir="$3"
  local home_dir="${HOME}"

  if [ "$scope" = "project" ]; then
    case "$agent" in
      claude)      printf '%s/.claude/skills/%s' "$target_dir" "$SKILL_NAME" ;;
      codex)       printf '%s/.agents/skills/%s' "$target_dir" "$SKILL_NAME" ;;
      antigravity) printf '%s/.agents/skills/%s' "$target_dir" "$SKILL_NAME" ;;
      opencode)    printf '%s/.opencode/skills/%s' "$target_dir" "$SKILL_NAME" ;;
      pi)          printf '%s/.pi/skills/%s' "$target_dir" "$SKILL_NAME" ;;
    esac
  else
    case "$agent" in
      claude)      printf '%s/.claude/skills/%s' "$home_dir" "$SKILL_NAME" ;;
      codex)       printf '%s/.agents/skills/%s' "$home_dir" "$SKILL_NAME" ;;
      antigravity) printf '%s/.gemini/config/skills/%s' "$home_dir" "$SKILL_NAME" ;;
      opencode)    printf '%s/.config/opencode/skills/%s' "$home_dir" "$SKILL_NAME" ;;
      pi)          printf '%s/.pi/agent/skills/%s' "$home_dir" "$SKILL_NAME" ;;
    esac
  fi
}

realpath_portable() {
  local p="$1"
  if [ -d "$p" ]; then
    (cd "$p" && pwd -P)
  else
    local dir base
    dir="$(dirname "$p")"
    base="$(basename "$p")"
    if [ -d "$dir" ]; then
      printf '%s/%s' "$(cd "$dir" && pwd -P)" "$base"
    else
      printf '%s' "$p"
    fi
  fi
}

already_seen() {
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

install_one() {
  local dest="$1"
  local mode="$2"
  local dry_run="$3"
  local label="$4"

  local src_real dest_real
  src_real="$(realpath_portable "$SKILL_SOURCE")"
  dest_real="$(realpath_portable "$dest")"

  if [ ! -L "$dest" ] && [ "$src_real" = "$dest_real" ]; then
    info "  [skip] ${label}: destination is the canonical source (${dest})"
    return 0
  fi

  local parent
  parent="$(dirname "$dest")"

  if [ "$dry_run" -eq 1 ]; then
    if [ "$mode" = "symlink" ]; then
      info "  [dry-run] symlink (${label}): ${dest} -> ${SKILL_SOURCE}"
    else
      info "  [dry-run] copy (${label}): ${SKILL_SOURCE} -> ${dest}"
    fi
    return 0
  fi

  mkdir -p "$parent"

  # Remove any previous installation at this exact skill path
  if [ -L "$dest" ] || [ -f "$dest" ]; then
    rm -f "$dest"
  elif [ -d "$dest" ]; then
    rm -rf "$dest"
  fi

  if [ "$mode" = "symlink" ]; then
    ln -s "$SKILL_SOURCE" "$dest"
    info "  [linked] ${label}: ${dest} -> ${SKILL_SOURCE}"
  else
    cp -R "$SKILL_SOURCE" "$dest"
    chmod +x "${dest}/scripts/"*.sh 2>/dev/null || true
    info "  [copied] ${label}: ${dest}"
  fi
}

uninstall_one() {
  local dest="$1"
  local dry_run="$2"
  local label="$3"

  local src_real dest_real
  src_real="$(realpath_portable "$SKILL_SOURCE")"
  dest_real="$(realpath_portable "$dest")"

  if [ ! -L "$dest" ] && [ "$src_real" = "$dest_real" ]; then
    info "  [skip] ${label}: refusing to delete canonical source (${dest})"
    return 0
  fi

  if [ ! -e "$dest" ] && [ ! -L "$dest" ]; then
    info "  [absent] ${label}: ${dest}"
    return 0
  fi

  if [ "$dry_run" -eq 1 ]; then
    info "  [dry-run] remove (${label}): ${dest}"
    return 0
  fi

  if [ -L "$dest" ] || [ -f "$dest" ]; then
    rm -f "$dest"
  else
    rm -rf "$dest"
  fi
  info "  [removed] ${label}: ${dest}"
}

main() {
  local agent_arg="all"
  local scope="project"
  local target_dir="."
  local mode="copy"
  local dry_run=0
  local uninstall=0

  while [ $# -gt 0 ]; do
    case "$1" in
      --agent)
        shift
        [ $# -gt 0 ] || die "--agent requires a value"
        agent_arg="$1"
        ;;
      --scope)
        shift
        [ $# -gt 0 ] || die "--scope requires a value (project or global)"
        scope="$1"
        ;;
      --target)
        shift
        [ $# -gt 0 ] || die "--target requires a directory path"
        target_dir="$1"
        ;;
      --symlink) mode="symlink" ;;
      --copy) mode="copy" ;;
      --dry-run) dry_run=1 ;;
      --uninstall) uninstall=1 ;;
      -h|--help) usage; exit 0 ;;
      *) die "unknown option: $1 (run ./install.sh --help)" ;;
    esac
    shift
  done

  case "$scope" in
    project|global) ;;
    *) die "invalid --scope '${scope}'. Expected 'project' or 'global'." ;;
  esac

  if [ "$uninstall" -eq 0 ] && [ ! -f "${SKILL_SOURCE}/SKILL.md" ]; then
    die "canonical skill not found at ${SKILL_SOURCE}/SKILL.md"
  fi

  if [ "$scope" = "project" ]; then
    if [ ! -d "$target_dir" ]; then
      if [ "$dry_run" -eq 1 ]; then
        target_dir="${target_dir%/}"
      else
        die "target directory does not exist: ${target_dir}"
      fi
    else
      target_dir="$(cd "$target_dir" && pwd)"
    fi
  fi

  # Expand agent list
  local agents=()
  if [ "$agent_arg" = "all" ]; then
    agents=(claude codex antigravity opencode pi)
  else
    local old_ifs="$IFS"
    IFS=','
    local part
    for part in $agent_arg; do
      part="$(printf '%s' "$part" | tr '[:upper:]' '[:lower:]' | tr -d ' ')"
      if [ "$part" = "all" ]; then
        agents=(claude codex antigravity opencode pi)
        break
      fi
      validate_agent "$part"
      agents+=("$part")
    done
    IFS="$old_ifs"
  fi

  [ "${#agents[@]}" -gt 0 ] || die "no agents selected"

  if [ "$uninstall" -eq 1 ]; then
    info "Uninstalling ${SKILL_NAME} (scope: ${scope})..."
  else
    info "Installing ${SKILL_NAME} (scope: ${scope}, mode: ${mode})..."
  fi

  # Deduplicate target paths (e.g. codex and antigravity share .agents/skills/linear-worker in project scope)
  local seen_paths=()
  local agent dest label
  for agent in "${agents[@]}"; do
    dest="$(dest_for_agent "$agent" "$scope" "$target_dir")"
    if [ "${#seen_paths[@]}" -gt 0 ] && already_seen "$dest" "${seen_paths[@]}"; then
      info "  [shared] ${agent}: shares ${dest}"
      continue
    fi
    seen_paths+=("$dest")
    label="$agent"

    if [ "$uninstall" -eq 1 ]; then
      uninstall_one "$dest" "$dry_run" "$label"
    else
      install_one "$dest" "$mode" "$dry_run" "$label"
    fi
  done

  if [ "$uninstall" -eq 0 ] && [ "$dry_run" -eq 0 ]; then
    info ""
    info "Done! Next step: configure Linear and connect your builder + reviewer AIs:"
    info "  ${seen_paths[0]}/scripts/setup.sh"
  fi
}

main "$@"
