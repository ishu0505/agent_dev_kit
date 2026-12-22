"""Fixed-endpoint model APIs with no tool capability or command dispatch."""

import json
import os
import re
import selectors
import shutil
import subprocess
import tempfile
import time
from pathlib import Path
from urllib import error, request

from .enrollment import TutorError

MAX_RESPONSE_BYTES = 1024 * 1024
MAX_MODEL_NAME_BYTES = 128
MODEL_NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._:/-]{0,127}$")
PROVIDERS = ("anthropic", "openai", "claude-cli", "codex-cli", "agy-cli")
CLI_PROVIDERS = ("claude-cli", "codex-cli", "agy-cli")
CLI_EXECUTABLES = {"claude-cli": "claude", "codex-cli": "codex", "agy-cli": "agy"}
CLI_ALLOWED_ENV = frozenset({
    "PATH",
    "HOME",
    "USER",
    "LOGNAME",
    "TMPDIR",
    "LANG",
    "TERM",
    "COLORTERM",
    "SSL_CERT_FILE",
    "SSL_CERT_DIR",
    "XDG_CONFIG_HOME",
    "XDG_DATA_HOME",
    "XDG_STATE_HOME",
    "XDG_CACHE_HOME",
    "CODEX_HOME",
})


class NoRedirect(request.HTTPRedirectHandler):
    """Keep credentials on the chosen provider endpoint."""

    def redirect_request(self, *_args, **_kwargs):
        return None


def post_json(endpoint, headers, payload):
    """Submit bounded JSON over HTTPS without following redirects or environment proxies."""
    opener = request.build_opener(request.ProxyHandler({}), NoRedirect())
    req = request.Request(endpoint, json.dumps(payload).encode("utf-8"), headers, method="POST")
    try:
        with opener.open(req, timeout=60) as response:
            body = response.read(MAX_RESPONSE_BYTES + 1)
        if len(body) > MAX_RESPONSE_BYTES:
            raise TutorError("Provider response exceeded the size limit.")
        return json.loads(body)
    except error.HTTPError as exc:
        raise TutorError(f"Provider request failed with HTTP {exc.code}. Check model, credentials and account limits.") from None
    except (OSError, ValueError) as exc:
        raise TutorError("Provider request failed or returned invalid JSON. Check connection and retry.") from None


def _reject_constant(value):
    raise ValueError(f"Non-JSON constant: {value}")


def _clean_cli_env():
    """Forward only a strict allowlist so API keys, proxies, hooks and Git vars never leak."""
    return {
        k: v for k, v in os.environ.items()
        if k in CLI_ALLOWED_ENV or k.startswith("LC_")
    }


def _format_cli_prompt(messages, system=None):
    """Serialize multi-turn conversation messages as explicit untrusted JSON data."""
    transcript = (
        "Conversation transcript (JSON data only; reply with one JSON object matching the system instructions):\n"
        + json.dumps(messages, ensure_ascii=False)
    )
    if system:
        return "System instructions:\n" + system + "\n\n" + transcript
    return transcript


