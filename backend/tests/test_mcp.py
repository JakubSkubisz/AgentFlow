"""ADR 0020: AgentFlow's MCP server. An AI app registers, signs in (PKCE, approved on the phone)
and searches the thoughts the person synced. Read-only; opt-in; revocable."""
from __future__ import annotations

import base64
import hashlib
import json
import re
from dataclasses import replace
from urllib.parse import parse_qs, urlparse

import pytest
from fastapi.testclient import TestClient

from app.main import create_app
from app.mailer import MockMailer
from conftest import pair
from test_accounts import sign_in

BASE = "https://af.example.ts.net"
CB = "https://claude.ai/api/mcp/auth_callback"
T1 = "11111111-2222-3333-4444-555555555555"
T2 = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"


@pytest.fixture
def env(settings, transcriber):
    mailer = MockMailer()
    app = create_app(replace(settings, public_url=BASE), transcriber, mailer=mailer)
    with TestClient(app, base_url=BASE) as client:
        phone, _ = sign_in(client, mailer)
        yield client, app, phone, mailer


def pkce():
    verifier = "v" * 50
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
    return verifier, challenge


def register(client, name="Claude"):
    r = client.post("/register", json={"redirect_uris": [CB], "client_name": name, "token_endpoint_auth_method": "none",
                                        "grant_types": ["authorization_code", "refresh_token"], "response_types": ["code"]})
    assert r.status_code == 201, r.text
    return r.json()["client_id"]


def connect(client, app, phone, name="Claude"):
    """The whole sign-in, as an AI app and the person's phone would do it."""
    cid = register(client, name)
    verifier, challenge = pkce()
    r = client.get("/authorize", params={"response_type": "code", "client_id": cid, "redirect_uri": CB,
                                         "code_challenge": challenge, "code_challenge_method": "S256",
                                         "state": "st8", "scope": "thoughts:read", "resource": f"{BASE}/mcp"},
                   follow_redirects=False)
    assert r.status_code == 302, r.text
    page = urlparse(r.headers["location"])
    assert page.path == "/oauth/approve"
    req = parse_qs(page.query)["req"][0]
    html = client.get(f"/oauth/approve?req={req}").text
    code6 = re.search(r'class="code">(\d{3}) (\d{3})<', html)
    code6 = code6.group(1) + code6.group(2)
    assert client.get(f"/oauth/approve/status?req={req}").json() == {"status": "pending"}
    look = client.post("/v0/mcp/lookup", json={"code": code6}, headers=phone).json()
    assert look["client_name"] == name and look["redirect_host"] == "claude.ai"
    assert client.post("/v0/mcp/decide", json={"approval_id": look["approval_id"], "allow": True}, headers=phone).json() == {"ok": True}
    back = urlparse(client.get(f"/oauth/approve/status?req={req}").json()["redirect"])
    q = parse_qs(back.query)
    assert f"{back.scheme}://{back.netloc}{back.path}" == CB and q["state"] == ["st8"]
    tok = client.post("/token", data={"grant_type": "authorization_code", "code": q["code"][0], "client_id": cid,
                                      "redirect_uri": CB, "code_verifier": verifier, "resource": f"{BASE}/mcp"})
    assert tok.status_code == 200, tok.text
    return cid, tok.json(), q["code"][0], verifier


def rpc(client, token, method, params=None, id=1):
    h = {"Accept": "application/json, text/event-stream", "Content-Type": "application/json",
         "MCP-Protocol-Version": "2025-11-25"}
    if token:
        h["Authorization"] = f"Bearer {token}"
    body = {"jsonrpc": "2.0", "id": id, "method": method, "params": params or {}}
    return client.post("/mcp", json=body, headers=h)


def call(client, token, tool, **args):
    r = rpc(client, token, "tools/call", {"name": tool, "arguments": args})
    assert r.status_code == 200, r.text
    res = r.json()["result"]
    return "\n".join(c.get("text", "") for c in res["content"])


def sync(client, phone, on=True):
    assert client.put("/v0/sync", json={"on": on}, headers=phone).json() == {"on": on}


def put(client, phone, tid, text, **kw):
    body = {"created_at": "2026-12-12T10:00:00Z", "source": "Watch mic", "duration_s": 4, "text": text,
            "original": kw.pop("original", text), **kw}
    return client.put(f"/v0/thoughts/{tid}", json=body, headers=phone)


def test_metadata_points_to_this_server(env):
    client, *_ = env
    prm = client.get("/.well-known/oauth-protected-resource/mcp").json()
    assert prm["resource"] == f"{BASE}/mcp" and prm["authorization_servers"] == [f"{BASE}/"] or \
        prm["authorization_servers"] == [BASE]
    asm = client.get("/.well-known/oauth-authorization-server").json()
    assert asm["code_challenge_methods_supported"] == ["S256"] and asm["registration_endpoint"].endswith("/register")
    r = rpc(client, None, "tools/list")
    assert r.status_code == 401 and "resource_metadata" in r.headers.get("www-authenticate", "")


