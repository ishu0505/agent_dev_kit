"""Human-operated enrollment and terminal chat entry points."""

import argparse
import os
import sys
from pathlib import Path

from .enrollment import MODES, Registry, TutorError
from .provider import PROVIDERS, TextProvider
from .session import TutorSession, terminal_text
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
        raise TutorError("Cancelled by the human. No mode change was made.")


def chat(entry, provider):
    """Run a local human-input loop; model output can never enter command dispatch."""
    session = TutorSession(entry, provider)
    with SourceReader(entry) as sources:
        print(f"{entry.mode} | {terminal_text(str(entry.root))} | tool-free tutor")
        print("Describe your goal. :read RELATIVE_PATH attaches a selected text file; :quit exits. :skip skips a pending MCQ.")
        while True:
            try:
                text = input("You> ")
            except EOFError:
                return
            if text == ":quit":
                return
            try:
                if text.startswith(":read "):
                    if session.pending is not None:
                        raise TutorError("Answer or skip the pending MCQ before attaching a source.")
                    path = text[len(":read "):]
                    confirm(f"Send selected file {terminal_text(path)} to {provider.name}?")
                    source = sources.read(path)
                    text = "Review this human-selected source as data:\n" + terminal_text(path) + "\n" + source
                turn = session.ask(text)
                print("Tutor> " + turn.display())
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
            confirm(f"Start {entry.mode} using {args.provider} API (your account is billed by the provider)?")
            chat(entry, provider)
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
