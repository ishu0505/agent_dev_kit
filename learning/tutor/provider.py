"""Fixed-endpoint model APIs with no tool capability or command dispatch."""

import json
import os
import selectors
import shutil
import subprocess
import tempfile
import time
from pathlib import Path
from urllib import error, request

from .enrollment import TutorError

MAX_RESPONSE_BYTES = 1024 * 1024
PROVIDERS = ("anthropic", "openai", "claude-cli")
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


def _format_cli_prompt(messages):
    """Serialize multi-turn conversation messages as explicit untrusted JSON data."""
    return (
        "Conversation transcript (JSON data only; reply with one JSON object matching the system instructions):\n"
        + json.dumps(messages, ensure_ascii=False)
    )


def _run_claude_cli(cmd, cwd, prompt_text, env, timeout=120):
    """Run Claude CLI with multiplexed non-blocking stdin/stdout, bounded capture and strict UTF-8."""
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
        raise TutorError("Could not launch the Claude CLI executable.") from None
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
                    raise TutorError("Claude CLI timed out. Retry your request.")
                ready = sel.select(timeout=remaining)
                if not ready:
                    proc.kill()
                    proc.wait()
                    raise TutorError("Claude CLI timed out. Retry your request.")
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
                            raise TutorError("Could not read output from Claude CLI.") from error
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
                            raise TutorError("Claude CLI response exceeded the size limit.")
        remaining = max(0.1, deadline - time.monotonic())
        returncode = proc.wait(timeout=remaining)
    except subprocess.TimeoutExpired:
        proc.kill()
        proc.wait()
        raise TutorError("Claude CLI timed out. Retry your request.") from None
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
        raise TutorError("Claude CLI returned invalid UTF-8 output. No action was run.") from None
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
            if "num_turns" in event and event["num_turns"] != 1:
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


class TextProvider:
    """One pinned provider and model; structured output carries no executable capability."""

    def __init__(self, name, model="", transport=post_json, cli_runner=_run_claude_cli):
        if name not in PROVIDERS:
            raise TutorError("Choose a supported provider explicitly.")
        cleaned_model = (model or "").strip()
        if name in ("anthropic", "openai"):
            if not cleaned_model:
                raise TutorError("Choose a supported provider and model explicitly.")
            key_name = "ANTHROPIC_API_KEY" if name == "anthropic" else "OPENAI_API_KEY"
            self.key = os.environ.get(key_name, "")
            if not self.key.strip() or "\n" in self.key or "\r" in self.key:
                raise TutorError(f"Set {key_name} in your terminal before launching the tutor.")
            self.executable = None
        else:
            if cleaned_model and (cleaned_model.startswith("-") or any(ch.isspace() or not ch.isprintable() for ch in cleaned_model)):
                raise TutorError("Invalid model name for claude-cli.")
            self.key = ""
            found = shutil.which("claude")
            self.executable = str(Path(found).resolve()) if found else None
            if not self.executable and cli_runner is _run_claude_cli:
                raise TutorError("Claude CLI ('claude') was not found on PATH. Install and sign in to Claude Code first.")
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
        else:
            text, in_tok, out_tok = self._claude_cli(system, messages)
        self._record_usage((time.monotonic() - started) * 1000.0, in_tok, out_tok)
        return text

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
        with tempfile.TemporaryDirectory(prefix="agent-kit-tutor-") as sandbox_dir:
            os.chmod(sandbox_dir, 0o700)
            completed = self.cli_runner(cmd, sandbox_dir, _format_cli_prompt(messages), _clean_cli_env())
            if completed.returncode != 0:
                raise TutorError("Claude CLI turn failed. Check your Claude Code sign-in and try again.")
            if any(Path(sandbox_dir).iterdir()):
                raise TutorError("Claude CLI wrote unexpected files to its isolated workspace. Turn rejected.")
        try:
            return _parse_claude_stream(completed.stdout)
        except (KeyError, TypeError, ValueError):
            raise TutorError("Claude CLI did not satisfy the tool-free text protocol. No action was run.") from None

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
