#!/bin/sh
# Install or upgrade the agent kit in a git repository.
#
# Usage: /path/to/agent_dev_kit/install.sh [--maps own|beside] [--share MODE] [--ci] [--confirm-untrack] [target repo]
#
# Skills: a kit skill is replaced only when the repo never edited it (its
# fingerprint matches .agents/kit/skills.sum). An edited skill, or one the
# repo had before the kit, is kept; the new kit version goes to
# .git/agent-kit/incoming/<skill>/ for the agent to merge. Skills listed in
# OWN_SKILLS (.agents/agent-kit.conf) are never touched.
#
#   --maps own        the kit owns AGENTS.md and the pointer files (default)
#   --maps beside     a team repo with its own AGENTS.md / CLAUDE.md: the kit's
#                     maps are AGENTS.agentk.md, wired to each agent by local
#                     files (wire.sh); nothing of yours is pushed and no team
#                     file is touched. Forces --share none.
#   --share agent     agent files pushed, learning docs local (default)
#   --share all       agent files and learning docs pushed
#   --share learning  learning docs pushed, agent files local
#   --share none      nothing pushed; everything stays on this machine
#   --ci              also add .github/workflows/agent-kit.yml (the checks in CI)
#   --confirm-untrack print the git rm --cached command even when teammates
#                     committed the agent files a local mode stops sharing
#
# Git hooks: when the repo already uses a hook manager (pre-commit, lefthook,
# husky) or has hooks in .git/hooks, the install leaves core.hooksPath alone
# and prints the lines to add there instead.
#
# Without --share, an installed repo keeps its mode (SHARE in
# .agents/agent-kit.conf). Safe to run again: that is how a repo upgrades.
# Kit-owned files are replaced; repo-owned files are created only when
# missing and never overwritten. Anything it cannot do safely is printed
# under "For the agent".

set -eu
KIT=$(cd "$(dirname "$0")" && pwd)
T="$KIT/templates"
SHARE_ARG=""
MAPS_ARG=""
TARGET="."
WANT_CI=no
CONFIRM_UNTRACK=no
while [ $# -gt 0 ]; do
  case "$1" in
    --share|--maps) [ $# -ge 2 ] || { echo "agent-kit: $1 needs a value (see the usage at the top of install.sh)"; exit 1; }
      case "$1" in --share) SHARE_ARG=$2 ;; *) MAPS_ARG=$2 ;; esac; shift 2 ;;
    --share=*) SHARE_ARG=${1#--share=}; shift ;;
    --maps=*) MAPS_ARG=${1#--maps=}; shift ;;
    --ci) WANT_CI=yes; shift ;;
    --confirm-untrack) CONFIRM_UNTRACK=yes; shift ;;
    *) TARGET=$1; shift ;;
  esac
done
case "$SHARE_ARG" in
  ""|agent|all|learning|none) ;;
  *) echo "agent-kit: --share must be agent, all, learning or none"; exit 1 ;;
esac
case "$MAPS_ARG" in
  ""|own|beside) ;;
  *) echo "agent-kit: --maps must be own or beside"; exit 1 ;;
esac
if [ "$MAPS_ARG" = beside ] && [ -n "$SHARE_ARG" ] && [ "$SHARE_ARG" != none ]; then
  echo "agent-kit: --maps beside keeps your setup on this computer, so it needs --share none (or no --share)"; exit 1
fi
ROOT=$(git -C "$TARGET" rev-parse --show-toplevel 2>/dev/null) || {
  echo "agent-kit: $TARGET is not a git repository. Run: git init"; exit 1; }
cd "$ROOT"
. "$T/kit/lib.sh"
check_upgrade_version .agents/kit/VERSION "$KIT/VERSION" || exit 1

