"""Stop hook: keep the docs true without slowing the agent down.

Run by `.agents/kit/stop-hook.sh` when an agent ends a turn, and with
`--baseline` by `session-start.sh` when a session starts. It finds what the
turn changed from git (a snapshot of `git status` and HEAD per session), so
shell edits, subagents and every agent are covered, and:

1. when nothing changed, does nothing: no check, no message;
2. runs `.agents/kit/check.sh --changed <files>` and blocks the stop only on
   problems those files cause. Until the root map first exists in this
   worktree (setup not finished), a missing root map does not block: the
   user gets one setup notice per session instead (`--setup-pending`);
3. asks for the docs step once per file, and only when a changed code file
   is named in a map, is an interface file (INTERFACE_GLOBS), or was added or
   removed in a folder a map names; an edit to an AGENTS.md, the kit's
   detail doc (README.agentk.md) or a README.md above the file satisfies it;
4. records learning docs whose `source_paths` changed in
   `.git/agent-kit/stale-learning` for the wrap-up skill; never blocks for it;
5. with MAPS="beside" (a team repo): refreshes the local wiring when a map
   changed (`.agents/kit/wire.sh`), and asks once when the turn edited one
   of the team's own agent files (AGENTS.md, CLAUDE.md, GEMINI.md);
6. names the other side of a map's "Hidden links" row once per session when
   the turn changed its first path (and not the second);
7. asks once per session to update the active task file of this branch
   (`.agents/work/`) when the turn changed code and the session has not
   touched that file.

`--repo <path>` names the repo instead of the event's cwd. In a multi-repo
workspace, `ws-hook.sh` runs it with `--workspace <root> --repos <dir>...`:
the steps above for each repo with the kit, one merged message, and a
reminder when a provider file named in LINKS (.agent-workspace/workspace.conf)
changed, so the repo that uses it is checked too.

`stop_hook_active` is set on the follow-up stop, so it never loops. Any
error lets the stop through. Installed by agent_dev_kit; do not edit here.
"""

from __future__ import annotations

import fnmatch
import hashlib
import json
import os
import tempfile
import uuid
from datetime import datetime
import posixpath
import re
import shlex
import subprocess
import sys
import time
from pathlib import Path

CHANGE_TOOLS = {"Edit", "Write", "MultiEdit", "NotebookEdit", "Bash"}
LEGACY_SKIP_DIRS = "node_modules .venv venv vendor target build dist out bin obj"
SKIP_DIRS = LEGACY_SKIP_DIRS + " study_docs"
CHECKS_FAILING = (
    "The agent-kit checks fail for files this turn changed (.agents/kit/check.sh). "
    "Fix what they name before ending the turn:\n{failures}"
)
SETUP_PENDING = (
    "agent-kit setup is not finished: the root map {map_file} is not written yet, so this hook "
    "does not block on it. Finish the setup (agent-kit setup, BOOTSTRAP.md phase 4), then run "
    "sh .agents/kit/check.sh, which still fails until the map exists."
)
TEAM_FILE = (
    "These files belong to the team (this repo works beside them): {files}. Put your change in "
    "{map_file} instead, unless the user asked you to edit the team's file. If they did, say so in one line."
)
TEAM_NAMES = ("AGENTS.md", "CLAUDE.md", "GEMINI.md")  # same list as TEAM_FILES in lib.sh
HIDDEN_LINKS = (
    "Hidden links: this turn changed files that other code depends on in a way search does not show:\n"
    "{items}\nCheck that each named file still matches, in this task. If it does, say so in one line."
)
TASK_FILE = (
    "Task file: `{path}` is the active task on this branch, and this session has not updated it. "
    "Update its Found, Decisions, Done and Next now, so a fresh session can continue from it."
)
REMINDER = (
    "Docs step: this turn changed code that the docs describe:\n{items}\n"
    "Update the map or {unit_doc} named above in the same change (never a Markdown file the "
    "kit did not write), and run the lineage skill for a decision. If no doc needs to change, "
    "say so in one line."
)


def git(repo: Path, *args: str) -> str:
    run = subprocess.run(["git", "-c", "core.quotepath=off", *args], cwd=repo,
                         capture_output=True, text=True, timeout=30)
    return run.stdout if run.returncode == 0 else ""


def read_config(repo: Path) -> dict[str, str]:
    """KEY="value" lines of .agents/agent-kit.conf."""
    return read_config_file(repo / ".agents" / "agent-kit.conf")


def read_config_file(path: Path) -> dict[str, str]:
    """KEY="value" lines of a kit config file."""
    config = {}
    for line in path.read_text().splitlines() if path.exists() else []:
        match = re.match(r'^([A-Z_]+)="?([^"]*)"?\s*$', line.strip())
        if match:
            config[match.group(1)] = match.group(2)
    return config


def snapshot(repo: Path) -> dict:
    """HEAD, and the status, size and mtime of every file git status lists."""
    out = subprocess.run(["git", "status", "--porcelain=v1", "-z", "--untracked-files=all"],
                         cwd=repo, capture_output=True, timeout=30).stdout.decode("utf-8", "replace")
    entries = out.split("\0")
    files: dict[str, str] = {}
    i = 0
    while i < len(entries):
        entry = entries[i]
        i += 1
        if len(entry) < 4:
            continue
        status, path = entry[:2], entry[3:]
        if status[0] in "RC":
            i += 1  # the next entry is the old name
        try:
            stat = (repo / path).stat()
            files[path] = f"{status}:{stat.st_size}:{stat.st_mtime_ns}"
        except OSError:
            files[path] = f"{status}:gone"
    return {"head": git(repo, "rev-parse", "-q", "--verify", "HEAD").strip(), "files": files}


def changes_since(repo: Path, before: dict, now: dict) -> dict[str, str]:
    """Path -> A (added), D (removed) or M (changed), between two snapshots."""
    found: dict[str, str] = {}
    if before["head"] and now["head"] and before["head"] != now["head"]:
        for line in git(repo, "diff", "--name-status", before["head"], now["head"]).splitlines():
            parts = line.split("\t")
            if len(parts) >= 2:
                found[parts[-1]] = parts[0][0] if parts[0][0] in "AD" else "M"
                if parts[0][0] == "R":
                    found[parts[1]] = "D"
                    found[parts[-1]] = "A"
    for path, sign in now["files"].items():
        if before["files"].get(path) != sign:
            status = sign.split(":")[0]
            found[path] = "D" if sign.endswith(":gone") else "A" if ("?" in status or "A" in status) else "M"
    for path in before["files"]:
        if path not in now["files"]:
            found.setdefault(path, "D" if not (repo / path).exists() else "M")
    return found


