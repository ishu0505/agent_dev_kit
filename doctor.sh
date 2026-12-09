#!/bin/sh
# Which repos in a folder use the kit, and which agents use it there.
# Read only. Run it from the kit, at a folder that holds repos (a Cursor or
# VS Code workspace, a multi-repo workspace) or inside one repo.
#
# Usage: sh <agent_dev_kit>/doctor.sh [--stale] [folder]   (default: the current folder)
#
# For each git repo (the folder itself, its subfolders two levels down, and any
# zero-copy linked REPOS in .agent-workspace/workspace.conf):
# the kit version (or "no kit"), the level (repo, or part of a workspace), and
# per agent its wiring and its last session start from that repo's
# sessions.log. Cursor has no kit hooks: its sign is the first-reply line.
# --stale also lists, per repo, the docs behind their code (stale.sh) and
# stale or orphaned orca / orca-pod simulators. No agent runs: zero tokens.
KIT=$(cd "$(dirname "$0")" && pwd)
LATEST=$(tr -d '\r\n' < "$KIT/VERSION")
STALE=0
if [ "${1:-}" = --stale ]; then STALE=1; shift; fi
FOLDER=${1:-.}
cd "$FOLDER" || { echo "doctor: no folder $FOLDER"; exit 1; }
FOLDER=$(pwd)
TAB=$(printf '\t')
IS_WS=0
[ -f .agent-workspace/workspace.conf ] && IS_WS=1

