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
