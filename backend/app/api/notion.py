"""Connect Notion (ADR 0019). The server does only the OAuth steps that need the client secret.

  POST /v0/integrations/notion/start     phone -> {authorize_url}; the state is single-use, 10 min
  GET  /v0/integrations/notion/callback  Notion redirects here; the code is exchanged, then the
                                         browser goes to agentflow://notion?handoff=... (5 min, single-use)
  POST /v0/integrations/notion/claim     the same phone collects its tokens once
  POST /v0/integrations/notion/refresh   the phone renews its tokens

Tokens are held in memory only until the phone claims them, and never logged or stored.
Pages are created by the phone itself, so the server never sees what goes to Notion."""
from __future__ import annotations

import secrets
import threading
import time
from dataclasses import dataclass, field
from typing import Callable, Dict, Optional
from urllib.parse import urlencode

import httpx
from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.responses import RedirectResponse
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

from ..deps import get_auth, get_db
from ..security import SCOPE_ACCOUNT, AuthContext, audit, client_ip

router = APIRouter(prefix="/v0/integrations/notion", tags=["integrations"])

AUTHORIZE = "https://api.notion.com/v1/oauth/authorize"
TOKEN = "https://api.notion.com/v1/oauth/token"
VERSION = "2026-12-01"
STATE_TTL = 600
HANDOFF_TTL = 300
MAX_PENDING_PER_DEVICE = 5
APP_RETURN = "agentflow://notion"


@dataclass
class _Pending:
    device_id: str
    expires: float
    redirect_uri: str = ""
    tokens: Optional[dict] = None


@dataclass
class NotionFlows:
    """In-memory, single process (like the rate limiters). A restart just means trying again."""
    clock: Callable[[], float] = time.monotonic
    states: Dict[str, _Pending] = field(default_factory=dict)
    handoffs: Dict[str, _Pending] = field(default_factory=dict)
    lock: threading.Lock = field(default_factory=threading.Lock)

    def _sweep(self) -> None:
        now = self.clock()
        for d in (self.states, self.handoffs):
            for k in [k for k, v in d.items() if v.expires <= now]:
                del d[k]

    def new_state(self, device_id: str, redirect_uri: str) -> str:
        with self.lock:
            self._sweep()
            if sum(1 for v in self.states.values() if v.device_id == device_id) >= MAX_PENDING_PER_DEVICE:
                raise HTTPException(status_code=429, detail="rate_limited")
            s = secrets.token_urlsafe(32)
            self.states[s] = _Pending(device_id, self.clock() + STATE_TTL, redirect_uri)
            return s

    def take_state(self, s: str) -> Optional[_Pending]:
        with self.lock:
            self._sweep()
            return self.states.pop(s, None)

    def new_handoff(self, device_id: str, tokens: dict) -> str:
        with self.lock:
            h = secrets.token_urlsafe(32)
            self.handoffs[h] = _Pending(device_id, self.clock() + HANDOFF_TTL, tokens=tokens)
            return h

    def take_handoff(self, h: str, device_id: str) -> Optional[dict]:
        with self.lock:
            self._sweep()
            p = self.handoffs.get(h)
            if p is None or p.device_id != device_id:
                return None
            del self.handoffs[h]
            return p.tokens


def _flows(request: Request) -> NotionFlows:
    st = request.app.state
    if not hasattr(st, "notion_flows"):
        st.notion_flows = NotionFlows()
    return st.notion_flows


def _configured(request: Request) -> tuple[str, str]:
    s = request.app.state.settings
    if not (s.notion_client_id and s.notion_client_secret):
        raise HTTPException(status_code=503, detail="notion_not_configured")
    return s.notion_client_id, s.notion_client_secret


