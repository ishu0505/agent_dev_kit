---
name: chat-style
description: Switch or inspect the chat reply style (direct zero-fluff replies vs. native model replies) for the current chat session without editing repo config or affecting other open sessions. Run it ONLY when the user names it ("chat-style", "/chat-style", "$chat-style") or explicitly asks to change chat reply style; never offer or start it from another skill. Arguments - direct (default), native, reset, or status.
---

# Chat style (session-level direct vs. native replies)

Switch the reply style of **this chat session only**, overriding the repo
(`.agents/agent-kit.conf`) or workspace (`.agent-workspace/workspace.conf`)
`CHAT_STYLE` setting without changing tracked config files or other open
sessions.

## Arguments

- `direct` (default when called with no argument): turn on direct, high-signal,
  zero-fluff replies for this session.
- `native` (or `off`): turn off direct rules for this session and return to
  your normal default reply style.
- `reset`: clear this session's override and return to the repo or workspace
  `CHAT_STYLE` setting.
- `status`: show the active mode (`direct` or `native`), its source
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
   - `direct` (or bare `/chat-style`): `<helper> set direct [--session <id>]`,
     then read `.agents/kit/chat-style.agentk.md` (or
     `.agent-workspace/kit/chat-style.agentk.md`) and apply its rules starting
     with this reply.
   - `native` / `off`: `<helper> set native [--session <id>]`, then reply in
     your normal default style starting with this reply.
   - `reset`: `<helper> set reset [--session <id>]`; if the resulting active
     mode is `direct`, read `chat-style.agentk.md` and follow it.
   - `status`: `<helper> status [--session <id>]`.
4. Confirm in **one line** (mode and source), then immediately handle any
   remaining task in the user's prompt. Never edit `.agents/agent-kit.conf` or
   `.agent-workspace/workspace.conf` unless the user explicitly asks to make
   the change permanent for the repo or workspace.
