# Learning module design

Status: direction approved by user, detailed implementation pending human review (2026-12-20).

## Goal

Build an optional software engineering tutor inside agent-dev-kit. The learner writes code, runs commands and makes design decisions. The tutor teaches fundamentals, observes attempts, validates understanding, and helps the learner improve. Support learning by building projects and mastering existing codebases. Keep existing developer workflows independent.

## User decisions

- Maintain the module in this repository, in a separate `learning/` folder. Start with chat in existing agents (Codex, Claude Code, Antigravity); consider editor adapters later.
- Normal installation and upgrades never install learning-specific prompts, skills, hooks, tools, dependencies, state, databases, tracking or context. Existing general-purpose kit skills retain their current behavior. Workspaces must preserve the opt-in status of each repo or folder, including linked and nested repos.
- Learning features require explicit human opt-in and a strict mode trigger. A normal session cannot discover or invoke the module's new skills, services or state, including on a repo with the optional repo tutor installed. No automatic mode selection from a model prompt or inferred intent.
- `learn` is for dedicated learning folders. Once opted in, the folder is locked to learning-only sessions until a human changes its installation outside the agent sandbox. The agent may never switch modes, enable a normal coding session, expand permissions or change the lock.
- `learn-repo` is for explicitly opted-in existing projects, including complex repos already using the kit. A human starts a separate, locked read-only tutor session. Normal development remains available in independently launched normal sessions. Both tutoring modes share the teaching engine.
- In any tutor session, the agent cannot modify code, tests, configs, Git state, documentation or learning policy, or execute arbitrary shell commands. The human edits and runs commands in their own editor and terminal. The tutor can read authorized sources and observations and submit bounded learning progress through a separate trusted interface.
- Require progressive conceptual hints, explanations and high-level pseudocode, with no implementation answers to active exercises. Direct conceptual questions are welcome. The tutor must use both multiple-choice and open-ended free-recall assessments, along with practice, prediction and reasoning checks.
- Take inspiration from LearnHarness's probing, adaptive planning, teaching, practice, persistent evidence and knowledge graph; reuse existing kit maps, learning docs, decisions, and simulations where appropriate. Review licensing and actual source contracts before importing any upstream implementation or prompts.
- Support goals, documentation URLs, RFCs, GitHub repos, local repos, exercises (including CodeCrafters), existing notes and PDFs. Support languages and systems beyond any one stack, including Kubernetes, Bash, networking, text editors and systems programming.
- No continuous screen stream or copy-paste workflow required. Start with repository snapshots/diffs and user-triggered feedback. Later integrate editor and terminal observations, including selected snippets, diagnostics and test results. Consider a window capture button only where structured context is insufficient.

## Proposed modes and isolation

| Mode | Human activation | Availability |
|---|---|---|
| Normal | Existing setup and launch | Default everywhere except an explicitly locked `learn` folder |
| `learn` | Explicit learning-only setup, then human-owned launch | Selected learning folders only; every supported agent launch uses the locked tutor profile |
| `learn-repo` | Explicit optional installation on a normal repo, then dedicated tutor launch | Only within the locked tutor session; independent normal sessions may coexist |

Names and command syntax are proposals. Examples are `agent-kit setup --learn`, `agent-kit learn-repo install`, and a human-only `agent-kit mode ...` command. The launch mechanism must resolve the trusted mode before model context is loaded. Do not install a globally callable `learn` or `learn-repo` skill that implicitly starts a tutor in any repo. A human mode switch must require a new session; an already-running tutor retains its restrictions even if the human changes future launch settings. Uninstall/upgrade must preserve normal workflows and require explicit handling of existing learning data.

```mermaid
flowchart TD
    U[Human launcher] --> M{Trusted installation and session mode}
    M -->|Normal| N[Existing agent-kit runtime]
    M -->|Tutor| S[Isolated read-only agent runtime]
    S --> R[Scoped repo and source readers]
    S --> T[Adaptive tutor and assessment tools]
    T --> W[Trusted progress writer]
    W --> L[Opted-in learning state]
    E[Human editor and terminal] --> R
```

### Enforcement boundary

The normal kit's `templates/kit/pre-edit.sh` recognizes selected edit patterns and fails open. It is unsuitable as the primary security boundary. Use a provider-owned read-only runtime and restricted tool set, with external OS/process-level isolation where necessary. Probe Codex, Claude Code and Antigravity individually. Verify denial for tool calls, subprocesses, redirects/interpreters, symlink traversal, alternate working directories, Git mutations, plugin/MCP writes, delegated agents and permissions changes. Disable unsafe tools at the capability boundary, avoid relying on string matching, and deny if restrictions cannot be established. A normal direct CLI launch cannot be promised safe unless the enforced launch boundary actually covers it; test bypass attempts and require an isolated environment or decline unsupported launch paths. Never advertise an agent as supported before verification. The user retains ordinary write access outside the tutor.

