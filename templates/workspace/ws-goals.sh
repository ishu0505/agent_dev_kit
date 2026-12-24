#!/bin/sh
# Workspace goals: multi-repo goals kept in GOALS.agentk.md at the workspace
# root, with stage contracts and handoff packets in .agent-workspace/goals/.
# Single-repo todos stay in that repo's TODO.agentk.md; child statuses here
# are read live from each repo's TODO.agentk.md so state never drifts.
#
# Usage (from the workspace folder; the ws-goals skill runs these):
#   sh .agent-workspace/kit/ws-goals.sh add <title>
#   sh .agent-workspace/kit/ws-goals.sh link <id> <alias>#<T-NNN>
#   sh .agent-workspace/kit/ws-goals.sh link <id> <alias> --inline <note>
#   sh .agent-workspace/kit/ws-goals.sh check-inline <id> <alias>
#   sh .agent-workspace/kit/ws-goals.sh list [open|doing|ready]
#   sh .agent-workspace/kit/ws-goals.sh show <id>
#   sh .agent-workspace/kit/ws-goals.sh set <id> <open|doing>
#   sh .agent-workspace/kit/ws-goals.sh start <id>
#   sh .agent-workspace/kit/ws-goals.sh handoff <id> <stage>
#   sh .agent-workspace/kit/ws-goals.sh done [--force] <id>
#   sh .agent-workspace/kit/ws-goals.sh count
#
# An ID is G-001, g-1 or 1. Deleted IDs are never reused.
# Installed by agent_dev_kit; do not edit here.

set -u
KIT_DIR=$(cd "$(dirname "$0")" && pwd)
for _goals_lib in "$KIT_DIR/lib.sh" "$KIT_DIR/../kit/lib.sh"; do
  [ -f "$_goals_lib" ] && . "$_goals_lib" && break
done
TAB=$(printf '\t')
GOALS_FILE="GOALS.agentk.md"
GOALS_DIR=".agent-workspace/goals"

stop() {  # stop <message> [exit code]
  echo "ws-goals: $1"; exit "${2:-1}"
}

find_root() {
  d=$(pwd -P)
  while :; do
    [ -f "$d/.agent-workspace/workspace.conf" ] && { echo "$d"; return 0; }
    [ "$d" = / ] || [ "$d" = . ] || [ -z "$d" ] && return 1
    d=$(dirname "$d")
  done
}

ROOT=$(find_root) || stop "not inside a workspace; run workspace.sh init in your workspace folder"
cd "$ROOT" || exit 1

goal_id() {  # goal_id <G-001 | g-1 | 1>: normalized G-NNN
  digits=$(printf '%s' "$1" | sed 's/^[Gg]-//')
  case "$digits" in ''|*[!0-9]*) stop "\"$1\" is not a goal ID; see them with: sh .agent-workspace/kit/ws-goals.sh list" 2 ;; esac
  printf 'G-%03d' "$(printf '%s' "$digits" | sed 's/^0*\(.\)/\1/')"
}

todo_id() {  # todo_id <T-007 | t-7 | 7>: normalized T-NNN
  digits=$(printf '%s' "$1" | sed 's/^[Tt]-//')
  case "$digits" in ''|*[!0-9]*) stop "\"$1\" is not a todo ID (expected T-NNN)" 2 ;; esac
  printf 'T-%03d' "$(printf '%s' "$digits" | sed 's/^0*\(.\)/\1/')"
}

slugify() {  # lowercase ascii slug, max 32 chars
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' |
    sed 's/[^a-z0-9]/-/g; s/--*/-/g; s/^-//; s/-$//' | cut -c1-32 | sed 's/-$//'
}

goals_raw() {  # id TAB status TAB order TAB children TAB title
  [ -f "$GOALS_FILE" ] || return 0
  awk 'BEGIN { OFS = "\t" }
    { sub(/\r$/, "") }
    function flush() { if (id != "") print id, status, order, children, title }
    /^## G-[0-9]+:/ {
      flush(); id = $2; sub(/:$/, "", id)
      title = $0; sub(/^## G-[0-9]+:[ \t]*/, "", title)
      status = ""; order = ""; children = ""; next }
    /^## / { flush(); id = ""; next }
    id != "" && /^Status:/ { v = $0; sub(/^Status:[ \t]*/, "", v); status = v }
    id != "" && /^Order:/ { v = $0; sub(/^Order:[ \t]*/, "", v); order = v }
    id != "" && /^Children:/ { v = $0; sub(/^Children:[ \t]*/, "", v); children = v }
    END { flush() }' "$GOALS_FILE"
}