def is_user_prompt(entry: dict) -> bool:
    content = (entry.get("message") or {}).get("content")
    if entry.get("type") != "user":
        return False
    if isinstance(content, str):
        return True
    return isinstance(content, list) and not any(
        isinstance(block, dict) and block.get("type") == "tool_result" for block in content)


def turn_used_change_tools(transcript: str | None) -> bool:
    """Only for the first stop of a session with no baseline: did this turn edit?
    An unreadable transcript (another agent's format) counts as yes."""
    if not transcript or not Path(transcript).exists():
        return True
    calls: list[dict] = []
    for line in Path(transcript).read_text().splitlines():
        try:
            entry = json.loads(line)
        except json.JSONDecodeError:
            continue
        if is_user_prompt(entry):
            calls = []
        content = (entry.get("message") or {}).get("content")
        if entry.get("type") == "assistant" and isinstance(content, list):
            calls += [block for block in content
                      if isinstance(block, dict) and block.get("type") == "tool_use"]
    return any(call.get("name") in CHANGE_TOOLS for call in calls)


def failing_checks(repo: Path, paths: list[str], setup_pending: bool = False) -> str:
    """Output of check.sh for these paths when it fails, else an empty string."""
    pending = ["--setup-pending"] if setup_pending else []
    try:
        run = subprocess.run(["sh", ".agents/kit/check.sh", "--quiet", *pending, "--changed", *paths],
                             cwd=repo, capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired):
        return ""  # a missing shell or a hung run must not trap the agent
    return run.stdout[:3000] if run.returncode else ""


def skipped(path: str, config: dict[str, str]) -> bool:
    raw_skip = config.get("SKIP_DIRS", SKIP_DIRS)
    if raw_skip == LEGACY_SKIP_DIRS:
        raw_skip = SKIP_DIRS
    names = set(raw_skip.split()) | {config.get("LEARNING_DIR", "learning_docs")}
    return any(part in names or part[:1] in (".", "_") for part in path.split("/")[:-1])


def unit_doc(config: dict[str, str]) -> str:
    """The kit's detail doc in each unit: README.agentk.md, or README.md before kit 0.6."""
    return "README" + (config.get("DOC_SUFFIX") or ".md")


def map_file(config: dict[str, str]) -> str:
    """The kit's map: AGENTS.md, or AGENTS.agentk.md beside a team's own files."""
    if config.get("MAPS") == "beside":
        return "AGENTS" + (config.get("DOC_SUFFIX") or ".agentk.md")
    return "AGENTS.md"


def setup_done(repo: Path, config: dict[str, str], git_dir: str) -> bool:
    """True once this worktree has had its root map, or HEAD has one (a clone
    of a repo set up before). From then on a missing root map blocks again.
    The marker is per worktree: a new worktree of a team repo has no local map yet."""
    marker = repo / git_dir / "agent-kit" / "setup-done"
    name = map_file(config)
    if (repo / name).is_file():
        marker.parent.mkdir(parents=True, exist_ok=True)
        marker.touch()
        return True
    return marker.exists() or bool(git(repo, "ls-tree", "--name-only", "HEAD", "--", name).strip())


def is_doc_for(doc: str, path: str, config: dict[str, str]) -> bool:
    """A map, kit detail doc or README.md in the path's folder or a folder above it."""
    if posixpath.basename(doc) not in ("AGENTS.md", "README.md", unit_doc(config), map_file(config)):
        return False
    folder = posixpath.dirname(doc)
    return not folder or path.startswith(folder + "/")


def map_anchors(repo: Path, code: list[str], name: str = "AGENTS.md") -> list[tuple[str, str, str]]:
    """(map, line, path) for every path named by a map above a changed file."""
    maps = set()
    for path in code:
        folder = posixpath.dirname(path)
        while True:
            candidate = posixpath.join(folder, name) if folder else name
            if (repo / candidate).is_file():
                maps.add(candidate)
            if not folder:
                break
            folder = posixpath.dirname(folder)
    if not maps:
        return []
    out = subprocess.run(["sh", ".agents/kit/check.sh", "--anchors", *sorted(maps)], cwd=repo,
                         capture_output=True, text=True, timeout=30).stdout
    anchors = []
    for line in out.splitlines():
        parts = line.split("\t")
        if len(parts) == 3:
            anchors.append((parts[0], parts[1], posixpath.normpath(parts[2])))
    return anchors


def changes_shape(repo: Path, folder: str, path: str, kind: str) -> bool:
    """A file added to or removed from the folder itself, or a whole subfolder
    that is new or gone: what a map row for the folder may need to say."""
    parts = path[len(folder) + 1:].split("/")
    if len(parts) == 1:
        return True
    sub = posixpath.join(folder, parts[0])
    if kind == "D":
        return not (repo / sub).exists()
    return not git(repo, "ls-files", "--", sub).strip()


def docs_items(repo: Path, config: dict[str, str], changes: dict[str, str], reminded: set[str]) -> list[str]:
    code = sorted(path for path in changes
                  if not path.endswith(".md") and not skipped(path, config) and path not in reminded)
    docs = [path for path in changes if path.endswith(".md")]
    code = [path for path in code if not any(is_doc_for(doc, path, config) for doc in docs)]
    if not code:
        return []
    anchors = map_anchors(repo, code, map_file(config))
    interface = config.get("INTERFACE_GLOBS", "").split()
    items = []
    for path in code:
        reason = ""
        for map_path, line, anchor in anchors:
            if path == anchor or fnmatch.fnmatch(path, anchor):
                reason = f"`{path}` is named in {map_path} (line {line})"
                break
            if changes[path] in "AD" and path.startswith(anchor + "/") and (repo / anchor).is_dir() \
                    and changes_shape(repo, anchor, path, changes[path]):
                verb = "added to" if changes[path] == "A" else "removed from"
                reason = f"`{path}` was {verb} `{anchor}/`, which {map_path} names (line {line})"
                break
        if not reason and any(fnmatch.fnmatch(path, glob) or fnmatch.fnmatch(posixpath.basename(path), glob)
                              for glob in interface):
            reason = f"`{path}` is an interface file (INTERFACE_GLOBS); check the {unit_doc(config)} that documents it"
        if reason:
            items.append((path, reason))
    reminded.update(path for path, _ in items)
    return [f"- {reason}" for _, reason in items[:5]] + (
        [f"- and {len(items) - 5} more"] if len(items) > 5 else [])


