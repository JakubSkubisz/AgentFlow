"""SQLAlchemy models. Times are naive UTC."""
from __future__ import annotations

import datetime as dt
import uuid
from typing import Optional

from sqlalchemy import (
    JSON,
    DateTime,
    ForeignKey,
    Integer,
    LargeBinary,
    String,
    Text,
    UniqueConstraint,
)
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column


def utcnow() -> dt.datetime:
    return dt.datetime.now(dt.timezone.utc).replace(tzinfo=None)


def new_id() -> str:
    return uuid.uuid4().hex


class Base(DeclarativeBase):
    pass


class Device(Base):
    __tablename__ = "devices"
    id: Mapped[str] = mapped_column(String(32), primary_key=True, default=new_id)
    label: Mapped[str] = mapped_column(String(64))
    model: Mapped[str] = mapped_column(String(64))
    created_at: Mapped[dt.datetime] = mapped_column(DateTime, default=utcnow)
    revoked_at: Mapped[Optional[dt.datetime]] = mapped_column(DateTime, nullable=True)


class PairingRequest(Base):
    """A watch asks to pair; a human confirms the 6-digit code on the server."""

    __tablename__ = "pairing_requests"
    id: Mapped[str] = mapped_column(String(32), primary_key=True, default=new_id)
    code: Mapped[str] = mapped_column(String(6), index=True)
    claim_secret_hash: Mapped[str] = mapped_column(String(64))
    device_label: Mapped[str] = mapped_column(String(64))
    device_model: Mapped[str] = mapped_column(String(64))
    created_at: Mapped[dt.datetime] = mapped_column(DateTime, default=utcnow)
    expires_at: Mapped[dt.datetime] = mapped_column(DateTime)
    confirmed_at: Mapped[Optional[dt.datetime]] = mapped_column(DateTime, nullable=True)
    claimed_at: Mapped[Optional[dt.datetime]] = mapped_column(DateTime, nullable=True)


class Token(Base):
    __tablename__ = "tokens"
    id: Mapped[str] = mapped_column(String(32), primary_key=True, default=new_id)
    device_id: Mapped[str] = mapped_column(ForeignKey("devices.id"), index=True)
    token_hash: Mapped[str] = mapped_column(String(64), unique=True)
    scopes: Mapped[str] = mapped_column(String(256))  # space-separated
    created_at: Mapped[dt.datetime] = mapped_column(DateTime, default=utcnow)
    expires_at: Mapped[dt.datetime] = mapped_column(DateTime)
    revoked_at: Mapped[Optional[dt.datetime]] = mapped_column(DateTime, nullable=True)


class Recording(Base):
    __tablename__ = "recordings"
    __table_args__ = (UniqueConstraint("device_id", "idempotency_key"),)
    id: Mapped[str] = mapped_column(String(32), primary_key=True, default=new_id)
    device_id: Mapped[str] = mapped_column(ForeignKey("devices.id"), index=True)
    idempotency_key: Mapped[str] = mapped_column(String(64))
    source: Mapped[str] = mapped_column(String(16))  # watch | phone
    container: Mapped[str] = mapped_column(String(8))
    codec: Mapped[str] = mapped_column(String(8))
    sample_rate: Mapped[int] = mapped_column(Integer)
    channels: Mapped[int] = mapped_column(Integer)
    status: Mapped[str] = mapped_column(String(16), default="uploading")
    # uploading | completed | failed
    received_bytes: Mapped[int] = mapped_column(Integer, default=0)
    duration_s: Mapped[Optional[float]] = mapped_column(nullable=True)
    transcript_raw: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    # Phase 2 (ADR 0011): tidied text, kept apart from the original; erased with it.
    cleaned_text: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    cleanup_status: Mapped[Optional[str]] = mapped_column(String(16), nullable=True)
    vocabulary: Mapped[Optional[list]] = mapped_column(JSON, nullable=True)
    # Set when the transcript text is erased: the phone acknowledged it, or the
    # retention window passed (ADR 0007). Metadata stays; the words don't.
    transcript_erased_at: Mapped[Optional[dt.datetime]] = mapped_column(DateTime, nullable=True)
    error: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    client_meta: Mapped[Optional[dict]] = mapped_column(JSON, nullable=True)
    validation: Mapped[Optional[dict]] = mapped_column(JSON, nullable=True)
    created_at: Mapped[dt.datetime] = mapped_column(DateTime, default=utcnow)
    completed_at: Mapped[Optional[dt.datetime]] = mapped_column(DateTime, nullable=True)


