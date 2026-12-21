"""Exclusive per-enrollment file lock shared by terminal and web tutor sessions."""

import errno
import fcntl
import os
import re
import stat

from .enrollment_errors import TutorError

IDENTIFIER_RE = re.compile(r"^[0-9a-f]{32}$")


class SessionLock:
    """Acquire an exclusive non-blocking flock for one enrolled folder."""

    def __init__(self, registry, entry):
        if not isinstance(entry.identifier, str) or not IDENTIFIER_RE.fullmatch(entry.identifier):
            raise TutorError("Invalid enrollment identifier for session lock.")
        self.registry = registry
        self.entry = entry
        self.path = registry.directory / f"lock-{entry.identifier}.lock"
        self._fd = None

    def acquire(self):
        """Acquire the per-enrollment exclusive lock without blocking or following symlinks."""
        if self._fd is not None:
            return self
        directory = self.registry.directory
        if not directory.is_dir():
            raise TutorError("No learning enrollment exists. Enroll a folder first.")
        dir_info = directory.stat()
        if dir_info.st_uid != os.getuid() or dir_info.st_mode & 0o077:
            raise TutorError("The learning registry must be private to your user (mode 0700).")
        try:
            fd = os.open(
                self.path,
                os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK,
                0o600,
            )
        except OSError as error:
            if error.errno == errno.ELOOP:
                raise TutorError("The session lock file must not be a symlink.") from None
            raise TutorError("Could not open the private session lock file.") from None
        try:
            info = os.fstat(fd)
            if (
                not stat.S_ISREG(info.st_mode)
                or info.st_nlink != 1
                or info.st_uid != os.getuid()
                or info.st_mode & 0o077
            ):
                raise TutorError("The session lock must be a private regular file (mode 0600).")
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            os.close(fd)
            raise TutorError("Another tutor session (terminal or web) is already active for this folder.") from None
        except OSError as error:
            os.close(fd)
            if error.errno in (errno.EAGAIN, errno.EWOULDBLOCK, errno.EACCES):
                raise TutorError("Another tutor session (terminal or web) is already active for this folder.") from None
            raise TutorError("Could not lock the learning session.") from None
        except BaseException:
            os.close(fd)
            raise
        self._fd = fd
        return self

    def release(self):
        """Release the exclusive lock and close the descriptor."""
        fd = self._fd
        if fd is None:
            return
        self._fd = None
        try:
            fcntl.flock(fd, fcntl.LOCK_UN)
        finally:
            os.close(fd)

    def __enter__(self):
        return self.acquire()

    def __exit__(self, *_exc):
        self.release()
