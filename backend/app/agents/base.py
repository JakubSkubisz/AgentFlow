"""The provider-independent agent interface and task states."""
from __future__ import annotations

from dataclasses import dataclass
from enum import Enum
from typing import Protocol

# Longest summary sent to the watch: about two lines on a 416 px round screen.
WATCH_MAX_CHARS = 90


class TaskState(str, Enum):
    QUEUED = "queued"
    RUNNING = "running"
    AWAITING_APPROVAL = "awaiting_approval"   # Claude Code approvals arrive in Phase 4
    COMPLETED = "completed"
    FAILED = "failed"
    CANCELLED = "cancelled"


TERMINAL_STATES = {TaskState.COMPLETED.value, TaskState.FAILED.value, TaskState.CANCELLED.value}


@dataclass(frozen=True)
class AgentResult:
    summary: str     # fits the watch
    answer: str      # full answer for the phone (Markdown)
    provider: str
    model: str
    is_mock: bool


class AgentError(Exception):
    """A failure with a short, user-facing message (shown on the watch)."""

    def __init__(self, public: str, detail: str = ""):
        super().__init__(detail or public)
        self.public = public
        self.detail = detail


class Agent(Protocol):
    name: str

    def run(self, prompt: str) -> AgentResult:
        """Answer one request. Raises AgentError on failure. Blocking."""


def watch_clip(text: str, limit: int = WATCH_MAX_CHARS) -> str:
    """One line for the watch: whitespace collapsed, cut at a word with an ellipsis."""
    s = " ".join(text.split())
    if len(s) <= limit:
        return s
    cut = s[: limit - 1]
    if " " in cut[limit // 2:]:
        cut = cut[: cut.rfind(" ")]
    return cut.rstrip(" ,;:.-") + "…"
