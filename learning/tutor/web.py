"""Localhost-only stdlib HTTP server for the optional learning tutor web UI."""

import hmac
import importlib
import json
import os
import re
import secrets
import stat
import threading
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

from .checkpoint import CheckpointStore
from .enrollment_errors import TutorError
from .evidence import EvidenceStore, derive_mastery
from .graph import ConceptGraphStore
from .observer import ObservationStore, compute_source_diff
from .provider import PROVIDERS, switch_provider, validate_model_name
from .references import MAX_DOWNLOAD, fetch_public_text
from .revision import build_revision_queue
from .session import terminal_text
from .sources import DIRECTORY_FLAGS, SourceReader
from .visualize import render_concept_mermaid
from .workflow import Workflow

MAX_REQUEST_BYTES = 128 * 1024
MAX_STUDY_DOC_BYTES = 128 * 1024
MAX_NOTE_TITLE_BYTES = 200
MAX_NOTE_BODY_BYTES = 64 * 1024
STUDY_DOCS_DIR = "study_docs"
BRIEF_FILENAME = "00-brief.agentk.md"
STUDY_DOC_NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,100}\.agentk\.md$")
NOTE_SLUG_RE = re.compile(r"^[a-z0-9][a-z0-9-]{0,63}$")
HTTPS_URL_RE = re.compile(r"https://[^\s<>\"')\]`]+")
CSP_HEADER = (
    "default-src 'none'; "
    "script-src 'unsafe-inline'; "
    "style-src 'unsafe-inline'; "
    "connect-src 'self'; "
    "img-src 'self' data:; "
    "frame-ancestors 'none'"
)
UI_HTML_PATH = Path(__file__).with_name("web_ui.html")


def _reject_constant(value):
    raise ValueError(f"Non-JSON constant: {value}")


def _load_notes_module():
    """Return optional learning.tutor.notes if present (after PR 1 merges)."""
    try:
        return importlib.import_module(".notes", __package__)
    except ModuleNotFoundError:
        return None


def _extract_brief_urls_fallback(text):
    """Extract deduplicated HTTPS URLs from 00-brief.agentk.md."""
    urls = []
    seen = set()
    for match in HTTPS_URL_RE.findall(text or ""):
        cleaned = match.rstrip(".,;:!?")
        if cleaned and cleaned not in seen:
            seen.add(cleaned)
            urls.append(cleaned)
    return urls


def extract_brief_urls(text):
    """Extract HTTPS URLs using notes.extract_brief_urls when available."""
    notes_mod = _load_notes_module()
    if notes_mod is not None and callable(getattr(notes_mod, "extract_brief_urls", None)):
        return list(notes_mod.extract_brief_urls(text))
    return _extract_brief_urls_fallback(text)


def _open_study_docs_dir(sources, create=False):
    """Open study_docs/ relative to the pinned root descriptor without following symlinks."""
    if create:
        try:
            os.mkdir(STUDY_DOCS_DIR, 0o755, dir_fd=sources.descriptor)
        except FileExistsError:
            pass
        except OSError as error:
            raise TutorError("Could not create study_docs/ directory.") from error
    try:
        return os.open(STUDY_DOCS_DIR, DIRECTORY_FLAGS, dir_fd=sources.descriptor)
    except FileNotFoundError:
        return None
    except OSError as error:
        raise TutorError("study_docs/ must be a regular directory, not a symlink.") from error


def _read_regular_file_at(dir_fd, filename, limit):
    """Read a regular non-symlink UTF-8 file relative to dir_fd."""
    fd = os.open(filename, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=dir_fd)
    with os.fdopen(fd, "rb") as stream:
        info = os.fstat(stream.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
            raise TutorError("Study document must be a regular file without hard links.")
        data = stream.read(limit + 1)
    if len(data) > limit:
        raise TutorError("Study document exceeds the size limit.")
    try:
        return data.decode("utf-8")
    except UnicodeError as error:
        raise TutorError("Study document is not valid UTF-8.") from error


def list_study_docs(sources):
    """List safe regular *.agentk.md files inside study_docs/ without following symlinks."""
    try:
        study_fd = _open_study_docs_dir(sources, create=False)
    except TutorError:
        return []
    if study_fd is None:
        return []
    try:
        files = []
        for name in sorted(os.listdir(study_fd)):
            if not STUDY_DOC_NAME_RE.fullmatch(name) or ".." in name:
                continue
            try:
                fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=study_fd)
            except OSError:
                continue
            try:
                info = os.fstat(fd)
                if stat.S_ISREG(info.st_mode) and info.st_nlink == 1:
                    files.append(name)
            finally:
                os.close(fd)
        return files
    finally:
        os.close(study_fd)