NEW_VERSION=$(cat "$KIT/VERSION")
OLD_VERSION=$(cat .agents/kit/VERSION 2>/dev/null || echo "none")
NOTES=""
note() { NOTES="$NOTES
- $1"; }
say() { echo "  $1"; }
conf() {  # conf <KEY>: a value from .agents/agent-kit.conf (same parser as load_conf)
  conf_value .agents/agent-kit.conf "$1"
}
set_conf() {  # set_conf <KEY> <value>: replace or add a config line (the value is literal text)
  if grep -q "^$1=" .agents/agent-kit.conf; then
    CONF_VALUE=$2 awk -v k="$1" 'index($0, k "=") == 1 { print k "=\"" ENVIRON["CONF_VALUE"] "\""; next } { print }' \
      .agents/agent-kit.conf > .agents/agent-kit.conf.tmp &&
      mv .agents/agent-kit.conf.tmp .agents/agent-kit.conf
  else
    printf '\n%s="%s"\n' "$1" "$2" >> .agents/agent-kit.conf
  fi
}
create_if_missing() {  # create_if_missing <template> <destination>
  if [ -e "$2" ]; then return 1; fi
  mkdir -p "$(dirname "$2")"
  cp "$1" "$2"
  say "created $2"
}
write_block() {  # write_block <file> <lines>: replace the agent-kit block (empty: remove it)
  start="# >>> agent-kit (managed by install.sh; edit SHARE in .agents/agent-kit.conf)"
  end="# <<< agent-kit"
  if [ -f "$1" ]; then
    awk -v s="$start" -v e="$end" '$0 == s { skip = 1 } !skip { print } $0 == e { skip = 0 }' "$1" > "$1.tmp"
    mv "$1.tmp" "$1"
  fi
  if [ -n "$2" ]; then
    mkdir -p "$(dirname "$1")"
    [ -s "$1" ] && [ -n "$(tail -c 1 "$1")" ] && printf '\n' >> "$1"
    printf '%s\n%s\n%s\n' "$start" "$2" "$end" >> "$1"
  fi
  if [ -f "$1" ] && [ ! -s "$1" ]; then rm "$1"; fi
}
remove_legacy_rules() {  # rules written by kit 0.1 / 0.2 before blocks existed
  if [ -f .gitignore ]; then
    awk '/^# Local learning docs \(agent-kit\); never committed$/ { drop = 1; next }
         drop { drop = 0; next } { print }' .gitignore > .gitignore.tmp && mv .gitignore.tmp .gitignore
  fi
  if [ -f .gitattributes ]; then
    awk '/^# agent-kit: scripts and config keep LF line endings on every OS$/ { drop = 1 }
         drop && /^\.codex\/hooks\.json text eol=lf$/ { drop = 0; next }
         !drop { print }' .gitattributes > .gitattributes.tmp && mv .gitattributes.tmp .gitattributes
  fi
}

echo "agent-kit $NEW_VERSION -> $ROOT (installed before: $OLD_VERSION)"

# A guess at these two could expose a private setup or edit the team's files.
unclear=$(parse_conf_file .agents/agent-kit.conf | awk -F= '/^(MAPS|SHARE)=__MALFORMED__:/ { print $1; exit }')
if [ -n "$unclear" ]; then
  echo "agent-kit: cannot read $unclear in .agents/agent-kit.conf; nothing was changed"
  echo "  fix: write it as $unclear=\"value\", with nothing after the closing quote but an optional # comment"
  exit 1
fi

# Beside mode: the repo is the team's; the kit works next to its files.
MAPS=$MAPS_ARG
[ -n "$MAPS" ] || { [ -f .agents/agent-kit.conf ] && MAPS=$(conf MAPS); }
MAPS=${MAPS:-own}
tracked_any() { [ -n "$(git ls-files -- "$@" 2>/dev/null | head -1)" ]; }
[ "$MAPS" = beside ] && say "beside mode: the team's AGENTS.md, CLAUDE.md and settings stay untouched; your setup stays on this computer"

# Kit-owned: always replaced.
mkdir -p .agents/kit .agents/skills
cp "$T"/kit/*.sh "$T"/kit/*.py "$T"/kit/*.md .agents/kit/
rm -f .agents/kit/writing-style.md  # renamed to writing-style.agentk.md in 0.6
chmod +x .agents/kit/*.sh
say "updated .agents/kit/ (checks, hooks, helpers, writing style)"

# Git hooks: ours are replaced; someone else's are left for the agent to merge.
PRE_LINE='sh "$(git rev-parse --show-toplevel)/.agents/kit/check.sh" --staged --quiet || exit 1'
POST_LINE='sh "$(git rev-parse --show-toplevel)/.agents/kit/queue.sh" add HEAD || true'
HOOKS="pre-commit post-commit post-merge"
[ "$MAPS" = beside ] && HOOKS="$HOOKS post-checkout"
hooks_path=$(git config core.hooksPath || true)
KIT_HOOKS=yes
if [ "$MAPS" = beside ] && { tracked_any .githooks || { [ -n "$hooks_path" ] && [ "$hooks_path" != .githooks ]; } ||
     [ -f .pre-commit-config.yaml ] || [ -f lefthook.yml ] || [ -f lefthook.yaml ] || [ -f .lefthook.yml ] || [ -d .husky ]; }; then
  KIT_HOOKS=no  # the team's hook setup: adding to it would edit their files
  note "the team has its own git hooks, so the kit adds none in beside mode. No pre-commit check runs here: run sh .agents/kit/check.sh before you push. The local wiring refreshes on the agent's Stop hook and with: sh .agents/kit/wire.sh"
fi
[ "$KIT_HOOKS" = yes ] && mkdir -p .githooks
for hook in $HOOKS; do
  [ "$KIT_HOOKS" = yes ] || break
  if [ ! -f ".githooks/$hook" ] || grep -q 'agents/kit/' ".githooks/$hook"; then
    cp "$T/githooks/$hook" ".githooks/$hook"
    chmod +x ".githooks/$hook"
    say "updated .githooks/$hook"
  else
    case "$hook" in
      pre-commit) line="the line  $PRE_LINE" ;;
      post-commit) line="the line  $POST_LINE" ;;
      *) line="the lines of $T/githooks/$hook" ;;
    esac
    note ".githooks/$hook already exists: add to it $line"
  fi
done
managers=""
[ -f .pre-commit-config.yaml ] && managers="$managers pre-commit"
for file in lefthook.yml lefthook.yaml .lefthook.yml; do [ -f "$file" ] && managers="$managers lefthook"; done
[ -d .husky ] && managers="$managers husky"
own_hooks=""
if [ -z "$hooks_path" ]; then
  for hook in "$(git rev-parse --git-path hooks)"/*; do
    [ -f "$hook" ] || continue
    case "$hook" in *.sample) ;; *) own_hooks="$own_hooks $(basename "$hook")" ;; esac
  done
fi
if [ "$KIT_HOOKS" = no ] || [ "$hooks_path" = ".githooks" ]; then
  :
elif [ -z "$hooks_path" ] && [ -z "$managers$own_hooks" ]; then
  git config core.hooksPath .githooks
  say "set git config core.hooksPath .githooks (this clone)"
else
  # Taking over core.hooksPath would silently switch the repo's own hooks off.
  for manager in $managers; do
    case "$manager" in
      pre-commit) note "this repo uses the pre-commit framework, so core.hooksPath stays as it is. Add to .pre-commit-config.yaml:
    - repo: local
      hooks:
        - id: agent-kit-check
          name: agent-kit check
          entry: sh .agents/kit/check.sh --staged --quiet
          language: system
          pass_filenames: false
          always_run: true
        - id: agent-kit-queue
          name: agent-kit catch-up queue
          entry: sh .agents/kit/queue.sh add HEAD
          language: system
          pass_filenames: false
          always_run: true
          stages: [post-commit]
  then run: pre-commit install --hook-type pre-commit --hook-type post-commit" ;;
      lefthook) note "this repo uses lefthook, so core.hooksPath stays as it is. Add to lefthook.yml:
    pre-commit:
      commands:
        agent-kit:
          run: sh .agents/kit/check.sh --staged --quiet
    post-commit:
      commands:
        agent-kit:
          run: sh .agents/kit/queue.sh add HEAD
  then run: lefthook install" ;;
      husky) note "this repo uses husky, so core.hooksPath stays as it is. Add the line  $PRE_LINE  to .husky/pre-commit, and  $POST_LINE  to .husky/post-commit" ;;
    esac
  done
  if [ -n "$hooks_path" ] && [ -z "$managers" ]; then
    note "core.hooksPath is $hooks_path: add the line  $PRE_LINE  to its pre-commit, and  $POST_LINE  to its post-commit"
  elif [ -n "$own_hooks" ] && [ -z "$managers" ]; then
    note "this clone has its own hooks in .git/hooks ($own_hooks ), so core.hooksPath stays as it is (setting it would switch them off). Either add the line  $PRE_LINE  to .git/hooks/pre-commit and  $POST_LINE  to .git/hooks/post-commit, or move those hooks into .githooks/ and run: git config core.hooksPath .githooks"
  fi
fi

# Repo-owned: created once, never overwritten.
create_if_missing "$T/config/agent-kit.conf" .agents/agent-kit.conf || true
grep -q '^OWN_SKILLS=' .agents/agent-kit.conf ||
  printf '\n# Skills the repo owns: the kit never replaces them, even if they share\n# a name with a kit skill (e.g. "lineage scaffold").\nOWN_SKILLS=""\n' >> .agents/agent-kit.conf
[ -n "$MAPS_ARG" ] && set_conf MAPS "$MAPS"
# Kit 0.7 and older wrote a hook command that fails outside a git repo. The
# settings files are the repo's, so only that exact command is swapped.
refresh_hook_commands() {  # refresh_hook_commands <settings file>
  [ -f "$1" ] || return 0
  changed=no
  for script in session-start.sh stop-hook.sh; do
    OLD_CMD="sh -c 'sh \\\"\$(git rev-parse --show-toplevel)/.agents/kit/$script\\\"'"
    NEW_CMD=$(sed -n "s/^ *\"command\": \"\(.*kit\/$script.*\)\"\$/\1/p" "$T/config/claude-settings.json" | head -1)
    grep -qF -- "$OLD_CMD" "$1" || continue
    OLD_CMD=$OLD_CMD NEW_CMD=$NEW_CMD awk '{ o = ENVIRON["OLD_CMD"]; n = ENVIRON["NEW_CMD"]; out = ""
      while ((i = index($0, o)) > 0) { out = out substr($0, 1, i - 1) n; $0 = substr($0, i + length(o)) }
      print out $0 }' "$1" > "$1.tmp" && mv "$1.tmp" "$1"
    changed=yes
  done
  [ "$changed" = no ] || say "updated the kit hook commands in $1 (they now do nothing outside a git repo)"
}
for settings in .claude/settings.json .claude/settings.local.json .codex/hooks.json; do
  refresh_hook_commands "$settings"
done
# 0.26.2: the Claude PreToolUse guard (pre-edit.sh) only protects team files,
# so only beside mode registers it. Elsewhere the kit's own entry is removed
# when it is exactly the template's text; anything else is left as it is.
kit_pretool_block() {  # the template's PreToolUse entry, line for line
  awk '$0 == "    \"PreToolUse\": [" { on = 1 } on { print } on && $0 == "    ]," { exit }' "$T/config/claude-settings.json"
}
drop_kit_pretool() {  # drop_kit_pretool <settings>: 0 when the kit's entry was removed
  [ -f "$1" ] && grep -q 'kit/pre-edit.sh' "$1" || return 1
  if BLOCK=$(kit_pretool_block) awk '
    BEGIN { block = ENVIRON["BLOCK"] "\n" }
    { text = text $0 "\n" }
    END {
      at = index(text, block)
      if (at == 0 || (at > 1 && substr(text, at - 1, 1) != "\n")) exit 1
      rest = substr(text, at + length(block))
      if (index(rest, "kit/pre-edit.sh")) exit 1
      printf "%s%s", substr(text, 1, at - 1), rest
    }' "$1" > "$1.tmp"; then
    mv "$1.tmp" "$1"
  else
    rm -f "$1.tmp"; return 1
  fi
}
if [ "$MAPS" = beside ]; then
  # Hooks go into the personal settings file; the team's files stay as they are.
  if ! create_if_missing "$T/config/claude-settings.json" .claude/settings.local.json; then
    grep -q 'agents/kit/stop-hook.sh' .claude/settings.local.json ||
      note ".claude/settings.local.json exists: merge the SessionStart and Stop hooks from $T/config/claude-settings.json into it (never into the team's .claude/settings.json)"
  fi
else
  create_if_missing "$T/config/codex-hooks.json" .codex/hooks.json || true
fi
if [ "$MAPS" = beside ]; then :
elif create_if_missing "$T/config/claude-settings.json" .claude/settings.json; then
  drop_kit_pretool .claude/settings.json || true
else
  grep -q 'agents/kit/stop-hook.sh' .claude/settings.json ||
    note ".claude/settings.json exists: merge the Stop hook from $T/config/claude-settings.json (and remove any older docs hook)"
  grep -q 'agents/kit/session-start.sh' .claude/settings.json ||
    note ".claude/settings.json exists: merge the SessionStart hook from $T/config/claude-settings.json"
fi
if [ "$MAPS" != beside ]; then
  for settings in .claude/settings.json .claude/settings.local.json; do
    if drop_kit_pretool "$settings"; then
      say "removed the kit's PreToolUse hook from $settings (it guards team files, so only beside mode uses it)"
    elif grep -qs 'kit/pre-edit.sh' "$settings"; then
      note "$settings has the kit's PreToolUse hook (pre-edit.sh) in a form install.sh does not change: remove that entry by hand and keep your own hooks (it only guards team repos)"
    fi
  done
fi
# Merge the advisory hook into kit-managed settings without replacing other hooks.
if [ "$MAPS" = beside ]; then
  if tracked_any .claude/settings.local.json; then
    grep -qs 'kit/scope-warning.sh' .claude/settings.local.json ||
      note "tracked team file .claude/settings.local.json kept: ask the team to merge the PostToolUse hook from $T/config/claude-settings.json"
  else
    sh .agents/kit/scope-warning.sh --register-scope-hook .claude/settings.local.json "$T/config/claude-settings.json"
  fi
else
  sh .agents/kit/scope-warning.sh --register-scope-hook .claude/settings.json "$T/config/claude-settings.json"
  sh .agents/kit/scope-warning.sh --register-scope-hook .codex/hooks.json "$T/config/codex-hooks.json"
fi
# 0.15: the UserPromptSubmit hook repeats the session line ask every prompt.
# The root map holds the same ask for agents without that hook (Cursor).
suffix=$(conf DOC_SUFFIX)
if [ "$MAPS" = beside ]; then root_map="AGENTS${suffix:-.agentk.md}"; map_template=AGENTS.beside.md
else root_map=AGENTS.md; map_template=AGENTS.root.md; fi
grep -qs 'Start your first reply in each session with one line' "$root_map" &&
  note "$root_map still asks for the agent-kit line in the first reply only: replace that sentence with the \"Start every reply\" one from $T/docs/$map_template (Cursor reads it there)"
for settings in .claude/settings.json .claude/settings.local.json; do
  [ -f "$settings" ] && grep -q 'agents/kit/stop-hook.sh' "$settings" && ! grep -q 'kit/sessions.sh' "$settings" &&
    note "$settings has no kit UserPromptSubmit hook (new in 0.15): merge it from $T/config/claude-settings.json"
done
# 0.16: the PreToolUse hook refuses agent edits to the team's files (beside).
for settings in .claude/settings.json .claude/settings.local.json .codex/hooks.json; do
  source=claude-settings.json; [ "$settings" = .codex/hooks.json ] && source=codex-hooks.json
  [ "$MAPS" != beside ] && [ "$source" = claude-settings.json ] && continue  # Claude: beside mode only
  [ -f "$settings" ] && grep -q 'agents/kit/stop-hook.sh' "$settings" && ! grep -q 'kit/pre-edit.sh' "$settings" &&
    note "$settings has no kit PreToolUse hook (new in 0.16): merge it from $T/config/$source"
done
if [ "$MAPS" = beside ] && ! grep -qs 'kit/pre-edit.sh' "$HOME/.codex/hooks.json"; then
  note "Codex: to stop edits to the team's files before they happen, merge the PreToolUse hook from $T/config/codex-hooks.json into ~/.codex/hooks.json (never into a team .codex/ file; it does nothing in repos without the kit)"
fi
[ "$MAPS" = beside ] || grep -q 'agents/kit/stop-hook.sh' .codex/hooks.json ||
  note ".codex/hooks.json exists: merge the Stop hook from $T/config/codex-hooks.json"
[ "$MAPS" = beside ] || grep -q 'agents/kit/session-start.sh' .codex/hooks.json ||
  note ".codex/hooks.json has no kit SessionStart hook (new in 0.8): merge it from $T/config/codex-hooks.json"
[ "$MAPS" = beside ] || grep -q 'kit/sessions.sh' .codex/hooks.json ||
  note ".codex/hooks.json has no kit UserPromptSubmit hook (new in 0.15): merge it from $T/config/codex-hooks.json"
# Gemini CLI: a BeforeAgent hook asks for the session line every prompt.
# In a team repo .gemini/settings.json is the team's: the user-level file
# holds the hook instead (it does nothing in repos without the kit).
if [ "$MAPS" = beside ]; then
  grep -qs 'kit/sessions.sh' "$HOME/.gemini/settings.json" ||
    note "Gemini CLI: to get the session line in every reply, merge the BeforeAgent hook from $T/config/gemini-settings.json into ~/.gemini/settings.json (never into the team's .gemini/settings.json)"
elif ! create_if_missing "$T/config/gemini-settings.json" .gemini/settings.json; then
  grep -q 'kit/sessions.sh' .gemini/settings.json ||
    note ".gemini/settings.json exists: merge the BeforeAgent hook from $T/config/gemini-settings.json into it"
fi
# Antigravity (agy CLI, IDE, app) reads workspace hooks from .agents/hooks.json;
# .agents/ is the kit's folder, so this holds in a team repo too.
if ! create_if_missing "$T/config/agy-hooks.json" .agents/hooks.json; then
  grep -q 'agents/kit/agy-hook.sh' .agents/hooks.json ||
    note ".agents/hooks.json exists: merge the \"agent-kit\" entry from $T/config/agy-hooks.json (Antigravity's SessionStart and Stop hooks)"
  grep -q 'agents/kit/agy-hook.sh' .agents/hooks.json && ! grep -q 'agy-hook.sh\\" pre-tool' .agents/hooks.json &&
    note ".agents/hooks.json has no kit PreToolUse hook (new in 0.16): merge it from the \"agent-kit\" entry of $T/config/agy-hooks.json"
  grep -q 'agents/kit/agy-hook.sh' .agents/hooks.json && ! grep -q 'agy-hook.sh\\" turn' .agents/hooks.json &&
    note ".agents/hooks.json has no kit PreInvocation hook (new in 0.15): merge it from the \"agent-kit\" entry of $T/config/agy-hooks.json"
fi

# Skills: replace only what the repo never edited.
skill_checksums() {
  files=$(find . -type f) || return 1
  printf '%s\n' "$files" | LC_ALL=C sort | (
    set --
    while IFS= read -r file; do
      [ -n "$file" ] || continue
      set -- "$@" "$file"
      if [ "$#" -eq 32 ]; then
        cksum "$@" || exit 1
        set --
      fi
    done
    if [ "$#" -gt 0 ]; then cksum "$@" || exit 1; fi
  )
}
skill_sum() (
  cd "$1" || exit 1
  checksums=$(skill_checksums) || {
    printf 'agent-kit: cannot fingerprint %s. Check that its files are readable.\n' "$1" >&2
    exit 1
  }
  # Keep the old path/CRC/size stream byte for byte for existing skills.sum files.
  printf '%s\n' "$checksums" | LC_ALL=C awk '
    NF {
      checksum = $1 " " $2
      sub(/^[0-9]+ [0-9]+ /, "")
      print $0 " " checksum
    }
  ' | cksum | cut -d' ' -f1
)
SUMS=.agents/kit/skills.sum   # <skill> <fingerprint installed, or -> <fingerprint of that kit version>
INCOMING="$(git rev-parse --git-dir)/agent-kit/incoming"
recorded() {  # recorded <skill> <field>: from skills.sum; empty when not recorded
  [ -f "$SUMS" ] || return 0
  awk -v n="$1" -v f="$2" '$1 == n { print $f; exit }' "$SUMS"
}
NEW_SUMS=""
remember() { NEW_SUMS="$NEW_SUMS$1 $2 $3
"; }
rm -rf "$INCOMING"
own_skills=$(conf OWN_SKILLS)
for skill in "$T"/skills/*/; do
  name=${skill%/}
  name=${name##*/}
  dest=".agents/skills/$name"
  case " $own_skills " in
    *" $name "*) say "kept .agents/skills/$name (in OWN_SKILLS)"; continue ;;
  esac
  kit_sum=$(skill_sum "$skill")
  installed=$(recorded "$name" 2); last_kit=$(recorded "$name" 3)
  current=""; [ -d "$dest" ] && current=$(skill_sum "$dest")
  if [ -z "$current" ] || [ "$current" = "$kit_sum" ] ||
     { [ -n "$installed" ] && [ "$installed" != "-" ] && [ "$current" = "$installed" ]; }; then
    rm -rf "$dest" && cp -R "$skill" "$dest"
    remember "$name" "$kit_sum" "$kit_sum"
    say "updated $dest"
  elif [ "$kit_sum" = "$last_kit" ]; then
    remember "$name" "${installed:--}" "$kit_sum"
    say "kept $dest (edited here; the kit has no newer version)"
  else
    mkdir -p "$INCOMING" && cp -R "$skill" "$INCOMING/$name"
    remember "$name" "${installed:--}" "$kit_sum"
    if [ -z "$installed" ] || [ "$installed" = "-" ]; then
      note "$dest is not the kit's version (the repo had its own, or edited it before 0.4). Kept it. If it is the repo's own, add $name to OWN_SKILLS in .agents/agent-kit.conf. If not, merge the kit version from $INCOMING/$name/ into it"
    else
      note "$dest was edited here and the kit has a newer version. Kept yours. Merge the new kit version from $INCOMING/$name/ (see CHANGELOG.md), keeping the repo's additions"
    fi
  fi
done
# Retire removed kit skills when the repo never edited them.
for old_name in interactive-docs; do
  old_dest=".agents/skills/$old_name"
  [ -d "$old_dest" ] || continue
  case " $own_skills " in
    *" $old_name "*) say "kept $old_dest (in OWN_SKILLS)"; continue ;;
  esac
  old_installed=$(recorded "$old_name" 2)
  old_current=$(skill_sum "$old_dest")
  if [ -n "$old_installed" ] && [ "$old_installed" != "-" ] && [ "$old_current" = "$old_installed" ]; then
    rm -rf "$old_dest"
    [ -f ".claude/skills/$old_name/.agent-kit" ] && rm -rf ".claude/skills/$old_name"
    say "retired $old_dest (replaced by orca)"
  else
    remember "$old_name" "${old_installed:--}" "-"
    note "$old_dest was edited here; kept it (the kit replaced $old_name with orca)"
  fi
