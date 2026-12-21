"""Human-confirmed beside-mode study notes in <repo-root>/study_docs/*.agentk.md."""

import os
import re
import stat
import uuid
from datetime import datetime, timezone
from pathlib import Path

from .enrollment_errors import TutorError

STUDY_DOCS_DIR = "study_docs"
NOTE_SUFFIX = ".agentk.md"
BRIEF_FILENAME = "00-brief.agentk.md"
EXCLUDE_ENTRY = "study_docs/"
MAX_TITLE_BYTES = 160
MAX_NOTE_BODY_BYTES = 16 * 1024
MAX_NOTE_FILE_BYTES = 256 * 1024
MAX_BRIEF_BYTES = 64 * 1024
MAX_GIT_META_BYTES = 4096
MAX_EXCLUDE_BYTES = 256 * 1024

SLUG_RE = re.compile(r"^[a-z0-9][a-z0-9-]{0,63}$")
URL_RE = re.compile(r"https://[^\s)\]>\"'`]+")
DIR_FLAGS = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW


def _has_forbidden_block(value):
    return (
        "```" in value
        or "~~~" in value
        or "*** Begin Patch" in value
        or "diff --git" in value
        or ("--- a/" in value and "+++ b/" in value)
    )


def _strip_control(value):
    return "".join(ch for ch in value if ch.isprintable() or ch in "\n\t")


def validate_note_slug(slug):
    """Validate a lowercase kebab-case study note slug with no path separators."""
    if not isinstance(slug, str) or not SLUG_RE.fullmatch(slug):
        raise ValueError("Invalid note slug")
    return slug


def validate_note_draft(raw):
    """Validate a tutor-proposed study note draft (slug, title, body)."""
    if not isinstance(raw, dict) or set(raw) != {"slug", "title", "body"}:
        raise ValueError("Invalid note draft fields")
    slug = validate_note_slug(raw["slug"])
    raw_title = raw["title"]
    if not isinstance(raw_title, str) or _has_forbidden_block(raw_title):
        raise ValueError("Invalid note title")
    title = " ".join(_strip_control(raw_title).split())
    if not title or len(title.encode("utf-8")) > MAX_TITLE_BYTES:
        raise ValueError("Invalid note title")
    raw_body = raw["body"]
    if not isinstance(raw_body, str) or _has_forbidden_block(raw_body):
        raise ValueError("Invalid note body")
    body = _strip_control(raw_body).strip()
    if not body or len(body.encode("utf-8")) > MAX_NOTE_BODY_BYTES:
        raise ValueError("Invalid note body")
    return {"slug": slug, "title": title, "body": body}


def _read_small_regular(path, limit):
    descriptor = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(descriptor, "rb") as stream:
        info = os.fstat(stream.fileno())
        if not stat.S_ISREG(info.st_mode):
            raise OSError("Not a regular file")
        data = stream.read(limit + 1)
    if len(data) > limit:
        raise OSError("File exceeds size limit")
    return data.decode("utf-8")


def _find_git_common_dir(repo_root):
    """Locate the git common directory for a repo or worktree without shelling out."""
    current = Path(repo_root).expanduser().resolve(strict=True)
    for ancestor in (current, *current.parents):
        dot_git = ancestor / ".git"
        try:
            info = os.lstat(dot_git)
        except FileNotFoundError:
            continue
        if stat.S_ISLNK(info.st_mode):
            return None
        if stat.S_ISDIR(info.st_mode):
            return dot_git
        if not stat.S_ISREG(info.st_mode):
            return None
        try:
            content = _read_small_regular(dot_git, MAX_GIT_META_BYTES).strip()
        except (OSError, UnicodeError):
            return None
        if not content.startswith("gitdir:"):
            return None
        target = content[len("gitdir:"):].strip()
        if not target:
            return None
        gitdir = (ancestor / target).resolve()
        if not gitdir.is_dir():
            return None
        commondir_file = gitdir / "commondir"
        try:
            common_info = os.lstat(commondir_file)
            if stat.S_ISREG(common_info.st_mode):
                rel_common = _read_small_regular(commondir_file, MAX_GIT_META_BYTES).strip()
                if rel_common:
                    resolved_common = (gitdir / rel_common).resolve()
                    if resolved_common.is_dir():
                        return resolved_common
        except (OSError, UnicodeError):
            pass
        return gitdir
    return None


