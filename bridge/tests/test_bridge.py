"""Bridge tests: fake server, fake `claude` executable that calls the real hook script.
No network, no Claude usage."""
from __future__ import annotations

import asyncio
import io
import json
import os
import sys
from pathlib import Path

import pytest

from agentflow_bridge import claude_cli, config, fmt, hook
from agentflow_bridge.runner import DENY_RULES, TaskRun

FAKE = Path(__file__).with_name("fake_claude.py")
BASH = {"command": "python3 -c 'print(2+2)'", "description": "Print 2+2"}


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


@pytest.fixture
def cfg(tmp_path):
    (tmp_path / "sandbox").mkdir()
    (tmp_path / "t").write_text("tok")
    exe = tmp_path / "claude"
    exe.write_text(f'#!/bin/sh\nexec "{sys.executable}" "{FAKE}" "$@"\n')
    exe.chmod(0o755)
    (tmp_path / "b.toml").write_text(f'server = "https://x.test"\ntoken_file = "{tmp_path}/t"\n'
                                     f'claude_path = "{exe}"\n[projects]\nsandbox = "{tmp_path}/sandbox"\n')
    return config.load(tmp_path / "b.toml")


def run(cfg, server, monkeypatch, tmp_path, scenario=None, task=None):
    monkeypatch.setenv("FAKE_SCENARIO", json.dumps(scenario or {}))
    monkeypatch.setenv("FAKE_RECORD", str(tmp_path / "record.json"))
    t = TaskRun(cfg, server, task or {"id": "task0001", "prompt": "add a readme", "project": "sandbox"})
    asyncio.run(t.run())
    return t


def recorded(tmp_path):
    return json.loads((tmp_path / "record.json").read_text())


def test_success_runs_users_claude_with_native_permissions(cfg, monkeypatch, tmp_path):
    s = FakeServer()
    run(cfg, s, monkeypatch, tmp_path, {"calls": [{"tool": "Write", "input": {"file_path": "/x/README.md"}}]})
    assert s.finished["ok"] and s.finished["summary"] == "Added a README"
    assert s.finished["model"] == "claude-test" and s.finished["cost_usd"] == 0.12
    assert s.steps == ["Editing README.md"] and s.approvals == []
    rec = recorded(tmp_path)
    a = rec["args"]
    assert rec["prompt"] == "add a readme"                      # via stdin, never argv
    assert a[a.index("--permission-mode") + 1] == "acceptEdits"
    assert "--restricted" in a and "--strict-mcp-config" in a and "--no-session-persistence" in a
    assert "--dangerously-skip-permissions" not in a and "bypassPermissions" not in a
    assert "--model" not in a                                    # the user's own default
    assert a[a.index("--max-budget-usd") + 1] == "1"
    assert json.loads(a[a.index("--settings") + 1])["permissions"]["deny"] == DENY_RULES


def test_command_allowed_on_watch(cfg, monkeypatch, tmp_path):
    s = FakeServer(decisions=["allowed"])
    run(cfg, s, monkeypatch, tmp_path, {"calls": [{"tool": "Bash", "input": BASH, "ask": True}]})
    assert s.approvals == [("Bash", "Run: " + BASH["command"], BASH["command"])]   # the command, not the description
    assert s.finished["ok"]


def test_command_denied_stops_task(cfg, monkeypatch, tmp_path):
    s = FakeServer(decisions=["denied"])
    run(cfg, s, monkeypatch, tmp_path, {"calls": [{"tool": "Bash", "input": BASH, "ask": True}]})
    assert s.finished == {"ok": False, "error": "Stopped: you denied “Run: python3 -c 'print(2+2)'”", "cost_usd": 0.03,
                          "model": "claude-test"}


def test_no_answer_is_a_denial(cfg, monkeypatch, tmp_path):
    s = FakeServer(decisions=["expired"])
    run(cfg, s, monkeypatch, tmp_path, {"calls": [{"tool": "Bash", "input": BASH, "ask": True}]})
    assert s.finished["error"].startswith("Stopped: you denied")


def test_cancel_while_waiting_for_approval(cfg, monkeypatch, tmp_path):
    s = FakeServer(decisions=["cancelled"])
    run(cfg, s, monkeypatch, tmp_path, {"calls": [{"tool": "Bash", "input": BASH, "ask": True}]})
    assert s.finished["error"] == "Cancelled."


def test_cancel_stops_claude_code(cfg, monkeypatch, tmp_path):
    s = FakeServer(status="cancelled")
    run(cfg, s, monkeypatch, tmp_path, {"calls": [{"tool": "Read", "input": {"file_path": "a"}, "sleep": 20}]})
    assert s.finished["error"] == "Cancelled."


