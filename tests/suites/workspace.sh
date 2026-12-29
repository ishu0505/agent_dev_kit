python=$(command -v python3 || command -v python) || exit 1
mkdir "$WORK/norepo"

# --- A workspace root keeps the skills its owner wrote or edited -----------------
OWN="$WORK/own_skills_ws"; mkdir -p "$OWN/.agents/skills/write-doc"
own_ws() { (cd "$OWN" && AGENT_KIT_STATE="$WORK/.ak-own" sh "$KIT/templates/workspace/workspace.sh" "$@" 2>&1); }  # own_ws <command>
echo MINE > "$OWN/.agents/skills/write-doc/SKILL.md"; echo house > "$OWN/.agents/skills/write-doc/house.txt"
own_init=$(own_ws init)
echo "- my step" >> "$OWN/.agents/skills/todo/SKILL.md"
own_up=$(own_ws upgrade)
grep -qx MINE "$OWN/.agents/skills/write-doc/SKILL.md" && [ -f "$OWN/.agents/skills/write-doc/house.txt" ] &&
  grep -q 'my step' "$OWN/.agents/skills/todo/SKILL.md" &&
  printf '%s' "$own_init" | grep -q 'NOTE kept .agents/skills/write-doc' &&
  printf '%s' "$own_up" | grep -q 'NOTE kept .agents/skills/write-doc' &&
  printf '%s' "$own_up" | grep -q 'NOTE kept .agents/skills/todo' &&
  ok "workspace: init and upgrade keep a skill the owner wrote or edited, and say so" ||
  bad "workspace: init and upgrade keep a skill the owner wrote or edited, and say so" "$own_init / $own_up"
# A workspace from a kit that recorded nothing: old copies are replaced, but saved.
rm "$OWN/.agent-workspace/kit/skills.sum"; echo 0.26.10 > "$OWN/.agent-workspace/kit/VERSION"
old_up=$(own_ws upgrade); again_up=$(own_ws upgrade)
grep -qx MINE "$OWN/.agents/skills/write-doc/SKILL.md" &&
  ! grep -q 'my step' "$OWN/.agents/skills/todo/SKILL.md" &&
  grep -q 'my step' "$OWN/.agent-workspace/replaced-skills/0.26.10/todo/SKILL.md" &&
  grep -q '^todo [0-9]' "$OWN/.agent-workspace/kit/skills.sum" && ! printf '%s' "$again_up" | grep -q 'saved the old' &&
  ok "workspace: the first recorded upgrade saves what it replaces, and keeps a skill older kits never had" ||
  bad "workspace: the first recorded upgrade saves what it replaces, and keeps a skill older kits never had" "$old_up"
# A newer kit replaces an unedited copy without a backup.
echo "old kit text" > "$OWN/.agents/skills/todo/SKILL.md"
old_todo_sum=$(. "$KIT/templates/kit/lib.sh" && skill_sum "$OWN/.agents/skills/todo")
sed "s/^todo .*/todo $old_todo_sum/" "$OWN/.agent-workspace/kit/skills.sum" > "$WORK/sums" && cp "$WORK/sums" "$OWN/.agent-workspace/kit/skills.sum"
plain_up=$(own_ws upgrade)
grep -q '^name: todo' "$OWN/.agents/skills/todo/SKILL.md" && ! printf '%s' "$plain_up" | grep -q 'skills/todo' &&
  ok "workspace: an unedited skill takes the new version" || bad "workspace: an unedited skill takes the new version" "$plain_up"

# A stopped upgrade: nothing the owner wrote is lost, and the next run repairs the rest.
STOP="$WORK/stopped_ws"; mkdir -p "$STOP" "$WORK/badcp"
stop_ws() { (cd "$STOP" && AGENT_KIT_STATE="$WORK/.ak-stop" sh "$KIT/templates/workspace/workspace.sh" "$@" 2>&1); }  # stop_ws <command>
stop_first=$(stop_ws init)
rm "$STOP/.agent-workspace/kit/skills.sum"; echo 0.26.10 > "$STOP/.agent-workspace/kit/VERSION"
echo "- my step" >> "$STOP/.agents/skills/todo/SKILL.md"
real_cp=$(command -v cp)
cat > "$WORK/badcp/cp" <<EOF
#!/bin/sh
case "\$*" in
  *skills/use-adkit*new-skill.tmp) mkdir -p .agent-workspace/new-skill.tmp; echo partial > .agent-workspace/new-skill.tmp/SKILL.md; exit 1 ;;
