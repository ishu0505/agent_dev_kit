# Plan: T-016 — Workspace-level batch commands for multi-repo lifecycle & checks

Todo: `T-016` in `TODO.agentk.md`

## Goal

Give users one workspace-level entry point to run repo-level kit operations across **specific repos** or **all repos** in a multi-repo workspace (covering both child folders and zero-copy linked `REPOS` in `.agent-workspace/workspace.conf`):

1. **Upgrade workspace + repos in one command** (`agent-kit upgrade [repo...]` / `workspace.sh upgrade [--all | <repo>...]`)
2. **Install the kit into missing repos from the workspace** (explicitly or as an optional step during workspace upgrade, never without asking)
3. **Run `check.sh` across multiple repos** (`agent-kit check [repo...]` / `workspace.sh check [--all | <repo>...]`)
4. **Run repo-level skills (such as `docs-sync check`, `docs-sync pulled`, `catch-up`, `learning-docs stale`) across selected repos or explicitly requested `all`** from the workspace root in one prompt.

## Non-goals & safety invariants

- **Never touch `declined` repos** (skip silently with a `skipped (declined)` line in the summary).
- **Never auto-install into `none` repos** without the user's explicit yes (`beside` / `own` / `not now` / `never`).
- **Never modify team files** in `MAPS="beside"` repos (`install.sh` preserves `MAPS` and `SHARE`; `wire.sh` refreshes local wiring only).
- **Never broadcast silently** when the prompt is ambiguous: single-repo skills still require explicit repo aliases or explicit `all`.
- **Keep `workspace.sh` POSIX `sh`** (macOS, Linux, Windows Git Bash; no `sed -i`, no `readlink -f`, no GNU-only flags).

## Design

### 1. Target resolver helper in `templates/workspace/workspace.sh`

Add a small shared helper `resolve_targets [alias...]` that maps arguments against `list_repo_entries`:
- No args or `--all`: returns all workspace repos (`alias TAB path TAB status`).
- One or more repo aliases (e.g. `web backend-services`): validates each alias exists in the workspace (failing fast with the list of valid aliases if unknown) and returns only those entries.

### 2. `workspace.sh upgrade [--all | <repo>...]`

1. Always refreshes the workspace root first (runs the same kit/skills copy as `init`, keeping `WORKSPACE.agentk.md`, `workspace.conf`, light maps, and pointers intact; prints the `NOTE` if `WORKSPACE.agentk.md` is missing newer sections like `## Task routing`).
2. Iterates over `resolve_targets "$@"`:
   - `kit`: runs `sh "$kit/install.sh" "$path"` (which preserves existing `MAPS` and `SHARE` settings). If `MAPS="beside"`, runs `(cd "$path" && sh .agents/kit/wire.sh)` to keep local wiring fresh. Prints `upgraded <alias> (<old> -> <new>)` or `up to date <alias> (<ver>)`.
   - `none`: does **not** install; collects into a `waiting` list and prints `waiting <alias> (no kit installed — install with: agent-kit workspace install <alias>)`.
   - `declined`: prints `skipped <alias> (declined)`.
3. Ends with a compact summary table (`upgraded`, `up to date`, `waiting`, `skipped`).
4. In agent mode (`agent-kit upgrade` / `agent-kit workspace upgrade`), if any repos are in `waiting`, the agent offers the standard `WORKSPACE.md` Step 2 install choice (`beside` / `own` / `not now` / `never`) per repo.

### 3. `workspace.sh check [--all | <repo>...]`

1. Iterates over `resolve_targets "$@"`:
   - `kit`: runs `(cd "$path" && sh .agents/kit/check.sh)` and records pass/fail + any failure lines.
   - `none` / `declined`: prints `skipped <alias> (no kit)`.
2. Prints one grouped summary across all checked repos and exits non-zero if any checked repo failed.

### 4. Workspace-aware `agent-kit` global skill routing

Update `global-skills/agent-kit/SKILL.md`:
- **`agent-kit upgrade [repo...]`**: if `.agent-workspace/` exists in the current folder, run `sh .agent-workspace/kit/workspace.sh upgrade [repo...]` instead of `BOOTSTRAP.md`, then offer to install any `waiting` (`none`) repos and offer `WORKSPACE.md` Step 4 if `WORKSPACE.agentk.md` is missing newer routing sections.
- **`agent-kit check [repo...]`**: if `.agent-workspace/` exists in the current folder, run `sh .agent-workspace/kit/workspace.sh check [repo...]`.
- **`agent-kit workspace`**: add `upgrade [repo...]` and `check [repo...]` to the documented subcommands.

### 5. Multi-repo skill batching from workspace root (`docs-sync check`, etc.)

Update `templates/workspace/WORKSPACE.md` (`## Rules` -> `Running skills from this workspace`) and `WORKSPACE.md`:
- Clarify that naming **several repos** (e.g. `"run docs-sync check in web and backend-services"`) **or explicitly saying `all` / `every repo`** (e.g. `"run docs-sync check across all repos"`) runs the skill sequentially in each matching `kit` repo (skipping `declined` / `none` repos and noting them) and returns one combined summary table at the end, keeping each repo's maps, checks, and outputs strictly inside that repo.
- Keep the safety rule: if no repo is named and `all` is not explicitly requested, ask which repo(s) to target.

## Files to change

1. `templates/workspace/workspace.sh` — `resolve_targets`, `upgrade`, `check`
2. `templates/workspace/WORKSPACE.md` — explicit `all` batching rule under `Running skills from this workspace`
3. `WORKSPACE.md` — document `WS upgrade`, `WS check`, and batch skill runs
4. `global-skills/agent-kit/SKILL.md` — workspace detection for `upgrade` and `check`, plus `workspace [upgrade|check]`
5. `tests/run.sh` — end-to-end tests in throwaway workspaces:
   - `workspace.sh upgrade` upgrades kit repos (both physical and zero-copy linked), keeps `beside` wiring fresh, skips `declined`, and lists `none` as waiting without touching them
   - `workspace.sh upgrade <alias>` upgrades only the named repo(s) and rejects unknown aliases with a fix
   - `workspace.sh check` and `workspace.sh check <alias>` report pass/fail across targeted repos and exit non-zero on failure
6. `VERSION`, `CHANGELOG.md`, `README.md`, `guide/build.py`, `sh install.sh .`

## Verification

```bash
sh tests/run.sh
sh .agents/kit/check.sh
python3 guide/build.py
```