def hidden_link_items(repo: Path, changes: dict[str, str], reminded: set[str]) -> list[str]:
    """Rows of a map's "Hidden links" section whose first path changed this turn."""
    try:
        out = subprocess.run(["sh", ".agents/kit/check.sh", "--links"], cwd=repo,
                             capture_output=True, text=True, timeout=30).stdout
    except (OSError, subprocess.TimeoutExpired):
        return []

    def matches(path: str, pattern: str) -> bool:
        pattern = pattern.rstrip("/")
        return path == pattern or fnmatch.fnmatch(path, pattern) or path.startswith(pattern + "/")

    items = []
    for line in out.splitlines():
        parts = line.split("\t")
        if len(parts) != 4:
            continue
        map_path, number, source, target = parts
        key = f"link:{source}>{target}"
        if key in reminded or any(matches(path, target) for path in changes):
            continue  # reminded already, or the turn changed the other side too
        hits = sorted(path for path in changes if matches(path, source))
        if hits:
            reminded.add(key)
            items.append(f"- `{hits[0]}` changed, and `{target}` depends on it "
                         f"({map_path} line {number}): check that it still matches.")
    return items


def task_item(repo: Path, config: dict[str, str], changes: dict[str, str], reminded: set[str],
              start: float) -> str:
    """The active task file of this branch, when code changed and the session has not touched it."""
    if not any(not path.endswith(".md") and not skipped(path, config) for path in changes):
        return ""
    work = repo / ".agents" / "work"
    if not work.is_dir():
        return ""
    branch = git(repo, "symbolic-ref", "--short", "-q", "HEAD").strip()
    for task in sorted(work.glob("*" + (config.get("DOC_SUFFIX") or ".md"))):
        head = task.read_text(errors="replace").replace("\r\n", "\n")
        status = re.search(r"^Status:[ \t]*(\S+)", head, re.M)
        task_branch = re.search(r"^Branch:[ \t]*(.+?)[ \t]*$", head, re.M)
        if not status or task_status(task, head) != "active":
            continue
        if branch and task_branch and task_branch.group(1) != branch:
            continue
        key = f"task:{task.name}"
        if key in reminded or task.stat().st_mtime >= start:
            continue
        reminded.add(key)
        return TASK_FILE.format(path=task.relative_to(repo).as_posix())
    return ""


def front_paths(doc: Path) -> list[str]:
    text = doc.read_text(errors="replace")
    match = re.match(r"---\n(.*?)\n---", text.replace("\r\n", "\n"), re.S)
    found = re.search(r"^source_paths:\s*\[?(.*?)\]?\s*$", match.group(1), re.M) if match else None
    return [p.strip(" '\"") for p in found.group(1).split(",") if p.strip(" '\"")] if found else []


def mark_stale_learning(repo: Path, config: dict[str, str], changes: dict[str, str], state_dir: Path) -> None:
    folder = repo / config.get("LEARNING_DIR", "learning_docs")
    if not config.get("LEARNING_DIR", "learning_docs") or not folder.is_dir():
        return
    code = [path for path in changes if not path.endswith(".md")]
    stale_file = state_dir.parent / "stale-learning"
    known = set(stale_file.read_text().split()) if stale_file.exists() else set()
    for doc in sorted(folder.rglob("*.md")):
        name = doc.relative_to(repo).as_posix()
        sources = [source.rstrip("/") for source in front_paths(doc)]
        if name not in known and any(path == s or path.startswith(s + "/") for s in sources for path in code):
            known.add(name)
    if known:
        stale_file.write_text("".join(f"{name}\n" for name in sorted(known)))


def repo_root(cwd: str) -> Path:
    found = subprocess.run(["git", "-C", cwd, "rev-parse", "--show-toplevel"],
                           capture_output=True, text=True).stdout.strip()
    return Path(found or cwd).resolve()


def session_name(event: dict) -> str:
    return re.sub(r"[^A-Za-z0-9_-]", "_", str(event.get("session_id") or "default"))[:80]


def fresh_state_dir(state_dir: Path) -> Path:
    state_dir.mkdir(parents=True, exist_ok=True)
    for old in state_dir.glob("*.json"):  # sessions older than a week
        if old.stat().st_mtime < time.time() - 7 * 86400:
            old.unlink()
    return state_dir