esac
exec "$real_cp" "\$@"
EOF
chmod +x "$WORK/badcp/cp"
echo "old kit text" >> "$STOP/.agents/skills/use-adkit/SKILL.md"
if (PATH="$WORK/badcp:$PATH"; export PATH; stop_ws upgrade > "$WORK/stopped.log"); then stop_rc=0; else stop_rc=1; fi
stop_version=$(cat "$STOP/.agent-workspace/kit/VERSION")
stop_again=$(stop_ws upgrade)
[ "$stop_rc" = 1 ] && [ "$stop_version" = 0.26.10 ] &&
  [ "$(grep -rl 'my step' "$STOP/.agent-workspace/replaced-skills" | wc -l | tr -d ' ')" = 1 ] &&
  [ "$(cksum < "$STOP/.agents/skills/use-adkit/SKILL.md")" = "$(cksum < "$KIT/templates/skills/use-adkit/SKILL.md")" ] &&
  ! printf '%s' "$stop_again" | grep -q 'NOTE kept' &&
  ok "workspace: a stopped upgrade loses nothing, and the next run finishes it" ||
  bad "workspace: a stopped upgrade loses nothing, and the next run finishes it" "rc=$stop_rc version=$stop_version / $(cat "$WORK/stopped.log") / $stop_again"

# Files, links and .claude/skills copies that the owner made are kept or saved too.
ODD="$WORK/odd_ws"; mkdir -p "$ODD/.agents/skills" "$ODD/.claude/skills"
odd_ws() { (cd "$ODD" && AGENT_KIT_STATE="$WORK/.ak-odd" sh "$KIT/templates/workspace/workspace.sh" "$@" 2>&1); }  # odd_ws <command>
echo "my notes" > "$ODD/.agents/skills/write-doc"
odd_init=$(odd_ws init)
echo "claude edit" >> "$ODD/.claude/skills/todo/SKILL.md"
odd_up=$(odd_ws upgrade)
grep -qx 'my notes' "$ODD/.agents/skills/write-doc" && ! printf '%s' "$odd_init" | grep -q 'No such file' &&
  grep -rq 'claude edit' "$ODD/.agent-workspace/replaced-skills" && ! grep -q 'claude edit' "$ODD/.claude/skills/todo/SKILL.md" &&
  ok "workspace: a file at a skill's path is kept, and an edited .claude/skills copy is saved" ||
  bad "workspace: a file at a skill's path is kept, and an edited .claude/skills copy is saved" "$odd_init / $odd_up"
if ln -s ../../../notes.md "$ODD/.agents/skills/todo/notes.md" 2>/dev/null && [ -L "$ODD/.agents/skills/todo/notes.md" ]; then
  plain_todo=$(. "$KIT/templates/kit/lib.sh" && skill_sum "$KIT/templates/skills/todo")
  linked_todo=$(. "$KIT/templates/kit/lib.sh" && skill_sum "$ODD/.agents/skills/todo")
  odd_link=$(odd_ws upgrade)
  [ "$plain_todo" != "$linked_todo" ] && [ -L "$ODD/.agents/skills/todo/notes.md" ] && printf '%s' "$odd_link" | grep -q 'NOTE kept .agents/skills/todo' &&
    ok "workspace: a link added to a kit skill counts as an edit" || bad "workspace: a link added to a kit skill counts as an edit" "$odd_link"
fi

# --- Multi-repo workspaces ------------------------------------------------------
export AGENT_KIT_STATE="$WORK/kit-state"
WS="$WORK/ws"; mkdir -p "$WS"
for r in front back legacy; do
  git init -q "$WS/$r"; echo 'x = 1' > "$WS/$r/app.py"; git_quiet -C "$WS/$r" add -A; git_quiet -C "$WS/$r" commit -m init
