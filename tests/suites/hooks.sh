# --- Helpers: stale docs, map rows --------------------------------------------
V=$(variant stale); echo "go 1.23" >> "$V/go.mod"; git_quiet -C "$V" commit --no-verify -am "bump go"
out=$(cd "$V" && sh .agents/kit/stale.sh)
printf '%s' "$out" | grep -q "^AGENTS.md.*go.mod" && ok "stale.sh: a map whose named file changed" || bad "stale.sh: a map whose named file changed" "$out"
printf '%s' "$out" | grep -q "^cmd/api/AGENTS.md" && bad "stale.sh: a map whose code did not change stays quiet" "$out" || ok "stale.sh: a map whose code did not change stays quiet"
SCAN="$WORK/scan"; mkdir -p "$SCAN/notes"; cp -R "$WORK/go" "$SCAN/clean"; cp -R "$V" "$SCAN/drift"
mkdir "$SCAN/plain"; git -C "$SCAN/plain" init -q
out=$(sh "$KIT/doctor.sh" --stale "$SCAN")
printf '%s\n' "$out" | grep -A8 '^clean: ' | grep -q '^  docs: up to date$' &&
  printf '%s\n' "$out" | grep -A8 '^drift: ' | grep -q '^  stale docs: 1 (AGENTS.md)$' &&
  printf '%s\n' "$out" | grep -q '^plain: no kit$' && ! printf '%s\n' "$out" | grep -q 'notes' &&
  printf '%s\n' "$out" | grep -q '^Stale docs: run docs-sync' &&
  ok "doctor --stale: stale docs per repo, no kit and plain folders skipped" || bad "doctor --stale: stale docs per repo, no kit and plain folders skipped" "$out"
sh "$KIT/doctor.sh" "$SCAN" | grep -q 'stale docs' && bad "doctor without --stale stays as it was" || ok "doctor without --stale stays as it was"
out=$(cd "$WORK/go" && sh .agents/kit/map-rows.sh .)
printf '%s' "$out" | grep -q '| `internal/` |' && ! printf '%s' "$out" | grep -q 'go.mod' &&
  ok "map-rows.sh suggests only what the map lacks" || bad "map-rows.sh suggests only what the map lacks" "$out"

# --- Code written by hand: the catch-up queue ---------------------------------------
V=$(variant queue); q() { sh "$V/.agents/kit/queue.sh" count; }
echo "// by hand" >> "$V/internal/store/store.go"; git_quiet -C "$V" commit -am "hand edit"
[ "$(cd "$V" && q)" = 1 ] && ok "post-commit queues code committed without its docs" || bad "post-commit queues code committed without its docs" "$(cd "$V" && sh .agents/kit/queue.sh list)"
echo "// again" >> "$V/internal/store/store.go"; echo "More." >> "$V/internal/store/README.agentk.md"
git_quiet -C "$V" commit -am "edit with docs"
echo "// trivial" >> "$V/internal/store/store.go"; git_quiet -C "$V" commit -am "typo [no-docs]"
[ "$(cd "$V" && q)" = 1 ] && ok "commits with docs, or [no-docs], are not queued" || bad "commits with docs, or [no-docs], are not queued"
out=$(cd "$V" && echo '{}' | sh .agents/kit/session-start.sh)
printf '%s' "$out" | grep -q "catch-up" && ok "session start mentions the queue" || bad "session start mentions the queue" "$out"
(cd "$V" && sh .agents/kit/queue.sh done "$(git rev-parse HEAD~2)")
[ "$(cd "$V" && q)" = 0 ] && [ -z "$(cd "$V" && echo '{}' | AGENT_KIT_SKIP_STANDARD=1 AGENT_KIT_SKIP_BANNER=1 sh .agents/kit/session-start.sh)" ] &&
  ok "an empty queue: session start says nothing" || bad "an empty queue: session start says nothing"

# --- Coding standard -----------------------------------------------------------
[ -f "$V/.agents/kit/coding-standard.agentk.md" ] &&
  ok "install copies the coding standard" || bad "install copies the coding standard"
