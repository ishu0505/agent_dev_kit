# Save and resume agent work

**Author** Ishaan
**Date** 2026-12-17
**Status** Reviewed draft
**Work item** [T-020](TODO.agentk.md#t-020-save-task-handoffs-before-agent-quota-runs-out) · [Implementation plan](PLAN.agentk.md#t-020-save-task-handoffs-before-agent-quota-runs-out)

## Overview

A session can run out of five-hour or weekly quota before its next reply. A user can also want to stop work and return later. Save enough progress locally to resume in Claude Code, Codex, or Antigravity in either case.

## Analysis

- Keep the existing task progress notes current at meaningful work boundaries. A handoff references that record and the existing maps, plan, decisions, artifacts, checks and tickets. Add only a few lines of progress, blockers, last verified result and next step, plus the recorded scope and last save time. The last complete checkpoint is the recovery point after a hard cutoff. Use Git state on resume to reconcile changes made after that save.
- Resolve the short resume prompt to the saved handoff. Load its short context and pointers first, then open only the referenced files the next step needs. Reuse the existing task notes and artifacts; do not duplicate their contents or start a separate model request to summarize them.
- Use one save and resume flow for both triggers. The automatic trigger fires at 85% used or higher in either the five-hour or weekly allowance. Make the threshold configurable, use available quota readings, and avoid repeated handoffs for the same task and limit window. Local code makes the most recent complete checkpoint available for handoff. A manual pause saves newer progress and marks the task paused at any usage level, including when quota data is unavailable.
- Reuse the existing repo task file and keep it inside its worktree. Give each resumable task a stable ID. A reused task name, wrong folder, or moved worktree must not silently resolve to a different task.
- Use the exact worktree folder for a repo task, including one shown on a workspace page. Use the workspace root for a workspace task. Workspace goal stage handoffs keep their existing role. A workspace task can link to a goal when one exists.
- The dashboard is a view of saved records. Use the launch workspace to choose which page to refresh. Use the task owner to choose the resume scope. Record the last save and pause reason separately from agent activity. A missing or old quota reading means the limit is unknown.
- The terminal may never print a final reply after a cutoff. A local list must show the saved handoff, exact folder, prompt, and last save time. The list comes before the HTML view so recovery can work without it.

## Goals vs. Non-Goals

- In scope
  - Automatic handoff for low five-hour or weekly quota when the CLI exposes usable data.
  - Explicit pause for a user taking a break. Both paths share the same task ID and record.
  - A short prompt, `Resume repo handoff <id>` or `Resume workspace handoff <id>`, and the folder where to paste it.
  - Local recovery across CLIs. The T-014 dashboard can show repo tasks in their launch workspace, with worktree, branch, and supplied links to plans, artifacts, todos, goals, and Jira.
- Outside this change
  - Automatic switching to another CLI, model, or account.
  - Live session monitoring, remote publishing of task records, and changing the format of existing goal stage handoffs.

## Alternatives Weighed

- A model-written summary only when quota is low can miss the cutoff. Keep a checkpoint during normal work and make the last save visible through local code.
- Reusing workspace goal stage handoffs for every pause would require a goal and stage for unrelated work. Keep workspace task recovery independent of the goal structure.
- Letting agents edit the dashboard duplicates state and can lose rows. Generate the page from saved records. If generation occurs on each update, serialize the read through publication so an older snapshot cannot overwrite a newer one.

## Key Decisions & Staging for Next Steps

1. Build and test manual pause, stable IDs, and exact resume lookup first. Keep older task files and existing task listings usable.
2. Probe each CLI for supported quota signals. Add automatic handoff only where the signal is available. Test the 85% boundary and resets of each quota window. A saved handoff does not need another model response. Repeated low-quota events and an overlapping manual pause should preserve one complete record.
3. Test that a different CLI can resume after a hard cutoff, after a manual pause with unknown quota, and from two worktrees of the same repo. Verify a missing ID or wrong scope points the user to the local list. Check that a fresh agent can resume using the short context and relevant pointers without loading the entire plan, every artifact, or the prior transcript.
4. Deliver the HTML view under T-014. Display last update and recorded state before making any claim that an agent is still running.

Proposed behavior for review: an automatic handoff saves progress and reports the resume prompt when possible. An explicit pause also marks the task paused.

Three independent reviewers covered the EGM design, codebase, scope, comprehension, readiness, structure, and alternatives lenses.