done
sh "$KIT/install.sh" "$WS/front" > /dev/null 2>&1
printf '# front\n\nThe web app.\n' > "$WS/front/AGENTS.md"; echo "@AGENTS.md" > "$WS/front/CLAUDE.md"
mkdir -p "$WS/front/src/api"; echo 'y = 1' > "$WS/front/src/api/client.py"
git_quiet -C "$WS/front" add -A; git_quiet -C "$WS/front" commit --no-verify -m kit
legacy_sum=$(cd "$WS/legacy" && git status --porcelain | cksum)
out=$(cd "$WS" && sh "$KIT/templates/workspace/workspace.sh" init --name shop 2>&1)
[ -f "$WS/WORKSPACE.agentk.md" ] && grep -q '@WORKSPACE.agentk.md' "$WS/CLAUDE.md" && grep -q '/ws$' "$AGENT_KIT_STATE/workspaces" &&
  printf '%s' "$out" | grep -q 'Waiting for an answer about the kit: back legacy' &&
  ok "workspace: init writes the map and pointers, registers, and lists repos without an answer" || bad "workspace: init writes the map and pointers, registers, and lists repos without an answer" "$out"
[ -f "$WS/.agents/skills/pod-add/SKILL.md" ] && [ -f "$WS/.agents/skills/orca-pod/SKILL.md" ] &&
  [ -f "$WS/.agents/skills/contract-map/SKILL.md" ] && [ -f "$WS/.agents/skills/orca/SKILL.md" ] &&
  [ -f "$WS/.claude/skills/pod-add/SKILL.md" ] && [ -f "$WS/.agent-workspace/kit/explain-standard.agentk.md" ] &&
  (cd "$WS" && sh .agents/skills/pod-add/pod.sh list) | grep -q '^front	front	kit$' &&
  (cd "$WS" && sh .agents/skills/orca-pod/status.sh) | grep -q '^missing	\.agent-workspace/orca/index\.html	' &&
  ok "workspace: init installs workspace-level skills (.agents/skills + .claude/skills) and standards" ||
  bad "workspace: init installs workspace-level skills (.agents/skills + .claude/skills) and standards" "$out"
grep -q 'Running skills from this workspace' "$WS/WORKSPACE.agentk.md" &&
  grep -q '^## System flow$' "$WS/WORKSPACE.agentk.md" &&
  grep -q '^## Task routing$' "$WS/WORKSPACE.agentk.md" &&
  grep -q '^## Lookalikes$' "$WS/WORKSPACE.agentk.md" &&
  grep -q 'Route first, lazy-load second' "$WS/WORKSPACE.agentk.md" &&
  (cd "$WS" && printf '{}' | sh .agent-workspace/kit/ws-hook.sh session-start) | grep -q 'Route single-repo skills using the repo aliases' &&
  (cd "$WS" && printf '{}' | sh .agent-workspace/kit/ws-hook.sh session-start) | grep -q 'check Task routing and System flow in WORKSPACE.agentk.md' &&
  ok "workspace: map and session-start hook include routing sections and prompt-driven repo routing" ||
  bad "workspace: map and session-start hook include routing sections and prompt-driven repo routing" "$(cat "$WS/WORKSPACE.agentk.md")"
cp "$WS/WORKSPACE.agentk.md" "$WS/WORKSPACE.bak"
grep -v '^## Task routing$' "$WS/WORKSPACE.bak" > "$WS/WORKSPACE.agentk.md"
upgrade_out=$(cd "$WS" && sh "$KIT/templates/workspace/workspace.sh" init --name shop 2>&1)
printf '%s\n' "$upgrade_out" | grep -q 'NOTE WORKSPACE.agentk.md is from an earlier kit' &&
  ! grep -q '^## Task routing$' "$WS/WORKSPACE.agentk.md" &&
  ok "workspace: upgrade preserves older WORKSPACE.agentk.md and notes new routing sections" ||
  bad "workspace: upgrade preserves older WORKSPACE.agentk.md and notes new routing sections" "$upgrade_out"
