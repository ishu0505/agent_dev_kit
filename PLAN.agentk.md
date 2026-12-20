# Plan

No open plan. Kit `0.21.0` shipped `T-011`, `T-012`, `T-013` and `T-015`
(see `CHANGELOG.md` and `docs/plans/orca-pod-and-simulators.agentk.md`); kit
`0.22.3` shipped `T-016` (`docs/plans/T-016-workspace-batch-commands.agentk.md`);
kit `0.23.0` shipped `T-017` (`docs/plans/T-017-orca-simulation-world.agentk.md`);
kit `0.24.0` shipped `T-018` (`docs/plans/T-018-orca-visual-v2.agentk.md`).
Add the next todo's section here when work starts.

## T-025: Build opt-in learning mode and repository mastery tutor

Direction approved on 2026-12-20. Start with the [handoff](learning/START-HERE.agentk.md) and [progress tracker](learning/PROGRESS.agentk.md). See [module design](learning/DESIGN.agentk.md), [phased PR plan](learning/PLAN.agentk.md), [LearnHarness reference checkout](learning/REFERENCE.agentk.md), and [D-003](docs/decisions/D-003-opt-in-learning-module.agentk.md). The first work is to verify strict isolation and explicit human activation across agents and workspaces before implementation. Ordinary installs and sessions receive no module-specific context, skills or state.

## Later

- `T-014` — Centralized web portal hub for all `*.agentk.md` docs, maps,
  learning docs, and simulations (idea in `TODO.agentk.md`; no plan file yet).
- `T-010` — Headless overnight docs runner (`sync-docs.sh --agent claude|codex|agy`):
  `docs/plans/T-010-headless-docs-runner.agentk.md`.