done
printf '%s' "$NEW_SUMS" > "$SUMS"
say "recorded skill fingerprints in $SUMS"

# Share mode: what may reach the remote.
SHARE=$(conf SHARE)
SHARE=${SHARE_ARG:-${SHARE:-agent}}
[ "$MAPS" = beside ] && SHARE=none  # nothing of yours reaches the team's repo
set_conf SHARE "$SHARE"
case "$SHARE" in all|agent) SHARE_AGENT=yes ;; *) SHARE_AGENT=no ;; esac
case "$SHARE" in all|learning) SHARE_LEARNING=yes ;; *) SHARE_LEARNING=no ;; esac
say "share mode: $SHARE (agent files pushed: $SHARE_AGENT, learning docs pushed: $SHARE_LEARNING)"

# .claude/skills: a link, or a copy where symlinks fail (Windows).
if [ "$MAPS" = beside ] && [ -d .claude/skills ] && [ ! -L .claude/skills ]; then
  sh .agents/kit/sync-skills.sh | sed 's/^/  /'  # beside the team's skills, one folder each
elif [ -d .claude/skills ] && [ ! -L .claude/skills ] && [ "$(conf SKILLS_LINK)" != "copy" ]; then
  note ".claude/skills is a real folder: move its own skills into .agents/skills, then run: sh .agents/kit/sync-skills.sh"