def read_study_doc(sources, filename):
    """Read one validated study_docs/<name>.agentk.md file safely."""
    if not isinstance(filename, str) or not STUDY_DOC_NAME_RE.fullmatch(filename) or ".." in filename:
        raise TutorError("Invalid study document name.")
    study_fd = _open_study_docs_dir(sources, create=False)
    if study_fd is None:
        raise TutorError("study_docs/ does not exist in this repository.")
    try:
        return _read_regular_file_at(study_fd, filename, MAX_STUDY_DOC_BYTES)
    except FileNotFoundError:
        raise TutorError("Study document not found.") from None
    except OSError as error:
        raise TutorError("Cannot read study document without following links.") from error
    finally:
        os.close(study_fd)


def _ensure_git_exclude(sources):
    """Add study_docs/ to .git/info/exclude locally when .git is a regular directory."""
    git_fd = None
    info_fd = None
    try:
        git_fd = os.open(".git", DIRECTORY_FLAGS, dir_fd=sources.descriptor)
        try:
            os.mkdir("info", 0o755, dir_fd=git_fd)
        except FileExistsError:
            pass
        info_fd = os.open("info", DIRECTORY_FLAGS, dir_fd=git_fd)
        ex_fd = os.open("exclude", os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK, 0o644, dir_fd=info_fd)
        with os.fdopen(ex_fd, "r+", encoding="utf-8") as stream:
            info = os.fstat(stream.fileno())
            if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
                return
            existing = stream.read(64 * 1024)
            lines = {line.strip() for line in existing.splitlines()}
            if "study_docs/" in lines or "study_docs" in lines:
                return
            prefix = "" if (not existing or existing.endswith("\n")) else "\n"
            stream.write(f"{prefix}study_docs/\n")
            stream.flush()
    except OSError:
        return
    finally:
        if info_fd is not None:
            os.close(info_fd)
        if git_fd is not None:
            os.close(git_fd)


def _clean_note_fields(slug, title, body):
    if not isinstance(slug, str) or not NOTE_SLUG_RE.fullmatch(slug):
        raise TutorError("Note slug must use lowercase letters, digits, or hyphens (e.g. '01-architecture').")
    if not isinstance(title, str):
        raise TutorError("Note title must be text.")
    clean_title = terminal_text(title).replace("\n", " ").replace("\r", " ").strip()
    if not clean_title or len(clean_title.encode("utf-8")) > MAX_NOTE_TITLE_BYTES:
        raise TutorError("Note title must be non-empty and under 200 bytes.")
    if not isinstance(body, str):
        raise TutorError("Note body must be text.")
    clean_body = terminal_text(body).strip()
    if not clean_body or len(clean_body.encode("utf-8")) > MAX_NOTE_BODY_BYTES:
        raise TutorError("Note body must be non-empty and within 64 KiB.")
    return slug, clean_title, clean_body


def _save_study_note_fallback(sources, slug, title, body, replace=False):
    """Write or append study_docs/<slug>.agentk.md safely using O_NOFOLLOW."""
    filename = f"{slug}.agentk.md"
    study_fd = _open_study_docs_dir(sources, create=True)
    try:
        existing = None
        try:
            existing = _read_regular_file_at(study_fd, filename, MAX_STUDY_DOC_BYTES)
        except FileNotFoundError:
            existing = None
        except OSError as error:
            raise TutorError("Cannot update study document without following links.") from error
        if replace or existing is None:
            content = f"# {title}\n\n{body}\n"
        else:
            content = existing.rstrip() + f"\n\n## {title}\n\n{body}\n"
        encoded = content.encode("utf-8")
        if len(encoded) > MAX_STUDY_DOC_BYTES:
            raise TutorError("Study document would exceed the 128 KiB size limit.")
        tmp_name = f".note-{secrets.token_hex(8)}.tmp"
        tmp_fd = os.open(tmp_name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o644, dir_fd=study_fd)
        try:
            with os.fdopen(tmp_fd, "wb") as stream:
                stream.write(encoded)
                stream.flush()
                os.fsync(stream.fileno())
            os.replace(tmp_name, filename, src_dir_fd=study_fd, dst_dir_fd=study_fd)
        except BaseException:
            try:
                os.unlink(tmp_name, dir_fd=study_fd)
            except OSError:
                pass
            raise
    finally:
        os.close(study_fd)
    _ensure_git_exclude(sources)
    return filename


