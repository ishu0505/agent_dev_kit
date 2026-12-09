#!/bin/sh
# End-to-end tests: install the kit into throwaway repos, then check that
# check.sh passes on a correct repo and names the fix for each known gap,
# that upgrades keep repo-owned files, and that both hooks block.
#
# Usage: sh tests/run.sh   (needs sh, git, Python 3; no network)
# Runs on macOS, Linux and Windows (Git Bash); CI runs all three.

set -u
KIT=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
PASSED=0
FAILED=0

ok() { PASSED=$((PASSED + 1)); echo "ok   $1"; }
bad() { FAILED=$((FAILED + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/     /'; }
git_quiet() { git -c user.name=test -c user.email=test@example.com "$@" >/dev/null 2>&1; }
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

new_repo() {  # new_repo <name>: an empty git repo with the kit installed
  mkdir "$WORK/$1" && git -C "$WORK/$1" init -q
  sh "$KIT/install.sh" "$WORK/$1" > "$WORK/$1.install.log" 2>&1
}

write_map() {  # write_map <folder> <one-line purpose>: AGENTS.md + README.agentk.md + CLAUDE.md
  printf '# %s\n\n%s\n\n## Further reading\n\n- `README.agentk.md` — details\n' "$(basename "$1")" "$2" > "$1/AGENTS.md"
  printf '# %s\n\n%s\n' "$(basename "$1")" "$2" > "$1/README.agentk.md"
  echo "@AGENTS.md" > "$1/CLAUDE.md"
}

# --- Empty repo -------------------------------------------------------------
new_repo empty
R="$WORK/empty"
expect_fail "empty repo: install alone asks for the root map" "$R" "AGENTS.md is missing"
# A link on macOS and Linux; a copy where symlinks fail (Windows).
grep -qE "linked .claude/skills|copied .agents/skills -> .claude/skills" "$WORK/empty.install.log" &&
  ok "install creates .claude/skills" || bad "install creates .claude/skills" "$(cat "$WORK/empty.install.log")"
printf '# empty\n\nA new project.\n\n| Path | What | Read first |\n|---|---|---|\n| `DECISIONS.agentk.md` | Lineage | |\n' > "$R/AGENTS.md"
echo "@AGENTS.md" > "$R/CLAUDE.md"
cp "$KIT/templates/docs/DECISIONS.md" "$R/DECISIONS.agentk.md"
git_quiet -C "$R" add -A
expect_pass "empty repo: root map + decisions pass" "$R"

# --- Go repo ----------------------------------------------------------------
new_repo go
R="$WORK/go"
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
git_quiet -C "$R" add -A
git_quiet -C "$R" commit -m init
expect_pass "go repo: correct setup passes" "$R"

variant() {  # variant <name>: a copy of the passing Go repo to break
  cp -R "$WORK/go" "$WORK/$1"
  echo "$WORK/$1"
}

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

# --- Windows, macOS and Linux ----------------------------------------------
V=$(variant copymode); edit 's/^SKILLS_LINK=.*/SKILLS_LINK="copy"/' "$V/.agents/agent-kit.conf"
(cd "$V" && sh .agents/kit/sync-skills.sh >/dev/null); git_quiet -C "$V" add -A
expect_pass "copy mode: synced copy passes" "$V"
echo "new step" >> "$V/.agents/skills/scaffold/SKILL.md"
expect_fail "copy mode: edited skill not synced" "$V" "out of sync"
(cd "$V" && sh .agents/kit/sync-skills.sh >/dev/null); git_quiet -C "$V" add -A
expect_pass "copy mode: sync-skills.sh repairs it" "$V"

mkdir -p "$WORK/nolinks"; printf '#!/bin/sh\nexit 1\n' > "$WORK/nolinks/ln"; chmod +x "$WORK/nolinks/ln"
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

# --- Share modes --------------------------------------------------------------
mode_repo() {  # mode_repo <mode>: a new repo in that share mode, maps written, all staged
  R="$WORK/mode-$1"
  mkdir "$R" && git -C "$R" init -q
  sh "$KIT/install.sh" --share "$1" "$R" > "$WORK/mode-$1.log" 2>&1
  printf '# m\n\nA repo.\n' > "$R/AGENTS.md"; echo "@AGENTS.md" > "$R/CLAUDE.md"
  cp "$KIT/templates/docs/DECISIONS.md" "$R/DECISIONS.agentk.md"
  mkdir -p "$R/learning_docs" "$R/svc"; echo "# Overview" > "$R/learning_docs/00-overview.agentk.md"
  echo "# Svc" > "$R/svc/README.agentk.md"; echo "# Ours" > "$R/README.md"
  echo "package main" > "$R/main.go"
  git_quiet -C "$R" add -A
}
staged() { git -C "$1" diff --cached --name-only; }  # staged <repo>
has() { staged "$1" | grep -qx "$2"; }               # has <repo> <path>

mode_repo agent; R="$WORK/mode-agent"
expect_pass "share agent: checks pass" "$R"
has "$R" AGENTS.md && has "$R" .agents/kit/check.sh && ! has "$R" learning_docs/00-overview.agentk.md &&
  ok "share agent: agent files staged, learning docs not" || bad "share agent: agent files staged, learning docs not" "$(staged "$R")"

mode_repo all; R="$WORK/mode-all"
expect_pass "share all: checks pass" "$R"
has "$R" AGENTS.md && has "$R" learning_docs/00-overview.agentk.md &&
  ok "share all: agent files and learning docs staged" || bad "share all: agent files and learning docs staged" "$(staged "$R")"

mode_repo learning; R="$WORK/mode-learning"
expect_pass "share learning: checks pass" "$R"
has "$R" learning_docs/00-overview.agentk.md && has "$R" main.go && has "$R" README.md && [ -z "$(staged "$R" | grep -E '\.agentk\.md$' | grep -v '^learning_docs/')" ] && [ -z "$(staged "$R" | grep -E '^(AGENTS|CLAUDE|DECISIONS)\.md$|^\.(agents|claude|codex|githooks)/|^\.git(ignore|attributes)$')" ] &&
  ok "share learning: learning docs staged, no agent file or kit rule" || bad "share learning: learning docs staged, no agent file or kit rule" "$(staged "$R")"
git_quiet -C "$R" commit -m first && ok "share learning: pre-commit runs from local files" || bad "share learning: pre-commit runs from local files"

mode_repo none; R="$WORK/mode-none"
expect_pass "share none: checks pass" "$R"
[ "$(staged "$R" | tr '\n' ' ')" = "README.md main.go " ] && ok "share none: only code and your README are staged" || bad "share none: only code and your README are staged" "$(staged "$R")"
git_quiet -C "$R" add -f AGENTS.md
expect_fail "share none: a force-added map is caught" "$R" "keeps agent files local"
if git_quiet -C "$R" commit -m leak; then bad "share none: pre-commit blocks the leak"; else ok "share none: pre-commit blocks the leak"; fi

V=$(variant teamswitch); git -C "$V" config user.email me@example.com  # someone else committed the maps
sh "$KIT/install.sh" --share none "$V" > "$WORK/teamswitch.log" 2>&1
grep -q "WARNING: other people committed" "$WORK/teamswitch.log" && ! grep -q "run  git rm -r --cached" "$WORK/teamswitch.log" &&
  ok "switch to none: warns before untracking teammates' files" || bad "switch to none: warns before untracking teammates' files" "$(cat "$WORK/teamswitch.log")"
sh "$KIT/install.sh" --share none --confirm-untrack "$V" > "$WORK/teamswitch2.log" 2>&1
grep -q "run  git rm -r --cached" "$WORK/teamswitch2.log" && ok "switch to none: --confirm-untrack prints the command" || bad "switch to none: --confirm-untrack prints the command" "$(cat "$WORK/teamswitch2.log")"

V=$(variant switch)   # the committed Go repo (share agent) moves to share none
git -C "$V" config user.email test@example.com  # the only author
sh "$KIT/install.sh" --share none "$V" > "$WORK/switch.log" 2>&1
grep -q "git rm -r --cached" "$WORK/switch.log" && ok "switch to none: install says how to untrack" || bad "switch to none: install says how to untrack" "$(cat "$WORK/switch.log")"
expect_fail "switch to none: tracked agent files are caught" "$V" "keeps agent files local"
(cd "$V" && set -f && git rm -r --cached -q --ignore-unmatch -- AGENTS.md ':(glob)**/AGENTS.md' CLAUDE.md ':(glob)**/CLAUDE.md' DECISIONS.agentk.md PLAN.agentk.md ':(glob)**/*.agentk.md' .agents .claude .codex .gemini .githooks .gitattributes 2>/dev/null; true)
expect_pass "switch to none: passes once untracked" "$V"

# --- Skills the repo edited or owns are never lost ---------------------------
KIT2="$WORK/kit2"; cp -R "$KIT" "$KIT2"; echo "- a step added in a newer kit" >> "$KIT2/templates/skills/scaffold/SKILL.md"
skill_is() { grep -q "$2" "$1/.agents/skills/scaffold/SKILL.md"; }  # skill_is <repo> <text>
incoming() { echo "$(git -C "$1" rev-parse --absolute-git-dir)/agent-kit/incoming/scaffold"; }

V=$(variant untouched); sh "$KIT2/install.sh" "$V" > /dev/null 2>&1
skill_is "$V" "a step added in a newer kit" && ok "unedited kit skill takes the new version" || bad "unedited kit skill takes the new version"

V=$(variant edited); echo "- our own step" >> "$V/.agents/skills/scaffold/SKILL.md"
sh "$KIT/install.sh" "$V" > "$WORK/edited.log" 2>&1
skill_is "$V" "our own step" && [ ! -d "$(incoming "$V")" ] && ok "edited skill kept when the kit has no newer version" || bad "edited skill kept when the kit has no newer version" "$(cat "$WORK/edited.log")"
sh "$KIT2/install.sh" "$V" > "$WORK/edited2.log" 2>&1
skill_is "$V" "our own step" && ! skill_is "$V" "a step added in a newer kit" && grep -q "a step added in a newer kit" "$(incoming "$V")/SKILL.md" &&
  grep -q "Merge the new kit version" "$WORK/edited2.log" && ok "edited skill kept; newer kit version waits in incoming" || bad "edited skill kept; newer kit version waits in incoming" "$(cat "$WORK/edited2.log")"
[ ! -e "$V/.agents/skills/scaffold.kit-new" ] && [ -z "$(ls "$V/.agents/skills" | grep -v -E '^(docs-sync|learning-docs|lineage|scaffold|catch-up|wrap-up|explain-diff|explain-d-ez|explain-d-in|todo|ws-goals|orca|orca-pod|orca-dig|pod-add|contract-map|organize-braindump|arch-emulator|repo-md-sync|use-adkit|portfolio-update|force-learn|force-learn-deep|interrogate|blast-radius|formal-verify|correct|architect|refactor)$')" ] &&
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
std_line='1\. \*\*Simplicity Over Cleverness (KISS):\*\*'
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
printf '%s\n' "$out" | head -1 | grep -q "\"agent-kit $ver · repo: $(basename "$V") · level: repo · map: AGENTS.md (via CLAUDE.md)\"" &&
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
[ -f "$R/.claude/skills/use-adkit/SKILL.md" ] && grep -q 'session-start.sh --load' "$KIT/templates/skills/use-adkit/SKILL.md" &&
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
transcript() {  # transcript <file> <tool name>
  printf '%s\n' '{"type":"user","message":{"content":"go"}}' \
    "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"tool_use\",\"name\":\"$2\",\"input\":{\"command\":\"x\"}}]}}" > "$1"
}
hook() {  # hook <repo> <transcript> <session> [--baseline]: the hook's output
  echo "{\"transcript_path\":\"$(native "$2")\",\"cwd\":\"$(native "$1/cmd")\",\"session_id\":\"$3\"}" |
    (cd "$1" && sh .agents/kit/stop-hook.sh ${4:-})
}
transcript "$WORK/bash.jsonl" Bash
transcript "$WORK/read.jsonl" Read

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

# Standalone pod-add inside a single repo (including beside team-repo cleanliness).
out=$(cd "$B" && sh .agents/skills/pod-add/pod.sh add "$WS/front" "$WS/back" 2>&1)
[ -f "$B/.git/agent-kit/pod-repos" ] && [ -f "$B/.claude/settings.local.json" ] &&
  [ -z "$(git -C "$B" status --porcelain)" ] &&
  (cd "$B" && sh .agents/skills/pod-add/pod.sh open --dry-run agy) | grep -q '^agy --add-dir .*/ws/front --add-dir .*/ws/back$' &&
  ok "pod-add: standalone repo mounts sibling repos zero-copy and keeps beside repo clean" ||
  bad "pod-add: standalone repo mounts sibling repos zero-copy and keeps beside repo clean" "$out / $(git -C "$B" status --porcelain)"
(cd "$B" && sh .agents/skills/pod-add/pod.sh drop back > /dev/null && sh .agents/skills/pod-add/pod.sh drop front > /dev/null)
[ ! -f "$B/.git/agent-kit/pod-repos" ] && ok "pod-drop: cleans pod-repos when empty" || bad "pod-drop: cleans pod-repos when empty"

printf 'LINKS="back:api.yaml>front:src/api"\n' >> "$WS/.agent-workspace/workspace.conf"
ev="{\"session_id\":\"w1\",\"cwd\":\"$(native "$WS")\"}"
out=$(echo "$ev" | sh "$WS/.agent-workspace/kit/ws-hook.sh" session-start)
printf '%s' "$out" | grep -q 'no answer yet about the kit for: back\.' &&
  ok "workspace: session start names repos without an answer" || bad "workspace: session start names repos without an answer" "$out"
[ "$(printf '%s\n' "$out" | grep -c "$std_line")" = 1 ] &&
  ok "workspace: session start prints the coding standard once" || bad "workspace: session start prints the coding standard once" "$out"
[ "$(printf '%s\n' "$out" | grep -c 'level: ')" = 1 ] && printf '%s\n' "$out" | head -1 | grep -q 'level: workspace · map: WORKSPACE.agentk.md · repos with the kit: front ' &&
  ok "workspace: one session line, at the workspace level, with each repo's kit version" || bad "workspace: one session line, at the workspace level, with each repo's kit version" "$out"
out=$(echo "$ev" | sh "$WS/.agent-workspace/kit/ws-hook.sh" turn)
printf '%s' "$out" | grep -q 'start every reply with this one line: "agent-kit .* · level: workspace' && printf '%s' "$out" | grep -q 'agent-kit used: maps' &&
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

# --- Map warning rows, task files, candidates -----------------------------------
V=$(variant warn)
mkdir -p "$V/internal/store/fixtures" "$V/internal/store_legacy" "$V/web/__snapshots__/deep" "$V/config"
echo '{}' > "$V/internal/store/fixtures/a.json"; printf 'package old\n' > "$V/internal/store_legacy/old.go"
echo x > "$V/web/__snapshots__/deep/a.snap"; echo 'topic: orders' > "$V/config/topics.yaml"
printf '\n## Do not read unless asked\n- `fixtures/` — test data\n## Lookalikes\n- `internal/store/`, not `internal/store_legacy/` — the old copy is not wired in\n' >> "$V/internal/store/AGENTS.md"
printf '\n## Do not read unless asked\n- `**/__snapshots__/` — test snapshots\n## Hidden links\n- `config/topics.yaml` → `cmd/api/main.go` — the topic name is read as text\n' >> "$V/AGENTS.md"
edit 's#^MAP_EXEMPT=""#MAP_EXEMPT="internal/store_legacy"#' "$V/.agents/agent-kit.conf"  # an old copy needs no map
git_quiet -C "$V" add -A; git_quiet -C "$V" commit --no-verify -m warn
expect_pass "warning rows: folder, root and ** glob paths pass" "$V"
out=$(cd "$V" && sh .agents/kit/check.sh --links)
[ "$out" = "$(printf 'AGENTS.md\t%s\tconfig/topics.yaml\tcmd/api/main.go' "$(grep -n 'config/topics.yaml' "$V/AGENTS.md" | cut -d: -f1)")" ] &&
  ok "check.sh --links prints each Hidden links row from the root" || bad "check.sh --links prints each Hidden links row from the root" "$out"
out=$(cd "$V" && sh .agents/kit/check.sh --anchors AGENTS.md internal/store/AGENTS.md)
! printf '%s' "$out" | grep -q 'fixtures\|store_legacy\|topics.yaml' &&
  ok "warning rows are not docs anchors (editing those paths asks for no docs step)" || bad "warning rows are not docs anchors (editing those paths asks for no docs step)" "$out"
hook "$V" "$WORK/read.jsonl" w1 --baseline
echo 'topic: orders2' > "$V/config/topics.yaml"
out=$(hook "$V" "$WORK/bash.jsonl" w1)
printf '%s' "$out" | grep -q 'cmd/api/main.go. depends on it' &&
  ok "stop hook: a changed Hidden links source names the file that depends on it" || bad "stop hook: a changed Hidden links source names the file that depends on it" "$out"
echo 'topic: orders3' > "$V/config/topics.yaml"
out=$(hook "$V" "$WORK/bash.jsonl" w1)
[ -z "$out" ] && ok "stop hook: each hidden link is named once per session" || bad "stop hook: each hidden link is named once per session" "$out"
hook "$V" "$WORK/read.jsonl" w2 --baseline
echo 'topic: orders4' > "$V/config/topics.yaml"; echo '// topic' >> "$V/cmd/api/main.go"
out=$(hook "$V" "$WORK/bash.jsonl" w2)
! printf '%s' "$out" | grep -q 'Hidden links' &&
  ok "stop hook: no hidden-link reminder when the turn changed both sides" || bad "stop hook: no hidden-link reminder when the turn changed both sides" "$out"
V2="$WORK/warngone"; cp -R "$V" "$V2"; rm -rf "$V2/internal/store_legacy"
expect_fail "warning rows: a stale row fails with its fix" "$V2" "warning row for a missing path: internal/store_legacy"

out=$(cd "$V" && sh .agents/kit/candidates.sh)
printf '%s' "$out" | grep -q "^skip	internal/store/fixtures/	" &&
  printf '%s' "$out" | grep -q "^lookalike	internal/store_legacy/	looks like internal/store/" &&
  printf '%s' "$out" | grep -q "^skip	web/__snapshots__/	" &&
  ! printf '%s' "$out" | grep -q "__snapshots__/deep" &&
  ok "candidates.sh finds test data and an old copy, and folds what is inside" || bad "candidates.sh finds test data and an old copy, and folds what is inside" "$out"
printf '// Code generated by protoc-gen-go. DO NOT EDIT.\npackage store\n' > "$V/internal/store/x.pb.go"
printf '# notes\n\nWe do not edit this by hand.\n' > "$V/internal/store/notes.txt"
printf 'package store\n// hand-written\n' > "$V/internal/store/rules.go"
for i in 1 2 3 4 5 6; do echo "// $i" >> "$V/internal/store/rules.go"; done; echo '// DO NOT EDIT' >> "$V/internal/store/rules.go"
git_quiet -C "$V" add -A; before=$(git -C "$V" status --porcelain | cksum)
out=$(cd "$V" && sh .agents/kit/candidates.sh internal/store)
printf '%s' "$out" | grep -q "^skip	internal/store/x.pb.go	" && ! printf '%s' "$out" | grep -q 'rules.go\|notes.txt' &&
  [ "$(git -C "$V" status --porcelain | cksum)" = "$before" ] &&
  ok "candidates.sh: generated files by name and header, scoped to a folder, changes nothing" || bad "candidates.sh: generated files by name and header, scoped to a folder, changes nothing" "$out"

V=$(variant tasks)
out=$(cd "$V" && sh .agents/kit/task.sh new "Fix Login timeout")
[ "$out" = ".agents/work/fix-login-timeout.agentk.md" ] && grep -q '^Branch: ' "$V/$out" && grep -q '^# Task: Fix Login timeout' "$V/$out" &&
  ok "task.sh new: a file from the template, named from the words" || bad "task.sh new: a file from the template, named from the words" "$out"
git -C "$V" check-ignore -q "$V/.agents/work/fix-login-timeout.agentk.md" && [ -z "$(git -C "$V" status --porcelain .agents)" ] &&
  ok "task files are git-ignored (share mode agent)" || bad "task files are git-ignored (share mode agent)" "$(git -C "$V" status --porcelain)"
expect_pass "an open task file does not fail the checks" "$V"
edit 's/^<The next action, in one line.>$/Reproduce the timeout with the slow DB/' "$V/.agents/work/fix-login-timeout.agentk.md"
out=$(cd "$V" && sh .agents/kit/task.sh list)
printf '%s' "$out" | grep -q '^fix-login-timeout	active	.*	Reproduce the timeout with the slow DB$' &&
  ok "task.sh list: name, status, branch and next step" || bad "task.sh list: name, status, branch and next step" "$out"
out=$(cd "$V" && echo '{}' | sh .agents/kit/session-start.sh)
printf '%s' "$out" | grep -q 'open task file(s) in .agents/work/: fix-login-timeout (active' &&
  ok "session start names open task files" || bad "session start names open task files" "$out"
hook "$V" "$WORK/read.jsonl" t1 --baseline
touch -t 202001010000 "$V/.agents/work/fix-login-timeout.agentk.md"
echo "// x" >> "$V/cmd/api/main.go"
out=$(hook "$V" "$WORK/bash.jsonl" t1)
printf '%s' "$out" | grep -q 'fix-login-timeout.agentk.md. is the active task' &&
  ok "stop hook: asks to update an active task file the session has not touched" || bad "stop hook: asks to update an active task file the session has not touched" "$out"
echo "// y" >> "$V/cmd/api/main.go"
out=$(hook "$V" "$WORK/bash.jsonl" t1)
[ -z "$out" ] && ok "stop hook: asks for the task file once per session" || bad "stop hook: asks for the task file once per session" "$out"
hook "$V" "$WORK/read.jsonl" t2 --baseline
echo "- found it" >> "$V/.agents/work/fix-login-timeout.agentk.md"; echo "// z" >> "$V/cmd/api/main.go"
out=$(hook "$V" "$WORK/bash.jsonl" t2)
[ -z "$out" ] && ok "stop hook: an updated task file needs no reminder" || bad "stop hook: an updated task file needs no reminder" "$out"
git_quiet -C "$V" add -f .agents/work
expect_fail "a task file in git fails with its fix" "$V" "git rm -r --cached -q -- .agents/work"
git_quiet -C "$V" rm -r --cached -q .agents/work
out=$(cd "$V" && sh .agents/kit/task.sh close fix-login-timeout)
[ ! -e "$V/.agents/work" ] && [ -z "$(cd "$V" && sh .agents/kit/task.sh list)" ] &&
  ok "task.sh close deletes the file" || bad "task.sh close deletes the file" "$out"
for mode in none learning all; do
  R="$WORK/task-$mode"; mkdir "$R" && git -C "$R" init -q
  sh "$KIT/install.sh" --share "$mode" "$R" > /dev/null 2>&1
  (cd "$R" && sh .agents/kit/task.sh new probe >/dev/null); git_quiet -C "$R" add -A
  git -C "$R" check-ignore -q "$R/.agents/work/probe.agentk.md" && ! staged "$R" | grep -q '.agents/work' &&
    ok "task files stay local in share mode $mode" || bad "task files stay local in share mode $mode"
done
out=$(cd "$B" && sh .agents/kit/task.sh new probe) && git -C "$B" check-ignore -q "$B/$out" &&
  [ -z "$(git -C "$B" status --porcelain)" ] && (cd "$B" && sh .agents/kit/task.sh close probe >/dev/null) &&
  ok "task files stay local in a team repo (beside mode)" || bad "task files stay local in a team repo (beside mode)" "$(git -C "$B" status --porcelain)"

# --- Todo list -------------------------------------------------------------------
V=$(variant todo)
[ -z "$(cd "$V" && echo '{}' | sh .agents/kit/session-start.sh | grep 'TODO\.agentk')" ] &&
  ok "session start: no todo line when the list is empty" || bad "session start: no todo line when the list is empty"
out=$(cd "$V" && sh .agents/kit/todo.sh add experiment "Try batch size 32" && sh .agents/kit/todo.sh add bug "Fix the login | timeout" &&
  sh .agents/kit/todo.sh add task Third)
[ "$out" = "T-001
T-002
T-003" ] && grep -q '^Next ID: 4$' "$V/TODO.agentk.md" &&
  ok "todo.sh add: numbered items from the template" || bad "todo.sh add: numbered items from the template" "$out"
out=$(cd "$V" && sh .agents/kit/todo.sh add idea "x" 2>&1); code=$?
[ "$code" -eq 2 ] && printf '%s' "$out" | grep -q 'use one of: task bug chore experiment' &&
  ok "todo.sh add: an unknown category fails with its fix" || bad "todo.sh add: an unknown category fails with its fix" "$out"
(cd "$V" && sh .agents/kit/todo.sh set t-2 doing >/dev/null && sh .agents/kit/todo.sh done 3 >/dev/null)
out=$(cd "$V" && sh .agents/kit/todo.sh add chore Fourth && sh .agents/kit/todo.sh list)
[ "$out" = "T-004
T-001	experiment	open	Try batch size 32
T-002	bug	doing	Fix the login | timeout
T-004	chore	open	Fourth" ] &&
  ok "todo.sh set, done and list; a deleted ID is never reused" || bad "todo.sh set, done and list; a deleted ID is never reused" "$out"
[ "$(cd "$V" && sh .agents/kit/todo.sh list doing | cut -f1)" = "T-002" ] && (cd "$V" && sh .agents/kit/todo.sh show T-002 | grep -q '^Status: doing$') &&
  ok "todo.sh list <status> and show" || bad "todo.sh list <status> and show"
out=$(cd "$V" && echo '{}' | sh .agents/kit/session-start.sh)
printf '%s' "$out" | grep -q 'agent-kit: 3 todo(s) in TODO.agentk.md (1 experiment, 1 bug, 1 chore); doing: T-002' &&
  ok "session start counts the todo list" || bad "session start counts the todo list" "$out"
edit 's/$/\r/' "$V/TODO.agentk.md"
[ "$(cd "$V" && sh .agents/kit/todo.sh list | wc -l | tr -d ' ')" = 3 ] && (cd "$V" && sh .agents/kit/todo.sh set 1 doing >/dev/null) &&
  ! grep -q "$(printf '\r')" "$V/TODO.agentk.md" &&
  ok "todo.sh reads a CRLF file and writes it back plain" || bad "todo.sh reads a CRLF file and writes it back plain"
git -C "$V" check-ignore -q "$V/TODO.agentk.md" && bad "the todo list is pushed in share mode agent" || ok "the todo list is pushed in share mode agent"
expect_pass "a clean todo list passes" "$V"
edit 's/^Refs:$/Refs: `cmd\/api\/`, `gone\/old.py`/' "$V/TODO.agentk.md"
out=$(cd "$V" && sh .agents/kit/check.sh 2>&1) &&
  printf '%s' "$out" | grep -q 'WARN TODO.agentk.md: T-001 refers to gone/old.py' && ! printf '%s' "$out" | grep -q 'cmd/api/,' &&
  ok "a todo ref that no longer exists warns, never blocks" || bad "a todo ref that no longer exists warns, never blocks" "$out"
edit 's/^Category: chore$/Category: someday/' "$V/TODO.agentk.md"
expect_fail "a todo with an unknown category fails with its fix" "$V" 'or add it to TODO_CATEGORIES'
for mode in none learning; do
  R="$WORK/todo-$mode"; mkdir "$R" && git -C "$R" init -q
  sh "$KIT/install.sh" --share "$mode" "$R" > /dev/null 2>&1
  (cd "$R" && sh .agents/kit/todo.sh add task probe >/dev/null)
  git -C "$R" check-ignore -q "$R/TODO.agentk.md" &&
    ok "the todo list stays local in share mode $mode" || bad "the todo list stays local in share mode $mode"
done
(cd "$B" && sh .agents/kit/todo.sh add task probe >/dev/null) && git -C "$B" check-ignore -q "$B/TODO.agentk.md" &&
  [ -z "$(git -C "$B" status --porcelain)" ] && rm -f "$B/TODO.agentk.md" &&
  ok "the todo list stays local in a team repo (beside mode)" || bad "the todo list stays local in a team repo (beside mode)" "$(git -C "$B" status --porcelain)"

# --- Antigravity hooks (agy CLI, IDE, app) ----------------------------------------
for python in python3 python; do command -v "$python" >/dev/null 2>&1 && break; done
V=$(variant agy)
CMD_START=$("$python" -c 'import json, sys; print(json.load(open(sys.argv[1]))["agent-kit"]["SessionStart"][0]["command"])' "$V/.agents/hooks.json" 2>/dev/null)
CMD_STOP=$("$python" -c 'import json, sys; print(json.load(open(sys.argv[1]))["agent-kit"]["Stop"][0]["command"])' "$V/.agents/hooks.json" 2>/dev/null)
[ -n "$CMD_START" ] && [ -n "$CMD_STOP" ] &&
  ok "install writes .agents/hooks.json for Antigravity" || bad "install writes .agents/hooks.json for Antigravity"
(cd "$V" && sh .agents/kit/todo.sh add bug 'a "quoted" title' >/dev/null)
AGY_EVENT="{\"conversationId\": \"agy1\", \"workspacePaths\": [\"$(native "$V")\"]}"
out=$(cd "$V" && printf '%s' "$AGY_EVENT" | sh -c "$CMD_START")
printf '%s' "$out" | "$python" -c 'import json, sys; m = json.load(sys.stdin)["injectSteps"][0]["systemMessage"]["systemMessage"]; assert "1 todo(s)" in m and "coding standard" in m' 2>/dev/null &&
  ok "Antigravity session start: the kit's lines as one valid system message" || bad "Antigravity session start: the kit's lines as one valid system message" "$out"
printf '| `nope/` | gone | |\n' >> "$V/AGENTS.md"
AGY_STOP="{\"conversationId\": \"agy1\", \"workspacePaths\": [\"$(native "$V")\"], \"terminationReason\": \"model_stop\", \"fullyIdle\": true}"
first=$(cd "$V" && printf '%s' "$AGY_STOP" | sh -c "$CMD_STOP")
second=$(cd "$V" && printf '%s' "$AGY_STOP" | sh -c "$CMD_STOP")
printf '%s' "$first" | grep -q '"decision": "continue"' && printf '%s' "$first" | grep -q 'names a missing path: nope' && [ -z "$second" ] &&
  ok "Antigravity stop: continue with the failing check, then let the next stop through" || bad "Antigravity stop: continue with the failing check, then let the next stop through" "$first | $second"
out=$(cd "$V" && printf '%s' "{\"conversationId\": \"agy2\", \"workspacePaths\": [\"$(native "$V")\"], \"terminationReason\": \"error\"}" | sh -c "$CMD_STOP")
[ -z "$out" ] && ok "Antigravity stop: never pushes on after an error" || bad "Antigravity stop: never pushes on after an error" "$out"
V=$(variant agyown); printf '{"mine": {}}\n' > "$V/.agents/hooks.json"
out=$(sh "$KIT/install.sh" "$V" 2>&1)
printf '%s' "$out" | grep -q 'merge the "agent-kit" entry' && grep -q '"mine"' "$V/.agents/hooks.json" && ! grep -q agy-hook "$V/.agents/hooks.json" &&
  ok "an existing .agents/hooks.json is kept, with a note to merge" || bad "an existing .agents/hooks.json is kept, with a note to merge" "$out"
out=$(cd "$B" && printf '{"conversationId": "agyB", "workspacePaths": ["%s"]}' "$(native "$B")" | sh .agents/kit/agy-hook.sh session-start)
printf '%s' "$out" | grep -q 'your map here is AGENTS.agentk.md' &&
  ok "Antigravity session start in a team repo points to your map" || bad "Antigravity session start in a team repo points to your map" "$out"
[ -f "$B/.agents/hooks.json" ] && git -C "$B" check-ignore -q "$B/.agents/hooks.json" &&
  ok "Antigravity hooks stay local in a team repo (beside mode)" || bad "Antigravity hooks stay local in a team repo (beside mode)"

# --- Explanation skills ----------------------------------------------------------
R="$WORK/go"
for skill in explain-d-ez explain-d-in; do
  [ -f "$R/.agents/skills/$skill/SKILL.md" ] && [ -f "$R/.claude/skills/$skill/SKILL.md" ] &&
    grep -q "^name: $skill\$" "$R/.agents/skills/$skill/SKILL.md" &&
    ok "$skill: installed for every agent, name matches its folder" || bad "$skill: installed for every agent, name matches its folder"
done
for skill in explain-d-ez explain-d-in learning-docs; do
  grep -q 'explain-standard.agentk.md' "$KIT/templates/skills/$skill/SKILL.md" &&
    ok "$skill follows the explanation standard" || bad "$skill follows the explanation standard"
done
grep -q 'Explain this at about 80% of the way to ASD-STE100' "$R/.agents/kit/explain-standard.agentk.md" &&
  ok "the explanation standard is installed with the user's words" || bad "the explanation standard is installed with the user's words"
! grep -q 'explain-standard' "$KIT/templates/skills/explain-diff/SKILL.md" &&
  ok "explain-diff keeps its own rules (for comparison)" || bad "explain-diff keeps its own rules (for comparison)"
SKEL="$KIT/templates/skills/explain-d-in/page-skeleton.html"
! grep -qi '<script[^>]*src=' "$SKEL" && grep -q 'white-space: pre' "$SKEL" &&
  ok "explain-d-in skeleton: no outside scripts, code keeps its newlines" || bad "explain-d-in skeleton: no outside scripts, code keeps its newlines"
for python in python3 python; do command -v "$python" >/dev/null 2>&1 && break; done
awk '/id="quiz-data"/ { on = 1; next } on && /<\/script>/ { exit } on { print }' "$SKEL" |
  "$python" -c 'import json, sys; d = json.load(sys.stdin); assert {"level", "q", "options", "answer", "why"} <= set(d[0])' 2>/dev/null &&
  awk '/id="sim-data"/ { on = 1; next } on && /<\/script>/ { exit } on { print }' "$SKEL" |
  "$python" -c 'import json, sys; d = json.load(sys.stdin); ids = {n["id"] for n in d["nodes"]}; assert d["enabled"] and d["cases"] and all(e["from"] in ids and e["to"] in ids for e in d["edges"])' 2>/dev/null &&
  grep -q 'data-sim-step' "$SKEL" &&
  ok "explain-d-in skeleton: valid quiz and Before/After diff sim-data JSON with hunk links" || bad "explain-d-in skeleton: valid quiz and Before/After diff sim-data JSON with hunk links"

# --- On-request simulator, pod, contract & architecture skills ---
for skill in orca orca-pod orca-dig pod-add contract-map organize-braindump arch-emulator; do
  [ -f "$R/.agents/skills/$skill/SKILL.md" ] && [ -f "$R/.claude/skills/$skill/SKILL.md" ] &&
    grep -q "^name: $skill\$" "$R/.agents/skills/$skill/SKILL.md" &&
    ok "$skill: installed for every agent, name matches its folder" || bad "$skill: installed for every agent, name matches its folder"
  grep '^description:' "$KIT/templates/skills/$skill/SKILL.md" | grep -q "ONLY when the user names it\|never start it without the user's yes" &&
    ok "$skill runs only on the user's request" || bad "$skill runs only on the user's request"
done
for skill in orca orca-pod orca-dig arch-emulator; do
  grep -q 'explain-standard.agentk.md' "$KIT/templates/skills/$skill/SKILL.md" &&
    ok "$skill follows the explanation standard" || bad "$skill follows the explanation standard"
  SKEL="$KIT/templates/skills/$skill/page-skeleton.html"
  ! grep -qi '<script[^>]*src=' "$SKEL" && ! grep -qi '<link[^>]*stylesheet' "$SKEL" && grep -q 'white-space: pre' "$SKEL" &&
    ok "$skill skeleton: self-contained, code keeps its newlines" || bad "$skill skeleton: self-contained, code keeps its newlines"
  for block in sim-data quiz-data emulator-data dig-data; do
    grep -q "id=\"$block\"" "$SKEL" || continue
    awk -v id="$block" '$0 ~ "id=\"" id "\"" { on = 1; next } on && /<\/script>/ { exit } on { print }' "$SKEL" |
      "$python" -c 'import json, sys; d = json.load(sys.stdin)
if isinstance(d, dict) and "nodes" in d:
    ids = {n["id"] for n in d["nodes"]}
    assert all(e["from"] in ids and e["to"] in ids for e in d.get("edges", []))
    for f in d.get("flows", []):
        for sc in f.get("scenarios", []):
            assert all(s["from"] in ids and s["to"] in ids for s in sc.get("steps", []))' 2>/dev/null &&
      ok "$skill skeleton: the $block block is valid JSON and graph references resolve" || bad "$skill skeleton: the $block block is valid JSON and graph references resolve"
  done
done
if command -v node >/dev/null 2>&1; then
  for skel in "$KIT/templates/skills/orca/page-skeleton.html" "$KIT/templates/skills/orca-pod/page-skeleton.html" "$KIT/templates/skills/orca-dig/page-skeleton.html" "$KIT/templates/skills/explain-d-in/page-skeleton.html"; do
    awk '/^<script>$/ { on = 1; next } on && /^<\/script>$/ { exit } on { print }' "$skel" > "$WORK/skel_check.js"
    node --check "$WORK/skel_check.js" >/dev/null 2>&1 &&
      ok "$(basename "$(dirname "$skel")") skeleton: inline JS passes node --check" || bad "$(basename "$(dirname "$skel")") skeleton: inline JS passes node --check"
  done
  rm -f "$WORK/skel_check.js"
fi
! ls "$KIT/templates/skills/arch-emulator" | grep -v -E '^(SKILL\.md|.*\.agentk\.md|.*\.html)$' | grep -q '\.md$' &&
  ok "arch-emulator: its Markdown files end in .agentk.md" || bad "arch-emulator: its Markdown files end in .agentk.md"
for skill in docs-sync wrap-up; do
  grep -q 'orca/status.sh' "$KIT/templates/skills/$skill/SKILL.md" &&
    ok "$skill asks to sync a stale orca simulator" || bad "$skill asks to sync a stale orca simulator"
done

# --- On-request mastery skills: force-learn, force-learn-deep -------------------
for skill in force-learn force-learn-deep; do
  [ -f "$R/.agents/skills/$skill/SKILL.md" ] && [ -f "$R/.claude/skills/$skill/SKILL.md" ] &&
    grep -q "^name: $skill\$" "$R/.agents/skills/$skill/SKILL.md" &&
    ok "$skill: installed for every agent, name matches its folder" || bad "$skill: installed for every agent, name matches its folder"
  grep '^description:' "$KIT/templates/skills/$skill/SKILL.md" | grep -q "ONLY when the user names it" &&
    ok "$skill runs only on the user's request" || bad "$skill runs only on the user's request"
  grep -q '\.agents/work/learn-' "$KIT/templates/skills/$skill/SKILL.md" &&
    grep -q 'LEARNING_DIR' "$KIT/templates/skills/$skill/SKILL.md" &&
    ok "$skill uses .agents/work/ checklist and references learning docs" || bad "$skill uses .agents/work/ checklist and references learning docs"
done
grep -qi 'Never use multiple-choice questions' "$KIT/templates/skills/force-learn-deep/SKILL.md" &&
  ok "force-learn-deep forbids multiple-choice questions" || bad "force-learn-deep forbids multiple-choice questions"

# --- On-request engineering rigor skills: interrogate, blast-radius, formal-verify, correct, architect, refactor ---
for skill in interrogate blast-radius formal-verify correct architect refactor; do
  [ -f "$R/.agents/skills/$skill/SKILL.md" ] && [ -f "$R/.claude/skills/$skill/SKILL.md" ] &&
    grep -q "^name: $skill\$" "$R/.agents/skills/$skill/SKILL.md" &&
    ok "$skill: installed for every agent, name matches its folder" || bad "$skill: installed for every agent, name matches its folder"
  grep '^description:' "$KIT/templates/skills/$skill/SKILL.md" | grep -q "ONLY when the user names it" &&
    ok "$skill runs only on the user's request" || bad "$skill runs only on the user's request"
done
grep -q 'isolated attacker subagent' "$KIT/templates/skills/interrogate/SKILL.md" &&
  grep -q 'read existing review threads first' "$KIT/templates/skills/interrogate/SKILL.md" &&
  grep -q 'Amplified pre-existing code' "$KIT/templates/skills/interrogate/SKILL.md" &&
  grep -q 'Unproven leads' "$KIT/templates/skills/interrogate/SKILL.md" &&
  ok "interrogate covers isolated probes, PR review threads, amplified old code and capped unproven leads" ||
  bad "interrogate covers isolated probes, PR review threads, amplified old code and capped unproven leads"
grep -q 'coding-standard.agentk.md' "$KIT/templates/skills/refactor/SKILL.md" &&
  grep -qi 'explicit approval' "$KIT/templates/skills/refactor/SKILL.md" &&
  ok "refactor follows coding-standard.agentk.md and asks before deleting" || bad "refactor follows coding-standard.agentk.md and asks before deleting"
grep -q 'sync_commit' "$KIT/templates/skills/formal-verify/SKILL.md" &&
  grep -q 'TLA+' "$KIT/templates/skills/formal-verify/SKILL.md" &&
  grep -q 'Lean 4' "$KIT/templates/skills/formal-verify/SKILL.md" &&
  ok "formal-verify covers TLA+, Lean 4 and sync_commit drift tracking" || bad "formal-verify covers TLA+, Lean 4 and sync_commit drift tracking"
grep -q 'Benchmark and measurement vetting' "$KIT/templates/skills/arch-emulator/checklist.agentk.md" &&
  ok "arch-emulator checklist includes benchmark vetting" || bad "arch-emulator checklist includes benchmark vetting"
grep -q 'Property-Based Testing' "$KIT/templates/kit/coding-standard.agentk.md" &&
  grep -q 'No AI slop' "$KIT/templates/kit/writing-style.agentk.md" &&
  ok "coding and writing standards include PBT and anti-slop rules" || bad "coding and writing standards include PBT and anti-slop rules"

new_repo ix
I="$WORK/ix"
mkdir -p "$I/src" && printf 'def handle():\n    return 1\n' > "$I/src/api.py"
git_quiet -C "$I" add -A && git_quiet -C "$I" commit --no-verify -m "api [no-docs]"
c1=$(git -C "$I" rev-parse --short HEAD)
mkdir -p "$I/learning_docs/orca" "$I/learning_docs/interactive_l_docs" "$I/learning_docs/architecture"
printf -- '---\ntitle: Overview\nsource_paths: [src/]\nsource_commit: %s\n---\n\n# Overview\n' "$c1" > "$I/learning_docs/00-overview.agentk.md"
printf -- '---\ntitle: The API\nsource_paths: [src/]\nsource_commit: %s\n---\n\n# The API\n' "$c1" > "$I/learning_docs/01-api.agentk.md"
printf -- '---\ntitle: Review\nreviewed_commit: %s\nreviewed_paths: [src/]\n---\n\n# Review\n' "$c1" > "$I/learning_docs/architecture/2026-01-01-review.agentk.md"
STATUS=".agents/skills/orca/status.sh"
out=$(cd "$I" && sh "$STATUS")
printf '%s' "$out" | grep -q '^missing	learning_docs/orca/index.html	00-overview.agentk.md,01-api.agentk.md$' &&
  ok "orca status: learning docs without an orca simulator report missing" || bad "orca status: learning docs without an orca simulator report missing" "$out"
printf '%s' "$out" | grep -q 'architecture' &&
  bad "orca status: architecture reviews are not learning docs" "$out" || ok "orca status: architecture reviews are not learning docs"
printf '<html><head>\r\n<!-- agent-kit: orca built=2026-01-01 mode=learning sources=00-overview.agentk.md@%s,01-api.agentk.md@%s -->\r\n</head></html>\r\n' "$c1" "$c1" > "$I/learning_docs/orca/index.html"
out=$(cd "$I" && sh "$STATUS")
printf '%s' "$out" | grep -q '^current	learning_docs/orca/index.html	00-overview.agentk.md,01-api.agentk.md$' &&
  ok "orca status: multi-doc compressed simulator is current (CRLF too)" || bad "orca status: multi-doc compressed simulator is current (CRLF too)" "$out"
printf 'def handle():\n    return 2\n' > "$I/src/api.py"
git_quiet -C "$I" commit --no-verify -am "change [no-docs]"
c2=$(git -C "$I" rev-parse --short HEAD)
out=$(cd "$I" && sh "$STATUS")
printf '%s' "$out" | grep -q '^current	.*(learning doc stale)$' &&
  ok "orca status: says when an underlying learning doc is stale" || bad "orca status: says when an underlying learning doc is stale" "$out"
out=$(cd "$I" && sh .agents/kit/stale.sh)
printf '%s' "$out" | grep -q 'architecture\|interactive_l_docs\|/orca' &&
  bad "stale.sh skips architecture reviews and orca simulators" "$out" || ok "stale.sh skips architecture reviews and orca simulators"
edit "s/^source_commit: .*/source_commit: $c2/" "$I/learning_docs/01-api.agentk.md"
out=$(cd "$I" && sh "$STATUS")
printf '%s' "$out" | grep -q '^stale	learning_docs/orca/index.html	~01-api.agentk.md' &&
  ok "orca status: simulator is stale when one compressed learning doc updates" || bad "orca status: simulator is stale when one compressed learning doc updates" "$out"
sh "$KIT/doctor.sh" --stale "$I" | grep -q 'orca simulator: stale (~01-api.agentk.md' &&
  ok "doctor --stale: reports stale orca simulator" || bad "doctor --stale: reports stale orca simulator" "$(sh "$KIT/doctor.sh" --stale "$I")"
rm "$I/learning_docs/00-overview.agentk.md" "$I/learning_docs/01-api.agentk.md"
out=$(cd "$I" && sh "$STATUS")
printf '%s' "$out" | grep -q '^orphan	learning_docs/orca/index.html	00-overview.agentk.md,01-api.agentk.md$' &&
  ok "orca status: simulator whose learning docs are all gone is an orphan" || bad "orca status: simulator whose learning docs are all gone is an orphan" "$out"
printf '<html><head><!-- agent-kit: orca built=2026-01-01 mode=code source_commit=%s source_paths=src/ --></head></html>\n' "$c2" > "$I/learning_docs/orca/index.html"
(cd "$I" && sh "$STATUS") | grep -q '^current	learning_docs/orca/index.html	mode=code@' &&
  ok "orca status: mode=code simulator is current at its commit" || bad "orca status: mode=code simulator is current at its commit"
[ -z "$(git -C "$I" status --porcelain -- learning_docs)" ] &&
  ok "orca simulators and architecture reviews stay local in share mode agent" || bad "orca simulators and architecture reviews stay local in share mode agent" "$(git -C "$I" status --porcelain)"

# Multi-repo orca-pod status across zero-copy linked workspace repos.
WSPOD="$WORK/wspod"; mkdir -p "$WSPOD"
AGENT_KIT_STATE="$WORK/state"
export AGENT_KIT_STATE
(cd "$WSPOD" && sh "$KIT/templates/workspace/workspace.sh" init --name aipod > /dev/null 2>&1)
(cd "$WSPOD" && sh .agent-workspace/kit/workspace.sh add "$WS/front" "$WS/back" > /dev/null 2>&1)
POD_STATUS="$KIT/templates/skills/orca-pod/status.sh"
out=$(sh "$POD_STATUS" "$WSPOD")
printf '%s' "$out" | grep -q '^missing	\.agent-workspace/orca/index\.html	front,back$' &&
  ok "orca-pod status: workspace without pod page reports missing" || bad "orca-pod status: workspace without pod page reports missing" "$out"
sf=$(git -C "$WS/front" rev-parse --short HEAD); sb=$(git -C "$WS/back" rev-parse --short HEAD)
mkdir -p "$WSPOD/.agent-workspace/orca"
printf '<html><head>\r\n<!-- agent-kit: orca-pod built=2026-01-01 repos=front@%s,back@%s -->\r\n</head></html>\r\n' "$sf" "$sb" > "$WSPOD/.agent-workspace/orca/index.html"
out=$(sh "$POD_STATUS" "$WSPOD")
printf '%s' "$out" | grep -q '^current	\.agent-workspace/orca/index\.html	front,back$' &&
  ok "orca-pod status: pod page matching all linked repo HEADs is current (CRLF too)" || bad "orca-pod status: pod page matching all linked repo HEADs is current (CRLF too)" "$out"
echo 'z = 2' >> "$WS/back/app.py" && git_quiet -C "$WS/back" commit -am "advance back"
out=$(sh "$POD_STATUS" "$WSPOD")
printf '%s' "$out" | grep -q '^stale	\.agent-workspace/orca/index\.html	~back$' &&
  sh "$KIT/doctor.sh" --stale "$WSPOD" | grep -q 'orca-pod simulator: stale (~back)' &&
  ok "orca-pod status & doctor --stale: advancing one linked repo marks pod simulator stale" ||
  bad "orca-pod status & doctor --stale: advancing one linked repo marks pod simulator stale" "$out"

mkdir -p "$I/learning_docs/orca/digs" "$WSPOD/.agent-workspace/orca/digs"
printf '<html><head><!-- agent-kit: orca-dig built=2026-01-01 scope=repo source_commit=%s source_paths=src/ --></head></html>\n' "$c1" > "$I/learning_docs/orca/digs/split.html"
(cd "$I" && sh "$STATUS") | grep -q '^stale	learning_docs/orca/digs/split.html	1 commit(s) behind' &&
  sh "$KIT/doctor.sh" --stale "$I" | grep -q 'orca-dig: learning_docs/orca/digs/split.html — 1 commit(s) behind' &&
  ok "orca-dig status & doctor --stale: reports repo dig commits behind" ||
  bad "orca-dig status & doctor --stale: reports repo dig commits behind" "$(cd "$I" && sh "$STATUS")"
printf '<html><head><!-- agent-kit: orca-dig built=2026-01-01 scope=workspace repos=front@%s,back@%s --></head></html>\n' "$sf" "$sb" > "$WSPOD/.agent-workspace/orca/digs/flow.html"
(cd "$WSPOD" && sh "$POD_STATUS" .) | grep -q '^stale	\.agent-workspace/orca/digs/flow.html	1 commit(s) behind (back:+1)' &&
  sh "$KIT/doctor.sh" --stale "$WSPOD" | grep -q 'orca-dig: \.agent-workspace/orca/digs/flow.html — 1 commit(s) behind' &&
  ok "orca-dig status & doctor --stale: reports workspace dig commits behind" ||
  bad "orca-dig status & doctor --stale: reports workspace dig commits behind" "$(cd "$WSPOD" && sh "$POD_STATUS" .)"

# workspace.sh upgrade detects older v1 orca/orca-pod simulators and stays quiet once upgraded to v2
mkdir -p "$WS/front/learning_docs/orca"
printf '<html><head><!-- agent-kit: orca built=2026-01-01 mode=code source_commit=%s --></head></html>\n' "$sf" > "$WS/front/learning_docs/orca/index.html"
out=$(cd "$WSPOD" && AGENT_KIT_HOME="$KIT" sh .agent-workspace/kit/workspace.sh upgrade 2>&1)
printf '%s\n' "$out" | grep -q 'Orca simulators needing upgrade/sync:' &&
  printf '%s\n' "$out" | grep -q '\.agent-workspace/orca/index\.html (older UI engine)' &&
  printf '%s\n' "$out" | grep -q 'learning_docs/orca/index\.html (older UI engine)' &&
  ok "workspace.sh upgrade: detects older v1 orca-pod and repo orca simulators" ||
  bad "workspace.sh upgrade: detects older v1 orca-pod and repo orca simulators" "$out"
git -C "$WS/front" checkout -- src/api/client.py
sb2=$(git -C "$WS/back" rev-parse --short HEAD)
printf '<html><head><!-- agent-kit: orca-pod built=2026-01-01 engine=v2 repos=front@%s,back@%s --></head></html>\n' "$sf" "$sb2" > "$WSPOD/.agent-workspace/orca/index.html"
printf '<html><head><!-- agent-kit: orca built=2026-01-01 engine=v2 mode=code source_commit=%s source_paths=src/ --></head></html>\n' "$sf" > "$WS/front/learning_docs/orca/index.html"
out=$(cd "$WSPOD" && AGENT_KIT_HOME="$KIT" sh .agent-workspace/kit/workspace.sh upgrade 2>&1)
printf '%s\n' "$out" | grep -q 'Orca simulators needing upgrade/sync:' &&
  bad "workspace.sh upgrade: silent on Orca simulators once engine=v2 and current" "$out" ||
  ok "workspace.sh upgrade: silent on Orca simulators once engine=v2 and current"

# --- ws-goals: workspace-level multi-repo goals + handoffs + upgrade safety ---
[ -x "$WSPOD/.agent-workspace/kit/ws-goals.sh" ] &&
  [ -f "$WSPOD/.agents/skills/ws-goals/SKILL.md" ] &&
  [ -f "$WSPOD/.claude/skills/ws-goals/SKILL.md" ] &&
  ok "workspace.sh upgrade: installs ws-goals.sh and ws-goals skill into existing workspaces" ||
  bad "workspace.sh upgrade: installs ws-goals.sh and ws-goals skill into existing workspaces"

# Add a goal, fan out to kit repo (front) + inline non-kit repo (plain)
gid=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh add "Add billing limits across front and plain")
[ "$gid" = "G-001" ] && ok "ws-goals add: allocates G-001 in GOALS.agentk.md" ||
  bad "ws-goals add: allocates G-001 in GOALS.agentk.md" "$gid"
tid=$(cd "$WS/front" && sh .agents/kit/todo.sh add task "Show billing limit UI")
out=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh link "$gid" "front#$tid" 2>&1) &&
  out2=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh link "$gid" plain --inline "Add BILLING_LIMIT env var" 2>&1) &&
  ok "ws-goals link: links kit repo todo and non-kit inline step" ||
  bad "ws-goals link: links kit repo todo and non-kit inline step" "$out / $out2"

# Start goal + create numbered handoff packet
gfile=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh start "$gid")
hfile=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh handoff "$gid" 01_front)
[ -f "$WSPOD/$gfile" ] && [ -f "$WSPOD/$hfile" ] &&
  grep -q 'Goal G-001' "$WSPOD/$gfile" && grep -q 'Todo: front#T-' "$WSPOD/$hfile" &&
  ok "ws-goals start & handoff: creates GOAL.agentk.md and numbered handoff packet" ||
  bad "ws-goals start & handoff: creates GOAL.agentk.md and numbered handoff packet" "$gfile / $hfile"

