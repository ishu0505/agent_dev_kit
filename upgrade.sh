#!/bin/sh
# Upgrade an explicitly named installed repo or workspace using this kit source.
set -eu
KIT=$(cd "$(dirname "$0")" && pwd -P)
usage() {
  echo "Usage: sh $KIT/upgrade.sh repo <repo-root> | workspace <workspace-root> [repo-alias ... | --all]" >&2
  exit 1
}
[ "$#" -ge 2 ] || usage
scope=$1
root=$(cd "$2" && pwd -P) || usage
shift 2
printf 'Upgrade source: %s (%s)\nTarget: %s (%s)\n' "$KIT" "$(cat "$KIT/VERSION")" "$root" "$scope"
cd "$root"
case "$scope" in
  repo)
    [ "$#" -eq 0 ] || usage
    [ -f .agents/kit/VERSION ] || usage
    git_root=$(git rev-parse --show-toplevel 2>/dev/null) || usage
    [ "$(cd "$git_root" && pwd -P)" = "$root" ] || usage
    if [ -f .agent-workspace/kit/VERSION ]; then
      # A --meta workspace: its scripts share the repo's state, so keep one version.
      . "$KIT/templates/kit/lib.sh"
      check_upgrade_version .agents/kit/VERSION "$KIT/VERSION" || exit 1
      AGENT_KIT_HOME="$KIT" sh "$KIT/templates/workspace/workspace.sh" init --meta
    fi
    exec sh "$KIT/install.sh" "$root"
    ;;
  workspace)
    [ -f .agent-workspace/workspace.conf ] && [ -f .agent-workspace/kit/VERSION ] || usage
    AGENT_KIT_HOME="$KIT"; export AGENT_KIT_HOME
    exec sh "$KIT/templates/workspace/workspace.sh" upgrade "$@"
    ;;
  *) usage ;;
esac
