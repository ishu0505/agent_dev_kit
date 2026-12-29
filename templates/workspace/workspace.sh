#!/bin/sh
# A multi-repo workspace: a folder (not a git repo, unless --meta) that connects
# several git repos — either subfolders here or zero-copy linked repos kept in
# their own folders via REPOS in .agent-workspace/workspace.conf (pod-add).
# The kit gives it one map, WORKSPACE.agentk.md, that every agent reads,
# mounts linked repos into Claude (.claude/settings.local.json) and Cursor /
# VS Code (<name>.code-workspace), and runs hooks across every kit repo.
# Nothing is written inside a repo except the kit's own install (with your yes)
# and, for "never install", a note in that repo's .git folder.
#
# Usage (from the workspace folder; the agent-kit and pod-add skills run these):
#   sh <kit>/templates/workspace/workspace.sh init [--name <name>] [--meta]
#   sh .agent-workspace/kit/workspace.sh <command>
#
#   init            set up this folder as a workspace (again: refresh the kit
#                   scripts; your files stay), then scan
#   add <url|path>... [--as <alias>] [--link|--worktree|--clone|--move]
#                   connect repos: local paths default to --link (zero-copy,
#                   code stays where it is; no git worktree or copy drift);
#                   URLs are cloned
#   drop <repo>     (alias: remove) unlink a linked repo from REPOS and mounts
#                   without touching the repo's folder on disk
#   open [--dry-run] <claude|codex|agy|cursor> [-- <args>...]
#                   launch the agent or IDE with linked repos pre-mounted
#   scan            refresh WORKSPACE.agentk.md, sync mounts, and list repos
#                   that wait for an answer about the kit
#   repos [--paths] one line per repo: <alias> TAB <kit|declined|none|symlink>
#                   (--paths: <alias> TAB <path> TAB <status>)
#   status          per repo: kit, catch-up queue, other people's commits,
#                   stale learning docs (plus orca-pod status when present)
#   upgrade [--all | <repo>...]
#                   refresh workspace scripts/skills and upgrade targeted (or
#                   all) kit repos; skips declined repos and lists repos without
#                   the kit as waiting (never auto-installs)
#   install [--maps beside|own] <repo>...
#                   install the kit into one or more workspace repos that do not
#                   have it yet (refuses declined repos until undeclined)
#   check [--all | <repo>...]
#                   run .agents/kit/check.sh across targeted (or all) kit repos
#   goals <args>    manage multi-repo goals (GOALS.agentk.md; delegates to ws-goals.sh)
#   where [<repo>]  the workspaces that hold this repo (default: the current one)
#   decline <repo>  "never install the kit here": a note in <repo>'s .git folder
#   undecline <repo> remove that note
#
# POSIX sh with git, grep, awk, sed and cksum, like the rest of the kit.

set -u
SELF_DIR=$(cd "$(dirname "$0")" && pwd)
STATE_HOME=${AGENT_KIT_STATE:-$HOME/.agent-kit}
REGISTRY="$STATE_HOME/workspaces"
TAB=$(printf '\t')
REPOS_BEGIN="<!-- agent-kit:repos (written by workspace.sh scan; edit only the Role column) -->"
REPOS_END="<!-- /agent-kit:repos -->"
MARK="agent-kit workspace"

die() { echo "workspace: $1"; [ -n "${2:-}" ] && echo "  fix: $2"; exit 1; }

# The shared config parser (conf_value): beside this script once installed,
# in ../kit when run from the kit source.
for _ws_lib in "$SELF_DIR/lib.sh" "$SELF_DIR/../kit/lib.sh"; do
  [ -f "$_ws_lib" ] && . "$_ws_lib" && break
done

find_root() {
  d=$(pwd -P)
  while :; do
    [ -f "$d/.agent-workspace/workspace.conf" ] && { echo "$d"; return 0; }
    [ "$d" = / ] || [ "$d" = . ] || [ -z "$d" ] && return 1
    d=$(dirname "$d")
  done
}

kit_home() {
  # A directly invoked source checkout wins over ambient settings from another workspace.
  case "$SELF_DIR" in
    */templates/workspace)
      k=$(cd "$SELF_DIR/../.." && pwd -P)
      [ -f "$k/install.sh" ] && { echo "$k"; return; }
      ;;
  esac
  if [ -f "$SELF_DIR/kit-path" ]; then k=$(cat "$SELF_DIR/kit-path"); [ -f "$k/install.sh" ] && { echo "$k"; return; }; fi
  if [ -n "${AGENT_KIT_HOME:-}" ] && [ -f "$AGENT_KIT_HOME/install.sh" ]; then echo "$AGENT_KIT_HOME"; return; fi
  k=$(cd "$SELF_DIR/../.." 2>/dev/null && pwd); [ -f "$k/install.sh" ] && { echo "$k"; return; }
  echo ""
}

python_cmd() {
  for python in python3 python py; do
    if command -v "$python" >/dev/null 2>&1 &&
       "$python" -c 'import sys; sys.exit(sys.version_info < (3, 9))' 2>/dev/null; then
      echo "$python"; return 0
    fi
  done
  return 1
}

common_dir() {  # common_dir <repo_path>: its shared .git folder, as a real path
  (cd "$1" 2>/dev/null && cd "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd -P)
}

workspace_slug() {
  raw=$(sed -n 's/^# Workspace:[[:space:]]*//p' WORKSPACE.agentk.md 2>/dev/null | tr -d '\r' | head -1)
  [ -n "$raw" ] || raw=$(basename "$(pwd -P)")
  printf '%s' "$raw" | sed 's/[^A-Za-z0-9._-]/-/g; s/^-*//; s/-*$//'
}

configured_repos() {  # <alias> TAB <path> from REPOS in .agent-workspace/workspace.conf
  [ -f .agent-workspace/workspace.conf ] || return 0
  raw=$(conf_value .agent-workspace/workspace.conf REPOS)
  for token in $raw; do
    case "$token" in
      *=*) alias=${token%%=*}; path=${token#*=} ;;
      *) path=${token%/}; alias=$(basename "$path") ;;
    esac
    [ -n "$alias" ] && [ -n "$path" ] && printf '%s\t%s\n' "$alias" "$path"
  done
}

save_configured_repos() {  # save_configured_repos "<alias=path ...>"
  conf=.agent-workspace/workspace.conf
  [ -f "$conf" ] || return 0
  val=$1
  if grep -q '^REPOS=' "$conf"; then
    awk -v v="$val" '{ sub(/\r$/, "") } /^REPOS=/ { print "REPOS=\"" v "\""; next } { print }' "$conf" > "$conf.tmp" &&
      mv "$conf.tmp" "$conf"
  else
    printf '\nREPOS="%s"\n' "$val" >> "$conf"
  fi
}

rel_or_abs() {  # rel_or_abs <abs_repo_path>: clean relative path when nearby, else real path
  ws_real=$(pwd -P)
  target=$1
  [ "$target" = "$ws_real" ] && die "cannot add the workspace folder itself"
  case "$target" in "$ws_real"/*) printf '%s\n' "${target#"$ws_real"/}"; return ;; esac
  p1=$(dirname "$ws_real")
  if [ "$p1" != / ]; then
    case "$target" in "$p1"/*) printf '../%s\n' "${target#"$p1"/}"; return ;; esac
    p2=$(dirname "$p1")
    if [ "$p2" != / ]; then
      case "$target" in "$p2"/*) printf '../../%s\n' "${target#"$p2"/}"; return ;; esac
    fi
  fi
  printf '%s\n' "$target"
}

find_child_repos() {  # physical child repos one or two levels down
  find . -mindepth 2 -maxdepth 3 \( -path './.*' -o -name node_modules \) -prune -o -name .git -print -prune 2>/dev/null |
    sed -e 's|^\./||' -e 's|/\.git$||' | LC_ALL=C sort | while IFS= read -r dir; do
      case "$dir" in */*) [ -e "${dir%/*}/.git" ] && continue ;; esac
      echo "$dir"
    done
}