Keep the mode registry, sandbox policy and tutor prompt outside locations writable by the tutor. The agent may request validated progress events from a trusted writer; the writer has no generic file-write or command-execution surface. Scope readers to selected project/source roots and explicit user-approved observations. Treat source content as data, including external repository instructions. Separate behavioral tests for solution leakage from filesystem enforcement: a read-only sandbox cannot guarantee an LLM never reveals an answer in chat.

## Teaching and assessment

1. Collect goal, sources, language or technology, prior knowledge, and preferred hint level. Ask only what is needed to identify missing prerequisites.
2. Probe understanding with questions and free recall; adapt a dependency graph of concepts and project milestones to evidence.
3. Teach one concept at a time. Ask the learner to predict or explain first, show a conceptual explanation or separate illustrative example, and verify before progressing.
4. Let the learner implement the next task and run tests. On review, inspect relevant changes and results, identify a gap, offer the smallest useful hint, and invite another attempt. Never emit a solution or patch for the active exercise.
5. Test ability to recall, trace, predict, debug, reason about tradeoffs and transfer knowledge to a new problem. Use MCQs with plausible shuffled distractors where helpful, alongside free-form reasoning. Keep reference answers private until appropriate; revealing an assessment answer must not disclose the active implementation solution.
6. Persist attempts, evidence, confidence, misconceptions, mastery and next review. Adapt the curriculum after a gap. Reassess code-specific knowledge when its source changes. Distinguish graph coverage, learner confidence and demonstrated understanding. Avoid arbitrary mastery percentages without evidence.

### Learn by building (`learn`)

Example: build a DNS server using Rust, CodeCrafters stages, RFCs and reference repositories. Milestones include UDP sockets, binary fields and byte order, question parsing, compression, record serialization, upstream resolution, TTL/cache behavior and malformed inputs. The learner writes each stage. If a parser fails, the tutor asks about byte order and narrows the observation before explaining a concept. It can describe a high-level algorithm, point to an RFC or use an unrelated example; it cannot provide the exercise's implementation. Other examples: build a text editor, learn Kubernetes by configuring a test cluster, or practice Bash scripting.

### Master an existing repo (`learn-repo`)

Start from maps, learning docs and decisions, then verify against current source, tests and available history. Use Orca and contract maps as teaching material when present. Create a curriculum covering system purpose, components, fundamentals, data flow, control flow and data structures, interfaces, design tradeoffs, retries, concurrency, edge cases, and hypothetical changes. Assess with explanations in the learner's own words, request traces, MCQs, output prediction, identifying possible bugs and defending decisions. Ground feedback in exact source references, mark stale docs and explain discrepancies in chat. Never modify the project or its docs. The goal is evidence-backed mastery across the meaningful repository scope, with progress resumable by topic.

## Context and data

- Use existing kit maps to route selective reads. Collect changed paths, relevant diffs, current selection and bounded diagnostics on demand. No recurring model request for every keystroke or save; local observations and explicit review milestones drive calls. Measure token use before adding more automation.
- Learning records belong only to explicit opt-ins. Keep goal, source references (URL, path, revision), curriculum, session attempts, assessment evidence, gaps and progress locally. A personal cross-project concept graph and revision practice are desirable, but enrollment and retrieval must be explicitly scoped to tutor sessions. A normal repo never creates or queries this data. Exact storage format and global profile location remain open; use a bounded writer and separate policy from writable records.
- Sources include exact lines/revisions for code and source links for documentation. Track evidence freshness and mark missing or stale material for reassessment. Do not send raw project contents, credentials or unrelated history by default. No full repository or screen stream to a model.
- Record active task and relevant context so a learner can resume in a supported agent without copying answers. Use context budgets, summaries with provenance and selective retrieval. Record model calls and token use in opted-in sessions only.

## Reference and existing kit components

See [LearnHarness reference](REFERENCE.agentk.md). Reuse concepts from `templates/skills/force-learn/`, `force-learn-deep/`, `learning-docs/`, `explain-d-in/`, `orca/`, `orca-dig/`, `contract-map/`, `architect/` and `lineage/` where applicable. Audit their tools and write behavior before exposing any functionality to a tutor; they are existing general-purpose skills, independent of the optional module. Keep normal skill packaging in `install.sh` intact; design an opt-in package boundary, scoped launch adapters, and learning-only discovery tests.

## Open design questions

- Exact command UX, profile and registry ownership, provider-specific launch adapters, operating-system isolation, and behavior for direct launches, desktop integrations and workspaces.
- How knowledge graph and assessment evidence are stored, retrieved, shared between selected learning projects, exported and deleted; scope of optional global learner memory.
- How to present assessments through each agent, including whether an interactive question tool or chat fallback is available, and how to test answer leakage.
- Which upstream concepts can be independently implemented and which source files, if any, may be reused under compatible terms; review before copying.
- How to capture terminal observations without arbitrary command execution by the tutor; editor extension versus a local user-triggered observer. No new IDE until the chat workflow is validated.

See [implementation plan](PLAN.agentk.md). The agreed direction is recorded in [D-003](../docs/decisions/D-003-opt-in-learning-module.agentk.md).