out=$(cd "$V" && echo '{}' | sh .agents/kit/session-start.sh)
printf '%s' "$out" | grep -q "coding standard" && printf '%s' "$out" | grep -q "$std_line" &&
  printf '%s' "$out" | grep -q '^10\. \*\*Scope:\*\*' &&
  ok "session start prints the coding standard by default" || bad "session start prints the coding standard by default" "$out"
printf '\nCODING_STANDARD="off"\r\n' >> "$V/.agents/agent-kit.conf"
[ -z "$(cd "$V" && echo '{}' | AGENT_KIT_SKIP_BANNER=1 sh .agents/kit/session-start.sh)" ] &&
  ok "CODING_STANDARD=off: session start leaves the standard out" || bad "CODING_STANDARD=off: session start leaves the standard out"

# --- Session line and session log ---------------------------------------------
LOGF="$(git -C "$V" rev-parse --absolute-git-dir)/agent-kit/sessions.log"
rm -f "$LOGF"
ver=$(cat "$KIT/VERSION")
out=$(cd "$V" && printf '{"transcript_path":"/home/u/.claude/projects/x/s.jsonl"}' | sh .agents/kit/session-start.sh)
branch=$(git -C "$V" symbolic-ref --short -q HEAD)
printf '%s\n' "$out" | head -1 | grep -qF "\"agent-kit $ver · repo: $(basename "$V") · level: repo · map: AGENTS.md (via CLAUDE.md) · root: $(git -C "$V" rev-parse --show-toplevel) · branch: $branch\"" &&
  ok "session line: first, with the kit version, the level and the map" || bad "session line: first, with the kit version, the level and the map" "$out"
(cd "$V" && printf '{"transcript_path":"C:\\\\Users\\\\u\\\\.codex\\\\sessions\\\\s.jsonl"}' | sh .agents/kit/session-start.sh >/dev/null)
(cd "$V" && echo '{}' | sh .agents/kit/session-start.sh --agy >/dev/null)
awk -F '\t' '{ print $2 "/" $3 "/" $5 }' "$LOGF" | tr '\n' ' ' | grep -q "^claude/$ver/repo codex/$ver/repo antigravity/$ver/repo $" &&
  ok "session log: one line per start, with the agent (Claude, Codex on Windows paths, Antigravity)" || bad "session log: one line per start, with the agent (Claude, Codex on Windows paths, Antigravity)" "$(cat "$LOGF")"
out=$(cd "$V" && sh .agents/kit/sessions.sh report)
printf '%s\n' "$out" | grep -q "^claude	hooks	[0-9-]* [0-9:]* (kit $ver, repo level)$" && printf '%s\n' "$out" | grep -q '^cursor	map only	not logged' &&
  ok "sessions report: wiring and last session per agent; Cursor is not logged" || bad "sessions report: wiring and last session per agent; Cursor is not logged" "$out"
out=$(cd "$V" && AGENT_KIT_AGENT=cursor sh .agents/kit/session-start.sh --load </dev/null | head -1)
printf '%s' "$out" | grep -q "agent-kit $ver · repo: " && (cd "$V" && sh .agents/kit/sessions.sh report) | grep -q "^cursor	map only	[0-9-]* [0-9:]* (kit $ver, repo level)$" &&
  ok "use-adkit: a session start by hand says the line and logs the named agent (Cursor)" || bad "use-adkit: a session start by hand says the line and logs the named agent (Cursor)" "$out"
[ -f "$V/.claude/skills/use-adkit/SKILL.md" ] && grep -q 'session-start.sh --load' "$KIT/templates/skills/use-adkit/SKILL.md" &&
  ok "use-adkit: installed where Cursor and Claude find it (.claude/skills)" || bad "use-adkit: installed where Cursor and Claude find it (.claude/skills)"
out=$(cd "$V" && sh .agents/kit/sessions.sh turn claude)
printf '%s' "$out" | grep -q "start every reply with this one line: \"agent-kit $ver · repo: " && printf '%s' "$out" | grep -q 'agent-kit used: maps ' &&
  ok "session line: the per-prompt hook asks for it in every reply, with a used line" || bad "session line: the per-prompt hook asks for it in every reply, with a used line" "$out"
