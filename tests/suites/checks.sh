expect_pass "go repo: correct setup passes" "$WORK/go"

V=$(variant dead); printf '| `nope/` | gone | |\n' >> "$V/AGENTS.md"
expect_fail "dead path in a map" "$V" "names a missing path: nope"

V=$(variant badnumber); echo 'TOP_MAP_MAX="eighty"' >> "$V/.agents/agent-kit.conf"
expect_fail "a limit that is not a whole number names its fix" "$V" 'set TOP_MAP_MAX to a whole number (default 80)'

V=$(variant shortlog); echo 'SESSIONS_LOG_MAX_LINES=2' >> "$V/.agents/agent-kit.conf"
for agent in a b c d; do (cd "$V" && sh .agents/kit/sessions.sh record "$agent" > /dev/null 2>&1 || true); done
log="$(git -C "$V" rev-parse --git-common-dir)/agent-kit/sessions.log"
case "$log" in /*) ;; *) log="$V/$log" ;; esac
[ "$(wc -l < "$log" | tr -d ' ')" = 2 ] && ok "SESSIONS_LOG_MAX_LINES caps the session log" || bad "SESSIONS_LOG_MAX_LINES caps the session log" "$(cat "$log" 2>&1)"

V=$(variant long); i=0; while [ $i -lt 51 ]; do echo "line" >> "$V/cmd/api/AGENTS.md"; i=$((i + 1)); done
expect_fail "unit map over its limit" "$V" "(max 50)"

V=$(variant nomap); rm "$V/internal/store/AGENTS.md"
expect_fail "unit without a map" "$V" "internal/store has no AGENTS.md"

V=$(variant pointer); rm "$V/cmd/api/CLAUDE.md"
expect_fail "map without its CLAUDE.md pointer" "$V" "cmd/api/CLAUDE.md does not import"

V=$(variant newunit); mkdir "$V/internal/cache"; echo "package cache" > "$V/internal/cache/cache.go"
expect_fail "new unit folder is noticed" "$V" "internal/cache has no README.agentk.md"

V=$(variant skillfile); mkdir -p "$V/.agents/skills/extra"; echo "x" > "$V/.agents/skills/extra/SKILL.md"
expect_fail "untracked skill" "$V" "not in git"

V=$(variant copies); rm -rf "$V/.claude/skills"; cp -R "$V/.agents/skills" "$V/.claude/skills"
echo "drift" >> "$V/.claude/skills/lineage/SKILL.md"
expect_fail "drifted skill copy" "$V" ".claude/skills is"

V=$(variant homepath); edit 's#sh -c#sh /home/someone/hook.sh; sh -c#' "$V/.claude/settings.json"
expect_fail "hook with a home-folder path" "$V" "hard-codes a path"

V=$(variant winpath); edit 's#sh -c#sh C:\\\\Users\\\\someone\\\\hook.sh; sh -c#' "$V/.codex/hooks.json"
expect_fail "hook with a Windows home path" "$V" "hard-codes a path"

V=$(variant missingscript); edit "s#stop-hook.sh#gone.sh#" "$V/.codex/hooks.json"
expect_fail "hook running a missing script" "$V" "gone.sh, which does not exist"

V=$(variant hooksoff); git -C "$V" config --unset core.hooksPath
expect_fail "pre-commit not active" "$V" "pre-commit check is not active"

# --- Every map, prose paths, env vars, commands ----------------------------
V=$(variant nested); mkdir -p "$V/cmd/api/handlers"
printf '# handlers\n\n| Path | What |\n|---|---|\n| `gone.go` | x |\n' > "$V/cmd/api/handlers/AGENTS.md"
echo "@AGENTS.md" > "$V/cmd/api/handlers/CLAUDE.md"
expect_fail "a map below a unit is checked too" "$V" "names a missing path: gone.go"

V=$(variant prose); printf '\nThe store lives in `internal/store/config.go`.\n' >> "$V/AGENTS.md"
expect_fail "a dead path in prose is caught" "$V" "names a missing path: internal/store/config.go"
edit 's#^The store lives in .*#& <!-- agent-kit: skip -->#' "$V/AGENTS.md"
printf 'Not paths: `os.path`, `owner/repo`, `HTTP/1.1`, `--flag`, `learning_docs/`. A file named alone: `store.go`.\n' >> "$V/AGENTS.md"
expect_pass "skip marker and words that are not paths pass" "$V"

V=$(variant spaces); mkdir "$V/my docs"; echo x > "$V/my docs/notes.txt"
printf '| `my docs/` | Notes |\n' >> "$V/AGENTS.md"; git_quiet -C "$V" add -A
expect_pass "a mapped path with a space passes" "$V"

V=$(variant envvar); edit 's/^CHECK_ENV=.*/CHECK_ENV="yes"/' "$V/.agents/agent-kit.conf"
printf '\nSet `SHOP_DB_URL` to the database.\n' >> "$V/AGENTS.md"
expect_fail "an env var no code uses is caught" "$V" "SHOP_DB_URL"
printf 'package store\n\nconst env = "SHOP_DB_URL"\n' > "$V/internal/store/store.go"
expect_pass "an env var the code uses passes" "$V"

