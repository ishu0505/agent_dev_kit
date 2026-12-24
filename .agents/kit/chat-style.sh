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
#   sh .agents/kit/chat-style.sh [--workspace <root>] hook-start [--with-source]  (hook JSON on stdin)
#   sh .agents/kit/chat-style.sh [--workspace <root>] hook-turn                   (hook JSON on stdin)
#   sh .agents/kit/chat-style.sh [--workspace <root>] hook-sid                    (hook JSON on stdin)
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
CR=$(printf '\r')
LF='
'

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
  if command -v parse_conf_file >/dev/null 2>&1; then
    parse_conf_file "$1" | awk -v k="$2=" 'index($0, k) == 1 { val = substr($0, length(k) + 1) } END { if (val != "") print val }'
    return 0
  fi
  tr -d '\r' < "$1" |
    sed -n "s/^[[:space:]]*$2=\"\\{0,1\\}\\([^\"]*\\)\"\\{0,1\\}[[:space:]]*\$/\\1/p" | tail -1
}

safe_session_key() {  # safe_session_key <raw_id>: injective s-c-<clean> vs s-h-<clean>-<crc>-<len>
  raw=${1:-}
  [ -n "$raw" ] || return 0
  case "$raw" in
    *[!A-Za-z0-9_-]*) clean_ok=0 ;;
    *) clean_ok=1 ;;
  esac
  if [ "$clean_ok" = 1 ] && [ "${#raw}" -le 64 ]; then
    printf 's-c-%s' "$raw"
    return 0
  fi
  clean=$(printf '%s' "$raw" | tr -d '\r\n' | sed 's/[^A-Za-z0-9_-]//g' | cut -c1-32)
  sum=$(printf '%s' "$raw" | cksum | awk '{ print $1 "-" $2 }')
  printf 's-h-%s-%s' "${clean:-id}" "$sum"
}