def ensure_git_exclude(repo_root):
    """Idempotently append study_docs/ to .git/info/exclude; never touch .gitignore."""
    common_dir = _find_git_common_dir(repo_root)
    if common_dir is None:
        return False
    common_fd = os.open(common_dir, DIR_FLAGS)
    try:
        try:
            os.mkdir("info", 0o755, dir_fd=common_fd)
        except FileExistsError:
            pass
        info_fd = os.open("info", DIR_FLAGS, dir_fd=common_fd)
    except OSError:
        return False
    finally:
        os.close(common_fd)
    try:
        existing = ""
        try:
            read_fd = os.open("exclude", os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=info_fd)
            with os.fdopen(read_fd, "rb") as stream:
                stat_info = os.fstat(stream.fileno())
                if not stat.S_ISREG(stat_info.st_mode) or stat_info.st_nlink != 1:
                    raise TutorError("Git exclude file must be a regular file without hard links.")
                raw = stream.read(MAX_EXCLUDE_BYTES + 1)
            if len(raw) > MAX_EXCLUDE_BYTES:
                raise TutorError("Git exclude file exceeds size limit.")
            existing = raw.decode("utf-8", errors="replace")
        except FileNotFoundError:
            existing = ""
        except OSError as error:
            raise TutorError("Refusing to follow a symlink or non-regular git exclude file.") from error
        for line in existing.splitlines():
            if line.strip() in (EXCLUDE_ENTRY, f"/{EXCLUDE_ENTRY}", STUDY_DOCS_DIR):
                return False
        addition = ("\n" if existing and not existing.endswith("\n") else "") + EXCLUDE_ENTRY + "\n"
        write_fd = os.open("exclude", os.O_WRONLY | os.O_APPEND | os.O_CREAT | os.O_NOFOLLOW, 0o644, dir_fd=info_fd)
        with os.fdopen(write_fd, "wb") as stream:
            stat_info = os.fstat(stream.fileno())
            if not stat.S_ISREG(stat_info.st_mode) or stat_info.st_nlink != 1:
                raise TutorError("Git exclude file must be a regular file without hard links.")
            stream.write(addition.encode("utf-8"))
            stream.flush()
            os.fsync(stream.fileno())
        return True
    finally:
        os.close(info_fd)


def save_study_note(repo_root, slug, title, body, replace=False):
    """Safely create, append to, or replace <repo_root>/study_docs/<slug>.agentk.md."""
    try:
        draft = validate_note_draft({"slug": slug, "title": title, "body": body})
    except ValueError as error:
        raise TutorError(f"Cannot save study note: {error}.") from None
    root = Path(repo_root).expanduser().resolve(strict=True)
    ensure_git_exclude(root)
    filename = f"{draft['slug']}{NOTE_SUFFIX}"
    try:
        root_fd = os.open(root, DIR_FLAGS)
    except OSError as error:
        raise TutorError("Cannot open repository root directory safely.") from error
    try:
        try:
            os.mkdir(STUDY_DOCS_DIR, 0o755, dir_fd=root_fd)
        except FileExistsError:
            pass
        try:
            docs_fd = os.open(STUDY_DOCS_DIR, DIR_FLAGS, dir_fd=root_fd)
        except OSError as error:
            raise TutorError("Refusing to write study notes: study_docs is a symlink or not a directory.") from error
    finally:
        os.close(root_fd)
    try:
        existing = None
        try:
            read_fd = os.open(filename, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=docs_fd)
            with os.fdopen(read_fd, "rb") as stream:
                stat_info = os.fstat(stream.fileno())
                if not stat.S_ISREG(stat_info.st_mode) or stat_info.st_nlink != 1:
                    raise TutorError("Refusing to write to a symlink, directory, or hard-linked study note.")
                raw = stream.read(MAX_NOTE_FILE_BYTES + 1)
            if len(raw) > MAX_NOTE_FILE_BYTES:
                raise TutorError("Existing study note exceeds the maximum size limit.")
            existing = raw.decode("utf-8")
        except FileNotFoundError:
            existing = None
        except (OSError, UnicodeError) as error:
            raise TutorError("Refusing to write to a symlink or unreadable study note.") from error
        if replace or not (existing and existing.strip()):
            new_content = f"# {draft['title']}\n\n{draft['body']}\n"
            action = "replaced" if (replace and existing is not None) else "created"
        else:
            today = datetime.now(timezone.utc).strftime("%Y-%m-%d")
            prefix = existing if existing.endswith("\n") else existing + "\n"
            new_content = f"{prefix}\n## {draft['title']} ({today})\n\n{draft['body']}\n"
            action = "appended"
        encoded = new_content.encode("utf-8")
        if len(encoded) > MAX_NOTE_FILE_BYTES:
            raise TutorError("Study note would exceed the maximum size limit.")
        tmp_name = f".{draft['slug']}.{uuid.uuid4().hex[:12]}.tmp"
        try:
            tmp_fd = os.open(tmp_name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o644, dir_fd=docs_fd)
        except OSError as error:
            raise TutorError("Cannot create temporary study note file safely.") from error
        try:
            with os.fdopen(tmp_fd, "wb") as stream:
                stream.write(encoded)
                stream.flush()
                os.fsync(stream.fileno())
            os.replace(tmp_name, filename, src_dir_fd=docs_fd, dst_dir_fd=docs_fd)
        except OSError as error:
            try:
                os.unlink(tmp_name, dir_fd=docs_fd)
            except OSError:
                pass
            raise TutorError("Cannot safely write study note.") from error
        except BaseException:
            try:
                os.unlink(tmp_name, dir_fd=docs_fd)
            except OSError:
                pass
            raise
        return {"path": f"{STUDY_DOCS_DIR}/{filename}", "action": action, "bytes": len(encoded)}
    finally:
        os.close(docs_fd)