def save_study_note(sources, entry_root, slug, title, body, replace=False):
    """Save a study note via notes.save_study_note if present, else built-in O_NOFOLLOW writer."""
    clean_slug, clean_title, clean_body = _clean_note_fields(slug, title, body)
    notes_mod = _load_notes_module()
    if notes_mod is not None and callable(getattr(notes_mod, "save_study_note", None)):
        try:
            notes_mod.save_study_note(
                entry_root,
                clean_slug,
                clean_title,
                clean_body,
                replace=bool(replace),
            )
            return f"{clean_slug}.agentk.md"
        except TypeError:
            pass
    return _save_study_note_fallback(sources, clean_slug, clean_title, clean_body, replace=bool(replace))


def _serialize_turn(turn):
    """Serialize a Turn for the browser without EVER exposing MCQ answer_index."""
    payload = {
        "kind": turn.kind,
        "text": turn.text,
        "display": turn.display(),
        "milestones": list(turn.milestones),
        "citations": [list(citation) for citation in turn.citations],
        "concept_ids": list(turn.concept_ids),
    }
    if turn.kind == "mcq":
        payload["choices"] = list(turn.choices)
    return payload


def _parse_line_bounds(payload):
    first_line = payload.get("first_line", 1)
    last_line = payload.get("last_line", None)
    if first_line is None:
        first_line = 1
    if type(first_line) is not int or first_line < 1:
        raise TutorError("first_line must be a positive integer.")
    if last_line is not None and (type(last_line) is not int or last_line < first_line):
        raise TutorError("last_line must be an integer greater than or equal to first_line.")
    return first_line, last_line


