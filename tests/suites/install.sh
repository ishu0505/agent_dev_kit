# --- Empty repo -------------------------------------------------------------
new_repo empty
R="$WORK/empty"
expect_fail "empty repo: install alone asks for the root map" "$R" "AGENTS.md is missing"
# A link on macOS and Linux; a copy where symlinks fail (Windows).
grep -qE "linked .claude/skills|copied .agents/skills -> .claude/skills" "$FIXTURES/install.log" &&
  ok "install creates .claude/skills" || bad "install creates .claude/skills" "$(cat "$FIXTURES/install.log")"
printf '# empty\n\nA new project.\n\n| Path | What | Read first |\n|---|---|---|\n| `DECISIONS.agentk.md` | Lineage | |\n' > "$R/AGENTS.md"
echo "@AGENTS.md" > "$R/CLAUDE.md"
cp "$KIT/templates/docs/DECISIONS.md" "$R/DECISIONS.agentk.md"
git_quiet -C "$R" add -A
expect_pass "empty repo: root map + decisions pass" "$R"

# --- Windows, macOS and Linux ----------------------------------------------
V=$(variant copymode); edit 's/^SKILLS_LINK=.*/SKILLS_LINK="copy"/' "$V/.agents/agent-kit.conf"
(cd "$V" && sh .agents/kit/sync-skills.sh >/dev/null); git_quiet -C "$V" add -A
expect_pass "copy mode: synced copy passes" "$V"
echo "new step" >> "$V/.agents/skills/scaffold/SKILL.md"
expect_fail "copy mode: edited skill not synced" "$V" "out of sync"
(cd "$V" && sh .agents/kit/sync-skills.sh >/dev/null); git_quiet -C "$V" add -A
expect_pass "copy mode: sync-skills.sh repairs it" "$V"

make_no_links
V=$(variant autocopy); rm -rf "$V/.claude/skills"
(cd "$V" && PATH="$WORK/nolinks:$PATH" sh .agents/kit/sync-skills.sh >/dev/null); git_quiet -C "$V" add -A
grep -q '^SKILLS_LINK="copy"' "$V/.agents/agent-kit.conf" && ok "no symlinks: sync switches to copy mode" || bad "no symlinks: sync switches to copy mode"
expect_pass "no symlinks: copy mode passes" "$V"

V=$(variant plainfile); rm -rf "$V/.claude/skills"; printf '../.agents/skills' > "$V/.claude/skills"
expect_fail "symlink checked out as a plain file" "$V" "cannot use symlinks"

V=$(variant crlfrule); git_quiet -C "$V" rm -q --cached .gitattributes; rm "$V/.gitattributes"
expect_fail "missing LF rule for scripts" "$V" "line endings"

V=$(variant execbit); git -C "$V" update-index --chmod=-x .githooks/pre-commit
expect_fail "hook not executable in git" "$V" "not executable in git"

V=$(variant crlfmap); awk '{ printf "%s\r\n", $0 }' "$V/AGENTS.md" > "$V/AGENTS.tmp" && mv "$V/AGENTS.tmp" "$V/AGENTS.md"
expect_pass "map with Windows line endings passes" "$V"
printf '| `nope/` | gone | |\r\n' >> "$V/AGENTS.md"
expect_fail "map with Windows line endings: dead path found" "$V" "missing path: nope"

H="$WORK/home"; mkdir -p "$H"
HOME="$H" sh "$KIT/install-global.sh" >/dev/null
[ -f "$H/.claude/skills/agent-kit/SKILL.md" ] && [ -f "$H/.agents/skills/agent-kit/SKILL.md" ] &&
  [ -f "$H/.gemini/config/skills/agent-kit/SKILL.md" ] && [ -f "$H/.gemini/antigravity/skills/agent-kit/SKILL.md" ] && ok "global skill installed for every agent" || bad "global skill installed for every agent"
H2="$WORK/home2"; mkdir -p "$H2"
HOME="$H2" PATH="$WORK/nolinks:$PATH" sh "$KIT/install-global.sh" >/dev/null
[ "$(cat "$H2/.agents/skills/agent-kit/kit-path" 2>/dev/null)" = "$KIT" ] && ok "no symlinks: global skill copied with kit-path" || bad "no symlinks: global skill copied with kit-path"
HOME="$H2" sh "$KIT/install-global.sh" --remove >/dev/null
[ ! -e "$H2/.claude/skills/agent-kit" ] && ok "global skill removed" || bad "global skill removed"

