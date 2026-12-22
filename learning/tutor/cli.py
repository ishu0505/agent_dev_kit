"""Human-operated enrollment and terminal chat entry points."""

import argparse
import json
import os
import shlex
import sys
from pathlib import Path

try:
    import readline
except ImportError:
    readline = None

from .checkpoint import CheckpointError, CheckpointStore
from .data_ops import delete_concept_graph, delete_enrollment_data, delete_orphaned_data, export_learning_data
from .enrollment import MODES, Registry, TutorError
from .evidence import EvidenceError, EvidenceStore, check_freshness, derive_mastery
from .graph import ConceptGraphStore, GraphError, search_graph
from .notes import BRIEF_FILENAME, STUDY_DOCS_DIR, extract_brief_urls, load_brief, save_study_note
from .observer import (
    OBSERVATION_KINDS,
    ObservationError,
    ObservationStore,
    build_observation,
    compute_source_diff,
    read_observation_file,
)
from .provider import PROVIDERS, TextProvider, switch_provider, validate_model_name
from .references import MAX_CONTEXT, MAX_DOWNLOAD, MAX_SOURCES, fetch_public_text
from .revision import build_revision_queue, collect_cross_project_mastery
from .session import MAX_INPUT_BYTES, terminal_text
from .sources import SourceReader, discover_bootstrap_files
from .ui import ThinkingSpinner, render_banner, render_help, render_last_message, render_phase_strip, render_prompt, render_turn
from .visualize import render_concept_mermaid, write_concept_html
from .workflow import Workflow


COLON_COMMANDS = (
    ":load-brief",
    ":bootstrap",
    ":read",
    ":url",
    ":compare",
    ":diff",
    ":drop",
    ":note",
    ":save-note",
    ":phase",
    ":hint",
    ":model",
    ":status",
    ":evidence",
    ":graph",
    ":revise",
    ":visualize",
    ":confidence",
    ":advance",
    ":observations",
    ":review",
    ":paste",
    ":usage",
    ":skip",
    ":help",
    ":quit",
)


def _complete_candidates(line_buffer, text, workflow):
    """Return context-aware Tab completion candidates for colon commands and key arguments."""
    before = line_buffer.lstrip()
    if not before.startswith(":"):
        return []
    parts = before.split()
    ends_with_space = bool(line_buffer) and line_buffer[-1].isspace()
    if len(parts) == 1 and not ends_with_space:
        return [cmd for cmd in COLON_COMMANDS if cmd.startswith(text)]
    cmd = parts[0]
    completing_first_arg = (len(parts) == 1 and ends_with_space) or (len(parts) == 2 and not ends_with_space)
    if not completing_first_arg:
        return []
    if cmd == ":phase":
        options = workflow.phase_status()["available_phases"]
    elif cmd == ":diff":
        options = [sid for sid, ref in sorted(workflow.references.items()) if ref.kind == "local"]
    elif cmd == ":drop":
        options = sorted(workflow.references.keys())
    elif cmd == ":model":
        options = list(PROVIDERS)
    else:
        return []
    return [opt for opt in options if opt.startswith(text)]


def _build_completer(workflow):
    """Build a readline completer closure backed by _complete_candidates."""
    def complete(text, state):
        if readline is None:
            return None
        line_buffer = readline.get_line_buffer()
        endidx = readline.get_endidx() if hasattr(readline, "get_endidx") else len(line_buffer)
        matches = _complete_candidates(line_buffer[:endidx], text, workflow)
        return matches[state] if state < len(matches) else None
    return complete


def _configure_readline(workflow):
    """Enable Tab completion for GNU readline and macOS libedit without crashing in non-TTY."""
    if readline is None or not sys.stdin.isatty():
        return False
    try:
        delims = readline.get_completer_delims().replace(":", "")
        readline.set_completer_delims(delims)
        readline.set_completer(_build_completer(workflow))
        if "libedit" in (getattr(readline, "__doc__", "") or ""):
            readline.parse_and_bind("bind ^I rl_complete")
        else:
            readline.parse_and_bind("tab: complete")
        return True
    except (AttributeError, OSError, RuntimeError, ValueError):
        return False


def _parse_model_switch_args(parameters, current_provider_name):
    """Parse :model [PROVIDER] [MODEL] arguments into (provider_name, validated_model) or None."""
    raw = parameters.strip()
    if not raw:
        return None
    try:
        tokens = shlex.split(raw)
    except ValueError:
        raise TutorError("Use :model [PROVIDER] [MODEL].") from None
    if len(tokens) > 2:
        raise TutorError("Use :model [PROVIDER] [MODEL] (at most 2 arguments).")
    if len(tokens) == 1:
        tok = tokens[0]
        if tok in PROVIDERS:
            new_provider, raw_model = tok, None
        else:
            new_provider = current_provider_name
            raw_model = None if tok.lower() in ("default", "none") else tok
    else:
        prov_tok, model_tok = tokens
        if prov_tok not in PROVIDERS:
            raise TutorError(f"Unknown provider '{terminal_text(prov_tok)}'. Supported: {', '.join(PROVIDERS)}.")
        new_provider = prov_tok
        raw_model = None if model_tok.lower() in ("default", "none") else model_tok
    clean_model = validate_model_name(raw_model)
    if new_provider in ("anthropic", "openai") and not clean_model:
        raise TutorError(f"Specify a model name for {new_provider} (e.g. :model {new_provider} <model>).")
    return new_provider, clean_model


