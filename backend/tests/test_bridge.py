"""Phase 4: Claude Code tasks via the desktop bridge (ADR 0009). The bridge is played
by the test over HTTP; no Agent SDK, no network."""
from __future__ import annotations

import datetime as dt
from dataclasses import replace

from fastapi.testclient import TestClient
from sqlalchemy import select

from app.main import create_app
from app.models import Approval, AuditLog, Device, Task
from app.security import SCOPE_BRIDGE, issue_token
from conftest import pair


def bridge_auth(app) -> dict:
    with app.state.sessionmaker() as db:
        dev = Device(label="mac-bridge", model="bridge")
        db.add(dev)
        db.flush()
        raw = issue_token(db, dev, ttl_days=1, scopes=SCOPE_BRIDGE)
        db.commit()
    return {"Authorization": f"Bearer {raw}"}


def beat(client, b, projects=("sandbox",)):
    assert client.post("/v0/bridge/heartbeat", json={"projects": list(projects)}, headers=b).status_code == 200


def ask_code(client, auth, prompt="add a readme", key="code-key-0001", project=None):
    body = {"agent": "claude_code", "prompt": prompt}
    if project:
        body["project"] = project
    return client.post("/v0/tasks", json=body, headers={**auth, "Idempotency-Key": key})


def fast_app(settings, transcriber, **limits):
    s = replace(settings, limits=replace(settings.limits, long_poll_s=0.5, **limits))
    app = create_app(s, transcriber)
    client = TestClient(app)
    return app, client, {"Authorization": f"Bearer {pair(client, app)}"}, bridge_auth(app)


def test_mac_offline_rejected(settings, transcriber):
    app, client, auth, b = fast_app(settings, transcriber)
    assert ask_code(client, auth).status_code == 503


def test_full_flow_with_approval(settings, transcriber):
    app, client, auth, b = fast_app(settings, transcriber)
    beat(client, b)
    tid = ask_code(client, auth).json()["id"]
    claimed = client.post("/v0/bridge/claim", headers=b).json()
    assert claimed == {"id": tid, "agent": "claude_code", "prompt": "add a readme", "project": "sandbox", "allow": []}
    assert client.post(f"/v0/bridge/tasks/{tid}/progress", json={"step": "Editing README.md"}, headers=b).json()["status"] == "running"
    aid = client.post(f"/v0/bridge/tasks/{tid}/approvals",
                      json={"tool": "Bash", "title": "Run the tests", "detail": "pytest -q"}, headers=b).json()["id"]
    seen = client.get(f"/v0/tasks/{tid}", headers=auth).json()
    assert seen["status"] == "awaiting_approval" and seen["step"] == "Editing README.md"
    assert seen["approval"]["id"] == aid and seen["approval"]["title"] == "Run the tests"
    assert 120 < seen["approval"]["expires_in_s"] <= 300     # ADR 0027: five minutes to walk back
    assert client.get(f"/v0/bridge/approvals/{aid}", headers=b).json()["status"] == "pending"  # long-poll times out
    assert client.post(f"/v0/tasks/{tid}/approvals/{aid}", json={"decision": "allow"}, headers=auth).json()["status"] == "allowed"
    assert client.get(f"/v0/bridge/approvals/{aid}", headers=b).json()["status"] == "allowed"
    assert client.get(f"/v0/tasks/{tid}", headers=auth).json()["status"] == "running"
    client.post(f"/v0/bridge/tasks/{tid}/finish", headers=b, json={
        "ok": True, "summary": "Added README.md", "answer": "I added **README.md**.", "cost_usd": 0.12, "model": "claude-opus-5-5"})
    done = client.get(f"/v0/tasks/{tid}", headers=auth).json()
    assert done["status"] == "completed" and done["summary"] == "Added README.md" and done["cost_usd"] == 0.12
    client.post(f"/v0/tasks/{tid}/ack", headers=auth)
    with app.state.sessionmaker() as db:
        a = db.get(Approval, aid)
        assert a.title is None and a.detail is None and a.decided_by is not None
        actions = set(db.scalars(select(AuditLog.action)))
    assert {"task.claimed", "approval.requested", "approval.decided", "task.completed", "task.erased"} <= actions