grep -q 'sessions.sh\\" turn claude' "$V/.claude/settings.json" && grep -q 'sessions.sh\\" turn codex' "$V/.codex/hooks.json" &&
  grep -q 'BeforeAgent' "$V/.gemini/settings.json" && grep -q 'PreInvocation' "$V/.agents/hooks.json" &&
  ok "per-prompt hooks wired: Claude, Codex, Gemini, Antigravity" || bad "per-prompt hooks wired: Claude, Codex, Gemini, Antigravity"
python=$(command -v python3 || command -v python || true)
if [ -n "$python" ]; then
  ctx=$(cd "$V" && sh .agents/kit/sessions.sh turn gemini --json | "$python" -c 'import json,sys; print(json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"])')
  step=$(cd "$V" && echo '{}' | sh .agents/kit/agy-hook.sh turn | "$python" -c 'import json,sys; print(json.load(sys.stdin)["injectSteps"][0]["ephemeralMessage"])')
  printf '%s' "$ctx" | grep -q "agent-kit $ver · repo: " && printf '%s' "$step" | grep -q "agent-kit $ver · repo: " &&
    ok "per-prompt hooks: valid JSON for Gemini and Antigravity" || bad "per-prompt hooks: valid JSON for Gemini and Antigravity" "$ctx / $step"
fi
printf 'SESSION_BANNER="first"\n' >> "$V/.agents/agent-kit.conf"
[ -z "$(cd "$V" && sh .agents/kit/sessions.sh turn claude)" ] && (cd "$V" && sh .agents/kit/sessions.sh banner claude) | grep -q 'first reply in this session' &&
  ok "SESSION_BANNER=first: the line in the first reply only, no per-prompt ask" || bad "SESSION_BANNER=first: the line in the first reply only, no per-prompt ask"
printf 'SESSION_BANNER="off"\n' >> "$V/.agents/agent-kit.conf"
[ -z "$(cd "$V" && echo '{}' | sh .agents/kit/session-start.sh)" ] && [ "$(wc -l < "$LOGF" | tr -d ' ')" = 5 ] &&
  ok "SESSION_BANNER=off: no session line, the start is still logged" || bad "SESSION_BANNER=off: no session line, the start is still logged"
grep -q 'Start every reply with one line: `agent-kit <.agents/kit/VERSION> · repo:' "$KIT/templates/docs/AGENTS.root.md" &&
  grep -q 'Start every reply with one line: `agent-kit <.agents/kit/VERSION> · repo:' "$KIT/templates/docs/AGENTS.beside.md" &&
  grep -q 'level: workspace' "$KIT/templates/workspace/WORKSPACE.md" && grep -q 'agent-kit used:' "$KIT/templates/docs/AGENTS.root.md" &&
  ok "maps ask agents without kit hooks (Cursor) for the session line" || bad "maps ask agents without kit hooks (Cursor) for the session line"

# --- Stop hook --------------------------------------------------------------
make_hook_transcripts

V=$(variant hookfail); printf '| `nope/` | gone | |\n' >> "$V/AGENTS.md"
hook "$V" "$WORK/bash.jsonl" s1 | grep -q '"block"' && ok "stop hook blocks after a shell edit that broke a map" || bad "stop hook blocks after a shell edit that broke a map"
out=$(hook "$WORK/go" "$WORK/bash.jsonl" s1)
[ -z "$out" ] && ok "stop hook passes a clean repo" || bad "stop hook passes a clean repo" "$out"

V=$(variant teamhook); printf '| `nope/` | gone | |\n' >> "$V/AGENTS.md"
git_quiet -C "$V" commit --no-verify -am "broken before the session"
hook "$V" "$WORK/read.jsonl" s2 --baseline
echo "// x" >> "$V/internal/store/store.go"
out=$(hook "$V" "$WORK/bash.jsonl" s2)
[ -z "$out" ] && ok "stop hook ignores problems the turn did not cause" || bad "stop hook ignores problems the turn did not cause" "$out"

