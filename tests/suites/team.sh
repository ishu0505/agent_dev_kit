make_no_links
make_hook_transcripts

# --- Team repos: work beside the team's AGENTS.md / CLAUDE.md, locally -------
TR="$WORK/teamrepo"; mkdir -p "$TR"; git init -q --bare "$TR/remote.git"
git -C "$TR/remote.git" symbolic-ref HEAD refs/heads/main
M="$TR/mate"; git clone -q "$TR/remote.git" "$M" 2>/dev/null
mkdir -p "$M/svc/api" "$M/.claude/skills/deploy"; echo 'x = 1' > "$M/svc/api/app.py"
printf '# Team rules\n\nUse make.\n' > "$M/AGENTS.md"; printf '# Claude, team\n' > "$M/CLAUDE.md"
printf '# API, team\n' > "$M/svc/api/AGENTS.md"; printf -- '---\nname: deploy\n---\nDeploy.\n' > "$M/.claude/skills/deploy/SKILL.md"
printf 'node_modules/\n' > "$M/.gitignore"
mate() { git -c user.name=mate -c user.email=mate@team.com -C "$M" "$@" >/dev/null 2>&1; }
mate add -A; mate commit -m team; mate push origin HEAD:refs/heads/main
B="$TR/me"; git clone -q "$TR/remote.git" "$B" 2>/dev/null
git -C "$B" config user.email me@me.com; git -C "$B" config user.name me
team_sum() { (cd "$B" && cat AGENTS.md CLAUDE.md svc/api/AGENTS.md .gitignore .claude/skills/deploy/SKILL.md | cksum); }
before=$(team_sum)

out=$(sh "$KIT/templates/kit/agent-files.sh" "$B")
printf '%s' "$out" | grep -q "TEAM REPO" && printf '%s' "$out" | grep -q "TEAM FILE: other people wrote it and it is on the remote" &&
  ok "agent-files: a team repo and its team files are recognised" || bad "agent-files: a team repo and its team files are recognised" "$out"
echo "# mine" > "$B/GEMINI.md"
out=$(sh "$KIT/templates/kit/agent-files.sh" "$B"); printf '%s' "$out" | grep -q "YOURS: it exists only on this computer" &&
  ok "agent-files: an untracked file is yours" || bad "agent-files: an untracked file is yours"
rm "$B/GEMINI.md"
V=$(variant personal); git -C "$V" config user.email test@example.com
out=$(sh "$KIT/templates/kit/agent-files.sh" "$V"); printf '%s' "$out" | grep -q "PERSONAL REPO" && ok "agent-files: a one-author repo is personal" || bad "agent-files: a one-author repo is personal"

sh "$KIT/install.sh" --maps beside "$B" > "$WORK/beside.log" 2>&1
[ "$before" = "$(team_sum)" ] && [ -z "$(git -C "$B" status --porcelain)" ] &&
  ok "beside: install leaves team files untouched and git status clean" || bad "beside: install leaves team files untouched and git status clean" "$(git -C "$B" status --porcelain; cat "$WORK/beside.log")"
grep -q '^MAPS="beside"' "$B/.agents/agent-kit.conf" && grep -q '^SHARE="none"' "$B/.agents/agent-kit.conf" &&
  ok "beside: forces SHARE=none" || bad "beside: forces SHARE=none"
[ ! -e "$B/.gemini/settings.json" ] && grep -q 'UserPromptSubmit' "$B/.claude/settings.local.json" &&
  ok "beside: the per-prompt hook goes in settings.local.json; the team's .gemini is not touched" || bad "beside: the per-prompt hook goes in settings.local.json; the team's .gemini is not touched"
[ -f "$B/.claude/skills/deploy/SKILL.md" ] && [ -f "$B/.claude/skills/lineage/.agent-kit" ] && [ -f "$B/.claude/settings.local.json" ] && [ ! -e "$B/.claude/settings.json" ] &&
  ok "beside: kit skills sit beside the team's; hooks go in settings.local.json" || bad "beside: kit skills sit beside the team's; hooks go in settings.local.json"