def _handle_model(parameters, workflow):
    """Inspect or live-switch the active tutor provider/model after human confirmation."""
    current = workflow.session.provider
    parsed = _parse_model_switch_args(parameters, current.name)
    if parsed is None:
        current_model = getattr(current, "model", None) or "default"
        print(f"Provider: {terminal_text(current.name)} | Model: {terminal_text(current_model)}")
        print(f"Usage: :model <model> | :model <provider> [model] (providers: {', '.join(PROVIDERS)}; use 'default' to reset)")
        return current
    new_provider_name, clean_model = parsed
    label = clean_model or "default"
    confirm(f"Switch tutor to {new_provider_name} (model: {label})? Future turns and approved excerpts will be sent to this provider/model.")
    new_provider = switch_provider(current, new_provider_name, model=clean_model)
    workflow.session.provider = new_provider
    print(f"Switched tutor to {terminal_text(new_provider.name)} (model: {terminal_text(new_provider.model or 'default')}).")
    return new_provider


def default_state_dir(override=None):
    """Resolve the private centralized learning state directory."""
    if override:
        return Path(override)
    env_path = os.environ.get("AGENT_KIT_LEARNING_DIR")
    if env_path:
        return Path(env_path)
    return Path.home() / ".local" / "state" / "agent-kit-learning"


def arguments(argv):
    parser = argparse.ArgumentParser(description="Opt-in, read-only engineering tutor (managed terminal sessions).")
    parser.add_argument("--state-dir", default=None, help="Private centralized learning state directory (default: ~/.local/state/agent-kit-learning or AGENT_KIT_LEARNING_DIR).")
    commands = parser.add_subparsers(dest="command", required=True)
    for command in ("enroll", "mode"):
        sub = commands.add_parser(command)
        sub.add_argument("mode", choices=MODES)
        sub.add_argument("folder")
    for command in ("status", "evidence", "reset"):
        sub = commands.add_parser(command)
        sub.add_argument("folder")
    commands.add_parser("list")
    unenroll = commands.add_parser("unenroll")
    unenroll.add_argument("folder")
    unenroll.add_argument("--purge", action="store_true", help="Also delete saved checkpoints and learning evidence for this folder.")
    graph_cmd = commands.add_parser("graph")
    graph_cmd.add_argument("query", nargs="?", default="")
    export_cmd = commands.add_parser("export")
    export_cmd.add_argument("--out", required=True)
    export_cmd.add_argument("--folder", default=None)
    delete_cmd = commands.add_parser("delete-data")
    delete_target = delete_cmd.add_mutually_exclusive_group(required=True)
    delete_target.add_argument("--graph", action="store_true")
    delete_target.add_argument("--orphans", action="store_true")
    delete_target.add_argument("folder", nargs="?")
    capture_cmd = commands.add_parser("capture")
    capture_cmd.add_argument("folder")
    capture_cmd.add_argument("--kind", required=True, choices=OBSERVATION_KINDS)
    capture_cmd.add_argument("--label", required=True)
    capture_cmd.add_argument("--from-file", required=True)
    revise_cmd = commands.add_parser("revise")
    revise_cmd.add_argument("folder", nargs="?", default=None)
    viz_cmd = commands.add_parser("visualize")
    viz_cmd.add_argument("query", nargs="?", default="")
    viz_cmd.add_argument("--format", choices=("mermaid", "html"), default="mermaid")
    viz_cmd.add_argument("--out", default=None)
    viz_cmd.add_argument("--folder", default=None)
    launch = commands.add_parser("start")
    launch.add_argument("folder")
    launch.add_argument("--provider", required=True, choices=PROVIDERS)
    launch.add_argument("--model", default="")
    return parser.parse_args(argv)


def confirm(prompt):
    if input(prompt + " Type YES to confirm: ").strip().upper() != "YES":
        raise TutorError("Cancelled by the human. No requested action was taken.")


def selection_arguments(text):
    """Parse a human-entered source location and optional inclusive line range."""
    try:
        fields = shlex.split(text)
        if len(fields) == 1:
            return fields[0], 1, None
        if len(fields) == 2:
            first, last = fields[1].split(":", 1)
            return fields[0], int(first), int(last)
    except ValueError:
        pass
    raise TutorError("Use a quoted path or URL, optionally followed by FIRST:LAST.")


def _ask_with_spinner(workflow, provider, *args, **kwargs):
    with ThinkingSpinner(provider.name):
        return workflow.ask(*args, **kwargs)


def _sync_phase_strip(workflow, last_phase):
    current_phase = workflow.phase_status()["phase"]
    if current_phase != last_phase:
        print(render_phase_strip(workflow))
    return current_phase


