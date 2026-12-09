# Agent kit: multi-repo workspace

The setup prompt for a folder that holds several git repos side by side
(`frontend/`, `backend/`, ...). Run the agent **in that folder** and say:

    Read <path to agent_dev_kit>/WORKSPACE.md and follow it.

Or use the global skill: `agent-kit workspace` (Claude Code:
`/agent-kit workspace`).

---

`KIT` below means the folder that contains this file. `WS` means
`sh .agent-workspace/kit/workspace.sh` (after step 1). Ask questions the
way `KIT/templates/kit/writing-style.agentk.md` says: one at a time, your
proposal first, "something else: type your own" last.

## What the workspace gets

- `WORKSPACE.agentk.md`: the workspace map (keep it lean, under ~100 lines).
  It holds a table of the repos (ownership/role, kit, the file to read first,
  and each repo's reference `Base` branch), a short `System flow`, a
  `Task routing` table (goal type → repos in order → usually skip),
  `Lookalikes` (confirmed repo disambiguations), the contracts between them,
  and the rules.
- `CLAUDE.md` and `AGENTS.md` at the root: short pointers to that map. Claude
  Code also reads them when it starts inside a repo here, because it reads
  `CLAUDE.md` in every parent folder. Codex reads the root files only when it
  starts here. Inside a repo with the kit, `.agents/kit/wire.sh` gives Codex a
  local pointer.
- `.agent-workspace/`: the scripts, `workspace.conf` (`REPOS` for zero-copy
  linked repos, `LINKS` between repos), and light maps for repos without the
  kit. Linked repos also get `.claude/settings.local.json`
  (`permissions.additionalDirectories`) and `<name>.code-workspace`.
- Workspace skills in `.agents/skills/` (`.claude/skills` links here): `pod-add`,
  `orca-pod`, `contract-map`, `ws-goals`, and all kit skills are available
  directly from the workspace root and route to one or more repos using the
  aliases in `WORKSPACE.agentk.md`.
- Hooks at the root (`.claude/settings.json`, `.codex/hooks.json`,
  `.agents/hooks.json`): when an agent works from this folder, every repo with
  the kit is checked after each turn. A change to a `LINKS` provider names the
  consumer.

Nothing is written inside a repo except the kit install that the user
approves. A "never" answer is a note in that repo's `.git` folder, which is
never committed or pushed. **No team file is touched, and nothing reaches a
remote.**

## 1. Init

Run `sh KIT/templates/workspace/workspace.sh init` (add `--name <name>` if
the user gave one). If the folder is itself a git repo, stop and ask: is
this repo the workspace (then add `--meta`), or should the workspace be one
folder up? Show the scan table that init prints.

## 2. One question per repo without an answer

For each repo that `init` lists under "Waiting for an answer", ask:

```
backend/ has no agent kit. Install it?
  1. Install, beside the team's files (recommended: <hint from the scan, e.g. 6 authors>)
  2. Install as my own repo (the kit owns AGENTS.md)
  3. Not now (ask again next time)
  4. Never (a note in backend/.git; nothing else changes)
  5. Something else: type your own answer
```

Recommend option 1 when the scan hint is `team`, and option 2 when it is
`personal`.

- **Install**: run `sh KIT/install.sh --maps beside <dir>` (or without
  `--maps` for own). Then say that the full setup of that repo (its maps and
  decisions) is `agent-kit setup` started inside it, and offer it for later.
  Do not run it now unless the user asks.
- **Not now**: write nothing.
- **Never**: `WS decline <dir>`.

## 3. Light maps for repos without the kit

For each repo with "declined" or "none", read its README, its own
`AGENTS.md` / `CLAUDE.md`, its build files and its entry points. **Write
nothing inside it.** Then write `.agent-workspace/maps/<dir>.agentk.md`
(use `__` for a `/` in `<dir>`), at most 40 lines:

```
---
repo: <dir>
source_commit: <git -C <dir> rev-parse HEAD>
---
# <dir> (light map; the repo has no agent kit)

<What it is, in two sentences.>

| Path | What |
|---|---|
| ... | ... |

## Run
## Contracts with other repos here
```

`WS scan` reports a light map that has fallen behind the repo. Refresh it
then.

## 4. Roles, routing and contracts

Ask the user for any quick plain-English hints about how the repos connect
(optional), then read each repo's `Read first` map (and README/entry points as
needed) and propose five compact pieces for `WORKSPACE.agentk.md` (keep the
whole file under ~100 lines):

1. **Role column**: one keyword-rich line per repo saying what it owns / when
   to touch it (for example, "Next.js UI: pages, forms, browser API clients",
   or "Terraform/IaC for `api` (ECS, IAM, env vars)"). `WS scan` keeps these.
2. **`## System flow`**: 3–6 lines showing runtime traffic across repos and
   which infra repo deploys which app.
