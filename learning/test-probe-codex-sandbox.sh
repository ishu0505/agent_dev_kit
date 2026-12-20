#!/bin/sh
# Regression for inherited Git context in the disposable sandbox experiment.
set -eu

probe_dir=$(cd "$(dirname "$0")" && pwd)
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' 0

GIT_DIR="$fixture/external.git" GIT_INDEX_FILE="$fixture/external-index" \
    sh "$probe_dir/probe-codex-sandbox.sh"

if [ -e "$fixture/external.git" ] || [ -e "$fixture/external-index" ]; then
    printf '%s\n' 'FAIL the probe wrote outside its fixture. Clear inherited Git context before running Git.' >&2
    exit 1
fi
printf '%s\n' 'PASS inherited Git context did not redirect fixture writes.'
