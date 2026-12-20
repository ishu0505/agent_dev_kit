"""Tests for traceable learning evidence, personal concept graph, export and deletion."""

import io
import json
import os
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from tutor import cli
from tutor.checkpoint import CheckpointStore
from tutor.data_ops import delete_concept_graph, delete_enrollment_data, delete_orphaned_data, export_learning_data
from tutor.enrollment import Registry, TutorError
from tutor.evidence import (
    EvidenceStore,
    MAX_MEMORY_BYTES,
    build_event,
    check_freshness,
    derive_mastery,
    memory_summary,
)
from tutor.graph import ConceptGraphStore, GraphError, search_graph
from tutor.sources import SourceReader
from tutor.storage import read_json
from tutor.workflow import Workflow


class ScriptedProvider:
    def __init__(self, replies):
        self.name = "fake"
        self.replies = list(replies)
        self.calls = []

    def reply(self, system, messages):
        self.calls.append((system, messages))
        return self.replies.pop(0)


class EvidenceAndGraphTests(unittest.TestCase):
    def _setup_registry(self, base):
        project_a = base / "dns-project"
        project_b = base / "worker-repo"
        project_a.mkdir()
        project_b.mkdir()
        (project_a / "parser.rs").write_text("fn parse_header() {}\n", encoding="utf-8")
        (project_b / "worker.py").write_text("MAX_RETRIES = 3\n", encoding="utf-8")
        registry = Registry(base / "state")
        entry_a = registry.enroll(project_a, "learn")
        entry_b = registry.enroll(project_b, "learn-repo")
        return registry, entry_a, entry_b, project_a, project_b

    def test_mcq_recall_confidence_misconceptions_and_mastery_derivation(self):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder).resolve()
            registry, entry_a, _, project_a, _ = self._setup_registry(base)
            ev_store = EvidenceStore(registry, entry_a)
            gr_store = ConceptGraphStore(registry)
            provider = ScriptedProvider([
                json.dumps({
                    "kind": "plan",
                    "text": "Start with UDP sockets and byte order.",
                    "milestones": ["Parse DNS header"],
                    "concepts": [
                        {"id": "byte-order", "name": "Network Byte Order", "statement": "DNS uses big-endian multi-byte integers."},
                        {"id": "dns-header", "name": "DNS Header", "statement": "Fixed 12-byte header precedes questions."},
                    ],
                    "chains": [{"premises": ["byte-order"], "conclusion": "dns-header", "relation": "requires"}],
                }),
                json.dumps({
                    "kind": "mcq",
                    "text": "Which byte order does DNS use?",
                    "choices": ["Big-endian", "Little-endian"],
                    "answer_index": 0,
                    "evidence": {"concept_ids": ["byte-order"]},
                }),
                json.dumps({
                    "kind": "feedback",
                    "text": "Let's revisit endianness.",
                    "evidence": {
                        "concept_ids": ["byte-order"],
                        "misconceptions": ["Confused host x86 order with network order"],
                        "note": "Needs tracing example.",
                    },
                }),
                json.dumps({
                    "kind": "recall",
                    "text": "Explain big-endian in your own words.",
                    "evidence": {"concept_ids": ["byte-order"]},
                }),
                json.dumps({
                    "kind": "feedback",
                    "text": "Good explanation with the MSB first.",
                    "evidence": {"concept_ids": ["byte-order"], "note": "Clear explanation."},
                }),
                json.dumps({
                    "kind": "recall",
                    "text": "Trace how 0x1234 is serialized.",
                    "evidence": {"concept_ids": ["byte-order"]},
                }),
                json.dumps({
                    "kind": "feedback",
                    "text": "Correct byte sequence.",
                    "evidence": {"concept_ids": ["byte-order"], "note": "Accurate trace."},
                }),
            ])
            wf = Workflow(entry_a, provider, evidence_store=ev_store, graph_store=gr_store)
            with SourceReader(entry_a) as reader:
                wf.load_memory(reader)
                wf.ask("Build a DNS server")
                wf.attach_many([("local", "parser.rs", reader.read("parser.rs"), 1, 1)])
                mcq = wf.ask("Quiz me on byte order")
                wrong_choice = 1 if mcq.answer_index == 1 else 2
                wf.ask(f"{wrong_choice} 80%")
                mastery = derive_mastery(wf.events)
                self.assertEqual(mastery["byte-order"]["status"], "gap")
                self.assertEqual(mastery["byte-order"]["last_confidence"], 80)
                self.assertEqual(mastery["byte-order"]["open_misconceptions"], ["Confused host x86 order with network order"])
                # Recall answer containing backticks (learner text) is accepted safely.
                wf.ask("Ask me a recall question")
                wf.ask("In `big-endian`, the most significant byte comes first.")
                wf.record_confidence(70)
                mastery = derive_mastery(wf.events)
                self.assertEqual(mastery["byte-order"]["status"], "emerging")
                self.assertEqual(mastery["byte-order"]["last_confidence"], 70)
                self.assertEqual(mastery["byte-order"]["open_misconceptions"], [])
                # Second fresh positive recall moves to demonstrated.
                wf.ask("One more trace")
                wf.ask("0x12 then 0x34")
                mastery = derive_mastery(wf.events)
                self.assertEqual(mastery["byte-order"]["status"], "demonstrated")
                # Milestone completion does not fabricate mastery for unassessed concepts.
                wf.advance()
                self.assertNotIn("dns-header", derive_mastery(wf.events))
                # Editing the local file marks evidence tied to it stale without deleting history.
                (project_a / "parser.rs").write_text("fn parse_header_v2() {}\n", encoding="utf-8")
                wf.revalidate(reader)
                self.assertTrue(wf.stale_event_ids)
                self.assertEqual(derive_mastery(wf.events, wf.stale_event_ids)["byte-order"]["status"], "stale")
                self.assertEqual(len(EvidenceStore(registry, entry_a).load()), 4)

    def test_cross_project_concept_graph_first_identity_merge_and_search(self):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder).resolve()
            registry, entry_a, entry_b, _, _ = self._setup_registry(base)
            graph_store = ConceptGraphStore(registry)
            graph_store.load()
            graph_store.merge(
                [
                    {"id": "idempotency", "name": "Idempotency", "statement": "Repeating an operation yields the same state."},
                    {"id": "retries", "name": "Retries", "statement": "Re-sending failed requests after backoff."},
                ],
                [{"premises": ["idempotency"], "conclusion": "retries", "relation": "requires"}],
                entry_a,
            )
            # Second repo asserts same concept ID with new phrasing; first identity wins, phrasing becomes alias.
            graph_store.merge(
                [
                    {"id": "idempotency", "name": "Ignored Rename", "statement": "Safe to execute more than once.", "aliases": ["at-least-once safe"]},
                ],
                [{"premises": ["idempotency"], "conclusion": "retries", "relation": "requires"}],
                entry_b,
            )
            loaded = ConceptGraphStore(registry).load()
            node = loaded["concepts"]["idempotency"]
            self.assertEqual(node["name"], "Idempotency")
            self.assertEqual(node["statement"], "Repeating an operation yields the same state.")
            self.assertEqual(node["aliases"], ["Safe to execute more than once.", "at-least-once safe"])
            self.assertEqual(len(node["provenance"]), 2)
            self.assertEqual(len(loaded["chains"]), 1)
            self.assertEqual(len(loaded["chains"][0]["provenance"]), 2)
            # Missing chain endpoint is rejected without mutating graph.
            with self.assertRaises(GraphError):
                graph_store.merge([], [{"premises": ["missing"], "conclusion": "retries", "relation": "implies"}], entry_b)
            matched, chains = search_graph(loaded, "*once*")
            self.assertEqual([n["id"] for n in matched], ["idempotency"])
            self.assertEqual(len(chains), 1)

    def test_memory_summary_budget_and_nan_rejection(self):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder).resolve()
            bad_json = base / "bad.json"
            bad_json.write_text('{"value": NaN}', encoding="utf-8")
            with self.assertRaises(TutorError):
                read_json(bad_json, 4096, None)
            events = [
                build_event("mcq", "incorrect", f"Q{i}", misconceptions=[f"gap {i}"], concept_ids=[f"c-{i}"])
                for i in range(15)
            ]
            graph = {
                "concepts": {f"c-{i}": {"id": f"c-{i}", "name": f"Concept {i}" * 10} for i in range(40)},
                "chains": [],
            }
            summary = memory_summary(events, set(), graph, budget=600)
            self.assertLessEqual(len(json.dumps(summary, ensure_ascii=False).encode("utf-8")), 600)
            self.assertLessEqual(len(json.dumps(memory_summary(events, set(), graph), ensure_ascii=False).encode("utf-8")), MAX_MEMORY_BYTES)

    def test_export_redacts_pending_answer_and_enforces_path_safety_and_deletion(self):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder).resolve()
            registry, entry_a, _, project_a, _ = self._setup_registry(base)
            ev_store = EvidenceStore(registry, entry_a)
            ev_store.load()
            ev_store.append(build_event("mcq", "correct", "Header size?", "12 bytes", confidence=90, concept_ids=["dns-header"]))
            cp_store = CheckpointStore(registry, entry_a)
            cp_store.load()
            provider = ScriptedProvider([
                json.dumps({"kind": "mcq", "text": "Header size?", "choices": ["12", "20"], "answer_index": 0}),
            ])
            wf = Workflow(entry_a, provider)
            wf.ask("Build DNS")
            cp_store.save(wf)
            # Reject export inside enrolled folder or state directory.
            with self.assertRaises(TutorError):
                export_learning_data(registry, project_a / "dump.json")
            with self.assertRaises(TutorError):
                export_learning_data(registry, registry.directory / "dump.json")
            out = base / "backup.json"
            written = export_learning_data(registry, out, entry=entry_a)
            exported = json.loads(written.read_text(encoding="utf-8"))
            pending = exported["enrollments"][0]["records"]["learn"]["workflow"]["pending"]
            self.assertNotIn("answer_index", pending)
            self.assertEqual(len(exported["enrollments"][0]["records"]["learn"]["evidence"]), 1)
            # Refuses to overwrite existing file or follow symlink.
            with self.assertRaises(TutorError):
                export_learning_data(registry, out)
            link = base / "link.json"
            link.symlink_to(base / "nonexistent.json")
            with self.assertRaises(TutorError):
                export_learning_data(registry, link)
            # Delete enrollment data and concept graph cleanly.
            removed = delete_enrollment_data(registry, entry_a)
            self.assertEqual(removed, 2)
            self.assertEqual(EvidenceStore(registry, entry_a).load(), [])
            delete_concept_graph(registry)
            self.assertEqual(ConceptGraphStore(registry).load(), {"concepts": {}, "chains": []})

    def test_cli_state_dir_evidence_graph_export_and_purge(self):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder).resolve()
            project = base / "repo"
            project.mkdir()
            (project / "app.py").write_text("x = 1\n", encoding="utf-8")
            custom_state = base / "custom-central-state"
            out_file = base / "export.json"
            with (
                mock.patch("sys.stdin.isatty", return_value=True),
                mock.patch("sys.stdout.isatty", return_value=True),
            ):
                with mock.patch("builtins.input", side_effect=["YES"]):
                    self.assertEqual(cli.run(["--state-dir", str(custom_state), "enroll", "learn-repo", str(project)]), 0)
                buf = io.StringIO()
                buf.isatty = lambda: True
                with redirect_stdout(buf):
                    self.assertEqual(cli.run(["--state-dir", str(custom_state), "evidence", str(project)]), 0)
                self.assertIn("No learning evidence recorded yet.", buf.getvalue())
                buf = io.StringIO()
                buf.isatty = lambda: True
                with redirect_stdout(buf):
                    self.assertEqual(cli.run(["--state-dir", str(custom_state), "graph"]), 0)
                self.assertIn("No concepts found", buf.getvalue())
                with mock.patch("builtins.input", side_effect=["YES"]):
                    self.assertEqual(cli.run(["--state-dir", str(custom_state), "export", "--out", str(out_file)]), 0)
                self.assertTrue(out_file.exists())
                # Env var AGENT_KIT_LEARNING_DIR works identically.
                with mock.patch.dict(os.environ, {"AGENT_KIT_LEARNING_DIR": str(custom_state)}):
                    with mock.patch("builtins.input", side_effect=["YES", "YES"]):
                        self.assertEqual(cli.run(["unenroll", "--purge", str(project)]), 0)
                # Enrolled project folder itself remains completely untouched.
                self.assertEqual(sorted(p.name for p in project.iterdir()), ["app.py"])

    def test_interrogate_regressions_bounds_rollback_orphans_corrupt_export_and_recall(self):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder).resolve()
            registry, entry_a, entry_b, project_a, project_b = self._setup_registry(base)
            ev_store = EvidenceStore(registry, entry_a)
            gr_store = ConceptGraphStore(registry)
            long_q = "Explain DNS " + ("x" * 1200)
            long_url = "https://example.com/" + ("a" * 600)
            provider = ScriptedProvider([
                # 1. Unknown concept chain rejected cleanly with rollback.
                json.dumps({
                    "kind": "explain",
                    "text": "Bad chain",
                    "chains": [{"premises": ["ghost"], "conclusion": "phantom", "relation": "implies"}],
                }),
                # 2. Plan + long MCQ prompt (>1024 bytes) with 5 concept IDs.
                json.dumps({"kind": "plan", "text": "Plan", "milestones": ["Step 1"]}),
                json.dumps({
                    "kind": "mcq",
                    "text": long_q,
                    "choices": ["A", "B"],
                    "answer_index": 0,
                    "evidence": {"concept_ids": ["c1", "c2", "c3", "c4", "c5"]},
                }),
                # 3. Skip feedback with 4 more concept IDs (total 9 -> capped to 8).
                json.dumps({
                    "kind": "feedback",
                    "text": "Skipped",
                    "evidence": {"concept_ids": ["c6", "c7", "c8", "c9"], "note": "Revisit"},
                }),
                # 4. Recall followed by attach_many + record_submission=False must NOT create fake recall event.
                json.dumps({"kind": "recall", "text": "Explain retries?", "evidence": {"concept_ids": ["retries"]}}),
                json.dumps({"kind": "explain", "text": "Source context", "citations": [{"source": "S2", "line": 1}]}),
                # 5. Unevaluated recall (no note, no misconceptions) stays emerging, never demonstrated.
                json.dumps({"kind": "recall", "text": "Recall 1?", "evidence": {"concept_ids": ["retries"]}}),
                json.dumps({"kind": "feedback", "text": "Okay."}),
                json.dumps({"kind": "recall", "text": "Recall 2?", "evidence": {"concept_ids": ["retries"]}}),
                json.dumps({"kind": "feedback", "text": "Noted."}),
            ])
            wf = Workflow(entry_a, provider, evidence_store=ev_store, graph_store=gr_store)
            wf.load_memory()
            # Unknown chain raises recoverable TutorError (not GraphError) and rolls back goal/history.
            with self.assertRaises(TutorError) as ctx:
                wf.ask("Learn DNS")
            self.assertNotIsInstance(ctx.exception, GraphError)
            self.assertEqual(wf.goal, "")
            self.assertEqual(wf.session.history, [])
            # Long MCQ + 9 combined concept_ids + long web URL + advance all succeed.
            wf.ask("Learn DNS")
            wf.ask("Quiz me")
            wf.ask(":skip")
            self.assertEqual(len(wf.events[-1]["concept_ids"]), 8)
            wf.attach_many([("web", long_url, "line one\n", 1, 1)])
            wf.advance()
            # Confidence after :advance still attaches to the MCQ assessment event, not the milestone.
            wf.record_confidence(40)
            self.assertEqual(wf.events[0]["confidence"], 40)
            self.assertIsNone(wf.events[-1]["confidence"])
            # Recall followed by host-initiated attach prompt records no fake recall/submitted event.
            count_before = len(wf.events)
            wf.ask("Ask recall")
            wf.attach_many([("web", "https://example.com/doc", "retry limit\n", 1, 1)])
            wf.ask("Explain source", ("S2",), record_submission=False)
            self.assertEqual(len(wf.events), count_before)
            # Two unevaluated recall answers stay emerging (never demonstrated).
            wf.ask("Ask recall 1")
            wf.ask("I don't know")
            wf.ask("Ask recall 2")
            wf.ask("Still unsure")
            self.assertEqual(derive_mastery(wf.events)["retries"]["status"], "emerging")
            # Single-folder export filters graph provenance to entry_a only.
            gr_store.merge([{"id": "only-b", "name": "B", "statement": "From B"}], [], entry_b)
            gr_store.merge([{"id": "only-a", "name": "A", "statement": "From A"}], [], entry_a)
            single_out = export_learning_data(registry, base / "single.json", entry=entry_a)
            single_data = json.loads(single_out.read_text(encoding="utf-8"))
            self.assertEqual(list(single_data["concept_graph"]["concepts"].keys()), ["only-a"])
            # Corrupt evidence fails export loudly instead of exporting [].
            corrupt_path = registry.directory / f"evidence-{entry_b.identifier}-learn-repo.json"
            corrupt_path.write_text('{"version": 999, "events": "bad"}', encoding="utf-8")
            with self.assertRaises(TutorError):
                export_learning_data(registry, base / "fail.json", entry=entry_b)
            corrupt_path.unlink()
            # Unenroll without purge -> delete_orphaned_data removes orphaned files.
            registry.unenroll(project_a)
            self.assertEqual(delete_orphaned_data(registry), 1)
            self.assertEqual(delete_orphaned_data(registry), 0)
            # Deleted folder on disk can still be looked up and purged via lookup_exact.
            import shutil
            shutil.rmtree(project_b)
            found = registry.lookup_exact(project_b)
            self.assertEqual(found.identifier, entry_b.identifier)

    def test_evidence_store_byte_budget_trims_oldest_without_bricking(self):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder).resolve()
            root = base / "proj"
            root.mkdir()
            registry = Registry(base / "state")
            entry = registry.enroll(root, "learn")
            store = EvidenceStore(registry, entry)
            store.load()
            for i in range(160):
                store.append(build_event(
                    "recall", "submitted",
                    prompt=f"Q{i} " + ("p" * 800),
                    learner_response="r" * 800,
                    assessment_note="n" * 800,
                    misconceptions=["m" * 200] * 4,
                    concept_ids=["c1"],
                ))
            loaded = EvidenceStore(registry, entry).load()
            self.assertGreater(len(loaded), 50)
            self.assertTrue(loaded[-1]["prompt"].startswith("Q159 "))


if __name__ == "__main__":
    unittest.main()
