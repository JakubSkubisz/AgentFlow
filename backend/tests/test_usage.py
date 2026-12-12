"""ADR 0014: daily speech-to-text allowance per account (mock transcriber)."""
from __future__ import annotations

import datetime as dt
from dataclasses import replace

from fastapi.testclient import TestClient
from sqlalchemy import select

from app.main import create_app
from app.mailer import MockMailer
from app.models import Recording, utcnow
from app.transcription import MockTranscriber
from conftest import pair, pcm_sine
from test_accounts import add_device, sign_in
from test_cleanup import WAV_FMT
from test_recordings import split, upload


def env(settings, minutes=1):
    s = replace(settings, daily_transcribe_minutes=minutes,
                limits=replace(settings.limits, pairing_requests_per_minute_per_ip=100))
    mailer = MockMailer()
    app = create_app(s, MockTranscriber("[MOCK] hi"), mailer=mailer)
    return app, TestClient(app), mailer


def rec(client, auth, key, seconds=1.0):
    r = client.post("/v0/recordings", json=WAV_FMT, headers={**auth, "Idempotency-Key": key})
    if r.status_code != 200:
        return r
    rid = r.json()["id"]
    chunks = split(pcm_sine(seconds), 8192)
    upload(client, auth, rid, chunks)
    return client.post(f"/v0/recordings/{rid}/complete", json={"chunk_count": len(chunks)}, headers=auth)


def _age_all(app, hours):
    with app.state.sessionmaker() as db:
        for r in db.scalars(select(Recording)):
            r.duration_s = 60.0 if r.duration_s else r.duration_s     # count each as a full minute
            r.completed_at = (r.completed_at or utcnow()) - dt.timedelta(hours=hours)
        db.commit()


def test_limit_is_shared_by_the_accounts_devices_and_rolls_over(settings):
    app, client, mailer = env(settings, minutes=1)
    phone, _ = sign_in(client, mailer)
    watch, _ = add_device(client, phone)
    assert rec(client, phone, "key-use-0001").status_code == 200
    _age_all(app, 0)                                     # that recording now counts as 1 minute
    assert client.get("/v0/account", headers=phone).json()["transcription"] == {
        "used_minutes": 1.0, "limit_minutes": 1, "window_hours": 24}
    over = rec(client, watch, "key-use-0002")            # another device, same account
    assert over.status_code == 429 and over.json()["detail"]["code"] == "daily_limit"
    other, _ = sign_in(client, mailer, "other@b.co")     # other accounts are unaffected
    assert rec(client, other, "key-use-0003").status_code == 200
    _age_all(app, 25)                                    # 24 hours later it's free again
    assert rec(client, phone, "key-use-0004").status_code == 200


def test_upload_started_before_the_limit_is_kept_for_a_retry(settings):
    app, client, mailer = env(settings, minutes=1)
    phone, _ = sign_in(client, mailer)
    r = client.post("/v0/recordings", json=WAV_FMT, headers={**phone, "Idempotency-Key": "key-late-0001"})
    rid = r.json()["id"]
    assert rec(client, phone, "key-late-0002").status_code == 200
    _age_all(app, 0)
    chunks = split(pcm_sine(1.0), 8192)
    upload(client, phone, rid, chunks)
    late = client.post(f"/v0/recordings/{rid}/complete", json={"chunk_count": len(chunks)}, headers=phone)
    assert late.status_code == 429
    with app.state.sessionmaker() as db:
        assert db.get(Recording, rid).status == "uploading"   # chunks kept; retry works tomorrow


def test_zero_means_no_limit(settings):
    app, client, mailer = env(settings, minutes=0)
    phone, _ = sign_in(client, mailer)
    for i in range(3):
        assert rec(client, phone, f"key-free-000{i}").status_code == 200
        _age_all(app, 0)


def test_pre_account_devices_are_limited_per_device(settings):
    app, client, _ = env(settings, minutes=1)
    a = {"Authorization": f"Bearer {pair(client, app, 'a')}"}
    b = {"Authorization": f"Bearer {pair(client, app, 'b')}"}
    assert rec(client, a, "key-dev-0001").status_code == 200
    _age_all(app, 0)
    assert rec(client, a, "key-dev-0002").status_code == 429
    assert rec(client, b, "key-dev-0003").status_code == 200