list_repo_entries() {  # <alias> TAB <path> for every active child and linked repo, deduplicated
  {
    find_child_repos | while IFS= read -r dir; do
      [ -n "$dir" ] && printf '%s\t%s\n' "$dir" "$dir"
    done
    configured_repos | while IFS="$TAB" read -r alias path; do
      [ -d "$path" ] && git -C "$path" rev-parse --git-dir >/dev/null 2>&1 && printf '%s\t%s\n' "$alias" "$path"
    done
  } | while IFS="$TAB" read -r alias path; do
    cdir=$(git -C "$path" rev-parse --absolute-git-dir 2>/dev/null)
    [ -n "$cdir" ] && printf '%s\t%s\t%s\n' "$alias" "$path" "$cdir"
  done | awk -F'\t' '!seen[$3]++ && !alias_seen[$1]++ { print $1 "\t" $2 }'
}

broken_linked_repos() {  # <alias> TAB <path> for configured REPOS whose git folder is missing
  configured_repos | while IFS="$TAB" read -r alias path; do
    if [ ! -d "$path" ] || ! git -C "$path" rev-parse --git-dir >/dev/null 2>&1; then
      printf '%s\t%s\n' "$alias" "$path"
    fi
  done
}

resolve_repo() {  # resolve_repo <alias_or_path>: prints <alias> TAB <path>
  want=${1%/}
  match=$(list_repo_entries | awk -F'\t' -v w="$want" '$1 == w || $2 == w { print $1 "\t" $2; exit }')
  if [ -n "$match" ]; then printf '%s\n' "$match"; return 0; fi
  return 1
}

find_links() {  # repos reached through an OS symlink: not supported (use --link instead)
  for d in ./* ./*/*; do
    [ -L "$d" ] && [ -d "$d" ] && git -C "$d" rev-parse --git-dir >/dev/null 2>&1 && echo "${d#./}"
  done
}

conf_of() {
  [ -f "$1/.agents/agent-kit.conf" ] || return 0
  conf_value "$1/.agents/agent-kit.conf" "$2"
}
status_of() {
  if [ -f "$1/.agents/kit/VERSION" ]; then echo kit
  elif [ -f "$(common_dir "$1")/agent-kit/declined" ]; then echo declined
  else echo none; fi
}
kit_label() {
  case "$(status_of "$1")" in
    kit) maps=$(conf_of "$1" MAPS); echo "kit $(tr -d '\r\n' < "$1/.agents/kit/VERSION"), ${maps:-own}" ;;
    declined) echo "declined" ;;
    none) echo "none (no answer yet)" ;;
  esac
}
guess_base_branch() {  # guess_base_branch <path>: origin/HEAD -> main -> master -> current
  ref=$(git -C "$1" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || true)
  if [ -n "$ref" ]; then printf '%s\n' "${ref#origin/}"; return 0; fi
  for cand in main master; do
    if git -C "$1" show-ref --verify --quiet "refs/heads/$cand" 2>/dev/null ||
       git -C "$1" show-ref --verify --quiet "refs/remotes/origin/$cand" 2>/dev/null; then
      printf '%s\n' "$cand"; return 0
    fi
  done
  git -C "$1" symbolic-ref -q --short HEAD 2>/dev/null || true
}
base_label() {  # base_label <path>: `branch` when BASE_BRANCH is set, else `branch` (auto)
  cfg=$(conf_of "$1" BASE_BRANCH)
  if [ -n "$cfg" ]; then printf '`%s`\n' "$cfg"; return 0; fi
  guess=$(guess_base_branch "$1")
  if [ -n "$guess" ]; then printf '`%s` (auto)\n' "$guess"; else echo "-"; fi
}
branch_status() {  # branch_status <path>: current branch and reference base when different
  cur=$(git -C "$1" symbolic-ref -q --short HEAD 2>/dev/null || echo "(detached)")
  cfg=$(conf_of "$1" BASE_BRANCH)
  base=${cfg:-$(guess_base_branch "$1")}
  if [ -z "$base" ] || [ "$cur" = "$base" ]; then
    [ -n "$cfg" ] && printf '%s\n' "$cur" || printf '%s (auto)\n' "$cur"
  elif [ -n "$cfg" ]; then
    printf '%s (base: %s)\n' "$cur" "$base"
  else
    printf '%s (auto: %s)\n' "$cur" "$base"
  fi
}
light_map() { echo ".agent-workspace/maps/$(printf '%s' "$1" | sed 's|/|__|g').agentk.md"; }
read_first() {  # read_first <alias> <path>
  alias=$1; path=$2
  if [ -f "$path/.agents/kit/VERSION" ] && [ "$(conf_of "$path" MAPS)" = beside ]; then
    suffix=$(conf_of "$path" DOC_SUFFIX); echo "$path/AGENTS${suffix:-.agentk.md}"; return
  fi
  [ -f "$path/AGENTS.md" ] && { echo "$path/AGENTS.md"; return; }
  [ -f "$(light_map "$alias")" ] && { light_map "$alias"; return; }
  for f in README.md README.rst README.txt README; do [ -f "$path/$f" ] && { echo "$path/$f"; return; }; done
  echo "-"
}
hint_of() {
  n=$(git -C "$1" log -n 300 --format=%ae 2>/dev/null | LC_ALL=C sort -u | wc -l | tr -d ' ')
  agent_files=""; [ -f "$1/.agents/kit/VERSION" ] || agent_files=$(git -C "$1" ls-files AGENTS.md CLAUDE.md 2>/dev/null)
  if [ "${n:-0}" -gt 1 ] || [ -n "$agent_files" ]; then echo team; else echo personal; fi
}
light_age() {  # light_age <alias> <path>
  map=$(light_map "$1"); [ -f "$map" ] || return 0
  sc=$(sed -n 's/^source_commit:[[:space:]]*\([0-9a-f]*\).*/\1/p' "$map" | head -1)
  [ -n "$sc" ] && git -C "$2" cat-file -e "$sc^{commit}" 2>/dev/null || { echo "?"; return 0; }
  git -C "$2" rev-list --count "$sc..HEAD" 2>/dev/null
}

