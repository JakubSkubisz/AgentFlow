"""Phase 3 agent tasks (ADR 0008). Agents here are mocks or a fake Anthropic client:
no test calls the real API."""
from __future__ import annotations

import datetime as dt
import json
from types import SimpleNamespace

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select

from app.agents import AgentError, watch_clip
from app.agents.claude import ClaudeAgent
from app.agents.mock import MockAgent
from app.api.tasks import purge_old_tasks
from app.main import create_app
from app.models import AuditLog, Task, Token
from conftest import pair


def ask(client, auth, prompt="what's the capital of france", key="task-key-0001"):
    return client.post("/v0/tasks", json={"agent": "claude", "prompt": prompt},
                       headers={**auth, "Idempotency-Key": key})


def settle(app, client, auth, tid):
    app.state.task_runner.drain()
    return client.get(f"/v0/tasks/{tid}", headers=auth).json()


def test_ask_completes_with_summary_and_answer(client, auth, app):
    r = ask(client, auth)
    assert r.status_code == 200, r.text
    assert r.json()["status"] in ("queued", "running", "completed")
    got = settle(app, client, auth, r.json()["id"])
    assert got["status"] == "completed" and got["is_mock"] is True
    assert got["summary"].startswith("[MOCK]") and "capital of france" in got["answer"]
    with app.state.sessionmaker() as db:
        actions = list(db.scalars(select(AuditLog.action)))
    assert "task.created" in actions and "task.completed" in actions


def test_idempotent_retry_runs_agent_once(settings, transcriber):
    agent = MockAgent()
    app = create_app(settings, transcriber, agent)
    client = TestClient(app)
    auth = {"Authorization": f"Bearer {pair(client, app)}"}
    a = ask(client, auth).json()
    b = ask(client, auth).json()
    app.state.task_runner.drain()
    assert a["id"] == b["id"] and len(agent.calls) == 1


def test_ack_erases_text(client, auth, app):
    tid = ask(client, auth).json()["id"]
    settle(app, client, auth, tid)
    r = client.post(f"/v0/tasks/{tid}/ack", headers=auth).json()
    assert r["erased"] is True and r["answer"] is None and r["summary"] is None and r["status"] == "completed"
    with app.state.sessionmaker() as db:
        t = db.get(Task, tid)
        assert t.prompt is None and t.answer is None
    again = ask(client, auth).json()     # a retry after erase must not re-run (or re-bill)
    assert again["id"] == tid and again["erased"] is True


def test_ack_before_finished_rejected(client, auth, app):
    with app.state.sessionmaker() as db:
        tok = db.scalars(select(Token)).first()
        db.add(Task(device_id=tok.device_id, idempotency_key="manual-0001", agent="claude",
                    status="running", prompt="x"))
        db.commit()
        tid = db.scalar(select(Task.id).where(Task.idempotency_key == "manual-0001"))
    assert client.post(f"/v0/tasks/{tid}/ack", headers=auth).status_code == 409


def test_failure_is_user_facing(settings, transcriber):
    app = create_app(settings, transcriber, MockAgent(fail_with="Claude is busy. Try again in a minute."))
    client = TestClient(app)
    auth = {"Authorization": f"Bearer {pair(client, app)}"}
    got = settle(app, client, auth, ask(client, auth).json()["id"])
    assert got["status"] == "failed" and got["error"] == "Claude is busy. Try again in a minute."


def test_cancel_drops_late_result(client, auth, app):
    with app.state.sessionmaker() as db:
        tok = db.scalars(select(Token)).first()
        t = Task(device_id=tok.device_id, idempotency_key="manual-0002", agent="claude",
                 status="queued", prompt="x")
        db.add(t)
        db.commit()
        tid = t.id
    assert client.post(f"/v0/tasks/{tid}/cancel", headers=auth).json()["status"] == "cancelled"
    app.state.task_runner._run(tid)   # a late worker must not overwrite the cancel
    assert client.get(f"/v0/tasks/{tid}", headers=auth).json()["status"] == "cancelled"


def test_other_device_cannot_read(client, auth, app):
    tid = ask(client, auth).json()["id"]
    other = {"Authorization": f"Bearer {pair(client, app, 'other')}"}
    assert client.get(f"/v0/tasks/{tid}", headers=other).status_code == 404
    assert client.post(f"/v0/tasks/{tid}/ack", headers=other).status_code == 404


def test_scope_required(client, auth, app):
    with app.state.sessionmaker() as db:
        for t in db.scalars(select(Token)):
            t.scopes = "audio:upload diagnostics"
        db.commit()
    assert ask(client, auth).status_code == 403


def test_limits(client, auth, app):
    assert ask(client, auth, prompt="x" * 4001).status_code == 413
    assert ask(client, auth, prompt="   ", key="task-key-0002").status_code == 422
    assert client.post("/v0/tasks", json={"agent": "shell", "prompt": "ls"},
                       headers={**auth, "Idempotency-Key": "task-key-0003"}).status_code == 422


