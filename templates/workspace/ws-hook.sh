#!/bin/sh
# The agent hooks of a multi-repo workspace, for an agent started in the
# workspace folder (an agent started inside one repo uses that repo's hooks).
#
# Usage: sh .agent-workspace/kit/ws-hook.sh [--agy] session-start   (hook JSON on stdin)
#        sh .agent-workspace/kit/ws-hook.sh [--agy] turn            (per-prompt line ask)
#        sh .agent-workspace/kit/ws-hook.sh [--agy] stop
#
# session-start: each repo with the kit runs its own session start (both child
#   folders and zero-copy linked REPOS), the coding standard is printed once,
#   and repos that wait for an answer about the kit are named once.
# stop: the docs step for every repo with the kit at once, one message, plus
#   a reminder when a provider file named in LINKS changed (see
#   .agent-workspace/workspace.conf). Never blocks when something fails.
ROOT=$(cd "$(dirname "$0")/../.." && pwd) || exit 0
cd "$ROOT" || exit 0
AGY=0
if [ "${1:-}" = --agy ]; then AGY=1; shift; fi
input=$(cat)
repos=$(sh .agent-workspace/kit/workspace.sh repos --paths 2>/dev/null)
kit_repos=$(printf '%s\n' "$repos" | awk -F'\t' '$3 == "kit" { print $1 "\t" $2 }')
TAB=$(printf '\t')

python_cmd() {  # the first Python 3.9+ on this computer
  for python in python3 python py; do
    if command -v "$python" >/dev/null 2>&1 &&
       "$python" -c 'import sys; sys.exit(sys.version_info < (3, 9))' 2>/dev/null; then
      echo "$python"; return 0
    fi
  done
  return 1
}
json_string() {  # stdin as one JSON string body: \ " tab and newlines escaped, CR and raw control chars dropped
  awk 'BEGIN { ORS = "" }
    { gsub(/\r/, ""); gsub(/\\/, "\\\\"); gsub(/"/, "\\\""); gsub(/\t/, "\\t"); gsub(/[[:cntrl:]]/, "")
      if (NR > 1) print "\\n"; print }'
}
reminder() {  # reminder [--baseline]: the Python docs step for the whole workspace
  python=$(python_cmd) || return 0
  [ "$AGY" = 1 ] && set -- "$@" --agy
  set -- "$@" --workspace "$ROOT" --repos
  while IFS="$TAB" read -r alias path; do
    [ -n "$alias" ] && set -- "$@" "$alias=$path"
  done <<EOF
$kit_repos
EOF
  printf '%s' "$input" | "$python" .agent-workspace/kit/docs_reminder.py "$@" 2>/dev/null
}