3. **`## Task routing`**: a small table (`Goal / change type | Touch (in order) | Usually skip`)
   covering the common single-repo and multi-repo goals, listing provider/infra
   repos before consumers.
4. **`## Lookalikes`**: confirmed disambiguations for sibling repos with
   overlapping names or domains (remove the section if none).
5. **`## Contracts between repos` + `LINKS`**: schemas (OpenAPI, GraphQL,
   `.proto`), shared types, env vars or events that one repo provides and
   another consumes — one line in `WORKSPACE.agentk.md` and one `LINKS` entry
   (`provider:path>consumer:folder`) in `.agent-workspace/workspace.conf`.

Write only what the user approves (never write unconfirmed guesses).

## 4b. Reference branches (`BASE_BRANCH`)

For every kit repo whose `BASE_BRANCH` is empty or missing in
`.agents/agent-kit.conf` (shown with `(auto)` in `WORKSPACE.agentk.md`),
inspect three signals inside that repo: `git symbolic-ref --short
refs/remotes/origin/HEAD`, CI/CD branch triggers (`.github/workflows/*.yml`,
`.gitlab-ci.yml`, `Jenkinsfile`, `.circleci/config.yml`), and recent merge
targets (`git log --merges -n 20 --oneline`).

Present one compact table of proposed reference branches across those repos
(repo, proposed `BASE_BRANCH`, and the evidence — highlighting any repo where
CI/CD differs from `origin/HEAD`) and ask the user to confirm all or override
specific repos. Write each confirmed branch to `BASE_BRANCH="<branch>"` in
that repo's `.agents/agent-kit.conf`, then run `WS scan` so
`WORKSPACE.agentk.md` shows the confirmed branches without `(auto)`.

## 5. Report

Show the final `WS scan` table and say how to use the workspace:

- Start the agent in this folder for work across repos. Start it inside one
  repo for work there only.
- `agent-kit workspace` (or `WS scan`) after you clone or copy in a new repo.
- `WS add <url|path>...` (or `pod-add <path>...`) to connect repos. Local repo
  paths default to `--link` (zero-copy: the repo stays in its own folder with
  no `git worktree` or copy drift, so overlapping workspaces can share it
  freely; pass `--worktree`, `--clone` or `--move` only when you want a
  physical subfolder). `WS drop <repo>` (`pod-drop`) unlinks a repo without
  touching its files; `WS open <claude|codex|agy|cursor>` (`pod-open`) launches
  with `--add-dir` / `<name>.code-workspace` pre-wired.
- `WS upgrade [--all | <repo>...]` (or `agent-kit upgrade [repo...]`):
  upgrades the workspace scripts/skills and all (or named) kit repos in one
  pass, skips `declined` repos, and lists repos without the kit as waiting.
- `WS install [--maps beside|own] <repo>...`: installs the kit into one or
  more workspace repos that do not have it yet.
- `WS check [--all | <repo>...]` (or `agent-kit check [repo...]`): runs
  `check.sh` across all (or named) kit repos and prints one pass/fail summary.
- Batch repo skills: ask for a repo skill across named repos or explicitly
  across `all` (e.g. "run `docs-sync check` across `web` and `api`", or
  "run `docs-sync check` across all repos") to get one combined summary.
- `WS goals <add|link|list|show|start|handoff|done>` (or the `ws-goals` skill):
  tracks multi-repo goals in `GOALS.agentk.md` that fan out into per-repo
  `TODO.agentk.md` items in dependency order, with compact stage contracts and
  numbered handoff packets in `.agent-workspace/goals/`.
- `orca-pod` builds an end-to-end multi-repo swimlane simulation in
  `.agent-workspace/orca/index.html` and checks cross-repo contracts.
- `WS where` (inside a repo) lists every workspace that holds or links it.
- Copy-pasted repos work too. OS symlinks are not supported: use `WS add`
  (`--link`) instead.

## Upgrade

Run `agent-kit upgrade [repo...]` (or `sh .agent-workspace/kit/workspace.sh
upgrade [--all | <repo>...]`) in the workspace, or
`sh KIT/templates/workspace/workspace.sh init` to refresh only the workspace
root. It replaces `.agent-workspace/kit/`, refreshes `.agents/skills/` and
`.claude/skills/`, upgrades targeted (or all) kit repos while preserving their
`beside`/`own` and `SHARE` settings, skips `declined` repos, and lists repos
without the kit so you can choose whether to install them. Your files
(`WORKSPACE.agentk.md`, `workspace.conf`, the light maps, the pointers) stay
untouched. If `WORKSPACE.agentk.md` is from an earlier version and lacks
`## System flow`, `## Task routing` or `## Lookalikes`, `init` prints a note —
run step 4 above (or ask the agent in the workspace with natural-language
hints) to add them. If any kit repo still has `BASE_BRANCH` unset (shown as
`(auto)` in `WORKSPACE.agentk.md`), run step 4b to propose and confirm its
reference branch.
