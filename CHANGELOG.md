# Changelog

Each entry says what changed and what a repo must do when it upgrades
(`agent-kit upgrade`). Versions follow `VERSION`.

## 0.27.0

- **`/chat-style flight`**: replies that teach, in simple English (about 80% of
  ASD-STE100): answer first, terms explained, an example, steps in order, no
  quiz. The rules are in `chat-style-flight.agentk.md`. Set it for one chat, or
  with `CHAT_STYLE="flight"` for a repo or workspace.
- **Changed: `/chat-style` with no argument** asks which style to use. Before,
  it turned on `direct`. Type `/chat-style direct` for the old behavior.
- **`write-doc` skill (new)**: writes or improves a document by
  `writing-style.agentk.md`. It changes one of the repo's own docs only when you
  name the file and approve the change.
- **Fixed: a workspace upgrade no longer replaces your own skill** when it has
  the same name as a kit skill. The kit now records what it installs at the
  workspace root (`.agent-workspace/kit/skills.sum`), keeps what you wrote or
  edited, and says so. On the first upgrade it saves older copies in
  `.agent-workspace/replaced-skills/`. A stopped upgrade can be run again.
- **Fixed: a chat keeps its style while you use it.** The kit forgot it 7 days
  after the last switch, even in a chat you used every day.
- **Fixed: `/chat-style` binds to the right tab** in Claude Code when
  `SESSION_BANNER` is `"off"` or `"first"` and two tabs share a worktree.
- **Fixed: `--meta` workspaces upgrade both kit copies** (the repo's and the
  workspace's), so their hooks always agree on the chat style.
- **Your map:** upgrades never change it. If its `## Docs` rules say to edit
  other Markdown files only through `repo-md-sync`, add: "or `write-doc` when I
  name the file and approve the change".
- Upgrade with `agent-kit upgrade`. Before you set `CHAT_STYLE="flight"` for a
  workspace, upgrade its repos too: an older kit reads `flight` as `native`.

## 0.26.10

- **`/chat-style direct` now asks for easy language**: common words, sentences
  of about 20 words with one idea each, a short explanation of a technical term
  on first use, and one word per meaning. The rule is in `chat-style.agentk.md`
  and in the reminder sent with each prompt. `native` replies do not change.
- **Session start with `CHAT_STYLE="direct"`** names the style file to read
  instead of printing it. The full text took the output over the 10,000
  characters Claude Code accepts from a hook, so the coding standard could be
  cut too. The reminder sent with each prompt also names the file.
- Upgrade with `agent-kit upgrade`; nothing else to do.

## 0.26.9

Fixes for side effects of 0.26.7 and 0.26.8:

- **Config values:** a missing quote (`MAPS="beside`) is read as before 0.26.8;
  in 0.26.8 an upgrade could turn a team repo into own mode, or `SHARE="none`
  into a shared setup. A `#` inside a word (`release#2`) stays. Any other
  malformed line keeps the default, `check.sh` names it with its fix, and
  `install.sh` stops when it cannot read `MAPS` or `SHARE`.
- **Prompt hook:** a long pasted prompt no longer stalls it (a 240 KB prompt
  took 6 to 12 seconds), and `SESSION_BANNER="off"` or `"first"` prints
  nothing per prompt again while the chat style is native.
- **`/chat-style`** works in a `--meta` workspace opened through a linked path.
- **"used" line (`turn-state.sh`):** maps and repos are recognised through
  linked paths, Windows paths and zero-copy linked repos.
- **`pod-add`** finds a team repo's kit map when `.claude/skills` is a copy.
- Not listed in 0.26.8: config files accept a `# comment` after a value;
  `install.sh` runs `wire.sh` in own mode and adds `/AGENTS.override.md` and
  `/.cursor/rules/agent-kit.mdc` to the kit block in `.gitignore`.
- Upgrade with `agent-kit upgrade`, then commit the `.gitignore` change if one
  appears. If you upgraded to 0.26.8 with a missing quote in `MAPS` or `SHARE`,
  check both values in `.agents/agent-kit.conf` first.

## 0.26.8

- **Three-level `CHAT_STYLE` (`session > repo > workspace`, default `"native"`)**:
  - `templates/kit/chat-style.agentk.md` + `templates/kit/chat-style.sh`: opt-in
    `"direct"` reply style (answer on line 1, 1-line multi-step state, max 5
    visible items per group with teaching-skill exemptions, single
    `"Separately:"` bundle for turn-1 housekeeping, and evidence-guarded error
    reporting) alongside `"native"` default replies.
  - Set `CHAT_STYLE="direct"` or `"native"` at workspace level
    (`.agent-workspace/workspace.conf`) or repo level
    (`.agents/agent-kit.conf`; empty `""` inherits the parent workspace), or
    toggle a single chat session without touching config or other open
    sessions via the new on-request **`chat-style`** skill
    (`/chat-style direct|native|reset|status`, isolated by hook `session_id` /
    `conversationId`).
  - `check.sh` validates `CHAT_STYLE` values; `wire.sh` includes direct chat
    rules in local `.cursor/rules/agent-kit.mdc` when configured.
- Upgrade existing repos and workspaces with `agent-kit upgrade` (or
  `sh upgrade.sh repo <repo-root>` / `sh upgrade.sh workspace <ws-root>`).

## 0.26.7

- **Compact workspace banner (`ws-hook.sh`)**: includes `workspace: <name>`,
  `level: workspace`, total repo count, and at most the top 3 repos + `+<N>`
  instead of listing every repo in the workspace.
- **Programmatic per-turn receipt tracker (`turn-state.sh`)**: hooks record
  ground-truth facts per turn into local state (never committed) — coding
  standard injection (`injected`/`off`), tools and MCPs called, full relative
  maps and skills opened, shell checks/tests run, and (in workspace mode) only
  the repos touched during that turn. Antigravity `PreInvocation` feeds the
  exact programmatic receipt into the footer ask; `Stop` resets per-turn
  counters.
- **Default-branch tracking for learning docs (`learning-docs`, `learning-doc.md`, `stale.sh`)**:
  learning docs now record `source_branch` (always from the repo's default
  `BASE_BRANCH`, e.g., `main` or `dev`, never unmerged feature-branch code),
  and `stale.sh` flags any learning doc whose `source_branch` differs from
  `BASE_BRANCH`.
- Upgrade with `agent-kit upgrade` (or `sh upgrade.sh workspace <ws-root>`).

## 0.26.6

- Skip `study_docs/` in default `SKIP_DIRS`, `load_conf`, and `docs_reminder.py`
  so local beside-mode personal study notes (`study_docs/*.agentk.md`) are never
  surfaced as unmapped folders, kit docs, or stale candidates in new or
  already-installed repositories.
- Two new on-request-only thinking skills (`disable-model-invocation: true`):
  - **`reframe`**: disambiguates a fuzzy problem, teaches 8–12 ranked expert
    terms with verified links, borrows analogies from neighboring fields (and
    where they break), and rewrites your description.
  - **`sharpen`**: makes a prompt deeper (not bigger) by naming what a top
    pro would do, rawest source material, methods/tools, and external proof,
    then rewrites your prompt without executing the task.
- Upgrades to existing on-request rigor skills:
  - **`blast-radius`**: adds the 5-step certainty ladder (1. said so → 5.
    reproduced in app), a **Cleared** section, and checking pinned
    third-party library source/patches.
  - **`correct`**: adds the "happened twice" mistake-class threshold,
    ratchet checks for common legacy patterns (fail only on net-new
    occurrences), and expiry dates on inline suppressions.
  - **`formal-verify`**: adds explicit `maintain` outcome tags (`in sync` /
    `updated` / `bug` / `blocked`) and Lean 4 proof-graph + axiom-audit
    guidance in `statechart`.
- Upgrade with `agent-kit upgrade` or `sh upgrade.sh repo <repo-root>`; existing
  repos using the default `SKIP_DIRS` need no manual edit (custom `SKIP_DIRS`
  overrides are respected).

## 0.26.5

- The scope-warning migration keeps tracked team settings and symlinked
  configurations intact, with instructions for merging the hook manually.
  The warning also recognizes home-directory shell destinations (`cd ~`, `cd`).
  Installed workspace scripts now delegate upgrades to the kit source before
  replacing themselves. For older installs, use the source `upgrade.sh` to
  avoid an older running workspace script overwriting itself.
- Upgrade with `agent-kit upgrade` or the explicit `upgrade.sh` command.

## 0.26.4

- Upgrade from a named kit checkout with `sh upgrade.sh repo <repo-root>` or
  `sh upgrade.sh workspace <workspace-root> [repo-alias ... | --all]`.
  The script prints the source version and target, preserves task notes and
  handoff metadata, and refuses downgrades before a workspace batch writes.
  A directly invoked source and the installed workspace's saved source take
  precedence over an ambient kit path from another checkout. Workspace upgrades
  must run from the workspace root. Session banners now
  show the physical launch root and repo branch. A non-blocking Claude/Codex
  PostToolUse hook warns about explicit destinations outside the launch scope,
  including worktree paths, and workspace-linked repos are recognized. Codex
  team-repo installations with global hooks can add the new `PostToolUse` entry
  from the Codex hook template; global and team-owned settings stay intact.
- Upgrade the kit source first, then use its `upgrade.sh` for older installs.

## 0.26.3

- Save short local task handoffs with `handoff.sh pause`, `list` and `resume`.
  Repo tasks stay in their worktree; workspace tasks can use the same format
  without a goal. The handoff skill prints the folder and resume prompt.
- Codex checks the last reported quota at Stop. Claude Code and Antigravity can
  feed their status-line quota JSON into `handoff.sh observe claude|agy`.
  At 85% used (configurable with HANDOFF_THRESHOLD), a unique active task gets
  a saved handoff. Manual pause works regardless of reported quota. Pause state
  is saved separately from task notes, so a pause cannot overwrite newer notes.
  Recovery skips invalid records and supports explicit repair. Fixed-length
  metadata filenames support long task names, and normal continuation activates
  paused tasks. Malformed quota data cannot suppress existing docs checks. The
  quota reader handles large tool output. Task filenames isolate copied task IDs,
  and explicit recovery repairs stale folder or scope ownership. Previously saved
  valid handoffs retain their resume IDs.
- Workspace discovery distinguishes separate worktrees of the same repository.

**Upgrade with `agent-kit upgrade`** (and workspace upgrade where used).
Existing task files and hooks remain compatible. To enable Claude Code or
Antigravity quota observation, compose the status-line adapter with your
existing status-line command as described in README. No global settings are
rewritten by the installer. The local HTML task view remains T-014.

## 0.26.2

- **The Stop hook no longer blocks while setup is not finished.** Until the
  root map (`AGENTS.md`, or `AGENTS.agentk.md` in a team repo) first exists
  in a worktree, a missing root map gives the user one notice per session
  and the stop goes through. Other check failures still block. Once the map
  has existed in that worktree (marker: `.git/agent-kit/setup-done`), or
  when `HEAD` has one, a missing root map blocks again. `sh
  .agents/kit/check.sh` run by hand stays strict; only the Stop hook passes
  the new `--setup-pending` option.
- **The Claude PreToolUse guard (`pre-edit.sh`) is registered only in team
  repos (`MAPS="beside"`).** It guards team files, so in other repos it only
  started a shell on every edit and Bash call. Fresh own-mode installs leave
  it out of `.claude/settings.json`. Codex and Antigravity hooks are
  unchanged.
- **`install.sh` reads a CRLF `.agents/agent-kit.conf`.** Before, a conf with
  Windows line endings was read as own mode, so a team repo's upgrade wrote
  `.gitignore`, `.gitattributes` and other own-mode files, and would now have
  removed the PreToolUse guard. The hooks already read it right.
- The setup notice also shows on a turn that blocks for another reason (for
  example an edit to a team file), instead of being lost for the session.

**Upgrade with `agent-kit upgrade`.** In an own-mode repo the installer
removes the kit's PreToolUse entry from `.claude/settings.json` (and
`.claude/settings.local.json`) when it is exactly the text the kit wrote;
your other hooks stay. If you changed that entry, merged your own hooks into
its list, or the file uses CRLF line endings, the file is left as it is and
the install says to remove the entry by hand. Team repos keep the guard in
`.claude/settings.local.json`.

