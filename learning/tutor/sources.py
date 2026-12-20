"""Bounded, explicitly selected read-only source access."""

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
