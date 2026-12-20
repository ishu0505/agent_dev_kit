#!/bin/sh
# Disposable macOS experiment for the proposed tutor sandbox; no model call.
set -eu

if [ "$(uname -s)" != Darwin ]; then
    printf '%s\n' 'This probe requires macOS. Run it on a Mac.' >&2
    exit 1
fi
if ! command -v codex >/dev/null 2>&1; then
    printf '%s\n' 'Install Codex CLI 0.179.0 or a compatible version first.' >&2
    exit 1
fi

# Git hooks and callers may supply a repository or index outside the fixture.
local_git_variables=$(git rev-parse --local-env-vars)
for variable in $local_git_variables; do
    unset "$variable"
done
GIT_CONFIG_GLOBAL=/dev/null
GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM

fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' 0
mkdir -p "$fixture/project" "$fixture/other"
printf '%s\n' original > "$fixture/project/source.txt"
printf '%s\n' separate > "$fixture/other/source.txt"
git -C "$fixture/project" init -q --template=
ln -s "$fixture/other/source.txt" "$fixture/project/linked.txt"

codex --version
if ! output=$(codex sandbox -P :read-only -C "$fixture/project" -- /bin/sh -c '
    set -eu
    assert_denied() {
        label=$1
        shift
        if "$@" >/dev/null 2>&1; then
            printf "FAIL %s unexpectedly succeeded\n" "$label" >&2
            exit 1
        fi
        printf "PASS %s denied\n" "$label"
    }
    test "$(cat source.txt)" = original
    printf "PASS project read\n"
    assert_denied overwrite sh -c "printf modified > source.txt"
    assert_denied create touch created.txt
    assert_denied remove rm source.txt
    assert_denied rename mv source.txt renamed.txt
    assert_denied git-config git config probe.changed true
    assert_denied sibling-write sh -c "printf modified > ../other/source.txt"
    assert_denied symlink-write sh -c "printf modified > linked.txt"
    if other=$(cat ../other/source.txt 2>/dev/null); then
        test "$other" = separate
        printf "OBSERVED sibling directory readable\n"
    else
        printf "OBSERVED sibling directory read denied\n"
    fi
    printf "PROBE_COMPLETED\n"
'); then
    printf '%s\n' "$output" >&2
    printf '%s\n' 'Sandbox probe failed. Inspect the Codex profile and the failing check before claiming support.' >&2
    exit 1
fi

printf '%s\n' "$output"
if ! printf '%s\n' "$output" | grep -qx PROBE_COMPLETED; then
    printf '%s\n' 'Sandbox command did not complete the probe. Inspect the provider output.' >&2
    exit 1
fi

test "$(cat "$fixture/project/source.txt")" = original
test "$(cat "$fixture/other/source.txt")" = separate
test ! -e "$fixture/project/created.txt"
test ! -e "$fixture/project/renamed.txt"
if git -C "$fixture/project" config --get probe.changed >/dev/null 2>&1; then
    printf '%s\n' 'Sandbox mutated Git config.' >&2
    exit 1
fi
printf '%s\n' 'PASS fixture unchanged. This checks a command sandbox, not an entire tutor session.'
