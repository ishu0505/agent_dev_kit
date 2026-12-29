# Shared helpers for the kit's scripts. Source it from the repo root:
#   . ./.agents/kit/lib.sh && load_conf
# Installed by agent_dev_kit; do not edit here.

# Refuse downgrades and unknown version formats before replacing kit files.
check_upgrade_version() {
  [ -f "$1" ] || return 0
  awk -v old="$(tr -d '\r\n' < "$1")" -v new="$(tr -d '\r\n' < "$2")" 'BEGIN {
    if (old !~ /^[0-9]+\.[0-9]+\.[0-9]+$/ || new !~ /^[0-9]+\.[0-9]+\.[0-9]+$/) exit 1
    split(old, a, "."); split(new, b, ".")
    for (i = 1; i <= 3; i++) {
      if (a[i]+0 > b[i]+0) exit 1
      if (a[i]+0 < b[i]+0) exit 0
    }
  }' || {
    echo "agent-kit: cannot upgrade $1 from $(cat "$1") to $(cat "$2"); use a kit source at least as new" >&2
    return 1
  }
}

chat_style_doc() {  # chat_style_doc <mode>: the name of its rules file; nothing for native
  case "${1:-}" in
    direct) echo chat-style.agentk.md ;;
    flight) echo chat-style-flight.agentk.md ;;
  esac
}

