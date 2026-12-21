"""Local enrollment and immutable session admission for the optional tutor."""

import fcntl
import hashlib
import os
import stat
import uuid
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path

from .enrollment_errors import TutorError
from .storage import read_json, write_json

CANONICAL_MODES = ("pair-build", "learn-repo")
MODES = ("pair-build", "learn-repo", "learn")
MAX_REGISTRY_BYTES = 1024 * 1024


@dataclass(frozen=True)
class Enrollment:
    root: Path
    mode: str
    device: int
    inode: int
    identifier: str

    def record(self):
        return {"root": str(self.root), "mode": self.mode, "device": self.device, "inode": self.inode, "identifier": self.identifier}


def canonical_folder(path):
    """Resolve an existing directory selected by the human."""
    root = Path(path).expanduser().resolve(strict=True)
    if not root.is_dir():
        raise TutorError("Select an existing directory.")
    return root


def contains(parent, child):
    return parent == child or parent in child.parents


def directory_identity(path):
    """Read the physical identity of a directory, including filesystem aliases."""
    try:
        info = path.stat()
    except FileNotFoundError:
        return None
    if not stat.S_ISDIR(info.st_mode):
        raise TutorError("An enrolled or registry path is not a directory.")
    return info.st_dev, info.st_ino


def ancestor_identities(path):
    identities = set()
    for ancestor in (path, *path.parents):
        identity = directory_identity(ancestor)
        if identity is not None:
            identities.add(identity)
    return identities


def overlaps(first, second):
    if contains(first, second) or contains(second, first):
        return True
    # The registry may not exist yet; include all existing ancestors of each path.
    return directory_identity(first) in ancestor_identities(second) or directory_identity(second) in ancestor_identities(first)


def saved_identity(entry):
    return entry.device, entry.inode


def exact_entry(entries, root):
    """Identify an enrollment by path or inode, rejecting ambiguous aliases."""
    current = directory_identity(root)
    matches = []
    for entry in entries.values():
        if entry.root == root or (current is not None and current in (saved_identity(entry), directory_identity(entry.root))):
            matches.append(entry)
    if len(matches) > 1:
        raise TutorError("The learning registry has ambiguous folder aliases. Inspect it before changing enrollment.")
    return matches[0] if matches else None


