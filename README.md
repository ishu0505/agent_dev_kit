# agent_dev_kit

Give every coding agent a map of your repo, so it does not have to read all
the code. Keep the reason behind every decision. Keep the docs true without
remembering to check them, and without slowing the agent down. Keep people
in the loop: code written by hand gets explained and documented with their
approval, and every pull request explains itself with a short quiz. Teach
people the system with learning docs.

Works with Claude Code, Codex, Cursor, Muse, Antigravity and Gemini CLI, in a
repo of any language, on macOS, Linux and Windows. The HTML guide is
`guide/agent-context-kit.html`.

> **NEW in 0.20.0:** Two on-request design & refactoring skills (language-agnostic: Python, C++, Rust, Go, TypeScript/JS):
> - **`architect`**: settles data structures, state ownership, types, signatures, and module boundaries before coding by sketching two competing designs and picking the simplest shape with minimum caller load.
> - **`refactor`**: behavior-preserving structural refactoring aligned with `coding-standard.agentk.md` — pins behavior with characterization tests first, asks for your approval before deleting dead code or legacy APIs (checking `Hidden links` and workspace maps), migrates callers in small green steps, and proves equivalence + lower reader load.
>
> *(0.19.0–0.19.1 added `interrogate`, `blast-radius`, `formal-verify` for TLA+/SMT/Lean 4, `correct`, benchmark vetting in `arch-emulator`, concise one-line docstrings + strict comment keep-list, and anti-slop + PBT/TDD rules in `coding-standard.agentk.md`.)*

## What you get in a repo

**Your Markdown files stay yours.** Every Markdown file the kit writes ends
in `.agentk.md` (`README.agentk.md`, `DECISIONS.agentk.md`,
`KIT.agentk.md`), so you can see at a glance what came from the kit. The kit
never renames or deletes your other Markdown files, such as `README.md` or
`docs/*.md`: agents read them, and `docs-sync` reports when one no longer
matches the code, with a sentence you can paste in. It edits one only when you
ask through `repo-md-sync` or `write-doc`, and approve the change. Four
names keep no suffix, because agents load them only by these exact names:
`AGENTS.md`, `CLAUDE.md`, `GEMINI.md` and `SKILL.md`. The ending is
`DOC_SUFFIX` in `.agents/agent-kit.conf`.

| Part | Where | What it does |
|---|---|---|
| Maps | `AGENTS.md` in the root, and in each unit past a size threshold | Short pages: what is where, rules, how to run. An agent loads the root map and the maps on the path to the folder it works in, nothing else |
| Detail docs | `README.agentk.md` beside each unit map | The detail a map points to. Your own `README.md` in the same folder is linked, never changed |
| Command card | `KIT.agentk.md` at the root, under `.agents/` when kept local | How to use the kit here and the reasons for lasting setup choices |
| Pointer files | `CLAUDE.md` (and `GEMINI.md`) beside each map | Contain only `@AGENTS.md`, so every agent reads the same map |
| Lineage | `DECISIONS.agentk.md` (an index) + one file per decision in `docs/decisions/` (+ an optional experiment ledger) | Project decisions with reasons, alternatives, evidence, and what would reverse them |
| Plan | `PLAN.agentk.md` (new projects) | The goal, the first milestone, the planned units |
| Skills | `.agents/skills/` (`.claude/skills` links here) | `lineage`, `scaffold`, `docs-sync`, `learning-docs`, `wrap-up`, `catch-up`, `explain-diff`, `explain-d-ez`, `explain-d-in`, `write-doc`, `todo`, `ws-goals`, `use-adkit`, `portfolio-update` (per-repo opt-in). On request: `chat-style`, `orca`, `orca-pod`, `pod-add`, `contract-map`, `organize-braindump`, `reframe`, `sharpen`, `arch-emulator`, `repo-md-sync`, `force-learn`, `force-learn-deep`, `interrogate`, `blast-radius`, `formal-verify`, `correct`, `architect`, `refactor` |
| Checks | `.agents/kit/check.sh` | Fails when a map is too long or names a missing path (in a table or in prose), a big unit has no map, a decision is missing from the index, agent files are not in git, a hook is not portable, or learning docs are tracked. Optional: env var names, and the map's own run commands |
| Automatic runs | `.githooks/pre-commit`, `post-commit`, SessionStart and Stop hooks, CI | Before a commit: only what the commit breaks blocks. After a commit: code without its docs is queued for `catch-up`. After an agent turn: checks only what the turn changed. In CI: the same checks, so a skipped hook cannot let drift in |
| Writing style | `.agents/kit/writing-style.agentk.md` | ASD-STE100 Simplified Technical English, written for an intern, plus **No AI slop** (**NEW in 0.19.0**); every skill that writes follows it |
| Coding standard | `.agents/kit/coding-standard.agentk.md` | KISS + production-rigor rules for every language (**updated in 0.19.0**): subtract first, reuse first, small focused functions, full-word names, early returns, explicit errors & root-cause fixes, boundary parsing & idempotency, no comment slop, prove it works & attack the premise, behavior-driven & property-based testing (PBT) + TDD for bugs. Loaded at SessionStart in Claude, Codex and Antigravity; `wrap-up` reviews the diff against it. The repo's own `## Code style` wins on conflict. Off: `CODING_STANDARD="off"` |
| Chat reply style | `.agents/kit/chat-style.agentk.md` + `chat-style.sh` | Three-level reply shaping (**NEW in 0.26.8**, `session > repo > workspace`, default `"native"`): switch to `"direct"` for zero-fluff replies or `"flight"` (**NEW in 0.27.0**, `.agents/kit/chat-style-flight.agentk.md`) for fuller replies that teach in simple English. `"direct"` gives the answer on line 1, 1-line step state, max 5 items per group, one `Separately:` line for tangents, evidence-guarded errors, plain words and short sentences. Set `CHAT_STYLE` in `workspace.conf` / `agent-kit.conf` or per session with `/chat-style direct\|flight\|native\|reset\|status` |
| Config | `.agents/agent-kit.conf` | Which folders are units, map thresholds, line limits, pointer files, interface files |
| Learning docs | `learning_docs/` | Plain-language explanations of the architecture, each unit and each flow, with quizzes. Refreshed at the end of a task. Local or pushed, by share mode |
| Orca simulator | `learning_docs/orca/index.html` | One compressed, tabbed HTML flow & state simulator for the repo: moving SVG packets, anchored fact bubbles, live payload/state diffs, **🦡 Honey Badger Mode** failure switches, and a quiz. Built and updated only by `orca`; `wrap-up` and `docs-sync` ask to sync it when stale |
| Architecture reviews | `learning_docs/architecture/` | Dated scale and latency reviews from `arch-emulator`, a report and a page with a load emulator. A snapshot: never synced |
| Warning rows | Optional sections in any map: "Do not read unless asked", "Lookalikes", "Hidden links" | Short facts you confirmed: what to skip, which folder only looks right, and which change breaks a file far away in a way search does not show. `candidates.sh` proposes rows; it never writes them |
| Todo list | `TODO.agentk.md` at the root; pushed or local by share mode, always local in a team repo | Ideas and follow-ups for a later session: `T-NNN` items with a category (task, bug, chore, experiment), a status (open, doing) and refs to files or folders as context. Written by the `todo` skill; a done item is deleted |
| Task files | `.agents/work/<name>.agentk.md`, never committed | Notes for one long task (goal, findings, decisions, plan, next step), so a fresh session continues from the file, not the chat. `wrap-up` moves what stays true into the maps and decisions, then deletes it |

