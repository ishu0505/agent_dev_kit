"""Bounded, explicitly selected read-only source access."""

import json
import os
import stat
from pathlib import PurePath

from .enrollment import TutorError

MAX_SOURCE_BYTES = 16 * 1024
MAX_FILE_BYTES = 512 * 1024
DIRECTORY_FLAGS = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW


class SourceReader:
    """Pin the enrolled folder and reject symlink traversal on every path component."""

    def __init__(self, enrollment):
        flags = DIRECTORY_FLAGS
        descriptor = os.open(enrollment.root, flags)
        info = os.fstat(descriptor)
        if (info.st_dev, info.st_ino) != (enrollment.device, enrollment.inode):
            os.close(descriptor)
            raise TutorError("The enrolled folder changed during launch. Try again.")
        self.descriptor = descriptor

    def __enter__(self):
        return self

    def __exit__(self, *_):
        os.close(self.descriptor)

    def read(self, relative_path, limit=MAX_SOURCE_BYTES):
        """Read a bounded regular UTF-8 file via directory descriptors."""
        if type(limit) is not int or not 1 <= limit <= MAX_FILE_BYTES:
            raise TutorError("Invalid source size limit.")
        path = PurePath(relative_path)
        if "\x00" in relative_path or path.is_absolute() or not path.parts or ".." in path.parts:
            raise TutorError("Select a relative path inside the enrolled folder.")
        if any(component.casefold() == ".git" for component in path.parts):
            raise TutorError("Git internals are outside the learning source reader.")
        directory = os.dup(self.descriptor)
        try:
            for component in path.parts[:-1]:
                child = os.open(component, DIRECTORY_FLAGS, dir_fd=directory)
                os.close(directory)
                directory = child
            file_descriptor = os.open(path.parts[-1], os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
            with os.fdopen(file_descriptor, "rb") as stream:
                info = os.fstat(stream.fileno())
                if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
                    raise TutorError("Select a regular text file without hard links.")
                data = stream.read(limit + 1)
            if len(data) > limit:
                raise TutorError("This file exceeds the source limit. Select a smaller source.")
            return data.decode("utf-8")
        except (OSError, UnicodeError) as error:
            raise TutorError("Cannot read the selected UTF-8 file without following links.") from error
        finally:
            os.close(directory)

    def list_dir(self, relative_path=""):
        """List direct child names of a pinned directory without following symlinks."""
        parts = ()
        if relative_path:
            path = PurePath(relative_path)
            if "\x00" in relative_path or path.is_absolute() or ".." in path.parts:
                raise TutorError("Select a relative directory inside the enrolled folder.")
            if any(component.casefold() == ".git" for component in path.parts):
                raise TutorError("Git internals are outside the learning source reader.")
            parts = path.parts
        directory = os.dup(self.descriptor)
        try:
            for component in parts:
                child = os.open(component, DIRECTORY_FLAGS, dir_fd=directory)
                os.close(directory)
                directory = child
            names = [name for name in os.listdir(directory) if name.casefold() != ".git" and not name.startswith(".")]
            return sorted(names)
        except OSError:
            return []
        finally:
            os.close(directory)


def _physical_lines(content):
    """Split on physical LF/CRLF lines, matching references.excerpt()."""
    normalized = content.replace("\r\n", "\n")
    if normalized.endswith("\n"):
        normalized = normalized[:-1]
    return normalized.split("\n") if normalized else []


def discover_bootstrap_files(reader, mode, max_files=6, budget_bytes=32 * 1024):
    """Find key docs/maps (learn-repo) or starter specs (learn) within a strict serialized JSON budget."""
    candidates = []
    notes = []
    if max_files <= 0 or budget_bytes < 512:
        return [], ["Source context is full. Remove a source (:drop) before running :bootstrap."]
    root_names = set(reader.list_dir())
    if "study_docs" in root_names and "00-brief.agentk.md" in reader.list_dir("study_docs"):
        candidates.append("study_docs/00-brief.agentk.md")
    if mode == "learn-repo":
        for name in ("AGENTS.md", "DECISIONS.agentk.md", "README.md"):
            if name in root_names:
                candidates.append(name)
        if "learning_docs" in root_names:
            ld_names = reader.list_dir("learning_docs")
            for name in ld_names:
                if name.endswith(".md"):
                    candidates.append(f"learning_docs/{name}")
            if "architecture" in ld_names:
                for name in reader.list_dir("learning_docs/architecture"):
                    if name.endswith(".md"):
                        candidates.append(f"learning_docs/architecture/{name}")
            if "orca" in ld_names and "index.html" in reader.list_dir("learning_docs/orca"):
                notes.append("Found Orca interactive visual at learning_docs/orca/index.html (open in your browser alongside chat).")
        elif "docs" in root_names:
            for name in reader.list_dir("docs"):
                if name.endswith(".md"):
                    candidates.append(f"docs/{name}")
    else:
        for name in ("README.md", "AGENTS.md", "Cargo.toml", "CMakeLists.txt", "Makefile", "pyproject.toml", "package.json"):
            if name in root_names:
                candidates.append(name)
    selected = []
    used_json = 0
    for rel in candidates:
        if len(selected) >= max_files:
            notes.append(f"Skipped remaining docs (cap {max_files} files); use :read PATH to inspect more.")
            break
        try:
            content = reader.read(rel, limit=MAX_FILE_BYTES)
        except TutorError:
            continue
        lines = _physical_lines(content)
        if not lines or not content.strip():
            continue
        overhead = 320 + len(rel.encode("utf-8"))
        if used_json + overhead + 64 > budget_bytes:
            notes.append(f"Context budget reached; use :read {rel} later if needed.")
            break
        kept = []
        raw_size = 0
        json_size = overhead
        for line_no, line in enumerate(lines, start=1):
            raw_delta = len(line.encode("utf-8")) + (1 if kept else 0)
            json_delta = len(json.dumps(f"{line_no}: {line}", ensure_ascii=False).encode("utf-8")) + 2
            if raw_size + raw_delta > MAX_SOURCE_BYTES - 512 or used_json + json_size + json_delta > budget_bytes:
                break
            kept.append(line)
            raw_size += raw_delta
            json_size += json_delta
        if not kept or not "\n".join(kept).strip():
            continue
        selected.append((rel, content, 1, len(kept)))
        used_json += json_size
    return selected, notes