V=$(variant learning); mkdir "$V/learning_docs"; echo "x" > "$V/learning_docs/00-overview.md"
expect_pass "learning docs on disk but ignored" "$V"
git_quiet -C "$V" add -f learning_docs/00-overview.md
expect_fail "learning doc staged" "$V" "learning docs are tracked"

V=$(variant ledger); mkdir -p "$V/experiments/latency"; echo x > "$V/experiments/latency/run.sh"
cp "$KIT/templates/docs/EXPERIMENTS.md" "$V/experiments/EXPERIMENTS.md"
edit 's#^LEDGER=""#LEDGER="experiments/EXPERIMENTS.md"#' "$V/.agents/agent-kit.conf"
expect_fail "experiment without a ledger row" "$V" "latency has no row"
echo '| `latency/` | Is it fast? | 1 run |  | none | none yet |' >> "$V/experiments/EXPERIMENTS.md"
expect_fail "ledger row without an outcome" "$V" "latency has no outcome"
edit 's#| 1 run |  |#| 1 run | pending: not run yet |#' "$V/experiments/EXPERIMENTS.md"
expect_pass "ledger row with pending outcome" "$V"

# --- CI and other setups ----------------------------------------------------
git clone -q "$WORK/go" "$WORK/clone" 2>/dev/null
expect_fail "fresh clone: the plain check asks for the hook" "$WORK/clone" "pre-commit check is not active"
out=$(cd "$WORK/clone" && sh .agents/kit/check.sh --ci 2>&1) && ok "fresh clone: --ci passes" || bad "fresh clone: --ci passes" "$out"
R="$WORK/crlf"; mkdir "$R" && git -C "$R" init -q   # copy mode, cloned where git writes CRLF (Windows)
PATH="$WORK/nolinks:$PATH" sh "$KIT/install.sh" "$R" > /dev/null 2>&1
printf '# crlf\n' > "$R/AGENTS.md"; echo "@AGENTS.md" > "$R/CLAUDE.md"; git_quiet -C "$R" add -A; git_quiet -C "$R" commit --no-verify -m init
git -c core.autocrlf=true clone -q "$R" "$WORK/crlf-clone" 2>/dev/null; git -C "$WORK/crlf-clone" config core.autocrlf true
out=$(cd "$WORK/crlf-clone" && sh .agents/kit/check.sh --ci 2>&1) && ok "copy mode: a CRLF clone keeps the skill copies equal" || bad "copy mode: a CRLF clone keeps the skill copies equal" "$out"
mkdir "$WORK/ci" && git -C "$WORK/ci" init -q && sh "$KIT/install.sh" --ci "$WORK/ci" > /dev/null 2>&1
grep -q "check.sh --ci" "$WORK/ci/.github/workflows/agent-kit.yml" 2>/dev/null && ok "--ci adds the GitHub Actions workflow" || bad "--ci adds the GitHub Actions workflow"

V=$(variant locals); echo '{}' > "$V/.claude/settings.local.json"
expect_pass "Claude Code's per-user settings are ignored" "$V"

mkdir "$WORK/ownhooks" && git -C "$WORK/ownhooks" init -q
printf '#!/bin/sh\nexit 0\n' > "$WORK/ownhooks/.git/hooks/pre-commit"; chmod +x "$WORK/ownhooks/.git/hooks/pre-commit"
sh "$KIT/install.sh" "$WORK/ownhooks" > "$WORK/ownhooks.log" 2>&1
[ -z "$(git -C "$WORK/ownhooks" config core.hooksPath)" ] && grep -q "own hooks in .git/hooks" "$WORK/ownhooks.log" &&
  ok "existing .git/hooks stay active" || bad "existing .git/hooks stay active" "$(cat "$WORK/ownhooks.log")"
mkdir "$WORK/precommitfw" && git -C "$WORK/precommitfw" init -q && echo "repos: []" > "$WORK/precommitfw/.pre-commit-config.yaml"
sh "$KIT/install.sh" "$WORK/precommitfw" > "$WORK/precommitfw.log" 2>&1
[ -z "$(git -C "$WORK/precommitfw" config core.hooksPath)" ] && grep -q "repo: local" "$WORK/precommitfw.log" &&
  ok "pre-commit framework: snippet printed, hooksPath untouched" || bad "pre-commit framework: snippet printed, hooksPath untouched" "$(cat "$WORK/precommitfw.log")"
printf '  - repo: local\n    hooks:\n      - id: a\n        entry: sh .agents/kit/check.sh --staged --quiet\n' >> "$WORK/precommitfw/.pre-commit-config.yaml"
out=$(cd "$WORK/precommitfw" && sh .agents/kit/check.sh 2>&1); printf '%s' "$out" | grep -q "pre-commit check is not active" &&
  bad "the pre-commit framework counts as an active hook" "$out" || ok "the pre-commit framework counts as an active hook"

