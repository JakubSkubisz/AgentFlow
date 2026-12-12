"""Agent tasks (Phase 3, ADR 0008): a device asks an agent; the server runs it.

  POST /v0/tasks                  {"agent": "claude", "prompt": str, "recording_id"?}  Idempotency-Key
  GET  /v0/tasks/{id}             status, and summary/answer once completed
  POST /v0/tasks/{id}/cancel      queued/running -> cancelled (a late answer is dropped)
  POST /v0/tasks/{id}/ack         the device stored the answer: the server erases the text

States: queued -> running -> completed | failed | cancelled (awaiting_approval: Phase 4).
Prompt and answer text are erased on ack, or after the transcript retention window (ADR 0007)."""
from __future__ import annotations

import datetime as dt
from typing import Literal, Optional

from fastapi import APIRouter, Depends, Header, HTTPException, Request
from pydantic import BaseModel, Field
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from ..agents import TERMINAL_STATES, TaskState
from ..deps import get_auth, get_db
from ..models import Task, utcnow
from ..security import SCOPE_AGENT_ASK, AuthContext, audit

router = APIRouter(prefix="/v0/tasks", tags=["tasks"])


class CreateIn(BaseModel):
    agent: Literal["claude"]   # "claude_code" arrives with the desktop bridge (Phase 4)
    prompt: str = Field(min_length=1, max_length=20000)
    recording_id: Optional[str] = Field(default=None, max_length=32)


def _view(t: Task) -> dict:
    return {
        "id": t.id,
        "agent": t.agent,
        "status": t.status,
        "summary": t.summary,
        "answer": t.answer,
        "error": t.error,
        "model": t.model,
        "is_mock": t.is_mock,
        "erased": t.erased_at is not None,
    }


def erase_task(db: Session, t: Task, reason: str) -> None:
    if t.erased_at is not None:
        return
    t.prompt = t.summary = t.answer = None
    t.erased_at = utcnow()
    audit(db, "task.erased", device_id=t.device_id, detail={"task_id": t.id, "reason": reason})


def purge_old_tasks(db: Session, retention_hours: int) -> int:
    cutoff = utcnow() - dt.timedelta(hours=retention_hours)
    old = list(db.scalars(select(Task).where(Task.erased_at.is_(None), Task.created_at < cutoff)))
    for t in old:
        if t.status not in TERMINAL_STATES:
            t.status, t.error = TaskState.FAILED.value, "Expired."
        erase_task(db, t, "retention")
    db.commit()
    return len(old)


def _own(db: Session, ctx: AuthContext, task_id: str) -> Task:
    t = db.get(Task, task_id)
    if t is None or t.device_id != ctx.device.id:
        raise HTTPException(status_code=404, detail="not_found")
    return t


@router.post("")
def create(
    body: CreateIn,
    request: Request,
    idempotency_key: str = Header(min_length=8, max_length=64),
    ctx: AuthContext = Depends(get_auth),
    db: Session = Depends(get_db),
) -> dict:
    ctx.require_scope(SCOPE_AGENT_ASK)
    settings = request.app.state.settings
    existing = db.scalar(select(Task).where(
        Task.device_id == ctx.device.id, Task.idempotency_key == idempotency_key))
    if existing is not None:
        return _view(existing)     # a retry: same task, never a second (billed) run
    prompt = body.prompt.strip()
    if not prompt:
        raise HTTPException(status_code=422, detail="empty_prompt")
    if len(prompt) > settings.limits.max_prompt_chars:
        raise HTTPException(status_code=413, detail="prompt_too_long")
    hour_ago = utcnow() - dt.timedelta(hours=1)
    recent = db.scalar(select(func.count()).select_from(Task).where(
        Task.device_id == ctx.device.id, Task.created_at >= hour_ago))
    if recent >= settings.limits.tasks_per_hour_per_device:
        raise HTTPException(status_code=429, detail="task_rate_limited")

    t = Task(device_id=ctx.device.id, idempotency_key=idempotency_key, agent=body.agent,
             status=TaskState.QUEUED.value, prompt=prompt)
    db.add(t)
    db.flush()   # assigns t.id
    audit(db, "task.created", device_id=ctx.device.id,
          detail={"task_id": t.id, "agent": body.agent, "prompt_chars": len(prompt),
                  "recording_id": body.recording_id})
    db.commit()
    request.app.state.task_runner.submit(t.id)
    return _view(t)


@router.get("/{task_id}")
def get_task(task_id: str, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    ctx.require_scope(SCOPE_AGENT_ASK)
    return _view(_own(db, ctx, task_id))


@router.post("/{task_id}/cancel")
def cancel(task_id: str, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    ctx.require_scope(SCOPE_AGENT_ASK)
    t = _own(db, ctx, task_id)
    if t.status not in TERMINAL_STATES:
        t.status, t.finished_at = TaskState.CANCELLED.value, utcnow()
        audit(db, "task.cancelled", device_id=ctx.device.id, detail={"task_id": t.id})
        db.commit()
    return _view(t)


@router.post("/{task_id}/ack")
def ack(task_id: str, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    """The device stored the result: forget the words (ADR 0007). Idempotent."""
    ctx.require_scope(SCOPE_AGENT_ASK)
    t = _own(db, ctx, task_id)
    if t.status not in TERMINAL_STATES:
        raise HTTPException(status_code=409, detail="not_finished")
    erase_task(db, t, "delivered")
    db.commit()
    return _view(t)
