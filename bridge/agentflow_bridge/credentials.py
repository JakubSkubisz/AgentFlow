"""The user's own Claude credentials for Claude Code (ADR 0009). Never a claude.ai
subscription login: third-party products may not offer that without Anthropic's
approval. Order: ANTHROPIC_API_KEY in the bridge's environment, else the Console
sign-in from `ant auth login` (short-lived token fetched per task)."""
from __future__ import annotations

import os
import shutil
import subprocess
from typing import Optional


class NoCredentials(Exception):
    pass


def claude_env(run=subprocess.run) -> dict[str, str]:
    """Env vars handed to the Claude Code process. Always sets one explicit credential,
    so Claude Code can't fall back to a claude.ai login stored on this Mac."""
    key = os.environ.get("ANTHROPIC_API_KEY", "").strip()
    if key:
        return {"ANTHROPIC_API_KEY": key}
    ant = shutil.which("ant") or "/opt/homebrew/bin/ant"
    try:
        env = {k: v for k, v in os.environ.items() if k not in ("ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN")}
        out = run([ant, "auth", "print-credentials", "--access-token"], capture_output=True, text=True,
                  timeout=30, env=env)
    except (OSError, subprocess.TimeoutExpired) as e:
        raise NoCredentials(f"ant unavailable: {e}")
    token: Optional[str] = (out.stdout or "").strip() if out.returncode == 0 else None
    if not token or " " in token:
        raise NoCredentials("not signed in (run `ant auth login`)")
    return {"ANTHROPIC_AUTH_TOKEN": token}