V=$(variant nocommands)
out=$(cd "$V" && sh .agents/kit/check.sh --run-commands 2>&1)
if [ $? -eq 0 ] && printf '%s' "$out" | grep -q "run-commands ran nothing: RUN_COMMANDS_MAPS is empty"; then
  ok "--run-commands with no maps set says so and passes"; else bad "--run-commands with no maps set says so and passes" "$out"; fi

V=$(variant commands); edit 's#^RUN_COMMANDS_MAPS=.*#RUN_COMMANDS_MAPS="cmd/api/AGENTS.md"#' "$V/.agents/agent-kit.conf"
printf '\n## Run\n\n```bash\ntest -f main.go\nfalse\n```\n' >> "$V/cmd/api/AGENTS.md"
expect_pass "map commands run only with --run-commands" "$V"
out=$(cd "$V" && sh .agents/kit/check.sh --run-commands 2>&1)
printf '%s' "$out" | grep -q "## Run / ## Check in cmd/api/AGENTS.md fail" && ok "a failing map command is caught" || bad "a failing map command is caught" "$out"
edit 's/^false$/true/' "$V/cmd/api/AGENTS.md"
out=$(cd "$V" && sh .agents/kit/check.sh --run-commands 2>&1) && ok "working map commands pass" || bad "working map commands pass" "$out"

# --- Unit size thresholds ---------------------------------------------------
new_repo sizes; R="$WORK/sizes"
mkdir -p "$R/pkgs/small" "$R/pkgs/big"
echo "package small" > "$R/pkgs/small/a.go"
for f in a b c; do echo "package big" > "$R/pkgs/big/$f.go"; done
edit 's/^UNIT_PARENTS=""/UNIT_PARENTS="pkgs"/; s/^MAP_MIN_FILES=.*/MAP_MIN_FILES="3"/' "$R/.agents/agent-kit.conf"
printf '# sizes\n\n| Path | What | Read first |\n|---|---|---|\n| `pkgs/` | Packages | |\n' > "$R/AGENTS.md"
echo "@AGENTS.md" > "$R/CLAUDE.md"; git_quiet -C "$R" add -A
expect_fail "a unit past the threshold needs its map" "$R" "pkgs/big has no README.agentk.md"
echo "# Big, by people" > "$R/pkgs/big/README.md"
expect_fail "the people's README.md does not stand in for the kit's detail doc" "$R" "pkgs/big has no README.agentk.md"
rm "$R/pkgs/big/README.md"
out=$(cd "$R" && sh .agents/kit/check.sh 2>&1); printf '%s' "$out" | grep -q "pkgs/small" &&
  bad "a small unit needs only a row" "$out" || ok "a small unit needs only a row"
edit 's#^MAP_EXEMPT=.*#MAP_EXEMPT="pkgs/big"#' "$R/.agents/agent-kit.conf"
expect_pass "MAP_EXEMPT lets a big unit go without a map" "$R"
edit 's#^MAP_REQUIRED=.*#MAP_REQUIRED="pkgs/small"#' "$R/.agents/agent-kit.conf"
expect_fail "MAP_REQUIRED asks a small unit for its map" "$R" "pkgs/small has no AGENTS.md"
edit 's#^MAP_REQUIRED=.*#MAP_REQUIRED=""#' "$R/.agents/agent-kit.conf"
printf '# sizes\n\nNo rows.\n' > "$R/AGENTS.md"
expect_fail "a small unit no map names is caught" "$R" "no map names pkgs/small"

