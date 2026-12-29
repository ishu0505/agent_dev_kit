#!/bin/sh
# Three-level chat reply style resolver and per-session override manager.
# Precedence: session override > repo (.agents/agent-kit.conf) > workspace
# (.agent-workspace/workspace.conf) > default ("native").
#
# Usage:
#   sh .agents/kit/chat-style.sh [--workspace <root>] resolve [--session <id>]
#   sh .agents/kit/chat-style.sh [--workspace <root>] configured
#   sh .agents/kit/chat-style.sh [--workspace <root>] status [--session <id>]
#   sh .agents/kit/chat-style.sh [--workspace <root>] set <direct|flight|native|off|reset> [--session <id>]
#   sh .agents/kit/chat-style.sh [--workspace <root>] hook-start [--with-source]  (hook JSON on stdin)
#   sh .agents/kit/chat-style.sh [--workspace <root>] hook-turn                   (hook JSON on stdin)
#   sh .agents/kit/chat-style.sh [--workspace <root>] hook-sid                    (hook JSON on stdin)
#
# A workspace that is itself a kit repo (workspace.sh init --meta) keeps one
# state folder: the repo's. AGENT_KIT_WORKSPACE (set by ws-hook.sh) names the
# workspace a repo session runs in. POSIX sh only (macOS, Linux, Git Bash).
# Installed by agent_dev_kit; do not edit here.

LC_ALL=C
export LC_ALL
SELF_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)

WS_ROOT=""
if [ "${1:-}" = "--workspace" ]; then
  [ -n "${2:-}" ] || { echo "chat-style: --workspace needs a folder path" >&2; exit 2; }
  WS_ROOT=$(cd "$2" 2>/dev/null && pwd) || { echo "chat-style: workspace folder not found: $2" >&2; exit 1; }
  shift 2
else
  case "$SELF_DIR" in
    */.agent-workspace/kit) WS_ROOT=$(cd "$SELF_DIR/../.." && pwd) ;;
  esac
fi

# A --meta workspace with the repo kit: use the repo's state and config, so
# the skill and the repo hooks agree.
if [ -n "$WS_ROOT" ] && [ -f "$WS_ROOT/.agents/kit/VERSION" ]; then
  meta_top=$(cd "$WS_ROOT" && git rev-parse --show-toplevel 2>/dev/null)
  [ -n "$meta_top" ] && [ "$(cd "$meta_top" && pwd -P)" = "$(cd "$WS_ROOT" && pwd -P)" ] && WS_ROOT=""
  [ -z "$WS_ROOT" ] && { cd "$meta_top" || exit 1; }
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

RULES_DIR=${KIT_DIR#"$ROOT"/}
DIRECT_TURN_NOTE='agent-kit chat-style (direct): this replaces any other chat-style rules earlier in this conversation; lead line 1 (right after any agent-kit banner) with the answer or result; use common words (keep code names, paths and commands exact) and sentences of about 20 words with one idea each, explain a technical term in a few words on first use, and keep one word per meaning; cut preambles, tool narration, prompt echoes, recaps and closers; restate multi-step progress in one line; cap visible list items at 5 per group (exempt teaching/explanation skills and explicit "explain" asks); put tangents in one "Separately:" line at the end; report errors with exact file:line + verified Cause/Fix or Top hypothesis + 1 probe. Full rules: '"$RULES_DIR/chat-style.agentk.md."
FLIGHT_TURN_NOTE='agent-kit chat-style (flight): this replaces any other chat-style rules earlier in this conversation; answer first in one or two sentences, then explain why, then how, with as much depth as the question needs; use common words (keep code names, paths and commands exact), active voice and short sentences with one idea each; explain each technical term in one sentence on first use and keep one word per meaning; give a small invented example before a general rule; number steps in order, one action each; cite the real file:line and never guess; no quiz unless the user asks or a skill needs one. Full rules: '"$RULES_DIR/chat-style-flight.agentk.md."
NATIVE_OVERRIDE_NOTE='agent-kit chat-style (native): ignore any earlier direct or flight chat-style rules in this conversation and reply in your normal default style.'

normalize_mode() {  # normalize_mode <raw>: direct | flight | native | "" | invalid
  case "${1:-}" in
    direct|flight) echo "$1" ;;
    native|off) echo native ;;
    "") echo "" ;;
    *) echo invalid ;;
  esac
}

read_conf_key() {  # read_conf_key <file> <KEY>
  [ -f "$1" ] || return 0
  if command -v conf_value >/dev/null 2>&1; then
    conf_value "$1" "$2"
    return 0
  fi
  tr -d '\r' < "$1" |
    sed -n "s/^[[:space:]]*$2=\"\\{0,1\\}\\([^\"]*\\)\"\\{0,1\\}[[:space:]]*\$/\\1/p" | tail -1
}

