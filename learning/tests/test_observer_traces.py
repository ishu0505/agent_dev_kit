"""Bounded real-store interleavings verify observation inbox compare-and-swap."""

import itertools
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from tutor.enrollment import Registry
from tutor.observer import ObservationConflict, ObservationError, ObservationStore, build_observation

ACTIONS = ("load-a", "load-b", "push-a", "push-b")


class ObservationTraces(unittest.TestCase):
    def test_all_four_step_two_session_observation_interleavings(self):
        for trace in itertools.product(ACTIONS, repeat=4):
            with self.subTest(trace=trace), tempfile.TemporaryDirectory() as folder:
                base = Path(folder).resolve()
                root = base / "project"
                root.mkdir()
                registry = Registry(base / "state")
                entry = registry.enroll(root, "learn")
                stores = {name: ObservationStore(registry, entry) for name in ("a", "b")}
                observed = {"a": None, "b": None}
                revision = 0
                expected_labels = []
                for index, action in enumerate(trace):
                    command, name = action.split("-")
                    store = stores[name]
                    if command == "load":
                        loaded = store.load()
                        self.assertEqual([item["label"] for item in loaded], expected_labels)
                        observed[name] = revision
                    elif observed[name] != revision:
                        err_type = ObservationError if observed[name] is None else ObservationConflict
                        with self.assertRaises(err_type):
                            store.push(build_observation("terminal", f"run-{index}", f"output {index}"))
                    else:
                        store.push(build_observation("terminal", f"run-{index}", f"output {index}"))
                        revision += 1
                        observed[name] = revision
                        expected_labels.append(f"run-{index}")
                    persisted = ObservationStore(registry, entry).load()
                    self.assertEqual([item["label"] for item in persisted], expected_labels)


if __name__ == "__main__":
    unittest.main()
