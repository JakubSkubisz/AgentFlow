"""Runtime configuration, read from environment variables (see .env.example)."""
from __future__ import annotations

import os
from dataclasses import dataclass, field
from pathlib import Path


def _bool(name: str, default: bool) -> bool:
    raw = os.environ.get(name)
    if raw is None or raw.strip() == "":
        return default
    return raw.strip().lower() in {"1", "true", "yes", "on"}


@dataclass(frozen=True)
class Limits:
    max_chunk_bytes: int = 64 * 1024
    max_chunks: int = 512
    max_total_bytes: int = 2 * 1024 * 1024
    max_duration_s: float = 60.0
    pairing_ttl_s: int = 300
    requests_per_minute_per_device: int = 120
    pairing_requests_per_minute_per_ip: int = 10
    email_codes_per_10_min: int = 3           # per address (Phase 5)
    email_code_ttl_s: int = 600
    email_code_attempts: int = 5
    tasks_per_hour_per_device: int = 60       # agent requests (Phase 3), a cost guard
    max_prompt_chars: int = 4000
    agent_concurrency: int = 2
    approval_ttl_s: int = 300                 # unanswered approvals are denied (ADR 0027: time to walk back)
    bridge_offline_after_s: int = 60          # no heartbeat for this long = Mac offline
    long_poll_s: float = 20.0
    # A task the Mac hasn't picked up by now fails instead of running later (review 2026-12-12, F5):
    # a morning "Type on my Mac" must never be typed into whatever is open when the Mac wakes.
    unclaimed_task_s: int = 90


@dataclass(frozen=True)
class Settings:
    database_url: str = "sqlite:///./data/agentflow.db"
    data_dir: Path = Path("./data")
    transcriber: str = "mock"
    openai_api_key: str = ""
    whisper_model: str = "gpt-transcribe"
    require_https: bool = True
    keep_audio: bool = False
    dev_webhook_inbox: bool = False   # ADR 0018: developer-only test receiver, off by default
    # Connect Notion (ADR 0019): the public connection's OAuth client. Empty = Notion off.
    notion_client_id: str = ""
    notion_client_secret: str = field(default="", repr=False)
    notion_redirect_uri: str = ""      # empty = https://<this host>/v0/integrations/notion/callback
    # This server's public https address (ADR 0020): the MCP server and its OAuth issuer.
    # Empty = no MCP server.
    public_url: str = ""
    # Search by meaning (ADR 0022): "openai" (server key), "mock" (tests) or "off".
    embeddings: str = "off"
    token_ttl_days: int = 30
    # Transcripts the phone never acknowledged are erased after this long (ADR 0007).
    transcript_retention_hours: int = 24
    # Who answers Ask Claude (ADR 0010): "bridge" = the user's own Claude Code on their Mac,
    # billed to the user's plan or key (default in production); "claude" = this server's
    # own Claude credential (developer testing only, ADR 0008); "mock" = tests.
    agent: str = "mock"
    claude_model: str = "claude-opus-5-5"
    # Transcript cleanup (Phase 2, ADR 0011): "openai" (server key), "mock" or "off".
    cleanup: str = "off"
    cleanup_model: str = "gpt-6-luna"
    claude_effort: str = "low"
    # Sign-in codes (Phase 5, ADR 0012): "mock" prints the code to the server log; "resend" emails it.
    # Speech-to-text allowance per account per rolling 24 h, in minutes (ADR 0014); 0 = no limit.
    daily_transcribe_minutes: int = 30
    mailer: str = "mock"
    resend_api_key: str = ""
    mail_from: str = ""
    limits: Limits = field(default_factory=Limits)

    @classmethod
    def from_env(cls) -> "Settings":
        return cls(
            database_url=os.environ.get("AGENTFLOW_DATABASE_URL", cls.database_url),
            data_dir=Path(os.environ.get("AGENTFLOW_DATA_DIR", "./data")),
            transcriber=os.environ.get("AGENTFLOW_TRANSCRIBER", "whisper"),
            openai_api_key=os.environ.get("OPENAI_API_KEY", ""),
            whisper_model=os.environ.get("AGENTFLOW_WHISPER_MODEL", "gpt-transcribe"),
            require_https=_bool("AGENTFLOW_REQUIRE_HTTPS", True),
            keep_audio=_bool("AGENTFLOW_KEEP_AUDIO", False),
            dev_webhook_inbox=_bool("AGENTFLOW_DEV_WEBHOOK_INBOX", False),
            notion_client_id=os.environ.get("NOTION_CLIENT_ID", "").strip(),
            notion_client_secret=os.environ.get("NOTION_CLIENT_SECRET", "").strip(),
            notion_redirect_uri=os.environ.get("AGENTFLOW_NOTION_REDIRECT_URI", "").strip(),
            public_url=os.environ.get("AGENTFLOW_PUBLIC_URL", "").strip().rstrip("/"),
            embeddings=os.environ.get("AGENTFLOW_EMBEDDINGS", "openai"),
            token_ttl_days=int(os.environ.get("AGENTFLOW_TOKEN_TTL_DAYS", "30")),
            transcript_retention_hours=int(os.environ.get("AGENTFLOW_TRANSCRIPT_RETENTION_HOURS", "24")),
            agent=os.environ.get("AGENTFLOW_AGENT", "bridge"),
            claude_model=os.environ.get("AGENTFLOW_CLAUDE_MODEL", "claude-opus-5-5"),
            cleanup=os.environ.get("AGENTFLOW_CLEANUP", "openai"),
            cleanup_model=os.environ.get("AGENTFLOW_CLEANUP_MODEL", "gpt-6-luna"),
            claude_effort=os.environ.get("AGENTFLOW_CLAUDE_EFFORT", "low"),
            daily_transcribe_minutes=int(os.environ.get("AGENTFLOW_DAILY_TRANSCRIBE_MINUTES", "30")),
            mailer=os.environ.get("AGENTFLOW_MAILER", "mock"),
            resend_api_key=os.environ.get("RESEND_API_KEY", ""),
            mail_from=os.environ.get("AGENTFLOW_MAIL_FROM", ""),
        )