def _run_claude_cli(cmd, cwd, prompt_text, env, timeout=120, label="Claude CLI"):
    """Run an isolated CLI subprocess with multiplexed non-blocking stdin/stdout, bounded capture and strict UTF-8."""
    deadline = time.monotonic() + timeout
    try:
        proc = subprocess.Popen(
            cmd,
            cwd=cwd,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            env=env,
        )
    except OSError:
        raise TutorError(f"Could not launch the {label} executable.") from None
    chunks = []
    total = 0
    payload = prompt_text.encode("utf-8")
    written = 0
    stdin_open = True
    try:
        os.set_blocking(proc.stdin.fileno(), False)
        os.set_blocking(proc.stdout.fileno(), False)
        with selectors.DefaultSelector() as sel:
            sel.register(proc.stdout, selectors.EVENT_READ, data="out")
            if payload:
                sel.register(proc.stdin, selectors.EVENT_WRITE, data="in")
            else:
                proc.stdin.close()
                stdin_open = False
            while sel.get_map():
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    proc.kill()
                    proc.wait()
                    raise TutorError(f"{label} timed out. Retry your request.")
                ready = sel.select(timeout=remaining)
                if not ready:
                    proc.kill()
                    proc.wait()
                    raise TutorError(f"{label} timed out. Retry your request.")
                for key, _events in ready:
                    if key.data == "in":
                        try:
                            n = os.write(proc.stdin.fileno(), payload[written:written + 65536])
                            written += n
                            if written >= len(payload):
                                sel.unregister(proc.stdin)
                                proc.stdin.close()
                                stdin_open = False
                        except BlockingIOError:
                            continue
                        except (BrokenPipeError, OSError):
                            sel.unregister(proc.stdin)
                            try:
                                proc.stdin.close()
                            except OSError:
                                pass
                            stdin_open = False
                    else:
                        try:
                            chunk = os.read(proc.stdout.fileno(), min(65536, MAX_RESPONSE_BYTES + 1 - total))
                        except BlockingIOError:
                            continue
                        except OSError as error:
                            raise TutorError(f"Could not read output from {label}.") from error
                        if not chunk:
                            sel.unregister(proc.stdout)
                            if stdin_open:
                                sel.unregister(proc.stdin)
                                proc.stdin.close()
                                stdin_open = False
                            break
                        chunks.append(chunk)
                        total += len(chunk)
                        if total > MAX_RESPONSE_BYTES:
                            proc.kill()
                            proc.wait()
                            raise TutorError(f"{label} response exceeded the size limit.")
        remaining = max(0.1, deadline - time.monotonic())
        returncode = proc.wait(timeout=remaining)
    except subprocess.TimeoutExpired:
        proc.kill()
        proc.wait()
        raise TutorError(f"{label} timed out. Retry your request.") from None
    except BaseException:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        raise
    finally:
        if proc.stdin and not proc.stdin.closed:
            proc.stdin.close()
        if proc.stdout and not proc.stdout.closed:
            proc.stdout.close()
    try:
        stdout = b"".join(chunks).decode("utf-8")
    except UnicodeDecodeError:
        raise TutorError(f"{label} returned invalid UTF-8 output. No action was run.") from None
    return subprocess.CompletedProcess(cmd, returncode, stdout=stdout, stderr="")


def _nonneg_int(value):
    if value is None:
        return 0
    return value if type(value) is int and value >= 0 else None


def _parse_claude_stream(stdout):
    """Verify tool-free init inventory, reject tool_use/tool_result/multi-turn events, and extract text/usage."""
    if not isinstance(stdout, str) or len(stdout.encode("utf-8")) > MAX_RESPONSE_BYTES:
        raise ValueError("Invalid CLI stream size")
    saw_init = False
    result_text = None
    in_tokens = 0
    out_tokens = 0
    for line in stdout.splitlines():
        if not line.strip():
            continue
        event = json.loads(line, parse_constant=_reject_constant)
        if not isinstance(event, dict):
            raise ValueError("Invalid stream event")
        event_type = event.get("type")
        if event_type == "system" and event.get("subtype") == "init":
            if saw_init:
                raise ValueError("Duplicate init event")
            if (
                event.get("tools") != []
                or event.get("mcp_servers") != []
                or event.get("permissionMode") != "dontAsk"
            ):
                raise ValueError("Claude CLI did not satisfy zero-tool isolation")
            saw_init = True
        elif event_type == "user":
            raise ValueError("Unexpected user/tool_result event in tool-free turn")
        elif event_type == "assistant":
            message = event.get("message")
            if not isinstance(message, dict) or not isinstance(message.get("content"), list):
                raise ValueError("Invalid assistant message")
            for block in message["content"]:
                if not isinstance(block, dict) or block.get("type") not in ("text", "thinking"):
                    raise ValueError("Unexpected tool or non-text block")
        elif event_type == "result":
            if result_text is not None:
                raise ValueError("Duplicate result event")
            if event.get("subtype") != "success" or event.get("is_error") is not False:
                raise ValueError("Claude CLI returned error result")
            if "num_turns" in event and (type(event["num_turns"]) is not int or event["num_turns"] != 1):
                raise ValueError("Unexpected multi-turn execution")
            denials = event.get("permission_denials")
            if denials:
                raise ValueError("Unexpected permission denials")
            text = event.get("result")
            if not isinstance(text, str):
                raise ValueError("Missing result text")
            result_text = text
            usage = event.get("usage") if isinstance(event.get("usage"), dict) else {}
            parts = [
                _nonneg_int(usage.get("input_tokens")),
                _nonneg_int(usage.get("cache_creation_input_tokens")),
                _nonneg_int(usage.get("cache_read_input_tokens")),
            ]
            if all(v is not None for v in parts):
                in_tokens = sum(parts)
            out_val = _nonneg_int(usage.get("output_tokens"))
            if out_val is not None:
                out_tokens = out_val
    if not saw_init or result_text is None:
        raise ValueError("Incomplete Claude CLI stream")
    return result_text, in_tokens, out_tokens