echo "My own note." > "$B/CLAUDE.local.md"
printf '# me\n\n| Path | What | Read first |\n|---|---|---|\n| `svc/api/` | API | `svc/api/AGENTS.agentk.md` |\n' > "$B/AGENTS.agentk.md"
printf '# api, mine\n\n| Path | What |\n|---|---|\n| `app.py` | entry |\n' > "$B/svc/api/AGENTS.agentk.md"
expect_fail "beside: missing wiring is caught" "$B" "local wiring of your maps is stale or missing"
(cd "$B" && sh .agents/kit/wire.sh >/dev/null)
expect_pass "beside: wired maps pass" "$B"
grep -q '^@AGENTS.md$' "$B/svc/api/CLAUDE.local.md" && grep -q '^@AGENTS.agentk.md$' "$B/svc/api/CLAUDE.local.md" &&
  ! grep -q '^@AGENTS.md$' "$B/CLAUDE.local.md" && grep -q '^My own note.$' "$B/CLAUDE.local.md" &&
  ok "beside: CLAUDE.local.md imports the team AGENTS.md only where no CLAUDE.md, and keeps your lines" || bad "beside: CLAUDE.local.md imports the team AGENTS.md only where no CLAUDE.md, and keeps your lines" "$(cat "$B/CLAUDE.local.md" "$B/svc/api/CLAUDE.local.md")"
t=$(grep -n 'API, team' "$B/svc/api/AGENTS.override.md" | cut -d: -f1); m=$(grep -n 'api, mine' "$B/svc/api/AGENTS.override.md" | cut -d: -f1)
[ -n "$t" ] && [ -n "$m" ] && [ "$t" -lt "$m" ] && ok "beside: the Codex override has the team's rules first" || bad "beside: the Codex override has the team's rules first" "$(cat "$B/svc/api/AGENTS.override.md")"
[ -z "$(git -C "$B" add -A --dry-run)" ] && ok "beside: git add -A stages nothing of yours" || bad "beside: git add -A stages nothing of yours" "$(git -C "$B" add -A --dry-run)"

printf '\nAlways run tests.\n' >> "$M/svc/api/AGENTS.md"; mate commit -am rule; mate push origin HEAD:refs/heads/main
git -C "$B" pull -q 2>/dev/null
grep -q 'Always run tests' "$B/svc/api/AGENTS.override.md" && ok "beside: git pull refreshes the Codex override" || bad "beside: git pull refreshes the Codex override"
echo "Local edit." >> "$B/svc/api/AGENTS.md"
expect_fail "beside: a stale override is caught" "$B" "local wiring of your maps is stale"
git -C "$B" checkout -q -- svc/api/AGENTS.md; (cd "$B" && sh .agents/kit/wire.sh --quiet)
expect_pass "beside: rewired after the team file changes" "$B"

printf '| `gone.py` | x |\n' >> "$B/svc/api/AGENTS.agentk.md"; (cd "$B" && sh .agents/kit/wire.sh --quiet)
expect_fail "beside: your unit map is checked like any map" "$B" "names a missing path: gone.py"
edit '/gone.py/d' "$B/svc/api/AGENTS.agentk.md"; (cd "$B" && sh .agents/kit/wire.sh --quiet)

git -C "$B" add -f AGENTS.agentk.md
expect_fail "beside: a force-added map is caught" "$B" "would reach the team's repo"
if git -C "$B" commit -qm leak >/dev/null 2>&1; then bad "beside: the commit of your map is blocked"; else ok "beside: the commit of your map is blocked"; fi
git -C "$B" rm -q --cached AGENTS.agentk.md

