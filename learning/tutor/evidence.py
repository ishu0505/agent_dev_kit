"""Traceable, enrollment-scoped learning evidence and freshness projection."""

import hashlib
import json
import re
import uuid
from datetime import datetime, timezone

from .enrollment import MODES, TutorError
from .references import MAX_DOWNLOAD
from .storage import read_json, write_json

MAX_EVIDENCE_BYTES = 512 * 1024
MAX_EVENTS = 500
MAX_TEXT_BYTES = 1024
MAX_MISCONCEPTIONS = 6
MAX_CONCEPT_LINKS = 8
MAX_SOURCE_REFS = 8
MAX_MEMORY_BYTES = 8 * 1024

EVENT_KINDS = ("mcq", "recall", "explain", "milestone")
OUTCOMES = ("correct", "incorrect", "skipped", "submitted", "completed")
CONCEPT_ID_RE = re.compile(r"^[a-z0-9][a-z0-9_-]{0,63}$")
EVENT_ID_RE = re.compile(r"^ev_[0-9a-f]{12}$")


class EvidenceError(TutorError):
    """Learning evidence could not be safely loaded or saved."""


class EvidenceConflict(EvidenceError):
    """Another admitted session updated the evidence ledger."""


def utc_now():
    """Return a UTC ISO-8601 timestamp with second precision."""
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _truncate_utf8(value, limit):
    encoded = value.encode("utf-8")
    if len(encoded) <= limit:
        return value
    return encoded[:limit].decode("utf-8", errors="ignore").rstrip()


def clean_short_text(value, limit=MAX_TEXT_BYTES, allow_empty=False):
    """Validate bounded printable text without code fences or patch markers."""
    if not isinstance(value, str):
        raise ValueError("Expected string")
    if (
        "```" in value
        or "~~~" in value
        or "*** Begin Patch" in value
        or "diff --git" in value
        or ("--- a/" in value and "+++ b/" in value)
    ):
        raise ValueError("Code or patch block not allowed")
    cleaned = "".join(ch for ch in value if ch.isprintable() or ch in "\n\t").strip()
    if not allow_empty and not cleaned:
        raise ValueError("Text must not be empty")
    if len(cleaned.encode("utf-8")) > limit:
        raise ValueError("Text exceeds size limit")
    return cleaned


def clean_learner_text(value, limit=MAX_TEXT_BYTES):
    """Sanitize printable learner text and bound it by UTF-8 byte length."""
    if not isinstance(value, str):
        raise ValueError("Expected string")
    cleaned = "".join(ch for ch in value if ch.isprintable() or ch in "\n\t").strip()
    encoded = cleaned.encode("utf-8")
    if len(encoded) > limit:
        cleaned = encoded[:limit].decode("utf-8", errors="ignore").rstrip()
    return cleaned


def validate_concept_id(value):
    if not isinstance(value, str) or not CONCEPT_ID_RE.match(value):
        raise ValueError("Invalid concept identifier")
    return value


def validate_confidence(value):
    if value is None:
        return None
    if type(value) is not int or not 0 <= value <= 100:
        raise ValueError("Confidence must be an integer between 0 and 100")
    return value


def _validate_source_ref(ref):
    if not isinstance(ref, dict) or set(ref) != {"kind", "locator", "origin_digest", "first_line", "last_line"}:
        raise ValueError("Invalid source reference")
    if ref["kind"] not in ("local", "web"):
        raise ValueError("Invalid source reference kind")
    locator = clean_short_text(ref["locator"], 512)
    digest = ref["origin_digest"]
    if not isinstance(digest, str) or len(digest) != 64 or any(c not in "0123456789abcdef" for c in digest):
        raise ValueError("Invalid source digest")
    first_line, last_line = ref["first_line"], ref["last_line"]
    if type(first_line) is not int or type(last_line) is not int or first_line < 1 or last_line < first_line:
        raise ValueError("Invalid source line range")
    return {"kind": ref["kind"], "locator": locator, "origin_digest": digest, "first_line": first_line, "last_line": last_line}


