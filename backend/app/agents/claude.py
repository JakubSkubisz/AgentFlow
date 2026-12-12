"""Claude provider: one Messages API call per request (Phase 3, ADR 0008).

Runs on the server only: the credential (a Console sign-in from `ant auth login`,
or ANTHROPIC_API_KEY) is resolved by the SDK and never reaches the watch or phone.
Returns a watch-sized summary and a full answer via structured output."""
from __future__ import annotations

import json
from typing import Any, Callable, Optional

import anthropic

from .base import AgentError, AgentResult, watch_clip

SYSTEM = """You are Claude, answering requests spoken into AgentFlow, a voice app on a \
Garmin watch. The request is a raw speech-to-text transcript: it can lack punctuation \
or contain small recognition errors, so read it for intent.

Reply with two fields:
- watch: the answer itself in at most 12 words, readable at a glance on a small round \
screen. Plain text, no Markdown, no preamble.
- answer: the complete answer for the phone, in Markdown. Lead with the answer; make it \
as long as the request needs and no longer.

You can't take actions: you have no access to the user's reminders, calendar, messages, \
accounts or devices. If asked to do something like that, say so briefly in `watch` and \
give the most useful written help in `answer` (for example, the text of the reminder). \
If the request is unclear, say what you understood in `watch` and ask one short \
clarifying question in `answer`."""

SCHEMA = {
    "type": "object",
    "properties": {"watch": {"type": "string"}, "answer": {"type": "string"}},
    "required": ["watch", "answer"],
    "additionalProperties": False,
}

FALLBACK_BETA = "server-side-fallback-2026-07-01"


class ClaudeAgent:
    name = "claude"

    def __init__(self, model: str, effort: str, client_factory: Optional[Callable[[], Any]] = None):
        self.model = model
        self.effort = effort
        self._factory = client_factory or (lambda: anthropic.Anthropic(timeout=60.0, max_retries=2))
        self._client = None

    def _get_client(self):
        if self._client is None:
            self._client = self._factory()
        return self._client

    def run(self, prompt: str) -> AgentResult:
        try:
            resp = self._get_client().beta.messages.create(
                model=self.model,
                max_tokens=16000,
                system=SYSTEM,
                messages=[{"role": "user", "content": prompt}],
                output_config={"effort": self.effort, "format": {"type": "json_schema", "schema": SCHEMA}},
                # On a policy decline, the API retries on a fallback model in the same call.
                betas=[FALLBACK_BETA],
                fallbacks="default",
            )
        except anthropic.AuthenticationError as e:   # e.g. the Console sign-in expired
            raise AgentError("Claude sign-in needed on the server.", f"auth: {e.message}")
        except anthropic.PermissionDeniedError as e:
            raise AgentError("Claude isn't set up on the server.", f"permission: {e.message}")
        except anthropic.RateLimitError as e:
            raise AgentError("Claude is busy. Try again in a minute.", f"rate_limit: {e.message}")
        except anthropic.BadRequestError as e:
            raise AgentError("Claude couldn't take that request.", f"bad_request: {e.message}")
        except anthropic.APIStatusError as e:
            raise AgentError("Claude had a problem. Try again.", f"status {e.status_code}: {e.message}")
        except anthropic.APITimeoutError:
            raise AgentError("Claude took too long. Try again.", "timeout")
        except anthropic.APIConnectionError as e:
            raise AgentError("Couldn't reach Claude.", f"connection: {e}")
        except TypeError as e:   # no credential at all (no `ant auth login`, no key)
            raise AgentError("Claude sign-in needed on the server.", f"client: {e}")

        if resp.stop_reason == "refusal":
            raise AgentError("Claude declined to answer that.", "refusal")
        if resp.stop_reason == "max_tokens":
            raise AgentError("Claude's answer was too long.", "max_tokens")

        # Text after the last fallback switch point is the final model's answer.
        blocks = list(resp.content)
        last_fb = max((i for i, b in enumerate(blocks) if b.type == "fallback"), default=-1)
        text = "".join(b.text for b in blocks[last_fb + 1:] if b.type == "text")
        try:
            data = json.loads(text)
            watch, answer = str(data["watch"]).strip(), str(data["answer"]).strip()
        except (ValueError, KeyError, TypeError):
            raise AgentError("Claude's answer couldn't be read.", "unparseable output")
        if not answer:
            raise AgentError("Claude returned an empty answer.", "empty")
        return AgentResult(
            summary=watch_clip(watch or answer), answer=answer,
            provider="anthropic", model=resp.model, is_mock=False,
        )
