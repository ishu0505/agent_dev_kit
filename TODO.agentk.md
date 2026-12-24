# Todo

Next ID: 28

<!-- Ideas and follow-ups for a later session, one block per item. The todo
skill writes this file with sh .agents/kit/todo.sh (add, list, show, set,
done). Category is one of TODO_CATEGORIES in .agents/agent-kit.conf; Status
is open or doing. Refs are context for the work, not its limits. A done item
is deleted; git history keeps it. -->

## T-010: Add a headless overnight runner that fixes stale docs with claude, codex or agy

Category: task
Status: open
Added: 2026-11-15
From: T-009 (the runner half, put off when the scan shipped in 0.16.0)
Refs: `docs/plans/T-010-headless-docs-runner.agentk.md`, `doctor.sh`, `templates/kit/pre-edit.sh`, `templates/skills/docs-sync/SKILL.md`, `templates/skills/learning-docs/SKILL.md`, `templates/skills/orca/SKILL.md`, `templates/config/claude-settings.json`

One command (`sync-docs.sh --agent claude|codex|agy [folder]`) that skips repos `doctor.sh --stale` finds clean, then runs the agent headless in each stale repo with a `--force` mode of docs-sync, learning-docs and orca: read anywhere, write only docs, never code or commits, no permission prompts. Plan: `docs/plans/T-010-headless-docs-runner.agentk.md`.

## T-014: Add centralized web portal hub to browse all agentk.md docs, maps, learning docs and simulations

Category: task
Status: open
Added: 2026-11-30
From: user idea
Refs: `docs/plans/orca-pod-and-simulators.agentk.md`, `templates/docs/KIT.md`, `templates/skills/learning-docs/SKILL.md`, `templates/skills/arch-emulator/SKILL.md`, `WORKSPACE.md`, `doctor.sh`

Build a centralized web portal hub (across a repo or multi-repo workspace) to browse and search every `AGENTS.md` map, `*.agentk.md` doc (decisions, plans, todos, learning docs), `arch-emulator` page, and `orca` / `orca-pod` / `explain-d-in` simulation from one place. No plan file yet.

## T-019: Speed up tests/run.sh and install.sh checksums

Category: chore
Status: open
Added: 2026-12-09
From: user idea
Refs: `tests/run.sh`, `install.sh`

Cut end-to-end test time from ~6m to ~30-60s via three changes: (1) split `tests/run.sh` into independent case files run in parallel (with optional filter for single-suite runs), (2) cache one pre-installed template repo and `cp -R` it in `new_repo` instead of re-running `install.sh` ~25 times, and (3) batch `cksum` calls in `install.sh` instead of spawning one subprocess per file.

## T-020: Save task handoffs before agent quota runs out

Category: task
Status: doing
Added: 2026-12-17
From: user idea
Refs: `PLAN.agentk.md`, `templates/kit/task.agentk.md`, `templates/kit/task.sh`, `templates/workspace/ws-goals.sh`

Save a local handoff for active work when Claude Code, Codex, or Antigravity approaches a five-hour or weekly limit. Make the handoff usable in a later session or another CLI. See [the draft plan](PLAN.agentk.md#t-020-save-task-handoffs-before-agent-quota-runs-out).

## T-025: Build opt-in learning mode and repository mastery tutor

Category: task
Status: doing
Added: 2026-12-20
From: user idea; D-003
Refs: `learning/START-HERE.agentk.md`, `learning/PROGRESS.agentk.md`, `learning/ISOLATION.agentk.md`, `learning/DESIGN.agentk.md`, `learning/PLAN.agentk.md`, `learning/REFERENCE.agentk.md`, `docs/decisions/D-003-opt-in-learning-module.agentk.md`

Explicitly opt into `learn` for building projects or `learn-repo` for mastering existing code. Strict human-controlled modes, read-only tutor, adaptive teaching and evidence-based assessments, no learning-specific skills, context or tracking in normal installs or sessions. Start with existing coding agents and review sandbox feasibility before implementation.

## T-027: Add 10-minute 4-bullet progress notifier for long-running agent tasks

Category: task
Status: open
Added: 2026-12-24
From: user idea; review of [ayghri/i-have-adhd](https://github.com/ayghri/i-have-adhd)
Refs: `PLAN.agentk.md`, `templates/kit/turn-state.sh`, `templates/kit/task.sh`, `templates/kit/task.agentk.md`, `templates/kit/handoff.sh`, `templates/kit/stop-hook.sh`, `templates/workspace/workspace.conf`, `templates/config/agent-kit.conf`

State: still in discussion (`Status: open`). Broadcast a deterministic 4-bullet update (`Now`, `Done`, `Proof`, `Need you`) tagged with `[host · ws · repo (branch)]` every ~10 minutes during long-running tasks to one or multiple platforms at once (`NOTIFY_TARGETS` at workspace or repo level; secrets kept local out of git). Support built-in POSIX `curl` (Telegram, Slack, Discord, `ntfy`, `n8n` JSON webhook hub for WhatsApp/multi-server routing) plus optional `Apprise` CLI pass-through, while pairing with external open-source bridges (`OpenACP`, `Takopi`, `Happy`, or `T-021`) if 2-way remote control is wanted. See [the refined discussion notes in PLAN.agentk.md](PLAN.agentk.md#t-027-add-10-minute-4-bullet-progress-notifier-for-long-running-agent-tasks).
