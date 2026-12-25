---
id: D-004
status: superseded by D-006
date: 2026-12-21
supersedes: none
source_paths: [learning/tutor/, learning/HOW-TO-USE.agentk.md, learning/AGENTS.md]
---

# D-004: Rename `learn` to `pair-build`, add beside-mode `study_docs/`, opt-in prep/sift skills, and a local Web UI

- **Decision:** Rename the project-building tutor mode from `learn` to `pair-build` while keeping `learn` as a backwards-compatible alias for existing enrollments, checkpoints, evidence ledgers, and CLI commands. Add beside-mode study notes in `<repo-root>/study_docs/*.agentk.md` written only after explicit human confirmation (`:save-note [--replace]`) and excluded locally via `.git/info/exclude` (never touching `.gitignore`). Add terminal input upgrades (`readline`, empty-Enter tolerance, `:paste`, larger input/history budgets, `:load-brief`, and HTML-to-clean-text `:url`). Keep opt-in companion skills (`/tutor-prep`, `/tutor-sift`) and a localhost-only Web UI in follow-up PRs inside `learning/`, never in `install.sh` or `templates/`.
- **Why:** Learners building real systems from scratch need a clearer mental model (`pair-build` vs `learn-repo`), a comfortable multi-line input experience, clean web-doc snapshots, and persistent, concise `adk-kit`-style study notes right beside the repo without polluting git status or violating read-only tutor isolation. Keeping the model text-only while letting the human confirm every `study_docs/` write preserves the D-003 capability boundary.
- **Rejected:** Letting the tutor model write files directly without human confirmation; committing `study_docs/` or editing `.gitignore` (breaks team repos); removing the `learn` mode name outright (breaks existing enrollments and saved state); and shipping tutor skills or web UI inside `install.sh` or `templates/` (breaks D-003 isolation).
- **Evidence:** Live learner feedback on terminal paste UX, raw HTML noise in `:url`, and the need for durable study briefs and mastery notes alongside active projects; verified by `learning/tests/` and `sh tests/run.sh`.
- **Reverse if:** Human-confirmed `study_docs/` writes prove too noisy or conflict with a repo's local layout, or if the `learn` alias creates maintenance burden once all existing enrollments have migrated to `pair-build`.
- **Open:** Opt-in `/tutor-prep` and `/tutor-sift` skill installer (PR 2) and localhost-only Web UI (PR 3), both scoped strictly under `learning/`.
