# --- 0.8 fixes ----------------------------------------------------------------
NOREPO="$WORK/norepo"; mkdir -p "$NOREPO"
for script in session-start.sh stop-hook.sh; do
  cmd=$(sed -n "s/^ *\"command\": \"\(.*kit\/$script.*\)\"\$/\1/p" "$KIT/templates/config/claude-settings.json" | sed 's/\\"/"/g')
  out=$(cd "$NOREPO" && GIT_CEILING_DIRECTORIES="$WORK" sh -c "$cmd" < /dev/null 2>&1); code=$?
  [ "$code" = 0 ] && [ -z "$out" ] && ok "hook command for $script: silent outside a git repo" ||
    bad "hook command for $script: silent outside a git repo" "exit $code: $out"
done

new_repo oldhooks; R="$WORK/oldhooks"
printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"sh -c '"'"'sh \\"$(git rev-parse --show-toplevel)/.agents/kit/stop-hook.sh\\"'"'"'"}]}]}}\n' > "$R/.claude/settings.json"
sh "$KIT/install.sh" "$R" > /dev/null 2>&1
grep -q 'exec sh' "$R/.claude/settings.json" && ! grep -q 'sh -c .sh \\"' "$R/.claude/settings.json" &&
  ok "upgrade swaps the old kit hook command" || bad "upgrade swaps the old kit hook command" "$(cat "$R/.claude/settings.json")"

if [ "$(git -C "$WORK/oldhooks" config --bool core.fileMode)" != false ]; then  # Windows must stage the executable bit
  [ -z "$(git -C "$WORK/oldhooks" diff --cached --name-only)" ] &&
    ok "install stages nothing in a fresh repo" || bad "install stages nothing in a fresh repo" "$(git -C "$WORK/oldhooks" diff --cached --name-only)"
fi

new_repo queue8; R="$WORK/queue8"
mkdir -p "$R/pkg/sub dir"; echo x > "$R/pkg/__init__.py"; echo y > "$R/pkg/sub dir/my file.py"
git_quiet -C "$R" add -A; git_quiet -C "$R" commit --no-verify -m pkg
(cd "$R" && sh .agents/kit/queue.sh add HEAD)
(cd "$R" && sh .agents/kit/queue.sh list) | grep -q ' 2-files ' &&
  ok "queue counts __init__.py and paths with spaces" || bad "queue counts __init__.py and paths with spaces" "$(cd "$R" && sh .agents/kit/queue.sh list)"

printf 'MAP_EXEMPT="$HOME`echo x`"\r\n' >> "$R/.agents/agent-kit.conf"
val=$(cd "$R" && sh -c '. ./.agents/kit/lib.sh && load_conf && printf "%s" "$MAP_EXEMPT"')
[ "$val" = '$HOME`echo x`' ] && ok "config values are read as text, never run" || bad "config values are read as text, never run" "$val"

out=$(sh "$KIT/install.sh" --share 2>&1); code=$?
[ "$code" != 0 ] && printf '%s' "$out" | grep -q 'needs a value' &&
  ok "install --share without a value names the fix" || bad "install --share without a value names the fix" "$out"

V=$(variant suffixword); printf 'Kit docs end in `.agentk.md`.\n' >> "$V/AGENTS.md"
expect_pass "a map may name the kit's name ending (.agentk.md)" "$V"

# --- Team pulls: other people's commits since the docs were last checked -------
PR="$WORK/pulls"; mkdir -p "$PR"; git init -q --bare "$PR/remote.git"
git -C "$PR/remote.git" symbolic-ref HEAD refs/heads/main
P1="$PR/mate"; git clone -q "$PR/remote.git" "$P1" 2>/dev/null
mate2() { git -c user.name=mate -c user.email=mate@team.com -C "$P1" "$@" >/dev/null 2>&1; }
echo 'x = 1' > "$P1/app.py"; mate2 add -A; mate2 commit -m start; mate2 push origin HEAD:refs/heads/main
P2="$PR/me"; git clone -q "$PR/remote.git" "$P2" 2>/dev/null
git -C "$P2" config user.email me@me.com; git -C "$P2" config user.name me
sh "$KIT/install.sh" "$P2" > /dev/null 2>&1
[ -z "$(cd "$P2" && echo '{}' | sh .agents/kit/session-start.sh | grep 'other people')" ] &&
  ok "pulls: the first session sets the mark and says nothing" || bad "pulls: the first session sets the mark and says nothing"
echo 'y = 2' >> "$P1/app.py"; mate2 commit -am "mate changes app"; echo 'notes' > "$P1/NOTES.txt"; mate2 add -A; mate2 commit -m "mate notes"
mate2 push origin HEAD:refs/heads/main
out=$(git -C "$P2" pull -q --no-rebase origin main 2>&1)
printf '%s' "$out" | grep -q '1 commit(s) from other people' &&
  ok "pulls: post-merge says what arrived (code commits only)" || bad "pulls: post-merge says what arrived (code commits only)" "$out"
out=$(cd "$P2" && echo '{}' | sh .agents/kit/session-start.sh)
printf '%s' "$out" | grep -q 'docs-sync skill with scope pulled' &&
  ok "pulls: the session start offers docs-sync scope pulled" || bad "pulls: the session start offers docs-sync scope pulled" "$out"
base=$(cd "$P2" && sh .agents/kit/pulled.sh base)
[ "$(git -C "$P2" rev-parse HEAD~2)" = "$base" ] && ok "pulls: base is the commit before the pull" || bad "pulls: base is the commit before the pull" "$base"
(cd "$P2" && sh .agents/kit/pulled.sh done)
[ "$(cd "$P2" && sh .agents/kit/pulled.sh count)" = 0 ] && ok "pulls: done clears it" || bad "pulls: done clears it"
echo 'z = 3' >> "$P2/app.py"; git_quiet -C "$P2" -c user.email=me@me.com commit --no-verify -am mine
[ "$(cd "$P2" && sh .agents/kit/pulled.sh count)" = 0 ] && ok "pulls: your own commits never count" || bad "pulls: your own commits never count"
echo 'w = 4' >> "$P2/app.py"; git_quiet -C "$P2" -c user.email=Alt@Me.com commit --no-verify -am "mine, second email"
[ "$(cd "$P2" && sh .agents/kit/pulled.sh count)" = 1 ] && ok "pulls: another email counts by default" || bad "pulls: another email counts by default"
echo 'SELF_EMAILS="other@x.com alt@me.com"' >> "$P2/.agents/agent-kit.conf"
[ "$(cd "$P2" && sh .agents/kit/pulled.sh count)" = 0 ] && ok "pulls: SELF_EMAILS marks your other emails (any case)" || bad "pulls: SELF_EMAILS marks your other emails (any case)"