sanitize_sid() {  # sanitize_sid <raw>: drop CR/LF, trim spaces; empty when nothing is left
  printf '%s' "${1:-}" | tr -d '\r\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'
}

safe_session_key() {  # safe_session_key <id>: s-c-<id> for short lowercase ids, else s-h-<clean>-<cksum>
  raw=${1:-}
  [ -n "$raw" ] || return 0
  # Lowercase only in the plain form: case-insensitive disks (APFS, NTFS)
  # must never fold two distinct ids onto one file.
  case "$raw" in
    *[!a-z0-9_-]*) plain=0 ;;
    *) plain=1 ;;
  esac
  if [ "$plain" = 1 ] && [ "${#raw}" -le 64 ]; then
    printf 's-c-%s' "$raw"
    return 0
  fi
  clean=$(printf '%s' "$raw" | tr -d '\r\n' | tr 'A-Z' 'a-z' | sed 's/[^a-z0-9_-]//g' | cut -c1-32)
  sum=$(printf '%s' "$raw" | cksum | awk '{ print $1 "-" $2 }')
  printf 's-h-%s-%s' "${clean:-id}" "$sum"
}

json_top_field() {  # json_top_field <key>: top-level (depth 1) string (its first 4096 characters) or scalar from JSON stdin
  awk -v target="$1" '
    { gsub(/\r/, ""); buf = buf (NR > 1 ? "\n" : "") $0 }
    function hexval(h,   i, d, v) {
      v = 0
      for (i = 1; i <= length(h); i++) {
        d = index("0123456789abcdef", tolower(substr(h, i, 1))) - 1
        if (d < 0) return -1
        v = v * 16 + d
      }
      return v
    }
    function unescape(raw,   out, i, n, c, nx, code) {
      out = ""; n = length(raw); i = 1
      while (i <= n) {
        c = substr(raw, i, 1)
        if (c == "\\" && i < n) {
          nx = substr(raw, i + 1, 1)
          if (nx == "\"" || nx == "\\" || nx == "/") out = out nx
          else if (nx == "n") out = out "\n"
          else if (nx == "t") out = out "\t"
          else if (nx == "r" || nx == "b" || nx == "f") { }
          else if (nx == "u" && i + 5 <= n) {
            code = hexval(substr(raw, i + 2, 4))
            if (code == 10) out = out "\n"
            else if (code == 9) out = out "\t"
            else if (code >= 32 && code < 127) out = out sprintf("%c", code)
            else if (code < 0 || code >= 127) out = out "\\u" substr(raw, i + 2, 4)
            i += 6
            continue
          }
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
          # One match per string: a per-character walk is quadratic in awk, and
          # a pasted log makes the prompt hundreds of KB long.
          rest = substr(buf, i + 1)
          if (!match(rest, /^([^"\\]|\\(.|\n))*"/)) exit
          raw = substr(rest, 1, RLENGTH - 1)
          i += RLENGTH + 1
          if (depth == 1 && state == "key") {
            cur_key = unescape(raw); state = "colon"
          } else if (depth == 1 && state == "val") {
            if (cur_key == target) { printf "%s", unescape(substr(raw, 1, 4096)); exit }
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

record_last_session() {  # record_last_session <id>
  [ -n "${1:-}" ] || return 0
  atomic_write "$STATE_DIR/last-session" "$1" || true
}

env_session_id() {  # env_session_id: first non-empty session env var
  # CLAUDE_CODE_SESSION_ID last: a Codex started from a Claude shell inherits it.
  for cand in "${AGENT_KIT_SESSION_ID:-}" "${CLAUDE_SESSION_ID:-}" "${CODEX_THREAD_ID:-}" "${CLAUDE_CODE_SESSION_ID:-}"; do
    clean_cand=$(sanitize_sid "$cand")
    if [ -n "$clean_cand" ]; then printf '%s' "$clean_cand"; return 0; fi
  done
  return 1
}

read_last_session() {
  [ -f "$STATE_DIR/last-session" ] || return 1
  last=$(sanitize_sid "$(cat "$STATE_DIR/last-session" 2>/dev/null)")
  [ -n "$last" ] || return 1
  printf '%s' "$last"
}

active_session_id() {  # active_session_id [explicit_id]: explicit > env > last-session > default
  if [ -n "${1:-}" ]; then printf '%s' "$1"; return 0; fi
  if env_sid=$(env_session_id); then printf '%s' "$env_sid"; return 0; fi
  if last=$(read_last_session); then printf '%s' "$last"; return 0; fi
  printf 'default'
}

workspace_conf_style() {  # workspace_conf_style <workspace root>: direct|flight|native (empty counts as native)
  ws_val=$(normalize_mode "$(read_conf_key "$1/.agent-workspace/workspace.conf" CHAT_STYLE)")
  case "$ws_val" in
    direct|flight) echo "$ws_val" ;;
    *) echo native ;;
  esac
}

linked_workspace_style() {  # D-002 zero-copy links: the workspaces in ~/.agent-kit/workspaces that list this repo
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
    ws_val=$(workspace_conf_style "$ws_dir")
    if [ -z "$agreed" ]; then agreed=$ws_val
    elif [ "$agreed" != "$ws_val" ]; then conflict=1; break
    fi
  done < "$registry"
  [ "$conflict" = 0 ] || return 1
  case "$agreed" in ""|native) return 1 ;; esac
  printf '%s\tworkspace\n' "$agreed"
}

print_workspace_style() {  # print_workspace_style <workspace root>: "<mode>\t<source>"
  ws_mode=$(workspace_conf_style "$1")
  if [ "$ws_mode" = native ]; then
    printf 'native\tdefault\n'
  else
    printf '%s\tworkspace\n' "$ws_mode"
  fi
}

configured_style() {  # prints "<mode>\t<source>" from repo/workspace config (no session override)
  if [ "$MODE" = "workspace" ]; then
    print_workspace_style "$WS_ROOT"
    return 0
  fi
  repo_val=$(normalize_mode "$(read_conf_key ".agents/agent-kit.conf" CHAT_STYLE)")
  case "$repo_val" in
    direct|flight|native) printf '%s\trepo\n' "$repo_val"; return 0 ;;
  esac
  # The workspace that started this session wins over guesses.
  if [ -n "${AGENT_KIT_WORKSPACE:-}" ] && [ -f "$AGENT_KIT_WORKSPACE/.agent-workspace/workspace.conf" ]; then
    print_workspace_style "$AGENT_KIT_WORKSPACE"
    return 0
  fi
  for up in . .. ../..; do
    if [ -f "$up/.agent-workspace/workspace.conf" ] && [ -f "$up/WORKSPACE.agentk.md" ]; then
      print_workspace_style "$up"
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
      direct|flight|native) printf '%s\tsession\n' "$s_val"; return 0 ;;
    esac
  fi
  configured_style
}

shown_marker() {  # shown_marker <session_id>: the file that says direct or flight rules reached this conversation
  key=$(safe_session_key "${1:-default}")
  printf '%s/d-%s' "$STATE_DIR" "${key#s-}"
}

mark_style_shown() {  # mark_style_shown <session_id>
  atomic_write "$(shown_marker "$1")" "1" || true
}

apply_session_action() {  # apply_session_action <direct|flight|native|off|reset> <session_id>
  sid=${2:-default}
  key=$(safe_session_key "$sid")
  [ -n "$key" ] || return 1
  case "$1" in
    direct|flight) atomic_write "$STATE_DIR/$key" "$1" && mark_style_shown "$sid" ;;
    native|off) atomic_write "$STATE_DIR/$key" "native" ;;
    reset) rm -f "$STATE_DIR/$key" 2>/dev/null || true ;;
    *)
      echo "chat-style: unknown mode \"$1\"; fix: use direct, flight, native, off, or reset" >&2
      return 2 ;;
  esac
}

