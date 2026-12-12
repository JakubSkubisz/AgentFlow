"""Sign-in for AI apps that use AgentFlow's MCP server (ADR 0020).

The official MCP SDK serves the OAuth endpoints (/authorize, /token, /register, /revoke and
the RFC 8414 / RFC 9728 metadata) and checks PKCE, redirect URIs and scopes. This module is the
store behind it:
- clients register themselves (RFC 7591); redirect URIs must be https, loopback http or an app
  scheme;
- /authorize does not sign anyone in on the web. It shows a 6-digit code, and the person
  approves it in the AgentFlow iPhone app, which is already signed in to their account;
- tokens are opaque, stored hashed, short-lived (access 1 h), rotated (refresh 30 days),
  revocable per app from the phone. A reused refresh token revokes the whole grant.
"""
from __future__ import annotations

import datetime as dt
import re
import secrets
import threading
import time
from dataclasses import dataclass, field
from typing import Callable, Dict, Optional
from urllib.parse import urlparse

from mcp.server.auth.provider import (
    AccessToken,
    AuthorizationCode,
    AuthorizationParams,
    AuthorizeError,
    RefreshToken,
    RegistrationError,
    TokenError,
    construct_redirect_uri,
)
from mcp.shared.auth import OAuthClientInformationFull, OAuthToken
from sqlalchemy import delete, func, select, update
from sqlalchemy.orm import sessionmaker

from .models import OAuthClient, OAuthToken as TokenRow, utcnow
from .security import audit, hash_secret

SCOPE = "thoughts:read"
ACCESS_TTL = 3600
REFRESH_TTL = 30 * 86400
CODE_TTL = 300
APPROVAL_TTL = 600
MAX_CLIENTS = 2000
MAX_PENDING = 200
BAD_SCHEMES = {"javascript", "data", "file", "vbscript", "about", "blob", "http"}
LOOPBACK = {"localhost", "127.0.0.1", "::1", "[::1]"}


def redirect_ok(uri: str) -> bool:
    u = urlparse(uri)
    if u.fragment:
        return False
    if u.scheme == "https":
        return bool(u.hostname)
    if u.scheme == "http":
        return u.hostname in LOOPBACK
    # Native apps may use their own scheme (RFC 8252 §7.1), e.g. cursor://
    return u.scheme not in BAD_SCHEMES and re.fullmatch(r"[a-z][a-z0-9+.-]{2,}", u.scheme) is not None


@dataclass
class Pending:
    """One /authorize request waiting for the person to approve it on their phone."""
    req: str                      # secret id in the browser page's address
    code: str                     # 6 digits the person types on the phone
    client_id: str
    client_name: str
    redirect_uri: str
    redirect_explicit: bool
    state: Optional[str]
    scopes: list
    code_challenge: str
    resource: str
    expires: float
    status: str = "pending"       # pending | approved | denied
    approval_id: Optional[str] = None
    account_id: Optional[str] = None
    redirect: Optional[str] = None   # where the browser goes once decided


@dataclass
class Approvals:
    clock: Callable[[], float] = time.monotonic
    by_req: Dict[str, Pending] = field(default_factory=dict)
    lock: threading.Lock = field(default_factory=threading.Lock)

    def sweep(self) -> None:
        now = self.clock()
        for k in [k for k, p in self.by_req.items() if p.expires <= now]:
            del self.by_req[k]

    def add(self, p: Pending) -> None:
        with self.lock:
            self.sweep()
            if len(self.by_req) >= MAX_PENDING:
                raise AuthorizeError("temporarily_unavailable", "Too many sign-ins in progress. Try again soon.")
            used = {x.code for x in self.by_req.values()}
            while p.code in used:
                p.code = f"{secrets.randbelow(10**6):06d}"
            self.by_req[p.req] = p

    def get(self, req: str) -> Optional[Pending]:
        with self.lock:
            self.sweep()
            return self.by_req.get(req)

    def by_code(self, code: str) -> Optional[Pending]:
        with self.lock:
            self.sweep()
            return next((p for p in self.by_req.values() if p.code == code and p.status == "pending"), None)

    def by_approval(self, approval_id: str) -> Optional[Pending]:
        with self.lock:
            self.sweep()
            return next((p for p in self.by_req.values() if p.approval_id == approval_id), None)


class AgentFlowCode(AuthorizationCode):
    pass