def load_brief(repo_root):
    """Safely read <repo_root>/study_docs/00-brief.agentk.md without following symlinks."""
    root = Path(repo_root).expanduser().resolve(strict=True)
    try:
        root_fd = os.open(root, DIR_FLAGS)
    except OSError as error:
        raise TutorError("Cannot open repository root directory safely.") from error
    try:
        try:
            docs_fd = os.open(STUDY_DOCS_DIR, DIR_FLAGS, dir_fd=root_fd)
        except FileNotFoundError:
            raise TutorError(f"No {STUDY_DOCS_DIR}/{BRIEF_FILENAME} found.") from None
        except OSError as error:
            raise TutorError("Cannot safely open study_docs directory.") from error
    finally:
        os.close(root_fd)
    try:
        try:
            brief_fd = os.open(BRIEF_FILENAME, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=docs_fd)
        except FileNotFoundError:
            raise TutorError(f"No {STUDY_DOCS_DIR}/{BRIEF_FILENAME} found.") from None
        except OSError as error:
            raise TutorError(f"Cannot safely read {STUDY_DOCS_DIR}/{BRIEF_FILENAME} without following links.") from error
        with os.fdopen(brief_fd, "rb") as stream:
            stat_info = os.fstat(stream.fileno())
            if not stat.S_ISREG(stat_info.st_mode) or stat_info.st_nlink != 1:
                raise TutorError(f"{STUDY_DOCS_DIR}/{BRIEF_FILENAME} must be a regular file without hard links.")
            raw = stream.read(MAX_BRIEF_BYTES + 1)
        if len(raw) > MAX_BRIEF_BYTES:
            raise TutorError(f"{STUDY_DOCS_DIR}/{BRIEF_FILENAME} exceeds the brief size limit.")
        try:
            text = raw.decode("utf-8")
        except UnicodeError as error:
            raise TutorError(f"{STUDY_DOCS_DIR}/{BRIEF_FILENAME} must be valid UTF-8 text.") from error
        if not text.strip():
            raise TutorError(f"{STUDY_DOCS_DIR}/{BRIEF_FILENAME} is empty.")
        return text
    finally:
        os.close(docs_fd)


def extract_brief_urls(text):
    """Extract deduplicated HTTPS URLs from '## Reference URLs', or whole brief if absent."""
    if not isinstance(text, str):
        return []
    has_section = False
    in_section = False
    found = []
    for raw_line in text.splitlines():
        stripped = raw_line.strip()
        if re.match(r"^##\s+Reference\s+URLs\s*$", stripped, re.IGNORECASE):
            has_section = True
            in_section = True
            continue
        if in_section and stripped.startswith("## "):
            break
        if not in_section:
            continue
        for match in URL_RE.findall(stripped):
            cleaned = match.rstrip(".,;:!?")
            if cleaned:
                found.append(cleaned)
    if not has_section:
        for match in URL_RE.findall(text):
            cleaned = match.rstrip(".,;:!?")
            if cleaned:
                found.append(cleaned)
    return list(dict.fromkeys(found))


def list_study_notes(repo_root):
    """List regular *.agentk.md filenames in <repo_root>/study_docs/, ignoring symlinks."""
    root = Path(repo_root).expanduser().resolve(strict=True)
    try:
        root_fd = os.open(root, DIR_FLAGS)
    except OSError:
        return []
    try:
        try:
            docs_fd = os.open(STUDY_DOCS_DIR, DIR_FLAGS, dir_fd=root_fd)
        except OSError:
            return []
    finally:
        os.close(root_fd)
    try:
        notes = []
        for name in os.listdir(docs_fd):
            if not name.endswith(NOTE_SUFFIX) or name.startswith("."):
                continue
            try:
                info = os.lstat(name, dir_fd=docs_fd)
            except OSError:
                continue
            if stat.S_ISREG(info.st_mode):
                notes.append(name)
        return sorted(notes)
    finally:
        os.close(docs_fd)
