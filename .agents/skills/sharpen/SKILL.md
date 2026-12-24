---
name: sharpen
description: "Make a task prompt deeper, not bigger, then rewrite it without executing the task. Run it ONLY when the user names it (\"sharpen\", \"/sharpen\", \"$sharpen\"); never offer or start it from another skill."
disable-model-invocation: true
---

I want a deeper version of this task, not a bigger one. Before rewriting it, do four things:

1. Say what a top professional in this field would do here that I'm not asking for.
2. Name the rawest material they would start from instead of what has already been digested for me.
3. Name the specific methods and tools they would use.
4. Say what, other than you or me, would show the result is right.

Then rewrite my prompt to ask for exactly that. Do not execute the task.

Have the rewritten prompt ask the agent to prototype any choice an experiment can settle and recommend an option based on what it observed. Leave product or preference choices that no experiment can settle for me to make.
