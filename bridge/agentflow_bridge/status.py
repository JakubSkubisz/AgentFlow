"""What the helper is doing, for the AgentFlow menu-bar app (ADR 0017).

Written to ~/.agentflow/status.json (mode 0600, atomic replace) on every change: server
reachability, Claude Code sign-in, folders, and the running task with its current step.
It stays on this Mac; nothing here is sent anywhere."""
from __future__ import annotations

import json
import os
import time
from pathlib import Path
from typing import Any, Optional

PATH = Path(os.environ.get("AGENTFLOW_STATUS_FILE", "~/.agentflow/status.json")).expanduser()
_state: dict[str, Any] = {"pid": os.getpid(), "started_at": time.time(), "server": "starting",
                          "task": None, "last_task": None}


def update(**fields: Any) -> None:
    _state.update(fields)
    _state["updated_at"] = time.time()
    try:
        PATH.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        tmp = PATH.with_suffix(".tmp")
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w") as f:
            json.dump(_state, f)
        os.replace(tmp, PATH)
    except OSError:
        pass                    # status is best effort; the helper keeps working


def task_started(task: dict[str, Any]) -> None:
    agent = {"dictate": "Type on Mac", "claude": "Claude"}.get(task.get("agent") or "", "Claude Code")
    update(task={"id": task["id"][:8], "agent": agent, "project": task.get("project"),
                 "step": "Starting", "approval": None, "started_at": time.time()})


def step(text: str) -> None:
    if _state.get("task"):
        update(task={**_state["task"], "step": text[:120]})


def approval(title: Optional[str]) -> None:
    if _state.get("task"):
        update(task={**_state["task"], "approval": title[:120] if title else None})


def task_finished(ok: bool, summary: str = "") -> None:
    t = _state.get("task") or {}
    update(task=None, last_task={"agent": t.get("agent"), "project": t.get("project"), "ok": ok,
                                 "summary": summary[:120], "at": time.time()})


def get() -> dict[str, Any]:
    return dict(_state)