json_top_field() {  # json_top_field <key>: top-level (depth 1) string or scalar value from JSON stdin
  awk -v target="$1" '
    { gsub(/\r/, ""); buf = buf (NR > 1 ? "\n" : "") $0 }
    function unescape(raw,   out, i, n, c, nx) {
      out = ""; n = length(raw); i = 1
      while (i <= n) {
        c = substr(raw, i, 1)
        if (c == "\\" && i < n) {
          nx = substr(raw, i + 1, 1)
          if (nx == "\"" || nx == "\\" || nx == "/") out = out nx
          else if (nx == "n") out = out "\n"
          else if (nx == "t") out = out "\t"
          else if (nx == "r" || nx == "b" || nx == "f") { }
          else out = out "\\" nx
          i += 2
          continue
        }
        out = out c
        i++
      }
      return out
    }
    END {
      n = length(buf); i = 1; depth = 0; state = "any"
      while (i <= n) {
        c = substr(buf, i, 1)
        if (c ~ /[[:space:]]/) { i++; continue }
        if (c == "\"") {
          start = i + 1; i++
          while (i <= n) {
            ch = substr(buf, i, 1)
            if (ch == "\\") { i += 2; continue }
            if (ch == "\"") break
            i++
          }
          tok = unescape(substr(buf, start, i - start))
          i++
          if (depth == 1 && state == "key") {
            cur_key = tok; state = "colon"
          } else if (depth == 1 && state == "val") {
            if (cur_key == target) { printf "%s", tok; exit }
            state = "after"
          }
          continue
        }
        if (c == "{") {
          depth++
          if (depth == 1) state = "key"
          i++; continue
        }
        if (c == "}") {
          if (depth == 1) state = "done"
          depth--
          if (depth == 1 && state == "val") state = "after"
          i++; continue
        }
        if (c == "[") { depth++; i++; continue }
        if (c == "]") {
          depth--
          if (depth == 1 && state == "val") state = "after"
          i++; continue
        }
        if (depth == 1 && state == "colon" && c == ":") { state = "val"; i++; continue }
        if (depth == 1 && c == ",") { state = "key"; i++; continue }
        if (depth == 1 && state == "val") {
          start = i
          while (i <= n && substr(buf, i, 1) !~ /[[:space:],}\]]/) i++
          scalar = substr(buf, start, i - start)
          if (cur_key == target && scalar != "null") { printf "%s", scalar; exit }
          state = "after"
          continue
        }
        i++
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

env_session_id() {  # env_session_id: first non-empty session env var
  for cand in "${AGENT_KIT_SESSION_ID:-}" "${CLAUDE_SESSION_ID:-}" "${CODEX_THREAD_ID:-}"; do
    clean_cand=$(printf '%s' "$cand" | tr -d '\r\n')
    if [ -n "$clean_cand" ]; then printf '%s' "$clean_cand"; return 0; fi
  done
  return 1
}

active_session_id() {  # active_session_id [explicit_id]: explicit > env > last-session > default
  if [ -n "${1:-}" ]; then printf '%s' "$1"; return 0; fi
  if env_sid=$(env_session_id); then printf '%s' "$env_sid"; return 0; fi
  if [ -f "$STATE_DIR/last-session" ]; then
    last=$(tr -d '\r\n' < "$STATE_DIR/last-session" 2>/dev/null)
    if [ -n "$last" ]; then printf '%s' "$last"; return 0; fi
  fi
  printf 'default'
}

linked_workspace_style() {  # check D-002 zero-copy linked workspaces in ~/.agent-kit/workspaces
  registry="${AGENT_KIT_STATE:-$HOME/.agent-kit}/workspaces"
  [ -f "$registry" ] || return 1
  my_common=$(cd "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd -P) || return 1
  [ -n "$my_common" ] || return 1
  agreed=""
  conflict=0
  while IFS= read -r ws_dir; do
    ws_dir=$(printf '%s' "$ws_dir" | tr -d '\r')
    [ -n "$ws_dir" ] && [ -f "$ws_dir/.agent-workspace/workspace.conf" ] || continue
    repos_line=$(read_conf_key "$ws_dir/.agent-workspace/workspace.conf" REPOS)
    [ -n "$repos_line" ] || continue
    matched=0
    for entry in $repos_line; do
      rpath=${entry#*=}
      cand_common=$(cd "$ws_dir" 2>/dev/null && cd "$rpath" 2>/dev/null && cd "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd -P) || continue
      if [ "$cand_common" = "$my_common" ]; then matched=1; break; fi
    done
    [ "$matched" = 1 ] || continue
    ws_val=$(normalize_mode "$(read_conf_key "$ws_dir/.agent-workspace/workspace.conf" CHAT_STYLE)")
    case "$ws_val" in
      direct|native)
        if [ -z "$agreed" ]; then agreed=$ws_val
        elif [ "$agreed" != "$ws_val" ]; then conflict=1; break
        fi ;;
    esac
  done < "$registry"
  [ "$conflict" = 0 ] && [ -n "$agreed" ] || return 1
  printf '%s\tworkspace\n' "$agreed"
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
  for up in . .. ../..; do
    if [ -f "$up/.agent-workspace/workspace.conf" ] && [ -f "$up/WORKSPACE.agentk.md" ]; then
      ws_val=$(normalize_mode "$(read_conf_key "$up/.agent-workspace/workspace.conf" CHAT_STYLE)")
      case "$ws_val" in
        direct|native) printf '%s\tworkspace\n' "$ws_val"; return 0 ;;
      esac
      printf 'native\tdefault\n'
      return 0
    fi
  done
  if linked=$(linked_workspace_style); then
    printf '%s\n' "$linked"
    return 0
  fi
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
  sid=${2:-default}
  key=$(safe_session_key "$sid")
  [ -n "$key" ] || return 1
  rkey="r-${key#s-}"
  case "$1" in
    direct)
      rm -f "$STATE_DIR/$rkey" 2>/dev/null || true
      atomic_write "$STATE_DIR/$key" "direct" ;;
    native|off)
      rm -f "$STATE_DIR/$rkey" 2>/dev/null || true
      atomic_write "$STATE_DIR/$key" "native" ;;
    reset)
      prev_res=$(resolve_for_id "$sid")
      rm -f "$STATE_DIR/$key" 2>/dev/null || true
      now_res=$(resolve_for_id "$sid")
      if [ "${prev_res%%"$TAB"*}" = "direct" ] && [ "${now_res%%"$TAB"*}" = "native" ]; then
        atomic_write "$STATE_DIR/$rkey" "1" || true
      else
        rm -f "$STATE_DIR/$rkey" 2>/dev/null || true
      fi ;;
    *)
      echo "chat-style: unknown mode \"$1\"; fix: use direct, native, off, or reset" >&2
      return 2 ;;
  esac
}

parse_cli_opts() {  # sets OPT_HAS_SESSION and OPT_SESSION; rejects unknown flags or empty IDs
  OPT_HAS_SESSION=0
  OPT_SESSION=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --session)
        [ $# -ge 2 ] || { echo "chat-style: --session needs a non-empty ID" >&2; return 2; }
        OPT_HAS_SESSION=1
        OPT_SESSION=$2
        shift 2 ;;
      --session=*)
        OPT_HAS_SESSION=1
        OPT_SESSION=${1#--session=}
        shift ;;
      *)
        echo "chat-style: unexpected argument \"$1\"; fix: see usage with sh .agents/kit/chat-style.sh --help" >&2
        return 2 ;;
    esac
  done
  if [ "$OPT_HAS_SESSION" = 1 ]; then
    case "$OPT_SESSION" in
      *"$CR"*|*"$LF"*)
        echo "chat-style: --session cannot contain newlines" >&2
        return 2 ;;
    esac
    trimmed=$(printf '%s' "$OPT_SESSION" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    if [ -z "$trimmed" ]; then
      echo "chat-style: --session cannot be empty or whitespace" >&2
      return 2
    fi
  fi
}