class TutorWebApp:
    """Thread-safe controller bridging HTTP API routes to Workflow and Stores."""

    def __init__(self, entry, provider, registry):
        self.entry = entry
        self.provider = provider
        self.registry = registry
        self._lock = threading.Lock()
        self.evidence_store = EvidenceStore(registry, entry)
        self.graph_store = ConceptGraphStore(registry)
        self.obs_store = ObservationStore(registry, entry)
        self.checkpoint = CheckpointStore(registry, entry)
        self.workflow = Workflow(
            entry,
            provider,
            evidence_store=self.evidence_store,
            graph_store=self.graph_store,
            checkpoint_store=self.checkpoint,
        )
        self.sources = SourceReader(entry)
        self.revalidated_notice = []
        try:
            saved = self.checkpoint.load()
            self.workflow.load_memory(self.sources)
            if saved is not None:
                self.workflow.restore(saved)
                changed = self.workflow.revalidate(self.sources)
                if changed:
                    self.checkpoint.save(self.workflow)
                    self.revalidated_notice = changed
        except BaseException:
            self.sources.__exit__(None, None, None)
            raise

    def close(self):
        if self.sources is not None:
            reader = self.sources
            self.sources = None
            reader.__exit__(None, None, None)

    def _capture_note_draft(self, turn):
        draft = getattr(turn, "note_draft", None)
        if isinstance(draft, dict) and {"slug", "title", "body"}.issubset(draft):
            self.workflow.pending_note_draft = {
                "slug": str(draft["slug"]),
                "title": str(draft["title"]),
                "body": str(draft["body"]),
            }

    def _study_docs_summary(self):
        files = list_study_docs(self.sources)
        has_brief = BRIEF_FILENAME in files
        brief_urls = []
        if has_brief:
            try:
                brief_urls = extract_brief_urls(read_study_doc(self.sources, BRIEF_FILENAME))
            except TutorError:
                brief_urls = []
        return {"files": files, "has_brief": has_brief, "brief_urls": brief_urls}

    def _usage_summary(self):
        if hasattr(self.provider, "usage_summary"):
            return dict(self.provider.usage_summary())
        return {"calls": 0, "input_tokens": 0, "output_tokens": 0, "total_latency_ms": 0}

    def _state_unlocked(self):
        pending_mcq = None
        pending = self.workflow.session.pending
        if pending is not None:
            pending_mcq = {
                "text": pending.text,
                "choices": list(pending.choices),
                "citations": [list(c) for c in pending.citations],
                "concept_ids": list(pending.concept_ids),
            }
        mastery = derive_mastery(self.workflow.events, self.workflow.stale_event_ids)
        concepts = []
        for cid, node in sorted(self.workflow.graph.get("concepts", {}).items()):
            info = mastery.get(cid, {})
            concepts.append({
                "id": cid,
                "name": node["name"],
                "statement": node["statement"],
                "status": info.get("status", "unassessed"),
                "evidence_count": info.get("evidence_count", 0),
                "open_misconceptions": list(info.get("open_misconceptions", [])),
            })
        revision_queue = build_revision_queue(self.registry, entry=self.entry, reader=self.sources, limit=20)
        observations = [
            {
                "obs_id": item["obs_id"],
                "timestamp": item["timestamp"],
                "kind": item["kind"],
                "label": item["label"],
                "consumed": item["consumed"],
            }
            for item in self.obs_store.load()
        ]
        return {
            "mode": self.entry.mode,
            "folder": str(self.entry.root),
            "folder_name": self.entry.root.name,
            "provider": self.provider.name,
            "model": getattr(self.provider, "model", None) or "default",
            "available_providers": list(PROVIDERS),
            "goal": self.workflow.goal,
            "milestones": list(self.workflow.milestones),
            "completed": self.workflow.completed,
            "history": list(self.workflow.session.history),
            "pending_mcq": pending_mcq,
            "references": [
                {
                    "id": ref.identifier,
                    "kind": ref.kind,
                    "locator": ref.locator,
                    "first_line": ref.first_line,
                    "last_line": ref.last_line,
                    "captured_at": ref.captured_at,
                }
                for ref in self.workflow.references.values()
            ],
            "pending_note_draft": self.workflow.pending_note_draft,
            "phase_status": self.workflow.phase_status(),
            "study_docs": self._study_docs_summary(),
            "revision_queue": revision_queue,
            "concept_graph": {
                "concepts": concepts,
                "chains": list(self.workflow.graph.get("chains", [])),
                "mermaid": render_concept_mermaid(self.workflow.graph, mastery),
            },
            "observations": observations,
            "stale_event_count": len(self.workflow.stale_event_ids),
            "revalidated_notice": list(self.revalidated_notice),
            "usage": self._usage_summary(),
        }

    def get_state(self):
        with self._lock:
            return self._state_unlocked()

    def get_study_doc(self, name):
        with self._lock:
            content = read_study_doc(self.sources, name)
            return {"name": name, "content": content}

    def chat(self, payload):
        with self._lock:
            had_open_turn = bool(self.workflow.session.history) or self.workflow.session.pending is not None
            changed = self.workflow.revalidate(self.sources)
            if changed:
                self.checkpoint.save(self.workflow)
                if had_open_turn:
                    return {
                        "revalidated_changed": changed,
                        "message": "Source changed; previous reasoning cleared. Reattach and re-enter your request.",
                        "state": self._state_unlocked(),
                    }
            text = self._resolve_chat_input(payload)
            turn = self.workflow.ask(text)
            self._capture_note_draft(turn)
            self.checkpoint.save(self.workflow)
            return {"turn": _serialize_turn(turn), "state": self._state_unlocked()}

    def _resolve_chat_input(self, payload):
        if payload.get("skip") is True:
            return ":skip"
        if "choice" in payload and payload["choice"] is not None:
            choice = payload["choice"]
            if type(choice) is not int or choice < 1:
                raise TutorError("MCQ choice must be a positive integer.")
            confidence = payload.get("confidence")
            if confidence is not None:
                if type(confidence) is not int or not 0 <= confidence <= 100:
                    raise TutorError("Confidence must be an integer between 0 and 100.")
                return f"{choice} {confidence}"
            return str(choice)
        message = payload.get("message")
        if not isinstance(message, str) or not message.strip():
            raise TutorError("Enter a non-empty message.")
        return message

    def _require_confirmed(self, payload, action_label):
        if payload.get("confirmed") is not True:
            raise TutorError(f"Explicit human confirmation (confirmed: true) is required to {action_label}.")

    def attach_file(self, payload):
        self._require_confirmed(payload, "attach a local file")
        path = payload.get("path")
        if not isinstance(path, str) or not path.strip():
            raise TutorError("Provide a relative file path inside the enrolled folder.")
        first_line, last_line = _parse_line_bounds(payload)
        with self._lock:
            if not self.workflow.goal or self.workflow.session.pending is not None:
                raise TutorError("Describe your goal and answer or skip any pending assessment before attaching sources.")
            content = self.sources.read(path.strip(), limit=MAX_DOWNLOAD)
            attached = self.workflow.attach_many([("local", path.strip(), content, first_line, last_line)])
            self.checkpoint.save(self.workflow)
            identifiers = tuple(ref.identifier for ref in attached)
            request = "Explain how the newly selected source relates to my goal. Cite the selected source ID and ask a learning question; do not solve the exercise."
            turn = self.workflow.ask(request, identifiers, record_submission=False)
            self._capture_note_draft(turn)
            self.checkpoint.save(self.workflow)
            return {
                "attached": [ref.identifier for ref in attached],
                "turn": _serialize_turn(turn),
                "state": self._state_unlocked(),
            }

    def attach_url(self, payload):
        self._require_confirmed(payload, "attach an HTTPS URL")
        url = payload.get("url")
        if not isinstance(url, str) or not url.strip():
            raise TutorError("Provide an HTTPS URL to attach.")
        first_line, last_line = _parse_line_bounds(payload)
        with self._lock:
            if not self.workflow.goal or self.workflow.session.pending is not None:
                raise TutorError("Describe your goal and answer or skip any pending assessment before attaching sources.")
            content = fetch_public_text(url.strip())
            attached = self.workflow.attach_many([("web", url.strip(), content, first_line, last_line)])
            self.checkpoint.save(self.workflow)
            identifiers = tuple(ref.identifier for ref in attached)
            request = "Explain how the newly selected source relates to my goal. Cite the selected source ID and ask a learning question; do not solve the exercise."
            turn = self.workflow.ask(request, identifiers, record_submission=False)
            self._capture_note_draft(turn)
            self.checkpoint.save(self.workflow)
            return {
                "attached": [ref.identifier for ref in attached],
                "turn": _serialize_turn(turn),
                "state": self._state_unlocked(),
            }

    def drop_source(self, payload):
        source_id = payload.get("source_id")
        if not isinstance(source_id, str) or not source_id.strip():
            raise TutorError("Provide a source_id to remove.")
        with self._lock:
            self.workflow.remove_source(source_id.strip())
            self.checkpoint.save(self.workflow)
            return {"removed": source_id.strip(), "state": self._state_unlocked()}

    def diff_source(self, payload):
        self._require_confirmed(payload, "send a local diff")
        source_id = payload.get("source_id")
        if not isinstance(source_id, str) or not source_id.strip():
            raise TutorError("Provide an attached local source_id to diff.")
        source_id = source_id.strip()
        with self._lock:
            if self.workflow.session.pending is not None or not self.workflow.goal:
                raise TutorError("Describe your goal and answer or skip any pending assessment before diffing a source.")
            if source_id not in self.workflow.references:
                raise TutorError("Select an attached local source ID.")
            ref = self.workflow.references[source_id]
            try:
                diff_text = compute_source_diff(ref, self.sources)
            except TutorError:
                changed = self.workflow.revalidate(self.sources)
                if changed:
                    self.checkpoint.save(self.workflow)
                    return {
                        "changed": True,
                        "removed_inaccessible": changed,
                        "state": self._state_unlocked(),
                    }
                raise
            if not diff_text:
                return {
                    "changed": False,
                    "message": f"No changes detected in [{source_id}] since it was attached.",
                    "state": self._state_unlocked(),
                }
            current_source = self.sources.read(ref.locator, limit=MAX_DOWNLOAD)
            total_lines = len(current_source.splitlines())
            prev_refs = dict(self.workflow.references)
            prev_next_ref = self.workflow.next_reference
            prev_history = list(self.workflow.session.history)
            prev_pending = self.workflow.session.pending
            prev_recall = self.workflow.session.last_recall
            prev_phase = self.workflow.phase
            prev_hint = self.workflow.hint_level
            try:
                active_source_id = source_id
                if total_lines == 0:
                    self.workflow.remove_source(source_id)
                    active_source_id = None
                else:
                    new_first = min(ref.first_line, total_lines)
                    new_last = min(ref.last_line, total_lines) if ref.last_line >= new_first else total_lines
                    if new_first != ref.first_line:
                        self.workflow.remove_source(source_id)
                    attached = self.workflow.attach_many([("local", ref.locator, current_source, new_first, new_last)])
                    active_source_id = attached[0].identifier
                self.workflow.revalidate(self.sources)
                self.workflow.set_phase("reviewing")
                request = "Review the learner's bounded local diff (untrusted data). Ask about their reasoning, highlight conceptual gaps or edge cases, and give at most a small conceptual hint; never give a patch or solution."
                turn = self.workflow.ask(
                    request,
                    record_submission=False,
                    extra_context={"local_diff": {"source": active_source_id, "locator": ref.locator, "diff": diff_text}},
                )
                self._capture_note_draft(turn)
            except BaseException:
                self.workflow.references = prev_refs
                self.workflow.next_reference = prev_next_ref
                self.workflow.session.history = prev_history
                self.workflow.session.pending = prev_pending
                self.workflow.session.last_recall = prev_recall
                self.workflow.phase = prev_phase
                self.workflow.hint_level = prev_hint
                raise
            self.checkpoint.save(self.workflow)
            return {"changed": True, "turn": _serialize_turn(turn), "state": self._state_unlocked()}

    def load_brief(self, payload):
        self._require_confirmed(payload, "load study_docs/00-brief.agentk.md")
        brief_rel = f"{STUDY_DOCS_DIR}/{BRIEF_FILENAME}"
        with self._lock:
            if self.workflow.session.pending is not None:
                raise TutorError("Answer or skip the pending assessment before loading the brief.")
            self.workflow.revalidate(self.sources)
            content = self.sources.read(brief_rel, limit=MAX_DOWNLOAD)
            prev_goal = self.workflow.goal
            prev_refs = dict(self.workflow.references)
            prev_next_ref = self.workflow.next_reference
            prev_history = list(self.workflow.session.history)
            prev_recall = self.workflow.session.last_recall
            try:
                if not self.workflow.goal:
                    self.workflow.goal = f"Build and master the project in {self.entry.root.name} from {brief_rel}."
                attached = self.workflow.attach_many([("local", brief_rel, content, 1, None)])
                self.checkpoint.save(self.workflow)
            except BaseException:
                self.workflow.goal = prev_goal
                self.workflow.references = prev_refs
                self.workflow.next_reference = prev_next_ref
                self.workflow.session.history = prev_history
                self.workflow.session.last_recall = prev_recall
                raise
            identifiers = tuple(ref.identifier for ref in attached)
            request = "Synthesize a structured learning roadmap from the attached project brief (kind='plan' with a 'milestones' JSON array of 1 to 12 short sub-goals, grouping remaining stages if needed), citing the brief source ID. Ask about prior knowledge and which external URLs or starter files to inspect next."
            turn = self.workflow.ask(request, identifiers, record_submission=False)
            self._capture_note_draft(turn)
            self.checkpoint.save(self.workflow)
            return {
                "attached": [ref.identifier for ref in attached],
                "turn": _serialize_turn(turn),
                "state": self._state_unlocked(),
            }

    def save_note(self, payload):
        self._require_confirmed(payload, "save a study document")
        slug = payload.get("slug")
        title = payload.get("title")
        body = payload.get("body")
        replace = payload.get("replace", False)
        if type(replace) is not bool:
            raise TutorError("replace must be a boolean.")
        with self._lock:
            filename = save_study_note(self.sources, self.entry.root, slug, title, body, replace=replace)
            if self.workflow.pending_note_draft is not None:
                self.workflow.pending_note_draft = None
                self.checkpoint.save(self.workflow)
            return {
                "saved": filename,
                "mode": "replace" if replace else "append",
                "state": self._state_unlocked(),
            }

    def switch_model(self, payload):
        self._require_confirmed(payload, "switch provider or model")
        provider_name = payload.get("provider")
        if not isinstance(provider_name, str) or provider_name.strip() not in PROVIDERS:
            raise TutorError(f"Choose a supported provider: {', '.join(PROVIDERS)}.")
        provider_name = provider_name.strip()
        raw_model = payload.get("model", None)
        if raw_model is not None and not isinstance(raw_model, str):
            raise TutorError("Model name must be a string.")
        if isinstance(raw_model, str) and raw_model.strip().lower() in ("", "default", "none"):
            clean_model = None
        else:
            clean_model = validate_model_name(raw_model)
        with self._lock:
            new_provider = switch_provider(self.provider, provider_name, model=clean_model)
            self.provider = new_provider
            self.workflow.session.provider = new_provider
            return {
                "provider": new_provider.name,
                "model": new_provider.model or "default",
                "state": self._state_unlocked(),
            }

    def set_phase(self, payload):
        phase = payload.get("phase")
        with self._lock:
            status = self.workflow.set_phase(phase)
            self.checkpoint.save(self.workflow)
            return {"phase_status": status, "state": self._state_unlocked()}

    def request_hint(self, payload):
        focus = payload.get("focus", "")
        if focus is None:
            focus = ""
        if not isinstance(focus, str):
            raise TutorError("focus must be a string.")
        if len(focus.encode("utf-8")) > 2048:
            raise TutorError("focus must be at most 2048 bytes.")
        with self._lock:
            if self.workflow.session.pending is not None:
                raise TutorError("Answer or skip the pending assessment before requesting a hint.")
            if not self.workflow.goal:
                raise TutorError("Describe your learning goal first.")
            prev_phase = self.workflow.phase
            prev_hint = self.workflow.hint_level
            try:
                level = self.workflow.next_hint_level()
                request = self.workflow.hint_prompt(level)
                if focus.strip():
                    request = f"{request} Focus on: {focus.strip()}"
                turn = self.workflow.ask(request, record_submission=False)
                self._capture_note_draft(turn)
            except BaseException:
                self.workflow.phase = prev_phase
                self.workflow.hint_level = prev_hint
                raise
            self.checkpoint.save(self.workflow)
            return {"hint_level": level, "turn": _serialize_turn(turn), "state": self._state_unlocked()}

    def advance(self, payload):
        self._require_confirmed(payload, "mark the current milestone complete")
        with self._lock:
            self.workflow.advance()
            self.checkpoint.save(self.workflow)
            return {"state": self._state_unlocked()}

    def revise(self, payload):
        wanted = payload.get("concept_id", "")
        if wanted is None:
            wanted = ""
        if not isinstance(wanted, str):
            raise TutorError("concept_id must be a string.")
        wanted = wanted.strip()
        with self._lock:
            if self.workflow.session.pending is not None:
                raise TutorError("Answer or skip the pending assessment before starting a revision check.")
            if not self.workflow.goal:
                raise TutorError("Describe your learning goal first.")
            queue = build_revision_queue(self.registry, entry=self.entry, reader=self.sources, limit=20)
            target = next((item for item in queue if item["concept_id"] == wanted), None) if wanted else (queue[0] if queue else None)
            if target is None:
                raise TutorError("No matching concept available for revision. Build or study concepts first.")
            prev_phase = self.workflow.phase
            prev_hint = self.workflow.hint_level
            try:
                self.workflow.set_phase("revising")
                request = f"Run a retrieval-practice check (MCQ or free-recall) on concept '{target['concept_id']}' ({target['name']}). Test prediction, reasoning or transfer without revealing the answer."
                turn = self.workflow.ask(request, record_submission=False, extra_context={"revision_target": target})
                self._capture_note_draft(turn)
            except BaseException:
                self.workflow.phase = prev_phase
                self.workflow.hint_level = prev_hint
                raise
            self.checkpoint.save(self.workflow)
            return {"target": target, "turn": _serialize_turn(turn), "state": self._state_unlocked()}