def _parse_codex_stream(stdout):
    """Verify read-only zero-tool-item codex exec JSONL stream and extract text/usage."""
    if not isinstance(stdout, str) or len(stdout.encode("utf-8")) > MAX_RESPONSE_BYTES:
        raise ValueError("Invalid CLI stream size")
    saw_thread = False
    saw_turn_start = False
    saw_turn_done = False
    result_text = None
    in_tokens = 0
    out_tokens = 0
    for line in stdout.splitlines():
        if not line.strip():
            continue
        event = json.loads(line, parse_constant=_reject_constant)
        if not isinstance(event, dict):
            raise ValueError("Invalid stream event")
        event_type = event.get("type")
        if event_type == "thread.started":
            if saw_thread:
                raise ValueError("Duplicate thread.started event")
            saw_thread = True
        elif event_type == "turn.started":
            if saw_turn_start or saw_turn_done:
                raise ValueError("Duplicate or late turn.started event")
            saw_turn_start = True
        elif event_type in ("item.started", "item.updated", "item.completed"):
            if saw_turn_done:
                raise ValueError("Unexpected item after turn.completed")
            item = event.get("item")
            if not isinstance(item, dict):
                raise ValueError("Invalid codex item")
            item_type = item.get("type")
            if item_type not in ("agent_message", "reasoning"):
                raise ValueError("Unexpected tool or command item in codex stream")
            if event_type == "item.completed" and item_type == "agent_message":
                if result_text is not None:
                    raise ValueError("Multiple agent_message items in codex stream")
                text = item.get("text")
                if not isinstance(text, str):
                    raise ValueError("Missing agent message text")
                result_text = text
        elif event_type == "turn.completed":
            if saw_turn_done:
                raise ValueError("Duplicate turn.completed event")
            saw_turn_done = True
            usage = event.get("usage") if isinstance(event.get("usage"), dict) else {}
            in_val = _nonneg_int(usage.get("input_tokens"))
            out_val = _nonneg_int(usage.get("output_tokens"))
            if in_val is not None:
                in_tokens = in_val
            if out_val is not None:
                out_tokens = out_val
        else:
            raise ValueError("Unexpected codex stream event type")
    if not (saw_thread and saw_turn_start and saw_turn_done) or result_text is None:
        raise ValueError("Incomplete Codex CLI stream")
    return result_text, in_tokens, out_tokens


def _parse_agy_stream(stdout):
    """Verify single-turn zero-tool-step agy stream-json output and extract text/usage."""
    if not isinstance(stdout, str) or len(stdout.encode("utf-8")) > MAX_RESPONSE_BYTES:
        raise ValueError("Invalid CLI stream size")
    saw_init = False
    result_text = None
    in_tokens = 0
    out_tokens = 0
    for line in stdout.splitlines():
        if not line.strip():
            continue
        event = json.loads(line, parse_constant=_reject_constant)
        if not isinstance(event, dict):
            raise ValueError("Invalid stream event")
        kind = event.get("event")
        if kind == "init":
            if saw_init:
                raise ValueError("Duplicate init event")
            saw_init = True
        elif kind == "step_update":
            if result_text is not None:
                raise ValueError("Unexpected step_update after result")
            step = event.get("step_update")
            if not isinstance(step, dict):
                raise ValueError("Invalid step_update")
            step_type = step.get("step_type")
            if step_type not in ("user_input", "agent_response", "thought"):
                raise ValueError("Unexpected tool step in agy stream")
        elif kind == "result":
            if result_text is not None:
                raise ValueError("Duplicate result event")
            payload = event.get("result")
            if not isinstance(payload, dict):
                raise ValueError("Invalid result payload")
            num_turns = payload.get("num_turns")
            if payload.get("status") != "SUCCESS" or type(num_turns) is not int or num_turns != 1:
                raise ValueError("Agy CLI turn failed or ran multiple turns")
            response = payload.get("response")
            if not isinstance(response, str):
                raise ValueError("Missing response text")
            result_text = response
            usage = payload.get("usage") if isinstance(payload.get("usage"), dict) else {}
            in_val = _nonneg_int(usage.get("input_tokens"))
            out_val = _nonneg_int(usage.get("output_tokens"))
            if in_val is not None:
                in_tokens = in_val
            if out_val is not None:
                out_tokens = out_val
        else:
            raise ValueError("Unexpected agy stream event type")
    if not saw_init or result_text is None:
        raise ValueError("Incomplete Agy CLI stream")
    return result_text, in_tokens, out_tokens