def validate_event(event):
    """Validate a single evidence ledger event before persistence or read."""
    required = {
        "event_id", "timestamp", "kind", "outcome", "confidence",
        "concept_ids", "prompt", "learner_response", "misconceptions",
        "assessment_note", "source_refs",
    }
    if not isinstance(event, dict) or set(event) != required:
        raise ValueError("Invalid evidence event keys")
    if not isinstance(event["event_id"], str) or not EVENT_ID_RE.match(event["event_id"]):
        raise ValueError("Invalid event identifier")
    timestamp = clean_short_text(event["timestamp"], 64)
    if event["kind"] not in EVENT_KINDS or event["outcome"] not in OUTCOMES:
        raise ValueError("Invalid event kind or outcome")
    confidence = validate_confidence(event["confidence"])
    raw_concepts = event["concept_ids"]
    if not isinstance(raw_concepts, list) or len(raw_concepts) > MAX_CONCEPT_LINKS:
        raise ValueError("Invalid concept links")
    concepts = list(dict.fromkeys(validate_concept_id(item) for item in raw_concepts))
    prompt = clean_short_text(event["prompt"], MAX_TEXT_BYTES)
    response = clean_learner_text(event["learner_response"], MAX_TEXT_BYTES)
    raw_misc = event["misconceptions"]
    if not isinstance(raw_misc, list) or len(raw_misc) > MAX_MISCONCEPTIONS:
        raise ValueError("Invalid misconceptions")
    misconceptions = [clean_short_text(item, 256) for item in raw_misc]
    note = clean_short_text(event["assessment_note"], MAX_TEXT_BYTES, allow_empty=True)
    raw_refs = event["source_refs"]
    if not isinstance(raw_refs, list) or len(raw_refs) > MAX_SOURCE_REFS:
        raise ValueError("Invalid source references")
    refs = [_validate_source_ref(ref) for ref in raw_refs]
    return {
        "event_id": event["event_id"],
        "timestamp": timestamp,
        "kind": event["kind"],
        "outcome": event["outcome"],
        "confidence": confidence,
        "concept_ids": concepts,
        "prompt": prompt,
        "learner_response": response,
        "misconceptions": misconceptions,
        "assessment_note": note,
        "source_refs": refs,
    }


def build_event(
    kind,
    outcome,
    prompt,
    learner_response="",
    confidence=None,
    concept_ids=(),
    misconceptions=(),
    assessment_note="",
    source_refs=(),
):
    """Create a validated host-owned evidence record, bounding host-derived text."""
    bounded_prompt = _truncate_utf8(prompt, MAX_TEXT_BYTES)
    bounded_note = _truncate_utf8(assessment_note, MAX_TEXT_BYTES)
    bounded_misc = [_truncate_utf8(item, 256) for item in list(misconceptions)[:MAX_MISCONCEPTIONS]]
    bounded_concepts = list(dict.fromkeys(concept_ids))[:MAX_CONCEPT_LINKS]
    bounded_refs = list(source_refs)[:MAX_SOURCE_REFS]
    return validate_event({
        "event_id": "ev_" + uuid.uuid4().hex[:12],
        "timestamp": utc_now(),
        "kind": kind,
        "outcome": outcome,
        "confidence": confidence,
        "concept_ids": bounded_concepts,
        "prompt": bounded_prompt,
        "learner_response": learner_response,
        "misconceptions": bounded_misc,
        "assessment_note": bounded_note,
        "source_refs": bounded_refs,
    })


def source_snapshots(references):
    """Extract digest-pinned source metadata from active workflow references."""
    return [
        {
            "kind": ref.kind,
            "locator": _truncate_utf8(ref.locator, 512),
            "origin_digest": ref.origin_digest,
            "first_line": ref.first_line,
            "last_line": ref.last_line,
        }
        for ref in list(references.values())[:MAX_SOURCE_REFS]
    ]


class EvidenceStore:
    """Serialize enrollment-scoped evidence updates with compare-and-swap."""

    def __init__(self, registry, entry):
        if entry.mode not in MODES or len(entry.identifier) != 32 or any(c not in "0123456789abcdef" for c in entry.identifier):
            raise TutorError("Invalid evidence identity.")
        self.registry = registry
        self.path = registry.directory / f"evidence-{entry.identifier}-{entry.mode}.json"
        self.revision = None

    def _read(self):
        missing = object()
        data = read_json(self.path, MAX_EVIDENCE_BYTES, missing)
        if data is missing:
            return 0, []
        if (
            not isinstance(data, dict)
            or set(data) != {"version", "revision", "events"}
            or data["version"] != 1
            or type(data["revision"]) is not int
            or data["revision"] < 1
            or not isinstance(data["events"], list)
            or len(data["events"]) > MAX_EVENTS
        ):
            raise EvidenceError("The saved learning evidence ledger is invalid.")
        try:
            events = [validate_event(item) for item in data["events"]]
        except ValueError as error:
            raise EvidenceError("The saved learning evidence ledger is invalid.") from error
        seen = {item["event_id"] for item in events}
        if len(seen) != len(events):
            raise EvidenceError("Duplicate evidence event identifier.")
        return data["revision"], events

    def load(self):
        with self.registry._locked():
            self.revision, events = self._read()
            return events

    def append(self, event):
        if self.revision is None:
            raise EvidenceError("Load the learning evidence ledger before saving.")
        validated = validate_event(event)
        try:
            with self.registry._locked():
                current, events = self._read()
                if current != self.revision:
                    raise EvidenceConflict("Another session updated learning evidence. Reload before saving.")
                if any(item["event_id"] == validated["event_id"] for item in events):
                    raise EvidenceError("Duplicate evidence event identifier.")
                updated = [*events, validated]
                if len(updated) > MAX_EVENTS:
                    updated = updated[-MAX_EVENTS:]
                next_rev = current + 1
                while len(updated) > 1 and len(json.dumps({"version": 1, "revision": next_rev, "events": updated}, ensure_ascii=True, indent=2).encode("utf-8")) > MAX_EVIDENCE_BYTES:
                    updated.pop(0)
                write_json(self.path, {"version": 1, "revision": next_rev, "events": updated}, MAX_EVIDENCE_BYTES)
                self.revision = next_rev
                return validated
        except EvidenceError:
            raise
        except (TutorError, OSError, ValueError) as error:
            raise EvidenceError("Could not safely save learning evidence.") from error

    def set_confidence(self, event_id, confidence):
        """Attach optional self-reported confidence to an existing event."""
        if self.revision is None:
            raise EvidenceError("Load the learning evidence ledger before updating.")
        checked = validate_confidence(confidence)
        if checked is None:
            raise EvidenceError("Provide an integer confidence from 0 to 100.")
        try:
            with self.registry._locked():
                current, events = self._read()
                if current != self.revision:
                    raise EvidenceConflict("Another session updated learning evidence. Reload before saving.")
                updated = []
                found = False
                for item in events:
                    if item["event_id"] == event_id:
                        updated.append({**item, "confidence": checked})
                        found = True
                    else:
                        updated.append(item)
                if not found:
                    raise EvidenceError("No matching evidence event found to attach confidence.")
                next_rev = current + 1
                write_json(self.path, {"version": 1, "revision": next_rev, "events": updated}, MAX_EVIDENCE_BYTES)
                self.revision = next_rev
        except EvidenceError:
            raise
        except (TutorError, OSError, ValueError) as error:
            raise EvidenceError("Could not safely update confidence.") from error

    def delete(self):
        with self.registry._locked():
            try:
                self.path.unlink()
            except FileNotFoundError:
                pass
            self.revision = 0