sync_mounts() {  # sync .claude/settings.local.json and <slug>.code-workspace when linked repos exist
  entries=$(configured_repos | while IFS="$TAB" read -r alias path; do
    [ -d "$path" ] && git -C "$path" rev-parse --git-dir >/dev/null 2>&1 || continue
    real=$(cd "$path" && pwd -P)
    printf '%s\t%s\t%s\n' "$alias" "$path" "$real"
  done)
  slug=$(workspace_slug)
  ws_file="${slug:-workspace}.code-workspace"
  if [ -z "$entries" ] && [ ! -f .claude/settings.local.json ] && [ ! -f "$ws_file" ]; then
    return 0
  fi
  python=$(python_cmd || true)
  if [ -n "$python" ]; then
    printf '%s\n' "$entries" | "$python" -c '
import json, pathlib, sys
ws_file = pathlib.Path(sys.argv[1])
rows = [line.rstrip("\r\n").split("\t") for line in sys.stdin if line.strip()]
real_dirs = [r[2] for r in rows if len(r) >= 3]

claude_local = pathlib.Path(".claude/settings.local.json")
if real_dirs or claude_local.exists():
    claude_local.parent.mkdir(parents=True, exist_ok=True)
    try:
        data = json.loads(claude_local.read_text()) if claude_local.exists() else {}
    except Exception:
        data = {}
    perms = data.setdefault("permissions", {})
    perms["additionalDirectories"] = real_dirs
    claude_local.write_text(json.dumps(data, indent=2) + "\n")

if rows or ws_file.exists():
    try:
        ws_data = json.loads(ws_file.read_text()) if ws_file.exists() else {}
    except Exception:
        ws_data = {}
    folders = [{"name": "workspace", "path": "."}]
    for r in rows:
        if len(r) >= 2:
            folders.append({"name": r[0], "path": r[1]})
    ws_data["folders"] = folders
    ws_file.write_text(json.dumps(ws_data, indent=2) + "\n")
' "$ws_file"
    return 0
  fi
  # Pure-POSIX fallback when Python is unavailable.
  mkdir -p .claude
  printf '%s\n' "$entries" | awk -F'\t' '
    BEGIN { print "{\n  \"permissions\": {\n    \"additionalDirectories\": [" }
    NF >= 3 { items[++n] = $3 }
    END {
      for (i = 1; i <= n; i++) printf "      \"%s\"%s\n", items[i], (i < n ? "," : "")
      print "    ]\n  }\n}"
    }' > .claude/settings.local.json
  printf '%s\n' "$entries" | awk -F'\t' '
    BEGIN { print "{\n  \"folders\": [\n    { \"name\": \"workspace\", \"path\": \".\" }" }
    NF >= 2 { printf "    ,{ \"name\": \"%s\", \"path\": \"%s\" }\n", $1, $2 }
    END { print "  ]\n}" }' > "$ws_file"
}

register() {
  mkdir -p "$STATE_HOME"
  { [ -f "$REGISTRY" ] && cat "$REGISTRY"; echo "$1"; } | while IFS= read -r w; do
    [ -n "$w" ] && [ -f "$w/.agent-workspace/workspace.conf" ] && echo "$w"
  done | awk '!seen[$0]++' > "$REGISTRY.tmp" && mv "$REGISTRY.tmp" "$REGISTRY"
}

