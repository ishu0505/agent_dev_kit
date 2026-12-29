# Plan

Kit `0.21.0` shipped `T-011`, `T-012`, `T-013` and `T-015`
(see `CHANGELOG.md` and `docs/plans/orca-pod-and-simulators.agentk.md`); kit
`0.22.3` shipped `T-016` (`docs/plans/T-016-workspace-batch-commands.agentk.md`);
kit `0.23.0` shipped `T-017` (`docs/plans/T-017-orca-simulation-world.agentk.md`);
kit `0.24.0` shipped `T-018` (`docs/plans/T-018-orca-visual-v2.agentk.md`);
kit `0.26.8` shipped `T-026` (three-level `CHAT_STYLE` + `chat-style` skill; see `CHANGELOG.md`).
`T-025` (the learning tutor) moved to the separate
[pair-tutor](https://github.com/ishu0505/pair-tutor) repo, with a copy of the old tutor.
Add the next todo's section here when work starts.

## T-020: Save task handoffs before agent quota runs out

Implementation in progress. See [T-020 in the todo list](TODO.agentk.md#t-020-save-task-handoffs-before-agent-quota-runs-out) and the [reviewed concept brief](concepts_brief.agentk.md).

A large turn can consume the last of the quota before the model writes a handoff.
The kit needs a local checkpoint that can survive that case.

1. Verify which quota updates each CLI exposes and when the kit can observe them. Cover five-hour and weekly windows, account differences, and missing or stale readings. Start with [Claude Code status-line fields](https://code.claude.com/docs/en/statusline), [Codex App Server rate limits](https://learn.chatgpt.com/docs/app-server), and [Antigravity quota output](https://antigravity.google/docs/cli/commands/usage/).
2. Reuse the existing task file. Keep the handoff short: record the task ID, repo or workspace, worktree, branch, pointers to existing maps, plans, decisions, artifacts, tests and tickets, and a few lines of progress, blockers and next step. Record the last verified result and the last save time. Resolve pointers and load only the relevant files on resume. Keep the checkpoint local and avoid including credentials or raw conversation logs. Copy no full file contents into the handoff or the resume prompt.
3. Keep the existing task progress notes current during work. Save a handoff automatically when the CLI first reports at least 85% of either the five-hour or weekly allowance used (15% or less remaining). Make the threshold configurable. Save on demand when the user asks to pause at any usage level. Both triggers use the same record and resume instructions. Test readings immediately below and at the threshold, repeated readings, window resets, and a cutoff before the provider returns another response. Use existing quota readings and task notes to avoid extra model calls.
4. After saving, show where to start the next session and give a two- to five-word prompt to paste into Claude Code, Codex, or Antigravity. For a repo task, show the exact worktree path and `Resume repo handoff <id>`. For a workspace task, show the workspace root path and `Resume workspace handoff <id>`. Resolve the ID to the saved handoff within that scope.
5. Verify that a fresh session in a different CLI can resume from the saved file. Test both quota windows, concurrent worktrees, and plans that expose no usable quota reading. Confirm the prompt resolves the right handoff when several tasks are paused.

The current session reports the saved handoff, its scope, and the short resume prompt.

The first implementation adds local pause, resume and listing, provider quota
adapters and worktree discovery. Claude Code and Antigravity require a
status-line adapter to be enabled; supported Enterprise quota fields and live
cross-CLI behavior still need verification. The HTML view remains T-014.

### Local task views

Keep task and handoff records in their existing repo, worktree, or workspace scope. Generate the HTML from those records after a task or handoff changes. Use the workspace page when the session was launched in a workspace context, including a repo task opened through that workspace. Use the repo page for a standalone repo session. Resolve the workspace from the launch context so a repo linked to several workspaces updates only the one used for that session.

Give each task one row with its agent, last update, recorded state, repo or worktree, and branch. Show the exact folder and short resume prompt from the saved handoff. The task scope determines that prompt. A repo task listed on a workspace page still resumes with the repo prompt in its worktree.

Link to the task's plan, artifacts, todo, workspace goal, and Jira issue when the record supplies those references. Show the links that exist. Keep the HTML local and out of Git. Replace each page atomically and make concurrent refreshes read the latest saved records, so one agent's update cannot drop another task's row. A session start alone cannot tell us that an agent is still running.

Track the HTML view under [T-014](TODO.agentk.md#t-014-add-centralized-web-portal-hub-to-browse-all-agentkmd-docs-maps-learning-docs-and-simulations). T-020 should make the handoff discoverable from the repo and workspace even before the HTML view exists.

## T-027: Add 10-minute 4-bullet progress notifier for long-running agent tasks

**State: still in discussion** (not started; `Status: open` in [TODO.agentk.md](TODO.agentk.md#t-027-add-10-minute-4-bullet-progress-notifier-for-long-running-agent-tasks)).
Related: [T-020](TODO.agentk.md#t-020-save-task-handoffs-before-agent-quota-runs-out) (quota observation and local task checkpoints), `T-021` / `artemis-arma` (permission approval boundary), and [ayghri/i-have-adhd](https://github.com/ayghri/i-have-adhd) (low-friction status shaping).

### Goal under discussion

When any repo or multi-repo workspace running `agent_dev_kit` (across multiple servers, PCs, or a MacBook) executes a long-running coding task, broadcast a short, zero-fluff 4-bullet status update every ~10 minutes (plus immediate edge alerts) to one or multiple user-chosen platforms simultaneously.

### Refined design points under discussion

1. **Workspace + repo target routing (multi-platform fan-out, zero secrets in git)**:
   - Keep webhook URLs, bot tokens, and Apprise URIs strictly out of git in a local untracked credentials file (for example `.git/agent-kit/notify.local.conf` / `.agent-workspace/notify.local.conf` or `~/.agent-kit/notify.conf` per host), defining named profiles (`tg_me`, `slack_work`, `n8n_hub`).
   - Select active targets at **workspace level** (`.agent-workspace/workspace.conf`) or **repo level** (`.agents/agent-kit.conf`) via non-secret profile names: `NOTIFY_TARGETS="tg_me slack_work"` (fan out to several platforms at once; repo overrides workspace, or `+slack_team` appends to the parent list) and `NOTIFY_EVERY_SEC="600"`.
2. **Multi-machine & multi-repo header + deterministic 4-bullet body (no LLM prose)**:
   - Header line identifies machine and scope across servers/Macs: `🟢 [host:<hostname> · ws:<ws> · repo:<repo> (<branch>)] <agent> · <elapsed>m`.
   - `Now:` current step from `.agents/work/<task>.agentk.md` (`Next` / active step).
   - `Done:` most recent completed item from `.agents/work/<task>.agentk.md` (`Done`).
   - `Proof:` checks/tests status from `templates/kit/turn-state.sh`, `git diff --shortstat`, and `T-020` quota usage percentage.
   - `Need you:` `No — running` or immediate action needed (permission prompt, blocker question, or quota `>= 85%`).
3. **Platform transports (zero-dep POSIX `curl` + `n8n` hub + optional `Apprise` CLI)**:
   - **Built-in POSIX `curl` adapters** (no extra packages on remote Linux/macOS servers): **Telegram Bot API**, **Slack webhook**, **Discord webhook**, **`ntfy`**, and **generic JSON webhook (`n8n`)**.
   - **`n8n` central router pattern**: all servers/Macs can POST structured JSON to one `n8n` Webhook Trigger node, letting `n8n` fan out to **WhatsApp**, Slack threads, Telegram topics, or dashboards without copying chat credentials onto every dev server.
   - **Optional [Apprise CLI (`caronc/apprise`)](https://github.com/caronc/apprise) pass-through**: when `apprise` is installed, support any `apprise://` / native Apprise URI (`slack://`, `tgram://`, `whatsapp://` Meta Cloud API, `matrix://`, etc.) to cover 100+ services without maintaining platform SDKs in `agent_dev_kit`.
4. **Triggers and anti-spam deduplication**:
   - Periodic 10-minute check inside `turn-state.sh` tool hooks plus an optional lightweight background watcher so a single 15-minute build/test command or an idle permission prompt still alerts once.
   - Immediate edge-trigger on blocker/question, `T-020` quota threshold (`>= 85%`), or task completion (`stop-hook.sh` after runs exceeding the interval).
   - State-hash deduplication so an idle terminal sends at most one `"Paused / waiting on you"` ping and stays silent until activity resumes.
5. **Scope boundary vs. 2-way remote agent control**:
   - Keep `T-027` in `agent_dev_kit` focused on **1-way universal ground-truth status & blocker alerts** across Claude Code, Codex, Gemini CLI, and Antigravity.
   - For **2-way remote chat control and mobile Allow/Deny buttons** across multiple servers, pair or integrate with existing open-source bridges instead of building a PTY chat daemon inside `agent_dev_kit`: **OpenACP** (`@openacp/cli`, multi-agent Telegram/Slack/Discord via ACP), **Takopi** (`banteg/takopi`, Telegram + worktrees for Claude/Codex), **Happy** (`slopus/happy`, E2E mobile/web supervisor), or the standalone `T-021` (`artemis-arma`) approval service.

## T-028: Add /chat-style flight, a style picker and a /write-doc skill

In progress. See [T-028 in the todo list](TODO.agentk.md#t-028-add-chat-style-flight-a-style-picker-and-a-write-doc-skill).

1. `/chat-style flight`: a third style next to `direct` and `native`, for one chat, a repo or a workspace. It uses the 80% ASD-STE100 rules without the quiz.
2. `/chat-style` with no argument asks which style to use, instead of turning on `direct`.
3. `write-doc`: a skill that writes or improves a document by the writing standard. It changes one of the repo's own docs only after the user names it and says yes.
4. Dropped: an `adk` chat style. Most of the writing standard is about files and code comments, and its language rules are close to `flight`.

## Later

- `T-014` — Centralized web portal hub for all `*.agentk.md` docs, maps,
  learning docs, and simulations (idea in `TODO.agentk.md`; no plan file yet).
- `T-010` — Headless overnight docs runner (`sync-docs.sh --agent claude|codex|agy`):
  `docs/plans/T-010-headless-docs-runner.agentk.md`.
