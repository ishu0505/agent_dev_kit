---
name: tutor-sift
description: Refine, deduplicate, and tighten study_docs/*.agentk.md notes from tutor sessions. Audits notes for redundancy, long sentences, passive voice, and missing concrete examples, gets user approval on a cleanup plan, and rewrites only approved study_docs/*.agentk.md files without touching code or tutor state.
---

# tutor-sift

Audit and tighten `study_docs/*.agentk.md` notes so they stay short, clear, and useful for review.

## Step 1: List target files

- Find every `study_docs/*.agentk.md` file in the current repository.
- Skip `study_docs/00-brief.agentk.md` unless the user explicitly asks to sift it too.
- If no matching files exist, tell the user and stop.

## Step 2: Audit the notes

Read each target file and check for:
- Duplicate definitions repeated across files or inside one file.
- Verbose prose (descriptive sentences over 25 words, procedural sentences over 20 words).
- Passive voice, filler openers, or hype adjectives.
- Concepts missing a tiny concrete example or key gotchas.
- Unclear pronouns or inconsistent terms.

## Step 3: Propose a short cleanup plan

Show a brief plan listing each file and the planned action (merge, trim, or tighten).
Ask the user to approve before editing any file, using numbered choices:

1. Apply the full cleanup plan (recommended)
2. Pick specific files to sift
3. Cancel and leave all files unchanged
4. Something else: type your own answer

Wait for the user's explicit `yes` before making any edit.

## Step 4: Rewrite only approved files

Rewrite only the `study_docs/*.agentk.md` files the user approved.
Follow `agent_dev_kit` writing standards for every concept:

- **Definition:** One plain sentence in active voice.
- **Sentence length:** At most 20 words for instructions and 25 words for descriptions.
- **Example:** One tiny concrete example per concept.
- **Gotchas:** Short bullet list of real failure modes or edge cases.
- **Clarity:** Zero fluff, zero filler, and no repeated summary paragraphs.

Keep code names, file paths, and commands exact.
Never delete verified facts; only remove duplication and wordiness.

## Hard safety rules

- **NEVER** edit any code file.
- **NEVER** touch any file outside `study_docs/*.agentk.md`.
- **NEVER** edit `.gitignore`, `AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, or team files.
- **NEVER** read, write, or touch `registry.json`, `AGENT_KIT_LEARNING_DIR`, or tutor state.
- **NEVER** launch `tutor`, `learn.py`, or `web.py`.