def attach_sources(command, arguments, workflow, sources, provider, checkpoint):
    """Read only explicit human selections and ground the next tutor turn in them."""
    if not workflow.goal or workflow.session.pending is not None:
        raise TutorError("Describe your goal and answer or skip any pending assessment before attaching sources.")
    selections = []
    if command == ":compare":
        try:
            paths = shlex.split(arguments)
        except ValueError:
            raise TutorError("Use :compare DOC_PATH SOURCE_PATH, with paths quoted if needed.") from None
        if len(paths) != 2 or paths[0] == paths[1]:
            raise TutorError("Use :compare DOC_PATH SOURCE_PATH with two distinct files.")
        confirm(f"Read and send both selected files to {provider.name} for comparison?")
        for path in paths:
            selections.append(("local", path, sources.read(path, limit=MAX_DOWNLOAD), 1, None))
    else:
        locator, first, last = selection_arguments(arguments)
        confirm(f"Read and send selected source {terminal_text(locator)} to {provider.name}?")
        if command == ":url":
            selections.append(("web", locator, fetch_public_text(locator), first, last))
        else:
            selections.append(("local", locator, sources.read(locator, limit=MAX_DOWNLOAD), first, last))
    attached = workflow.attach_many(selections)
    checkpoint.save(workflow)
    for reference in attached:
        print(f"Attached [{reference.identifier}] {terminal_text(reference.locator)} lines {reference.first_line}-{reference.last_line}.")
    identifiers = tuple(reference.identifier for reference in attached)
    if command == ":compare":
        if len(set(identifiers)) != 2:
            raise TutorError("Select two distinct source snapshots.")
        request = "Compare the documentation excerpt with the implementation excerpt. Identify verified agreements, discrepancies and what remains unknown. Cite both selected source IDs."
    else:
        request = "Explain how the newly selected source relates to my goal. Cite the selected source ID and ask a learning question; do not solve the exercise."
    turn = _ask_with_spinner(workflow, provider, request, identifiers, record_submission=False)
    checkpoint.save(workflow)
    print(render_turn(turn, workflow.phase_status()))


def show_progress(workflow):
    print("Goal: " + terminal_text(workflow.goal or "Not set"))
    for index, milestone in enumerate(workflow.milestones):
        marker = "completed task" if index < workflow.completed else "to do"
        print(f"{index + 1}. [{marker}] {terminal_text(milestone)}")
    for reference in workflow.references.values():
        print(f"[{reference.identifier}] {terminal_text(reference.locator)} lines {reference.first_line}-{reference.last_line} ({reference.kind} snapshot)")
    if workflow.session.pending:
        print("Pending question:\n" + workflow.session.pending.display())


def show_evidence(events, stale_ids):
    if not events:
        print("No learning evidence recorded yet.")
        return
    mastery = derive_mastery(events, stale_ids)
    if mastery:
        print("Derived concept status (evidence-backed, not a raw percentage):")
        for cid, info in sorted(mastery.items()):
            conf = f", confidence={info['last_confidence']}%" if info["last_confidence"] is not None else ""
            stale_note = f", stale={info['stale_count']}" if info["stale_count"] else ""
            print(f"- {cid}: {info['status']} ({info['evidence_count']} event(s){conf}{stale_note})")
            for misc in info["open_misconceptions"]:
                print(f"  gap: {terminal_text(misc)}")
    print("Recent evidence events:")
    for item in events[-10:]:
        stale_tag = " [STALE SOURCE]" if item["event_id"] in stale_ids else ""
        conf = f" conf={item['confidence']}%" if item["confidence"] is not None else ""
        concepts = f" concepts={','.join(item['concept_ids'])}" if item["concept_ids"] else ""
        print(f"- [{item['timestamp']}] {item['kind']}/{item['outcome']}{conf}{concepts}{stale_tag}: {terminal_text(item['prompt'])}")


def show_graph(graph, query=""):
    matched, chains = search_graph(graph, query)
    if not matched:
        print("No concepts found in the personal concept graph.")
        return
    print(f"Personal concept graph ({len(matched)} concept(s), coverage only — not proof of mastery):")
    for node in matched:
        prov_count = len(node["provenance"])
        print(f"- {node['id']} ({terminal_text(node['name'])}): {terminal_text(node['statement'])} [{prov_count} source(s)]")
        if node["aliases"]:
            print("  aliases: " + terminal_text("; ".join(node["aliases"])))
    if chains:
        print("Reasoning / prerequisite chains:")
        for chain in chains:
            premises = " + ".join(chain["premises"])
            print(f"- ({premises}) --{chain['relation']}--> {chain['conclusion']}")


def _parse_confidence_arg(raw):
    text = raw.strip()
    if text.endswith("%"):
        text = text[:-1]
    if not text.isdigit() or not 0 <= int(text) <= 100:
        raise TutorError("Use :confidence 0-100 (integer percentage).")
    return int(text)


def show_observations(items):
    if not items:
        print("No captured observations in inbox. Use `learn.py capture` in your terminal to add one.")
        return
    print("Human-captured observations (sent to tutor only when you run :review):")
    for item in items:
        state = "reviewed" if item["consumed"] else "pending"
        print(f"- {item['obs_id']} [{state}] ({item['kind']}) {terminal_text(item['label'])} @ {item['timestamp']}")


def show_revision_queue(items):
    if not items:
        print("No concepts due for revision yet.")
        return
    print("Prioritized retrieval-practice queue (evidence-backed):")
    for idx, item in enumerate(items, start=1):
        print(f"{idx}. {item['concept_id']} ({terminal_text(item['name'])}) [{item['status']}] — {item['reason']}")


