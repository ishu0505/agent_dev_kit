# Plan: T-018 — Orca & Orca-Pod Visual Engine v2 (Orthogonal Routing, Visual Sequence Comms, Drop Infra/Stress)

Todo: `T-018` in `TODO.agentk.md`

## Goal

Replace the cluttered center-to-center swimlane renderer in `orca` and `orca-pod` with a clean, ByteByteGo / C4-Dynamic-inspired **3-tab visual engine**:

1. **Drop `Infra & Stress` tab** (keep scaling/capacity reviews strictly in `arch-emulator`).
2. **Tab 1 — `▶ Action & Flow` (Desktop-First Full-Bleed Canvas + Orthogonal Routing + Distinct Flow Sub-Tabs)**:
   - **1-line Mental Model / Metaphor banner** at the top (inspired by `codebase-to-course`) so the architecture clicks in 3 seconds.
   - **Desktop-first full-width layout** (`width: 100%; max-width: none`): spacious scrollable 2D viewport (`height: 68vh; min-height: 540px; overflow: auto`) rendering the SVG at **1:1 crisp pixel dimensions** (scrollable sideways & down, never squeezed into a narrow box) with **Drag-to-Pan**, a **floating in-canvas Zoom bar** (`− | 100% | + | Fit` + `Ctrl`/`Cmd`+wheel zoom, `50%–180%`), a **🔎 Quick Search box** (`tldr-skill`), and a **◧ Hide/Show Inspector** toggle to expand the diagram to 100% monitor width.
   - **Hover-Neighbor Spotlight** (`LikeC4`): hovering any block dims unrelated nodes/edges and highlights only its direct inbound/outbound connections.
   - **Click any block OR any arrow → Right Inspector Pane updates live** (`walkthrough` + `chalk-talk` + `Encore Flow`):
     - **Click a block (service, worker, queue, DB, S3)**: shows its summary, repo/kind, linked source file (`path/file.py:line` + clickable `codeHref`), **5–12 line real `codeSnippet`**, inbound/outbound connections, and **"🔍 Zoom / `/orca-dig`"** shortcut.
     - **Click an arrow (or its pill)**: shows its transport badge, channel/queue/route, timeout/retries, exact JSON payload, **call-site `codeSnippet`**, provider/consumer `file:line` proof, and `⚠️ Contract Mismatch` notes (with a one-click *"← Back to active step"* toggle).
   - Separate flow sub-tabs across the top (one tab per flow + 🦡 Honey Badger chaos toggles).
   - **Orthogonal 90° border-port routing** (never center-to-center): adjacent links use dedicated corridors between tiers/columns; skip-node & return links arc in top/bottom/outer-gutter channels so arrows never slice through boxes.
   - **True Focus Mode**: hides inactive edges & labels completely (not muddy dimmed lines), showing boxed halo labels on the active step.
   - **Workspace (`orca-pod`)**: Left-to-Right repo columns (`web` → `backend` → `ai-worker`) for natural left-to-right traffic flow.
   - **Repo (`orca`)**: spacious top-to-bottom tiers with wide corridors + pan/zoom (`− / Fit / +`).
   - **Dual Legends**:
     - Distinct **Transport Colors**: `🌐 HTTP/GraphQL` (blue solid), `📬 SQS` (amber dashed), `📣 SNS` (orange dashed), `⚡ NATS/SSE` (purple dotted), `🪣 S3` (teal dashed), `🗄️ DB` (indigo solid).
     - Distinct **Component Silhouettes**: UI/Client, Service/API, Worker/Lambda, Queue/Broker (pill with message bars), Object Storage (rounded bucket), Database (cylinder).
3. **Tab 2 — `📡 Comms & Wire` (Visual SVG Lifeline Sequence Diagram)**:
   - Renders real vertical lifelines per repo (in `orca-pod`) or service/tier (in `orca`) inside the same scrollable 2D viewport with its own **floating in-canvas Zoom bar** (`− | 100% | + | Fit`), numbered color-coded horizontal arrows (`solid` = sync, `dashed` = async), and transport filter pills (`All | HTTP | SQS | SNS | NATS | S3 | DB`).
   - Clicking any arrow (or actor box) opens the right-hand Wire Inspector with exact channel/queue/route, timeout, retries, payload JSON, linked source files (`path/file.py:line`), and `⚠️ Contract Mismatch` status.
4. **Tab 3 — `📚 Library, Contracts & Quiz`**:
   - **Workspace (`orca-pod`)**: **🐋 Repo Simulators** shelf (links to each repo's `learning_docs/orca/index.html` when built, or shows the `orca` command to build it), **🔬 Deep-Dive Library** (`digs/*.html`), verified **Cross-Repo Contracts** table, and **🎯 Quiz**.
   - **Repo (`orca`)**: **🔬 Deep-Dive Library** (`digs/*.html`) and **🎯 Quiz**.
5. **`orca-dig` Interactive Input Toy** (inspired by Nicky Case & Red Blob Games):
   - Support optional 1–2 tiny interactive input controls (e.g., page-count slider, edge-case toggle) that live-recompute visual tiles and automatically highlight triggered **⚡ Special Cases & Exceptions** alongside the real code snippet.

## Files to change (when approved)

1. `templates/skills/orca-pod/page-skeleton.html` & `templates/skills/orca-pod/SKILL.md`
2. `templates/skills/orca/page-skeleton.html` & `templates/skills/orca/SKILL.md`
3. `templates/skills/orca-dig/page-skeleton.html` & `templates/skills/orca-dig/SKILL.md`
4. `tests/run.sh`, `VERSION`, `CHANGELOG.md`, `guide/build.py`, `sh install.sh .`
