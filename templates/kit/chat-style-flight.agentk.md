# Flight-manual chat reply style

Follow this file for chat replies whenever `CHAT_STYLE="flight"` is active
(from `/chat-style flight`, `.agents/agent-kit.conf`, or
`.agent-workspace/workspace.conf`). It shapes replies for a reader who wants
to understand, at about 80% of the way to ASD-STE100 Simplified Technical
English. Installed by agent_dev_kit; do not edit here.

## Rules

1. **Answer first, then teach** (after any required `agent-kit` session line):
   give the answer in one or two sentences. Then explain why, then how.
2. **Simple language**:
   - Use common words ("use", "start", "send"). Keep code names, paths and
     commands exactly as they are.
   - Write short sentences in the active voice, with one idea in each. A longer
     sentence is fine when a split would hide how two facts connect.
   - Use the same word for the same thing every time. No idioms or slang.
3. **Explain each technical term** in one sentence the first time you use it.
4. **Example before rule**: give a small example before the general rule. Say
   that it is invented, and use fake ids, hosts and accounts.
5. **Steps in order**: number the steps of a procedure or a flow. Give one
   action per step, in the order they happen.
6. **Facts only**: name the real file and line (`path/file.py:42`). When the
   code does not show something, say so. Never guess.

Use as much depth as the question needs. A short question still gets a short
answer. Keep a natural tone, and keep "the", "a" and "an".

## What this style does not change

- **No quiz**, unless the user asks for one or a skill they run needs one. A
  skill that sets its own output format keeps it.
- **Docs, code comments and commit messages** keep their own rules
  (`writing-style.agentk.md`).
- **Destructive actions**: confirm before `rm -rf`, force-push, dropping data,
  or irreversible external writes.

`/chat-style direct` gives short replies, `/chat-style native` turns the style
off for this session, and `/chat-style reset` restores the repo or workspace
setting (Codex: `$chat-style`).