banner_setting() {  # every (also "on", the default), first or off
  setting=$(. .agent-workspace/kit/lib.sh && conf_value .agent-workspace/workspace.conf SESSION_BANNER)
  case "$setting" in off|first) echo "$setting" ;; *) echo every ;; esac
}
workspace_line() {  # "agent-kit <version> · workspace: <name> · level: workspace · ..."
  version=$(tr -d '\r\n' < .agent-workspace/kit/VERSION 2>/dev/null)
  ws_name=$(basename "$ROOT")
  total=$(printf '%s\n' "$repos" | awk -F'\t' '$1 != "" { n++ } END { print n + 0 }')
  top3=$(printf '%s\n' "$repos" | awk -F'\t' '$1 != "" { print $1 }' | LC_ALL=C sort | awk '
    NR <= 3 { if (NR > 1) printf ", "; printf "%s", $0 }
    END { if (NR > 3) printf " +%d", NR - 3 }
  ')
  if [ "$total" -eq 0 ]; then
    repo_part="repos (0): none"
  else
    repo_part="repos ($total): $top3"
  fi
  echo "agent-kit ${version:-unknown} · workspace: $ws_name · level: workspace · map: WORKSPACE.agentk.md · $repo_part · root: $ROOT"
}
banner() {  # banner [turn]: the session line ask; "turn" for the per-prompt hook
  setting=$(banner_setting)
  style_note=""
  hook_sid=""
  if [ "${1:-}" = turn ] && [ -f .agent-workspace/kit/chat-style.sh ]; then
    hook_sid=$(printf '%s' "$input" | sh .agent-workspace/kit/chat-style.sh --workspace "$ROOT" hook-sid 2>/dev/null)
    style_note=$(printf '%s' "$input" | sh .agent-workspace/kit/chat-style.sh --workspace "$ROOT" hook-turn 2>/dev/null)
    [ -n "$hook_sid" ] && [ -n "$style_note" ] && style_note="(agent-kit chat-style session: $hook_sid) $style_note"
    # A /chat-style prompt always gets the id: the skill may ask first and set later.
    if [ -n "$hook_sid" ] && [ -z "$style_note" ]; then
      case "$input" in *[/\$]chat-style*) style_note="(agent-kit chat-style session: $hook_sid)" ;; esac
    fi
  fi
  if [ "$setting" = off ]; then
    [ -n "$style_note" ] && printf '%s\n' "$style_note"
    return 0
  fi
  if [ "$setting" = first ]; then
    if [ "${1:-}" = turn ]; then
      [ -n "$style_note" ] && printf '%s\n' "$style_note"
      return 0
    fi
    echo "agent-kit workspace: start your first reply in this session with this one line, then never again: \"$(workspace_line)\". Later, the first time you read a repo's map, say one line: \"agent-kit: now also using <its path> (repo level)\"."
    return 0
  fi
  footer_ask="End every reply with one line: \"agent-kit used: repos <repos touched this turn, or none> · maps <the maps you read for this prompt, or none> · skills <the skills you ran, or none> · tools <each tool you called with its count, such as Read ×3, Bash ×2, or none> · checks <checks/tests run, or none> · standard <injected|off>\"."
  if [ "${1:-}" = turn ] && [ "$AGY" = 0 ] && [ -f .agent-workspace/kit/turn-state.sh ]; then
    sh .agent-workspace/kit/turn-state.sh --workspace "$ROOT" reset 2>/dev/null
  fi
  if [ "${1:-}" = turn ] && [ -f .agent-workspace/kit/turn-state.sh ] && sh .agent-workspace/kit/turn-state.sh --workspace "$ROOT" has-activity 2>/dev/null; then
    fact=$(sh .agent-workspace/kit/turn-state.sh --workspace "$ROOT" summary 2>/dev/null)
    [ -n "$fact" ] && footer_ask="End every reply with this programmatic receipt line (append any unhooked items if needed): \"agent-kit used: $fact\"."
  fi
  ask="agent-kit workspace: start every reply with this one line: \"$(workspace_line)\", with the path of each repo map you read for this prompt added after \"map:\". $footer_ask"
  [ -n "$hook_sid" ] && [ -z "$style_note" ] && ask="$ask (agent-kit chat-style session: $hook_sid)"
  [ -n "$style_note" ] && ask="$ask $style_note"
  printf '%s\n' "$ask"
}

