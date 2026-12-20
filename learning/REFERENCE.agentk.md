# LearnHarness reference

Inspected 2026-12-20. Upstream [amosblomqvist/learnharness](https://github.com/amosblomqvist/learnharness), branch `main`, checkout `36068401b2eea463b955e7783ef20a6bb19dea66` (version 0.9.2 when inspected).

Local reference checkout: `~/Projects/pers_random/learnharness/` (on this machine `/Users/ishu/Projects/pers_random/learnharness/`). This is a standalone shallow checkout outside agent-dev-kit, moved from the temporary research directory. The upstream code is licensed AGPL-3.0-only. Review license compatibility before any source/prompt reuse or distribution. No upstream code has been imported into agent-dev-kit. The source links below use the inspected commit for reproducibility.

| Upstream reference | What to study |
|---|---|
| [Architecture](https://github.com/amosblomqvist/learnharness/blob/36068401b2eea463b955e7783ef20a6bb19dea66/docs/architecture.md) | Next.js/Electron, server-owned turns, durable conversations, tools, worker dispatch, evidence and graph pipeline |
| [Teaching methodology](https://github.com/amosblomqvist/learnharness/blob/36068401b2eea463b955e7783ef20a6bb19dea66/docs/teaching-methodology.md) | Probe, plan, teach, practice; adapt to learner reasoning |
| [teacher-agent.ts](https://github.com/amosblomqvist/learnharness/blob/36068401b2eea463b955e7783ef20a6bb19dea66/src/agent/teacher-agent.ts) | Prober/teacher agents, role handoff and tool composition |
| [Prompt fragments](https://github.com/amosblomqvist/learnharness/tree/36068401b2eea463b955e7783ef20a6bb19dea66/src/agent/prompts) | Modular prober, teacher, practice, shared and side-question prompts |
| [Agent tools](https://github.com/amosblomqvist/learnharness/tree/36068401b2eea463b955e7783ef20a6bb19dea66/src/agent/tools) | Question, recall, quiz, explain, plan and practice contracts; validated question posing, handoff and outcome |
| [Core](https://github.com/amosblomqvist/learnharness/tree/36068401b2eea463b955e7783ef20a6bb19dea66/src/core) and [Store](https://github.com/amosblomqvist/learnharness/tree/36068401b2eea463b955e7783ef20a6bb19dea66/src/store) | Native records, projections, session evidence, graph/data storage |
| [Learning-data skill](https://github.com/amosblomqvist/learnharness/blob/36068401b2eea463b955e7783ef20a6bb19dea66/skills/learnharness/SKILL.md) | Read-only session and graph readers; graph propositions differ from learner mastery |
| [Plugins](https://github.com/amosblomqvist/learnharness/blob/36068401b2eea463b955e7783ef20a6bb19dea66/docs/plugin-authoring.md) | Extension points, question/problem types and managed agents; candidate for future interoperability |
| [Context and cost](https://github.com/amosblomqvist/learnharness/blob/36068401b2eea463b955e7783ef20a6bb19dea66/docs/compaction-accounting.md) | Budgeting, compacted history and cost accounting |

## Findings and application

LearnHarness has separate prober, teacher and practitioner roles, a planned concept dependency DAG, built-in structured questions, side questions, research/visual/demo workers, local records and a persistent knowledge graph. The graph records propositions and reasoning chains; learner answers, confidence and dated reasoning belong to separate evidence. Presence in the graph is not proof of mastery. Practice can commit a solution before a problem is posed and reveal it after completion; the programming tutor must adapt this behavior to keep active implementation answers out of learner-visible context. Upstream side-question handling excludes pending answer keys from its helper. Use that as a reference for leakage tests.

We want the pedagogical behavior and evidence model with a coding-agent runtime, rather than importing the Electron/Next.js UI and all provider orchestration. Consider a compatible plugin or interchange later if useful. No editor framework required for the first version. For later VS Code integration, see the [extension API](https://code.visualstudio.com/api/references/vscode-api) and [terminal shell integration](https://code.visualstudio.com/docs/terminal/shell-integration). Native support and sandbox behavior must be tested on each agent/version before claiming compatibility.
