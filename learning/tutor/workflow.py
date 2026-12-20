"""Project and repository learning workflow with explicit human progress."""

import hashlib
import json

from .enrollment import TutorError
from .references import MAX_CONTEXT, MAX_DOWNLOAD, MAX_SOURCES, Reference, excerpt
from .session import MAX_HISTORY_BYTES, MAX_TURN_BYTES, Turn, TutorSession, _validate_text

MAX_MILESTONES = 24
MAX_GOAL = 4096


class Workflow:
    """Own curriculum, approved source snapshots and resumable conversation state."""

    def __init__(self, entry, provider):
        self.session = TutorSession(entry, provider)
        self.goal = ""
        self.milestones = []
        self.completed = 0
        self.references = {}
        self.next_reference = 1

    def context(self, required_sources=()):
        return {"goal": self.goal, "mode": self.session.enrollment.mode, "completed_tasks": self.milestones[:self.completed], "remaining_tasks": self.milestones[self.completed:], "sources": [reference.context() for reference in self.references.values()], "required_citations": list(required_sources)}

    def ask(self, text, required_sources=()):
        """Adapt only the remaining curriculum after a validated tutor response."""
        goal = self.goal
        if not goal:
            if not text.strip() or len(text.encode("utf-8")) > MAX_GOAL:
                raise TutorError("Describe a shorter learning goal first.")
            goal = text
        context = self.context(required_sources)
        context["goal"] = goal
        history, pending = self.session.history, self.session.pending
        turn = self.session.ask(text, context, self.references, required_sources)
        if turn.milestones:
            proposed = [*self.milestones[:self.completed], *turn.milestones]
            if len(proposed) > MAX_MILESTONES:
                self.session.history, self.session.pending = history, pending
                raise TutorError("The proposed curriculum is too long. Ask for fewer remaining milestones.")
            self.milestones = proposed
        self.goal = goal
        return turn

    def advance(self):
        """Record a human-confirmed completed task, distinct from mastery evidence."""
        if self.session.pending is not None:
            raise TutorError("Answer or skip the pending assessment first.")
        if self.completed >= len(self.milestones):
            raise TutorError("No remaining milestone. Ask the tutor to propose the next tasks.")
        self.completed += 1

    def attach_many(self, selections):
        """Commit approved excerpts together; invalidate history if a snapshot changes."""
        if not self.goal:
            raise TutorError("Describe your learning goal before attaching sources.")
        if self.session.pending is not None:
            raise TutorError("Answer or skip the pending assessment before attaching a source.")
        proposed = dict(self.references)
        next_reference = self.next_reference
        changed = False
        added = []
        for kind, locator, source, first_line, last_line in selections:
            text = excerpt(source, first_line, last_line)
            digest = hashlib.sha256(source.encode("utf-8")).hexdigest()
            matching = next((value for value in proposed.values() if value.kind == kind and value.locator == locator and value.first_line == first_line), None)
            identifier = matching.identifier if matching else f"S{next_reference}"
            reference = Reference.create(identifier, kind, locator, text, first_line, digest)
            proposed[identifier] = reference
            added.append(reference)
            if matching is None:
                next_reference += 1
            elif matching.digest != reference.digest or matching.origin_digest != reference.origin_digest:
                changed = True
        if next_reference >= 10**9 or len(proposed) > MAX_SOURCES or len(json.dumps([item.context() for item in proposed.values()], ensure_ascii=False).encode("utf-8")) > MAX_CONTEXT:
            raise TutorError("Source context is full. Remove an earlier source before attaching another.")
        if changed:
            self.session.history = []
        self.references = proposed
        self.next_reference = next_reference
        return added

    def remove_source(self, identifier):
        if identifier not in self.references:
            raise TutorError("Select an attached source ID from :status.")
        if self.session.pending is not None:
            raise TutorError("Answer or skip the pending assessment before removing a source.")
        del self.references[identifier]
        self.session.history = []

    def revalidate(self, reader):
        """Drop changed local excerpts and stale conversation; never auto-fetch web sources."""
        changed = []
        for reference in tuple(self.references.values()):
            if reference.kind != "local":
                continue
            try:
                source = reader.read(reference.locator, limit=MAX_DOWNLOAD)
                digest = hashlib.sha256(source.encode("utf-8")).hexdigest()
                if digest == reference.origin_digest and excerpt(source, reference.first_line, reference.last_line) == reference.text:
                    continue
            except TutorError:
                pass  # Previous approval cannot authorize changed or inaccessible content.
            changed.append(reference.locator)
            del self.references[reference.identifier]
        if changed:
            self.session.history = []
            self.session.pending = None
        return changed

    def record(self):
        pending = self.session.pending
        return {"goal": self.goal, "milestones": self.milestones, "completed": self.completed, "references": [item.record() for item in self.references.values()], "next_reference": self.next_reference, "history": self.session.history, "pending": None if pending is None else {"text": pending.text, "choices": list(pending.choices), "answer_index": pending.answer_index, "citations": [list(citation) for citation in pending.citations]}}

    def restore(self, data):
        """Restore validated local workflow state without using it as instructions."""
        try:
            if not isinstance(data, dict) or set(data) != {"goal", "milestones", "completed", "references", "next_reference", "history", "pending"}:
                raise ValueError("Invalid checkpoint")
            goal = data["goal"]
            if not isinstance(goal, str) or len(goal.encode("utf-8")) > MAX_GOAL:
                raise ValueError("Invalid goal")
            plan = data["milestones"]
            completed = data["completed"]
            if not isinstance(plan, list) or len(plan) > MAX_MILESTONES or type(completed) is not int or not 0 <= completed <= len(plan):
                raise ValueError("Invalid curriculum")
            self.goal = goal
            self.milestones = [_validate_text(item) for item in plan]
            if any(len(item.encode("utf-8")) > 512 for item in self.milestones):
                raise ValueError("Milestone too long")
            self.completed = completed
            self._restore_references(data["references"], data["next_reference"])
            self._restore_history(data["history"], data["pending"])
        except (KeyError, TypeError, ValueError, UnicodeError) as error:
            raise TutorError("The learning checkpoint is invalid. Inspect it before resuming.") from error

    def _restore_references(self, records, next_reference):
        if not isinstance(records, list) or len(records) > MAX_SOURCES or type(next_reference) is not int or not 1 <= next_reference < 10**9:
            raise ValueError("Invalid references")
        references = {}
        for record in records:
            reference = Reference.restore(record)
            if reference.identifier in references or int(reference.identifier[1:]) >= next_reference:
                raise ValueError("Duplicate source identifier")
            references[reference.identifier] = reference
        if len(json.dumps([item.context() for item in references.values()], ensure_ascii=False).encode("utf-8")) > MAX_CONTEXT:
            raise ValueError("Reference budget exceeded")
        self.references = references
        self.next_reference = next_reference

    def _restore_history(self, history, pending):
        if not isinstance(history, list) or len(history) % 2 or len(json.dumps(history, ensure_ascii=False).encode("utf-8")) > MAX_HISTORY_BYTES + MAX_TURN_BYTES + 1024:
            raise ValueError("Invalid history")
        for index, message in enumerate(history):
            expected = "user" if index % 2 == 0 else "assistant"
            if not isinstance(message, dict) or set(message) != {"role", "content"} or message["role"] != expected or not isinstance(message["content"], str):
                raise ValueError("Invalid message")
        self.session.history = history
        self.session.pending = None
        if pending is None:
            return
        if not isinstance(pending, dict) or set(pending) != {"text", "choices", "answer_index", "citations"}:
            raise ValueError("Invalid pending assessment")
        choices = pending["choices"]
        answer = pending["answer_index"]
        if not isinstance(choices, list) or not 2 <= len(choices) <= 5 or type(answer) is not int or not 0 <= answer < len(choices):
            raise ValueError("Invalid pending choices")
        citations = []
        for item in pending["citations"]:
            source, line = item
            if not isinstance(source, str) or source not in self.references or type(line) is not int or not self.references[source].first_line <= line <= self.references[source].last_line:
                raise ValueError("Invalid pending citation")
            citations.append((source, line))
        clean_choices = tuple(_validate_text(choice) for choice in choices)
        if len(set(clean_choices)) != len(clean_choices):
            raise ValueError("Duplicate pending choices")
        turn = Turn("mcq", _validate_text(pending["text"]), clean_choices, answer, citations=tuple(citations))
        if not history or history[-1]["content"] != turn.display():
            raise ValueError("Pending assessment does not match conversation")
        self.session.pending = turn
