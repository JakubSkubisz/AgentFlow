"""FastAPI application factory. Dependencies are injected so tests can swap the
database and transcriber."""
from __future__ import annotations

from typing import Optional

from fastapi import FastAPI

from .agents import Agent, make_agent
from .agents.runner import TaskRunner
from .api import accounts, bridge, devhooks, diagnostics, notion, pairing, recordings, tasks
from .config import Settings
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

    app = FastAPI(title="AgentFlow", version="0.0.1", docs_url=None, redoc_url=None)
    engine = make_engine(settings.database_url)
    app.state.settings = settings
    app.state.engine = engine
    app.state.sessionmaker = make_sessionmaker(engine)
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
    return app