## 0.26.1

- The end-to-end tests run in parallel and copy one installed fixture. Run
  `sh tests/run.sh --list` to see the available suites.
- The installer batches file checksums and preserves existing skill
  fingerprints. Run `agent-kit upgrade` as usual.

## 0.26.0

Per-repo reference branch (`BASE_BRANCH`) for both single repos and multi-repo
workspaces:

- **`BASE_BRANCH` in `.agents/agent-kit.conf`**: stores each repo's confirmed
  reference/integration branch (e.g. `main`, `dev`, `develop`) without
  overwriting on upgrade. Empty values fall back cleanly to `origin/HEAD`, then
  `main`, then `master` (`base_branch` / `base_ref` in `.agents/kit/lib.sh`).
- **Setup & upgrade suggestion with user final say** (`BOOTSTRAP.md`,
  `WORKSPACE.md`, `agent-kit`): inspects `origin/HEAD`, CI/CD branch triggers
  (`.github/workflows/*.yml`, `.gitlab-ci.yml`, `Jenkinsfile`,
  `.circleci/config.yml`), and recent merge targets (`git log --merges -n 20`),
  proposes the branch with evidence, and writes only what you confirm (in a
  workspace, proposes one table across all kit repos with unset `BASE_BRANCH`).
- **Diff-scoped scripts & skills**: `stale.sh since` (without `<ref>`) and all
  diff-based skills (`docs-sync`, `wrap-up`, `explain-diff`, `explain-d-ez`,
  `explain-d-in`, `interrogate`, `blast-radius`, `catch-up`, `force-learn`,
  `force-learn-deep`, `formal-verify`) now default to `BASE_BRANCH` instead of
  hardcoding `main`.
- **Workspace & doctor visibility**: `WORKSPACE.agentk.md` adds a `Base` column
  (marking unconfirmed repos with `(auto)`), `workspace.sh status` adds a
  `BRANCH` column, and `doctor.sh` / `doctor.sh --stale` show each repo's
  checked-out branch against its `BASE_BRANCH`.

**Upgrade with `agent-kit upgrade`** (at the workspace root or inside a repo);
confirm `BASE_BRANCH` when prompted.

## 0.25.0

Workspace-level multi-repo goals (`ws-goals`) with ICM-inspired layered
contracts and numbered stage handoff packets:

- **`GOALS.agentk.md` + `ws-goals.sh` (workspace root)**: tracks multi-repo
  goals (`G-NNN`) that fan out into per-repo `TODO.agentk.md` items (`alias#T-NNN`)
  in provider-before-consumer order, with `--inline` / `check-inline` support
  for `declined` or non-kit repos. Child statuses are read live from each
  repo's `TODO.agentk.md` so state never drifts.
- **Token-efficient stage handoffs (`.agent-workspace/goals/G-NNN-<slug>/`)**:
  `ws-goals.sh start` scaffolds a compact `GOAL.agentk.md` contract (~30–40
  lines) and `ws-goals.sh handoff` creates numbered stage receipts
  (`01_<repo>.handoff.md`) so the next repo's agent loads only the contract,
  previous handoff, and its own repo map.
- **Hook & status wiring**: `ws-hook.sh session-start` and `workspace.sh status`
  surface a 1-line active goal progress summary; `docs_reminder.py` reminds the
  agent to update the provider handoff when a `LINKS` file changes during an
  active goal.
- **Safe upgrades for existing workspaces**: `agent-kit upgrade` (or
  `sh .agent-workspace/kit/workspace.sh upgrade`) installs `ws-goals.sh`, the
  goal/handoff templates, and the `ws-goals` skill into existing workspaces and
  upgrades all kit repos inside them while preserving `GOALS.agentk.md`,
  `WORKSPACE.agentk.md`, and every repo's `beside`/`own` and `SHARE` settings.

**Upgrade with `agent-kit upgrade`** (at the workspace root or inside a repo).

## 0.24.2

Upgraded `interrogate` to match `pstack`-style isolated execution probes while
staying fast and closing real-world PR review blind spots:

- **Default isolated attacker subagent with execution access** (1 attacker by
  default, max 2 for large multi-module PRs; targeted single-file probes only,
  never full CI suites, so reviews stay fast).
- **Run-first proof**: running a tiny throwaway probe/test is required whenever
  code can be loaded locally; tracing is a fallback only when external systems
  block execution.
- **Closed 5 real PR review blind spots**: reads existing PR review threads
  first in `pr` mode; attacks the user-visible goal under subsequent/interleaved
  writes (not just the PR description); treats pre-existing code as in scope
  when the PR amplifies its harm; explicitly hunts parallel batch
  read-then-write and lockless check-then-create races; and adds a strictly
  capped **Unproven leads** (max 3) section separated from **Proven bugs**.

**Upgrade with `agent-kit upgrade`** (in repos or at a workspace root).

## 0.24.1

Formatting and overflow polish for `orca`, `orca-pod`, and `orca-dig` v2:

- **Eliminated right-inspector text overflow**: added `min-width: 0`,
  `overflow-x: hidden`, and `overflow-wrap: anywhere` on inline `code` and
  inspector panels, and moved **⚡ Special Cases & Exceptions** to a clean
  full-width drawer below the canvas so long file paths and code snippets never
  bleed past box borders.
- **Tighter desktop proportions & auto-fit zoom**: reduced oversized header,
  control strip, legend, and SVG node dimensions (`200×58` / `212×58`) with
  clean label truncation + hover tooltips, and auto-fit the initial canvas zoom
  (`65%–100%`) so the full diagram is readable on first open without clipping.

**Upgrade with `agent-kit upgrade`** (then run `orca sync` / `orca-pod sync`
to refresh existing simulators with the tighter layout).

## 0.24.0

Orca & Orca-Pod visual engine v2, interactive `orca-dig` toys, and automatic
Orca upgrade detection during workspace upgrades (`T-018`):

- **Desktop-first visual engine v2 (`engine=v2`) for `orca-pod` and `orca`**:
  - **Dropped the `Infra & Stress` tab** (scaling and capacity planning stay
    exclusively in `arch-emulator`). Both simulators now have **3 clean tabs**:
    1. **▶ 1. Action & Flow**: 1-line `💡 Mental model` banner, per-flow
       sub-tabs, 🦡 Honey Badger chaos toggle, full-bleed scrollable 2D canvas
       with **Drag-to-Pan**, floating in-canvas **Zoom** (`− | 100% | + | Fit`
       plus `Ctrl/Cmd`+wheel), **🔎 Quick Search**, **◧ Hide/Show Inspector**,
       **Dual Legends** (transport colors: HTTP/GraphQL blue, SQS amber, SNS
       orange, NATS/SSE purple, S3 teal, DB indigo + component shapes),
       orthogonal 90° border-port routing, **Hover-Neighbor Spotlight**, and
       **click ANY block or ANY arrow** to inspect its real `codeSnippet`
       (3–10 lines), `path/file:line`, JSON payload, and inbound/outbound
       links in the right inspector.
    2. **📡 2. Comms & Wire (Sequence)**: interactive color-coded **SVG
       Lifeline Sequence Diagram** with floating Zoom, Drag-to-Pan, transport
       filter pills, solid (sync) vs dashed (async) arrows, and click-to-inspect
       payload JSON + `codeSnippet`.
    3. **📚 3. Repo Simulators, Deep Dives & Quiz**: `orca-pod` shows a
       **🐋 Repo-Level Simulators** shelf linking to each repo's
       `<LEARNING_DIR>/orca/index.html`, the **🔬 Deep-Dive Library**
       (`digs/*.html`), verified Cross-Repo Contracts, and the clickable Quiz;
       repo `orca` shows the Deep-Dive Library and Quiz.
