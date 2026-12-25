# Decisions

The index of project decisions, with the reason and evidence for each.
Each decision is one file in `docs/decisions/`, named
`D-NNN-<short-name>.agentk.md` (`DECISIONS_DIR` in
`.agents/agent-kit.conf`), written with the `lineage` skill. A file is never
rewritten; a changed mind is a new decision, and the old one's status
becomes `superseded by D-NNN`. `check.sh` keeps this table and the files in
step.

| ID | Decision | Status | Date |
|---|---|---|---|
| [D-001](docs/decisions/D-001-compressed-sim-data-simulators.agentk.md) | Replace 1-to-1 interactive-docs with `#sim-data`-driven compressed flow and diff simulators (`orca`, `orca-pod`, `explain-d-in`) and built-in Honey Badger chaos switches | accepted | 2026-11-30 |
| [D-002](docs/decisions/D-002-zero-copy-pod-add-linked-workspaces.agentk.md) | Default local workspace repo mounting (`pod-add` / `workspace.sh add`) to zero-copy `REPOS` path links instead of git worktrees or copies | accepted | 2026-11-30 |
| [D-003](docs/decisions/D-003-opt-in-learning-module.agentk.md) | Add an isolated opt-in learning module with locked tutor sessions | superseded by D-006 | 2026-12-20 |
| [D-004](docs/decisions/D-004-pair-build-study-docs-and-local-web-ui.agentk.md) | Rename `learn` to `pair-build` (keeping `learn` alias), add beside-mode `study_docs/` notes, opt-in `/tutor-prep` and `/tutor-sift` skills, and a local Web UI | superseded by D-006 | 2026-12-21 |
| [D-005](docs/decisions/D-005-pedagogical-phases-and-ux-overhaul.agentk.md) | Add host-owned 7-phase pedagogical state machine (`Workflow.phase_status()`) with 3-rung hint ladder and terminal/local Web UX overhaul | superseded by D-006 | 2026-12-21 |
| [D-006](docs/decisions/D-006-move-tutor-to-pair-tutor.agentk.md) | Move the learning tutor (`pair-build`, `learn-repo`) to the separate pair-tutor repo | accepted | 2026-12-25 |
