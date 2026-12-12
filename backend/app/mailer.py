"""Sign-in code email (Phase 5, ADR 0012).

MockMailer writes the code to the server log, labelled [MOCK]; for the operator's own
testing only. ResendMailer uses Resend's documented send endpoint
(POST https://api.resend.com/emails, Bearer key, {from, to, subject, text}); it needs a
sending domain verified in Resend."""
from __future__ import annotations

import logging
from typing import Protocol

import httpx

log = logging.getLogger("agentflow.mail")
SUBJECT = "Your AgentFlow code"


def body(code: str) -> str:
    return (f"Your AgentFlow sign-in code is {code}.\n\n"
            "It works for 10 minutes. If you didn't ask for it, ignore this email.")


class Mailer(Protocol):
    def send_code(self, email: str, code: str) -> bool: ...


class MockMailer:
    def __init__(self) -> None:
        self.sent: list[tuple[str, str]] = []

    def send_code(self, email: str, code: str) -> bool:
        self.sent.append((email, code))
        log.warning("[MOCK] sign-in code %s (no email sent)", code)
        return True


class ResendMailer:
    URL = "https://api.resend.com/emails"

    def __init__(self, api_key: str, sender: str) -> None:
        self._key, self._from = api_key, sender

    def send_code(self, email: str, code: str) -> bool:
        try:
            r = httpx.post(self.URL, timeout=15,
                           headers={"Authorization": f"Bearer {self._key}"},
                           json={"from": self._from, "to": [email], "subject": SUBJECT, "text": body(code)})
            if r.status_code >= 400:
                log.error("email send failed: HTTP %s", r.status_code)
                return False
            return True
        except httpx.HTTPError as e:
            log.error("email send failed: %s", type(e).__name__)
            return False


def make_mailer(kind: str, api_key: str, sender: str) -> Mailer:
    if kind == "resend":
        if not api_key or not sender:
            raise RuntimeError("AGENTFLOW_MAILER=resend needs RESEND_API_KEY and AGENTFLOW_MAIL_FROM")
        return ResendMailer(api_key, sender)
    return MockMailer()