table() {  # table <old map>: preserve Role column across child and linked repos
  printf '%s\n' "$REPOS_BEGIN" "| Repo | Role | Kit | Read first | Base |" "|---|---|---|---|---|"
  list_repo_entries | while IFS="$TAB" read -r alias path; do
    role=$(awk -F'|' -v a="\`$alias/\`" -v b="\`$alias\`" '
      { c = $2; gsub(/^ +| +$/, "", c) }
      c == a || c == b || index(c, b " (") == 1 { v = $3; gsub(/^ +| +$/, "", v); print v; exit }' "$1" 2>/dev/null)
    first=$(read_first "$alias" "$path"); [ "$first" = - ] || first="\`$first\`"
    if [ "$alias" = "$path" ]; then
      cell="\`$alias/\`"
    else
      cell="\`$alias\` (\`$path\`)"
    fi
    printf '| %s | %s | %s | %s | %s |\n' "$cell" "${role:-_say what it is_}" "$(kit_label "$path")" "$first" "$(base_label "$path")"
  done
  echo "$REPOS_END"
}

refresh_table() {
  map=WORKSPACE.agentk.md
  [ -f "$map" ] || return 0
  table "$map" > .agent-workspace/table.tmp
  if grep -qF "$REPOS_BEGIN" "$map"; then
    awk -v b="$REPOS_BEGIN" -v e="$REPOS_END" -v f=.agent-workspace/table.tmp '
      $0 == b { while ((getline line < f) > 0) print line; skip = 1; next }
      $0 == e { skip = 0; next } !skip { print }' "$map" > "$map.tmp" && mv "$map.tmp" "$map"
  else
    { cat "$map"; echo; cat .agent-workspace/table.tmp; } > "$map.tmp" && mv "$map.tmp" "$map"
  fi
  rm -f .agent-workspace/table.tmp
}

cmd_scan() {
  refresh_table
  sync_mounts
  printf '%-24s %-24s %-9s %s\n' REPO KIT HINT "READ FIRST"
  list_repo_entries | while IFS="$TAB" read -r alias path; do
    first=$(read_first "$alias" "$path")
    age=$(light_age "$alias" "$path")
    [ -n "$age" ] && [ "$age" != 0 ] && first="$first ($age commits behind: refresh the light map)"
    label=$alias; [ "$alias" = "$path" ] || label="$alias ($path)"
    printf '%-24s %-24s %-9s %s\n' "$label" "$(kit_label "$path")" "$(hint_of "$path")" "$first"
  done
  broken_linked_repos | while IFS="$TAB" read -r alias path; do
    printf '%-24s %s\n' "$alias" "missing linked repo at $path. Fix: sh .agent-workspace/kit/workspace.sh drop $alias"
  done
  find_links | while IFS= read -r link; do
    printf '%-24s %s\n' "$link" "a symlink: not supported (the wrong workspace map would load). Fix: rm $link, then: sh .agent-workspace/kit/workspace.sh add <the real path> --as $link"
  done
  waiting=$(list_repo_entries | while IFS="$TAB" read -r alias path; do [ "$(status_of "$path")" = none ] && echo "$alias"; done)
  if [ -n "$waiting" ]; then
    echo
    echo "Waiting for an answer about the kit: $(printf '%s' "$waiting" | tr '\n' ' ')"
    echo "Ask for each: install (beside for a team repo, own for a personal one) / not now / never (workspace.sh decline <repo>)."
  fi
}

cmd_repos() {
  with_paths=0
  [ "${1:-}" = --paths ] && with_paths=1
  list_repo_entries | while IFS="$TAB" read -r alias path; do
    if [ "$with_paths" = 1 ]; then
      printf '%s\t%s\t%s\n' "$alias" "$path" "$(status_of "$path")"
    else
      printf '%s\t%s\n' "$alias" "$(status_of "$path")"
    fi
  done
  find_links | while IFS= read -r link; do
    if [ "$with_paths" = 1 ]; then printf '%s\t%s\tsymlink\n' "$link" "$link"; else printf '%s\tsymlink\n' "$link"; fi
  done
}

pod_sim_status() {  # optional summary when .agent-workspace/orca/index.html exists
  [ -f .agent-workspace/orca/index.html ] || return 0
  if [ -f .agents/skills/orca-pod/status.sh ]; then
    out=$(sh .agents/skills/orca-pod/status.sh . 2>/dev/null) && [ -n "$out" ] && echo "orca-pod: $out"
    return 0
  fi
  kit=$(kit_home)
  if [ -n "$kit" ] && [ -f "$kit/templates/skills/orca-pod/status.sh" ]; then
    out=$(sh "$kit/templates/skills/orca-pod/status.sh" . 2>/dev/null) && [ -n "$out" ] && echo "orca-pod: $out"
    return 0
  fi
  list_repo_entries | while IFS="$TAB" read -r _ path; do
    if [ -f "$path/.agents/skills/orca-pod/status.sh" ]; then
      out=$(sh "$path/.agents/skills/orca-pod/status.sh" . 2>/dev/null) && [ -n "$out" ] && echo "orca-pod: $out"
      break
    fi
  done
}

cmd_status() {
  printf '%-24s %-22s %-26s %-6s %-7s %s\n' REPO KIT BRANCH QUEUE PULLED "STALE LEARNING"
  list_repo_entries | while IFS="$TAB" read -r alias path; do
    q=-; p=-; s=-
    if [ "$(status_of "$path")" = kit ]; then
      q=$(cd "$path" && sh .agents/kit/queue.sh count 2>/dev/null)
      [ -f "$path/.agents/kit/pulled.sh" ] && p=$(cd "$path" && sh .agents/kit/pulled.sh count 2>/dev/null)
      f="$(cd "$path" && cd "$(git rev-parse --git-dir)" && pwd -P)/agent-kit/stale-learning"
      s=0; [ -s "$f" ] && s=$(wc -l < "$f" | tr -d ' ')
    fi
    printf '%-24s %-22s %-26s %-6s %-7s %s\n' "$alias" "$(kit_label "$path")" "$(branch_status "$path")" "${q:--}" "${p:--}" "$s"
  done
  pod_sim_status
  if [ -f GOALS.agentk.md ] && [ -f "$SELF_DIR/ws-goals.sh" ]; then
    gsum=$(sh "$SELF_DIR/ws-goals.sh" count 2>/dev/null || true)
    [ -n "$gsum" ] && echo "goals: $gsum"
  fi
}

cmd_where() {
  target=$(common_dir "${1:-.}") || die "${1:-.} is not a git repository"
  [ -n "$target" ] || die "${1:-.} is not a git repository"
  [ -f "$REGISTRY" ] || { echo "no workspaces registered yet"; return 0; }
  while IFS= read -r w; do
    [ -f "$w/.agent-workspace/workspace.conf" ] || continue
    (cd "$w" && list_repo_entries) | while IFS="$TAB" read -r alias path; do
      [ "$(cd "$w" 2>/dev/null && common_dir "$path")" = "$target" ] && printf '%s\t%s\n' "$w" "$alias"
    done
  done < "$REGISTRY"
}

cmd_decline() {
  resolved=$(resolve_repo "${1:-}") || die "${1:-<repo>} is not a repo in this workspace" "sh .agent-workspace/kit/workspace.sh repos"
  alias=${resolved%%"$TAB"*}; path=${resolved#*"$TAB"}
  dir=$(common_dir "$path")/agent-kit; mkdir -p "$dir"
  echo "Never install the agent kit in this repo (answered on $(date +%Y-%m-%d) in workspace $(pwd -P))." > "$dir/declined"
  echo "noted in $alias's .git folder (never committed): the kit is not installed there; agents read it without writing kit files"
  refresh_table
}

cmd_undecline() {
  resolved=$(resolve_repo "${1:-}") || die "${1:-<repo>} is not a repo in this workspace"
  alias=${resolved%%"$TAB"*}; path=${resolved#*"$TAB"}
  rm -f "$(common_dir "$path")/agent-kit/declined" && echo "removed the note: the next scan asks about $alias again"
  refresh_table
}

add_one_source() {  # add_one_source <src> <as> <how>
  src=$1; as=$2; how=$3
  local_src=""
  if [ -d "$src" ] && git -C "$src" rev-parse --git-dir >/dev/null 2>&1; then
    local_src=$src
  elif [ -d "$ORIG/$src" ] && git -C "$ORIG/$src" rev-parse --git-dir >/dev/null 2>&1; then
    local_src="$ORIG/$src"
  fi
  if [ -n "$local_src" ]; then
    abs_src=$(cd "$local_src" && cd "$(git rev-parse --show-toplevel)" && pwd -P)
    dest=${as:-$(basename "$abs_src")}
    case "${how:-link}" in
      link)
        stored_path=$(rel_or_abs "$abs_src")
        existing=$(list_repo_entries | awk -F'\t' -v d="$dest" '$1 == d { print $2; exit }')
        if [ -n "$existing" ] && [ "$(common_dir "$existing")" != "$(common_dir "$abs_src")" ]; then
          die "$dest is already in this workspace ($existing)" "choose another alias with --as <name>"
        fi
        new_conf=$( { configured_repos | awk -F'\t' -v d="$dest" '$1 != d { print $1 "=" $2 }'
          printf '%s=%s\n' "$dest" "$stored_path"; } | tr '\n' ' ' | sed 's/ $//')
        save_configured_repos "$new_conf"
        target_check=$abs_src
        echo "linked $dest -> $stored_path (zero-copy; code stays in $abs_src)" ;;
      worktree)
        [ -e "$dest" ] && die "$dest already exists here" "choose another name with --as <dir>"
        git -C "$abs_src" worktree add --detach "$(pwd -P)/$dest" >/dev/null 2>&1 ||
          die "git worktree add failed for $abs_src" "use --link (default) or --clone"
        target_check="$(pwd -P)/$dest"
        echo "added $dest/ as a git worktree of $abs_src (one .git, its own folder; detached at $(git -C "$dest" rev-parse --short HEAD))"
        echo "  pick a branch there: git -C $dest switch -c <new branch>   (a branch can be checked out in one worktree only)" ;;
      clone)
        [ -e "$dest" ] && die "$dest already exists here" "choose another name with --as <dir>"
        git clone -q "$abs_src" "$dest" || die "git clone failed for $abs_src"
        target_check="$(pwd -P)/$dest"
        echo "added $dest/ as an independent clone of $abs_src" ;;
      move)
        [ -e "$dest" ] && die "$dest already exists here" "choose another name with --as <dir>"
        mv "$abs_src" "$dest" || die "could not move $abs_src"
        git -C "$dest" worktree repair >/dev/null 2>&1
        target_check="$(pwd -P)/$dest"
        echo "moved $abs_src to $dest/" ;;
    esac
  else
    [ -z "$how" ] || [ "$how" = clone ] || die "--$how needs a local repo, not a URL"
    dest=${as:-$(basename "$src" .git)}
    [ -e "$dest" ] && die "$dest already exists here" "choose another name with --as <dir>"
    git clone -q "$src" "$dest" || die "git clone failed for $src"
    target_check="$(pwd -P)/$dest"
    echo "cloned $src into $dest/"
  fi
  others=$(cmd_where "$target_check" | awk -F"$TAB" -v me="$(pwd -P)" '$1 != me { print $1 }' | tr '\n' ' ')
  [ -n "$others" ] && echo "  this repo is also in: $others"
  echo "  kit: $(kit_label "$target_check"); hint: $(hint_of "$target_check"). Ask: install (beside for a team repo, own for a personal one) / not now / never"
}

cmd_add() {
  as=""; how=""; sources=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --as) [ $# -ge 2 ] || die "--as needs a name"; as=$2; shift 2 ;;
      --link|--worktree|--clone|--move) how=${1#--}; shift ;;
      *) sources="$sources
$1"; shift ;;
    esac
  done
  sources=$(printf '%s\n' "$sources" | sed '/^$/d')
  [ -n "$sources" ] || die "add needs at least one git URL or local repo path" "workspace.sh add <path>... [--as <alias>] [--link|--worktree|--clone|--move]"
  count=$(printf '%s\n' "$sources" | wc -l | tr -d ' ')
  [ -n "$as" ] && [ "$count" -gt 1 ] && die "--as can only name one repo at a time"
  register "$(pwd -P)"
  while IFS= read -r item; do
    [ -n "$item" ] && add_one_source "$item" "$as" "$how"
  done <<EOF
$sources
EOF
  refresh_table
  sync_mounts
}