# PreToolUse guard: edits to the team's agent files are refused before they run.
guard() {  # guard <repo> <agent> <hook JSON>: deny, or pass when nothing printed
  out=$(cd "$1" && printf '%s' "$3" | sh .agents/kit/pre-edit.sh "$2" 2>&1)
  case "$out" in *'"deny"'*) echo deny ;; "") echo pass ;; *) echo "odd: $out" ;; esac
}
expect_guard() {  # expect_guard <name> <deny|pass> <repo> <agent> <hook JSON>
  got=$(guard "$3" "$4" "$5"); [ "$got" = "$2" ] && ok "$1" || bad "$1" "expected $2, got $got"
}
expect_guard "pre-edit: Claude edit of the team AGENTS.md is refused" deny "$B" claude "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$(native "$B")/AGENTS.md\"}}"
expect_guard "pre-edit: Claude write of a nested team AGENTS.md is refused" deny "$B" claude '{"tool_name":"Write","tool_input":{"file_path":"svc/api/AGENTS.md"}}'
expect_guard "pre-edit: Claude edit of code passes" pass "$B" claude '{"tool_name":"Edit","tool_input":{"file_path":"svc/api/app.py"}}'
expect_guard "pre-edit: Claude edit of your own map passes" pass "$B" claude '{"tool_name":"Edit","tool_input":{"file_path":"AGENTS.agentk.md"}}'
expect_guard "pre-edit: an untracked GEMINI.md passes" pass "$B" claude '{"tool_name":"Write","tool_input":{"file_path":"GEMINI.md"}}'
expect_guard "pre-edit: a shell append to CLAUDE.md is refused" deny "$B" claude '{"tool_name":"Bash","tool_input":{"command":"echo x >> CLAUDE.md"}}'
expect_guard "pre-edit: a shell read of AGENTS.md passes" pass "$B" claude '{"tool_name":"Bash","tool_input":{"command":"cat AGENTS.md 2>/dev/null | head"}}'
expect_guard "pre-edit: Codex apply_patch on AGENTS.md is refused" deny "$B" codex '{"tool_name":"apply_patch","tool_input":{"command":"*** Begin Patch\n*** Update File: AGENTS.md\n@@\n-a\n+b\n*** End Patch"}}'
expect_guard "pre-edit: Codex shell sed -i on CLAUDE.md is refused" deny "$B" codex '{"tool_name":"shell","tool_input":{"command":["bash","-lc","sed -i s/a/b/ CLAUDE.md"]}}'
expect_guard "pre-edit: Antigravity write_to_file on AGENTS.md is refused" deny "$B" agy '{"toolCall":{"id":"1","name":"write_to_file","args":{"TargetFile":"AGENTS.md"}}}'
expect_guard "pre-edit: Antigravity rm of CLAUDE.md is refused" deny "$B" agy '{"toolCall":{"name":"run_command","args":{"CommandLine":"rm CLAUDE.md"}}}'
expect_guard "pre-edit: Antigravity: the user's own words never trigger it" pass "$B" agy '{"toolCall":{"name":"run_command","args":{"CommandLine":"ls"}},"lastUserInput":"echo x > AGENTS.md"}'
expect_guard "pre-edit: empty input passes" pass "$B" claude ''
expect_guard "pre-edit: own-mode repos are not guarded" pass "$WORK/go" claude '{"tool_name":"Edit","tool_input":{"file_path":"AGENTS.md"}}'
out=$(cd "$B" && printf '%s' '{"toolCall":{"name":"write_to_file","args":{"TargetFile":"AGENTS.md"}}}' | sh .agents/kit/agy-hook.sh pre-tool)
printf '%s' "$out" | grep -q '"decision": "deny"' && ok "pre-edit: agy-hook.sh pre-tool passes the refusal on" || bad "pre-edit: agy-hook.sh pre-tool passes the refusal on" "$out"
grep -q 'kit/pre-edit.sh' "$B/.claude/settings.local.json" && grep -q 'pre-tool' "$B/.agents/hooks.json" &&
  ok "pre-edit: beside install wires Claude and Antigravity" || bad "pre-edit: beside install wires Claude and Antigravity"

