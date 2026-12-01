# Plan: T-017 — 3-Layer Interactive Simulation World & Zoomable Micro-Simulations (`orca` & `orca-pod`)

Todo: `T-017` in `TODO.agentk.md`

## Problem

Current `orca-pod` (and `orca`) HTML simulators draw all repositories, infra/Terraform nodes, and crossing edges on one 2D swimlane canvas at the same time:
- Non-participating repos and overlapping edges clutter every flow tab.
- Deploy-time Terraform/infra wiring sits on top of live runtime comms.
- Transports (`HTTP/GraphQL`, `SQS`, `SNS`, `NATS JetStream`, `S3 PUT`) look nearly identical.
- Stepping through flows is passive (`Next →`) rather than an interactive, malleable simulation where users trigger UI/API actions, drag load sliders, or zoom deep into a single service.

## Goal

Upgrade `orca-pod` (workspace level) and `orca` (repo/service level) into a **clean, 3-layer interactive simulation world** with **zoomable micro-simulations** for drilling deep into any specific service or subsystem.

## Guardrails & Scope Boundaries

1. **Zero everyday context-window cost**: `orca`, `orca-pod`, and `orca-dig` remain strictly **on-request only** and **local/gitignored** (`<LEARNING_DIR>/orca/`, `.agent-workspace/orca/`). They never add tokens to everyday coding turns or bloat `AGENTS.md` / `WORKSPACE.agentk.md`.
2. **Keep Layer 3 lightweight (no `arch-emulator` duplication)**: Layer 3 shows Terraform-to-service wiring plus 2–3 simple interactive sliders anchored to real config limits (e.g., SQS visibility timeout, Lambda/worker concurrency, body-size limits). Deep capacity planning, tool trade-offs, and benchmark vetting stay in `arch-emulator` (linked from Layer 3 when present).
3. **No fake precision**: every limit or number shown in Layer 3 or Comms must clearly distinguish **Verified config (`file:line`)** from **Estimated heuristic** (for example, `Estimated queue depth from concurrency=10, latency=4s`), so teaching sliders are never mistaken for load-test benchmarks.
4. **Lean, focused `orca-dig` pages & shared styling (KISS)**: each `orca-dig` answers **one** focused question (1–2 panes, ~4–8 steps, visual cards + concrete example + **"⚡ Special Cases & Exceptions"** footer) using a small, self-contained template rather than duplicating a massive multi-tab shell, and pins narrow `source_paths` so commit-drift counts (*"N commits behind"*) stay accurate and low-noise.

## Design

### 1. Three Synchronized Simulation Layers (Tabs)

1. **Layer 1 — Action & Flow Layer ("What happens when I do X?")**
   - **Interactive Trigger Surface**:
     - For apps with a UI: a compact **mock UI widget** (e.g., *"Upload Invoice PDF"*, *"Rerun"*, *"Direct Fill"* buttons + input toggles) that fires the flow live.
     - For backend/infra-only systems (no UI): an **API / Event Trigger Console** (`POST /...`, `Publish SQS`, `Cron`, `CLI`) with editable input chips.
   - **Zero-Spaghetti Focus Mode**: show only the blocks and edges active in the selected flow (hide or dim inactive lanes/nodes to ~15% opacity).
   - **Clean Story Strip**: separated blocks + animated active hop + inline explanation and live JSON state diff.

2. **Layer 2 — Comms & Wire Layer ("Who talks to whom, over what, with what payload?")**
   - **Separated Sequence / Hop-by-Hop Waterfall** (no crossing diagonal arrows): every hop gets its own clean horizontal row:
     `[Source Block] ──( Transport Badge · Queue/Route · sync/async )──▶ [Target Block]`
   - **Color- & Icon-Coded Transport Pipes**:
     - Blue solid: direct `HTTP` / `GraphQL` / `gRPC`
     - Amber queue: `SQS` / `SNS` (queue name, visibility timeout, retries, DLQ)
     - Purple pulse: `NATS JetStream` / `SSE` / `WebSocket` stream
     - Green bucket: `S3` / object storage `PUT` / `GET`
   - **Inspect-by-Pointing Wire Inspector**: hover or click any arrow to see exact payload JSON, headers, env vars, timeouts, `repo/file:line` proof, and `⚠️ Contract Mismatch` badges inline.
   - **Transport Filter Pills**: `All | HTTP | SQS/SNS | NATS | S3` to isolate one transport class in one click.

3. **Layer 3 — Infra & Stress Layer ("How is it deployed, and what breaks under load?")**
   - Pulls Terraform / IaC resources (`*-infra` repos) out of the runtime diagram into a dedicated **Infra Topology + Live Load Emulator**.
   - Shows which infra resource deploys/backs which runtime service (ECS/Lambda, SQS + DLQ, NAT Gateway/VPC, S3, GPU worker pools) with `file:line` links.
   - **Interactive Stress Sliders**: requests/min, payload/file size, worker concurrency, downstream latency → live animated utilization meters & queue-depth bars (green → amber → red) showing what saturates first.
   - **🦡 Honey Badger Chaos Switches**: inject real failure modes (visibility timeout < worker runtime, 503 downstream, DLQ spillover, NAT/gateway timeout) and watch the blast radius.
   - *(In single-repo `orca`, Layer 3 hides cleanly when the repo is a pure library with no infra/scaling layer.)*

4. **Tab 4 — Quiz & Contracts Check**: keep the clickable easy→hard quiz and verified cross-repo contract table compact and accessible.

