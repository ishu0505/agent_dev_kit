"""Tests for SessionLock and the localhost-only tutor Web UI server."""

import http.client
import json
import os
import sys
import tempfile
import threading
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from tutor.checkpoint import CheckpointStore
from tutor.enrollment import Registry
from tutor.enrollment_errors import TutorError
from tutor.evidence import EvidenceStore
from tutor.graph import ConceptGraphStore
from tutor.lock import SessionLock
from tutor.sources import SourceReader
from tutor.web import MAX_REQUEST_BYTES, create_web_server
from tutor.workflow import Workflow


class ScriptedProvider:
    """Offline fake provider returning scripted JSON responses."""

    def __init__(self, responses):
        self.name = "fake-provider"
        self._responses = list(responses)
        self.calls = []

    def reply(self, system, messages):
        self.calls.append((system, messages))
        if not self._responses:
            raise AssertionError("ScriptedProvider ran out of responses.")
        return self._responses.pop(0)

    def usage_summary(self):
        return {
            "calls": len(self.calls),
            "input_tokens": len(self.calls) * 100,
            "output_tokens": len(self.calls) * 40,
            "total_latency_ms": len(self.calls) * 12,
        }


def _raw_http(port, method, path, headers=None, body=None):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
    try:
        hdrs = dict(headers or {})
        if body is not None and isinstance(body, str):
            body = body.encode("utf-8")
        try:
            conn.request(method, path, body=body, headers=hdrs)
        except (BrokenPipeError, ConnectionResetError):
            # Server may reply 413 and close before the client finishes sending an oversized body.
            if body is None:
                raise
        resp = conn.getresponse()
        raw = resp.read()
        return resp.status, dict(resp.getheaders()), raw
    finally:
        conn.close()


class SessionLockTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        root = Path(self.tmp.name)
        self.repo = root / "project"
        self.repo.mkdir()
        self.state_dir = root / "state"
        self.registry = Registry(self.state_dir)
        self.entry = self.registry.enroll(self.repo, "learn")

    def tearDown(self):
        self.tmp.cleanup()

    def test_lock_blocks_second_holder_and_releases_on_exit(self):
        with SessionLock(self.registry, self.entry) as first:
            self.assertTrue(first.path.exists())
            self.assertEqual(first.path.stat().st_mode & 0o777, 0o600)
            with self.assertRaises(TutorError) as ctx:
                SessionLock(self.registry, self.entry).acquire()
            self.assertIn("already active", str(ctx.exception))
        # After release, a new holder can acquire cleanly.
        with SessionLock(self.registry, self.entry):
            pass

    def test_lock_rejects_symlink_and_permissive_file(self):
        target = Path(self.tmp.name) / "decoy.txt"
        target.write_text("decoy", encoding="utf-8")
        lock_path = self.registry.directory / f"lock-{self.entry.identifier}.lock"
        os.symlink(target, lock_path)
        with self.assertRaises(TutorError) as ctx:
            SessionLock(self.registry, self.entry).acquire()
        self.assertIn("symlink", str(ctx.exception).lower())
        lock_path.unlink()

        lock_path.write_text("", encoding="utf-8")
        os.chmod(lock_path, 0o644)
        with self.assertRaises(TutorError):
            SessionLock(self.registry, self.entry).acquire()


class WebUIServerTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        root = Path(self.tmp.name)
        self.repo = root / "project"
        self.repo.mkdir()
        (self.repo / ".git" / "info").mkdir(parents=True)
        (self.repo / ".git" / "info" / "exclude").write_text("# local exclude\n", encoding="utf-8")
        (self.repo / "src").mkdir()
        (self.repo / "src" / "app.py").write_text("def add(a, b):\n    return a + b\n", encoding="utf-8")
        (self.repo / "study_docs").mkdir()
        (self.repo / "study_docs" / "00-brief.agentk.md").write_text(
            "# DNS Brief\nSee https://example.com/rfc1035 and https://example.com/guide.\n",
            encoding="utf-8",
        )
        self.state_dir = root / "state"
        self.registry = Registry(self.state_dir)
        self.entry = self.registry.enroll(self.repo, "learn")
        self._servers = []

    def tearDown(self):
        for server, thread in self._servers:
            server.shutdown()
            thread.join(timeout=3)
            server.server_close()
        self.tmp.cleanup()

    def _start_server(self, responses):
        provider = ScriptedProvider(responses)
        server = create_web_server(self.entry, provider, self.registry)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        self._servers.append((server, thread))
        return server, provider

    def _api(self, server, method, path, payload=None, extra_headers=None):
        headers = {
            "Host": f"127.0.0.1:{server.port}",
            "X-Tutor-Token": server.token,
        }
        body = None
        if payload is not None:
            body = json.dumps(payload).encode("utf-8")
            headers["Content-Type"] = "application/json"
            headers["Content-Length"] = str(len(body))
        if extra_headers:
            headers.update(extra_headers)
        status, resp_headers, raw = _raw_http(server.port, method, path, headers=headers, body=body)
        data = json.loads(raw.decode("utf-8"))
        return status, resp_headers, data

    def test_root_and_api_security_headers_host_origin_token_and_body_limits(self):
        server, _ = self._start_server([])
        port = server.port

        # Missing token on GET /
        status, _, _ = _raw_http(port, "GET", "/", headers={"Host": f"127.0.0.1:{port}"})
        self.assertEqual(status, 403)

        # Wrong token on GET /
        status, _, _ = _raw_http(port, "GET", "/?token=wrong", headers={"Host": f"127.0.0.1:{port}"})
        self.assertEqual(status, 403)

        # DNS rebinding Host header on GET /
        status, _, _ = _raw_http(port, "GET", f"/?token={server.token}", headers={"Host": f"evil.example.com:{port}"})
        self.assertEqual(status, 403)

        # Valid GET /
        status, headers, raw = _raw_http(port, "GET", f"/?token={server.token}", headers={"Host": f"127.0.0.1:{port}"})
        self.assertEqual(status, 200)
        lower_headers = {k.lower(): v for k, v in headers.items()}
        self.assertIn("default-src 'none'", lower_headers["content-security-policy"])
        self.assertIn("frame-ancestors 'none'", lower_headers["content-security-policy"])
        self.assertEqual(lower_headers["x-content-type-options"], "nosniff")
        html_text = raw.decode("utf-8")
        self.assertIn("escapeHtml", html_text)
        self.assertNotIn("https://cdn", html_text)

        # Missing X-Tutor-Token on /api/state
        status, _, _ = _raw_http(port, "GET", "/api/state", headers={"Host": f"127.0.0.1:{port}"})
        self.assertEqual(status, 403)

        # Wrong X-Tutor-Token on /api/state
        status, _, _ = _raw_http(
            port,
            "GET",
            "/api/state",
            headers={"Host": f"127.0.0.1:{port}", "X-Tutor-Token": "wrong"},
        )
        self.assertEqual(status, 403)

        # Foreign Origin on /api/state
        status, _, _ = self._api(server, "GET", "/api/state", extra_headers={"Origin": "https://evil.example.com"})
        self.assertEqual(status, 403)

        # Bad Host on /api/state
        status, _, _ = self._api(server, "GET", "/api/state", extra_headers={"Host": f"evil.example.com:{port}"})
        self.assertEqual(status, 403)

        # Allowed localhost Origin
        status, _, state = self._api(server, "GET", "/api/state", extra_headers={"Origin": f"http://localhost:{port}"})
        self.assertEqual(status, 200)
        self.assertEqual(state["mode"], "learn")
        self.assertTrue(state["study_docs"]["has_brief"])
        self.assertEqual(
            state["study_docs"]["brief_urls"],
            ["https://example.com/rfc1035", "https://example.com/guide"],
        )

        # Oversized body rejected with 413
        big_body = b"x" * (MAX_REQUEST_BYTES + 10)
        status, _, _ = _raw_http(
            port,
            "POST",
            "/api/chat",
            headers={
                "Host": f"127.0.0.1:{port}",
                "X-Tutor-Token": server.token,
                "Content-Length": str(len(big_body)),
            },
            body=big_body,
        )
        self.assertEqual(status, 413)

        # Malformed JSON rejected with 400
        status, _, _ = _raw_http(
            port,
            "POST",
            "/api/chat",
            headers={
                "Host": f"127.0.0.1:{port}",
                "X-Tutor-Token": server.token,
                "Content-Length": "4",
            },
            body=b"{bad",
        )
        self.assertEqual(status, 400)

    def test_chat_mcq_privacy_skip_and_confidence(self):
        responses = [
            json.dumps({
                "kind": "plan",
                "text": "Let's build a DNS server. First check:",
                "milestones": ["Parse header", "Build answer"],
                "concepts": [{"id": "dns-header", "name": "DNS Header", "statement": "Fixed 12-byte header."}],
            }),
            json.dumps({
                "kind": "mcq",
                "text": "How many bytes is a DNS header?",
                "choices": ["8 bytes", "12 bytes", "16 bytes"],
                "answer_index": 1,
                "evidence": {"concept_ids": ["dns-header"]},
            }),
            json.dumps({
                "kind": "feedback",
                "text": "Good check. Explain why it is 12 bytes.",
                "evidence": {"concept_ids": ["dns-header"]},
            }),
            json.dumps({
                "kind": "mcq",
                "text": "What byte order does DNS use?",
                "choices": ["Big-endian", "Little-endian"],
                "answer_index": 0,
                "evidence": {"concept_ids": ["dns-header"]},
            }),
            json.dumps({
                "kind": "explain",
                "text": "We will revisit byte order later.",
            }),
        ]
        server, _ = self._start_server(responses)

        status, _, res = self._api(server, "POST", "/api/chat", {"message": "Build DNS"})
        self.assertEqual(status, 200)
        self.assertEqual(res["state"]["goal"], "Build DNS")
        self.assertEqual(res["state"]["milestones"], ["Parse header", "Build answer"])

        # Ask for MCQ and verify answer_index is NEVER leaked
        status, _, res = self._api(server, "POST", "/api/chat", {"message": "Quiz me"})
        self.assertEqual(status, 200)
        self.assertNotIn("answer_index", json.dumps(res))
        self.assertIsNotNone(res["state"]["pending_mcq"])
        self.assertEqual(len(res["state"]["pending_mcq"]["choices"]), 3)

        status, _, state = self._api(server, "GET", "/api/state")
        self.assertEqual(status, 200)
        self.assertNotIn("answer_index", json.dumps(state))

        # Submit MCQ choice with confidence
        status, _, res = self._api(server, "POST", "/api/chat", {"choice": 1, "confidence": 85})
        self.assertEqual(status, 200)
        self.assertIsNone(res["state"]["pending_mcq"])

        # Trigger another MCQ and skip it
        status, _, res = self._api(server, "POST", "/api/chat", {"message": "Next quiz"})
        self.assertEqual(status, 200)
        self.assertIsNotNone(res["state"]["pending_mcq"])

        status, _, res = self._api(server, "POST", "/api/chat", {"skip": True})
        self.assertEqual(status, 200)
        self.assertIsNone(res["state"]["pending_mcq"])

    def test_attach_file_url_diff_drop_advance_and_revise(self):
        responses = [
            json.dumps({
                "kind": "plan",
                "text": "Plan ready.",
                "milestones": ["Step 1", "Step 2"],
                "concepts": [{"id": "adder", "name": "Adder", "statement": "Adds two numbers."}],
            }),
            json.dumps({
                "kind": "explain",
                "text": "Look at add() in S1.",
                "citations": [{"source": "S1", "line": 1}],
            }),
            json.dumps({
                "kind": "explain",
                "text": "RFC snapshot in S2.",
                "citations": [{"source": "S2", "line": 1}],
            }),
            json.dumps({
                "kind": "hint",
                "text": "Why did you add + 1 in the return statement?",
            }),
            json.dumps({
                "kind": "recall",
                "text": "Explain what Adder guarantees.",
                "evidence": {"concept_ids": ["adder"]},
            }),
        ]
        server, _ = self._start_server(responses)

        status, _, _ = self._api(server, "POST", "/api/chat", {"message": "Learn adder"})
        self.assertEqual(status, 200)

        # attach-file without confirmed: true must fail
        status, _, err = self._api(server, "POST", "/api/attach-file", {"path": "src/app.py"})
        self.assertEqual(status, 400)
        self.assertIn("confirmation", err["error"].lower())

        # attach-file with confirmed: true succeeds
        status, _, res = self._api(server, "POST", "/api/attach-file", {"path": "src/app.py", "confirmed": True})
        self.assertEqual(status, 200)
        self.assertEqual(res["attached"], ["S1"])

        # attach-url with mocked public fetch
        with mock.patch("tutor.web.fetch_public_text", return_value="RFC line 1\nRFC line 2\n"):
            status, _, res = self._api(
                server,
                "POST",
                "/api/attach-url",
                {"url": "https://example.com/rfc1035", "confirmed": True},
            )
            self.assertEqual(status, 200)
            self.assertEqual(res["attached"], ["S2"])

        # diff with no changes
        status, _, res = self._api(server, "POST", "/api/diff", {"source_id": "S1", "confirmed": True})
        self.assertEqual(status, 200)
        self.assertFalse(res["changed"])

        # edit file and diff again
        (self.repo / "src" / "app.py").write_text("def add(a, b):\n    return a + b + 1\n", encoding="utf-8")
        status, _, res = self._api(server, "POST", "/api/diff", {"source_id": "S1", "confirmed": True})
        self.assertEqual(status, 200)
        self.assertTrue(res["changed"])

        # drop S2
        status, _, res = self._api(server, "POST", "/api/drop-source", {"source_id": "S2"})
        self.assertEqual(status, 200)
        self.assertEqual([r["id"] for r in res["state"]["references"]], ["S1"])

        # advance requires confirmation
        status, _, _ = self._api(server, "POST", "/api/advance", {})
        self.assertEqual(status, 400)
        status, _, res = self._api(server, "POST", "/api/advance", {"confirmed": True})
        self.assertEqual(status, 200)
        self.assertEqual(res["state"]["completed"], 1)

        # revise starts retrieval practice on 'adder'
        status, _, res = self._api(server, "POST", "/api/revise", {"concept_id": "adder"})
        self.assertEqual(status, 200)
        self.assertEqual(res["target"]["concept_id"], "adder")

    def test_load_brief_study_doc_traversal_and_save_note_append_replace_symlink(self):
        responses = [
            json.dumps({
                "kind": "plan",
                "text": "Synthesized roadmap from brief.",
                "milestones": ["Read RFC", "Build UDP socket"],
                "citations": [{"source": "S1", "line": 1}],
            }),
        ]
        server, _ = self._start_server(responses)

        # Load brief requires confirmation
        status, _, _ = self._api(server, "POST", "/api/load-brief", {})
        self.assertEqual(status, 400)

        status, _, res = self._api(server, "POST", "/api/load-brief", {"confirmed": True})
        self.assertEqual(status, 200)
        self.assertEqual(res["attached"], ["S1"])
        self.assertEqual(res["state"]["milestones"], ["Read RFC", "Build UDP socket"])

        # Read valid study doc
        status, _, doc = self._api(server, "GET", "/api/study-doc?name=00-brief.agentk.md")
        self.assertEqual(status, 200)
        self.assertIn("DNS Brief", doc["content"])

        # Path traversal rejected
        for bad_name in ("../src/app.py", "..%2Fsrc%2Fapp.py", "notes.md", ".hidden.agentk.md"):
            status, _, _ = self._api(server, "GET", f"/api/study-doc?name={bad_name}")
            self.assertEqual(status, 400)

        # Save note: create, append (default), then replace
        status, _, _ = self._api(server, "POST", "/api/save-note", {"slug": "01-arch", "title": "Init", "body": "First"})
        self.assertEqual(status, 400)

        status, _, res = self._api(
            server,
            "POST",
            "/api/save-note",
            {"slug": "01-arch", "title": "Init", "body": "First paragraph.", "confirmed": True},
        )
        self.assertEqual(status, 200)
        self.assertEqual(res["saved"], "01-arch.agentk.md")
        self.assertEqual(res["mode"], "append")

        status, _, res = self._api(
            server,
            "POST",
            "/api/save-note",
            {"slug": "01-arch", "title": "Follow-up", "body": "Second paragraph.", "confirmed": True},
        )
        self.assertEqual(status, 200)
        saved_text = (self.repo / "study_docs" / "01-arch.agentk.md").read_text(encoding="utf-8")
        self.assertIn("First paragraph.", saved_text)
        self.assertIn("## Follow-up", saved_text)
        self.assertIn("Second paragraph.", saved_text)

        # Verify .git/info/exclude was updated
        exclude_text = (self.repo / ".git" / "info" / "exclude").read_text(encoding="utf-8")
        self.assertIn("study_docs/", exclude_text)

        # Replace mode overwrites cleanly
        status, _, res = self._api(
            server,
            "POST",
            "/api/save-note",
            {"slug": "01-arch", "title": "Clean", "body": "Replaced body.", "replace": True, "confirmed": True},
        )
        self.assertEqual(status, 200)
        self.assertEqual(res["mode"], "replace")
        replaced_text = (self.repo / "study_docs" / "01-arch.agentk.md").read_text(encoding="utf-8")
        self.assertNotIn("First paragraph.", replaced_text)
        self.assertIn("Replaced body.", replaced_text)

        # Symlink inside study_docs/ must be rejected on both read and write
        outside = Path(self.tmp.name) / "secret.txt"
        outside.write_text("TOP SECRET", encoding="utf-8")
        symlink_note = self.repo / "study_docs" / "99-escape.agentk.md"
        os.symlink(outside, symlink_note)

        status, _, _ = self._api(server, "GET", "/api/study-doc?name=99-escape.agentk.md")
        self.assertEqual(status, 400)
        status, _, _ = self._api(
            server,
            "POST",
            "/api/save-note",
            {"slug": "99-escape", "title": "Nope", "body": "Overwrite attempt", "replace": True, "confirmed": True},
        )
        self.assertEqual(status, 400)
        self.assertEqual(outside.read_text(encoding="utf-8"), "TOP SECRET")

    def test_roundtrip_resume_between_web_ui_and_terminal_workflow(self):
        # 1. Start Web UI, create goal + milestone + attach file
        web_responses = [
            json.dumps({
                "kind": "plan",
                "text": "Web plan created.",
                "milestones": ["Milestone A", "Milestone B"],
            }),
            json.dumps({
                "kind": "explain",
                "text": "Explained S1.",
                "citations": [{"source": "S1", "line": 1}],
            }),
        ]
        server, _ = self._start_server(web_responses)
        status, _, _ = self._api(server, "POST", "/api/chat", {"message": "Shared goal"})
        self.assertEqual(status, 200)
        status, _, _ = self._api(server, "POST", "/api/attach-file", {"path": "src/app.py", "confirmed": True})
        self.assertEqual(status, 200)

        # Shut down via /api/shutdown
        status, _, data = self._api(server, "POST", "/api/shutdown", {})
        self.assertEqual(status, 200)
        self.assertEqual(data["status"], "shutting_down")

        # 2. Resume in terminal Workflow using CheckpointStore
        checkpoint = CheckpointStore(self.registry, self.entry)
        saved = checkpoint.load()
        self.assertIsNotNone(saved)
        term_provider = ScriptedProvider([
            json.dumps({"kind": "hint", "text": "Terminal turn reply."}),
        ])
        wf = Workflow(
            self.entry,
            term_provider,
            evidence_store=EvidenceStore(self.registry, self.entry),
            graph_store=ConceptGraphStore(self.registry),
            checkpoint_store=checkpoint,
        )
        with SourceReader(self.entry) as reader:
            wf.load_memory(reader)
            wf.restore(saved)
            self.assertEqual(wf.goal, "Shared goal")
            self.assertEqual(wf.milestones, ["Milestone A", "Milestone B"])
            self.assertIn("S1", wf.references)
            wf.ask("Terminal follow-up")
            wf.advance()
            checkpoint.save(wf)

        # 3. Resume back in a fresh Web UI server and verify terminal updates are visible
        server2, _ = self._start_server([])
        status, _, state = self._api(server2, "GET", "/api/state")
        self.assertEqual(status, 200)
        self.assertEqual(state["goal"], "Shared goal")
        self.assertEqual(state["completed"], 1)
        self.assertTrue(any("Terminal turn reply." in m["content"] for m in state["history"]))

    def test_interrogate_adversarial_probes_smuggling_symlink_dir_xss_and_concurrent_lock(self):
        import socket
        import subprocess

        # 1. Concurrent cross-process SessionLock race
        script = (
            "import sys; sys.path.insert(0, sys.argv[1]); "
            "from tutor.enrollment import Registry; from tutor.lock import SessionLock; "
            "reg = Registry(sys.argv[2]); entry = reg.resolve(sys.argv[3]); "
            "lock = SessionLock(reg, entry); lock.acquire(); print('LOCKED', flush=True); "
            "sys.stdin.readline(); lock.release()"
        )
        proc = subprocess.Popen(
            [sys.executable, "-B", "-c", script, str(Path(__file__).resolve().parents[1]), str(self.state_dir), str(self.repo)],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        try:
            self.assertEqual(proc.stdout.readline().strip(), "LOCKED")
            with self.assertRaises(TutorError) as ctx:
                SessionLock(self.registry, self.entry).acquire()
            self.assertIn("already active", str(ctx.exception))
        finally:
            proc.stdin.write("\n")
            proc.stdin.flush()
            proc.wait(timeout=5)
            proc.stdin.close()
            proc.stdout.close()
            proc.stderr.close()

        # 2. Duplicate Host header smuggling rejected with 403
        server, _ = self._start_server([
            json.dumps({
                "kind": "explain",
                "text": "Safe payload <script>alert(1)</script> and `<img src=x onerror=alert(1)>`.",
            }),
        ])
        raw_req = (
            f"GET /api/state HTTP/1.1\r\n"
            f"Host: 127.0.0.1:{server.port}\r\n"
            f"Host: evil.example.com:{server.port}\r\n"
            f"X-Tutor-Token: {server.token}\r\n"
            f"Connection: close\r\n\r\n"
        ).encode("ascii")
        with socket.create_connection(("127.0.0.1", server.port), timeout=5) as sock:
            sock.sendall(raw_req)
            resp_bytes = sock.recv(4096)
        self.assertTrue(resp_bytes.startswith(b"HTTP/1.1 403"))

        # 3. XSS payload stored as plain text; web_ui.html escapes before formatting
        status, _, res = self._api(server, "POST", "/api/chat", {"message": "Test <script>alert(1)</script>"})
        self.assertEqual(status, 200)
        self.assertIn("<script>alert(1)</script>", res["turn"]["text"])
        ui_html = (Path(__file__).resolve().parents[1] / "tutor" / "web_ui.html").read_text(encoding="utf-8")
        # Verify escapeHtml is called inside renderSafeMarkdown before any HTML tags are inserted
        self.assertIn("const escaped = escapeHtml(rawText);", ui_html)
        self.assertNotIn("document.write", ui_html)
        self.assertNotIn("eval(", ui_html)

        # 4. Symlinked study_docs/ directory does not crash /api/state, and rejects read/write
        import shutil
        outside_dir = Path(self.tmp.name) / "outside_docs"
        outside_dir.mkdir()
        (outside_dir / "00-brief.agentk.md").write_text("SECRET OUTSIDE", encoding="utf-8")
        shutil.rmtree(self.repo / "study_docs")
        os.symlink(outside_dir, self.repo / "study_docs")

        status, _, state = self._api(server, "GET", "/api/state")
        self.assertEqual(status, 200)
        self.assertEqual(state["study_docs"]["files"], [])
        self.assertFalse(state["study_docs"]["has_brief"])

        status, _, _ = self._api(server, "GET", "/api/study-doc?name=00-brief.agentk.md")
        self.assertEqual(status, 400)
        status, _, _ = self._api(
            server,
            "POST",
            "/api/save-note",
            {"slug": "01-test", "title": "T", "body": "B", "confirmed": True},
        )
        self.assertEqual(status, 400)
        self.assertFalse((outside_dir / "01-test.agentk.md").exists())

        # 5. Standalone learning/web.py refuses non-TTY invocation cleanly
        web_entry = Path(__file__).resolve().parents[1] / "web.py"
        non_tty = subprocess.run(
            [sys.executable, "-B", str(web_entry), str(self.repo), "--provider", "anthropic", "--state-dir", str(self.state_dir)],
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=5,
        )
        self.assertNotEqual(non_tty.returncode, 0)
        self.assertIn("interactive terminal", non_tty.stderr.lower())

    def test_phase_api_hint_ladder_and_web_ui_ux_overhaul(self):
        responses = [
            json.dumps({
                "kind": "plan",
                "text": "Plan created.",
                "milestones": ["Sub-goal 1", "Sub-goal 2"],
            }),
            json.dumps({"kind": "hint", "text": "L1 invariant hint."}),
            json.dumps({"kind": "hint", "text": "L2 API name hint."}),
            json.dumps({"kind": "hint", "text": "L3 plain-English pseudocode outline."}),
            json.dumps({
                "kind": "explain",
                "text": "Drafted note.",
                "note_draft": {"slug": "02-subgoal", "title": "Subgoal Note", "body": "One clear sentence."},
            }),
        ]
        server, _ = self._start_server(responses)

        # Initial state has phase_status = planning
        status, _, state = self._api(server, "GET", "/api/state")
        self.assertEqual(status, 200)
        self.assertIn("phase_status", state)
        self.assertEqual(state["phase_status"]["phase"], "planning")

        # Set goal + milestones -> learning
        status, _, res = self._api(server, "POST", "/api/chat", {"message": "Build server"})
        self.assertEqual(status, 200)
        self.assertEqual(res["state"]["phase_status"]["phase"], "learning")

        # POST /api/phase valid + invalid
        status, _, res = self._api(server, "POST", "/api/phase", {"phase": "coding"})
        self.assertEqual(status, 200)
        self.assertEqual(res["phase_status"]["phase"], "coding")

        for bad_phase in ("bogus", "checking", "", 123, None):
            status, _, _ = self._api(server, "POST", "/api/phase", {"phase": bad_phase})
            self.assertEqual(status, 400)

        # POST /api/hint steps L1 -> L2 -> L3
        for expected_level in (1, 2, 3):
            status, _, res = self._api(server, "POST", "/api/hint", {"focus": "header"})
            self.assertEqual(status, 200)
            self.assertEqual(res["hint_level"], expected_level)
            self.assertEqual(res["state"]["phase_status"]["hint_level"], expected_level)

        # Invalid focus type or oversized focus rejected
        status, _, _ = self._api(server, "POST", "/api/hint", {"focus": ["not-a-str"]})
        self.assertEqual(status, 400)
        status, _, _ = self._api(server, "POST", "/api/hint", {"focus": "x" * 2049})
        self.assertEqual(status, 400)

        # Note draft moves phase to consolidating; /api/save-note clears pending_note_draft cleanly
        status, _, res = self._api(server, "POST", "/api/chat", {"message": "Draft a note"})
        self.assertEqual(status, 200)
        self.assertEqual(res["state"]["phase_status"]["phase"], "consolidating")
        self.assertIsNotNone(res["state"]["pending_note_draft"])

        status, _, res = self._api(
            server,
            "POST",
            "/api/save-note",
            {"slug": "02-subgoal", "title": "Subgoal Note", "body": "One clear sentence.", "confirmed": True},
        )
        self.assertEqual(status, 200)
        self.assertIsNone(res["state"]["pending_note_draft"])
        self.assertNotEqual(res["state"]["phase_status"]["phase"], "consolidating")

        # learn-repo rejects POST /api/phase {"phase": "coding"}
        repo2 = Path(self.tmp.name) / "existing-repo"
        repo2.mkdir()
        entry_repo = self.registry.enroll(repo2, "learn-repo")
        prov_repo = ScriptedProvider([])
        server_repo = create_web_server(entry_repo, prov_repo, self.registry)
        thread_repo = threading.Thread(target=server_repo.serve_forever, daemon=True)
        thread_repo.start()
        self._servers.append((server_repo, thread_repo))

        status, _, state_repo = self._api(server_repo, "GET", "/api/state")
        self.assertEqual(status, 200)
        self.assertNotIn("coding", state_repo["phase_status"]["available_phases"])
        status, _, _ = self._api(server_repo, "POST", "/api/phase", {"phase": "coding"})
        self.assertEqual(status, 400)

        # Verify web_ui.html contains all UX overhaul components and zero external CDNs
        ui_html = (Path(__file__).resolve().parents[1] / "tutor" / "web_ui.html").read_text(encoding="utf-8")
        for marker in (
            'id="phaseStepper"',
            'id="quickActions"',
            "handleColonCommand",
            "focus-mode",
            "Tutor is thinking...",
            'id="shortcutsModal"',
            'id="toastContainer"',
            'id="splitHandle"',
            "const escaped = escapeHtml(rawText);",
        ):
            self.assertIn(marker, ui_html)
        self.assertNotIn("https://cdn", ui_html)
        self.assertNotIn("unpkg.com", ui_html)
        self.assertNotIn("cdnjs.cloudflare.com", ui_html)

    def test_load_brief_revalidates_stale_sources_and_rolls_back_on_save_error(self):
        server, provider = self._start_server(
            [
                json.dumps(
                    {
                        "kind": "explain",
                        "text": "Read app.",
                        "citations": [{"source": "S1", "line": 1}],
                    }
                ),
                json.dumps(
                    {
                        "kind": "plan",
                        "text": "Brief plan.",
                        "milestones": ["M1"],
                        "citations": [{"source": "S2", "line": 1}],
                    }
                ),
            ]
        )
        # Attach src/app.py as S1, then modify it on disk before calling load-brief.
        server.app.workflow.goal = "Build DNS"
        status, _, _ = self._api(
            server,
            "POST",
            "/api/attach-file",
            {"path": "src/app.py", "confirmed": True},
        )
        self.assertEqual(status, 200)
        (self.repo / "src" / "app.py").write_text("def add(a, b):\n    return a + b + 1\n", encoding="utf-8")

        status, _, data = self._api(server, "POST", "/api/load-brief", {"confirmed": True})
        self.assertEqual(status, 200)
        ref_ids = [ref["id"] for ref in data["state"]["references"]]
        self.assertNotIn("S1", ref_ids)
        self.assertIn("S2", ref_ids)
        # Ensure stale S1 content was NOT sent to the model on load-brief.
        last_messages = json.dumps(provider.calls[-1][1])
        self.assertNotIn("return a + b", last_messages)

        # Rollback in-memory state if checkpoint.save fails during load_brief.
        app = server.app
        orig_save = app.checkpoint.save
        orig_goal = app.workflow.goal
        orig_refs = dict(app.workflow.references)

        def fail_save(_wf):
            raise TutorError("simulated checkpoint conflict")

        app.checkpoint.save = fail_save
        try:
            status, _, _ = self._api(server, "POST", "/api/load-brief", {"confirmed": True})
            self.assertEqual(status, 400)
            self.assertEqual(app.workflow.goal, orig_goal)
            self.assertEqual(set(app.workflow.references), set(orig_refs))
        finally:
            app.checkpoint.save = orig_save

    def test_web_model_switcher_api_and_ui_markers(self):
        from tutor.provider import PROVIDERS

        responses = [
            json.dumps({
                "kind": "plan",
                "text": "Roadmap ready.",
                "milestones": ["M1", "M2"],
            }),
        ]
        server, orig_provider = self._start_server(responses)
        orig_provider.cli_runner = lambda *args, **kwargs: None

        # Seed history & milestones first
        status, _, res = self._api(server, "POST", "/api/chat", {"message": "Build cache"})
        self.assertEqual(status, 200)
        self.assertEqual(res["state"]["model"], "default")
        self.assertEqual(res["state"]["available_providers"], list(PROVIDERS))

        # Missing confirmed: true rejected
        status, _, err = self._api(server, "POST", "/api/model", {"provider": "claude-cli", "model": "sonnet"})
        self.assertEqual(status, 400)
        self.assertIn("confirmation", err["error"].lower())

        # Invalid provider rejected and leaves current provider intact
        status, _, _ = self._api(
            server,
            "POST",
            "/api/model",
            {"provider": "evil-cli", "model": "sonnet", "confirmed": True},
        )
        self.assertEqual(status, 400)
        self.assertIs(server.app.provider, orig_provider)

        # CLI flag injection in model name rejected
        for bad_model in ("-x", "--exec", "sonnet\n", "a" * 129, 42):
            status, _, _ = self._api(
                server,
                "POST",
                "/api/model",
                {"provider": "claude-cli", "model": bad_model, "confirmed": True},
            )
            self.assertEqual(status, 400)
            self.assertIs(server.app.provider, orig_provider)

        # Valid switch updates provider + model while preserving history, roadmap, and usage
        status, _, res = self._api(
            server,
            "POST",
            "/api/model",
            {"provider": "claude-cli", "model": "sonnet", "confirmed": True},
        )
        self.assertEqual(status, 200)
        self.assertEqual(res["provider"], "claude-cli")
        self.assertEqual(res["model"], "sonnet")
        self.assertEqual(res["state"]["provider"], "claude-cli")
        self.assertEqual(res["state"]["model"], "sonnet")
        self.assertEqual(res["state"]["milestones"], ["M1", "M2"])
        self.assertEqual(len(res["state"]["history"]), 2)
        self.assertEqual(res["state"]["usage"]["calls"], 1)
        self.assertIs(server.app.workflow.session.provider, server.app.provider)

        # Reset model back to provider default
        status, _, res = self._api(
            server,
            "POST",
            "/api/model",
            {"provider": "codex-cli", "model": "default", "confirmed": True},
        )
        self.assertEqual(status, 200)
        self.assertEqual(res["provider"], "codex-cli")
        self.assertEqual(res["model"], "default")
        self.assertIsNone(server.app.provider.model)

        # Failed switch (missing API key) leaves active provider intact
        active_before = server.app.provider
        with mock.patch.dict(os.environ, {"OPENAI_API_KEY": ""}, clear=False):
            status, _, _ = self._api(
                server,
                "POST",
                "/api/model",
                {"provider": "openai", "model": "gpt-4.1", "confirmed": True},
            )
        self.assertEqual(status, 400)
        self.assertIs(server.app.provider, active_before)
        self.assertIs(server.app.workflow.session.provider, active_before)

        # Verify web_ui.html contains model switcher popover, autocomplete dropdown, and safe textContent
        ui_html = (Path(__file__).resolve().parents[1] / "tutor" / "web_ui.html").read_text(encoding="utf-8")
        for marker in (
            'id="modelPopover"',
            'id="modelProviderSelect"',
            'id="modelPresets"',
            'id="cmdAutocomplete"',
            "computeAutocompleteItems",
            '":model"',
            "els.providerMeta.textContent =",
        ):
            self.assertIn(marker, ui_html)


if __name__ == "__main__":
    unittest.main()
