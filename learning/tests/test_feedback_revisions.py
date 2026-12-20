"""Tests for event-driven observations, revision queue, safe visuals, usage and answer leakage."""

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
from tutor.data_ops import delete_enrollment_data
from tutor.enrollment import Registry, TutorError
from tutor.evidence import EvidenceStore, build_event
from tutor.graph import ConceptGraphStore
from tutor.observer import (
    MAX_OBSERVATION_TEXT,
    ObservationStore,
    build_observation,
    compute_source_diff,
    read_observation_file,
)
from tutor.provider import TextProvider
from tutor.revision import build_revision_queue
from tutor.session import parse_turn
from tutor.sources import SourceReader
from tutor.visualize import render_concept_mermaid, write_concept_html
from tutor.workflow import Workflow


class ScriptedProvider:
    def __init__(self, replies):
        self.name = "fake"
        self.replies = list(replies)
        self.calls = []

    def reply(self, system, messages):
        self.calls.append((system, messages))
        return self.replies.pop(0)

    def usage_summary(self):
        return {"calls": len(self.calls), "input_tokens": 120, "output_tokens": 45, "total_latency_ms": 15}


class FeedbackAndRevisionTests(unittest.TestCase):
    def test_observation_capture_diff_review_and_cleanup(self):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder).resolve()
            project = base / "dns"
            project.mkdir()
            (project / "main.rs").write_text("fn main() {\n    let port = 53;\n}\n", encoding="utf-8")
            log_file = base / "cargo.log"
            log_file.write_text("error[E0308]: mismatched types\nexpected u16, found u32\n", encoding="utf-8")
            # Symlink observation file is rejected.
            bad_link = base / "bad.log"
            bad_link.symlink_to(log_file)
            with self.assertRaises(TutorError):
                read_observation_file(bad_link)
            registry = Registry(base / "state")
            entry = registry.enroll(project, "learn")
            # Capture via CLI requires YES confirmation and stores bounded observation.
            with (
                mock.patch("sys.stdin.isatty", return_value=True),
                mock.patch("sys.stdout.isatty", return_value=True),
                mock.patch("builtins.input", side_effect=["YES"]),
            ):
                self.assertEqual(
                    cli.run([
                        "--state-dir", str(base / "state"),
                        "capture", str(project),
                        "--kind", "terminal",
                        "--label", "cargo test",
                        "--from-file", str(log_file),
                    ]),
                    0,
                )
            obs_store = ObservationStore(registry, entry)
            items = obs_store.load()
            self.assertEqual(len(items), 1)
            self.assertFalse(items[0]["consumed"])
            # Pure-Python snapshot diff detects local edit without running subprocesses.
            provider = ScriptedProvider([
                json.dumps({"kind": "probe", "text": "What is your DNS goal?"}),
                json.dumps({"kind": "hint", "text": "Check the integer width expected by the socket API."}),
            ])
            wf = Workflow(entry, provider)
            with SourceReader(entry) as reader:
                wf.ask("Build DNS")
                wf.attach_many([("local", "main.rs", reader.read("main.rs"), 1, 3)])
                self.assertEqual(compute_source_diff(wf.references["S1"], reader), "")
                (project / "main.rs").write_text("fn main() {\n    let port: u16 = 53;\n}\n", encoding="utf-8")
                diff_text = compute_source_diff(wf.references["S1"], reader)
                self.assertIn("-    let port = 53;", diff_text)
                self.assertIn("+    let port: u16 = 53;", diff_text)
            # delete_enrollment_data also removes observation inbox files.
            self.assertEqual(delete_enrollment_data(registry, entry), 1)
            self.assertEqual(ObservationStore(registry, entry).load(), [])

    def test_cross_project_revision_queue_priority_order(self):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder).resolve()
            proj_a = base / "a"
            proj_b = base / "b"
            proj_a.mkdir()
            proj_b.mkdir()
            (proj_a / "a.py").write_text("v1\n", encoding="utf-8")
            registry = Registry(base / "state")
            entry_a = registry.enroll(proj_a, "learn")
            entry_b = registry.enroll(proj_b, "learn-repo")
            gr = ConceptGraphStore(registry)
            gr.load()
            gr.merge(
                [
                    {"id": "c-stale", "name": "Stale", "statement": "Tied to edited file."},
                    {"id": "c-gap", "name": "Gap", "statement": "Has misconception."},
                    {"id": "c-emerging", "name": "Emerging", "statement": "One attempt."},
                    {"id": "c-demo", "name": "Demo", "statement": "Verified twice."},
                    {"id": "c-unassessed", "name": "Unassessed", "statement": "Coverage only."},
                ],
                [{"premises": ["c-gap", "c-emerging"], "conclusion": "c-demo", "relation": "requires"}],
                entry_a,
            )
            ev_a = EvidenceStore(registry, entry_a)
            ev_a.load()
            with SourceReader(entry_a) as reader:
                import hashlib
                digest = hashlib.sha256(reader.read("a.py").encode("utf-8")).hexdigest()
            ev_a.append(build_event(
                "mcq", "correct", "Q stale", "ans", concept_ids=["c-stale"],
                source_refs=[{"kind": "local", "locator": "a.py", "origin_digest": digest, "first_line": 1, "last_line": 1}],
            ))
            ev_a.append(build_event("mcq", "incorrect", "Q gap", "wrong", concept_ids=["c-gap"], misconceptions=["mixed up"]))
            ev_a.append(build_event("mcq", "correct", "Q emerging", "ok", concept_ids=["c-emerging"]))
            ev_b = EvidenceStore(registry, entry_b)
            ev_b.load()
            ev_b.append(build_event("mcq", "correct", "Q demo 1", "ok", concept_ids=["c-demo"]))
            ev_b.append(build_event("mcq", "correct", "Q demo 2", "ok", concept_ids=["c-demo"]))
            # Mutate a.py so c-stale becomes stale.
            (proj_a / "a.py").write_text("v2\n", encoding="utf-8")
            queue = build_revision_queue(registry)
            self.assertEqual(
                [item["concept_id"] for item in queue],
                ["c-stale", "c-gap", "c-emerging", "c-demo", "c-unassessed"],
            )

    def test_safe_mermaid_and_html_visualization_no_xss_no_answer_leakage(self):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder).resolve()
            proj = base / "repo"
            proj.mkdir()
            registry = Registry(base / "state")
            entry = registry.enroll(proj, "learn")
            # Save a pending MCQ with a secret answer_index in checkpoint.
            cp = CheckpointStore(registry, entry)
            cp.load()
            provider = ScriptedProvider([
                json.dumps({"kind": "mcq", "text": "Secret Q?", "choices": ["RIGHT_SECRET", "WRONG"], "answer_index": 0}),
            ])
            wf = Workflow(entry, provider)
            wf.ask("Goal")
            cp.save(wf)
            gr = ConceptGraphStore(registry)
            gr.load()
            gr.merge(
                [
                    {"id": "xss-test", "name": '<script>alert("x")</script>', "statement": "Escaped <b>safely</b>."},
                    {"id": "dep-a", "name": "Dep A", "statement": "First premise."},
                    {"id": "dep-b", "name": "Dep B", "statement": "Conclusion."},
                ],
                [{"premises": ["xss-test", "dep-a"], "conclusion": "dep-b", "relation": "implies"}],
                entry,
            )
            graph = gr.load()
            mastery = {"xss-test": {"status": "gap", "open_misconceptions": ["<img onerror=1>"], "evidence_count": 1}}
            mmd = render_concept_mermaid(graph, mastery)
            self.assertIn("flowchart TD", mmd)
            self.assertIn('j_0(("joint implies"))', mmd)
            # Refuses writing HTML inside enrolled repo or state directory.
            with self.assertRaises(TutorError):
                write_concept_html(registry, graph, mastery, proj / "viz.html")
            with self.assertRaises(TutorError):
                write_concept_html(registry, graph, mastery, registry.directory / "viz.html")
            out_html = base / "graph.html"
            written = write_concept_html(registry, graph, mastery, out_html)
            body = written.read_text(encoding="utf-8")
            self.assertNotIn('<script>alert("x")</script>', body)
            self.assertIn("&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt;", body)
            self.assertNotIn("answer_index", body)
            self.assertNotIn("RIGHT_SECRET", body)

    def test_provider_usage_accounting_and_answer_leakage_guards(self):
        # Unified diff patch syntax rejected by protocol validator.
        with self.assertRaises(TutorError):
            parse_turn(json.dumps({
                "kind": "hint",
                "text": "Apply this:\n--- a/main.rs\n+++ b/main.rs\n@@ -1 +1 @@\n-old\n+new",
            }))
        # Code fences rejected even inside feedback.
        with self.assertRaises(TutorError):
            parse_turn(json.dumps({"kind": "feedback", "text": "Here:\n```rust\nfn main(){}\n```"}))
        # Token accounting for Anthropic and OpenAI responses.
        def fake_anthropic(_url, _headers, _body):
            return {
                "role": "assistant",
                "stop_reason": "end_turn",
                "content": [{"type": "text", "text": '{"kind":"probe","text":"Hi"}'}],
                "usage": {"input_tokens": 210, "output_tokens": 35},
            }

        def fake_openai(_url, _headers, _body):
            return {
                "choices": [{"finish_reason": "stop", "message": {"role": "assistant", "content": '{"kind":"probe","text":"Hi"}'}}],
                "usage": {"prompt_tokens": 180, "completion_tokens": 25},
            }

        with mock.patch.dict(os.environ, {"ANTHROPIC_API_KEY": "test-key", "OPENAI_API_KEY": "test-key"}):
            p_anth = TextProvider("anthropic", "claude-test", transport=fake_anthropic)
            p_anth.reply("sys", [{"role": "user", "content": "hi"}])
            self.assertEqual(p_anth.usage_summary()["calls"], 1)
            self.assertEqual(p_anth.usage_summary()["input_tokens"], 210)
            self.assertEqual(p_anth.usage_summary()["output_tokens"], 35)
            p_oai = TextProvider("openai", "gpt-test", transport=fake_openai)
            p_oai.reply("sys", [{"role": "user", "content": "hi"}])
            self.assertEqual(p_oai.usage_summary()["input_tokens"], 180)
            self.assertEqual(p_oai.usage_summary()["output_tokens"], 25)
        # Observation text is strictly truncated to MAX_OBSERVATION_TEXT.
        big_obs = build_observation("terminal", "test run", "x" * (MAX_OBSERVATION_TEXT + 5000))
        self.assertLessEqual(len(big_obs["text"].encode("utf-8")), MAX_OBSERVATION_TEXT)

    def test_pr5_interrogate_regressions_diff_review_deleted_repo_filter_and_escaping(self):
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder).resolve()
            proj_a = base / "repo-a"
            proj_b = base / "repo-b"
            proj_a.mkdir()
            proj_b.mkdir()
            (proj_a / "app.py").write_text("x = 1\ny = 2\n", encoding="utf-8")
            (proj_b / "mod.py").write_text("z = 3\n", encoding="utf-8")
            registry = Registry(base / "state")
            entry_a = registry.enroll(proj_a, "learn")
            entry_b = registry.enroll(proj_b, "learn-repo")
            # 1. Appended lines past last_line are detected by compute_source_diff.
            provider = ScriptedProvider([
                json.dumps({"kind": "probe", "text": "Goal?"}),
                json.dumps({"kind": "mcq", "text": "Why add line 3?", "choices": ["Feature", "Bug"], "answer_index": 0}),
            ])
            wf = Workflow(entry_a, provider)
            cp = CheckpointStore(registry, entry_a)
            cp.load()
            with SourceReader(entry_a) as reader:
                wf.ask("Learn Python")
                wf.attach_many([("local", "app.py", reader.read("app.py"), 1, 2)])
                (proj_a / "app.py").write_text("x = 1\ny = 2\nz = 3\n", encoding="utf-8")
                diff_text = compute_source_diff(wf.references["S1"], reader)
                self.assertIn("+z = 3", diff_text)
                # 2. _handle_diff refreshes S1 so next turn's revalidate does NOT wipe pending MCQ.
                with mock.patch("builtins.input", side_effect=["YES"]):
                    cli._handle_diff("S1", wf, reader, provider, cp)
                self.assertIsNotNone(wf.session.pending)
                self.assertEqual(wf.revalidate(reader), [])
                self.assertIsNotNone(wf.session.pending)
            # 3. Failed provider call during _handle_review does NOT mark observation consumed.
            obs_store = ObservationStore(registry, entry_a)
            obs_store.load()
            obs = obs_store.push(build_observation("terminal", "pytest", "AssertionError"))

            class FailingProvider:
                name = "fake"

                def reply(self, _sys, _msgs):
                    raise TutorError("Network timeout")

            wf_fail = Workflow(entry_a, FailingProvider())
            wf_fail.goal = "Learn Python"
            with mock.patch("builtins.input", side_effect=["YES"]):
                with self.assertRaises(TutorError):
                    cli._handle_review(obs["obs_id"], wf_fail, obs_store, FailingProvider(), cp)
            self.assertFalse(ObservationStore(registry, entry_a).load()[0]["consumed"])
            # 4. Deleted & replaced enrolled repos do not crash revise and mark local evidence stale.
            import hashlib
            import shutil
            ev_b = EvidenceStore(registry, entry_b)
            ev_b.load()
            digest_b = hashlib.sha256((proj_b / "mod.py").read_bytes()).hexdigest()
            ev_b.append(build_event(
                "mcq", "correct", "Q1", "ok", concept_ids=["c-b"],
                source_refs=[{"kind": "local", "locator": "mod.py", "origin_digest": digest_b, "first_line": 1, "last_line": 1}],
            ))
            ev_b.append(build_event(
                "mcq", "correct", "Q2", "ok", concept_ids=["c-b"],
                source_refs=[{"kind": "local", "locator": "mod.py", "origin_digest": digest_b, "first_line": 1, "last_line": 1}],
            ))
            gr = ConceptGraphStore(registry)
            gr.load()
            gr.merge([{"id": "c-a", "name": "A <!-- <script> test", "statement": "From A"}], [], entry_a)
            gr.merge([{"id": "c-b", "name": "Secret B", "statement": "From B"}], [], entry_b)
            shutil.rmtree(proj_b)
            queue = build_revision_queue(registry)
            c_b_item = next(item for item in queue if item["concept_id"] == "c-b")
            self.assertEqual(c_b_item["status"], "stale")
            # 5. Single-folder visualization filters out other repos' concepts and escapes '<!-- <script>'.
            from tutor.revision import collect_cross_project_mastery
            graph_a, mastery_a = collect_cross_project_mastery(registry, entry=entry_a)
            self.assertEqual(list(graph_a["concepts"].keys()), ["c-a"])
            html_out = write_concept_html(registry, graph_a, mastery_a, base / "only-a.html")
            html_text = html_out.read_text(encoding="utf-8")
            self.assertNotIn("Secret B", html_text)
            self.assertNotIn("<!-- <script>", html_text)
            # 6. Unified diff patch rejected in evidence.note and concepts[].statement.
            with self.assertRaises(TutorError):
                parse_turn(json.dumps({
                    "kind": "feedback",
                    "text": "Good try.",
                    "evidence": {"note": "--- a/app.py\n+++ b/app.py\n-x=1\n+x=2"},
                }))
            with self.assertRaises(TutorError):
                parse_turn(json.dumps({
                    "kind": "explain",
                    "text": "Concept.",
                    "concepts": [{"id": "c-bad", "name": "Bad", "statement": "--- a/x\n+++ b/x"}],
                }))


if __name__ == "__main__":
    unittest.main()