class AgentFlowOAuth:
    def __init__(self, sm: sessionmaker, issuer: str, resource: str, approvals: Approvals,
                 clock: Callable[[], float] = time.time) -> None:
        self.sm = sm
        self.issuer = issuer.rstrip("/")
        self.resource = resource
        self.approvals = approvals
        self.clock = clock
        self.codes: Dict[str, AgentFlowCode] = {}
        self.lock = threading.Lock()

    # ---- clients (RFC 7591) ----

    async def get_client(self, client_id: str) -> Optional[OAuthClientInformationFull]:
        with self.sm() as db:
            row = db.get(OAuthClient, client_id)
            return OAuthClientInformationFull.model_validate(row.info) if row else None

    async def register_client(self, client_info: OAuthClientInformationFull) -> None:
        uris = [str(u) for u in (client_info.redirect_uris or [])]
        if not uris or len(uris) > 10 or not all(redirect_ok(u) for u in uris):
            raise RegistrationError("invalid_redirect_uri", "Redirect URIs must be https, loopback http or an app scheme.")
        if client_info.client_name and len(client_info.client_name) > 100:
            raise RegistrationError("invalid_client_metadata", "client_name is too long.")
        with self.sm() as db:
            if db.scalar(select(func.count()).select_from(OAuthClient)) >= MAX_CLIENTS:
                # Forget registrations that never got a token and are over a day old.
                cutoff = utcnow() - dt.timedelta(days=1)
                used = select(TokenRow.client_id).distinct()
                db.execute(delete(OAuthClient).where(OAuthClient.created_at < cutoff,
                                                     OAuthClient.client_id.not_in(used)))
                db.commit()
                if db.scalar(select(func.count()).select_from(OAuthClient)) >= MAX_CLIENTS:
                    raise RegistrationError("invalid_client_metadata", "Registration is temporarily unavailable.")
            db.add(OAuthClient(client_id=client_info.client_id, info=client_info.model_dump(mode="json")))
            audit(db, "mcp.client_registered", detail={"client_id": client_info.client_id,
                                                       "name": (client_info.client_name or "")[:100]})
            db.commit()

    # ---- authorize: approved on the phone ----

    async def authorize(self, client: OAuthClientInformationFull, params: AuthorizationParams) -> str:
        scopes = params.scopes or [SCOPE]
        if any(s != SCOPE for s in scopes):
            raise AuthorizeError("invalid_scope", f"Only {SCOPE} is offered.")
        if params.resource and params.resource.rstrip("/") != self.resource.rstrip("/"):
            raise AuthorizeError("invalid_target", "Unknown resource.")
        p = Pending(req=secrets.token_urlsafe(32), code=f"{secrets.randbelow(10**6):06d}",
                    client_id=client.client_id or "", client_name=(client.client_name or "An AI app")[:100],
                    redirect_uri=str(params.redirect_uri), redirect_explicit=params.redirect_uri_provided_explicitly,
                    state=params.state, scopes=scopes, code_challenge=params.code_challenge,
                    resource=self.resource, expires=self.approvals.clock() + APPROVAL_TTL)
        self.approvals.add(p)
        return f"{self.issuer}/oauth/approve?req={p.req}"

    def decide(self, p: Pending, allow: bool) -> None:
        """The phone's answer. Builds where the waiting browser page goes next."""
        if allow:
            code = secrets.token_urlsafe(32)
            with self.lock:
                self.codes = {k: v for k, v in self.codes.items() if v.expires_at > self.clock()}
                self.codes[code] = AgentFlowCode(
                    code=code, scopes=p.scopes, expires_at=self.clock() + CODE_TTL, client_id=p.client_id,
                    code_challenge=p.code_challenge, redirect_uri=p.redirect_uri,
                    redirect_uri_provided_explicitly=p.redirect_explicit, resource=p.resource,
                    subject=p.account_id)
            p.status, p.redirect = "approved", construct_redirect_uri(p.redirect_uri, code=code, state=p.state)
        else:
            p.status = "denied"
            p.redirect = construct_redirect_uri(p.redirect_uri, error="access_denied",
                                                error_description="The request was declined on the phone.",
                                                state=p.state)

    # ---- codes and tokens ----

    async def load_authorization_code(self, client: OAuthClientInformationFull, authorization_code: str):
        with self.lock:
            c = self.codes.get(authorization_code)
        if c is None or c.client_id != client.client_id or c.expires_at <= self.clock():
            return None
        return c

    async def exchange_authorization_code(self, client, authorization_code: AgentFlowCode) -> OAuthToken:
        with self.lock:
            if self.codes.pop(authorization_code.code, None) is None:
                raise TokenError("invalid_grant", "The code was already used.")
        if not authorization_code.subject:
            raise TokenError("invalid_grant", "No account.")
        return self._issue(client.client_id, authorization_code.subject, authorization_code.scopes,
                           family=secrets.token_hex(16), first=True)

    async def load_refresh_token(self, client, refresh_token: str) -> Optional[RefreshToken]:
        with self.sm() as db:
            row = db.scalar(select(TokenRow).where(TokenRow.token_hash == hash_secret(refresh_token),
                                                   TokenRow.kind == "refresh"))
            if row is None or row.client_id != client.client_id:
                return None
            if row.revoked_at is not None:
                # Reuse of a rotated token: someone else may hold it. End the whole grant.
                self._revoke_family(db, row.family, "mcp.refresh_reused")
                db.commit()
                return None
            if row.expires_at <= utcnow():
                return None
            return RefreshToken(token=refresh_token, client_id=row.client_id, scopes=row.scopes.split(),
                                expires_at=int(row.expires_at.replace(tzinfo=dt.timezone.utc).timestamp()),
                                resource=row.resource, subject=row.account_id)

    async def exchange_refresh_token(self, client, refresh_token: RefreshToken, scopes: list) -> OAuthToken:
        with self.sm() as db:
            row = db.scalar(select(TokenRow).where(TokenRow.token_hash == hash_secret(refresh_token.token)))
            if row is None or row.revoked_at is not None:
                raise TokenError("invalid_grant", "Refresh token is no longer valid.")
            row.revoked_at = utcnow()
            family = row.family
            db.commit()
        return self._issue(client.client_id, refresh_token.subject or "", scopes or refresh_token.scopes, family)

    async def load_access_token(self, token: str) -> Optional[AccessToken]:
        with self.sm() as db:
            row = db.scalar(select(TokenRow).where(TokenRow.token_hash == hash_secret(token),
                                                   TokenRow.kind == "access"))
            if row is None or row.revoked_at is not None or row.expires_at <= utcnow():
                return None
            return AccessToken(token=token, client_id=row.client_id, scopes=row.scopes.split(),
                               expires_at=int(row.expires_at.replace(tzinfo=dt.timezone.utc).timestamp()),
                               resource=row.resource, subject=row.account_id)

    async def verify_token(self, token: str) -> Optional[AccessToken]:   # TokenVerifier
        return await self.load_access_token(token)

    async def revoke_token(self, token) -> None:
        with self.sm() as db:
            row = db.scalar(select(TokenRow).where(TokenRow.token_hash == hash_secret(token.token)))
            if row is not None:
                self._revoke_family(db, row.family, "mcp.token_revoked")
                db.commit()

    def _issue(self, client_id: str, account_id: str, scopes: list, family: str, first: bool = False) -> OAuthToken:
        access, refresh = secrets.token_urlsafe(32), secrets.token_urlsafe(32)
        now = utcnow()
        with self.sm() as db:
            for kind, raw, ttl in (("access", access, ACCESS_TTL), ("refresh", refresh, REFRESH_TTL)):
                db.add(TokenRow(kind=kind, token_hash=hash_secret(raw), client_id=client_id, account_id=account_id,
                                family=family, scopes=" ".join(scopes), resource=self.resource,
                                expires_at=now + dt.timedelta(seconds=ttl)))
            if first:
                audit(db, "mcp.connected", detail={"client_id": client_id, "account_id": account_id})
            db.commit()
        return OAuthToken(access_token=access, token_type="Bearer", expires_in=ACCESS_TTL,
                          scope=" ".join(scopes), refresh_token=refresh)

    @staticmethod
    def _revoke_family(db, family: str, action: str) -> None:
        db.execute(update(TokenRow).where(TokenRow.family == family, TokenRow.revoked_at.is_(None))
                   .values(revoked_at=utcnow()))
        audit(db, action, detail={"family": family})

    def revoke_app(self, account_id: str, client_id: str) -> int:
        with self.sm() as db:
            n = db.execute(update(TokenRow).where(TokenRow.account_id == account_id, TokenRow.client_id == client_id,
                                                  TokenRow.revoked_at.is_(None)).values(revoked_at=utcnow())).rowcount
            audit(db, "mcp.app_removed", detail={"client_id": client_id, "account_id": account_id})
            db.commit()
            return n
