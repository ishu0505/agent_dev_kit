"""Bounded real-store interleavings verify checkpoint compare-and-swap."""

import itertools
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from tutor.checkpoint import CheckpointStore
from tutor.enrollment import Registry, TutorError

ACTIONS = ("load-a", "load-b", "save-a", "save-b")


class Payload:
    def __init__(self, value):
        self.value = value

    def record(self):
        return {"value": self.value}


class CheckpointTraces(unittest.TestCase):
    def test_all_four_step_two_session_checkpoint_interleavings(self):
        for trace in itertools.product(ACTIONS, repeat=4):
            with self.subTest(trace=trace), tempfile.TemporaryDirectory() as folder:
                base = Path(folder).resolve()
                root = base / "project"
                root.mkdir()
                registry = Registry(base / "state")
                entry = registry.enroll(root, "learn")
                stores = {name: CheckpointStore(registry, entry) for name in ("a", "b")}
                observed = {"a": None, "b": None}
                revision = 0
                expected = None
                for index, action in enumerate(trace):
                    command, name = action.split("-")
                    store = stores[name]
                    if command == "load":
                        self.assertEqual(store.load(), expected)
                        observed[name] = revision
                    elif observed[name] != revision:
                        with self.assertRaises(TutorError):
                            store.save(Payload(index))
                    else:
                        store.save(Payload(index))
                        revision += 1
                        observed[name] = revision
                        expected = {"value": index}
                    self.assertEqual(CheckpointStore(registry, entry).load(), expected)


if __name__ == "__main__":
    unittest.main()
