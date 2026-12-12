"""Device pairing.

1. Watch calls /start, shows the 6-digit code, keeps the claim_secret.
2. A human confirms the code on the server (`python -m app.cli pair-confirm <code>`).
3. Watch polls /claim with pairing_id + claim_secret and receives its token once.

The code alone is useless to an attacker: claiming also needs the secret that
only the requesting watch holds, and confirmation only happens server-side.
"""
from __future__ import annotations

import datetime as dt

from fastapi import APIRouter, Depends, HTTPException, Request
from typing import Literal

from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.orm import Session

from ..deps import get_db, https_only
from ..models import Device, PairingRequest, utcnow
from ..security import (
    audit,
    client_ip,
    constant_time_eq,
    hash_secret,
    issue_token,
    new_pairing_code,
    new_token,
    revoke_device,
    SCOPE_BRIDGE,
)

router = APIRouter(prefix="/v0/pairing", tags=["pairing"], dependencies=[Depends(https_only)])


class StartIn(BaseModel):
    device_label: str = Field(min_length=1, max_length=64)
    device_model: str = Field(min_length=1, max_length=64)
    kind: Literal["watch", "mac"] = "watch"     # mac: the desktop bridge (Phase 5)


class ClaimIn(BaseModel):
    pairing_id: str = Field(min_length=32, max_length=32)
    claim_secret: str = Field(min_length=16, max_length=128)


def _unique_active_code(db: Session) -> str:
    now = utcnow()
    for _ in range(20):
        code = new_pairing_code()
        clash = db.scalar(
            select(PairingRequest).where(
                PairingRequest.code == code,
                PairingRequest.expires_at > now,
                PairingRequest.claimed_at.is_(None),
            )
        )
        if clash is None:
            return code
    raise HTTPException(status_code=503, detail="pairing_busy")


@router.post("/start")
def start(body: StartIn, request: Request, db: Session = Depends(get_db)) -> dict:
    ip = client_ip(request)
    request.app.state.pairing_limiter.check(ip)
    ttl = request.app.state.settings.limits.pairing_ttl_s
    secret = new_token()
    pr = PairingRequest(
        code=_unique_active_code(db),
        claim_secret_hash=hash_secret(secret),
        device_label=body.device_label,
        device_model="bridge" if body.kind == "mac" else body.device_model,
        kind=body.kind,
        expires_at=utcnow() + dt.timedelta(seconds=ttl),
    )
    db.add(pr)
    db.flush()
    audit(db, "pairing.started", detail={"pairing_id": pr.id, "model": body.device_model}, ip=ip)
    db.commit()
    return {"pairing_id": pr.id, "code": pr.code, "claim_secret": secret, "expires_in_s": ttl}


@router.post("/claim")
def claim(body: ClaimIn, request: Request, db: Session = Depends(get_db)) -> dict:
    ip = client_ip(request)
    request.app.state.pairing_limiter.check(ip)
    pr = db.get(PairingRequest, body.pairing_id)
    if pr is None or not constant_time_eq(pr.claim_secret_hash, hash_secret(body.claim_secret)):
        raise HTTPException(status_code=404, detail="unknown_pairing")
    if pr.claimed_at is not None:
        raise HTTPException(status_code=410, detail="already_claimed")
    if pr.expires_at <= utcnow():
        raise HTTPException(status_code=410, detail="pairing_expired")
    if pr.confirmed_at is None:
        return {"status": "pending"}

    settings = request.app.state.settings
    if pr.kind == "mac" and pr.account_id is not None:
        # One Mac per account (ADR 0009): a newly paired Mac replaces the earlier one.
        for old in db.scalars(select(Device).where(Device.account_id == pr.account_id,
                                                   Device.model == "bridge", Device.revoked_at.is_(None))):
            revoke_device(db, old.id)
    device = Device(label=pr.device_label, model=pr.device_model, account_id=pr.account_id)
    db.add(device)
    db.flush()
    if pr.kind == "mac":
        token, ttl = issue_token(db, device, 90, scopes=SCOPE_BRIDGE), 90
    else:
        token, ttl = issue_token(db, device, settings.token_ttl_days), settings.token_ttl_days
    pr.claimed_at = utcnow()
    audit(db, "pairing.claimed", device_id=device.id, detail={"pairing_id": pr.id}, ip=ip)
    db.commit()
    return {
        "status": "paired",
        "device_id": device.id,
        "token": token,
        "token_ttl_days": ttl,
    }


def confirm_code(db: Session, code: str) -> PairingRequest:
    """Server-side confirmation (called from the CLI, never over HTTP)."""
    pr = db.scalar(
        select(PairingRequest).where(
            PairingRequest.code == code,
            PairingRequest.expires_at > utcnow(),
            PairingRequest.claimed_at.is_(None),
        )
    )
    if pr is None:
        raise LookupError("no active pairing request with that code")
    pr.confirmed_at = utcnow()
    audit(db, "pairing.confirmed", detail={"pairing_id": pr.id})
    db.commit()
    return pr