# --- Only what this change caused blocks ----------------------------------------
V=$(variant teammate); printf '| `nope/` | gone | |\n' >> "$V/AGENTS.md"
git_quiet -C "$V" commit --no-verify -am "a teammate's broken row"
echo "// more" >> "$V/internal/store/store.go"; git_quiet -C "$V" add -A
out=$(cd "$V" && sh .agents/kit/check.sh --staged --quiet 2>&1) &&
  ok "staged: someone else's dead path does not block" || bad "staged: someone else's dead path does not block" "$out"
printf "See \`alsogone/\`.\\n" >> "$V/cmd/api/AGENTS.md"; git_quiet -C "$V" add -A
out=$(cd "$V" && sh .agents/kit/check.sh --staged 2>&1)
[ $? -ne 0 ] && printf '%s' "$out" | grep -q "missing path: alsogone" && ! printf '%s' "$out" | grep -q "FAIL.*nope" &&
  ok "staged: only the map this commit edits blocks" || bad "staged: only the map this commit edits blocks" "$out"
git -C "$V" checkout -q HEAD -- cmd/api/AGENTS.md; git_quiet -C "$V" add -A
git_quiet -C "$V" commit -m "unrelated work" && ok "staged: the unrelated commit goes through" || bad "staged: the unrelated commit goes through"
expect_fail "full check still reports it" "$V" "names a missing path: nope"

V=$(variant removal); git_quiet -C "$V" rm -q go.mod
out=$(cd "$V" && sh .agents/kit/check.sh --staged --quiet 2>&1)
[ $? -ne 0 ] && printf '%s' "$out" | grep -q "missing path: go.mod" && ok "staged: deleting a mapped file blocks" || bad "staged: deleting a mapped file blocks" "$out"

V=$(variant longmap); i=0; while [ $i -lt 51 ]; do echo "line" >> "$V/cmd/api/AGENTS.md"; i=$((i + 1)); done
git_quiet -C "$V" commit --no-verify -am "long map"
echo "// more" >> "$V/internal/store/store.go"; git_quiet -C "$V" add -A
(cd "$V" && sh .agents/kit/check.sh --staged --quiet >/dev/null 2>&1) && ok "staged: a long map elsewhere does not block" || bad "staged: a long map elsewhere does not block"
echo "line" >> "$V/cmd/api/AGENTS.md"; git_quiet -C "$V" add -A
out=$(cd "$V" && sh .agents/kit/check.sh --staged --quiet 2>&1)
[ $? -ne 0 ] && printf '%s' "$out" | grep -q "(max 50)" && ok "staged: editing the long map blocks" || bad "staged: editing the long map blocks" "$out"

V=$(variant branch); git -C "$V" branch -q -M main; printf '| `nope/` | gone | |\n' >> "$V/AGENTS.md"
git_quiet -C "$V" commit --no-verify -am "broken on main"; git -C "$V" checkout -q -b feature
echo "// more" >> "$V/internal/store/store.go"; git_quiet -C "$V" commit -am "feature work"
out=$(cd "$V" && sh .agents/kit/check.sh --ci --since main 2>&1) && ok "CI --since: a branch is judged on its own changes" || bad "CI --since: a branch is judged on its own changes" "$out"

