"""Pair this Mac with an AgentFlow account, and keep its token fresh (Phase 5, ADR 0012).

  python -m agentflow_bridge pair     shows a 6-digit code; enter it on the phone
                                      (Setup → Devices → Add a watch or Mac)

The token is written to the token file with mode 0600 and never printed."""
from __future__ import annotations

import os
import socket
import time
from pathlib import Path

import httpx

ROTATE_AFTER_DAYS = 30      # tokens last 90 days; rotate well before


def write_token(path: Path, token: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    tmp = path.with_suffix(".new")
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write(token + "\n")
    os.replace(tmp, path)
    os.chmod(path, 0o600)


def pair(server: str, token_file: Path, out=print, sleep=time.sleep, client: httpx.Client | None = None,
         on_code=None) -> bool:
    c = client or httpx.Client(base_url=server, timeout=20)
    label = (socket.gethostname().split(".")[0] or "Mac")[:64]
    st = c.post("/v0/pairing/start", json={"device_label": label, "device_model": "bridge", "kind": "mac"})
    st.raise_for_status()
    s = st.json()
    out(f"\n  On your iPhone: AgentFlow → Setup → Devices → Add a watch or Mac\n  Enter this code:  {s['code']}\n")
    if on_code is not None:
        on_code(s["code"])      # the Mac installer shows it in a window
    deadline = time.monotonic() + s["expires_in_s"]
    while time.monotonic() < deadline:
        r = c.post("/v0/pairing/claim", json={"pairing_id": s["pairing_id"], "claim_secret": s["claim_secret"]})
        if r.status_code == 200 and r.json().get("status") == "paired":
            write_token(token_file, r.json()["token"])
            out("  Paired. This Mac is now in your AgentFlow account.")
            return True
        if r.status_code not in (200, 429):
            break
        sleep(3)
    out("  The code expired. Run pairing again.")
    return False


async def rotate_if_old(server, token_file: Path, log) -> None:
    """Swap the token for a fresh one once it's 30 days old (the server keeps the old one
    working for 5 more minutes)."""
    try:
        age_days = (time.time() - token_file.stat().st_mtime) / 86400
        if age_days < ROTATE_AFTER_DAYS:
            return
        new = await server.rotate()
        write_token(token_file, new)
        server.use_token(new)
        log.info("bridge token rotated")
    except Exception as e:
        log.warning("token rotation failed (will retry next start): %s", e)