def _handle_bootstrap(workflow, sources, provider, checkpoint):
    """Discover key repo docs or starter files locally and attach them after one YES confirmation."""
    if workflow.session.pending is not None:
        raise TutorError("Answer or skip the pending assessment before running :bootstrap.")
    remaining_slots = MAX_SOURCES - len(workflow.references)
    current_json = len(json.dumps([r.context() for r in workflow.references.values()], ensure_ascii=False).encode("utf-8"))
    remaining_budget = max(0, MAX_CONTEXT - current_json - 1024)
    selected, notes = discover_bootstrap_files(
        sources,
        workflow.session.enrollment.mode,
        max_files=min(6, remaining_slots),
        budget_bytes=remaining_budget,
    )
    for note in notes:
        print(terminal_text(note))
    if not selected:
        raise TutorError("No standard docs or starter files can be preloaded right now. Use :read PATH, :drop SOURCE_ID, or :url HTTPS_URL.")
    print("Discovered files to preload:")
    for rel, _content, first_line, last_line in selected:
        print(f"  - {terminal_text(rel)} (lines {first_line}-{last_line})")
    confirm(f"Attach these {len(selected)} file(s) and send to {provider.name} to ground the learning plan?")
    prev_goal = workflow.goal
    try:
        if not workflow.goal:
            if workflow.session.enrollment.mode == "learn-repo":
                workflow.goal = f"Master the architecture, features and code of {workflow.session.enrollment.root.name}."
            else:
                workflow.goal = f"Build and master the project in {workflow.session.enrollment.root.name}."
        selections = [("local", rel, content, first_line, last_line) for rel, content, first_line, last_line in selected]
        attached = workflow.attach_many(selections)
    except BaseException:
        workflow.goal = prev_goal
        raise
    checkpoint.save(workflow)
    for reference in attached:
        print(f"Attached [{reference.identifier}] {terminal_text(reference.locator)} lines {reference.first_line}-{reference.last_line}.")
    identifiers = tuple(reference.identifier for reference in attached)
    if workflow.session.enrollment.mode == "learn-repo":
        request = "Synthesize the repository's architecture and key components from the attached docs (citing relevant source IDs), propose a structured learning plan (milestones), and name which real code files we should validate next with :compare or :read."
    else:
        request = "Review the attached starter/project files (citing relevant source IDs), ask what external specs/RFCs or notes I want to add via :url or :read, check my prior knowledge, and propose a build roadmap."
    turn = _ask_with_spinner(workflow, provider, request, (), record_submission=False, any_of_sources=identifiers)
    checkpoint.save(workflow)
    print(render_turn(turn, workflow.phase_status()))


def _handle_review(parameters, workflow, obs_store, provider, checkpoint):
    if workflow.session.pending is not None:
        raise TutorError("Answer or skip the pending assessment before reviewing an observation.")
    if not workflow.goal:
        raise TutorError("Describe your learning goal before reviewing an observation.")
    items = obs_store.load()
    obs_id = parameters.strip()
    if obs_id:
        target = next((item for item in items if item["obs_id"] == obs_id), None)
    else:
        target = next((item for item in reversed(items) if not item["consumed"]), None)
    if target is None:
        raise TutorError("No matching pending observation. Run :observations to see available items.")
    confirm(f"Send captured {target['kind']} observation '{terminal_text(target['label'])}' to {provider.name}?")
    prev_phase = workflow.phase
    prev_hint = workflow.hint_level
    try:
        workflow.set_phase("reviewing")
        request = "Review the learner's captured observation (untrusted data). Diagnose conceptual gaps, ask a guiding question or give the smallest hint; never provide a patch or solution."
        turn = _ask_with_spinner(
            workflow,
            provider,
            request,
            record_submission=False,
            extra_context={"human_observation": {"kind": target["kind"], "label": target["label"], "text": target["text"]}},
        )
    except BaseException:
        workflow.phase = prev_phase
        workflow.hint_level = prev_hint
        raise
    obs_store.mark_consumed(target["obs_id"])
    checkpoint.save(workflow)
    print(render_turn(turn, workflow.phase_status()))


