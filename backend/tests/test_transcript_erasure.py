"""ADR 0007: the server forgets transcript text once the client has it."""
from __future__ import annotations

import datetime as dt

from sqlalchemy import select

from app.api.recordings import purge_old_transcripts
from app.models import AuditLog, Recording
from conftest import pair, pcm_sine
from test_recordings import create, split, upload


def finish(client, auth, key="key-00000001"):
    pcm = pcm_sine(1.0)
    rid = create(client, auth, key=key)["id"]
    chunks = split(pcm, 4096)
    upload(client, auth, rid, chunks)
    r = client.post(f"/v0/recordings/{rid}/complete", json={"chunk_count": len(chunks), "total_bytes": len(pcm)}, headers=auth)
    assert r.status_code == 200, r.text
    assert r.json()["transcript"] == "[MOCK] hello watch"
    return rid


def test_ack_erases_transcript_keeps_metadata(client, auth, app):
    rid = finish(client, auth)
    r = client.post(f"/v0/recordings/{rid}/ack", headers=auth)
    assert r.status_code == 200, r.text
    assert r.json()["transcript"] is None and r.json()["transcript_erased"] is True
    got = client.get(f"/v0/recordings/{rid}", headers=auth).json()
    assert got["transcript"] is None and got["status"] == "completed" and got["duration_s"] is not None
    with app.state.sessionmaker() as db:
        rec = db.get(Recording, rid)
        assert rec.transcript_raw is None and rec.transcript_erased_at is not None
        actions = list(db.scalars(select(AuditLog.action)))
        assert "recording.transcript_erased" in actions
    assert client.post(f"/v0/recordings/{rid}/ack", headers=auth).status_code == 200  # idempotent


def test_ack_before_completion_rejected(client, auth):
    rid = create(client, auth)["id"]
    assert client.post(f"/v0/recordings/{rid}/ack", headers=auth).status_code == 409


def test_other_device_cannot_ack(client, auth, app):
    rid = finish(client, auth)
    other = {"Authorization": f"Bearer {pair(client, app, 'other')}"}
    assert client.post(f"/v0/recordings/{rid}/ack", headers=other).status_code == 404
    assert client.get(f"/v0/recordings/{rid}", headers=auth).json()["transcript"] == "[MOCK] hello watch"


def test_retry_after_erase_reports_erased(client, auth):
    rid = finish(client, auth)
    client.post(f"/v0/recordings/{rid}/ack", headers=auth)
    again = create(client, auth)  # same idempotency key
    assert again["id"] == rid and again["status"] == "completed"
    assert again["transcript"] is None and again["transcript_erased"] is True


def test_retention_safety_net(client, auth, app):
    old = finish(client, auth, key="key-00000001")
    fresh = finish(client, auth, key="key-00000002")
    with app.state.sessionmaker() as db:
        db.get(Recording, old).completed_at -= dt.timedelta(hours=25)
        db.commit()
        assert purge_old_transcripts(db, 24) == 1
        assert db.get(Recording, old).transcript_raw is None
        assert db.get(Recording, fresh).transcript_raw == "[MOCK] hello watch"


def test_sqlite_secure_delete_on(app):
    with app.state.engine.connect() as conn:
        assert conn.exec_driver_sql("PRAGMA secure_delete").scalar() == 1