mv "$WS/WORKSPACE.bak" "$WS/WORKSPACE.agentk.md"
grep -q '| `front/` | _say what it is_ | kit .*, own | `front/AGENTS.md` |' "$WS/WORKSPACE.agentk.md" &&
  ok "workspace: the repo table names each repo's kit and map" || bad "workspace: the repo table names each repo's kit and map" "$(cat "$WS/WORKSPACE.agentk.md")"
sed 's/| `back\/` | _say what it is_ |/| `back\/` | The API |/' "$WS/WORKSPACE.agentk.md" > "$WS/m.tmp" && mv "$WS/m.tmp" "$WS/WORKSPACE.agentk.md"
(cd "$WS" && sh .agent-workspace/kit/workspace.sh decline legacy > /dev/null)
grep -q '| `back/` | The API |' "$WS/WORKSPACE.agentk.md" && grep -q '| `legacy/` | _say what it is_ | declined |' "$WS/WORKSPACE.agentk.md" &&
  ok "workspace: a refresh keeps the Role people wrote" || bad "workspace: a refresh keeps the Role people wrote" "$(cat "$WS/WORKSPACE.agentk.md")"
[ -f "$WS/legacy/.git/agent-kit/declined" ] && [ "$(cd "$WS/legacy" && git status --porcelain | cksum)" = "$legacy_sum" ] &&
  ok "workspace: never installing writes only inside .git" || bad "workspace: never installing writes only inside .git"

(cd "$WS/front" && sh .agents/kit/wire.sh > /dev/null)
grep -q '\.\./WORKSPACE.agentk.md' "$WS/front/AGENTS.override.md" && grep -q 'The web app' "$WS/front/AGENTS.override.md" &&
  [ -z "$(git -C "$WS/front" status --porcelain -- AGENTS.override.md)" ] &&
  ok "workspace: Codex gets a local override with the workspace pointer (own mode)" || bad "workspace: Codex gets a local override with the workspace pointer (own mode)"

WS2="$WORK/ws2"; mkdir -p "$WS2"
(cd "$WS2" && sh "$KIT/templates/workspace/workspace.sh" init > /dev/null 2>&1)
out=$(cd "$WS2" && sh .agent-workspace/kit/workspace.sh add "$WS/back" 2>&1)
[ ! -e "$WS2/back" ] && grep -q '^REPOS="back=' "$WS2/.agent-workspace/workspace.conf" &&
  "$python" -c 'import json, sys; d = json.load(open(sys.argv[1])); assert len(d["permissions"]["additionalDirectories"]) == 1' "$WS2/.claude/settings.local.json" &&
  "$python" -c 'import json, sys; d = json.load(open(sys.argv[1])); assert any(f.get("name") == "back" for f in d["folders"])' "$WS2/ws2.code-workspace" &&
  printf '%s' "$out" | grep -q 'also in' &&
  ok "workspace: add links a local repo zero-copy by default, writes mounts, and names the other workspace" ||
  bad "workspace: add links a local repo zero-copy by default, writes mounts, and names the other workspace" "$out"
[ "$(cd "$WS/back" && sh "$WS/.agent-workspace/kit/workspace.sh" where | wc -l | tr -d ' ')" = 2 ] &&
  ok "workspace: where lists both physical and zero-copy linked workspaces" || bad "workspace: where lists both physical and zero-copy linked workspaces" "$(cd "$WS/back" && sh "$WS/.agent-workspace/kit/workspace.sh" where)"
open_cmd=$(cd "$WS2" && sh .agent-workspace/kit/workspace.sh open --dry-run codex)
printf '%s' "$open_cmd" | grep -q '^codex --add-dir .*/ws/back$' &&
  ok "workspace: open --dry-run passes --add-dir for linked repos" || bad "workspace: open --dry-run passes --add-dir for linked repos" "$open_cmd"
