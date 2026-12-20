"""Private, enrollment-scoped resumable workflow checkpoints."""

from .enrollment import MODES, TutorError
from .storage import read_json, write_json

MAX_CHECKPOINT = 512 * 1024


class CheckpointError(TutorError):
    """A checkpoint could not safely be persisted; stop the live session."""


class CheckpointConflict(CheckpointError):
    """Another admitted session advanced the saved checkpoint."""


class CheckpointStore:
    """Serialize checkpoint updates under the registry lock and compare revisions."""

    def __init__(self, registry, entry):
        if entry.mode not in MODES or len(entry.identifier) != 32 or any(char not in "0123456789abcdef" for char in entry.identifier):
            raise TutorError("Invalid checkpoint identity.")
        self.registry = registry
        self.path = registry.directory / f"session-{entry.identifier}-{entry.mode}.json"
        self.revision = None

    def _read(self):
        missing = object()
        data = read_json(self.path, MAX_CHECKPOINT, missing)
        if data is missing:
            return 0, None
        if not isinstance(data, dict) or set(data) != {"revision", "workflow"} or type(data["revision"]) is not int or data["revision"] < 1 or not isinstance(data["workflow"], dict):
            raise TutorError("The saved learning checkpoint is invalid.")
        return data["revision"], data["workflow"]

    def load(self):
        with self.registry._locked():
            self.revision, workflow = self._read()
            return workflow

    def assert_current(self):
        """Verify no other session advanced this checkpoint before committing companion stores."""
        if self.revision is None:
            raise CheckpointError("Load the learning checkpoint before saving it.")
        with self.registry._locked():
            current, _ = self._read()
            if current != self.revision:
                raise CheckpointConflict("Another session saved this workflow. Exit and resume to avoid losing progress.")

    def save(self, workflow):
        if self.revision is None:
            raise CheckpointError("Load the learning checkpoint before saving it.")
        try:
            with self.registry._locked():
                current, _ = self._read()
                if current != self.revision:
                    raise CheckpointConflict("Another session saved this workflow. Exit and resume to avoid losing progress.")
                updated = current + 1
                write_json(self.path, {"revision": updated, "workflow": workflow.record()}, MAX_CHECKPOINT)
                self.revision = updated
        except CheckpointError:
            raise
        except (TutorError, OSError, ValueError) as error:
            raise CheckpointError("Could not safely save the learning checkpoint. Session stopped; resume the last saved state.") from error