class Registry:
    """Read and atomically update private, opt-in enrollment records."""

    def __init__(self, directory):
        self.directory = Path(directory).expanduser().resolve()
        self.path = self.directory / "enrollments.json"

    @contextmanager
    def _locked(self, create=False):
        if create:
            self.directory.mkdir(mode=0o700, parents=True, exist_ok=True)
        if not self.directory.is_dir():
            raise TutorError("No learning enrollment exists. Enroll a folder first.")
        info = self.directory.stat()
        if info.st_uid != os.getuid() or info.st_mode & 0o077:
            raise TutorError("The learning registry must be private to your user (mode 0700).")
        descriptor = os.open(self.directory / "registry.lock", os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600)
        try:
            if not stat.S_ISREG(os.fstat(descriptor).st_mode):
                raise TutorError("The learning registry lock is not a regular file.")
            fcntl.flock(descriptor, fcntl.LOCK_EX)
            yield
        finally:
            os.close(descriptor)

    def _load(self):
        try:
            return self._parse(read_json(self.path, MAX_REGISTRY_BYTES, []))
        except (ValueError, TypeError, KeyError) as error:
            raise TutorError("The learning registry is invalid. Inspect it before launching.") from error

    def _parse(self, records):
        if not isinstance(records, list):
            raise ValueError("Expected enrollment list")
        entries = {}
        for record in records:
            if not isinstance(record, dict) or set(record) not in ({"root", "mode", "device", "inode"}, {"root", "mode", "device", "inode", "identifier"}):
                raise ValueError("Invalid enrollment record")
            root = Path(record["root"])
            if not root.is_absolute() or ".." in root.parts or root in entries:
                raise ValueError("Invalid or duplicate root")
            if record["mode"] not in MODES or overlaps(root, self.directory):
                raise ValueError("Invalid mode or registry overlap")
            for key in ("device", "inode"):
                if type(record[key]) is not int or record[key] < 0:
                    raise ValueError("Invalid root identity")
            identifier = record.get("identifier")
            if "identifier" not in record:
                # Stable identifier for PR 2 enrollments, which predate saved sessions.
                identifier = hashlib.sha256(f"{root}\0{record['device']}\0{record['inode']}".encode()).hexdigest()[:32]
            if not isinstance(identifier, str) or len(identifier) != 32 or any(char not in "0123456789abcdef" for char in identifier):
                raise ValueError("Invalid enrollment identifier")
            entry = Enrollment(root, record["mode"], record["device"], record["inode"], identifier)
            for existing in entries.values():
                if existing.identifier == entry.identifier or saved_identity(existing) == saved_identity(entry) or overlaps(existing.root, root):
                    raise ValueError("Overlapping learning enrollments")
            entries[root] = entry
        return entries

    def _save(self, entries):
        write_json(self.path, [entry.record() for entry in entries.values()], MAX_REGISTRY_BYTES)

    def enroll(self, folder, mode, replace=False):
        """Create or explicitly change a single, non-overlapping enrollment."""
        if mode not in MODES:
            raise TutorError("Choose pair-build or learn-repo (legacy alias: learn).")
        root = canonical_folder(folder)
        if overlaps(root, self.directory):
            raise TutorError("The registry must be outside the selected learning folder.")
        with self._locked(create=not replace):
            entries = self._load()
            selected = exact_entry(entries, root)
            if replace != (selected is not None):
                raise TutorError("Use enroll for a new folder or mode for an existing enrollment.")
            ancestors = ancestor_identities(root)
            for existing in entries.values():
                if existing == selected:
                    continue
                if overlaps(existing.root, root) or saved_identity(existing) in ancestors:
                    raise TutorError("An ancestor or descendant is already enrolled. Use that folder instead.")
                if directory_identity(existing.root) != saved_identity(existing):
                    raise TutorError("A different enrollment is stale. Remove it before enrolling another folder.")
            identity = directory_identity(root)
            if identity is None or identity not in ancestors:
                raise TutorError("The selected folder changed during enrollment. Try again.")
            identifier = uuid.uuid4().hex
            if selected is not None and saved_identity(selected) == identity:
                identifier = selected.identifier
            entry = Enrollment(root, mode, *identity, identifier)
            if selected is not None:
                del entries[selected.root]
            entries[root] = entry
            self._save(entries)
            return entry

    def list_all(self):
        """Return all enrolled folders sorted by path without creating a missing registry."""
        if not self.directory.exists() and not self.directory.is_symlink():
            return []
        with self._locked():
            entries = self._load()
            return sorted(entries.values(), key=lambda item: str(item.root))

    def rotate_identifier(self, folder):
        """Assign a fresh random identifier to an enrolled folder to prevent ABA reset races."""
        root = Path(folder).expanduser().resolve()
        with self._locked():
            entries = self._load()
            selected = exact_entry(entries, root)
            if selected is None:
                raise TutorError("Specify the exact enrolled folder.")
            rotated = Enrollment(selected.root, selected.mode, selected.device, selected.inode, uuid.uuid4().hex)
            entries[selected.root] = rotated
            self._save(entries)
            return selected, rotated

    def lookup_exact(self, folder):
        """Find an exact enrolled folder even if its directory was removed from disk."""
        root = Path(folder).expanduser().resolve()
        with self._locked():
            entries = self._load()
            selected = exact_entry(entries, root)
            if selected is None:
                raise TutorError("Specify the exact enrolled folder.")
            return selected

    def unenroll(self, folder):
        """Remove only the selected enrollment; existing sessions retain their mode."""
        root = Path(folder).expanduser().resolve()
        with self._locked():
            entries = self._load()
            selected = exact_entry(entries, root)
            if selected is None:
                raise TutorError("Specify the exact enrolled folder to remove it.")
            del entries[selected.root]
            self._save(entries)

    def resolve(self, folder):
        """Resolve an enrolled ancestor and verify its current filesystem identity."""
        root = canonical_folder(folder)
        with self._locked():
            entries = self._load()
            ancestors = ancestor_identities(root)
            matches = []
            for entry in entries.values():
                current = directory_identity(entry.root)
                if contains(entry.root, root) or saved_identity(entry) in ancestors or current in ancestors:
                    if current != saved_identity(entry) or current not in ancestors:
                        raise TutorError("The enrolled folder was replaced. Re-enroll it explicitly.")
                    matches.append(entry)
            if len(matches) == 1:
                return matches[0]
            if matches:
                raise TutorError("The folder has ambiguous enrollments. Inspect the registry.")
        raise TutorError("This folder is not enrolled. Enroll it explicitly first.")