def validate_model_name(model):
    """Validate an optional model name; reject leading '-' flags, control chars, or >128 bytes."""
    if model is None:
        return None
    if not isinstance(model, str):
        raise TutorError("Model name must be a string.")
    if any(ord(ch) < 32 or ord(ch) == 127 for ch in model):
        raise TutorError("Invalid model name.")
    cleaned = model.strip()
    if not cleaned:
        return None
    if len(cleaned.encode("utf-8")) > MAX_MODEL_NAME_BYTES or not MODEL_NAME_RE.fullmatch(cleaned):
        raise TutorError("Invalid model name. Use 1-128 safe characters starting with a letter or digit.")
    return cleaned


def switch_provider(current_provider, provider_name, model=None):
    """Build a validated replacement TextProvider preserving cumulative session usage stats."""
    transport = getattr(current_provider, "transport", post_json)
    cli_runner = getattr(current_provider, "cli_runner", _run_claude_cli)
    new_provider = TextProvider(provider_name, model=model, transport=transport, cli_runner=cli_runner)
    if hasattr(current_provider, "usage_summary"):
        stats = current_provider.usage_summary()
        new_provider.calls = int(stats.get("calls", 0))
        new_provider.input_tokens = int(stats.get("input_tokens", 0))
        new_provider.output_tokens = int(stats.get("output_tokens", 0))
        new_provider.total_latency_ms = int(stats.get("total_latency_ms", 0))
    return new_provider