- **`orca-dig` v2 (`engine=v2`)**: adds the 1-line `💡 Mental model` banner,
  real `codeSnippet` previews alongside JSON snapshots, and an optional
  data-driven **🎮 Interactive Input Toy** (`dig.toy`: range/toggle/select
  controls that live-update visual tiles and highlight triggered
  **⚡ Special Cases & Exceptions**).
- **Automatic Orca upgrade offer in `workspace.sh upgrade` / `agent-kit upgrade`**:
  when upgrading a workspace, `workspace.sh upgrade` scans `.agent-workspace/orca/index.html`
  and each repo's `<LEARNING_DIR>/orca/index.html` for missing `engine=v2` or
  staleness and reports `Orca simulators needing upgrade/sync:`, so `agent-kit upgrade`
  can offer to run `orca-pod sync` / `orca sync` automatically.

**Upgrade with `agent-kit upgrade`** (in repos or at a workspace root — accept
the Orca upgrade offer to regenerate existing v1 simulators onto `engine=v2`).

## 0.23.0

3-layer interactive simulation world (`orca` & `orca-pod`) and the new
`orca-dig` deep-dive micro-simulation library (`T-017`):

- **3-layer `orca-pod` & `orca` simulation worlds**:
  - **Layer 1 — Action & Flow**: interactive mock UI buttons (or API/event
    triggers for backend-only repos) + **Focus active path** mode (dims
    non-participating repos/nodes to eliminate spaghetti) + **🔍 Zoom in**
    links to service micro-simulations.
  - **Layer 2 — Comms & Wire**: separated hop-by-hop sequence waterfall (zero
    crossing arrows) with color- and icon-coded transport pipes (`🌐 HTTP/GraphQL`,
    `📬 SQS/SNS`, `⚡ NATS/SSE`, `🪣 S3`), transport filter pills, and click-to-inspect
    payload JSON + `⚠️ Contract Mismatch` badges.
  - **Layer 3 — Infra & Stress** (lightweight; auto-hidden for pure libraries):
    pulls Terraform/IaC resources out of the runtime canvas into their own
    infra-to-service grid with 2–3 interactive load sliders anchored to
    **Verified config (`file:line`)** limits (explicitly labeled as estimated
    heuristics; defers deep capacity planning to `arch-emulator`).
  - **Per-pane "⚡ Special Cases & Exceptions" footer** on every layer.
- **`orca-dig`** (on request only: `/orca-dig <plain-English question>`):
  turns any specific question about a module, algorithm, or cross-repo flow
  into a fun, visual, icon-rich, example-first micro-simulation (with a
  collapsible raw JSON toggle and Special Cases & Exceptions footer), saves it
  into `<LEARNING_DIR>/orca/digs/` or `.agent-workspace/orca/digs/`, and
  auto-links it into the parent `orca` / `orca-pod` **📚 Deep-Dive Library**.
- **Non-intrusive commit-drift tracking for `orca-dig`**: `orca/status.sh`,
  `orca-pod/status.sh`, `doctor.sh --stale`, `docs-sync`, and `wrap-up` report
  how many commits behind a saved dig is (`N commit(s) behind`) and offer an
  optional refresh (`orca-dig sync <slug>`), never auto-rewriting.

**Upgrade with `agent-kit upgrade`** (in repos or at a workspace root).

## 0.22.3

Workspace-level batch commands for multi-repo lifecycle and checks (`T-016`):

- **`workspace.sh upgrade [--all | <repo>...]`** (and workspace-aware
  **`agent-kit upgrade [repo...]`**): upgrades `.agent-workspace/kit/`,
  `.agents/skills/` and `.claude/skills/`, upgrades all or named kit repos
  (preserving each repo's `beside`/`own` and `SHARE` settings and refreshing
  `wire.sh` in `beside` repos), skips `declined` repos, and lists repos
  without the kit as `waiting` without auto-installing.
- **`workspace.sh install [--maps beside|own] <repo>...`**: installs the kit
  into one or more workspace repos that do not have it yet (refuses `declined`
  repos until `undecline`d).
- **`workspace.sh check [--all | <repo>...]`** (and workspace-aware
  **`agent-kit check [repo...]`**): runs `.agents/kit/check.sh` across all or
  named kit repos and prints one pass/fail summary.
- **Explicit multi-repo / `all` skill batching**: `WORKSPACE.agentk.md` and
  `WORKSPACE.md` now support running repo skills (such as `docs-sync check`,
  `docs-sync pulled`, `catch-up`) across named repos or explicitly requested
  `all` from the workspace root with one combined summary, while still asking
  when ambiguous.

**Upgrade existing workspaces** with `agent-kit upgrade` (or
`sh <kit>/templates/workspace/workspace.sh init` once to pull the new
`workspace.sh`, then `sh .agent-workspace/kit/workspace.sh upgrade` going
forward).

## 0.22.2

Faster multi-repo routing in workspace maps (`WORKSPACE.agentk.md`):

- **Structured workspace routing map (`templates/workspace/WORKSPACE.md`)**:
  adds `## System flow` (3–6 line runtime and infra-to-app topology),
  `## Task routing` (`Goal / change type | Touch (in order) | Usually skip`),
  `## Lookalikes` (confirmed sibling-repo disambiguations), and a
  **Route first, lazy-load second** rule so agents plan which repos to touch
  and load only their `Read first` maps instead of scanning every repo.
- **Session-start routing reminder (`ws-hook.sh`)**: reminds workspace agents
  to check `Task routing` and `System flow` before reading code.
- **Upgrade hint (`workspace.sh init`)**: preserves existing
  `WORKSPACE.agentk.md` files on upgrade and prints a one-line note when an
  older workspace map is missing `## Task routing`.
- **Guided setup (`WORKSPACE.md` step 4)**: asks for optional plain-English
  hints and proposes keyword-rich roles, `System flow`, `Task routing`,
  `Lookalikes`, and `Contracts` / `LINKS` for user approval.

**Upgrade existing workspaces** with
`sh <kit>/templates/workspace/workspace.sh init`, then ask your agent in the
workspace folder to run `WORKSPACE.md` step 4 (with any plain-English hints)
to fill in `Role`, `## System flow`, `## Task routing`, `## Lookalikes`, and
`## Contracts between repos`.

## 0.22.1

- **`organize-braindump`** (on request only, `disable-model-invocation: true`):
  restates in the agent's own words what it thinks your goals are and what
  problem you are trying to solve, before writing code or diving into a plan.

**Upgrade with `agent-kit upgrade`** (or `sh <kit>/install.sh <repo>`) in
repos, and `sh <kit>/templates/workspace/workspace.sh init` in workspaces.

## 0.22.0

Workspace-level skills, prompt-driven repo routing, and a lightweight
`contract-map` skill:

- **Workspace-level skills (`workspace.sh init`)**: initializing or upgrading a
  multi-repo workspace now installs all kit skills into `.agents/skills/` at
  the workspace root (and links/copies `.claude/skills`), and copies the kit's
  standards (`explain-standard.agentk.md`, `writing-style.agentk.md`,
  `coding-standard.agentk.md`) into `.agent-workspace/kit/`. `pod-add`,
  `orca-pod`, `contract-map`, and single-repo skills now work directly from the
  workspace root without needing a repo-local copy. (In `--meta` mode when the
  workspace folder is itself a kit-managed repo, the repo's own `install.sh`
  still owns `.agents/skills/`; otherwise `--meta` keeps `.agents/skills/` and
  `.claude/skills` local via `.git/info/exclude`.)
- **Prompt-driven repo routing in workspaces**: `WORKSPACE.agentk.md` and
  `ws-hook.sh` now instruct agents to route skills from the workspace root
  using the repo aliases in `WORKSPACE.agentk.md` from explicit arguments or
  natural-language hints (one repo, several repos in turn, or cross-repo),
  asking when ambiguous instead of broadcasting across every linked repo.
- **`contract-map`** (on request only: `/contract-map`, `$contract-map`, or
  `draw-contract`): lightweight, read-only Markdown + Mermaid contract and
  data-shape diagrammer for one repo or across multiple workspace/pod repos.
  Draws the handoff diagram, prints exact typed request/response/event shapes
  cited to `repo/file:line`, and checks provider vs. consumer fields/timeouts
  for `⚠️ mismatch` without building a full `orca-pod` HTML simulator.

**Upgrade with `agent-kit upgrade`** (or `sh <kit>/install.sh <repo>`) in
repos, and run `sh <kit>/templates/workspace/workspace.sh init` in existing
multi-repo workspaces to install `.agents/skills/` and `.claude/skills` at the
workspace root.

## 0.21.0