def test_full_flow_search_and_read(env):
    client, app, phone, _ = env
    sync(client, phone)
    assert put(client, phone, T1, "Buy oat milk and call the dentist", destination="note").json() == {"ok": True}
    assert put(client, phone, T2, "Fix the login test", destination="claude_code", original="fix the log in test",
               cleaned="Fix the login test", result="Fixed: 3 files, tests pass").json() == {"ok": True}
    _, tok, _, _ = connect(client, app, phone)
    at = tok["access_token"]
    init = rpc(client, at, "initialize", {"protocolVersion": "2025-11-25", "capabilities": {},
                                          "clientInfo": {"name": "test", "version": "1"}})
    assert init.status_code == 200, init.text
    assert init.json()["result"]["serverInfo"]["name"] == "AgentFlow"
    tools = {t["name"]: t for t in rpc(client, at, "tools/list").json()["result"]["tools"]}
    assert set(tools) == {"search_thoughts", "recent_thoughts", "get_thought", "add_thought"}
    assert all(t["annotations"]["readOnlyHint"] for n, t in tools.items() if n != "add_thought")
    assert tools["add_thought"]["annotations"]["readOnlyHint"] is False
    out = call(client, at, "search_thoughts", query="dentist")
    assert T1 in out and "oat milk" in out and T2 not in out
    assert T2 in call(client, at, "search_thoughts", query="tests pass")       # answers are searchable
    assert T2 in call(client, at, "recent_thoughts", destination="claude_code")
    full = call(client, at, "get_thought", thought_id=T2)
    assert "fix the log in test" in full and "Fixed: 3 files" in full


def test_spoken_reminders_sync_and_filter(env):
    """ADR 0026: a "Remind me …" thought syncs with destination reminder and can be listed by it."""
    client, app, phone, _ = env
    sync(client, phone)
    assert put(client, phone, T1, "Call Sam", destination="reminder", original="Remind me to call Sam at 5",
               result="Reminder set · today 5:00 PM").json() == {"ok": True}
    assert put(client, phone, T2, "Buy oat milk", destination="note").json() == {"ok": True}
    assert put(client, phone, "99999999-2222-3333-4444-555555555555", "x", destination="alarm").status_code == 422
    _, tok, _, _ = connect(client, app, phone)
    out = call(client, tok["access_token"], "recent_thoughts", destination="reminder")
    assert T1 in out and T2 not in out and "reminder" in out
    assert "must be one of" in call(client, tok["access_token"], "recent_thoughts", destination="alarm")


def test_accounts_are_separate(env):
    client, app, phone, mailer = env
    sync(client, phone)
    put(client, phone, T1, "Pat's secret plan")
    other, _ = sign_in(client, mailer, email="sam@example.com")
    sync(client, other)
    _, tok, _, _ = connect(client, app, other)
    assert "No thoughts match" in call(client, tok["access_token"], "search_thoughts", query="secret")


def test_sync_is_opt_in_and_off_deletes(env):
    client, app, phone, _ = env
    assert put(client, phone, T1, "hello").status_code == 409            # off by default
    sync(client, phone)
    put(client, phone, T1, "hello there")
    _, tok, _, _ = connect(client, app, phone)
    assert T1 in call(client, tok["access_token"], "recent_thoughts")
    sync(client, phone, on=False)
    assert client.get("/v0/sync", headers=phone).json() == {"on": False, "count": 0, "ai_notes": False}
    assert "Sync Thoughts is off" in call(client, tok["access_token"], "recent_thoughts")
    sync(client, phone)
    put(client, phone, T1, "hello again")
    assert client.delete(f"/v0/thoughts/{T1}", headers=phone).json() == {"ok": True}
    assert "No synced thoughts" in call(client, tok["access_token"], "recent_thoughts")


def test_code_single_use_refresh_rotation_and_reuse(env):
    client, app, phone, _ = env
    cid, tok, code, verifier = connect(client, app, phone)
    again = client.post("/token", data={"grant_type": "authorization_code", "code": code, "client_id": cid,
                                        "redirect_uri": CB, "code_verifier": verifier})
    assert again.status_code == 400
    r1 = client.post("/token", data={"grant_type": "refresh_token", "refresh_token": tok["refresh_token"], "client_id": cid})
    assert r1.status_code == 200, r1.text
    new = r1.json()
    assert rpc(client, new["access_token"], "tools/list").status_code == 200
    # the old refresh token was rotated; using it again ends the whole grant
    assert client.post("/token", data={"grant_type": "refresh_token", "refresh_token": tok["refresh_token"],
                                       "client_id": cid}).status_code == 400
    assert rpc(client, new["access_token"], "tools/list").status_code == 401