V=$(variant remind); hook "$V" "$WORK/read.jsonl" s3 --baseline
out=$(hook "$V" "$WORK/read.jsonl" s3)
[ -z "$out" ] && ok "stop hook: nothing changed, nothing said" || bad "stop hook: nothing changed, nothing said" "$out"
echo "// x" >> "$V/cmd/api/main.go"
out=$(hook "$V" "$WORK/bash.jsonl" s3)
[ -z "$out" ] && ok "stop hook: an edit inside a mapped folder needs no reminder" || bad "stop hook: an edit inside a mapped folder needs no reminder" "$out"
echo "go 1.23" >> "$V/go.mod"
hook "$V" "$WORK/bash.jsonl" s3 | grep -q 'go.mod. is named in AGENTS.md' && ok "stop hook: a shell edit to a mapped file asks for the docs step" || bad "stop hook: a shell edit to a mapped file asks for the docs step"
echo "go 1.24" >> "$V/go.mod"
out=$(hook "$V" "$WORK/bash.jsonl" s3)
[ -z "$out" ] && ok "stop hook: asks only once per file" || bad "stop hook: asks only once per file" "$out"
printf 'package api\n' > "$V/cmd/api/routes.go"; echo "More." >> "$V/internal/store/README.agentk.md"
hook "$V" "$WORK/bash.jsonl" s3 | grep -q 'routes.go. was added to .cmd/api/' && ok "stop hook: a new file in a mapped folder asks; an unrelated README does not count" || bad "stop hook: a new file in a mapped folder asks; an unrelated README does not count"
printf 'package api\n' > "$V/cmd/api/server.go"; echo "Server." >> "$V/cmd/api/README.agentk.md"
out=$(hook "$V" "$WORK/bash.jsonl" s3)
[ -z "$out" ] && ok "stop hook: the README above the file satisfies it" || bad "stop hook: the README above the file satisfies it" "$out"

mkdir "$V/cmd/api/handlers"; printf 'package handlers\n' > "$V/cmd/api/handlers/a.go"; git_quiet -C "$V" add -A
git_quiet -C "$V" commit --no-verify -m handlers; hook "$V" "$WORK/read.jsonl" s3 --baseline
printf 'package handlers\n' > "$V/cmd/api/handlers/b.go"
out=$(hook "$V" "$WORK/bash.jsonl" s3)
[ -z "$out" ] && ok "stop hook: a file added deeper in an existing folder needs no reminder" || bad "stop hook: a file added deeper in an existing folder needs no reminder" "$out"

V=$(variant learnhook); mkdir "$V/learning_docs"
printf -- '---\ntitle: API\nsource_paths: [cmd/api/]\nsource_commit: abc\n---\n# API\n' > "$V/learning_docs/01-api.md"
hook "$V" "$WORK/read.jsonl" s4 --baseline
echo "// x" >> "$V/cmd/api/main.go"
out=$(hook "$V" "$WORK/bash.jsonl" s4)
[ -z "$out" ] && grep -q "learning_docs/01-api.md" "$V/.git/agent-kit/stale-learning" &&
  ok "stop hook: stale learning docs are noted, never blocking" || bad "stop hook: stale learning docs are noted, never blocking" "$out"
WT="$WORK/learnhook-wt"; git -C "$V" worktree add -q --detach "$WT" 2>/dev/null
out=$(cd "$WT" && echo '{}' | sh "$V/.agents/kit/session-start.sh" 2>&1)
! printf '%s' "$out" | grep -q 'learning doc(s) are stale' && [ ! -e "$(cd "$WT" && git rev-parse --git-dir)/agent-kit/stale-learning" ] &&
  ok "worktrees: stale learning docs stay with the worktree that made them" || bad "worktrees: stale learning docs stay with the worktree that made them" "$out"
[ "$(cd "$WT" && sh "$V/.agents/kit/queue.sh" count)" = "$(cd "$V" && sh .agents/kit/queue.sh count)" ] &&
  ok "worktrees: the catch-up queue is shared" || bad "worktrees: the catch-up queue is shared"

# --- Stop hook while setup is not finished (no root map yet) -------------------
new_repo setup; V="$WORK/setup"; mkdir -p "$V/cmd"; echo 'x = 1' > "$V/app.py"
git_quiet -C "$V" add -A; git_quiet -C "$V" commit --no-verify -m kit
hook "$V" "$WORK/read.jsonl" b1 --baseline
echo 'y = 2' >> "$V/app.py"; out=$(hook "$V" "$WORK/bash.jsonl" b1)
printf '%s' "$out" | grep -q '"systemMessage": "agent-kit setup is not finished: the root map AGENTS.md' &&
  ! printf '%s' "$out" | grep -q '"decision"' &&
  ok "setup pending: a missing root map gives a notice and does not block the stop" ||
  bad "setup pending: a missing root map gives a notice and does not block the stop" "$out"
