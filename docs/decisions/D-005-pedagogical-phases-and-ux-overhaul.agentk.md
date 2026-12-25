---
id: D-005
status: superseded by D-006
date: 2026-12-21
supersedes: none
source_paths: [learning/tutor/workflow.py, learning/tutor/session.py, learning/tutor/ui.py, learning/tutor/cli.py, learning/tutor/web.py, learning/tutor/web_ui.html]
---

# D-005: Host-owned 7-phase pedagogical state machine and terminal/web UX overhaul

- **Decision:** Add a host-owned 7-phase pedagogical state machine (`planning`, `learning`, `checking`, `coding`, `reviewing`, `consolidating`, `revising`) exposed via `Workflow.phase_status()`, paired with a terminal and local Web UI/UX overhaul. Keep `coding` restricted to `pair-build` / `learn` modes, persist optional `phase` and `hint_level` fields in checkpoints with backward-compatible `restore()`, and add a 3-rung hint ladder (`L1` invariant/line nudge, `L2` concept/API name, `L3` plain-English pseudocode outline when stuck). Keep `parse_turn()` unchanged with zero new required LLM JSON keys, and keep everything strictly inside `learning/` with Python 3.9+ stdlib only and zero external CDNs.
- **Why:** Learners retain programming concepts better when each small sub-goal follows PRIMM (`Predict -> Explain -> Check -> Code -> Verify -> Consolidate`) with metered hints and visible progress. A single host-owned `phase_status()` drives both the terminal phase strip/prompt/spinner and the Web UI phase stepper, contextual quick-action bar, colon-command interceptor, split-pane Focus Mode, and keyboard shortcuts, reducing extraneous cognitive load while preserving desirable difficulty and D-003/D-004 isolation.
- **Rejected:** Adding required phase keys to the LLM JSON schema (hurts protocol reliability across CLI providers); letting the model own or force phase transitions (learners must stay free to ask tangent questions or switch phases via `:phase` or Web pills); introducing npm or external CDN scripts into `web_ui.html` (breaks localhost offline CSP and stdlib-only invariant); and touching `install.sh` or `templates/` (breaks D-003 isolation).
- **Evidence:** CS pedagogy research (PRIMM, Bjork's desirable difficulties, retrieval practice, self-explanation) and CLI/web ergonomics; verified by `learning/tests/test_pedagogy_phases.py`, `learning/tests/test_web_ui.py`, adversarial `/interrogate` probes, `/formal-verify` mutation checks, `sh tests/run.sh`, and `sh .agents/kit/check.sh`.
- **Reverse if:** The 7-phase strip or explicit `:phase` controls add mechanical friction for experienced learners, in which case derived phase inference can remain passive without explicit overrides.
- **Open:** Future real-learner telemetry on hint-ladder usage (`L1` vs `L2` vs `L3`) to tune default prompts.