session_lines() {
  std_status="off"
  std_path=""
  while IFS="$TAB" read -r alias path; do
    standard="$path/.agents/kit/coding-standard.agentk.md"
    [ -n "$alias" ] && [ -f "$standard" ] || continue
    setting=$(cd "$path" && CODING_STANDARD=on && . ./.agents/kit/lib.sh 2>/dev/null && load_conf && echo "$CODING_STANDARD")
    [ "$setting" = off ] && continue
    std_status="injected"
    std_path="$standard"
    break
  done <<EOF
$kit_repos
EOF
  chat_mode="native"
  chat_src="default"
  if [ -f .agent-workspace/kit/chat-style.sh ]; then
    chat_res=$(printf '%s' "$input" | sh .agent-workspace/kit/chat-style.sh --workspace "$ROOT" hook-start --with-source 2>/dev/null)
    if [ -n "$chat_res" ]; then
      chat_mode=${chat_res%%"$TAB"*}
      chat_src=${chat_res#*"$TAB"}
    fi
  fi
  [ -f .agent-workspace/kit/turn-state.sh ] &&
    sh .agent-workspace/kit/turn-state.sh --workspace "$ROOT" session-start "$std_status" workspace 2>/dev/null
  banner
  printf '%s\n' "$kit_repos" | while IFS="$TAB" read -r alias path; do
    [ -n "$alias" ] && [ -f "$path/.agents/kit/session-start.sh" ] || continue
    agy_flag=""; [ "$AGY" = 1 ] && agy_flag="--agy"
    if [ "$chat_src" = session ]; then
      (cd "$path" && printf '%s' "$input" | AGENT_KIT_SKIP_STANDARD=1 AGENT_KIT_SKIP_BANNER=1 AGENT_KIT_SKIP_CHAT_STYLE=1 AGENT_KIT_CHAT_STYLE="$chat_mode" AGENT_KIT_LEVEL=workspace sh .agents/kit/session-start.sh $agy_flag 2>/dev/null)
    else
      (cd "$path" && printf '%s' "$input" | AGENT_KIT_SKIP_STANDARD=1 AGENT_KIT_SKIP_BANNER=1 AGENT_KIT_SKIP_CHAT_STYLE=1 AGENT_KIT_WORKSPACE="$ROOT" AGENT_KIT_LEVEL=workspace sh .agents/kit/session-start.sh $agy_flag 2>/dev/null)
    fi | sed "s|^agent-kit: |agent-kit [$alias]: |"
  done
  if [ "$std_status" = injected ] && [ -n "$std_path" ]; then
    echo "agent-kit workspace: the coding standard ($std_path) follows. Apply it whenever you plan or write code in a repo that has the kit."
    tr -d '\r' < "$std_path"
  fi
  chat_doc=".agent-workspace/kit/$(. .agent-workspace/kit/lib.sh && chat_style_doc "$chat_mode")"
  if [ "$chat_mode" != native ] && [ -f "$chat_doc" ]; then
    # Claude Code cuts hook output over 10,000 characters, so name the file only.
    echo "agent-kit workspace: $chat_mode chat style is active. Read $chat_doc before your first reply and apply it to every reply in this session unless overridden with /chat-style native."
  fi
  reminder --baseline >/dev/null
  if [ -d .agent-workspace/work ]; then
    ws_tasks=$(sh .agent-workspace/kit/task.sh --workspace list 2>/dev/null)
    [ -z "$ws_tasks" ] || echo "agent-kit workspace: open workspace tasks; run sh .agent-workspace/kit/handoff.sh list to find their checkpoints; use the handoff skill to activate a paused task before continuing."
  fi
  echo "agent-kit workspace: for cross-repo work that spans sessions, create a workspace task with sh .agent-workspace/kit/task.sh --workspace new <name>. Keep Next current."
  if [ -f GOALS.agentk.md ] && [ -f .agent-workspace/kit/ws-goals.sh ]; then
    gsum=$(sh .agent-workspace/kit/ws-goals.sh count 2>/dev/null)
    [ -n "$gsum" ] && echo "agent-kit workspace: $gsum (use the ws-goals skill)."
  fi
  echo "agent-kit workspace: before reading code for a multi-repo task, check Task routing and System flow in WORKSPACE.agentk.md, state which repos you will touch (and in what order), and read only their Read first maps."
  echo "agent-kit workspace: skills live in .agents/skills/ at this root. Route single-repo skills using the repo aliases in WORKSPACE.agentk.md from explicit arguments or prompt hints (ask if ambiguous; never broadcast across every linked repo)."
  waiting=$(printf '%s\n' "$repos" | awk -F'\t' '$3 == "none" { printf "%s%s", sep, $1; sep = ", " }')
  [ -n "$waiting" ] &&
    echo "agent-kit workspace: no answer yet about the kit for: $waiting. Ask the user once (install / not now / never), with: sh .agent-workspace/kit/workspace.sh scan"
  linked=$(printf '%s\n' "$repos" | awk -F'\t' '$3 == "symlink" { printf "%s%s", sep, $1; sep = ", " }')
  [ -n "$linked" ] &&
    echo "agent-kit workspace: symlinked repos are not supported: $linked (run workspace.sh scan for the fix)"
}

case "${1:-}" in
  session-start)
    out=$(session_lines)
    if [ "$AGY" = 1 ]; then
      [ -n "$out" ] && printf '{"injectSteps": [{"systemMessage": {"systemMessage": "%s"}}]}\n' "$(printf '%s\n' "$out" | json_string)"
    else
      [ -n "$out" ] && printf '%s\n' "$out"
    fi
    ;;
  turn)
    out=$(banner turn)
    if [ "$AGY" = 1 ]; then
      [ -n "$out" ] && printf '{"injectSteps": [{"ephemeralMessage": "%s"}]}\n' "$(printf '%s\n' "$out" | json_string)"
    else
      [ -n "$out" ] && printf '%s\n' "$out"
    fi
    ;;
  pre-tool)
    [ -f .agent-workspace/kit/turn-state.sh ] &&
      printf '%s' "$input" | sh .agent-workspace/kit/turn-state.sh --workspace "$ROOT" tool antigravity 2>/dev/null
    ;;
  stop)
    reminder
    [ -f .agent-workspace/kit/turn-state.sh ] &&
      sh .agent-workspace/kit/turn-state.sh --workspace "$ROOT" reset 2>/dev/null
    ;;
  *) echo "usage: ws-hook.sh [--agy] session-start|turn|pre-tool|stop"; exit 2 ;;
esac
exit 0
