# Implementation plan — T-025

Status: PRs 1–3 merged; PR 4 awaiting human review. See [design](DESIGN.agentk.md), [reference checkout](REFERENCE.agentk.md), and [D-003](../docs/decisions/D-003-opt-in-learning-module.agentk.md).

Each proposed PR has an independent review and acceptance check. Confirm the specific design and scope with the human before implementation. Keep all runtime changes behind opt-in installation and trusted session mode. No default dependency, tracking, prompt, hook or skill change for ordinary installations.

| PR | Work | Acceptance |
|---|---|---|
| 1 | Define installation and mode isolation contracts and run reproducible provider feasibility probes | Record observed denial/read behavior, provider limitations and recommended trusted launch contract; normal runtime unaffected; human review before shipping an adapter |
| 2 | Implement isolated opt-in installation, tutor session runtime and teaching/assessment engine | Ordinary repos/workspaces and normal sessions have no module payload or new discovery; explicit human activation; supported runtime cannot write, execute arbitrary commands or escalate; unsupported paths fail closed; probe, adaptive curriculum, MCQ/free recall and conceptual hints |
| 3 | Project-learning and repo-mastery workflows | DNS exercise with external sources and a complex existing repo with stale learning docs; source-verified explanations; tutor read-only; human compiles/tests; both modes resume |
| 4 | Evidence storage and personal concept graph | Bounded writer, traceable assessment evidence, misconceptions and confidence, freshness, retrieval, opt-in export/deletion, normal sessions never access data |
| 5 | Event-driven feedback adapters, revision exercises and optional visualizations | Human-triggered file/diff/diagnostic/terminal context, bounded token use, no per-keystroke inference, retrieval practice, selective simulations and answer-leakage checks |

## Tests and validation

- Baseline existing installer, upgrade, session hooks, workspace flows and skill inventories. Compare before/after ordinary installs for learning-specific payloads, data stores, prompt context, commands, dependencies and tracking. A normal session in a dual-mode opted-in repo must also load zero tutor-specific context. Test existing repos and fresh clones, workspace-level commands, linked and nested repos, multiple concurrent sessions and worktrees, uninstall and reinstallation.
- Verify explicit, human-owned activation and switching. Test agent attempts to activate tutor mode in normal mode, disable learning mode, change policy, invoke a normal agent, spawn subprocesses, delegate, write through tools or external integrations, and traverse writable alternate paths or symlinks. Test a running tutor after the human changes policy for later launches. Assert target code, tests, docs, configs and Git state remain untouched; confirm human edits still work outside the sandbox. Agent support is conditional on provider and OS enforcement.
- Validate pedagogy with actual learning tasks and scripted adversarial conversations. Test escalating requests for direct answers, hidden answer keys, indirect requests via external sources, progressive hints, conceptual answers, free recall and MCQs, revision and misconceptions. Evaluate conceptual understanding with human review, not solely LLM judgments.
- Pilot one building project (DNS server, text editor or equivalent) and one existing complex repo mastery session. Measure calls, token usage, progress evidence, response latency and amount of manual copying. Record observed results and adjust before editor investment.
- Follow the root kit tests and guide build for implementation changes. Add tests for opt-in isolation and bypass attempts that current tests cannot catch. Bump kit version and changelog when template changes ship.

## Next session

PRs 1–3 merged; PR 4 awaiting human review. Review [evidence and concept graph](EVIDENCE.agentk.md) and [verification](VERIFY.agentk.md) before starting PR 5 (event-driven feedback adapters, revision exercises and optional visualizations). Run `interrogate` and `formal-verify` on each PR, reporting any verification gate that determines formal proof is unwarranted. The human reviews and merges each PR; do not merge autonomously.
