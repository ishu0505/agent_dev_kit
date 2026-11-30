# Plan: Zero-Copy Repo Pods (`pod-add`) & Live Flow/Diff Simulators (`orca`, `orca-pod`, `explain-d-in`)

Todos: `T-011`, `T-012`, `T-013`, `T-015`
Status: shipped in 0.21.0
From: user idea (unify zero-copy multi-repo pod mounting with single-repo, multi-repo, and PR diff interactive simulators)

## Why Combine All Four into One Cohesive Release Plan

`T-015`, `T-011`, `T-012`, and `T-013` are **medium-sized individually and tightly synergistic**:
- **`T-015` (`pod-add`)** defines how sibling repos (`frontend`, `backend`, `ai-backend`, `infra`) are linked in-place without `git worktree` or copy drift (`REPOS="<alias>=<path>..."` and `.git/agent-kit/pod-repos`)—which **`T-012` (`orca-pod`)** directly reads to discover and connect repos.
- **`T-011` (`orca`)** establishes the shared zero-dependency `#sim-data` JSON schema, swimlane auto-layout, SVG packet/stream animation loop, mutating payload diff inspector, and **🦡 Honey Badger Mode** chaos bar—which **`T-012` (`orca-pod`)** and **`T-013` (`explain-d-in`)** reuse directly (~85% shared HTML/CSS/JS engine).
- All four touch the same kit integration points (`install.sh`, `doctor.sh`, `workspace.sh`, `AGENTS.md`, `README.md`, `KIT.md`, `guide/template.html`, `VERSION`, `CHANGELOG.md`, `tests/run.sh`), so shipping them in **4 gated phases under one plan** avoids 4x churn and keeps the engine 100% consistent.

---

## Complete Feature & Skill Lineup

| Todo | Skill / Feature | Action | Trigger | What it does |
|---|---|---|---|---|
| **`T-015`** | **`pod-add`** (`pod-drop`, `pod-open`) | New skill + `workspace.sh` upgrade | Trigger-only (`pod-add <path>...`, `pod-drop <repo>`, `pod-open <agent>`) or `agent-kit workspace add/drop/open` | **Zero-copy repo mounting:** Keeps 10+ repos in one canonical place on disk (no `git worktree`, no copies, zero drift across overlapping workspaces) and mounts only the chosen 3–4 repos via `REPOS="<alias>=<path>..."`, syncing `.claude/settings.local.json` (`additionalDirectories`), `<name>.code-workspace`, and CLI `--add-dir` launch. |
| **`T-011`** | **`orca`** | Replaces `interactive-docs` | Trigger-only (`orca [build\|sync\|status]`), plus yes/no prompt in `wrap-up` / `docs-sync` when stale | **Single-repo simulator:** Compresses all `learning_docs/*.agentk.md` (or `AGENTS.md` + code after user OK when no learning docs exist) into **one** tabbed HTML workbench (`<LEARNING_DIR>/orca/index.html`) with animated SVG packets, anchored fact bubbles, live mutating JSON/state diffs, "Predict Next!" checkpoints, and a quiz tab. |
| **`T-012`** | **`orca-pod`** | New skill | Trigger-only (`orca-pod [build\|sync\|status] [repos or flow...]`) | **Multi-repo pod simulator:** Connects 2+ repos (`frontend`, `backend`, `ai-backend`, `infra`, etc.) from `pod-add` / `.agent-workspace/` or explicit repo paths into **one** cross-repo swimlane simulation (sync HTTP/gRPC, queue drops, and AI SSE/WebSocket token streams) and pins **`⚠️ Contract Mismatch`** bubbles where routes, schemas, env vars, or infra timeouts disagree. |
| **`T-013`** | **`explain-d-in`** | Upgrade existing skill | Trigger-only (`explain-d-in [since <ref>\|pr <n>\|staged]`) or accepted offer from `explain-d-ez` | **"Diff in Action" PR simulator:** Runs the same invented input through `[Before Change]` vs. `[After Change]` (or split view), badges graph nodes/edges (`+ NEW`, `~ CHANGED`, `- REMOVED`), shows where payloads/DB writes diverge, and deep-links each simulation step to its exact diff hunk (`<span class="add">` / `<span class="del">`). |
| *(shared)* | **🦡 Honey Badger Mode** | Built-in UI bar across `orca`, `orca-pod`, `explain-d-in` | Scenario pills inside the HTML player | **Chaos / fault switches** (`[Happy Path]`, `[429 LLM Rate Limit]`, `[DB Timeout]`, `[Dropped Webhook]`, `[Worker Crash Before ACK]`, `[Pod OOM]`) that reroute the live packet down retry, error, or dead-letter paths on the same diagram. |

