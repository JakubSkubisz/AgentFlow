from __future__ import annotations

import base64
import shutil
import subprocess

import pytest
from sqlalchemy import func, select

from app import audio
from app.models import Chunk
from conftest import pcm_sine

WAV_FMT = {"source": "watch", "container": "wav", "codec": "lpcm", "sample_rate": 16000, "channels": 1}


def create(client, auth, fmt=WAV_FMT, key="key-00000001"):
    r = client.post("/v0/recordings", json=fmt, headers={**auth, "Idempotency-Key": key})
    assert r.status_code == 200, r.text
    return r.json()


def upload(client, auth, rid, chunks):
    for i, c in enumerate(chunks):
        r = client.put(f"/v0/recordings/{rid}/chunks/{i}", content=c, headers={**auth, "Content-Type": "application/octet-stream"})
        assert r.status_code == 200, r.text


def split(data: bytes, size: int):
    return [data[i : i + size] for i in range(0, len(data), size)]


def test_idempotent_create(client, auth):
    a = create(client, auth)
    b = create(client, auth)
    assert a["id"] == b["id"]
    assert create(client, auth, key="key-00000002")["id"] != a["id"]


def test_headerless_lpcm_roundtrip(client, auth, app, transcriber):
    pcm = pcm_sine(2.0)
    rid = create(client, auth)["id"]
    chunks = split(pcm, 4096)
    upload(client, auth, rid, chunks)
    r = client.post(f"/v0/recordings/{rid}/complete", json={"chunk_count": len(chunks), "total_bytes": len(pcm)}, headers=auth)
    assert r.status_code == 200, r.text
    j = r.json()
    assert j["status"] == "completed"
    assert j["transcript"] == "[MOCK] hello watch"
    assert abs(j["duration_s"] - 2.0) < 0.01
    assert transcriber.calls == 1
    with app.state.sessionmaker() as db:  # raw audio deleted after transcription
        assert db.scalar(select(func.count()).select_from(Chunk)) == 0


def test_streaming_wav_header_is_repaired(client, auth):
    pcm = pcm_sine(1.0)
    hdr = bytearray(audio.build_wav_header(0, 16000, 1))  # sizes unknown while streaming
    data = bytes(hdr) + pcm
    rid = create(client, auth)["id"]
    chunks = split(data, 3000)
    upload(client, auth, rid, chunks)
    r = client.post(f"/v0/recordings/{rid}/complete", json={"chunk_count": len(chunks)}, headers=auth)
    assert r.status_code == 200, r.text
    assert abs(r.json()["duration_s"] - 1.0) < 0.01


def test_duplicate_chunk_replay_ok_conflict_rejected(client, auth):
    rid = create(client, auth)["id"]
    h = {**auth, "Content-Type": "application/octet-stream"}
    assert client.put(f"/v0/recordings/{rid}/chunks/0", content=b"\x01\x02", headers=h).json()["duplicate"] is False
    assert client.put(f"/v0/recordings/{rid}/chunks/0", content=b"\x01\x02", headers=h).json()["duplicate"] is True
    assert client.put(f"/v0/recordings/{rid}/chunks/0", content=b"\x09\x09", headers=h).status_code == 409


def test_missing_chunk_detected(client, auth):
    rid = create(client, auth)["id"]
    h = {**auth, "Content-Type": "application/octet-stream"}
    client.put(f"/v0/recordings/{rid}/chunks/0", content=b"\x00\x00", headers=h)
    client.put(f"/v0/recordings/{rid}/chunks/2", content=b"\x00\x00", headers=h)
    r = client.post(f"/v0/recordings/{rid}/complete", json={"chunk_count": 3}, headers=auth)
    assert r.status_code == 409 and r.json()["detail"]["missing"] == [1]


def test_chunk_size_limit(client, auth, settings):
    rid = create(client, auth)["id"]
    big = b"\x00" * (settings.limits.max_chunk_bytes + 1)
    r = client.put(f"/v0/recordings/{rid}/chunks/0", content=big, headers=auth)
    assert r.status_code == 413


def test_base64_fallback(client, auth):
    pcm = pcm_sine(0.5)
    rid = create(client, auth)["id"]
    chunks = split(pcm, 2048)
    for i, c in enumerate(chunks):
        r = client.post(f"/v0/recordings/{rid}/chunks/{i}/b64", json={"data": base64.b64encode(c).decode()}, headers=auth)
        assert r.status_code == 200
    r = client.post(f"/v0/recordings/{rid}/complete", json={"chunk_count": len(chunks)}, headers=auth)
    assert r.json()["status"] == "completed"


def test_other_device_cannot_access(client, auth, app):
    from conftest import pair

    rid = create(client, auth)["id"]
    other = {"Authorization": f"Bearer {pair(client, app, 'other')}"}
    assert client.get(f"/v0/recordings/{rid}", headers=other).status_code == 404


def test_invalid_ogg_rejected_and_purged(client, auth, app):
    fmt = {**WAV_FMT, "container": "ogg", "codec": "opus"}
    rid = create(client, auth, fmt)["id"]
    upload(client, auth, rid, [b"not-an-ogg-stream"])
    r = client.post(f"/v0/recordings/{rid}/complete", json={"chunk_count": 1}, headers=auth)
    assert r.status_code == 422
    with app.state.sessionmaker() as db:
        assert db.scalar(select(func.count()).select_from(Chunk)) == 0


def test_unsupported_format(client, auth):
    r = client.post("/v0/recordings", json={**WAV_FMT, "codec": "opus"}, headers={**auth, "Idempotency-Key": "k-unsupported"})
    assert r.status_code == 422


@pytest.mark.skipif(shutil.which("ffmpeg") is None, reason="ffmpeg not installed")
def test_ogg_opus_chunked_roundtrip_with_ffprobe(client, auth, tmp_path):
    wav = tmp_path / "in.wav"
    wav.write_bytes(audio.build_wav_header(len(pcm := pcm_sine(3.0)), 16000, 1) + pcm)
    ogg = tmp_path / "out.ogg"
    subprocess.run(["ffmpeg", "-v", "error", "-i", str(wav), "-c:a", "libopus", "-b:a", "16k", str(ogg)], check=True)
    data = ogg.read_bytes()
    fmt = {**WAV_FMT, "container": "ogg", "codec": "opus"}
    rid = create(client, auth, fmt)["id"]
    chunks = split(data, 1024)
    upload(client, auth, rid, chunks)
    r = client.post(f"/v0/recordings/{rid}/complete", json={"chunk_count": len(chunks), "total_bytes": len(data)}, headers=auth)
    assert r.status_code == 200, r.text
    assert abs(r.json()["duration_s"] - 3.0) < 0.1