def run_repo(repo: Path, event: dict, baseline: bool) -> tuple[str, dict[str, str], str]:
    """The docs step for one repo with the kit: the reason to block (empty: let
    the stop through), the files this turn changed there, and a notice for the
    user that never blocks (empty: none)."""
    git_dir = git(repo, "rev-parse", "--git-dir").strip()  # per worktree: worktrees share the common dir
    state_dir = fresh_state_dir((repo / git_dir / "agent-kit" / "state").resolve())
    state_file = state_dir / f"{session_name(event)}.json"
    now = snapshot(repo)

    def save(reminded: list[str] | set[str]) -> None:
        state_file.write_text(json.dumps({"snapshot": now, "reminded": sorted(reminded), "start": start}))

    if baseline:
        start = time.time()
        save([])
        setup_done(repo, read_config(repo), git_dir)  # marks a finished setup
        return "", {}, ""
    state = json.loads(state_file.read_text()) if state_file.exists() else None
    start = (state or {}).get("start") or time.time()
    if state is None:
        if not turn_used_change_tools(event.get("transcript_path")):
            save([])
            return "", {}, ""
        state = {"snapshot": {"head": now["head"], "files": {}}, "reminded": []}
    changes = changes_since(repo, state["snapshot"], now)
    reminded = set(state.get("reminded", []))
    if not changes:
        return "", {}, ""
    config = read_config(repo)
    beside = config.get("MAPS") == "beside"
    wired = beside or (repo / "AGENTS.override.md").exists()  # a workspace wires own-mode repos too
    if wired and any(posixpath.basename(path) in TEAM_NAMES + (map_file(config),) for path in changes):
        try:  # a map changed: refresh the local files that connect it to each agent
            subprocess.run(["sh", ".agents/kit/wire.sh", "--quiet"], cwd=repo,
                           capture_output=True, timeout=60)
        except (OSError, subprocess.TimeoutExpired):
            pass
    setup_pending = not setup_done(repo, config, git_dir)
    failures = failing_checks(repo, sorted(changes), setup_pending)
    if failures:  # keep the old snapshot, so the next turn checks these files again
        return CHECKS_FAILING.format(failures=failures), changes, ""
    notice = ""
    if setup_pending and "setup:map" not in reminded:  # once per session
        reminded.add("setup:map")
        notice = SETUP_PENDING.format(map_file=map_file(config))
    mark_stale_learning(repo, config, changes, state_dir)
    if beside:
        team = sorted(path for path in changes if posixpath.basename(path) in TEAM_NAMES
                      and f"team:{path}" not in reminded
                      and git(repo, "ls-files", "--", path).strip())
        if team:
            reminded.update(f"team:{path}" for path in team)
            save(reminded)
            return TEAM_FILE.format(files=", ".join(f"`{path}`" for path in team),
                                    map_file=map_file(config)), changes, notice
    items = docs_items(repo, config, changes, reminded)
    links = hidden_link_items(repo, changes, reminded)
    task = task_item(repo, config, changes, reminded, start)
    save(reminded)
    reasons = []
    if items:
        reasons.append(REMINDER.format(items="\n".join(items), unit_doc=unit_doc(config)))
    if links:
        reasons.append(HIDDEN_LINKS.format(items="\n".join(links)))
    if task:
        reasons.append(task)
    return "\n\n".join(reasons), changes, notice


def plain_changes(repo: Path, state_dir: Path, event: dict, baseline: bool) -> dict[str, str]:
    """Files changed this turn in a repo without the kit. The state stays in the
    workspace, so nothing is written inside that repo."""
    key = re.sub(r"[^A-Za-z0-9_-]", "_", repo.name)
    state_file = fresh_state_dir(state_dir) / f"{session_name(event)}-{key}.json"
    now = snapshot(repo)
    before = json.loads(state_file.read_text())["snapshot"] if state_file.exists() and not baseline else None
    state_file.write_text(json.dumps({"snapshot": now}))
    return changes_since(repo, before, now) if before else {}


def link_items(links: str, changed: dict[str, dict[str, str]], reminded: set[str]) -> list[str]:
    """LINKS entries "repo:path>repo:path" whose provider side changed this turn."""
    items = []
    for link in links.split():
        source, _, target = link.partition(">")
        repo, _, pattern = source.partition(":")
        if not target or repo not in changed or link in reminded:
            continue
        pattern = pattern.rstrip("/")
        hits = sorted(path for path in changed[repo]
                      if fnmatch.fnmatch(path, pattern) or path.startswith(pattern + "/"))
        if hits:
            reminded.add(link)
            items.append(f"- `{repo}/{hits[0]}` changed, and `{target.replace(':', '/', 1)}` uses it: "
                         "check that it still matches, in the same task.")
    return items


def workspace_repo_map(root: Path, repos: list[str], config: dict) -> dict[str, Path]:
    """Map each workspace repo alias to its resolved directory path."""
    mapping: dict[str, Path] = {}
    for token in config.get("REPOS", "").split():
        alias, sep, raw_path = token.partition("=")
        path_str = raw_path if sep else alias
        key = alias if sep else Path(path_str).name
        mapping[key] = (root / path_str).resolve()
    for entry in repos:
        alias, sep, raw_path = entry.partition("=")
        path_str = raw_path if sep else alias
        key = alias if sep else entry
        mapping[key] = (root / path_str).resolve()
    return mapping


def run_workspace(root: Path, repos: list[str], event: dict, baseline: bool) -> tuple[str, str]:
    """Every repo of a workspace: one merged reason, plus the LINKS between repos,
    and the repos' merged notices that never block."""
    config = read_config_file(root / ".agent-workspace" / "workspace.conf")
    links = config.get("LINKS", "")
    state_dir = root / ".agent-workspace" / "state"
    repo_paths = workspace_repo_map(root, repos, config)
    kit_aliases: list[str] = []
    for entry in repos:
        alias, _, _ = entry.partition("=")
        kit_aliases.append(alias)
    reasons, notices, changed = [], [], {}
    for alias in kit_aliases:
        repo = repo_paths.get(alias, (root / alias).resolve())
        try:
            reason, changes, notice = run_repo(repo, event, baseline)
        except Exception:  # noqa: BLE001 - one broken repo must not hide the others
            continue
        changed[alias] = changes
        if reason:
            reasons.append(f"[{alias}] {reason}")
        if notice:
            notices.append(f"[{alias}] {notice}")
    providers = {link.partition(":")[0] for link in links.split()} - set(kit_aliases)
    for name in sorted(providers):  # link providers without the kit: changes only
        provider_dir = repo_paths.get(name, (root / name).resolve())
        if (provider_dir / ".git").exists():
            changed[name] = plain_changes(provider_dir, state_dir, event, baseline)
    if baseline:
        return "", ""
    link_state = fresh_state_dir(state_dir) / f"{session_name(event)}-links.json"
    reminded = set(json.loads(link_state.read_text())) if link_state.exists() else set()
    items = link_items(links, changed, reminded)
    link_state.write_text(json.dumps(sorted(reminded)))
    if items:
        reasons.append("Contracts between repos (LINKS in .agent-workspace/workspace.conf):\n" + "\n".join(items))
        goals_dir = root / ".agent-workspace" / "goals"
        if goals_dir.is_dir():
            active = sorted(d.name.split("-", 2)[0] + "-" + d.name.split("-", 2)[1]
                            for d in goals_dir.iterdir()
                            if d.is_dir() and re.match(r"^G-\d+-", d.name))
            if active:
                reasons.append(
                    f"Active workspace goal(s) ({', '.join(active)}): update the provider stage's "
                    "`*.handoff.md` in `.agent-workspace/goals/` before moving to the consumer repo."
                )
    return "\n\n".join(reasons), "\n".join(notices)


