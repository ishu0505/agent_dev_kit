"""Bounded private JSON reads and atomic writes shared by tutor state stores."""

import json
import os
import stat
import tempfile
from pathlib import Path

from .enrollment_errors import TutorError


def _reject_constant(value):
    raise ValueError(f"Non-JSON constant: {value}")


def read_json(path, limit, default):
    """Read a regular JSON file without following a symlink."""
    try:
        descriptor = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except FileNotFoundError:
        return default
    with os.fdopen(descriptor, "rb") as stream:
        info = os.fstat(stream.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
            raise TutorError("Learning state must be a regular file without hard links.")
        data = stream.read(limit + 1)
    if len(data) > limit:
        raise TutorError("Learning state exceeds its size limit. Inspect it manually.")
    try:
        return json.loads(data, parse_constant=_reject_constant)
    except (ValueError, UnicodeError) as error:
        raise TutorError("Learning state is invalid. Inspect it before launching.") from error


def write_json(path, value, limit):
    """Atomically replace private state after a size-bounded write."""
    data = json.dumps(value, ensure_ascii=True, indent=2).encode("utf-8")
    if len(data) > limit:
        raise TutorError("Learning state would exceed its size limit.")
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as stream:
        pending = Path(stream.name)
        try:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        except BaseException:
            pending.unlink()
            raise
    try:
        os.replace(pending, path)
    finally:
        if pending.exists():
            pending.unlink()