elif [ ! -L .claude/skills ]; then
  sh .agents/kit/sync-skills.sh | sed 's/^/  /'
fi

# Ignore and line-ending rules. Shared rules go in .gitignore and
# .gitattributes (committed, so teammates get them). Rules for local-only
# files go in .git/info/ (never committed, so nothing reaches the remote).
EXCLUDE=$(git rev-parse --git-path info/exclude)
ATTRIBUTES=$(git rev-parse --git-path info/attributes)
LEARNING_DIR=$(conf LEARNING_DIR)
LEDGER=$(conf LEDGER)
DECISIONS_DIR=$(conf DECISIONS_DIR)
DOC_SUFFIX=$(conf DOC_SUFFIX)
KIT_MD=${DOC_SUFFIX:-.md}  # kit docs: README.agentk.md, DECISIONS.agentk.md (empty: kit 0.5 names)
[ "$MAPS" = beside ] || remove_legacy_rules
local_rules=""
shared_rules=""
if [ "$MAPS" = beside ]; then
  # Exact paths, not whole folders: the team's own new files there must still show up.
  local_rules="*${DOC_SUFFIX:-.agentk.md}
CLAUDE.local.md
AGENTS.override.md
/.agents/
/.claude/settings.local.json
/.cursor/rules/agent-kit.mdc"
  if [ -L .claude/skills ]; then local_rules="$local_rules
