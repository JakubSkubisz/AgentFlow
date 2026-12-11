from __future__ import annotations

import math
import struct
import sys
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app.api.pairing import confirm_code  # noqa: E402
from app.config import Settings  # noqa: E402
from app.main import create_app  # noqa: E402
from app.transcription import MockTranscriber  # noqa: E402


@pytest.fixture
def settings(tmp_path) -> Settings:
    return Settings(
        database_url="sqlite://",
        data_dir=tmp_path,
        transcriber="mock",
        require_https=False,
        keep_audio=False,
    )


@pytest.fixture
def transcriber() -> MockTranscriber:
    return MockTranscriber("[MOCK] hello watch")


@pytest.fixture
def app(settings, transcriber):
    return create_app(settings, transcriber)


@pytest.fixture
def client(app) -> TestClient:
    return TestClient(app)


def pair(client: TestClient, app, label: str = "test-watch") -> str:
    start = client.post("/v0/pairing/start", json={"device_label": label, "device_model": "fr570"}).json()
    with app.state.sessionmaker() as db:
        confirm_code(db, start["code"])
    claimed = client.post(
        "/v0/pairing/claim", json={"pairing_id": start["pairing_id"], "claim_secret": start["claim_secret"]}
    ).json()
    assert claimed["status"] == "paired"
    return claimed["token"]


@pytest.fixture
def token(client, app) -> str:
    return pair(client, app)


@pytest.fixture
def auth(token) -> dict:
    return {"Authorization": f"Bearer {token}"}


def pcm_sine(seconds: float, rate: int = 16000, freq: float = 440.0) -> bytes:
    n = int(seconds * rate)
    return b"".join(struct.pack("<h", int(12000 * math.sin(2 * math.pi * freq * i / rate))) for i in range(n))
