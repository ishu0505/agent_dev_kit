# Workspace: <name>

This folder holds or links several git repos. Each repo keeps its own
rules, its own commits and its own pull requests. This file says what each
repo is, where it lives, and how the repos connect.

<!-- agent-kit:repos (written by workspace.sh scan; edit only the Role column) -->
| Repo | Role | Kit | Read first |
|---|---|---|---|
<!-- /agent-kit:repos -->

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
- **Running skills from this workspace**: all kit skills are installed in
  `.agents/skills/` at this root. Pick which repo(s) a skill targets from
  the prompt's explicit arguments or natural-language hints using the repo
  aliases in the table above (`sh .agent-workspace/kit/workspace.sh repos --paths`):
  - **One repo named** (e.g. "run `orca` in `backend`"): load that repo's
    `Read first` map and run the skill inside that repo's folder.
  - **Several repos named separately** (e.g. "run `docs-sync` in `frontend`
    and `backend`"): run the skill in each named repo in turn, keeping each
    repo's maps, checks and outputs inside that repo.
  - **Cross-repo skills or prompts** (`pod-add`, `orca-pod`, `contract-map`,
    or a flow spanning repos): run across the named (or all linked) repos
    from this folder.
  - **No repo named or ambiguous** for a single-repo skill: ask which
    repo(s) to target. Never broadcast a single-repo skill across every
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
