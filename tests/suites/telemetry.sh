# Suite: telemetry — sandbox tests for coding-standard injection, compact
# workspace banner (workspace name, total count, top 3 + N), and programmatic
# per-turn receipt tracking (repos, maps, skills, tools, MCPs, checks, standard).

# --- 1. Repo-level sandbox: coding-standard injection + programmatic receipt ---
TR=$(variant telemetry_repo)
out=$(cd "$TR" && printf '{}' | sh .agents/kit/session-start.sh --agy 2>&1)
printf '%s' "$out" | grep -q 'coding-standard.agentk.md' &&
  printf '%s' "$out" | grep -q 'Simplicity Over Cleverness' &&
  ok "sandbox repo: SessionStart injects coding-standard.agentk.md" ||
  bad "sandbox repo: SessionStart injects coding-standard.agentk.md" "$out"

# Simulate tool hooks (map read, skill read, check.sh + pytest run, MCP call)
(
  cd "$TR" &&
  printf '{"toolName":"read_file","toolInput":{"Path":"%s/AGENTS.md"}}\n' "$TR" | sh .agents/kit/agy-hook.sh pre-tool >/dev/null &&
  printf '{"toolName":"read_file","toolInput":{"Path":"%s/.agents/skills/interrogate/SKILL.md"}}\n' "$TR" | sh .agents/kit/agy-hook.sh pre-tool >/dev/null &&
  printf '{"toolName":"run_command","toolInput":{"CommandLine":"sh .agents/kit/check.sh && pytest -q"}}\n' | sh .agents/kit/agy-hook.sh pre-tool >/dev/null &&
  printf '{"toolName":"call_mcp_tool","toolInput":{"ServerName":"datadog","ToolName":"search_datadog_logs"}}\n' | sh .agents/kit/agy-hook.sh pre-tool >/dev/null
)
summary=$(cd "$TR" && sh .agents/kit/turn-state.sh summary)
case "$summary" in
  *"maps AGENTS.md"*"skills interrogate"*"tools read_file ×2, run_command ×1, mcp:datadog/search_datadog_logs ×1"*"checks check.sh, pytest"*"standard injected"*)
    ok "sandbox repo: turn-state records maps, skills, tools, MCPs, checks, standard" ;;
  *)
    bad "sandbox repo: turn-state records maps, skills, tools, MCPs, checks, standard" "$summary" ;;
esac

# Antigravity PreInvocation injects the exact programmatic receipt line
agy_turn=$(cd "$TR" && printf '{}' | sh .agents/kit/agy-hook.sh turn)
printf '%s' "$agy_turn" | grep -q 'programmatic receipt line' &&
  printf '%s' "$agy_turn" | grep -q 'checks check.sh, pytest · standard injected' &&
  ok "sandbox repo: PreInvocation feeds programmatic receipt into footer ask" ||
  bad "sandbox repo: PreInvocation feeds programmatic receipt into footer ask" "$agy_turn"

# Stop resets per-turn counters while keeping standard=injected for the session
(cd "$TR" && printf '{}' | sh .agents/kit/agy-hook.sh stop >/dev/null)
after_stop=$(cd "$TR" && sh .agents/kit/turn-state.sh summary)
case "$after_stop" in
  "maps none · skills none · tools none · checks none · standard injected")
    ok "sandbox repo: Stop resets turn counters and keeps standard=injected" ;;
  *)
    bad "sandbox repo: Stop resets turn counters and keeps standard=injected" "$after_stop" ;;
esac

# Regressions from /interrogate: read-only check.sh false positives, combined checks, stale SessionStart leak
(
  cd "$TR" &&
  printf '{"toolName":"read_file","toolInput":{"Path":"%s/.agents/kit/check.sh"}}\n' "$TR" | sh .agents/kit/agy-hook.sh pre-tool >/dev/null &&
  printf '{"toolName":"read_file","toolInput":{"Path":"%s/services/auth/AGENTS.md"}}\n' "$TR" | sh .agents/kit/agy-hook.sh pre-tool >/dev/null
)
ro_sum=$(cd "$TR" && sh .agents/kit/turn-state.sh summary)
case "$ro_sum" in
  *"maps services/auth/AGENTS.md"*"checks none"*)
    ok "sandbox repo: subfolder map kept and read-only check.sh produces no false-positive check" ;;
  *)
    bad "sandbox repo: subfolder map kept and read-only check.sh produces no false-positive check" "$ro_sum" ;;
esac
stale_ss=$(cd "$TR" && printf '{}' | sh .agents/kit/session-start.sh --agy | head -1)
! printf '%s' "$stale_ss" | grep -q 'programmatic receipt line' &&
  ok "sandbox repo: fresh SessionStart clears prior un-stopped turn state" ||
  bad "sandbox repo: fresh SessionStart clears prior un-stopped turn state" "$stale_ss"
(cd "$TR" && printf '{"toolName":"run_command","toolInput":{"CommandLine":"pytest -q && ruff check ."}}\n' | sh .agents/kit/agy-hook.sh pre-tool >/dev/null)
combo_sum=$(cd "$TR" && sh .agents/kit/turn-state.sh summary)
printf '%s' "$combo_sum" | grep -q 'checks pytest, lint' &&
  ok "sandbox repo: combined shell command records all checks (pytest, lint)" ||
  bad "sandbox repo: combined shell command records all checks (pytest, lint)" "$combo_sum"

# CODING_STANDARD="off" records standard=off and omits standard text
printf '\nCODING_STANDARD="off"\n' >> "$TR/.agents/agent-kit.conf"
off_out=$(cd "$TR" && printf '{}' | sh .agents/kit/session-start.sh --agy 2>&1)
off_sum=$(cd "$TR" && sh .agents/kit/turn-state.sh summary)
! printf '%s' "$off_out" | grep -q 'Simplicity Over Cleverness' &&
  printf '%s' "$off_sum" | grep -q 'standard off' &&
  ok "sandbox repo: CODING_STANDARD=off omits standard and records standard=off" ||
  bad "sandbox repo: CODING_STANDARD=off omits standard and records standard=off" "$off_sum"

