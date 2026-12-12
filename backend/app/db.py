from __future__ import annotations

from sqlalchemy import create_engine, event, inspect, text
from sqlalchemy.engine import Engine
from sqlalchemy.orm import sessionmaker

from .models import Base


def make_engine(url: str) -> Engine:
    kwargs = {}
    if url.startswith("sqlite"):
        kwargs["connect_args"] = {"check_same_thread": False}
        if url in ("sqlite://", "sqlite:///:memory:"):
            from sqlalchemy.pool import StaticPool

            kwargs["poolclass"] = StaticPool
    engine = create_engine(url, **kwargs)
    if url.startswith("sqlite"):
        # Erased transcripts and deleted audio chunks are overwritten with zeros,
        # not left in the file's free pages (ADR 0007).
        @event.listens_for(engine, "connect")
        def _secure_delete(dbapi_conn, _record):
            dbapi_conn.execute("PRAGMA secure_delete = ON")
    Base.metadata.create_all(engine)
    _add_missing_columns(engine)
    return engine


# Additive columns for databases created before the column existed (no Alembic yet).
_ADDED_COLUMNS = {
    "recordings": {"transcript_erased_at": "DATETIME",
                   # Phase 2 (ADR 0011): cleanup kept apart from the original transcript.
                   "cleaned_text": "TEXT", "cleanup_status": "VARCHAR(16)", "vocabulary": "JSON"},
    # Phase 4 (ADR 0009): Claude Code tasks run by the desktop bridge.
    # Phase 5 (ADR 0012): accounts.
    "devices": {"account_id": "VARCHAR(32)"},
    # ADR 0020: opt-in Thought sync.
    "accounts": {"thought_sync_at": "DATETIME", "ai_notes_at": "DATETIME"},
    # ADR 0022: notes added by AI apps; search by meaning.
    "synced_thoughts": {"origin": "VARCHAR(100)", "pulled_at": "DATETIME",
                        "embedding": "BLOB", "embedded_hash": "VARCHAR(64)"},
    "pairing_requests": {"kind": "VARCHAR(8) DEFAULT 'watch'", "account_id": "VARCHAR(32)"},
    "approvals": {"risky": "BOOLEAN DEFAULT 0"},
    "tasks": {"project": "VARCHAR(64)", "step": "VARCHAR(120)", "cost_usd": "FLOAT", "claimed_at": "DATETIME"},
}


def _add_missing_columns(engine: Engine) -> None:
    insp = inspect(engine)
    with engine.begin() as conn:
        for table, cols in _ADDED_COLUMNS.items():
            have = {c["name"] for c in insp.get_columns(table)}
            for name, sqltype in cols.items():
                if name not in have:
                    conn.execute(text(f"ALTER TABLE {table} ADD COLUMN {name} {sqltype}"))


def make_sessionmaker(engine: Engine) -> sessionmaker:
    return sessionmaker(bind=engine, expire_on_commit=False)
