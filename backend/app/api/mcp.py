"""Phone side of the MCP server (ADR 0020): Sync Thoughts, approving AI-app sign-ins, and the
browser page an AI app's sign-in waits on.

  GET/PUT /v0/sync                  {"on": bool}; turning it off deletes every synced thought
  PUT     /v0/thoughts/{id}         upsert one thought (only while sync is on)
  DELETE  /v0/thoughts/{id}
  POST    /v0/mcp/lookup            {"code"} -> which app wants access (6-digit code from the page)
  POST    /v0/mcp/decide            {"approval_id", "allow"}
  GET     /v0/mcp/apps              connected AI apps;  DELETE /v0/mcp/apps/{client_id}
  GET     /oauth/approve?req=...    the page that shows the code and waits
  GET     /oauth/approve/status?req=...
"""
from __future__ import annotations

import html
import re
import secrets
from typing import Optional
from urllib.parse import urlparse

from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.responses import HTMLResponse
from pydantic import BaseModel, Field
from sqlalchemy import delete, func, select
from sqlalchemy.orm import Session

from ..deps import get_auth, get_db
from ..models import Account, OAuthClient, OAuthToken, SyncedThought, utcnow
from ..security import SCOPE_ACCOUNT, AuthContext, audit
import datetime as dt

router = APIRouter(tags=["mcp"])
UUID = re.compile(r"^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$")
MAX_SYNCED = 20000


def _account(ctx: AuthContext, db: Session) -> Account:
    ctx.require_scope(SCOPE_ACCOUNT)
    a = db.get(Account, ctx.device.account_id) if ctx.device.account_id else None
    if a is None:
        raise HTTPException(status_code=403, detail="sign_in_required")
    return a


def _mcp(request: Request):
    p = getattr(request.app.state, "mcp_provider", None)
    if p is None:
        raise HTTPException(status_code=503, detail="mcp_not_configured")
    return p


# ---------- Sync Thoughts ----------

class SyncIn(BaseModel):
    on: bool


