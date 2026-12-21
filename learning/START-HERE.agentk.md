# Start here — T-025 learning module

## Main goal

Build an optional agent-dev-kit module that helps a human master software engineering through their own work and verified understanding. Support `learn` for building a new project and `learn-repo` for mastering an existing codebase. The tutor observes, teaches, assesses and provides progressive hints. The human implements and runs code. Learning mode must be explicitly enrolled and activated by the human, with enforced read-only access and no autonomous mode switching. Ordinary installs and sessions must receive zero learning-module-specific context, skills, services, data or tracking.

## Handoff prompt

Paste this into an agent working in the agent-dev-kit repo (a normal development session, since this is implementation of the tutor module itself):

> Resume T-025 in agent-dev-kit. Read `AGENTS.md`, `learning/START-HERE.agentk.md`, `learning/DESIGN.agentk.md`, `learning/PLAN.agentk.md`, `learning/PROGRESS.agentk.md`, `learning/REFERENCE.agentk.md`, and ADR `docs/decisions/D-003-opt-in-learning-module.agentk.md`. The goal is an isolated, opt-in, read-only tutor with `learn` and `learn-repo`. Preserve all existing normal installation and workspace behavior, with zero module-specific skills, context, tracking or state in normal sessions. Only the human can enroll, launch or change modes. Study the pinned LearnHarness clone at `~/Projects/pers_random/learnharness/` and relevant existing agent-kit components. Follow the next unfinished phase and its acceptance checks. PRs 1-4 (#37, #38, #39, #40) are done; confirm PR 4 is merged before starting. Next is PR 5, event-driven feedback adapters, revision exercises and optional visualizations: read `learning/ISOLATION.agentk.md`, `learning/RUNTIME.agentk.md`, `learning/WORKFLOWS.agentk.md`, `learning/EVIDENCE.agentk.md` and `learning/VERIFY.agentk.md`, then draft a bounded PR 5 plan from merged main in a new worktree and present it to the human before writing code. Run interrogate and formal-verify on each of the five PRs; the human merges them. Keep the progress tracker current with evidence and exact next steps. Do not implement until the human has reviewed the specific plan; clarify any unresolved design choices before proceeding. Avoid unrelated changes.

## Context and reading order

| File | Purpose |
|---|---|
| [How to use](HOW-TO-USE.agentk.md) | Step-by-step user guide for `learn`, `learn-repo`, switching models/modes and commands |
| [Design](DESIGN.agentk.md) | User-approved direction, mode contracts, security boundary, teaching behavior and open questions |
| [ADR D-003](../docs/decisions/D-003-opt-in-learning-module.agentk.md) | Durable record of the accepted decision and rationale |
| [Plan](PLAN.agentk.md) | Reviewable PR sequence, dependencies and acceptance criteria |
| [Isolation feasibility](ISOLATION.agentk.md) | Provider probe results and proposed trusted-launch contract |
| [Workflows](WORKFLOWS.agentk.md) | Source grounding, project/repomastery flow and checkpoints |
| [Evidence & graph](EVIDENCE.agentk.md) | Traceable evidence ledger, personal concept graph, freshness, export and deletion |
| [Feedback & revisions](FEEDBACK.agentk.md) | Human-triggered observations, snapshot diffs, revision practice, safe visuals and usage |
| [Runtime](RUNTIME.agentk.md) | Optional host usage and verified boundary |
| [Verification](VERIFY.agentk.md) | Bounded admission checks and scope |
| [Progress](PROGRESS.agentk.md) | Current status, verified evidence, blockers and exact next task |
| [Reference](REFERENCE.agentk.md) | LearnHarness checkout, pinned commit and upstream source paths |
| [Root todo](../TODO.agentk.md#t-025-build-opt-in-learning-mode-and-repository-mastery-tutor) | T-025 task status |

The upstream checkout is separate from agent-dev-kit and is for research only. Its path and revision are in the reference document. PRs 1–4 were merged; PR 5 completes the five-PR implementation plan and awaits human review.