has_goal() {
  goals_raw | awk -F '\t' -v i="$1" '$1 == i { found = 1 } END { exit !found }'
}

rewrite() {  # rewrite <awk program> [awk -v args...]
  program=$1; shift
  awk "$@" "{ sub(/\\r\$/, \"\") } $program" "$GOALS_FILE" |
    awk 'NF { while (blanks > 0) { print ""; blanks-- } print; next } { blanks++ }' > "$GOALS_FILE.tmp" &&
    mv "$GOALS_FILE.tmp" "$GOALS_FILE"
}

load_repos() {  # cached <alias> TAB <path> TAB <kit|declined|none|symlink>
  [ -n "${WS_REPOS_CACHE:-}" ] && return 0
  WS_REPOS_CACHE=$(sh "$KIT_DIR/workspace.sh" repos --paths 2>/dev/null || true)
}

repo_todo_file() {  # repo_todo_file <repo_path>: path to its TODO<DOC_SUFFIX>
  rpath=$1
  suffix=$(conf_value "$rpath/.agents/agent-kit.conf" DOC_SUFFIX 2>/dev/null)
  echo "$rpath/TODO${suffix:-.agentk.md}"
}

child_live_status() {  # child_live_status <token>: prints open|doing|done|unlinked
  tok=$(printf '%s' "$1" | tr -d '`')
  case "$tok" in
    *:inline-done) echo done; return 0 ;;
    *:inline) echo open; return 0 ;;
    *#*)
      alias=${tok%%#*}; tid=${tok#*#}
      load_repos
      entry=$(printf '%s\n' "$WS_REPOS_CACHE" | awk -F '\t' -v a="$alias" '$1 == a { print $2 "\t" $3; exit }')
      [ -n "$entry" ] || { echo unlinked; return 0; }
      rpath=${entry%%"$TAB"*}; rkit=${entry#*"$TAB"}
      [ "$rkit" = kit ] || { echo unlinked; return 0; }
      tfile=$(repo_todo_file "$rpath")
      [ -f "$tfile" ] || { echo done; return 0; }
      st=$(awk -v id="$tid" '{ sub(/\r$/, "") }
        /^## / { inside = (index($0, "## " id ":") == 1) }
        inside && /^Status:/ { print $2; found = 1; exit }
        END { if (!found) print "done" }' "$tfile")
      echo "${st:-open}"
      ;;
    *) echo open ;;
  esac
}

goal_stats() {  # goal_stats <children_str>: prints <done>/<total> TAB <next_tok_or_dash> TAB <open_count> TAB <unlinked_count>
  total=0; done_n=0; open_n=0; unlinked_n=0; next_tok=""
  for raw in $1; do
    tok=$(printf '%s' "$raw" | tr -d '`,')
    [ -n "$tok" ] || continue
    total=$((total + 1))
    st=$(child_live_status "$tok")
    case "$st" in
      done) done_n=$((done_n + 1)) ;;
      unlinked)
        unlinked_n=$((unlinked_n + 1))
        [ -n "$next_tok" ] || next_tok="$tok(unlinked)" ;;
      *)
        open_n=$((open_n + 1))
        [ -n "$next_tok" ] || next_tok="$tok" ;;
    esac
  done
  printf '%s/%s\t%s\t%s\t%s\n' "$done_n" "$total" "${next_tok:--}" "$open_n" "$unlinked_n"
}

goal_dir_for() {  # goal_dir_for <G-NNN>: existing dir path or empty
  [ -d "$GOALS_DIR" ] || return 0
  for d in "$GOALS_DIR/$1"-*; do
    [ -d "$d" ] && { echo "$d"; return 0; }
  done
}

ensure_goal_dir() {  # ensure_goal_dir <G-NNN>: creates dir + GOAL.agentk.md if missing; prints dir path
  gid=$1
  existing=$(goal_dir_for "$gid")
  if [ -n "$existing" ]; then
    echo "$existing"; return 0
  fi
  title=$(goals_raw | awk -F '\t' -v i="$gid" '$1 == i { print $5; exit }')
  slug=$(slugify "$title")
  dir="$GOALS_DIR/${gid}-${slug:-goal}"
  mkdir -p "$dir"
  if [ ! -f "$dir/GOAL.agentk.md" ]; then
    [ -f "$KIT_DIR/GOAL.md" ] || stop "$KIT_DIR/GOAL.md is missing; run: sh .agent-workspace/kit/workspace.sh upgrade"
    esc_title=$(printf '%s' "$title" | sed 's/[&/\]/\\&/g')
    sed -e "s/<ID>/$gid/g" -e "s/<TITLE>/$esc_title/g" "$KIT_DIR/GOAL.md" > "$dir/GOAL.agentk.md"
  fi
  echo "$dir"
}

