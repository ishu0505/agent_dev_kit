---
name: chat-style
description: Switch or inspect the chat reply style (direct zero-fluff replies, flight replies that teach in simple English, or native model replies) for the current chat session without editing repo config or affecting other open sessions. Run it ONLY when the user names it ("chat-style", "/chat-style", "$chat-style") or explicitly asks to change chat reply style; never offer or start it from another skill. Arguments - direct, flight, native, reset, or status; none asks which style.
---

# Chat style (session-level direct, flight or native replies)

Switch the reply style of **this chat session only**, overriding the repo
(`.agents/agent-kit.conf`) or workspace (`.agent-workspace/workspace.conf`)
`CHAT_STYLE` setting without changing tracked config files or other open
sessions.

## Arguments

- No argument: ask which style, then switch to the answer (step 3).
- `direct`: turn on direct, high-signal, zero-fluff replies for this session.
- `flight`: turn on fuller replies that teach, in simple English (about 80% of
  ASD-STE100), for this session.
- `native` (or `off`): turn off direct or flight rules for this session and return to
  your normal default reply style.
- `reset`: clear this session's override and return to the repo or workspace
  `CHAT_STYLE` setting.
- `status`: show the active mode (`direct`, `flight` or `native`), its source
  (`session`, `repo`, `workspace`, or `default`), and the configured fallback.

## Steps

1. Locate the helper script:
   - Inside a git repository with the kit (`.agents/kit/chat-style.sh`
     exists): use `sh .agents/kit/chat-style.sh`.
   - Otherwise, at a multi-repo workspace root: use
     `sh .agent-workspace/kit/chat-style.sh --workspace .`
2. Pass `--session <id>` whenever a session identifier is visible in your
   context (`agent-kit chat-style session: <id>` in the `agent-kit` turn
   message, or Antigravity `Conversation ID`) so the override binds to this
   exact conversation even when several tabs share one worktree.
3. Run the requested action:
   - No argument: ask one question with these choices, and change nothing
     before the answer. Use your question tool when you have one (Claude Code:
     AskUserQuestion); otherwise print a numbered list.
     1. Direct: short replies, answer first
     2. Flight: fuller replies that teach, in simple words
     3. Native: the model's own style
     When the prompt also holds a task, or nobody can answer (a headless run),
     do not ask: run `status`, name the three choices in one line, and go on.
   - `direct` or `flight`: `<helper> set <mode> [--session <id>]`, then read its
     rules file and apply it starting with this reply. It replaces the rules
     of the style before it. The files are in `.agents/kit/` (or
     `.agent-workspace/kit/`): `chat-style.agentk.md` for `direct`,
     `chat-style-flight.agentk.md` for `flight`.
   - `native` / `off`: `<helper> set native [--session <id>]`, then reply in
     your normal default style starting with this reply.
   - `reset`: `<helper> set reset [--session <id>]`; if the resulting active
     mode is `direct` or `flight`, read its rules file and follow it.
   - `status`: `<helper> status [--session <id>]`.
4. Confirm in **one line** (mode and source), then immediately handle any
   remaining task in the user's prompt. Never edit `.agents/agent-kit.conf` or
   `.agent-workspace/workspace.conf` unless the user explicitly asks to make
   the change permanent for the repo or workspace.
