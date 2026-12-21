"""Tests for pair-build mode, beside-mode study_docs/, note drafts, terminal UX, and clean HTML :url."""

import io
import json
import os
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest import mock

LEARNING_ROOT = Path(__file__).resolve().parents[1]
if str(LEARNING_ROOT) not in sys.path:
    sys.path.insert(0, str(LEARNING_ROOT))

from tutor import cli
from tutor.checkpoint import CheckpointStore
from tutor.data_ops import delete_orphaned_data, export_learning_data
from tutor.enrollment import Registry, TutorError
from tutor.notes import (
    MAX_NOTE_BODY_BYTES,
    ensure_git_exclude,
    extract_brief_urls,
    list_study_notes,
    load_brief,
    save_study_note,
    validate_note_draft,
    validate_note_slug,
)
from tutor.references import fetch_public_text, html_to_clean_text, looks_like_html
from tutor.session import MAX_HISTORY_BYTES, MAX_INPUT_BYTES, SAFE_PROTOCOL_REASONS, TutorSession, parse_turn
from tutor.sources import SourceReader, discover_bootstrap_files
from tutor.ui import render_banner, render_help, render_turn
from tutor.workflow import Workflow


class FakeProvider:
    name = "anthropic"

    def __init__(self, responses):
        self.responses = list(responses)
        self.calls = []

    def reply(self, system, messages):
        self.calls.append((system, messages))
        if not self.responses:
            raise AssertionError("No fake provider response left")
        return self.responses.pop(0)


class FakeResponse:
    def __init__(self, body=b"", status=200, media="text/plain", encoding="identity"):
        self.body = body
        self.status = status
        self.headers = {"Content-Type": media, "Content-Encoding": encoding}

    def getheader(self, name, default=""):
        return self.headers.get(name, default)

    def read(self, size):
        return self.body[:size]


class FakeConnection:
    def __init__(self, response):
        self.response = response

    def request(self, method, path, headers=None):
        self.last_request = (method, path, headers)

    def getresponse(self):
        return self.response

    def close(self):
        pass


class PairBuildAndStudyNotesTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name) / "project"
        self.state = Path(self.temp.name) / "state"
        self.outside = Path(self.temp.name) / "outside"
        self.root.mkdir()
        self.outside.mkdir()
        self.registry = Registry(self.state)

    def tearDown(self):
        self.temp.cleanup()

    def test_pair_build_canonical_mode_and_learn_alias_backwards_compat(self):
        entry_pb = self.registry.enroll(self.root, "pair-build")
        self.assertEqual(entry_pb.mode, "pair-build")
        self.assertEqual(self.registry.resolve(self.root).mode, "pair-build")
        self.assertIn("PAIR-BUILD", render_banner(entry_pb, "claude-cli"))

        session_pb = TutorSession(entry_pb, FakeProvider([]))
        self.assertIn("Pair-build", session_pb.system)

        legacy_dir = Path(self.temp.name) / "legacy"
        legacy_dir.mkdir()
        entry_legacy = self.registry.enroll(legacy_dir, "learn")
        self.assertEqual(entry_legacy.mode, "learn")
        self.assertIn("PAIR-BUILD", render_banner(entry_legacy, "claude-cli"))
        session_legacy = TutorSession(entry_legacy, FakeProvider([]))
        self.assertIn("Pair-build", session_legacy.system)

        # Checkpoint + export + orphan cleanup support pair-build alongside learn.
        cp = CheckpointStore(self.registry, entry_pb)
        cp.load()
        wf = Workflow(entry_pb, FakeProvider([json.dumps({"kind": "plan", "text": "Start", "milestones": ["M1"]})]), checkpoint_store=cp)
        wf.ask("Build a Redis clone")
        cp.save(wf)

        export_path = self.outside / "backup.json"
        export_learning_data(self.registry, export_path, entry=entry_pb)
        exported = json.loads(export_path.read_text(encoding="utf-8"))
        self.assertIn("pair-build", exported["enrollments"][0]["records"])

        self.registry.unenroll(self.root)
        self.assertEqual(delete_orphaned_data(self.registry), 1)

    def test_slug_and_note_draft_validation(self):
        for good in ("resp-parser", "00-brief", "a", "a" * 64):
            self.assertEqual(validate_note_slug(good), good)
        for bad in ("", "../escape", "a/b", "a\\b", "Upper", "-dash", "a" * 65, "has space", 123):
            with self.assertRaises(ValueError):
                validate_note_slug(bad)

        valid = validate_note_draft({"slug": "resp-parser", "title": "  RESP\x07 Parser ", "body": "RESP frames commands.\x00"})
        self.assertEqual(valid["title"], "RESP Parser")
        self.assertEqual(valid["body"], "RESP frames commands.")

        for bad_draft in (
            {"slug": "resp", "title": "T"},
            {"slug": "../bad", "title": "T", "body": "B"},
            {"slug": "resp", "title": "```py", "body": "B"},
            {"slug": "resp", "title": "T", "body": "```python\nx = 1\n```"},
            {"slug": "resp", "title": "T", "body": "diff --git a/x b/x"},
            {"slug": "resp", "title": "T", "body": "x" * (MAX_NOTE_BODY_BYTES + 1)},
        ):
            with self.assertRaises(ValueError) as ctx:
                validate_note_draft(bad_draft)
            self.assertIn(str(ctx.exception), SAFE_PROTOCOL_REASONS)

    def test_git_exclude_normal_repo_worktree_and_non_git(self):
        # Non-git dir returns False cleanly.
        self.assertFalse(ensure_git_exclude(self.root))
        self.assertFalse((self.root / ".gitignore").exists())

        # Normal .git directory.
        (self.root / ".git").mkdir()
        self.assertTrue(ensure_git_exclude(self.root))
        self.assertFalse(ensure_git_exclude(self.root))  # Idempotent.
        exclude_file = self.root / ".git" / "info" / "exclude"
        self.assertEqual(exclude_file.read_text(encoding="utf-8").splitlines().count("study_docs/"), 1)
        self.assertFalse((self.root / ".gitignore").exists())

        # Git worktree (.git file -> worktrees/wt -> commondir -> ../..).
        main_git = self.outside / "main-repo" / ".git"
        wt_git = main_git / "worktrees" / "wt1"
        wt_git.mkdir(parents=True)
        (wt_git / "commondir").write_text("../..\n", encoding="utf-8")
        wt_root = self.outside / "wt-checkout"
        wt_root.mkdir()
        (wt_root / ".git").write_text(f"gitdir: {wt_git}\n", encoding="utf-8")

        self.assertTrue(ensure_git_exclude(wt_root))
        self.assertFalse(ensure_git_exclude(wt_root))
        common_exclude = main_git / "info" / "exclude"
        self.assertIn("study_docs/", common_exclude.read_text(encoding="utf-8"))

        # Symlink at .git/info/exclude is refused.
        evil_target = self.outside / "evil-exclude"
        evil_target.write_text("original\n", encoding="utf-8")
        sym_repo = self.outside / "sym-repo"
        (sym_repo / ".git" / "info").mkdir(parents=True)
        os.symlink(evil_target, sym_repo / ".git" / "info" / "exclude")
        with self.assertRaises(TutorError):
            ensure_git_exclude(sym_repo)
        self.assertEqual(evil_target.read_text(encoding="utf-8"), "original\n")

    def test_save_study_note_append_replace_and_symlink_escape_rejection(self):
        (self.root / ".git").mkdir()
        res1 = save_study_note(self.root, "resp-parser", "RESP Parser", "RESP frames Redis commands with CRLF.")
        self.assertEqual(res1["action"], "created")
        self.assertEqual(res1["path"], "study_docs/resp-parser.agentk.md")
        note_path = self.root / "study_docs" / "resp-parser.agentk.md"
        self.assertIn("# RESP Parser", note_path.read_text(encoding="utf-8"))
        self.assertIn("study_docs/", (self.root / ".git" / "info" / "exclude").read_text(encoding="utf-8"))

        # Default replace=False appends a dated section.
        res2 = save_study_note(self.root, "resp-parser", "Bulk Strings", "Bulk strings prefix byte length with `$`.")
        self.assertEqual(res2["action"], "appended")
        appended_text = note_path.read_text(encoding="utf-8")
        self.assertIn("# RESP Parser", appended_text)
        self.assertIn("## Bulk Strings (", appended_text)
        self.assertIn("Bulk strings prefix byte length", appended_text)

        # replace=True atomically replaces.
        res3 = save_study_note(self.root, "resp-parser", "RESP v2 Summary", "Fresh summary.", replace=True)
        self.assertEqual(res3["action"], "replaced")
        replaced_text = note_path.read_text(encoding="utf-8")
        self.assertEqual(replaced_text, "# RESP v2 Summary\n\nFresh summary.\n")

        # Symlink target file inside study_docs is rejected for BOTH append and replace.
        victim = self.outside / "victim.txt"
        victim.write_text("DO NOT TOUCH", encoding="utf-8")
        os.symlink(victim, self.root / "study_docs" / "escape.agentk.md")
        for replace_flag in (False, True):
            with self.assertRaises(TutorError):
                save_study_note(self.root, "escape", "Evil", "Overwrite attempt", replace=replace_flag)
        self.assertEqual(victim.read_text(encoding="utf-8"), "DO NOT TOUCH")

        # Hard-linked file inside study_docs is rejected.
        hard_victim = self.outside / "hard.txt"
        hard_victim.write_text("HARD", encoding="utf-8")
        os.link(hard_victim, self.root / "study_docs" / "hardlink.agentk.md")
        with self.assertRaises(TutorError):
            save_study_note(self.root, "hardlink", "Evil", "Overwrite", replace=True)
        self.assertEqual(hard_victim.read_text(encoding="utf-8"), "HARD")

        # list_study_notes ignores symlinks and non-.agentk.md files.
        (self.root / "study_docs" / "other.txt").write_text("ignore", encoding="utf-8")
        listed = list_study_notes(self.root)
        self.assertIn("resp-parser.agentk.md", listed)
        self.assertNotIn("escape.agentk.md", listed)
        self.assertNotIn("other.txt", listed)

        # Symlink study_docs directory itself is rejected.
        sym_project = self.outside / "sym-project"
        sym_project.mkdir()
        os.symlink(self.outside, sym_project / "study_docs")
        with self.assertRaises(TutorError):
            save_study_note(sym_project, "note", "Title", "Body")
        self.assertFalse((self.outside / "note.agentk.md").exists())

    def test_load_brief_url_extraction_and_bootstrap_priority(self):
        brief_content = (
            "# Project Brief\n\n"
            "Ignore https://example.com/outside-section\n\n"
            "## Reference URLs\n"
            "- [Redis RESP](https://redis.io/docs/latest/develop/reference/protocol-spec/)\n"
            "- https://datatracker.ietf.org/doc/html/rfc1035.\n"
            "- Duplicate: https://redis.io/docs/latest/develop/reference/protocol-spec/\n\n"
            "## Next Steps\n"
            "- https://example.com/after-section\n"
        )
        (self.root / "study_docs").mkdir()
        (self.root / "study_docs" / "00-brief.agentk.md").write_text(brief_content, encoding="utf-8")
        (self.root / "README.md").write_text("# Readme\n", encoding="utf-8")

        loaded = load_brief(self.root)
        self.assertIn("# Project Brief", loaded)
        urls = extract_brief_urls(loaded)
        self.assertEqual(
            urls,
            [
                "https://redis.io/docs/latest/develop/reference/protocol-spec/",
                "https://datatracker.ietf.org/doc/html/rfc1035",
            ],
        )

        # :bootstrap prioritizes study_docs/00-brief.agentk.md first in both modes.
        entry = self.registry.enroll(self.root, "pair-build")
        with SourceReader(entry) as reader:
            selected, _ = discover_bootstrap_files(reader, "pair-build")
        self.assertEqual(selected[0][0], "study_docs/00-brief.agentk.md")

        # Symlink 00-brief.agentk.md is rejected.
        sym_brief_proj = self.outside / "sym-brief"
        (sym_brief_proj / "study_docs").mkdir(parents=True)
        secret = self.outside / "secret.md"
        secret.write_text("SECRET", encoding="utf-8")
        os.symlink(secret, sym_brief_proj / "study_docs" / "00-brief.agentk.md")
        with self.assertRaises(TutorError):
            load_brief(sym_brief_proj)

    def test_parse_turn_note_draft_and_checkpoint_roundtrip(self):
        raw = json.dumps({
            "kind": "explain",
            "text": "Good trace of RESP framing.",
            "note_draft": {
                "slug": "resp-framing",
                "title": "RESP Framing",
                "body": "RESP prefixes every frame with a single type byte and ends lines with CRLF.",
            },
        })
        turn = parse_turn(raw)
        self.assertEqual(turn.note_draft["slug"], "resp-framing")
        rendered = render_turn(turn)
        self.assertIn("Note draft ready: study_docs/resp-framing.agentk.md", rendered)
        self.assertIn(":save-note", render_help())

        # Invalid note_draft surfaces safe protocol reason.
        bad_raw = json.dumps({
            "kind": "explain",
            "text": "Bad note.",
            "note_draft": {"slug": "../evil", "title": "Bad", "body": "Body"},
        })
        with self.assertRaises(TutorError) as ctx:
            parse_turn(bad_raw)
        self.assertIn("Invalid note slug", str(ctx.exception))

        # Checkpoint saves and restores pending_note_draft.
        entry = self.registry.enroll(self.root, "pair-build")
        cp = CheckpointStore(self.registry, entry)
        cp.load()
        wf = Workflow(entry, FakeProvider([raw]), checkpoint_store=cp)
        wf.ask("Explain RESP framing")
        self.assertEqual(wf.pending_note_draft["slug"], "resp-framing")
        cp.save(wf)

        wf2 = Workflow(entry, FakeProvider([]), checkpoint_store=cp)
        wf2.restore(cp.load())
        self.assertEqual(wf2.pending_note_draft, wf.pending_note_draft)

    def test_terminal_ux_budgets_empty_enter_paste_note_save_and_load_brief(self):
        self.assertEqual(MAX_INPUT_BYTES, 64 * 1024)
        self.assertEqual(MAX_HISTORY_BYTES, 128 * 1024)

        (self.root / ".git").mkdir()
        (self.root / "study_docs").mkdir()
        (self.root / "study_docs" / "00-brief.agentk.md").write_text(
            "# Redis Brief\n\n## Reference URLs\n- https://redis.io/docs/latest/\n",
            encoding="utf-8",
        )
        entry = self.registry.enroll(self.root, "pair-build")

        provider = FakeProvider([
            json.dumps({
                "kind": "plan",
                "text": "Roadmap from brief.",
                "milestones": ["Parse RESP"],
                "citations": [{"source": "S1", "line": 1}],
            }),
            json.dumps({"kind": "explain", "text": "Got your multi-line trace."}),
            json.dumps({
                "kind": "explain",
                "text": "Drafted note on RESP.",
                "note_draft": {
                    "slug": "resp-basics",
                    "title": "RESP Basics",
                    "body": "RESP encodes arrays with `*` and bulk strings with `$`.",
                },
            }),
        ])
        inputs = [
            "",                     # Empty Enter -> ignored cleanly
            "   ",                  # Whitespace Enter -> ignored cleanly
            ":load-brief",
            "YES",
            ":paste",
            ".",                    # Empty paste -> ignored cleanly
            ":paste",
            "Line 1 of my trace",
            "Line 2 of my trace",
            ".",
            ":note resp-basics",
            ":save-note",
            "YES",
            ":quit",
        ]
        stdout, stderr = io.StringIO(), io.StringIO()
        with mock.patch("builtins.input", side_effect=inputs), redirect_stdout(stdout), redirect_stderr(stderr):
            cli.chat(entry, provider, self.registry)

        self.assertEqual(stderr.getvalue(), "")
        out = stdout.getvalue()
        self.assertIn("PAIR-BUILD", out)
        self.assertIn("https://redis.io/docs/latest/", out)
        self.assertIn("Saved study note (created): study_docs/resp-basics.agentk.md", out)
        self.assertEqual(len(provider.calls), 3)
        # Verify multi-line paste arrived as a single user turn.
        paste_turn_msg = provider.calls[1][1][-1]["content"]
        self.assertEqual(paste_turn_msg, "Line 1 of my trace\nLine 2 of my trace")
        # Verify note file written cleanly and excluded.
        saved_note = (self.root / "study_docs" / "resp-basics.agentk.md").read_text(encoding="utf-8")
        self.assertIn("# RESP Basics", saved_note)
        self.assertIn("study_docs/", (self.root / ".git" / "info" / "exclude").read_text(encoding="utf-8"))

    def test_html_to_clean_text_and_url_detection(self):
        sample = (
            "<!DOCTYPE html><html><head><title>RESP</title>"
            "<style>.nav { color: red; }</style>"
            "<script>var x = 1; <script>nested</script></script>"
            "<noscript>Enable JS</noscript></head>"
            "<body><h1>RESP Protocol</h1>"
            "<p>Use <code>SET key val</code> via <a href='/docs'>TCP</a>.</p>"
            "<div>\n\n\n  <p>Second paragraph.</p></div></body></html>"
        )
        self.assertTrue(looks_like_html(sample, "text/plain"))
        self.assertTrue(looks_like_html("plain text", "text/html"))
        self.assertFalse(looks_like_html("# Markdown heading\nBody", "text/plain"))

        cleaned = html_to_clean_text(sample)
        self.assertNotIn("color: red", cleaned)
        self.assertNotIn("var x = 1", cleaned)
        self.assertNotIn("Enable JS", cleaned)
        self.assertIn("RESP Protocol", cleaned)
        self.assertIn("Use SET key val via TCP.", cleaned)
        self.assertIn("Second paragraph.", cleaned)
        self.assertNotIn("\n\n", cleaned)

        # fetch_public_text cleans HTML even when server labels it text/plain.
        conn = FakeConnection(FakeResponse(body=sample.encode("utf-8"), media="text/plain"))
        fetched = fetch_public_text("https://example.com/spec", lambda *_: conn, lambda _: ["93.184.216.34"])
        self.assertIn("Use SET key val via TCP.", fetched)
        self.assertNotIn("var x = 1", fetched)

    def test_bounded_state_traces_for_note_saving_and_mode_alias(self):
        """Exhaustively verify append/replace/symlink/exclude invariants over bounded sequences."""
        (self.root / ".git").mkdir()
        actions = ("create_or_append", "replace", "symlink_attack")
        for seq_idx in range(3 ** 3):
            seq = []
            value = seq_idx
            for _ in range(3):
                seq.append(actions[value % 3])
                value //= 3
            slug = f"trace-{seq_idx}"
            victim = self.outside / f"victim-{seq_idx}.txt"
            victim.write_text("UNTOUCHED", encoding="utf-8")
            note_file = self.root / "study_docs" / f"{slug}.agentk.md"
            expected_sections = 0
            for step, action in enumerate(seq):
                if action == "create_or_append":
                    res = save_study_note(self.root, slug, f"Step {step}", f"Body {step}.", replace=False)
                    expected_sections += 1
                    self.assertEqual(res["action"], "created" if expected_sections == 1 else "appended")
                    content = note_file.read_text(encoding="utf-8")
                    self.assertIn(f"Body {step}.", content)
                elif action == "replace":
                    res = save_study_note(self.root, slug, f"Replaced {step}", f"Fresh {step}.", replace=True)
                    expected_sections = 1
                    self.assertIn(res["action"], ("created", "replaced"))
                    self.assertEqual(note_file.read_text(encoding="utf-8"), f"# Replaced {step}\n\nFresh {step}.\n")
                else:
                    sym_slug = f"sym-{seq_idx}-{step}"
                    (self.root / "study_docs").mkdir(exist_ok=True)
                    sym_path = self.root / "study_docs" / f"{sym_slug}.agentk.md"
                    if not sym_path.is_symlink():
                        os.symlink(victim, sym_path)
                    with self.assertRaises(TutorError):
                        save_study_note(self.root, sym_slug, "Evil", "Payload", replace=(step % 2 == 1))
                    self.assertEqual(victim.read_text(encoding="utf-8"), "UNTOUCHED")
            # .gitignore is never created; .git/info/exclude has study_docs/ exactly once.
            self.assertFalse((self.root / ".gitignore").exists())
            exclude_lines = (self.root / ".git" / "info" / "exclude").read_text(encoding="utf-8").splitlines()
            self.assertEqual(exclude_lines.count("study_docs/"), 1)

    def test_interrogate_regressions_empty_note_hardlink_exclude_bom_html_and_paste_args(self):
        # Regression 1: Hard-linked .git/info/exclude is refused.
        hl_repo = self.outside / "hl-repo"
        (hl_repo / ".git" / "info").mkdir(parents=True)
        outside_exclude = self.outside / "shared-exclude"
        outside_exclude.write_text("# shared\n", encoding="utf-8")
        os.link(outside_exclude, hl_repo / ".git" / "info" / "exclude")
        with self.assertRaises(TutorError):
            ensure_git_exclude(hl_repo)
        self.assertEqual(outside_exclude.read_text(encoding="utf-8"), "# shared\n")

        # Regression 2: Existing empty note file gets '# Title' header instead of leading blank + '##'.
        (self.root / "study_docs").mkdir(exist_ok=True)
        empty_note = self.root / "study_docs" / "empty-note.agentk.md"
        empty_note.write_text("   \n", encoding="utf-8")
        res = save_study_note(self.root, "empty-note", "Clean Header", "Clean body.")
        self.assertEqual(res["action"], "created")
        self.assertEqual(empty_note.read_text(encoding="utf-8"), "# Clean Header\n\nClean body.\n")

        # Regression 3: UTF-8 BOM before <!DOCTYPE html> is still detected as HTML.
        self.assertTrue(looks_like_html("\ufeff<!DOCTYPE html><html><body>Hi</body></html>", "text/plain"))

        # Regression 4: :paste with unexpected arguments is rejected locally (never sent to LLM).
        entry = self.registry.enroll(self.root, "pair-build")
        provider = FakeProvider([])
        stdout, stderr = io.StringIO(), io.StringIO()
        with mock.patch("builtins.input", side_effect=[":paste unexpected", ":load-brief extra", ":quit"]), redirect_stdout(stdout), redirect_stderr(stderr):
            cli.chat(entry, provider, self.registry)
        self.assertEqual(len(provider.calls), 0)
        self.assertIn("Use :paste on its own line", stderr.getvalue())
        self.assertIn("Use :load-brief with no arguments", stderr.getvalue())


if __name__ == "__main__":
    unittest.main()