def test_timeout_stops_claude_code(cfg, monkeypatch, tmp_path):
    cfg.task_timeout_s = 1
    s = FakeServer()
    run(cfg, s, monkeypatch, tmp_path, {"calls": [{"tool": "Read", "input": {"file_path": "a"}, "sleep": 20}]})
    assert s.finished["error"] == "Took too long. Stopped."


def test_budget_cap_reported(cfg, monkeypatch, tmp_path):
    s = FakeServer()
    run(cfg, s, monkeypatch, tmp_path,
        {"result": {"subtype": "error_max_budget_usd", "is_error": True, "total_cost_usd": 1.01}})
    assert s.finished["error"] == "Stopped at the $1 limit."


def test_not_signed_in(cfg, monkeypatch, tmp_path):
    s = FakeServer()
    run(cfg, s, monkeypatch, tmp_path,
        {"result": {"subtype": "success", "is_error": True, "result": "Not logged in · Please run /login"}})
    assert s.finished["error"] == "Claude Code isn't signed in on the Mac."


def test_claude_not_installed(cfg, monkeypatch, tmp_path):
    cfg.claude_path = str(tmp_path / "nope")
    s = FakeServer()
    run(cfg, s, monkeypatch, tmp_path)
    assert s.finished["error"] == "Claude Code isn't installed on the Mac."


def test_unknown_folder(cfg, monkeypatch, tmp_path):
    s = FakeServer()
    run(cfg, s, monkeypatch, tmp_path, task={"id": "t2", "prompt": "x", "project": "home"})
    assert s.finished["error"] == "That folder isn't allowed on the Mac."


def test_ask_claude_on_users_plan(cfg, monkeypatch, tmp_path):
    """ADR 0010: quick questions run in the user's Claude Code with no tools and no folder."""
    s = FakeServer()
    run(cfg, s, monkeypatch, tmp_path,
        {"result": {"subtype": "success", "is_error": False, "total_cost_usd": 0.016, "result": "{}",
                    "structured_output": {"watch": "6 minutes, then ice water.", "answer": "About **6 minutes**."}}},
        task={"id": "ask00001", "agent": "claude", "prompt": "boil an egg?", "project": None})
    assert s.finished == {"ok": True, "summary": "6 minutes, then ice water.", "answer": "About **6 minutes**.",
                          "cost_usd": 0.016, "model": "claude-test"}
    rec = recorded(tmp_path)
    a = rec["args"]
    assert rec["prompt"] == "boil an egg?"
    assert a[a.index("--tools") + 1] == "" and "--restricted" in a and "--settings" not in a
    assert "--json-schema" in a and a[a.index("--max-budget-usd") + 1] == "0.25"


def test_hook_fails_closed(monkeypatch, capsys):
    monkeypatch.setattr(sys, "stdin", io.StringIO(json.dumps({"tool_name": "Bash", "tool_input": BASH})))
    hook.main(["hook.py", "/nonexistent/socket"])
    d = json.loads(capsys.readouterr().out)["hookSpecificOutput"]
    assert d["hookEventName"] == "PermissionRequest"
    assert d["decision"]["behavior"] == "deny" and d["decision"]["interrupt"] is True


def test_find_claude(tmp_path, monkeypatch):
    exe = tmp_path / "claude"
    exe.write_text("#!/bin/sh\n")
    exe.chmod(0o755)
    assert claude_cli.find(str(exe)) == exe
    assert claude_cli.find(str(tmp_path / "missing")) is None
    monkeypatch.setenv("PATH", str(tmp_path))
    assert claude_cli.find() == exe


def test_config_rejects_home_and_http(tmp_path):
    (tmp_path / "b.toml").write_text('server = "https://x.test"\n[projects]\nall = "~"\n')
    with pytest.raises(ValueError):
        config.load(tmp_path / "b.toml")
    (tmp_path / "c.toml").write_text(f'server = "http://x.test"\n[projects]\na = "{tmp_path}"\n')
    with pytest.raises(ValueError):
        config.load(tmp_path / "c.toml")


def test_fmt():
    assert fmt.approval_title("Bash", {"command": "npm test", "description": "Run the tests"}) == "Run: npm test"
    long = "pytest -q " + "x" * 400 + " ; rm -rf ~/Documents"
    assert fmt.approval_detail("Bash", {"command": long}).endswith("rm -rf ~/Documents")   # risk sees it all
    shown = fmt.approval_title("Bash", {"command": long})
    assert len(shown) <= fmt.WATCH_CHARS and shown.endswith("rm -rf ~/Documents")   # the end always reaches the watch
    import os
    assert fmt.approval_title("Edit", {"file_path": os.path.expanduser("~/.zshrc")}) == "Edit ~/.zshrc"
    assert fmt.approval_title("WebFetch", {"url": "https://example.com/a"}) == "Open example.com"
    assert fmt.progress_step("Edit", {"file_path": "/a/b/app.py"}) == "Editing app.py"
    assert fmt.split_summary("Did it.\n\n**Summary: Fixed the bug**") == ("Fixed the bug", "Did it.")
    assert fmt.split_summary("Fixed it. More text.") == ("Fixed it", "Fixed it. More text.")


