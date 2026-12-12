"""SQLAlchemy models. Times are naive UTC."""
from __future__ import annotations

import datetime as dt
import uuid
from typing import Optional

from sqlalchemy import (
    JSON,
    DateTime,
    Float,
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


class Account(Base):
    """One person (Phase 5, ADR 0012). Only a hash of the email is kept: enough to sign in
    again, not enough to read the address back."""

    __tablename__ = "accounts"
    id: Mapped[str] = mapped_column(String(32), primary_key=True, default=new_id)
    email_hash: Mapped[str] = mapped_column(String(64), unique=True)
    created_at: Mapped[dt.datetime] = mapped_column(DateTime, default=utcnow)
    risky_mode: Mapped[str] = mapped_column(String(12), default="confirm")   # confirm | block
    # Sync Thoughts (ADR 0020): when the user turned it on; None = off (the default).
    thought_sync_at: Mapped[Optional[dt.datetime]] = mapped_column(DateTime, nullable=True)
    # ADR 0022: AI apps may add notes (MCP add_thought); None = off (the default).
    ai_notes_at: Mapped[Optional[dt.datetime]] = mapped_column(DateTime, nullable=True)


class EmailCode(Base):
    __tablename__ = "email_codes"
    id: Mapped[str] = mapped_column(String(32), primary_key=True, default=new_id)
    email_hash: Mapped[str] = mapped_column(String(64), index=True)
    code_hash: Mapped[str] = mapped_column(String(64))
    created_at: Mapped[dt.datetime] = mapped_column(DateTime, default=utcnow)
    expires_at: Mapped[dt.datetime] = mapped_column(DateTime)
    attempts: Mapped[int] = mapped_column(Integer, default=0)
    used_at: Mapped[Optional[dt.datetime]] = mapped_column(DateTime, nullable=True)


class AllowRule(Base):
    """'Always allow' chosen on the watch for one exact, non-risky command in one folder.
    Handed to Claude Code as a native permission allow rule; removable on the phone."""

    __tablename__ = "allow_rules"
    id: Mapped[str] = mapped_column(String(32), primary_key=True, default=new_id)
    account_id: Mapped[Optional[str]] = mapped_column(String(32), index=True, nullable=True)
    project: Mapped[str] = mapped_column(String(64))
    rule: Mapped[str] = mapped_column(String(260))
    created_at: Mapped[dt.datetime] = mapped_column(DateTime, default=utcnow)


class Device(Base):
    __tablename__ = "devices"
    id: Mapped[str] = mapped_column(String(32), primary_key=True, default=new_id)
    account_id: Mapped[Optional[str]] = mapped_column(String(32), index=True, nullable=True)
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
    kind: Mapped[str] = mapped_column(String(8), default="watch")          # watch | mac
    account_id: Mapped[Optional[str]] = mapped_column(String(32), nullable=True)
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
    risky: Mapped[bool] = mapped_column(default=False)                  # Phase 5: "Are you sure?"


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


class SyncedThought(Base):
    """A Thought the user chose to sync (ADR 0020, opt-in). Lets AI apps search it over MCP.
    Deleted when the user deletes it on the phone, or all at once when sync is turned off."""

    __tablename__ = "synced_thoughts"
    __table_args__ = (UniqueConstraint("account_id", "thought_id"),)
    id: Mapped[str] = mapped_column(String(32), primary_key=True, default=new_id)
    account_id: Mapped[str] = mapped_column(String(32), index=True)
    thought_id: Mapped[str] = mapped_column(String(36))
    created_at: Mapped[dt.datetime] = mapped_column(DateTime, index=True)    # when it was said
    updated_at: Mapped[dt.datetime] = mapped_column(DateTime, default=utcnow)
    source: Mapped[str] = mapped_column(String(32), default="")
    duration_s: Mapped[float] = mapped_column(Float, default=0.0)
    destination: Mapped[str] = mapped_column(String(16), default="note")
    text: Mapped[str] = mapped_column(Text, default="")
    original: Mapped[str] = mapped_column(Text, default="")
    cleaned: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    result: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    # ADR 0022: a note an AI app added (its name), waiting for the phone to take it in.
    origin: Mapped[Optional[str]] = mapped_column(String(100), nullable=True)
    pulled_at: Mapped[Optional[dt.datetime]] = mapped_column(DateTime, nullable=True)
    # ADR 0022: search by meaning. Unit vector (float32) and a hash of the text it came from.
    embedding: Mapped[Optional[bytes]] = mapped_column(LargeBinary, nullable=True)
    embedded_hash: Mapped[Optional[str]] = mapped_column(String(64), nullable=True)


class OAuthClient(Base):
    """An AI app that registered itself for MCP sign-in (RFC 7591, ADR 0020)."""

    __tablename__ = "oauth_clients"
    client_id: Mapped[str] = mapped_column(String(64), primary_key=True)
    info: Mapped[dict] = mapped_column(JSON)
    created_at: Mapped[dt.datetime] = mapped_column(DateTime, default=utcnow)


class OAuthToken(Base):
    """MCP access and refresh tokens, stored hashed. One `family` per approval: a reused
    (already rotated) refresh token revokes the whole family."""

    __tablename__ = "oauth_tokens"
    id: Mapped[str] = mapped_column(String(32), primary_key=True, default=new_id)
    kind: Mapped[str] = mapped_column(String(8))                  # access | refresh
    token_hash: Mapped[str] = mapped_column(String(64), unique=True)
    client_id: Mapped[str] = mapped_column(String(64), index=True)
    account_id: Mapped[str] = mapped_column(String(32), index=True)
    family: Mapped[str] = mapped_column(String(32), index=True)
    scopes: Mapped[str] = mapped_column(String(128))
    resource: Mapped[str] = mapped_column(String(256))
    created_at: Mapped[dt.datetime] = mapped_column(DateTime, default=utcnow)
    expires_at: Mapped[dt.datetime] = mapped_column(DateTime)
    revoked_at: Mapped[Optional[dt.datetime]] = mapped_column(DateTime, nullable=True)