skill_checksums() {  # skill_checksums: one cksum line per file below this folder, in byte order
  files=$(find . -type f ! -name .agent-kit) || return 1  # .agent-kit: the kit's own marker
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

skill_sum() (  # skill_sum <skill folder>: one fingerprint of all its files
  cd "$1" || exit 1
  checksums=$(skill_checksums) || {
    printf 'agent-kit: cannot fingerprint %s. Check that its files are readable.\n' "$1" >&2
    exit 1
  }
  # Keep the old path/CRC/size stream byte for byte for existing skills.sum files.
  # Links add lines only when there are some: the kit ships none.
  {
    printf '%s\n' "$checksums" | LC_ALL=C awk '
      NF {
        checksum = $1 " " $2
        sub(/^[0-9]+ [0-9]+ /, "")
        print $0 " " checksum
      }
    '
    find . -type l | LC_ALL=C sort | while IFS= read -r link; do
      printf '%s -> %s\n' "$link" "$(ls -ld "$link" | sed 's/.* -> //')"
    done
  } | cksum | cut -d' ' -f1
)

# parse_conf_file <file>: emit KEY=value lines from a config file. Supports
# quoted values with optional trailing "# comment", unquoted values with
# trailing spaces/comments trimmed (a # inside a word is kept), one missing
# quote, and CRLF line endings. Any other line gives KEY=__MALFORMED__:<text>.
# Never executes shell.
parse_conf_file() {
  [ -f "${1:-}" ] || return 0
  awk '
    {
      sub(/\r$/, "")
      line = $0
      sub(/^[[:space:]]+/, "", line)
      if (line == "" || substr(line, 1, 1) == "#") next
      if (!match(line, /^[A-Z_][A-Z0-9_]*=/)) next
      key = substr(line, 1, RLENGTH - 1)
      rest = substr(line, RLENGTH + 1)
      if (substr(rest, 1, 1) == "\"") {
        q = index(substr(rest, 2), "\"")
        if (q == 0) {  # the closing quote is missing: the value is still clear
          val = substr(rest, 2)
          sub(/[[:space:]]+(#.*)?$/, "", val)
          print key "=" val
          next
        }
        val = substr(rest, 2, q - 1)
        tail = substr(rest, q + 2)
        sub(/^[[:space:]]+/, "", tail)
        if (tail != "" && substr(tail, 1, 1) != "#") { print key "=__MALFORMED__:" rest; next }
      } else {
        sub(/^[[:space:]]+/, "", rest)
        sub(/(^|[[:space:]]+)#.*$/, "", rest)
        sub(/[[:space:]]+$/, "", rest)
        sub(/"$/, "", rest)  # the opening quote is missing
        if (index(rest, "\"") > 0) { print key "=__MALFORMED__:" rest; next }
        val = rest
      }
      print key "=" val
    }
  ' "$1"
}

# conf_value <file> <KEY>: the last well-formed value of KEY in a config file
# (empty when unset or malformed). Same parser as load_conf, so every script
# reads "KEY=\"value\" # comment" the same way.
conf_value() {
  parse_conf_file "$1" | awk -v k="$2=" '
    index($0, k) == 1 { v = substr($0, length(k) + 1); if (v !~ /^__MALFORMED__:/) val = v }
    END { printf "%s", val }'
}

# load_conf [file]: read the KEY="value" lines of the config (default
# .agents/agent-kit.conf) into shell variables. The file is read as text,
# never run as shell code, so a value with $ or ` stays exactly as written.
# Tolerates CRLF line endings and trailing "# ..." comments. A missing file
# or a malformed line changes nothing.
load_conf() {
  _conf_file=${1:-.agents/agent-kit.conf}
  [ -f "$_conf_file" ] || return 0
  _conf_lines=$(parse_conf_file "$_conf_file")
  while IFS= read -r _conf_line; do
    [ -n "$_conf_line" ] || continue
    _conf_key=${_conf_line%%=*}
    _conf_value=${_conf_line#*=}
    case "$_conf_value" in __MALFORMED__:*) continue ;; esac  # keep the default; check.sh reports the line
    eval "$_conf_key=\$_conf_value"  # the key is [A-Z_0-9]; the value is assigned, not run
  done <<EOF
$_conf_lines
EOF
  if [ "${SKIP_DIRS:-}" = "node_modules .venv venv vendor target build dist out bin obj" ]; then
    SKIP_DIRS="$SKIP_DIRS study_docs"
  fi
}

# is_code <path>: a code file (CODE_EXTENSIONS) outside skipped folders.
# A folder is skipped when its name starts with . or _, is in SKIP_DIRS, or
# is LEARNING_DIR. Only folders are tested this way: __init__.py and
# _app.tsx are code. A file name that starts with a dot is not.
is_code() {
  case "$1" in */*) _code_rest=${1%/*} ;; *) _code_rest="" ;; esac
  while [ -n "$_code_rest" ]; do
    _code_part=${_code_rest%%/*}
    case "$_code_part" in .*|_*) return 1 ;; esac
    [ "$_code_part" = "${LEARNING_DIR:-}" ] && return 1
    for _code_skip in ${SKIP_DIRS:-}; do [ "$_code_part" = "$_code_skip" ] && return 1; done
    case "$_code_rest" in */*) _code_rest=${_code_rest#*/} ;; *) _code_rest="" ;; esac
  done
  _code_name=${1##*/}
  case "$_code_name" in .*) return 1 ;; esac
  _code_ext=${_code_name##*.}
  [ "$_code_ext" != "$_code_name" ] || return 1
  case " ${CODE_EXTENSIONS:-} " in *" $_code_ext "*) return 0 ;; esac
  return 1
}

# The team's own agent files: in a team repo (MAPS="beside") the kit never
# edits them. pre-edit.sh refuses agent edits to them; docs_reminder.py
# keeps the same list in TEAM_NAMES.
TEAM_FILES="AGENTS.md CLAUDE.md GEMINI.md"

# base_branch [repo_dir]: the repo's reference branch.
# Uses BASE_BRANCH from agent-kit.conf when set, else origin/HEAD, else
# main or master (whichever exists), else the current branch.
base_branch() {
  _bb_dir=${1:-.}
  _bb_val=""
  if [ "$_bb_dir" = "." ] && [ -n "${BASE_BRANCH:-}" ]; then
    _bb_val=$BASE_BRANCH
  elif [ -f "$_bb_dir/.agents/agent-kit.conf" ]; then
    _bb_val=$(conf_value "$_bb_dir/.agents/agent-kit.conf" BASE_BRANCH)
  fi
  if [ -n "$_bb_val" ]; then
    printf '%s\n' "$_bb_val"
    return 0
  fi
  _bb_ref=$(git -C "$_bb_dir" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || true)
  if [ -n "$_bb_ref" ]; then
    printf '%s\n' "${_bb_ref#origin/}"
    return 0
  fi
  for _bb_cand in main master; do
    if git -C "$_bb_dir" show-ref --verify --quiet "refs/heads/$_bb_cand" 2>/dev/null ||
       git -C "$_bb_dir" show-ref --verify --quiet "refs/remotes/origin/$_bb_cand" 2>/dev/null; then
      printf '%s\n' "$_bb_cand"
      return 0
    fi
  done
  git -C "$_bb_dir" symbolic-ref -q --short HEAD 2>/dev/null || true
}

# base_ref [repo_dir]: a git rev for base_branch (prefers local, else origin/<branch>).
base_ref() {
  _br_dir=${1:-.}
  _br_name=$(base_branch "$_br_dir")
  [ -n "$_br_name" ] || return 1
  if git -C "$_br_dir" rev-parse -q --verify "$_br_name^{commit}" >/dev/null 2>&1; then
    printf '%s\n' "$_br_name"
  elif git -C "$_br_dir" rev-parse -q --verify "origin/$_br_name^{commit}" >/dev/null 2>&1; then
    printf '%s\n' "origin/$_br_name"
  else
    printf '%s\n' "$_br_name"
  fi
}