## A team repo that already has AGENTS.md or CLAUDE.md

The setup's first question is always **"personal or team repo?"**. It
guesses from git (who committed, whether there is a remote) and shows every
agent file already here: what it says, who wrote it, and whether it is on
the remote. Your own old file may be replaced (a copy is kept). A team's
file is never touched: the kit works **beside** it (`MAPS="beside"`), and
nothing of yours is ever pushed.

Your map is `AGENTS.agentk.md`. Agents only load fixed file names, so
`wire.sh` connects your map to each agent with local files that git
ignores and the check never lets you commit:

| Agent | How it loads your map, and the team's files | Limit |
|---|---|---|
| Claude Code | `CLAUDE.local.md` in each folder: `@AGENTS.agentk.md`, and `@AGENTS.md` where the team has no `CLAUDE.md` there. Claude adds it to the team's `CLAUDE.md` | A team-committed `CLAUDE.local.md` cannot be used |
| Codex | `AGENTS.override.md` in each folder: the team's `AGENTS.md`, then your map. Codex reads it instead of `AGENTS.md` | It is a copy: refreshed after `git pull` / checkout, at session start and on each agent turn; `check.sh` fails while it is stale |
| Antigravity (agy CLI, IDE, app) | The kit's SessionStart hook (`.agents/hooks.json`, local) tells it to read `AGENTS.agentk.md` at the start of every session | Antigravity reads only `AGENTS.md` and `GEMINI.md` by name, and none in subfolders: the hook line and the root map's "read the maps on the path" rule cover that |
| Gemini CLI (older installs) | `AGENTS.agentk.md` added to `context.fileName` in your `~/.gemini/settings.json` (asked first) | A team `.gemini/settings.json` that sets the list wins; then a note in `~/.gemini/GEMINI.md` asks Gemini to read your map |
| Cursor | `.cursor/rules/agent-kit.mdc` | |

The team's rules always come first; your map only adds. `wire.sh --plan`
shows each agent's state, `agent-kit wire` applies it, `agent-kit unwire`
removes it. In a team repo with its own git hooks the kit adds none, so run
`sh .agents/kit/check.sh` before you push.

Agents cannot change the team's files by mistake: a PreToolUse hook
(`.agents/kit/pre-edit.sh`) refuses, before it runs, any agent edit or
shell write to a git-tracked `AGENTS.md`, `CLAUDE.md` or `GEMINI.md`, and
tells the agent to put the change in `AGENTS.agentk.md`. It works in Claude
Code (`.claude/settings.local.json`), Antigravity (`.agents/hooks.json`)
and Codex (`~/.codex/hooks.json`: a team repo has no local Codex hook file,
so the setup asks you to merge it there; it does nothing in repos without
the kit). Cursor has no kit hooks. To change a team file, edit it yourself.

## Share modes: what reaches GitHub

You pick one when you set a repo up. The agent asks.

| Mode | Agent files | Learning docs | Use it when |
|---|---|---|---|
| `agent` (default) | pushed | local | The team shares the agent context; learning docs are yours |
| `all` | pushed | pushed | Everyone, including new people, should get both |
| `learning` | local | pushed | You want people to learn the system, but keep your agent setup private |
| `none` | local | local | Nothing about agents or learning docs may reach the remote |

**Agent files** are every `AGENTS.md` and pointer file (`CLAUDE.md`),
every file ending in `.agentk.md` outside the learning docs, and the
folders `.agents/`, `.claude/`, `.codex/`, `.githooks/`.

How it works:

- A pushed file is a normal tracked file.
- A local file is ignored through `.git/info/exclude`. That file sits inside
  `.git/` and is never committed, so not even the ignore rule shows up on
  GitHub. In `learning` and `none` mode the kit also keeps its line-ending
  rules in `.git/info/attributes` instead of `.gitattributes`.
- `check.sh` guards it before every commit: in a local mode it blocks a
  commit that tracks or stages an agent file (for example after
  `git add -f`). In `agent` mode it does the same for learning docs.
- Local files exist only on that machine. A fresh clone, another computer
  or a teammate does not get them; back them up yourself if they matter.

Change the mode of a repo later:

```bash
sh ~/agent_dev_kit/install.sh --share none .
```