# Live list, status, and ws-hook session-start summary
lout=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh list)
printf '%s\n' "$lout" | grep -q "^G-001	doing	0/2	front#${tid}	Add billing limits" &&
  ok "ws-goals list: reads live child status (0/2, next front#$tid)" ||
  bad "ws-goals list: reads live child status (0/2, next front#$tid)" "$lout"
hout=$(cd "$WSPOD" && printf '{}' | sh .agent-workspace/kit/ws-hook.sh session-start)
sout=$(cd "$WSPOD" && sh .agent-workspace/kit/workspace.sh status)
printf '%s\n' "$hout" | grep -q "1 goal(s) in GOALS.agentk.md; active: G-001 (0/2 done, next: front#${tid})" &&
  printf '%s\n' "$sout" | grep -q "goals: 1 goal(s) in GOALS.agentk.md" &&
  ok "ws-hook & workspace status: surface compact active workspace goal line" ||
  bad "ws-hook & workspace status: surface compact active workspace goal line" "$hout"

# Done refuses while children are open
if out=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh done "$gid" 2>&1); then
  bad "ws-goals done: refuses while child todos are still open" "$out"
else
  printf '%s\n' "$out" | grep -q "still has unfinished children" &&
    ok "ws-goals done: refuses while child todos are still open" ||
    bad "ws-goals done: refuses while child todos are still open" "$out"