def _token_call(request: Request, body: dict) -> dict:
    """POST to Notion's token endpoint with HTTP Basic (client id and secret)."""
    cid, secret = _configured(request)
    transport = getattr(request.app.state, "notion_transport", None)   # tests inject a mock
    try:
        with httpx.Client(transport=transport, timeout=15) as c:
            r = c.post(TOKEN, json=body, auth=(cid, secret),
                       headers={"Notion-Version": VERSION, "Content-Type": "application/json"})
    except httpx.HTTPError:
        raise HTTPException(status_code=502, detail="notion_unreachable")
    if r.status_code != 200:
        code = (r.json().get("error") if r.headers.get("content-type", "").startswith("application/json") else None)
        raise HTTPException(status_code=400 if code == "invalid_grant" else 502, detail=f"notion_{code or r.status_code}")
    d = r.json()
    if not isinstance(d.get("access_token"), str):
        raise HTTPException(status_code=502, detail="notion_bad_response")
    return {"access_token": d["access_token"], "refresh_token": d.get("refresh_token"),
            "workspace_name": d.get("workspace_name"), "workspace_id": d.get("workspace_id"),
            "bot_id": d.get("bot_id")}


def _redirect_uri(request: Request) -> str:
    s = request.app.state.settings
    if s.notion_redirect_uri:
        return s.notion_redirect_uri
    host = request.headers.get("host", "")
    if not host or any(c in host for c in "/\\@ "):
        raise HTTPException(status_code=400, detail="bad_host")
    return f"https://{host}/v0/integrations/notion/callback"


@router.post("/start")
def start(request: Request, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    ctx.require_scope(SCOPE_ACCOUNT)
    cid, _ = _configured(request)
    redirect = _redirect_uri(request)
    state = _flows(request).new_state(ctx.device.id, redirect)
    audit(db, "notion.connect_started", device_id=ctx.device.id, ip=client_ip(request))
    db.commit()
    q = urlencode({"client_id": cid, "response_type": "code", "owner": "user",
                   "redirect_uri": redirect, "state": state})
    return {"authorize_url": f"{AUTHORIZE}?{q}"}


@router.get("/callback", include_in_schema=False)
def callback(request: Request, state: str = "", code: str = "", error: str = "",
             db: Session = Depends(get_db)) -> RedirectResponse:
    pending = _flows(request).take_state(state) if state else None
    if pending is None:
        return RedirectResponse(f"{APP_RETURN}?error=expired", status_code=302)
    if error or not code:
        audit(db, "notion.connect_declined", device_id=pending.device_id)
        db.commit()
        return RedirectResponse(f"{APP_RETURN}?error=declined", status_code=302)
    try:
        tokens = _token_call(request, {"grant_type": "authorization_code", "code": code,
                                       "redirect_uri": pending.redirect_uri})
    except HTTPException as e:
        audit(db, "notion.connect_failed", device_id=pending.device_id, detail={"reason": str(e.detail)})
        db.commit()
        return RedirectResponse(f"{APP_RETURN}?error=failed", status_code=302)
    h = _flows(request).new_handoff(pending.device_id, tokens)
    audit(db, "notion.connected", device_id=pending.device_id)
    db.commit()
    return RedirectResponse(f"{APP_RETURN}?{urlencode({'handoff': h})}", status_code=302)


class ClaimIn(BaseModel):
    handoff: str = Field(min_length=20, max_length=100)


@router.post("/claim")
def claim(body: ClaimIn, request: Request, ctx: AuthContext = Depends(get_auth)) -> dict:
    ctx.require_scope(SCOPE_ACCOUNT)
    tokens = _flows(request).take_handoff(body.handoff, ctx.device.id)
    if tokens is None:
        raise HTTPException(status_code=404, detail="handoff_not_found")
    return tokens


class RefreshIn(BaseModel):
    refresh_token: str = Field(min_length=10, max_length=500)


@router.post("/refresh")
def refresh(body: RefreshIn, request: Request, ctx: AuthContext = Depends(get_auth),
            db: Session = Depends(get_db)) -> dict:
    ctx.require_scope(SCOPE_ACCOUNT)
    tokens = _token_call(request, {"grant_type": "refresh_token", "refresh_token": body.refresh_token})
    audit(db, "notion.refreshed", device_id=ctx.device.id)
    db.commit()
    return tokens
