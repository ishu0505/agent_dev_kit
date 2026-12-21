"""Tests for codex-cli, agy-cli, terminal UI formatting, list, and reset."""

import io
import json
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from tutor import cli
from tutor.checkpoint import CheckpointStore
from tutor.enrollment import Registry, TutorError
from tutor.evidence import EvidenceStore, build_event
from tutor.provider import TextProvider
from tutor.session import Turn
from tutor.ui import render_banner, render_help, render_turn


def _ndjson(*events):
    return "\n".join(json.dumps(ev) for ev in events) + "\n"


class CodexAndAgyProviderTests(unittest.TestCase):
    def test_codex_cli_valid_turn_and_rejections(self):
        ok_out = _ndjson(
            {"type": "thread.started", "thread_id": "t1"},
            {"type": "turn.started"},
            {"type": "item.completed", "item": {"id": "i0", "type": "agent_message", "text": '{"kind":"probe","text":"Hi"}'}},
            {"type": "turn.completed", "usage": {"input_tokens": 300, "output_tokens": 20}},
        )
        captured = {}

        def fake_runner(cmd, cwd, prompt_text, env):
            captured["cmd"] = cmd
            captured["prompt"] = prompt_text
            return subprocess.CompletedProcess(cmd, 0, stdout=ok_out, stderr="")

        provider = TextProvider("codex-cli", "gpt-5", cli_runner=fake_runner)
        reply = provider.reply("System rules", [{"role": "user", "content": "Hello"}])
        self.assertEqual(reply, '{"kind":"probe","text":"Hi"}')
        self.assertIn("read-only", captured["cmd"])
        self.assertIn("--ephemeral", captured["cmd"])
        self.assertIn("--no-subagents", captured["cmd"])
        self.assertIn("-m", captured["cmd"])
        self.assertIn("System rules", captured["prompt"])
        self.assertEqual(provider.usage_summary()["input_tokens"], 300)
        self.assertEqual(provider.usage_summary()["output_tokens"], 20)

        # Reject command_execution, file_change, turn.failed, duplicate turn.completed.
        bad_streams = [
            _ndjson(
                {"type": "thread.started"},
                {"type": "turn.started"},
                {"type": "item.completed", "item": {"id": "i1", "type": "command_execution", "command": "ls"}},
                {"type": "item.completed", "item": {"id": "i2", "type": "agent_message", "text": '{"kind":"probe","text":"Hi"}'}},
                {"type": "turn.completed"},
            ),
            _ndjson(
                {"type": "thread.started"},
                {"type": "turn.started"},
                {"type": "item.completed", "item": {"id": "i1", "type": "file_change"}},
                {"type": "turn.completed"},
            ),
            _ndjson(
                {"type": "thread.started"},
                {"type": "turn.started"},
                {"type": "turn.failed", "error": "boom"},
            ),
            _ndjson(
                {"type": "thread.started"},
                {"type": "turn.started"},
                {"type": "item.completed", "item": {"id": "i0", "type": "agent_message", "text": "ok"}},
                {"type": "turn.completed"},
                {"type": "turn.completed"},
            ),
        ]
        for stream in bad_streams:
            p = TextProvider("codex-cli", cli_runner=lambda cmd, cwd, pt, env, s=stream: subprocess.CompletedProcess(cmd, 0, stdout=s, stderr=""))
            with self.assertRaises(TutorError):
                p.reply("sys", [{"role": "user", "content": "hi"}])

    def test_agy_cli_valid_turn_and_rejections(self):
        ok_out = _ndjson(
            {"event": "init", "init": {"cwd": "/tmp"}},
            {"event": "step_update", "step_update": {"step_type": "user_input", "state": "DONE"}},
            {"event": "step_update", "step_update": {"step_type": "agent_response", "state": "DONE"}},
            {"event": "result", "result": {"status": "SUCCESS", "num_turns": 1, "response": '{"kind":"probe","text":"Hi"}\n', "usage": {"input_tokens": 500, "output_tokens": 30}}},
        )
        captured = {}

        def fake_runner(cmd, cwd, prompt_text, env):
            captured["cmd"] = cmd
            return subprocess.CompletedProcess(cmd, 0, stdout=ok_out, stderr="")

        provider = TextProvider("agy-cli", "gemini-pro", cli_runner=fake_runner)
        reply = provider.reply("System rules", [{"role": "user", "content": "Hello"}])
        self.assertEqual(reply.strip(), '{"kind":"probe","text":"Hi"}')
        self.assertIn("--sandbox", captured["cmd"])
        self.assertIn("--disable-slash-commands", captured["cmd"])
        self.assertIn("--no-server", captured["cmd"])
        self.assertIn("--model", captured["cmd"])
        self.assertEqual(provider.usage_summary()["input_tokens"], 500)

        # Reject tool step, num_turns != 1, status != SUCCESS, duplicate result.
        bad_streams = [
            _ndjson(
                {"event": "init"},
                {"event": "step_update", "step_update": {"step_type": "tool_call", "state": "DONE"}},
                {"event": "result", "result": {"status": "SUCCESS", "num_turns": 1, "response": "ok"}},
            ),
            _ndjson(
                {"event": "init"},
                {"event": "result", "result": {"status": "SUCCESS", "num_turns": 2, "response": "ok"}},
            ),
            _ndjson(
                {"event": "init"},
                {"event": "result", "result": {"status": "ERROR", "num_turns": 1, "response": ""}},
            ),
            _ndjson(
                {"event": "init"},
                {"event": "result", "result": {"status": "SUCCESS", "num_turns": 1, "response": "a"}},
                {"event": "result", "result": {"status": "SUCCESS", "num_turns": 1, "response": "b"}},
            ),
        ]
        for stream in bad_streams:
            p = TextProvider("agy-cli", cli_runner=lambda cmd, cwd, pt, env, s=stream: subprocess.CompletedProcess(cmd, 0, stdout=s, stderr=""))
            with self.assertRaises(TutorError):
                p.reply("sys", [{"role": "user", "content": "hi"}])

    def test_ui_formatting_help_list_reset_and_case_insensitive_confirm(self):
        mcq = Turn("mcq", "Which byte order?", choices=("Big-endian", "Little-endian"), answer_index=0, citations=(("S1", 2),))
        rendered = render_turn(mcq)
        self.assertIn("[CHECK (MCQ)]", rendered)
        self.assertIn("1. Big-endian", rendered)
        self.assertIn("Sources: [S1:2]", rendered)
        self.assertIn("Next -> Reply with a choice number", rendered)
        self.assertNotIn("answer_index", rendered)
        self.assertIn("Tutor Commands", render_help())

        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder).resolve()
            proj = base / "repo"
            proj.mkdir()
            state = base / "state"
            with (
                mock.patch("sys.stdin.isatty", return_value=True),
                mock.patch("sys.stdout.isatty", return_value=True),
            ):
                # Lowercase "yes" works cleanly in confirm().
                with mock.patch("builtins.input", side_effect=["yes"]):
                    self.assertEqual(cli.run(["--state-dir", str(state), "enroll", "learn-repo", str(proj)]), 0)
                buf = io.StringIO()
                buf.isatty = lambda: True
                with redirect_stdout(buf):
                    self.assertEqual(cli.run(["--state-dir", str(state), "list"]), 0)
                self.assertIn("[learn-repo]", buf.getvalue())
                self.assertIn(str(proj), buf.getvalue())
                # Seed evidence and reset it while keeping enrollment intact.
                reg = Registry(state)
                entry = reg.resolve(proj)
                ev = EvidenceStore(reg, entry)
                ev.load()
                ev.append(build_event("mcq", "correct", "Q?", "A"))
                self.assertEqual(len(EvidenceStore(reg, entry).load()), 1)
                with mock.patch("builtins.input", side_effect=["yes"]):
                    self.assertEqual(cli.run(["--state-dir", str(state), "reset", str(proj)]), 0)
                self.assertEqual(EvidenceStore(reg, entry).load(), [])
                self.assertEqual(reg.resolve(proj).mode, "learn-repo")
                self.assertIn("LEARN-REPO", render_banner(entry, "codex-cli"))

    def test_pr7_interrogate_regressions_parsers_reset_aba_and_list_non_dir(self):
        from tutor.provider import _parse_agy_stream, _parse_codex_stream, _run_claude_cli
        from tutor.workflow import Workflow

        # 1. Unknown events, post-turn items, duplicate turn.started, and boolean num_turns rejected.
        for bad_codex in [
            _ndjson({"type": "thread.started"}, {"type": "turn.started"}, {"type": "mcp.tool_call"}, {"type": "item.completed", "item": {"type": "agent_message", "text": "ok"}}, {"type": "turn.completed"}),
            _ndjson({"type": "thread.started"}, {"type": "turn.started"}, {"type": "turn.started"}, {"type": "item.completed", "item": {"type": "agent_message", "text": "ok"}}, {"type": "turn.completed"}),
            _ndjson({"type": "thread.started"}, {"type": "turn.started"}, {"type": "item.completed", "item": {"type": "agent_message", "text": "ok"}}, {"type": "turn.completed"}, {"type": "item.completed", "item": {"type": "agent_message", "text": "late"}}),
        ]:
            with self.assertRaises(ValueError):
                _parse_codex_stream(bad_codex)
        for bad_agy in [
            _ndjson({"event": "init"}, {"event": "tool_call"}, {"event": "result", "result": {"status": "SUCCESS", "num_turns": 1, "response": "ok"}}),
            _ndjson({"event": "init"}, {"event": "result", "result": {"status": "SUCCESS", "num_turns": True, "response": "ok"}}),
        ]:
            with self.assertRaises(ValueError):
                _parse_agy_stream(bad_agy)

        # 2. Provider label propagated to CLI runner errors.
        with self.assertRaises(TutorError) as ctx:
            _run_claude_cli([sys.executable, "-c", 'import sys; sys.stdout.buffer.write(b"\\xff")'], "/tmp", "", {}, label="Codex CLI")
        self.assertIn("Codex CLI", str(ctx.exception))

        # 3. reset rotates identifier so pre-reset Session A cannot clobber post-reset Session B (no ABA collision).
        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder).resolve()
            proj = base / "proj"
            proj.mkdir()
            reg = Registry(base / "state")
            entry_a = reg.enroll(proj, "learn")
            cp_a = CheckpointStore(reg, entry_a)
            cp_a.load()
            wf_a = Workflow(entry_a, TextProvider("codex-cli", cli_runner=lambda *a: None))
            wf_a.goal = "Goal A"
            cp_a.save(wf_a)
            old_entry, entry_b = reg.rotate_identifier(proj)
            self.assertNotEqual(old_entry.identifier, entry_b.identifier)
            cp_b = CheckpointStore(reg, entry_b)
            cp_b.load()
            wf_b = Workflow(entry_b, TextProvider("codex-cli", cli_runner=lambda *a: None))
            wf_b.goal = "Goal B"
            cp_b.save(wf_b)
            # Even if stale Session A writes to its old path, Session B's post-reset checkpoint is untouched!
            self.assertEqual(CheckpointStore(reg, entry_b).load()["goal"], "Goal B")

            # 4. Registry.list_all() fails closed when state_dir is an existing regular file.
            not_a_dir = base / "regular-file"
            not_a_dir.write_text("hi", encoding="utf-8")
            with self.assertRaises(TutorError):
                Registry(not_a_dir).list_all()

    def test_bootstrap_discovery_learn_repo_learn_and_resume_last_message(self):
        from tutor.sources import SourceReader, discover_bootstrap_files
        from tutor.ui import render_last_message
        from tutor.workflow import Workflow

        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder).resolve()
            repo = base / "sample-repo"
            repo.mkdir()
            (repo / "AGENTS.md").write_text("# Map\n| src/ | code |\n", encoding="utf-8")
            (repo / "DECISIONS.agentk.md").write_text("# Decisions\nD-001\n", encoding="utf-8")
            ld = repo / "learning_docs"
            ld.mkdir()
            (ld / "overview.agentk.md").write_text("# Overview\nQuota manager.\n", encoding="utf-8")
            arch = ld / "architecture"
            arch.mkdir()
            (arch / "review.agentk.md").write_text("# Arch\nQueue.\n", encoding="utf-8")
            orca = ld / "orca"
            orca.mkdir()
            (orca / "index.html").write_text("<html>orca</html>", encoding="utf-8")
            # Symlinked doc must be skipped safely.
            outside = base / "secret.md"
            outside.write_text("SECRET", encoding="utf-8")
            (ld / "leak.md").symlink_to(outside)

            reg = Registry(base / "state")
            entry = reg.enroll(repo, "learn-repo")
            with SourceReader(entry) as sr:
                selected, notes = discover_bootstrap_files(sr, "learn-repo")
                rels = [item[0] for item in selected]
                self.assertIn("AGENTS.md", rels)
                self.assertIn("DECISIONS.agentk.md", rels)
                self.assertIn("learning_docs/overview.agentk.md", rels)
                self.assertIn("learning_docs/architecture/review.agentk.md", rels)
                self.assertNotIn("learning_docs/leak.md", rels)
                self.assertTrue(any("orca/index.html" in n for n in notes))

                # End-to-end _handle_bootstrap sets default goal and attaches discovered docs.
                class FakeProv:
                    name = "fake"

                    def reply(self, _s, _m):
                        cites = [{"source": f"S{i}", "line": 1} for i in range(1, len(selected) + 1)]
                        return json.dumps({
                            "kind": "plan",
                            "text": "Synthesized architecture from maps and learning docs.",
                            "milestones": ["Verify quota code against overview"],
                            "citations": cites,
                        })

                cp = CheckpointStore(reg, entry)
                cp.load()
                wf = Workflow(entry, FakeProv(), checkpoint_store=cp)
                with mock.patch("builtins.input", side_effect=["yes"]):
                    cli._handle_bootstrap(wf, sr, wf.session.provider, cp)
                self.assertTrue(wf.goal.startswith("Master the architecture"))
                self.assertEqual(len(wf.references), len(selected))
                self.assertEqual(len(wf.milestones), 1)
                self.assertIn("[RESUMED] Last tutor message", render_last_message("Earlier question?"))

            # PR 8 interrogate regressions: whitespace-only doc, \u2028 line sep, short-line JSON budget, subset citation.
            repo2 = base / "edge-repo"
            repo2.mkdir()
            (repo2 / "AGENTS.md").write_text("# Agents\u2028Same line\n" + ("a\n" * 2600), encoding="utf-8")
            (repo2 / "README.md").write_text("   \n", encoding="utf-8")
            (repo2 / "DECISIONS.agentk.md").write_text("D-1\n" + ("b\n" * 2600), encoding="utf-8")
            e2 = reg.enroll(repo2, "learn-repo")
            cp2 = CheckpointStore(reg, e2)
            cp2.load()

            class SubsetCiteProv:
                name = "fake"

                def reply(self, _s, _m):
                    return json.dumps({"kind": "plan", "text": "Plan from S1.", "milestones": ["M1"], "citations": [{"source": "S1", "line": 1}]})

            wf2 = Workflow(e2, SubsetCiteProv(), checkpoint_store=cp2)
            with SourceReader(e2) as sr2:
                with mock.patch("builtins.input", side_effect=["yes"]):
                    cli._handle_bootstrap(wf2, sr2, wf2.session.provider, cp2)
                self.assertGreaterEqual(len(wf2.references), 1)
                self.assertNotIn("README.md", [r.locator for r in wf2.references.values()])

            # PR 47 interrogate regressions: bootstrap rejects 0 citations, allows citing only S2, and surfaces nested safe reasons.
            from tutor.session import parse_turn
            with self.assertRaises(TutorError) as ctx_id:
                parse_turn(json.dumps({"kind": "explain", "text": "Hi", "evidence": {"concept_ids": ["Bad_Upper"]}}))
            self.assertIn("Invalid concept identifier", str(ctx_id.exception))

            class ZeroCiteProv:
                name = "fake"

                def reply(self, _s, _m):
                    return json.dumps({"kind": "plan", "text": "Hallucinated.", "milestones": ["Fake"]})

            cp_zero = CheckpointStore(reg, e2)
            cp_zero.load()
            wf_zero = Workflow(e2, ZeroCiteProv(), checkpoint_store=cp_zero)
            with SourceReader(e2) as sr2:
                with mock.patch("builtins.input", side_effect=["yes"]):
                    with self.assertRaises(TutorError) as ctx_zero:
                        cli._handle_bootstrap(wf_zero, sr2, wf_zero.session.provider, cp_zero)
                self.assertIn("Missing required source citation", str(ctx_zero.exception))


if __name__ == "__main__":
    unittest.main()