WS3="$WORK/ws3"; mkdir -p "$WS3"
(cd "$WS3" && sh "$KIT/templates/workspace/workspace.sh" init > /dev/null 2>&1)
(cd "$WS3" && sh .agent-workspace/kit/workspace.sh add --worktree "$WS/front" > /dev/null 2>&1)
[ -f "$WS3/front/.git" ] &&
  ok "workspace: add --worktree still creates a git worktree when requested" || bad "workspace: add --worktree still creates a git worktree when requested"
linked_warning=$(cd "$WS2" && printf '{"tool_input":{"workdir":"%s"}}' "$(native "$WS/back")" | sh .agent-workspace/kit/scope-warning.sh --scope-warning)
[ -z "$linked_warning" ] && ok "scope warning accepts registered linked repo" || bad "scope warning accepts registered linked repo" "$linked_warning"
(cd "$WS2" && sh .agent-workspace/kit/workspace.sh drop back > /dev/null)
! grep -q 'back=' "$WS2/.agent-workspace/workspace.conf" && [ -d "$WS/back/.git" ] &&
  ok "workspace: drop unlinks a repo without touching its folder on disk" || bad "workspace: drop unlinks a repo without touching its folder on disk"
git init -q "$WORK/elsewhere"; ln -s "$WORK/elsewhere" "$WS2/linked" 2>/dev/null
if [ -L "$WS2/linked" ]; then
  (cd "$WS2" && sh .agent-workspace/kit/workspace.sh scan) | grep -q 'linked .*symlink: not supported' &&
    ok "workspace: a symlinked repo is reported with its fix" || bad "workspace: a symlinked repo is reported with its fix"
fi
mkdir -p "$WS2/copied"; git init -q "$WS2/copied"
(cd "$WS2" && sh .agent-workspace/kit/workspace.sh repos) | grep -q "^copied	none" &&
  ok "workspace: a repo dropped in by hand is found" || bad "workspace: a repo dropped in by hand is found"

# Workspace batch commands: upgrade, check, install (all vs specific repos).
echo "0.1.0" > "$WS/front/.agents/kit/VERSION"
up_out=$(cd "$WS" && sh .agent-workspace/kit/workspace.sh upgrade 2>&1)
kit_ver=$(tr -d '\r\n' < "$KIT/VERSION")
printf '%s\n' "$up_out" | grep -q "upgraded    front (0.1.0 -> $kit_ver)" &&
  printf '%s\n' "$up_out" | grep -q "waiting     back (" &&
  printf '%s\n' "$up_out" | grep -q "skipped     legacy (declined)" &&
  [ ! -f "$WS/back/.agents/kit/VERSION" ] &&
  ok "workspace: upgrade refreshes kit repos, skips declined, and leaves none waiting" ||
  bad "workspace: upgrade refreshes kit repos, skips declined, and leaves none waiting" "$up_out"

echo "0.1.0" > "$WS/front/.agents/kit/VERSION"
up_one=$(cd "$WS" && sh .agent-workspace/kit/workspace.sh upgrade front 2>&1)
printf '%s\n' "$up_one" | grep -q "upgraded    front (0.1.0 -> $kit_ver)" &&
  ! printf '%s\n' "$up_one" | grep -q "waiting     back" &&
  ! (cd "$WS" && sh .agent-workspace/kit/workspace.sh upgrade nope 2>&1 | grep -q '^  upgraded') &&
  (cd "$WS" && sh .agent-workspace/kit/workspace.sh upgrade nope 2>&1) | grep -q 'unknown repo: nope' &&
  ok "workspace: upgrade <alias> targets only named repos and rejects unknown aliases" ||
  bad "workspace: upgrade <alias> targets only named repos and rejects unknown aliases" "$up_one"

chk_out=$(cd "$WS" && sh .agent-workspace/kit/workspace.sh check 2>&1)
printf '%s\n' "$chk_out" | grep -q "ok    front" &&
  printf '%s\n' "$chk_out" | grep -q "skip  back (no kit)" &&
  printf '%s\n' "$chk_out" | grep -q "skip  legacy (no kit)" &&
  ok "workspace: check runs check.sh across kit repos and skips repos without kit" ||
  bad "workspace: check runs check.sh across kit repos and skips repos without kit" "$chk_out"

