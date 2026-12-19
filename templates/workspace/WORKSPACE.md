# Workspace: <name>

This folder holds or links several git repos. Each repo keeps its own
rules, its own commits and its own pull requests. This file says what each
repo is, where it lives, and how the repos connect.

<!-- agent-kit:repos (written by workspace.sh scan; edit only the Role column) -->
| Repo | Role | Kit | Read first | Base |
|---|---|---|---|---|
<!-- /agent-kit:repos -->

## System flow

<3-6 lines: how requests or events move across repos, and which infra repo
deploys which app (e.g. `web` --HTTP--> `api` --queue--> `worker`; `infra`
deploys `api` and `worker`).>

## Task routing

| Goal / change type | Touch (in order) | Usually skip |
|---|---|---|
| <e.g. New API field shown in UI> | `<api>` → `<web>` | `<infra>` |

## Lookalikes

<Confirmed repo disambiguations only, e.g. `app-infra` vs `ai-infra`: core
services vs ML/GPU stack. Remove if none.>

## Contracts between repos

<What one repo gives that another repo uses: an API schema, shared types,
events, environment variables. One line each: the provider file, the
consumer folder, and what must stay the same. Put each one in LINKS in
`.agent-workspace/workspace.conf` too, so the hook reminds the agent.>

## Rules

- Start every reply with one line: `agent-kit
  <.agent-workspace/kit/VERSION> · level: workspace · map:
  WORKSPACE.agentk.md` (add each repo map you read for the prompt). End
  every reply with one line: `agent-kit used: maps <maps read, or none> ·
  skills <skills run, or none> · tools <tool ×count, or none>`. When a kit
  hook gives you these lines, use its words.
- For cross-repo work that spans sessions, open a task file with
  `sh .agent-workspace/kit/task.sh --workspace new <name>` and keep its Next
  section current. Use the handoff skill when pausing or resuming.
- **Route first, lazy-load second**: before reading code for a task that may
  span repos, state which repos you will touch (and in what order) using
  `Task routing` and `System flow`. Read `Read first` maps **only** for those
  repos; ask first if the route is ambiguous.
- **Running skills from this workspace**: all kit skills are installed in
  `.agents/skills/` at this root. Pick which repo(s) a skill targets from
  the prompt's explicit arguments or natural-language hints using the repo
  aliases in the table above (`sh .agent-workspace/kit/workspace.sh repos --paths`):
  - **One repo named** (e.g. "run `orca` in `backend`"): load that repo's
    `Read first` map and run the skill inside that repo's folder.
  - **Several repos named, or explicit `all`** (e.g. "run `docs-sync check` in
    `frontend` and `backend`", or "run `docs-sync check` across all repos"):
    run the skill sequentially in each matching repo that has the kit (skip
    `declined` / `none` repos and note them), keeping each repo's maps, checks
    and outputs inside that repo, and report one combined summary table.
  - **Cross-repo skills or prompts** (`pod-add`, `orca-pod`, `contract-map`,
    `ws-goals`, or a flow spanning repos): run across the named (or all linked)
    repos from this folder.
  - **No repo named and `all` not requested** for a single-repo skill: ask
    which repo(s) to target. Never broadcast a single-repo skill across every
    linked repo without asking.
- For writes to linked repos outside this folder without per-file prompts,
  launch the agent from here with
  `sh .agent-workspace/kit/workspace.sh open <claude|codex|agy|cursor>`
  (or `pod-open <agent>`), which passes `--add-dir` / `.code-workspace`.
- Inside a repo, that repo's own `AGENTS.md` and `CLAUDE.md` come first.
  This file only adds what no single repo can say.
- A change to a contract updates the provider and every consumer in the
  same task. Run the checks of each repo you changed
  (`sh <repo>/.agents/kit/check.sh` where the kit is installed).
- A repo with kit "declined" or "none": read its own `README.md` and
  `AGENTS.md`, and its light map in `.agent-workspace/maps/`. Never write
  kit files inside it.
- Commits, branches and pull requests stay per repo. Never commit in one
  repo for another.