cmd_drop() {
  [ -n "${1:-}" ] || die "drop needs a linked repo alias or path" "workspace.sh drop <repo>"
  want=${1%/}
  matched=$(configured_repos | awk -F'\t' -v w="$want" '$1 == w || $2 == w { print $1 "\t" $2; exit }')
  if [ -z "$matched" ]; then
    [ -e "$want/.git" ] && die "$want/ is a folder inside this workspace, not a linked REPOS entry" "move or delete $want/ yourself if you no longer want it here, then run scan"
    die "$want is not in REPOS of .agent-workspace/workspace.conf" "sh .agent-workspace/kit/workspace.sh repos --paths"
  fi
  drop_alias=${matched%%"$TAB"*}; drop_path=${matched#*"$TAB"}
  remaining=$(configured_repos | awk -F'\t' -v a="$drop_alias" '$1 != a { print $1 "=" $2 }' | tr '\n' ' ' | sed 's/ $//')
  save_configured_repos "$remaining"
  refresh_table
  sync_mounts
  echo "dropped $drop_alias ($drop_path) from this workspace (repo files on disk untouched)"
}

cmd_open() {
  dry_run=0
  if [ "${1:-}" = --dry-run ]; then dry_run=1; shift; fi
  agent=${1:-claude}; [ $# -gt 0 ] && shift
  [ "${1:-}" = -- ] && shift
  sync_mounts
  slug=$(workspace_slug)
  ws_file="${slug:-workspace}.code-workspace"
  real_dirs=$(configured_repos | while IFS="$TAB" read -r _ path; do
    [ -d "$path" ] && git -C "$path" rev-parse --git-dir >/dev/null 2>&1 && (cd "$path" && pwd -P)
  done)
  case "$agent" in
    cursor|code)
      if [ ! -f "$ws_file" ]; then
        printf '{\n  "folders": [\n    { "name": "workspace", "path": "." }\n  ]\n}\n' > "$ws_file"
      fi
      set -- "$agent" "$ws_file" "$@" ;;
    claude|codex|agy)
      extra="$*"
      set -- "$agent"
      while IFS= read -r d; do
        [ -n "$d" ] && set -- "$@" --add-dir "$d"
      done <<EOF
$real_dirs
EOF
      # shellcheck disable=SC2086
      [ -n "$extra" ] && set -- "$@" $extra ;;
    *) die "unknown agent $agent" "use claude, codex, agy, cursor or code" ;;
  esac
  if [ "$dry_run" = 1 ]; then
    printf '%s\n' "$*"
    return 0
  fi
  exec "$@"
}

write_new() {
  if [ -e "$1" ]; then return 1; fi
  mkdir -p "$(dirname "$1")"; cp "$2" "$1"; echo "created $1"
}

# The skills that kits up to 0.26.10 put at a workspace root, before the kit
# recorded what it installs there. Never add a newer skill to this list.
UNRECORDED_SKILLS="arch-emulator architect blast-radius catch-up chat-style contract-map correct docs-sync explain-d-ez explain-d-in explain-diff force-learn force-learn-deep formal-verify handoff interrogate learning-docs lineage orca orca-dig orca-pod organize-braindump pod-add portfolio-update refactor reframe repo-md-sync scaffold sharpen todo use-adkit wrap-up ws-goals"

WS_SKILL_SUMS=.agent-workspace/kit/skills.sum  # <skill> <fingerprint installed> [<the one it replaced>]
WS_NEW_SKILL=.agent-workspace/new-skill.tmp
WS_OLD_SKILL=.agent-workspace/old-skill.tmp

older_than_records() {  # older_than_records <version>: a kit before 0.27 recorded no workspace skills
  case "$1" in 0.[0-9].*|0.1[0-9].*|0.2[0-6].*) return 0 ;; esac
  return 1
}

skill_is_unedited() {  # skill_is_unedited <name> <fingerprint>: the kit installed exactly this
  [ -f "$WS_SKILL_SUMS" ] || return 1
  tr -d '\r' < "$WS_SKILL_SUMS" |
    awk -v name="$1" -v sum="$2" '$1 == name && ($2 == sum || $3 == sum) { found = 1 } END { exit !found }'
}

record_skill() {  # record_skill <name> <new fingerprint> <replaced fingerprint, or empty>
  {
    [ ! -f "$WS_SKILL_SUMS" ] || tr -d '\r' < "$WS_SKILL_SUMS" | awk -v name="$1" '$1 != name'
    echo "$1 $2 $3"
  } > "$WS_SKILL_SUMS.tmp" && mv "$WS_SKILL_SUMS.tmp" "$WS_SKILL_SUMS" ||
    die "cannot write $WS_SKILL_SUMS" "check free space and permissions"
}

save_replaced_skill() {  # save_replaced_skill <folder> <version>: move it away; never over an earlier copy
  saved_base=".agent-workspace/replaced-skills/${2:-unknown}/${1##*/}"
  saved=$saved_base
  copy_number=2
  while [ -e "$saved" ] || [ -L "$saved" ]; do
    saved="$saved_base-$copy_number"
    copy_number=$((copy_number + 1))
  done
  mkdir -p "${saved_base%/*}" && mv "$1" "$saved" || die "cannot move $1 to $saved" "check free space and permissions"
  echo "saved the old $1 as $saved (delete it if you never edited that skill)"
}

put_skill() {  # put_skill <source folder> <dest> [<marker text>]: a full copy first, then the swap
  rm -rf "$WS_NEW_SKILL" "$WS_OLD_SKILL"
  cp -R "${1%/}" "$WS_NEW_SKILL" || die "cannot copy ${1%/}" "check free space and permissions, then run this again"
  if [ -n "${3:-}" ]; then echo "$3" > "$WS_NEW_SKILL/.agent-kit" || die "cannot write the marker for $2" "check free space"; fi
  # Two renames, so a stopped run never leaves half a skill behind.
  if [ -d "$2" ]; then
    mv "$2" "$WS_OLD_SKILL" || die "cannot replace $2" "check permissions, then run this again"
  fi
  mv "$WS_NEW_SKILL" "$2" || die "cannot put $2 in place" "check permissions, then run this again"
  rm -rf "$WS_OLD_SKILL"
}

sync_one_skill() {  # sync_one_skill <kit skill folder> <version installed before>
  sname=$(basename "$1")
  dest=".agents/skills/$sname"
  kept="NOTE kept $dest: it is yours, or you edited it. The kit's version is in $1"
  kit_sum=$(skill_sum "$1") || die "cannot read the kit skill $sname" "check the files in $1"
  current=""
  # The kit installs plain folders only, so a link or a file is the owner's.
  if [ -L "$dest" ] || { [ -e "$dest" ] && [ ! -d "$dest" ]; }; then
    echo "$kept"
    return 0
  fi
  if [ -d "$dest" ]; then
    current=$(skill_sum "$dest") || die "cannot read $dest" "check that its files are readable"
    if [ "$current" != "$kit_sum" ] && ! skill_is_unedited "$sname" "$current"; then
      # An older kit left no record of its copy: replace it, but save it first.
      case " $UNRECORDED_SKILLS " in *" $sname "*) from_old_kit=yes ;; *) from_old_kit=no ;; esac
      if [ "$from_old_kit" = no ] || ! older_than_records "$2" ||
         { [ -f "$WS_SKILL_SUMS" ] && grep -q "^$sname " "$WS_SKILL_SUMS"; }; then
        echo "$kept"
        return 0
      fi
      save_replaced_skill "$dest" "$2"
      current=""
    fi
  fi
  [ "$current" = "$kit_sum" ] && { record_skill "$sname" "$kit_sum" ""; return 0; }
  # Record both sides before the swap: a stopped run must not make either look edited.
  record_skill "$sname" "$kit_sum" "$current"
  put_skill "$1" "$dest"
}

