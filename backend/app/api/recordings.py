"""Bounded, chunked audio upload -> reassembly -> validation -> transcription.

Protocol (see docs/API.md):
  POST /v0/recordings                         (Idempotency-Key header)
  PUT  /v0/recordings/{id}/chunks/{seq}       raw bytes (application/octet-stream)
  POST /v0/recordings/{id}/chunks/{seq}/b64   {"data": base64}  — fallback if raw bodies fail
  POST /v0/recordings/{id}/complete
  GET  /v0/recordings/{id}
"""
from __future__ import annotations

import base64
import datetime as dt
import time
import binascii
import shutil
import tempfile
from pathlib import Path
from typing import Annotated, Literal, Optional

from fastapi import APIRouter, Depends, Header, HTTPException, Request
from pydantic import BaseModel, Field
from sqlalchemy import delete, func, select
from sqlalchemy.orm import Session

from .. import audio
from ..deps import get_auth, get_db
from ..models import Chunk, Recording, utcnow
from ..security import SCOPE_AUDIO_UPLOAD, AuthContext, audit, sha256_hex
from .. import cleanup
from ..transcription import TranscriptionError, vocabulary_prompt
from .. import usage

router = APIRouter(prefix="/v0/recordings", tags=["recordings"])

SAMPLE_RATES = {8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000}


class CreateIn(BaseModel):
    source: Literal["watch", "phone"]
    container: Literal["ogg", "wav", "m4a"]
    codec: Literal["opus", "lpcm", "aac"]
    sample_rate: int
    channels: int = Field(ge=1, le=2)
    client_meta: Optional[dict] = None
    # Personal word list (Phase 2): spelling hints for transcription and cleanup.
    vocabulary: Optional[list[Annotated[str, Field(min_length=1, max_length=40)]]] = Field(default=None, max_length=50)


class CompleteIn(BaseModel):
    chunk_count: int = Field(ge=1)
    total_bytes: Optional[int] = Field(default=None, ge=1)
    client_duration_s: Optional[float] = Field(default=None, ge=0)
    client_meta: Optional[dict] = None


class B64In(BaseModel):
    data: str


def _view(rec: Recording) -> dict:
    return {
        "id": rec.id,
        "status": rec.status,
        "received_bytes": rec.received_bytes,
        "duration_s": rec.duration_s,
        "transcript": rec.transcript_raw,          # original, exactly as transcribed
        "cleaned": rec.cleaned_text,               # tidied copy, or null (ADR 0011)
        "cleanup": rec.cleanup_status,
        "transcript_erased": rec.transcript_erased_at is not None,
        "error": rec.error,
    }


def erase_transcript(db: Session, rec: Recording, reason: str) -> None:
    """Forget the words, keep the metadata (ADR 0007)."""
    if rec.transcript_erased_at is not None:
        return
    rec.transcript_raw = None
    rec.cleaned_text = None
    rec.vocabulary = None
    rec.transcript_erased_at = utcnow()
    audit(db, "recording.transcript_erased", device_id=rec.device_id,
          detail={"recording_id": rec.id, "reason": reason})


def purge_old_transcripts(db: Session, retention_hours: int) -> int:
    """Safety net: erase transcripts never acknowledged within the retention window."""
    cutoff = utcnow() - dt.timedelta(hours=retention_hours)
    old = list(db.scalars(select(Recording).where(
        Recording.status == "completed",
        Recording.transcript_erased_at.is_(None),
        Recording.completed_at < cutoff,
    )))
    for rec in old:
        erase_transcript(db, rec, "retention")
    db.commit()
    return len(old)


_PURGE_EVERY_S = 600


def _maybe_purge(request: Request, db: Session) -> None:
    """Runs the safety net at most every 10 minutes, piggybacked on uploads."""
    now = time.monotonic()
    last = getattr(request.app.state, "last_transcript_purge", None)
    if last is not None and now - last < _PURGE_EVERY_S:
        return
    request.app.state.last_transcript_purge = now
    hours = request.app.state.settings.transcript_retention_hours
    purge_old_transcripts(db, hours)
    from .tasks import purge_old_tasks   # same window for asked text and answers
    purge_old_tasks(db, hours)


def _own(db: Session, ctx: AuthContext, recording_id: str) -> Recording:
    rec = db.get(Recording, recording_id)
    if rec is None or rec.device_id != ctx.device.id:
        raise HTTPException(status_code=404, detail="not_found")
    return rec