# --- Decisions, one file each -------------------------------------------------
V=$(variant decisions); mkdir -p "$V/docs/decisions"
printf -- '---\nid: D-001\nstatus: accepted\ndate: 2026-01-01\nsource_paths: [internal/store/]\n---\n\n# D-001: Use Go\n' > "$V/docs/decisions/D-001-use-go.agentk.md"
cp "$KIT/templates/docs/DECISIONS.md" "$V/DECISIONS.agentk.md"
expect_fail "a decision without an index row is caught" "$V" "D-001 (docs/decisions/D-001-use-go.agentk.md) has no row in DECISIONS.agentk.md"
echo '| [D-001](docs/decisions/D-001-use-go.agentk.md) | Use Go | accepted | 2026-01-01 |' >> "$V/DECISIONS.agentk.md"
git_quiet -C "$V" add -A
expect_pass "decision files and their index pass" "$V"
edit 's/| accepted |/| proposed |/' "$V/DECISIONS.agentk.md"
expect_fail "a status that differs from the file is caught" "$V" 'D-001 is "accepted"'

# --- Local study_docs/ is ignored in new and upgraded repos --------------------
V=$(variant studydocs)
edit 's#^SKIP_DIRS=.*#SKIP_DIRS="node_modules .venv venv vendor target build dist out bin obj"#' "$V/.agents/agent-kit.conf"
mkdir -p "$V/study_docs" "$V/$(git -C "$V" rev-parse --git-path info)"
printf 'study_docs/\n' >> "$V/$(git -C "$V" rev-parse --git-path info/exclude)"
printf '# Learning Brief\n' > "$V/study_docs/00-brief.agentk.md"
printf '# Topic\n\nPlain note.\n' > "$V/study_docs/topic.agentk.md"
printf '# Notes on Claude\n' > "$V/study_docs/CLAUDE.agentk.md"
printf '# Notes on Agents\n' > "$V/study_docs/AGENTS.agentk.md"
printf 'package ignored\n' > "$V/study_docs/scratch.go"
expect_pass "check.sh ignores excluded study_docs/ even with legacy SKIP_DIRS" "$V"
out=$(cd "$V" && sh .agents/kit/check.sh --ci --quiet --changed study_docs/CLAUDE.agentk.md study_docs/AGENTS.agentk.md 2>&1) &&
  ok "scoped check.sh --changed ignores fixed-name files inside study_docs/" ||
  bad "scoped check.sh --changed ignores fixed-name files inside study_docs/" "$out"
rows_out=$(cd "$V" && sh .agents/kit/map-rows.sh 2>&1)
inv_out=$(cd "$V" && sh .agents/kit/inventory.sh 2>&1)
af_out=$(cd "$V" && sh .agents/kit/agent-files.sh 2>&1)
stale_out=$(cd "$V" && sh .agents/kit/stale.sh 2>&1)
py_out=$(PYTHONDONTWRITEBYTECODE=1 python3 - "$V/.agents/kit/docs_reminder.py" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("dr", sys.argv[1])
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
legacy_cfg = {"SKIP_DIRS": "node_modules .venv venv vendor target build dist out bin obj"}
assert mod.skipped("study_docs/topic.agentk.md", legacy_cfg) is True
assert mod.skipped("study_docs/sub/note.agentk.md", legacy_cfg) is True
assert mod.skipped("internal/store/store.go", legacy_cfg) is False
# Explicit custom SKIP_DIRS without study_docs must not be silently overridden.
assert mod.skipped("study_docs/topic.agentk.md", {"SKIP_DIRS": ""}) is False
assert mod.skipped("study_docs/topic.agentk.md", {"SKIP_DIRS": "node_modules"}) is False
print("ok")
PY
)
custom_skip=$(cd "$V" && sh -c 'SKIP_DIRS="node_modules"; printf "SKIP_DIRS=\"\"\n" > .tmp-empty.conf; . ./.agents/kit/lib.sh && load_conf .tmp-empty.conf; rm -f .tmp-empty.conf; printf "[%s]" "$SKIP_DIRS"')
! printf '%s\n%s\n%s\n%s' "$rows_out" "$inv_out" "$af_out" "$stale_out" | grep -q 'study_docs' && [ "$py_out" = "ok" ] && [ "$custom_skip" = "[]" ] &&
  ok "study_docs/ stays invisible to map-rows, inventory, agent-files, stale and docs_reminder (with explicit SKIP_DIRS opt-out)" ||
  bad "study_docs/ stays invisible to map-rows, inventory, agent-files, stale and docs_reminder (with explicit SKIP_DIRS opt-out)" "$rows_out / $inv_out / $py_out / $custom_skip"
