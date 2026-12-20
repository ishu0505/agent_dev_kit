"""Human-triggered local observation inbox and read-only snapshot diffs."""

import difflib
import hashlib
import json
import os
import re
import stat
import sys
import uuid
from pathlib import Path

from .enrollment import MODES, TutorError, ancestor_identities, contains, directory_identity
from .evidence import utc_now
from .references import MAX_DOWNLOAD
from .storage import read_json, write_json

MAX_OBSERVATIONS_BYTES = 128 * 1024
MAX_OBSERVATIONS = 8
MAX_OBSERVATION_TEXT = 12 * 1024
MAX_LABEL_BYTES = 120
OBSERVATION_KINDS = ("terminal", "diagnostic", "diff", "selection")
OBS_ID_RE = re.compile(r"^obs_[0-9a-f]{12}$")


class ObservationError(TutorError):
    """Human-triggered observations could not be safely loaded or saved."""


class ObservationConflict(ObservationError):
    """Another session updated the observation inbox."""


def _sanitize_text(value, limit):
    if not isinstance(value, str):
        raise ValueError("Expected text")
    cleaned = "".join(ch for ch in value if ch.isprintable() or ch in "\n\t").strip()
    if not cleaned:
        raise ValueError("Observation text must not be empty")
    encoded = cleaned.encode("utf-8")
    if len(encoded) > limit:
        cleaned = encoded[:limit].decode("utf-8", errors="ignore").rstrip()
    return cleaned


def validate_observation(item):
    """Validate a single human-captured observation record."""
    required = {"obs_id", "timestamp", "kind", "label", "text", "consumed"}
    if not isinstance(item, dict) or set(item) != required:
        raise ValueError("Invalid observation keys")
    if not isinstance(item["obs_id"], str) or not OBS_ID_RE.match(item["obs_id"]):
        raise ValueError("Invalid observation identifier")
    if item["kind"] not in OBSERVATION_KINDS:
        raise ValueError("Invalid observation kind")
    if type(item["consumed"]) is not bool:
        raise ValueError("Invalid consumed flag")
    timestamp = _sanitize_text(item["timestamp"], 64)
    label = _sanitize_text(item["label"], MAX_LABEL_BYTES)
    text = _sanitize_text(item["text"], MAX_OBSERVATION_TEXT)
    return {
        "obs_id": item["obs_id"],
        "timestamp": timestamp,
        "kind": item["kind"],
        "label": label,
        "text": text,
        "consumed": item["consumed"],
    }


def build_observation(kind, label, text):
    """Build a bounded, sanitized human observation record."""
    return validate_observation({
        "obs_id": "obs_" + uuid.uuid4().hex[:12],
        "timestamp": utc_now(),
        "kind": kind,
        "label": label,
        "text": text,
        "consumed": False,
    })


