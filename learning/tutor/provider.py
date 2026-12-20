"""Fixed-endpoint model APIs with no tool capability or command dispatch."""

import json
import os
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

    def reply(self, system, messages):
        """Accept only complete text responses from the tool-free model request."""
        if self.name == "anthropic":
            return self._anthropic(system, messages)
        return self._openai(system, messages)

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
            return "".join(pieces)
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
            return message["content"]
        except (KeyError, TypeError, ValueError):
            raise TutorError("Provider returned an incomplete or non-text turn. No action was run.") from None
