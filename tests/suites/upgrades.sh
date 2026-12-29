# --- Skills the repo edited or owns are never lost ---------------------------
KIT2="$WORK/kit2"
mkdir "$KIT2"
cp -R "$KIT/install.sh" "$KIT/VERSION" "$KIT/templates" "$KIT2/"
echo "- a step added in a newer kit" >> "$KIT2/templates/skills/scaffold/SKILL.md"
skill_is() { grep -q "$2" "$1/.agents/skills/scaffold/SKILL.md"; }  # skill_is <repo> <text>
incoming() { echo "$(git -C "$1" rev-parse --absolute-git-dir)/agent-kit/incoming/scaffold"; }

# Include a batch boundary and paths whose spaces affect byte ordering.
scaffold="$KIT2/templates/skills/scaffold"
file_number=0
while [ "$file_number" -lt 33 ]; do
  printf '%s\n' "$file_number" > "$scaffold/file $file_number.txt"
  file_number=$((file_number + 1))
done
printf 'short name\n' > "$scaffold/file"
printf 'long name\n' > "$scaffold/file 0.more"
legacy_sum=$(cd "$scaffold" && find . -type f | LC_ALL=C sort | while IFS= read -r file; do
  printf '%s %s\n' "$file" "$(cksum < "$file")"
done | cksum | cut -d' ' -f1)

V=$(variant untouched); sh "$KIT2/install.sh" "$V" > /dev/null 2>&1
skill_is "$V" "a step added in a newer kit" && ok "unedited kit skill takes the new version" || bad "unedited kit skill takes the new version"

grep -qx "scaffold $legacy_sum $legacy_sum" "$V/.agents/kit/skills.sum" &&
  ok "upgrade: batched checksums match the legacy fingerprint" ||
  bad "upgrade: batched checksums match the legacy fingerprint"

V=$(variant edited); echo "- our own step" >> "$V/.agents/skills/scaffold/SKILL.md"
sh "$KIT/install.sh" "$V" > "$WORK/edited.log" 2>&1
skill_is "$V" "our own step" && [ ! -d "$(incoming "$V")" ] && ok "edited skill kept when the kit has no newer version" || bad "edited skill kept when the kit has no newer version" "$(cat "$WORK/edited.log")"
sh "$KIT2/install.sh" "$V" > "$WORK/edited2.log" 2>&1
skill_is "$V" "our own step" && ! skill_is "$V" "a step added in a newer kit" && grep -q "a step added in a newer kit" "$(incoming "$V")/SKILL.md" &&
  grep -q "Merge the new kit version" "$WORK/edited2.log" && ok "edited skill kept; newer kit version waits in incoming" || bad "edited skill kept; newer kit version waits in incoming" "$(cat "$WORK/edited2.log")"
[ ! -e "$V/.agents/skills/scaffold.kit-new" ] && [ -z "$(ls "$V/.agents/skills" | grep -v -E '^(docs-sync|learning-docs|lineage|scaffold|catch-up|wrap-up|explain-diff|explain-d-ez|explain-d-in|todo|handoff|ws-goals|chat-style|orca|orca-pod|orca-dig|pod-add|contract-map|organize-braindump|reframe|sharpen|arch-emulator|repo-md-sync|use-adkit|portfolio-update|force-learn|force-learn-deep|interrogate|blast-radius|formal-verify|correct|architect|refactor|write-doc)$')" ] &&
  ok "incoming versions stay out of the skills folder" || bad "incoming versions stay out of the skills folder" "$(ls "$V/.agents/skills")"
git_quiet -C "$V" add -A
expect_pass "checks pass while an update waits in incoming" "$V"
sh "$KIT2/install.sh" "$V" > "$WORK/edited3.log" 2>&1
! grep -q "Merge the new kit version" "$WORK/edited3.log" && skill_is "$V" "our own step" && ok "the same update is offered only once" || bad "the same update is offered only once" "$(cat "$WORK/edited3.log")"

V=$(variant retired_clean)
mkdir -p "$V/.agents/skills/interactive-docs"
printf 'old interactive skill\n' > "$V/.agents/skills/interactive-docs/SKILL.md"
old_fp=$(cd "$V/.agents/skills/interactive-docs" && find . -type f | LC_ALL=C sort | while IFS= read -r f; do printf '%s %s\n' "$f" "$(cksum < "$f")"; done | cksum | cut -d' ' -f1)
printf 'interactive-docs %s %s\n' "$old_fp" "$old_fp" >> "$V/.agents/kit/skills.sum"
out=$(sh "$KIT/install.sh" "$V" 2>&1)
[ ! -d "$V/.agents/skills/interactive-docs" ] && [ -d "$V/.agents/skills/orca" ] && printf '%s' "$out" | grep -q 'retired .agents/skills/interactive-docs' &&
  ok "upgrade retires unedited interactive-docs in favor of orca" || bad "upgrade retires unedited interactive-docs in favor of orca" "$out"

