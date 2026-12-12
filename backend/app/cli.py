"""Server-side admin commands. Run from backend/:  python -m app.cli <command>

  pair-confirm <code>     confirm a watch's 6-digit pairing code
  devices                 list devices
  revoke <device_id>      revoke a device and all its tokens
  purge-stale [minutes]   delete raw chunks of unfinished recordings (default 60)
  purge-transcripts [h]   erase transcript and task text older than h hours (default: retention setting; 0 = all)
  grant <device_id> <scope>  add a scope to a device's active tokens (e.g. agent:ask)
  tasks [n]               show the latest agent tasks (status and sizes only, never the text)
  bridge-token <file>     (re)issue the desktop bridge's token (scope bridge:run) into <file>, mode 0600;
                          revokes any earlier bridge. The token is never printed.
  recordings [n]          show the latest recordings (validation evidence)
  reports [n]             show the latest watch diagnostic reports
"""
from __future__ import annotations

import datetime as dt
import json
import sys

from sqlalchemy import delete, select

from .api.pairing import confirm_code
from .config import Settings
from .db import make_engine, make_sessionmaker
from .models import AuditLog, Chunk, Device, Recording, Task, Token, utcnow
from .security import audit, revoke_device


def main(argv: list) -> int:
    if not argv:
        print(__doc__)
        return 2
    settings = Settings.from_env()
    if settings.database_url.startswith("sqlite:///./"):
        settings.data_dir.mkdir(parents=True, exist_ok=True)
    db = make_sessionmaker(make_engine(settings.database_url))()
    cmd, args = argv[0], argv[1:]

    if cmd == "pair-confirm" and len(args) == 1:
        try:
            pr = confirm_code(db, args[0])
        except LookupError as exc:
            print(f"error: {exc}")
            return 1
        print(f"confirmed pairing for '{pr.device_label}' ({pr.device_model}); the watch will finish on its next poll")
        return 0
    if cmd == "devices":
        for d in db.scalars(select(Device).order_by(Device.created_at)):
            print(f"{d.id}  {d.label:<20} {d.model:<16} {'REVOKED' if d.revoked_at else 'active'}")
        return 0
    if cmd == "revoke" and len(args) == 1:
        ok = revoke_device(db, args[0])
        db.commit()
        print("revoked" if ok else "no such device")
        return 0 if ok else 1
    if cmd == "purge-stale":
        minutes = int(args[0]) if args else 60
        cutoff = utcnow() - dt.timedelta(minutes=minutes)
        stale = list(db.scalars(select(Recording.id).where(Recording.status != "completed", Recording.created_at < cutoff)))
        if stale:
            db.execute(delete(Chunk).where(Chunk.recording_id.in_(stale)))
        audit(db, "chunks.purged", detail={"recordings": len(stale)})
        db.commit()
        print(f"purged raw chunks of {len(stale)} recording(s)")
        return 0
    if cmd == "purge-transcripts":
        from .api.recordings import purge_old_transcripts
        hours = int(args[0]) if args else settings.transcript_retention_hours
        from .api.tasks import purge_old_tasks
        n = purge_old_transcripts(db, hours)
        m = purge_old_tasks(db, hours)
        print(f"erased transcript text of {n} recording(s) and the text of {m} task(s)")
        return 0
    if cmd == "grant" and len(args) == 2:
        device_id, scope = args
        if scope not in {"agent:ask"}:
            print("error: only agent:ask can be granted")
            return 1
        now = utcnow()
        toks = list(db.scalars(select(Token).where(
            Token.device_id == device_id, Token.revoked_at.is_(None), Token.expires_at > now)))
        changed = 0
        for t in toks:
            if scope not in t.scopes.split():
                t.scopes = f"{t.scopes} {scope}".strip()
                changed += 1
        audit(db, "token.scope_granted", device_id=device_id, detail={"scope": scope, "tokens": changed})
        db.commit()
        print(f"granted {scope} on {changed} active token(s)" if toks else "no active tokens for that device")
        return 0 if toks else 1
    if cmd == "bridge-token" and len(args) == 1:
        import os
        from pathlib import Path
        from .security import SCOPE_BRIDGE, issue_token
        for old in db.scalars(select(Device).where(Device.model == "bridge", Device.revoked_at.is_(None))):
            revoke_device(db, old.id)
        dev = Device(label="mac-bridge", model="bridge")
        db.add(dev)
        db.flush()
        raw = issue_token(db, dev, ttl_days=90, scopes=SCOPE_BRIDGE)
        path = Path(args[0]).expanduser()
        path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w") as f:
            f.write(raw + "\n")
        os.chmod(path, 0o600)
        audit(db, "bridge.token_issued", device_id=dev.id)
        db.commit()
        print(f"bridge device {dev.id}: token written to {path} (expires in 90 days)")
        return 0
    if cmd == "tasks":
        n = int(args[0]) if args else 10
        for t in db.scalars(select(Task).order_by(Task.created_at.desc()).limit(n)):
            took = (t.finished_at - t.created_at).total_seconds() if t.finished_at else None
            print(json.dumps({
                "id": t.id, "device_id": t.device_id, "agent": t.agent, "status": t.status,
                "model": t.model, "mock": t.is_mock, "error": t.error, "seconds": took,
                "project": t.project, "cost_usd": t.cost_usd,
                "text_erased": t.erased_at is not None, "created_at": t.created_at.isoformat(),
            }))
        return 0
    if cmd == "reports":
        n = int(args[0]) if args else 10
        rows = db.scalars(
            select(AuditLog).where(AuditLog.action == "diagnostics.report").order_by(AuditLog.ts.desc()).limit(n)
        )
        for row in rows:
            print(json.dumps({"ts": row.ts.isoformat(), "device_id": row.device_id, "report": row.detail}))
        return 0
    if cmd == "recordings":
        n = int(args[0]) if args else 10
        for r in db.scalars(select(Recording).order_by(Recording.created_at.desc()).limit(n)):
            print(json.dumps({
                "id": r.id, "source": r.source, "format": f"{r.container}/{r.codec}/{r.sample_rate}/{r.channels}",
                "status": r.status, "bytes": r.received_bytes, "duration_s": r.duration_s,
                "transcript": r.transcript_raw, "error": r.error, "validation": r.validation,
                "client_meta": r.client_meta, "created_at": r.created_at.isoformat(),
            }))
        return 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