edit 's/^SHARE=.*/SHARE="agent"/' "$B/.agents/agent-kit.conf"
expect_fail "beside: a shared mode is refused" "$B" "MAPS=beside keeps your setup on this computer"
edit 's/^SHARE=.*/SHARE="none"/' "$B/.agents/agent-kit.conf"

mkdir -p "$B/svc/lib"; printf '# lib, mine\n' > "$B/svc/lib/AGENTS.agentk.md"; echo "team override" > "$B/svc/lib/AGENTS.override.md"
git -C "$B" add -f svc/lib/AGENTS.override.md; git -C "$B" commit -q --no-verify -m "team override" >/dev/null 2>&1
out=$(cd "$B" && sh .agents/kit/wire.sh --plan); (cd "$B" && sh .agents/kit/wire.sh --quiet)
printf '%s' "$out" | grep -q "skip .*svc/lib/AGENTS.override.md" && [ "$(cat "$B/svc/lib/AGENTS.override.md")" = "team override" ] &&
  ok "beside: a tracked AGENTS.override.md is never written" || bad "beside: a tracked AGENTS.override.md is never written" "$out"
expect_pass "beside: a team's tracked override is not a leak" "$B"
git -C "$B" reset -q --hard HEAD~1; rm -rf "$B/svc/lib"; (cd "$B" && sh .agents/kit/wire.sh --quiet)

NL="$TR/nolinks"; git clone -q "$TR/remote.git" "$NL" 2>/dev/null; rm -rf "$NL/.claude"; git_quiet -C "$NL" commit --no-verify -qam "no skills"
PATH="$WORK/nolinks:$PATH" sh "$KIT/install.sh" --maps beside "$NL" > /dev/null 2>&1
[ -f "$NL/.claude/skills/lineage/.agent-kit" ] && [ -z "$(git -C "$NL" status --porcelain)" ] &&
  ok "beside without symlinks: marked skill copies, nothing to commit" || bad "beside without symlinks: marked skill copies, nothing to commit" "$(git -C "$NL" status --porcelain)"

edit 's/^AGENTS_USED=.*/AGENTS_USED="claude codex gemini"/' "$B/.agents/agent-kit.conf"; mkdir -p "$WORK/ghome"
HOME="$WORK/ghome" sh -c "cd '$B' && sh .agents/kit/wire.sh --plan" | grep -q "gemini  todo" && ok "beside: Gemini setting is offered" || bad "beside: Gemini setting is offered"
mkdir -p "$B/.gemini"; echo '{"context": {"fileName": ["AGENTS.md"]}}' > "$B/.gemini/settings.json"; git -C "$B" add -f .gemini/settings.json
HOME="$WORK/ghome" sh -c "cd '$B' && sh .agents/kit/wire.sh --plan" | grep -q "gemini  limit" && ok "beside: a team Gemini setting is reported as a limit" || bad "beside: a team Gemini setting is reported as a limit"
git -C "$B" rm -q --cached .gemini/settings.json; rm -rf "$B/.gemini"
edit 's/^AGENTS_USED=.*/AGENTS_USED="claude codex cursor"/' "$B/.agents/agent-kit.conf"
(cd "$B" && sh .agents/kit/wire.sh >/dev/null 2>&1)
MDC="$B/.cursor/rules/agent-kit.mdc"
grep -q '^alwaysApply: true$' "$MDC" && grep -q '@AGENTS.agentk.md$' "$MDC" &&
  grep -q "agent-kit $(cat "$KIT/VERSION") · repo: $(basename "$B") · level: repo · map: AGENTS.agentk.md (with the team's AGENTS.md)" "$MDC" &&
  [ -z "$(git -C "$B" status --porcelain)" ] &&
  ok "beside: the local Cursor rule loads my root map and asks for the session line; nothing to commit" || bad "beside: the local Cursor rule loads my root map and asks for the session line; nothing to commit" "$(cat "$MDC"; git -C "$B" status --porcelain)"
edit 's/^AGENTS_USED=.*/AGENTS_USED="claude codex"/' "$B/.agents/agent-kit.conf"