# --- 2. Workspace-level sandbox with 5 repos: compact banner + touched repos ---
WS="$WORK/my-big-workspace"
mkdir -p "$WS"
for r in alpha beta gamma delta epsilon; do
  mkdir -p "$WS/$r"
  git_quiet -C "$WS/$r" init -b main
  git_quiet -C "$WS/$r" config user.email test@example.com
  git_quiet -C "$WS/$r" config user.name Test
  printf '# %s\n' "$r" > "$WS/$r/README.md"
  git_quiet -C "$WS/$r" add README.md
  git_quiet -C "$WS/$r" commit -m "init $r"
  sh "$KIT/install.sh" "$WS/$r" >/dev/null 2>&1
done
(cd "$WS" && sh "$KIT/templates/workspace/workspace.sh" init >/dev/null 2>&1)

ws_out=$(cd "$WS" && printf '{}' | sh .agent-workspace/kit/ws-hook.sh session-start 2>&1)
first_line=$(printf '%s\n' "$ws_out" | head -1)
printf '%s' "$first_line" | grep -q 'workspace: my-big-workspace · level: workspace · map: WORKSPACE.agentk.md · repos (5): alpha, beta, delta +2 · root:' &&
  ok "sandbox workspace: compact banner shows workspace name, level, total (5), and top 3 +2" ||
  bad "sandbox workspace: compact banner shows workspace name, level, total (5), and top 3 +2" "$first_line"

printf '%s' "$ws_out" | grep -q 'Simplicity Over Cleverness' &&
  ok "sandbox workspace: SessionStart injects coding standard once" ||
  bad "sandbox workspace: SessionStart injects coding standard once"

# Touch files in only 2 of the 5 repos (alpha subfolder map + gamma via escaped-quote command) during one turn
(
  cd "$WS" &&
  printf '{"toolName":"read_file","toolInput":{"Path":"%s/alpha/services/auth/AGENTS.md"}}\n' "$WS" | sh .agent-workspace/kit/ws-hook.sh --agy pre-tool >/dev/null &&
  printf '{"toolName":"run_command","toolInput":{"CommandLine":"sh -c \\"cat %s/gamma/README.md\\""}}\n' "$WS" | sh .agent-workspace/kit/ws-hook.sh --agy pre-tool >/dev/null
)
ws_sum=$(cd "$WS" && sh .agent-workspace/kit/turn-state.sh --workspace "$WS" summary)
case "$ws_sum" in
  *"repos alpha, gamma"*"maps alpha/services/auth/AGENTS.md"*"tools read_file ×1, run_command ×1"*"standard injected"*)
    ok "sandbox workspace: per-turn receipt keeps full repo/subfolder map and handles escaped quotes" ;;
  *)
    bad "sandbox workspace: per-turn receipt keeps full repo/subfolder map and handles escaped quotes" "$ws_sum" ;;
esac

# --- 3. Learning doc source_branch tracking against BASE_BRANCH ---
LD=$(variant learning_branch)
printf '\nBASE_BRANCH="dev"\n' >> "$LD/.agents/agent-kit.conf"
sha=$(git -C "$LD" rev-parse --short HEAD)
mkdir -p "$LD/learning_docs"
cat > "$LD/learning_docs/01-api.agentk.md" <<EOF
---
title: API
units: [api]
source_paths: [cmd/]
source_branch: feat/old-experiment
source_commit: $sha
---
EOF
stale_out=$(cd "$LD" && sh .agents/kit/stale.sh)
printf '%s' "$stale_out" | grep -q 'source_branch=feat/old-experiment (default: dev)' &&
  ok "learning docs: stale.sh flags source_branch mismatch against BASE_BRANCH" ||
  bad "learning docs: stale.sh flags source_branch mismatch against BASE_BRANCH" "$stale_out"
sed 's/source_branch: feat\/old-experiment/source_branch: dev/' "$LD/learning_docs/01-api.agentk.md" > "$LD/learning_docs/01-api.agentk.md.tmp" &&
  mv "$LD/learning_docs/01-api.agentk.md.tmp" "$LD/learning_docs/01-api.agentk.md"
stale_ok=$(cd "$LD" && sh .agents/kit/stale.sh)
! printf '%s' "$stale_ok" | grep -q '01-api.agentk.md' &&
  ok "learning docs: stale.sh clears once source_branch matches BASE_BRANCH" ||
  bad "learning docs: stale.sh clears once source_branch matches BASE_BRANCH" "$stale_ok"

# --- 4. Three-level CHAT_STYLE (session > repo > workspace, default native) ---
CS=$(variant chat_style_repo)
python=$(command -v python3 || command -v python || true)

# Default is native: no chat-style block at SessionStart and no note on turn
def_ss=$(cd "$CS" && printf '{"session_id":"sess-a"}' | sh .agents/kit/session-start.sh)
def_turn=$(cd "$CS" && printf '{"session_id":"sess-a"}' | sh .agents/kit/sessions.sh turn claude)
[ "$(cd "$CS" && sh .agents/kit/chat-style.sh resolve --session sess-a)" = "$(printf 'native\tdefault')" ] &&
  ! printf '%s' "$def_ss" | grep -q 'chat-style.agentk.md' &&
  ! printf '%s' "$def_turn" | grep -q 'chat-style (' &&
  ok "chat-style: default is native with no direct injection" ||
  bad "chat-style: default is native with no direct injection" "$def_ss / $def_turn"

# Session-level /chat-style direct isolates sess-a without affecting sess-b
turn_a=$(cd "$CS" && printf '{"session_id":"sess-a","prompt":"/chat-style direct"}' | sh .agents/kit/sessions.sh turn claude)
turn_b=$(cd "$CS" && printf '{"session_id":"sess-b","prompt":"fix login"}' | sh .agents/kit/sessions.sh turn claude)
printf '%s' "$turn_a" | grep -q 'agent-kit chat-style (direct):' &&
  ! printf '%s' "$turn_b" | grep -q 'chat-style (' &&
  [ "$(cd "$CS" && sh .agents/kit/chat-style.sh resolve --session sess-a)" = "$(printf 'direct\tsession')" ] &&
  [ "$(cd "$CS" && sh .agents/kit/chat-style.sh resolve --session sess-b)" = "$(printf 'native\tdefault')" ] &&
  ok "chat-style: session override isolates sess-a from sess-b" ||
  bad "chat-style: session override isolates sess-a from sess-b" "$turn_a / $turn_b"

