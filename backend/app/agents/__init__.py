"""Agent adapters (Phase 3, docs/adr/0008-phase3-ask-claude.md).

Provider-independent: the tasks API talks to an `Agent`; Claude is the first
provider. Mock agents are labelled ([MOCK] prefix, is_mock=True)."""
from .base import TERMINAL_STATES, Agent, AgentError, AgentResult, TaskState, watch_clip
from .factory import make_agent

__all__ = ["Agent", "AgentError", "AgentResult", "TaskState", "TERMINAL_STATES", "make_agent", "watch_clip"]