def read_observation_file(path, registry=None, limit=MAX_OBSERVATION_TEXT):
    """Read a regular UTF-8 diagnostic file without following symlinks on any component."""
    raw_path = str(path)
    if "\x00" in raw_path:
        raise TutorError("Invalid observation file path.")
    target = Path(raw_path).expanduser()
    if not target.is_absolute():
        target = Path.cwd() / target
    if sys.platform == "darwin" and len(target.parts) >= 2 and target.parts[0] == "/" and target.parts[1] in ("tmp", "var", "etc"):
        target = Path("/private", *target.parts[1:])
    parts = target.parts
    if any(part in ("..", "") or part.casefold() == ".git" for part in parts[1:]):
        raise TutorError("Observation file path must not traverse parents or Git internals.")
    if registry is not None:
        resolved = target.resolve()
        reg_id = directory_identity(registry.directory)
        if contains(registry.directory, resolved) or (reg_id is not None and reg_id in ancestor_identities(resolved.parent)):
            raise TutorError("Observation file must be outside the private learning state directory.")
    if len(parts) < 2:
        raise TutorError("Select a regular observation file.")
    dir_fd = None
    try:
        dir_fd = os.open(parts[0], os.O_RDONLY | os.O_DIRECTORY)
        for component in parts[1:-1]:
            next_fd = os.open(component, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=dir_fd)
            os.close(dir_fd)
            dir_fd = next_fd
        descriptor = os.open(parts[-1], os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=dir_fd)
    except OSError as error:
        raise TutorError("Could not open the selected observation file without following links.") from error
    finally:
        if dir_fd is not None:
            os.close(dir_fd)
    with os.fdopen(descriptor, "rb") as stream:
        info = os.fstat(stream.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
            raise TutorError("Observation file must be a regular file without hard links.")
        raw = stream.read(limit + 1)
    if len(raw) > limit:
        raw = raw[:limit]
    try:
        return raw.decode("utf-8", errors="replace")
    except UnicodeError as error:
        raise TutorError("Observation file must be readable UTF-8 text.") from error


def compute_source_diff(reference, reader):
    """Compute a bounded pure-Python unified diff between an attached local snapshot and disk."""
    if reference.kind != "local":
        raise TutorError("Snapshot diffs only apply to local attached files.")
    current = reader.read(reference.locator, limit=MAX_DOWNLOAD)
    current_digest = hashlib.sha256(current.encode("utf-8")).hexdigest()
    if current_digest == reference.origin_digest:
        return ""
    current_lines = current.splitlines()
    slice_lines = current_lines[reference.first_line - 1:reference.last_line]
    before_lines = reference.text.splitlines()
    if slice_lines == before_lines:
        slice_lines = current_lines[reference.first_line - 1:]
    diff_lines = list(difflib.unified_diff(
        before_lines,
        slice_lines,
        fromfile=f"{reference.locator} (attached snapshot)",
        tofile=f"{reference.locator} (current)",
        lineterm="",
    ))
    if not diff_lines:
        return ""
    diff_text = "\n".join(diff_lines)
    encoded = diff_text.encode("utf-8")
    if len(encoded) > MAX_OBSERVATION_TEXT:
        diff_text = encoded[:MAX_OBSERVATION_TEXT].decode("utf-8", errors="ignore").rstrip()
    return diff_text


class ObservationStore:
    """Enrollment-scoped human-triggered observation inbox with locked CAS revisions."""

    def __init__(self, registry, entry):
        if entry.mode not in MODES or len(entry.identifier) != 32 or any(c not in "0123456789abcdef" for c in entry.identifier):
            raise TutorError("Invalid observation identity.")
        self.registry = registry
        self.path = registry.directory / f"observations-{entry.identifier}-{entry.mode}.json"
        self.revision = None

    def _read(self):
        missing = object()
        data = read_json(self.path, MAX_OBSERVATIONS_BYTES, missing)
        if data is missing:
            return 0, []
        if (
            not isinstance(data, dict)
            or set(data) != {"version", "revision", "observations"}
            or data["version"] != 1
            or type(data["revision"]) is not int
            or data["revision"] < 1
            or not isinstance(data["observations"], list)
            or len(data["observations"]) > MAX_OBSERVATIONS
        ):
            raise ObservationError("The saved observation inbox is invalid.")
        try:
            items = [validate_observation(item) for item in data["observations"]]
        except ValueError as error:
            raise ObservationError("The saved observation inbox is invalid.") from error
        if len({item["obs_id"] for item in items}) != len(items):
            raise ObservationError("Duplicate observation identifier.")
        return data["revision"], items

    def load(self):
        with self.registry._locked():
            self.revision, items = self._read()
            return items

    def push(self, observation):
        if self.revision is None:
            raise ObservationError("Load the observation inbox before saving.")
        validated = validate_observation(observation)
        try:
            with self.registry._locked():
                current, items = self._read()
                if current != self.revision:
                    raise ObservationConflict("Another session updated the observation inbox. Reload before saving.")
                if any(item["obs_id"] == validated["obs_id"] for item in items):
                    raise ObservationError("Duplicate observation identifier.")
                updated = [*items, validated][-MAX_OBSERVATIONS:]
                next_rev = current + 1
                while len(updated) > 1 and len(json.dumps({"version": 1, "revision": next_rev, "observations": updated}, ensure_ascii=True, indent=2).encode("utf-8")) > MAX_OBSERVATIONS_BYTES:
                    updated.pop(0)
                write_json(self.path, {"version": 1, "revision": next_rev, "observations": updated}, MAX_OBSERVATIONS_BYTES)
                self.revision = next_rev
                return validated
        except ObservationError:
            raise
        except (TutorError, OSError, ValueError) as error:
            raise ObservationError("Could not safely save the observation.") from error

    def mark_consumed(self, obs_id):
        if self.revision is None:
            raise ObservationError("Load the observation inbox before updating.")
        try:
            with self.registry._locked():
                current, items = self._read()
                if current != self.revision:
                    raise ObservationConflict("Another session updated the observation inbox. Reload before saving.")
                updated = []
                target = None
                for item in items:
                    if item["obs_id"] == obs_id:
                        marked = {**item, "consumed": True}
                        updated.append(marked)
                        target = marked
                    else:
                        updated.append(item)
                if target is None:
                    raise ObservationError("No matching observation found.")
                next_rev = current + 1
                write_json(self.path, {"version": 1, "revision": next_rev, "observations": updated}, MAX_OBSERVATIONS_BYTES)
                self.revision = next_rev
                return target
        except ObservationError:
            raise
        except (TutorError, OSError, ValueError) as error:
            raise ObservationError("Could not safely update the observation.") from error

    def delete(self):
        with self.registry._locked():
            try:
                self.path.unlink()
            except FileNotFoundError:
                pass
            self.revision = 0