V=$(variant retired_custom)
mkdir -p "$V/.agents/skills/interactive-docs"
printf 'customized interactive skill\n' > "$V/.agents/skills/interactive-docs/SKILL.md"
printf 'interactive-docs 11111 11111\n' >> "$V/.agents/kit/skills.sum"
out=$(sh "$KIT/install.sh" "$V" 2>&1)
[ -d "$V/.agents/skills/interactive-docs" ] && printf '%s' "$out" | grep -q 'interactive-docs was edited here; kept it' &&
  ok "upgrade preserves customized interactive-docs with a note" || bad "upgrade preserves customized interactive-docs with a note" "$out"

V=$(variant owned); echo "- our own step" >> "$V/.agents/skills/scaffold/SKILL.md"
edit 's/^OWN_SKILLS=.*/OWN_SKILLS="scaffold"/' "$V/.agents/agent-kit.conf"
sh "$KIT2/install.sh" "$V" > "$WORK/owned.log" 2>&1
skill_is "$V" "our own step" && [ ! -d "$(incoming "$V")" ] && grep -q "in OWN_SKILLS" "$WORK/owned.log" &&
  ok "OWN_SKILLS: never touched, no update offered" || bad "OWN_SKILLS: never touched, no update offered" "$(cat "$WORK/owned.log")"

mkdir "$WORK/ownskill" && git -C "$WORK/ownskill" init -q
mkdir -p "$WORK/ownskill/.agents/skills/lineage" "$WORK/ownskill/.agents/skills/deploy"
printf -- '---\nname: lineage\n---\nOur lineage.\n' > "$WORK/ownskill/.agents/skills/lineage/SKILL.md"
printf -- '---\nname: deploy\n---\nDeploy.\n' > "$WORK/ownskill/.agents/skills/deploy/SKILL.md"
sh "$KIT/install.sh" "$WORK/ownskill" > "$WORK/ownskill.log" 2>&1
grep -q "Our lineage." "$WORK/ownskill/.agents/skills/lineage/SKILL.md" && grep -q "is not the kit's version" "$WORK/ownskill.log" &&
  grep -q "Deploy." "$WORK/ownskill/.agents/skills/deploy/SKILL.md" &&
  ok "repo's own skills survive setup, same name or not" || bad "repo's own skills survive setup, same name or not" "$(cat "$WORK/ownskill.log")"

# --- House-cleaning inventory -------------------------------------------------
R="$WORK/ownskill"
printf '# Notes\n' > "$R/NOTES.md"; printf 'rule\n' > "$R/.cursorrules"; printf '# x\n' > "$R/AGENTS.md"
mkdir -p "$R/svc"; printf '# svc\n' > "$R/svc/README.agentk.md"
edit 's/^OWN_SKILLS=.*/OWN_SKILLS="lineage"/' "$R/.agents/agent-kit.conf"
before=$(git -C "$R" status --porcelain | cksum)
out=$(sh "$KIT/templates/kit/inventory.sh" "$R")
after=$(git -C "$R" status --porcelain | cksum)
printf '%s' "$out" | grep -q "^Kit docs: maps, pointer files and \*.agentk.md" && printf '%s' "$out" | grep -q "^Rules for other agents" &&
  printf '%s' "$out" | grep -q "lineage .*repo-owned (OWN_SKILLS)" && printf '%s' "$out" | grep -q "docs-sync .*same name as a kit skill" &&
  printf '%s' "$out" | grep -q "NOTES.md  \[untracked" &&
  [ "$(printf '%s\n' "$out" | awk '/^Kit docs/ { g = 1 } /^Other Markdown/ { g = 2 } /svc\/README.agentk.md/ { print g }')" = 1 ] && ok "inventory groups maps, rules, skills and stray docs" || bad "inventory groups maps, rules, skills and stray docs" "$out"
[ "$before" = "$after" ] && ok "inventory changes nothing" || bad "inventory changes nothing"

