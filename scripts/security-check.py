"""Phase 0 security checks against the live backend. Uses a throwaway device
('security-test') that is revoked at the end. Tokens are never printed."""
import json, os, sqlite3, subprocess, sys, urllib.request, urllib.error, uuid

TUNNEL = sys.argv[1]
LOCAL = "http://127.0.0.1:8000"
ROOT = "/Users/skubi/AgentFlow"
DB = f"{ROOT}/backend/data/agentflow.db"
results = []


def req(method, url, body=None, headers=None, raw=None):
    h = dict(headers or {})
    data = raw
    if body is not None:
        data = json.dumps(body).encode(); h["Content-Type"] = "application/json"
    r = urllib.request.Request(url, data=data, method=method, headers=h)
    try:
        with urllib.request.urlopen(r, timeout=20) as resp:
            return resp.status, json.loads(resp.read() or b"null")
    except urllib.error.HTTPError as e:
        try: return e.code, json.loads(e.read() or b"null")
        except Exception: return e.code, None


def check(name, ok, detail=""):
    results.append((name, ok)); print(("PASS " if ok else "FAIL ") + name + (f"  [{detail}]" if detail else ""))


# Pairing
s, start = req("POST", f"{TUNNEL}/v0/pairing/start", {"device_label": "security-test", "device_model": "script"})
pid, secret, code = start["pairing_id"], start["claim_secret"], start["code"]
s, b = req("POST", f"{TUNNEL}/v0/pairing/claim", {"pairing_id": pid, "claim_secret": "x" * 32})
check("claim with wrong secret rejected", s == 404, s)
s, b = req("POST", f"{TUNNEL}/v0/pairing/claim", {"pairing_id": pid, "claim_secret": secret})
check("claim before confirmation stays pending", b == {"status": "pending"}, b)
subprocess.run([f"{ROOT}/scripts/agentflow-admin.sh", "pair-confirm", code], check=True, capture_output=True)
s, b = req("POST", f"{TUNNEL}/v0/pairing/claim", {"pairing_id": pid, "claim_secret": secret})
token, device_id = b["token"], b["device_id"]
check("claim after confirmation issues token", s == 200 and b["status"] == "paired")
s, b = req("POST", f"{TUNNEL}/v0/pairing/claim", {"pairing_id": pid, "claim_secret": secret})
check("token can only be claimed once", s == 410, s)
auth = {"Authorization": f"Bearer {token}"}

# Authentication
s, _ = req("POST", f"{TUNNEL}/v0/diagnostics/echo-b64", {"data": "AA=="})
check("no token rejected", s == 401, s)
s, _ = req("POST", f"{TUNNEL}/v0/diagnostics/echo-b64", {"data": "AA=="}, {"Authorization": "Bearer " + "f" * 43})
check("forged token rejected", s == 401, s)
s, _ = req("POST", f"{TUNNEL}/v0/diagnostics/echo-b64", {"data": "AA=="}, auth)
check("valid token accepted", s == 200, s)
s, _ = req("POST", f"{LOCAL}/v0/diagnostics/echo-b64", {"data": "AA=="}, auth)
check("plain HTTP (no TLS) rejected", s == 400, s)

# Idempotency, replay, size limits
key = uuid.uuid4().hex
meta = {"source": "phone", "container": "m4a", "codec": "aac", "sample_rate": 16000, "channels": 1}
s1, r1 = req("POST", f"{TUNNEL}/v0/recordings", meta, {**auth, "Idempotency-Key": key})
s2, r2 = req("POST", f"{TUNNEL}/v0/recordings", meta, {**auth, "Idempotency-Key": key})
check("same Idempotency-Key returns same recording", s1 in (200, 201) and r1.get("id") == r2.get("id"), f"{s1}/{s2}")
s, _ = req("POST", f"{TUNNEL}/v0/recordings", meta, auth)
check("missing Idempotency-Key rejected", s == 422, s)
rid = r1["id"]
oct = {**auth, "Content-Type": "application/octet-stream"}
s, _ = req("PUT", f"{TUNNEL}/v0/recordings/{rid}/chunks/0", raw=b"A" * 1000, headers=oct)
check("chunk upload accepted", s == 200, s)
s, _ = req("PUT", f"{TUNNEL}/v0/recordings/{rid}/chunks/0", raw=b"A" * 1000, headers=oct)
check("identical chunk retry accepted (idempotent)", s == 200, s)
s, _ = req("PUT", f"{TUNNEL}/v0/recordings/{rid}/chunks/0", raw=b"B" * 1000, headers=oct)
check("conflicting chunk replay rejected", s == 409, s)
s, _ = req("PUT", f"{TUNNEL}/v0/recordings/{rid}/chunks/1", raw=b"A" * (64 * 1024 + 1), headers=oct)
check("oversized chunk rejected", s == 413, s)
s, _ = req("GET", f"{TUNNEL}/v0/recordings/{rid}", headers={"Authorization": "Bearer " + "f" * 43})
check("other credentials cannot read the recording", s == 401, s)

# Expiry
con = sqlite3.connect(DB)
orig = con.execute("select expires_at from tokens where device_id=?", (device_id,)).fetchone()[0]
con.execute("update tokens set expires_at='2000-01-01 00:00:00' where device_id=?", (device_id,)); con.commit()
s, b = req("POST", f"{TUNNEL}/v0/diagnostics/echo-b64", {"data": "AA=="}, auth)
check("expired token rejected", s == 401, f"{s} {b}")
con.execute("update tokens set expires_at=? where device_id=?", (orig, device_id)); con.commit()

# Rate limit (local, with the tunnel's proto header, to avoid hammering Cloudflare)
codes = [req("POST", f"{LOCAL}/v0/diagnostics/echo-b64", {"data": "AA=="}, {**auth, "X-Forwarded-Proto": "https"})[0] for _ in range(125)]
check("per-device rate limit enforced (120/min)", 429 in codes, f"first 429 at request #{codes.index(429) + 1 if 429 in codes else '-'}")

# Revocation
subprocess.run([f"{ROOT}/scripts/agentflow-admin.sh", "revoke", device_id], check=True, capture_output=True)
s, b = req("POST", f"{TUNNEL}/v0/recordings", meta, {**auth, "Idempotency-Key": uuid.uuid4().hex})
check("revoked device rejected", s == 401, f"{s} {b}")

# Audit log and raw-audio retention
n = con.execute("select count(*) from audit_log where device_id=?", (device_id,)).fetchone()[0]
check("audit log written for test device", n > 0, f"{n} rows")
files = [f for f in os.listdir(f"{ROOT}/backend/data") if not f.startswith("agentflow.db")]
real = con.execute("select count(*) from chunks c join recordings r on r.id=c.recording_id where r.status='completed'").fetchone()[0]
check("no raw audio kept for completed recordings (DB or disk)", real == 0 and not files, f"chunks={real} files={files}")
print(f"\n{sum(ok for _, ok in results)}/{len(results)} passed")