mkdir -p "$B/cmd"; hook "$B" "$WORK/read.jsonl" t1 --baseline
echo "edit" >> "$B/AGENTS.md"
hook "$B" "$WORK/bash.jsonl" t1 | grep -q 'belong to the team' && ok "beside: the Stop hook asks once when the team's AGENTS.md is edited" || bad "beside: the Stop hook asks once when the team's AGENTS.md is edited"
git -C "$B" checkout -q -- AGENTS.md

out=$(cd "$B" && sh .agents/kit/stale.sh since HEAD~1)
printf '%s' "$out" | grep -q "^svc/api/AGENTS.agentk.md	.*svc/api/AGENTS.md (team rules)" &&
  ok "beside: stale.sh flags your map when the team's file there changed" || bad "beside: stale.sh flags your map when the team's file there changed" "$out"

(cd "$B" && sh .agents/kit/wire.sh --remove >/dev/null)
[ ! -e "$B/svc/api/CLAUDE.local.md" ] && [ ! -e "$B/svc/api/AGENTS.override.md" ] && [ "$(cat "$B/CLAUDE.local.md")" = "My own note." ] &&
  [ -f "$B/svc/api/AGENTS.agentk.md" ] && [ "$before" != "" ] &&
  ok "beside: --remove deletes only what the kit made" || bad "beside: --remove deletes only what the kit made"

out=$(cd "$B" && sh .agents/kit/task.sh new probe) && git -C "$B" check-ignore -q "$B/$out" &&
  [ -z "$(git -C "$B" status --porcelain)" ] && (cd "$B" && sh .agents/kit/task.sh close probe >/dev/null) &&
  ok "task files stay local in a team repo (beside mode)" || bad "task files stay local in a team repo (beside mode)" "$(git -C "$B" status --porcelain)"

(cd "$B" && sh .agents/kit/todo.sh add task probe >/dev/null) && git -C "$B" check-ignore -q "$B/TODO.agentk.md" &&
  [ -z "$(git -C "$B" status --porcelain)" ] && rm -f "$B/TODO.agentk.md" &&
  ok "the todo list stays local in a team repo (beside mode)" || bad "the todo list stays local in a team repo (beside mode)" "$(git -C "$B" status --porcelain)"
out=$(cd "$B" && printf '{"conversationId": "agyB", "workspacePaths": ["%s"]}' "$(native "$B")" | sh .agents/kit/agy-hook.sh session-start)
printf '%s' "$out" | grep -q 'your map here is AGENTS.agentk.md' &&
  ok "Antigravity session start in a team repo points to your map" || bad "Antigravity session start in a team repo points to your map" "$out"
[ -f "$B/.agents/hooks.json" ] && git -C "$B" check-ignore -q "$B/.agents/hooks.json" &&
  ok "Antigravity hooks stay local in a team repo (beside mode)" || bad "Antigravity hooks stay local in a team repo (beside mode)"

WS="$WORK/ws"
git init -q "$WS/front" && git init -q "$WS/back"
# Standalone pod-add inside a single repo (including beside team-repo cleanliness).
out=$(cd "$B" && sh .agents/skills/pod-add/pod.sh add "$WS/front" "$WS/back" 2>&1)
[ -f "$B/.git/agent-kit/pod-repos" ] && [ -f "$B/.claude/settings.local.json" ] &&
  [ -z "$(git -C "$B" status --porcelain)" ] &&
  (cd "$B" && sh .agents/skills/pod-add/pod.sh open --dry-run agy) | grep -q '^agy --add-dir .*/ws/front --add-dir .*/ws/back$' &&
  ok "pod-add: standalone repo mounts sibling repos zero-copy and keeps beside repo clean" ||
  bad "pod-add: standalone repo mounts sibling repos zero-copy and keeps beside repo clean" "$out / $(git -C "$B" status --porcelain)"
(cd "$B" && sh .agents/skills/pod-add/pod.sh drop back > /dev/null && sh .agents/skills/pod-add/pod.sh drop front > /dev/null)
[ ! -f "$B/.git/agent-kit/pod-repos" ] && ok "pod-drop: cleans pod-repos when empty" || bad "pod-drop: cleans pod-repos when empty"