# Direct mode asks for plain words in the rules file and in every turn note
printf '%s' "$turn_a" | grep -q 'use common words (keep code names, paths and commands exact)' &&
  printf '%s' "$turn_a" | grep -q 'Full rules: .agents/kit/chat-style.agentk.md' &&
  grep -q 'Plain words, short sentences' "$CS/.agents/kit/chat-style.agentk.md" &&
  ok "chat-style: direct asks for plain words and short sentences" ||
  bad "chat-style: direct asks for plain words and short sentences" "$turn_a"

# Flight mode: each switch replaces the style before it, for every agent
turn() { (cd "$CS" && printf '{"session_id":"fl-1","prompt":"%s"}' "$2" | sh .agents/kit/sessions.sh turn "$1"); }  # turn <agent> <prompt>
flight_failed=""
for switch in "flight:(flight):" "direct:(direct):" "flight:(flight):" "native:(native):" "flight:(flight):" "off:(native):"; do
  for agent in claude codex; do
    first=$(turn "$agent" "/chat-style ${switch%%:*}")
    next=$(turn "$agent" "fix login")
    for note in "$first" "$next"; do
      [ "$(printf '%s' "$note" | grep -o 'agent-kit chat-style ([a-z]*):' | sort -u)" = "agent-kit chat-style ${switch#*:}" ] ||
        flight_failed="$flight_failed $agent:$switch"
    done
  done
done
flight_note=$(turn claude "/chat-style flight")
[ -z "$flight_failed" ] &&
  printf '%s' "$flight_note" | grep -q 'replaces any other chat-style rules' &&
  printf '%s' "$flight_note" | grep -q 'Full rules: .agents/kit/chat-style-flight.agentk.md' &&
  [ -f "$CS/.agents/kit/chat-style-flight.agentk.md" ] &&
  ok "chat-style: flight, direct and native replace each other" ||
  bad "chat-style: flight, direct and native replace each other" "$flight_failed / $flight_note"

# A bare /chat-style keeps the style: the skill asks which one to use
bare_flight=$(turn claude "/chat-style")
bare_native=$(cd "$CS" && printf '{"session_id":"bare-1","prompt":"/chat-style"}' | sh .agents/kit/sessions.sh turn claude)
printf '%s' "$bare_flight" | grep -q 'agent-kit chat-style (flight):' &&
  ! printf '%s' "$bare_native" | grep -q 'agent-kit chat-style (' &&
  ok "chat-style: a bare /chat-style changes nothing by itself" ||
  bad "chat-style: a bare /chat-style changes nothing by itself" "$bare_flight / $bare_native"

# Prose mentioning /chat-style does not flip session state
prose_b=$(cd "$CS" && printf '{"session_id":"sess-b","prompt":"why does /chat-style direct exist?"}' | sh .agents/kit/sessions.sh turn claude)
[ "$(cd "$CS" && sh .agents/kit/chat-style.sh resolve --session sess-b)" = "$(printf 'native\tdefault')" ] &&
  ! printf '%s' "$prose_b" | grep -q 'chat-style (' &&
  ok "chat-style: mentioning /chat-style inside a normal sentence does not flip state" ||
  bad "chat-style: mentioning /chat-style inside a normal sentence does not flip state" "$prose_b"

# Path-traversal & injective session_id sanitization (s-c- vs s-h- disjoint namespaces + newline sensitivity)
(cd "$CS" && sh .agents/kit/chat-style.sh set direct --session "../../HEAD" >/dev/null)
ab_sum=$(printf '%s' 'a/b' | cksum | awk '{ print $1 "-" $2 }')
(cd "$CS" && sh .agents/kit/chat-style.sh set direct --session "a/b" >/dev/null)
git -C "$CS" rev-parse HEAD >/dev/null 2>&1 &&
  [ "$(cd "$CS" && sh .agents/kit/chat-style.sh resolve --session "../../HEAD")" = "$(printf 'direct\tsession')" ] &&
  [ "$(cd "$CS" && sh .agents/kit/chat-style.sh resolve --session "..HEAD")" = "$(printf 'native\tdefault')" ] &&
  [ "$(cd "$CS" && sh .agents/kit/chat-style.sh resolve --session "ab-$ab_sum")" = "$(printf 'native\tdefault')" ] &&
  ! (cd "$CS" && sh .agents/kit/chat-style.sh set direct --session "" >/dev/null 2>&1) &&
  ! (cd "$CS" && sh .agents/kit/chat-style.sh set direct --session= >/dev/null 2>&1) &&
  ok "chat-style: injective session keys, no path traversal, and empty --session rejected" ||
  bad "chat-style: injective session keys, no path traversal, and empty --session rejected"

# Top-level JSON key parsing, \n/\t unescaping, multiline command+task, and env session sync
nested_json='{"metadata":{"session_id":"victim","prompt":"/chat-style direct"},"foo\"prompt":"/chat-style direct","session_id":"caller-1","prompt":"explain main.py"}'
(cd "$CS" && printf '%s' "$nested_json" | sh .agents/kit/sessions.sh turn claude >/dev/null)
(cd "$CS" && printf '{"session_id":"nl-1","prompt":"\\t/chat-style direct\\r\\nexplain auth"}' | sh .agents/kit/sessions.sh turn claude >/dev/null)
(cd "$CS" && CODEX_THREAD_ID=env-1 sh .agents/kit/chat-style.sh set direct >/dev/null)
env_turn=$(cd "$CS" && printf '{"prompt":"run tests"}' | CODEX_THREAD_ID=env-1 sh .agents/kit/chat-style.sh hook-turn)
[ "$(cd "$CS" && sh .agents/kit/chat-style.sh resolve --session victim)" = "$(printf 'native\tdefault')" ] &&
  [ "$(cd "$CS" && sh .agents/kit/chat-style.sh resolve --session caller-1)" = "$(printf 'native\tdefault')" ] &&
  [ "$(cd "$CS" && sh .agents/kit/chat-style.sh resolve --session nl-1)" = "$(printf 'direct\tsession')" ] &&
  printf '%s' "$env_turn" | grep -q 'agent-kit chat-style (direct):' &&
  ok "chat-style: depth-1 JSON parser prevents nested/smuggled key hijack, handles tab/CRLF multiline prompts, and syncs env session IDs" ||
  bad "chat-style: depth-1 JSON parser prevents nested/smuggled key hijack, handles tab/CRLF multiline prompts, and syncs env session IDs" "$env_turn"

