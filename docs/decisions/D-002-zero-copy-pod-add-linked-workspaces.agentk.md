---
id: D-002
status: accepted
date: 2026-11-30
supersedes: none
source_paths: [templates/workspace/workspace.sh, templates/workspace/ws-hook.sh, templates/kit/docs_reminder.py, templates/skills/pod-add/]
---

# D-002: Default local workspace repo mounting (`pod-add` / `workspace.sh add`) to zero-copy `REPOS` path links

- **Decision:** Change `workspace.sh add <local-path>...` to default to `--link` (`REPOS="<alias>=<path>..."` in `.agent-workspace/workspace.conf`) and add the `pod-add` (`pod-drop`, `pod-open`) skill, keeping repositories once in their canonical folders while syncing `.claude/settings.local.json` (`permissions.additionalDirectories`), `<workspace>.code-workspace`, and `--add-dir` CLI launches (plus `.git/agent-kit/pod-repos` for standalone in-repo mounts). `--worktree`, `--clone`, and `--move` remain explicit opt-in flags.
- **Why:** When 10+ repos sit in one root folder and a developer works across overlapping 3–4 repo subsets (`frontend`, `backend`, `ai-backend`, `infra`), copying repos causes immediate branch/uncommitted/env drift across workspaces, `git worktree` locks branches to one worktree and starts detached, and initializing one workspace over all 10 repos pollutes agent context and hooks.
- **Rejected:**
  1. Copying or cloning repos into each workspace folder (overlapping repos drift on uncommitted changes, branches, `.env`, and local `.agents/` state).
  2. Keeping `git worktree` as the default for `workspace.sh add` (prevents checking out the same branch in two workspaces and requires duplicating untracked env/dependency setup).
  3. OS symlinks inside workspace folders (`pwd -P` escapes to the parent folder's maps and CLI sandboxes block symlink traversal without `--add-dir` anyway).
  4. Initializing a single workspace in the 10-repo parent folder (exposes 6+ unrelated repos to search/hooks and prevents overlapping workspace profiles).
- **Evidence:** `docs/plans/orca-pod-and-simulators.agentk.md`; `tests/run.sh` (`354 passed, 0 failed`) and a 6-repo overlapping workspace smoke test verifying zero worktrees, clean `beside` team-repo `git status`, `LINKS` contract stop-hook reminders, and valid Antigravity/Claude/Cursor/Codex mount configs.
- **Reverse if:** Major coding CLIs drop `--add-dir` / `additionalDirectories` external folder mounting, or simultaneous multi-branch editing of the same repo across workspaces becomes the primary case (covered by opt-in `--worktree`).
- **Open:** None.