def option(argv: list[str], name: str) -> str | None:
    return argv[argv.index(name) + 1] if name in argv and argv.index(name) + 1 < len(argv) else None


def agy_event(event: dict) -> dict:
    """Antigravity's hook input (camelCase) in the names the kit reads. Its
    transcript has another format, so it is left out: the session-start
    baseline already tells what a turn changed."""
    paths = event.get("workspacePaths") or []
    return {"session_id": event.get("conversationId"), "cwd": paths[0] if paths else None,
            "termination": event.get("terminationReason")}


def agy_state_may_continue(state_dir: Path, event: dict, reason: str) -> bool:
    """Antigravity has no stop_hook_active, so the kit keeps its own: the stop
    right after a "continue" always goes through, as in Claude Code and Codex."""
    marker = fresh_state_dir(state_dir) / f"{session_name(event)}-agy-continued"
    if marker.exists() or not reason:
        marker.unlink(missing_ok=True)
        return False
    marker.write_text("1")
    return True


def agy_may_continue(repo: Path, event: dict, reason: str) -> bool:
    """Per-worktree Antigravity continue guard."""
    git_dir = git(repo, "rev-parse", "--git-dir").strip()
    return agy_state_may_continue((repo / git_dir / "agent-kit" / "state").resolve(), event, reason)


def handoff_tasks(root: Path, scope: str, active_only: bool = False) -> list[Path]:
    """List task files in their owning scope."""
    config = read_config(root) if scope == "repo" else {}
    suffix = config.get("DOC_SUFFIX", ".agentk.md") or ".md"
    work = root / (".agents/work" if scope == "repo" else ".agent-workspace/work")
    branch = "(workspace)"
    if scope == "repo":
        branch = git(root, "symbolic-ref", "--short", "-q", "HEAD").strip() or "(detached)"
    tasks = []
    for task in sorted(work.glob("*" + suffix)):
        if not task.is_file() or task.is_symlink():
            continue
        text = task.read_text(errors="replace")
        if active_only and (task_status(task, text) != "active" or task_header(text, "Branch") != branch):
            continue
        tasks.append(task)
    return tasks


def task_header(text: str, name: str) -> str:
    """Read a metadata field above the first section."""
    for line in text.splitlines():
        if line.startswith("## "):
            break
        if line.startswith(name + ": "):
            return line.split(": ", 1)[1]
    return ""


def handoff_path(task: Path, text: str | None = None) -> Path:
    if text is None:
        text = task.read_text(errors="replace")
    identity = task_header(text, "Task-ID")
    metadata = task.parent / ".handoffs"
    valid_id = re.fullmatch(r"(?:[0-9a-f]{40}|[0-9a-f]{64})", identity)
    key_input = f"{identity}\n{task.name}" if valid_id else task.name
    result = subprocess.run(["git", "hash-object", "--stdin"], cwd=task.parent,
                            input=key_input.encode("utf-8"), capture_output=True, check=True, timeout=15)
    key = ("task-" if valid_id else "legacy-") + result.stdout.decode("ascii").strip()
    path = metadata / (key + ".json")
    if path.exists():
        return path

    if valid_id:
        # A saved pre-upgrade record belongs only to the filename it names.
        old_path = metadata / (identity + ".json")
        if old_path.is_file():
            try:
                recorded_task = json_object(json.loads(old_path.read_text())).get("task")
            except (OSError, ValueError):
                recorded_task = None
            if recorded_task == task.name:
                return old_path
            if not isinstance(recorded_task, str) or not recorded_task:
                # A corrupted older record has no filename to disambiguate copies.
                owner = task.parent.parent.parent
                scope = "workspace" if task.parent.parent.name == ".agent-workspace" else "repo"
                matches = [candidate for candidate in handoff_tasks(owner, scope)
                           if task_header(candidate.read_text(errors="replace"), "Task-ID") == identity]
                if matches == [task]:
                    return old_path
    return path


def task_status(task: Path, text: str) -> str:
    """Pause metadata must not rewrite concurrently edited task notes."""
    if handoff_path(task, text).with_suffix(".paused").is_file():
        return "paused"
    return task_header(text, "Status")


def read_handoff(task: Path, path: Path | None = None, check_owner: bool = True) -> dict:
    path = path or handoff_path(task)
    if not path.is_file():
        return {}
    try:
        record = json.loads(path.read_text())
    except (OSError, ValueError) as error:
        raise ValueError(f"invalid handoff record: {path}") from error
    if not isinstance(record, dict):
        raise ValueError(f"invalid handoff record: {path}")
    identity = record.get("id")
    if (not isinstance(identity, str) or not re.fullmatch(r"[0-9a-f]{32}", identity)
            or record.get("scope") not in ("repo", "workspace")
            or not isinstance(record.get("folder"), str) or record.get("task") != task.name):
        raise ValueError(f"invalid handoff record: {path}")
    root = task.parent.parent.parent
    scope = "workspace" if task.parent.parent.name == ".agent-workspace" else "repo"
    if check_owner and (record["folder"] != str(root) or record["scope"] != scope):
        raise ValueError(f"handoff folder or scope mismatch: {path}")
    return record


def atomic_handoff_write(path: Path, text: str, exclusive: bool = False) -> bool:
    """Publish a complete file; the first concurrent creator wins."""
    path.parent.mkdir(parents=True, exist_ok=True)
    stream = tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=path.parent, delete=False)
    temporary = Path(stream.name)
    try:
        with stream:
            stream.write(text)
            stream.flush()
            os.fsync(stream.fileno())
        if path.exists():
            os.chmod(temporary, path.stat().st_mode & 0o777)
        if exclusive:
            os.link(temporary, path)
        else:
            os.replace(temporary, path)
    except FileExistsError:
        if exclusive:
            return False
        raise
    finally:
        temporary.unlink(missing_ok=True)
    return True


