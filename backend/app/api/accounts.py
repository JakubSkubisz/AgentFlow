"""Accounts, email sign-in, devices and token rotation (Phase 5, ADR 0012).

  POST   /v0/auth/email/start        {email}                     -> always {"sent": true}
  POST   /v0/auth/email/verify       {email, code, device_label, device_model} -> phone token
  GET    /v0/account                 devices, risky-command setting, always-allowed commands
  PUT    /v0/account/settings        {risky_mode: confirm | block}
  DELETE /v0/account/devices/{id}    remove a watch, phone or Mac (revokes its tokens)
  DELETE /v0/account/allow-rules/{id}
  POST   /v0/pairing/confirm         {code}: the signed-in phone confirms a watch or Mac code
  POST   /v0/tokens/rotate           a fresh token for the calling device; the old one stops in 5 min

The server never stores the email address, only its SHA-256 (with a server-side pepper
when AGENTFLOW_EMAIL_PEPPER is set). The code is 6 digits, hashed, single use, expires
after 10 minutes and allows 5 tries; at most 3 codes per address per 10 minutes."""
from __future__ import annotations

import datetime as dt
import os
import re
import secrets
from typing import Literal, Optional

from fastapi import APIRouter, Depends, Header, HTTPException, Request
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.orm import Session

from .. import usage
from ..deps import get_auth, get_db, https_only
from ..models import Account, AllowRule, Device, EmailCode, PairingRequest, Token, utcnow
from ..security import (
    PHONE_SCOPES, SCOPE_ACCOUNT, AuthContext, audit, authenticate, client_ip, constant_time_eq,
    hash_secret, issue_token, revoke_device,
)

router = APIRouter(tags=["account"], dependencies=[Depends(https_only)])
EMAIL_RX = re.compile(r"^[^@\s]{1,64}@[^@\s]{1,190}\.[^@\s]{2,}$")
ROTATE_GRACE = dt.timedelta(minutes=5)


def email_hash(email: str) -> str:
    return hash_secret(os.environ.get("AGENTFLOW_EMAIL_PEPPER", "") + email)


def _norm(email: str) -> str:
    e = email.strip().lower()
    if not EMAIL_RX.match(e):
        raise HTTPException(status_code=422, detail="bad_email")
    return e


class StartIn(BaseModel):
    email: str = Field(min_length=3, max_length=254)


class VerifyIn(BaseModel):
    email: str = Field(min_length=3, max_length=254)
    code: str = Field(min_length=6, max_length=6, pattern=r"^\d{6}$")
    device_label: str = Field(min_length=1, max_length=64)
    device_model: str = Field(min_length=1, max_length=64)


class SettingsIn(BaseModel):
    risky_mode: Literal["confirm", "block"]


class ConfirmIn(BaseModel):
    code: str = Field(min_length=6, max_length=6, pattern=r"^\d{6}$")


@router.post("/v0/auth/email/start")
def start(body: StartIn, request: Request, db: Session = Depends(get_db)) -> dict:
    request.app.state.pairing_limiter.check(client_ip(request))
    email = _norm(body.email)
    eh = email_hash(email)
    request.app.state.email_limiter.check(eh)
    now = utcnow()
    for old in db.scalars(select(EmailCode).where(EmailCode.email_hash == eh, EmailCode.used_at.is_(None))):
        old.used_at = now                       # only the newest code works
    code = f"{secrets.randbelow(1_000_000):06d}"
    db.add(EmailCode(email_hash=eh, code_hash=hash_secret(eh + code),
                     expires_at=now + dt.timedelta(seconds=request.app.state.settings.limits.email_code_ttl_s)))
    audit(db, "auth.code_sent", detail={"email": eh[:12]}, ip=client_ip(request))
    db.commit()
    if not request.app.state.mailer.send_code(email, code):
        raise HTTPException(status_code=502, detail="email_failed")
    return {"sent": True}


@router.post("/v0/auth/email/verify")
def verify(body: VerifyIn, request: Request, db: Session = Depends(get_db),
           authorization: Optional[str] = Header(default=None)) -> dict:
    ip = client_ip(request)
    request.app.state.pairing_limiter.check(ip)
    eh = email_hash(_norm(body.email))
    limits = request.app.state.settings.limits
    ec = db.scalar(select(EmailCode).where(EmailCode.email_hash == eh, EmailCode.used_at.is_(None))
                   .order_by(EmailCode.created_at.desc()).limit(1))
    if ec is None or ec.expires_at <= utcnow():
        raise HTTPException(status_code=410, detail="code_expired")
    ec.attempts += 1
    if ec.attempts > limits.email_code_attempts:
        ec.used_at = utcnow()
        db.commit()
        raise HTTPException(status_code=429, detail="too_many_tries")
    if not constant_time_eq(ec.code_hash, hash_secret(eh + body.code)):
        audit(db, "auth.code_wrong", detail={"email": eh[:12]}, ip=ip)
        db.commit()
        raise HTTPException(status_code=401, detail="wrong_code")
    ec.used_at = utcnow()

    acct = db.scalar(select(Account).where(Account.email_hash == eh))
    new = acct is None
    if new:
        acct = Account(email_hash=eh)
        db.add(acct)
        db.flush()
    adopted = 0
    if authorization:
        # Moving from the single-operator setup: a phone that already holds a valid
        # pre-account token brings its earlier devices (watch, Mac) into the account.
        try:
            old = authenticate(db, authorization)
        except HTTPException:
            old = None
        if old is not None and old.device.account_id is None:
            for d in db.scalars(select(Device).where(Device.account_id.is_(None), Device.revoked_at.is_(None))):
                d.account_id = acct.id
                adopted += 1
            for r in db.scalars(select(AllowRule).where(AllowRule.account_id.is_(None))):
                r.account_id = acct.id
            revoke_device(db, old.device.id)     # replaced by the new phone device below
            adopted -= 1
    dev = Device(account_id=acct.id, label=body.device_label, model=body.device_model)
    db.add(dev)
    db.flush()
    settings = request.app.state.settings
    token = issue_token(db, dev, settings.token_ttl_days, scopes=PHONE_SCOPES)
    audit(db, "auth.signed_in", device_id=dev.id,
          detail={"account_id": acct.id, "new_account": new, "adopted_devices": adopted}, ip=ip)
    db.commit()
    return {"account_id": acct.id, "device_id": dev.id, "token": token,
            "token_ttl_days": settings.token_ttl_days, "new_account": new}


