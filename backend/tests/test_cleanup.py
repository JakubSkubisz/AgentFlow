"""Phase 2 (ADR 0011): cleanup kept apart from the original, guarded, word list."""
from __future__ import annotations

from fastapi.testclient import TestClient

from app import cleanup
from app.cleanup import MockCleaner, guard
from app.main import create_app
from app.transcription import MockTranscriber
from conftest import pair, pcm_sine
from test_recordings import WAV_FMT, split, upload

SPOKEN = "um so uh can you ask agent flow to set a timer for 10 minutes"
TIDY = "Can you ask AgentFlow to set a timer for 10 minutes?"


def record(settings, fn=None, vocabulary=None):
    tr = MockTranscriber(SPOKEN)
    cl = MockCleaner(fn or (lambda t, v: TIDY))
    app = create_app(settings, tr, cleaner=cl)
    client = TestClient(app)
    auth = {"Authorization": f"Bearer {pair(client, app)}"}
    body = {**WAV_FMT, **({"vocabulary": vocabulary} if vocabulary is not None else {})}
    rid = client.post("/v0/recordings", json=body, headers={**auth, "Idempotency-Key": "key-clean-01"}).json()["id"]
    pcm = pcm_sine(1.0)
    chunks = split(pcm, 8192)
    upload(client, auth, rid, chunks)
    r = client.post(f"/v0/recordings/{rid}/complete", json={"chunk_count": len(chunks)}, headers=auth)
    assert r.status_code == 200, r.text
    return client, auth, rid, r.json(), tr, cl


def test_guard_allows_tidying_only():
    assert guard(SPOKEN, TIDY) is None
    assert guard(SPOKEN, "Can you ask AgentFlow to set a timer for 15 minutes?") == "numbers changed"
    assert guard(SPOKEN, "Sure! Your timer is set and I also booked a table for two people tonight at eight.") is not None
    assert guard("delete the old branch", "Keep the old branch.") == "words changed"
    assert guard("remind me to call mom", "Remind me to call.") == "words removed"
    assert guard("book a table", "Book a table for two tonight.") == "words added"
    assert guard("please please run the the tests", "Please run the tests.") is None
    assert guard("set a timer on my garmen watch", "Set a timer on my Garmin watch.") is None
    assert guard("what is uh the weather like today", "What is the weather like today?") is None
    assert guard("hello there", "") == "empty"


def test_original_kept_and_cleaned_separate(settings):
    client, auth, rid, j, tr, cl = record(settings, vocabulary=["AgentFlow", "Garmin"])
    assert j["transcript"] == SPOKEN and j["cleaned"] == TIDY and j["cleanup"] == "cleaned"
    assert tr.last_prompt == "Vocabulary: AgentFlow, Garmin"
    assert cl.calls == [(SPOKEN, ["AgentFlow", "Garmin"])]


def test_cleanup_that_changes_meaning_is_dropped(settings):
    client, auth, rid, j, *_ = record(settings, fn=lambda t, v: "Set a timer for 20 minutes.")
    assert j["transcript"] == SPOKEN and j["cleaned"] is None and j["cleanup"] == "rejected"


def test_cleanup_failure_never_fails_the_recording(settings):
    def boom(t, v):
        raise RuntimeError("provider down")
    client, auth, rid, j, *_ = record(settings, fn=boom)
    assert j["status"] == "completed" and j["transcript"] == SPOKEN and j["cleanup"] == "failed"


def test_ack_erases_cleaned_text_and_word_list(settings):
    client, auth, rid, j, *_ = record(settings, vocabulary=["AgentFlow"])
    client.post(f"/v0/recordings/{rid}/ack", headers=auth)
    with client.app.state.sessionmaker() as db:
        from app.models import Recording
        rec = db.get(Recording, rid)
        assert rec.transcript_raw is None and rec.cleaned_text is None and rec.vocabulary is None


def test_word_list_limits(settings, client, auth):
    too_many = {**WAV_FMT, "vocabulary": [f"w{i}" for i in range(51)]}
    assert client.post("/v0/recordings", json=too_many, headers={**auth, "Idempotency-Key": "key-vocab-1"}).status_code == 422
    too_long = {**WAV_FMT, "vocabulary": ["x" * 41]}
    assert client.post("/v0/recordings", json=too_long, headers={**auth, "Idempotency-Key": "key-vocab-2"}).status_code == 422


def test_no_cleaner_means_original_only():
    assert cleanup.run(None, SPOKEN, []).status == "unchanged"