/.claude/skills"
  else
    for skill in .agents/skills/*/; do
      name=${skill%/}; name=${name##*/}
      [ -f ".claude/skills/$name/.agent-kit" ] && local_rules="$local_rules
/.claude/skills/$name/"
    done
  fi
  [ "$KIT_HOOKS" = yes ] && ! tracked_any .githooks && local_rules="$local_rules
/.githooks/"
  [ -n "$LEARNING_DIR" ] && local_rules="$local_rules
/$LEARNING_DIR/"
elif [ "$SHARE_AGENT" = no ]; then
  local_rules="AGENTS.md"
  for pointer in $(conf POINTER_FILES); do local_rules="$local_rules
$pointer"; done
  local_rules="$local_rules
/DECISIONS$KIT_MD
/PLAN$KIT_MD
/TODO$KIT_MD
/.agents/
/.claude/
/.codex/
/.gemini/settings.json
/.githooks/"
  [ -n "$LEDGER" ] && local_rules="$local_rules
/$LEDGER"
  [ -n "$DECISIONS_DIR" ] && local_rules="$local_rules
/${DECISIONS_DIR%/}/"
  if [ -n "$DOC_SUFFIX" ]; then  # every doc the kit writes, wherever it is
    local_rules="$local_rules
*$DOC_SUFFIX"
    # Share mode learning still pushes the learning docs.
    [ "$SHARE_LEARNING" = yes ] && [ -n "$LEARNING_DIR" ] && local_rules="$local_rules