def _handle_diff(parameters, workflow, sources, provider, checkpoint):
    if workflow.session.pending is not None or not workflow.goal:
        raise TutorError("Describe your goal and answer or skip any pending assessment before diffing a source.")
    source_id = parameters.strip()
    if source_id not in workflow.references:
        raise TutorError("Select an attached local source ID from :status (e.g. :diff S1).")
    ref = workflow.references[source_id]
    try:
        diff_text = compute_source_diff(ref, sources)
    except TutorError:
        changed = workflow.revalidate(sources)
        if changed:
            checkpoint.save(workflow)
            print("Source is no longer accessible and was removed: " + terminal_text(", ".join(changed)))
            return
        raise
    if not diff_text:
        print(f"No changes detected in [{source_id}] since it was attached.")
        return
    confirm(f"Send bounded diff of {terminal_text(ref.locator)} to {provider.name}?")
    current_source = sources.read(ref.locator, limit=MAX_DOWNLOAD)
    total_lines = len(current_source.splitlines())
    prev_refs = dict(workflow.references)
    prev_next_ref = workflow.next_reference
    prev_history = list(workflow.session.history)
    prev_pending = workflow.session.pending
    prev_recall = workflow.session.last_recall
    prev_phase = workflow.phase
    prev_hint = workflow.hint_level
    try:
        active_source_id = source_id
        if total_lines == 0:
            workflow.remove_source(source_id)
            active_source_id = None
        else:
            new_first = min(ref.first_line, total_lines)
            new_last = min(ref.last_line, total_lines) if ref.last_line >= new_first else total_lines
            if new_first != ref.first_line:
                workflow.remove_source(source_id)
            attached = workflow.attach_many([("local", ref.locator, current_source, new_first, new_last)])
            active_source_id = attached[0].identifier
        other_changed = workflow.revalidate(sources)
        if other_changed:
            print("Other changed local sources removed: " + terminal_text(", ".join(other_changed)))
        workflow.set_phase("reviewing")
        request = "Review the learner's bounded local diff (untrusted data). Ask about their reasoning, highlight conceptual gaps or edge cases, and give at most a small conceptual hint; never give a patch or solution."
        turn = _ask_with_spinner(
            workflow,
            provider,
            request,
            record_submission=False,
            extra_context={"local_diff": {"source": active_source_id, "locator": ref.locator, "diff": diff_text}},
        )
    except BaseException:
        workflow.references = prev_refs
        workflow.next_reference = prev_next_ref
        workflow.session.history = prev_history
        workflow.session.pending = prev_pending
        workflow.session.last_recall = prev_recall
        workflow.phase = prev_phase
        workflow.hint_level = prev_hint
        raise
    checkpoint.save(workflow)
    print(render_turn(turn, workflow.phase_status()))


def _read_paste_block():
    """Read multi-line learner input until a line containing only '.' or EOF."""
    print("Paste multi-line input. Enter '.' on its own line (or Ctrl-D) to submit:")
    lines = []
    total_bytes = 0
    while True:
        try:
            line = input()
        except EOFError:
            break
        if line.strip() == ".":
            break
        total_bytes += len(line.encode("utf-8")) + 1
        if total_bytes > MAX_INPUT_BYTES:
            raise TutorError("Pasted input exceeds the maximum message size (64 KiB).")
        lines.append(line)
    return "\n".join(lines)


def _handle_phase(parameters, workflow, checkpoint):
    """Switch the explicit pedagogical phase and persist it to the checkpoint."""
    workflow.set_phase(parameters)
    checkpoint.save(workflow)
    print(render_phase_strip(workflow))


def _handle_hint(parameters, workflow, provider, checkpoint):
    """Advance the 3-rung hint ladder (L1->L2->L3) and ask the tutor for that exact rung."""
    if workflow.session.pending is not None:
        raise TutorError("Answer or skip the pending assessment before requesting a hint.")
    if not workflow.goal:
        raise TutorError("Describe your learning goal first.")
    prev_phase = workflow.phase
    prev_hint = workflow.hint_level
    try:
        level = workflow.next_hint_level()
        request = workflow.hint_prompt(level)
        focus = parameters.strip()
        if focus:
            request = f"{request} Focus on: {focus}"
        turn = _ask_with_spinner(workflow, provider, request, record_submission=False)
    except BaseException:
        workflow.phase = prev_phase
        workflow.hint_level = prev_hint
        raise
    checkpoint.save(workflow)
    print(render_turn(turn, workflow.phase_status()))


def _handle_note(parameters, workflow, checkpoint):
    """Ask the tutor to draft a concise adk-kit study note for a topic."""
    if workflow.session.pending is not None:
        raise TutorError("Answer or skip the pending assessment before requesting a note draft.")
    if not workflow.goal:
        raise TutorError("Describe your learning goal first.")
    topic = parameters.strip()
    if not topic:
        raise TutorError("Use :note TOPIC (for example: :note resp-parser).")
    request = (
        f"Draft a concise study_docs note for '{topic}' based on what I have demonstrated so far. "
        "Include a note_draft object (slug, title, body) in adk-kit writing style: 1-sentence definition, "
        "active voice, short sentences (<=20-25 words), 1 tiny concrete example using inline backticks "
        "(no code fences), and key gotchas."
    )
    turn = _ask_with_spinner(workflow, workflow.session.provider, request, record_submission=False)
    checkpoint.save(workflow)
    print(render_turn(turn, workflow.phase_status()))


def _handle_save_note(parameters, workflow, checkpoint):
    """Preview the pending note draft, confirm with human, and save to study_docs/."""
    arg = parameters.strip()
    if arg not in ("", "--replace"):
        raise TutorError("Use :save-note or :save-note --replace.")
    replace = arg == "--replace"
    draft = workflow.pending_note_draft
    if draft is None:
        raise TutorError("No pending note draft. Run :note TOPIC first.")
    target_rel = f"{STUDY_DOCS_DIR}/{draft['slug']}.agentk.md"
    mode_word = "replace" if replace else "append or create"
    print(f"Target: {target_rel} ({mode_word})")
    print(f"Title:  {terminal_text(draft['title'])}")
    print("---")
    print(terminal_text(draft["body"]))
    print("---")
    confirm(f"Write this study note to {target_rel} ({mode_word})?")
    result = save_study_note(
        workflow.session.enrollment.root,
        draft["slug"],
        draft["title"],
        draft["body"],
        replace=replace,
    )
    workflow.pending_note_draft = None
    checkpoint.save(workflow)
    print(f"Saved study note ({result['action']}): {result['path']} ({result['bytes']} bytes).")


