---
name: handoff
description: Pause active work, save a short local handoff for later, or resume an exact handoff ID. Use when the user asks to pause, take a break, or says Resume repo handoff or Resume workspace handoff followed by an ID.
---

# Handoff

Use the task's own scope. A task in a repo or worktree uses
`sh .agents/kit/handoff.sh` in that folder. A task spanning repos uses
`sh .agent-workspace/kit/handoff.sh` at the workspace root.

## Pause

1. Find the task with `sh .agents/kit/task.sh list` (repo) or
   `sh .agent-workspace/kit/task.sh --workspace list` (workspace).
   If no task exists, create one with the corresponding `new <name>` command.
   If several tasks could match, ask which one.
2. Update the task file with a few lines on Done, the last verified check,
   blockers and Next. Link existing maps, plans, decisions, artifacts, todos,
   goals and tickets where relevant. Avoid copying their contents or secrets.
3. Run the scope's handoff command with `pause <task-name>`. Print the exact
   folder and resume prompt returned by the command.

## Resume

Check the session banner and run `pwd -P` and (for a repo) `git rev-parse --show-toplevel` and `git branch --show-current`. Match the exact `Open:` folder and branch from the handoff. If the session was launched in another workspace or worktree, warn the user about the exact folder and continue only with the intended task scope. A linked repo can belong to multiple workspaces.
Run the scope's handoff command with `resume <id>` in the requested folder.
Read the returned task file and check its branch, current Git state and Next.
Open only the linked files needed for Next. Set the task file's Status active
if it is paused, then run the same handoff command with `activate <id>` to
clear its pause marker. Continue the task.
When continuing a paused task from a session-start notice, run `list` and use
its ID in the same resume and activate steps. For a checkpoint without an ID,
run `pause <task-name>` first. If `list` reports an invalid record, inspect the
task notes and run `recover <task-name>` to repair it and get a resume ID.
If the ID cannot be resolved, list the available records. Do not guess a
different task.