### 2. Zoomable Micro-Simulations & `orca-dig` Deep-Dive Library

- **New on-request skill: `orca-dig`** (`/orca-dig <plain-English question>`, e.g. `"/orca-dig how do we split the pages in the indexer module when indexing a PDF"`):
  - Turns any specific natural-language question about a module, algorithm, stage, or cross-repo behavior into a **specialized, saved micro-simulation** so your library of visual explainers grows organically as you ask questions.
  - **Repo level**: saves to `<LEARNING_DIR>/orca/digs/<slug>.html` and auto-links it into `<LEARNING_DIR>/orca/index.html` (both in a **"📚 Deep-Dive Library"** shelf and on the matching module/service block's **"🔍 Zoom in"** list), with a **"← Back to Orca"** breadcrumb.
  - **Workspace level** (when run at workspace root or targeting a cross-repo question): saves to `.agent-workspace/orca/digs/<slug>.html` and auto-links it into `.agent-workspace/orca/index.html` (under **"📚 Deep-Dive Library"** and on the matching repo/service blocks), with a **"← Back to Orca-Pod"** breadcrumb.
- **Visual, Fun, Example-First Presentation**:
  - Rich icons, visual data cards & concrete invented examples (e.g., visual PDF page tiles splitting into chunks, animated tokens/packets, color-coded transport badges) paired with plain-English explanations (~80% ASD-STE100).
  - Keep JSON/code payloads available (collapsible or side-by-side), never raw JSON walls without a visual example.
  - **"⚡ Special Cases & Exceptions" footer on every pane/page**: dedicated callout drawer at the bottom of each pane or page listing edge cases, fallbacks, error paths, and feature-flag exceptions (e.g., encrypted/empty PDFs, oversized pages, timeout retries) cited to `file:line`.
- **Non-Intrusive Commit-Drift Tracking**:
  - Every `orca-dig` page records `source_paths` and `source_commit` (or per-repo SHAs in workspace mode) in its header comment.
  - `orca/status.sh`, `orca-pod/status.sh`, `doctor.sh --stale`, `docs-sync`, and `wrap-up` check how many commits changed those `source_paths` since the dig was built, and **only report *"N commits behind"* with an option to refresh** (`orca-dig sync <slug>`) — never auto-overwriting without the user's yes.
- **Macro ↔ Micro zoom link**: every service block in `orca-pod` has a **"🔍 Zoom into `<service>`"** action linking to that repo's `learning_docs/orca/index.html` and its saved `digs/` (or showing the one-line `orca` / `orca-dig` command if none exist yet).

### 3. Data Schema & Skeleton Updates

Extend `#sim-data` JSON cleanly (backwards-compatible with existing tests & `node --check` validation):
- `triggers[]`: mock UI buttons or API/event trigger presets mapped to `flowId` + initial payload.
- `edges[].transport`: explicit enum (`http`, `graphql`, `sqs`, `sns`, `nats`, `sse`, `s3`, `grpc`, `internal`) + `channel` (route/queue/topic name), `timeout`, `retries`.
- `infra`: optional `{ resources[], sliders[], limits[] }` powering Layer 3 stress gauges.
- `nodes[].microSim`: optional relative path or `orca <target>` command for Macro ↔ Micro zoom links.

## Files to change

1. `templates/skills/orca-pod/page-skeleton.html`, `templates/skills/orca-pod/SKILL.md`, `templates/skills/orca-pod/status.sh` — 3-layer UI (Action + Trigger, Sequence Comms Waterfall + Transport Filters, Infra Stress Sliders + Chaos), Focus Mode, Deep-Dive Library shelf, Macro→Micro zoom links, and `digs/*.html` staleness count (`N commits behind`).
2. `templates/skills/orca/page-skeleton.html`, `templates/skills/orca/SKILL.md`, `templates/skills/orca/status.sh` — matching 3-layer UI, Deep-Dive Library shelf, Back-to-Pod breadcrumb, and `digs/*.html` staleness count (`N commits behind`).
3. `templates/skills/orca-dig/SKILL.md` & `templates/skills/orca-dig/page-skeleton.html` — new on-request skill for natural-language deep-dive micro-simulations (visual + icons + concrete examples + per-pane **"⚡ Special Cases & Exceptions"** footer), auto-linking into repo `orca` or workspace `orca-pod`, plus `orca-dig sync <slug>` and `source_paths`/`source_commit` tracking.
4. `doctor.sh`, `templates/skills/docs-sync/SKILL.md`, `templates/skills/wrap-up/SKILL.md` — surface stale `orca-dig` pages as *"N commits behind"* with an optional refresh prompt (never auto-rewriting).
5. `tests/run.sh` — validate `orca`, `orca-pod`, and `orca-dig` skeletons (`triggers`, `transport`, `infra`, `microSim`, `exceptions`, valid JSON, `node --check`, self-contained) and `status.sh` / `doctor --stale` commit-behind reporting for `digs/*.html`.
6. `VERSION`, `CHANGELOG.md`, `README.md`, `AGENTS.md`, `guide/build.py`, `sh install.sh .`.

## Verification

```bash
sh tests/run.sh
sh .agents/kit/check.sh
python3 guide/build.py
```

Then regenerate `/Users/ishu/Projects/adk-fileai-workspace/.agent-workspace/orca/index.html` and one micro-sim (e.g., `captain-capybara` `orion`) to verify visual clarity and responsiveness end-to-end.
