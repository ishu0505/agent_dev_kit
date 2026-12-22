"""Clean, readable terminal formatting for the opt-in read-only tutor."""

import os
import sys
import textwrap
import threading
import time

from .session import terminal_text

RULE = "─" * 64
SPINNER_FRAMES = ("⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏")
PHASE_STEPS_PAIR_BUILD = (
    ("planning", "PLAN"),
    ("learning", "LEARN"),
    ("checking", "CHECK"),
    ("coding", "CODE"),
    ("reviewing", "REVIEW"),
    ("consolidating", "NOTE"),
)
PHASE_STEPS_LEARN_REPO = (
    ("planning", "PLAN"),
    ("learning", "LEARN"),
    ("checking", "CHECK"),
    ("reviewing", "REVIEW"),
    ("consolidating", "NOTE"),
)
PHASE_COLORS = {
    "planning": "1;35",
    "learning": "1;34",
    "checking": "1;32",
    "coding": "1;33",
    "reviewing": "1;36",
    "consolidating": "1;32",
    "revising": "1;35",
}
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


def render_banner(entry, provider_name, model_name=None):
    """Render a compact startup header instead of a cramped one-line command dump."""
    label = display_mode(entry.mode)
    title = _style(f"  {label}  ", "1;30;46") if _use_color() else f"[{label}]"
    model_label = terminal_text(model_name or "default")
    lines = [
        "",
        _style(RULE, "2"),
        f"{title}  {terminal_text(str(entry.root))}",
        _style(f"Provider: {terminal_text(provider_name)} | Model: {model_label} | Read-only tool-free tutor", "2"),
        _style("Type your goal or reply normally. Run :bootstrap for key docs, :model to switch model, Tab to autocomplete, :help for commands, :quit to exit.", "2"),
        _style(RULE, "2"),
    ]
    return "\n".join(lines)


def render_phase_strip(workflow):
    """Render a compact single-line phase stepper, active sub-goal, and source count."""
    status = workflow.phase_status()
    active_phase = status["phase"]
    steps = list(PHASE_STEPS_PAIR_BUILD if "coding" in status["available_phases"] else PHASE_STEPS_LEARN_REPO)
    if active_phase == "revising":
        steps.append(("revising", "REVISE"))
    rendered_steps = []
    for key, short_label in steps:
        if key == active_phase:
            color = PHASE_COLORS.get(key, "1;36")
            rendered_steps.append(_style(f"[{short_label}]", color))
        else:
            rendered_steps.append(_style(short_label, "2"))
    stepper = " · ".join(rendered_steps)

    total = status["subgoal_total"]
    if total > 0:
        raw_text = terminal_text(status["subgoal_text"]).strip()
        if raw_text:
            short_text = raw_text if len(raw_text) <= 44 else raw_text[:41] + "..."
            subgoal_part = f"Sub-goal {status['subgoal_index']}/{total}: {short_text}"
        else:
            subgoal_part = f"Sub-goals {total}/{total} done"
    else:
        subgoal_part = "No sub-goals yet"

    ref_count = len(workflow.references)
    sources_part = "1 source" if ref_count == 1 else f"{ref_count} sources"
    return f"{stepper}  |  {subgoal_part}  |  {sources_part}"


class ThinkingSpinner:
    """Transient Braille spinner on stderr for interactive TTY waits."""

    def __init__(self, provider_name, stream=None, interval=0.12):
        self._provider_name = terminal_text(str(provider_name))
        self._stream = sys.stderr if stream is None else stream
        self._interval = interval
        self._stop = threading.Event()
        self._thread = None
        self._active = False
        self._last_len = 0

    def _can_spin(self):
        return bool(hasattr(self._stream, "isatty") and self._stream.isatty() and not os.environ.get("NO_COLOR"))

    def _run(self):
        start = time.monotonic()
        index = 0
        while not self._stop.is_set():
            elapsed = int(time.monotonic() - start)
            frame = SPINNER_FRAMES[index % len(SPINNER_FRAMES)]
            line = f"\r{frame} Thinking via {self._provider_name} ({elapsed}s)..."
            self._last_len = max(self._last_len, len(line))
            try:
                self._stream.write(line)
                self._stream.flush()
            except OSError:
                return
            index += 1
            self._stop.wait(self._interval)

    def __enter__(self):
        self._active = self._can_spin()
        if self._active:
            self._stop.clear()
            self._thread = threading.Thread(target=self._run, daemon=True)
            self._thread.start()
        return self

    def __exit__(self, exc_type, exc, tb):
        if self._active:
            self._stop.set()
            if self._thread is not None:
                self._thread.join(timeout=1.0)
                self._thread = None
            clear_width = max(self._last_len, 40)
            try:
                self._stream.write("\r" + (" " * clear_width) + "\r")
                self._stream.flush()
            except OSError:
                pass
            self._active = False
        return False


def render_turn(turn, phase_status=None):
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
    elif isinstance(phase_status, dict) and phase_status.get("next_action"):
        cue = f"Next -> {terminal_text(str(phase_status['next_action']))}"
    else:
        cue = "Next -> Reply normally, or :read PATH | :diff S1 | :status | :help"
    lines.append(_style(cue, "2"))
    lines.append(_style(RULE, "2"))
    return "\n".join(lines)


def render_prompt(workflow):
    """Render a phase-aware colored badge for the interactive You> prompt."""
    status = workflow.phase_status()
    phase = status["phase"]
    color = PHASE_COLORS.get(phase, "1;36")
    if phase == "checking":
        check_kind = "MCQ" if workflow.session.pending is not None else "RECALL"
        badge = f"CHECKING · {check_kind}"
    elif status["subgoal_total"] > 0 and phase != "planning":
        badge = f"{status['label']} · {status['subgoal_index']}/{status['subgoal_total']}"
    else:
        badge = status["label"]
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
        "    :phase NAME               Switch pedagogical phase (learning|coding|reviewing|consolidating)",
        "    :hint [FOCUS]             Step up the 3-rung hint ladder (L1 invariant -> L2 API -> L3 pseudocode)",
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
        "    :model [PROVIDER] [MODEL] Switch provider and/or model live (confirms YES)",
        "    :paste                    Enter multi-line input (end with '.' on its own line or Ctrl-D)",
        "    :usage                    Show API calls, tokens, and latency",
        "    :skip                     Skip a pending MCQ (logged as a gap)",
        "    :help                     Show this command list",
        "    :quit                     Save and exit",
        _style(RULE, "2"),
    ])
