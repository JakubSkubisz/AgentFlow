from __future__ import annotations

import datetime as dt

from sqlalchemy import select

from app.config import Settings
from app.main import create_app
from app.models import AuditLog, Token
from app.security import revoke_device
from fastapi.testclient import TestClient


def test_claim_pending_until_confirmed(client):
    start = client.post("/v0/pairing/start", json={"device_label": "w", "device_model": "fr265"}).json()
    assert len(start["code"]) == 6
    r = client.post("/v0/pairing/claim", json={"pairing_id": start["pairing_id"], "claim_secret": start["claim_secret"]})
    assert r.json() == {"status": "pending"}


def test_claim_requires_secret(client, app):
    from app.api.pairing import confirm_code

    start = client.post("/v0/pairing/start", json={"device_label": "w", "device_model": "fr265"}).json()
    with app.state.sessionmaker() as db:
        confirm_code(db, start["code"])
    r = client.post("/v0/pairing/claim", json={"pairing_id": start["pairing_id"], "claim_secret": "x" * 43})
    assert r.status_code == 404


def test_token_issued_once(client, app):
    from app.api.pairing import confirm_code

    start = client.post("/v0/pairing/start", json={"device_label": "w", "device_model": "fr265"}).json()
    with app.state.sessionmaker() as db:
        confirm_code(db, start["code"])
    body = {"pairing_id": start["pairing_id"], "claim_secret": start["claim_secret"]}
    assert client.post("/v0/pairing/claim", json=body).json()["status"] == "paired"
    assert client.post("/v0/pairing/claim", json=body).status_code == 410  # replay rejected


def test_token_stored_hashed(app, token):
    with app.state.sessionmaker() as db:
        stored = db.scalars(select(Token.token_hash)).all()
    assert token not in stored


def test_missing_and_bad_token(client):
    assert client.post("/v0/diagnostics/echo", content=b"x").status_code == 401
    r = client.post("/v0/diagnostics/echo", content=b"x", headers={"Authorization": "Bearer nope"})
    assert r.status_code == 401


def test_expired_token_rejected(client, app, token, auth):
    with app.state.sessionmaker() as db:
        tok = db.scalars(select(Token)).one()
        tok.expires_at = dt.datetime(2000, 1, 1)
        db.commit()
    r = client.post("/v0/diagnostics/echo", content=b"x", headers=auth)
    assert r.status_code == 401 and r.json()["detail"] == "token_expired"


def test_revoked_device_rejected(client, app, auth):
    with app.state.sessionmaker() as db:
        device_id = db.scalars(select(Token.device_id)).one()
        revoke_device(db, device_id)
        db.commit()
    r = client.post("/v0/diagnostics/echo", content=b"x", headers=auth)
    assert r.status_code == 401


def test_https_enforced(tmp_path):
    from app.transcription import MockTranscriber

    app = create_app(Settings(database_url="sqlite://", data_dir=tmp_path, require_https=True), MockTranscriber())
    c = TestClient(app)
    body = {"device_label": "w", "device_model": "m"}
    assert c.post("/v0/pairing/start", json=body).status_code == 400
    assert c.post("/v0/pairing/start", json=body, headers={"X-Forwarded-Proto": "https"}).status_code == 200


def test_pairing_rate_limited(client):
    codes = [
        client.post("/v0/pairing/start", json={"device_label": "w", "device_model": "m"}).status_code
        for _ in range(12)
    ]
    assert 429 in codes


def test_audit_written(app, token):
    with app.state.sessionmaker() as db:
        actions = set(db.scalars(select(AuditLog.action)))
    assert {"pairing.started", "pairing.confirmed", "pairing.claimed"} <= actions


def test_echo_b64_and_report(client, auth, app):
    import base64

    r = client.post("/v0/diagnostics/echo-b64", json={"data": base64.b64encode(b"\x00" * 1000).decode()}, headers=auth)
    assert r.json()["received_bytes"] == 1000
    r = client.post("/v0/diagnostics/report", json={"kind": "bench", "results": [1, 2]}, headers=auth)
    assert r.json() == {"stored": True}
    assert client.post("/v0/diagnostics/report", content=b"[1]", headers=auth).status_code == 422
    with app.state.sessionmaker() as db:
        assert db.scalars(select(AuditLog.detail).where(AuditLog.action == "diagnostics.report")).one()["kind"] == "bench"


def test_echo_reports_bytes(client, auth):
    payload = bytes(range(256)) * 16
    r = client.post("/v0/diagnostics/echo", content=payload, headers={**auth, "Content-Type": "application/octet-stream"})
    j = r.json()
    assert j["received_bytes"] == 4096 and j["first_byte"] == 0 and j["last_byte"] == 255