*(Unchanged roles: `learning-docs` stays the linear Markdown textbook; `arch-emulator` stays the quantitative QPS/latency capacity review; `explain-diff` and `explain-d-ez` stay Markdown PR explainers.)*

---

## Shared `#sim-data` HTML Workbench Architecture (`T-011`, `T-012`, `T-013`)

Every generated HTML page remains **one offline, self-contained file** with **zero external scripts, fonts, or images**, dark/light theme tokens, `prefers-reduced-motion` support, and mobile fallback.

Instead of asking an agent to hand-author raw SVG `x/y` coordinates and duplicate `<div class="step">` blocks, `page-skeleton.html` embeds a ~250-line vanilla JS simulation engine reading `<script type="application/json" id="sim-data">`:

1. **Swimlane Auto-Layout (`lanes`, `nodes`, `edges`):**
   - `orca` (single-repo): architectural layers (`Client / Entry`, `Core / Logic`, `Workers / Queues`, `Storage / External`).
   - `orca-pod` (multi-repo): **one swimlane per repository** (`frontend`, `backend`, `ai-backend`, `infra`) with repo role + commit SHA badge.
   - `explain-d-in` (diff): nodes and edges carry `diff` status (`unchanged`, `added`, `modified`, `removed`) styled visually (`+ NEW`, `~ CHANGED`, `- REMOVED`).
2. **Three Animated Edge Primitives (`SVGPathElement.getPointAtLength()`):**
   - `sync` (HTTP, gRPC, SQL, function call): solid request pulse forward + reply pulse back.
   - `async` (SQS, Kafka, Redis queue, event bus, cron): dashed drop into queue node + live queue depth badge (`0 -> 1 -> 0`).
   - `stream` (SSE, WebSocket, token stream for AI backends): continuous train of micro-packets while receiver state updates.
3. **Anchored Fact & Gotcha Bubbles (Geoffrey Litt *Margin Notes* pattern):**
   - Concise floating pills (`💡 Fact`, `⚡ Gotcha`, `🔗 Contract`, `🧱 Infra`, `⚠️ Mismatch`) beside the active node/edge, expanding on click to show the one-sentence explanation and exact `path/file:line` proof.
4. **Right-Hand Live Inspector Workbench:**
   - **Mutating Payload Diff:** Shows the concrete toy JSON/struct at step $k$, auto-highlighting added (`+`), removed (`-`), and mutated fields vs. step $k-1$.
   - **System State Strip:** Compact key-value pills showing DB rows, cache entries, queue depth, or infra timeouts changing at each step.
   - **Click-to-Inspect Node Drawer:** Compressed unit card (role, inputs/outputs, DB table columns/writers/readers, key functions with relative file links, and link to `.agentk.md`).
5. **Active Recall ("Predict Next!" + Quiz Ladder):**
   - Optional mid-flow `checkpoint` pauses playback before a subtle transition (e.g., worker crash before queue ACK) to let the reader predict the outcome before watching it animate.
   - Dedicated **Quiz** tab keeps the 6-question ladder (`easy` x2, `medium` x2, `hard` x2) validated via JSON parser check.
6. **Exportable Boundary Ports (`contracts`):**
   - `#sim-data` records `inbound` and `outbound` ports (HTTP method + route, stream type, queue/topic name, env var, DB/infra resource) so `orca-pod` can stitch repos deterministically.

---

## Phased Execution Plan (4 Gated Phases)

### Phase 1 — `T-015`: Zero-Copy Linked Repo Mounting (`pod-add` + `workspace.sh`)

1. **`REPOS` manifest in `templates/workspace/workspace.conf`:**
   - Add `REPOS=""` supporting space-separated `<alias>=<path>` entries (or bare `<path>` defaulting `<alias>` to `basename <path>`), e.g. `REPOS="frontend=../../frontend backend=../../backend ai-backend=../../ai-backend infra=../../infra"`.
   - Keeps `LINKS` (`backend:openapi.yaml>frontend:src/api`) and light-map names (`.agent-workspace/maps/frontend.agentk.md`) clean.
