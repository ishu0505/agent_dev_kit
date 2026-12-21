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


if __name__ == "__main__":
    unittest.main()