def save_handoff(task: Path, root: Path, scope: str, pause: bool = False, recover: bool = False) -> dict:
    """Save an opaque resume ID and a pointer to the task, without copying its content."""
    path = handoff_path(task)
    replace = False
    try:
        record = read_handoff(task, path, check_owner=not recover)
    except ValueError:
        if not recover:
            raise
        record = {}
        replace = True
    if not record:
        resume_id = uuid.uuid5(uuid.NAMESPACE_OID, path.stem).hex if replace else uuid.uuid4().hex
        record = {"id": resume_id, "task": task.name, "scope": scope,
                  "folder": str(root), "created_at": int(time.time())}
        if handoff_path(task) != path:
            raise ValueError("task changed identity; select the current task")
        atomic_handoff_write(path, json.dumps(record) + "\n", exclusive=not replace)
        record = read_handoff(task, path)
    if record.get("folder") != str(root) or record.get("scope") != scope:
        if not recover:
            raise ValueError("handoff folder moved; inspect the task before resuming")
        record.update(folder=str(root), scope=scope)
        if handoff_path(task) != path:
            raise ValueError("task changed identity; select the current task")
        atomic_handoff_write(path, json.dumps(record) + "\n")
        record = read_handoff(task, path)
    if handoff_path(task) != path:
        raise ValueError("task changed identity; select the current task")
    if pause:
        atomic_handoff_write(path.with_suffix(".paused"), "", exclusive=True)
        if handoff_path(task) != path:
            raise ValueError("task changed identity; select the current task")
    return record


def handoff_display(task: Path, record: dict) -> str:
    folder = task.parent.parent.parent
    scope = record["scope"]
    text = task.read_text(errors="replace")
    if read_handoff(task, handoff_path(task, text)).get("id") != record["id"]:
        raise ValueError("task changed identity; select the current task")
    return (f'Open: {folder.as_posix()}\nResume {scope} handoff {record["id"]}\n'
            f'Task: {task.as_posix()} ({task_status(task, text)}, {task_header(text, "Branch")})\n'
            f'Last task update: {time.strftime("%Y-%m-%d %H:%M:%S UTC", time.gmtime(task.stat().st_mtime))}')


def handoff_sources(root: Path, scope: str) -> list[tuple[Path, str]]:
    sources = [(root, scope)]
    if scope == "workspace":
        run = subprocess.run(["sh", str(root / ".agent-workspace/kit/workspace.sh"), "repos", "--paths"],
                             cwd=root, capture_output=True, text=True, timeout=15, check=True)
        for line in run.stdout.splitlines():
            columns = line.split("\t")
            if len(columns) == 3 and columns[2] == "kit":
                sources.append(((root / columns[1]).resolve(), "repo"))
    return sources


def select_handoff_task(root: Path, scope: str, name: str = "") -> Path:
    tasks = handoff_tasks(root, scope)
    if name:
        config = read_config(root) if scope == "repo" else {}
        suffix = config.get("DOC_SUFFIX", ".agentk.md") or ".md"
        tasks = [task for task in tasks if task.name in (name, name + suffix)]
    else:
        tasks = [task for task in tasks if task_status(task, task.read_text()) == "active"]
    if len(tasks) != 1:
        raise ValueError("select one task by file name; run handoff.sh list or task.sh list")
    return tasks[0]


def json_object(value) -> dict:
    return value if isinstance(value, dict) else {}


def quota_windows(event: dict, provider: str) -> list[tuple[float, str, float]]:
    """Normalize percentage readings and absolute reset times."""
    windows = []
    if provider == "claude":
        for name in ("five_hour", "seven_day"):
            item = json_object(json_object(event.get("rate_limits")).get(name))
            windows.append((item.get("used_percentage"), name, item.get("resets_at")))
    elif provider == "codex":
        for name in ("primary", "secondary"):
            item = json_object(event.get(name))
            if item.get("window_minutes") not in (300, 10080):
                continue
            windows.append((item.get("used_percent"), str(item["window_minutes"]), item.get("resets_at")))
    elif provider == "agy":
        model = str(json_object(event.get("model")).get("id", "")).lower()
        for name, value in json_object(event.get("quota")).items():
            item = json_object(value)
            family = name.split("-")[0]
            if family not in model or item.get("disabled"):
                continue
            fraction = item.get("remaining_fraction")
            if not isinstance(fraction, (float, int)):
                continue
            reset_time = item.get("reset_time")
            if not isinstance(reset_time, str):
                continue
            try:
                reset = datetime.fromisoformat(reset_time.replace("Z", "+00:00")).timestamp()
            except (OverflowError, OSError, ValueError):
                continue
            windows.append(((1 - fraction) * 100, name, reset))
    return [(used, name, reset) for used, name, reset in windows
            if isinstance(used, (int, float)) and 0 <= used <= 100
            and isinstance(reset, (int, float)) and time.time() < reset < float("inf")]


def observe_handoff(root: Path, scope: str, event: dict, provider: str, show_existing: bool = False) -> str:
    """Save once for a low quota window when one active task can be identified."""
    config_path = ".agents/agent-kit.conf" if scope == "repo" else ".agent-workspace/workspace.conf"
    threshold = float(read_config_file(root / config_path).get("HANDOFF_THRESHOLD", "85"))
    if not 1 <= threshold <= 100:
        raise ValueError("set HANDOFF_THRESHOLD to a number from 1 to 100")
    low = [(used, name, reset) for used, name, reset in quota_windows(event, provider) if used >= threshold - 1e-8]
    if not low:
        return ""
    candidates = [(task, owner, level) for owner, level in handoff_sources(root, scope)
                  for task in handoff_tasks(owner, level, active_only=True)]
    if len(candidates) != 1:
        if candidates:
            return "agent-kit: quota low; multiple active tasks. Save the desired task with handoff.sh pause <name>."
        return ""
    task, owner, level = candidates[0]
    record = save_handoff(task, owner, level)
    first = False
    for _, name, reset in low:
        window = hashlib.sha256(f"{provider}:{name}:{int(reset)}".encode()).hexdigest()
        path = handoff_path(task)
        marker = path.with_name(f"{path.stem}.{record['id']}.{window}.seen")
        if not marker.exists() and atomic_handoff_write(marker, "", exclusive=True):
            first = True
    if not first and not show_existing:
        return ""
    return "agent-kit: quota handoff saved.\n" + handoff_display(task, record)