# --- Upgrade keeps repo-owned files ----------------------------------------
V=$(variant upgrade)
echo "# note" >> "$V/.agents/agent-kit.conf"
echo "tampered" >> "$V/.agents/kit/check.sh"
before=$(cat "$V/.agents/agent-kit.conf" "$V/AGENTS.md" "$V/.claude/settings.json" | cksum)
sh "$KIT/install.sh" "$V" > /dev/null 2>&1
after=$(cat "$V/.agents/agent-kit.conf" "$V/AGENTS.md" "$V/.claude/settings.json" | cksum)
[ "$before" = "$after" ] && ok "upgrade keeps config, maps and settings" || bad "upgrade keeps config, maps and settings"
[ "$(cksum < "$V/.agents/kit/check.sh")" = "$(cksum < "$KIT/templates/kit/check.sh")" ] && ok "upgrade replaces kit-owned check.sh" || bad "upgrade replaces kit-owned check.sh"

# --- Pre-commit blocks ------------------------------------------------------
V=$(variant commit); printf '| `nope/` | gone | |\n' >> "$V/AGENTS.md"; git_quiet -C "$V" add -A
if git_quiet -C "$V" commit -m broken; then bad "pre-commit blocks a broken map"; else ok "pre-commit blocks a broken map"; fi
git -C "$V" checkout -q HEAD -- AGENTS.md
if git_quiet -C "$V" commit --allow-empty -m fine; then ok "pre-commit allows a clean repo"; else bad "pre-commit allows a clean repo"; fi

# --- Claude PreToolUse guard: team repos only --------------------------------
json_ok() { python3 -c 'import json, sys; json.load(open(sys.argv[1]))' "$1" 2>/dev/null; }
V=$(variant ownpretool)
! grep -q 'kit/pre-edit.sh' "$V/.claude/settings.json" && grep -q 'kit/stop-hook.sh' "$V/.claude/settings.json" &&
  json_ok "$V/.claude/settings.json" &&
  ok "own mode: a fresh install has no Claude PreToolUse hook" || bad "own mode: a fresh install has no Claude PreToolUse hook" "$(cat "$V/.claude/settings.json")"
# Before 0.26.2 an own-mode install wrote the template as it is, PreToolUse included.
awk '$0 == "    \"Stop\": [" { print; print "      {\"hooks\": [{\"type\": \"command\", \"command\": \"echo mine\"}]},"; next } { print }' \
  "$KIT/templates/config/claude-settings.json" > "$V/.claude/settings.json"
out=$(sh "$KIT/install.sh" "$V" 2>&1)
! grep -q 'kit/pre-edit.sh' "$V/.claude/settings.json" && grep -q 'echo mine' "$V/.claude/settings.json" &&
  grep -q 'kit/session-start.sh' "$V/.claude/settings.json" && json_ok "$V/.claude/settings.json" &&
  printf '%s' "$out" | grep -q "removed the kit's PreToolUse hook from .claude/settings.json" &&
  ok "own-mode upgrade removes the old kit PreToolUse entry and keeps the user's hooks" ||
  bad "own-mode upgrade removes the old kit PreToolUse entry and keeps the user's hooks" "$out $(cat "$V/.claude/settings.json")"
before=$(cksum < "$V/.claude/settings.json"); out=$(sh "$KIT/install.sh" "$V" 2>&1)
[ "$before" = "$(cksum < "$V/.claude/settings.json")" ] && ! printf '%s' "$out" | grep -q 'PreToolUse' &&
  ok "own-mode upgrade: a second run changes nothing" || bad "own-mode upgrade: a second run changes nothing" "$out"
awk '$0 == "    \"PreToolUse\": [" { print; print "      {\"matcher\": \"Bash\", \"hooks\": [{\"type\": \"command\", \"command\": \"echo guard\"}]},"; next } { print }' \
  "$KIT/templates/config/claude-settings.json" > "$V/.claude/settings.json"
before=$(cksum < "$V/.claude/settings.json"); out=$(sh "$KIT/install.sh" "$V" 2>&1)
[ "$before" = "$(cksum < "$V/.claude/settings.json")" ] &&
  printf '%s' "$out" | grep -q 'kit.s PreToolUse hook (pre-edit.sh) in a form install.sh does not change' &&
  ok "own-mode upgrade leaves a PreToolUse list the user changed alone and says what to remove" ||
  bad "own-mode upgrade leaves a PreToolUse list the user changed alone and says what to remove" "$out"