# --- Beside mode while setup is not finished (no AGENTS.agentk.md yet) ---------
F="$TR/fresh"; git clone -q "$TR/remote.git" "$F" 2>/dev/null; mkdir -p "$F/cmd"
sh "$KIT/install.sh" --maps beside "$F" > /dev/null 2>&1
hook "$F" "$WORK/read.jsonl" f1 --baseline
echo 'y = 2' >> "$F/svc/api/app.py"; out=$(hook "$F" "$WORK/bash.jsonl" f1)
printf '%s' "$out" | grep -q '"systemMessage": "agent-kit setup is not finished: the root map AGENTS.agentk.md' &&
  ! printf '%s' "$out" | grep -q '"decision"' &&
  ok "beside setup pending: a missing AGENTS.agentk.md does not block the stop" ||
  bad "beside setup pending: a missing AGENTS.agentk.md does not block the stop" "$out"
expect_fail "beside setup pending: check.sh run by hand stays strict" "$F" "AGENTS.agentk.md is missing at the repo root"
printf '# fresh\n\nMy notes.\n' > "$F/AGENTS.agentk.md"; hook "$F" "$WORK/read.jsonl" f2 --baseline
rm "$F/AGENTS.agentk.md"; echo 'z = 3' >> "$F/svc/api/app.py"; out=$(hook "$F" "$WORK/bash.jsonl" f2)
printf '%s' "$out" | grep -q '"block"' && printf '%s' "$out" | grep -q 'AGENTS.agentk.md is missing at the repo root' &&
  [ "$(git -C "$F" status --porcelain)" = " M svc/api/app.py" ] &&
  ok "beside setup done: a missing map blocks again; the marker stays out of git" ||
  bad "beside setup done: a missing map blocks again; the marker stays out of git" "$out $(git -C "$F" status --porcelain)"
grep -q 'kit/pre-edit.sh' "$F/.claude/settings.local.json" && [ ! -e "$F/.claude/settings.json" ] &&
  ok "beside: a fresh install registers the Claude PreToolUse guard locally" ||
  bad "beside: a fresh install registers the Claude PreToolUse guard locally"
# A turn that blocks on a team file still shows the once-per-session setup notice.
F2="$TR/fresh2"; git clone -q "$TR/remote.git" "$F2" 2>/dev/null; mkdir -p "$F2/cmd"
sh "$KIT/install.sh" --maps beside "$F2" > /dev/null 2>&1
hook "$F2" "$WORK/read.jsonl" g1 --baseline
echo 'more' >> "$F2/CLAUDE.md"; out=$(hook "$F2" "$WORK/bash.jsonl" g1)
printf '%s' "$out" | grep -q '"decision": "block"' &&
  printf '%s' "$out" | grep -q '"systemMessage": "agent-kit setup is not finished: the root map AGENTS.agentk.md' &&
  ok "beside setup pending: a team-file block still carries the setup notice" ||
  bad "beside setup pending: a team-file block still carries the setup notice" "$out"
# install.sh reads a CRLF agent-kit.conf as beside, like the hooks do (lib.sh).
sed 's/$/\r/' "$F2/.agents/agent-kit.conf" > "$F2/conf.tmp" && mv "$F2/conf.tmp" "$F2/.agents/agent-kit.conf"
out=$(sh "$KIT/install.sh" "$F2" 2>&1)
grep -q 'kit/pre-edit.sh' "$F2/.claude/settings.local.json" && [ "$(git -C "$F2" status --porcelain)" = " M CLAUDE.md" ] &&
  ok "beside upgrade: a CRLF agent-kit.conf keeps beside mode and the PreToolUse guard" ||
  bad "beside upgrade: a CRLF agent-kit.conf keeps beside mode and the PreToolUse guard" "$out $(git -C "$F2" status --porcelain)"