def recent_json_lines(stream):
    """Read complete JSON lines backwards, skipping oversized lines in bounded memory."""
    block_size = 65536
    limit = 262144
    position = stream.seek(0, 2)
    tail = b""
    oversized = False
    while position:
        start = max(0, position - block_size)
        stream.seek(start)
        parts = stream.read(position - start).split(b"\n")
        for part in reversed(parts[1:]):
            if not oversized and len(part) + len(tail) <= limit:
                yield part + tail
            tail = b""
            oversized = False
        if len(parts[0]) + len(tail) <= limit and not oversized:
            tail = parts[0] + tail
        else:
            tail = b""
            oversized = True
        position = start
    if not oversized:
        yield tail


def codex_quota(event: dict) -> dict:
    """Read the most recent complete quota record in the current session."""
    path = event.get("transcript_path")
    if not path or not Path(path).is_file():
        return {}
    with open(path, "rb") as stream:
        for line in recent_json_lines(stream):
            if b'"token_count"' not in line:
                continue
            try:
                decoded = json.loads(line)
            except (ValueError, UnicodeError):
                continue
            if not isinstance(decoded, dict):
                continue
            payload = decoded.get("payload")
            if not isinstance(payload, dict):
                continue
            if payload.get("type") == "token_count":
                limits = payload.get("rate_limits")
                return limits if isinstance(limits, dict) else {}
    return {}


def handoff_main(args: list[str]) -> None:
    """Manual handoff commands and opt-in status-line input."""
    root = Path(__file__).resolve().parents[2]
    scope = "workspace" if (root / ".agent-workspace/kit").is_dir() and Path(__file__).parent.parent.name == ".agent-workspace" else "repo"
    command = args[0] if args else ""
    name = args[1] if len(args) > 1 else ""
    if command == "observe" and name in ("claude", "agy"):
        event = json_object(json.load(sys.stdin))
        launch = json_object(event.get("workspace")).get("project_dir") or event.get("cwd")
        if launch and (not isinstance(launch, str) or not Path(launch).is_absolute()):
            return
        root = Path(launch).resolve() if launch else Path.cwd().resolve()
        if not root.is_dir():
            return
        scope = "workspace" if (root / ".agent-workspace/kit/VERSION").is_file() else "repo"
        if scope == "repo":
            if not (root / ".agents/kit/VERSION").is_file():
                root = repo_root(str(root))
            if not (root / ".agents/kit/VERSION").is_file():
                return
        notice = observe_handoff(root, scope, event, name, show_existing=True)
        if notice:
            print(notice)
        return
    if command == "metadata-key":
        task = Path(name).resolve()
        print(handoff_path(task).stem)
        return
    if command in ("pause", "recover"):
        task = select_handoff_task(root, scope, name)
        print(handoff_display(task, save_handoff(task, root, scope, pause=True, recover=command == "recover")))
        return
    if command in ("list", "resume", "activate"):
        sources = handoff_sources(root, scope) if command == "list" else [(root, scope)]
        for owner, level in sources:
            for task in handoff_tasks(owner, level):
                try:
                    path = handoff_path(task)
                    record = read_handoff(task, path)
                except (OSError, ValueError) as error:
                    script = ".agents/kit/handoff.sh" if level == "repo" else ".agent-workspace/kit/handoff.sh"
                    print(f"handoff: {error}; in {owner.as_posix()} run sh {script} recover {task.name}", file=sys.stderr)
                    continue
                if not record:
                    if command == "list":
                        script = ".agents/kit/handoff.sh" if level == "repo" else ".agent-workspace/kit/handoff.sh"
                        print(f"Open: {owner.as_posix()}\nCheckpoint: {task.as_posix()}\nRecover: sh {script} pause {task.name}")
                    continue
                if command == "list" or record["id"] == name:
                    if command != "list" and level == "repo":
                        branch = git(owner, "symbolic-ref", "--short", "-q", "HEAD").strip() or "(detached)"
                        if task_header(task.read_text(), "Branch") != branch:
                            raise ValueError("handoff belongs to another branch; switch to the recorded branch first")
                    if command == "activate":
                        if handoff_path(task) != path:
                            raise ValueError("task changed identity; select the current task")
                        path.with_suffix(".paused").unlink(missing_ok=True)
                    try:
                        print(handoff_display(task, record))
                    except (OSError, ValueError) as error:
                        if command != "list":
                            raise
                        print(f"handoff: {error}; rerun handoff.sh list", file=sys.stderr)
                    if command != "list":
                        return
        if command == "list":
            return
        raise ValueError("handoff ID not found in this scope; run handoff.sh list")
    raise ValueError("usage: handoff.sh pause [task-name] | list | recover <task-name> | resume <id> | activate <id> | observe claude|agy")


def shell_scope_paths(command: str, cwd: Path) -> list[Path]:
    """Extract explicit shell destinations without executing the command."""
    lexer = shlex.shlex(command, posix=True, punctuation_chars=";&|()<>")
    lexer.whitespace_split = True
    try:
        words = list(lexer)
    except ValueError:
        return []
    paths = []
    program = ""
    previous = ""
    file_commands = {"touch", "mkdir", "rm", "mv", "cp", "ln", "tee", "truncate", "cat", "sed"}
    for word in words:
        if word in (";", "&&", "||", "|", "(", ")", "&"):
            if program == previous == "cd":
                cwd = Path.home().resolve()
                paths.append(cwd)
            program = previous = ""
            continue
        if previous in (">", ">>") and word != "/dev/null":
            paths.append((cwd / os.path.expanduser(word)).resolve())
        elif not program:
            program = Path(word).name
        elif (program == "cd" and previous == "cd") or (program == "git" and previous == "-C"):
            destination = (cwd / os.path.expanduser(word)).resolve()
            paths.append(destination)
            if program == "cd":
                cwd = destination
        elif program in file_commands and not word.startswith("-") and ("/" in word or "\\" in word):
            paths.append((cwd / os.path.expanduser(word)).resolve())
        previous = word
    if program == previous == "cd":
        paths.append(Path.home().resolve())
    return paths