extract_hook_sid() {  # extract_hook_sid <json_payload>
  [ -n "$1" ] || return 0
  for field_name in session_id conversationId sessionId thread_id; do
    sid=$(printf '%s' "$1" | json_top_field "$field_name" | tr -d '\r\n')
    if [ -n "$sid" ]; then printf '%s' "$sid"; return 0; fi
  done
}

resolve_hook_sid() {  # resolve_hook_sid <json_payload>: hook JSON > env > (empty stdin -> last-session) > default
  sid=$(extract_hook_sid "$1")
  if [ -n "$sid" ]; then
    record_last_session "$sid"
    printf '%s' "$sid"
    return 0
  fi
  if env_sid=$(env_session_id); then
    record_last_session "$env_sid"
    printf '%s' "$env_sid"
    return 0
  fi
  if ! printf '%s' "$1" | grep -q '[^[:space:]]'; then
    if [ -f "$STATE_DIR/last-session" ]; then
      last=$(tr -d '\r\n' < "$STATE_DIR/last-session" 2>/dev/null)
      if [ -n "$last" ]; then printf '%s' "$last"; return 0; fi
    fi
  fi
  printf 'default'
}

maybe_apply_prompt_command() {  # maybe_apply_prompt_command <json_payload> <sid>
  [ -n "$1" ] || return 0
  inv_num=$(printf '%s' "$1" | json_top_field "invocationNum" | tr -d '\r\n')
  if [ -n "$inv_num" ] && [ "$inv_num" != "0" ]; then
    return 0
  fi
  prompt=""
  for pkey in prompt user_prompt lastUserInput; do
    prompt=$(printf '%s' "$1" | json_top_field "$pkey")
    [ -n "$prompt" ] && break
  done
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
    [ $# -eq 0 ] || { echo "chat-style: configured takes no extra arguments" >&2; exit 2; }
    configured_style ;;
  resolve)
    parse_cli_opts "$@" || exit 2
    sid=$(active_session_id "$OPT_SESSION")
    resolve_for_id "$sid" ;;
  status)
    parse_cli_opts "$@" || exit 2
    sid=$(active_session_id "$OPT_SESSION")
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
    parse_cli_opts "$@" || exit 2
    sid=$(active_session_id "$OPT_SESSION")
    apply_session_action "$action" "$sid" || exit $?
    res=$(resolve_for_id "$sid")
    printf 'chat-style: %s (source: %s, session: %s)\n' "${res%%"$TAB"*}" "${res#*"$TAB"}" "$sid" ;;
  hook-sid)
    payload=""
    [ ! -t 0 ] && payload=$(cat)
    extract_hook_sid "$payload" ;;
  hook-start)
    with_src=0
    if [ "${1:-}" = "--with-source" ]; then with_src=1; shift; fi
    [ $# -eq 0 ] || { echo "chat-style: hook-start accepts only [--with-source]" >&2; exit 2; }
    payload=""
    [ ! -t 0 ] && payload=$(cat)
    sid=$(resolve_hook_sid "$payload")
    [ -d "$STATE_DIR" ] && find "$STATE_DIR" -type f \( -name 's-*' -o -name 'r-*' \) -mtime +7 -exec rm -f {} + 2>/dev/null || true
    res=$(resolve_for_id "$sid")
    if [ "$with_src" = 1 ]; then
      printf '%s\n' "$res"
    else
      printf '%s\n' "${res%%"$TAB"*}"
    fi ;;
  hook-turn)
    [ $# -eq 0 ] || { echo "chat-style: hook-turn takes no arguments" >&2; exit 2; }
    payload=""
    [ ! -t 0 ] && payload=$(cat)
    sid=$(resolve_hook_sid "$payload")
    [ -n "$payload" ] && maybe_apply_prompt_command "$payload" "$sid"
    res=$(resolve_for_id "$sid")
    eff_mode=${res%%"$TAB"*}; eff_src=${res#*"$TAB"}
    key=$(safe_session_key "$sid")
    rkey="r-${key#s-}"
    if [ "$eff_mode" = "direct" ]; then
      printf '%s\n' "$DIRECT_TURN_NOTE"
    elif [ "$eff_mode" = "native" ] && { [ "$eff_src" = "session" ] || [ -f "$STATE_DIR/$rkey" ]; }; then
      printf '%s\n' "$NATIVE_OVERRIDE_NOTE"
    fi ;;
  *)
    echo "usage: chat-style.sh [--workspace <root>] resolve|configured|status|set <direct|native|off|reset> [--session <id>]|hook-start|hook-turn|hook-sid" >&2
    exit 2 ;;
esac
exit 0
