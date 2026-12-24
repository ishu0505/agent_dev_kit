#!/bin/sh
# End-to-end tests in throwaway repos. Requires sh, git and Python 3.
# Usage: sh tests/run.sh [suite | --list]

set -u
KIT=$(cd "$(dirname "$0")/.." && pwd) || exit 1
SUITES="checks install sharing upgrades hooks team legacy workspace tasks skills telemetry kit"

case "$#:${1:-}" in
  0:) ;;
  1:--list) printf '%s\n' $SUITES; exit 0 ;;
  1:*)
    case " $SUITES " in
      *" $1 "*) SUITES=$1 ;;
      *) printf 'Unknown suite: %s. Run sh tests/run.sh --list.\n' "$1" >&2; exit 2 ;;
    esac
    case "$1" in
      *' '*) printf 'Select one suite. Run sh tests/run.sh --list.\n' >&2; exit 2 ;;
    esac ;;
  *) echo 'Usage: sh tests/run.sh [suite | --list]' >&2; exit 2 ;;
esac

RUN_DIR=$(mktemp -d) || exit 1
trap 'rm -rf "$RUN_DIR"' 0
FIXTURES="$RUN_DIR/fixtures"
. "$KIT/tests/helpers.sh"
if ! install_fixture; then
  echo 'FAIL could not install the shared test fixture' >&2
  [ ! -f "$FIXTURES/install.log" ] || cat "$FIXTURES/install.log" >&2
  exit 1
fi
if ! make_go_fixture; then
  echo 'FAIL could not create the Go test fixture' >&2
  exit 1
fi

run_suite() {
  WORK="$RUN_DIR/$1"
  mkdir "$WORK" && cp -R "$FIXTURES/go" "$WORK/go" || return 1
  FAILED=0
  . "$KIT/tests/suites/$1.sh"
  [ "$FAILED" -eq 0 ]
}

running=""
for suite in $SUITES; do
  run_suite "$suite" > "$RUN_DIR/$suite.log" 2>&1 &
  running="$running $suite:$!"
done

status=0
for started in $running; do
  suite=${started%:*}
  printf '\n%s\n' "--- $suite ---"
  if ! wait "${started#*:}"; then
    status=1
    if ! grep -q '^FAIL ' "$RUN_DIR/$suite.log"; then
      echo "FAIL $suite exited before completing" >> "$RUN_DIR/$suite.log"
    fi
  fi
  cat "$RUN_DIR/$suite.log"
done
awk '/^ok   / { passed++ } /^FAIL / { failed++ } END { printf "\n%d passed, %d failed\n", passed, failed }' "$RUN_DIR"/*.log
exit "$status"
