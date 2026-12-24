#!/bin/sh
# Three-level chat reply style resolver and per-session override manager.
# Precedence: session override > repo (.agents/agent-kit.conf) > workspace
# (.agent-workspace/workspace.conf) > default ("native").
#
# Usage:
#   sh .agents/kit/chat-style.sh [--workspace <root>] resolve [--session <id>]
#   sh .agents/kit/chat-style.sh [--workspace <root>] configured
#   sh .agents/kit/chat-style.sh [--workspace <root>] status [--session <id>]
#   sh .agents/kit/chat-style.sh [--workspace <root>] set <direct|native|off|reset> [--session <id>]
#   sh .agents/kit/chat-style.sh [--workspace <root>] hook-start   (hook JSON on stdin)
#   sh .agents/kit/chat-style.sh [--workspace <root>] hook-turn    (hook JSON on stdin)
#
# POSIX sh only (macOS, Linux, Git Bash). Installed by agent_dev_kit; do not edit here.

WS_ROOT=""
if [ "${1:-}" = "--workspace" ]; then
  [ -n "${2:-}" ] || { echo "chat-style: --workspace needs a folder path" >&2; exit 2; }
  WS_ROOT=$(cd "$2" 2>/dev/null && pwd) || { echo "chat-style: workspace folder not found: $2" >&2; exit 1; }
  shift 2
fi

if [ -n "$WS_ROOT" ]; then
  ROOT=$WS_ROOT
  cd "$ROOT" || exit 1
  STATE_DIR="$WS_ROOT/.agent-workspace/state/chat-style"
  KIT_DIR="$WS_ROOT/.agent-workspace/kit"
  MODE="workspace"
else
  ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "chat-style: not inside a git repository" >&2; exit 1; }
  cd "$ROOT" || exit 1
  GIT_DIR=$(git rev-parse --git-dir 2>/dev/null) || exit 1
  STATE_DIR="$GIT_DIR/agent-kit/chat-style"
  KIT_DIR="$ROOT/.agents/kit"
  MODE="repo"
fi

[ -f "$KIT_DIR/lib.sh" ] && . "$KIT_DIR/lib.sh"
TAB=$(printf '\t')

DIRECT_TURN_NOTE='agent-kit chat-style (direct): lead line 1 (right after any agent-kit banner) with the answer or result; cut preambles, tool narration, prompt echoes, recaps and closers; restate multi-step progress in one line; cap visible list items at 5 per group (exempt teaching/explanation skills and explicit "explain" asks); put tangents in one "Separately:" line at the end; report errors with exact file:line + verified Cause/Fix or Top hypothesis + 1 probe.'
NATIVE_OVERRIDE_NOTE='agent-kit chat-style (native session override): ignore any earlier direct chat-style rules in this conversation and reply in your normal default style.'

normalize_mode() {  # normalize_mode <raw>: direct | native | "" | invalid
  case "${1:-}" in
    direct) echo direct ;;
    native|off) echo native ;;
    "") echo "" ;;
    *) echo invalid ;;
  esac
}

read_conf_key() {  # read_conf_key <file> <KEY>
  [ -f "$1" ] || return 0
  tr -d '\r' < "$1" |
    sed -n "s/^[[:space:]]*$2=\"\\{0,1\\}\\([^\"]*\\)\"\\{0,1\\}[[:space:]]*\$/\\1/p" | tail -1
}

safe_session_key() {  # safe_session_key <raw_id>: collision-resistant [A-Za-z0-9_-] token
  raw=$(printf '%s' "${1:-}" | tr -d '\r\n')
  [ -n "$raw" ] || return 0
  clean=$(printf '%s' "$raw" | sed 's/[^A-Za-z0-9_-]//g' | cut -c1-64)
  if [ -z "$clean" ] || [ "$clean" != "$raw" ]; then
    sum=$(printf '%s' "$raw" | cksum | awk '{ print $1 "-" $2 }')
    clean="${clean:-id}-$sum"
  fi
  printf 's-%s' "$clean"
}

