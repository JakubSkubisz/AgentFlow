"""The desktop bridge's side of Claude Code tasks (Phase 4, ADR 0009).

The bridge runs on the user's Mac, connects out to this server with a token that has
only the bridge:run scope, and runs claimed tasks with the Claude Agent SDK inside
folders that only the Mac's own allowlist names.

  POST /v0/bridge/heartbeat                 {"projects": [names]}  -> online for 60 s
  POST /v0/bridge/claim                     long-poll: next queued claude_code task (and Ask
                                            Claude when AGENTFLOW_AGENT=bridge), or 204
  GET  /v0/bridge/tasks/{id}                status (the bridge stops on cancel)
  POST /v0/bridge/tasks/{id}/progress       {"step": str}
  POST /v0/bridge/tasks/{id}/approvals      {"tool", "title", "detail"} -> approval
  GET  /v0/bridge/approvals/{aid}           long-poll until decided / expired / cancelled
  POST /v0/bridge/tasks/{id}/finish         {"ok", "summary", "answer", "error", "cost_usd", "model"}
"""
from __future__ import annotations

import datetime as dt
import threading
import time
from typing import Dict, List, Optional, Tuple

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.orm import Session

from ..agents import TERMINAL_STATES, TaskState, watch_clip
from ..deps import get_auth, get_db
from ..models import Account, AllowRule, Approval, Device, Task, utcnow
from ..risk import is_risky
from ..security import SCOPE_BRIDGE, AuthContext, audit
from .tasks import fail_if_unclaimed, settle_approval

router = APIRouter(prefix="/v0/bridge", tags=["bridge"])