def _handle_load_brief(workflow, provider, checkpoint):
    """Load study_docs/00-brief.agentk.md, attach it, and surface any Reference URLs."""
    if workflow.session.pending is not None:
        raise TutorError("Answer or skip the pending assessment before loading the brief.")
    brief_text = load_brief(workflow.session.enrollment.root)
    urls = extract_brief_urls(brief_text)
    rel_path = f"{STUDY_DOCS_DIR}/{BRIEF_FILENAME}"
    confirm(f"Attach {rel_path} and send it to {provider.name}?")
    prev_goal = workflow.goal
    prev_refs = dict(workflow.references)
    prev_next_ref = workflow.next_reference
    prev_history = list(workflow.session.history)
    prev_recall = workflow.session.last_recall
    try:
        if not workflow.goal:
            if workflow.session.enrollment.mode == "learn-repo":
                workflow.goal = f"Master {workflow.session.enrollment.root.name} using {rel_path}."
            else:
                workflow.goal = f"Pair-build and master {workflow.session.enrollment.root.name} using {rel_path}."
        attached = workflow.attach_many([("local", rel_path, brief_text, 1, None)])
        checkpoint.save(workflow)
    except BaseException:
        workflow.goal = prev_goal
        workflow.references = prev_refs
        workflow.next_reference = prev_next_ref
        workflow.session.history = prev_history
        workflow.session.last_recall = prev_recall
        raise
    ref = attached[0]
    print(f"Attached [{ref.identifier}] {ref.locator} lines {ref.first_line}-{ref.last_line}.")
    if urls:
        print("Reference URLs found in brief (attach any with :url <URL>):")
        for url in urls:
            print(f"  - {terminal_text(url)}")
    request = (
        "Synthesize a structured learning roadmap from the attached brief (kind='plan' with a 'milestones' JSON array "
        "of 1 to 12 short sub-goals, grouping remaining stages if needed), citing its source ID, check my starting point, "
        "and list any Reference URLs from the brief I should attach with :url."
    )
    turn = _ask_with_spinner(workflow, provider, request, (ref.identifier,), record_submission=False)
    checkpoint.save(workflow)
    print(render_turn(turn, workflow.phase_status()))


def _handle_revise(parameters, workflow, registry, sources, checkpoint):
    if workflow.session.pending is not None:
        raise TutorError("Answer or skip the pending assessment before starting a revision check.")
    if not workflow.goal:
        raise TutorError("Describe your learning goal first.")
    queue = build_revision_queue(registry, entry=workflow.session.enrollment, reader=sources, limit=20)
    wanted = parameters.strip()
    target = next((item for item in queue if item["concept_id"] == wanted), None) if wanted else (queue[0] if queue else None)
    if target is None:
        raise TutorError("No matching concept available for revision. Build or study concepts first.")
    prev_phase = workflow.phase
    prev_hint = workflow.hint_level
    try:
        workflow.set_phase("revising")
        request = f"Run a retrieval-practice check (MCQ or free-recall) on concept '{target['concept_id']}' ({target['name']}). Test prediction, reasoning or transfer without revealing the answer."
        turn = _ask_with_spinner(
            workflow,
            workflow.session.provider,
            request,
            record_submission=False,
            extra_context={"revision_target": target},
        )
    except BaseException:
        workflow.phase = prev_phase
        workflow.hint_level = prev_hint
        raise
    checkpoint.save(workflow)
    print(render_turn(turn, workflow.phase_status()))


