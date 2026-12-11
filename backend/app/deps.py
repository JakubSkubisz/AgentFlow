from __future__ import annotations

from typing import Iterator, Optional

from fastapi import Depends, Header, Request
from sqlalchemy.orm import Session

from .security import AuthContext, authenticate, require_https


def get_db(request: Request) -> Iterator[Session]:
    db: Session = request.app.state.sessionmaker()
    try:
        yield db
    finally:
        db.close()


def https_only(request: Request) -> None:
    require_https(request, request.app.state.settings.require_https)


def get_auth(
    request: Request,
    db: Session = Depends(get_db),
    authorization: Optional[str] = Header(default=None),
    _: None = Depends(https_only),
) -> AuthContext:
    ctx = authenticate(db, authorization)
    request.app.state.device_limiter.check(ctx.device.id)
    return ctx
