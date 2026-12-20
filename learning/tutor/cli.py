"""Human-operated enrollment and terminal chat entry points."""

import argparse
import os
import shlex
import sys
from pathlib import Path

from .checkpoint import CheckpointError, CheckpointStore
from .data_ops import delete_concept_graph, delete_enrollment_data, delete_orphaned_data, export_learning_data
from .enrollment import MODES, Registry, TutorError
from .evidence import EvidenceError, EvidenceStore, check_freshness, derive_mastery
from .graph import ConceptGraphStore, GraphError, search_graph
from .provider import PROVIDERS, TextProvider
from .references import MAX_DOWNLOAD, fetch_public_text
from .session import terminal_text
from .sources import SourceReader
from .workflow import Workflow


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
    for command in ("status", "evidence"):
        sub = commands.add_parser(command)
        sub.add_argument("folder")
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
    launch = commands.add_parser("start")
    launch.add_argument("folder")
    launch.add_argument("--provider", required=True, choices=PROVIDERS)
    launch.add_argument("--model", required=True)
    return parser.parse_args(argv)


def confirm(prompt):
    if input(prompt + " Type YES to confirm: ") != "YES":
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
    turn = workflow.ask(request, identifiers, record_submission=False)
    checkpoint.save(workflow)
    print("Tutor> " + turn.display())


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


def chat(entry, provider, registry):
    """Resume or run a local human-input loop without model command dispatch."""
    evidence_store = EvidenceStore(registry, entry)
    graph_store = ConceptGraphStore(registry)
    workflow = Workflow(entry, provider, evidence_store=evidence_store, graph_store=graph_store)
    checkpoint = CheckpointStore(registry, entry)
    saved = checkpoint.load()
    with SourceReader(entry) as sources:
        workflow.load_memory(sources)
        if saved is not None:
            workflow.restore(saved)
            changed = workflow.revalidate(sources)
            if changed:
                checkpoint.save(workflow)
                print("Changed local sources removed; reattach before relying on earlier findings: " + terminal_text(", ".join(changed)))
        print(f"{entry.mode} | {terminal_text(str(entry.root))} | tool-free tutor")
        print("Describe your goal. :read PATH [FIRST:LAST], :url HTTPS_URL [FIRST:LAST], :compare DOC CODE, :status, :evidence, :graph [QUERY], :confidence 0-100, :advance, :drop SOURCE_ID, :skip, :quit.")
        if saved is not None:
            print("Resumed saved learning workflow.")
            show_progress(workflow)
        if workflow.stale_event_ids:
            print(f"Note: {len(workflow.stale_event_ids)} earlier evidence event(s) reference changed local files. Run :evidence to review.")
        while True:
            try:
                text = input("You> ")
            except EOFError:
                return
            if text == ":quit":
                return
            try:
                had_open_turn = bool(workflow.session.history) or workflow.session.pending is not None
                changed = workflow.revalidate(sources)
                if changed:
                    checkpoint.save(workflow)
                    print("Source changed; previous reasoning cleared. Reattach: " + terminal_text(", ".join(changed)))
                    if had_open_turn:
                        print("Your last input answered a conversation that is no longer current; it was not sent. Re-enter your next request.")
                        continue
                command, _, parameters = text.partition(" ")
                if command in (":read", ":url", ":compare"):
                    attach_sources(command, parameters, workflow, sources, provider, checkpoint)
                elif text == ":status":
                    show_progress(workflow)
                elif text == ":evidence":
                    show_evidence(workflow.events, workflow.stale_event_ids)
                elif command == ":graph":
                    show_graph(workflow.graph, parameters)
                elif command == ":confidence":
                    value = _parse_confidence_arg(parameters)
                    workflow.record_confidence(value)
                    print(f"Recorded self-reported confidence ({value}%) on latest evidence event.")
                elif text == ":advance":
                    confirm("Record the current implementation or study task as completed (not proof of mastery)?")
                    workflow.advance()
                    checkpoint.save(workflow)
                    show_progress(workflow)
                elif command == ":drop":
                    workflow.remove_source(parameters.strip())
                    checkpoint.save(workflow)
                    print("Removed selected source and cleared associated conversation context.")
                else:
                    turn = workflow.ask(text)
                    checkpoint.save(workflow)
                    print("Tutor> " + turn.display())
            except (CheckpointError, EvidenceError, GraphError):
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
            confirm(f"Start {entry.mode} using {args.provider} API (provider billing applies; saved conversation and approved excerpts will be sent to this provider and saved locally for resume)?")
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