def test_hourly_cap(settings, transcriber):
    from dataclasses import replace
    s = replace(settings, limits=replace(settings.limits, tasks_per_hour_per_device=2))
    app = create_app(s, transcriber)
    client = TestClient(app)
    auth = {"Authorization": f"Bearer {pair(client, app)}"}
    assert ask(client, auth, key="cap-00000001").status_code == 200
    assert ask(client, auth, key="cap-00000002").status_code == 200
    assert ask(client, auth, key="cap-00000003").status_code == 429


def test_restart_fails_orphaned_tasks(settings, transcriber, tmp_path):
    from dataclasses import replace
    s = replace(settings, database_url=f"sqlite:///{tmp_path}/t.db")
    app = create_app(s, transcriber)
    client = TestClient(app)
    auth = {"Authorization": f"Bearer {pair(client, app)}"}
    with app.state.sessionmaker() as db:
        tok = db.scalars(select(Token)).first()
        db.add(Task(device_id=tok.device_id, idempotency_key="orphan-0001", agent="claude",
                    status="running", prompt="x"))
        db.commit()
    app2 = create_app(s, transcriber)
    with app2.state.sessionmaker() as db:
        t = db.scalar(select(Task).where(Task.idempotency_key == "orphan-0001"))
        assert t.status == "failed" and "restarted" in t.error


def test_retention_erases_unacked(client, auth, app):
    tid = ask(client, auth).json()["id"]
    settle(app, client, auth, tid)
    with app.state.sessionmaker() as db:
        db.get(Task, tid).created_at -= dt.timedelta(hours=25)
        db.commit()
        assert purge_old_tasks(db, 24) == 1
        assert db.get(Task, tid).answer is None


def test_watch_clip():
    assert watch_clip("Paris.") == "Paris."
    long = "The capital of France is Paris, which has been the capital for centuries and is its largest city by far"
    out = watch_clip(long)
    assert len(out) <= 90 and out.endswith("…") and " " in out


# --- Claude provider, against a fake client (no network) ---

class FakeMessages:
    def __init__(self, resp=None, exc=None):
        self.resp, self.exc, self.kwargs = resp, exc, None

    def create(self, **kw):
        self.kwargs = kw
        if self.exc:
            raise self.exc
        return self.resp


def fake_client(resp=None, exc=None):
    m = FakeMessages(resp, exc)
    return SimpleNamespace(beta=SimpleNamespace(messages=m)), m


def text_resp(payload, stop="end_turn", extra_blocks=()):
    blocks = list(extra_blocks) + [SimpleNamespace(type="text", text=json.dumps(payload))]
    return SimpleNamespace(stop_reason=stop, content=blocks, model="claude-opus-5-5")


def test_claude_parses_structured_answer():
    client, m = fake_client(text_resp({"watch": "Paris.", "answer": "**Paris** is the capital of France."}))
    r = ClaudeAgent("claude-opus-5-5", "low", lambda: client).run("capital of france")
    assert r.summary == "Paris." and r.answer.startswith("**Paris**") and r.is_mock is False
    assert m.kwargs["model"] == "claude-opus-5-5"
    assert m.kwargs["output_config"]["effort"] == "low"
    assert m.kwargs["output_config"]["format"]["type"] == "json_schema"
    assert m.kwargs["fallbacks"] == "default"
    assert "thinking" not in m.kwargs   # Opus 5.5: thinking is always on; effort controls it


def test_claude_uses_text_after_fallback_switch():
    fb = SimpleNamespace(type="fallback")
    stale = SimpleNamespace(type="text", text='{"watch": "partial')
    client, _ = fake_client(text_resp({"watch": "OK.", "answer": "Fine."}, extra_blocks=(stale, fb)))
    assert ClaudeAgent("claude-opus-5-5", "low", lambda: client).run("x").summary == "OK."


@pytest.mark.parametrize("stop,msg", [("refusal", "declined"), ("max_tokens", "too long")])
def test_claude_stop_reasons(stop, msg):
    client, _ = fake_client(text_resp({"watch": "", "answer": ""}, stop=stop))
    with pytest.raises(AgentError) as e:
        ClaudeAgent("claude-opus-5-5", "low", lambda: client).run("x")
    assert msg in e.value.public


def test_claude_missing_credential_is_clear():
    def no_cred():
        raise TypeError("Could not resolve authentication method")
    with pytest.raises(AgentError) as e:
        ClaudeAgent("claude-opus-5-5", "low", no_cred).run("x")
    assert "sign-in" in e.value.public


def test_claude_unparseable_output():
    client, _ = fake_client(SimpleNamespace(stop_reason="end_turn", model="m",
                                            content=[SimpleNamespace(type="text", text="not json")]))
    with pytest.raises(AgentError):
        ClaudeAgent("claude-opus-5-5", "low", lambda: client).run("x")