@pytest.mark.parametrize("how,summary", [("typed", "Typed on your Mac"), ("copied", "Copied on Mac. Press ⌘V")])
def test_dictate_types_at_cursor(cfg, how, summary):
    got = []
    async def typer(text):
        got.append(text)
        return how
    s = FakeServer()
    asyncio.run(TaskRun(cfg, s, {"id": "dict0001", "agent": "dictate", "prompt": "Hello there"}, typer=typer).run())
    assert got == ["Hello there"] and s.finished["ok"] and s.finished["summary"] == summary


def test_dictate_can_be_turned_off(cfg):
    cfg.dictation = False
    s = FakeServer()
    asyncio.run(TaskRun(cfg, s, {"id": "dict0002", "agent": "dictate", "prompt": "x"}).run())
    assert s.finished["error"] == "Typing on this Mac is turned off."


def test_dictation_is_one_line():
    from agentflow_bridge.dictate import one_line
    assert one_line("rm -rf build\nls\n") == "rm -rf build ls"


# ---- Phase 5 (ADR 0012) ----

def test_always_allow_rules_reach_claude_code_and_unsafe_ones_are_dropped(cfg):
    t = TaskRun(cfg, FakeServer(), {"id": "t5", "prompt": "x", "project": "sandbox",
                                    "allow": ["Bash(pytest -q)", "Bash(rm -rf *)", "Bash(a; b)", "Read(**)", 7]})
    settings = json.loads(t.args("/tmp/s")[t.args("/tmp/s").index("--settings") + 1])
    assert settings["permissions"]["allow"] == ["Bash(pytest -q)"]
    assert settings["permissions"]["deny"]          # deny rules still there, and win


def test_blocked_risky_command_stops_the_task(cfg):
    s = FakeServer(decisions=["blocked"])
    reply = asyncio.run(TaskRun(cfg, s, {"id": "t6", "prompt": "x", "project": "sandbox"})
                        .decide("Bash", {"command": "rm -rf build"}))
    assert reply["behavior"] == "deny" and "block risky" in reply["message"]


def test_pair_mac_writes_a_private_token(tmp_path):
    import httpx
    from agentflow_bridge import pairing
    calls = []

    def handler(req):
        calls.append(req.url.path)
        if req.url.path == "/v0/pairing/start":
            assert json.loads(req.content)["kind"] == "mac"
            return httpx.Response(200, json={"pairing_id": "p" * 32, "code": "123456",
                                             "claim_secret": "s" * 20, "expires_in_s": 300})
        n = calls.count("/v0/pairing/claim")
        return httpx.Response(200, json={"status": "pending"} if n < 2 else
                              {"status": "paired", "device_id": "d", "token": "secret-token", "token_ttl_days": 90})

    out = []
    c = httpx.Client(base_url="https://x.test", transport=httpx.MockTransport(handler))
    f = tmp_path / "dir" / "bridge-token"
    assert pairing.pair("https://x.test", f, out=out.append, sleep=lambda s: None, client=c)
    assert f.read_text() == "secret-token\n" and (f.stat().st_mode & 0o777) == 0o600
    assert "123456" in out[0] and "secret-token" not in " ".join(out)


def test_old_token_is_rotated(tmp_path):
    import logging, os
    from agentflow_bridge import pairing
    f = tmp_path / "t"
    f.write_text("old\n")
    os.utime(f, (0, 0))

    class S:
        token = None
        async def rotate(self): return "new"
        def use_token(self, t): self.token = t

    s = S()
    asyncio.run(pairing.rotate_if_old(s, f, logging.getLogger("t")))
    assert f.read_text() == "new\n" and s.token == "new"
    asyncio.run(pairing.rotate_if_old(s, f, logging.getLogger("t")))   # fresh now: no second rotation


def test_file_commands_that_acceptedits_would_skip_still_ask(cfg):
    """acceptEdits auto-approves rm/mv/cp/... in the folder; ask rules route them to the watch."""
    t = TaskRun(cfg, FakeServer(), {"id": "t7", "prompt": "x", "project": "sandbox"})
    a = t.args("/tmp/s")
    ask = json.loads(a[a.index("--settings") + 1])["permissions"]["ask"]
    for rule in ["Bash(rm *)", "Bash(mv *)", "Bash(cp *)", "Bash(rmdir *)", "Bash(sed *)"]:
        assert rule in ask