2. **Upgrade `templates/workspace/workspace.sh`:**
   - Make **`--link` the default** for local git repo paths in `workspace.sh add <path>... [--as <alias>] [--link|--worktree|--clone|--move]` and accept multiple repo paths in one call.
   - Add `workspace.sh drop <alias|path>` (alias `remove`) to unlink a repo from `REPOS`, `WORKSPACE.agentk.md`, `.claude/settings.local.json`, and `<name>.code-workspace` without touching the repo folder on disk.
   - Add `workspace.sh open [claude|codex|agy|cursor] [-- ...]` so `codex` and `agy` launch with `--add-dir <path>` for every mounted repo, `cursor` opens `<name>.code-workspace`, and `claude` launches in the workspace root.
   - Unify repo discovery (`<alias> TAB <path> TAB <kit|declined|none>`) combining physical child repos and linked `REPOS` (deduplicated by `common_dir`), and include an explicit `Path` column in `WORKSPACE.agentk.md` (`| Repo | Path | Role | Kit | Read first |`).
   - Auto-sync `.claude/settings.local.json` (`permissions.additionalDirectories`), `<workspace-name>.code-workspace`, and workspace hook configs (`.claude/settings.json`, `.codex/hooks.json`, `.agents/hooks.json`) on `init`, `add`, `drop`, and `scan`.
3. **Update `templates/workspace/ws-hook.sh` & `templates/kit/docs_reminder.py`:**
   - Pass `<alias>=<path>` through `ws-hook.sh` to `session-start.sh` and `docs_reminder.py --workspace "$ROOT" --repos ...`.
   - Update `run_workspace()` in `templates/kit/docs_reminder.py` to resolve `<alias>=<path>` (keeping backward compatibility with plain `<dir>`) for both kit repos and non-kit `LINKS` providers.
4. **Create `templates/skills/pod-add/SKILL.md`:**
   - Trigger-only skill supporting `pod-add <path>...`, `pod-drop <alias|path>`, `pod-open <agent>`, and `pod-add list`:
     - **Inside a workspace:** runs `workspace.sh add/drop/open`, refreshes `WORKSPACE.agentk.md`, and proposes discovered cross-repo `LINKS`.
     - **Inside a single repo (no `.agent-workspace/`):** updates `<repo>/.claude/settings.local.json` (`permissions.additionalDirectories` — verify `.claude/settings.local.json` is in `install.sh` beside exclude list and `check.sh` `kit_local_paths`), saves mounted paths in `$(git rev-parse --git-common-dir)/agent-kit/pod-repos` (local to `.git/`, never committed), loads mounted `AGENTS.md` maps, and offers (optional) creation of a persistent pointer workspace folder.
5. **Phase 1 Gate:** Add multi-repo overlapping pointer-workspace tests to `tests/run.sh` and pass `sh tests/run.sh`.

---

### Phase 2 — `T-011`: Single-Repo Simulator (`orca`, Replacing `interactive-docs`)

1. **Create `templates/skills/orca/`:**
   - `page-skeleton.html`: 2-pane workbench (flow tabs, playback bar, `0.5x/1x/2x` speed, timeline scrubber, **🦡 Honey Badger Mode** chaos bar, swimlane SVG + moving packets + fact bubbles, right-hand mutating payload diff & state strip, node inspector drawer, "Predict Next!" checkpoint card, and quiz tab).
   - `SKILL.md`: trigger-only rules (`orca [build|sync|status] [scope]`, plus `--force` unattended sync rules for `T-010`); compresses all `learning_docs/*.agentk.md` into `<LEARNING_DIR>/orca/index.html` (or offers to build from `AGENTS.md` + code when `learning_docs/` does not exist yet); enforces `SHARE` gitignore check and `#sim-data` + quiz JSON validation.
   - `status.sh`: POSIX `sh` script reading the multi-source `<head>` marker:
     ```html
     <!-- agent-kit: orca built=YYYY-MM-DD mode=learning sources=00-overview.agentk.md@a1b2c3d,01-api.agentk.md@f4e5d6c -->
     ```
     Reports `missing`, `current`, `stale` (naming changed, added, or deleted learning docs), and `(learning doc stale)` via `.agents/kit/stale.sh`; also supports `mode=code` (`source_commit=<sha>`); tolerates CRLF.
2. **Retire `templates/skills/interactive-docs/` cleanly:**
   - Delete `templates/skills/interactive-docs/`.
   - Update `install.sh` to remove unedited `.agents/skills/interactive-docs` (and `.claude/skills/interactive-docs` when kit-managed) on upgrade when its fingerprint matches `.agents/kit/skills.sum`, while preserving and noting user-edited copies or `OWN_SKILLS`.
3. **Wire repo scripts & skills:**
   - `templates/kit/stale.sh` & `templates/skills/learning-docs/SKILL.md`: ignore `<LEARNING_DIR>/orca/` (and keep ignoring legacy `interactive_l_docs/` and `architecture/`).
   - `templates/skills/docs-sync/SKILL.md` & `templates/skills/wrap-up/SKILL.md`: check `.agents/skills/orca/status.sh` when `<LEARNING_DIR>/orca/` has `index.html` and ask to run `orca sync` when stale.
   - `doctor.sh` & `global-skills/agent-kit/SKILL.md`: check `orca/status.sh` in `doctor.sh --stale` (with a fallback note if legacy `interactive_l_docs/` exists).
   - `docs/plans/T-010-headless-docs-runner.agentk.md`: update `interactive-docs` references to `orca`.
