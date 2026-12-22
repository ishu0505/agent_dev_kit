# How to Use the Learning Tutor (`pair-build` & `learn-repo`)

A simple step-by-step guide to starting, using, and switching modes/models in the optional read-only tutor. *(Legacy mode name `learn` still works everywhere as a backwards-compatible alias for `pair-build`.)*

---

## 0. Quick Answers (Before You Start)

- **Do I need to install or upgrade `agent-dev-kit` in my other repos to use this?**
  **No.** You do **not** need to run `install.sh` or `upgrade.sh` in any other repo. The tutor lives only inside `/Users/ishu/Projects/pers_random/agent_dev_kit/learning/` and works on **any** folder on your machine (whether or not that repo uses `agent-dev-kit`). Normal kit installs and upgrades never copy or load `learning/` into your other repos.
- **Do I run this inside an agent session (`claude`, `codex`, `agy`) or via `!`?**
  **No — always run it in your own normal terminal** (Ghostty, iTerm, Terminal.app, VS Code terminal). By design (ADR D-003), normal agent sessions have zero tutor skills, cannot switch modes, and `!` shell escapes are non-interactive (rejected by `learn.py`).
  - **Best workflow:** Open a **second terminal tab or split pane** (`Cmd+T` or `Cmd+D` in Ghostty) and run `tutor start . --provider claude-cli` there, side-by-side with your normal coding agent.
  - *(If you just want a quick quiz inside a normal coding chat without read-only isolation, use the existing `/force-learn` or `/force-learn-deep` skills.)*
- **Can I just `cd` into the repo I want and run `tutor` there?**
  **Yes!** `cd` into any repo and pass `.` as the folder (or run from anywhere and pass the full path):

| Where your terminal is | Command to run (with `tutor` alias) | Without alias |
|---|---|---|
| **Inside the target repo** (`cd ~/Projects/my-app`) | `tutor enroll learn-repo .`<br>`tutor start . --provider claude-cli` | `python3 -B /Users/ishu/Projects/pers_random/agent_dev_kit/learning/learn.py start . --provider claude-cli` |
| **Anywhere** (e.g. `~`) | `tutor enroll learn-repo ~/Projects/my-app`<br>`tutor start ~/Projects/my-app --provider claude-cli` | `python3 -B /Users/ishu/Projects/pers_random/agent_dev_kit/learning/learn.py start ~/Projects/my-app --provider claude-cli` |
| **Inside tutor chat (`You>`)** | `:read src/app.py`, `:diff S1`, `:evidence`, `:graph`, `:revise`, `:quit` | Same `:commands` inside `You>` |

---

## 1. One-Time Terminal Setup (Recommended)

Run these 3 lines in your terminal so you can type `tutor` from any folder and keep your centralized mastery store in one place (change `/Users/ishu/adk_learn_harness` to any path outside your repos, or omit that line to use `~/.local/state/agent-kit-learning`):

```sh
echo 'export AGENT_KIT_LEARNING_DIR="/Users/ishu/adk_learn_harness"' >> ~/.zshrc
echo "alias tutor='python3 -B /Users/ishu/Projects/pers_random/agent_dev_kit/learning/learn.py'" >> ~/.zshrc
source ~/.zshrc
```

*(Note: Keep your code repos outside `$AGENT_KIT_LEARNING_DIR`. All examples below use `tutor`.)*

---

## 2. Which mode should you pick?

| Mode | Use when... | What happens to your repo? |
|---|---|---|
| **`pair-build`** *(alias: `learn`)* | You are **pair-building a project from scratch** to learn a topic (e.g., Redis clone, DNS server in Rust, text editor, Kubernetes lab). | Dedicated learning folder. Tutor guides with concepts, milestones, quizzes, hints, and human-confirmed `study_docs/*.agentk.md` notes — never writes your code. |
| **`learn-repo`** | You want to **deeply understand an existing codebase** (even a complex work/personal repo already using `agent-dev-kit`). | Read-only tutor session. Your normal coding agents (`claude`, `codex`, `agy`) keep working normally in separate terminals with zero tutor interference. |

---

## 3. Step-by-step: `pair-build` (Pair-Build a Project)

### Step 1 — Create or pick your project folder and enroll it
```sh
mkdir -p ~/Projects/dns-in-rust
tutor enroll pair-build ~/Projects/dns-in-rust
```
Type `YES` when asked to confirm. *(Existing `learn` enrollments keep working without re-enrolling.)*