printf '\n- `missing/nope.txt`\n' >> "$WS/front/AGENTS.md"
if fail_out=$(cd "$WS" && sh .agent-workspace/kit/workspace.sh check front 2>&1); then
  bad "workspace: check exits non-zero when a targeted repo fails" "$fail_out"
else
  printf '%s\n' "$fail_out" | grep -q "FAIL  front" &&
    ok "workspace: check exits non-zero and reports FAIL when a targeted repo fails" ||
    bad "workspace: check exits non-zero and reports FAIL when a targeted repo fails" "$fail_out"
fi
git -C "$WS/front" checkout -- AGENTS.md

inst_out=$(cd "$WS2" && sh .agent-workspace/kit/workspace.sh install --maps own copied 2>&1)
[ -f "$WS2/copied/.agents/kit/VERSION" ] &&
  printf '%s\n' "$inst_out" | grep -q "installed   copied (kit $kit_ver, own)" &&
  (cd "$WS" && sh .agent-workspace/kit/workspace.sh install legacy 2>&1) | grep -q "skipped     legacy (declined" &&
  ok "workspace: install adds kit to named repo and refuses declined repos" ||
  bad "workspace: install adds kit to named repo and refuses declined repos" "$inst_out"

printf 'LINKS="back:api.yaml>front:src/api"\n' >> "$WS/.agent-workspace/workspace.conf"
ev="{\"session_id\":\"w1\",\"cwd\":\"$(native "$WS")\"}"
out=$(echo "$ev" | sh "$WS/.agent-workspace/kit/ws-hook.sh" session-start)
printf '%s' "$out" | grep -q 'no answer yet about the kit for: back\.' &&
  ok "workspace: session start names repos without an answer" || bad "workspace: session start names repos without an answer" "$out"
[ "$(printf '%s\n' "$out" | grep -c "$std_line")" = 1 ] &&
  ok "workspace: session start prints the coding standard once" || bad "workspace: session start prints the coding standard once" "$out"
[ "$(printf '%s\n' "$out" | grep -c 'level: ')" = 1 ] && printf '%s\n' "$out" | head -1 | grep -q 'workspace: .* · level: workspace · map: WORKSPACE.agentk.md · repos (3): back, front, legacy · root:' &&
  ok "workspace: one compact session line with workspace name, level, total repos, and top kit repos" || bad "workspace: one compact session line with workspace name, level, total repos, and top kit repos" "$out"
out=$(echo "$ev" | sh "$WS/.agent-workspace/kit/ws-hook.sh" turn)
printf '%s' "$out" | grep -q 'start every reply with this one line: "agent-kit .* · workspace: .* · level: workspace' && printf '%s' "$out" | grep -q 'agent-kit used: repos ' &&
  grep -q 'ws-hook.sh\\" turn' "$WS/.claude/settings.json" &&
  ok "workspace: the per-prompt hook asks for the line in every reply" || bad "workspace: the per-prompt hook asks for the line in every reply" "$out"
out=$(cd "$WS/front" && printf '{"transcript_path":"/u/.claude/p/s.jsonl"}' | sh .agents/kit/session-start.sh | head -1)
printf '%s' "$out" | grep -q 'repo: front · level: repo + workspace · map: AGENTS.md (via CLAUDE.md), \.\./WORKSPACE.agentk.md' &&
  ok "workspace: Claude inside a repo loads both levels" || bad "workspace: Claude inside a repo loads both levels" "$out"
out=$(cd "$WS/front" && echo '{}' | sh .agents/kit/session-start.sh --agy | head -1)
printf '%s' "$out" | grep -q 'level: repo (workspace map \.\./WORKSPACE.agentk.md read when a change crosses repos)' &&
  ok "workspace: other agents inside a repo name the workspace map as read on demand" || bad "workspace: other agents inside a repo name the workspace map as read on demand" "$out"
out=$(sh "$KIT/doctor.sh" "$WS")
printf '%s\n' "$out" | grep -q '^Workspace: ' && printf '%s\n' "$out" | grep -q "^front: kit $(cat "$KIT/VERSION"); level: repo, in a workspace; branch: " &&
  printf '%s\n' "$out" | grep -q '^back: no kit$' && printf '%s\n' "$out" | grep -q '^  other .*last session: [0-9-]* .*workspace level' &&
  ok "doctor: each repo's kit, level and agents, with workspace-level sessions" || bad "doctor: each repo's kit, level and agents, with workspace-level sessions" "$out"