def chat(entry, provider, registry):
    """Resume or run a local human-input loop without model command dispatch."""
    evidence_store = EvidenceStore(registry, entry)
    graph_store = ConceptGraphStore(registry)
    obs_store = ObservationStore(registry, entry)
    checkpoint = CheckpointStore(registry, entry)
    workflow = Workflow(entry, provider, evidence_store=evidence_store, graph_store=graph_store, checkpoint_store=checkpoint)
    saved = checkpoint.load()
    with SourceReader(entry) as sources:
        workflow.load_memory(sources)
        if saved is not None:
            workflow.restore(saved)
            changed = workflow.revalidate(sources)
            if changed:
                checkpoint.save(workflow)
                print("Changed local sources removed; reattach before relying on earlier findings: " + terminal_text(", ".join(changed)))
        _configure_readline(workflow)
        print(render_banner(entry, provider.name, getattr(provider, "model", None)))
        if saved is not None:
            print("Resumed saved learning workflow.")
            show_progress(workflow)
            if workflow.session.pending is None and workflow.session.history:
                last_assistant = next((m["content"] for m in reversed(workflow.session.history) if m["role"] == "assistant"), None)
                if last_assistant:
                    print(render_last_message(last_assistant))
        if workflow.stale_event_ids:
            print(f"Note: {len(workflow.stale_event_ids)} earlier evidence event(s) reference changed local files. Run :evidence to review.")
        print(render_phase_strip(workflow))
        last_phase = workflow.phase_status()["phase"]
        while True:
            try:
                text = input(render_prompt(workflow))
            except EOFError:
                return
            stripped = text.strip()
            if not stripped:
                continue
            if stripped == ":quit":
                return
            if stripped == ":help":
                print(render_help())
                continue
            try:
                command, _, parameters = stripped.partition(" ")
                if command == ":diff":
                    _handle_diff(parameters, workflow, sources, provider, checkpoint)
                    last_phase = _sync_phase_strip(workflow, last_phase)
                    continue
                had_open_turn = bool(workflow.session.history) or workflow.session.pending is not None
                changed = workflow.revalidate(sources)
                if changed:
                    checkpoint.save(workflow)
                    print("Source changed; previous reasoning cleared. Reattach: " + terminal_text(", ".join(changed)))
                    if had_open_turn:
                        print("Your last input answered a conversation that is no longer current; it was not sent. Re-enter your next request.")
                        continue
                if command in (":read", ":url", ":compare"):
                    attach_sources(command, parameters, workflow, sources, provider, checkpoint)
                elif stripped == ":bootstrap":
                    _handle_bootstrap(workflow, sources, provider, checkpoint)
                elif command == ":load-brief":
                    if parameters.strip():
                        raise TutorError("Use :load-brief with no arguments.")
                    _handle_load_brief(workflow, provider, checkpoint)
                elif command == ":phase":
                    _handle_phase(parameters, workflow, checkpoint)
                    last_phase = workflow.phase_status()["phase"]
                    continue
                elif command == ":hint":
                    _handle_hint(parameters, workflow, provider, checkpoint)
                elif command == ":model":
                    provider = _handle_model(parameters, workflow)
                elif command == ":note":
                    _handle_note(parameters, workflow, checkpoint)
                elif command == ":save-note":
                    _handle_save_note(parameters, workflow, checkpoint)
                elif command == ":paste":
                    if parameters.strip():
                        raise TutorError("Use :paste on its own line, then paste your text and finish with '.'.")
                    pasted = _read_paste_block()
                    if not pasted.strip():
                        print("Empty paste ignored.")
                        continue
                    turn = _ask_with_spinner(workflow, provider, pasted)
                    checkpoint.save(workflow)
                    print(render_turn(turn, workflow.phase_status()))
                elif stripped == ":status":
                    show_progress(workflow)
                elif stripped == ":evidence":
                    show_evidence(workflow.events, workflow.stale_event_ids)
                elif command == ":graph":
                    show_graph(workflow.graph, parameters)
                elif command == ":confidence":
                    value = _parse_confidence_arg(parameters)
                    workflow.record_confidence(value)
                    print(f"Recorded self-reported confidence ({value}%) on latest evidence event.")
                elif stripped == ":observations":
                    show_observations(obs_store.load())
                elif command == ":review":
                    _handle_review(parameters, workflow, obs_store, provider, checkpoint)
                elif command == ":revise":
                    _handle_revise(parameters, workflow, registry, sources, checkpoint)
                elif command == ":visualize":
                    mastery = derive_mastery(workflow.events, workflow.stale_event_ids)
                    print(render_concept_mermaid(workflow.graph, mastery, parameters))
                elif stripped == ":usage":
                    stats = provider.usage_summary() if hasattr(provider, "usage_summary") else {"calls": 0, "input_tokens": 0, "output_tokens": 0, "total_latency_ms": 0}
                    print(f"Session usage: calls={stats['calls']}, input_tokens={stats['input_tokens']}, output_tokens={stats['output_tokens']}, total_latency_ms={stats['total_latency_ms']}")
                elif stripped == ":advance":
                    confirm("Record the current implementation or study task as completed (not proof of mastery)?")
                    workflow.advance()
                    checkpoint.save(workflow)
                    show_progress(workflow)
                elif command == ":drop":
                    workflow.remove_source(parameters.strip())
                    checkpoint.save(workflow)
                    print("Removed selected source and cleared associated conversation context.")
                else:
                    turn = _ask_with_spinner(workflow, provider, text)
                    checkpoint.save(workflow)
                    print(render_turn(turn, workflow.phase_status()))
                last_phase = _sync_phase_strip(workflow, last_phase)
            except (CheckpointError, EvidenceError, GraphError, ObservationError):
                raise
            except TutorError as error:
                print(f"Learning tutor: {error}", file=sys.stderr)