!/$LEARNING_DIR/**"
  fi
fi
if [ "$SHARE_AGENT" = yes ]; then
  # Files each person keeps for themselves (Claude Code writes these; wire.sh
  # writes the Codex override and the Cursor rule on each computer).
  shared_rules=".claude/settings.local.json
.claude/*.local.*
CLAUDE.local.md
/AGENTS.override.md
/.cursor/rules/agent-kit.mdc"
fi
if [ "$MAPS" != beside ] && [ -n "$LEARNING_DIR" ] && [ "$SHARE_LEARNING" = no ]; then
  if [ "$SHARE_AGENT" = yes ]; then
    shared_rules="$shared_rules
/$LEARNING_DIR/"
  else
    local_rules="$local_rules
/$LEARNING_DIR/"
  fi
fi
# Own mode in a multi-repo workspace or with Cursor direct chat style: wire.sh
# may write local AGENTS.override.md or .cursor/rules/agent-kit.mdc.
[ "$MAPS" = beside ] || local_rules="${local_rules:+$local_rules
}/AGENTS.override.md
/.cursor/rules/agent-kit.mdc"
# Task files (.agents/work/) are personal notes for work in progress: never
# committed, in every mode (beside mode already keeps all of .agents/ local).
[ "$MAPS" = beside ] || local_rules="$local_rules
/.agents/work/"
[ "$MAPS" = beside ] || write_block .gitignore "$shared_rules"
write_block "$EXCLUDE" "$local_rules"
lf_rules=$(grep -v '^#' "$T/config/gitattributes")
if [ "$MAPS" = beside ]; then
  write_block "$ATTRIBUTES" "$lf_rules"  # the team's .gitattributes stays as it is
elif [ "$SHARE_AGENT" = yes ]; then
  write_block .gitattributes "$lf_rules"
  write_block "$ATTRIBUTES" ""
else
  write_block .gitattributes ""
  write_block "$ATTRIBUTES" "$lf_rules"
fi
say "wrote ignore and line-ending rules for share mode $SHARE"

# Files git already tracks are not affected by ignore rules: stop tracking
# whatever this mode keeps local (the files stay on disk).
agent_paths="AGENTS.md :(glob)**/AGENTS.md DECISIONS$KIT_MD PLAN$KIT_MD TODO$KIT_MD .agents .claude .codex .githooks"
for pointer in $(conf POINTER_FILES); do agent_paths="$agent_paths $pointer :(glob)**/$pointer"; done
grep -qs 'kit/sessions.sh' .gemini/settings.json && agent_paths="$agent_paths .gemini/settings.json"
[ -n "$LEDGER" ] && agent_paths="$agent_paths $LEDGER"
[ -n "$DECISIONS_DIR" ] && agent_paths="$agent_paths $DECISIONS_DIR"
[ -n "$DOC_SUFFIX" ] && agent_paths="$agent_paths :(glob)**/*$DOC_SUFFIX"
[ -n "$DOC_SUFFIX" ] && [ "$SHARE_LEARNING" = yes ] && [ -n "$LEARNING_DIR" ] && agent_paths="$agent_paths :(exclude)$LEARNING_DIR"
if [ "$MAPS" = beside ]; then
  : # check.sh guards beside mode: it never suggests untracking the team's files
