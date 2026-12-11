"""Transport diagnostics: lets a watch measure how large a binary request body
survives the Garmin Connect / Wi-Fi path. Bytes are hashed and discarded."""
from __future__ import annotations

import base64
import binascii
import json

from fastapi import APIRouter, Depends, HTTPException, Request
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

from ..deps import get_auth, get_db
from ..security import SCOPE_DIAGNOSTICS, AuthContext, audit, sha256_hex

router = APIRouter(prefix="/v0/diagnostics", tags=["diagnostics"])

MAX_ECHO_BYTES = 256 * 1024


@router.post("/echo")
async def echo(request: Request, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    ctx.require_scope(SCOPE_DIAGNOSTICS)
    declared = request.headers.get("content-length")
    if declared and declared.isdigit() and int(declared) > MAX_ECHO_BYTES:
        raise HTTPException(status_code=413, detail="too_large")
    data = await request.body()
    if len(data) > MAX_ECHO_BYTES:
        raise HTTPException(status_code=413, detail="too_large")
    result = {
        "received_bytes": len(data),
        "sha256": sha256_hex(data),
        "content_type": request.headers.get("content-type", ""),
        "first_byte": data[0] if data else None,
        "last_byte": data[-1] if data else None,
    }
    audit(db, "diagnostics.echo", device_id=ctx.device.id, detail={k: result[k] for k in ("received_bytes", "content_type")})
    db.commit()
    return result


class EchoB64In(BaseModel):
    data: str = Field(max_length=(MAX_ECHO_BYTES * 4) // 3 + 4)


@router.post("/echo-b64")
def echo_b64(body: EchoB64In, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    """Fallback for firmware/API levels where a raw ByteArray body is unavailable."""
    ctx.require_scope(SCOPE_DIAGNOSTICS)
    try:
        data = base64.b64decode(body.data, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(status_code=422, detail="invalid_base64")
    audit(db, "diagnostics.echo_b64", device_id=ctx.device.id, detail={"received_bytes": len(data)})
    db.commit()
    return {"received_bytes": len(data), "sha256": sha256_hex(data)}


MAX_REPORT_BYTES = 32 * 1024


@router.post("/report")
async def report(request: Request, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    """Watch-side measurements (format matrix, transport benchmark, capture stats).
    Stored in the audit log; print with `app.cli reports`."""
    ctx.require_scope(SCOPE_DIAGNOSTICS)
    raw = await request.body()
    if len(raw) > MAX_REPORT_BYTES:
        raise HTTPException(status_code=413, detail="too_large")
    try:
        payload = json.loads(raw)
    except ValueError:
        raise HTTPException(status_code=422, detail="invalid_json")
    if not isinstance(payload, dict):
        raise HTTPException(status_code=422, detail="expected_object")
    audit(db, "diagnostics.report", device_id=ctx.device.id, detail=payload)
    db.commit()
    return {"stored": True}