@router.get("/v0/sync")
def sync_state(ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    a = _account(ctx, db)
    n = db.scalar(select(func.count()).select_from(SyncedThought).where(SyncedThought.account_id == a.id))
    return {"on": a.thought_sync_at is not None, "count": n, "ai_notes": a.ai_notes_at is not None}


@router.put("/v0/sync")
def set_sync(body: SyncIn, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    a = _account(ctx, db)
    if body.on and a.thought_sync_at is None:
        a.thought_sync_at = utcnow()
        audit(db, "sync.on", device_id=ctx.device.id)
    if not body.on:
        n = db.execute(delete(SyncedThought).where(SyncedThought.account_id == a.id)).rowcount
        a.thought_sync_at = None
        a.ai_notes_at = None            # notes from AI apps need sync too
        audit(db, "sync.off", device_id=ctx.device.id, detail={"deleted": n})
    db.commit()
    return {"on": a.thought_sync_at is not None}


class ThoughtIn(BaseModel):
    created_at: dt.datetime
    source: str = Field(default="", max_length=32)
    duration_s: float = Field(default=0, ge=0, le=3600)
    destination: str = Field(default="note", pattern="^(note|claude|claude_code|mac|notion|reminder)$")
    text: str = Field(default="", max_length=20000)
    original: str = Field(default="", max_length=20000)
    cleaned: Optional[str] = Field(default=None, max_length=20000)
    result: Optional[str] = Field(default=None, max_length=40000)


@router.put("/v0/thoughts/{thought_id}")
def put_thought(thought_id: str, body: ThoughtIn, ctx: AuthContext = Depends(get_auth),
                db: Session = Depends(get_db)) -> dict:
    if not UUID.match(thought_id):
        raise HTTPException(status_code=422, detail="bad_id")
    a = _account(ctx, db)
    if a.thought_sync_at is None:
        raise HTTPException(status_code=409, detail="sync_off")
    t = db.scalar(select(SyncedThought).where(SyncedThought.account_id == a.id,
                                              SyncedThought.thought_id == thought_id.upper()))
    if t is None:
        if db.scalar(select(func.count()).select_from(SyncedThought).where(SyncedThought.account_id == a.id)) >= MAX_SYNCED:
            raise HTTPException(status_code=413, detail="too_many_thoughts")
        t = SyncedThought(account_id=a.id, thought_id=thought_id.upper())
        db.add(t)
    created = body.created_at.astimezone(dt.timezone.utc).replace(tzinfo=None) if body.created_at.tzinfo else body.created_at
    t.created_at, t.updated_at = created, utcnow()
    t.source, t.duration_s, t.destination = body.source, body.duration_s, body.destination
    t.text, t.original, t.cleaned, t.result = body.text, body.original, body.cleaned, body.result
    db.commit()
    return {"ok": True}


@router.put("/v0/sync/ai-notes")
def set_ai_notes(body: SyncIn, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    """ADR 0022: let connected AI apps add notes (MCP add_thought). Needs Sync Thoughts on."""
    a = _account(ctx, db)
    if body.on and a.thought_sync_at is None:
        raise HTTPException(status_code=409, detail="sync_off")
    if body.on != (a.ai_notes_at is not None):
        a.ai_notes_at = utcnow() if body.on else None
        audit(db, "ai_notes.on" if body.on else "ai_notes.off", device_id=ctx.device.id)
        db.commit()
    return {"ai_notes": a.ai_notes_at is not None}


@router.get("/v0/thoughts/inbox")
def inbox(ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    """Notes AI apps added that this account's phone hasn't taken in yet (oldest first)."""
    a = _account(ctx, db)
    rows = db.scalars(select(SyncedThought).where(SyncedThought.account_id == a.id, SyncedThought.origin.is_not(None),
                                                  SyncedThought.pulled_at.is_(None))
                      .order_by(SyncedThought.created_at).limit(50))
    return {"thoughts": [{"thought_id": t.thought_id, "created_at": t.created_at.isoformat() + "Z",
                          "text": t.text, "origin": t.origin} for t in rows]}


class AckIn(BaseModel):
    ids: list[str] = Field(max_length=50)


@router.post("/v0/thoughts/inbox/ack")
def inbox_ack(body: AckIn, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    a = _account(ctx, db)
    ids = [i.upper()[:36] for i in body.ids]
    n = 0
    for t in db.scalars(select(SyncedThought).where(SyncedThought.account_id == a.id,
                                                    SyncedThought.thought_id.in_(ids))):
        if t.pulled_at is None:
            t.pulled_at, n = utcnow(), n + 1
    db.commit()
    return {"acked": n}


@router.delete("/v0/thoughts/{thought_id}")
def delete_thought(thought_id: str, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    a = _account(ctx, db)
    db.execute(delete(SyncedThought).where(SyncedThought.account_id == a.id,
                                           SyncedThought.thought_id == thought_id.upper()[:36]))
    db.commit()
    return {"ok": True}


# ---------- Approving an AI app on the phone ----------

class LookupIn(BaseModel):
    code: str = Field(pattern=r"^\d{6}$")


@router.post("/v0/mcp/lookup")
def lookup(body: LookupIn, request: Request, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    a = _account(ctx, db)
    provider = _mcp(request)
    request.app.state.mcp_code_limiter.check(ctx.device.id)   # guesses are limited per phone
    p = provider.approvals.by_code(body.code)
    if p is None or (p.account_id and p.account_id != a.id):
        raise HTTPException(status_code=404, detail="code_not_found")
    p.account_id = a.id
    p.approval_id = p.approval_id or secrets.token_hex(16)
    return {"approval_id": p.approval_id, "client_name": p.client_name,
            "redirect_host": urlparse(p.redirect_uri).netloc or urlparse(p.redirect_uri).scheme,
            "sync_on": a.thought_sync_at is not None}


class DecideIn(BaseModel):
    approval_id: str = Field(min_length=32, max_length=32)
    allow: bool


@router.post("/v0/mcp/decide")
def decide(body: DecideIn, request: Request, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    a = _account(ctx, db)
    provider = _mcp(request)
    p = provider.approvals.by_approval(body.approval_id)
    if p is None or p.account_id != a.id or p.status != "pending":
        raise HTTPException(status_code=404, detail="approval_not_found")
    provider.decide(p, body.allow)
    audit(db, "mcp.approved" if body.allow else "mcp.declined", device_id=ctx.device.id,
          detail={"client_id": p.client_id, "name": p.client_name})
    db.commit()
    return {"ok": True}


@router.get("/v0/mcp/apps")
def apps(request: Request, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    a = _account(ctx, db)
    rows = db.execute(
        select(OAuthToken.client_id, func.min(OAuthToken.created_at), func.max(OAuthToken.created_at))
        .where(OAuthToken.account_id == a.id, OAuthToken.kind == "refresh", OAuthToken.revoked_at.is_(None),
               OAuthToken.expires_at > utcnow())
        .group_by(OAuthToken.client_id)).all()
    out = []
    for cid, first, last in rows:
        c = db.get(OAuthClient, cid)
        out.append({"client_id": cid, "name": (c.info.get("client_name") if c else None) or "AI app",
                    "connected": first.isoformat() + "Z", "last_refreshed": last.isoformat() + "Z"})
    return {"apps": out}


@router.delete("/v0/mcp/apps/{client_id}")
def remove_app(client_id: str, request: Request, ctx: AuthContext = Depends(get_auth),
               db: Session = Depends(get_db)) -> dict:
    a = _account(ctx, db)
    n = _mcp(request).revoke_app(a.id, client_id[:64])
    return {"revoked": n}


# ---------- The browser page an AI app's sign-in waits on ----------

PAGE_HEADERS = {
    "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; "
                               "connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'",
    "X-Frame-Options": "DENY", "Referrer-Policy": "no-referrer", "Cache-Control": "no-store",
}

PAGE = """<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>Connect to AgentFlow</title>
<style>
body{font:17px -apple-system,system-ui,sans-serif;max-width:520px;margin:48px auto;padding:0 20px;color:#1d1d1f}
h1{font-size:24px}.code{font:600 44px ui-monospace,Menlo,monospace;letter-spacing:6px;background:#f2f1fb;
border-radius:14px;padding:18px;text-align:center;margin:24px 0}ol{padding-left:22px;line-height:1.6}
.muted{color:#6e6e73;font-size:15px}#s{margin-top:20px;font-weight:600}
</style></head><body>
<h1>Connect __NAME__ to AgentFlow</h1>
<p><b>__NAME__</b> wants to read the thoughts you sync to AgentFlow.</p>
<div class="code">__CODE__</div>
<ol><li>Open <b>AgentFlow</b> on your iPhone.</li>
<li>Go to <b>Setup → Integrations → AI apps</b> and tap <b>Approve a connection</b>.</li>
<li>Enter the code above and tap <b>Allow</b>.</li></ol>
<p class="muted">Didn't start this? Close this page. Nothing is shared unless you allow it on your phone.
The code expires in 10 minutes.</p>
<p id="s">Waiting for your phone…</p>
<script>
const req=__REQ__;
async function poll(){
 try{const r=await fetch('/oauth/approve/status?req='+encodeURIComponent(req),{cache:'no-store'});
  const j=await r.json();
  if(j.status==='approved'||j.status==='denied'){document.getElementById('s').textContent=
    j.status==='approved'?'Approved. Returning to '+__NAMEJS__+'…':'Declined on your phone.';
    window.location.replace(j.redirect);return;}
  if(j.status==='expired'){document.getElementById('s').textContent='This code expired. Start again from '+__NAMEJS__+'.';return;}
 }catch(e){}
 setTimeout(poll,2000);}
poll();
</script></body></html>"""


@router.get("/oauth/approve", include_in_schema=False)
def approve_page(request: Request, req: str = "") -> HTMLResponse:
    provider = _mcp(request)
    p = provider.approvals.get(req) if req else None
    if p is None:
        return HTMLResponse("<!doctype html><meta charset=utf-8><title>Expired</title>"
                            "<p style='font:17px system-ui;margin:48px'>This sign-in link has expired. "
                            "Start again from your AI app.</p>", status_code=404, headers=PAGE_HEADERS)
    values = {"__NAMEJS__": _js(p.client_name), "__NAME__": html.escape(p.client_name),
              "__CODE__": f"{p.code[:3]} {p.code[3:]}", "__REQ__": _js(p.req)}
    # One pass: text put in for one placeholder is never scanned for another (an app's
    # self-chosen name could otherwise smuggle "__NAME__" into the script).
    body = _PLACEHOLDER.sub(lambda m: values[m.group(0)], PAGE)
    return HTMLResponse(body, headers=PAGE_HEADERS)


_PLACEHOLDER = re.compile(r"__NAMEJS__|__NAME__|__CODE__|__REQ__")


def _js(value: str) -> str:
    """A JavaScript string literal that is safe inside an inline <script>."""
    import json
    return (json.dumps(value).replace("<", "\\u003c").replace(">", "\\u003e").replace("&", "\\u0026")
            .replace("\u2028", "\\u2028").replace("\u2029", "\\u2029"))


@router.get("/oauth/approve/status", include_in_schema=False)
def approve_status(request: Request, req: str = "") -> dict:
    p = _mcp(request).approvals.get(req) if req else None
    if p is None:
        return {"status": "expired"}
    if p.status == "pending":
        return {"status": "pending"}
    return {"status": p.status, "redirect": p.redirect}
