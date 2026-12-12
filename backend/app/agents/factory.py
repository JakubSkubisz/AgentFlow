from __future__ import annotations

from ..config import Settings
from .base import Agent


def make_agent(settings: Settings) -> Agent:
    if settings.agent == "claude":
        from .claude import ClaudeAgent
        return ClaudeAgent(settings.claude_model, settings.claude_effort)
    if settings.agent == "mock":
        from .mock import MockAgent
        return MockAgent()
    raise ValueError(f"unknown agent provider: {settings.agent}")