json_field() {  # json_field <key> (reads JSON text on stdin; keeps \n literal)
  awk -v k="$1" '
    { gsub(/\r/, ""); buf = buf (NR > 1 ? " " : "") $0 }
    END {
      pat = "\"" k "\"[[:space:]]*:[[:space:]]*\"((\\\\.|[^\"\\\\])*)\""
      if (match(buf, pat)) {
        s = substr(buf, RSTART, RLENGTH)
        sub("^\"[^\"]*\"[[:space:]]*:[[:space:]]*\"", "", s)
        sub("\"$", "", s)
        gsub(/\\"/, "\"", s)
        gsub(/\\\\/, "\\", s)
        print s
      }
    }
  '
}

atomic_write() {  # atomic_write <path> <line>
  mkdir -p "$STATE_DIR" 2>/dev/null || return 1
  tmp="$1.tmp.$$"
  printf '%s\n' "$2" > "$tmp" 2>/dev/null && mv "$tmp" "$1" 2>/dev/null
}

record_last_session() {  # record_last_session <raw_id>
  raw=$(printf '%s' "${1:-}" | tr -d '\r\n')
  [ -n "$raw" ] || return 0
  atomic_write "$STATE_DIR/last-session" "$raw" || true
}

active_session_id() {  # active_session_id [explicit_id]: explicit > env > last-session > default
  if [ -n "${1:-}" ]; then printf '%s' "$1"; return 0; fi
  for cand in "${AGENT_KIT_SESSION_ID:-}" "${CLAUDE_SESSION_ID:-}" "${CODEX_THREAD_ID:-}"; do
    if [ -n "$cand" ]; then printf '%s' "$cand"; return 0; fi
  done
  if [ -f "$STATE_DIR/last-session" ]; then
    last=$(tr -d '\r\n' < "$STATE_DIR/last-session" 2>/dev/null)
    if [ -n "$last" ]; then printf '%s' "$last"; return 0; fi
  fi
  printf 'default'
}

configured_style() {  # prints "<mode>\t<source>" from repo/workspace config (no session override)
  if [ "$MODE" = "workspace" ]; then
    ws_val=$(normalize_mode "$(read_conf_key "$WS_ROOT/.agent-workspace/workspace.conf" CHAT_STYLE)")
    case "$ws_val" in
      direct|native) printf '%s\tworkspace\n' "$ws_val"; return 0 ;;
    esac
    printf 'native\tdefault\n'
    return 0
  fi
  repo_val=$(normalize_mode "$(read_conf_key ".agents/agent-kit.conf" CHAT_STYLE)")
  case "$repo_val" in
    direct|native) printf '%s\trepo\n' "$repo_val"; return 0 ;;
  esac
  for up in .. ../..; do
    if [ -f "$up/.agent-workspace/workspace.conf" ] && [ -f "$up/WORKSPACE.agentk.md" ]; then
      ws_val=$(normalize_mode "$(read_conf_key "$up/.agent-workspace/workspace.conf" CHAT_STYLE)")
      case "$ws_val" in
        direct|native) printf '%s\tworkspace\n' "$ws_val"; return 0 ;;
      esac
      break
    fi
  done
  printf 'native\tdefault\n'
}

resolve_for_id() {  # resolve_for_id <session_id>: prints "<mode>\t<source>"
  key=$(safe_session_key "${1:-default}")
  if [ -n "$key" ] && [ -f "$STATE_DIR/$key" ]; then
    s_val=$(normalize_mode "$(tr -d '\r\n' < "$STATE_DIR/$key" 2>/dev/null)")
    case "$s_val" in
      direct|native) printf '%s\tsession\n' "$s_val"; return 0 ;;
    esac
  fi
  configured_style
}

apply_session_action() {  # apply_session_action <direct|native|off|reset> <session_id>
  key=$(safe_session_key "${2:-default}")
  [ -n "$key" ] || return 1
  case "$1" in
    direct) atomic_write "$STATE_DIR/$key" "direct" ;;
    native|off) atomic_write "$STATE_DIR/$key" "native" ;;
    reset) rm -f "$STATE_DIR/$key" 2>/dev/null || true ;;
    *)
      echo "chat-style: unknown mode \"$1\"; fix: use direct, native, off, or reset" >&2
      return 2 ;;
  esac
}