# Reset after direct in a native repo still emits native release note; ANSI control chars stay valid JSON
(cd "$CS" && sh .agents/kit/chat-style.sh set reset --session=nl-1 >/dev/null)
reset_turn=$(cd "$CS" && printf '{"session_id":"nl-1"}' | sh .agents/kit/chat-style.sh hook-turn)
(cd "$CS" && sh .agents/kit/chat-style.sh set direct --session Sess_AbCd >/dev/null &&
  sh .agents/kit/chat-style.sh set native --session Sess_AbCd >/dev/null &&
  sh .agents/kit/chat-style.sh set reset --session Sess_AbCd >/dev/null)
case_turn=$(cd "$CS" && printf '{"session_id":"Sess_AbCd"}' | sh .agents/kit/chat-style.sh hook-turn)
printf '%s' "$reset_turn" | grep -q 'agent-kit chat-style (native)' &&
  printf '%s' "$case_turn" | grep -q 'agent-kit chat-style (native)' &&
  [ "$(cd "$CS" && sh .agents/kit/chat-style.sh resolve --session sess_abcd)" = "$(printf 'native\tdefault')" ] &&
  ok "chat-style: release note survives direct -> native -> reset, and case-distinct ids never share state" ||
  bad "chat-style: release note survives direct -> native -> reset, and case-distinct ids never share state" "$reset_turn / $case_turn"

# Repo CHAT_STYLE="direct" (with inline # comment): bundles waiting items, wires Cursor in MAPS=own,
# and real Antigravity PreInvocation (lastUserInput + invocationNum) works without invocationNum>0 clobber
(cd "$CS" && sh .agents/kit/todo.sh add task "Sample todo" >/dev/null && sh .agents/kit/chat-style.sh set reset --session sess-a >/dev/null)
printf '\nAGENTS_USED="claude codex cursor"\nCHAT_STYLE="direct" # inline comment allowed\n' >> "$CS/.agents/agent-kit.conf"
(cd "$CS" && sh .agents/kit/wire.sh --quiet)
dir_ss=$(cd "$CS" && printf '{"session_id":"sess-b"}' | sh .agents/kit/session-start.sh)
[ -f "$CS/.cursor/rules/agent-kit.mdc" ] &&
  printf '%s' "$dir_ss" | grep -q 'chat-style.agentk.md' &&
  printf '%s' "$dir_ss" | grep -q 'single "Separately:" line' &&
  ok "chat-style: repo CHAT_STYLE=direct with inline comment bundles waiting items, wires Cursor in MAPS=own, and injects rules" ||
  bad "chat-style: repo CHAT_STYLE=direct with inline comment bundles waiting items, wires Cursor in MAPS=own, and injects rules" "$dir_ss"

# Claude Code cuts hook output over 10,000 characters (bytes are the stricter count)
dir_ss_size=$(printf '%s' "$dir_ss" | wc -c | tr -d ' ')
[ "$dir_ss_size" -lt 10000 ] &&
  printf '%s' "$dir_ss" | grep -q 'Read .agents/kit/chat-style.agentk.md before your first reply' &&
  printf '%s' "$dir_ss" | grep -q '^# Coding standard' &&
  ok "chat-style: direct SessionStart output stays under 10,000 characters and names the rules file" ||
  bad "chat-style: direct SessionStart output stays under 10,000 characters and names the rules file" "size=$dir_ss_size"

# The same for CHAT_STYLE="flight" in the config, including Cursor's rule and check.sh
FL=$(variant flight_repo)
printf '\nAGENTS_USED="claude cursor"\nCHAT_STYLE="flight"\n' >> "$FL/.agents/agent-kit.conf"
flight_ss=$(cd "$FL" && printf '{"session_id":"f1"}' | sh .agents/kit/session-start.sh)
flight_chk=$(cd "$FL" && sh .agents/kit/check.sh 2>&1)
[ "$(printf '%s' "$flight_ss" | wc -c | tr -d ' ')" -lt 10000 ] &&
  printf '%s' "$flight_ss" | grep -q 'flight chat style is active. Read .agents/kit/chat-style-flight.agentk.md before your first reply' &&
  ! printf '%s' "$flight_ss" | grep -q 'kit/chat-style.agentk.md' &&
  grep -q '@.agents/kit/chat-style-flight.agentk.md' "$FL/.cursor/rules/agent-kit.mdc" &&
  ! printf '%s' "$flight_chk" | grep -q 'is not a chat style' &&
  ok "chat-style: CHAT_STYLE=flight reaches SessionStart and Cursor, and check.sh accepts it" ||
  bad "chat-style: CHAT_STYLE=flight reaches SessionStart and Cursor, and check.sh accepts it" "$flight_ss / $flight_chk"
(cd "$FL" && printf '\nCHAT_STYLE="native"\n' >> .agents/agent-kit.conf && sh .agents/kit/wire.sh --quiet)
[ ! -f "$FL/.cursor/rules/agent-kit.mdc" ] &&
  ok "chat-style: going back to native removes Cursor's style rule" ||
  bad "chat-style: going back to native removes Cursor's style rule"

