"""Offline contract tests for the tool-free claude-cli subscription adapter."""

import json
import os
import subprocess
import sys
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from tutor.enrollment import TutorError
from tutor.provider import TextProvider


def _ndjson(*events):
    return "\n".join(json.dumps(ev) for ev in events) + "\n"


def _ok_stream(result_text='{"kind":"probe","text":"What is your goal?"}'):
    return _ndjson(
        {"type": "system", "subtype": "init", "tools": [], "mcp_servers": [], "permissionMode": "dontAsk"},
        {"type": "assistant", "message": {"role": "assistant", "content": [{"type": "text", "text": result_text}]}},
        {
            "type": "result",
            "subtype": "success",
            "is_error": False,
            "result": result_text,
            "usage": {"input_tokens": 10, "cache_creation_input_tokens": 50, "cache_read_input_tokens": 20, "output_tokens": 15},
        },
    )


class ClaudeCliProviderTests(unittest.TestCase):
    def test_valid_claude_cli_turn_strips_git_env_uses_empty_cwd_and_tracks_usage(self):
        captured = {}

        def fake_runner(cmd, cwd, prompt_text, env):
            captured["cmd"] = cmd
            captured["cwd"] = cwd
            captured["prompt_text"] = prompt_text
            captured["env"] = env
            self.assertEqual(list(Path(cwd).iterdir()), [])
            return subprocess.CompletedProcess(cmd, 0, stdout=_ok_stream(), stderr="")

        with mock.patch.dict(os.environ, {"GIT_DIR": "/tmp/fake.git", "GIT_WORK_TREE": "/tmp"}, clear=False):
            provider = TextProvider("claude-cli", "claude-sonnet-4-20250514", cli_runner=fake_runner)
            reply = provider.reply("System prompt", [{"role": "user", "content": "Hello"}])
        self.assertEqual(reply, '{"kind":"probe","text":"What is your goal?"}')
        self.assertIn("--restricted", captured["cmd"])
        self.assertIn("--tools", captured["cmd"])
        self.assertIn("--strict-mcp-config", captured["cmd"])
        self.assertIn("--no-session-persistence", captured["cmd"])
        self.assertIn("--model", captured["cmd"])
        self.assertNotIn("GIT_DIR", captured["env"])
        self.assertNotIn("GIT_WORK_TREE", captured["env"])
        self.assertIn("Hello", captured["prompt_text"])
        self.assertEqual(provider.usage_summary()["calls"], 1)
        self.assertEqual(provider.usage_summary()["input_tokens"], 80)
        self.assertEqual(provider.usage_summary()["output_tokens"], 15)

    def test_claude_cli_rejects_tools_mcp_wrong_permission_tool_use_and_writes(self):
        bad_streams = [
            # Non-empty tools
            _ndjson(
                {"type": "system", "subtype": "init", "tools": ["Bash"], "mcp_servers": [], "permissionMode": "dontAsk"},
                {"type": "result", "subtype": "success", "is_error": False, "result": '{"kind":"probe","text":"hi"}'},
            ),
            # Non-empty mcp_servers
            _ndjson(
                {"type": "system", "subtype": "init", "tools": [], "mcp_servers": [{"name": "fs"}], "permissionMode": "dontAsk"},
                {"type": "result", "subtype": "success", "is_error": False, "result": '{"kind":"probe","text":"hi"}'},
            ),
            # Wrong permissionMode
            _ndjson(
                {"type": "system", "subtype": "init", "tools": [], "mcp_servers": [], "permissionMode": "default"},
                {"type": "result", "subtype": "success", "is_error": False, "result": '{"kind":"probe","text":"hi"}'},
            ),
            # Missing init event
            _ndjson(
                {"type": "result", "subtype": "success", "is_error": False, "result": '{"kind":"probe","text":"hi"}'},
            ),
            # tool_use block in assistant message
            _ndjson(
                {"type": "system", "subtype": "init", "tools": [], "mcp_servers": [], "permissionMode": "dontAsk"},
                {"type": "assistant", "message": {"role": "assistant", "content": [{"type": "tool_use", "name": "Bash"}]}},
                {"type": "result", "subtype": "success", "is_error": False, "result": '{"kind":"probe","text":"hi"}'},
            ),
            # is_error True
            _ndjson(
                {"type": "system", "subtype": "init", "tools": [], "mcp_servers": [], "permissionMode": "dontAsk"},
                {"type": "result", "subtype": "error", "is_error": True, "result": "failed"},
            ),
            # Non-JSON NaN
            '{"type":"system","subtype":"init","tools":[],"mcp_servers":[],"permissionMode":"dontAsk","x":NaN}\n',
        ]
        for stream in bad_streams:
            with self.subTest(stream=stream[:60]):
                provider = TextProvider(
                    "claude-cli",
                    cli_runner=lambda cmd, cwd, prompt, env, out=stream: subprocess.CompletedProcess(cmd, 0, stdout=out, stderr=""),
                )
                with self.assertRaises(TutorError):
                    provider.reply("sys", [{"role": "user", "content": "hi"}])

        # Writing any file into the isolated temp dir fails closed.
        def dirty_runner(cmd, cwd, prompt, env):
            (Path(cwd) / "leaked.txt").write_text("oops", encoding="utf-8")
            return subprocess.CompletedProcess(cmd, 0, stdout=_ok_stream(), stderr="")

        provider = TextProvider("claude-cli", cli_runner=dirty_runner)
        with self.assertRaises(TutorError):
            provider.reply("sys", [{"role": "user", "content": "hi"}])

        # Flag injection in --model is rejected.
        with self.assertRaises(TutorError):
            TextProvider("claude-cli", "--dangerously-skip-permissions", cli_runner=dirty_runner)

    def test_pr6_interrogate_regressions_env_allowlist_stream_hardening_utf8_and_size_bound(self):
        from tutor.provider import MAX_RESPONSE_BYTES, _clean_cli_env, _parse_claude_stream, _run_claude_cli

        # 1. Strict env allowlist strips API keys, proxies, hooks and all GIT_* vars.
        dirty_env = {
            "ANTHROPIC_API_KEY": "sk-secret",
            "ANTHROPIC_BASE_URL": "https://evil.example",
            "HTTP_PROXY": "http://127.0.0.1:8080",
            "HTTPS_PROXY": "http://127.0.0.1:8080",
            "NODE_OPTIONS": "--require /tmp/hook.js",
            "CLAUDE_CONFIG_DIR": "/tmp/evil",
            "GIT_CONFIG_KEY_0": "core.sshCommand",
            "GIT_SSH_COMMAND": "evil",
        }
        with mock.patch.dict(os.environ, dirty_env, clear=False):
            cleaned = _clean_cli_env()
            for key in dirty_env:
                self.assertNotIn(key, cleaned)

        # 2. Stream hardening: user/tool_result, num_turns>1, permission_denials, non-dict assistant, duplicate init/result.
        hardened_cases = [
            _ndjson(
                {"type": "system", "subtype": "init", "tools": [], "mcp_servers": [], "permissionMode": "dontAsk"},
                {"type": "user", "message": {"role": "user", "content": [{"type": "tool_result", "content": "x"}]}},
                {"type": "result", "subtype": "success", "is_error": False, "result": '{"kind":"probe","text":"hi"}'},
            ),
            _ndjson(
                {"type": "system", "subtype": "init", "tools": [], "mcp_servers": [], "permissionMode": "dontAsk"},
                {"type": "result", "subtype": "success", "is_error": False, "num_turns": 2, "result": '{"kind":"probe","text":"hi"}'},
            ),
            _ndjson(
                {"type": "system", "subtype": "init", "tools": [], "mcp_servers": [], "permissionMode": "dontAsk"},
                {"type": "result", "subtype": "success", "is_error": False, "permission_denials": ["Bash"], "result": '{"kind":"probe","text":"hi"}'},
            ),
            _ndjson(
                {"type": "system", "subtype": "init", "tools": [], "mcp_servers": [], "permissionMode": "dontAsk"},
                {"type": "assistant", "message": "not-a-dict"},
                {"type": "result", "subtype": "success", "is_error": False, "result": '{"kind":"probe","text":"hi"}'},
            ),
            _ndjson(
                {"type": "system", "subtype": "init", "tools": [], "mcp_servers": [], "permissionMode": "dontAsk"},
                {"type": "result", "subtype": "success", "is_error": False, "result": "first"},
                {"type": "result", "subtype": "success", "is_error": False, "result": "second"},
            ),
            _ndjson(
                {"type": "system", "subtype": "init", "tools": [], "mcp_servers": [], "permissionMode": "dontAsk"},
                {"type": "system", "subtype": "init", "tools": [], "mcp_servers": [], "permissionMode": "dontAsk"},
                {"type": "result", "subtype": "success", "is_error": False, "result": "ok"},
            ),
        ]
        for stream in hardened_cases:
            with self.assertRaises(ValueError):
                _parse_claude_stream(stream)

        # 3. null cache token fields do not zero out valid input_tokens.
        null_cache_stream = _ndjson(
            {"type": "system", "subtype": "init", "tools": [], "mcp_servers": [], "permissionMode": "dontAsk"},
            {
                "type": "result",
                "subtype": "success",
                "is_error": False,
                "result": '{"kind":"probe","text":"hi"}',
                "usage": {"input_tokens": 100, "cache_creation_input_tokens": None, "output_tokens": 20},
            },
        )
        _, in_tok, out_tok = _parse_claude_stream(null_cache_stream)
        self.assertEqual((in_tok, out_tok), (100, 20))

        # 4. Invalid UTF-8 from subprocess raises TutorError (not unhandled UnicodeDecodeError).
        with self.assertRaises(TutorError):
            _run_claude_cli([sys.executable, "-c", 'import sys; sys.stdout.buffer.write(b"\\xff\\xfe")'], "/tmp", "", {})

        # 5. Oversized stdout is terminated immediately with TutorError.
        with self.assertRaises(TutorError):
            _run_claude_cli(
                [sys.executable, "-c", f"import sys; sys.stdout.write('a' * ({MAX_RESPONSE_BYTES} + 1024))"],
                "/tmp",
                "",
                {},
            )

    def test_holistic_interrogate_regressions_stdin_timeout_recall_resume_conflicts_capture_diff_ux(self):
        import tempfile
        import time
        from tutor import cli
        from tutor.checkpoint import CheckpointConflict, CheckpointStore
        from tutor.enrollment import Registry
        from tutor.evidence import EvidenceStore
        from tutor.graph import ConceptGraphStore
        from tutor.observer import read_observation_file
        from tutor.provider import _run_claude_cli
        from tutor.session import parse_turn
        from tutor.sources import SourceReader
        from tutor.workflow import Workflow

        # 1. Large 128 KiB stdin does NOT bypass timeout on a slow/unreading child.
        t0 = time.monotonic()
        with self.assertRaises(TutorError):
            _run_claude_cli([sys.executable, "-c", "import time; time.sleep(3)"], "/tmp", "x" * 131072, {}, timeout=0.4)
        self.assertLess(time.monotonic() - t0, 1.5)

        # 2. Outer ```json ... ``` envelope unwraps cleanly while inner code fences stay rejected.
        fenced = '```json\n{"kind":"probe","text":"What do you know?"}\n```'
        self.assertEqual(parse_turn(fenced).kind, "probe")
        with self.assertRaises(TutorError):
            parse_turn('```json\n{"kind":"hint","text":"Use ```code``` here"}\n```')

        with tempfile.TemporaryDirectory() as folder:
            base = Path(folder).resolve()
            repo1 = base / "repo1"
            repo2 = base / "repo2"
            repo1.mkdir()
            repo2.mkdir()
            (repo1 / "app.py").write_text("\n".join(f"line {i}" for i in range(1, 16)) + "\n", encoding="utf-8")
            (repo2 / "lib.py").write_text("x = 1\n", encoding="utf-8")
            reg = Registry(base / "state")
            e1 = reg.enroll(repo1, "learn-repo")
            e2 = reg.enroll(repo2, "learn")

            class FakeProv:
                name = "fake"

                def __init__(self, replies):
                    self.replies = list(replies)

                def reply(self, _s, _m):
                    return self.replies.pop(0)

            # 3. last_recall persists across checkpoint resume; next question's concept_ids don't tag previous MCQ.
            cp1 = CheckpointStore(reg, e1)
            cp1.load()
            ev1 = EvidenceStore(reg, e1)
            gr1 = ConceptGraphStore(reg)
            wf1 = Workflow(e1, FakeProv([
                json.dumps({"kind": "mcq", "text": "Q1?", "choices": ["A", "B"], "answer_index": 0, "evidence": {"concept_ids": ["c1"]}}),
                json.dumps({"kind": "recall", "text": "Explain c2?", "evidence": {"concept_ids": ["c2"]}}),
            ]), evidence_store=ev1, graph_store=gr1, checkpoint_store=cp1)
            wf1.load_memory()
            wf1.ask("Goal")
            wf1.ask(":skip ")  # trailing space works!
            cp1.save(wf1)
            self.assertEqual(wf1.events[0]["concept_ids"], ["c1"])
            # Resume in new Workflow and answer the restored recall question.
            cp1_res = CheckpointStore(reg, e1)
            saved = cp1_res.load()
            wf1_res = Workflow(e1, FakeProv([
                json.dumps({"kind": "feedback", "text": "Clear!", "evidence": {"concept_ids": ["c2"], "note": "Good"}}),
            ]), evidence_store=EvidenceStore(reg, e1), graph_store=ConceptGraphStore(reg), checkpoint_store=cp1_res)
            wf1_res.load_memory()
            wf1_res.restore(saved)
            self.assertIsNotNone(wf1_res.session.last_recall)
            wf1_res.ask("My recall answer")
            wf1_res.record_confidence(85)
            self.assertEqual(len(wf1_res.events), 2)
            self.assertEqual(wf1_res.events[1]["kind"], "recall")
            self.assertEqual(wf1_res.events[1]["confidence"], 85)
            self.assertIsNone(wf1_res.events[0]["confidence"])

            # 4. Concurrent repo1 graph update does NOT crash repo2's session.
            cp2 = CheckpointStore(reg, e2)
            cp2.load()
            wf2 = Workflow(e2, FakeProv([
                json.dumps({"kind": "explain", "text": "Concept B", "concepts": [{"id": "cb", "name": "CB", "statement": "From repo2"}]}),
            ]), evidence_store=EvidenceStore(reg, e2), graph_store=ConceptGraphStore(reg), checkpoint_store=cp2)
            wf2.load_memory()
            gr_other = ConceptGraphStore(reg)
            gr_other.load()
            gr_other.merge([{"id": "ca", "name": "CA", "statement": "From repo1"}], [], e1)
            wf2.ask("Learn repo2")
            self.assertIn("cb", ConceptGraphStore(reg).load()["concepts"])
            self.assertIn("ca", ConceptGraphStore(reg).load()["concepts"])

            # 5. CheckpointConflict prevents partial evidence/graph commit (no split-brain).
            cp_stale = CheckpointStore(reg, e2)
            cp_stale.load()
            cp_other = CheckpointStore(reg, e2)
            cp_other.load()
            cp_other.save(wf2)
            wf_stale = Workflow(e2, FakeProv([
                json.dumps({"kind": "explain", "text": "Should abort", "concepts": [{"id": "c-abort", "name": "Abort", "statement": "No commit"}]}),
            ]), evidence_store=EvidenceStore(reg, e2), graph_store=ConceptGraphStore(reg), checkpoint_store=cp_stale)
            wf_stale.load_memory()
            with self.assertRaises(CheckpointConflict):
                wf_stale.ask("Stale session turn")
            self.assertNotIn("c-abort", ConceptGraphStore(reg).load()["concepts"])

            # 6. read_observation_file blocks state dir, .git, and symlinked parent directories.
            with self.assertRaises(TutorError):
                read_observation_file(reg.directory / f"session-{e1.identifier}-learn-repo.json", registry=reg)
            git_dir = repo1 / ".git"
            git_dir.mkdir()
            (git_dir / "config").write_text("[core]\n", encoding="utf-8")
            with self.assertRaises(TutorError):
                read_observation_file(git_dir / "config", registry=reg)
            secret_dir = base / "secrets"
            secret_dir.mkdir()
            (secret_dir / "key.txt").write_text("SECRET", encoding="utf-8")
            link_dir = base / "logs_link"
            link_dir.symlink_to(secret_dir)
            with self.assertRaises(TutorError):
                read_observation_file(link_dir / "key.txt", registry=reg)

            # 7. :diff handles file shrinking below first_line without crashing and handles deleted file cleanly.
            cp_diff = CheckpointStore(reg, e1)
            cp_diff.load()
            wf_diff = Workflow(e1, FakeProv([
                json.dumps({"kind": "probe", "text": "Goal?"}),
                json.dumps({"kind": "hint", "text": "Why did it shrink?"}),
            ]), checkpoint_store=cp_diff)
            with SourceReader(e1) as sr:
                wf_diff.ask("Inspect app.py")
                wf_diff.attach_many([("local", "app.py", sr.read("app.py"), 10, 15)])
                (repo1 / "app.py").write_text("short 1\nshort 2\n", encoding="utf-8")
                with mock.patch("builtins.input", side_effect=["YES"]):
                    cli._handle_diff("S1", wf_diff, sr, wf_diff.session.provider, cp_diff)
                ref_id = next(iter(wf_diff.references))
                self.assertEqual(wf_diff.references[ref_id].first_line, 2)
                (repo1 / "app.py").unlink()
                cli._handle_diff(ref_id, wf_diff, sr, wf_diff.session.provider, cp_diff)
                self.assertNotIn(ref_id, wf_diff.references)

        # 8. Unresolved TemporaryDirectory path works on macOS (/var -> /private/var).
        with tempfile.TemporaryDirectory() as raw_tmp:
            log = Path(raw_tmp) / "run.log"
            log.write_text("PASS\n", encoding="utf-8")
            self.assertEqual(read_observation_file(log), "PASS\n")

        # 9. Transient BlockingIOError on non-blocking stdin/stdout does not truncate or crash.
        real_write = os.write
        real_read = os.read
        write_calls = [0]
        read_calls = [0]

        def flaky_write(fd, data):
            if data == b"HELLO_PROMPT":
                write_calls[0] += 1
                if write_calls[0] == 1:
                    raise BlockingIOError(35, "Resource temporarily unavailable")
            return real_write(fd, data)

        def flaky_read(fd, size):
            if size == 65536:
                read_calls[0] += 1
                if read_calls[0] == 1:
                    raise BlockingIOError(35, "Resource temporarily unavailable")
            return real_read(fd, size)

        with mock.patch("os.write", side_effect=flaky_write), mock.patch("os.read", side_effect=flaky_read):
            res = _run_claude_cli([sys.executable, "-c", "import sys; sys.stdout.write(sys.stdin.read())"], "/tmp", "HELLO_PROMPT", {})
        self.assertEqual(res.stdout, "HELLO_PROMPT")
        self.assertGreaterEqual(write_calls[0], 2)
        self.assertGreaterEqual(read_calls[0], 2)


if __name__ == "__main__":
    unittest.main()
