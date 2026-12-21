"""Clean, readable terminal formatting for the opt-in read-only tutor."""

import os
import sys
import textwrap

from .session import terminal_text

RULE = "─" * 64
KIND_LABELS = {
    "probe": ("PROBE", "Understanding your starting point", "36"),
    "plan": ("PLAN", "Proposed learning roadmap", "35"),
    "explain": ("EXPLAIN", "Concept walkthrough", "34"),
    "hint": ("HINT", "Guided nudge", "33"),
    "mcq": ("CHECK (MCQ)", "Pick the best choice", "32"),
    "recall": ("FREE RECALL", "Explain in your own words", "32"),
    "feedback": ("FEEDBACK", "Review of your answer", "36"),
}


def _use_color():
    return sys.stdout.isatty() and not os.environ.get("NO_COLOR")


def _style(text, code):
    if not _use_color():
        return text
    return f"\033[{code}m{text}\033[0m"


def _wrap_block(text, width=84, indent=""):
    out = []
    for raw_line in terminal_text(text).splitlines():
        if not raw_line.strip():
            out.append("")
            continue
        out.append(textwrap.fill(raw_line, width=width, initial_indent=indent, subsequent_indent=indent))
    return "\n".join(out)


def display_mode(mode):
    """Map internal mode names (including legacy 'learn') to banner labels."""
    return "PAIR-BUILD" if mode in ("pair-build", "learn") else mode.upper()


def render_banner(entry, provider_name):
    """Render a compact startup header instead of a cramped one-line command dump."""
    label = display_mode(entry.mode)
    title = _style(f"  {label}  ", "1;30;46") if _use_color() else f"[{label}]"
    lines = [
        "",
        _style(RULE, "2"),
        f"{title}  {terminal_text(str(entry.root))}",
        _style(f"Provider: {provider_name} | Read-only tool-free tutor", "2"),
        _style("Type your goal or reply normally. Run :bootstrap to preload key docs, :help for commands, :quit to exit.", "2"),
        _style(RULE, "2"),
    ]
    return "\n".join(lines)


def render_turn(turn):
    """Format a tutor turn with clear section headers, readable wrapping, and next-step cue."""
    tag, subtitle, color = KIND_LABELS.get(turn.kind, (turn.kind.upper(), "", "36"))
    header = _style(f"[{tag}] {subtitle}", f"1;{color}")
    lines = ["", _style(RULE, "2"), header, "", _wrap_block(turn.text)]
    if turn.kind == "mcq" and turn.choices:
        lines.append("")
        for idx, choice in enumerate(turn.choices, start=1):
            lines.append(_wrap_block(f"{idx}. {choice}", width=82, indent="  "))
    if turn.milestones:
        lines.append("")
        lines.append(_style("Milestones:", "1"))
        for idx, milestone in enumerate(turn.milestones, start=1):
            lines.append(_wrap_block(f"{idx}. [ ] {milestone}", width=82, indent="  "))
    if turn.citations:
        cites = " ".join(f"[{src}:{line}]" for src, line in turn.citations)
        lines.append("")
        lines.append(_style(f"Sources: {cites}", "2"))
    if turn.note_draft:
        lines.append("")
        lines.append(_style(f"Note draft ready: study_docs/{turn.note_draft['slug']}.agentk.md — {terminal_text(turn.note_draft['title'])}", "1;33"))
        lines.append(_style("  Run :save-note (append/create) or :save-note --replace to save after confirmation.", "2"))
    lines.append("")
    if turn.kind == "mcq":
        cue = "Next -> Reply with a choice number (e.g. 2 or 2 80% for confidence), or :skip"
    elif turn.kind == "recall":
        cue = "Next -> Answer in your own words (optional: :confidence 0-100 after)"
    else:
        cue = "Next -> Reply normally, or :read PATH | :diff S1 | :status | :help"
    lines.append(_style(cue, "2"))
    lines.append(_style(RULE, "2"))
    return "\n".join(lines)


def render_prompt(workflow):
    """Render a 2-word colored state badge for the interactive You> prompt."""
    if not workflow.goal:
        badge, color = "SETUP MODE", "1;33"
    elif workflow.session.pending is not None:
        badge, color = "MCQ CHECK", "1;32"
    elif workflow.session.last_recall is not None:
        badge, color = "FREE RECALL", "1;32"
    else:
        badge, color = "STUDY MODE", "1;36"
    return f"\n{_style(f'[{badge}]', color)} You> "


def render_last_message(text):
    """Render the last saved tutor message on session resume so context is never lost."""
    return "\n".join([
        "",
        _style(RULE, "2"),
        _style("[RESUMED] Last tutor message", "1;36"),
        "",
        _wrap_block(text),
        _style(RULE, "2"),
    ])


def render_help():
    """Render grouped, scannable in-chat commands."""
    return "\n".join([
        "",
        _style(RULE, "2"),
        _style("Tutor Commands", "1;36"),
        "  Sources:",
        "    :bootstrap                Preload study_docs/00-brief.agentk.md, maps/learning_docs (learn-repo) or starter specs (pair-build)",
        "    :load-brief               Attach study_docs/00-brief.agentk.md and list any Reference URLs",
        "    :read PATH [FIRST:LAST]   Share a local file or line range (confirms YES)",
        "    :url HTTPS_URL [F:L]      Share a clean text snapshot of a public web/RFC/GitHub page",
        "    :compare DOC CODE         Compare a doc against real code with citations",
        "    :drop SOURCE_ID           Detach a source and clear its conversation",
        "  Study Notes (beside-mode study_docs/):",
        "    :note TOPIC               Ask tutor to draft a concise adk-kit study note for TOPIC",
        "    :save-note [--replace]    Preview and save pending note draft to study_docs/<slug>.agentk.md (confirms YES)",
        "  Code & Terminal Feedback:",
        "    :diff SOURCE_ID           Share bounded diff of your edits to a source",
        "    :observations             List terminal logs captured via `tutor capture`",
        "    :review [OBS_ID]          Share a captured log for conceptual feedback",
        "  Progress & Mastery:",
        "    :status                   Show goal, milestones, attached sources, pending MCQ",
        "    :evidence                 Show assessments, gaps, and stale-source flags",
        "    :graph [QUERY]            Search your personal cross-repo concept graph",
        "    :revise [CONCEPT_ID]      Start a retrieval-practice check on a due concept",
        "    :visualize [QUERY]        Print a Mermaid concept & mastery diagram",
        "    :confidence 0-100         Attach confidence to your latest assessment",
        "    :advance                  Mark current milestone done (task progress only)",
        "  Session:",
        "    :paste                    Enter multi-line input (end with '.' on its own line or Ctrl-D)",
        "    :usage                    Show API calls, tokens, and latency",
        "    :skip                     Skip a pending MCQ (logged as a gap)",
        "    :help                     Show this command list",
        "    :quit                     Save and exit",
        _style(RULE, "2"),
    ])