FAKEKIT="$WORK/fakekit"; mkdir "$FAKEKIT"; echo "99.0.0" > "$FAKEKIT/VERSION"
out=$(cd "$WORK/go" && AGENT_KIT_HOME="$FAKEKIT" sh .agents/kit/check.sh 2>&1)
printf '%s' "$out" | grep -q "99.0.0 is available" && ok "a newer kit is noted" || bad "a newer kit is noted" "$out"

# --- Kit docs end in .agentk.md; your Markdown stays yours ------------------
V=$(variant oldnames)   # a kit 0.5 config: no DOC_SUFFIX, plain names
edit '/^DOC_SUFFIX=/d' "$V/.agents/agent-kit.conf"
for u in cmd/api internal/store; do
  git -C "$V" mv -f "$u/README.agentk.md" "$u/README.md"; edit 's/README\.agentk\.md/README.md/' "$V/$u/AGENTS.md"
done
printf -- '---\nid: D-001\nstatus: accepted\ndate: 2026-01-01\n---\n# D-001\n' > "$V/docs-d.tmp"
mkdir -p "$V/docs/decisions"; mv "$V/docs-d.tmp" "$V/docs/decisions/D-001-x.md"
cp "$KIT/templates/docs/DECISIONS.md" "$V/DECISIONS.md"; echo '| [D-001](docs/decisions/D-001-x.md) | X | accepted | 2026-01-01 |' >> "$V/DECISIONS.md"
git_quiet -C "$V" add -A
expect_pass "without DOC_SUFFIX the kit 0.5 names still pass" "$V"

V=$(variant fixednames); git -C "$V" mv cmd/api/CLAUDE.md cmd/api/CLAUDE.agentk.md
expect_fail "a pointer file with the suffix is caught" "$V" "cmd/api/CLAUDE.agentk.md must keep its exact name"

mkdir "$WORK/ownreadme" && git -C "$WORK/ownreadme" init -q
mkdir -p "$WORK/ownreadme/svc"; echo "# Ours" > "$WORK/ownreadme/README.md"; echo "# Svc, ours" > "$WORK/ownreadme/svc/README.md"
echo "# Guide" > "$WORK/ownreadme/CONTRIBUTING.md"
before=$(cd "$WORK/ownreadme" && cat README.md svc/README.md CONTRIBUTING.md | cksum)
sh "$KIT/install.sh" "$WORK/ownreadme" > /dev/null 2>&1; sh "$KIT/install.sh" --share none "$WORK/ownreadme" > /dev/null 2>&1
sh "$KIT/install.sh" --share agent "$WORK/ownreadme" > /dev/null 2>&1
after=$(cd "$WORK/ownreadme" && cat README.md svc/README.md CONTRIBUTING.md | cksum)
[ "$before" = "$after" ] && ok "install and upgrades never touch your Markdown files" || bad "install and upgrades never touch your Markdown files"

V=$(variant oldstyle); echo "x" > "$V/.agents/kit/writing-style.md"; sh "$KIT/install.sh" "$V" > /dev/null 2>&1
[ ! -e "$V/.agents/kit/writing-style.md" ] && [ -f "$V/.agents/kit/writing-style.agentk.md" ] &&
  ok "upgrade replaces writing-style.md with writing-style.agentk.md" || bad "upgrade replaces writing-style.md with writing-style.agentk.md"

V=$(variant yourreadme); echo "// x" >> "$V/internal/store/store.go"; echo "# Store, ours" > "$V/internal/store/README.md"
git_quiet -C "$V" add -A; git_quiet -C "$V" commit -m "code and our README"
[ "$(cd "$V" && sh .agents/kit/queue.sh count)" = 0 ] && ok "queue: updating your own README counts as docs" || bad "queue: updating your own README counts as docs"
echo "// y" >> "$V/internal/store/store.go"; echo "More." >> "$V/internal/store/README.md"
echo "x" >> "$V/internal/store/README.agentk.md"; git_quiet -C "$V" commit --no-verify -am "more"
echo "// z" >> "$V/internal/store/store.go"; git_quiet -C "$V" commit --no-verify -am "code only"
out=$(cd "$V" && sh .agents/kit/stale.sh)
printf '%s' "$out" | grep -q "^internal/store/README.agentk.md	.*	kit$" && printf '%s' "$out" | grep -q "^internal/store/README.md	.*	yours$" &&
  ok "stale.sh labels kit docs and your docs" || bad "stale.sh labels kit docs and your docs" "$out"
