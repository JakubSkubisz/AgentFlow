"""Bridge config: ~/.agentflow/bridge.toml. The folder allowlist lives only here, on
the Mac, so the server can never widen it."""
from __future__ import annotations

import os
import tomllib
from dataclasses import dataclass, field
from pathlib import Path
from typing import Optional

DEFAULT_PATH = Path("~/.agentflow/bridge.toml").expanduser()


@dataclass
class Config:
    server: str
    token_file: Path
    projects: dict[str, Path] = field(default_factory=dict)
    model: Optional[str] = None       # None: the user's own Claude Code default
    claude_path: Optional[str] = None # None: look on PATH and the usual install places
    dictation: bool = True            # "Type on Mac" from the watch (Phase 2)
    max_budget_usd: float = 1.0
    max_turns: int = 40
    task_timeout_s: int = 900

    def token(self) -> str:
        return self.token_file.read_text().strip()


def load(path: Path = DEFAULT_PATH) -> Config:
    raw = tomllib.loads(path.read_text())
    server = raw["server"].rstrip("/")
    if not server.startswith("https://"):
        raise ValueError("server must be https://")
    projects = {}
    for name, p in (raw.get("projects") or {}).items():
        real = Path(os.path.realpath(Path(p).expanduser()))
        if not real.is_dir():
            raise ValueError(f"project {name!r}: {real} is not a folder")
        if real == Path.home() or real == Path("/"):
            raise ValueError(f"project {name!r}: refusing the whole home folder or disk")
        projects[name] = real
    if not projects:
        raise ValueError("no [projects] configured")
    return Config(
        server=server,
        token_file=Path(raw.get("token_file", "~/.agentflow/bridge-token")).expanduser(),
        projects=projects,
        model=raw.get("model"),
        claude_path=raw.get("claude_path"),
        dictation=bool(raw.get("dictation", True)),
        max_budget_usd=float(raw.get("max_budget_usd", 1.0)),
        max_turns=int(raw.get("max_turns", 40)),
        task_timeout_s=int(raw.get("task_timeout_s", 900)),
    )
