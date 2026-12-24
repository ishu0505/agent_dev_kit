#!/bin/sh
# Advisory tool hook; never prevents work outside the launch scope.
# Also records programmatic per-turn tool telemetry in turn-state.sh.
KIT_DIR=$(cd "$(dirname "$0")" && pwd) || exit 0
run_py() {
  for python in python3 python py; do
    if command -v "$python" >/dev/null 2>&1 &&
       "$python" -c 'import sys; sys.exit(sys.version_info < (3, 9))' 2>/dev/null; then
      "$python" "$KIT_DIR/docs_reminder.py" "$@"
      return $?
    fi
  done
  return 0
}
case " $* " in
  *" --scope-warning "*)
    input=$(cat)
    if [ -f "$KIT_DIR/turn-state.sh" ] && [ -n "$input" ]; then
      case "$KIT_DIR" in
        */.agent-workspace/kit)
          ws_root=$(cd "$KIT_DIR/../.." && pwd)
          printf '%s' "$input" | sh "$KIT_DIR/turn-state.sh" --workspace "$ws_root" tool 2>/dev/null
          ;;
        *)
          printf '%s' "$input" | sh "$KIT_DIR/turn-state.sh" tool 2>/dev/null
          ;;
      esac
    fi
    printf '%s' "$input" | run_py "$@"
    exit $?
    ;;
  *)
    run_py "$@"
    exit $?
    ;;
esac