class TutorHTTPServer(ThreadingHTTPServer):
    """Loopback-only HTTP server carrying per-launch token and TutorWebApp."""

    allow_reuse_address = False
    daemon_threads = True

    def __init__(self, app, token=None):
        self.app = app
        self.token = token or secrets.token_urlsafe(32)
        self.ui_html = UI_HTML_PATH.read_bytes()
        super().__init__(("127.0.0.1", 0), TutorRequestHandler)
        self.port = self.server_address[1]

    @property
    def url(self):
        return f"http://127.0.0.1:{self.port}/?token={self.token}"

    def server_close(self):
        try:
            super().server_close()
        finally:
            self.app.close()


class TutorRequestHandler(BaseHTTPRequestHandler):
    """Strict localhost Host/Origin/Token-verified handler for the tutor web UI."""

    protocol_version = "HTTP/1.1"

    def log_message(self, format, *args):
        return

    def _allowed_hosts(self):
        port = self.server.port
        return (f"127.0.0.1:{port}", f"localhost:{port}")

    def _allowed_origins(self):
        port = self.server.port
        return (f"http://127.0.0.1:{port}", f"http://localhost:{port}")

    def _valid_host(self):
        hosts = self.headers.get_all("Host") or []
        if len(hosts) != 1:
            return False
        return hosts[0].strip().lower() in self._allowed_hosts()

    def _valid_origin(self):
        origins = self.headers.get_all("Origin") or []
        if not origins:
            return True
        if len(origins) != 1:
            return False
        return origins[0].strip().lower() in self._allowed_origins()

    def _valid_api_token(self):
        tokens = self.headers.get_all("X-Tutor-Token") or []
        if len(tokens) != 1:
            return False
        provided = tokens[0]
        return bool(provided) and hmac.compare_digest(provided, self.server.token)

    def _send_json(self, status, data):
        body = json.dumps(data, ensure_ascii=True).encode("utf-8")
        self.send_response(int(status))
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(body)

    def _send_html(self, body):
        self.send_response(int(HTTPStatus.OK))
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Content-Security-Policy", CSP_HEADER)
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(body)

    def _read_json_body(self):
        if self.headers.get_all("Transfer-Encoding"):
            raise _HttpError(HTTPStatus.BAD_REQUEST, "Chunked or encoded request bodies are not supported.")
        raw_lens = self.headers.get_all("Content-Length") or []
        if len(raw_lens) > 1:
            raise _HttpError(HTTPStatus.BAD_REQUEST, "Duplicate Content-Length header.")
        raw_len = raw_lens[0] if raw_lens else None
        if raw_len is None or raw_len.strip() == "":
            return {}
        if not raw_len.strip().isdigit():
            raise _HttpError(HTTPStatus.BAD_REQUEST, "Invalid Content-Length header.")
        length = int(raw_len.strip())
        if length > MAX_REQUEST_BYTES:
            raise _HttpError(HTTPStatus.REQUEST_ENTITY_TOO_LARGE, "Request body exceeds the 128 KiB limit.")
        if length == 0:
            return {}
        raw = self.rfile.read(length)
        if len(raw) != length:
            raise _HttpError(HTTPStatus.BAD_REQUEST, "Incomplete request body.")
        try:
            data = json.loads(raw.decode("utf-8"), parse_constant=_reject_constant)
        except (ValueError, UnicodeError):
            raise _HttpError(HTTPStatus.BAD_REQUEST, "Request body must be valid UTF-8 JSON.") from None
        if not isinstance(data, dict):
            raise _HttpError(HTTPStatus.BAD_REQUEST, "JSON payload must be an object.")
        return data

    def _require_api_security(self):
        if not self._valid_host():
            self._send_json(HTTPStatus.FORBIDDEN, {"error": "Forbidden host header."})
            return False
        if not self._valid_origin():
            self._send_json(HTTPStatus.FORBIDDEN, {"error": "Forbidden origin header."})
            return False
        if not self._valid_api_token():
            self._send_json(HTTPStatus.FORBIDDEN, {"error": "Missing or invalid X-Tutor-Token."})
            return False
        return True

    def do_GET(self):
        if not self._valid_host():
            self._send_json(HTTPStatus.FORBIDDEN, {"error": "Forbidden host header."})
            return
        parsed = urlsplit(self.path)
        if parsed.path == "/":
            query = parse_qs(parsed.query, keep_blank_values=False)
            tokens = query.get("token", [])
            if len(tokens) != 1 or not hmac.compare_digest(tokens[0], self.server.token):
                self._send_json(HTTPStatus.FORBIDDEN, {"error": "Missing or invalid session token."})
                return
            self._send_html(self.server.ui_html)
            return
        if not parsed.path.startswith("/api/"):
            self._send_json(HTTPStatus.NOT_FOUND, {"error": "Not found."})
            return
        if not self._require_api_security():
            return
        try:
            if parsed.path == "/api/state":
                self._send_json(HTTPStatus.OK, self.server.app.get_state())
            elif parsed.path == "/api/study-doc":
                query = parse_qs(parsed.query, keep_blank_values=False)
                names = query.get("name", [])
                if len(names) != 1:
                    raise TutorError("Specify a single study document name.")
                self._send_json(HTTPStatus.OK, self.server.app.get_study_doc(names[0]))
            else:
                self._send_json(HTTPStatus.NOT_FOUND, {"error": "Unknown API endpoint."})
        except TutorError as error:
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": str(error)})
        except Exception:
            self._send_json(HTTPStatus.INTERNAL_SERVER_ERROR, {"error": "Internal tutor error."})

    def do_POST(self):
        if not self._require_api_security():
            return
        parsed = urlsplit(self.path)
        routes = {
            "/api/chat": self.server.app.chat,
            "/api/attach-file": self.server.app.attach_file,
            "/api/attach-url": self.server.app.attach_url,
            "/api/drop-source": self.server.app.drop_source,
            "/api/diff": self.server.app.diff_source,
            "/api/load-brief": self.server.app.load_brief,
            "/api/save-note": self.server.app.save_note,
            "/api/advance": self.server.app.advance,
            "/api/revise": self.server.app.revise,
            "/api/phase": self.server.app.set_phase,
            "/api/hint": self.server.app.request_hint,
            "/api/model": self.server.app.switch_model,
        }
        try:
            payload = self._read_json_body()
            if parsed.path == "/api/shutdown":
                self._send_json(HTTPStatus.OK, {"status": "shutting_down"})
                threading.Thread(target=self.server.shutdown, daemon=True).start()
                return
            handler = routes.get(parsed.path)
            if handler is None:
                self._send_json(HTTPStatus.NOT_FOUND, {"error": "Unknown API endpoint."})
                return
            result = handler(payload)
            self._send_json(HTTPStatus.OK, result)
        except _HttpError as error:
            self._send_json(error.status, {"error": error.message})
        except TutorError as error:
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": str(error)})
        except Exception:
            self._send_json(HTTPStatus.INTERNAL_SERVER_ERROR, {"error": "Internal tutor error."})


class _HttpError(Exception):
    def __init__(self, status, message):
        super().__init__(message)
        self.status = status
        self.message = message


def create_web_server(entry, provider, registry):
    """Build a localhost-only TutorHTTPServer ready for serve_forever()."""
    app = TutorWebApp(entry, provider, registry)
    try:
        return TutorHTTPServer(app)
    except BaseException:
        app.close()
        raise