elif [ "$SHARE_AGENT" = no ]; then
  set -f  # the pathspecs contain ** for git, not for the shell
  # shellcheck disable=SC2086  # pathspecs, one per word
  tracked=$(git ls-files -- $agent_paths | head -5 | tr '\n' ' ')
  # shellcheck disable=SC2086
  others=$(git log --format=%ae -- $agent_paths 2>/dev/null | sort -u | grep -v -x -F "$(git config user.email || echo '<none>')" | head -3 | tr '\n' ' ')
  set +f
  if [ -n "$tracked" ] && [ -n "$others" ] && [ "$CONFIRM_UNTRACK" = no ]; then
    echo
    echo "WARNING: other people committed these agent files ($others)."
    echo "  Mode $SHARE stops tracking them. When that commit is pushed, the files are"
    echo "  DELETED for every teammate who pulls it (they stay on this machine only)."
    echo "  If the team should keep them, use --share agent or --share all instead."
    echo "  If the team agreed, run the install again with --confirm-untrack to get the command."
    note "agent files are tracked and teammates committed them: ask the user before untracking (see the WARNING above)"
  elif [ -n "$tracked" ]; then
    note "agent files are tracked but mode $SHARE keeps them local ($tracked...): run  git rm -r --cached -q --ignore-unmatch -- $agent_paths  then commit"
  fi
