"""Mock agent for tests and for running without credentials. Clearly labelled."""
from __future__ import annotations

from .base import AgentError, AgentResult, watch_clip


class MockAgent:
    name = "mock"

    def __init__(self, fail_with: str | None = None):
        self.fail_with = fail_with
        self.calls: list[str] = []

    def run(self, prompt: str) -> AgentResult:
        self.calls.append(prompt)
        if self.fail_with:
            raise AgentError(self.fail_with)
        return AgentResult(
            summary=watch_clip(f"[MOCK] Answer to: {prompt}"),
            answer=f"[MOCK] This is a sample answer. You asked: {prompt}",
            provider="mock", model="mock", is_mock=True,
        )
