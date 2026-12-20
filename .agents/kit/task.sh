#!/bin/sh
# Task files: notes for one piece of work in progress, kept on disk so a
# fresh session (or another agent) continues from the file, not from the
# chat. They live in .agents/work/<name><DOC_SUFFIX> and are never committed.
#
# Usage: sh .agents/kit/task.sh new <name>     create one from the template; prints its path
#        sh .agents/kit/task.sh list           open tasks: name, status, branch, next step (tab-separated)
#        sh .agents/kit/task.sh path <name>    print its path
#        sh .agents/kit/task.sh close <name>   delete it (wrap-up runs this after it moved the lasting facts)
#
# A name is lowercase letters, digits and dashes: fix-login-timeout.
# Installed by agent_dev_kit; do not edit here.

KIT_DIR=$(cd "$(dirname "$0")" && pwd)  # before cd: $0 may be relative
SCOPE=repo
if [ "${1:-}" = --workspace ]; then
  SCOPE=workspace; shift
  ROOT=$(cd "$KIT_DIR/../.." && pwd) || exit 1
  [ -f "$ROOT/.agent-workspace/workspace.conf" ] || { echo "task: use --workspace from an installed workspace"; exit 1; }
else
  ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || {
    echo "task: not inside a git repository"; exit 1; }
fi
cd "$ROOT" || exit 1
DOC_SUFFIX=".agentk.md"
. "$KIT_DIR/lib.sh"
WORK=.agents/work
if [ "$SCOPE" = workspace ]; then
  WORK=.agent-workspace/work
else
  load_conf
fi
SUFFIX=${DOC_SUFFIX:-.md}

slug() {  # slug <words>: a safe file name
  printf '%s' "$*" | tr 'A-Z_ ' 'a-z--' | sed 's/[^a-z0-9-]//g; s/--*/-/g; s/^-//; s/-$//'
}
task_path() {
  name=$(slug "$1")
  [ -n "$name" ] || { echo "task: give a name, such as: fix-login-timeout"; exit 2; }
  printf '%s/%s%s' "$WORK" "$name" "$SUFFIX"
}
field() {  # field <file> <name>: the value of a "Name: value" header line
  awk -v f="$2" '{ sub(/\r$/, "") } index($0, f ": ") == 1 { print substr($0, length(f) + 3); exit } /^## / { exit }' "$1"
}
handoff_key() {
  id=$(field "$1" Task-ID)
  case "$id" in
    *[!0-9a-f]*|'') ;;
    *) if [ "${#id}" = 40 ] || [ "${#id}" = 64 ]; then
      if [ -f "$WORK/.handoffs/$id.json" ]; then
        sh "$KIT_DIR/handoff.sh" metadata-key "$1"
        return
      fi
      printf 'task-'
      printf '%s\n%s' "$id" "${1##*/}" | git hash-object --stdin
      return
    fi ;;
  esac
  printf 'legacy-'
  printf '%s' "${1##*/}" | git hash-object --stdin
}
status_of() {
  key=$(handoff_key "$1")
  if [ -f "$WORK/.handoffs/$key.paused" ]; then
    echo paused
  else
    field "$1" Status
  fi
}
next_step() {  # next_step <file>: the first line of text under "## Next"
  awk '{ sub(/\r$/, "") }
       /^## / { inside = ($0 ~ /^## Next[ \t]*$/); next }
       inside && /^<!--/ { comment = 1 }
       inside && comment { if ($0 ~ /-->/) comment = 0; next }
       inside && NF { sub(/^[-*] /, ""); print; exit }' "$1"
}

case "${1:-}" in
  new)
    shift
    file=$(task_path "$*") || { echo "$file"; exit 2; }
    if [ -e "$file" ]; then echo "task: $file exists; continue it, or choose another name"; exit 1; fi
    template="$KIT_DIR/task.agentk.md"
    [ -f "$template" ] || { echo "task: $template is missing; run agent_dev_kit/install.sh"; exit 1; }
    mkdir -p "$WORK" || exit 1
    branch="(workspace)"
    [ "$SCOPE" = workspace ] || branch=$(git symbolic-ref --short -q HEAD || echo "(detached)")
    title=$(printf '%s' "$*" | sed 's/[&|\\]/\\&/g')
    branch_text=$(printf '%s' "$branch" | sed 's/[&|\\]/\\&/g')
    draft=$(mktemp "$WORK/.task.XXXXXX") || exit 1
    task_id=$(printf '%s' "$draft" | git hash-object --stdin) || { rm -f "$draft"; exit 1; }
    sed -e "s|<task-id>|$task_id|" -e "s|<title>|$title|" -e "s|<branch>|$branch_text|" -e "s|<date>|$(date +%Y-%m-%d)|" "$template" > "$draft" || { rm -f "$draft"; exit 1; }
    if ! ln "$draft" "$file"; then
      rm -f "$draft"
      echo "task: $file exists; continue it, or choose another name"
      exit 1
    fi
    rm -f "$draft"
    [ "$SCOPE" = workspace ] || git check-ignore -q "$file" ||
      echo "task: WARNING $WORK/ is not git-ignored here; run agent_dev_kit/install.sh so a task file is never committed"
    echo "$file"
    ;;
  list)
    for file in "$WORK"/*"$SUFFIX"; do
      [ -f "$file" ] || continue
      name=${file##*/}; name=${name%"$SUFFIX"}
      printf '%s\t%s\t%s\t%s\n' "$name" "$(status_of "$file")" "$(field "$file" Branch)" "$(next_step "$file")"
    done
    ;;
  path)
    shift
    task_path "$*" && echo
    ;;
  close)
    shift
    file=$(task_path "$*") || { echo "$file"; exit 2; }
    [ -f "$file" ] || { echo "task: no task file $file"; exit 1; }
    key=$(handoff_key "$file") || exit 1
    rm -f "$WORK/.handoffs/$key.json" "$WORK/.handoffs/$key.paused" "$WORK/.handoffs/$key."*.seen "$file" || exit 1
    echo "task: closed $file"
    rmdir "$WORK/.handoffs" 2>/dev/null || true
    rmdir "$WORK" 2>/dev/null
    exit 0
    ;;
  *)
    echo "usage: task.sh new <name> | list | path <name> | close <name>"; exit 2 ;;
esac
