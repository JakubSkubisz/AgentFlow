"""Searching and adding synced thoughts for the MCP tools (ADR 0020, ADR 0022)."""
from __future__ import annotations

import datetime as dt
import logging
import uuid
from typing import Optional

import numpy as np
from sqlalchemy import func, or_, select
from sqlalchemy.orm import Session

from .embeddings import BATCH, Embedder, from_blob, source_text, text_hash, to_blob
from .models import OAuthClient, SyncedThought, utcnow

log = logging.getLogger("agentflow.search")
MAX_ADD_CHARS = 4000
MAX_ADDS_PER_DAY = 50
MAX_EMBED_PER_SEARCH = 512
# Measured with text-embedding-3-small (ADR 0022): a one-word query such as "shopping" scores
# only ~0.17 against "buy batteries for the headlamp", while unrelated notes score 0.0-0.2.
# So no fixed cut-off separates them: return the closest matches, labelled, and let the AI
# app that asked judge them.
MIN_SIMILARITY = 0.12       # below this, a meaning match alone isn't shown
STRONG = 0.35               # labelled "strong" at or above this (or on a word match)
KEYWORD_BOOST = 0.25


def keyword(db: Session, account: str, q: str, limit: int) -> list[SyncedThought]:
    stmt = select(SyncedThought).where(SyncedThought.account_id == account)
    for w in q.split()[:8]:
        like = f"%{w.replace('%', '').replace('_', '')}%"
        stmt = stmt.where(or_(SyncedThought.text.ilike(like), SyncedThought.original.ilike(like),
                              SyncedThought.result.ilike(like)))
    return list(db.scalars(stmt.order_by(SyncedThought.created_at.desc()).limit(limit)))


def ensure_embeddings(db: Session, account: str, embedder: Embedder) -> None:
    """Embed thoughts that are new or changed since they were embedded. Bounded per call."""
    rows = list(db.scalars(select(SyncedThought).where(SyncedThought.account_id == account)
                           .order_by(SyncedThought.created_at.desc())))
    stale = [t for t in rows if t.embedded_hash != text_hash(source_text(t.text, t.result))][:MAX_EMBED_PER_SEARCH]
    for i in range(0, len(stale), BATCH):
        part = stale[i:i + BATCH]
        vecs = embedder.embed([source_text(t.text, t.result) for t in part])
        for t, v in zip(part, vecs):
            t.embedding, t.embedded_hash = to_blob(v), text_hash(source_text(t.text, t.result))
    if stale:
        db.commit()


def hybrid(db: Session, account: str, q: str, limit: int,
           embedder: Optional[Embedder]) -> list[tuple[SyncedThought, Optional[bool]]]:
    """Meaning and words together, best first, each with strong=True/False (None: words only).
    Without an embedder (or if it fails): word matches only."""
    if embedder is None:
        return [(t, None) for t in keyword(db, account, q, limit)]
    try:
        ensure_embeddings(db, account, embedder)
        qv = embedder.embed([q])[0]
    except Exception as e:   # the service is down or refused: still answer with word matches
        log.warning("embeddings unavailable (%s); word search only", type(e).__name__)
        db.rollback()
        return [(t, None) for t in keyword(db, account, q, limit)]
    rows = [t for t in db.scalars(select(SyncedThought).where(SyncedThought.account_id == account))
            if t.embedding]
    if not rows:
        return [(t, None) for t in keyword(db, account, q, limit)]
    sims = np.stack([from_blob(t.embedding) for t in rows]) @ qv
    words = {t.id for t in keyword(db, account, q, 200)}
    scored = [(float(s) + (KEYWORD_BOOST if t.id in words else 0.0), t) for s, t in zip(sims, rows)
              if t.id in words or s >= MIN_SIMILARITY]
    scored.sort(key=lambda x: (x[0], x[1].created_at), reverse=True)
    return [(t, s >= STRONG) for s, t in scored[:limit]]


def client_name(db: Session, client_id: str) -> str:
    c = db.get(OAuthClient, client_id) if client_id else None
    name = (c.info.get("client_name") if c else None) or "an AI app"
    return name[:100]


def add(db: Session, account: str, text: str, origin: str) -> tuple[Optional[SyncedThought], Optional[str]]:
    since = utcnow() - dt.timedelta(days=1)
    n = db.scalar(select(func.count()).select_from(SyncedThought).where(
        SyncedThought.account_id == account, SyncedThought.origin.is_not(None), SyncedThought.created_at >= since))
    if n >= MAX_ADDS_PER_DAY:
        return None, f"Limit reached: AI apps can add {MAX_ADDS_PER_DAY} notes a day."
    t = SyncedThought(account_id=account, thought_id=str(uuid.uuid4()).upper(), created_at=utcnow(),
                      source=f"Added by {origin}"[:32], duration_s=0, destination="note",
                      text=text, original=text, origin=origin)
    db.add(t)
    db.flush()
    return t, None
