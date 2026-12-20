"""Exhaustive, bounded admission traces against the real registry implementation."""

import itertools
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from tutor.enrollment import Registry, TutorError

OPERATIONS = ("enroll-learn", "enroll-repo", "switch-learn", "switch-repo", "remove", "launch")


def step(registry, root, command):
    """Exercise one real administrative or admission transition."""
    if command == "launch":
        return registry.resolve(root)
    if command == "remove":
        return registry.unenroll(root)
    mode = "learn-repo" if command.endswith("repo") else "learn"
    return registry.enroll(root, mode, replace=command.startswith("switch"))


def expected_transition(mode, command):
    """Reference specification: only explicit enrollment, switching or removal changes mode."""
    if command == "launch":
        return mode is not None, mode
    if command == "remove":
        if mode is None:
            return False, mode
        return True, None
    if command.startswith("switch") and mode is None:
        return False, mode
    if command.startswith("enroll") and mode is not None:
        return False, mode
    next_mode = "learn-repo" if command.endswith("repo") else "learn"
    return True, next_mode


class ModeTraceTests(unittest.TestCase):
    def test_all_four_step_admission_traces(self):
        for trace in itertools.product(OPERATIONS, repeat=4):
            with self.subTest(trace=trace), tempfile.TemporaryDirectory() as folder:
                base = Path(folder).resolve()
                root = base / "root"
                root.mkdir()
                registry = Registry(base / "registry")
                mode = None
                admitted = []
                for command in trace:
                    allowed, next_mode = expected_transition(mode, command)
                    try:
                        result = step(registry, root, command)
                    except TutorError:
                        self.assertFalse(allowed)
                    else:
                        self.assertTrue(allowed)
                        if command == "launch":
                            self.assertEqual(result.mode, mode)
                            admitted.append((result, mode))
                    mode = next_mode
                    if mode is None:
                        with self.assertRaises(TutorError):
                            registry.resolve(root)
                    else:
                        self.assertEqual(registry.resolve(root).mode, mode)
                    for session, pinned_mode in admitted:
                        self.assertEqual(session.mode, pinned_mode)


if __name__ == "__main__":
    unittest.main()