class TextProvider:
    """One pinned provider and model; structured output carries no executable capability."""

    def __init__(self, name, model=None, transport=post_json, cli_runner=_run_claude_cli):
        if name not in PROVIDERS:
            raise TutorError("Choose a supported provider explicitly.")
        cleaned_model = validate_model_name(model)
        if name in ("anthropic", "openai"):
            if not cleaned_model:
                raise TutorError("Choose a supported provider and model explicitly.")
            key_name = "ANTHROPIC_API_KEY" if name == "anthropic" else "OPENAI_API_KEY"
            self.key = os.environ.get(key_name, "")
            if not self.key.strip() or "\n" in self.key or "\r" in self.key:
                raise TutorError(f"Set {key_name} in your terminal before launching the tutor.")
            self.executable = None
        else:
            self.key = ""
            binary = CLI_EXECUTABLES[name]
            found = shutil.which(binary)
            self.executable = str(Path(found).resolve()) if found else None
            if not self.executable and cli_runner is _run_claude_cli:
                raise TutorError(f"CLI executable ('{binary}') was not found on PATH. Install and sign in first.")
        self.name = name
        self.model = cleaned_model
        self.transport = transport
        self.cli_runner = cli_runner
        self.calls = 0
        self.input_tokens = 0
        self.output_tokens = 0
        self.total_latency_ms = 0

    def usage_summary(self):
        return {
            "calls": self.calls,
            "input_tokens": self.input_tokens,
            "output_tokens": self.output_tokens,
            "total_latency_ms": self.total_latency_ms,
        }

    def _record_usage(self, elapsed_ms, input_tokens=0, output_tokens=0):
        self.calls += 1
        self.total_latency_ms += int(elapsed_ms)
        if type(input_tokens) is int and input_tokens >= 0:
            self.input_tokens += input_tokens
        if type(output_tokens) is int and output_tokens >= 0:
            self.output_tokens += output_tokens

    def reply(self, system, messages):
        """Accept only complete text responses from the tool-free model request."""
        started = time.monotonic()
        if self.name == "anthropic":
            text, in_tok, out_tok = self._anthropic(system, messages)
        elif self.name == "openai":
            text, in_tok, out_tok = self._openai(system, messages)
        elif self.name == "claude-cli":
            text, in_tok, out_tok = self._claude_cli(system, messages)
        elif self.name == "codex-cli":
            text, in_tok, out_tok = self._codex_cli(system, messages)
        else:
            text, in_tok, out_tok = self._agy_cli(system, messages)
        self._record_usage((time.monotonic() - started) * 1000.0, in_tok, out_tok)
        return text

    def _run_isolated_cli(self, cmd, prompt_text, parser, label):
        with tempfile.TemporaryDirectory(prefix="agent-kit-tutor-") as sandbox_dir:
            os.chmod(sandbox_dir, 0o700)
            resolved_cmd = [sandbox_dir if part == "__SANDBOX__" else part for part in cmd]
            if self.cli_runner is _run_claude_cli:
                completed = _run_claude_cli(resolved_cmd, sandbox_dir, prompt_text, _clean_cli_env(), label=label)
            else:
                completed = self.cli_runner(resolved_cmd, sandbox_dir, prompt_text, _clean_cli_env())
            if completed.returncode != 0:
                raise TutorError(f"{label} turn failed. Check your CLI sign-in and try again.")
            if any(Path(sandbox_dir).iterdir()):
                raise TutorError(f"{label} wrote unexpected files to its isolated workspace. Turn rejected.")
        try:
            return parser(completed.stdout)
        except (KeyError, TypeError, ValueError):
            raise TutorError(f"{label} did not satisfy the tool-free text protocol. No action was run.") from None

    def _claude_cli(self, system, messages):
        cmd = [
            self.executable or "claude",
            "-p",
            "--restricted",
            "--tools",
            "",
            "--strict-mcp-config",
            "--permission-mode",
            "dontAsk",
            "--no-session-persistence",
            "--setting-sources",
            "",
            "--output-format",
            "stream-json",
            "--verbose",
            "--system-prompt",
            system,
        ]
        if self.model:
            cmd.extend(["--model", self.model])
        return self._run_isolated_cli(cmd, _format_cli_prompt(messages), _parse_claude_stream, "Claude CLI")

    def _codex_cli(self, system, messages):
        cmd = [
            self.executable or "codex",
            "exec",
            "--sandbox",
            "read-only",
            "--ephemeral",
            "--ignore-user-config",
            "--ignore-rules",
            "--no-subagents",
            "--skip-git-repo-check",
            "--json",
            "-C",
            "__SANDBOX__",
        ]
        if self.model:
            cmd.extend(["-m", self.model])
        cmd.append("-")
        return self._run_isolated_cli(cmd, _format_cli_prompt(messages, system=system), _parse_codex_stream, "Codex CLI")

    def _agy_cli(self, system, messages):
        combined = _format_cli_prompt(messages, system=system)
        if len(combined.encode("utf-8")) > 96 * 1024:
            raise TutorError("Prompt exceeds Antigravity CLI argument limit. Drop an attached source (:drop) or start a fresh turn.")
        cmd = [
            self.executable or "agy",
            "--sandbox",
            "--disable-slash-commands",
            "--no-server",
            "--output-format",
            "stream-json",
        ]
        if self.model:
            cmd.extend(["--model", self.model])
        cmd.append("-p=" + combined)
        return self._run_isolated_cli(cmd, "", _parse_agy_stream, "Antigravity CLI")

    def _anthropic(self, system, messages):
        headers = {"Content-Type": "application/json", "x-api-key": self.key, "anthropic-version": "2023-06-01"}
        body = {"model": self.model, "system": system, "messages": messages, "max_tokens": 2048}
        response = self.transport("https://api.anthropic.com/v1/messages", headers, body)
        try:
            if response["stop_reason"] != "end_turn" or response["role"] != "assistant":
                raise ValueError("Incomplete or non-text turn")
            pieces = []
            for block in response["content"]:
                if block["type"] != "text" or not isinstance(block["text"], str):
                    raise ValueError("Unexpected content")
                pieces.append(block["text"])
            usage = response.get("usage") if isinstance(response.get("usage"), dict) else {}
            return "".join(pieces), usage.get("input_tokens", 0), usage.get("output_tokens", 0)
        except (KeyError, TypeError, ValueError):
            raise TutorError("Provider returned an incomplete or non-text turn. No action was run.") from None

    def _openai(self, system, messages):
        headers = {"Content-Type": "application/json", "Authorization": f"Bearer {self.key}"}
        body = {"model": self.model, "messages": [{"role": "system", "content": system}, *messages], "max_completion_tokens": 2048, "store": False}
        response = self.transport("https://api.openai.com/v1/chat/completions", headers, body)
        try:
            if len(response["choices"]) != 1:
                raise ValueError("Unexpected number of choices")
            choice = response["choices"][0]
            message = choice["message"]
            if choice["finish_reason"] != "stop" or message["role"] != "assistant":
                raise ValueError("Incomplete or non-text turn")
            if message.get("tool_calls") or message.get("function_call") or not isinstance(message["content"], str):
                raise ValueError("Unexpected content")
            usage = response.get("usage") if isinstance(response.get("usage"), dict) else {}
            return message["content"], usage.get("prompt_tokens", 0), usage.get("completion_tokens", 0)
        except (KeyError, TypeError, ValueError):
            raise TutorError("Provider returned an incomplete or non-text turn. No action was run.") from None
