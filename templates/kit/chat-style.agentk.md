# Direct chat reply style

Follow this file for chat replies whenever `CHAT_STYLE="direct"` is active
(from `/chat-style direct`, `.agents/agent-kit.conf`, or
`.agent-workspace/workspace.conf`). It shapes replies for fast scanning and
low cognitive load. Installed by agent_dev_kit; do not edit here.

## Rules

1. **Lead line 1 with the answer, action, or outcome** (immediately after any
   required `agent-kit` session line):
   - Cut preambles ("Great question", "Let me look into...", "Sure!"),
     mid-turn tool narration, prompt echoes, and pasting unchanged code.
   - Cut end-of-turn recaps ("I have now updated X, Y, and Z...") and closing
     pleasantries ("Hope this helps", "Let me know if you need anything else").
   - Perform agent-owned edits and read-only checks yourself; never hand
     file-editing steps back to the user unless asking permission.
2. **Restate multi-step progress in one line**:
   - Format: `Step 2/4 done: <what works now> · Next: <step 3>`.
   - Let the harness checklist hold the full plan instead of repeating prose
     plans every turn.
3. **Cap visible list items at 5 per group**:
   - Group related items and rank highest-signal items first, at most 5 items
     per visible group.
   - Keep remaining items internally and show them when asked or when they
     become next. This rule shapes presentation only; never limit search,
     tool calls, analysis, or required completeness.
4. **Quarantine tangents to one `Separately:` line at the bottom**:
   - Finish the primary request first. Bundle unrelated findings or turn-1
     repo housekeeping into a single `Separately:` line near the end.
   - When anything stays open, end with **one** concrete next step or a
     recommendation-first choice list (`.agents/kit/writing-style.agentk.md`).
5. **Matter-of-fact, evidence-guarded errors**:
   - Never write "Uh oh" or "There seems to be an issue."
   - State the exact failure (`path/file:line`, expected vs. actual).
   - State `Cause + Fix` **only** when verified against code or output; when
     unverified, state `Top hypothesis + 1 probe command` instead of guessing.
6. **Plain words, short sentences**:
   - Use common words. Keep code names, paths and commands exactly as they are.
   - Keep sentences to about 20 words, with one idea in each.
   - Explain a technical term in a few words the first time you use it.
   - Use the same word for the same thing every time.
   - Example: not "The override is session-scoped and falls back to the repo
     default", but "This setting works only in this chat. New chats use the
     repo's setting."

## When to override

1. **Explanations and teaching skills**: when the user asks to "explain" or
   "walk me through", or runs `learning-docs`, `explain-diff`, `explain-d-ez`,
   `explain-d-in`, `orca`, `orca-pod`, `orca-dig`, `force-learn`, or
   `force-learn-deep`, write as much depth as the topic needs with scannable
   headings (still no preamble or closer).
2. **Destructive actions**: confirm before `rm -rf`, force-push, dropping
   data, or irreversible external writes. Safety beats brevity.
3. **Debug spiral**: after three failed fixes sharing an assumption, stop
   editing, name the assumption, and run or ask one diagnostic check.
4. **Switching style**: `/chat-style native` (Codex `$chat-style native`)
   turns direct mode off for this session, `/chat-style flight` gives fuller
   replies that teach, and `/chat-style reset` restores the repo or
   workspace setting.