fi

# Closing repo todo live-updates progress without manual sync
(cd "$WS/front" && sh .agents/kit/todo.sh done "$tid" >/dev/null)
lout=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh list)
printf '%s\n' "$lout" | grep -q "^G-001	doing	1/2	plain:inline	" &&
  ok "ws-goals list: live-updates to 1/2 when repo todo closes" ||
  bad "ws-goals list: live-updates to 1/2 when repo todo closes" "$lout"

# Marking inline step done makes goal ready; upgrade preserves GOALS.agentk.md
(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh check-inline "$gid" plain >/dev/null)
lout=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh list ready)
printf '%s\n' "$lout" | grep -q "^G-001	ready	2/2	-	" &&
  ok "ws-goals check-inline & list ready: marks goal ready when all children finish" ||
  bad "ws-goals check-inline & list ready: marks goal ready when all children finish" "$lout"
(cd "$WSPOD" && AGENT_KIT_HOME="$KIT" sh .agent-workspace/kit/workspace.sh upgrade >/dev/null 2>&1)
grep -q '^## G-001:' "$WSPOD/GOALS.agentk.md" &&
  ok "workspace.sh upgrade: preserves existing GOALS.agentk.md" ||
  bad "workspace.sh upgrade: preserves existing GOALS.agentk.md"