4. **Phase 2 Gate:** Replace/extend `interactive-docs` tests in `tests/run.sh` (multi-doc compression marker, CRLF, added/deleted learning doc detection, `install.sh` upgrade retirement of unedited `interactive-docs`) and pass `sh tests/run.sh`.

---

### Phase 3 — `T-012`: Multi-Repo Pod Simulator & Contract Checker (`orca-pod`)

1. **Create `templates/skills/orca-pod/`:**
   - `page-skeleton.html`: builds on `orca`'s workbench with repo swimlane headers (`repo` alias + path + role + `@commit`), cross-repo edge protocol badges (`HTTP`, `gRPC`, `SSE Stream`, `SQS`, `Env/Infra`), and a **Contracts & Mismatches** summary drawer.
   - `SKILL.md`: trigger-only (`orca-pod [build|sync|status] [repos or flow...]`).
     - **Repo discovery:** reads `.agent-workspace/workspace.conf` (`REPOS` + child repos + `LINKS` + `.agent-workspace/maps/`), OR in-repo `.git/agent-kit/pod-repos` (from `pod-add`), OR explicit CLI repo paths (`orca-pod . ../frontend ../ai-backend ../infra`). Strictly read-only inside sibling repos.
     - **Reuse + Contract Verification:** reuses `<repo>/<LEARNING_DIR>/orca/index.html` `#sim-data` when present, verifies real cross-repo handoffs in code (`frontend` calls -> `backend` routes -> `ai-backend` streams/workers -> `infra` timeouts/queues/env vars), and emits **`⚠️ Contract Mismatch`** bubbles on confirmed drift.
     - **Output paths (team-repo safe):**
       - Workspace mode: `.agent-workspace/orca/index.html` with marker `<!-- agent-kit: orca-pod built=YYYY-MM-DD repos=frontend@sha1,backend@sha2,... -->`.
       - Ad-hoc / in-repo mode: `${AGENT_KIT_ORCA_DIR:-$HOME/.agent-kit/orca}/YYYY-MM-DD-<pod-slug>.html` and opens in browser.
   - `status.sh`: POSIX `sh` script checking `.agent-workspace/orca/index.html` `repos=alias@sha,...` against each mounted repo's `HEAD`, reporting `missing`, `current`, `stale (<repos changed>)`, or `orphan (<repo unlinked>)`.
2. **Wire workspace & `doctor.sh` status:**
   - `templates/workspace/workspace.sh`: `workspace.sh status` includes `.agent-workspace/orca/index.html` staleness when present.
   - `doctor.sh`: `doctor.sh --stale` reports stale `.agent-workspace/orca/index.html` at workspace roots and supports linked `REPOS` from Phase 1.
3. **Phase 3 Gate:** Add `orca-pod/status.sh` and linked-workspace staleness tests to `tests/run.sh` and pass `sh tests/run.sh`.

---

### Phase 4 — `T-013` + Release Polish: `explain-d-in` Live Diff Simulator, Docs & Guide

1. **Upgrade `templates/skills/explain-d-in/`:**
   - `page-skeleton.html`: add the `#sim-data` **Before / After Diff Simulator** (`[Before Change]` · `[After Change]` · `[Compare Split]` running the same invented input through `base` vs `HEAD`, `+ NEW` / `~ CHANGED` / `- REMOVED` node & edge badges, payload/state divergence view, **🦡 Honey Badger** pre-fix bug vs post-fix behavior switches, and bidirectional **Step <-> Code Hunk** deep-linking); retain lightweight static SVG option for pure renames/structural refactors.
   - `SKILL.md` & `templates/skills/explain-d-ez/SKILL.md`: update widget table, `#sim-data` JSON validation step, Honey Badger edge-case rules, and large-diff offer wording.
2. **Update kit docs, guide, dogfood install & release metadata:**
   - Update skill counts (`twenty-three` -> `twenty-five`: `-interactive-docs`, `+orca`, `+orca-pod`, `+pod-add`) and tables in `AGENTS.md`, `README.md`, `templates/docs/AGENTS.root.md`, `templates/docs/KIT.md`, `WORKSPACE.md`, `templates/workspace/WORKSPACE.md`, and `guide/template.html`.
   - Bump `VERSION` and add `CHANGELOG.md` release + upgrade instructions.
   - Run `sh install.sh .` to sync `.agents/` and `.githooks/` in this repo.
   - Run `python3 guide/build.py`, `sh .agents/kit/check.sh`, and `sh tests/run.sh`.