agy_override=$(cd "$CS" && printf '{"conversationId":"agy-1","lastUserInput":"/chat-style native","hookEventName":"PreInvocation","invocationNum":0}' | sh .agents/kit/agy-hook.sh turn)
(cd "$CS" && sh .agents/kit/chat-style.sh set direct --session agy-1 >/dev/null)
agy_step2=$(cd "$CS" && printf '{"conversationId":"agy-1","lastUserInput":"/chat-style native","hookEventName":"PreInvocation","invocationNum":2}' | sh .agents/kit/agy-hook.sh turn)
printf '%s' "$agy_override" | grep -q 'agent-kit chat-style (native)' &&
  [ "$(cd "$CS" && sh .agents/kit/chat-style.sh resolve --session agy-1)" = "$(printf 'direct\tsession')" ] &&
  printf '%s' "$agy_step2" | grep -q 'agent-kit chat-style (direct):' &&
  [ "$(cd "$CS" && sh .agents/kit/chat-style.sh resolve --session sess-b)" = "$(printf 'direct\trepo')" ] &&
  ok "chat-style: Antigravity PreInvocation lastUserInput applies on invocationNum=0 and does not clobber on invocationNum>0" ||
  bad "chat-style: Antigravity PreInvocation lastUserInput applies on invocationNum=0 and does not clobber on invocationNum>0" "$agy_override / $agy_step2"

if [ -n "$python" ]; then
  (cd "$CS" && sh .agents/kit/task.sh new ansi-task >/dev/null && printf '\n## Next\nFix \033[31mred\033[0m\n' >> "$CS/.agents/work/ansi-task.agentk.md")
  agy_ansi=$(cd "$CS" && printf '{}' | sh .agents/kit/agy-hook.sh session-start |
    "$python" -c 'import json,sys; print(json.load(sys.stdin)["injectSteps"][0]["systemMessage"]["systemMessage"])')
  gem_ctx=$(cd "$CS" && printf '{"session_id":"gem-1"}' | sh .agents/kit/sessions.sh turn gemini --json |
    "$python" -c 'import json,sys; print(json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"])')
  printf '%s' "$agy_ansi" | grep -q 'chat-style.agentk.md' &&
    printf '%s' "$gem_ctx" | grep -q 'agent-kit chat-style (direct):' &&
    ok "chat-style: Gemini --json and Antigravity JSON sanitize raw ANSI control chars cleanly" ||
    bad "chat-style: Gemini --json and Antigravity JSON sanitize raw ANSI control chars cleanly" "$gem_ctx"
fi

# Invalid CHAT_STYLE (including with inline comment) fails check.sh with an explicit fix
printf '\nCHAT_STYLE="bogus" # inline comment\n' >> "$CS/.agents/agent-kit.conf"
bad_chk=$(cd "$CS" && sh .agents/kit/check.sh 2>&1 || true)
printf '%s' "$bad_chk" | grep -q 'FAIL CHAT_STYLE="bogus" is not a chat style' &&
  printf '%s' "$bad_chk" | grep -q 'fix: set CHAT_STYLE' &&
  ok "chat-style: check.sh rejects invalid CHAT_STYLE (even with inline comment) with fix message" ||
  bad "chat-style: check.sh rejects invalid CHAT_STYLE (even with inline comment) with fix message" "$bad_chk"

# Workspace-level CHAT_STYLE: injects once across 5 repos, child inherits, repo native overrides in ws-hook too,
# zero-copy linked repo inherits via AGENT_KIT_STATE registry, and workspace.sh check validates workspace.conf
EXT_LINK="$WORK/ext-linked-repo"
mkdir -p "$EXT_LINK"
git_quiet -C "$EXT_LINK" init -b main
git_quiet -C "$EXT_LINK" config user.email test@example.com
git_quiet -C "$EXT_LINK" config user.name Test
printf '# ext\n' > "$EXT_LINK/README.md"
git_quiet -C "$EXT_LINK" add README.md && git_quiet -C "$EXT_LINK" commit -m "init ext"
sh "$KIT/install.sh" "$EXT_LINK" >/dev/null 2>&1
(cd "$WS" && AGENT_KIT_STATE="$WORK/.ak-state" sh .agent-workspace/kit/workspace.sh add "$EXT_LINK" >/dev/null 2>&1)

printf '\nCHAT_STYLE="direct"\n' >> "$WS/.agent-workspace/workspace.conf"
printf '\nCHAT_STYLE="native"\n' >> "$WS/beta/.agents/agent-kit.conf"
(cd "$WS/alpha" && sh .agents/kit/todo.sh add task "Alpha todo" >/dev/null)
(cd "$WS/beta" && sh .agents/kit/todo.sh add task "Beta todo" >/dev/null)
ws_dir_ss=$(cd "$WS" && printf '{"session_id":"ws-1"}' | sh .agent-workspace/kit/ws-hook.sh session-start 2>&1)
ws_inj_count=$(printf '%s\n' "$ws_dir_ss" | grep -c 'Read .agent-workspace/kit/chat-style.agentk.md before your first reply' || true)
ws_dir_size=$(printf '%s' "$ws_dir_ss" | wc -c | tr -d ' ')
ws_dir_turn=$(cd "$WS" && printf '{"session_id":"ws-1"}' | sh .agent-workspace/kit/chat-style.sh hook-turn)
alpha_inh=$(cd "$WS/alpha" && sh .agents/kit/chat-style.sh configured)
beta_ovr=$(cd "$WS/beta" && sh .agents/kit/chat-style.sh configured)
ext_inh=$(cd "$EXT_LINK" && AGENT_KIT_STATE="$WORK/.ak-state" sh .agents/kit/chat-style.sh configured)
[ "$ws_inj_count" = "1" ] && [ "$ws_dir_size" -lt 10000 ] &&
  printf '%s' "$ws_dir_turn" | grep -q 'Full rules: .agent-workspace/kit/chat-style.agentk.md' &&
  [ "$alpha_inh" = "$(printf 'direct\tworkspace')" ] &&
  [ "$beta_ovr" = "$(printf 'native\trepo')" ] &&
  [ "$ext_inh" = "$(printf 'direct\tworkspace')" ] &&
  printf '%s\n' "$ws_dir_ss" | grep -q 'agent-kit \[alpha\]: waiting items' &&
  ! printf '%s\n' "$ws_dir_ss" | grep -q 'agent-kit \[beta\]: waiting items' &&
  ok "chat-style: workspace CHAT_STYLE=direct injects once, child & zero-copy linked repos inherit, and child native overrides in ws-hook" ||
  bad "chat-style: workspace CHAT_STYLE=direct injects once, child & zero-copy linked repos inherit, and child native overrides in ws-hook" "count=$ws_inj_count size=$ws_dir_size turn=$ws_dir_turn alpha=$alpha_inh beta=$beta_ovr ext=$ext_inh"

