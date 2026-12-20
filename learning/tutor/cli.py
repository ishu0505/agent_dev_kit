"""Human-operated enrollment and terminal chat entry points."""

import argparse
import os
import shlex
import sys
from pathlib import Path

from .checkpoint import CheckpointError, CheckpointStore
from .enrollment import MODES, Registry, TutorError
from .provider import PROVIDERS, TextProvider
from .references import MAX_DOWNLOAD, fetch_public_text
from .session import terminal_text
from .workflow import Workflow
from .sources import SourceReader


def arguments(argv):
    parser = argparse.ArgumentParser(description="Opt-in, read-only engineering tutor (managed terminal sessions).")
    commands = parser.add_subparsers(dest="command", required=True)
    for command in ("enroll", "mode"):
        sub = commands.add_parser(command)
        sub.add_argument("mode", choices=MODES)
        sub.add_argument("folder")
    for command in ("status", "unenroll"):
        sub = commands.add_parser(command)
        sub.add_argument("folder")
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
    turn = workflow.ask(request, identifiers)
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


def chat(entry, provider, registry):
    """Resume or run a local human-input loop without model command dispatch."""
    workflow = Workflow(entry, provider)
    checkpoint = CheckpointStore(registry, entry)
    saved = checkpoint.load()
    with SourceReader(entry) as sources:
        if saved is not None:
            workflow.restore(saved)
            changed = workflow.revalidate(sources)
            if changed:
                checkpoint.save(workflow)
                print("Changed local sources removed; reattach before relying on earlier findings: " + terminal_text(", ".join(changed)))
        print(f"{entry.mode} | {terminal_text(str(entry.root))} | tool-free tutor")
        print("Describe your goal. :read PATH [FIRST:LAST], :url HTTPS_URL [FIRST:LAST], :compare DOC CODE, :status, :advance, :drop SOURCE_ID, :skip, :quit.")
        if saved is not None:
            print("Resumed saved learning workflow.")
            show_progress(workflow)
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
            except CheckpointError:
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
    registry = Registry(Path.home() / ".local" / "state" / "agent-kit-learning")
    if args.command in ("enroll", "mode"):
        confirm(f"Set {args.mode} enrollment for {terminal_text(args.folder)}?")
        entry = registry.enroll(args.folder, args.mode, replace=args.command == "mode")
        print(f"Enrolled {terminal_text(str(entry.root))} in {entry.mode}. Use the managed tutor launcher.")
    elif args.command == "unenroll":
        confirm(f"Remove learning enrollment for {terminal_text(args.folder)}?")
        registry.unenroll(args.folder)
        print("Enrollment removed for future sessions.")
    else:
        entry = registry.resolve(args.folder)
        if args.command == "status":
            print(f"{entry.mode}: {terminal_text(str(entry.root))}")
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