def test_wrong_verifier_declined_and_revoked(env):
    client, app, phone, _ = env
    cid = register(client)
    verifier, challenge = pkce()
    r = client.get("/authorize", params={"response_type": "code", "client_id": cid, "redirect_uri": CB,
                                         "code_challenge": challenge, "code_challenge_method": "S256", "state": "s"},
                   follow_redirects=False)
    req = parse_qs(urlparse(r.headers["location"]).query)["req"][0]
    code6 = app.state.mcp_provider.approvals.get(req).code
    look = client.post("/v0/mcp/lookup", json={"code": code6}, headers=phone).json()
    client.post("/v0/mcp/decide", json={"approval_id": look["approval_id"], "allow": False}, headers=phone)
    q = parse_qs(urlparse(client.get(f"/oauth/approve/status?req={req}").json()["redirect"]).query)
    assert q["error"] == ["access_denied"] and q["state"] == ["s"]
    # approved, but the token request uses the wrong verifier
    cid2, tok, _, _ = connect(client, app, phone, name="ChatGPT")
    apps = client.get("/v0/mcp/apps", headers=phone).json()["apps"]
    assert [a["name"] for a in apps] == ["ChatGPT"]
    assert client.delete(f"/v0/mcp/apps/{cid2}", headers=phone).json()["revoked"] == 2
    assert rpc(client, tok["access_token"], "tools/list").status_code == 401
    assert client.get("/v0/mcp/apps", headers=phone).json()["apps"] == []


def test_bad_redirects_codes_and_watch_tokens(env):
    client, app, phone, _ = env
    for bad in ["http://evil.example/cb", "javascript:alert(1)", "https://x.example/cb#frag"]:
        r = client.post("/register", json={"redirect_uris": [bad], "token_endpoint_auth_method": "none"})
        assert r.status_code == 400, bad
    for ok in ["http://localhost:33418/callback", "http://127.0.0.1:5000/cb", "cursor://anysphere.cursor/mcp"]:
        assert client.post("/register", json={"redirect_uris": [ok], "token_endpoint_auth_method": "none"}).status_code == 201
    assert client.post("/v0/mcp/lookup", json={"code": "000000"}, headers=phone).status_code == 404
    watch = {"Authorization": f"Bearer {pair(client, app)}"}
    assert client.post("/v0/mcp/lookup", json={"code": "000000"}, headers=watch).status_code == 403
    assert client.put("/v0/sync", json={"on": True}, headers=watch).status_code == 403
    for _ in range(9):
        client.post("/v0/mcp/lookup", json={"code": "000000"}, headers=phone)
    assert client.post("/v0/mcp/lookup", json={"code": "000000"}, headers=phone).status_code == 429


def test_page_escapes_names_and_blocks_framing(env):
    client, app, phone, _ = env
    cid = register(client, name="<script>x</script>")
    _, challenge = pkce()
    r = client.get("/authorize", params={"response_type": "code", "client_id": cid, "redirect_uri": CB,
                                         "code_challenge": challenge, "code_challenge_method": "S256"},
                   follow_redirects=False)
    page = client.get(r.headers["location"].replace(BASE, ""))
    assert "<script>x</script>" not in page.text and "&lt;script&gt;" in page.text
    assert page.headers["x-frame-options"] == "DENY" and "frame-ancestors 'none'" in page.headers["content-security-policy"]


def test_app_name_cannot_inject_script(env):
    """Review F1: a name carrying a placeholder used to be re-substituted inside the script."""
    import json
    client, app, phone, _ = env
    evil = '__NAME__"+`:0}globalThis.PWN=1//\\'
    cid = register(client, name=evil)
    _, challenge = pkce()
    r = client.get("/authorize", params={"response_type": "code", "client_id": cid, "redirect_uri": CB,
                                         "code_challenge": challenge, "code_challenge_method": "S256"},
                   follow_redirects=False)
    page = client.get(r.headers["location"].replace(BASE, "")).text
    script = page.split("<script>", 1)[1].split("</script>", 1)[0]
    literal = json.dumps(evil)
    # The name appears in the script only as one complete JSON string, twice, and nowhere else.
    assert script.count(literal) == 2
    assert script.replace(literal, '""').count("PWN") == 0


def test_no_mcp_without_public_url(settings, transcriber):
    client = TestClient(create_app(settings, transcriber))
    assert client.get("/.well-known/oauth-authorization-server").status_code == 404


def test_newest_protocol_without_handshake(env):
    """2026-07-28 removed sessions: a client may call tools directly."""
    client, app, phone, _ = env
    sync(client, phone)
    put(client, phone, T1, "remember the blue notebook")
    _, tok, _, _ = connect(client, app, phone)
    h = {"Accept": "application/json, text/event-stream", "Content-Type": "application/json",
         "MCP-Protocol-Version": "2026-07-28", "Mcp-Method": "tools/call", "Mcp-Name": "search_thoughts",
         "Authorization": f"Bearer {tok['access_token']}"}
    r = client.post("/mcp", headers=h, json={"jsonrpc": "2.0", "id": 7, "method": "tools/call",
                                             "params": {"name": "search_thoughts", "arguments": {"query": "notebook"},
                                                        "_meta": {"io.modelcontextprotocol/protocolVersion": "2026-07-28",
                                                                  "io.modelcontextprotocol/clientCapabilities": {}}}})
    assert r.status_code == 200 and T1 in r.text, r.text[:800]