# Closing goal deletes block and removes .agent-workspace/goals/G-001-*
(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh done "$gid" >/dev/null)
! grep -q '^## G-001:' "$WSPOD/GOALS.agentk.md" && [ ! -e "$WSPOD/$gfile" ] &&
  ok "ws-goals done: deletes goal block and cleans up working folder" ||
  bad "ws-goals done: deletes goal block and cleans up working folder"

# Unlinked repo in a goal is reported cleanly as unlinked, and check-inline matches literally (not as regex)
gid2=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh add "Dropped repo test")
(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh link "$gid2" ghost#T-001 >/dev/null)
(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh link "$gid2" "v1.svc" --inline "step A" >/dev/null)
(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh link "$gid2" "v1Xsvc" --inline "step B" >/dev/null)
(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh check-inline "$gid2" "v1.svc" >/dev/null)
lout=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh list)
sout2=$(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh show "$gid2")
printf '%s\n' "$lout" | grep -q "^G-002	open	1/3	ghost#T-001(unlinked)	" &&
  printf '%s\n' "$sout2" | grep -q '`v1\.svc:inline-done`' &&
  printf '%s\n' "$sout2" | grep -q '`v1Xsvc:inline`' &&
  ok "ws-goals: flags unlinked repo and check-inline matches dots literally" ||
  bad "ws-goals: flags unlinked repo and check-inline matches dots literally" "$lout / $sout2"
