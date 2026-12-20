# T-025 progress

Last updated: 2026-12-21. Owner: implementation session. Status: doing, PR 5 awaiting human review. Decision: [D-003](../docs/decisions/D-003-opt-in-learning-module.agentk.md). Detailed scope and acceptance checks: [plan](PLAN.agentk.md).

## Verified progress

- [x] User approved an optional module in agent-dev-kit, two learning modes, explicit human activation, strict isolation and read-only tutoring.
- [x] Inspected LearnHarness architecture, prompt composition, question tools, evidence model and plugin capabilities. Reference checkout pinned at `36068401b2eea463b955e7783ef20a6bb19dea66`.
- [x] Recorded design, accepted architectural decision, phased implementation plan and T-025 entry; no runtime changes.
- [x] Planning baseline verified on 2026-12-20: kit checks passed, `sh tests/run.sh` passed (394 passed, 0 failed), guide build succeeded. No tutor runtime or behavior tests had been run at that baseline.

## Implementation tracker

| Phase | Status | Acceptance evidence / PR |
|---|---|---|
| PR 1 — isolation contract and provider feasibility | Merged | [PR #37](https://github.com/ishu0505/agent_dev_kit/pull/37); [observed results](ISOLATION.agentk.md); sandbox probe and regression passed; 456 tests passed, no failures on 0.26.5; interrogate re-review found no new defects; formal-verify Step 0 found no production state machine to verify |
| PR 2 — isolated runtime, tutor and assessments | Merged | [PR #38](https://github.com/ishu0505/agent_dev_kit/pull/38); [runtime](RUNTIME.agentk.md), [verification](VERIFY.agentk.md); 456 kit tests and 17 tutor tests passed; 1,296 bounded mode traces with mutation check; interrogate found and fixed filesystem alias and Git-internals bypasses, re-review clean; live API credentials unavailable |
| PR 3 — project and repo mastery workflows | Merged | [PR #39](https://github.com/ishu0505/agent_dev_kit/pull/39); [Workflow design and usage](WORKFLOWS.agentk.md); live public reference fetch, citations, checkpoints and source freshness; 31 targeted tests and 1,552 bounded admission/checkpoint traces with two mutation checks; interrogate found citation line and stale MCQ/recall/NUL-path defects, all fixed with regressions |
| PR 4 — learning evidence and concept graph | Merged | [PR #40](https://github.com/ishu0505/agent_dev_kit/pull/40); [Evidence & graph](EVIDENCE.agentk.md), [Verification](VERIFY.agentk.md); host-owned evidence ledger, centralized personal concept graph (`--state-dir` / `AGENT_KIT_LEARNING_DIR`), source-digest freshness, bounded retrieval, redacted export and explicit deletion (`delete-data`, `--orphans`, `unenroll --purge`); 40 tutor tests and 2,064 bounded traces with disposable mutation checks; interrogate found 6 proven bugs plus 3 design leads, all fixed with regressions |
| PR 5 — event-driven feedback, revisions and visuals | Awaiting human review | [Feedback & revisions](FEEDBACK.agentk.md), [Verification](VERIFY.agentk.md); human-triggered observation inbox (`capture`, `:observations`, `:review`), pure-Python read-only snapshot diffs (`:diff`), cross-project retrieval-practice queue (`revise`, `:revise`), safe Mermaid and standalone HTML visualizations (`visualize`, `:visualize`), session-local token/latency accounting (`:usage`), and unified-diff answer-leakage guards; 46 tutor tests and 2,320 bounded traces with disposable mutation checks; interrogate found 6 proven bugs (`:diff` next-turn wipe, deleted/replaced repo staleness crash/false-fresh, `--folder` graph leak, premature `:review` consume, appended-line diff miss, HTML5 `<script>` double-escape & `clean_short_text` unified-diff bypass), all fixed with regressions |

## Next action

PR 5 is awaiting human review on branch `feat/learning-pr5-feedback-revisions`: tests, interrogate (all 6 proven findings fixed with regressions) and the bounded trace/mutation checks pass. After human merge, all five planned implementation PRs are complete and the human can start using the module with their own Anthropic or OpenAI API key for a real learner pilot.

## Open decisions and blockers

- Codex subprocess write denial and a Claude tool-free turn were observed; full provider/runtime isolation has not been verified. Direct unmanaged launch enforcement requires an external boundary; unsupported paths must fail closed.
- Exact command syntax, package/discovery separation, mode registry ownership and progress writer contract are undecided.
- Learning state format, mastery evidence model, global profile scope and license-compatible upstream reuse are awaiting detailed review.
- Optional tutor host implemented under `learning/`; no normal install/upgrade changes. Direct API adapter live compatibility and pedagogical performance need a real learner trial.

## Update protocol

At the start of each implementation session, read the [handoff](START-HERE.agentk.md), this tracker and relevant phase criteria. When implementation is approved and begins, use `todo.sh set T-025 doing` and create a local active task file following the existing todo/task workflow. Record each phase's status (not started, exploring, awaiting review, implementing, blocked, verified), branch/PR if available, reviewed decision links, test command and observed result, unresolved questions and next step here. Keep detailed probe evidence in module docs and link it from the table or session log. Persist progress before handing off; note partial verification and failed checks explicitly. Update the root todo only at actual status changes and close it after all agreed completion criteria have been met. Do not overwrite earlier evidence or infer a completed phase from a code change alone.

## Session log

| Date | Result | Next |
|---|---|---|
| 2026-12-20 | User-approved direction, design, ADR, reference and phase plan recorded; baseline 394 tests passed | Verify sandbox and launch isolation, then human-review PR 1 |

| 2026-12-20 | PR 1 contract, sandbox probes and Git context regression, interrogate re-review clean, full suite 456/0; reduced plan to five PRs at user request | Human review, then implement isolated tutor runtime |

| 2026-12-20 | PR 1 merged; implemented opt-in managed tutor runtime, fixed endpoint text APIs, scoped reader and validated assessments; 15 tests and bounded admission mutation check passed | Interrogate and full-suite checks, then human review PR 2 |

| 2026-12-20 | PR 2 reviews: case-insensitive folder/registry alias and `.GIT` bypass found, fixed and independently rechecked; source hard links denied; 456 kit tests, 17 tutor tests and guide/check passed | Human review and merge PR #38, then PR 3 |

| 2026-12-20 | PR #38 merged; project and repo curriculum, public references, validated citation ranges, private resumable checkpoints and freshness implemented; 26 targeted tests and both mutation checks passed | Independent review and full suite, then human merge PR 3 |

| 2026-12-21 | Interrogate re-review of PR 3 fixes: stale free-recall answers after a source change and NUL-byte source paths, both fixed with failing-first regressions; tutor tests close stdin for the normal hook; 456 kit tests, 31 tutor tests, 1,552 bounded traces and guide build passed | Human review and merge PR #39, then PR 4 |

| 2026-12-21 | PR #39 merged (`bee29f6`); implemented PR 4 evidence ledger, centralized personal concept graph (`--state-dir` / `AGENT_KIT_LEARNING_DIR`), source freshness, bounded retrieval, redacted export and opt-in deletion; interrogate found 6 proven bugs and 3 design leads, all fixed with regressions; 40 tutor tests, 2,064 bounded traces + mutation checks, full kit suite and guide build verified | Human review and merge PR 4, then PR 5 |

| 2026-12-21 | PR #40 merged (`929882b`); implemented PR 5 human-triggered observations, read-only snapshot diffs, cross-project revision queue, safe Mermaid/HTML visualizations, token/latency accounting and unified-diff answer-leakage guards; interrogate found 6 proven bugs, all fixed with regressions; 46 tutor tests, 2,320 bounded traces + mutation checks, full kit suite and guide build verified | Human review and merge PR 5, then live learner pilot |