add_goal() {  # add_goal <title...>
  title=$(printf '%s' "$*" | tr -d '\r\n')
  [ -n "$title" ] || stop "give a title: sh .agent-workspace/kit/ws-goals.sh add \"<title>\"" 2
  if [ ! -f "$GOALS_FILE" ]; then
    [ -f "$KIT_DIR/GOALS.md" ] || stop "$KIT_DIR/GOALS.md is missing; run: sh .agent-workspace/kit/workspace.sh upgrade"
    cp "$KIT_DIR/GOALS.md" "$GOALS_FILE" || exit 1
  fi
  recorded=$(tr -d '\r' < "$GOALS_FILE" | awk '/^Next ID:/ { print $3 + 0; exit }')
  highest=$(goals_raw | awk -F '\t' '{ n = substr($1, 3) + 0; if (n > max) max = n } END { print max + 0 }')
  number=$recorded
  [ -n "$number" ] && [ "$number" -gt "$highest" ] || number=$((highest + 1))
  id=$(printf 'G-%03d' "$number")
  had_line=0; [ -n "$recorded" ] && had_line=1
  rewrite '/^Next ID:/ && !done { print "Next ID: " n + 1; done = 1; next }
    !had && !done && /^# / { print; print ""; print "Next ID: " n + 1; done = 1; next }
    { print }' -v n="$number" -v had="$had_line"
  printf '\n## %s: %s\n\nStatus: open\nAdded: %s\nOrder:\nChildren:\nContract:\n' \
    "$id" "$title" "$(date +%Y-%m-%d)" >> "$GOALS_FILE"
  echo "$id"
}

link_child() {  # link_child <G-NNN> <alias#T-NNN | alias --inline note>
  gid=$1; shift
  has_goal "$gid" || stop "no goal $gid in $GOALS_FILE; see them with: sh .agent-workspace/kit/ws-goals.sh list"
  spec=${1:-}
  [ -n "$spec" ] || stop "usage: ws-goals.sh link <id> <alias>#<T-NNN> | <alias> --inline <note>" 2
  note=""
  case "$spec" in
    *#*)
      alias=${spec%%#*}; raw_tid=${spec#*#}
      norm_tid=$(todo_id "$raw_tid") || { echo "$norm_tid"; exit 2; }
      token="\`${alias}#${norm_tid}\`"
      ;;
    *)
      alias=$spec; shift
      [ "${1:-}" = "--inline" ] || stop "expected <alias>#<T-NNN> or <alias> --inline <note>" 2
      shift
      note=$(printf '%s' "$*" | tr -d '\r\n')
      [ -n "$note" ] || stop "--inline needs a short note of the step for $alias" 2
      token="\`${alias}:inline\`"
      ;;
  esac
  rewrite '
    /^## / {
      if (inside && note != "" && !added_note) { print "- " alias " (no kit): " note; added_note = 1 }
      inside = (index($0, "## " id ":") == 1)
    }
    inside && /^Order:/ {
      val = $0; sub(/^Order:[ \t]*/, "", val)
      if (index(" " val " ", " `" alias "` ") == 0) {
        if (val == "") print "Order: `" alias "`"
        else print "Order: " val " -> `" alias "`"
      } else { print }
      next
    }
    inside && /^Children:/ {
      val = $0; sub(/^Children:[ \t]*/, "", val)
      if (index(" " val " ", " " tok " ") == 0) {
        if (val == "") print "Children: " tok
        else print "Children: " val " " tok
      } else { print }
      next
    }
    { print }
    END { if (inside && note != "" && !added_note) print "- " alias " (no kit): " note }
  ' -v id="$gid" -v alias="$alias" -v tok="$token" -v note="$note"
  echo "ws-goals: linked $token to $gid"
}