@router.post("")
def create(
    body: CreateIn,
    request: Request,
    idempotency_key: str = Header(min_length=8, max_length=64),
    ctx: AuthContext = Depends(get_auth),
    db: Session = Depends(get_db),
) -> dict:
    ctx.require_scope(SCOPE_AUDIO_UPLOAD)
    _maybe_purge(request, db)
    if (body.container, body.codec) not in audio.SUPPORTED_SOURCES:
        raise HTTPException(status_code=422, detail="unsupported_format")
    if body.sample_rate not in SAMPLE_RATES:
        raise HTTPException(status_code=422, detail="unsupported_sample_rate")

    existing = db.scalar(
        select(Recording).where(
            Recording.device_id == ctx.device.id, Recording.idempotency_key == idempotency_key
        )
    )
    limits = request.app.state.settings.limits
    if existing is None:
        usage.check(db, ctx.device, request.app.state.settings.daily_transcribe_minutes)
        existing = Recording(
            device_id=ctx.device.id,
            idempotency_key=idempotency_key,
            source=body.source,
            container=body.container,
            codec=body.codec,
            sample_rate=body.sample_rate,
            channels=body.channels,
            client_meta=body.client_meta,
            vocabulary=[" ".join(w.split()) for w in body.vocabulary or [] if w.strip()] or None,
        )
        db.add(existing)
        db.flush()
        audit(db, "recording.created", device_id=ctx.device.id, detail={"recording_id": existing.id})
        db.commit()
    return {
        **_view(existing),
        "max_chunk_bytes": limits.max_chunk_bytes,
        "max_chunks": limits.max_chunks,
        "max_total_bytes": limits.max_total_bytes,
    }


def _store_chunk(request: Request, db: Session, ctx: AuthContext, recording_id: str, seq: int, data: bytes) -> dict:
    ctx.require_scope(SCOPE_AUDIO_UPLOAD)
    limits = request.app.state.settings.limits
    rec = _own(db, ctx, recording_id)
    if rec.status != "uploading":
        raise HTTPException(status_code=409, detail="recording_closed")
    if not 0 <= seq < limits.max_chunks:
        raise HTTPException(status_code=422, detail="seq_out_of_range")
    if not data:
        raise HTTPException(status_code=422, detail="empty_chunk")
    if len(data) > limits.max_chunk_bytes:
        raise HTTPException(status_code=413, detail="chunk_too_large")

    digest = sha256_hex(data)
    prior = db.scalar(select(Chunk).where(Chunk.recording_id == rec.id, Chunk.seq == seq))
    if prior is not None:
        # Retried request: accept an identical replay, reject a conflicting one.
        if prior.sha256 == digest:
            return {"seq": seq, "bytes": len(data), "duplicate": True, "received_bytes": rec.received_bytes}
        raise HTTPException(status_code=409, detail="chunk_conflict")
    if rec.received_bytes + len(data) > limits.max_total_bytes:
        raise HTTPException(status_code=413, detail="recording_too_large")

    db.add(Chunk(recording_id=rec.id, seq=seq, sha256=digest, data=data))
    rec.received_bytes += len(data)
    db.commit()
    return {"seq": seq, "bytes": len(data), "duplicate": False, "received_bytes": rec.received_bytes}


@router.put("/{recording_id}/chunks/{seq}")
async def put_chunk(
    recording_id: str,
    seq: int,
    request: Request,
    ctx: AuthContext = Depends(get_auth),
    db: Session = Depends(get_db),
) -> dict:
    limits = request.app.state.settings.limits
    declared = request.headers.get("content-length")
    if declared and declared.isdigit() and int(declared) > limits.max_chunk_bytes:
        raise HTTPException(status_code=413, detail="chunk_too_large")
    data = await request.body()
    return _store_chunk(request, db, ctx, recording_id, seq, data)