echo 'z = 3' >> "$V/app.py"; out=$(hook "$V" "$WORK/bash.jsonl" b1)
[ -z "$out" ] && ok "setup pending: the notice comes once per session" || bad "setup pending: the notice comes once per session" "$out"
expect_fail "setup pending: check.sh run by hand stays strict" "$V" "AGENTS.md is missing at the repo root"
echo "| \`nope/\` | gone | |" > "$V/AGENTS.md"; echo 'w = 4' >> "$V/app.py"
hook "$V" "$WORK/bash.jsonl" b1 | grep -q '"block"' &&
  ok "setup pending: other check failures still block" || bad "setup pending: other check failures still block"
write_map "$V" "A repo."; hook "$V" "$WORK/read.jsonl" b2 --baseline
[ -f "$(git -C "$V" rev-parse --absolute-git-dir)/agent-kit/setup-done" ] &&
  ok "setup done: the first root map marks this worktree" || bad "setup done: the first root map marks this worktree"
rm "$V/AGENTS.md"; echo 'v = 5' >> "$V/app.py"; out=$(hook "$V" "$WORK/bash.jsonl" b2)
printf '%s' "$out" | grep -q '"block"' && printf '%s' "$out" | grep -q 'AGENTS.md is missing at the repo root' &&
  ok "setup done: a missing root map blocks the stop again" || bad "setup done: a missing root map blocks the stop again" "$out"
V=$(variant headmap); mkdir -p "$V/cmd"; rm "$V/AGENTS.md"; hook "$V" "$WORK/read.jsonl" b3 --baseline
echo "// x" >> "$V/internal/store/store.go"; out=$(hook "$V" "$WORK/bash.jsonl" b3)
printf '%s' "$out" | grep -q 'AGENTS.md is missing at the repo root' &&
  ok "setup done: a root map in HEAD counts, so deleting it blocks in a fresh clone" ||
  bad "setup done: a root map in HEAD counts, so deleting it blocks in a fresh clone" "$out"

V=$(variant scope-warning)
other="$WORK/outside-scope"
mkdir -p "$other"
warning=$(cd "$V" && printf '{"tool_input":{"command":"cd %s && git status"}}' "$(native "$other")" | sh .agents/kit/scope-warning.sh --scope-warning)
[ -n "$warning" ] && printf '%s' "$warning" | grep -q 'WARNING work outside session scope' &&
  ! printf '%s' "$warning" | grep -q 'permissionDecision' &&
  ok "scope warning is advisory for external command destinations" || bad "scope warning is advisory for external command destinations" "$warning"
inside=$(cd "$V" && printf '{"tool_input":{"file_path":"AGENTS.md"}}' | sh .agents/kit/scope-warning.sh --scope-warning)
[ -z "$inside" ] && ok "scope warning permits in-repo edits silently" || bad "scope warning permits in-repo edits silently" "$inside"

mkdir -p "$V/sub" "$V/nested"
git init -q "$V/nested"
for command in 'touch ../outside-scope/new.txt' 'git -C nested status' 'echo data > ../outside-scope/file'; do
  warning=$(cd "$V" && printf '{"tool_input":{"command":"%s"}}' "$command" | sh .agents/kit/scope-warning.sh --scope-warning)
  printf '%s' "$warning" | grep -q 'WARNING work outside session scope' &&
    ok "scope warning detects $command" || bad "scope warning detects $command" "$warning"
done
inside=$(cd "$V" && printf '{"tool_input":{"command":"echo cd ../outside-scope"}}' | sh .agents/kit/scope-warning.sh --scope-warning)
[ -z "$inside" ] && ok "scope warning does not treat echo arguments as commands" || bad "scope warning does not treat echo arguments as commands" "$inside"
for command in 'cd ~/Projects && git status' 'cd; git status'; do
  warning=$(cd "$V" && printf '{"tool_input":{"command":"%s"}}' "$command" | sh .agents/kit/scope-warning.sh --scope-warning)
  printf '%s' "$warning" | grep -q 'WARNING work outside session scope' &&
    ok "scope warning detects $command" || bad "scope warning detects $command" "$warning"
done