(cd "$WSPOD" && sh .agent-workspace/kit/ws-goals.sh done --force "$gid2" >/dev/null)
unset AGENT_KIT_STATE

# --- repo-md-sync: the people's own Markdown, edited only after a yes ---------
[ -f "$R/.agents/skills/repo-md-sync/SKILL.md" ] && [ -f "$R/.claude/skills/repo-md-sync/SKILL.md" ] &&
  grep -q '^name: repo-md-sync$' "$R/.agents/skills/repo-md-sync/SKILL.md" &&
  ok "repo-md-sync: installed for every agent, name matches its folder" || bad "repo-md-sync: installed for every agent, name matches its folder"
grep '^description:' "$KIT/templates/skills/repo-md-sync/SKILL.md" | grep -q "ONLY when the user names it" &&
  ok "repo-md-sync runs only on the user's request" || bad "repo-md-sync runs only on the user's request"
for skill in docs-sync wrap-up catch-up; do
  grep -q 'Never offer, ask about or start that skill yourself\|Never start `repo-md-sync`' "$KIT/templates/skills/$skill/SKILL.md" &&
    ok "$skill never starts repo-md-sync itself" || bad "$skill never starts repo-md-sync itself"
done
new_repo rmd
M="$WORK/rmd"
mkdir -p "$M/src" "$M/docs" "$M/svc" "$M/node_modules/x"
printf 'x = 1\n' > "$M/src/app.py"; printf 'y = 1\n' > "$M/svc/main.py"
printf '# App\r\n' > "$M/README.md"; printf '# Guide\n' > "$M/docs/guide.md"
printf '# Svc\n<!-- agent-kit: source_paths main.py -->\n' > "$M/svc/README.md"
printf '# Kit\n' > "$M/svc/README.agentk.md"; printf '# Dep\n' > "$M/node_modules/x/README.md"
git_quiet -C "$M" add -A && git_quiet -C "$M" commit --no-verify -m "docs [no-docs]"
printf 'y = 2\n' > "$M/svc/main.py"; printf 'z = 1\n' > "$M/svc/other.py"; printf '# New\n' > "$M/docs/new.md"
LIST=".agents/skills/repo-md-sync/list.sh"
out=$(cd "$M" && sh "$LIST")
printf '%s\n' "$out" | grep -q "^README.md	[0-9-]*	2	\.$" &&
  ok "repo-md-sync list: the root README counts every other file changed since (CRLF too)" || bad "repo-md-sync list: the root README counts every other file changed since (CRLF too)" "$out"
