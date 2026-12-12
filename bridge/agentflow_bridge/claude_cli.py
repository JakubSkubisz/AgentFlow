"""Finds the user's own Claude Code install and reads its sign-in state.

AgentFlow never signs anyone in and never sees a credential: the user installs the
unmodified Claude Code and signs in through Anthropic's own flow (`claude`), with a
Pro/Max plan or their own API key. Usage is billed to them (ADR 0009)."""
from __future__ import annotations

import json
import shutil
import subprocess
from pathlib import Path
from typing import Optional

INSTALL_HINT = "Install Claude Code on the Mac, then run `claude` once to sign in."
CANDIDATES = ["~/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]


def find(configured: Optional[str] = None) -> Optional[Path]:
    if configured:
        p = Path(configured).expanduser()
        return p if p.is_file() else None
    found = shutil.which("claude")
    if found:
        return Path(found)
    for c in CANDIDATES:
        p = Path(c).expanduser()
        if p.is_file():
            return p
    return None


def status(claude: Path) -> dict:
    """{'loggedIn': bool, 'authMethod': ..., 'subscriptionType': ...}; personal fields dropped."""
    try:
        out = subprocess.run([str(claude), "auth", "status", "--json"], capture_output=True,
                             text=True, timeout=30).stdout
        d = json.loads(out)
    except Exception:
        return {"loggedIn": False}
    return {k: d.get(k) for k in ("loggedIn", "authMethod", "apiProvider", "subscriptionType")}