Live flow/diff simulators (`orca`, `orca-pod`, upgraded `explain-d-in`) with
**🦡 Honey Badger Mode** fault switches, plus zero-copy multi-repo pod mounting
(`pod-add`):

- **`orca`** (replaces `interactive-docs`): compresses a repository's
  `learning_docs/*.agentk.md` (or `AGENTS.md` + code when no learning docs
  exist yet) into **one** self-contained, tabbed HTML simulator
  (`<LEARNING_DIR>/orca/index.html`) driven by `<script type="application/json" id="sim-data">`:
  auto-laid-out swimlanes, animated SVG packets (`sync`, `async`, and `stream`),
  anchored fact & gotcha bubbles, live mutating JSON/state diffs, "Predict
  Next!" checkpoints, **🦡 Honey Badger Mode** failure switches, and a
  clickable quiz. `orca/status.sh` checks every compressed doc's `source_commit`.
- **`pod-add`** (`pod-add`, `pod-drop`, `pod-open`) and zero-copy `REPOS` in
  `workspace.sh`: `workspace.sh add <local-path>...` now defaults to `--link`
  instead of `--worktree`, keeping repositories once in their canonical folders
  with zero copy/branch drift across overlapping workspaces. Automatically
  syncs `permissions.additionalDirectories` in `.claude/settings.local.json`,
  generates `<workspace>.code-workspace` for Cursor/VS Code/Antigravity IDE,
  wires Antigravity workspace hooks (`.agents/hooks.json`), and adds
  `workspace.sh open <claude|codex|agy|cursor>` (`--add-dir` pre-filled). Also
  works inside a standalone repo via `.git/agent-kit/pod-repos`.
- **`orca-pod`**: connects 2+ repositories (`frontend`, `backend`,
  `ai-backend`, `infra`, etc.) from a workspace, `pod-add` mounts, or explicit
  sibling paths into one multi-repo swimlane simulation
  (`.agent-workspace/orca/index.html` or `~/.agent-kit/orca/`), animating
  cross-repo HTTP, queue, and SSE token streams and pinning
  `⚠️ Contract Mismatch` bubbles where schemas, routes, env vars, or infra
  timeouts disagree.
- **`explain-d-in` ("Diff in Action")**: upgrades PR/diff pages with a live
  **Before vs. After** flow simulator (`+ NEW`, `~ CHANGED`, `- REMOVED` graph
  badges, side-by-side output comparison, 🦡 Honey Badger pre-fix bug switches,
  and bidirectional Step <-> Code Hunk replay links).

All new skills (`orca`, `orca-pod`, `pod-add`) run **only when you name them**
(`wrap-up` and `docs-sync` ask to run `orca sync` only when an existing
`<LEARNING_DIR>/orca/index.html` is stale).

**Upgrade with `agent-kit upgrade`** (or `sh <kit>/install.sh <repo>`):
installs `orca`, `orca-pod`, `pod-add`, and the upgraded `explain-d-in`, and
retires unedited `.agents/skills/interactive-docs` automatically (customized
copies are kept). To upgrade a multi-repo workspace, run
`sh <kit>/templates/workspace/workspace.sh init` in the workspace folder. If a
repo had old `<LEARNING_DIR>/interactive_l_docs/*.html` pages, run `/orca` once
to build `<LEARNING_DIR>/orca/index.html`, then delete `interactive_l_docs/` if
you no longer want the old per-doc pages.

## 0.20.0

Two on-request design and refactoring skills (language-agnostic: Python,
C++, Rust, Go, TypeScript/JS, and more):

- **`architect`**: settles data structures, state ownership, types,
  signatures, and module boundaries before writing non-trivial code by
  sketching two genuinely different designs and recommending the simplest
  one with minimum caller load.
- **`refactor`**: behavior-preserving structural refactoring aligned with
  `.agents/kit/coding-standard.agentk.md` (repo `## Code style` wins on
  conflict): pins current behavior with characterization/equivalence tests
  first, lists dead code and legacy APIs with proof of zero live callers
  (checking `Hidden links` and workspace maps) and waits for your explicit
  approval before deleting anything, migrates callers in small green steps,
  and verifies equivalence and lower reader load.

Both run **only when you name them** (`/architect`, `/refactor`, or
`$architect`, `$refactor` in Codex).

**Upgrade with `agent-kit upgrade`** (or `sh <kit>/install.sh <repo>`):
installs `architect` and `refactor` into `.agents/skills/` and links them
for every agent. No config changes are needed.

## 0.19.1

Two refinements to `0.19.0`:

- **Concise docstrings & strict comment keep-list** (in
  `coding-standard.agentk.md` and `writing-style.agentk.md`): default to
  one-line docstrings on public APIs, skip docstrings on small self-evident
  private helpers, omit redundant `Args:`/`Returns:`/`Raises:` blocks when
  names and types already say it, never list caller-specific values in
  generic helpers, and keep inline comments only for external gotchas,
  non-obvious *why* invariants, issue/RFC links, or legal headers.
- **PR links & "worth verifying?" gate in `formal-verify`:** accepts
  `pr <n|url>` and `since <ref>` directly, routes covered-file diffs to
  `maintain`, and tells you plainly when unit tests or property-based
  testing (PBT) are a better fit than TLA+/SMT/Lean.

**Upgrade with `agent-kit upgrade`** (or `sh <kit>/install.sh <repo>`):
updates `coding-standard.agentk.md`, `writing-style.agentk.md`, and
`formal-verify`. No config changes are needed.

## 0.19.0

Production-rigor and anti-slop upgrades (language-agnostic: Python, C++,
Rust, Go, TypeScript/JS, and more):

- **Tighter coding & writing standards:**
  - `.agents/kit/coding-standard.agentk.md` now enforces subtracting dead
    weight first, fixing root causes (never band-aid guards), boundary
    parsing and idempotency, no comment slop, proving work against real
    runs, attacking the premise after two failed fixes, behavior-driven
    tests, TDD for bug fixes, and property-based testing (PBT) for core
    invariants.
  - `.agents/kit/writing-style.agentk.md` adds a **No AI slop** section
    cutting filler openers, hype adjectives, and redundant restatements.
- **Benchmark vetting in `arch-emulator`:** `checklist.agentk.md` and
  `SKILL.md` now vet measured speedups, regressions, and load numbers
  (bottleneck, apples-to-apples setup, repeat runs + p50/p95/p99, error
  rates under load, and end-to-end relevance).
- **Four new on-request-only engineering skills** (run only when you name
  them):
  - **`interrogate`**: adversarial diff/PR review that actively tries to
    break a change and reports only findings proven by a run, failing test,
    or exact trace.
  - **`blast-radius`**: maps direct and hidden dependents (reading
    `AGENTS.md` maps, `Hidden links`, and workspace maps) and proves safety
    by running code instead of asserting it.
  - **`formal-verify`** (`create`, `maintain`, `statechart`): formal
    verification using TLA+ (concurrency/ordering), SMT/code verifiers
    (Kani, CBMC, Z3), or Lean 4 (unbounded proofs), with `sync_commit`
    drift tracking and plain-English Mermaid statecharts.
  - **`correct`**: pushes recurring mistakes up the enforcement ladder
    (architecture → types/compiler → lint/CI → tests → docs last) instead
    of piling prose rules into `AGENTS.md`.

**Upgrade with `agent-kit upgrade`** (or `sh <kit>/install.sh <repo>`):
updates the coding/writing standards, `arch-emulator`, and installs the
four new skills into `.agents/skills/`. No config changes are needed.

## 0.18.0

Two on-request mastery skills:

- **`force-learn`** acts as an incremental teacher for a PR, diff, feature,
  bug, file, learning doc, concept, or the current session. It tracks a
  running checklist in `.agents/work/learn-<slug>.agentk.md` (gitignored),
  references the repo's learning docs and maps for big-picture gaps, and
  verifies each stage with open-ended or multiple-choice quizzes before
  moving on.
- **`force-learn-deep`** runs the same incremental mastery loop with **no
  multiple-choice questions**: you explain each piece in your own words, the
  agent pinpoints gaps and missed edge cases (linking code and learning
  docs), and re-tests until every checklist item is solid.

Both run **only when you name them** (`/force-learn`, `/force-learn-deep`,
or `$force-learn`, `$force-learn-deep` in Codex).

**Upgrade with `agent-kit upgrade`** (or `sh <kit>/install.sh <repo>`): both
skills are installed into `.agents/skills/` and linked for every agent. No
config changes are needed.

## 0.17.0

Project decisions go in `DECISIONS.agentk.md`. Record lasting reasons for
kit setup choices under **Setup decisions** in the command card. Active
kit settings live in `.agents/agent-kit.conf`.

The `portfolio-update` skill lets `wrap-up` offer an update to an existing
portfolio entry. Set the site checkout and entry ID in local Git config
for each project you want to opt in. Site edits require approval.

**Upgrade with `agent-kit upgrade`.** The agent offers to move existing
kit-only entries to the card in your repo's share mode. Approve the entries
you want moved. Each move keeps the original ID and a link at the old
location. Decision moves are part of the guided upgrade.

## 0.16.0 — 2026-11-15

Three changes that make agents work better.