mirror_skills() {  # mirror_skills <version installed before>: copies in .claude/skills, where links do not work
  for skill in .agents/skills/*/; do
    [ -d "$skill" ] || continue
    sname=${skill%/}; sname=${sname##*/}
    mirror=".claude/skills/$sname"
    if { [ -e "$mirror" ] || [ -L "$mirror" ]; } && [ ! -f "$mirror/.agent-kit" ]; then continue; fi
    source_sum=$(skill_sum "$skill") || die "cannot read $skill" "check that its files are readable"
    if [ -d "$mirror" ]; then
      mirror_sum=$(skill_sum "$mirror") || die "cannot read $mirror" "check that its files are readable"
      if [ "$mirror_sum" != "$source_sum" ] && [ "$mirror_sum" != "$(tr -d '\r\n' < "$mirror/.agent-kit")" ]; then
        save_replaced_skill "$mirror" "${1:-unknown}/claude"
      fi
    fi
    put_skill "$skill" "$mirror" "$source_sum"
  done
}

sync_workspace_skills() {  # install kit skills at the workspace root (.agents/skills + .claude/skills)
  old_version=""
  [ ! -f .agent-workspace/kit/VERSION ] || old_version=$(tr -d '\r\n' < .agent-workspace/kit/VERSION)
  mkdir -p .agents/skills .claude
  for kit_skill in "$1"/*/; do
    [ -d "$kit_skill" ] || continue
    sync_one_skill "$kit_skill" "$old_version"
  done
  if [ ! -d .claude/skills ] || [ -L .claude/skills ]; then
    rm -rf .claude/skills
    ln -s ../.agents/skills .claude/skills 2>/dev/null || true
    # Git Bash on Windows makes a plain copy instead of a link: start clean.
    [ -L .claude/skills ] || { rm -rf .claude/skills; mkdir -p .claude/skills; }
  fi
  [ -L .claude/skills ] || mirror_skills "$old_version"
  echo "updated .agents/skills/ (workspace skills, linked to .claude/skills)"
}

cmd_init() {
  name=""; meta=no
  while [ $# -gt 0 ]; do
    case "$1" in
      --name) [ $# -ge 2 ] || die "--name needs a value"; name=$2; shift 2 ;;
      --meta) meta=yes; shift ;;
      *) die "unknown option $1" "workspace.sh init [--name <name>] [--meta]" ;;
    esac
  done
  if git rev-parse --git-dir >/dev/null 2>&1 && [ "$meta" = no ]; then
    die "this folder is inside a git repo ($(git rev-parse --show-toplevel))" \
      "run init in the folder that holds your repos, or add --meta when this repo is the workspace (its files stay out of git)"
  fi
  kit=$(kit_home); [ -n "$kit" ] || die "cannot find the agent kit" "set AGENT_KIT_HOME to the agent_dev_kit folder"
  T="$kit/templates"
  . "$T/kit/lib.sh"
  command -v check_upgrade_version >/dev/null 2>&1 || die "kit source is too old: $kit" "run upgrade.sh from the newer kit checkout"
  check_upgrade_version .agent-workspace/kit/VERSION "$kit/VERSION" || exit 1
  name=${name:-$(basename "$(pwd -P)")}
  mkdir -p .agent-workspace/kit .agent-workspace/maps
  cp "$T/workspace/workspace.sh" "$T/workspace/ws-hook.sh" "$T/workspace/ws-goals.sh" \
    "$T/workspace/GOALS.md" "$T/workspace/GOAL.md" "$T/workspace/HANDOFF.md" \
    "$T/kit/lib.sh" "$T/kit/chat-style.sh" "$T/kit/chat-style.agentk.md" "$T/kit/chat-style-flight.agentk.md" "$T/kit/scope-warning.sh" "$T/kit/turn-state.sh" "$T/kit/docs_reminder.py" "$T/kit/handoff.sh" "$T/kit/task.sh" "$T/kit/task.agentk.md" \
    "$T/kit/explain-standard.agentk.md" "$T/kit/writing-style.agentk.md" "$T/kit/coding-standard.agentk.md" \
    .agent-workspace/kit/
  echo "$kit" > .agent-workspace/kit/kit-path
  chmod +x .agent-workspace/kit/*.sh
  echo "updated .agent-workspace/kit/ (workspace scripts, standards)"
  write_new .agent-workspace/workspace.conf "$T/workspace/workspace.conf" || true
  sed "s/<name>/$(printf '%s' "$name" | sed 's/[&/\]/\\&/g')/" "$T/workspace/WORKSPACE.md" > .agent-workspace/map.tmp
  write_new WORKSPACE.agentk.md .agent-workspace/map.tmp || {
    grep -q '^## Task routing' WORKSPACE.agentk.md 2>/dev/null ||
      echo "NOTE WORKSPACE.agentk.md is from an earlier kit: add ## System flow, ## Task routing and ## Lookalikes (see $T/workspace/WORKSPACE.md) or run agent-kit workspace step 4"
  }
  rm -f .agent-workspace/map.tmp
  made=""
  if [ "$meta" = no ] || [ ! -f .agents/kit/VERSION ]; then
    sync_workspace_skills "$T/skills"
    [ "$meta" = yes ] && made="$made .agents/skills/"
    if [ "$meta" = yes ]; then
      if [ -L .claude/skills ]; then
        made="$made .claude/skills"
      else
        for skill in .agents/skills/*/; do
          [ -d "$skill" ] || continue
          sname=${skill%/}; sname=${sname##*/}
          [ -f ".claude/skills/$sname/.agent-kit" ] && made="$made .claude/skills/$sname/"
        done
      fi
    fi
  fi
  printf '<!-- %s: written by workspace.sh init -->\n@WORKSPACE.agentk.md\n' "$MARK" > .agent-workspace/p.tmp
  if write_new CLAUDE.md .agent-workspace/p.tmp; then made="$made CLAUDE.md"
  elif ! grep -q 'WORKSPACE.agentk.md' CLAUDE.md; then
    if ! grep -qs 'WORKSPACE.agentk.md' CLAUDE.local.md; then
      { [ -s CLAUDE.local.md ] && { cat CLAUDE.local.md; echo; }; cat .agent-workspace/p.tmp; } > .agent-workspace/l.tmp &&
        mv .agent-workspace/l.tmp CLAUDE.local.md
      echo "CLAUDE.md here is not the kit's: added @WORKSPACE.agentk.md to CLAUDE.local.md instead"
      made="$made CLAUDE.local.md"
    fi
  fi
  printf '<!-- %s: written by workspace.sh init -->\n# Workspace\n\nThis folder holds or links several git repos. Read `WORKSPACE.agentk.md` before you\nwork: it lists the repos, their paths, what each one is, the contracts between them and\nthe rules. Inside a repo, that repo'"'"'s own AGENTS.md comes first.\n' "$MARK" > .agent-workspace/p.tmp
  if write_new AGENTS.md .agent-workspace/p.tmp; then made="$made AGENTS.md"
  elif ! grep -q 'WORKSPACE.agentk.md' AGENTS.md; then
    echo "AGENTS.md here is not the kit's: kept it. Add a line that says to read WORKSPACE.agentk.md, if you want Codex to find it"
  fi
  rm -f .agent-workspace/p.tmp
  write_new .claude/settings.json "$T/workspace/claude-settings.json" && made="$made .claude/settings.json" ||
    grep -q 'ws-hook.sh\\" turn' .claude/settings.json || echo "NOTE .claude/settings.json exists: merge the hooks from $T/workspace/claude-settings.json"
  write_new .codex/hooks.json "$T/workspace/codex-hooks.json" && made="$made .codex/hooks.json" ||
    grep -q 'ws-hook.sh\\" turn' .codex/hooks.json || echo "NOTE .codex/hooks.json exists: merge the hooks from $T/workspace/codex-hooks.json"
  for settings in .claude/settings.json .codex/hooks.json; do
    if [ "$meta" = yes ] && [ -n "$(git ls-files -- "$settings")" ]; then
      continue
    fi
    template=claude-settings.json; [ "$settings" = .codex/hooks.json ] && template=codex-hooks.json
    sh .agent-workspace/kit/scope-warning.sh --register-scope-hook "$settings" "$T/workspace/$template"
  done
  if [ "$meta" = no ] && [ -f "$T/workspace/agy-hooks.json" ]; then
    if [ -f .agents/hooks.json ]; then
    grep -q 'pre-tool' .agents/hooks.json 2>/dev/null ||
      echo "NOTE .agents/hooks.json already exists without PreToolUse; merge PreToolUse from $T/workspace/agy-hooks.json for workspace turn telemetry"
  else
    write_new .agents/hooks.json "$T/workspace/agy-hooks.json" && made="$made .agents/hooks.json"
  fi || true
  fi
  if [ "$meta" = yes ]; then
    exclude=$(git rev-parse --git-path info/exclude)
    mkdir -p "$(dirname "$exclude")"
    for path in /WORKSPACE.agentk.md /GOALS.agentk.md /.agent-workspace/ /.claude/settings.local.json "/*.code-workspace" $made; do
      case "$path" in /*) ;; *) path="/$path" ;; esac
      grep -qxF "$path" "$exclude" 2>/dev/null || echo "$path" >> "$exclude"
    done
    echo "kept the workspace files out of this repo's git (.git/info/exclude)"
  fi
  cp "$kit/VERSION" .agent-workspace/kit/VERSION.tmp
  mv .agent-workspace/kit/VERSION.tmp .agent-workspace/kit/VERSION
  register "$(pwd -P)"
  echo "registered $(pwd -P) in $REGISTRY"
  echo
  cmd_scan
}

resolve_targets() {  # resolve_targets [--all | <alias>...]: print <alias> TAB <path>
  all_entries=$(list_repo_entries)
  if [ $# -eq 0 ] || [ "${1:-}" = --all ]; then
    printf '%s\n' "$all_entries"
    return 0
  fi
  known=$(printf '%s\n' "$all_entries" | awk -F'\t' '{ printf "%s%s", sep, $1; sep = ", " }')
  for raw in "$@"; do
    want=${raw%/}
    match=$(printf '%s\n' "$all_entries" | awk -F'\t' -v w="$want" '$1 == w { print $0; exit }')
    [ -n "$match" ] || die "unknown repo: $raw" "known repos: ${known:-none}"
    printf '%s\n' "$match"
  done
}

orca_upgrade_report() {  # orca_upgrade_report <targets_tsv> <kit_dir>
  targets_in=$1; kit_dir=$2
  lines=""
  if [ -f .agent-workspace/orca/index.html ]; then
    reason=""
    if ! grep -q 'engine=v2' .agent-workspace/orca/index.html 2>/dev/null; then
      reason="older UI engine"
    elif [ -f "$kit_dir/templates/skills/orca-pod/status.sh" ] &&
         sh "$kit_dir/templates/skills/orca-pod/status.sh" . 2>/dev/null | grep -q "^stale${TAB}.*orca/index\.html"; then
      reason="stale"
    fi
    if [ -n "$reason" ]; then
      lines="${lines}  workspace   .agent-workspace/orca/index.html ($reason) -> orca-pod sync
"
    fi
  fi
  while IFS="$TAB" read -r alias path; do
    [ -n "$alias" ] || continue
    [ "$(status_of "$path")" = kit ] || continue
    ldir=$(conf_of "$path" LEARNING_DIR); [ -n "$ldir" ] || ldir=learning_docs
    sim="$path/$ldir/orca/index.html"
    [ -f "$sim" ] || continue
    reason=""
    if ! grep -q 'engine=v2' "$sim" 2>/dev/null; then
      reason="older UI engine"
    elif [ -f "$path/.agents/skills/orca/status.sh" ] &&
         (cd "$path" && sh .agents/skills/orca/status.sh 2>/dev/null | grep -q "^stale${TAB}.*orca/index\.html"); then
      reason="stale"
    fi
    if [ -n "$reason" ]; then
      lines="${lines}  $(printf '%-11s' "$alias") $ldir/orca/index.html ($reason) -> orca sync in $alias
"
    fi
  done <<EOF
$targets_in
EOF
  if [ -n "$lines" ]; then
    echo
    echo "Orca simulators needing upgrade/sync:"
    printf '%s' "$lines"
  fi
}

upgrade_repo() {  # upgrade_repo <name to show> <path>: install this kit version in one repo
  old_ver=$(tr -d '\r\n' < "$2/.agents/kit/VERSION" 2>/dev/null)
  if ! out=$(sh "$kit/install.sh" "$2" 2>&1); then
    echo "  FAIL        $1: install.sh failed"
    printf '%s\n' "$out" | sed 's/^/    /'
    return 1
  fi
  if [ "$(conf_of "$2" MAPS)" = beside ] && [ -f "$2/.agents/kit/wire.sh" ]; then
    (cd "$2" && sh .agents/kit/wire.sh >/dev/null 2>&1) || true
  fi
  new_ver=$(tr -d '\r\n' < "$2/.agents/kit/VERSION" 2>/dev/null)
  if [ "$old_ver" = "$new_ver" ]; then
    echo "  up to date  $1 ($new_ver)"
  else
    echo "  upgraded    $1 ($old_ver -> $new_ver)"
  fi
}

cmd_upgrade() {
  if [ "${1:-}" = --all ]; then shift; fi
  for arg in "$@"; do
    case "$arg" in -*) die "unknown option $arg" "workspace.sh upgrade [--all | <repo>...]" ;; esac
  done
  kit=$(kit_home); [ -n "$kit" ] || die "cannot find the agent kit" "set AGENT_KIT_HOME to the agent_dev_kit folder"
  targets=$(resolve_targets "$@") || { printf '%s\n' "$targets"; exit 1; }
  . "$kit/templates/kit/lib.sh"
  command -v check_upgrade_version >/dev/null 2>&1 || die "kit source is too old: $kit" "run upgrade.sh from the newer kit checkout"
  while IFS="$TAB" read -r alias path; do
    [ -n "$alias" ] || continue
    check_upgrade_version "$path/.agents/kit/VERSION" "$kit/VERSION" || exit 1
  done <<EOF
$targets
EOF
  check_upgrade_version .agents/kit/VERSION "$kit/VERSION" || exit 1
  if git rev-parse --git-dir >/dev/null 2>&1; then
    cmd_init --meta
  else
    cmd_init
  fi
  echo
  echo "Repos:"
  failed=0
  # A --meta workspace is itself a kit repo: both copies share one state.
  if [ -f .agents/kit/VERSION ]; then
    upgrade_repo "this folder" . || failed=1
  fi
  while IFS="$TAB" read -r alias path; do
    [ -n "$alias" ] || continue
    case "$(status_of "$path")" in
      kit) upgrade_repo "$alias" "$path" || failed=1 ;;
      none)
        echo "  waiting     $alias (no kit — install with: sh .agent-workspace/kit/workspace.sh install $alias)"
        ;;
      declined)
        echo "  skipped     $alias (declined)"
        ;;
    esac
  done <<EOF
$targets
EOF
  refresh_table
  orca_upgrade_report "$targets" "$kit"
  return "$failed"
}

cmd_install() {
  maps=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --maps) [ $# -ge 2 ] || die "--maps needs beside or own"; maps=$2; shift 2 ;;
      -*) die "unknown option $1" "workspace.sh install [--maps beside|own] <repo>..." ;;
      *) break ;;
    esac
  done
  [ -z "$maps" ] || [ "$maps" = beside ] || [ "$maps" = own ] || die "invalid --maps: $maps" "use beside or own"
  [ $# -gt 0 ] || die "install needs at least one repo alias" "workspace.sh install [--maps beside|own] <repo>..."
  kit=$(kit_home); [ -n "$kit" ] || die "cannot find the agent kit" "set AGENT_KIT_HOME to the agent_dev_kit folder"
  targets=$(resolve_targets "$@") || { printf '%s\n' "$targets"; exit 1; }
  failed=0
  while IFS="$TAB" read -r alias path; do
    [ -n "$alias" ] || continue
    case "$(status_of "$path")" in
      kit)
        echo "  already     $alias (already has kit — use: sh .agent-workspace/kit/workspace.sh upgrade $alias)"
        ;;
      declined)
        echo "  skipped     $alias (declined — run: sh .agent-workspace/kit/workspace.sh undecline $alias)"
        ;;
      none)
        mode=$maps
        if [ -z "$mode" ]; then
          if [ "$(hint_of "$path")" = team ]; then mode=beside; else mode=own; fi
        fi
        if [ "$mode" = beside ]; then
          out=$(sh "$kit/install.sh" --maps beside "$path" 2>&1) || { echo "  FAIL        $alias"; printf '%s\n' "$out" | sed 's/^/    /'; failed=1; continue; }
          [ -f "$path/.agents/kit/wire.sh" ] && (cd "$path" && sh .agents/kit/wire.sh >/dev/null 2>&1) || true
        else
          out=$(sh "$kit/install.sh" "$path" 2>&1) || { echo "  FAIL        $alias"; printf '%s\n' "$out" | sed 's/^/    /'; failed=1; continue; }
        fi
        ver=$(tr -d '\r\n' < "$path/.agents/kit/VERSION" 2>/dev/null)
        echo "  installed   $alias (kit $ver, $mode)"
        ;;
    esac
  done <<EOF
$targets
EOF
  refresh_table
  return "$failed"
}

cmd_check() {
  if [ "${1:-}" = --all ]; then shift; fi
  for arg in "$@"; do
    case "$arg" in -*) die "unknown option $arg" "workspace.sh check [--all | <repo>...]" ;; esac
  done
  failed=0
  if [ -f .agent-workspace/workspace.conf ] && [ -f "$SELF_DIR/lib.sh" ]; then
    (
      CHAT_STYLE=""
      . "$SELF_DIR/lib.sh"
      malformed=$(parse_conf_file .agent-workspace/workspace.conf | sed -n 's/=__MALFORMED__:.*//p' | tr '\n' ' ')
      if [ -n "$malformed" ]; then
        echo "  FAIL  .agent-workspace/workspace.conf: malformed: $malformed"
        echo "    fix: write each as KEY=\"value\", with nothing after the closing quote but an optional # comment"
        exit 1
      fi
      load_conf .agent-workspace/workspace.conf
      case "$CHAT_STYLE" in
        ""|native|off|direct|flight) exit 0 ;;
        *)
          echo "  FAIL  .agent-workspace/workspace.conf: CHAT_STYLE=\"$CHAT_STYLE\" is not a chat style"
          echo "    fix: set CHAT_STYLE to \"native\" (default), \"direct\", \"flight\", \"off\", or \"\" in .agent-workspace/workspace.conf"
          exit 1 ;;
      esac
    ) || failed=1
  fi
  targets=$(resolve_targets "$@") || { printf '%s\n' "$targets"; exit 1; }
  while IFS="$TAB" read -r alias path; do
    [ -n "$alias" ] || continue
    if [ "$(status_of "$path")" != kit ]; then
      echo "  skip  $alias (no kit)"
      continue
    fi
    if out=$(cd "$path" && sh .agents/kit/check.sh 2>&1); then
      echo "  ok    $alias"
    else
      echo "  FAIL  $alias"
      printf '%s\n' "$out" | sed 's/^/    /'
      failed=1
    fi
  done <<EOF