def _account(ctx: AuthContext, db: Session) -> Account:
    ctx.require_scope(SCOPE_ACCOUNT)
    acct = db.get(Account, ctx.device.account_id) if ctx.device.account_id else None
    if acct is None:
        raise HTTPException(status_code=403, detail="no_account")
    return acct


def _kind(d: Device) -> str:
    return "mac" if d.model == "bridge" else "phone" if d.model.lower().startswith("iphone") else "watch"


@router.get("/v0/account")
def account(request: Request, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    acct = _account(ctx, db)
    devices = db.scalars(select(Device).where(Device.account_id == acct.id, Device.revoked_at.is_(None))
                         .order_by(Device.created_at))
    rules = db.scalars(select(AllowRule).where(AllowRule.account_id == acct.id).order_by(AllowRule.created_at))
    return {
        "account_id": acct.id,
        "risky_mode": acct.risky_mode,
        "devices": [{"id": d.id, "label": d.label, "model": d.model, "kind": _kind(d),
                     "added": d.created_at.isoformat(), "this_device": d.id == ctx.device.id} for d in devices],
        "allow_rules": [{"id": r.id, "project": r.project, "rule": r.rule} for r in rules],
        "transcription": usage.summary(db, ctx.device, request.app.state.settings.daily_transcribe_minutes),
    }


@router.put("/v0/account/settings")
def set_settings(body: SettingsIn, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    acct = _account(ctx, db)
    acct.risky_mode = body.risky_mode
    audit(db, "account.settings", device_id=ctx.device.id, detail={"risky_mode": body.risky_mode})
    db.commit()
    return {"risky_mode": acct.risky_mode}


@router.delete("/v0/account/devices/{device_id}")
def remove_device(device_id: str, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    acct = _account(ctx, db)
    d = db.get(Device, device_id)
    if d is None or d.account_id != acct.id:
        raise HTTPException(status_code=404, detail="not_found")
    revoke_device(db, d.id)
    db.commit()
    return {"removed": d.id}


@router.delete("/v0/account/allow-rules/{rule_id}")
def remove_rule(rule_id: str, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    acct = _account(ctx, db)
    r = db.get(AllowRule, rule_id)
    if r is None or r.account_id != acct.id:
        raise HTTPException(status_code=404, detail="not_found")
    db.delete(r)
    audit(db, "allow_rule.removed", device_id=ctx.device.id, detail={"rule_id": rule_id})
    db.commit()
    return {"removed": rule_id}


@router.post("/v0/pairing/confirm")
def confirm(body: ConfirmIn, request: Request, ctx: AuthContext = Depends(get_auth),
            db: Session = Depends(get_db)) -> dict:
    """Replaces typing `pair-confirm` on the server: the code shown on the watch or Mac is
    entered on the signed-in phone, and the new device joins that phone's account."""
    acct = _account(ctx, db)
    request.app.state.pairing_limiter.check(f"confirm:{ctx.device.id}")
    pr = db.scalar(select(PairingRequest).where(
        PairingRequest.code == body.code, PairingRequest.expires_at > utcnow(),
        PairingRequest.claimed_at.is_(None), PairingRequest.confirmed_at.is_(None)))
    if pr is None:
        raise HTTPException(status_code=404, detail="unknown_code")
    pr.confirmed_at, pr.account_id = utcnow(), acct.id
    audit(db, "pairing.confirmed", device_id=ctx.device.id, detail={"pairing_id": pr.id, "kind": pr.kind})
    db.commit()
    return {"kind": pr.kind, "label": pr.device_label}


@router.post("/v0/tokens/rotate")
def rotate(request: Request, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    """A new token with the same scopes. The old one keeps working for 5 minutes so a reply
    lost on the way doesn't lock the device out."""
    ttl = request.app.state.settings.token_ttl_days if ctx.device.model != "bridge" else 90
    raw = issue_token(db, ctx.device, ttl, scopes=ctx.token.scopes)
    ctx.token.expires_at = min(ctx.token.expires_at, utcnow() + ROTATE_GRACE)
    audit(db, "token.rotated", device_id=ctx.device.id)
    db.commit()
    return {"token": raw, "token_ttl_days": ttl}
