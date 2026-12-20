"""Source-grounded project and repository workflows, persistence and public fetch."""

import hashlib
import json
import socket
import sys
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from test_runtime import Fixture, ScriptedProvider
from tutor.checkpoint import CheckpointConflict, CheckpointStore
from tutor.cli import run
from tutor.enrollment import Registry, TutorError
from tutor.references import MAX_DOWNLOAD, PinnedHTTPSConnection, excerpt, fetch_public_text, public_addresses, public_url
from tutor.sources import SourceReader
from tutor.workflow import Workflow


class WorkflowTests(Fixture):
    def test_dns_project_plan_source_citations_and_resume_pending_assessment(self):
        entry = self.registry.enroll(self.root, "learn")
        provider = ScriptedProvider([
            '{"kind":"probe","text":"What is UDP?"}',
            '{"kind":"plan","text":"Work from networking to binary parsing.","milestones":["Receive UDP packets","Parse the DNS header"]}',
            '{"kind":"hint","text":"What does the transaction identifier tell you?","citations":[{"source":"S1","line":2}]}',
            '{"kind":"mcq","text":"What preserves message boundaries?","choices":["TCP","UDP"],"answer_index":1,"citations":[{"source":"S1","line":1}]}',
        ])
        workflow = Workflow(entry, provider)
        store = CheckpointStore(self.registry, entry)
        self.assertIsNone(store.load())
        workflow.ask("Build a DNS server")
        workflow.ask("I understand sockets")
        self.assertEqual(workflow.milestones, ["Receive UDP packets", "Parse the DNS header"])
        workflow.advance()
        source = workflow.attach_many([("web", "https://www.rfc-editor.org/rfc/rfc1035.txt", "DNS datagrams\nHeader includes a transaction identifier", 1, None)])[0]
        turn = workflow.ask("Review the RFC excerpt", [source.identifier])
        self.assertIn("[S1:2]", turn.display())
        self.assertIn("Header includes", provider.calls[-1][1][0]["content"])
        pending = workflow.ask("Quiz me")
        store.save(workflow)
        resume_provider = ScriptedProvider(['{"kind":"recall","text":"Explain why."}'])
        resumed = Workflow(entry, resume_provider)
        reopened = CheckpointStore(self.registry, entry)
        resumed.restore(reopened.load())
        self.assertEqual(resumed.goal, "Build a DNS server")
        self.assertEqual(resumed.completed, 1)
        self.assertEqual(resumed.session.pending.display(), pending.display())
        self.assertEqual(resumed.session.pending.answer_index, pending.answer_index)
        resumed.ask(str(pending.answer_index + 1))
        self.assertIn("Host check: correct", resume_provider.calls[-1][1][-1]["content"])
        reopened.save(resumed)
        self.assertFalse(any(self.root.iterdir()))
        self.assertEqual(store.path.stat().st_mode & 0o777, 0o600)

    def test_repo_mastery_compare_actual_source_reject_fabricated_citation_and_stale_doc(self):
        entry = self.registry.enroll(self.root, "learn-repo")
        (self.root / "learning-doc.md").write_text("Retries are unlimited.\n")
        (self.root / "worker.py").write_text("MAX_RETRIES = 3\n")
        provider = ScriptedProvider([
            '{"kind":"plan","text":"Study request flow.","milestones":["Understand worker retries"]}',
            '{"kind":"feedback","text":"Incorrect citation","citations":[{"source":"S2","line":9}]}',
            '{"kind":"feedback","text":"The doc claims unlimited retries; the implementation sets three.","citations":[{"source":"S1","line":1},{"source":"S2","line":1}]}',
        ])
        workflow = Workflow(entry, provider)
        workflow.ask("Master the worker system")
        with SourceReader(entry) as reader:
            selections = [("local", path, reader.read(path, MAX_DOWNLOAD), 1, None) for path in ("learning-doc.md", "worker.py")]
            workflow.attach_many(selections)
        before = list(workflow.session.history)
        with self.assertRaises(TutorError):
            workflow.ask("Compare", ["S1", "S2"])
        self.assertEqual(workflow.session.history, before)
        turn = workflow.ask("Compare", ["S1", "S2"])
        self.assertIn("[S1:1]", turn.display())
        self.assertIn("[S2:1]", turn.display())
        checkpoint = CheckpointStore(self.registry, entry)
        checkpoint.load()
        checkpoint.save(workflow)
        (self.root / "worker.py").write_text("MAX_RETRIES = 5\n")
        resumed = Workflow(entry, ScriptedProvider([]))
        resumed.restore(CheckpointStore(self.registry, entry).load())
        with SourceReader(entry) as reader:
            self.assertEqual(resumed.revalidate(reader), ["worker.py"])
        self.assertNotIn("S2", resumed.references)
        self.assertFalse(resumed.session.history)
        self.assertEqual(resumed.goal, "Master the worker system")
        self.assertEqual((self.root / "learning-doc.md").read_text(), "Retries are unlimited.\n")

    def test_checkpoint_conflict_mode_switch_and_reenrollment_are_isolated(self):
        entry = self.registry.enroll(self.root, "learn")
        first = CheckpointStore(self.registry, entry)
        second = CheckpointStore(self.registry, entry)
        first.load()
        second.load()
        workflow = Workflow(entry, ScriptedProvider(['{"kind":"probe","text":"What do you know?"}']))
        workflow.ask("Learn networking")
        first.save(workflow)
        with self.assertRaises(CheckpointConflict):
            second.save(workflow)
        switched = self.registry.enroll(self.root, "learn-repo", replace=True)
        self.assertEqual(switched.identifier, entry.identifier)
        self.assertIsNone(CheckpointStore(self.registry, switched).load())
        back = self.registry.enroll(self.root, "learn", replace=True)
        self.assertEqual(CheckpointStore(self.registry, back).load()["goal"], "Learn networking")
        self.registry.unenroll(self.root)
        replacement = self.registry.enroll(self.root, "learn")
        self.assertNotEqual(replacement.identifier, entry.identifier)
        self.assertIsNone(CheckpointStore(self.registry, replacement).load())

    def test_human_cli_public_reference_and_resume_without_network_replay(self):
        state = self.path / ".local/state/agent-kit-learning"
        provider = ScriptedProvider([
            '{"kind":"plan","text":"Begin with packets.","milestones":["Receive UDP packets","Read a header"]}',
            '{"kind":"hint","text":"Find the transaction identifier.","citations":[{"source":"S1","line":1}]}',
        ])
        provider.name = "anthropic"
        with mock.patch("tutor.cli.Path.home", return_value=self.path), mock.patch("tutor.cli.sys.stdin.isatty", return_value=True), mock.patch("tutor.cli.sys.stdout.isatty", return_value=True):
            with mock.patch("builtins.input", side_effect=["YES"]):
                self.assertEqual(run(["enroll", "learn", str(self.root)]), 0)
            with mock.patch("tutor.cli.TextProvider", return_value=provider), mock.patch("tutor.cli.fetch_public_text", return_value="DNS transaction identifier") as fetch, mock.patch("builtins.input", side_effect=["YES", "Build DNS", ":url https://example.com/rfc", "YES", ":advance", "YES", ":quit"]):
                self.assertEqual(run(["start", str(self.root), "--provider", "anthropic", "--model", "test"]), 0)
                fetch.assert_called_once_with("https://example.com/rfc")
            resumed = ScriptedProvider([])
            resumed.name = "anthropic"
            with mock.patch("tutor.cli.TextProvider", return_value=resumed), mock.patch("tutor.cli.fetch_public_text") as fetch, mock.patch("builtins.input", side_effect=["YES", ":status", ":quit"]):
                self.assertEqual(run(["start", str(self.root), "--provider", "anthropic", "--model", "test"]), 0)
                fetch.assert_not_called()
                self.assertFalse(resumed.calls)
        registry = Registry(state)
        checkpoint = CheckpointStore(registry, registry.resolve(self.root)).load()
        self.assertEqual(checkpoint["completed"], 1)
        self.assertEqual(checkpoint["references"][0]["locator"], "https://example.com/rfc")
        self.assertFalse(any(self.root.iterdir()))

    def test_cli_discards_answer_to_assessment_invalidated_by_source_change(self):
        (self.root / "worker.py").write_text("RETRIES = 3\n")
        state = self.path / ".local/state/agent-kit-learning"
        provider = ScriptedProvider([
            '{"kind":"probe","text":"What do you know about retries?"}',
            '{"kind":"mcq","text":"What is the configured limit?","choices":["3","5"],"answer_index":0,"citations":[{"source":"S1","line":1}]}',
        ])
        provider.name = "anthropic"
        inputs = iter(["YES", "Understand retries", ":read worker.py", "YES", "1", ":quit"])
        def human_input(_prompt):
            value = next(inputs)
            if value == "1":
                (self.root / "worker.py").write_text("RETRIES = 5\n")
            return value
        with mock.patch("tutor.cli.Path.home", return_value=self.path), mock.patch("tutor.cli.sys.stdin.isatty", return_value=True), mock.patch("tutor.cli.sys.stdout.isatty", return_value=True):
            with mock.patch("builtins.input", side_effect=["YES"]):
                run(["enroll", "learn-repo", str(self.root)])
            with mock.patch("tutor.cli.TextProvider", return_value=provider), mock.patch("builtins.input", side_effect=human_input):
                self.assertEqual(run(["start", str(self.root), "--provider", "anthropic", "--model", "test"]), 0)
        self.assertEqual(len(provider.calls), 2)
        registry = Registry(state)
        saved = CheckpointStore(registry, registry.resolve(self.root)).load()
        self.assertIsNone(saved["pending"])
        self.assertEqual(saved["history"], [])
        self.assertEqual(saved["references"], [])

    def test_cli_discards_free_recall_answer_after_source_change(self):
        (self.root / "worker.py").write_text("RETRIES = 3\n")
        state = self.path / ".local/state/agent-kit-learning"
        provider = ScriptedProvider([
            '{"kind":"probe","text":"What do you know about retries?"}',
            '{"kind":"recall","text":"Explain the configured limit in your own words.","citations":[{"source":"S1","line":1}]}',
        ])
        provider.name = "anthropic"
        inputs = iter(["YES", "Understand retries", ":read worker.py", "YES", "It retries three times", ":quit"])
        def human_input(_prompt):
            value = next(inputs)
            if value == "It retries three times":
                (self.root / "worker.py").write_text("RETRIES = 5\n")
            return value
        with mock.patch("tutor.cli.Path.home", return_value=self.path), mock.patch("tutor.cli.sys.stdin.isatty", return_value=True), mock.patch("tutor.cli.sys.stdout.isatty", return_value=True):
            with mock.patch("builtins.input", side_effect=["YES"]):
                run(["enroll", "learn-repo", str(self.root)])
            with mock.patch("tutor.cli.TextProvider", return_value=provider), mock.patch("builtins.input", side_effect=human_input):
                self.assertEqual(run(["start", str(self.root), "--provider", "anthropic", "--model", "test"]), 0)
        self.assertEqual(len(provider.calls), 2)
        registry = Registry(state)
        saved = CheckpointStore(registry, registry.resolve(self.root)).load()
        self.assertEqual(saved["history"], [])
        self.assertEqual(saved["references"], [])

    def test_adapted_curriculum_preserves_completed_tasks(self):
        entry = self.registry.enroll(self.root, "learn")
        provider = ScriptedProvider([
            '{"kind":"plan","text":"First design","milestones":["UDP","Header"]}',
            '{"kind":"plan","text":"Fill a gap","milestones":["Byte order","Header"]}',
        ])
        workflow = Workflow(entry, provider)
        workflow.ask("Build DNS")
        workflow.advance()
        workflow.ask("I am confused about binary fields")
        self.assertEqual(workflow.milestones, ["UDP", "Byte order", "Header"])
        self.assertEqual(workflow.completed, 1)

    def test_local_snapshot_line_numbers_and_restore_crosscheck(self):
        path = self.root / "code.py"
        path.write_bytes('x = "a\u2028b\v\f"\r\nretry = 3\r\n'.encode())
        entry = self.registry.enroll(self.root, "learn-repo")
        workflow = Workflow(entry, ScriptedProvider(['{"kind":"probe","text":"What is a retry?"}']))
        workflow.ask("Understand retries")
        with SourceReader(entry) as reader:
            source = reader.read("code.py")
            reference = workflow.attach_many([("local", "code.py", source, 2, 2)])[0]
            self.assertEqual(reference.context()["lines"], ["2: retry = 3"])
            data = workflow.record()
            data["references"][0]["text"] = "retry = 99"
            data["references"][0]["digest"] = hashlib.sha256(b"retry = 99").hexdigest()
            restored = Workflow(entry, ScriptedProvider([]))
            restored.restore(data)
            self.assertEqual(restored.revalidate(reader), ["code.py"])
            self.assertEqual(restored.references, {})

    def test_legacy_registry_identifier_stable_and_corrupt_checkpoint_fails(self):
        entry = self.registry.enroll(self.root, "learn")
        legacy = entry.record()
        del legacy["identifier"]
        self.registry.path.write_text(json.dumps([legacy]))
        first = self.registry.resolve(self.root)
        second = self.registry.resolve(self.root)
        self.assertEqual(first.identifier, second.identifier)
        store = CheckpointStore(self.registry, first)
        store.path.write_text("null")
        with self.assertRaises(TutorError):
            store.load()

    def test_reference_budget_and_missing_citations_are_atomic(self):
        entry = self.registry.enroll(self.root, "learn-repo")
        workflow = Workflow(entry, ScriptedProvider(['{"kind":"probe","text":"What do you know?"}', '{"kind":"explain","text":"repo claim"}']))
        workflow.ask("Learn architecture")
        workflow.attach_many([("local", "source.py", "a\nb", 1, None)])
        before = dict(workflow.references)
        with self.assertRaises(TutorError):
            workflow.attach_many([("local", "extra.py", "c", 1, None), ("local", "huge.py", "x" * 17000, 1, None)])
        self.assertEqual(workflow.references, before)
        with self.assertRaises(TutorError):
            workflow.ask("Explain source", ["S1"])
        self.assertEqual(len(workflow.session.history), 2)