def test_deny_and_conflicting_answer(settings, transcriber):
    app, client, auth, b = fast_app(settings, transcriber)
    beat(client, b)
    tid = ask_code(client, auth).json()["id"]
    client.post("/v0/bridge/claim", headers=b)
    aid = client.post(f"/v0/bridge/tasks/{tid}/approvals", json={"tool": "Bash", "title": "x"}, headers=b).json()["id"]
    assert client.post(f"/v0/tasks/{tid}/approvals/{aid}", json={"decision": "deny"}, headers=auth).json()["status"] == "denied"
    assert client.post(f"/v0/tasks/{tid}/approvals/{aid}", json={"decision": "deny"}, headers=auth).status_code == 200
    assert client.post(f"/v0/tasks/{tid}/approvals/{aid}", json={"decision": "allow"}, headers=auth).status_code == 409
    assert client.get(f"/v0/bridge/approvals/{aid}", headers=b).json()["status"] == "denied"


def test_unanswered_approval_expires_as_deny(settings, transcriber):
    app, client, auth, b = fast_app(settings, transcriber)
    beat(client, b)
    tid = ask_code(client, auth).json()["id"]
    client.post("/v0/bridge/claim", headers=b)
    aid = client.post(f"/v0/bridge/tasks/{tid}/approvals", json={"tool": "Bash", "title": "x"}, headers=b).json()["id"]
    with app.state.sessionmaker() as db:
        db.get(Approval, aid).expires_at = dt.datetime(2000, 1, 1)
        db.commit()
    assert client.get(f"/v0/bridge/approvals/{aid}", headers=b).json()["status"] == "expired"
    assert client.post(f"/v0/tasks/{tid}/approvals/{aid}", json={"decision": "allow"}, headers=auth).status_code == 409


def test_cancel_reaches_bridge_and_drops_result(settings, transcriber):
    app, client, auth, b = fast_app(settings, transcriber)
    beat(client, b)
    tid = ask_code(client, auth).json()["id"]
    client.post("/v0/bridge/claim", headers=b)
    aid = client.post(f"/v0/bridge/tasks/{tid}/approvals", json={"tool": "Bash", "title": "x"}, headers=b).json()["id"]
    client.post(f"/v0/tasks/{tid}/cancel", headers=auth)
    assert client.get(f"/v0/bridge/approvals/{aid}", headers=b).json()["status"] == "cancelled"
    assert client.post(f"/v0/bridge/tasks/{tid}/progress", json={"step": "x"}, headers=b).json()["status"] == "cancelled"
    client.post(f"/v0/bridge/tasks/{tid}/finish", json={"ok": True, "summary": "late"}, headers=b)
    assert client.get(f"/v0/tasks/{tid}", headers=auth).json()["status"] == "cancelled"


def test_scopes_are_separate(settings, transcriber):
    app, client, auth, b = fast_app(settings, transcriber)
    beat(client, b)
    assert client.post("/v0/bridge/claim", headers=auth).status_code == 403          # phone can't act as the Mac
    assert ask_code(client, b).status_code == 403                                    # the Mac can't ask
    tid = ask_code(client, auth).json()["id"]
    client.post("/v0/bridge/claim", headers=b)
    aid = client.post(f"/v0/bridge/tasks/{tid}/approvals", json={"tool": "Bash", "title": "x"}, headers=b).json()["id"]
    assert client.post(f"/v0/tasks/{tid}/approvals/{aid}", json={"decision": "allow"}, headers=b).status_code == 403  # can't approve itself
    other = {"Authorization": f"Bearer {pair(client, app, 'other')}"}
    assert client.post(f"/v0/tasks/{tid}/approvals/{aid}", json={"decision": "allow"}, headers=other).status_code == 404


def test_unknown_project_and_claude_tasks_not_claimable(settings, transcriber):
    app, client, auth, b = fast_app(settings, transcriber)
    beat(client, b)
    assert ask_code(client, auth, project="/etc").status_code == 422
    client.post("/v0/tasks", json={"agent": "claude", "prompt": "hi"}, headers={**auth, "Idempotency-Key": "chat-0001"})
    assert client.post("/v0/bridge/claim", headers=b).status_code == 204


def test_phone_sees_the_macs_folders_and_picks_one(settings, transcriber):
    """ADR 0027: "Claude Code in <folder>, …" needs the folder names on the phone."""
    app, client, auth, b = fast_app(settings, transcriber)
    assert client.get("/v0/tasks/projects", headers=auth).json() == {"online": False, "projects": []}
    assert client.get("/v0/tasks/projects").status_code == 401
    beat(client, b, projects=("sandbox", "web-app"))
    assert client.get("/v0/tasks/projects", headers=auth).json() == {"online": True, "projects": ["sandbox", "web-app"]}
    t = ask_code(client, auth, project="web-app").json()
    assert t["project"] == "web-app"
    assert ask_code(client, auth, key="code-key-0002").json()["project"] == "sandbox"   # the first is the default
    assert client.get("/v0/tasks/projects", headers=b).status_code == 403                 # not the Mac's token