def scope_warning(root: Path, event: dict) -> str:
    """Warn about explicit tool destinations outside the launch scope."""
    allowed = [root]
    workspace = Path(__file__).parent.parent.name == ".agent-workspace"
    if workspace:
        config = read_config_file(root / ".agent-workspace/workspace.conf")
        for token in config.get("REPOS", "").split():
            allowed.append((root / token.split("=", 1)[-1]).resolve())
    inputs = json_object(event.get("tool_input"))
    cwd = Path(event.get("cwd") or root).resolve()
    destinations = [cwd]
    workdir = inputs.get("workdir") or inputs.get("cwd")
    if isinstance(workdir, str) and workdir:
        cwd = (cwd / workdir).resolve()
        destinations.append(cwd)
    for key in ("file_path", "notebook_path", "TargetFile", "path"):
        value = inputs.get(key)
        if isinstance(value, str) and value:
            destinations.append((cwd / value).resolve())
    command = inputs.get("command") or inputs.get("cmd") or inputs.get("CommandLine")
    if isinstance(command, str):
        destinations.extend(shell_scope_paths(command, cwd))
    for key in ("patch", "input", "command"):
        value = inputs.get(key)
        if isinstance(value, str):
            for match in re.finditer(r"^\*\*\* (?:(?:Add|Update|Delete) File|Move to): (.+)$", value, re.M):
                destinations.append((cwd / match.group(1)).resolve())
    outside = []
    for path in destinations:
        if path == Path(os.devnull):
            continue
        inside = any(path == folder or folder in path.parents for folder in allowed)
        if inside and not workspace:
            for parent in (path, *path.parents):
                if parent == root:
                    break
                if (parent / ".git").exists():
                    inside = False
                    break
        if not inside and path not in outside:
            outside.append(path)
    if not outside:
        return ""
    return (f"agent-kit: WARNING work outside session scope {root}: "
            + ", ".join(str(path) for path in outside)
            + ". Verify this is the intended repo/workspace before continuing.")


def register_scope_hook(settings: Path, template: Path) -> None:
    """Merge just the warning hook into an existing kit-managed configuration."""
    if not settings.is_file():
        return
    document = json.loads(settings.read_text())
    hooks = document.get("hooks", {})
    if not any("kit/" in json.dumps(item) for item in hooks.get("SessionStart", [])):
        return
    entry = json.loads(template.read_text())["hooks"]["PostToolUse"][0]
    entries = hooks.setdefault("PostToolUse", [])
    if entry in entries:
        return
    if settings.resolve() != settings.absolute():
        raise ValueError("settings resolve through a symlink; kept unchanged")
    entries.append(entry)
    atomic_handoff_write(settings, json.dumps(document, indent=2) + "\n")


def main(argv: list[str]) -> None:
    raw = sys.stdin.read()
    event = json.loads(raw) if raw.strip() else {}
    baseline = "--baseline" in argv
    quota_notice = ""
    if not baseline and "--agy" not in argv and str(event.get("model", "")).startswith(("gpt-", "o3", "o4")):
        try:
            target = option(argv, "--workspace") or option(argv, "--repo") or str(repo_root(event.get("cwd") or "."))
            level = "workspace" if "--workspace" in argv else "repo"
            quota_notice = observe_handoff(Path(target).resolve(), level, codex_quota(event), "codex")
        except Exception as error:  # Optional quota observation must not suppress the docs checks.
            quota_notice = f"agent-kit: quota handoff could not be saved: {error}; run handoff.sh list"
    agy = "--agy" in argv
    if agy:
        event = agy_event(event)
        if event["termination"] not in (None, "model_stop") and not baseline:
            return  # an error or the step limit ended the turn: never push it on
    if event.get("stop_hook_active") and not baseline:
        if quota_notice:
            print(json.dumps({"systemMessage": quota_notice}))
        return
    workspace = option(argv, "--workspace")
    if workspace:  # a multi-repo workspace: --workspace <root> --repos <dir>...
        ws_root = Path(workspace).resolve()
        repos = argv[argv.index("--repos") + 1:] if "--repos" in argv else []
        reason, notice = run_workspace(ws_root, repos, event, baseline)
        if agy and not baseline and not agy_state_may_continue(ws_root / ".agent-workspace" / "state", event, reason):
            return
    else:
        repo = Path(option(argv, "--repo") or repo_root(event.get("cwd") or ".")).resolve()
        if not (repo / ".agents" / "kit" / "check.sh").exists():
            return
        reason, _, notice = run_repo(repo, event, baseline)
        if agy and not baseline and not agy_may_continue(repo, event, reason):
            return
    notice = "\n".join(part for part in (notice, quota_notice) if part)
    if reason and agy:
        print(json.dumps({"decision": "continue", "reason": reason}))
    elif reason:  # a notice marked shown this turn rides along with the block
        output = {"decision": "block", "reason": reason}
        if notice:
            output["systemMessage"] = notice
        print(json.dumps(output))
    elif notice and not agy:  # shown to the user; the stop goes through
        print(json.dumps({"systemMessage": notice}))


if __name__ == "__main__":
    if sys.argv[1:2] == ["--scope-warning"]:
        try:
            warning = scope_warning(Path(__file__).resolve().parents[2], json_object(json.load(sys.stdin)))
            if warning:
                print(json.dumps({"systemMessage": warning, "hookSpecificOutput": {
                    "hookEventName": "PostToolUse", "additionalContext": warning}}))
        except (OSError, ValueError, TypeError, subprocess.SubprocessError):
            pass
        sys.exit(0)
    if sys.argv[1:2] == ["--register-scope-hook"]:
        try:
            register_scope_hook(Path(sys.argv[2]), Path(sys.argv[3]))
        except (OSError, ValueError, TypeError, AttributeError, KeyError) as error:
            print(f"agent-kit: merge scope warning hook from {sys.argv[3]} into {sys.argv[2]}: {error}", file=sys.stderr)
        sys.exit(0)
    if sys.argv[1:2] == ["--handoff"]:
        try:
            handoff_main(sys.argv[2:])
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            print(f"handoff: {error}", file=sys.stderr)
            sys.exit(1)
        sys.exit(0)
    try:
        main(sys.argv[1:])
    except Exception:  # noqa: BLE001 - a broken hook must never block the agent
        pass