class Task(Base):
    """One request to an agent (Phase 3, ADR 0008). Prompt and answer text are erased
    once the phone acknowledges them, or after the retention window (ADR 0007)."""

    __tablename__ = "tasks"
    __table_args__ = (UniqueConstraint("device_id", "idempotency_key"),)
    id: Mapped[str] = mapped_column(String(32), primary_key=True, default=new_id)
    device_id: Mapped[str] = mapped_column(ForeignKey("devices.id"), index=True)
    idempotency_key: Mapped[str] = mapped_column(String(64))
    agent: Mapped[str] = mapped_column(String(16))            # claude | claude_code
    status: Mapped[str] = mapped_column(String(20), default="queued")
    # queued | running | awaiting_approval | completed | failed | cancelled
    prompt: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    summary: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    answer: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    error: Mapped[Optional[str]] = mapped_column(Text, nullable=True)      # user-facing
    provider: Mapped[Optional[str]] = mapped_column(String(32), nullable=True)
    model: Mapped[Optional[str]] = mapped_column(String(64), nullable=True)
    is_mock: Mapped[bool] = mapped_column(default=False)
    created_at: Mapped[dt.datetime] = mapped_column(DateTime, default=utcnow, index=True)
    started_at: Mapped[Optional[dt.datetime]] = mapped_column(DateTime, nullable=True)
    finished_at: Mapped[Optional[dt.datetime]] = mapped_column(DateTime, nullable=True)
    erased_at: Mapped[Optional[dt.datetime]] = mapped_column(DateTime, nullable=True)
    # Claude Code tasks (Phase 4, ADR 0009), run by the desktop bridge.
    project: Mapped[Optional[str]] = mapped_column(String(64), nullable=True)
    step: Mapped[Optional[str]] = mapped_column(String(120), nullable=True)     # progress line
    cost_usd: Mapped[Optional[float]] = mapped_column(nullable=True)
    claimed_at: Mapped[Optional[dt.datetime]] = mapped_column(DateTime, nullable=True)


class Approval(Base):
    """A Claude Code permission prompt relayed to the watch (ADR 0009). Never decided by
    the server: only a human on a device with agent:ask, or expiry (= deny)."""

    __tablename__ = "approvals"
    id: Mapped[str] = mapped_column(String(32), primary_key=True, default=new_id)
    task_id: Mapped[str] = mapped_column(ForeignKey("tasks.id"), index=True)
    tool: Mapped[str] = mapped_column(String(64))
    title: Mapped[Optional[str]] = mapped_column(String(120), nullable=True)    # for the watch
    detail: Mapped[Optional[str]] = mapped_column(Text, nullable=True)          # e.g. the command
    status: Mapped[str] = mapped_column(String(12), default="pending")  # pending|allowed|denied|expired|cancelled
    created_at: Mapped[dt.datetime] = mapped_column(DateTime, default=utcnow)
    expires_at: Mapped[dt.datetime] = mapped_column(DateTime)
    decided_at: Mapped[Optional[dt.datetime]] = mapped_column(DateTime, nullable=True)
    decided_by: Mapped[Optional[str]] = mapped_column(String(32), nullable=True)   # device id


class Chunk(Base):
    """Raw audio bytes. Rows are deleted once the recording is transcribed."""

    __tablename__ = "chunks"
    __table_args__ = (UniqueConstraint("recording_id", "seq"),)
    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    recording_id: Mapped[str] = mapped_column(ForeignKey("recordings.id"), index=True)
    seq: Mapped[int] = mapped_column(Integer)
    sha256: Mapped[str] = mapped_column(String(64))
    data: Mapped[bytes] = mapped_column(LargeBinary)


class AuditLog(Base):
    __tablename__ = "audit_log"
    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    ts: Mapped[dt.datetime] = mapped_column(DateTime, default=utcnow, index=True)
    device_id: Mapped[Optional[str]] = mapped_column(String(32), nullable=True)
    action: Mapped[str] = mapped_column(String(64))
    detail: Mapped[Optional[dict]] = mapped_column(JSON, nullable=True)
    ip: Mapped[Optional[str]] = mapped_column(String(64), nullable=True)
