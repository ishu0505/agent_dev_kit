#!/bin/sh
# Stop hook entry point for every agent. Finds the repo from wherever the
# agent runs, finds Python 3 under any of its usual names, and lets the stop
# through when there is none. Arguments go to docs_reminder.py.
ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || exit 0
for python in python3 python py; do
  if command -v "$python" >/dev/null 2>&1 &&
     "$python" -c 'import sys; sys.exit(sys.version_info < (3, 9))' 2>/dev/null; then
    "$python" "$ROOT/.agents/kit/docs_reminder.py" "$@"
    rc=$?
    case " $* " in *" --baseline "*) ;; *) [ -f "$ROOT/.agents/kit/turn-state.sh" ] && sh "$ROOT/.agents/kit/turn-state.sh" reset 2>/dev/null ;; esac
    exit $rc
  fi
done
exit 0
