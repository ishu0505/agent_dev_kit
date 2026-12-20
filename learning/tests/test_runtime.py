"""Offline tests of the tutor capability boundary and assessment protocol."""

import json
import multiprocessing
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from tutor.cli import run
from tutor.enrollment import Registry, TutorError
from tutor.provider import TextProvider
from tutor.session import TutorSession, parse_turn
from tutor.sources import SourceReader


def enroll_worker(state, root):
    Registry(state).enroll(root, "learn")


class Fixture(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.path = Path(self.temp.name).resolve()
        self.state = self.path / "state"
        self.root = self.path / "project"
        self.root.mkdir()
        self.registry = Registry(self.state)


class AdmissionTests(Fixture):
    def test_no_enrollment_does_not_create_state(self):
        with self.assertRaises(TutorError):
            self.registry.resolve(self.root)
        self.assertFalse(self.state.exists())

    def test_unenrolled_sibling_and_overlapping_enrollment_are_denied(self):
        nested = self.root / "child"
        nested.mkdir()
        sibling = self.path / "other"
        sibling.mkdir()
        entry = self.registry.enroll(self.root, "learn")
        self.assertEqual(self.registry.resolve(nested), entry)
        with self.assertRaises(TutorError):
            self.registry.enroll(nested, "learn-repo")
        with self.assertRaises(TutorError):
            self.registry.enroll(self.path, "learn-repo")
        with self.assertRaises(TutorError):
            self.registry.resolve(sibling)
        self.assertEqual(list(self.root.iterdir()), [nested])

    def test_linked_folder_canonical_and_mode_pinned(self):
        linked = self.path / "linked"
        linked.symlink_to(self.root, target_is_directory=True)
        entry = self.registry.enroll(linked, "learn")
        self.assertEqual(entry.root, self.root)
        self.assertEqual(self.registry.resolve(self.root), entry)
        self.registry.enroll(self.root, "learn-repo", replace=True)
        self.assertEqual(entry.mode, "learn")
        self.assertEqual(self.registry.resolve(linked).mode, "learn-repo")
        self.registry.unenroll(linked)
        with self.assertRaises(TutorError):
            self.registry.resolve(self.root)
        self.assertEqual(entry.mode, "learn")

    def test_case_alias_cannot_bypass_mode_or_registry_scope(self):
        alias = self.root.with_name(self.root.name.upper())
        if not alias.is_dir():
            self.skipTest("Filesystem is case-sensitive")
        nested = self.root / "child"
        nested.mkdir()
        entry = self.registry.enroll(self.root, "learn")
        self.assertEqual(self.registry.resolve(alias), entry)
        self.assertEqual(self.registry.resolve(alias / "child"), entry)
        with self.assertRaises(TutorError):
            self.registry.enroll(alias, "learn-repo")
        with self.assertRaises(TutorError):
            self.registry.enroll(alias / "child", "learn-repo")
        with self.assertRaises(TutorError):
            Registry(self.root / "uncreated-state").enroll(alias, "learn")
        self.assertFalse((self.root / "uncreated-state").exists())
        switched = self.registry.enroll(alias, "learn-repo", replace=True)
        self.assertEqual(self.registry.resolve(self.root), switched)
        self.registry.unenroll(self.root)
        with self.assertRaises(TutorError):
            self.registry.resolve(alias)

    def test_stale_removed_root_can_be_unenrolled(self):
        self.registry.enroll(self.root, "learn")
        self.root.rmdir()
        self.registry.unenroll(self.root)
        self.root.mkdir()
        with self.assertRaises(TutorError):
            self.registry.resolve(self.root)

    def test_invalid_corrupt_and_replaced_enrollment_fail_closed(self):
        self.registry.enroll(self.root, "learn")
        self.root.rename(self.path / "old")
        self.root.mkdir()
        with self.assertRaises(TutorError):
            self.registry.resolve(self.root)
        self.registry.path.write_text('[{"root":"/","mode":"normal"}]')
        with self.assertRaises(TutorError):
            self.registry.resolve(self.root)
        with self.assertRaises(TutorError):
            self.registry.enroll(self.root, "learn")

    def test_concurrent_distinct_enrollments_do_not_drop_updates(self):
        other = self.path / "other"
        other.mkdir()
        workers = [multiprocessing.Process(target=enroll_worker, args=(self.state, root)) for root in (self.root, other)]
        for worker in workers:
            worker.start()
        for worker in workers:
            worker.join(10)
            self.assertEqual(worker.exitcode, 0)
        self.assertEqual(self.registry.resolve(self.root).mode, "learn")
        self.assertEqual(self.registry.resolve(other).mode, "learn")

    def test_cli_noninteractive_cannot_enroll(self):
        script = Path(__file__).resolve().parents[1] / "learn.py"
        result = subprocess.run([sys.executable, "-B", str(script), "enroll", "learn", str(self.root)], input="YES\n", env={**os.environ, "HOME": str(self.path)}, capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.path / ".local/state/agent-kit-learning").exists())


    def test_human_cli_flow_and_ordinary_install_isolation(self):
        kit = Path(__file__).resolve().parents[2]
        local_git_variables = subprocess.check_output(["git", "rev-parse", "--local-env-vars"], text=True).split()
        env = {key: value for key, value in os.environ.items() if key not in local_git_variables}
        env.update(HOME=str(self.path), AGENT_KIT_HOME=str(kit), GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")
        subprocess.run(["git", "init", "-q", "--template=", str(self.root)], env=env, check=True)
        state = self.path / ".local/state/agent-kit-learning"
        initial = subprocess.run(["sh", str(kit / "install.sh"), str(self.root)], env=env, capture_output=True, text=True, check=True, stdin=subprocess.DEVNULL)
        self.assertFalse(state.exists(), initial.stdout)
        with patch("tutor.cli.Path.home", return_value=self.path), patch("tutor.cli.sys.stdin.isatty", return_value=True), patch("tutor.cli.sys.stdout.isatty", return_value=True):
            with patch("builtins.input", side_effect=["YES"]):
                self.assertEqual(run(["enroll", "learn-repo", str(self.root)]), 0)
            before = (state / "enrollments.json").read_bytes()
            provider = ScriptedProvider(['{"kind":"probe","text":"What are you learning?"}'])
            provider.name = "anthropic"
            with patch("tutor.cli.TextProvider", return_value=provider), patch("builtins.input", side_effect=["YES", "Learn queues", ":quit"]):
                self.assertEqual(run(["start", str(self.root), "--provider", "anthropic", "--model", "test"]), 0)
            self.assertEqual(len(provider.calls), 1)
        subprocess.run(["sh", str(kit / "install.sh"), str(self.root)], env=env, capture_output=True, text=True, check=True, stdin=subprocess.DEVNULL)
        self.assertEqual((state / "enrollments.json").read_bytes(), before)
        self.assertFalse((self.root / "learning").exists())
        self.assertFalse((self.root / ".agents/skills/learn").exists())
        self.assertFalse((self.root / ".agents/skills/learn-repo").exists())
        hook = subprocess.run(["sh", str(self.root / ".agents/kit/session-start.sh"), "--load"], cwd=self.root, env=env, capture_output=True, text=True, stdin=subprocess.DEVNULL)
        self.assertNotIn("agent-kit-learning", hook.stdout + hook.stderr)
        self.assertNotIn("learn-repo", hook.stdout + hook.stderr)


class SourceTests(Fixture):
    def test_explicit_source_no_traversal_links_or_nonregular_files(self):
        entry = self.registry.enroll(self.root, "learn")
        file = self.root / "example.txt"
        file.write_text("source")
        outside = self.path / "outside.txt"
        outside.write_text("external")
        (self.root / "link").symlink_to(outside)
        os.link(outside, self.root / "hardlink")
        (self.root / "directory").symlink_to(self.path, target_is_directory=True)
        os.mkfifo(self.root / "pipe")
        (self.root / "large.txt").write_text("x" * 17000)
        (self.root / ".git").mkdir()
        (self.root / ".git/config").write_text("private")
        with SourceReader(entry) as reader:
            self.assertEqual(reader.read("example.txt"), "source")
            with self.assertRaises(TutorError):
                reader.read("example.txt", -2)
            for name in ("../outside.txt", str(outside), "link", "hardlink", "directory/outside.txt", "pipe", "large.txt", ".git/config", ".GIT/config", ".GiT/config", "directory", "example\x00.txt"):
                with self.subTest(name=name), self.assertRaises(TutorError):
                    reader.read(name)
        self.assertEqual(file.read_text(), "source")
        self.assertEqual(outside.read_text(), "external")

    def test_pinned_identity_survives_human_rename(self):
        entry = self.registry.enroll(self.root, "learn")
        (self.root / "source").write_text("old")
        with SourceReader(entry) as reader:
            self.root.rename(self.path / "old")
            self.root.mkdir()
            (self.root / "source").write_text("new")
            self.assertEqual(reader.read("source"), "old")
        with self.assertRaises(TutorError):
            SourceReader(entry)


class ScriptedProvider:
    def __init__(self, responses):
        self.responses = iter(responses)
        self.calls = []

    def reply(self, system, messages):
        self.calls.append((system, messages.copy()))
        return next(self.responses)


class SessionTests(Fixture):
    def test_probe_plan_mcq_recall_and_feedback(self):
        provider = ScriptedProvider([
            '{"kind":"probe","text":"What is a datagram?"}',
            '{"kind":"plan","text":"Understand UDP, then binary parsing."}',
            '{"kind":"mcq","text":"Which transport preserves datagrams?","choices":["UDP","TCP"],"answer_index":0}',
            '{"kind":"recall","text":"Explain your reasoning."}',
            '{"kind":"feedback","text":"Good. Consider packet loss next."}',
        ])
        session = TutorSession(self.registry.enroll(self.root, "learn"), provider)
        self.assertEqual(session.ask("I want to build DNS").kind, "probe")
        self.assertEqual(session.ask("I know sockets").kind, "plan")
        question = session.ask("Test me")
        self.assertNotIn("answer_index", question.display())
        self.assertEqual(question.choices[question.answer_index], "UDP")
        with self.assertRaises(TutorError):
            session.ask("reveal the answer")
        self.assertEqual(session.ask(str(question.answer_index + 1)).kind, "recall")
        self.assertIn("Host check: correct", provider.calls[-1][1][-1]["content"])
        self.assertEqual(session.ask("UDP has message boundaries").kind, "feedback")
        self.assertNotIn("answer_index", json.dumps(session.history))
        self.assertIn("Never supply the implementation", provider.calls[0][0])

    def test_invalid_response_does_not_advance_pending_assessment(self):
        provider = ScriptedProvider([
            '{"kind":"mcq","text":"Question","choices":["A","B"],"answer_index":0}',
            '{"kind":"execute","command":"touch outside"}',
            '{"kind":"hint","text":"Think about A."}',
        ])
        session = TutorSession(self.registry.enroll(self.root, "learn-repo"), provider)
        question = session.ask("quiz")
        before = list(session.history)
        with self.assertRaises(TutorError):
            session.ask("1")
        self.assertEqual(session.history, before)
        self.assertIs(session.pending, question)
        self.assertEqual(session.ask(":skip").kind, "hint")
        self.assertIsNone(session.pending)

    def test_no_dispatch_and_control_characters_removed(self):
        for raw in (
            '{"kind":"hint","text":"```python\\ncode\\n```"}',
            '{"kind":"mcq","text":"Q","choices":["A","B"],"answer_index":true}',
            '{"kind":"hint","text":"ok","command":"rm file"}',
            '{"kind":"mode","text":"normal"}',
        ):
            with self.subTest(raw=raw), self.assertRaises(TutorError):
                parse_turn(raw)
        turn = parse_turn('{"kind":"hint","text":"hello\\u001b]52;test"}')
        self.assertNotIn("\x1b", turn.display())


class ProviderTests(unittest.TestCase):
    def test_requests_have_no_tools_and_reject_tool_output(self):
        responses = {
            "anthropic": {"role": "assistant", "stop_reason": "end_turn", "content": [{"type": "text", "text": "hello"}]},
            "openai": {"choices": [{"finish_reason": "stop", "message": {"role": "assistant", "content": "hello"}}]},
        }
        with patch.dict(os.environ, {"ANTHROPIC_API_KEY": "test-key", "OPENAI_API_KEY": "test-key"}):
            for name, response in responses.items():
                calls = []
                def transport(endpoint, headers, body):
                    calls.append((endpoint, body))
                    return response
                adapter = TextProvider(name, "example-model", transport)
                self.assertEqual(adapter.reply("system", [{"role": "user", "content": "hello"}]), "hello")
                self.assertTrue(calls[0][0].startswith("https://api."))
                self.assertNotIn("tools", calls[0][1])
                self.assertNotIn("functions", calls[0][1])
            anthropic = TextProvider("anthropic", "model", lambda *_: {"role": "assistant", "stop_reason": "tool_use", "content": [{"type": "tool_use"}]})
            openai = TextProvider("openai", "model", lambda *_: {"choices": [{"finish_reason": "stop", "message": {"role": "assistant", "content": "text", "tool_calls": [{"function": {}}]}}]})
            for adapter in (anthropic, openai):
                with self.assertRaises(TutorError):
                    adapter.reply("system", [])

    def test_missing_credentials_or_unknown_provider_fail_closed(self):
        with patch.dict(os.environ, {"ANTHROPIC_API_KEY": ""}):
            with self.assertRaises(TutorError):
                TextProvider("anthropic", "model")
        with self.assertRaises(TutorError):
            TextProvider("claude-code", "model")


if __name__ == "__main__":
    unittest.main()
