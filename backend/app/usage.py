"""Daily speech-to-text limit per account (ADR 0014).

Transcription runs on the developer's OpenAI key and is billed per minute, so each account
gets a rolling 24-hour allowance of transcribed audio (default 30 minutes, about $0.14 at
gpt-transcribe's $0.0045/min). Devices without an account (the old single-operator setup)
are counted per device."""
from __future__ import annotations

import datetime as dt

from fastapi import HTTPException
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from .models import Device, Recording, utcnow

WINDOW = dt.timedelta(hours=24)


def used_seconds(db: Session, device: Device) -> float:
    since = utcnow() - WINDOW
    q = select(func.coalesce(func.sum(Recording.duration_s), 0.0)).where(
        Recording.status == "completed", Recording.completed_at >= since)
    if device.account_id is not None:
        q = q.join(Device, Device.id == Recording.device_id).where(Device.account_id == device.account_id)
    else:
        q = q.where(Recording.device_id == device.id)
    return float(db.scalar(q) or 0.0)


def summary(db: Session, device: Device, limit_minutes: int) -> dict:
    return {"used_minutes": round(used_seconds(db, device) / 60, 1), "limit_minutes": limit_minutes,
            "window_hours": 24}


def check(db: Session, device: Device, limit_minutes: int) -> None:
    """429 daily_limit once the last 24 hours reached the allowance. A recording that starts
    under the limit is allowed to finish (it is at most 60 s)."""
    if limit_minutes <= 0:
        return
    used = used_seconds(db, device)
    if used >= limit_minutes * 60:
        raise HTTPException(status_code=429, detail={
            "code": "daily_limit", "used_minutes": round(used / 60, 1), "limit_minutes": limit_minutes})
