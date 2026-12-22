"""Tests for the host-owned 7-phase pedagogical state machine and terminal UX."""

import io
import json
import os
import sys
import tempfile
import threading
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from tutor import cli
from tutor.checkpoint import CheckpointStore
from tutor.enrollment import Registry, TutorError
from tutor.provider import PROVIDERS, TextProvider, switch_provider, validate_model_name
from tutor.session import Turn
from tutor.ui import ThinkingSpinner, render_banner, render_help, render_phase_strip, render_prompt, render_turn
from tutor.workflow import PHASES, Workflow


class FakeProvider:
    def __init__(self, responses):
        self.name = "fake-cli"
        self._responses = list(responses)
        self.calls = []

    def reply(self, system, messages):
        self.calls.append((system, messages))
        if not self._responses:
            raise AssertionError("FakeProvider ran out of responses.")
        next_item = self._responses.pop(0)
        if isinstance(next_item, Exception):
            raise next_item
        return next_item


class PedagogyPhaseStateMachineTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        base = Path(self.tmp.name).resolve()
        self.repo = base / "proj"
        self.repo.mkdir()
        self.state = base / "state"
        self.registry = Registry(self.state)
        self._enrolled = False

    def tearDown(self):
        self.tmp.cleanup()

    def _workflow(self, mode="pair-build", responses=()):
        entry = self.registry.enroll(self.repo, mode, replace=self._enrolled)
        self._enrolled = True
        cp = CheckpointStore(self.registry, entry)
        cp.load()
        prov = FakeProvider(responses)
        wf = Workflow(entry, prov, checkpoint_store=cp)
        return wf, prov, cp

    def test_phase_derivation_priority_and_all_seven_phases(self):
        wf, _, _ = self._workflow("pair-build")
        # 1. No goal/milestones -> planning
        ps = wf.phase_status()
        self.assertEqual(ps["phase"], "planning")
        self.assertEqual(ps["label"], "PLANNING")
        self.assertEqual(ps["subgoal_index"], 0)
        self.assertEqual(ps["subgoal_total"], 0)
        self.assertEqual(ps["available_phases"], ["learning", "coding", "reviewing", "consolidating"])

        # 2. Goal + milestones -> learning by default
        wf.goal = "Build HTTP server"
        wf.milestones = ["Respond with 200", "Parse headers"]
        ps = wf.phase_status()
        self.assertEqual(ps["phase"], "learning")
        self.assertEqual(ps["subgoal_index"], 1)
        self.assertEqual(ps["subgoal_total"], 2)
        self.assertEqual(ps["subgoal_text"], "Respond with 200")

        # 3. Explicit phase overrides (coding, reviewing, consolidating, revising)
        for target in ("coding", "reviewing", "consolidating", "revising", "learning"):
            ps = wf.set_phase(target)
            self.assertEqual(ps["phase"], target)
            self.assertEqual(ps["label"], target.upper())

        # 4. pending_note_draft takes priority over explicit coding/learning
        wf.set_phase("coding")
        wf.pending_note_draft = {"slug": "http-200", "title": "HTTP 200", "body": "Status line."}
        self.assertEqual(wf.phase_status()["phase"], "consolidating")

        # 5. pending MCQ / last_recall takes highest priority over pending_note_draft
        wf.session.last_recall = Turn("recall", "Explain HTTP status line.")
        self.assertEqual(wf.phase_status()["phase"], "checking")
        wf.session.last_recall = None
        wf.session.pending = Turn("mcq", "Status code?", choices=("200", "404"), answer_index=0)
        self.assertEqual(wf.phase_status()["phase"], "checking")

        # Verify context() includes phase_status
        ctx = wf.context()
        self.assertIn("phase_status", ctx)
        self.assertEqual(ctx["phase_status"]["phase"], "checking")

    def test_coding_rejected_in_learn_repo_and_hint_ladder_progression_and_reset(self):
        wf_repo, _, _ = self._workflow("learn-repo")
        wf_repo.goal = "Understand repo"
        wf_repo.milestones = ["Read map"]
        self.assertEqual(wf_repo.phase_status()["available_phases"], ["learning", "reviewing", "consolidating"])
        with self.assertRaises(TutorError):
            wf_repo.set_phase("coding")
        # Unknown, checking (auto-only), and non-string phases rejected
        for bad in ("", "  ", "bogus", "checking", None, 123, True):
            with self.assertRaises(TutorError):
                wf_repo.set_phase(bad)

        # Pair-build hint ladder: 0 -> 1 -> 2 -> 3 -> 3
        wf, _, _ = self._workflow("pair-build")
        wf.goal = "Build DNS"
        wf.milestones = ["Parse header", "Build answer"]
        self.assertEqual(wf.hint_level, 0)
        self.assertEqual(wf.next_hint_level(), 1)
        self.assertEqual(wf.phase, "coding")
        self.assertIn("Level 1", wf.hint_prompt(1))
        self.assertEqual(wf.next_hint_level(), 2)
        self.assertIn("Level 2", wf.hint_prompt(2))
        self.assertEqual(wf.next_hint_level(), 3)
        self.assertIn("Level 3", wf.hint_prompt(3))
        self.assertEqual(wf.next_hint_level(), 3)

        # Invalid hint prompt levels rejected (including bool)
        for bad_lvl in (0, 4, -1, True, "1"):
            with self.assertRaises(TutorError):
                wf.hint_prompt(bad_lvl)

        # Leaving coding resets hint_level to 0
        wf.set_phase("reviewing")
        self.assertEqual(wf.hint_level, 0)

        # Advance resets phase to None (derived learning) and hint_level to 0
        wf.next_hint_level()
        self.assertEqual(wf.phase, "coding")
        self.assertEqual(wf.hint_level, 1)
        wf.advance()
        self.assertIsNone(wf.phase)
        self.assertEqual(wf.hint_level, 0)
        self.assertEqual(wf.phase_status()["phase"], "learning")
        self.assertEqual(wf.phase_status()["subgoal_index"], 2)

    def test_checkpoint_backward_compatibility_and_corrupt_phase_rejection(self):
        wf, _, cp = self._workflow("pair-build")
        wf.goal = "Build parser"
        wf.milestones = ["Tokenize"]
        wf.set_phase("coding")
        wf.next_hint_level()
        wf.next_hint_level()
        cp.save(wf)

        # Round-trip preserves phase and hint_level
        saved = cp.load()
        self.assertEqual(saved["phase"], "coding")
        self.assertEqual(saved["hint_level"], 2)
        wf2, _, _ = self._workflow("pair-build")
        wf2.restore(saved)
        self.assertEqual(wf2.phase, "coding")
        self.assertEqual(wf2.hint_level, 2)

        # Legacy checkpoint without phase/hint_level restores cleanly
        legacy = dict(saved)
        legacy.pop("phase")
        legacy.pop("hint_level")
        wf3, _, _ = self._workflow("pair-build")
        wf3.set_phase("reviewing")
        wf3.hint_level = 2
        wf3.restore(legacy)
        self.assertIsNone(wf3.phase)
        self.assertEqual(wf3.hint_level, 0)

        # Corrupt phase or hint_level values rejected (including auto-only 'checking')
        bad_payloads = [
            {**legacy, "phase": "bogus"},
            {**legacy, "phase": "checking"},
            {**legacy, "phase": 42},
            {**legacy, "hint_level": -1},
            {**legacy, "hint_level": 4},
            {**legacy, "hint_level": True},
            {**legacy, "hint_level": "2"},
        ]
        for bad in bad_payloads:
            with self.assertRaises(TutorError):
                wf3.restore(bad)

        # learn-repo rejects checkpoint with phase="coding"
        wf_repo, _, _ = self._workflow("learn-repo")
        with self.assertRaises(TutorError):
            wf_repo.restore({**legacy, "phase": "coding"})

    def test_terminal_ui_phase_strip_prompt_spinner_and_cli_handlers(self):
        wf, prov, cp = self._workflow(
            "pair-build",
            responses=[
                json.dumps({"kind": "hint", "text": "Check the loop invariant on line 4."}),
                TutorError("provider failed"),
            ],
        )
        wf.goal = "Build HTTP server"
        wf.milestones = ["Respond with 200", "Parse headers"]
        wf.set_phase("coding")

        # Phase strip without color (NO_COLOR)
        with mock.patch.dict(os.environ, {"NO_COLOR": "1"}):
            strip = render_phase_strip(wf)
            self.assertNotIn("\033[", strip)
            self.assertIn("[CODE]", strip)
            self.assertIn("Sub-goal 1/2: Respond with 200", strip)
            self.assertIn("0 sources", strip)
            prompt = render_prompt(wf)
            self.assertIn("[CODING · 1/2] You>", prompt)

        # render_turn backward compatible without phase_status, and phase-aware with it
        turn = Turn("explain", "A status line starts with HTTP/1.1.")
        self.assertIn("Next -> Reply normally", render_turn(turn))
        self.assertIn(wf.phase_status()["next_action"], render_turn(turn, wf.phase_status()))
        self.assertIn(":phase", render_help())
        self.assertIn(":hint", render_help())

        # ThinkingSpinner is silent in non-TTY and with NO_COLOR, and clears cleanly in TTY even on exception
        buf = io.StringIO()
        buf.isatty = lambda: False
        with ThinkingSpinner("codex-cli", stream=buf, interval=0.01):
            pass
        self.assertEqual(buf.getvalue(), "")

        tty_buf = io.StringIO()
        tty_buf.isatty = lambda: True
        before_threads = threading.active_count()
        with mock.patch.dict(os.environ, {}, clear=False):
            os.environ.pop("NO_COLOR", None)
            with self.assertRaises(RuntimeError):
                with ThinkingSpinner("codex-cli", stream=tty_buf, interval=0.01):
                    raise RuntimeError("boom")
        self.assertLessEqual(threading.active_count(), before_threads)
        self.assertTrue(tty_buf.getvalue().endswith("\r"))

        # CLI :phase and :hint handlers
        out = io.StringIO()
        with redirect_stdout(out):
            cli._handle_phase("reviewing", wf, cp)
        self.assertEqual(wf.phase, "reviewing")
        self.assertIn("[REVIEW]", out.getvalue())

        out = io.StringIO()
        with redirect_stdout(out):
            cli._handle_hint("status line", wf, prov, cp)
        self.assertEqual(wf.phase, "coding")
        self.assertEqual(wf.hint_level, 1)
        self.assertIn("Check the loop invariant", out.getvalue())

        # Rollback on provider failure during :hint
        with self.assertRaises(TutorError):
            cli._handle_hint("", wf, prov, cp)
        self.assertEqual(wf.hint_level, 1)

    def test_bounded_phase_transition_traces(self):
        """Explore bounded action sequences across both modes and verify state invariants."""
        actions = ("set_learning", "set_coding", "set_reviewing", "set_consolidating", "hint", "advance")
        checked = 0
        for mode in ("pair-build", "learn-repo"):
            for a1 in actions:
                for a2 in actions:
                    for a3 in actions:
                        wf, _, _ = self._workflow(mode)
                        wf.goal = "Trace goal"
                        wf.milestones = ["M1", "M2", "M3", "M4"]
                        for act in (a1, a2, a3):
                            if act == "set_coding":
                                if mode == "learn-repo":
                                    with self.assertRaises(TutorError):
                                        wf.set_phase("coding")
                                else:
                                    wf.set_phase("coding")
                            elif act.startswith("set_"):
                                wf.set_phase(act[4:])
                            elif act == "hint":
                                wf.next_hint_level()
                            elif act == "advance":
                                wf.advance()
                            ps = wf.phase_status()
                            self.assertIn(ps["phase"], PHASES)
                            self.assertTrue(0 <= wf.hint_level <= 3)
                            if mode == "learn-repo":
                                self.assertNotEqual(ps["phase"], "coding")
                                self.assertNotIn("coding", ps["available_phases"])
                        checked += 1
        self.assertEqual(checked, 2 * (len(actions) ** 3))

    def test_json_protocol_resilience_and_safety(self):
        from tutor.session import KINDS, parse_turn

        # Tolerates brief preamble + fenced JSON and explicit null optional fields.
        raw = (
            'Here is your roadmap:\n```json\n'
            '{"kind":"plan","text":"Start with Respond with 200.","milestones":["Respond with 200"],'
            '"citations":null,"concepts":null,"chains":null,"evidence":null,"note_draft":null}\n```'
        )
        turn = parse_turn(raw)
        self.assertEqual(turn.kind, "plan")
        self.assertEqual(turn.milestones, ("Respond with 200",))

        # Plan without milestones is accepted gracefully; invalid milestones still fail with Invalid curriculum.
        plan_no_ms = parse_turn('{"kind":"plan","text":"No milestones yet"}')
        self.assertEqual(plan_no_ms.kind, "plan")
        self.assertEqual(plan_no_ms.milestones, ())

        # Explicit milestones: null is accepted on every kind; non-null milestones on non-plan still rejected.
        for kind in KINDS:
            payload = {"kind": kind, "text": "Hi", "milestones": None}
            if kind == "mcq":
                payload.update({"choices": ["A", "B"], "answer_index": 0})
            self.assertEqual(parse_turn(json.dumps(payload)).milestones, ())
        with self.assertRaises(TutorError):
            parse_turn('{"kind":"explain","text":"Hi","milestones":["M1"]}')

        with self.assertRaises(TutorError) as ctx:
            parse_turn('{"kind":"plan","text":"Bad","milestones":[]}')
        self.assertIn("Invalid curriculum", str(ctx.exception))

        with self.assertRaises(TutorError) as ctx:
            parse_turn("not json at all")
        self.assertIn("Malformed JSON", str(ctx.exception))

        # Rejects trailing code/text after the JSON object.
        with self.assertRaises(TutorError) as ctx:
            parse_turn('{"kind":"explain","text":"hi"}\n```c\nint x = 1;\n```')
        self.assertIn("Malformed JSON", str(ctx.exception))

    def test_validate_model_name_and_provider_init(self):
        self.assertIsNone(validate_model_name(None))
        self.assertIsNone(validate_model_name(""))
        self.assertIsNone(validate_model_name("   "))
        for valid in ("sonnet", "gpt-5.4", "claude-sonnet-4-20250514", "org/model:v1_2", "a" * 128):
            self.assertEqual(validate_model_name(valid), valid)
        self.assertEqual(validate_model_name("  o3  "), "o3")

        for invalid in (
            "-x",
            "--exec",
            "--model=evil",
            " -m",
            "gpt 4",
            "sonnet\n",
            "sonnet\r",
            "sonnet\x00",
            "sonnet\x0b",
            "\x1b[31mred",
            "a" * 129,
            123,
            ["sonnet"],
            True,
        ):
            with self.assertRaises(TutorError):
                validate_model_name(invalid)

        dummy_runner = lambda *args, **kwargs: None
        with self.assertRaises(TutorError):
            TextProvider("claude-cli", model="--exec", cli_runner=dummy_runner)
        prov = TextProvider("claude-cli", model=None, cli_runner=dummy_runner)
        self.assertIsNone(prov.model)

    def test_terminal_model_switcher_and_rollback(self):
        dummy_runner = lambda *args, **kwargs: None
        wf, _, _ = self._workflow("pair-build")
        initial = TextProvider("claude-cli", model="sonnet", cli_runner=dummy_runner)
        initial.calls = 3
        initial.input_tokens = 250
        initial.output_tokens = 90
        initial.total_latency_ms = 420
        wf.session.provider = initial

        # :model with no args prints current provider/model and usage hint
        out = io.StringIO()
        with redirect_stdout(out):
            same = cli._handle_model("", wf)
        self.assertIs(same, initial)
        self.assertIn("Provider: claude-cli | Model: sonnet", out.getvalue())

        # :model opus keeps provider, switches model, preserves cumulative stats
        out = io.StringIO()
        with mock.patch("builtins.input", return_value="YES"), redirect_stdout(out):
            switched = cli._handle_model("opus", wf)
        self.assertEqual(switched.name, "claude-cli")
        self.assertEqual(switched.model, "opus")
        self.assertIs(wf.session.provider, switched)
        self.assertEqual(switched.calls, 3)
        self.assertEqual(switched.input_tokens, 250)

        # :model default resets to provider default (None)
        with mock.patch("builtins.input", return_value="YES"), redirect_stdout(io.StringIO()):
            reset_prov = cli._handle_model("default", wf)
        self.assertEqual(reset_prov.name, "claude-cli")
        self.assertIsNone(reset_prov.model)

        # :model codex-cli o3 switches both provider and model
        with mock.patch("builtins.input", return_value="YES"), redirect_stdout(io.StringIO()):
            codex_prov = cli._handle_model("codex-cli o3", wf)
        self.assertEqual(codex_prov.name, "codex-cli")
        self.assertEqual(codex_prov.model, "o3")
        self.assertIs(wf.session.provider, codex_prov)

        # Invalid arguments, flag injection, or missing CLI/API key leave active provider intact
        for bad_args in ("a b c", "bogus-cli sonnet", "--exec", "claude-cli --exec", "openai"):
            with self.assertRaises(TutorError):
                cli._handle_model(bad_args, wf)
            self.assertIs(wf.session.provider, codex_prov)

        # Simulate missing API key on openai switch -> rollback leaves codex_prov intact
        with mock.patch.dict(os.environ, {"OPENAI_API_KEY": ""}, clear=False), mock.patch("builtins.input", return_value="YES"):
            with self.assertRaises(TutorError):
                cli._handle_model("openai gpt-4.1", wf)
        self.assertIs(wf.session.provider, codex_prov)

        # Declining confirmation leaves active provider intact
        with mock.patch("builtins.input", return_value="no"):
            with self.assertRaises(TutorError):
                cli._handle_model("agy-cli", wf)
        self.assertIs(wf.session.provider, codex_prov)

        # Banner and help include :model
        banner = render_banner(wf.session.enrollment, codex_prov.name, codex_prov.model)
        self.assertIn("Model: o3", banner)
        self.assertIn(":model", banner)
        self.assertIn(":model", render_help())

    def test_terminal_readline_completer_and_safety(self):
        wf, _, _ = self._workflow("pair-build")
        wf.goal = "Build parser"
        wf.milestones = ["Tokenize"]
        wf.attach_many([
            ("local", "src/a.py", "print(1)\n", 1, None),
            ("web", "https://example.com/spec", "Spec line\n", 1, None),
        ])

        # Colon command completion
        self.assertEqual(cli._complete_candidates(":lo", ":lo", wf), [":load-brief"])
        self.assertIn(":model", cli._complete_candidates(":m", ":m", wf))
        self.assertEqual(cli._complete_candidates("plain text", "text", wf), [])

        # :phase completion respects mode
        self.assertEqual(
            cli._complete_candidates(":phase ", "", wf),
            ["learning", "coding", "reviewing", "consolidating"],
        )
        self.assertEqual(cli._complete_candidates(":phase co", "co", wf), ["coding", "consolidating"])

        wf_repo, _, _ = self._workflow("learn-repo")
        self.assertEqual(
            cli._complete_candidates(":phase ", "", wf_repo),
            ["learning", "reviewing", "consolidating"],
        )

        # :diff completes only local sources; :drop completes both local and web sources
        self.assertEqual(cli._complete_candidates(":diff ", "", wf), ["S1"])
        self.assertEqual(cli._complete_candidates(":drop S", "S", wf), ["S1", "S2"])

        # :model completes providers
        self.assertEqual(cli._complete_candidates(":model ", "", wf), list(PROVIDERS))
        self.assertEqual(cli._complete_candidates(":model cl", "cl", wf), ["claude-cli"])

        # _configure_readline handles GNU readline, macOS libedit, non-TTY, and missing readline
        class FakeReadline:
            def __init__(self, doc):
                self.__doc__ = doc
                self.delims = " \t\n:;/"
                self.bound = []
                self.completer = None

            def get_completer_delims(self):
                return self.delims

            def set_completer_delims(self, value):
                self.delims = value

            def set_completer(self, fn):
                self.completer = fn

            def parse_and_bind(self, cmd):
                self.bound.append(cmd)

        gnu_rl = FakeReadline("Importing this module enables command line editing using GNU readline.")
        with mock.patch.object(cli, "readline", gnu_rl), mock.patch.object(sys.stdin, "isatty", return_value=True):
            self.assertTrue(cli._configure_readline(wf))
        self.assertNotIn(":", gnu_rl.delims)
        self.assertEqual(gnu_rl.bound, ["tab: complete"])

        libedit_rl = FakeReadline("Importing this module enables command line editing using libedit readline.")
        with mock.patch.object(cli, "readline", libedit_rl), mock.patch.object(sys.stdin, "isatty", return_value=True):
            self.assertTrue(cli._configure_readline(wf))
        self.assertEqual(libedit_rl.bound, ["bind ^I rl_complete"])

        with mock.patch.object(cli, "readline", None):
            self.assertFalse(cli._configure_readline(wf))
        with mock.patch.object(cli, "readline", gnu_rl), mock.patch.object(sys.stdin, "isatty", return_value=False):
            self.assertFalse(cli._configure_readline(wf))


if __name__ == "__main__":
    unittest.main()