sed 's/$/\r/' "$KIT/templates/config/claude-settings.json" > "$V/.claude/settings.json"
before=$(cksum < "$V/.claude/settings.json"); out=$(sh "$KIT/install.sh" "$V" 2>&1)
# macOS and Linux awk keep the \r, so the file is left alone with a note; Git
# Bash awk drops it on read, so the entry is removed. Both keep the user safe.
if [ "$before" = "$(cksum < "$V/.claude/settings.json")" ]; then
  printf '%s' "$out" | grep -q 'remove that entry by hand'
else
  ! grep -q 'kit/pre-edit.sh' "$V/.claude/settings.json" && grep -q 'kit/session-start.sh' "$V/.claude/settings.json" &&
    json_ok "$V/.claude/settings.json"
fi && ok "own-mode upgrade with CRLF settings: left alone with a note, or the entry removed cleanly" ||
  bad "own-mode upgrade with CRLF settings: left alone with a note, or the entry removed cleanly" "$out $(cat "$V/.claude/settings.json")"

# Explicit upgrade uses the selected source, keeps legacy notes, and is repeatable.
V=$(variant explicit-upgrade)
mkdir -p "$V/.agents/work"
printf '# Legacy\nStatus: active\nBranch: main\n## Next\n- Keep me\n' > "$V/.agents/work/legacy.agentk.md"
printf '0.26.0\r\n' > "$V/.agents/kit/VERSION"
before=$(cksum < "$V/.agents/work/legacy.agentk.md")
if sh "$KIT/upgrade.sh" repo "$V" > "$WORK/explicit.log" 2>&1 &&
   sh "$KIT/upgrade.sh" repo "$V" >> "$WORK/explicit.log" 2>&1 &&
   [ "$before" = "$(cksum < "$V/.agents/work/legacy.agentk.md")" ] &&
   (cd "$V" && sh .agents/kit/handoff.sh pause legacy | grep -q 'Resume repo handoff'); then
  ok "explicit upgrade preserves legacy notes and enables handoff"
else
  bad "explicit upgrade preserves legacy notes and enables handoff" "$(cat "$WORK/explicit.log")"
fi
printf '99.0.0\n' > "$V/.agents/kit/VERSION"
before=$(cksum < "$V/.agents/kit/check.sh")
if ! sh "$KIT/upgrade.sh" repo "$V" > "$WORK/downgrade.log" 2>&1 &&
   [ "$before" = "$(cksum < "$V/.agents/kit/check.sh")" ] &&
   [ "$(cat "$V/.agents/kit/VERSION")" = 99.0.0 ]; then
  ok "explicit upgrade refuses a downgrade before writes"
else
  bad "explicit upgrade refuses a downgrade before writes" "$(cat "$WORK/downgrade.log")"
fi

# Linked settings can point at shared configurations outside the repository.
mkdir -p "$WORK/shared-settings" "$WORK/symlink-settings"
python3 - "$KIT/templates/config/claude-settings.json" "$WORK/shared-settings/settings.json" <<'PY'
import json, pathlib, sys
source, target = map(pathlib.Path, sys.argv[1:])
settings = json.loads(source.read_text())
settings['hooks'].pop('PostToolUse')
target.write_text(json.dumps(settings, indent=2) + '\n')
PY
before=$(cksum < "$WORK/shared-settings/settings.json")
ln -s "$WORK/shared-settings/settings.json" "$WORK/symlink-settings/settings.json" 2>/dev/null || true
if [ -L "$WORK/symlink-settings/settings.json" ]; then
  out=$(sh "$KIT/templates/kit/scope-warning.sh" --register-scope-hook "$WORK/symlink-settings/settings.json" "$KIT/templates/config/claude-settings.json" 2>&1)
  [ -L "$WORK/symlink-settings/settings.json" ] && [ "$before" = "$(cksum < "$WORK/shared-settings/settings.json")" ] &&
    printf '%s' "$out" | grep -q 'symlink' &&
    ok "scope warning migration preserves symlinked settings" || bad "scope warning migration preserves symlinked settings" "$out"
fi
ln -s "$WORK/shared-settings" "$WORK/symlink-settings/linked-parent" 2>/dev/null || true
if [ -L "$WORK/symlink-settings/linked-parent" ]; then
  out=$(sh "$KIT/templates/kit/scope-warning.sh" --register-scope-hook "$WORK/symlink-settings/linked-parent/settings.json" "$KIT/templates/config/claude-settings.json" 2>&1)
  [ "$before" = "$(cksum < "$WORK/shared-settings/settings.json")" ] &&
    printf '%s' "$out" | grep -q 'symlink' &&
    ok "scope warning migration preserves settings under linked directories" || bad "scope warning migration preserves settings under linked directories" "$out"
fi
