# <repo name>: my map

<One line: what this repo does.>

**Team rules come first.** The team's `AGENTS.md` and `CLAUDE.md` are the
rules here; agents load them with this file. This file only adds my map and
my own rules; it never repeats theirs. When the two disagree, follow the
team's file and tell me. This file is local: it is never committed.

## Where things are

| Path | What | Read first |
|---|---|---|
| `<folder>/` | <one line> | `<folder>/AGENTS.agentk.md` |

Before you work in a folder, read the `AGENTS.agentk.md` maps on the path to
it, after the team's `AGENTS.md` there.

Start every reply with one line: `agent-kit <.agents/kit/VERSION> · repo:
<this folder's name> · level: repo · map: AGENTS.agentk.md` (add each other
map you read for the prompt). End every reply with one line: `agent-kit used:
maps <maps read, or none> · skills <skills run, or none> · tools <tool ×count,
or none>`. When a kit hook gives you these lines, use its words.

## My rules

- Before you plan, write or change code, follow
  `.agents/kit/coding-standard.agentk.md`. The team's files and the rules
  here win when they conflict.
- <rules the team's files do not cover; never one that contradicts them>

<!-- Optional, rows the user confirmed, at most five each; delete if empty. -->
## Do not read unless asked
- `<path>` — <generated / old copy / test data>
## Lookalikes
- `<right path>`, not `<wrong path>` — <how to tell them apart>
## Hidden links
- `<path>` → `<path>` — <a link search cannot find; never a normal import>

## Tasks

- Open a task file (`sh .agents/kit/task.sh new <name>`) when the work spans
  sessions or units, needs my OK on a plan, or is an investigation to keep.
  Tell me; I can say no. Small fixes, questions, doc fixes: no task file.
- After each step, update its Found, Decisions, Done and Next. Continue a
  task only from its file.
- Ideas for later go to the todo list (`TODO.agentk.md`, the `todo` skill),
  not into this task.

## Check

```bash
<the repo's check command, from the team's docs>
```

## Docs

- Write only kit docs: `AGENTS.agentk.md`, and files ending in `.agentk.md`.
  The team's `AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, `README.md` and every
  other Markdown file are theirs: read them, report drift. Edit a README or
  other doc only through `repo-md-sync` when I start it, or `write-doc` when I
  name the file and approve the change; never agent files.
- At the end of every task, and before a pull request, run the `wrap-up`
  skill. Never commit a kit file: nothing of mine goes to the team's repo.
