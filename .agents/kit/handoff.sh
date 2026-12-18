#!/bin/sh
# Local handoff commands and status-line adapter.
KIT_DIR=$(cd "$(dirname "$0")" && pwd) || exit 1
for python in python3 python py; do
  if command -v "$python" >/dev/null 2>&1 &&
     "$python" -c 'import sys; sys.exit(sys.version_info < (3, 9))' 2>/dev/null; then
    exec "$python" "$KIT_DIR/docs_reminder.py" --handoff "$@"
  fi
done
echo "handoff: Python 3.9 or newer is required" >&2
exit 1
