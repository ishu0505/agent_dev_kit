# The agent that runs the tests must not lend them its own session id.
unset AGENT_KIT_SESSION_ID CLAUDE_CODE_SESSION_ID CLAUDE_SESSION_ID CODEX_THREAD_ID

ok() { echo "ok   $1"; }
bad() { FAILED=$((FAILED + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/     /'; }
git_quiet() { git -c user.name=test -c user.email=test@example.com "$@" >/dev/null 2>&1; }
staged() { git -C "$1" diff --cached --name-only; }  # staged <repo>
native() {  # native <path>: the path as the OS writes it (C:/... on Windows)
  if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi
}
edit() {  # edit <sed expression> <file>: in-place edit on BSD and GNU sed
  sed "$1" "$2" > "$2.tmp" && mv "$2.tmp" "$2"
}

expect_pass() {  # expect_pass <name> <repo>
  out=$(cd "$2" && sh .agents/kit/check.sh 2>&1) && ok "$1" || bad "$1" "$out"
}
expect_fail() {  # expect_fail <name> <repo> <text the failure must contain>
  out=$(cd "$2" && sh .agents/kit/check.sh 2>&1)
  if [ $? -ne 0 ] && printf '%s' "$out" | grep -qF "$3"; then ok "$1"; else bad "$1" "$out"; fi
}

install_fixture() {
  git init -q "$FIXTURES/installed" &&
    sh "$KIT/install.sh" "$FIXTURES/installed" > "$FIXTURES/install.log" 2>&1
}

new_repo() {
  cp -R "$FIXTURES/installed" "$WORK/$1" || exit 1
}

variant() {
  cp -R "$FIXTURES/go" "$WORK/$1" && printf '%s\n' "$WORK/$1"
}

write_map() {  # write_map <folder> <one-line purpose>: AGENTS.md + README.agentk.md + CLAUDE.md
  printf '# %s\n\n%s\n\n## Further reading\n\n- `README.agentk.md` — details\n' "$(basename "$1")" "$2" > "$1/AGENTS.md"
  printf '# %s\n\n%s\n' "$(basename "$1")" "$2" > "$1/README.agentk.md"
  echo "@AGENTS.md" > "$1/CLAUDE.md"
}

make_go_fixture() (
  cp -R "$FIXTURES/installed" "$FIXTURES/go" || return 1
  R="$FIXTURES/go"
  mkdir -p "$R/cmd/api" "$R/internal/store"
  printf 'module example.com/shop\n\ngo 1.22\n' > "$R/go.mod"
  printf 'package main\n\nfunc main() {}\n' > "$R/cmd/api/main.go"
  printf 'package store\n' > "$R/internal/store/store.go"
  edit 's/^UNIT_PARENTS=""/UNIT_PARENTS="cmd internal"/' "$R/.agents/agent-kit.conf"
  # Every unit gets a map here, whatever its size (thresholds are tested below).
  edit 's/^MAP_MIN_FILES=.*/MAP_MIN_FILES=""/; s/^MAP_MIN_LINES=.*/MAP_MIN_LINES=""/' "$R/.agents/agent-kit.conf"
  printf '# shop\n\nA shop API.\n\n## Where things are\n\n| Path | What | Read first |\n|---|---|---|\n| `cmd/api/` | HTTP server | `cmd/api/AGENTS.md` |\n| `internal/store/` | Storage | `internal/store/AGENTS.md` |\n| `go.mod` | Module | |\n' > "$R/AGENTS.md"
  echo "@AGENTS.md" > "$R/CLAUDE.md"
  write_map "$R/cmd/api" "The HTTP server."
  write_map "$R/internal/store" "Storage."
  git_quiet -C "$R" add -A && git_quiet -C "$R" commit --no-verify -m init
)

make_no_links() {
  mkdir -p "$WORK/nolinks"
  printf '#!/bin/sh\nexit 1\n' > "$WORK/nolinks/ln"
  chmod +x "$WORK/nolinks/ln"
}

make_hook_transcripts() {
  transcript "$WORK/bash.jsonl" Bash
  transcript "$WORK/read.jsonl" Read
}

transcript() {  # transcript <file> <tool name>
  printf '%s\n' '{"type":"user","message":{"content":"go"}}' \
    "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"$2\",\"input\":{\"command\":\"x\"}}]}}" > "$1"
}
hook() {  # hook <repo> <transcript> <session> [--baseline]: the hook's output
  echo "{\"transcript_path\":\"$(native "$2")\",\"cwd\":\"$(native "$1/cmd")\",\"session_id\":\"$3\"}" |
    (cd "$1" && sh .agents/kit/stop-hook.sh ${4:-})
}

std_line='1\. \*\*Simplicity Over Cleverness (KISS):\*\*'
