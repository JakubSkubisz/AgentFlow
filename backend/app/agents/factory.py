from __future__ import annotations

from ..config import Settings
from .base import Agent


def make_agent(settings: Settings) -> Agent:
    if settings.agent == "claude":
        from .claude import ClaudeAgent
        return ClaudeAgent(settings.claude_model, settings.claude_effort)
    if settings.agent == "bridge":
        from .base import AgentError

        class _BridgeOnly:
            """Ask Claude goes to the user's Mac (ADR 0010); the server never calls Claude."""
            def run(self, prompt):
                raise AgentError("Ask goes through your Mac.", "server agent disabled")
        return _BridgeOnly()
    if settings.agent == "mock":
        from .mock import MockAgent
        return MockAgent()
    raise ValueError(f"unknown agent provider: {settings.agent}")