if [ "$IS_WS" = 1 ]; then
  echo "Workspace: $FOLDER (kit $(tr -d '\r\n' < .agent-workspace/kit/VERSION 2>/dev/null), map WORKSPACE.agentk.md)"
  if [ "$STALE" = 1 ] && [ -f "$KIT/templates/skills/orca-pod/status.sh" ] && { [ -f .agent-workspace/orca/index.html ] || [ -d .agent-workspace/orca/digs ]; }; then
    pod_out=$(sh "$KIT/templates/skills/orca-pod/status.sh" . 2>/dev/null)
    while IFS="$TAB" read -r pod_state pod_page pod_detail; do
      [ -n "$pod_state" ] || continue
      case "$pod_state" in
        stale|orphan)
          STALE_FOUND_POD=1
          case "$pod_page" in
            */digs/*) echo "  orca-dig: $pod_page — $pod_detail" ;;
            *) echo "  orca-pod simulator: $pod_state ($pod_detail)" ;;
          esac ;;
      esac
    done <<EOF
$pod_out
EOF
  fi
  echo
fi

STALE_FOUND=${STALE_FOUND_POD:-0}
repo_base_conf() {  # repo_base_conf <repo>: BASE_BRANCH from agent-kit.conf, or empty
  [ -f "$1/.agents/agent-kit.conf" ] || return 0
  tr -d '\r' < "$1/.agents/agent-kit.conf" |
    sed -n 's/^[[:space:]]*BASE_BRANCH="\{0,1\}\([^"]*\)"\{0,1\}[[:space:]]*$/\1/p' | tail -1
}
repo_guess_base() {  # repo_guess_base <repo>: origin/HEAD -> main -> master -> current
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
repo_branch_summary() {  # repo_branch_summary <repo>: branch + base note for doctor header
  cur=$(git -C "$1" symbolic-ref -q --short HEAD 2>/dev/null || echo "(detached)")
  cfg=$(repo_base_conf "$1")
  base=${cfg:-$(repo_guess_base "$1")}
  if [ -n "$cfg" ]; then
    if [ "$cur" = "$cfg" ]; then printf 'branch: %s (base)' "$cur"
    else printf 'branch: %s (base: %s)' "$cur" "$cfg"; fi
  elif [ -n "$base" ]; then
    if [ "$cur" = "$base" ]; then printf 'branch: %s (base unset)' "$cur"
    else printf 'branch: %s (base unset; guessed: %s)' "$cur" "$base"; fi
  else
    printf 'branch: %s' "$cur"
  fi
}
stale_report() {  # stale_report <repo>: its stale docs and orca simulator, two lines at most
  cur_br=$(git -C "$1" symbolic-ref -q --short HEAD 2>/dev/null || echo "(detached)")
  cfg_br=$(repo_base_conf "$1")
  base_br=${cfg_br:-$(repo_guess_base "$1")}
  [ -n "$base_br" ] && [ "$cur_br" != "$base_br" ] && echo "  branch: $cur_br (not base $base_br)"
  if [ ! -f "$1/.agents/kit/stale.sh" ]; then
    echo "  (this kit has no stale.sh: upgrade to see stale docs)"; return
  fi
  docs=$(cd "$1" && sh .agents/kit/stale.sh 2>/dev/null | cut -f1)
  sim=""; digs=""
  if [ -f "$1/.agents/skills/orca/status.sh" ]; then
    orca_out=$(cd "$1" && sh .agents/skills/orca/status.sh 2>/dev/null)
    sim=$(printf '%s\n' "$orca_out" | awk -F'\t' '
      $2 !~ /\/digs\// && ($1 == "stale" || $1 == "orphan") { print $1 " (" $3 ")" }')
    digs=$(printf '%s\n' "$orca_out" | awk -F'\t' '
      $2 ~ /\/digs\// && $1 == "stale" { print $2 " — " $3 }')
  elif [ -f "$1/.agents/skills/interactive-docs/status.sh" ]; then
    sim=$(cd "$1" && sh .agents/skills/interactive-docs/status.sh 2>/dev/null | cut -f1 |
      awk '$1 == "current" || $1 == "stale" { built = 1 }
           $1 == "stale" || $1 == "orphan" || $1 == "missing" { count[$1]++ }
           END { if (!built) delete count["missing"]
                 for (state in count) printf "%s%d %s", (n++ ? ", " : ""), count[state], state }')
  fi
  if [ -z "$docs" ] && [ -z "$sim" ] && [ -z "$digs" ]; then echo "  docs: up to date"; return; fi
  STALE_FOUND=1
  if [ -n "$docs" ]; then
    count=$(printf '%s\n' "$docs" | grep -c .)
    first=$(printf '%s\n' "$docs" | head -3 | tr '\n' ' ' | sed 's/ $//; s/ /, /g')
    more=""; [ "$count" -gt 3 ] && more=", ..."
    echo "  stale docs: $count ($first$more)"
  fi
  [ -z "$sim" ] || echo "  orca simulator: $sim"
  [ -z "$digs" ] || printf '%s\n' "$digs" | sed 's/^/  orca-dig: /'
}

if [ "$IS_WS" = 1 ] && [ -f .agent-workspace/kit/workspace.sh ]; then
  entries=$(sh .agent-workspace/kit/workspace.sh repos --paths 2>/dev/null | awk -F'\t' '$3 != "symlink" { print $1 "\t" $2 }')
else
  entries=$( { [ -e .git ] && printf '.\t.\n'
    find . -mindepth 2 -maxdepth 3 -name .git -prune -print 2>/dev/null | sed 's|/\.git$||' | while IFS= read -r r; do
      printf '%s\t%s\n' "${r#./}" "$r"
    done
  } | LC_ALL=C sort -u)
fi
[ -n "$entries" ] || { echo "doctor: no git repos in $FOLDER or two levels below it."; exit 0; }

while IFS="$TAB" read -r label repo; do
  [ -n "$repo" ] || continue
  name=$label
  [ "$repo" = . ] && name="$(basename "$FOLDER") (this folder)"
  if [ ! -f "$repo/.agents/kit/VERSION" ]; then
    echo "$name: no kit"
    continue
  fi
  version=$(tr -d '\r\n' < "$repo/.agents/kit/VERSION")
  note=""; [ "$version" = "$LATEST" ] || note=" (kit $LATEST is out: agent-kit upgrade)"
  level=repo
  if [ "$IS_WS" = 1 ]; then
    level="repo, in a workspace"
  else
    for up in .. ../..; do
      [ -f "$repo/$up/.agent-workspace/workspace.conf" ] && { level="repo, in a workspace"; break; }
    done
  fi
  echo "$name: kit $version$note; level: $level; $(repo_branch_summary "$repo")"
  if [ -f "$repo/.agents/kit/sessions.sh" ]; then
    (cd "$repo" && sh .agents/kit/sessions.sh report) | awk -F '\t' '{ printf "  %-12s %-24s last session: %s\n", $1, $2, $3 }'
  else
    echo "  (this kit has no session log: upgrade to 0.14.0 or later to see each agent)"
  fi
  [ "$STALE" = 1 ] && stale_report "$repo"
done <<EOF
$entries
EOF
echo
[ "$STALE_FOUND" = 1 ] &&
  echo "Stale docs: run docs-sync in each repo listed (and orca sync / orca-pod sync for stale simulators)."
echo "A repo where an agent says never or no: that agent does not get the kit there."
echo "Cursor: open a chat in each repo; its first reply must start with \"agent-kit\". If not, type /use-adkit."