echo 'openapi: 3' > "$WS/back/api.yaml"; echo '# x' >> "$WS/front/src/api/client.py"
out=$(echo "$ev" | sh "$WS/.agent-workspace/kit/ws-hook.sh" stop)
printf '%s' "$out" | grep -q 'back/api.yaml. changed, and .front/src/api. uses it' &&
  ok "workspace: the Stop hook names the consumer when a LINKS provider changes" || bad "workspace: the Stop hook names the consumer when a LINKS provider changes" "$out"
out=$(echo "$ev" | sh "$WS/.agent-workspace/kit/ws-hook.sh" stop)
[ -z "$out" ] && ok "workspace: each link is named once per session" || bad "workspace: each link is named once per session" "$out"
out=$(cd "$WORK/norepo" && sh "$KIT/templates/workspace/workspace.sh" scan 2>&1)
printf '%s' "$out" | grep -q 'fix: run' && ok "workspace: outside a workspace, scan names the fix" || bad "workspace: outside a workspace, scan names the fix" "$out"
unset AGENT_KIT_STATE

# Run the new source directly when the installed workspace scripts are old.
printf '0.26.0\n' > "$WS/.agent-workspace/kit/VERSION"
mkdir -p "$WS/.agent-workspace/work"
printf '# Old task\nStatus: active\nBranch: (workspace)\n## Next\n- Keep notes\n' > "$WS/.agent-workspace/work/old.agentk.md"
before=$(cksum < "$WS/.agent-workspace/work/old.agentk.md")
if sh "$KIT/upgrade.sh" workspace "$WS" front > "$WORK/safe-workspace.log" 2>&1 &&
   [ "$before" = "$(cksum < "$WS/.agent-workspace/work/old.agentk.md")" ] &&
   (cd "$WS" && sh .agent-workspace/kit/handoff.sh pause old | grep -q 'Resume workspace handoff'); then
  ok "explicit workspace upgrade preserves legacy notes and enables handoff"
else
  bad "explicit workspace upgrade preserves legacy notes and enables handoff" "$(cat "$WORK/safe-workspace.log")"
fi

external_warning=$(cd "$WS2" && printf '{"tool_input":{"workdir":"%s"}}' "$(native "$WS/back")" | sh .agent-workspace/kit/scope-warning.sh --scope-warning)
printf '%s' "$external_warning" | grep -q 'WARNING work outside session scope' &&
  ok "scope warning detects unregistered external repo" || bad "scope warning detects unregistered external repo" "$external_warning"

# An installed workspace command must hand off to the source before replacing itself.
SOURCE="$WORK/alternate-kit"
mkdir -p "$SOURCE"
cp -R "$KIT/install.sh" "$KIT/VERSION" "$KIT/templates" "$SOURCE/"
awk 'NR == 2 { for (i = 0; i < 1000; i++) print "# changed source offset" } { print }' \
  "$KIT/templates/workspace/workspace.sh" > "$SOURCE/templates/workspace/workspace.sh"
WS4="$WORK/ws4"; mkdir -p "$WS4"
(cd "$WS4" && sh "$KIT/templates/workspace/workspace.sh" init > /dev/null 2>&1)
printf '%s\n' "$SOURCE" > "$WS4/.agent-workspace/kit/kit-path"
out=$(cd "$WS4" && sh .agent-workspace/kit/workspace.sh upgrade 2>&1)
[ "$?" -eq 0 ] && printf '%s' "$out" | grep -q 'Repos:' &&
  [ "$(cksum < "$WS4/.agent-workspace/kit/workspace.sh")" = "$(cksum < "$SOURCE/templates/workspace/workspace.sh")" ] &&
  ok "workspace: installed upgrade delegates before replacing its running script" || bad "workspace: installed upgrade delegates before replacing its running script" "$out"
