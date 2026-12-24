#!/bin/sh
# Programmatic per-turn receipt tracker for repo and workspace hooks.
# Records ground-truth facts from SessionStart and tool hooks into a local
# state folder (never committed): coding-standard injection, tools/MCPs
# called, maps read, skills read, checks run, and (in workspace mode) repos
# touched during the current turn.
#
# Usage:
#   sh .agents/kit/turn-state.sh [--workspace <root>] session-start <injected|off> [repo|workspace]
#   sh .agents/kit/turn-state.sh [--workspace <root>] tool [agent]     (hook JSON on stdin)
#   sh .agents/kit/turn-state.sh [--workspace <root>] reset
#   sh .agents/kit/turn-state.sh [--workspace <root>] summary
#   sh .agents/kit/turn-state.sh [--workspace <root>] has-activity
#
# POSIX sh only (macOS, Linux, Git Bash). Never fails or blocks an agent.
WS_ROOT=""
if [ "${1:-}" = "--workspace" ]; then
  WS_ROOT="${2:-}"
  shift 2
fi

if [ -n "$WS_ROOT" ]; then
  STATE_DIR="$WS_ROOT/.agent-workspace/turn-state"
  MODE="workspace"
else
  GIT_DIR=$(git rev-parse --git-dir 2>/dev/null) || exit 0
  REPO_ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || exit 0
  STATE_DIR="$GIT_DIR/agent-kit/turn-state"
  MODE="repo"
fi

ensure_dir() {
  mkdir -p "$STATE_DIR" 2>/dev/null || exit 0
}

reset_turn() {
  ensure_dir
  : > "$STATE_DIR/tools" 2>/dev/null || true
  : > "$STATE_DIR/maps" 2>/dev/null || true
  : > "$STATE_DIR/skills" 2>/dev/null || true
  : > "$STATE_DIR/repos" 2>/dev/null || true
  : > "$STATE_DIR/checks" 2>/dev/null || true
}

add_unique() {  # add_unique <file> <value>
  [ -n "${2:-}" ] || return 0
  [ -f "$1" ] && grep -Fxq -- "$2" "$1" 2>/dev/null && return 0
  printf '%s\n' "$2" >> "$1" 2>/dev/null || true
}