$targets
EOF
  return "$failed"
}

cmd=${1:-scan}; [ $# -gt 0 ] && shift
ORIG=$(pwd -P)
if [ "$cmd" = where ]; then
  target=$(cd "$ORIG" && cd "${1:-.}" 2>/dev/null && pwd -P) || die "${1:-.} is not a folder"
  set -- "$target"
fi
if [ "$cmd" != init ] && [ "$cmd" != where ]; then
  root=$(find_root) || die "not inside a workspace" "run: sh <agent_dev_kit>/templates/workspace/workspace.sh init  (in your workspace folder)"
  if [ "$cmd" = upgrade ] && [ "$ORIG" != "$root" ]; then
    die "upgrade must run at the workspace root: $root" "cd to that root and rerun, or use upgrade.sh repo <repo-root>"
  fi
  cd "$root" || exit 1
fi
# Run upgrades from the source: copying over a shell script that is still
# executing can corrupt its remaining input on some shells.
case "$cmd" in
  init|upgrade)
    kit=$(kit_home); [ -n "$kit" ] || die "cannot find the agent kit" "set AGENT_KIT_HOME to the agent_dev_kit folder"
    source_dir=$(cd "$kit/templates/workspace" && pwd -P) || exit 1
    if [ "$source_dir" != "$(cd "$SELF_DIR" && pwd -P)" ]; then
      . "$kit/templates/kit/lib.sh"
      command -v check_upgrade_version >/dev/null 2>&1 || die "kit source is too old: $kit" "run upgrade.sh from the newer kit checkout"
      check_upgrade_version .agent-workspace/kit/VERSION "$kit/VERSION" || exit 1
      exec sh "$source_dir/workspace.sh" "$cmd" "$@"
    fi
    ;;
esac
case "$cmd" in
  init) cmd_init "$@" ;;
  add) cmd_add "$@" ;;
  drop|remove) cmd_drop "$@" ;;
  open) cmd_open "$@" ;;
  scan) cmd_scan ;;
  repos) cmd_repos "$@" ;;
  status) cmd_status ;;
  upgrade) cmd_upgrade "$@" ;;
  install) cmd_install "$@" ;;
  check) cmd_check "$@" ;;
  goals) [ -f "$SELF_DIR/ws-goals.sh" ] || die "ws-goals.sh is missing" "run: sh .agent-workspace/kit/workspace.sh upgrade"; sh "$SELF_DIR/ws-goals.sh" "$@" ;;
  where) cmd_where "$@" ;;
  decline) cmd_decline "$@" ;;
  undecline) cmd_undecline "$@" ;;
  *) echo "usage: workspace.sh init|add|drop|open|scan|repos|status|upgrade|install|check|goals|where|decline|undecline (see the top of this file)"; exit 2 ;;
esac
