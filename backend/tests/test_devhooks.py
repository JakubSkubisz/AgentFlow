"""ADR 0018: the developer-only webhook test receiver is off by default and never logs words."""
from __future__ import annotations

import logging
from dataclasses import replace

from fastapi.testclient import TestClient

from app.main import create_app
from app.transcription import MockTranscriber

BODY = b'{"data":{"text":"secret words"},"text":"secret words","type":"thought.saved"}'
HEAD = {"webhook-id": "msg_x", "webhook-timestamp": "1", "webhook-signature": "v1," + "A" * 43 + "="}


def test_off_by_default(settings):
    c = TestClient(create_app(settings, MockTranscriber()))
    assert c.post("/v0/dev/webhook-test", content=BODY, headers=HEAD).status_code == 404


def test_logs_shape_not_words(settings, caplog):
    c = TestClient(create_app(replace(settings, dev_webhook_inbox=True), MockTranscriber()))
    with caplog.at_level(logging.WARNING, logger="agentflow.devhook"):
        assert c.post("/v0/dev/webhook-test", content=BODY, headers=HEAD).json() == {"ok": True}
    assert "type=thought.saved" in caplog.text and "sig_ok_format=True" in caplog.text
    assert "secret words" not in caplog.text