parse_cli_opts() {  # sets OPT_SESSION; rejects unknown flags and empty ids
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
        echo "chat-style: unexpected argument \"$1\"; fix: see the usage at the top of chat-style.sh" >&2
        return 2 ;;
    esac
  done
  [ "$OPT_HAS_SESSION" = 1 ] || return 0
  cleaned=$(sanitize_sid "$OPT_SESSION")
  if [ -z "$cleaned" ] || [ "$cleaned" != "$OPT_SESSION" ]; then
    echo "chat-style: --session needs an ID without newlines or surrounding spaces" >&2
    return 2
  fi
}

extract_hook_sid() {  # extract_hook_sid <json_payload>: the session id in the hook JSON
  [ -n "$1" ] || return 0
  for field_name in session_id conversationId sessionId thread_id; do
    sid=$(sanitize_sid "$(printf '%s' "$1" | json_top_field "$field_name")")
    if [ -n "$sid" ]; then printf '%s' "$sid"; return 0; fi
  done
}

keep_session_fresh() {  # keep_session_fresh <id>: the 7-day clean-up counts from the last use, not the last switch
  touch -c "$STATE_DIR/$(safe_session_key "$1")" "$(shown_marker "$1")" 2>/dev/null || true
}

resolve_hook_sid() {  # resolve_hook_sid <json_payload>: hook JSON > env > (empty stdin: last-session) > default
  sid=$(extract_hook_sid "$1")
  [ -n "$sid" ] || sid=$(env_session_id)
  if [ -n "$sid" ]; then
    record_last_session "$sid"
    keep_session_fresh "$sid"
    printf '%s' "$sid"
    return 0
  fi
  if printf '%s' "$1" | grep -q '[^[:space:]]'; then
    # A hook event with no id: later CLI calls without --session must act on
    # this same "default" session, not on another tab's last id.
    record_last_session "default"
    keep_session_fresh "default"
    printf 'default'
    return 0
  fi
  if last=$(read_last_session); then printf '%s' "$last"; return 0; fi
  printf 'default'
}