printf '%s\n' "$out" | grep -q "^svc/README.md	[0-9-]*	1	svc/main.py $" &&
  ok "repo-md-sync list: a source_paths line narrows the scope" || bad "repo-md-sync list: a source_paths line narrows the scope" "$out"
printf '%s\n' "$out" | grep -q "^docs/guide.md	[0-9-]*	0	docs$" && printf '%s\n' "$out" | grep -q "^docs/new.md	uncommitted	-	docs$" &&
  ok "repo-md-sync list: an unchanged doc shows 0, a new one is uncommitted" || bad "repo-md-sync list: an unchanged doc shows 0, a new one is uncommitted" "$out"
printf '%s\n' "$out" | grep -q 'agentk\|AGENTS\|CLAUDE\|SKILL\|node_modules\|^\.agents\|KIT' &&
  bad "repo-md-sync list: leaves out kit docs, agent files and skipped folders" "$out" || ok "repo-md-sync list: leaves out kit docs, agent files and skipped folders"
[ "$(git -C "$M" status --porcelain -- README.md docs/guide.md)" = "" ] &&
  ok "repo-md-sync list: changes no file" || bad "repo-md-sync list: changes no file"

# --- BASE_BRANCH: reference branch per repo & workspace -----------------------
new_repo bbrepo
BB="$WORK/bbrepo"
git_quiet -C "$BB" checkout -q -b dev
mkdir -p "$BB/src"
printf 'x = 1\n' > "$BB/src/app.py"
printf '# Repo\n| Path | What |\n|---|---|\n| `src/app.py` | app |\n' > "$BB/AGENTS.md"
git_quiet -C "$BB" add -A && git_quiet -C "$BB" commit --no-verify -m "dev base [no-docs]"
# Explicit BASE_BRANCH in agent-kit.conf wins over main/master/current
printf 'BASE_BRANCH="dev"\n' >> "$BB/.agents/agent-kit.conf"
git_quiet -C "$BB" checkout -q -b feat/new-work
printf 'x = 2\n' > "$BB/src/app.py"
git_quiet -C "$BB" add -A && git_quiet -C "$BB" commit --no-verify -m "feat change [no-docs]"
bb_resolved=$(cd "$BB" && . ./.agents/kit/lib.sh && load_conf && base_branch)
[ "$bb_resolved" = "dev" ] &&
  ok "base_branch: reads explicit BASE_BRANCH from agent-kit.conf" ||
  bad "base_branch: reads explicit BASE_BRANCH from agent-kit.conf" "$bb_resolved"