class BridgeState:
    """Liveness of each account's bridge (one Mac per account, Phase 5), in memory.
    Keyed by account id; None is the pre-account single-operator setup."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._seen: Dict[Optional[str], Tuple[float, List[str]]] = {}

    def beat(self, account: Optional[str], projects: List[str]) -> None:
        with self._lock:
            self._seen[account] = (time.monotonic(), list(projects))

    def online(self, account: Optional[str], within_s: float) -> bool:
        s = self._seen.get(account)
        return s is not None and time.monotonic() - s[0] < within_s

    def projects(self, account: Optional[str]) -> List[str]:
        s = self._seen.get(account)
        return list(s[1]) if s else []


class HeartbeatIn(BaseModel):
    projects: List[str] = Field(max_length=20)


class ProgressIn(BaseModel):
    step: str = Field(max_length=120)


class ApprovalIn(BaseModel):
    tool: str = Field(max_length=64)
    title: str = Field(max_length=120)
    detail: str = Field(default="", max_length=2000)


class FinishIn(BaseModel):
    ok: bool
    summary: str = Field(default="", max_length=400)
    answer: str = Field(default="", max_length=100_000)
    error: str = Field(default="", max_length=300)
    cost_usd: Optional[float] = None
    model: Optional[str] = Field(default=None, max_length=64)


def _bridge(ctx: AuthContext) -> AuthContext:
    ctx.require_scope(SCOPE_BRIDGE)
    return ctx


def _same_account(db: Session, ctx: AuthContext, t: Optional[Task]) -> bool:
    owner = db.get(Device, t.device_id) if t is not None else None
    return owner is not None and owner.account_id == ctx.device.account_id


def _task(db: Session, task_id: str, ctx: AuthContext) -> Task:
    t = db.get(Task, task_id)
    # The bridge only sees its own account's Claude Code / dictation tasks and the Ask
    # Claude tasks it claimed itself (Phase 5: never another account's).
    if t is None or not (t.agent in ("claude_code", "dictate") or t.claimed_at is not None) \
            or not _same_account(db, ctx, t):
        raise HTTPException(status_code=404, detail="not_found")
    return t


def _status(t: Task) -> dict:
    return {"id": t.id, "status": t.status}


@router.post("/heartbeat")
def heartbeat(body: HeartbeatIn, request: Request, ctx: AuthContext = Depends(get_auth)) -> dict:
    _bridge(ctx)
    names = [p[:64] for p in body.projects]
    request.app.state.bridge.beat(ctx.device.account_id, names)
    return {"ok": True, "online_for_s": request.app.state.settings.limits.bridge_offline_after_s}


@router.post("/claim")
def claim(request: Request, ctx: AuthContext = Depends(get_auth)):
    _bridge(ctx)
    sm = request.app.state.sessionmaker
    bridge = request.app.state.bridge
    acct = ctx.device.account_id
    limits = request.app.state.settings.limits
    deadline = time.monotonic() + limits.long_poll_s
    with sm() as db:   # anything left over from while this Mac was away fails, never runs late (F5)
        stale = db.scalars(select(Task).join(Device, Device.id == Task.device_id).where(
            Task.status == TaskState.QUEUED.value,
            Device.account_id == acct if acct is not None else Device.account_id.is_(None)))
        for t in stale:
            if fail_if_unclaimed(t, limits.unclaimed_task_s):
                audit(db, "task.unclaimed", device_id=ctx.device.id, detail={"task_id": t.id})
        db.commit()
    while True:
        bridge.beat(acct, bridge.projects(acct))   # a waiting bridge is online
        with sm() as db:
            agents = ["claude_code", "dictate"] + (["claude"] if request.app.state.settings.agent == "bridge" else [])
            owner = Device.account_id == acct if acct is not None else Device.account_id.is_(None)
            t = db.scalar(select(Task).join(Device, Device.id == Task.device_id)
                          .where(Task.agent.in_(agents), Task.status == TaskState.QUEUED.value, owner,
                                 Task.created_at >= utcnow() - dt.timedelta(seconds=limits.unclaimed_task_s))
                          .order_by(Task.created_at).limit(1))
            if t is not None:
                t.status, t.claimed_at, t.started_at = TaskState.RUNNING.value, utcnow(), utcnow()
                audit(db, "task.claimed", device_id=ctx.device.id, detail={"task_id": t.id, "project": t.project})
                db.commit()
                allow = []
                if t.agent == "claude_code" and t.project:
                    allow = [r.rule for r in db.scalars(select(AllowRule).where(
                        AllowRule.account_id == acct if acct is not None else AllowRule.account_id.is_(None),
                        AllowRule.project == t.project))]
                return {"id": t.id, "agent": t.agent, "prompt": t.prompt, "project": t.project, "allow": allow}
        if time.monotonic() >= deadline:
            return Response(status_code=204)
        time.sleep(0.3)


@router.get("/tasks/{task_id}")
def task_status(task_id: str, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    _bridge(ctx)
    return _status(_task(db, task_id, ctx))


@router.post("/tasks/{task_id}/progress")
def progress(task_id: str, body: ProgressIn, ctx: AuthContext = Depends(get_auth),
             db: Session = Depends(get_db)) -> dict:
    _bridge(ctx)
    t = _task(db, task_id, ctx)
    if t.status not in TERMINAL_STATES:
        t.step = body.step
        db.commit()
    return _status(t)   # the bridge interrupts Claude Code when this says cancelled


@router.post("/tasks/{task_id}/approvals")
def request_approval(task_id: str, body: ApprovalIn, request: Request,
                     ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    _bridge(ctx)
    t = _task(db, task_id, ctx)
    if t.status in TERMINAL_STATES:
        raise HTTPException(status_code=409, detail=f"task_{t.status}")
    ttl = request.app.state.settings.limits.approval_ttl_s
    risky = is_risky(body.tool, body.detail)
    a = Approval(task_id=t.id, tool=body.tool, title=body.title, detail=body.detail, risky=risky,
                 expires_at=utcnow() + dt.timedelta(seconds=ttl))
    db.add(a)
    db.flush()
    acct = db.get(Account, ctx.device.account_id) if ctx.device.account_id else None
    if risky and acct is not None and acct.risky_mode == "block":
        # The user chose on the phone that risky commands are never approved from the watch.
        a.status, a.decided_at = "blocked", utcnow()
        audit(db, "approval.blocked", device_id=t.device_id,
              detail={"task_id": t.id, "approval_id": a.id, "tool": body.tool})
        db.commit()
        return {"id": a.id, "status": a.status, "expires_in_s": 0}
    t.status = TaskState.AWAITING_APPROVAL.value
    audit(db, "approval.requested", device_id=t.device_id,
          detail={"task_id": t.id, "approval_id": a.id, "tool": body.tool, "risky": risky})
    db.commit()
    return {"id": a.id, "status": a.status, "expires_in_s": ttl}


@router.get("/approvals/{approval_id}")
def wait_approval(approval_id: str, request: Request, ctx: AuthContext = Depends(get_auth)) -> dict:
    _bridge(ctx)
    sm = request.app.state.sessionmaker
    deadline = time.monotonic() + request.app.state.settings.limits.long_poll_s
    while True:
        with sm() as db:
            a = db.get(Approval, approval_id)
            if a is None or not _same_account(db, ctx, db.get(Task, a.task_id)):
                raise HTTPException(status_code=404, detail="not_found")
            settle_approval(a)
            t = db.get(Task, a.task_id)
            if a.status == "pending" and t is not None and t.status in TERMINAL_STATES:
                a.status, a.decided_at = "cancelled", utcnow()
            if a.status != "pending":
                if a.status == "expired":
                    audit(db, "approval.expired", device_id=t.device_id if t else None,
                          detail={"task_id": a.task_id, "approval_id": a.id})
                if t is not None and t.status == TaskState.AWAITING_APPROVAL.value:
                    t.status = TaskState.RUNNING.value
                db.commit()
                return {"id": a.id, "status": a.status}
        if time.monotonic() >= deadline:
            return {"id": approval_id, "status": "pending"}
        time.sleep(0.3)


@router.post("/tasks/{task_id}/finish")
def finish(task_id: str, body: FinishIn, ctx: AuthContext = Depends(get_auth),
           db: Session = Depends(get_db)) -> dict:
    _bridge(ctx)
    t = _task(db, task_id, ctx)
    if t.status in TERMINAL_STATES:
        return _status(t)   # cancelled meanwhile: drop the result
    t.finished_at, t.cost_usd, t.model, t.provider = utcnow(), body.cost_usd, body.model, "users-claude-code"
    if body.ok:
        t.status = TaskState.COMPLETED.value
        t.answer = body.answer or body.summary
        t.summary = watch_clip(body.summary or body.answer or "Done")
        audit(db, "task.completed", device_id=t.device_id,
              detail={"task_id": t.id, "provider": "users-claude-code", "model": body.model,
                      "cost_usd": body.cost_usd, "answer_chars": len(t.answer)})
    else:
        t.status, t.error = TaskState.FAILED.value, (body.error or "Claude Code stopped.")[:300]
        audit(db, "task.failed", device_id=t.device_id,
              detail={"task_id": t.id, "reason": t.error, "cost_usd": body.cost_usd})
    db.commit()
    return _status(t)