### Step 2 — Start the tutor (using your Claude Code subscription)
```sh
tutor start ~/Projects/dns-in-rust --provider claude-cli
```
Type `YES` to confirm. *(No API key needed — uses your signed-in Claude Code CLI subscription.)*

### Step 3 — Learn, build, paste, and save `study_docs/` notes
1. **State your goal** when prompted (`You>`), or load a prepared brief:
   - Type your goal directly, use `:paste` for multi-line braindumps/traces (end with `.` on its own line or `Ctrl-D`), or run `:load-brief` if you have `study_docs/00-brief.agentk.md` (it also lists any `## Reference URLs` to attach).
   - Arrow keys, line editing, and `Ctrl+R` history search work in the terminal; accidental empty Enter presses are ignored cleanly.
2. **Answer the tutor's probe questions** so it can build a prerequisite plan tailored to what you already know.
3. **Attach a spec/RFC or your code** only when you want the tutor to see it:
   - `:url https://www.rfc-editor.org/rfc/rfc1035.txt 1:80` — HTML pages (Redis, MDN, Python docs) are automatically cleaned into compact readable text.
   - `:read src/main.rs 1:60`
   - `:bootstrap` — prioritizes `study_docs/00-brief.agentk.md` first if present, plus starter specs or maps.
4. **Write code and run tests in your own editor/terminal.**
5. **Get conceptual review on your changes:**
   - `:diff S1` — shows the tutor the bounded diff of your edited `S1` file (zero code written by tutor!).
   - Or capture a failing test log from another terminal:
     ```sh
     cargo test 2>&1 > /tmp/test.log
     tutor capture ~/Projects/dns-in-rust --kind terminal --label "cargo test" --from-file /tmp/test.log
     ```
     Then in tutor chat, run `:observations` and `:review` to discuss the failure conceptually.
6. **Save concise beside-mode study notes (`study_docs/`):**
   - Run `:note <topic>` (e.g. `:note resp-parser`) to have the tutor draft a concise `adk-kit`-style note (1-sentence definition, active voice, short sentences, 1 tiny concrete example, key gotchas).
   - Run `:save-note` (appends a dated section if the file exists, or creates a new file) or `:save-note --replace` (overwrites atomically). The host previews the note, asks `YES`, writes `<repo-root>/study_docs/<slug>.agentk.md` safely without following symlinks, and adds `study_docs/` to `.git/info/exclude` (never touching `.gitignore`).
7. **Check your understanding:**
   - Answer MCQs with a number (`2`) or include your confidence (`2 80%`).
   - Answer free-recall questions in your own words, then optionally add `:confidence 75`.
   - Use `:advance` when you finish a milestone (tracks task progress, separate from mastery).
8. **Exit and resume anytime:** type `:quit`. Next time you run `tutor start ...`, it automatically resumes your goal, milestones, pending note draft, and history.

---

## 4. Step-by-step: `learn-repo` (Master an Existing Codebase)

### Step 1 — Enroll the existing repo
```sh
tutor enroll learn-repo /path/to/your-repo
```
Type `YES` to confirm. Nothing is written inside `/path/to/your-repo`.

### Step 2 — Start a read-only tutor session
```sh
tutor start /path/to/your-repo --provider claude-cli
```
Type `YES` to confirm.

### Step 3 — Study real code and verify docs
1. **Preload your repo's maps & learning docs in one step:**
   - Type `:bootstrap` and confirm `yes` — this automatically finds `AGENTS.md`, `DECISIONS.agentk.md`, `learning_docs/*.agentk.md`, and `learning_docs/architecture/*.agentk.md` (and alerts you if an Orca visual exists), attaches them within budget, and builds a roadmap naming which real code files to verify next!
2. **Validate docs against real code as you go:**
   - `:compare learning_docs/worker.agentk.md src/worker.py` — forces the tutor to cite both files and point out where docs are stale vs. real code.
   - `:read src/worker.py 1:80` — inspect specific code ranges.
3. **Test yourself:** answer MCQs and free-recall questions. If `src/worker.py` changes later, the tutor automatically flags older evidence on that file as `stale` so you know to re-verify.
4. **Your normal dev workflow is untouched:** open another terminal and run `claude`, `codex`, or `agy` as usual — they never see tutor state.

---

## 5. How to switch models and providers (Claude Code, Codex, Antigravity, APIs)

You can pick a provider and model at launch (`tutor start ...`) **or switch live mid-session** without restarting:

