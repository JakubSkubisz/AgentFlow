"""Agent tasks (Phase 3, ADR 0008): a device asks an agent; the server runs it.

  POST /v0/tasks                  {"agent": "claude", "prompt": str, "recording_id"?}  Idempotency-Key
  GET  /v0/tasks/{id}             status, and summary/answer once completed
  POST /v0/tasks/{id}/cancel      queued/running -> cancelled (a late answer is dropped)
  POST /v0/tasks/{id}/ack         the device stored the answer: the server erases the text
  POST /v0/tasks/{id}/approvals/{aid}  {"decision": "allow" | "deny"}  (Claude Code, ADR 0009)

States: queued -> running -> completed | failed | cancelled; Claude Code tasks also pass
through awaiting_approval while a permission prompt waits for the watch.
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
from ..models import Approval, Task, utcnow, AllowRule
from ..risk import always_rule
from ..security import SCOPE_AGENT_ASK, AuthContext, audit

router = APIRouter(prefix="/v0/tasks", tags=["tasks"])


class CreateIn(BaseModel):
    agent: Literal["claude", "claude_code", "dictate"]
    prompt: str = Field(min_length=1, max_length=20000)
    recording_id: Optional[str] = Field(default=None, max_length=32)
    project: Optional[str] = Field(default=None, max_length=64)   # claude_code: a name on the Mac's allowlist


class DecisionIn(BaseModel):
    decision: Literal["allow", "deny", "always"]
    sure: bool = False     # risky prompts: the watch's "Are you sure?" was answered Yes


def settle_approval(a: Approval) -> Approval:
    """Expiry is evaluated lazily: an unanswered approval becomes a denial."""
    if a.status == "pending" and utcnow() >= a.expires_at:
        a.status, a.decided_at = "expired", utcnow()
    return a


def pending_approval(db: Session, t: Task) -> Optional[Approval]:
    a = db.scalar(select(Approval).where(Approval.task_id == t.id, Approval.status == "pending")
                  .order_by(Approval.created_at.desc()))
    return settle_approval(a) if a is not None and settle_approval(a).status == "pending" else None


def _view(t: Task, approval: Optional[Approval] = None) -> dict:
    left = None
    if approval is not None:
        left = max(0, int((approval.expires_at - utcnow()).total_seconds()))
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
        "project": t.project,
        "step": t.step,
        "cost_usd": t.cost_usd,
        "approval": None if approval is None else {
            "id": approval.id, "tool": approval.tool, "title": approval.title,
            "detail": approval.detail, "expires_in_s": left, "risky": bool(approval.risky),
            "can_always": bool(t.project) and always_rule(approval.tool, approval.detail or "") is not None,
        },
    }


def erase_task(db: Session, t: Task, reason: str) -> None:
    if t.erased_at is not None:
        return
    t.prompt = t.summary = t.answer = t.step = None
    t.erased_at = utcnow()
    for a in db.scalars(select(Approval).where(Approval.task_id == t.id)):
        a.title = a.detail = None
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


MAC_MISSED = "Your Mac didn't pick it up in time. Nothing ran."


def fail_if_unclaimed(t: Task, max_s: int) -> bool:
    """A queued task older than max_s fails for good: the Mac must never run it later."""
    if t.status == TaskState.QUEUED.value and t.created_at < utcnow() - dt.timedelta(seconds=max_s):
        t.status, t.error, t.finished_at = TaskState.FAILED.value, MAC_MISSED, utcnow()
        return True
    return False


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

    project = None
    # dictate (Phase 2, ADR 0011): typed at the cursor on the user's Mac by the bridge.
    via_bridge = body.agent in ("claude_code", "dictate") or settings.agent == "bridge"
    acct = ctx.device.account_id          # Phase 5: only this account's own Mac
    if via_bridge:
        bridge = request.app.state.bridge
        if not bridge.online(acct, settings.limits.bridge_offline_after_s):
            raise HTTPException(status_code=503, detail="mac_offline")
    if body.agent == "claude_code":
        names = bridge.projects(acct)
        project = body.project or (names[0] if names else None)
        if project is None or project not in names:
            raise HTTPException(status_code=422, detail="unknown_project")
    t = Task(device_id=ctx.device.id, idempotency_key=idempotency_key, agent=body.agent,
             status=TaskState.QUEUED.value, prompt=prompt, project=project)
    db.add(t)
    db.flush()   # assigns t.id
    audit(db, "task.created", device_id=ctx.device.id,
          detail={"task_id": t.id, "agent": body.agent, "prompt_chars": len(prompt),
                  "recording_id": body.recording_id})
    db.commit()
    if not via_bridge:
        request.app.state.task_runner.submit(t.id)
    # Otherwise the task waits for the user's desktop bridge to claim it (api/bridge.py).
    return _view(t)


@router.get("/projects")
def mac_projects(request: Request, ctx: AuthContext = Depends(get_auth)) -> dict:
    """ADR 0027: the folders on this account's Mac that Claude Code may work in, so the phone can
    match "Claude Code in <folder>, …". The first is the default."""
    ctx.require_scope(SCOPE_AGENT_ASK)
    s = request.app.state.settings
    bridge = request.app.state.bridge
    acct = ctx.device.account_id
    return {"online": bridge.online(acct, s.limits.bridge_offline_after_s), "projects": bridge.projects(acct)}


@router.get("/{task_id}")
def get_task(task_id: str, request: Request, ctx: AuthContext = Depends(get_auth),
             db: Session = Depends(get_db)) -> dict:
    ctx.require_scope(SCOPE_AGENT_ASK)
    t = _own(db, ctx, task_id)
    s = request.app.state.settings
    if (t.agent in ("claude_code", "dictate") or s.agent == "bridge") and fail_if_unclaimed(t, s.limits.unclaimed_task_s):
        audit(db, "task.unclaimed", device_id=ctx.device.id, detail={"task_id": t.id})
    a = pending_approval(db, t) if t.status == TaskState.AWAITING_APPROVAL.value else None
    db.commit()   # persists a lazily expired approval
    return _view(t, a)


@router.post("/{task_id}/cancel")
def cancel(task_id: str, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    ctx.require_scope(SCOPE_AGENT_ASK)
    t = _own(db, ctx, task_id)
    if t.status not in TERMINAL_STATES:
        t.status, t.finished_at = TaskState.CANCELLED.value, utcnow()
        for a in db.scalars(select(Approval).where(Approval.task_id == t.id, Approval.status == "pending")):
            a.status, a.decided_at = "cancelled", utcnow()
        audit(db, "task.cancelled", device_id=ctx.device.id, detail={"task_id": t.id})
        db.commit()
    return _view(t)


@router.post("/{task_id}/approvals/{approval_id}")
def decide(task_id: str, approval_id: str, body: DecisionIn,
           ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    """A human's answer to a Claude Code permission prompt. Idempotent for the same answer."""
    ctx.require_scope(SCOPE_AGENT_ASK)
    t = _own(db, ctx, task_id)
    a = db.get(Approval, approval_id)
    if a is None or a.task_id != t.id:
        raise HTTPException(status_code=404, detail="not_found")
    settle_approval(a)
    wanted = "denied" if body.decision == "deny" else "allowed"
    rule = None
    if a.status == "pending" and wanted == "allowed":
        if a.risky and not body.sure:
            raise HTTPException(status_code=409, detail="confirm_risky")
        if body.decision == "always":
            rule = always_rule(a.tool, a.detail or "")
            if rule is None or not t.project:
                raise HTTPException(status_code=422, detail="always_not_offered")
    if a.status == "pending":
        a.status, a.decided_at, a.decided_by = wanted, utcnow(), ctx.device.id
        if rule is not None:
            acct = ctx.device.account_id
            same = select(AllowRule).where(AllowRule.project == t.project, AllowRule.rule == rule,
                                           AllowRule.account_id == acct if acct else AllowRule.account_id.is_(None))
            if db.scalar(same) is None:
                db.add(AllowRule(account_id=acct, project=t.project, rule=rule))
            audit(db, "allow_rule.added", device_id=ctx.device.id, detail={"project": t.project, "tool": a.tool})
        if t.status == TaskState.AWAITING_APPROVAL.value:
            t.status = TaskState.RUNNING.value
        audit(db, "approval.decided", device_id=ctx.device.id,
              detail={"task_id": t.id, "approval_id": a.id, "tool": a.tool, "decision": wanted})
        db.commit()
    elif a.status != wanted:
        db.commit()
        raise HTTPException(status_code=409, detail=f"already_{a.status}")
    return {"id": a.id, "status": a.status}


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