The install rewrites the rules and, when files that are now local are still
tracked, prints the `git rm -r --cached ...` command that stops tracking
them (the files stay on disk). Run it, then commit.

When teammates committed those files, the install prints a **WARNING**
instead: the commit that stops tracking them deletes them for everyone who
pulls it. Use `--share agent` or `all` if the team should keep them; add
`--confirm-untrack` only when the team agreed.

## Words used here

- **Unit**: a folder you work inside as a whole: a service, a package, an
  app, an experiment. A unit with at least `MAP_MIN_FILES` code files
  (default 15) or `MAP_MIN_LINES` code lines (default 1500) gets a
  `README.agentk.md` and an `AGENTS.md`; a smaller one is a row in a map.
- **Map**: an `AGENTS.md` file. It points to detail; it does not hold it.
- **Skill**: a `SKILL.md` file of instructions an agent follows when you
  name it (`docs-sync check`).
- **Kit-owned file**: copied from this kit and replaced on upgrade.
  **Repo-owned file**: written for your repo and never overwritten.

## Operating systems

Every kit command is a POSIX `sh` script that needs only `git`, `grep`,
`awk`, `sed` and `cksum`. The Stop hook also needs Python 3.9 or newer. CI
tests every push on macOS, Ubuntu, Fedora and Windows.