def run(argv=None):
    """Enable module functions only after an explicit human terminal invocation."""
    args = arguments(argv)
    if not sys.stdin.isatty() or not sys.stdout.isatty():
        raise TutorError("Run this optional learning command in your own interactive terminal.")
    if os.name != "posix" or os.open not in os.supports_dir_fd:
        raise TutorError("This platform does not support the tutor's read-only path boundary.")
    registry = Registry(default_state_dir(args.state_dir))
    if args.command in ("enroll", "mode"):
        confirm(f"Set {args.mode} enrollment for {terminal_text(args.folder)}?")
        entry = registry.enroll(args.folder, args.mode, replace=args.command == "mode")
        print(f"Enrolled {terminal_text(str(entry.root))} in {entry.mode}. Use the managed tutor launcher.")
    elif args.command == "list":
        entries = registry.list_all()
        if not entries:
            print("No folders are currently enrolled.")
        else:
            print("Enrolled learning folders:")
            for item in entries:
                missing = "" if item.root.is_dir() else " [missing on disk]"
                print(f"- [{item.mode}] {terminal_text(str(item.root))}{missing}")
    elif args.command == "reset":
        entry = registry.lookup_exact(args.folder)
        confirm(f"Reset saved checkpoints, evidence and observations for {terminal_text(str(entry.root))} (keeps enrollment and personal concept graph)?")
        old_entry, _ = registry.rotate_identifier(args.folder)
        removed = delete_enrollment_data(registry, old_entry)
        print(f"Reset complete ({removed} saved file(s) deleted). Start a fresh session anytime.")
    elif args.command == "unenroll":
        confirm(f"Remove learning enrollment for {terminal_text(args.folder)}?")
        if args.purge:
            entry = registry.lookup_exact(args.folder)
            confirm(f"Also permanently delete saved checkpoints and evidence for {terminal_text(str(entry.root))}?")
            registry.unenroll(args.folder)
            removed = delete_enrollment_data(registry, entry)
            print(f"Enrollment removed and {removed} saved data file(s) deleted.")
        else:
            registry.unenroll(args.folder)
            print("Enrollment removed for future sessions. Saved data kept; use delete-data --orphans to remove unenrolled data.")
    elif args.command == "graph":
        graph = ConceptGraphStore(registry).load()
        show_graph(graph, args.query)
    elif args.command == "export":
        entry = registry.resolve(args.folder) if args.folder else None
        scope = terminal_text(str(entry.root)) if entry else "all enrolled folders and personal concept graph"
        confirm(f"Export redacted learning data ({scope}) to {terminal_text(args.out)}?")
        written = export_learning_data(registry, args.out, entry=entry)
        print(f"Exported learning data to {terminal_text(str(written))}.")
    elif args.command == "delete-data":
        if args.graph:
            confirm("Permanently delete the centralized personal concept graph?")
            delete_concept_graph(registry)
            print("Personal concept graph deleted.")
        elif args.orphans:
            confirm("Permanently delete saved checkpoints and evidence for all unenrolled folders?")
            removed = delete_orphaned_data(registry)
            print(f"Deleted {removed} orphaned learning data file(s).")
        else:
            entry = registry.lookup_exact(args.folder)
            confirm(f"Permanently delete saved checkpoints and evidence for {terminal_text(str(entry.root))}?")
            removed = delete_enrollment_data(registry, entry)
            print(f"Deleted {removed} saved learning data file(s) for {terminal_text(str(entry.root))}.")
    elif args.command == "capture":
        entry = registry.resolve(args.folder)
        text = read_observation_file(args.from_file, registry=registry)
        confirm(f"Store bounded {args.kind} observation '{terminal_text(args.label)}' for {terminal_text(str(entry.root))}?")
        store = ObservationStore(registry, entry)
        store.load()
        saved = store.push(build_observation(args.kind, args.label, text))
        print(f"Captured observation {saved['obs_id']} ({saved['kind']}). Run :review in chat to share it.")
    elif args.command == "revise":
        entry = registry.resolve(args.folder) if args.folder else None
        show_revision_queue(build_revision_queue(registry, entry=entry))
    elif args.command == "visualize":
        entry = registry.resolve(args.folder) if args.folder else None
        graph, mastery = collect_cross_project_mastery(registry, entry=entry)
        if args.format == "mermaid":
            print(render_concept_mermaid(graph, mastery, args.query))
        else:
            if not args.out:
                raise TutorError("Specify --out PATH for HTML visualization.")
            confirm(f"Write read-only concept visualization HTML to {terminal_text(args.out)}?")
            written = write_concept_html(registry, graph, mastery, args.out, args.query)
            print(f"Wrote read-only visualization to {terminal_text(str(written))}.")
    else:
        entry = registry.resolve(args.folder)
        if args.command == "status":
            print(f"{entry.mode}: {terminal_text(str(entry.root))}")
        elif args.command == "evidence":
            events = EvidenceStore(registry, entry).load()
            with SourceReader(entry) as sources:
                stale = check_freshness(events, sources)
            show_evidence(events, stale)
        else:
            provider = TextProvider(args.provider, args.model)
            provider_labels = {
                "claude-cli": "your Claude Code CLI subscription (zero-tool isolated temp dir)",
                "codex-cli": "your ChatGPT Plus / Codex CLI subscription (read-only sandbox in isolated temp dir)",
                "agy-cli": "your Google AI Pro / Antigravity CLI subscription (sandboxed isolated temp dir)",
            }
            billing = provider_labels.get(args.provider, f"{args.provider} API (provider billing applies)")
            confirm(f"Start {entry.mode} using {billing}; saved conversation and approved excerpts will be sent to this provider and saved locally for resume?")
            chat(entry, provider, registry)
    return 0


def main():
    """Report host failures without printing secrets, raw responses or tracebacks."""
    try:
        return run()
    except TutorError as error:
        print(f"Learning tutor: {error}", file=sys.stderr)
    except (OSError, ValueError, RuntimeError, UnicodeError):
        print("Learning tutor: Cannot complete the operation. Check folder, permissions and provider configuration.", file=sys.stderr)
    except (EOFError, KeyboardInterrupt):
        print("Learning tutor: Session ended.", file=sys.stderr)
    return 1
