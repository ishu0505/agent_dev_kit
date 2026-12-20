#!/bin/sh
# Advisory tool hook; never prevents work outside the launch scope.
KIT_DIR=$(cd "$(dirname "$0")" && pwd) || exit 0
for python in python3 python py; do
  if command -v "$python" >/dev/null 2>&1 &&
     "$python" -c 'import sys; sys.exit(sys.version_info < (3, 9))' 2>/dev/null; then
    exec "$python" "$KIT_DIR/docs_reminder.py" "$@"
  fi
done
exit 0