- **Team files are guarded before the edit, not after.** In a team repo
  (`MAPS="beside"`) a new PreToolUse hook, `.agents/kit/pre-edit.sh`,
  refuses any agent edit or shell write (`>`, `tee`, `rm`, `mv`, `sed -i`,
  `cp` onto it, ...) to a git-tracked `AGENTS.md`, `CLAUDE.md` or
  `GEMINI.md`, and tells the agent to use `AGENTS.agentk.md`. Reads pass.
  Claude, Codex (`apply_patch` and shell) and Antigravity
  (`write_to_file`, `replace_file_content`, `run_command`, ...) are all
  covered. The Stop-hook warning stays for agents without the hook.
  Upgrade: the setup notes which files lack it. Team repos: merge the
  `PreToolUse` entry from `templates/config/claude-settings.json` into
  `.claude/settings.local.json`, and from `codex-hooks.json` into
  `~/.codex/hooks.json`. Every repo: merge the `PreToolUse` entry of
  `templates/config/agy-hooks.json` into `.agents/hooks.json`. Own-mode
  repos may merge it too; it does nothing there.
- **`wrap-up` runs the code.** Step 1 now runs `check.sh --run-commands`,
  so the `## Run` and `## Check` blocks (build, tests) of the maps in
  `RUN_COMMANDS_MAPS` run before the agent says "done". With
  `RUN_COMMANDS_MAPS` empty, `check.sh --run-commands` says so (a note,
  not a failure) and `wrap-up` offers to set it. Upgrade: set
  `RUN_COMMANDS_MAPS` in `.agents/agent-kit.conf` to the maps with quick
  commands.
- **`agent-kit doctor --stale [folder]`**: one repo, a workspace or any
  folder of repos; per repo, the docs behind their code (`stale.sh`) and
  the stale or missing interactive pages. No agent runs, so no tokens.
  Nothing to do on upgrade.

## 0.15.1 — 2026-11-15

Two fixes.

- **Worktrees no longer share the stale learning-doc list.** The Stop hook's
  `stale-learning` list and its per-session `state/` now live in each
  worktree's own git folder (`git rev-parse --git-dir`), not the shared one,
  so one worktree's wrap-up no longer clears another's list. The catch-up
  queue, the pulled-commit marks and the session log stay shared: they mean
  the same in every worktree. A normal checkout sees no change.
- **`SELF_EMAILS`**: list the other emails you commit with, separated by
  spaces, in `.agents/agent-kit.conf`, and `pulled.sh` stops reporting
  those commits as other people's work. Case does not matter.
- **Map limits raised**: top-level maps 70 → 80 lines (`TOP_MAP_MAX`), unit
  maps 40 → 50 (`UNIT_MAP_MAX`).
- **Limits are settings, in one "Limits" section of `agent-kit.conf`**:
  `TOP_MAP_MAX`, `UNIT_MAP_MAX`, and three that were fixed in the scripts:
  `PULLED_MAX_COMMITS` (500), `SESSIONS_LOG_MAX_LINES` (200) and
  `INVENTORY_OLD_DAYS` (180). `check.sh` fails, with its fix, when one is
  not a whole number.
- **Coding standard**: no dense one-liners that hide a loop or several
  checks in one `return`; functions are about 5–40 lines of executable body,
  and docstring, comment and blank lines do not count; look in the parent
  and shared helper folders before writing a helper; docstrings are a
  summary plus inputs, output, errors and the why.

**What an upgrading repo must do:** run `agent-kit upgrade`. Optionally add
`SELF_EMAILS="..."` to `.agents/agent-kit.conf` (repo-owned, so the upgrade
does not add it), and change `TOP_MAP_MAX=70` to `80` and `UNIT_MAP_MAX=40` to
`50` there to get the new limits (the upgrade keeps your value). To change the new limits, copy
the "Limits" section from `templates/config/agent-kit.conf`; without it the
defaults apply. No hook changes.

## 0.15.0 — 2026-11-10

The agent-kit line now starts **every** reply, not just the first, and every
reply ends with a line that says what the agent used for that prompt:
`agent-kit used: maps ... · skills ... · tools Read ×3, Bash ×2`. A
per-prompt hook repeats the ask, so it does not fade in a long chat, and no
one has to type `/use-adkit`.

**What an upgrading repo must do:** run `agent-kit upgrade`, then merge the
hooks it names (the upgrade prints a NOTE for each file that exists):

- `.claude/settings.json` (team repo: `.claude/settings.local.json`) and
  `.codex/hooks.json`: the new `UserPromptSubmit` hook
  (`sessions.sh turn <agent>`).
- `.agents/hooks.json`: the new `PreInvocation` entry (Antigravity has no
  per-prompt event; it fires before each model call and adds a short
  ephemeral message).
- Gemini CLI: `.gemini/settings.json` gets a `BeforeAgent` hook (created when
  the file is missing; in a team repo, merge it into `~/.gemini/settings.json`
  instead).
- The root map (`AGENTS.md`, or `AGENTS.agentk.md` in a team repo): replace
  the "Start your first reply" sentence with the "Start every reply" one from
  the map template. Cursor has no per-prompt hook that can add context, so it
  reads the ask there (team repos: the local Cursor rule is rewritten for you).
- Workspaces: merge the `UserPromptSubmit` hook from the workspace hook files
  into the workspace's `.claude/settings.json` and `.codex/hooks.json`.

Details:
- **`SESSION_BANNER`** (`.agents/agent-kit.conf`, `workspace.conf`):
  `"every"` (the new default; the older `"on"` means the same), `"first"`
  (the 0.14 behavior: the first reply only) or `"off"`.
- **`sessions.sh turn <agent> [--json]`**: the per-prompt ask; `--json` for
  Gemini. `agy-hook.sh turn` and `ws-hook.sh turn` wrap it for Antigravity
  and workspaces.
- The tool counts in the "used" line are the agent's own report, not a
  measured count.
- `check.sh`, `inventory.sh` and `sessions.sh report` know
  `.gemini/settings.json`; `SHARE="none"` keeps it local when it holds the
  kit's hook.

## 0.14.1 — 2026-11-10

A new skill, `use-adkit`, loads the kit's context into a chat by hand:
`/use-adkit` (Codex: `$use-adkit`) before or inside a prompt.

**What an upgrading repo must do:** run `agent-kit upgrade`. Nothing else.