- **In Terminal chat (`You>`):**
  - `:model` — show current provider and model.
  - `:model <model>` — keep current provider and switch model (e.g. `:model sonnet`, `:model o3`, `:model default`).
  - `:model <provider> [model]` — switch provider and optional model (e.g. `:model claude-cli sonnet`, `:model codex-cli default`). Always asks for `YES` confirmation; if the target CLI or API key is missing, your active session stays intact.
  - **Tab autocomplete:** Press `Tab` at the `You>` prompt to autocomplete any `:` command (e.g. `:lo<Tab>` -> `:load-brief`), plus arguments for `:phase `, `:diff `, `:drop `, and `:model `.
- **In Local Web UI:**
  - Click the **Provider · Model** pill in the topbar (e.g. `codex-cli · default ▾`) to open the live switcher popover with provider selector and model presets, or type `:model <provider> [model]` in Web chat.
  - **Command autocomplete menu:** Type `:` in the Web chat composer to open a keyboard-navigable dropdown (`↑`/`↓`, `Tab`/`Enter`, `Esc`) with descriptions and dynamic suggestions for `:phase `, `:diff `, and `:model `.

Your saved checkpoints, evidence, and personal concept graph stay intact across switches.

| Provider / Subscription | Status | Command (from inside the repo, or replace `.` with `/path/to/repo`) |
|---|---|---|
| **Claude Code CLI subscription** | **Supported** (zero API key, strictest zero-tool isolation) | `tutor start . --provider claude-cli`<br>*(specific model: `tutor start . --provider claude-cli --model claude-sonnet-4-20250514`)* |
| **ChatGPT Plus / Codex CLI subscription** | **Supported** (zero API key, read-only OS sandbox + zero-tool-item check) | `tutor start . --provider codex-cli`<br>*(specific model: `tutor start . --provider codex-cli --model gpt-5`)* |
| **Google AI Pro / Antigravity CLI subscription** | **Supported** (zero API key, `--sandbox` + empty temp dir + single-turn zero-tool-step check) | `tutor start . --provider agy-cli`<br>*(specific model: `tutor start . --provider agy-cli --model <model>`)* |
| **Anthropic API** (`ANTHROPIC_API_KEY`) | **Supported** (billed per token) | `export ANTHROPIC_API_KEY="sk-ant-..."`<br>`tutor start . --provider anthropic --model claude-sonnet-4-20250514` |
| **OpenAI API** (`OPENAI_API_KEY`) | **Supported** (billed per token) | `export OPENAI_API_KEY="sk-..."`<br>`tutor start . --provider openai --model gpt-4.1` |

---

## 6. How to switch modes (`pair-build` ↔ `learn-repo`)

Only you (in your terminal, outside chat) can switch a folder's mode:

```sh
# Check current mode
tutor status /path/to/folder

# Switch mode for future sessions (keeps separate checkpoints per mode)
tutor mode learn-repo /path/to/folder
# or
tutor mode pair-build /path/to/folder
```

If a tutor session is already running, it stays pinned to its original mode until you `:quit` and `start` again.

---

## 7. Optional Add-Ons (Opt-In Skills & Local Web UI)

Both add-ons live exclusively under `learning/` and are never installed by `install.sh`:

- **Opt-in `/tutor-prep` and `/tutor-sift` agent skills (PR 2):** Install into your global agent skill directories with `python3 -B learning/install-skills.py` to research a topic into `study_docs/00-brief.agentk.md` (`/tutor-prep`) or distill long transcripts/notes into clean `study_docs/*.agentk.md` files (`/tutor-sift`).
- **Local Web UI:** Launch a localhost-only browser interface alongside your editor with `python3 -B learning/web.py . --provider claude-cli`. Includes a pinned 7-phase stepper + sub-goal progress bar, live topbar Provider/Model switcher popover, `:` command autocomplete dropdown, phase-aware quick actions (1-click Diff, Hint L1→L3, Approve & Save Note), draggable split pane, Focus Mode (`Cmd/Ctrl+\`), colon commands right in chat (`:load-brief`, `:read`, `:url`, `:diff`, `:note`, `:save-note`, `:phase`, `:hint`, `:model`, `:advance`, `:help`), clickable `[S#:#]` citation chips, and `?` keyboard shortcuts.

### The 7-Phase Learning Loop (Terminal & Web UI)

Every sub-goal follows a host-tracked PRIMM loop (`Planning -> Learning -> Checking -> Coding [pair-build only] -> Reviewing -> Consolidating`, plus `Revising` for due concepts):

- Switch phases anytime with `:phase learning|coding|reviewing|consolidating` (or click a phase pill in the Web UI).
- Step up the 3-rung hint ladder during coding with `:hint` (`L1` invariant/line nudge -> `L2` concept/API name -> `L3` plain-English pseudocode outline only when stuck).
- Running `:diff` or `:review` enters `Reviewing`; running `:revise` enters `Revising`; advancing a sub-goal (`:advance`) resets the next sub-goal to `Learning` with `hint_level = 0`.

---

## 8. Quick Cheat Sheet

### In-chat commands (inside `You>`)

| Command | What it does |
|---|---|
| `:bootstrap` | Preload `study_docs/00-brief.agentk.md`, maps/`learning_docs/` (`learn-repo`), or starter specs (`pair-build`) in one `YES` |
| `:load-brief` | Attach `study_docs/00-brief.agentk.md`, set goal if unset, and list any `## Reference URLs` |
| `:note TOPIC` | Ask the tutor to draft a concise `adk-kit`-style study note for `TOPIC` |
| `:save-note [--replace]` | Preview, confirm (`YES`), and write pending note draft to `study_docs/<slug>.agentk.md` (append by default) |
| `:paste` | Enter multi-line input (finish with `.` on its own line or `Ctrl-D`) |
| `:read PATH [FIRST:LAST]` | Share a local file (or line range) after confirming `YES` |
| `:url HTTPS_URL [FIRST:LAST]` | Share a clean-text snapshot of a public web/RFC/GitHub page |
| `:compare DOC CODE` | Compare a doc against real code with required citations |
| `:phase NAME` | Switch pedagogical phase (`learning`, `coding` [pair-build only], `reviewing`, `consolidating`) |
| `:hint [FOCUS]` | Step up the 3-rung hint ladder (`L1` invariant -> `L2` API -> `L3` plain-English pseudocode) |
| `:model [PROVIDER] [MODEL]` | Show or live-switch provider/model mid-session (confirms `YES`; supports `default`) |
| `:diff S1` | Send bounded diff of your edits to attached source `S1` (enters `reviewing`) |
| `:observations` / `:review [ID]` | View / share terminal logs you captured via `tutor capture` |
| `:status` | Show goal, milestones, attached sources, and pending MCQ |
| `:evidence` | Show your recorded assessments, gaps, and stale-source flags |
| `:graph [QUERY]` | Search your personal cross-repo concept graph |
| `:revise [CONCEPT_ID]` | Start a retrieval-practice check on your most due concept |
| `:visualize [QUERY]` | Print a Mermaid concept & mastery diagram in terminal |
| `:confidence 0-100` | Attach self-reported confidence to your latest assessment |
| `:usage` | Show session API calls, token counts, and latency |
| `:advance` | Mark current milestone done (task progress, not mastery) |
| `:drop S1` | Detach source `S1` and clear its conversation context |
| `:skip` | Skip a pending MCQ (recorded as a gap to revisit) |
| `:help` | Show grouped command reference inside chat |
| `:quit` | Exit chat (state is already saved) |

### Terminal commands (outside chat)

| Command | What it does |
|---|---|
| `tutor list` | Show all enrolled folders and their current mode |
| `tutor enroll pair-build\|learn-repo FOLDER` | Opt a folder into tutoring (legacy alias `learn` also accepted) |
| `tutor mode pair-build\|learn-repo FOLDER` | Switch a folder's mode for future sessions |
| `tutor status FOLDER` | Show enrolled mode for a folder |
| `tutor start FOLDER --provider claude-cli\|codex-cli\|agy-cli [--model M]` | Start or resume a tutor session |
| `tutor reset FOLDER` | Clear saved checkpoints, evidence and logs for a folder (keeps enrollment) |
| `tutor evidence FOLDER` | Inspect mastery status, gaps, and stale sources |
| `tutor graph [QUERY]` | Search your centralized personal concept graph |
| `tutor revise [FOLDER]` | See prioritized revision queue across all repos (or one) |
| `tutor visualize [--format html --out FILE] [--folder FOLDER] [QUERY]` | Render Mermaid or standalone interactive HTML explorer |
| `tutor export --out FILE [--folder FOLDER]` | Export a clean JSON backup (redacts private answer keys) |
| `tutor delete-data FOLDER` / `--orphans` / `--graph` | Permanently delete saved data for a folder, unenrolled orphans, or the personal graph |
| `tutor unenroll [--purge] FOLDER` | Remove enrollment (add `--purge` to also delete saved data) |