fi
if [ -n "$LEARNING_DIR" ] && [ "$SHARE_LEARNING" = no ] && [ -n "$(git ls-files -- "$LEARNING_DIR" | head -1)" ]; then
  note "learning docs are tracked but mode $SHARE keeps them local: run  git rm -r --cached -q --ignore-unmatch -- $LEARNING_DIR  then commit"
fi

# Executable bit in git, so macOS and Linux clones still run the hooks. Where
# the file system keeps the bit (macOS, Linux), git add picks it up, so only
# tracked scripts are marked and nothing new is staged. Where git cannot see
# it (core.fileMode=false: Windows), the kit's own scripts are staged with
# the bit, as nothing else can record it.
if [ "$SHARE_AGENT" = yes ]; then
  if [ "$(git config --bool core.fileMode)" = false ]; then
    git add --chmod=+x .githooks/pre-commit .githooks/post-commit .githooks/post-merge .agents/kit/*.sh 2>/dev/null &&
      say "staged the kit scripts as executable (this clone cannot keep the bit: core.fileMode=false)"
  else
    scripts=$(git ls-files -- .githooks .agents/kit | grep -E '(\.sh|/pre-commit|/post-[a-z]+)$' || true)
    if [ -n "$scripts" ]; then
      # shellcheck disable=SC2086  # plain kit paths, no spaces
      git update-index --chmod=+x $scripts 2>/dev/null && say "marked the tracked kit scripts executable in git"
    fi
  fi
fi

# CI: the same checks on every push and pull request.
if [ "$WANT_CI" = yes ]; then
  if [ "$SHARE_AGENT" = yes ]; then
    create_if_missing "$T/ci/github-actions.yml" .github/workflows/agent-kit.yml ||
      say "kept .github/workflows/agent-kit.yml"
  else
    note "--ci skipped: mode $SHARE keeps the kit local, so CI has no check.sh to run"
  fi
fi

cp "$KIT/VERSION" .agents/kit/VERSION.tmp
mv .agents/kit/VERSION.tmp .agents/kit/VERSION

if [ "$MAPS" = beside ]; then
  echo
  echo "Local wiring (your maps -> each agent; sh .agents/kit/wire.sh --plan shows it):"
  sh .agents/kit/wire.sh | sed 's/^/  /'
else
  sh .agents/kit/wire.sh --quiet >/dev/null 2>&1 || true
fi

if [ -n "$NOTES" ]; then
  echo
  echo "For the agent:$NOTES"
fi
echo
echo "Checks now (failures are expected until the maps are written):"
sh .agents/kit/check.sh || true
