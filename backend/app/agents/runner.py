"""Runs agent tasks off the request thread with bounded concurrency."""
from __future__ import annotations

import logging
import threading
from concurrent.futures import Future, ThreadPoolExecutor, wait

from sqlalchemy import select

from ..models import Task, utcnow
from ..security import audit
from .base import Agent, AgentError, TaskState

log = logging.getLogger("agentflow.tasks")


class TaskRunner:
    def __init__(self, sessionmaker, agent: Agent, workers: int):
        self._sm = sessionmaker
        self.agent = agent
        self._pool = ThreadPoolExecutor(max_workers=workers, thread_name_prefix="agent")
        self._futures: set[Future] = set()
        self._lock = threading.Lock()

    def recover(self) -> int:
        """Tasks cut off by a restart can't resume: fail them so clients stop waiting."""
        with self._sm() as db:
            stale = list(db.scalars(select(Task).where(
                Task.status.in_([TaskState.QUEUED.value, TaskState.RUNNING.value, TaskState.AWAITING_APPROVAL.value]))))
            for t in stale:
                t.status, t.error, t.finished_at = TaskState.FAILED.value, "Server restarted. Ask again.", utcnow()
                audit(db, "task.failed", device_id=t.device_id, detail={"task_id": t.id, "reason": "restart"})
            db.commit()
            return len(stale)

    def submit(self, task_id: str) -> None:
        fut = self._pool.submit(self._run, task_id)
        with self._lock:
            self._futures.add(fut)
        fut.add_done_callback(lambda f: self._discard(f))

    def _discard(self, f: Future) -> None:
        with self._lock:
            self._futures.discard(f)

    def drain(self, timeout: float = 10.0) -> None:
        """Wait for submitted work (tests, shutdown)."""
        with self._lock:
            pending = list(self._futures)
        wait(pending, timeout=timeout)

    def _run(self, task_id: str) -> None:
        with self._sm() as db:
            t = db.get(Task, task_id)
            if t is None or t.status != TaskState.QUEUED.value:
                return   # cancelled before it started
            t.status, t.started_at = TaskState.RUNNING.value, utcnow()
            prompt = t.prompt or ""
            db.commit()
        try:
            result, err = self.agent.run(prompt), None
        except AgentError as e:
            result, err = None, e
        except Exception as e:  # never leave a task running forever
            log.exception("agent crashed")
            result, err = None, AgentError("Something went wrong. Try again.", repr(e))
        with self._sm() as db:
            t = db.get(Task, task_id)
            if t is None or t.status != TaskState.RUNNING.value:
                return   # cancelled while running: drop the result
            t.finished_at = utcnow()
            if result is not None:
                t.status = TaskState.COMPLETED.value
                t.summary, t.answer = result.summary, result.answer
                t.provider, t.model, t.is_mock = result.provider, result.model, result.is_mock
                audit(db, "task.completed", device_id=t.device_id,
                      detail={"task_id": t.id, "provider": result.provider, "model": result.model,
                              "answer_chars": len(result.answer)})
            else:
                t.status, t.error = TaskState.FAILED.value, err.public
                audit(db, "task.failed", device_id=t.device_id,
                      detail={"task_id": t.id, "reason": err.detail[:300]})
            db.commit()
