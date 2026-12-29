#!/bin/sh
# SessionStart hook: records where the session starts, so the Stop hook sees
# only this session's changes, and tells the agent in a line or two what is
# waiting: commits that changed code without its docs, commits other people
# pushed that changed code since the docs were last checked, stale learning
# docs, open task files (.agents/work/) and the todo list (TODO.agentk.md).
# Then it prints the coding standard (.agents/kit/coding-standard.agentk.md),
# unless CODING_STANDARD is "off" in the config or AGENT_KIT_SKIP_STANDARD is
# set (the workspace hook prints it once for all repos).
# First it logs the session start and prints the line the agent says first
# (sessions.sh; AGENT_KIT_SKIP_BANNER skips that line, SESSION_BANNER="off"
# in the config stops it). Prints nothing else when nothing waits.
# The use-adkit skill runs it by hand: --load keeps the Stop hook's baseline,
# AGENT_KIT_AGENT names the agent for the log.
ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || exit 0
cd "$ROOT" || exit 0
input=$(cat)
# Which agent started: Antigravity passes --agy; Claude and Codex name their
# own folders in the transcript path of the event JSON.
# The use-adkit skill names the agent (AGENT_KIT_AGENT) and passes --load.
agent=${AGENT_KIT_AGENT:-other}
case " $* " in *" --agy "*) agent=antigravity ;; esac
if [ "$agent" = other ]; then
  case "$input" in
    *'/.claude/'*|*'\\.claude\\'*) agent=claude ;;
    *'/.codex/'*|*'\\.codex\\'*) agent=codex ;;
  esac
  [ "$agent" = other ] && [ -n "${CLAUDE_PROJECT_DIR:-}" ] && agent=claude
fi
CODING_STANDARD=on
. ./.agents/kit/lib.sh 2>/dev/null && load_conf
standard=.agents/kit/coding-standard.agentk.md
std_status="off"
if [ "$CODING_STANDARD" != off ] && [ -f "$standard" ]; then
  std_status="injected"
fi
[ -f .agents/kit/turn-state.sh ] && sh .agents/kit/turn-state.sh session-start "$std_status" "${AGENT_KIT_LEVEL:-repo}" 2>/dev/null
sh .agents/kit/sessions.sh record "$agent" >/dev/null 2>&1
[ -z "${AGENT_KIT_SKIP_BANNER:-}" ] && sh .agents/kit/sessions.sh banner "$agent" 2>/dev/null
# --load (the use-adkit skill, mid-session): keep the Stop hook's baseline.
case " $* " in
  *" --load "*) ;;
  *) printf '%s' "$input" | sh .agents/kit/stop-hook.sh --baseline --repo "$ROOT" "$@" >/dev/null 2>&1 ;;  # --agy: Antigravity input
esac
# Beside mode (a team repo): refresh the local wiring of your maps first.
# In a workspace, wire.sh also points Codex to the workspace map.
sh .agents/kit/wire.sh --quiet >/dev/null 2>&1
chat_mode="native"
if [ -n "${AGENT_KIT_CHAT_STYLE:-}" ]; then
  chat_mode=$AGENT_KIT_CHAT_STYLE
elif [ -f .agents/kit/chat-style.sh ]; then
  chat_mode=$(printf '%s' "$input" | sh .agents/kit/chat-style.sh hook-start 2>/dev/null)
  [ -n "$chat_mode" ] || chat_mode="native"
fi
pending=$(sh .agents/kit/queue.sh count 2>/dev/null)
pulled=$(sh .agents/kit/pulled.sh status 2>/dev/null | head -1)
stale="$(git rev-parse --git-dir)/agent-kit/stale-learning"  # per worktree
stale_count=""
[ -s "$stale" ] && stale_count=$(wc -l < "$stale" | tr -d ' ')
tasks=$(sh .agents/kit/task.sh list 2>/dev/null | awk -F '\t' '
  NR <= 3 { printf "%s%s (%s, branch %s%s)", sep, $1, $2, $3, ($4 == "" ? "" : ", next: " $4); sep = "; " }
  END { if (NR > 3) printf "; and %d more", NR - 3 }')
todos=$(sh .agents/kit/todo.sh count 2>/dev/null)
if [ "$chat_mode" = direct ]; then
  waiting=""
  [ "${pending:-0}" -gt 0 ] 2>/dev/null && waiting="$pending commit(s) need catch-up"
  [ -n "$pulled" ] && waiting="${waiting:+$waiting; }$pulled (docs-sync pulled)"
  [ -n "$stale_count" ] && waiting="${waiting:+$waiting; }$stale_count stale learning doc(s) (wrap-up)"
  [ -n "$tasks" ] && waiting="${waiting:+$waiting; }open task(s) in .agents/work/: $tasks"
  [ -n "$todos" ] && waiting="${waiting:+$waiting; }$todos"
  [ -n "$waiting" ] &&
    echo "agent-kit: waiting items (mention once at the end of your first reply in a single \"Separately:\" line; run a skill only if the user asks): $waiting."
else
  [ "${pending:-0}" -gt 0 ] 2>/dev/null &&
    echo "agent-kit: $pending commit(s) changed code without its docs. Tell the user once, and run the catch-up skill if they agree."
  [ -n "$pulled" ] &&
    echo "agent-kit: $pulled Tell the user once, and offer the docs-sync skill with scope pulled (it checks the docs and learning docs against those commits)."
  [ -n "$stale_count" ] &&
    echo "agent-kit: $stale_count learning doc(s) are stale; the wrap-up skill refreshes them at the end of the task."
  [ -n "$tasks" ] &&
    echo "agent-kit: open task file(s) in .agents/work/: $tasks. Ask the user once whether to continue one; if yes, read its file first and work from it. For a paused task, use handoff.sh list and the handoff skill to activate its ID before continuing."
  [ -n "$todos" ] &&
    echo "agent-kit: $todos. Mention it once; list them only when the user asks (the todo skill)."
fi
if [ "$std_status" = injected ] && [ -z "${AGENT_KIT_SKIP_STANDARD:-}" ]; then
  echo "agent-kit: this repo's coding standard ($standard) follows. Apply it whenever you plan or write code."
  tr -d '\r' < "$standard"
fi
chat_doc=".agents/kit/$(chat_style_doc "$chat_mode")"
if [ "$chat_mode" != native ] && [ -z "${AGENT_KIT_SKIP_CHAT_STYLE:-}" ] && [ -f "$chat_doc" ]; then
  # Claude Code cuts hook output over 10,000 characters, so name the file only.
  echo "agent-kit: $chat_mode chat style is active. Read $chat_doc before your first reply and apply it to every reply in this session unless overridden with /chat-style native."
fi
exit 0