real_path() {  # real_path <path>: symlinks, mounts and C:/ forms resolved in the folders that exist
  case "$1" in /*|[A-Za-z]:/*) ;; *) printf '%s' "$1"; return ;; esac
  existing=$1
  missing=""
  while [ -n "$existing" ] && [ ! -d "$existing" ]; do
    missing="/${existing##*/}$missing"
    case "$existing" in */*) existing=${existing%/*} ;; *) existing="" ;; esac
  done
  [ -n "$existing" ] || { printf '%s' "$1"; return; }
  physical=$(cd "$existing" 2>/dev/null && pwd -P) || physical=$existing
  printf '%s%s' "${physical%/}" "$missing"
}

extract_json_field() {  # extract_json_field <key> (reads stdin; handles escaped quotes)
  awk -v k="$1" '
    {
      gsub(/\r/, "")
      pat = "\"" k "\"[[:space:]]*:[[:space:]]*\"((\\\\.|[^\"\\\\])*)\""
      if (match($0, pat)) {
        s = substr($0, RSTART, RLENGTH)
        sub("^\"[^\"]*\"[[:space:]]*:[[:space:]]*\"", "", s)
        sub("\"$", "", s)
        gsub(/\\"/, "\"", s)
        gsub(/\\\\/, "\\", s)
        print s
        exit
      }
    }
  '
}

record_tool() {
  ensure_dir
  payload=$(cat)
  [ -n "$payload" ] || return 0

  tool=$(printf '%s' "$payload" | extract_json_field "tool_name")
  [ -n "$tool" ] || tool=$(printf '%s' "$payload" | extract_json_field "toolName")
  [ -n "$tool" ] || tool=$(printf '%s' "$payload" | extract_json_field "name")

  if [ "$tool" = "call_mcp_tool" ]; then
    srv=$(printf '%s' "$payload" | extract_json_field "ServerName")
    tname=$(printf '%s' "$payload" | extract_json_field "ToolName")
    [ -n "$srv" ] && [ -n "$tname" ] && tool="mcp:$srv/$tname"
  fi
  [ -n "$tool" ] && printf '%s\n' "$tool" >> "$STATE_DIR/tools" 2>/dev/null || true

  # Unescape JSON quotes before extracting path/command tokens. A payload with
  # a Windows drive path ("C:\\repo\\AGENTS.md") gets forward slashes.
  clean_payload=$(printf '%s' "$payload" | sed -e 's/\\"/"/g' -e '/[A-Za-z]:\\\\/s/\\\\/\//g')
  paths=$(printf '%s' "$clean_payload" | awk '
    {
      gsub(/\r/, "")
      line = $0
      while (match(line, /[^"'\''[:space:],;{}()\[\]]*(AGENTS(\.agentk)?\.md|WORKSPACE\.agentk\.md|SKILL\.md|\/[^"'\''[:space:],;{}()\[\]]+)/)) {
        s = substr(line, RSTART, RLENGTH)
        print s
        line = substr(line, RSTART + RLENGTH)
      }
    }
  ')

  ws_norm=""
  repo_norm=""
  if [ "$MODE" = "workspace" ] && [ -n "$WS_ROOT" ]; then
    ws_norm=$(real_path "$WS_ROOT")
  elif [ -n "${REPO_ROOT:-}" ]; then
    repo_norm=$(real_path "$REPO_ROOT")
  fi

  printf '%s\n' "$paths" | while IFS= read -r p; do
    [ -n "$p" ] || continue
    p_norm=$(real_path "$p")
    case "$p_norm" in
      *WORKSPACE.agentk.md)
        add_unique "$STATE_DIR/maps" "WORKSPACE.agentk.md"
        ;;
      *AGENTS.agentk.md|*AGENTS.md)
        if [ "$MODE" = "workspace" ] && [ -n "$ws_norm" ]; then
          case "$p_norm" in
            "$ws_norm/"*) rel=${p_norm#"$ws_norm/"} ;;
            *) rel=$(printf '%s' "$p_norm" | sed 's|.*/\([^/]*/AGENTS\(\.agentk\)\{0,1\}\.md\)$|\1|') ;;
          esac
        elif [ -n "$repo_norm" ]; then
          case "$p_norm" in
            "$repo_norm/"*) rel=${p_norm#"$repo_norm/"} ;;
            /*) rel=$(printf '%s' "$p_norm" | sed 's|.*/||') ;;
            *) rel=$p_norm ;;
          esac
        else
          rel=$(printf '%s' "$p_norm" | sed 's|.*/||')
        fi
        add_unique "$STATE_DIR/maps" "$rel"
        ;;
    esac
    case "$p" in  # as written: a linked skill folder may resolve elsewhere
      */skills/*/SKILL.md|skills/*/SKILL.md)
        sk=$(printf '%s' "$p" | sed 's|.*skills/\([^/]*\)/SKILL\.md$|\1|')
        add_unique "$STATE_DIR/skills" "$sk"
        ;;
    esac
    if [ "$MODE" = "workspace" ] && [ -n "$ws_norm" ] && [ -f "$WS_ROOT/.agent-workspace/kit/workspace.sh" ]; then
      (cd "$WS_ROOT" && sh .agent-workspace/kit/workspace.sh repos --paths 2>/dev/null) | while IFS="$(printf '\t')" read -r alias rpath _rest; do
        [ -n "$alias" ] && [ -n "$rpath" ] || continue
        case "$rpath" in
          /*|[A-Za-z]:/*) r_norm=$(real_path "$rpath") ;;
          *) r_norm=$(real_path "$ws_norm/$rpath") ;;
        esac
        case "$p_norm" in
          "$r_norm"|"$r_norm/"*|"./$alias/"*|"$alias/"*) add_unique "$STATE_DIR/repos" "$alias" ;;
        esac
      done
    fi
  done

  # Detect checks/tests/linters ONLY on shell-execution tools against the command string.
  case "$tool" in
    Bash|run_command|execute_command|shell|Shell)
      cmd=$(printf '%s' "$payload" | extract_json_field "CommandLine")
      [ -n "$cmd" ] || cmd=$(printf '%s' "$payload" | extract_json_field "command")
      [ -n "$cmd" ] || cmd=$(printf '%s' "$payload" | extract_json_field "cmd")
      if [ -n "$cmd" ]; then
        case "$cmd" in *check.sh*) add_unique "$STATE_DIR/checks" "check.sh" ;; esac
        case "$cmd" in *tests/run.sh*) add_unique "$STATE_DIR/checks" "tests/run.sh" ;; esac
        case "$cmd" in *pytest*) add_unique "$STATE_DIR/checks" "pytest" ;; esac
        case "$cmd" in *"cargo test"*|*"cargo check"*) add_unique "$STATE_DIR/checks" "cargo" ;; esac
        case "$cmd" in *"go test"*) add_unique "$STATE_DIR/checks" "go-test" ;; esac
        case "$cmd" in *"npm test"*|*"vitest"*|*"jest"*) add_unique "$STATE_DIR/checks" "js-test" ;; esac
        case "$cmd" in *"ruff"*|*"eslint"*|*"tsc "*) add_unique "$STATE_DIR/checks" "lint" ;; esac
      fi
      ;;
  esac
}

join_lines() {  # join_lines <file>
  [ -s "$1" ] || { printf 'none'; return 0; }
  awk 'NR > 1 { printf ", " } { printf "%s", $0 }' "$1"
}

format_tools() {
  [ -s "$STATE_DIR/tools" ] || { printf 'none'; return 0; }
  awk '
    {
      if (!($0 in seen)) { order[++n] = $0; seen[$0] = 1 }
      cnt[$0]++
    }
    END {
      for (i = 1; i <= n; i++) {
        if (i > 1) printf ", "
        printf "%s ×%d", order[i], cnt[order[i]]
      }
    }
  ' "$STATE_DIR/tools"
}

print_summary() {
  std="unknown"
  [ -f "$STATE_DIR/standard" ] && std=$(tr -d '\r\n' < "$STATE_DIR/standard" 2>/dev/null)
  [ -n "$std" ] || std="unknown"
  maps=$(join_lines "$STATE_DIR/maps")
  skills=$(join_lines "$STATE_DIR/skills")
  tools=$(format_tools)
  checks=$(join_lines "$STATE_DIR/checks")
  if [ "$MODE" = "workspace" ]; then
    repos=$(join_lines "$STATE_DIR/repos")
    printf 'repos %s · maps %s · skills %s · tools %s · checks %s · standard %s\n' \
      "$repos" "$maps" "$skills" "$tools" "$checks" "$std"
  else
    printf 'maps %s · skills %s · tools %s · checks %s · standard %s\n' \
      "$maps" "$skills" "$tools" "$checks" "$std"
  fi
}

case "${1:-}" in
  session-start)
    ensure_dir
    printf '%s\n' "${2:-injected}" > "$STATE_DIR/standard" 2>/dev/null || true
    printf '%s\n' "${3:-$MODE}" > "$STATE_DIR/level" 2>/dev/null || true
    reset_turn
    ;;
  tool)
    record_tool "${2:-other}"
    ;;
  reset)
    reset_turn
    ;;
  has-activity)
    [ -s "$STATE_DIR/tools" ] && exit 0
    exit 1
    ;;
  summary)
    print_summary
    ;;
  *)
    exit 0
    ;;
esac
exit 0