maybe_apply_prompt_command() {  # maybe_apply_prompt_command <json_payload> <sid>
  case "$1" in *chat-style*) ;; *) return 0 ;; esac
  # Antigravity repeats PreInvocation for each model call of one prompt.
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
    NR == 1 && /^[[:space:]]*[\/\$]chat-style([[:space:]]+(direct|flight|native|off|reset|status))?[[:space:]]*$/ {
      sub(/^[[:space:]]*[\/\$]chat-style[[:space:]]*/, "")
      sub(/[[:space:]]*$/, "")
      print  # empty for a bare /chat-style: the skill asks which style
    }
    NR > 1 { exit }
  ')
  case "$cmd_arg" in
    direct|flight|native|off|reset) apply_session_action "$cmd_arg" "${2:-default}" >/dev/null 2>&1 || true ;;
  esac
}

read_payload() {  # the hook JSON on stdin, when stdin is not a terminal
  [ -t 0 ] && return 0
  cat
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
    printf 'chat-style: %s (source: %s, configured: %s [%s], session: %s)\n' \
      "${res%%"$TAB"*}" "${res#*"$TAB"}" "${cfg%%"$TAB"*}" "${cfg#*"$TAB"}" "$sid" ;;
  set)
    action=${1:-}
    [ -n "$action" ] || { echo "chat-style: missing mode; fix: sh .agents/kit/chat-style.sh set <direct|flight|native|reset>" >&2; exit 2; }
    shift
    parse_cli_opts "$@" || exit 2
    sid=$(active_session_id "$OPT_SESSION")
    apply_session_action "$action" "$sid" || exit $?
    # Hookless agents (Cursor + /use-adkit) read this session back later.
    [ -n "$OPT_SESSION" ] && record_last_session "$OPT_SESSION"
    res=$(resolve_for_id "$sid")
    printf 'chat-style: %s (source: %s, session: %s)\n' "${res%%"$TAB"*}" "${res#*"$TAB"}" "$sid" ;;
  hook-sid)
    payload=$(read_payload)
    sid=$(extract_hook_sid "$payload")
    [ -n "$sid" ] || sid=$(env_session_id)
    printf '%s' "$sid" ;;
  hook-start)
    with_src=0
    if [ "${1:-}" = "--with-source" ]; then with_src=1; shift; fi
    [ $# -eq 0 ] || { echo "chat-style: hook-start accepts only [--with-source]" >&2; exit 2; }
    payload=$(read_payload)
    sid=$(resolve_hook_sid "$payload")
    [ -d "$STATE_DIR" ] && find "$STATE_DIR" -type f \( -name 's-*' -o -name 'd-*' \) -mtime +7 -exec rm -f {} + 2>/dev/null
    res=$(resolve_for_id "$sid")
    [ "${res%%"$TAB"*}" != native ] && mark_style_shown "$sid"
    if [ "$with_src" = 1 ]; then
      printf '%s\n' "$res"
    else
      printf '%s\n' "${res%%"$TAB"*}"
    fi ;;
  hook-turn)
    [ $# -eq 0 ] || { echo "chat-style: hook-turn takes no arguments" >&2; exit 2; }
    payload=$(read_payload)
    sid=$(resolve_hook_sid "$payload")
    [ -n "$payload" ] && maybe_apply_prompt_command "$payload" "$sid"
    res=$(resolve_for_id "$sid")
    eff_mode=${res%%"$TAB"*}; eff_src=${res#*"$TAB"}
    case "$eff_mode" in
      direct) mark_style_shown "$sid"; printf '%s\n' "$DIRECT_TURN_NOTE" ;;
      flight) mark_style_shown "$sid"; printf '%s\n' "$FLIGHT_TURN_NOTE" ;;
      *)
        if [ "$eff_src" = "session" ] || [ -f "$(shown_marker "$sid")" ]; then
          printf '%s\n' "$NATIVE_OVERRIDE_NOTE"
        fi ;;
    esac ;;
  *)
    echo "usage: chat-style.sh [--workspace <root>] resolve|configured|status|set <direct|flight|native|off|reset> [--session <id>]|hook-start|hook-turn|hook-sid" >&2
    exit 2 ;;
esac
exit 0