printf '\nCHAT_STYLE="flight"\n' >> "$WS/.agent-workspace/workspace.conf"
ws_fl_ss=$(cd "$WS" && printf '{"session_id":"ws-2"}' | sh .agent-workspace/kit/ws-hook.sh session-start 2>&1)
ws_fl_turn=$(cd "$WS" && printf '{"session_id":"ws-2"}' | sh .agent-workspace/kit/chat-style.sh hook-turn)
ws_fl_chk=$(cd "$WS" && sh .agent-workspace/kit/workspace.sh check alpha 2>&1 || true)
printf '%s' "$ws_fl_ss" | grep -q 'flight chat style is active. Read .agent-workspace/kit/chat-style-flight.agentk.md' &&
  printf '%s' "$ws_fl_turn" | grep -q 'Full rules: .agent-workspace/kit/chat-style-flight.agentk.md' &&
  [ -f "$WS/.agent-workspace/kit/chat-style-flight.agentk.md" ] &&
  [ "$(cd "$WS/alpha" && sh .agents/kit/chat-style.sh configured)" = "$(printf 'flight\tworkspace')" ] &&
  [ "$(cd "$WS/beta" && sh .agents/kit/chat-style.sh configured)" = "$(printf 'native\trepo')" ] &&
  [ "$(cd "$EXT_LINK" && AGENT_KIT_STATE="$WORK/.ak-state" sh .agents/kit/chat-style.sh configured)" = "$(printf 'flight\tworkspace')" ] &&
  ! printf '%s' "$ws_fl_chk" | grep -q 'is not a chat style' &&
  ok "chat-style: workspace CHAT_STYLE=flight reaches the root, child and linked repos" ||
  bad "chat-style: workspace CHAT_STYLE=flight reaches the root, child and linked repos" "$ws_fl_ss / $ws_fl_turn / $ws_fl_chk"

printf '\nCHAT_STYLE="on"\n' >> "$WS/.agent-workspace/workspace.conf"
ws_bad_chk=$(cd "$WS" && sh .agent-workspace/kit/workspace.sh check alpha 2>&1 || true)
printf '%s' "$ws_bad_chk" | grep -q 'FAIL  .agent-workspace/workspace.conf: CHAT_STYLE="on" is not a chat style' &&
  ok "chat-style: workspace.sh check rejects invalid workspace.conf CHAT_STYLE" ||
  bad "chat-style: workspace.sh check rejects invalid workspace.conf CHAT_STYLE" "$ws_bad_chk"

# The style question sets the tab that asked, even with the banner off and another tab in between
PICK=$(variant picker_repo)
printf '\nSESSION_BANNER="off"\n' >> "$PICK/.agents/agent-kit.conf"
pick_turn=$(cd "$PICK" && printf '{"session_id":"tab-a","prompt":"/chat-style"}' | sh .agents/kit/sessions.sh turn claude)
(cd "$PICK" && printf '{"session_id":"tab-b","prompt":"fix login"}' | sh .agents/kit/sessions.sh turn claude >/dev/null
  CLAUDE_CODE_SESSION_ID=tab-a sh .agents/kit/chat-style.sh set flight >/dev/null)
printf '%s' "$pick_turn" | grep -q 'chat-style session: tab-a' &&
  [ "$(cd "$PICK" && sh .agents/kit/chat-style.sh resolve --session tab-a)" = "$(printf 'flight\tsession')" ] &&
  [ "$(cd "$PICK" && sh .agents/kit/chat-style.sh resolve --session tab-b)" = "$(printf 'native\tdefault')" ] &&
  ok "chat-style: the style question sets the tab that asked, not the last one used" ||
  bad "chat-style: the style question sets the tab that asked, not the last one used" "$pick_turn"
(cd "$PICK" && CLAUDE_CODE_SESSION_ID=tab-a CODEX_THREAD_ID=codex-in-claude sh .agents/kit/chat-style.sh set direct >/dev/null)
[ "$(cd "$PICK" && sh .agents/kit/chat-style.sh resolve --session codex-in-claude)" = "$(printf 'direct\tsession')" ] &&
  [ "$(cd "$PICK" && sh .agents/kit/chat-style.sh resolve --session tab-a)" = "$(printf 'flight\tsession')" ] &&
  ok "chat-style: Codex started from a Claude shell sets its own style" ||
  bad "chat-style: Codex started from a Claude shell sets its own style"
pick_ws=$(cd "$WS" && printf '\nSESSION_BANNER="off"\nCHAT_STYLE="native"\n' >> .agent-workspace/workspace.conf &&
  printf '{"session_id":"ws-pick","prompt":"/chat-style"}' | sh .agent-workspace/kit/ws-hook.sh turn)
printf '%s' "$pick_ws" | grep -q 'chat-style session: ws-pick' &&
  ok "chat-style: a workspace root also names the session for the style question" ||
  bad "chat-style: a workspace root also names the session for the style question" "$pick_ws"

# A chat in use keeps its style past the 7-day clean-up; an unused one is cleaned
style_dir="$(git -C "$PICK" rev-parse --absolute-git-dir)/agent-kit/chat-style"
(cd "$PICK" && sh .agents/kit/chat-style.sh set flight --session idle >/dev/null)
touch -t 202001010000 "$style_dir"/s-* "$style_dir"/d-*
(cd "$PICK" && printf '{"session_id":"tab-a","prompt":"go on"}' | sh .agents/kit/sessions.sh turn claude >/dev/null
  printf '{"session_id":"tab-c"}' | sh .agents/kit/chat-style.sh hook-start >/dev/null)