class FakeResponse:
    def __init__(self, status=200, body=b"plain text", media="text/plain", encoding="identity"):
        self.status = status
        self.body = body
        self.headers = {"Content-Type": media, "Content-Encoding": encoding}

    def getheader(self, name, default=None):
        return self.headers.get(name, default)

    def read(self, size):
        return self.body[:size]


class FakeConnection:
    def __init__(self, response):
        self.response = response
        self.requests = []
        self.closed = False

    def request(self, method, path, headers):
        self.requests.append((method, path, headers))

    def getresponse(self):
        return self.response

    def close(self):
        self.closed = True


class ExternalTests(Fixture):
    def test_public_fetch_does_not_follow_redirects_or_accept_private_hosts(self):
        for address in ("127.0.0.1", "10.0.0.4", "169.254.169.254", "::1", "ff02::1", "fec0::1", "2002:7f00:1::"):
            with mock.patch("socket.getaddrinfo", return_value=[(socket.AF_INET, socket.SOCK_STREAM, 6, "", (address, 443))]):
                with self.assertRaises(TutorError):
                    public_addresses("fixture.example")
        for url in ("http://example.com", "https://user:pass@example.com/", "https://example.com:444/"):
            with self.assertRaises(TutorError):
                public_url(url)
        connection = FakeConnection(FakeResponse(status=302))
        with self.assertRaises(TutorError):
            fetch_public_text("https://example.com", lambda *_: connection, lambda _: ["8.8.8.8"])
        self.assertEqual(len(connection.requests), 1)
        self.assertTrue(connection.closed)

    def test_dns_mixed_answer_is_denied_and_connection_pins_public_ip(self):
        mixed = [(socket.AF_INET, socket.SOCK_STREAM, 6, "", (address, 443)) for address in ("8.8.8.8", "127.0.0.1")]
        with mock.patch("socket.getaddrinfo", return_value=mixed), self.assertRaises(TutorError):
            public_addresses("example.com")
        connection = PinnedHTTPSConnection("example.com", ["8.8.8.8"])
        raw = mock.Mock()
        wrapped = mock.Mock()
        with mock.patch("socket.create_connection", return_value=raw) as dial, mock.patch.object(connection._context, "wrap_socket", return_value=wrapped) as tls:
            connection.connect()
            dial.assert_called_once_with(("8.8.8.8", 443), 15)
            tls.assert_called_once_with(raw, server_hostname="example.com")
            self.assertIs(connection.sock, wrapped)
        connection.close()

    def test_github_source_text_and_html_extraction_and_bounded_data(self):
        self.assertEqual(public_url("https://github.com/owner/repo"), ("https://api.github.com/repos/owner/repo/readme", True))
        self.assertEqual(public_url("https://github.com/owner/repo/blob/main/src/a.py")[0], "https://raw.githubusercontent.com/owner/repo/main/src/a.py")
        connection = FakeConnection(FakeResponse(body=b"<p>DNS header</p><script>secret()</script>", media="text/html"))
        self.assertEqual(fetch_public_text("https://example.com/doc", lambda *_: connection, lambda _: ["8.8.8.8"]), "DNS header")
        self.assertEqual(excerpt("one\ntwo\nthree", 2, 3), "two\nthree")
        connection = FakeConnection(FakeResponse(body=b"x" * (MAX_DOWNLOAD + 1)))
        with self.assertRaises(TutorError):
            fetch_public_text("https://example.com/large", lambda *_: connection, lambda _: ["8.8.8.8"])
