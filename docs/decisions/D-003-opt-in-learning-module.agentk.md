---
id: D-003
status: superseded by D-006
date: 2026-12-20
supersedes: none
source_paths: [install.sh, templates/workspace/workspace.sh, templates/config/, templates/kit/pre-edit.sh, learning/]
---

# D-003: Add an isolated opt-in learning module inside agent-dev-kit

- **Decision:** Keep normal agent-kit installation and operation as the default. Develop learning features in a separate optional module supporting locked `learn` folders and explicitly enrolled `learn-repo` tutor sessions for existing codebases. New learning skills, prompts, tools, state, dependencies and tracking are available only after explicit human enrollment and activation of the appropriate tutor mode; ordinary repositories and sessions receive none of that payload. The learner writes code. Tutor sessions are read-only and cannot change modes or permissions. A human controls installation and future launch mode outside the agent sandbox. Use the existing coding-agent interfaces first, with LearnHarness-inspired adaptive teaching and evidence-backed assessment.
- **Why:** The user wants to become better at software engineering by doing the work, with conceptual support and feedback from real project changes. They also want to master complex existing repositories through chat while keeping their existing development repos and workspace workflows free of learning-mode context and overhead. They approved a separate module in agent-dev-kit before investing in a new editor or app.
- **Rejected:** Forking the complete LearnHarness application initially, implementing a separate IDE immediately, installing tutor skills by default, letting agents select their own mode, and using prompt-only restrictions or the current best-effort pre-edit hook as the sole sandbox. Existing agents and kit context provide the lower-effort initial surface; strict capability boundaries are essential.
- **Evidence:** [Design](../../learning/DESIGN.agentk.md) and [upstream reference review](../../learning/REFERENCE.agentk.md) at commit `36068401b2eea463b955e7783ef20a6bb19dea66`. Existing `force-learn` and `force-learn-deep` demonstrate reusable teaching workflows. No implementation or sandbox tests have been run yet.
- **Reverse if:** Open. Reconsider the integration surface if real trials show existing agents cannot enforce isolation or cannot provide a usable teaching experience. The user has not authorized relaxing the no-code or explicit-opt-in requirements.
- **Open:** Exact isolation and launch implementation, per-provider support, command syntax, learning data model, upstream licensing/reuse, and editor integrations. See the design and [plan](../../learning/PLAN.agentk.md). Architecture details require review before implementation.