parse_session_opt() {  # parse_session_opt <args...>: prints explicit --session value if present
  while [ $# -gt 0 ]; do
    case "$1" in
      --session)
        [ $# -ge 2 ] || { echo "chat-style: --session needs an ID" >&2; return 2; }
        printf '%s' "$2"
        return 0 ;;
    esac
    shift
  done
}

extract_hook_sid() {  # extract_hook_sid <json_payload>
  sid=$(printf '%s' "$1" | json_field "session_id")
  [ -n "$sid" ] || sid=$(printf '%s' "$1" | json_field "conversationId")
  printf '%s' "$sid"
}

maybe_apply_prompt_command() {  # maybe_apply_prompt_command <json_payload> <sid>
  prompt=$(printf '%s' "$1" | json_field "prompt")
  [ -n "$prompt" ] || prompt=$(printf '%s' "$1" | json_field "user_prompt")
  [ -n "$prompt" ] || return 0
  cmd_arg=$(printf '%s\n' "$prompt" | awk '
    NR == 1 && /^[[:space:]]*[\/\$]chat-style([[:space:]]+(direct|native|off|reset|status))?[[:space:]]*$/ {
      sub(/^[[:space:]]*[\/\$]chat-style[[:space:]]*/, "")
      sub(/[[:space:]]*$/, "")
      print ($0 == "" ? "direct" : $0)
    }
    NR > 1 { exit }
  ')
  case "$cmd_arg" in
    direct|native|off|reset) apply_session_action "$cmd_arg" "${2:-default}" >/dev/null 2>&1 || true ;;
  esac
}

cmd=${1:-status}
[ $# -gt 0 ] && shift

case "$cmd" in
  configured)
    configured_style ;;
  resolve)
    explicit=$(parse_session_opt "$@") || exit 2
    sid=$(active_session_id "$explicit")
    resolve_for_id "$sid" ;;
  status)
    explicit=$(parse_session_opt "$@") || exit 2
    sid=$(active_session_id "$explicit")
    res=$(resolve_for_id "$sid")
    cfg=$(configured_style)
    eff_mode=${res%%"$TAB"*}; eff_src=${res#*"$TAB"}
    cfg_mode=${cfg%%"$TAB"*}; cfg_src=${cfg#*"$TAB"}
    printf 'chat-style: %s (source: %s, configured: %s [%s], session: %s)\n' \
      "$eff_mode" "$eff_src" "$cfg_mode" "$cfg_src" "$sid" ;;
  set)
    action=${1:-}
    [ -n "$action" ] || { echo "chat-style: missing mode; fix: sh .agents/kit/chat-style.sh set <direct|native|reset>" >&2; exit 2; }
    shift
    explicit=$(parse_session_opt "$@") || exit 2
    sid=$(active_session_id "$explicit")
    apply_session_action "$action" "$sid" || exit $?
    res=$(resolve_for_id "$sid")
    printf 'chat-style: %s (source: %s, session: %s)\n' "${res%%"$TAB"*}" "${res#*"$TAB"}" "$sid" ;;
  hook-start)
    payload=""
    [ ! -t 0 ] && payload=$(cat)
    sid=$(extract_hook_sid "$payload")
    [ -n "$sid" ] && record_last_session "$sid"
    [ -d "$STATE_DIR" ] && find "$STATE_DIR" -type f -name 's-*' -mtime +7 -exec rm -f {} + 2>/dev/null || true
    res=$(resolve_for_id "${sid:-default}")
    printf '%s\n' "${res%%"$TAB"*}" ;;
  hook-turn)
    payload=""
    [ ! -t 0 ] && payload=$(cat)
    sid=$(extract_hook_sid "$payload")
    [ -n "$sid" ] && record_last_session "$sid"
    [ -n "$payload" ] && maybe_apply_prompt_command "$payload" "${sid:-default}"
    res=$(resolve_for_id "${sid:-default}")
    eff_mode=${res%%"$TAB"*}; eff_src=${res#*"$TAB"}
    if [ "$eff_mode" = "direct" ]; then
      printf '%s\n' "$DIRECT_TURN_NOTE"
    elif [ "$eff_mode" = "native" ] && [ "$eff_src" = "session" ]; then
      printf '%s\n' "$NATIVE_OVERRIDE_NOTE"
    fi ;;
  *)
    echo "usage: chat-style.sh [--workspace <root>] resolve|configured|status|set <direct|native|reset>|hook-start|hook-turn" >&2
    exit 2 ;;
esac
exit 0
