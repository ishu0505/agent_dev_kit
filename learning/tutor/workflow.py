"""Project and repository learning workflow with explicit human progress."""

import hashlib
import json

from .enrollment import TutorError
from .evidence import build_event, check_freshness, memory_summary, source_snapshots, validate_concept_id
from .graph import GraphConflict
from .notes import validate_note_draft
from .references import MAX_CONTEXT, MAX_DOWNLOAD, MAX_SOURCES, Reference, excerpt
from .session import MAX_HISTORY_BYTES, MAX_TURN_BYTES, Turn, TutorSession, _validate_text

MAX_MILESTONES = 24
MAX_GOAL = 4096


class Workflow:
    """Own curriculum, approved source snapshots and resumable conversation state."""

    def __init__(self, entry, provider, evidence_store=None, graph_store=None, checkpoint_store=None):
        self.session = TutorSession(entry, provider)
        self.evidence_store = evidence_store
        self.graph_store = graph_store
        self.checkpoint_store = checkpoint_store
        self.events = []
        self.graph = {"concepts": {}, "chains": []}
        self.stale_event_ids = set()
        self.last_event_id = None
        self.goal = ""
        self.milestones = []
        self.completed = 0
        self.references = {}
        self.next_reference = 1
        self.pending_note_draft = None

    def load_memory(self, reader=None):
        """Load persisted evidence and personal concept graph, checking local freshness."""
        if self.evidence_store is not None:
            self.events = self.evidence_store.load()
            assessment_events = [e for e in self.events if e["kind"] != "milestone"]
            self.last_event_id = assessment_events[-1]["event_id"] if assessment_events else None
        if self.graph_store is not None:
            self.graph = self.graph_store.load()
        if reader is not None and self.events:
            self.stale_event_ids = check_freshness(self.events, reader)
        else:
            self.stale_event_ids = set()

    def context(self, required_sources=()):
        data = {
            "goal": self.goal,
            "mode": self.session.enrollment.mode,
            "completed_tasks": self.milestones[:self.completed],
            "remaining_tasks": self.milestones[self.completed:],
            "sources": [reference.context() for reference in self.references.values()],
            "required_citations": list(required_sources),
        }
        if self.evidence_store is not None or self.graph_store is not None:
            data["learning_memory"] = memory_summary(self.events, self.stale_event_ids, self.graph)
        return data

    def _merge_graph_safe(self, concepts, chains):
        """Merge into the global concept graph, reloading cleanly if another repo updated it."""
        for attempt in range(3):
            try:
                self.graph_store.merge(concepts, chains, self.session.enrollment)
                self.graph = self.graph_store.load()
                return
            except GraphConflict:
                if attempt == 2:
                    raise
                self.graph = self.graph_store.load()

    def _record_turn_memory(self, turn, record_submission=True):
        """Persist validated graph proposals and host-owned assessment evidence."""
        if self.checkpoint_store is not None:
            self.checkpoint_store.assert_current()
        if self.graph_store is not None and (turn.concepts or turn.chains):
            self._merge_graph_safe(turn.concepts, turn.chains)
        submission = self.session.last_submission if record_submission else None
        if self.evidence_store is None or submission is None:
            return
        feedback_ids = turn.concept_ids if turn.kind == "feedback" else ()
        combined_ids = list(dict.fromkeys([*submission["concept_ids"], *feedback_ids]))
        event = build_event(
            kind=submission["kind"],
            outcome=submission["outcome"],
            prompt=submission["prompt"],
            learner_response=submission["learner_response"],
            confidence=submission["confidence"],
            concept_ids=combined_ids,
            misconceptions=turn.misconceptions,
            assessment_note=turn.assessment_note,
            source_refs=source_snapshots(self.references),
        )
        saved = self.evidence_store.append(event)
        self.events.append(saved)
        self.last_event_id = saved["event_id"]

    def ask(self, text, required_sources=(), record_submission=True, extra_context=None, any_of_sources=()):
        """Adapt only the remaining curriculum after a validated tutor response."""
        goal = self.goal
        if not goal:
            if not text.strip() or len(text.encode("utf-8")) > MAX_GOAL:
                raise TutorError("Describe a shorter learning goal first.")
            goal = text
        context = self.context(required_sources)
        context["goal"] = goal
        if extra_context:
            for key, value in extra_context.items():
                if key not in context:
                    context[key] = value
        prev_goal = self.goal
        prev_milestones = list(self.milestones)
        prev_note_draft = self.pending_note_draft
        history, pending, last_recall, last_submission = (
            self.session.history,
            self.session.pending,
            self.session.last_recall,
            self.session.last_submission,
        )
        turn = self.session.ask(text, context, self.references, required_sources, any_of_sources=any_of_sources)
        if self.graph_store is not None and turn.chains:
            known = set(self.graph.get("concepts", {})) | {c["id"] for c in turn.concepts}
            for chain in turn.chains:
                if chain["conclusion"] not in known or any(p not in known for p in chain["premises"]):
                    self.session.history, self.session.pending, self.session.last_recall, self.session.last_submission = (
                        history, pending, last_recall, last_submission,
                    )
                    raise TutorError("Tutor proposed a concept chain referencing an unknown concept. Restate your question and try again.")
        if turn.milestones:
            proposed = [*self.milestones[:self.completed], *turn.milestones]
            if len(proposed) > MAX_MILESTONES:
                self.session.history, self.session.pending, self.session.last_recall, self.session.last_submission = (
                    history, pending, last_recall, last_submission,
                )
                raise TutorError("The proposed curriculum is too long. Ask for fewer remaining milestones.")
            self.milestones = proposed
        self.goal = goal
        if turn.note_draft is not None:
            self.pending_note_draft = dict(turn.note_draft)
        try:
            self._record_turn_memory(turn, record_submission=record_submission)
        except BaseException:
            self.goal = prev_goal
            self.milestones = prev_milestones
            self.pending_note_draft = prev_note_draft
            self.session.history, self.session.pending, self.session.last_recall, self.session.last_submission = (
                history, pending, last_recall, last_submission,
            )
            raise
        return turn

    def advance(self):
        """Record a human-confirmed completed task, distinct from mastery evidence."""
        if self.session.pending is not None:
            raise TutorError("Answer or skip the pending assessment first.")
        if self.completed >= len(self.milestones):
            raise TutorError("No remaining milestone. Ask the tutor to propose the next tasks.")
        if self.checkpoint_store is not None:
            self.checkpoint_store.assert_current()
        completed_task = self.milestones[self.completed]
        if self.evidence_store is not None:
            event = build_event(
                kind="milestone",
                outcome="completed",
                prompt=completed_task,
                source_refs=source_snapshots(self.references),
            )
            saved = self.evidence_store.append(event)
            self.events.append(saved)
        self.completed += 1

    def record_confidence(self, confidence):
        """Attach optional self-reported confidence (0-100) to the latest evidence event."""
        if self.evidence_store is None or self.last_event_id is None:
            raise TutorError("No assessment event recorded yet to attach confidence.")
        self.evidence_store.set_confidence(self.last_event_id, confidence)
        self.events = self.evidence_store.load()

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
        self.session.last_recall = None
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
        self.session.last_recall = None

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
            self.session.last_recall = None
        if self.events:
            self.stale_event_ids = check_freshness(self.events, reader)
        return changed

    def record(self):
        pending = self.session.pending
        pending_record = None
        if pending is not None:
            pending_record = {
                "text": pending.text,
                "choices": list(pending.choices),
                "answer_index": pending.answer_index,
                "citations": [list(citation) for citation in pending.citations],
            }
            if pending.concept_ids:
                pending_record["concept_ids"] = list(pending.concept_ids)
        data = {
            "goal": self.goal,
            "milestones": self.milestones,
            "completed": self.completed,
            "references": [item.record() for item in self.references.values()],
            "next_reference": self.next_reference,
            "history": self.session.history,
            "pending": pending_record,
        }
        if self.session.last_recall is not None:
            data["last_recall"] = {
                "text": self.session.last_recall.text,
                "concept_ids": list(self.session.last_recall.concept_ids),
            }
        if self.pending_note_draft is not None:
            data["pending_note_draft"] = dict(self.pending_note_draft)
        return data

    def restore(self, data):
        """Restore validated local workflow state without using it as instructions."""
        try:
            required = {"goal", "milestones", "completed", "references", "next_reference", "history", "pending"}
            if not isinstance(data, dict) or not required.issubset(data) or not set(data).issubset(required | {"last_recall", "pending_note_draft"}):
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
            self._restore_history(data["history"], data["pending"], data.get("last_recall"))
            raw_draft = data.get("pending_note_draft")
            self.pending_note_draft = validate_note_draft(raw_draft) if raw_draft is not None else None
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

    def _restore_history(self, history, pending, last_recall=None):
        if not isinstance(history, list) or len(history) % 2 or len(json.dumps(history, ensure_ascii=False).encode("utf-8")) > MAX_HISTORY_BYTES + MAX_TURN_BYTES + 1024:
            raise ValueError("Invalid history")
        for index, message in enumerate(history):
            expected = "user" if index % 2 == 0 else "assistant"
            if not isinstance(message, dict) or set(message) != {"role", "content"} or message["role"] != expected or not isinstance(message["content"], str):
                raise ValueError("Invalid message")
        self.session.history = history
        self.session.pending = None
        self.session.last_recall = None
        if last_recall is not None:
            if not isinstance(last_recall, dict) or set(last_recall) != {"text", "concept_ids"}:
                raise ValueError("Invalid last_recall")
            raw_ids = last_recall["concept_ids"]
            if not isinstance(raw_ids, list) or len(raw_ids) > 8:
                raise ValueError("Invalid last_recall concept_ids")
            self.session.last_recall = Turn(
                "recall",
                _validate_text(last_recall["text"]),
                concept_ids=tuple(validate_concept_id(cid) for cid in raw_ids),
            )
        if pending is None:
            return
        if not isinstance(pending, dict) or not set(pending).issubset({"text", "choices", "answer_index", "citations", "concept_ids"}) or not {"text", "choices", "answer_index", "citations"}.issubset(pending):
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
        raw_concepts = pending.get("concept_ids", [])
        if not isinstance(raw_concepts, list) or len(raw_concepts) > 8:
            raise ValueError("Invalid pending concept_ids")
        concept_ids = tuple(validate_concept_id(cid) for cid in raw_concepts)
        clean_choices = tuple(_validate_text(choice) for choice in choices)
        if len(set(clean_choices)) != len(clean_choices):
            raise ValueError("Duplicate pending choices")
        turn = Turn("mcq", _validate_text(pending["text"]), clean_choices, answer, citations=tuple(citations), concept_ids=concept_ids)
        if not history or history[-1]["content"] != turn.display():
            raise ValueError("Pending assessment does not match conversation")
        self.session.pending = turn