check_inline() {  # check_inline <G-NNN> <alias>
  gid=$1; alias=${2:-}
  [ -n "$alias" ] || stop "usage: ws-goals.sh check-inline <id> <alias>" 2
  has_goal "$gid" || stop "no goal $gid in $GOALS_FILE; see them with: sh .agent-workspace/kit/ws-goals.sh list"
  old="\`${alias}:inline\`"
  new="\`${alias}:inline-done\`"
  found=$(goals_raw | awk -F '\t' -v i="$gid" -v o="$old" '$1 == i && index($4, o) > 0 { print 1 }')
  [ "$found" = 1 ] || stop "no open inline step for $alias on $gid"
  rewrite '/^## / { inside = (index($0, "## " id ":") == 1) }
    inside && /^Children:/ {
      pos = index($0, old)
      if (pos > 0) $0 = substr($0, 1, pos - 1) new substr($0, pos + length(old))
    }
    { print }' -v id="$gid" -v old="$old" -v new="$new"
  echo "ws-goals: marked $alias inline step done on $gid"
}

set_status() {  # set_status <G-NNN> <open|doing>
  gid=$1; st=${2:-}
  case "$st" in open|doing) ;; *) stop "status is open or doing (done: sh .agent-workspace/kit/ws-goals.sh done $gid)" 2 ;; esac
  has_goal "$gid" || stop "no goal $gid in $GOALS_FILE; see them with: sh .agent-workspace/kit/ws-goals.sh list"
  rewrite '/^## / { inside = (index($0, "## " id ":") == 1) }
    inside && !done && /^Status:/ { print "Status: " status; done = 1; next }
    { print }' -v id="$gid" -v status="$st"
  echo "ws-goals: $gid is $st"
}

start_goal() {  # start_goal <G-NNN>
  gid=$1
  has_goal "$gid" || stop "no goal $gid in $GOALS_FILE; see them with: sh .agent-workspace/kit/ws-goals.sh list"
  set_status "$gid" doing >/dev/null
  dir=$(ensure_goal_dir "$gid")
  echo "$dir/GOAL.agentk.md"
}

make_handoff() {  # make_handoff <G-NNN> <stage e.g. 01_api>
  gid=$1; stage=${2:-}
  [ -n "$stage" ] || stop "usage: ws-goals.sh handoff <id> <NN_alias> (example: 01_api)" 2
  has_goal "$gid" || stop "no goal $gid in $GOALS_FILE; see them with: sh .agent-workspace/kit/ws-goals.sh list"
  dir=$(ensure_goal_dir "$gid")
  safe=$(printf '%s' "$stage" | sed 's/[^A-Za-z0-9._-]/-/g')
  out="$dir/${safe}.handoff.md"
  if [ -f "$out" ]; then
    echo "$out"; return 0
  fi
  [ -f "$KIT_DIR/HANDOFF.md" ] || stop "$KIT_DIR/HANDOFF.md is missing; run: sh .agent-workspace/kit/workspace.sh upgrade"
  alias=$(printf '%s' "$stage" | sed 's/^[0-9][0-9]*[_-]//')
  children=$(goals_raw | awk -F '\t' -v i="$gid" '$1 == i { print $4; exit }')
  tref="-"
  for raw in $children; do
    tok=$(printf '%s' "$raw" | tr -d '`,')
    case "$tok" in "$alias#"*|"$alias:inline"*) tref=$tok; break ;; esac
  done
  esc_alias=$(printf '%s' "$alias" | sed 's/[&|\\]/\\&/g')
  esc_tref=$(printf '%s' "$tref" | sed 's/[&|\\]/\\&/g')
  sed -e "s|<STAGE>|$safe|g" -e "s|<GOAL_ID>|$gid|g" -e "s|<ALIAS>|$esc_alias|g" -e "s|<TODO_REF>|$esc_tref|g" \
    "$KIT_DIR/HANDOFF.md" > "$out"
  echo "$out"
}

list_goals() {  # list_goals [open|doing|ready]
  filter=${1:-}
  goals_raw | while IFS="$TAB" read -r id status order children title; do
    [ -n "$id" ] || continue
    stats=$(goal_stats "$children")
    prog=$(printf '%s' "$stats" | awk -F '\t' '{ print $1 }')
    nxt=$(printf '%s' "$stats" | awk -F '\t' '{ print $2 }')
    open_n=$(printf '%s' "$stats" | awk -F '\t' '{ print $3 }')
    unlinked_n=$(printf '%s' "$stats" | awk -F '\t' '{ print $4 }')
    eff=$status
    case "$prog" in
      0/0) ;;
      *) [ "$open_n" = 0 ] && [ "$unlinked_n" = 0 ] && eff=ready ;;
    esac
    if [ -n "$filter" ] && [ "$filter" != "$status" ] && [ "$filter" != "$eff" ]; then
      continue
    fi
    printf '%s\t%s\t%s\t%s\t%s\n' "$id" "$eff" "$prog" "$nxt" "$title"
  done
}

