"""FastAPI application factory. Dependencies are injected so tests can swap the
database and transcriber."""
from __future__ import annotations

import contextlib
from typing import Optional

from fastapi import FastAPI

from .agents import Agent, make_agent
from .agents.runner import TaskRunner
from .api import accounts, bridge, devhooks, diagnostics, mcp, notion, pairing, recordings, tasks
from .config import Settings
from .embeddings import make_embedder
from . import mcp_app
from . import logredact
from .db import make_engine, make_sessionmaker
from .security import RateLimiter
from .cleanup import Cleaner, make_cleaner
from .mailer import Mailer, make_mailer
from .transcription import Transcriber, make_transcriber


def create_app(
    settings: Optional[Settings] = None,
    transcriber: Optional[Transcriber] = None,
    agent: Optional[Agent] = None,
    cleaner: Optional[Cleaner] = None,
    mailer: Optional[Mailer] = None,
) -> FastAPI:
    logredact.install()
    settings = settings or Settings.from_env()
    if settings.database_url.startswith("sqlite:///./"):
        settings.data_dir.mkdir(parents=True, exist_ok=True)

    engine = make_engine(settings.database_url)
    sm = make_sessionmaker(engine)
    mcp_server = mcp_asgi = mcp_provider = None
    if settings.public_url:   # ADR 0020: MCP server for AI apps
        mcp_server, mcp_asgi, mcp_provider = mcp_app.build(
            sm, settings.public_url, make_embedder(settings.embeddings, settings.openai_api_key))

    @contextlib.asynccontextmanager
    async def lifespan(_app):
        if mcp_server is None:
            yield
            return
        async with mcp_server.session_manager.run():
            yield

    app = FastAPI(title="AgentFlow", version="0.0.1", docs_url=None, redoc_url=None, lifespan=lifespan)
    app.state.settings = settings
    app.state.engine = engine
    app.state.sessionmaker = sm
    app.state.mcp_provider = mcp_provider
    app.state.mcp_code_limiter = RateLimiter(10, window_s=600)
    app.state.cleaner = cleaner if cleaner is not None else make_cleaner(
        settings.cleanup, settings.openai_api_key, settings.cleanup_model)
    app.state.transcriber = transcriber or make_transcriber(
        settings.transcriber, settings.openai_api_key, settings.whisper_model
    )
    app.state.device_limiter = RateLimiter(settings.limits.requests_per_minute_per_device)
    app.state.pairing_limiter = RateLimiter(settings.limits.pairing_requests_per_minute_per_ip)
    app.state.email_limiter = RateLimiter(settings.limits.email_codes_per_10_min, window_s=600)
    app.state.mailer = mailer or make_mailer(settings.mailer, settings.resend_api_key, settings.mail_from)
    app.state.task_runner = TaskRunner(
        app.state.sessionmaker, agent or make_agent(settings), settings.limits.agent_concurrency
    )
    app.state.task_runner.recover()
    app.state.bridge = bridge.BridgeState()

    @app.get("/healthz")
    def healthz() -> dict:
        return {"ok": True}

    app.include_router(pairing.router)
    app.include_router(accounts.router)
    app.include_router(recordings.router)
    app.include_router(diagnostics.router)
    app.include_router(tasks.router)
    app.include_router(bridge.router)
    app.include_router(devhooks.router)
    app.include_router(notion.router)
    app.include_router(mcp.router)
    if mcp_asgi is not None:
        # The SDK's app serves /mcp, /authorize, /token, /register, /revoke and the
        # /.well-known metadata. Mounted last, so AgentFlow's own routes match first.
        app.mount("/", https_only_asgi(mcp_asgi, settings.require_https))
    return app


def https_only_asgi(inner, required: bool):
    """Same rule as the rest of the API: only requests that came through the HTTPS tunnel."""
    async def wrapped(scope, receive, send):
        if required and scope["type"] == "http":
            proto = dict(scope.get("headers") or []).get(b"x-forwarded-proto", b"").lower()
            if proto != b"https":
                await send({"type": "http.response.start", "status": 400,
                            "headers": [(b"content-type", b"application/json")]})
                await send({"type": "http.response.body", "body": b'{"detail":"https_required"}'})
                return
        await inner(scope, receive, send)
    return wrapped
