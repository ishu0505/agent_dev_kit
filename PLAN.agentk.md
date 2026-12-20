# Plan

Kit `0.21.0` shipped `T-011`, `T-012`, `T-013` and `T-015`
(see `CHANGELOG.md` and `docs/plans/orca-pod-and-simulators.agentk.md`); kit
`0.22.3` shipped `T-016` (`docs/plans/T-016-workspace-batch-commands.agentk.md`);
kit `0.23.0` shipped `T-017` (`docs/plans/T-017-orca-simulation-world.agentk.md`);
kit `0.24.0` shipped `T-018` (`docs/plans/T-018-orca-visual-v2.agentk.md`).
Add the next todo's section here when work starts.

## T-020: Save task handoffs before agent quota runs out

Implementation in progress. See [T-020 in the todo list](TODO.agentk.md#t-020-save-task-handoffs-before-agent-quota-runs-out) and the [reviewed concept brief](concepts_brief.agentk.md).

A large turn can consume the last of the quota before the model writes a handoff.
The kit needs a local checkpoint that can survive that case.

1. Verify which quota updates each CLI exposes and when the kit can observe them. Cover five-hour and weekly windows, account differences, and missing or stale readings. Start with [Claude Code status-line fields](https://code.claude.com/docs/en/statusline), [Codex App Server rate limits](https://learn.chatgpt.com/docs/app-server), and [Antigravity quota output](https://antigravity.google/docs/cli/commands/usage/).
2. Reuse the existing task file. Keep the handoff short: record the task ID, repo or workspace, worktree, branch, pointers to existing maps, plans, decisions, artifacts, tests and tickets, and a few lines of progress, blockers and next step. Record the last verified result and the last save time. Resolve pointers and load only the relevant files on resume. Keep the checkpoint local and avoid including credentials or raw conversation logs. Copy no full file contents into the handoff or the resume prompt.
3. Keep the existing task progress notes current during work. Save a handoff automatically when the CLI first reports at least 85% of either the five-hour or weekly allowance used (15% or less remaining). Make the threshold configurable. Save on demand when the user asks to pause at any usage level. Both triggers use the same record and resume instructions. Test readings immediately below and at the threshold, repeated readings, window resets, and a cutoff before the provider returns another response. Use existing quota readings and task notes to avoid extra model calls.
4. After saving, show where to start the next session and give a two- to five-word prompt to paste into Claude Code, Codex, or Antigravity. For a repo task, show the exact worktree path and `Resume repo handoff <id>`. For a workspace task, show the workspace root path and `Resume workspace handoff <id>`. Resolve the ID to the saved handoff within that scope.
5. Verify that a fresh session in a different CLI can resume from the saved file. Test both quota windows, concurrent worktrees, and plans that expose no usable quota reading. Confirm the prompt resolves the right handoff when several tasks are paused.

The current session reports the saved handoff, its scope, and the short resume prompt.

The first implementation adds local pause, resume and listing, provider quota
adapters and worktree discovery. Claude Code and Antigravity require a
status-line adapter to be enabled; supported Enterprise quota fields and live
cross-CLI behavior still need verification. The HTML view remains T-014.

### Local task views

Keep task and handoff records in their existing repo, worktree, or workspace scope. Generate the HTML from those records after a task or handoff changes. Use the workspace page when the session was launched in a workspace context, including a repo task opened through that workspace. Use the repo page for a standalone repo session. Resolve the workspace from the launch context so a repo linked to several workspaces updates only the one used for that session.

Give each task one row with its agent, last update, recorded state, repo or worktree, and branch. Show the exact folder and short resume prompt from the saved handoff. The task scope determines that prompt. A repo task listed on a workspace page still resumes with the repo prompt in its worktree.

Link to the task's plan, artifacts, todo, workspace goal, and Jira issue when the record supplies those references. Show the links that exist. Keep the HTML local and out of Git. Replace each page atomically and make concurrent refreshes read the latest saved records, so one agent's update cannot drop another task's row. A session start alone cannot tell us that an agent is still running.

Track the HTML view under [T-014](TODO.agentk.md#t-014-add-centralized-web-portal-hub-to-browse-all-agentkmd-docs-maps-learning-docs-and-simulations). T-020 should make the handoff discoverable from the repo and workspace even before the HTML view exists.

## T-025: Build opt-in learning mode and repository mastery tutor

Direction approved on 2026-12-20. Start with the [handoff](learning/START-HERE.agentk.md) and [progress tracker](learning/PROGRESS.agentk.md). See [module design](learning/DESIGN.agentk.md), [phased PR plan](learning/PLAN.agentk.md), [LearnHarness reference checkout](learning/REFERENCE.agentk.md), and [D-003](docs/decisions/D-003-opt-in-learning-module.agentk.md). The first work is to verify strict isolation and explicit human activation across agents and workspaces before implementation. Ordinary installs and sessions receive no module-specific context, skills or state.

## Later

- `T-014` — Centralized web portal hub for all `*.agentk.md` docs, maps,
  learning docs, and simulations (idea in `TODO.agentk.md`; no plan file yet).
- `T-010` — Headless overnight docs runner (`sync-docs.sh --agent claude|codex|agy`):
  `docs/plans/T-010-headless-docs-runner.agentk.md`.