show_goal() {  # show_goal <G-NNN>
  gid=$1
  has_goal "$gid" || stop "no goal $gid in $GOALS_FILE; see them with: sh .agent-workspace/kit/ws-goals.sh list"
  awk -v id="$gid" '{ sub(/\r$/, "") } /^## / { inside = (index($0, "## " id ":") == 1) } inside { print }' "$GOALS_FILE"
  children=$(goals_raw | awk -F '\t' -v i="$gid" '$1 == i { print $4; exit }')
  if [ -n "$children" ]; then
    echo
    echo "Live children:"
    for raw in $children; do
      tok=$(printf '%s' "$raw" | tr -d '`,')
      [ -n "$tok" ] || continue
      printf '  %-24s %s\n' "$tok" "$(child_live_status "$tok")"
    done
  fi
  dir=$(goal_dir_for "$gid")
  if [ -n "$dir" ]; then
    echo
    echo "Working folder: $dir/"
    for f in "$dir"/*.md; do
      [ -f "$f" ] && echo "  $f"
    done
  fi
}

done_goal() {  # done_goal [--force] <G-NNN>
  force=0
  if [ "${1:-}" = "--force" ]; then force=1; shift; fi
  gid=$(goal_id "${1:-}") || { echo "$gid"; exit 2; }
  has_goal "$gid" || stop "no goal $gid in $GOALS_FILE; see them with: sh .agent-workspace/kit/ws-goals.sh list"
  children=$(goals_raw | awk -F '\t' -v i="$gid" '$1 == i { print $4; exit }')
  if [ "$force" = 0 ] && [ -n "$children" ]; then
    pending=""
    for raw in $children; do
      tok=$(printf '%s' "$raw" | tr -d '`,')
      [ -n "$tok" ] || continue
      st=$(child_live_status "$tok")
      [ "$st" = done ] || pending="${pending}${pending:+, }${tok} (${st})"
    done
    if [ -n "$pending" ]; then
      stop "$gid still has unfinished children: $pending; close them first or run: sh .agent-workspace/kit/ws-goals.sh done --force $gid"
    fi
  fi
  title=$(goals_raw | awk -F '\t' -v i="$gid" '$1 == i { print $5; exit }')
  rewrite '/^## / { inside = (index($0, "## " id ":") == 1) } !inside { print }' -v id="$gid"
  dir=$(goal_dir_for "$gid")
  [ -n "$dir" ] && rm -rf "$dir"
  echo "ws-goals: closed $gid: $title"
}

summary_count() {  # one compact line for ws-hook.sh; empty when none
  rows=$(list_goals)
  [ -n "$rows" ] || return 0
  printf '%s\n' "$rows" | awk -F '\t' -v file="$GOALS_FILE" '
    { total++
      if ($2 == "doing") active = active (active == "" ? "" : "; ") $1 " (" $3 " done, next: " $4 ")"
      else if ($2 == "ready") ready = ready (ready == "" ? "" : ", ") $1 }
    END {
      if (!total) exit
      printf "%d goal(s) in %s", total, file
      if (active != "") printf "; active: %s", active
      if (ready != "") printf "; ready to close: %s", ready
      print "" }'
}

case "${1:-}" in
  add) shift; [ $# -ge 1 ] || stop "usage: ws-goals.sh add \"<title>\"" 2; add_goal "$@" ;;
  link) shift; [ $# -ge 2 ] || stop "usage: ws-goals.sh link <id> <alias>#<T-NNN> | <alias> --inline <note>" 2
    gid=$(goal_id "$1") || { echo "$gid"; exit 2; }; shift; link_child "$gid" "$@" ;;
  check-inline) shift; gid=$(goal_id "${1:-}") || { echo "$gid"; exit 2; }; check_inline "$gid" "${2:-}" ;;
  list) list_goals "${2:-}" ;;
  show) gid=$(goal_id "${2:-}") || { echo "$gid"; exit 2; }; show_goal "$gid" ;;
  set) gid=$(goal_id "${2:-}") || { echo "$gid"; exit 2; }; set_status "$gid" "${3:-}" ;;
  start) gid=$(goal_id "${2:-}") || { echo "$gid"; exit 2; }; start_goal "$gid" ;;
  handoff) gid=$(goal_id "${2:-}") || { echo "$gid"; exit 2; }; make_handoff "$gid" "${3:-}" ;;
  done) shift; done_goal "$@" ;;
  count) summary_count ;;
  *) echo "usage: ws-goals.sh add|link|check-inline|list|show|set|start|handoff|done|count"; exit 2 ;;
esac
