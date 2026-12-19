# Task: <title>

Status: active
Task-ID: <task-id>
Branch: <branch>
Started: <date>

<!-- A fresh agent must be able to continue this task from this file alone.
Keep Task-ID unchanged. After each step, update Found, Decisions, Done and
Next. Status is "active" or "paused". The handoff command records a pause
separately so it cannot overwrite these notes. Use the handoff skill to activate
a paused task before continuing. The wrap-up skill moves what stays true
into the maps and the decisions, then deletes this file. Never commit it. -->

## Goal

<What "done" means, in one or two sentences, and how to check it.>

## Scope

- In: <...>
- Out: <...>

## Found

- <A fact you checked, with `path:line`.>

## Decisions

- <A choice and its reason. Add "(lineage)" when it should become a decision record.>

## Plan

Standard: <the existing code this reuses, with `path`>; <no new layer, or
why one is needed> (`.agents/kit/coding-standard.agentk.md`).

- [ ] <step>

## Done

- <step, and how you checked it>

## Next

<The next action, in one line.>

## Open questions

- <...>