def test_bridge_offline_after_silence(settings, transcriber):
    app, client, auth, b = fast_app(settings, transcriber, bridge_offline_after_s=60)
    beat(client, b)
    seen, names = app.state.bridge._seen[None]
    app.state.bridge._seen[None] = (seen - 61, names)
    assert ask_code(client, auth).status_code == 503


def test_ask_claude_goes_to_the_users_mac(settings, transcriber):
    """ADR 0010: with AGENTFLOW_AGENT=bridge the server never calls Claude itself."""
    app, client, auth, b = fast_app(replace(settings, agent="bridge"), transcriber)
    ask = lambda key: client.post("/v0/tasks", json={"agent": "claude", "prompt": "boil an egg?"},
                                  headers={**auth, "Idempotency-Key": key})
    assert ask("ask-key-0001").status_code == 503          # Mac offline
    beat(client, b)
    tid = ask("ask-key-0002").json()["id"]
    claimed = client.post("/v0/bridge/claim", headers=b).json()
    assert claimed == {"id": tid, "agent": "claude", "prompt": "boil an egg?", "project": None, "allow": []}
    client.post(f"/v0/bridge/tasks/{tid}/finish", headers=b, json={
        "ok": True, "summary": "6 minutes", "answer": "About **6 minutes**.", "model": "claude-opus-5-5"})
    done = client.get(f"/v0/tasks/{tid}", headers=auth).json()
    assert done["status"] == "completed" and done["answer"] == "About **6 minutes**."


def test_server_claude_tasks_not_claimable(settings, transcriber):
    app, client, auth, b = fast_app(settings, transcriber)     # agent=mock: server answers
    beat(client, b)
    r = client.post("/v0/tasks", json={"agent": "claude", "prompt": "hi"}, headers={**auth, "Idempotency-Key": "ask-key-0003"})
    assert r.status_code == 200
    assert client.post("/v0/bridge/claim", headers=b).status_code == 204


def test_dictate_goes_to_the_mac(settings, transcriber):
    """Phase 2 (ADR 0011): Type on Mac is handled by the bridge in every mode."""
    app, client, auth, b = fast_app(settings, transcriber)
    send = lambda key: client.post("/v0/tasks", json={"agent": "dictate", "prompt": "Hello there"},
                                   headers={**auth, "Idempotency-Key": key})
    assert send("dict-key-0001").status_code == 503
    beat(client, b)
    tid = send("dict-key-0002").json()["id"]
    assert client.post("/v0/bridge/claim", headers=b).json() == {
        "id": tid, "agent": "dictate", "prompt": "Hello there", "project": None, "allow": []}
    client.post(f"/v0/bridge/tasks/{tid}/finish", headers=b, json={"ok": True, "summary": "Typed on your Mac"})
    assert client.get(f"/v0/tasks/{tid}", headers=auth).json()["summary"] == "Typed on your Mac"


def test_old_tasks_fail_instead_of_running_late(settings, transcriber):
    """Review 2026-12-12, F5: a Mac waking up hours later must never run (or type) old requests."""
    app, client, auth, b = fast_app(settings, transcriber)
    beat(client, b)
    typed = client.post("/v0/tasks", json={"agent": "dictate", "prompt": "hi Sam"},
                        headers={**auth, "Idempotency-Key": "dict-key-0001"}).json()["id"]
    code = ask_code(client, auth).json()["id"]
    with app.state.sessionmaker() as db:     # the Mac went to sleep before picking them up
        for t in db.scalars(select(Task)):
            t.created_at -= dt.timedelta(hours=3)
        db.commit()
    assert client.post("/v0/bridge/claim", headers=b).status_code == 204       # nothing runs
    for tid in (typed, code):
        seen = client.get(f"/v0/tasks/{tid}", headers=auth).json()
        assert seen["status"] == "failed" and "didn't pick it up" in seen["error"]
    fresh = ask_code(client, auth, key="code-key-0002").json()["id"]           # new requests still work
    assert client.post("/v0/bridge/claim", headers=b).json()["id"] == fresh


def test_phone_learns_quickly_when_the_mac_never_claims(settings, transcriber):
    app, client, auth, b = fast_app(settings, transcriber)
    beat(client, b)
    tid = ask_code(client, auth).json()["id"]
    with app.state.sessionmaker() as db:
        db.get(Task, tid).created_at -= dt.timedelta(seconds=120)
        db.commit()
    seen = client.get(f"/v0/tasks/{tid}", headers=auth).json()
    assert seen["status"] == "failed" and seen["error"].startswith("Your Mac didn't pick it up")