- **`use-adkit`** (kit-owned): runs the session start by hand
  (`session-start.sh --load`, which keeps the Stop hook's baseline), reads
  the root map (the team's `AGENTS.md` first in a team repo) and the maps on
  the path to the files the prompt names, says the session line, then goes
  on with the prompt. Use it when a first reply has no "agent-kit" line.
  Cursor finds it in `.claude/skills/`, which the kit already links.
- **Session log**: `AGENT_KIT_AGENT` names the agent, so Cursor sessions
  started with `use-adkit` are logged; `sessions.sh report` and `doctor`
  show them.

## 0.14.0 — 2026-11-10

A new skill, `repo-md-sync`, updates the repo's own Markdown files
(`README.md`, `CONTRIBUTING.md`, `docs/*.md`: the ones people wrote) to
match the code, but only the files the user picks and only the lines the
user approves. And you can now see that the kit is in use: the agent's
first reply names the kit version, the level (repo, workspace or both) and
the maps; every session start is logged; `agent-kit doctor` reports each
repo and agent in a folder.

**What an upgrading repo must do:** run `agent-kit upgrade`. The agent then
offers to add the session-line sentence (under "Where things are" in
`templates/docs/AGENTS.root.md`, or `AGENTS.beside.md`) to the root map:
agents without kit hooks, such as Cursor, read it only there. Claude, Codex
and Antigravity get the line from the session start without it. To turn
the line off, set `SESSION_BANNER="off"` in `.agents/agent-kit.conf`. The
"Docs" line of an older root map may keep "never edit it".

- **Session line**: the session start (`sessions.sh banner`) asks the agent
  to begin its first reply with "agent-kit 0.14.0 · level: repo · map:
  AGENTS.md (via CLAUDE.md)", once, and later "agent-kit: now also using
  <path>" when it first reads another folder's map. The level is `repo`,
  `repo + workspace` (Claude inside a repo of a workspace: it loads the
  workspace `CLAUDE.md` too), `repo (workspace map ... read when a change
  crosses repos)` (the other agents there), or `workspace` (an agent started
  in the workspace folder: one line for the workspace, with each repo's kit
  version). `SESSION_BANNER="off"` (repo config or `workspace.conf`) stops
  it.
- **Session log** (`sessions.sh`, kit-owned): each session start adds a line
  to `.git/agent-kit/sessions.log` (time, agent, kit version, branch,
  level); it stays on this computer. `sessions.sh report` shows each agent's
  wiring and last session; `agent-kit status` includes it.
- **Cursor in a team repo**: the local `.cursor/rules/agent-kit.mdc`
  (written by `wire.sh`, never committed) now loads the root map with
  `@AGENTS.agentk.md` and asks for the session line with the repo name, so
  in a multi-repo Cursor window each repo says it is loaded. The session
  line names the repo everywhere (`repo: <folder>`).
- **`agent-kit doctor [folder]`** (`doctor.sh` in the kit): for a repo, a
  workspace or any folder of repos (a Cursor workspace), lists each repo's
  kit version or "no kit", its level, and per agent the wiring and last
  session. Cursor has no kit hooks, so it is never logged: its sign is the
  first-reply line.

- **`repo-md-sync`** (kit-owned, on request only): `list.sh` lists the
  people's Markdown files with the date each was last updated and how many
  other files changed in its scope since. Kit docs (`.agentk.md`), the agent
  files (`AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, `SKILL.md`), `.agents/`,
  `.claude/` and `LEARNING_DIR` are left out. The user picks files, then
  approves each file's edits. It keeps the file's voice and format and never
  commits. In a team repo, the edits go to the team in the user's pull
  request.
- **It never starts on its own**: only when the user names it or asks to
  update those docs. `docs-sync` still only reports drift in the people's
  docs and names the skill in one line; `wrap-up` and `catch-up` never
  start it.
- **Maps and writing style**: the people's Markdown is edited only through
  `repo-md-sync`, when the user starts it.

## 0.13.1 — 2026-11-09

`wrap-up` and `docs-sync` now ask whether to sync the interactive learning
pages when they no longer match their learning docs.

**What an upgrading repo must do:** run `agent-kit upgrade`. Nothing else;
in a root map from an older kit, "only when the user names them" for
`interactive-docs` may stay as it is.

- **`wrap-up`** (step 3) and **`docs-sync`** (new step 5a): when
  `<LEARNING_DIR>/interactive_l_docs/` has pages, they run
  `interactive-docs/status.sh` and, if pages are stale, missing or
  orphaned, ask once: "Sync them now?" On yes, `interactive-docs sync`
  runs. A repo with no pages is never asked.
- **`interactive-docs`**: may run after that yes, not only when named.

## 0.13.0 — 2026-11-09

Antigravity (the agy CLI, the IDE and the app) gets the same session start
and Stop hook as Claude Code and Codex.

**What an upgrading repo must do:** run `agent-kit upgrade` (or
`sh <agent_dev_kit>/install.sh .`). It creates `.agents/hooks.json`, the
workspace hook file Antigravity reads. If the repo already has one, the
install keeps it and says to merge the `"agent-kit"` entry from
`templates/config/agy-hooks.json`. Restart Antigravity, or start a new
conversation, so it loads the hooks; `/hooks` in agy shows them.

- **`agy-hook.sh`** (kit-owned): turns Antigravity's hook events into the
  kit's own. At session start it returns the kit's lines (queue, pulled
  commits, todo count, the coding standard) as one system message. At a stop
  it runs the Stop hook and answers `{"decision": "continue", "reason": ...}`
  when checks fail or the docs step is due. Antigravity has no
  `stop_hook_active`, so the kit lets the stop right after a "continue"
  through itself; it never continues after an error or the step limit.
- **Team repos**: Antigravity reads only `AGENTS.md` and `GEMINI.md` by
  name, so its session start now tells it to read `AGENTS.agentk.md`. The
  hook file is under `.agents/`, which stays local there.
- **`wire.sh`** reports Antigravity from `.agents/hooks.json`; the
  `context.fileName` step is now for Gemini CLI only.
- **`check.sh`** also checks `.agents/hooks.json` for hard-coded paths and
  missing scripts.

## 0.12.0 — 2026-11-08

A todo list: ideas and follow-ups for a later session, kept in the repo.

**What an upgrading repo must do:** run `agent-kit upgrade` (or
`sh <agent_dev_kit>/install.sh .`). It installs `todo.sh`, its template and
the `todo` skill. The root map is the repo's, so the upgrade agent asks
before it adds this line to the map's `## Tasks` block: "Ideas for later go
to the todo list (`TODO.agentk.md`, the `todo` skill), not into this task."
`TODO.agentk.md` is made on the first item. It follows `SHARE` like every
kit doc (pushed in `agent` and `all`, local in `learning` and `none`, always
local in a team repo). For other categories than task, bug, chore and
experiment, add `TODO_CATEGORIES="..."` to `.agents/agent-kit.conf`.

- **`todo` skill**: add an item (the agent picks the category and fills
  `From:` and `Refs:` with files, docs or folders that give context), list
  them, start one (reads its refs as context, not as the limit of the work,
  and can open a task file) and finish one (the item is deleted; a decision
  or an experiment result goes to `lineage` first, with your yes).
- **`todo.sh`**: `add`, `list [category|open|doing]`, `show`, `set`,
  `done`, `refs`, `count`. IDs are `T-NNN` and never reused.
- **Session start** prints one line when the list has items, such as
  `3 todo(s) in TODO.agentk.md (1 experiment, 1 bug, 1 chore); doing: T-002`.
- **`check.sh`** fails on an unknown category or status and on a repeated
  ID, and warns when a ref path is gone.
- **`lineage`** offers an experiment's follow-ups as todo items; **`wrap-up`**
  asks to mark the finished item done (`Todo: T-NNN` in the task file).

## 0.11.1 — 2026-11-06

A clearer naming rule in the coding standard.

**What an upgrading repo must do:** run `agent-kit upgrade` (or
`sh <agent_dev_kit>/install.sh .`). It overwrites the kit-owned
`.agents/kit/coding-standard.agentk.md`; nothing else changes.

- **`coding-standard.agentk.md`**, rule 4: a name says what the function
  does or what the variable holds; several full words are fine, joined in
  the language's casing (`snake_case` with `_`, `camelCase`, and so on);
  new names match the terms, prefixes and patterns already in the repo.

## 0.11.0 — 2026-11-05

One coding standard for every repo with the kit, loaded without a skill.

**What an upgrading repo must do:** run `agent-kit upgrade` (or
`sh <agent_dev_kit>/install.sh .`). It installs
`.agents/kit/coding-standard.agentk.md`, and the SessionStart hook starts
printing it. The root map is the repo's, so the upgrade agent asks before it
adds this line under `## Code style` (in a team repo, under `## My rules` of
`AGENTS.agentk.md`): "Before you plan, write or change code, follow
`.agents/kit/coding-standard.agentk.md`. The rules here win when they
conflict." Agents without the kit's hook (Gemini, Grok, Cursor, Codex in a
team repo) find the standard only through that line. To turn the standard
off, add `CODING_STANDARD="off"` to `.agents/agent-kit.conf`; a missing
line means on.

- **`coding-standard.agentk.md`** (kit-owned): KISS for every language:
  simplicity over cleverness, reuse first, function and file sizes, full-word
  idiomatic names, guard clauses and low nesting, explicit error handling,
  an OWASP security baseline, then: the repo's own rules win, docstrings and
  why-comments, and change only what the task needs.
- **Session start** prints the standard after its other lines, in every
  Claude and Codex session and again after compaction (about 3,500
  characters). `AGENT_KIT_SKIP_STANDARD=1` skips it; the workspace hook
  uses that and prints the standard once for all repos.
- **Maps, plans, wrap-up:** the map templates point to the standard; the
  task-file template has a `Standard:` line in its plan (the code reused, and
  whether a new layer is needed); `wrap-up` reviews the lines the branch
  changed against the standard and proposes fixes, applied only on a yes.
- **Setup** question 4 explains the standard and asks only for the repo's
  own rules.

## 0.10.0 — 2026-11-01

Two skills that run only when you name them: interactive learning docs,
and an architecture review for scale and latency.

**What an upgrading repo must do:** run `agent-kit upgrade` (or
`sh <agent_dev_kit>/install.sh .`). It installs the two skills; nothing
else changes, and no agent starts them by itself. Both write inside
`LEARNING_DIR`, so they follow the share mode of the learning docs (local
in `agent` and `none`, committed in `all` and `learning`) and stay local in
team repos with no new exclude rule. If your share mode pushes agent files,
commit `.agents/skills/interactive-docs/` and `.agents/skills/arch-emulator/`.

- **`interactive-docs`** rewrites each learning doc as one self-contained
  HTML page in `<LEARNING_DIR>/interactive_l_docs/` (same path, `.html`):
  a clickable diagram of the parts, a step-through of one request on the
  same diagram (with Play), a clickable database diagram (tables, keys,
  who writes and reads each), failure toggles, code links and a clickable
  quiz, plus `index.html`. Modes: `build`, `sync` (only pages whose
  learning doc changed) and `status`. Each page records the learning
  doc's `source_commit` in a marker; the new read-only
  `.agents/skills/interactive-docs/status.sh` lists pages that are
  `missing`, `stale`, `current` or `orphan`, and says when the learning
  doc itself is stale. `docs-sync` and `learning-docs` never touch these
  pages: only `interactive-docs sync` updates them.
- **`arch-emulator`** reviews the repo for scale and latency, read only: the
  parts and links (calls that wait, messages that do not), the repo and
  service structure, request paths with timeouts and retries, a capacity
  estimate per part with the source of each number (measured, repo config,
  provider docs with a date, or a stated assumption), what fills up first
  and at what load, the pros, cons and limits of each tool (queues such as
  SQS, HTTP, databases, caches, serverless), what is good, the gaps with a
  confidence, tests to run (on staging, never production), and fixes in
  three tiers: quick, medium, long term. It writes a dated
  `<LEARNING_DIR>/architecture/YYYY-MM-DD-review.agentk.md` and a page with
  a load emulator (a slider for users or requests per second; bars per
  part; Little's Law for requests in flight). Reviews are snapshots: their
  front matter uses `reviewed_paths`, so `docs-sync`, `stale.sh` and the
  Stop hook skip them. A rerun compares with the last review.
- `docs-sync` and `learning-docs` say that the two subfolders are not
  theirs.

## 0.9.0 — 2026-10-31

Maps that warn, task files, and hidden links: changes for accuracy. They
help an agent edit the right file, see a breakage that search does not show,
and keep its notes when the chat gets compacted.

**What an upgrading repo must do:** run `agent-kit upgrade` (or
`sh <agent_dev_kit>/install.sh .`). The install adds `/.agents/work/` to
`.git/info/exclude`, so task files never reach git. Nothing else is
required: a map without the new sections passes the checks as before. The
upgrade offers, once: add the "Tasks" block from `templates/docs/AGENTS.root.md`
(or `AGENTS.beside.md`) to the root map, and run `candidates.sh` to find
warning rows for you to confirm. If your share mode pushes agent files,
commit `.agents/kit/task.sh`, `task.agentk.md` and `candidates.sh`.

- **Warning rows in the maps.** Three optional sections in every map
  template: "Do not read unless asked" (generated code, test data, old
  copies), "Lookalikes" (the live folder, not the one with a similar name)
  and "Hidden links" (a change here breaks that file in a way search does
  not show: a config key, a name written as text, a file another language
  reads). Each row is a fact you confirmed, at most five a section; scripts
  propose rows, never write them. `check.sh` checks every path in them,
  from the map's folder or the root, with `**` globs, and a stale row fails
  with its fix. Editing a path in a warning row asks for no docs step.
- **`candidates.sh [folder]`** (read only) lists rows to confirm: folders
  named like test data, snapshots or generated code, files a tool generated
  (by name, or a `DO NOT EDIT` / `@generated` header), big data files, and
  folders that look like an old copy (`billing_legacy/` beside `billing/`).
  It never guesses hidden links. Setup (question 10), `scaffold` and the
  upgrade use it.
- **Hidden links in the Stop hook.** When a turn changes the first path of
  a "Hidden links" row and not the second, the Stop hook names the second
  file once per session. New `check.sh --links` prints the rows.
- **Task files.** For work that spans sessions or units, needs your OK on
  a plan, or is an investigation to keep, the agent opens
  `.agents/work/<name>.agentk.md` (`task.sh new`) with Goal, Scope, Found,
  Decisions, Plan, Done, Next and Open questions, so a fresh session
  continues from the file. Never committed, in every share mode and in team
  repos; `check.sh` fails when one is tracked. The session start names open
  tasks; the Stop hook asks once per session to update the active task of
  the branch when code changed and the file did not. `wrap-up` offers
  `lineage` for its decisions, proposes the map rows the task taught, then
  closes it (`task.sh close`) or keeps it paused. The root map's new
  "Tasks" block says when to open one.
- `docs-sync` checks that warning rows are still true (an old folder that
  live code uses again).

## 0.8.0 — 2026-10-31

Multi-repo workspaces, docs after a team pull, two new explanation skills,
and bug fixes.

**What an upgrading repo must do:** run `agent-kit upgrade` (or
`sh <agent_dev_kit>/install.sh .`). The install swaps the old kit hook
command in `.claude/settings.json`, `.claude/settings.local.json` and
`.codex/hooks.json` by itself when you never changed it; otherwise follow its
note. A repo whose `.codex/hooks.json` the kit made before 0.8 gets a note to
merge the new SessionStart hook. Then commit `.githooks/post-merge` and the
new skills if your share mode pushes agent files. Learning docs move to the
new explanation standard the next time they are refreshed; run
`learning-docs all` to rewrite them now.

- **Docs after a team pull.** New `pulled.sh` keeps a "docs checked up to"
  mark per branch in `.git/agent-kit/synced/` and lists other people's
  commits that changed code since then. It needs no git hooks, so a merge,
  a rebase, a fast-forward or a GUI pull all count. The session start (Claude
  Code and Codex) says so in one line and offers `docs-sync` with the new
  scope `pulled`; `post-merge` (now installed in every repo) says it after
  `git pull`; `wrap-up` and `agent-kit status` show the count. `docs-sync`
  says who fixes what: local kit docs after your yes, shared kit docs on a
  new branch for a pull request, the people's docs report only.
- **Multi-repo workspaces.** `agent-kit workspace` (new `WORKSPACE.md` and
  `templates/workspace/`) sets up a folder that holds several repos:
  `WORKSPACE.agentk.md` (repos, roles, contracts, rules), root pointers, and
  hooks that check every repo with the kit after a turn and remind the agent
  of `LINKS` between repos. `workspace.sh` has `init`, `add` (clone, git
  worktree or move), `scan` (finds repos you copied in), `where` (every
  workspace that holds a repo), `status` and `decline`. "Never install" is a
  note in that repo's `.git` folder; nothing else in the repo changes.
  `wire.sh` gives Codex a local pointer to the workspace map in own-mode
  repos too (`AGENTS.override.md`, kept out of git).
- **New skills `explain-d-ez` and `explain-d-in`.** Both follow the new
  `explain-standard.agentk.md`: about 80% of the way to ASD-STE100, and a
  quiz ladder of six questions from easy to hard (fundamentals, concepts,
  affected behavior). `explain-d-ez` writes Markdown (its own PR markers);
  `explain-d-in` builds an interactive page from `page-skeleton.html`
  (before/after and step-through widgets, a clickable quiz) and publishes a
  private Artifact in Claude Code, or a local HTML file outside the repo in
  other agents. `explain-diff` is unchanged, for comparison.
- **Learning docs use the explanation standard** and its quiz ladder;
  `writing-style.agentk.md` points them there.
- **Fixes.**
  - The hook commands fail quietly outside a git repo (before, they printed
    an error and exited 127, for example in a workspace folder).
  - The catch-up queue counts `__init__.py`, `_app.tsx` and paths with
    spaces.
  - Scripts read `.agents/agent-kit.conf` as text through the new `lib.sh`
    (before, some ran it as shell code).
  - The install no longer stages new files on macOS and Linux (only on
    Windows, where git cannot otherwise record the executable bit), and handles
    `|`, `&` and `\` in config values. `--share` and `--maps` without a
    value name the fix.
  - Codex gets the SessionStart hook.

## 0.7.0 — 2026-10-22

Team repos: work beside the team's own AGENTS.md / CLAUDE.md, on this
computer only.

- **The first question in setup and upgrade: personal or team repo?** New
  `agent-files.sh` (read only) guesses from git (authors, remote, your
  share) and lists every agent file already here with its content, author
  and whether it is on the remote. New settings `REPO_KIND` and
  `AGENTS_USED`.
- **New `MAPS="beside"`** (team repos). The team's `AGENTS.md`, `CLAUDE.md`,
  `GEMINI.md`, settings, `.gitignore` and hooks are never edited. Your map
  is `AGENTS.agentk.md` (root and units). `SHARE` is always `none`:
  nothing of yours reaches the team's remote, and `check.sh` blocks a
  commit of any kit file, even with `git add -f`.
- **New `wire.sh`** connects your maps to each agent with local files that
  are never committed, and keeps the team's rules first:
  - Claude Code: `CLAUDE.local.md` per folder imports `@AGENTS.agentk.md`,
    and `@AGENTS.md` where the folder has no `CLAUDE.md` (a
    `CLAUDE.local.md` stops Claude reading `AGENTS.md` by itself).
  - Codex: `AGENTS.override.md` per folder holds the team's `AGENTS.md`,
    then your map (Codex reads it instead of `AGENTS.md`). It refreshes
    after a pull or checkout (new `post-merge` / `post-checkout` hooks), at
    session start and on the Stop hook; `check.sh` fails while it is stale.
  - Cursor: `.cursor/rules/agent-kit.mdc`.
  - Gemini / Antigravity: reported; the agent adds your map to
    `context.fileName` in `~/.gemini/settings.json` with your yes, or
    offers a note when the team's settings win.
  - `--plan` shows what it would do per agent, `--check` fails when stale,
    `--remove` undoes it. Files git tracks are never written.
- `install.sh --maps beside`: precise local ignore rules (never whole
  folders), Claude Code hooks in `.claude/settings.local.json`, kit skills
  beside the team's skills, git hooks only when the team has none.
- The Stop hook asks once when the agent edits a team agent file, and
  refreshes the wiring when a map changes. `docs-sync` lists conflicts
  between your map and the team's rules; `stale.sh` flags your map when the
  team's file in the same folder changed.

Upgrade: run `agent-kit upgrade`. It asks the new first question. For a
personal repo nothing changes. For a team repo whose `AGENTS.md` /
`CLAUDE.md` the kit took over in an older version, answer "team repo"; the
agent moves your rules into `AGENTS.agentk.md`, offers to restore the
team's files from git, and runs `install.sh --maps beside`.

## 0.6.0 — 2026-10-22

Plain-language setup, and the kit never edits your Markdown files.

- **Every Markdown file the kit writes ends in `.agentk.md`** (new setting
  `DOC_SUFFIX`):
  - a unit's detail doc is `README.agentk.md`;
  - the decision index is `DECISIONS.agentk.md`, with
    `docs/decisions/D-NNN-*.agentk.md` for each decision;
  - `PLAN.agentk.md`, the ledger, the learning docs;
  - the command card `KIT.agentk.md`, which replaces the section the kit
    added to the root `README.md`;
  - the kit's writing style `.agents/kit/writing-style.agentk.md`.

  `AGENTS.md`, `CLAUDE.md`, `GEMINI.md` and `SKILL.md` keep their exact
  names; `check.sh` fails if one carries the suffix.
- **Your Markdown files stay yours.** `README.md`, `docs/*.md` and every
  other file without the suffix are read, never edited.
  - `docs-sync` reports drift in them in a separate "Your docs" table,
    with a sentence to paste in.
  - `stale.sh` labels each doc `kit` or `yours`.
  - Updating your own `README.md` still counts as documenting a commit.
- **Local share modes hide every `*.agentk.md`**, so kit detail docs no
  longer reach the remote in modes `learning` and `none`. Learning docs
  are still pushed in mode `learning`.
- **Setup in plain words, with choices.**
  - Each question explains itself and shows choices: the agent's proposed
    answer first, real alternatives, and "type your own" last.
  - Claude Code shows a choice box; other agents print a numbered list.
  - The first question offers "use your proposed answers for everything".
  - The settings are shown as a table in plain words before anything is
    written.
  - `agent-kit.conf` is rewritten in two parts: the basics, then
    fine-tuning, each setting with an example. The key names are
    unchanged.
- The "How to ask the user a question" and "Which files you may edit"
  rules live in the writing style; every skill follows them.

Upgrade: run `agent-kit upgrade`. Nothing is required: without
`DOC_SUFFIX` in `.agents/agent-kit.conf`, the old names (`README.md` in a
unit, `DECISIONS.md`) keep working. The agent offers to rename the kit's
files to `*.agentk.md` with `git mv`. It asks you which unit `README.md`
files the kit wrote. If the root `README.md` has the kit's "Agent context"
section, it offers to move that section to `KIT.agentk.md`. The install
replaces `.agents/kit/writing-style.md` with `writing-style.agentk.md`.

## 0.5.0 — 2026-10-20

Less friction, less drift, people in the loop.

- **Only what a change breaks blocks.** The pre-commit runs
  `check.sh --staged`: a map the commit edits, a path it deletes, a unit it
  adds code to. Problems from other commits do not block. New modes:
  `--since <ref>` (CI on a pull request), `--changed <paths>` (the Stop
  hook), `--ci` (no "is the hook active" check), `--run-commands`.
- **Every map is checked**, at any depth, and paths in prose too (a word in
  backticks with a `/` or a file extension). `<!-- agent-kit: skip -->`
  leaves a line out. Paths with spaces work. Optional: `CHECK_ENV="yes"`
  (env var names in maps must appear in code), `RUN_COMMANDS_MAPS` (CI runs
  a map's `## Run` / `## Check` blocks).
- **Maps only where they pay off.** `MAP_MIN_FILES` / `MAP_MIN_LINES`: a
  smaller unit needs only a row in a map. `MAP_REQUIRED` / `MAP_EXEMPT`
  override per folder. New `map-rows.sh` suggests rows from the tree. The
  root map template is shorter.
- **Existing hooks stay on.** The install sets `core.hooksPath` only when
  the repo has no other hook setup; for pre-commit, lefthook, husky or
  `.git/hooks` it prints the lines to add.
- **CI**: `install.sh --ci` adds `.github/workflows/agent-kit.yml`.
- **Per-user files** (`.claude/settings.local.json`, `CLAUDE.local.md`) are
  git-ignored, so they no longer fail the check.
- **A quiet Stop hook.** It finds changes with `git status`, not the
  transcript (shell edits and subagents count). Nothing changed: nothing
  runs. It asks for the docs step once per file, and only for files a map
  names, files added to or removed from a mapped folder, or
  `INTERFACE_GLOBS`; only a README or map above the file satisfies it.
  Stale learning docs are noted, never blocking. New SessionStart hook
  (Claude Code) sets the baseline and mentions what waits.
- **Code written by hand**: a post-commit hook queues commits that changed
  code without its docs (`[no-docs]` opts out). New `catch-up` skill:
  explains each change, asks the intent, proposes docs, docstrings and
  comments; applies only what you approve.
- **New `wrap-up` skill** for the end of every task: checks, `docs-sync`
  for the branch, asks before refreshing stale learning docs, writes the
  pull request section.
- **New `explain-diff` skill**: background, intuition, code walkthrough
  and a five-question quiz in the pull request description.
- **One file per decision** (`DECISIONS_DIR`, default `docs/decisions`),
  with `DECISIONS.md` as an index that `check.sh` keeps in step.
- **Targeted `docs-sync`**: new `stale.sh` lists only docs whose anchors
  (named paths, `source_paths`) changed; `docs-sync` defaults to the branch.
- **One writing style** (`.agents/kit/writing-style.md`): ASD-STE100,
  written for an intern, plus rules for docstrings; every writing skill
  follows it.
- `check.sh` notes a newer kit version and a non-empty catch-up queue.
- `.claude/skills/**` keeps LF line endings too, so a Windows clone of a
  copy-mode repo no longer fails "out of sync". An existing Windows clone:
  run `rm -rf .claude/skills && git checkout -- .claude/skills` once after
  the upgrade.
- When a local share mode would untrack files teammates committed, the
  install warns and needs `--confirm-untrack` to print the command.

Upgrade: run `agent-kit upgrade`. Then:

1. The repo's config is kept, so the new settings are off until you add
   them: copy `MAP_MIN_FILES`, `MAP_MIN_LINES`, `MAP_REQUIRED`,
   `MAP_EXEMPT`, `INTERFACE_GLOBS`, `CHECK_ENV`, `RUN_COMMANDS_MAPS` and
   `DECISIONS_DIR` from `templates/config/agent-kit.conf` and set them.
   Without the thresholds every unit still needs a map; without
   `DECISIONS_DIR` decisions stay in `DECISIONS.md`.
2. Merge the SessionStart hook from `templates/config/claude-settings.json`
   into `.claude/settings.json` (the install says so).
3. If the repo uses a hook manager, add the lines the install prints, then
   commit `.githooks/post-commit`.
4. `check.sh` now reads prose paths and every map at any depth: fix the
   dead paths it finds, or mark a line with `<!-- agent-kit: skip -->`.
5. Replace the "Keeping the docs true" section of the root `AGENTS.md`
   with the short "Docs" section of `templates/docs/AGENTS.root.md`.
6. Optional: `install.sh --ci`; split `DECISIONS.md` into files (the
   `lineage` skill offers it).

## 0.4.0 — 2026-10-18

Your skills are never lost, and existing repos get a house cleaning first.

- `install.sh` records a fingerprint of each kit skill it installs
  (`.agents/kit/skills.sum`). On upgrade it replaces a kit skill only when
  the repo never edited it. An edited skill is kept; a newer kit version
  waits in `.git/agent-kit/incoming/<skill>/` for the agent to merge, and
  is offered once. A skill the repo had before the kit, with a kit skill's
  name, is kept too.
- New setting `OWN_SKILLS`: skills the kit never touches.
- New `inventory.sh` (read only): every agent and doc file, grouped, with
  git state, last commit, size, staleness and duplicates.
- BOOTSTRAP phase 1b, house cleaning: before setup in existing projects
  and before every upgrade, the agent proposes keep / merge / own / remove
  per file and asks one group at a time. On its own: `agent-kit cleanup`.

Upgrade: run `agent-kit upgrade`. The four kit skills are unchanged since
0.3.0, so unedited copies are recognised and recorded. A repo with its own
`lineage` or `scaffold` is told so once; answer
"it is ours" and the agent adds them to `OWN_SKILLS`.

## 0.3.0 — 2026-10-18

Share modes: choose what reaches the remote repo.

- New `SHARE` setting: `agent` (default: agent files pushed, learning docs
  local), `all`, `learning` (learning docs pushed, agent files local) or
  `none`. Set it with `install.sh --share <mode>`; the setup interview
  asks.
- Rules for local files go in `.git/info/exclude` and `.git/info/attributes`
  (never committed); shared rules go in `.gitignore` and `.gitattributes`,
  inside a marked `agent-kit` block that each install rewrites.
- `check.sh` enforces the mode: a local file that is tracked or staged
  fails the check and so blocks the commit.
- Changing the mode prints the `git rm -r --cached` command for files that
  must stop being tracked.

Upgrade: run `agent-kit upgrade`. The repo keeps `SHARE="agent"`, which is
how 0.1 and 0.2 behaved. The old unmarked learning-docs line in
`.gitignore` and LF rules in `.gitattributes` are replaced by the marked
block.

## 0.2.0 — 2026-10-18

Works on Windows (Git Bash), macOS and Linux; CI tests all of them.

- New `SKILLS_LINK` setting: `symlink` (default) or `copy`. Where a symlink
  cannot be made, `.agents/kit/sync-skills.sh` switches the repo to copy
  mode by itself. `check.sh` compares the copies and catches a symlink
  checked out as a plain file.
- `.gitattributes` rules keep the scripts LF; `check.sh` fails without them.
- Scripts are staged executable (`git add --chmod=+x`); `check.sh` fails
  when the pre-commit hook is not executable in git.
- The Stop hook finds `python3`, `python` or `py`, handles Windows paths,
  and both agent configs call it through `git rev-parse` instead of
  `$CLAUDE_PROJECT_DIR`.
- `check.sh` reads Markdown with Windows line endings and catches Windows
  home paths in hook configs.
- `install-global.sh` copies the global skill where symlinks fail and
  records the kit folder in `kit-path`.

Upgrade: run `agent-kit upgrade`. It adds `sync-skills.sh`, the LF rules
and the executable bits. Add `SKILLS_LINK="symlink"` to
`.agents/agent-kit.conf` (or `copy` if the team uses Windows). In
`.claude/settings.json`, replace the old Stop hook command with the one in
`templates/config/claude-settings.json`.

## 0.1.0 — 2026-10-18

First release, extracted from a hand-made setup in one project.

- `check.sh` (POSIX sh): map size, dead paths, unit README / map / pointer
  files, one skill copy, agent files tracked, portable hooks, pre-commit
  active, experiment ledger outcomes, learning docs never tracked.
- Stop hook for Claude Code and Codex: runs the checks after an editing turn
  (shell edits included) and asks for the docs step after a code edit.
- Skills: `lineage`, `scaffold`, `docs-sync` (check / fix), `learning-docs`
  (ASD-STE100, code references, quizzes with hidden answers).
- `install.sh` (also the upgrade), `install-global.sh` (the `agent-kit`
  skill for Claude Code, Codex, Cursor, Muse, Antigravity, Gemini CLI).

Upgrading from a hand-made setup: run `agent-kit upgrade`; it lists old
hooks and check scripts the kit replaces, and proposes removing them.
