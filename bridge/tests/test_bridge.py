"""Bridge unit tests: fake server, fake Claude Code client. No network, no API cost."""
from __future__ import annotations

import asyncio
from pathlib import Path
from types import SimpleNamespace

import pytest
from claude_agent_sdk import AssistantMessage, PermissionResultAllow, PermissionResultDeny, ResultMessage, ToolUseBlock

from agentflow_bridge import config, fmt
from agentflow_bridge.credentials import NoCredentials, claude_env
from agentflow_bridge.runner import TaskRun


class FakeServer:
    def __init__(self, decisions=(), status="running", approval_ok=True):
        self.decisions = list(decisions)
        self.status_value = status
        self.approval_ok = approval_ok
        self.approvals, self.steps, self.finished = [], [], None

    async def request_approval(self, tid, tool, title, detail):
        if not self.approval_ok:
            return None
        self.approvals.append((tool, title, detail))
        return f"a{len(self.approvals)}"

    async def wait_approval(self, aid):
        return self.decisions.pop(0)

    async def progress(self, tid, step):
        self.steps.append(step)
        return self.status_value

    async def finish(self, tid, **body):
        self.finished = body


def result(subtype="success", text="I added README.md.\nSummary: Added a README", cost=0.12, api=None):
    return ResultMessage(subtype=subtype, duration_ms=1, duration_api_ms=1, is_error=subtype != "success",
                         num_turns=2, session_id="s", total_cost_usd=cost, result=text, api_error_status=api)


def fake_client(tool_calls=(), res=None):
    """Plays Claude Code: asks permission for each tool call, then returns `res`."""
    class C:
        def __init__(self, options):
            self.options = options
            self.interrupted = False

        async def __aenter__(self):
            return self

        async def __aexit__(self, *a):
            return False

        async def query(self, prompt):
            self.prompt = prompt

        async def interrupt(self):
            self.interrupted = True

        async def receive_response(self):
            for name, inp in tool_calls:
                yield AssistantMessage(content=[ToolUseBlock(id="t", name=name, input=inp)], model="m")
                decision = await self.options.can_use_tool(name, inp, None)
                if isinstance(decision, PermissionResultDeny) and decision.interrupt:
                    yield result("error_during_execution", text=None, cost=0.03)
                    return
            yield res or result()
    return C


@pytest.fixture
def cfg(tmp_path):
    (tmp_path / "sandbox").mkdir()
    (tmp_path / "t").write_text("tok")
    (tmp_path / "b.toml").write_text(f'server = "https://x.test"\ntoken_file = "{tmp_path}/t"\n'
                                     f'[projects]\nsandbox = "{tmp_path}/sandbox"\n')
    return config.load(tmp_path / "b.toml")


def run(cfg, server, client, task=None, env=lambda: {"ANTHROPIC_AUTH_TOKEN": "x"}):
    t = TaskRun(cfg, server, task or {"id": "task0001", "prompt": "add a readme", "project": "sandbox"},
                client_factory=client, env_factory=env)
    asyncio.run(t.run())
    return t


def test_success_without_approval(cfg):
    s = FakeServer()
    run(cfg, s, fake_client((), result()))
    assert s.finished["ok"] and s.finished["summary"] == "Added a README"
    assert s.finished["answer"] == "I added README.md." and s.finished["cost_usd"] == 0.12


def test_command_allowed_on_watch(cfg):
    s = FakeServer(decisions=["allowed"])
    run(cfg, s, fake_client([("Bash", {"command": "pytest -q", "description": "Run the tests"})]))
    assert s.approvals == [("Bash", "Run the tests", "pytest -q")]
    assert s.steps == ["Running: Run the tests"] and s.finished["ok"]


def test_command_denied_stops_task(cfg):
    s = FakeServer(decisions=["denied"])
    run(cfg, s, fake_client([("Bash", {"command": "make deploy", "description": "Deploy"})]))
    assert not s.finished["ok"] and "Deploy" in s.finished["error"]


def test_expired_is_a_denial(cfg):
    s = FakeServer(decisions=["expired"])
    run(cfg, s, fake_client([("Bash", {"command": "x"})]))
    assert not s.finished["ok"] and "denied" in s.finished["error"]


def test_cancel_from_watch(cfg):
    s = FakeServer(approval_ok=False)
    run(cfg, s, fake_client([("Bash", {"command": "x"})]))
    assert s.finished["error"] == "Cancelled."


def test_budget_cap_reported(cfg):
    s = FakeServer()
    run(cfg, s, fake_client((), result("error_max_budget_usd", text=None, cost=1.02)))
    assert s.finished["error"] == "Stopped at the $1 limit." and s.finished["cost_usd"] == 1.02


def test_no_credentials(cfg):
    s = FakeServer()
    def none():
        raise NoCredentials("x")
    run(cfg, s, fake_client(), env=none)
    assert s.finished == {"ok": False, "error": "Claude sign-in needed on the Mac."}


def test_unknown_folder(cfg):
    s = FakeServer()
    run(cfg, s, fake_client(), task={"id": "t2", "prompt": "x", "project": "../etc"})
    assert "isn't allowed" in s.finished["error"]


def test_options_keep_native_permissions(cfg):
    t = TaskRun(cfg, FakeServer(), {"id": "t", "prompt": "x", "project": "sandbox"})
    o = t.options(cfg.projects["sandbox"], {"ANTHROPIC_AUTH_TOKEN": "x"})
    assert o.permission_mode == "acceptEdits" and o.setting_sources == []
    assert o.max_budget_usd == 1.0 and o.cwd == str(cfg.projects["sandbox"])
    assert "Bash(sudo *)" in o.disallowed_tools and o.can_use_tool is not None


def test_config_rejects_home_and_http(tmp_path):
    (tmp_path / "b.toml").write_text(f'server = "https://x.test"\n[projects]\nall = "~"\n')
    with pytest.raises(ValueError):
        config.load(tmp_path / "b.toml")
    (tmp_path / "c.toml").write_text(f'server = "http://x.test"\n[projects]\na = "{tmp_path}"\n')
    with pytest.raises(ValueError):
        config.load(tmp_path / "c.toml")


def test_credentials_prefer_key_then_signin(monkeypatch):
    monkeypatch.setenv("ANTHROPIC_API_KEY", "sk-test")
    assert claude_env() == {"ANTHROPIC_API_KEY": "sk-test"}
    monkeypatch.delenv("ANTHROPIC_API_KEY")
    ok = lambda *a, **k: SimpleNamespace(returncode=0, stdout="sk-ant-oat01-abc\n")
    assert claude_env(run=ok) == {"ANTHROPIC_AUTH_TOKEN": "sk-ant-oat01-abc"}
    bad = lambda *a, **k: SimpleNamespace(returncode=1, stdout="")
    with pytest.raises(NoCredentials):
        claude_env(run=bad)


def test_fmt():
    assert fmt.approval_title("Bash", {"command": "npm test"}) == "npm test"
    assert fmt.approval_title("WebFetch", {"url": "https://example.com/a"}) == "Open example.com"
    assert fmt.progress_step("Edit", {"file_path": "/a/b/app.py"}) == "Editing app.py"
    assert fmt.split_summary("Did it.\n\n**Summary: Fixed the bug**") == ("Fixed the bug", "Did it.")
    assert fmt.split_summary("Fixed it. More text.") == ("Fixed it", "Fixed it. More text.")
