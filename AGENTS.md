# agent_dev_kit

A kit that installs agent context into any repo: `AGENTS.md` maps, the
decision lineage, thirty-three repo/workspace skills, docs checks, a catch-up queue for code
written by hand, a notice for teammates' pulled commits, learning docs, and
multi-repo workspaces. Every Markdown file it writes into a repo ends in
`.agentk.md`; it never edits the repo's own docs. Humans start at
`README.md`.

## Map

| Path | What |
|---|---|
| `BOOTSTRAP.md` | The setup prompt an agent follows inside a target repo |
| `WORKSPACE.md` | The setup prompt for a folder that holds or links several repos |
| `install.sh` | Copies kit files into a target repo; also the upgrade |
| `upgrade.sh` | Upgrade an explicitly named installed repo or workspace from this kit checkout |
| `install-global.sh` | Links the `agent-kit` skill into each agent's skill folder |
| `doctor.sh` | Read only: each repo in a folder, its kit version and level, and each agent's wiring and last session (`agent-kit doctor`); `--stale` adds each repo's stale docs and `orca` / `orca-pod` simulators |
| `global-skills/agent-kit/` | The one global skill: setup, upgrade, check, workspace |
| `templates/kit/` | `check.sh`, the Stop and SessionStart hooks, `queue.sh` (catch-up queue), `pulled.sh` (other people's commits since the docs were checked), `lib.sh` (config reader, shared helpers), `stale.sh`, `map-rows.sh`, `inventory.sh` (house cleaning), `agent-files.sh` (who owns each agent file), `wire.sh` (team repos: local wiring of the kit's maps), `writing-style.agentk.md`, `explain-standard.agentk.md` (80% STE, quiz ladder), `coding-standard.agentk.md` (KISS code rules the SessionStart hook prints), `chat-style.sh` + `chat-style.agentk.md` (3-level `native`/`direct` chat reply style), `agy-hook.sh` (Antigravity hook adapter), `pre-edit.sh` (PreToolUse: refuses agent edits to team files in team repos), `sessions.sh` (session log, the line every reply starts with and the per-prompt hook, per-agent report), `turn-state.sh` (programmatic per-turn receipt tracker for maps, skills, tools/MCPs, checks, touched repos, and coding-standard injection), `task.sh` + `task.agentk.md` (task files a target repo keeps in .agents/work/, never committed), `handoff.sh` (local pause, resume, listing and quota observer), `todo.sh` + `todo.agentk.md` (the todo list a target repo keeps at its root), `candidates.sh` (read-only candidates for a map's "Do not read" and "Lookalikes" rows); copied to `.agents/kit/` |
| `templates/workspace/` | `workspace.sh` (init, add `--link` default, drop, open, scan, where, status, goals, decline), `ws-goals.sh` (multi-repo goals & handoffs), `ws-hook.sh`, `agy-hooks.json`, the workspace map, goal/handoff templates and config; copied to `<workspace>/.agent-workspace/` |
| `templates/skills/` | `lineage`, `scaffold`, `docs-sync`, `learning-docs`, `wrap-up`, `catch-up`, `explain-diff`, `explain-d-ez`, `explain-d-in` (live Before/After diff simulator + hunk links), `todo`, `handoff`, `ws-goals` (workspace-level multi-repo goals & stage handoffs), `use-adkit`, `portfolio-update`; on request only: `chat-style` (session-level `direct`/`native` reply toggle), `orca` (3-layer single-repo simulator in `<LEARNING_DIR>/orca/`, `status.sh`), `orca-pod` (3-layer multi-repo simulation world & contract checker, `status.sh`), `orca-dig` (natural-language visual deep-dive micro-simulation library in `<LEARNING_DIR>/orca/digs/`), `pod-add` (zero-copy repo mounting, `pod.sh`), `contract-map` (lightweight Mermaid contract & data-shape diagrammer), `organize-braindump` (restate user goals & problem before coding), `reframe` (teach expert terms & neighboring-field analogies before building), `sharpen` (make a prompt deeper before sending it), `arch-emulator` (reviews in `<LEARNING_DIR>/architecture/`, benchmark vetting), `repo-md-sync` (`list.sh`), `force-learn`, `force-learn-deep`, `interrogate`, `blast-radius`, `formal-verify`, `correct`, `architect`, `refactor` |
| `templates/config/` | `agent-kit.conf`, Claude, Codex, Gemini (`gemini-settings.json`, the target repo's Gemini settings) and Antigravity (`agy-hooks.json`, installed as `.agents/hooks.json`) hook configs |
| `templates/docs/` | Map (`AGENTS.root.md`, `AGENTS.beside.md` for team repos, `AGENTS.unit.md`), decision index and file, ledger, plan, learning-doc and command-card (`KIT.md`) templates |
| `templates/githooks/` | The pre-commit, post-commit and post-merge hooks; post-checkout (team repos) |
| `templates/ci/` | The GitHub Actions workflow (`install.sh --ci`) |
| `guide/` | The HTML guide: `template.html` + `build.py` |
| `tests/run.sh` | Parallel end-to-end suite runner with shared fixture setup in `tests/helpers.sh` and cases in `tests/suites/` |
| `.github/workflows/test.yml` | CI: the tests on macOS, Ubuntu, Fedora and Windows |
| `DECISIONS.agentk.md` | Project decision index; one file per decision in `docs/decisions/` |
| `PLAN.agentk.md` | The one plan for every open todo: a section per `T-NNN`, what was dropped, what waits |
| `TODO.agentk.md` | Open todo list of independent tasks and bugs (`sh .agents/kit/todo.sh list`) |
| `learning/` | Optional learning application (Python 3.9+ standard library, independent of normal installer): `START-HERE.agentk.md`, design, plan, progress and LearnHarness reference (T-025, D-003); normal installs do not include it |
| `docs/plans/` | Past release plans and deferred plans (not on the todo list); open todos are planned in `PLAN.agentk.md` |

## Rules

- **Templates are copied into other repos.** Keep them generic: no names,
  paths or languages from one project. Repo-specific values belong in
  `agent-kit.conf`.
- **Kit docs end in `DOC_SUFFIX` (`.agentk.md`)** in a target repo; only
  `AGENTS.md`, pointer files and `SKILL.md` keep their exact names. Skills
  and scripts must never write to the repo's own Markdown files.
- **Team repos (`MAPS="beside"`)**: the kit never edits or untracks a team
  file (`AGENTS.md`, `CLAUDE.md`, `.gitignore`, `.claude/settings.json`,
  hooks), and nothing it makes may be committed. Every new path the kit
  writes there must be in the beside exclude list in `install.sh` and in
  `kit_local_paths` in `check.sh`.
- **Kit-owned files** (`templates/kit/`, `templates/skills/`,
  `templates/githooks/`) are overwritten on upgrade; never put repo content
  in them. Repo-owned templates are created once and never overwritten.
- **Scripts are POSIX sh** with `git`, `grep`, `awk`, `sed`, `cksum` only,
  and must run on macOS, Linux and Windows Git Bash: no `sed -i`, no
  `readlink -f`, no `cmp`/`diff`, no GNU-only flags; tolerate CRLF input.
  The Stop hook uses Python 3.9+ (standard library) and must never block
  when it fails. The separately launched optional `learning/` application also
  uses Python 3.9+ and its standard library; normal kit scripts stay POSIX sh.
- **Every check failure prints its fix.**
- **Map warning rows are confirmed facts.** "Do not read unless asked",
  "Lookalikes" and "Hidden links" rows are written only after the user says
  yes; scripts may propose them, never write them.

- **`.agents/`, `.githooks/` are copies of `templates/`**: edit the template, then `sh install.sh .`

## Before calling a change done

```bash
sh tests/run.sh
python3 guide/build.py
```

A change to a template bumps `VERSION` and adds a `CHANGELOG.md` entry that
says what an upgrading repo must do. Then update `README.md` if usage changed.