@router.post("/{recording_id}/chunks/{seq}/b64")
def post_chunk_b64(
    recording_id: str,
    seq: int,
    body: B64In,
    request: Request,
    ctx: AuthContext = Depends(get_auth),
    db: Session = Depends(get_db),
) -> dict:
    limits = request.app.state.settings.limits
    if len(body.data) > (limits.max_chunk_bytes * 4) // 3 + 4:
        raise HTTPException(status_code=413, detail="chunk_too_large")
    try:
        data = base64.b64decode(body.data, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(status_code=422, detail="invalid_base64")
    return _store_chunk(request, db, ctx, recording_id, seq, data)


@router.post("/{recording_id}/complete")
def complete(
    recording_id: str,
    body: CompleteIn,
    request: Request,
    ctx: AuthContext = Depends(get_auth),
    db: Session = Depends(get_db),
) -> dict:
    ctx.require_scope(SCOPE_AUDIO_UPLOAD)
    settings = request.app.state.settings
    rec = _own(db, ctx, recording_id)
    if rec.status == "completed":
        return _view(rec)  # idempotent

    seqs = set(db.scalars(select(Chunk.seq).where(Chunk.recording_id == rec.id)))
    missing = [s for s in range(body.chunk_count) if s not in seqs]
    extra = sorted(s for s in seqs if s >= body.chunk_count)
    if missing or extra:
        raise HTTPException(status_code=409, detail={"code": "chunk_mismatch", "missing": missing[:50], "extra": extra[:50]})
    total = db.scalar(select(func.sum(func.length(Chunk.data))).where(Chunk.recording_id == rec.id)) or 0
    if body.total_bytes is not None and body.total_bytes != total:
        raise HTTPException(status_code=409, detail={"code": "byte_count_mismatch", "server": total})

    chunks = db.scalars(select(Chunk.data).where(Chunk.recording_id == rec.id).order_by(Chunk.seq))
    data = audio.assemble(chunks)
    if rec.client_meta is None:
        rec.client_meta = {}
    if body.client_meta or body.client_duration_s is not None:
        rec.client_meta = {**rec.client_meta, **(body.client_meta or {}), "client_duration_s": body.client_duration_s}

    workdir = Path(tempfile.mkdtemp(prefix="agentflow-"))
    try:
        if rec.container == "wav":
            data = audio.normalize_wav(data, rec.sample_rate, rec.channels)
        path = workdir / f"{rec.id}.{rec.container}"
        path.write_bytes(data)

        result = audio.validate(path, rec.container, rec.sample_rate, rec.channels)
        rec.validation = result.as_dict()
        rec.duration_s = result.duration_s
        if not result.ok:
            return _fail(db, rec, ctx, f"invalid_audio: {'; '.join(result.problems)}", 422)
        if result.duration_s is not None and result.duration_s > settings.limits.max_duration_s:
            return _fail(db, rec, ctx, "too_long", 422)

        try:
            usage.check(db, ctx.device, settings.daily_transcribe_minutes)
        except HTTPException:
            # Over the daily allowance: keep the upload so the phone can retry later.
            audit(db, "recording.daily_limit", device_id=ctx.device.id, detail={"recording_id": rec.id})
            db.commit()
            raise
        try:
            tr = request.app.state.transcriber.transcribe(
                path, rec.container, prompt=vocabulary_prompt(rec.vocabulary or []),
                keywords=rec.vocabulary or None)
        except TranscriptionError as exc:
            # Chunks are kept so /complete can be retried; purge-stale removes them later.
            rec.status, rec.error = "uploading", f"transcription_failed: {exc}"
            audit(db, "recording.transcription_failed", device_id=ctx.device.id, detail={"recording_id": rec.id})
            db.commit()
            raise HTTPException(status_code=502, detail="transcription_failed")

        rec.transcript_raw = tr.text
        cl = cleanup.run(request.app.state.cleaner, tr.text, rec.vocabulary or [])
        rec.cleaned_text, rec.cleanup_status = cl.text, cl.status
        if cl.status != "unchanged" or cl.model:
            audit(db, "recording.cleanup", device_id=ctx.device.id,
                  detail={"recording_id": rec.id, "status": cl.status, "model": cl.model})
        rec.validation = {**rec.validation, "transcriber": tr.provider, "model": tr.model, "is_mock": tr.is_mock}
        rec.status, rec.error, rec.completed_at = "completed", None, utcnow()

        if settings.keep_audio:
            kept = settings.data_dir / "kept"
            kept.mkdir(parents=True, exist_ok=True)
            shutil.copy2(path, kept / path.name)
        db.execute(delete(Chunk).where(Chunk.recording_id == rec.id))
        audit(
            db,
            "recording.completed",
            device_id=ctx.device.id,
            detail={"recording_id": rec.id, "bytes": total, "kept_audio": settings.keep_audio},
        )
        db.commit()
        return _view(rec)
    finally:
        shutil.rmtree(workdir, ignore_errors=True)


def _fail(db: Session, rec: Recording, ctx: AuthContext, reason: str, status: int):
    rec.status, rec.error = "failed", reason
    db.execute(delete(Chunk).where(Chunk.recording_id == rec.id))
    audit(db, "recording.failed", device_id=ctx.device.id, detail={"recording_id": rec.id, "reason": reason})
    db.commit()
    raise HTTPException(status_code=status, detail=reason)


@router.post("/{recording_id}/ack")
def ack(recording_id: str, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)) -> dict:
    """The client has stored the transcript; the server forgets the words (ADR 0007). Idempotent."""
    ctx.require_scope(SCOPE_AUDIO_UPLOAD)
    rec = _own(db, ctx, recording_id)
    if rec.status != "completed":
        raise HTTPException(status_code=409, detail="not_completed")
    erase_transcript(db, rec, "delivered")
    db.commit()
    return _view(rec)


@router.get("/{recording_id}")
def get_recording(
    recording_id: str, ctx: AuthContext = Depends(get_auth), db: Session = Depends(get_db)
) -> dict:
    return _view(_own(db, ctx, recording_id))