def check_freshness(events, reader):
    """Return event IDs whose local source digest no longer matches the file on disk."""
    digests = {}
    stale = set()
    for event in events:
        for ref in event["source_refs"]:
            if ref["kind"] != "local":
                continue
            locator = ref["locator"]
            if locator not in digests:
                try:
                    content = reader.read(locator, limit=MAX_DOWNLOAD)
                    digests[locator] = hashlib.sha256(content.encode("utf-8")).hexdigest()
                except TutorError:
                    digests[locator] = None
            if digests[locator] != ref["origin_digest"]:
                stale.add(event["event_id"])
                break
    return stale


def _is_verified_positive(event):
    if event["misconceptions"]:
        return False
    if event["outcome"] == "correct":
        return True
    return event["outcome"] == "submitted" and bool(event["assessment_note"])


def derive_mastery(events, stale_ids=()):
    """Compute a read-only mastery summary per concept from dated evidence."""
    stale_set = set(stale_ids)
    by_concept = {}
    for event in events:
        if event["kind"] == "milestone":
            continue
        for concept_id in event["concept_ids"]:
            by_concept.setdefault(concept_id, []).append(event)
    summary = {}
    for concept_id, history in by_concept.items():
        latest = history[-1]
        stale_count = sum(1 for item in history if item["event_id"] in stale_set)
        fresh_positive = [
            item for item in history
            if item["event_id"] not in stale_set and _is_verified_positive(item)
        ]
        open_misc = []
        for item in history:
            if item["misconceptions"] and item["event_id"] not in stale_set:
                open_misc = list(item["misconceptions"])
            elif _is_verified_positive(item) and item["event_id"] not in stale_set:
                open_misc = []
        if latest["event_id"] in stale_set:
            status = "stale"
        elif latest["outcome"] in ("incorrect", "skipped") or latest["misconceptions"]:
            status = "gap"
        elif len(fresh_positive) >= 2:
            status = "demonstrated"
        else:
            status = "emerging"
        last_conf = next((item["confidence"] for item in reversed(history) if item["confidence"] is not None), None)
        summary[concept_id] = {
            "status": status,
            "evidence_count": len(history),
            "stale_count": stale_count,
            "open_misconceptions": open_misc,
            "last_confidence": last_conf,
            "last_timestamp": latest["timestamp"],
        }
    return summary


def memory_summary(events, stale_ids, graph_data, budget=MAX_MEMORY_BYTES):
    """Build a strictly byte-bounded read-only summary for tutor context."""
    mastery = derive_mastery(events, stale_ids)
    gaps = [
        {"concept": cid, "misconceptions": info["open_misconceptions"][:3]}
        for cid, info in mastery.items()
        if info["status"] == "gap"
    ][:8]
    stale = [cid for cid, info in mastery.items() if info["status"] == "stale"][:8]
    concepts = [
        {"id": node["id"], "name": node["name"], "status": mastery.get(node["id"], {}).get("status", "unassessed")}
        for node in graph_data.get("concepts", {}).values()
    ][-20:]
    payload = {
        "note": "Read-only historical evidence; graph presence is coverage, not mastery.",
        "open_gaps": gaps,
        "stale_concepts": stale,
        "known_concepts": concepts,
    }
    while len(json.dumps(payload, ensure_ascii=False).encode("utf-8")) > budget:
        if payload["known_concepts"]:
            payload["known_concepts"].pop(0)
        elif payload["open_gaps"]:
            payload["open_gaps"].pop()
        elif payload["stale_concepts"]:
            payload["stale_concepts"].pop()
        else:
            break
    return payload