| | macOS | Linux (Fedora, Ubuntu, ...) | Windows |
|---|---|---|---|
| Where you type commands | Terminal | Terminal | **Git Bash** (comes with Git for Windows) |
| Install first | nothing (git comes with Xcode tools) | `git`, `python3` (Fedora: `sudo dnf install git python3`) | [Git for Windows](https://git-scm.com/download/win) and Python 3 |
| `.claude/skills` | symlink | symlink | copy, chosen by the install (`SKILLS_LINK="copy"`); with Developer Mode and `git config --global core.symlinks true` it can be a symlink |
| Global `agent-kit` skill | symlink, follows `git pull` | symlink, follows `git pull` | copy: run `install-global.sh` again after each `git pull` |
| Python name the hook uses | `python3` | `python3` | `python3`, `python` or `py`, whichever exists |

The commands below are the same on all three. On Windows, `~` is your user
folder (`C:\Users\<you>`), and you type them in Git Bash, not PowerShell
or cmd. Line endings are handled for you: the kit adds `.gitattributes`
rules that keep its scripts LF on Windows.

A repo set up on one OS works on the others. A repo in copy mode works
everywhere; a repo in symlink mode cloned on Windows without symlink
support is caught by `check.sh`, which tells you how to switch to copy mode.

## 0. Your own copy of the kit (once)

The kit lives at `git@github.com:ishu0505/agent_dev_kit.git`. Someone else
using it: fork it, or clone it and push it to your own GitHub repo.

## 1. One time on your computer

1. Clone the kit (any folder; the examples use `~/agent_dev_kit`):

   ```bash
   git clone git@github.com:ishu0505/agent_dev_kit.git ~/agent_dev_kit
   ```

2. Give every agent the `agent-kit` skill:

   ```bash
   sh ~/agent_dev_kit/install-global.sh
   ```

   This links `global-skills/agent-kit` into `~/.claude/skills`,
   `~/.agents/skills`, `~/.gemini/config/skills` (agy CLI) and
   `~/.gemini/antigravity/skills` (Antigravity IDE). On macOS and Linux
   these are links, so a `git pull` in the kit updates every agent. On
   Windows it copies them and says so; run it again after each `git pull`. Another agent folder:
   `AGENT_KIT_SKILL_DIRS="/path/to/skills" sh ~/agent_dev_kit/install-global.sh`.
   Remove: `sh ~/agent_dev_kit/install-global.sh --remove`.

3. Restart the agents that were open, so they load the new skill.

## 2. Start a new project from a goal

1. Make the folder a git repo:

   ```bash
   mkdir my-app && cd my-app && git init
   ```

2. Open your agent in that folder and type:

   - Claude Code or agy: `/agent-kit setup`
   - Codex: `$agent-kit setup`
   - Codex, Cursor, Muse, Antigravity: `agent-kit setup`
   - any other agent: `Read ~/agent_dev_kit/BOOTSTRAP.md and follow it.`

3. The agent sees an empty repo and says "case B, new project". Confirm.
4. Answer its questions, one at a time: the goal, the first milestone, the
   stack, the planned parts, the constraints, and what may go to GitHub
   (the **share mode**; see "Share modes"). Each question is in plain words
   and comes with choices, so you mostly pick a number:

   ```
   Which coding agents do you use here?
     1. Claude Code only (recommended: I found .claude/ and no other agent)
     2. Claude Code and Codex
     3. Claude Code, plus Gemini CLI or Antigravity
     4. Something else: type your own answer
   ```

   Claude Code shows these as a choice box; Codex, Gemini CLI and other
   agents print a numbered list. The last choice is always your own words.
   "Not decided yet" is recorded as an open question. The first question
   also offers "use your proposed answers for everything", which jumps to
   the summary. To skip a question, say it up front:
   `/agent-kit setup, share mode none`.
5. Read the file list it proposes and say OK.
6. It runs `install.sh`, then writes `PLAN.agentk.md`,
   `DECISIONS.agentk.md`, the root `AGENTS.md` and `KIT.agentk.md`, and runs
   the checks.
7. Review the changes, then commit them yourself (or ask the agent to).

Later, when you start a unit (say `services/api/`), ask for `scaffold`; the
unit gets its map, and `check.sh` stays green.

## 3. Add the kit to an existing project

1. Open your agent in the project root.
2. Type `agent-kit setup` (`/agent-kit setup` in Claude Code).
3. The agent reads the code and build files and reports, in under 30 lines,
   the units, commands and conventions it found. Confirm it says "case A".
4. Answer its questions: each has the agent's proposed answer first, a few
   other choices, and "type your own" last. One is the share mode (see
   "Share modes"); one confirms that the kit names its own files
   `*.agentk.md` and leaves your `README.md` files alone.
5. Approve the file list and the settings table (each setting with your
   answer and what it means in plain words). It installs the kit and
   writes the maps, the kit's detail docs, the config and the first
   decisions. None of your existing files change.
6. It asks whether to write learning docs now. Say "overview only" for a
   quick start, or "all" for every unit and flow.
7. Review and commit. Files the share mode keeps local never show up in
   `git status`.

## 4. Upgrade a repo to a newer kit

1. Update the kit: `cd ~/agent_dev_kit && git pull`. On Windows, then run
   `sh ~/agent_dev_kit/install-global.sh` again (the global skill is a copy).
2. In the repo, type `agent-kit upgrade`. For a deterministic upgrade from a
   specific kit checkout, run `sh /path/to/agent_dev_kit/upgrade.sh repo /path/to/repo`.
   For an installed workspace, run `sh /path/to/agent_dev_kit/upgrade.sh workspace /path/to/workspace --all`
   (or name its repo aliases). The source version and target are printed and
   older sources cannot downgrade newer installations. Workspace commands use
   their recorded kit source unless invoked directly from another source checkout.
   For older workspace installs, use the source `upgrade.sh`; if an older
   installed workspace command exited mid-upgrade, rerun the source script to
   finish updating the workspace and its repos.
   Claude and Codex also
   warn after tools target paths outside the session repo or registered workspace,
   including another worktree. The warning is advisory and does not prevent the tool.
   In a team repo using global Codex hooks, merge the `PostToolUse` entry from
   `templates/config/codex-hooks.json` into the global hooks file. This upgrade
   leaves team-owned and global settings untouched.
3. It runs house cleaning first (see "House cleaning"), then compares
   `.agents/kit/VERSION` with the kit's `VERSION`, reads `CHANGELOG.md`, and
   runs `install.sh`. During that install step, your config, maps,
   decisions and settings stay byte for byte. Skills are handled as in
   "Your skills are safe".
4. It lists anything partial or missing and asks only about that.
5. **From kit 0.5 or older**, the kit's files still have plain names
   (`DECISIONS.md`, a unit's `README.md`). Nothing breaks: the old names
   keep working. The agent lists the kit's files, asks you which unit
   `README.md` files the kit wrote and which are yours, and offers to rename
   the kit's files to `*.agentk.md` (with `git mv`, so history follows).
   Say no, and it keeps the old names.
6. **From kit 0.16 or older**, the agent offers to move any kit-only setup
   decisions from project lineage into **Setup decisions** in the command
   card. Choose which to move. The move keeps existing IDs and links
   working. Active settings stay in `.agents/agent-kit.conf`.
7. Review the changes and commit.

## Your skills are safe

The kit brings thirty-four skills: `lineage`, `scaffold`, `docs-sync`,
`learning-docs`, `wrap-up`, `catch-up`, `explain-diff`, `explain-d-ez`,
`explain-d-in`, `write-doc`, `todo`, `handoff`, `ws-goals`, `use-adkit`, `chat-style`, `orca`,
`orca-pod`, `orca-dig`, `pod-add`,
`contract-map`, `organize-braindump`, `reframe`, `sharpen`, `arch-emulator`, `repo-md-sync`, `portfolio-update`, `force-learn`,
`force-learn-deep`, `interrogate`, `blast-radius`, `formal-verify`,
`correct`, `architect`, `refactor`. A skill with any
other name is never touched. For these, `install.sh` records a fingerprint of each one it installs
(`.agents/kit/skills.sum`) and on every later run:

| The skill in your repo | What the install does |
|---|---|
| is missing, or exactly the kit's version | installs the kit's version |
| you never edited it | replaces it with the new kit version |
| you edited it, and the kit has no newer version | keeps yours |
| you edited it, and the kit has a newer version | keeps yours; puts the new kit version in `.git/agent-kit/incoming/<skill>/`; the agent asks you whether to merge it in |
| it was your own before the kit (same name, different content) | keeps yours, and the agent asks whether it is your own |
| it is listed in `OWN_SKILLS` | never touched, no update offered |

Mark a skill as yours in `.agents/agent-kit.conf`:

```sh
OWN_SKILLS="lineage scaffold"
```

The kit offers each update once. `.git/agent-kit/incoming/` is inside
`.git`, so it is never committed and agents do not load it as a skill.

## House cleaning

Before setting the kit up in an existing project, and before every upgrade,
the agent tidies the repo with you. Run it on its own any time:
`agent-kit cleanup` (`/agent-kit cleanup` in Claude Code and agy,
`$agent-kit cleanup` in Codex).

1. **Inventory.** `inventory.sh` lists every agent and doc file in groups:
   maps and pointer files, other agents' rule files (`.cursorrules`,
   `.cursor/rules`, Copilot), skills, commands, hooks and settings,
   decisions and plans, learning docs, other Markdown. For each: tracked or
   not, last commit, size, and notes such as "not changed in 200 days",
   "same content as X", "same name as a kit skill". It changes nothing.
   You can run it yourself:

   ```bash
   sh ~/agent_dev_kit/templates/kit/inventory.sh .
   ```

2. **Proposal.** For each file the agent proposes **keep**, **merge** (into
   `AGENTS.md` or `DECISIONS.agentk.md`, then remove; only for agent files,
   never your docs), **own** (a skill that goes
   into `OWN_SKILLS`), **remove**, or **leave alone** (data and generated
   output, one answer per folder), with a reason.
3. **One group at a time.** You answer each group; you can change any
   action. No existing skill is touched without your yes.
4. **Apply.** Only what you approved. Tracked files go with `git rm`, so
   they can come back from history. Nothing is committed.
5. **Record.** One decision lists what was kept, merged and
   removed, and why.

## 4b. Move a repo with a hand-made setup onto the kit

For a repo that already has maps and checks but no `.agents/kit/` (for
example one with its own pytest docs checks and its own Stop hook):

1. Open the agent in the repo and type `agent-kit upgrade`.
2. It installs the kit next to the old setup, then lists what the kit now
   does that the old setup also does: old check tests, old hook scripts,
   old hook entries in `.claude/settings.json` and `.codex/hooks.json`.
3. Say yes or no to removing each one. Keep a repo-specific check the kit
   does not replace; it can stay in the test suite.
4. It fills `.agents/agent-kit.conf` from the old setup (unit folders,
   ledger path, line limits) and runs `sh .agents/kit/check.sh`.
5. Review and commit.

## 5. A teammate clones a repo that has the kit

Everything is in git except one setting. Run once in the clone:

```bash
git config core.hooksPath .githooks
```

(If the repo uses pre-commit, lefthook or husky, their own install step
does it instead.)

Until then, `check.sh` reminds them. On Windows they type it in Git Bash.
If the repo uses symlink mode and their Windows clone cannot make symlinks,
`check.sh` says so and gives the two commands that switch the repo to copy
mode.

## 6. Everyday use

| You want to | Type | Notes |
|---|---|---|
| Check fast, no AI | `sh .agents/kit/check.sh` | Seconds. The pre-commit runs it with `--staged`, which blocks only what the commit breaks |
| Finish a task | `wrap-up` | Checks (and the maps' `## Run` / `## Check` commands in `RUN_COMMANDS_MAPS`), docs of this branch, asks before refreshing stale learning docs, writes the PR section |
| Document code you wrote yourself | `catch-up` | Explains each change, asks what it is for, proposes docs and docstrings; applies only what you approve |
| Understand a branch or PR | `explain-diff` | Background, intuition, code walkthrough, five-question quiz. `--post` puts it in the PR |
| Write or improve a document | `write-doc` **`NEW in 0.27.0`** | Follows the writing standard (`writing-style.agentk.md`). It changes one of your own docs only when you name the file and approve the change |
| The same, in plain words | `explain-d-ez` | About 80% of ASD-STE100; six questions from easy to hard. `--post` puts it in the PR |
| The same, as a live diff simulator | `explain-d-in` **`UPDATED in 0.21.0`** | Live Before vs. After packet/state simulator, `+ NEW` / `~ CHANGED` / `- REMOVED` graph badges, 🦡 Honey Badger edge-case switches, bidirectional code-hunk links, and a clickable quiz. A private Artifact in Claude Code; a local HTML file elsewhere |
| Catch up after a pull | `docs-sync pulled` | Checks the docs and learning docs against other people's commits since the last check |
| Know if code and docs agree | `docs-sync check` | Report only. Reads only docs whose anchors changed (`since main` by default) |
| See what may be stale | `sh .agents/kit/stale.sh` | No AI. Each doc whose code changed since the doc did |
| Make the docs match the code | `docs-sync fix` | Never changes code. Asks you when a change breaks a decision |
| See that the kit is in use, and what the agent used | every reply | Every reply starts with `agent-kit 0.15.0 · level: repo · map: AGENTS.md` and ends with `agent-kit used: maps ... · skills ... · tools Read ×3, Bash ×2`. The level says repo, workspace, or both. A per-prompt hook asks for it in Claude, Codex, Gemini and Antigravity; Cursor reads the ask in the root map. The tools count is the agent's own. First reply only: `SESSION_BANNER="first"`; off: `"off"` |
| Load the kit by hand in a chat | `/use-adkit` (Codex: `$use-adkit`) | Before or inside a prompt, when a reply had no `agent-kit` line (Cursor, or hooks that did not run). Reads the maps, says the session line, then does the prompt |
| Switch chat reply style (`direct`, `flight` or `native`) | `/chat-style` **`NEW in 0.26.8`** | Only when you name it (`/chat-style direct\|flight\|native\|reset\|status`, Codex `$chat-style`; with no argument it asks which one). Sets zero-fluff `direct` replies, `flight` replies that teach in simple English (**`NEW in 0.27.0`**), or default `native` replies for **only the current session** (isolated by session ID across open tabs); set `CHAT_STYLE` in `workspace.conf` or `agent-kit.conf` for workspace/repo defaults |
| Which repos and agents use the kit | `agent-kit doctor [folder]` | Read only. For each repo in a folder (a Cursor workspace too): kit version or "no kit", level, and per agent its wiring and last session from the local session log |
| Which repos have stale docs | `agent-kit doctor --stale [folder]` | Read only, no tokens. Adds, per repo, the docs behind their code and any stale `orca` / `orca-pod` simulators; run `docs-sync` in the repos it lists |
| Update your README and other docs | `repo-md-sync` | Only when you ask. Lists the Markdown files people wrote (never `.agentk.md` or agent files) with how much code changed since each; you pick the files, then approve each file's edits. Never commits. No other skill starts it; `docs-sync` only names it under its "Your docs" table |
| Learn the system | `learning-docs` | First time: all, or overview only. Later: `learning-docs stale` |
| Simulate the repo's flows & failure branches | `orca` **`NEW in 0.21.0`** | Only when you name it (replaces `interactive-docs`). Compresses all learning docs (or `AGENTS.md` + code) into one tabbed simulator in `learning_docs/orca/index.html` with moving SVG packets, fact bubbles, live payload diffs, and 🦡 Honey Badger chaos switches. `orca sync` updates it; `wrap-up` and `docs-sync` ask when stale |
| Mount sibling repos zero-copy (no worktrees) | `pod-add` **`NEW in 0.21.0`** | Only when you name it (`pod-add ../frontend ../ai-backend`, `pod-drop`, `pod-open codex`). Links repos in-place without copies or `git worktree` drift, syncing `.claude/settings.local.json` (`additionalDirectories`), `<name>.code-workspace`, and `--add-dir` launches |
| Draw a contract diagram & exact data shapes | `contract-map` **`NEW in 0.22.0`** | Only when you name it (`/contract-map`, Codex `$contract-map`, or `draw-contract`). Read-only Mermaid diagram + typed request/response/event shapes cited to `repo/file:line` + provider/consumer mismatch check, for one repo or across workspace/pod repos |
| Have the agent restate your goals & problem before coding | `organize-braindump` **`NEW in 0.22.1`** | Only when you name it (`/organize-braindump`, Codex `$organize-braindump`). Restates in the agent's own words what it thinks your goals are and what problem you are trying to solve |
| Learn expert terms & analogies for a fuzzy idea before building | `reframe` **`NEW in 0.26.6`** | Only when you name it (`/reframe`, Codex `$reframe`). Disambiguates what problem you are solving, gives 8–12 ranked expert terms with verified links, borrows analogies from neighboring fields (and where they break), and rewrites your description |
| Make a prompt deeper (not bigger) before sending it | `sharpen` **`NEW in 0.26.6`** | Only when you name it (`/sharpen`, Codex `$sharpen`). Identifies what a top pro would do, rawest source material, methods/tools, and external proof, then rewrites your prompt without executing the task |
| Simulate flows across multiple repos end to end | `orca-pod` **`NEW in 0.21.0`** | Only when you name it (`/orca-pod`, Codex `$orca-pod`). Connects `frontend`, `backend`, `ai-backend`, `infra`, etc. into one multi-repo swimlane simulation (`.agent-workspace/orca/index.html` or `~/.agent-kit/orca/`) with HTTP/queue/SSE stream packets and `⚠️ Contract Mismatch` bubbles |
| See how the system scales | `arch-emulator` | Only when you name it. Read only: what fills up first as load grows, latency per request path, pros and cons of each tool (queues, HTTP, databases), gaps, tests to run, fixes (quick, medium, long term). A dated report and a page with a load slider in `learning_docs/architecture/` |
| Make sure you deeply understand a PR, feature, bug, file, learning doc or concept | `force-learn` | Only when you name it (`/force-learn`, Codex `$force-learn`). Incremental teaching + open-ended/MCQ quizzes, references `learning_docs/` for big-picture gaps, tracks mastery in `.agents/work/learn-<slug>.agentk.md` |
| Same, explaining in your own words (no MCQs) | `force-learn-deep` | Only when you name it (`/force-learn-deep`, Codex `$force-learn-deep`). Free-recall (Feynman) mastery check: you explain in your own words, the agent pinpoints gaps and missed edge cases, links `learning_docs/`, and re-tests until every checklist item is solid |
| Try to break a branch or PR before merge | `interrogate` | Only when you name it (`/interrogate`, Codex `$interrogate`). Adversarial diff review across any language: hunts for races, edge cases, contract breaks, silent failures, and leaks, keeping only findings proven by a run or exact trace |
| Check what else a change could break | `blast-radius` | Only when you name it (`/blast-radius`, Codex `$blast-radius`). Maps direct and hidden dependents (`AGENTS.md`, `Hidden links`, workspace maps) and proves the key safety claim by running code |
| Formally verify critical code (TLA+, SMT, Lean 4) | `formal-verify` | Only when you name it (`/formal-verify`, Codex `$formal-verify`). Accepts a PR link/number, diff, file, or flow; checks whether formal verification is warranted first, then runs `create` (with `sync_commit`), `maintain` (drift vs. real bugs), or `statechart` (Mermaid + shortest counterexample paths) |
| Stop agents from repeating the same mistake | `correct` | Only when you name it (`/correct`, Codex `$correct`). Pushes recurring mistake classes up the enforcement ladder (architecture → types/compiler → lint/CI → tests → docs last) instead of adding more prose to `AGENTS.md` |
| Settle data shapes & module boundaries before coding | `architect` **`NEW in 0.20.0`** | Only when you name it (`/architect`, Codex `$architect`). Traces touched systems, sketches two competing designs (types, signatures, state ownership), and recommends the simplest shape with minimum caller load before any code is written |
| Refactor safely without changing behavior | `refactor` **`NEW in 0.20.0`** | Only when you name it (`/refactor`, Codex `$refactor`). Pins behavior with characterization tests first, asks for your approval before deleting dead code or legacy APIs (checking `Hidden links` and workspace maps), follows `coding-standard.agentk.md`, migrates callers in small green steps, and proves equivalence + lower reader load |
| Record a decision or a result | `lineage` | It asks why, what else, evidence, what would reverse it |
| Add a service, package or experiment | `scaffold` | Creates its README, map and pointer files |
| See if the kit is installed | `agent-kit check` | Runs `check.sh`, or offers setup |
| See what waits | `agent-kit status` | Checks, the catch-up queue, other people's commits, stale docs |
| Track multi-repo goals across a workspace | `ws-goals` **`NEW in 0.25.0`** | Multi-repo goals in `GOALS.agentk.md` that fan out into per-repo `TODO.agentk.md` items in dependency order, with live child status and numbered handoff packets in `.agent-workspace/goals/` so each repo stage stays token-efficient |
| Set up a folder of several repos | `agent-kit workspace` | One map for the folder, one question per repo without the kit (see 6b) |
| Commit with no docs needed | put `[no-docs]` in the message | The commit stays out of the catch-up queue |
| Tidy agent and doc files | `agent-kit cleanup` | Inventory, then one question per group; nothing removed without your yes |
| Edit a repo skill | edit it in `.agents/skills/` | In copy mode, then run `sh .agents/kit/sync-skills.sh` |
| Work on a long task | ask for the task; the agent opens a task file | It opens one when the work spans sessions or parts, needs your OK on a plan, or is an investigation to keep; say "no task file" to skip. `sh .agents/kit/task.sh list` shows open tasks |
| Save an idea for later | "add to todo: ..." (the `todo` skill) | Picks the category, adds where it came from and refs to files or folders. "what's in todo" lists them; "start T-007" reads its refs as context; "T-007 is done" deletes it. `sh .agents/kit/todo.sh list` works without an agent |
| Find what agents should skip | `sh .agents/kit/candidates.sh [folder]` | No AI, read only. Test data, generated code, big data files, old copies. You confirm each row before it goes in a map |

### Offer portfolio updates for a project

Run these in the source project. Use the local path to your portfolio
checkout and the ID of the existing project entry on the site.

```sh
git config --local agentkit.portfolioRepo "/absolute/path/to/portfolio"
git config --local agentkit.portfolioProject "example-project"
```

When a verified change affects that entry, `wrap-up` shows the proposed
site edits and asks whether to apply them. You can also request
`portfolio-update` directly. The settings stay in your local Git config.
To turn offers off for this project, run
`git config --local --unset agentkit.portfolioProject`.

### How to see and call skills in each agent

Start a new session after installing or changing a skill: agents read
skills when a session starts.

| Agent | List skills | Call a skill |
|---|---|---|
| Claude Code (CLI and app) | type `/` (skills show in the menu) or `/skills` | `/agent-kit setup`, `/docs-sync check` |
| Codex CLI | `/skills` | type `$` and pick it: `$agent-kit setup`, `$docs-sync check` (skills are not in the `/` menu) |
| Antigravity CLI (`agy`) | `/skills` inside a session | `/agent-kit setup`, or name it in plain words |
| Cursor, Muse | the skills panel / `muse skills list` | name it in plain words: `agent-kit setup` |

Every agent also picks a skill by itself when your request matches its
description ("set up the agent kit in this repo"). If a skill does not show
up, check the link: `ls -L ~/.claude/skills/agent-kit`.

### What runs by itself

- **Before every commit**: `.githooks/pre-commit` runs `check.sh --staged`.
  Only problems this commit causes block it (a map it edits, a path it
  deletes, a unit it adds code to); someone else's broken map does not, so
  nobody needs `--no-verify`. A failure prints the fix.
- **After every commit**: `.githooks/post-commit` queues a commit that
  changed code but not the docs above that code (usually code written by
  hand). The next agent session says so in one line, and `catch-up` works
  through the queue with you. It never blocks.
- **After a pull or merge**: `.githooks/post-merge` says in one line when
  other people's commits changed code since the docs were last checked.
- **When an agent session starts** (Claude Code, Codex and Antigravity): one line each
  about the queue, other people's commits since the docs were last checked
  (`pulled.sh`; it works without git hooks, so a rebase or a GUI pull counts
  too; your other commit emails go in `SELF_EMAILS`) and stale learning
  docs (kept per worktree), only when there is something. The agent
  offers `docs-sync` with scope `pulled`.
- **After every agent turn** (Claude Code; Codex if its hooks are on;
  Antigravity through `.agents/hooks.json`): the
  Stop hook compares `git status` with the last turn. Nothing changed:
  nothing runs. Something changed: `check.sh` for those files only, and a
  docs reminder only when a file a map names changed, a file was added to
  or removed from a folder a map names, or an interface file changed
  (`INTERFACE_GLOBS`). It asks once per file, and editing the README or map
  above the file satisfies it. Learning docs whose code changed are noted
  for `wrap-up`, never blocking. Until the root map first exists (setup
  not finished), a missing root map does not block: the user gets one
  notice per session. `check.sh` run by hand stays strict.
- **In CI** (`install.sh --ci`): `check.sh --ci`, and on a pull request
  `--since <base>`, so the branch is judged on its own changes.
- **At the end of a task**: the root map tells the agent to run `wrap-up`.
- **Hidden links**: when a turn changes the first file of a map's "Hidden
  links" row and not the second, the Stop hook names the second file once
  per session, so the agent checks it in the same task.
- **Task files**: the session start names open task files. When a turn
  changes code and the active task file of the branch was not updated in
  this session, the Stop hook asks once to update it.

### Task files: when, and what happens to them

- **When.** The agent decides with one rule from the root map, and tells
  you: the work will take more than one session, changes more than one part,
  needs your OK on a plan, or is an investigation whose findings you want to
  keep. Small fixes, questions and doc fixes get no task file. You can always
  say "make a task file" or "no task file".
- **While working.** After each step the agent updates Found, Decisions,
  Done and Next. A new session, or another agent, continues from the file.
- **Several tasks.** One file per task; each records its branch. When two
  tasks change the same code, give each its own git worktree.
- **At the end.** `wrap-up` offers `lineage` for lasting decisions,
  proposes the map rows the task taught (each needs your yes), then deletes
  the file, or keeps it paused if steps remain.

### Pause and resume across agents

Ask the agent to use the handoff skill when you take a break. It updates the
current task with a few lines of progress, verification and next step, then
runs `sh .agents/kit/handoff.sh pause <task-name>`. Open the folder it prints
in any supported CLI and paste `Resume repo handoff <id>`. The workspace
equivalent is `sh .agent-workspace/kit/handoff.sh pause <task-name>`, using
workspace tasks created with `sh .agent-workspace/kit/task.sh --workspace new
<name>`. A workspace resume prompt says `Resume workspace handoff <id>`.

Run the scope's `handoff.sh list` to find saved handoffs and recover existing
task notes if a session ended before a handoff was saved. If a record is invalid,
inspect the task and run `handoff.sh recover <task-name>` in its scope. This
also repairs the saved folder or scope after a task is moved. The task files
and handoff IDs are local. The workspace list includes its registered worktrees.

Quota observation saves a handoff at 85% used in either supported five-hour
or weekly window; set `HANDOFF_THRESHOLD="80"` to change the threshold in
`.agents/agent-kit.conf` or `.agent-workspace/workspace.conf`. Codex observes
quota on its Stop hook when the current session transcript contains the rate
limit event. For Claude Code and Antigravity, add the following to your custom
status-line script, where `KIT_PATH` names this kit's source checkout. Preserve
your existing status-line command and pass the same input JSON to both.

```sh
input=$(cat)
printf '%s' "$input" | sh "$KIT_PATH/templates/kit/handoff.sh" observe claude
# For Antigravity, use observe agy instead.
```

The observer uses only provider-reported quota fields. Some plans have no
supported quota reading; manual pause and the local list still work.
If more than one task is active, explicitly pause the task you want to save.
A handoff points to your task notes; the agent still needs to keep them current.
The pause marker is separate from the task notes so concurrent progress stays intact.
For legacy notes without a `Task-ID`, close the existing task with `task.sh close`
before creating another task under the same name. If you manually delete and
recreate the note, its filename alone cannot identify the replacement.

### How to measure whether it helps

The research on context files is mixed: short facts written by people help a
little, and long text written by an AI can make agents worse. So measure in
your own repo:

1. Pick two or three real tasks with a known correct result.
2. Run each with the kit as it is; note whether the result was right, and
   its cost (Claude Code: `/cost`).
3. Add the warning rows and use task files.
4. Run the same tasks again, from a fresh session each time.
5. Keep the rows that helped; remove the ones that did not.

## 6b. A folder of several repos (a workspace)

When your repos work together (a frontend and its API, say), put them in one
folder and set the folder up as a workspace. In that folder, say:

    agent-kit workspace        (or: Read <agent_dev_kit>/WORKSPACE.md and follow it)

- **Batch upgrades, installs, checks and repo skills**: from the workspace
  root, `agent-kit upgrade [repo...]` (`workspace.sh upgrade`) upgrades the
  workspace and all or named kit repos (offering to install missing repos
  without auto-installing, and skipping declined repos);
  `agent-kit check [repo...]` (`workspace.sh check`) runs `check.sh` across
  repos; and naming repos or explicit `all` runs repo skills like
  `docs-sync check` across them with one summary.
- **The folder gets one map**, `WORKSPACE.agentk.md`: each repo's role, its
  kit status and the file to read first; a short `System flow`, a
  `Task routing` table (goal type → repos in order → usually skip),
  confirmed `Lookalikes`, the contracts between the repos; and the rules.
  `CLAUDE.md` and `AGENTS.md` beside it point to it. Claude Code
  also reads it when it starts inside a repo there (it reads `CLAUDE.md` in
  every parent folder). Codex gets a local pointer in each repo with the
  kit.
- **One question per repo without the kit**: install (beside the team's
  files for a team repo), not now, or never. "Never" is a note in that
  repo's `.git` folder, so nothing changes in the repo and nothing reaches
  the team. The agent then keeps a short "light map" of that repo in
  `.agent-workspace/maps/`, never inside the repo.
- **Bring or link repos in** with `agent-kit workspace add <url|path>...` (or
  `pod-add <path>...`), or clone them in by hand and run
  `agent-kit workspace scan`.
- **The same repo in several workspaces (zero-copy by default)**: `add` links
  a local repo in-place (`REPOS="alias=path"` in
  `.agent-workspace/workspace.conf`) without copying files or creating a `git
  worktree`, and syncs `.claude/settings.local.json`
  (`permissions.additionalDirectories`) plus `<name>.code-workspace` (`pod-open
  codex|agy` launches CLIs with `--add-dir`; pass `--worktree` or `--clone`
  when you want a separate checkout). `agent-kit workspace drop <repo>`
  (`pod-drop`) detaches a repo without deleting its code; `agent-kit workspace
  where` lists every workspace holding or linking a repo; `orca-pod` builds an
  end-to-end cross-repo simulator in `.agent-workspace/orca/index.html`. OS
  symlinks are not supported.
- **Workspace-level skills & repo routing (`NEW in 0.22.0`)**: `workspace.sh init`
  installs all kit skills at the workspace root (`.agents/skills/` and
  `.claude/skills`), so `pod-add`, `orca-pod`, `contract-map`, and single-repo
  skills work directly from the workspace folder. Mentioning one or more repo
  aliases in your prompt (or passing them as arguments) routes the skill to
  those repos; if ambiguous, the agent asks instead of running across every
  linked repo.
- **Start the agent in the workspace folder** for a change across repos:
  after each turn, every repo with the kit is checked, and a change to a
  provider file in `LINKS` (for example `backend:openapi.yaml>frontend:src/api`
  in `.agent-workspace/workspace.conf`) reminds the agent to check the
  consumer.

## 7. Change the kit itself

1. Edit the templates (`templates/`), skills or scripts.
2. Run `sh tests/run.sh` (parallel suites in throwaway repos; needs sh, git,
   Python 3). Use `sh tests/run.sh --list` to see the suite names or
   `sh tests/run.sh upgrades` to run one suite. Pushing runs them on macOS, Ubuntu, Fedora and Windows
   (`.github/workflows/test.yml`).
3. Bump `VERSION`, add a `CHANGELOG.md` entry saying what an upgrading repo
   must do, and run `python3 guide/build.py`.
4. Commit and push. Repos pick it up with `agent-kit upgrade`.

## Limits

- The Stop hook finds changes with git, so it covers shell edits and
  subagents. The SessionStart hook is set up for Claude Code only; without
  it, the first stop of a session treats files that were already changed as
  changed by the agent. Codex's hook input is not verified; Cursor, Muse and
  Antigravity rely on the pre-commit check and CI.
- Paths in prose are checked when they look like paths (a `/`, or a known
  file extension). End a line with `<!-- agent-kit: skip -->` to leave it
  out. Behaviour (defaults, flows) is checked by `docs-sync`, which is
  agent work.
- The Stop hook needs Python 3.9+; without it the hook steps aside and the
  pre-commit check still runs.
- On Windows, the Stop hook depends on how each agent runs hook commands;
  only the pre-commit check is guaranteed there.
- `docs-sync` and `learning-docs` are agent work; their quality depends on
  the agent reading the code. The checks are the part that is guaranteed.
- Warning rows are only as true as the facts you confirmed. `check.sh`
  catches a path that is gone; `docs-sync` asks whether an old folder is in
  use again. Hidden links are never guessed: models predict what a change
  breaks poorly from code alone, so the kit keeps only links people know.