[ "$(cd "$PICK" && sh .agents/kit/chat-style.sh resolve --session tab-a)" = "$(printf 'flight\tsession')" ] &&
  [ ! -f "$style_dir/s-c-idle" ] &&
  ok "chat-style: a chat in use keeps its style after 7 days" ||
  bad "chat-style: a chat in use keeps its style after 7 days" "$(ls -l "$style_dir")"

# --- 5. Follow-ups to 0.26.8: paths, config syntax, and where the style reaches ---
# A path written through a link (or a Windows C:/ form) is the same folder.
AL=$(variant alias_target)
if ln -s "$AL" "$WORK/alias_link" 2>/dev/null && [ -L "$WORK/alias_link" ]; then
  (cd "$AL" && printf '{"tool_name":"Read","tool_input":{"file_path":"%s/services/auth/AGENTS.md"}}\n' "$WORK/alias_link" |
    sh .agents/kit/turn-state.sh tool claude)
  alias_sum=$(cd "$AL" && sh .agents/kit/turn-state.sh summary)
  case "$alias_sum" in
    "maps services/auth/AGENTS.md "*) ok "turn-state: a map read through a linked path keeps its folder" ;;
    *) bad "turn-state: a map read through a linked path keeps its folder" "$alias_sum" ;;
  esac
fi
if command -v cygpath >/dev/null 2>&1; then
  win_path=$(cygpath -w "$AL" | sed 's/\\/\\\\/g')
  (cd "$AL" && sh .agents/kit/turn-state.sh reset &&
    printf '{"tool_name":"Read","tool_input":{"file_path":"%s\\\\services\\\\auth\\\\AGENTS.md"}}\n' "$win_path" |
    sh .agents/kit/turn-state.sh tool claude)
  win_sum=$(cd "$AL" && sh .agents/kit/turn-state.sh summary)
  case "$win_sum" in
    "maps services/auth/AGENTS.md "*) ok "turn-state: a native Windows path keeps its folder" ;;
    *) bad "turn-state: a native Windows path keeps its folder" "$win_sum" ;;
  esac
fi

# A malformed line keeps the default, and check.sh names it with the fix.
MF=$(variant malformed_conf)
printf '\nCODING_STANDARD="off" oops\n' >> "$MF/.agents/agent-kit.conf"
mf_value=$(cd "$MF" && CODING_STANDARD=on && . ./.agents/kit/lib.sh && load_conf && echo "$CODING_STANDARD")
mf_check=$(cd "$MF" && sh .agents/kit/check.sh 2>&1)
[ "$mf_value" = on ] && printf '%s' "$mf_check" | grep -q 'CODING_STANDARD is malformed' &&
  printf '%s' "$mf_check" | grep -q 'fix: write it as CODING_STANDARD="value"' &&
  ok "config: a malformed line keeps the default and check.sh says how to fix it" ||
  bad "config: a malformed line keeps the default and check.sh says how to fix it" "$mf_value / $mf_check"

# Every reader agrees on each way to write a value.
conf_bad=""
while IFS='|' read -r written expected; do
  printf 'BASE_BRANCH=%s\n' "$written" > "$WORK/one.conf"
  loaded=$(. "$KIT/templates/kit/lib.sh" && BASE_BRANCH=kept && load_conf "$WORK/one.conf" && echo "$BASE_BRANCH")
  valued=$(. "$KIT/templates/kit/lib.sh" && conf_value "$WORK/one.conf" BASE_BRANCH)
  [ "$loaded" = "$expected" ] && [ "${valued:-kept}" = "$expected" ] || conf_bad="$conf_bad [$written: $loaded, $valued]"
done <<'EOF'
"dev"|dev
"dev" # note|dev
"dev # note|dev
dev"|dev
dev # note|dev
release#2|release#2
"release #2"|release #2
"a"b"|kept
EOF
[ -z "$conf_bad" ] && ok "config: every reader agrees on quotes, a missing quote, comments and #" ||
  bad "config: every reader agrees on quotes, a missing quote, comments and #" "$conf_bad"

# A pasted log must not stall the prompt hook (the id may come after the prompt).
BIG=$(variant big_prompt)
awk 'BEGIN { printf "{\"prompt\":\"why does chat-style log "; for (i = 0; i < 12000; i++) printf "line %d of a pasted \\\"log\\\" with more text to fill it\\n", i; printf "\",\"session_id\":\"big-1\"}" }' > "$WORK/big.json"
big_start=$(date +%s)
big_out=$(cd "$BIG" && sh .agents/kit/sessions.sh turn claude < "$WORK/big.json")
big_time=$(($(date +%s) - big_start))
[ "$big_time" -le 10 ] && printf '%s' "$big_out" | grep -q 'chat-style session: big-1' &&
  ok "chat-style: a 600 KB prompt does not stall the prompt hook" ||
  bad "chat-style: a 600 KB prompt does not stall the prompt hook" "${big_time}s: $big_out"

# Banner off and native style: the turn hook stays silent. A backslash in the id cuts nothing.
QT=$(variant quiet_turn)
printf '\nSESSION_BANNER="off"\n' >> "$QT/.agents/agent-kit.conf"
quiet=$(cd "$QT" && printf '{"session_id":"q-1","prompt":"hi"}' | sh .agents/kit/sessions.sh turn claude)
slash=$(cd "$QT" && printf '%s' '{"session_id":"a\\cb","prompt":"/chat-style direct"}' | sh .agents/kit/sessions.sh turn claude)
[ -z "$quiet" ] && printf '%s' "$slash" | grep -q 'agent-kit chat-style (direct)' &&
  ok "chat-style: banner off stays silent in native style, and a backslash in the session id cuts nothing" ||
  bad "chat-style: banner off stays silent in native style, and a backslash in the session id cuts nothing" "$quiet / $slash"

# Workspace that is itself a kit repo: the skill and the repo hook share one state.
MW=$(variant meta_ws)
(cd "$MW" && AGENT_KIT_STATE="$WORK/.ak-meta" sh "$KIT/templates/workspace/workspace.sh" init --meta >/dev/null 2>&1 &&
  sh .agent-workspace/kit/chat-style.sh --workspace . set direct --session m1 >/dev/null)
