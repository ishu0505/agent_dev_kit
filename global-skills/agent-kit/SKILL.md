---
name: agent-kit
description: Set up, upgrade, clean up or check the agent context kit (AGENTS.md maps, DECISIONS.md lineage, repo skills, docs checks, local learning docs) in the current repository, for any language and OS. Use when the user says agent-kit, asks to set up agent context, AGENTS.md maps or docs checks in a repo, to start a new repo from a goal with this setup, or to upgrade a repo to a newer kit version, or see what waits (stale docs, code written without its docs). In a team repo it works beside the team's own AGENTS.md / CLAUDE.md and keeps everything local. Also sets up a multi-repo workspace (a folder holding or linking several repos, such as a frontend and a backend). Also says which repos in a folder use the kit and which agents (Claude, Codex, Antigravity, Cursor) get it there. Arguments - setup (default), upgrade [repo...], cleanup, check [repo...], status, doctor [--stale] [folder], wire, unwire, workspace [init|upgrade|install|check|add|drop|open|scan|where|status].
---

# agent-kit

Find the kit folder (`KIT`, the folder holding `BOOTSTRAP.md` and
`install.sh`), using the first rule that works:

1. the environment variable `AGENT_KIT_HOME`;
2. the path written in the file `kit-path` next to this `SKILL.md` (present
   when the skill was copied, e.g. on Windows);
3. this file's real path with links resolved (`readlink -f` or `realpath`
   on this `SKILL.md`), two folders up;
4. `~/agent_dev_kit`.

If none holds `BOOTSTRAP.md`, ask the user where the kit is.

Then:

- **setup** (default): read `KIT/BOOTSTRAP.md` and follow it in the current
  repository. Phase 0 decides between a new project and an existing one.
  If the user named a share mode (`agent`, `all`, `learning`, `none`), use
  it; otherwise BOOTSTRAP's interview asks.
- **upgrade** `[repo...]`: at a workspace root (`.agent-workspace/` exists),
  run `sh .agent-workspace/kit/workspace.sh upgrade [repo...]` (upgrades the
  workspace plus all or named kit repos, skips declined repos, lists repos
  without the kit as waiting, and checks existing `orca-pod` / per-repo `orca`
  simulators for older UI engines or staleness). For any `waiting` repo, ask
  whether to install it (`KIT/WORKSPACE.md` step 2: beside / own / not now /
  never) and run `sh .agent-workspace/kit/workspace.sh install [--maps beside|own] <repo>`
  only for what the user approves; if `WORKSPACE.agentk.md` is missing newer
  routing sections, offer `KIT/WORKSPACE.md` step 4; if any kit repo shows
  `(auto)` in the `Base` column (no confirmed `BASE_BRANCH`), offer
  `KIT/WORKSPACE.md` step 4b to suggest from `origin/HEAD`, CI/CD workflows
  and recent merges and confirm in one table; if `workspace.sh upgrade`
  prints `Orca simulators needing upgrade/sync:`, ask once whether to upgrade
  them automatically (*Yes, all / Pick specific ones / Not now*) and run
  `orca-pod sync` and/or `orca sync` for what the user approves. In a single
  repo, read `KIT/BOOTSTRAP.md` and follow it with `mode: upgrade` (and if
  `<LEARNING_DIR>/orca/index.html` exists without `engine=v2`, offer to run
  `orca sync` to upgrade it to the v2 UI).
- **cleanup**: house cleaning only. Read `KIT/BOOTSTRAP.md` and run its
  phase 1b in the current repository (inventory, then one question per
  group, then apply only what the user approved). Install nothing.
- **check** `[repo...]`: at a workspace root (`.agent-workspace/` exists),
  run `sh .agent-workspace/kit/workspace.sh check [repo...]` and show the
  per-repo pass/fail summary (offer `docs-sync check` across named or `all`
  repos for a deeper check). In a single repo, run `sh .agents/kit/check.sh`
  and show the result. If `.agents/kit/` does not exist, say the kit is not
  installed here and offer `setup`. For a deeper check, run the repo's
  `docs-sync` skill in check mode.
- **status**: read only. At a workspace root (`.agent-workspace/` exists),
  run `sh .agent-workspace/kit/workspace.sh status` instead. In a repo,
  show in one short list: the result of `sh .agents/kit/check.sh`; commits
  waiting for docs
  (`sh .agents/kit/queue.sh list`, offer `catch-up`); commits from other
  people since the docs were last checked (`sh .agents/kit/pulled.sh status`,
  offer `docs-sync` with scope `pulled`); stale learning docs
  (`$(git rev-parse --git-dir)/agent-kit/stale-learning`); docs
  whose code changed (`sh .agents/kit/stale.sh`); open task files
  (`sh .agents/kit/task.sh list`); the todo list
  (`sh .agents/kit/todo.sh count`); which agents started sessions here
  (`sh .agents/kit/sessions.sh report`); and in a team repo the
  per-agent wiring (`sh .agents/kit/wire.sh --plan`). Change nothing.
- **doctor** `[folder]`: read only. Run `sh KIT/doctor.sh <folder>` (default
  the current folder: a repo, a workspace, or a folder of repos such as a
  Cursor workspace). Show its result as a table per repo: kit version,
  level (repo, or in a workspace), and per agent its wiring and last session.
  For each agent that says "never" or "no", say what wires it (for Claude,
  Codex and Antigravity: `agent-kit upgrade` in that repo; for Cursor: no
  kit hooks, so check that its replies start with the agent-kit line, or type `/use-adkit`). Change nothing.
  With `--stale` (`doctor --stale [folder]`), run `sh KIT/doctor.sh --stale <folder>`:
  each repo also lists its stale docs and stale `orca` / `orca-pod` simulators
  (no agent runs). Offer `docs-sync` in each repo it lists.
- **wire** (team repo, `MAPS="beside"`): show `sh .agents/kit/wire.sh --plan`,
  then apply it after the user's yes (`sh .agents/kit/wire.sh`), including
  the Gemini step from `KIT/BOOTSTRAP.md` phase 4, step 7.
- **workspace** (a folder that holds or links several repos): with no further
  argument or `init`, read `KIT/WORKSPACE.md` and follow it in the current
  folder. `upgrade [--all | <repo>...]`, `install [--maps beside|own] <repo>...`,
  `check [--all | <repo>...]`, `add <url|path>...`, `drop <repo>`,
  `open <agent>`, `scan`, `where` and `status` run
  `sh .agent-workspace/kit/workspace.sh <argument>` (from the workspace
  folder or any folder inside it). After `add`, `scan` or `upgrade`, ask
  about each repo that waits for an answer, as `KIT/WORKSPACE.md` step 2 says.
- **setup** started in a folder that is not a git repo but holds repos:
  that is a workspace; offer `workspace` instead.
- **unwire**: `sh .agents/kit/wire.sh --remove` deletes every local file
  the kit made to connect the maps; the user's maps and the team's files
  stay.

All kit commands are POSIX `sh`. On Windows run them in Git Bash
(`sh`, `git` and the other tools come with Git for Windows). Never run
`install.sh` outside a git repository, never commit unless the user asks,
and never edit a Markdown file the kit did not write (the kit's files end
in `.agentk.md`, plus `AGENTS.md` and its pointer files). When you ask the
user something, give choices with your proposed answer first and "something
else: type your own" last (the kit's `templates/kit/writing-style.agentk.md`
says how).
