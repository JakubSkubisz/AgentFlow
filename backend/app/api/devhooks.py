"""Developer-only webhook test receiver (ADR 0018). Off unless AGENTFLOW_DEV_WEBHOOK_INBOX=1.

Lets the developer point the phone's webhook at their own server to check deliveries on
hardware. It logs only the delivery's shape (type, id, timestamp age, signature format, size)
and never the words, and stores nothing."""
from __future__ import annotations

import json
import logging
import re
import time

from fastapi import APIRouter, HTTPException, Request

log = logging.getLogger("agentflow.devhook")
router = APIRouter()
SIG = re.compile(r"^v1,[A-Za-z0-9+/]{43}=$")


@router.post("/v0/dev/webhook-test", include_in_schema=False)
async def webhook_test(request: Request) -> dict:
    if not request.app.state.settings.dev_webhook_inbox:
        raise HTTPException(status_code=404)
    body = await request.body()
    if len(body) > 64 * 1024:
        raise HTTPException(status_code=413)
    h = request.headers
    try:
        payload = json.loads(body)
        kind, keys = payload.get("type"), sorted((payload.get("data") or {}).keys())
        has_text = isinstance(payload.get("text"), str)
    except ValueError:
        kind, keys, has_text = "not-json", [], False
    try:
        age = int(time.time()) - int(h.get("webhook-timestamp", "0"))
    except ValueError:
        age = None
    log.warning("dev webhook: type=%s id=%s age_s=%s sig_ok_format=%s bytes=%d data_keys=%s top_text=%s ua=%s",
                kind, h.get("webhook-id"), age, bool(SIG.match(h.get("webhook-signature", ""))),
                len(body), keys, has_text, h.get("user-agent"))
    return {"ok": True}
