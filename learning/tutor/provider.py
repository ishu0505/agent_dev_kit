"""Fixed-endpoint model APIs with no tool capability or command dispatch."""

import json
import os
import time
from urllib import error, request

from .enrollment import TutorError

MAX_RESPONSE_BYTES = 1024 * 1024
PROVIDERS = ("anthropic", "openai")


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


class TextProvider:
    """One pinned provider and model; structured output carries no executable capability."""

    def __init__(self, name, model, transport=post_json):
        if name not in PROVIDERS or not model.strip():
            raise TutorError("Choose a supported provider and model explicitly.")
        key_name = "ANTHROPIC_API_KEY" if name == "anthropic" else "OPENAI_API_KEY"
        self.key = os.environ.get(key_name, "")
        if not self.key.strip() or "\n" in self.key or "\r" in self.key:
            raise TutorError(f"Set {key_name} in your terminal before launching the tutor.")
        self.name = name
        self.model = model
        self.transport = transport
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
        else:
            text, in_tok, out_tok = self._openai(system, messages)
        self._record_usage((time.monotonic() - started) * 1000.0, in_tok, out_tok)
        return text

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