# stale.sh since (no <ref>) defaults to BASE_BRANCH
st_out=$(cd "$BB" && sh .agents/kit/stale.sh since)
printf '%s\n' "$st_out" | grep -q '^AGENTS.md	1 changed: src/app.py ' &&
  ok "stale.sh since: defaults to BASE_BRANCH when <ref> is omitted" ||
  bad "stale.sh since: defaults to BASE_BRANCH when <ref> is omitted" "$st_out"
# doctor.sh and doctor.sh --stale report current branch vs BASE_BRANCH
doc_out=$(sh "$KIT/doctor.sh" --stale "$BB")
printf '%s\n' "$doc_out" | grep -q 'branch: feat/new-work (base: dev)' &&
  printf '%s\n' "$doc_out" | grep -q 'branch: feat/new-work (not base dev)' &&
  ok "doctor --stale: shows feature branch against configured BASE_BRANCH" ||
  bad "doctor --stale: shows feature branch against configured BASE_BRANCH" "$doc_out"
# Workspace table (Base column) and status (BRANCH column) reflect BASE_BRANCH
WSBB="$WORK/ws-base"
mkdir -p "$WSBB"
AGENT_KIT_STATE="$WORK/state-bb"
export AGENT_KIT_STATE
(cd "$WSBB" && sh "$KIT/templates/workspace/workspace.sh" init --name basews >/dev/null 2>&1)
(cd "$WSBB" && sh .agent-workspace/kit/workspace.sh add "$BB" >/dev/null 2>&1)
ws_stat=$(cd "$WSBB" && sh .agent-workspace/kit/workspace.sh status)
grep -q '| `bbrepo` .*| `dev` |' "$WSBB/WORKSPACE.agentk.md" &&
  printf '%s\n' "$ws_stat" | grep -q 'feat/new-work (base: dev)' &&
  ok "workspace: WORKSPACE.agentk.md Base column and status BRANCH show BASE_BRANCH" ||
  bad "workspace: WORKSPACE.agentk.md Base column and status BRANCH show BASE_BRANCH" "$(cat "$WSBB/WORKSPACE.agentk.md") / $ws_stat"
