"""Tokens, pairing codes, rate limiting and transport checks.

Tokens are random 256-bit values; only their SHA-256 is stored. A leaked
database therefore does not leak usable credentials.
"""
from __future__ import annotations

import datetime as dt
import hashlib
import hmac
import secrets
import threading
import time
from collections import defaultdict, deque
from dataclasses import dataclass
from typing import Deque, Dict, Optional

from fastapi import HTTPException, Request
from sqlalchemy import select
from sqlalchemy.orm import Session

from .models import AuditLog, Device, Token, utcnow

SCOPE_AUDIO_UPLOAD = "audio:upload"
SCOPE_DIAGNOSTICS = "diagnostics"
SCOPE_AGENT_ASK = "agent:ask"
SCOPE_BRIDGE = "bridge:run"   # the desktop bridge only (ADR 0009); never on watch/phone tokens
SCOPE_ACCOUNT = "account:manage"   # the phone signed in by email (Phase 5): devices, settings
DEFAULT_SCOPES = f"{SCOPE_AUDIO_UPLOAD} {SCOPE_DIAGNOSTICS} {SCOPE_AGENT_ASK}"
PHONE_SCOPES = f"{DEFAULT_SCOPES} {SCOPE_ACCOUNT}"


def sha256_hex(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def hash_secret(value: str) -> str:
    return sha256_hex(value.encode("utf-8"))


def new_token() -> str:
    return secrets.token_urlsafe(32)


def new_pairing_code() -> str:
    return f"{secrets.randbelow(1_000_000):06d}"


def constant_time_eq(a: str, b: str) -> bool:
    return hmac.compare_digest(a.encode(), b.encode())


@dataclass
class AuthContext:
    device: Device
    token: Token

    def require_scope(self, scope: str) -> None:
        if scope not in self.token.scopes.split():
            raise HTTPException(status_code=403, detail="insufficient_scope")


def issue_token(db: Session, device: Device, ttl_days: int, scopes: str = DEFAULT_SCOPES) -> str:
    raw = new_token()
    db.add(
        Token(
            device_id=device.id,
            token_hash=hash_secret(raw),
            scopes=scopes,
            expires_at=utcnow() + dt.timedelta(days=ttl_days),
        )
    )
    return raw


def authenticate(db: Session, authorization: Optional[str]) -> AuthContext:
    if not authorization or not authorization.lower().startswith("bearer "):
        raise HTTPException(status_code=401, detail="missing_token")
    raw = authorization.split(" ", 1)[1].strip()
    token = db.scalar(select(Token).where(Token.token_hash == hash_secret(raw)))
    if token is None:
        raise HTTPException(status_code=401, detail="invalid_token")
    if token.revoked_at is not None:
        raise HTTPException(status_code=401, detail="token_revoked")
    if token.expires_at <= utcnow():
        raise HTTPException(status_code=401, detail="token_expired")
    device = db.get(Device, token.device_id)
    if device is None or device.revoked_at is not None:
        raise HTTPException(status_code=401, detail="device_revoked")
    return AuthContext(device=device, token=token)


def revoke_device(db: Session, device_id: str) -> bool:
    device = db.get(Device, device_id)
    if device is None:
        return False
    now = utcnow()
    device.revoked_at = now
    for tok in db.scalars(select(Token).where(Token.device_id == device_id)):
        if tok.revoked_at is None:
            tok.revoked_at = now
    audit(db, "device.revoked", device_id=device_id)
    return True


def audit(
    db: Session,
    action: str,
    device_id: Optional[str] = None,
    detail: Optional[dict] = None,
    ip: Optional[str] = None,
) -> None:
    db.add(AuditLog(action=action, device_id=device_id, detail=detail, ip=ip))


class RateLimiter:
    """Sliding-window limiter, in memory. Sufficient for a single-process Phase 0 server."""

    def __init__(self, limit: int, window_s: float = 60.0) -> None:
        self.limit = limit
        self.window_s = window_s
        self._hits: Dict[str, Deque[float]] = defaultdict(deque)
        self._lock = threading.Lock()

    def check(self, key: str) -> None:
        now = time.monotonic()
        with self._lock:
            hits = self._hits[key]
            while hits and now - hits[0] > self.window_s:
                hits.popleft()
            if len(hits) >= self.limit:
                raise HTTPException(status_code=429, detail="rate_limited")
            hits.append(now)


def require_https(request: Request, enabled: bool) -> None:
    """The server listens on localhost only; TLS terminates at the tunnel, which
    sets X-Forwarded-Proto. Anything arriving without it is rejected."""
    if not enabled:
        return
    if request.headers.get("x-forwarded-proto", "").lower() != "https":
        raise HTTPException(status_code=400, detail="https_required")


def client_ip(request: Request) -> str:
    return (
        request.headers.get("cf-connecting-ip")
        or (request.client.host if request.client else "unknown")
    )
