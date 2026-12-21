"""Standalone local Web UI entry point for the optional learning application."""

import argparse
import os
import sys
import webbrowser

sys.dont_write_bytecode = True


def _arguments(argv):
    from tutor.provider import PROVIDERS

    parser = argparse.ArgumentParser(
        description="Launch the local localhost-only Web UI for an enrolled learning folder."
    )
    parser.add_argument("folder", help="Enrolled learning folder path.")
    parser.add_argument("--provider", required=True, choices=PROVIDERS)
    parser.add_argument("--model", default="")
    parser.add_argument(
        "--state-dir",
        default=None,
        help="Private centralized learning state directory (default: ~/.local/state/agent-kit-learning or AGENT_KIT_LEARNING_DIR).",
    )
    parser.add_argument("--no-open", action="store_true", help="Do not automatically open the browser.")
    return parser.parse_args(argv)


def run(argv=None):
    """Verify enrollment, acquire exclusive lock, and serve the localhost web UI."""
    from tutor.cli import confirm, default_state_dir
    from tutor.enrollment import Registry, TutorError
    from tutor.lock import SessionLock
    from tutor.provider import TextProvider
    from tutor.session import terminal_text
    from tutor.web import create_web_server

    args = _arguments(argv)
    if not sys.stdin.isatty() or not sys.stdout.isatty():
        raise TutorError("Run this optional learning command in your own interactive terminal.")
    if os.name != "posix" or not hasattr(os, "O_NOFOLLOW") or os.open not in os.supports_dir_fd:
        raise TutorError("This platform cannot enforce the read-only source boundary.")
    registry = Registry(default_state_dir(args.state_dir))
    entry = registry.resolve(args.folder)
    provider = TextProvider(args.provider, args.model)
    provider_labels = {
        "claude-cli": "your Claude Code CLI subscription (zero-tool isolated temp dir)",
        "codex-cli": "your ChatGPT Plus / Codex CLI subscription (read-only sandbox in isolated temp dir)",
        "agy-cli": "your Google AI Pro / Antigravity CLI subscription (sandboxed isolated temp dir)",
    }
    billing = provider_labels.get(args.provider, f"{args.provider} API (provider billing applies)")
    confirm(
        f"Start local Web UI for {entry.mode} ({terminal_text(str(entry.root))}) using {billing}; "
        "saved conversation and approved excerpts will be sent to this provider and saved locally for resume?"
    )
    with SessionLock(registry, entry):
        server = create_web_server(entry, provider, registry)
        try:
            print(f"Tutor Web UI listening on: {server.url}")
            print("Press Ctrl+C or click Quit in the browser to stop.")
            if not args.no_open:
                webbrowser.open(server.url)
            server.serve_forever()
        except KeyboardInterrupt:
            print("\nLearning tutor: Web UI stopped.")
        finally:
            server.server_close()
    return 0


def main():
    """Report failures without printing secrets, raw responses, or tracebacks."""
    from tutor.enrollment_errors import TutorError

    try:
        return run()
    except TutorError as error:
        print(f"Learning tutor: {error}", file=sys.stderr)
    except (OSError, ValueError, RuntimeError, UnicodeError):
        print("Learning tutor: Cannot start the local Web UI. Check folder, permissions and provider configuration.", file=sys.stderr)
    except (EOFError, KeyboardInterrupt):
        print("Learning tutor: Session ended.", file=sys.stderr)
    return 1


if __name__ == "__main__":
    if os.name != "posix" or not hasattr(os, "O_NOFOLLOW") or os.open not in os.supports_dir_fd:
        sys.exit("Learning tutor: This platform cannot enforce the read-only source boundary.")
    sys.exit(main())
