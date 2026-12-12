"""ADR 0019: Connect Notion. The server only does the OAuth steps; tokens go to the phone once."""
from __future__ import annotations

import json
from dataclasses import replace
from urllib.parse import parse_qs, urlparse

import httpx
import pytest
from fastapi.testclient import TestClient

from app.main import create_app
from app.mailer import MockMailer
from conftest import pair
from test_accounts import sign_in

CALLS: list = []


def notion(request: httpx.Request) -> httpx.Response:
    body = json.loads(request.content)
    CALLS.append((request.headers.get("authorization"), request.headers.get("notion-version"), body))
    if body.get("code") == "bad" or body.get("refresh_token") == "bad-refresh-token":
        return httpx.Response(400, json={"error": "invalid_grant"})
    return httpx.Response(200, json={"access_token": "ntn_access", "token_type": "bearer",
                                     "refresh_token": "ntn_refresh_2" if "refresh_token" in body else "ntn_refresh",
                                     "bot_id": "b1", "workspace_id": "w1", "workspace_name": "Pat's Notion",
                                     "workspace_icon": None, "owner": {"type": "user"}, "duplicated_template_id": None})


@pytest.fixture
def env(settings, transcriber):
    CALLS.clear()
    mailer = MockMailer()
    app = create_app(replace(settings, notion_client_id="cid", notion_client_secret="csecret"),
                     transcriber, mailer=mailer)
    app.state.notion_transport = httpx.MockTransport(notion)
    client = TestClient(app, base_url="https://af.example.ts.net")
    phone, _ = sign_in(client, mailer)
    return client, app, phone


def start(client, phone):
    r = client.post("/v0/integrations/notion/start", headers=phone)
    assert r.status_code == 200, r.text
    q = parse_qs(urlparse(r.json()["authorize_url"]).query)
    assert q["redirect_uri"] == ["https://af.example.ts.net/v0/integrations/notion/callback"]
    assert q["owner"] == ["user"] and q["client_id"] == ["cid"]
    return q["state"][0]


def back(client, **params):
    r = client.get("/v0/integrations/notion/callback", params=params, follow_redirects=False)
    assert r.status_code == 302
    u = urlparse(r.headers["location"])
    assert (u.scheme, u.netloc) == ("agentflow", "notion")
    return parse_qs(u.query)


def test_connect_hands_tokens_to_the_phone_once(env):
    client, app, phone = env
    state = start(client, phone)
    got = back(client, state=state, code="c0de")
    auth, version, body = CALLS[-1]
    assert auth.startswith("Basic ") and version == "2026-12-01"
    assert body == {"grant_type": "authorization_code", "code": "c0de",
                    "redirect_uri": "https://af.example.ts.net/v0/integrations/notion/callback"}
    h = got["handoff"][0]
    r = client.post("/v0/integrations/notion/claim", json={"handoff": h}, headers=phone)
    assert r.json()["access_token"] == "ntn_access" and r.json()["workspace_name"] == "Pat's Notion"
    assert client.post("/v0/integrations/notion/claim", json={"handoff": h}, headers=phone).status_code == 404
    # the state was single-use
    assert back(client, state=state, code="c0de") == {"error": ["expired"]}


def test_other_devices_cannot_claim_and_watch_tokens_cannot_start(env):
    client, app, phone = env
    got = back(client, state=start(client, phone), code="c0de")
    watch = {"Authorization": f"Bearer {pair(client, app)}"}
    assert client.post("/v0/integrations/notion/claim", json={"handoff": got["handoff"][0]}, headers=watch).status_code == 403
    assert client.post("/v0/integrations/notion/start", headers=watch).status_code == 403


def test_declined_unknown_and_failed(env):
    client, app, phone = env
    assert back(client, state="nope", code="x") == {"error": ["expired"]}
    assert back(client, state=start(client, phone), error="access_denied") == {"error": ["declined"]}
    assert back(client, state=start(client, phone), code="bad") == {"error": ["failed"]}


def test_refresh_and_limits(env):
    client, app, phone = env
    r = client.post("/v0/integrations/notion/refresh", json={"refresh_token": "ntn_refresh_1"}, headers=phone)
    assert r.json()["refresh_token"] == "ntn_refresh_2"
    assert CALLS[-1][2] == {"grant_type": "refresh_token", "refresh_token": "ntn_refresh_1"}
    assert client.post("/v0/integrations/notion/refresh", json={"refresh_token": "bad-refresh-token"},
                       headers=phone).status_code == 400
    for _ in range(5):
        start(client, phone)
    assert client.post("/v0/integrations/notion/start", headers=phone).status_code == 429


def test_off_without_keys(settings, transcriber):
    mailer = MockMailer()
    client = TestClient(create_app(settings, transcriber, mailer=mailer))
    phone, _ = sign_in(client, mailer)
    assert client.post("/v0/integrations/notion/start", headers=phone).status_code == 503


def test_secret_not_in_settings_repr(settings):
    assert "csecret" not in repr(replace(settings, notion_client_secret="csecret"))