def test_installer_config_keeps_settings_and_refuses_home(tmp_path, monkeypatch):
    import pytest
    from agentflow_bridge import config, setup
    a, b = tmp_path / "My App", tmp_path / "other" / "my-app"
    a.mkdir(); b.mkdir(parents=True)
    cfg = tmp_path / "bridge.toml"
    cfg.write_text('server = "https://old.example"\nmax_budget_usd = 2.5\nmodel = "x"\n[projects]\nold = "%s"\n' % a)
    names = setup.write_config(cfg, "https://new.example", [a, b, a], "/opt/claude")
    assert list(names) == ["old", "my-app"]          # a kept its name; duplicates dropped
    c = config.load(cfg)
    assert c.server == "https://new.example" and c.max_budget_usd == 2.5 and c.model == "x"
    assert c.claude_path == "/opt/claude" and set(c.projects) == {"old", "my-app"}
    assert (tmp_path / "bridge.toml.bak").read_text().startswith('server = "https://old.example"')
    assert list(setup.write_config(cfg, "https://new.example", [])) == ["old", "my-app"]   # keep folders
    setup.write_config(cfg, "https://new.example", [], overrides={"dictation": False})
    assert config.load(cfg).dictation is False and config.load(cfg).max_budget_usd == 2.5
    monkeypatch.setenv("HOME", str(tmp_path))
    with pytest.raises(ValueError):
        setup.write_config(cfg, "https://new.example", [tmp_path])
    with pytest.raises(ValueError):
        setup.write_config(cfg, "http://insecure.example", [a])


def test_pair_reports_the_code_to_the_installer(tmp_path):
    import httpx
    from agentflow_bridge import pairing

    def handler(req):
        if req.url.path == "/v0/pairing/start":
            return httpx.Response(200, json={"pairing_id": "p" * 32, "code": "654321",
                                             "claim_secret": "s" * 20, "expires_in_s": 300})
        return httpx.Response(200, json={"status": "paired", "token": "tok"})
    seen = []
    ok = pairing.pair("https://x", tmp_path / "t", out=lambda *_: None, sleep=lambda _: None,
                      client=httpx.Client(base_url="https://x", transport=httpx.MockTransport(handler)),
                      on_code=seen.append)
    assert ok and seen == ["654321"]


def test_status_file_for_the_menu_bar_app(tmp_path, monkeypatch):
    import json, os, stat
    from agentflow_bridge import status
    monkeypatch.setattr(status, "PATH", tmp_path / "status.json")
    status.update(server="ok", folders=["sandbox"])
    status.task_started({"id": "abcdef1234567890", "agent": "claude_code", "project": "sandbox"})
    status.step("Running: ls")
    status.approval("Run rm notes.txt")
    s = json.loads((tmp_path / "status.json").read_text())
    assert s["task"]["agent"] == "Claude Code" and s["task"]["step"] == "Running: ls"
    assert s["task"]["approval"] == "Run rm notes.txt" and s["server"] == "ok"
    assert stat.S_IMODE(os.stat(tmp_path / "status.json").st_mode) == 0o600
    status.task_finished(True, "Deleted notes.txt")
    s = json.loads((tmp_path / "status.json").read_text())
    assert s["task"] is None and s["last_task"]["ok"] and s["last_task"]["project"] == "sandbox"


def test_type_on_mac_asks_the_menu_bar_app_to_paste(tmp_path, monkeypatch):
    import asyncio
    from agentflow_bridge import dictate
    monkeypatch.setattr(dictate, "APP_DIR", tmp_path)
    monkeypatch.setenv("AGENTFLOW_PARENT_PID", "1")
    calls = []

    async def fake_run(*cmd, stdin=None):
        calls.append(cmd[0])
        return 0
    monkeypatch.setattr(dictate, "_run", fake_run)

    async def app(answer):
        for _ in range(20):
            await asyncio.sleep(0.05)
            req = tmp_path / "paste-request"
            if req.exists():
                nonce = req.read_text(); req.unlink()
                (tmp_path / "paste-result").write_text(f"{nonce} {answer}")
                return

    async def go(answer):
        return (await asyncio.gather(dictate.type_at_cursor("hi  there"), app(answer)))[0]
    assert asyncio.run(go("typed")) == "typed" and calls == ["pbcopy"]
    assert asyncio.run(go("denied")) == "copied" and "osascript" not in calls
    monkeypatch.delenv("AGENTFLOW_PARENT_PID")
    assert asyncio.run(dictate.type_at_cursor("x")) == "typed" and calls[-1] == "osascript"
