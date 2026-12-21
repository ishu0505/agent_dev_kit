---
name: tutor-prep
description: Prepare a structured learning brief (study_docs/00-brief.agentk.md) for the optional agent_dev_kit tutor in pair-build or learn-repo mode. Runs a short interview, gathers local files, PDFs, notes, stage prompts, or public documentation URLs, excludes study_docs/ in .git/info/exclude, and prints the next tutor command without touching code or tutor state.
---

# tutor-prep

Prepare `study_docs/00-brief.agentk.md` for a `pair-build` or `learn-repo` tutor session.
This skill only gathers context and writes the learning brief.

## Step 1: Run a short interview

Ask one question at a time in plain words.
For each question, list numbered choices with your recommended choice first and `"Something else: type your own answer"` last.

1. **Mode:** Ask whether the user wants `pair-build` (build a project from scratch with the tutor) or `learn-repo` (master an existing repository). Recommend `learn-repo` when the repo already has source files; recommend `pair-build` for an empty or new project.
2. **Goal and skip list:** Ask what the user wants to build or understand, and which topics they already know well so the tutor can skip them.
3. **Sources:** Ask which sources to pull into the brief:
   - Local files, PDFs, Markdown notes, or CodeCrafters stage prompts.
   - Public open-source or internet documentation (for example Redis docs, HTTP RFCs, Postgres docs, or MDN).
   - Existing repository maps (`AGENTS.md`, `README.md`) or both local and public sources.

## Step 2: Research and gather context

- Use your normal file-read and web tools to inspect every source the user named.
- Read existing repo maps (`AGENTS.md`, `README.md`) when in `learn-repo` mode.
- Record only verified facts from the files or URLs you read. Write `"not shown in this repo"` when a detail is missing; never guess.
- Keep every public reference as a direct `https://` URL so the tutor can attach it later.

## Step 3: Ensure beside mode in git exclude

- Check whether the project is inside a git repository (`.git` directory or `.git` gitfile).
- When git is present, find the local exclude file with `git rev-parse --git-path info/exclude`.
- Create the parent `info/` folder if needed.
- Append `study_docs/` to that exclude file only if `study_docs/` is not already listed.
- Never edit `.gitignore` and never touch team files.

## Step 4: Write `study_docs/00-brief.agentk.md`

Create `study_docs/` if needed and write `study_docs/00-brief.agentk.md`.

Follow `agent_dev_kit` writing standards:
- Use active voice and simple tenses.
- Keep procedural sentences to 20 words or fewer, and descriptive sentences to 25 words or fewer.
- Use plain words, concrete facts, and zero filler.

Use this exact section structure:

```markdown
# Learning Brief

## Mode & Goal
- Mode: `pair-build` | `learn-repo`
- Goal: <1-3 concise sentences stating the target outcome>

## Prior Knowledge & Skip List
- Already knows: <topics to skip or keep brief>
- Needs depth on: <topics to teach carefully>

## Stages / Milestones
1. <Stage or milestone name>: <concrete observable outcome>
2. ...

## Key Concepts & Pitfalls
- **<Concept>**: <1-sentence plain definition>. Pitfall: <common mistake>.

## Local Files to Inspect
- `<relative/path>` — <why this file matters>

## Reference URLs
- https://example.org/docs — <short description>
```

Keep one `https://` URL per bullet under `## Reference URLs` so the tutor can parse and attach each link.

## Hard safety rules

- **NEVER** edit any code file or non-brief project file.
- **NEVER** edit `.gitignore`, `AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, or team files.
- **NEVER** read, write, or touch `registry.json` or `AGENT_KIT_LEARNING_DIR`.
- **NEVER** launch `tutor`, `learn.py`, or `web.py` directly.
- **NEVER** include real secrets, tokens, or private customer data in the brief.

## Step 5: Print the exact next command

End your reply by printing the exact next commands for the user to run in their tutor terminal:

```text
Next step in your tutor terminal:
  tutor start . --provider codex-cli
  # or web UI:
  python3 -B <path-to-agent_dev_kit>/learning/web.py . --provider codex-cli

Then inside the tutor session, run:
  :load-brief
```