unset AGENT_KIT_STATE

# --- The kit's own install ----------------------------------------------------
# This repo uses the kit on itself: .agents/kit/, .agents/skills/ and .githooks/
# are copies of templates/. A fix made only in the copy is lost on the next
# upgrade and never ships, and a copy left behind after a version bump tests
# old code. Each mismatch names the template to edit.
drift=""
compare_tree() {  # compare_tree <template folder> <installed folder>
  # post-checkout is installed only in team repos (MAPS="beside").
  for template_file in $(cd "$KIT/$1" && find . -type f ! -name post-checkout | sed 's|^\./||'); do
    installed_file="$KIT/$2/$template_file"
    [ -f "$installed_file" ] && [ "$(cksum < "$KIT/$1/$template_file")" = "$(cksum < "$installed_file")" ] ||
      drift="$drift$2/$template_file (template: $1/$template_file)
"
  done
}
compare_tree templates/kit .agents/kit
compare_tree templates/skills .agents/skills
compare_tree templates/githooks .githooks
[ "$(cat "$KIT/VERSION")" = "$(cat "$KIT/.agents/kit/VERSION")" ] ||
  drift="${drift}.agents/kit/VERSION (kit: $(cat "$KIT/VERSION"), installed: $(cat "$KIT/.agents/kit/VERSION"))
"
[ -z "$drift" ] && ok "the kit's own install matches templates/ and VERSION" ||
  bad "the kit's own install matches templates/ and VERSION" "${drift}Fix: make each change in templates/, never in the installed copy, then run: sh install.sh ."

echo
echo "$PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ]