# A team-owned local settings file must not be rewritten by the warning migration.
F3="$TR/tracked-settings"; git clone -q "$TR/remote.git" "$F3" 2>/dev/null
mkdir -p "$F3/.claude"
python3 - "$KIT/templates/config/claude-settings.json" "$F3/.claude/settings.local.json" <<'PY'
import json, pathlib, sys
source, target = map(pathlib.Path, sys.argv[1:])
settings = json.loads(source.read_text())
settings['hooks'].pop('PostToolUse')
target.write_text(json.dumps(settings, indent=2) + '\n')
PY
git_quiet -C "$F3" add -f .claude/settings.local.json; git_quiet -C "$F3" commit -m settings
before=$(cksum < "$F3/.claude/settings.local.json")
out=$(sh "$KIT/install.sh" --maps beside "$F3" 2>&1)
[ "$before" = "$(cksum < "$F3/.claude/settings.local.json")" ] &&
  printf '%s' "$out" | grep -q 'tracked.*settings.local.json' &&
  ok "beside: scope warning migration preserves tracked local settings" || bad "beside: scope warning migration preserves tracked local settings" "$out"

# Comments after config values must not make an upgrade forget that this is a team repo.
CB="$TR/commented"; git clone -q "$TR/remote.git" "$CB" 2>/dev/null
sh "$KIT/install.sh" --maps beside "$CB" >/dev/null 2>&1
edit 's/^MAPS="beside".*/MAPS="beside" # team repo/; s/^SHARE="none".*/SHARE="none" # local/' "$CB/.agents/agent-kit.conf"
out=$(sh "$KIT/install.sh" "$CB" 2>&1)
grep -q '^MAPS="beside" # team repo' "$CB/.agents/agent-kit.conf" && [ -z "$(git -C "$CB" status --porcelain)" ] &&
  ok "beside: an upgrade reads config values followed by comments and stays local" ||
  bad "beside: an upgrade reads config values followed by comments and stays local" "$(git -C "$CB" status --porcelain; printf '%s' "$out")"

# A missing quote is still a team repo; a value nobody can read stops the install.
edit 's/^MAPS=.*/MAPS="beside/; s/^SHARE=.*/SHARE="none/' "$CB/.agents/agent-kit.conf"
sh "$KIT/install.sh" "$CB" >/dev/null 2>&1
[ -z "$(git -C "$CB" status --porcelain)" ] && [ ! -e "$CB/.codex" ] && missing_quote=kept || missing_quote=lost
edit 's/^MAPS=.*/MAPS="beside" oops/' "$CB/.agents/agent-kit.conf"
if out=$(sh "$KIT/install.sh" "$CB" 2>&1); then stopped=no; else stopped=yes; fi
[ "$missing_quote" = kept ] && [ "$stopped" = yes ] && printf '%s' "$out" | grep -q 'fix: write it as MAPS="value"' &&
  ok "beside: a missing quote keeps the mode, and an unreadable MAPS stops the install with its fix" ||
  bad "beside: a missing quote keeps the mode, and an unreadable MAPS stops the install with its fix" "$missing_quote / $out"

# pod-add from a copied .claude/skills (no symlinks) still finds the kit's map.
PC=$(variant pod_copy); PS=$(variant pod_sibling)
edit 's/^MAPS=.*/MAPS="beside"/' "$PS/.agents/agent-kit.conf"; echo '# mine' > "$PS/AGENTS.agentk.md"
rm -rf "$PC/.claude/skills"; mkdir -p "$PC/.claude"; cp -R "$PC/.agents/skills" "$PC/.claude/skills"
out=$(cd "$PC" && sh .claude/skills/pod-add/pod.sh add "$PS" 2>&1; sh .claude/skills/pod-add/pod.sh list 2>&1)
printf '%s' "$out" | grep -q 'pod_sibling/AGENTS.agentk.md' &&
  ok "pod-add: a copied skills folder still finds a team repo's kit map" ||
  bad "pod-add: a copied skills folder still finds a team repo's kit map" "$out"
