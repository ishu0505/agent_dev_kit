"""Bounded real-store interleavings verify evidence and concept-graph compare-and-swap."""

import itertools
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from tutor.enrollment import Registry
from tutor.evidence import EvidenceConflict, EvidenceError, EvidenceStore, build_event
from tutor.graph import ConceptGraphStore, GraphConflict, GraphError

ACTIONS = ("load-a", "load-b", "write-a", "write-b")


class EvidenceAndGraphTraces(unittest.TestCase):
    def test_all_four_step_two_session_evidence_interleavings(self):
        for trace in itertools.product(ACTIONS, repeat=4):
            with self.subTest(trace=trace), tempfile.TemporaryDirectory() as folder:
                base = Path(folder).resolve()
                root = base / "project"
                root.mkdir()
                registry = Registry(base / "state")
                entry = registry.enroll(root, "learn")
                stores = {name: EvidenceStore(registry, entry) for name in ("a", "b")}
                observed = {"a": None, "b": None}
                revision = 0
                expected_prompts = []
                for index, action in enumerate(trace):
                    command, name = action.split("-")
                    store = stores[name]
                    if command == "load":
                        loaded = store.load()
                        self.assertEqual([item["prompt"] for item in loaded], expected_prompts)
                        observed[name] = revision
                    elif observed[name] != revision:
                        err_type = EvidenceError if observed[name] is None else EvidenceConflict
                        with self.assertRaises(err_type):
                            store.append(build_event("mcq", "correct", f"Q{index}"))
                    else:
                        store.append(build_event("mcq", "correct", f"Q{index}"))
                        revision += 1
                        observed[name] = revision
                        expected_prompts.append(f"Q{index}")
                    persisted = EvidenceStore(registry, entry).load()
                    self.assertEqual([item["prompt"] for item in persisted], expected_prompts)

    def test_all_four_step_two_session_graph_interleavings(self):
        for trace in itertools.product(ACTIONS, repeat=4):
            with self.subTest(trace=trace), tempfile.TemporaryDirectory() as folder:
                base = Path(folder).resolve()
                root_a = base / "project-a"
                root_b = base / "project-b"
                root_a.mkdir()
                root_b.mkdir()
                registry = Registry(base / "state")
                entries = {
                    "a": registry.enroll(root_a, "learn"),
                    "b": registry.enroll(root_b, "learn-repo"),
                }
                stores = {name: ConceptGraphStore(registry) for name in ("a", "b")}
                observed = {"a": None, "b": None}
                revision = 0
                expected_first_name = None
                expected_provs = []
                for index, action in enumerate(trace):
                    command, name = action.split("-")
                    store = stores[name]
                    proposal = [{"id": "shared-concept", "name": f"Name {index}", "statement": f"Stmt {index}"}]
                    if command == "load":
                        loaded = store.load()
                        if expected_first_name is None:
                            self.assertEqual(loaded["concepts"], {})
                        else:
                            self.assertEqual(loaded["concepts"]["shared-concept"]["name"], expected_first_name)
                        observed[name] = revision
                    elif observed[name] != revision:
                        err_type = GraphError if observed[name] is None else GraphConflict
                        with self.assertRaises(err_type):
                            store.merge(proposal, [], entries[name])
                    else:
                        store.merge(proposal, [], entries[name])
                        revision += 1
                        observed[name] = revision
                        if expected_first_name is None:
                            expected_first_name = f"Name {index}"
                        prov = (entries[name].identifier, entries[name].mode)
                        if prov not in expected_provs:
                            expected_provs.append(prov)
                    persisted = ConceptGraphStore(registry).load()
                    if expected_first_name is None:
                        self.assertEqual(persisted["concepts"], {})
                    else:
                        node = persisted["concepts"]["shared-concept"]
                        self.assertEqual(node["name"], expected_first_name)
                        self.assertEqual([(p["enrollment_id"], p["mode"]) for p in node["provenance"]], expected_provs)


if __name__ == "__main__":
    unittest.main()
