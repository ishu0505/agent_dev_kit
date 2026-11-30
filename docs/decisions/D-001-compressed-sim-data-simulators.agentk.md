---
id: D-001
status: accepted
date: 2026-11-30
supersedes: none
source_paths: [templates/skills/orca/, templates/skills/orca-pod/, templates/skills/explain-d-in/, install.sh, doctor.sh]
---

# D-001: Replace 1-to-1 interactive-docs with `#sim-data`-driven compressed flow and diff simulators (`orca`, `orca-pod`, `explain-d-in`)

- **Decision:** Retire 1-to-1 `interactive_l_docs/*.html` pages in favor of one compressed, tabbed HTML simulator per repo (`orca`), add multi-repo swimlane simulation and cross-repo contract checking (`orca-pod`), upgrade `explain-d-in` into a live Before/After diff simulator linked to code hunks, and embed **🦡 Honey Badger Mode** fault switches inside all three players using declarative `<script type="application/json" id="sim-data">` models.
- **Why:** Generating one static HTML page per Markdown learning doc duplicated `learning-docs` without showing what actually happens at runtime, forced readers to jump across many files, and could not trace requests across multi-repo setups (`frontend`, `backend`, `ai-backend`, `infra`) or animate diffs in action.
- **Rejected:**
  1. Keeping 1-to-1 `interactive-docs` pages per learning doc (duplicates Markdown prose, fragments end-to-end flow mental models, high sync churn).
  2. Splitting single-repo, multi-repo, and chaos simulation into three separate skills (`red-panda`, `orca`, `honey-badger`) instead of two trigger-only skills (`orca`, `orca-pod`) with built-in Honey Badger switches in the UI.
  3. Asking agents to hand-calculate raw SVG `x/y` coordinates per step instead of a deterministic swimlane auto-layout reading `#sim-data` JSON *(agent inference: raw SVG coordinates misalign across multi-repo graphs and prevent `orca-pod` from reusing per-repo boundary data)*.
- **Evidence:** `docs/plans/orca-pod-and-simulators.agentk.md`; `tests/run.sh` (`354 passed, 0 failed`), including `node --check` and headless Node DOM runtime execution across `orca`, `orca-pod`, and `explain-d-in` skeletons.
- **Reverse if:** Single-file `#sim-data` simulators become too large or visually crowded on monorepos with 25+ units (requiring per-domain sub-pages), or auto-laid-out swimlanes fail to express cyclic topologies clearly.
- **Open:** None (`T-014` tracks a future centralized web portal hub across maps, `*.agentk.md` docs, and simulators).