meta_turn=$(cd "$MW" && printf '{"session_id":"m1"}' | sh .agents/kit/sessions.sh turn claude)
# Both upgrade paths keep the two kit copies of a --meta workspace on one version
printf '\nCHAT_STYLE="flight"\n' >> "$MW/.agents/agent-kit.conf"
for scope in repo workspace; do
  echo 0.26.10 > "$MW/.agents/kit/VERSION"; echo 0.26.10 > "$MW/.agent-workspace/kit/VERSION"
  rm -f "$MW/.agents/kit/chat-style-flight.agentk.md" "$MW/.agent-workspace/kit/chat-style-flight.agentk.md"
  meta_up=$(AGENT_KIT_STATE="$WORK/.ak-meta" sh "$KIT/upgrade.sh" "$scope" "$MW" 2>&1)
  meta_repo=$(cd "$MW" && printf '{"session_id":"m2"}' | sh .agents/kit/chat-style.sh hook-turn)
  meta_ws=$(cd "$MW" && printf '{"session_id":"m2"}' | sh .agent-workspace/kit/chat-style.sh hook-turn)
  [ "$(cat "$MW/.agents/kit/VERSION")" = "$(cat "$KIT/VERSION")" ] &&
    [ "$(cat "$MW/.agent-workspace/kit/VERSION")" = "$(cat "$KIT/VERSION")" ] &&
    [ -n "$meta_repo" ] && [ "$meta_repo" = "$meta_ws" ] && [ -f "$MW/.agents/kit/chat-style-flight.agentk.md" ] &&
    ok "chat-style: upgrade.sh $scope keeps both kit copies of a --meta workspace in step" ||
    bad "chat-style: upgrade.sh $scope keeps both kit copies of a --meta workspace in step" "$meta_up / $meta_repo / $meta_ws"
done
printf '%s' "$meta_turn" | grep -q 'agent-kit chat-style (direct)' &&
  ok "chat-style: a --meta workspace and its repo hooks share the session style" ||
  bad "chat-style: a --meta workspace and its repo hooks share the session style" "$meta_turn"

# Two workspaces share one linked repo: the workspace that starts the session decides.
SHARED=$(variant shared_repo)
(cd "$SHARED" && sh .agents/kit/todo.sh add task "Shared todo" >/dev/null)
for side in direct native; do
  mkdir -p "$WORK/ws_$side"
  (cd "$WORK/ws_$side" && export AGENT_KIT_STATE="$WORK/.ak-two" &&
    sh "$KIT/templates/workspace/workspace.sh" init >/dev/null 2>&1 &&
    sh .agent-workspace/kit/workspace.sh add "$SHARED" >/dev/null 2>&1
    printf '\nCHAT_STYLE="%s" # style\n' "$side" >> .agent-workspace/workspace.conf
    sed 's/^\(REPOS=".*"\).*/\1 # linked/' .agent-workspace/workspace.conf > conf.tmp && mv conf.tmp .agent-workspace/workspace.conf)
done
two_direct=$(cd "$WORK/ws_direct" && printf '{"session_id":"t1"}' | AGENT_KIT_STATE="$WORK/.ak-two" sh .agent-workspace/kit/ws-hook.sh session-start 2>&1)
two_native=$(cd "$WORK/ws_native" && printf '{"session_id":"t2"}' | AGENT_KIT_STATE="$WORK/.ak-two" sh .agent-workspace/kit/ws-hook.sh session-start 2>&1)
grep -q '^REPOS="..*" # linked' "$WORK/ws_direct/.agent-workspace/workspace.conf" &&
  printf '%s' "$two_direct" | grep -q 'shared_repo\]: waiting items' &&
  printf '%s' "$two_native" | grep -q 'shared_repo\]: ' &&
  ! printf '%s' "$two_native" | grep -q 'shared_repo\]: waiting items' &&
  ok "chat-style: a repo in two workspaces follows the one that starts the session (REPOS with a comment)" ||
  bad "chat-style: a repo in two workspaces follows the one that starts the session (REPOS with a comment)" "$two_direct
---
$two_native"

# A file read in a zero-copy linked repo counts as that repo.
(cd "$WORK/ws_direct" && export AGENT_KIT_STATE="$WORK/.ak-two" &&
  printf '{"toolName":"read_file","toolInput":{"Path":"%s/go.mod"}}\n' "$SHARED" | sh .agent-workspace/kit/ws-hook.sh --agy pre-tool)
linked_sum=$(cd "$WORK/ws_direct" && sh .agent-workspace/kit/turn-state.sh --workspace "$WORK/ws_direct" summary)
case "$linked_sum" in
  "repos shared_repo "*) ok "turn-state: a file in a linked repo counts as that repo" ;;
  *) bad "turn-state: a file in a linked repo counts as that repo" "$linked_sum" ;;
esac

# Cursor in a child repo gets the style its workspace sets; the rule file is git-ignored.
mkdir -p "$WORK/ws_cursor" && cp -R "$SHARED" "$WORK/ws_cursor/child"
(cd "$WORK/ws_cursor" && AGENT_KIT_STATE="$WORK/.ak-cursor" sh "$KIT/templates/workspace/workspace.sh" init >/dev/null 2>&1
  printf '\nCHAT_STYLE="direct"\n' >> .agent-workspace/workspace.conf
  cd child && printf '\nAGENTS_USED="claude cursor"\n' >> .agents/agent-kit.conf && sh .agents/kit/wire.sh --quiet)
grep -q 'chat-style.agentk.md' "$WORK/ws_cursor/child/.cursor/rules/agent-kit.mdc" 2>/dev/null &&
  grep -qxF '/.cursor/rules/agent-kit.mdc' "$FIXTURES/installed/.gitignore" &&
  grep -qxF '/AGENTS.override.md' "$FIXTURES/installed/.gitignore" &&
  ok "chat-style: Cursor in a child repo inherits the workspace style, and its rule file is git-ignored" ||
  bad "chat-style: Cursor in a child repo inherits the workspace style, and its rule file is git-ignored" "$(cat "$FIXTURES/installed/.gitignore")"
