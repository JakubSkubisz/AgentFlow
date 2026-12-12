"""ADR 0022: AI apps add notes (opt-in, limited, delivered to the phone) and search by meaning."""
from __future__ import annotations

from dataclasses import replace

import pytest
from fastapi.testclient import TestClient

from app import search
from app.main import create_app
from app.mailer import MockMailer
from test_accounts import sign_in
from test_mcp import BASE, T1, T2, call, connect, put, sync

T3 = "33333333-2222-3333-4444-555555555555"


@pytest.fixture
def env(settings, transcriber):
    mailer = MockMailer()
    app = create_app(replace(settings, public_url=BASE, embeddings="mock"), transcriber, mailer=mailer)
    with TestClient(app, base_url=BASE) as client:
        phone, _ = sign_in(client, mailer)
        yield client, app, phone


def test_add_note_is_opt_in_and_reaches_the_phone(env):
    client, app, phone = env
    sync(client, phone)
    _, tok, _, _ = connect(client, app, phone)
    at = tok["access_token"]
    assert "hasn't allowed" in call(client, at, "add_thought", text="Remember the passport")
    assert client.put("/v0/sync/ai-notes", json={"on": True}, headers=phone).json() == {"ai_notes": True}
    out = call(client, at, "add_thought", text="Remember the passport")
    assert "Saved to AgentFlow" in out and "Claude" in out
    box = client.get("/v0/thoughts/inbox", headers=phone).json()["thoughts"]
    assert [t["text"] for t in box] == ["Remember the passport"] and box[0]["origin"] == "Claude"
    assert client.post("/v0/thoughts/inbox/ack", json={"ids": [box[0]["thought_id"]]}, headers=phone).json() == {"acked": 1}
    assert client.get("/v0/thoughts/inbox", headers=phone).json()["thoughts"] == []
    assert "added by Claude" in call(client, at, "recent_thoughts")
    # turning sync off also turns adding off, and deletes the note
    sync(client, phone, on=False)
    assert client.get("/v0/sync", headers=phone).json() == {"on": False, "count": 0, "ai_notes": False}
    assert client.put("/v0/sync/ai-notes", json={"on": True}, headers=phone).status_code == 409


def test_add_note_limits(env, monkeypatch):
    client, app, phone = env
    sync(client, phone)
    client.put("/v0/sync/ai-notes", json={"on": True}, headers=phone)
    _, tok, _, _ = connect(client, app, phone)
    at = tok["access_token"]
    assert "Too long" in call(client, at, "add_thought", text="x" * 4001)
    monkeypatch.setattr(search, "MAX_ADDS_PER_DAY", 2)
    call(client, at, "add_thought", text="one")
    call(client, at, "add_thought", text="two")
    assert "Limit reached" in call(client, at, "add_thought", text="three")


def test_search_by_meaning(env):
    client, app, phone = env
    sync(client, phone)
    put(client, phone, T1, "Tempo run felt easy at 5:10 pace")
    put(client, phone, T2, "Pick up eggs and oat milk")
    put(client, phone, T3, "Book the dentist for Friday")
    _, tok, _, _ = connect(client, app, phone)
    at = tok["access_token"]
    out = call(client, at, "search_thoughts", query="running")        # no shared word with T1
    lines = out.splitlines()[1:]
    assert lines[0].startswith(f"strong · - [{T1}]")                   # found by meaning, ranked first
    assert all(T1 in l or l.startswith("possible · ") for l in lines)
    out = call(client, at, "search_thoughts", query="groceries")
    assert out.splitlines()[1].startswith(f"strong · - [{T2}]")
    # an edited thought (answer arrived) is embedded again
    put(client, phone, T3, "Book the dentist for Friday", result="Booked for 9am at the doctor")
    assert T3 in call(client, at, "search_thoughts", query="doctor")


def test_search_falls_back_to_words_when_embeddings_fail(env, monkeypatch):
    client, app, phone = env
    sync(client, phone)
    put(client, phone, T1, "Tempo run felt easy")
    _, tok, _, _ = connect(client, app, phone)

    def boom(*a, **k):
        raise RuntimeError("down")
    monkeypatch.setattr("app.embeddings.MockEmbedder.embed", boom)
    out = call(client, tok["access_token"], "search_thoughts", query="tempo")
    assert T1 in out
    assert "No thoughts match" in call(client, tok["access_token"], "search_thoughts", query="running")
    assert "strong ·" not in out and "possible ·" not in out              # words only: no labels
