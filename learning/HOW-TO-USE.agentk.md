# How to Use the Learning Tutor (`learn` & `learn-repo`)

A simple step-by-step guide to starting, using, and switching modes/models in the optional read-only tutor.

---

## 0. Quick Answers (Before You Start)

- **Do I need to install or upgrade `agent-dev-kit` in my other repos to use this?**
  **No.** You do **not** need to run `install.sh` or `upgrade.sh` in any other repo. The tutor lives only inside `/Users/ishu/Projects/pers_random/agent_dev_kit/learning/` and works on **any** folder on your machine (whether or not that repo uses `agent-dev-kit`). Normal kit installs and upgrades never copy or load `learning/` into your other repos.
- **Do I run this inside an agent session (`claude`, `codex`, `agy`) or in my terminal?**
  **Always in your own normal terminal** (Ghostty, iTerm, Terminal.app, VS Code terminal) — **never** inside an agent chat session.
- **Which directory should my terminal be in when I run commands?**
  **Any directory works.** Just pass the target repo/project path (or `.` if you already `cd`'d into that repo):

| Where your terminal is | Command to run (with `tutor` alias) | Without alias |
|---|---|---|
| **Anywhere** (e.g. `~`) | `tutor enroll learn-repo ~/Projects/my-app`<br>`tutor start ~/Projects/my-app --provider claude-cli` | `python3 -B /Users/ishu/Projects/pers_random/agent_dev_kit/learning/learn.py start ~/Projects/my-app --provider claude-cli` |
| **Inside the target repo** (`cd ~/Projects/my-app`) | `tutor enroll learn-repo .`<br>`tutor start . --provider claude-cli` | `python3 -B /Users/ishu/Projects/pers_random/agent_dev_kit/learning/learn.py start . --provider claude-cli` |
| **Inside tutor chat (`You>`)** | `:read src/app.py`, `:diff S1`, `:evidence`, `:graph`, `:revise`, `:quit` | Same `:commands` inside `You>` |

---

## 1. One-Time Terminal Setup (Recommended)

Add this alias to your `~/.zshrc` (then run `source ~/.zshrc`) so you can type `tutor` from any folder instead of the long Python path:

```sh
alias tutor='python3 -B /Users/ishu/Projects/pers_random/agent_dev_kit/learning/learn.py'
```

*(Optional)* If you want your centralized mastery & concept graph stored in a custom folder instead of the default `~/.local/state/agent-kit-learning/`, also add:

```sh
export AGENT_KIT_LEARNING_DIR="$HOME/my-learning-state"
```

*(Must be outside every project repo. All examples below use `tutor`.)*

---

## 2. Which mode should you pick?

| Mode | Use when... | What happens to your repo? |
|---|---|---|
| **`learn`** | You are **building a project from scratch** to learn a topic (e.g., DNS server in Rust, text editor, Kubernetes lab, Bash scripts). | Dedicated learning folder. Tutor guides with concepts, milestones, quizzes, and hints — never gives you the solution code. |
| **`learn-repo`** | You want to **deeply understand an existing codebase** (even a complex work/personal repo already using `agent-dev-kit`). | Read-only tutor session. Your normal coding agents (`claude`, `codex`, `agy`) keep working normally in separate terminals with zero tutor interference. |

---

## 3. Step-by-step: `learn` (Build a Project)

### Step 1 — Create or pick your project folder and enroll it
```sh
mkdir -p ~/Projects/dns-in-rust
tutor enroll learn ~/Projects/dns-in-rust
```
Type `YES` when asked to confirm.

### Step 2 — Start the tutor (using your Claude Code subscription)
```sh
tutor start ~/Projects/dns-in-rust --provider claude-cli
```
Type `YES` to confirm. *(No API key needed — uses your signed-in Claude Code CLI subscription.)*

### Step 3 — Learn, build, and get feedback
1. **State your goal** when prompted (`You>`):
   `I want to build a DNS server in Rust from scratch.`
2. **Answer the tutor's probe questions** so it can build a prerequisite plan tailored to what you already know.
3. **Attach a spec/RFC or your code** only when you want the tutor to see it:
   - `:url https://www.rfc-editor.org/rfc/rfc1035.txt 1:80`
   - `:read src/main.rs 1:60`
4. **Write code and run tests in your own editor/terminal.**
5. **Get conceptual review on your changes:**
   - `:diff S1` — shows the tutor the bounded diff of your edited `S1` file (zero code written by tutor!).
   - Or capture a failing test log from another terminal:
     ```sh
     cargo test 2>&1 > /tmp/test.log
     tutor capture ~/Projects/dns-in-rust --kind terminal --label "cargo test" --from-file /tmp/test.log
     ```
     Then in tutor chat, run `:observations` and `:review` to discuss the failure conceptually.
6. **Check your understanding:**
   - Answer MCQs with a number (`2`) or include your confidence (`2 80%`).
   - Answer free-recall questions in your own words, then optionally add `:confidence 75`.
   - Use `:advance` when you finish a milestone (tracks task progress, separate from mastery).
7. **Exit and resume anytime:** type `:quit`. Next time you run `tutor start ...`, it automatically resumes your goal, milestones, and history.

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
1. **State your goal:**
   `Understand how the worker retry loop and failure recovery work in this repo.`
2. **Share maps, docs, or code selectively:**
   - `:read AGENTS.md`
   - `:read src/worker.py 1:80`
   - `:compare learning_docs/worker.agentk.md src/worker.py` — forces the tutor to cite both files and point out where docs are stale vs. real code!
3. **Test yourself:** answer MCQs and free-recall questions. If `src/worker.py` changes later, the tutor automatically flags older evidence on that file as `stale` so you know to re-verify.
4. **Your normal dev workflow is untouched:** open another terminal and run `claude`, `codex`, or `agy` as usual — they never see tutor state.

---

## 5. How to switch models and providers

You choose the provider and model **each time you run `tutor start`** (you can switch freely between sessions; your saved checkpoints, evidence, and personal concept graph stay intact!).

### Option A — Claude Code subscription (recommended, no API key)
```sh
# Uses your default Claude Code subscription model:
tutor start /path/to/folder --provider claude-cli

# Or pick a specific Claude model on your subscription:
tutor start /path/to/folder --provider claude-cli --model claude-sonnet-4-20250514
tutor start /path/to/folder --provider claude-cli --model claude-opus-4-20250514
```

### Option B — Direct Anthropic API (uses `ANTHROPIC_API_KEY`, billed per token)
```sh
export ANTHROPIC_API_KEY="sk-ant-..."
tutor start /path/to/folder --provider anthropic --model claude-sonnet-4-20250514
```

### Option C — Direct OpenAI API (uses `OPENAI_API_KEY`, billed per token)
```sh
export OPENAI_API_KEY="sk-..."
tutor start /path/to/folder --provider openai --model gpt-4.1
```

*Note: Codex CLI and Antigravity CLI are currently not supported as `--provider` adapters because they do not yet expose a verifiable zero-tool print mode.*

---

## 6. How to switch modes (`learn` ↔ `learn-repo`)

Only you (in your terminal, outside chat) can switch a folder's mode:

```sh
# Check current mode
tutor status /path/to/folder

# Switch mode for future sessions (keeps separate checkpoints per mode)
tutor mode learn-repo /path/to/folder
# or
tutor mode learn /path/to/folder
```

If a tutor session is already running, it stays pinned to its original mode until you `:quit` and `start` again.

---

## 7. Quick Cheat Sheet

### In-chat commands (inside `You>`)

| Command | What it does |
|---|---|
| `:read PATH [FIRST:LAST]` | Share a local file (or line range) after confirming `YES` |
| `:url HTTPS_URL [FIRST:LAST]` | Share a public web/RFC/GitHub page snapshot |
| `:compare DOC CODE` | Compare a doc against real code with required citations |
| `:diff S1` | Send bounded diff of your edits to attached source `S1` |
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
| `:quit` | Exit chat (state is already saved) |

### Terminal commands (outside chat)

| Command | What it does |
|---|---|
| `tutor enroll learn\|learn-repo FOLDER` | Opt a folder into tutoring |
| `tutor mode learn\|learn-repo FOLDER` | Switch a folder's mode for future sessions |
| `tutor status FOLDER` | Show enrolled mode for a folder |
| `tutor start FOLDER --provider claude-cli [--model M]` | Start or resume a tutor session |
| `tutor evidence FOLDER` | Inspect mastery status, gaps, and stale sources |
| `tutor graph [QUERY]` | Search your centralized personal concept graph |
| `tutor revise [FOLDER]` | See prioritized revision queue across all repos (or one) |
| `tutor visualize [--format html --out FILE] [--folder FOLDER] [QUERY]` | Render Mermaid or standalone interactive HTML explorer |
| `tutor export --out FILE [--folder FOLDER]` | Export a clean JSON backup (redacts private answer keys) |
| `tutor delete-data FOLDER` / `--orphans` / `--graph` | Permanently delete saved data for a folder, unenrolled orphans, or the personal graph |
| `tutor unenroll [--purge] FOLDER` | Remove enrollment (add `--purge` to also delete saved data) |
