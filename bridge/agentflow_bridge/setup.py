"""Helpers for the Mac installer (mac-helper/installer.sh). The installer is the only caller.

  python -m agentflow_bridge.setup config --server URL [--claude PATH] FOLDER...
  python -m agentflow_bridge.setup folders          list the configured folders
  python -m agentflow_bridge.setup dictation on|off Type on Mac
  python -m agentflow_bridge.setup check            exit 0 if this Mac's token still works
  python -m agentflow_bridge.setup pair CODE_FILE   pair; the 6-digit code is written to CODE_FILE

Writing the config keeps the user's other settings (budget, model, turns) and backs up the old
file. Folder rules are the same as config.load: no home folder, no whole disk."""
from __future__ import annotations

import os
import re
import sys
import tomllib
from pathlib import Path

import httpx

from . import config, pairing

KEEP = ("token_file", "model", "claude_path", "dictation", "max_budget_usd", "max_turns", "task_timeout_s")
DEFAULTS = {"max_budget_usd": 1.0, "max_turns": 40, "task_timeout_s": 900}


def folder_names(folders: list[Path], keep: dict[Path, str] | None = None) -> dict[str, Path]:
    """Name each folder after itself. A folder that already had a name keeps it, so phone
    choices and Always-allowed rules (stored per name) keep working."""
    out: dict[str, Path] = {}
    keep = keep or {}
    for f in folders:
        real = Path(os.path.realpath(Path(f).expanduser()))
        if not real.is_dir():
            raise ValueError(f"{real} is not a folder")
        if real == Path.home() or real == Path("/"):
            raise ValueError("Pick a project folder, not your whole home folder or disk.")
        if real in out.values():
            continue
        if keep.get(real) and keep[real] not in out:
            out[keep[real]] = real
            continue
        base = re.sub(r"[^a-z0-9]+", "-", real.name.lower()).strip("-")[:40] or "folder"
        name, n = base, 2
        while name in out or name in keep.values():
            name, n = f"{base}-{n}", n + 1
        out[name] = real
    if not out:
        raise ValueError("Pick at least one folder.")
    return out


def _toml_value(v) -> str:
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(v)
    s = str(v).replace("\\", "\\\\").replace('"', '\\"')
    return f'"{s}"'


def write_config(path: Path, server: str, folders: list[Path], claude_path: str | None = None,
                 overrides: dict | None = None) -> dict[str, Path]:
    """No folders: keep the folders already configured."""
    if not server.startswith("https://"):
        raise ValueError("server must be https://")
    old: dict = {}
    if path.is_file():
        try:
            old = tomllib.loads(path.read_text())
        except tomllib.TOMLDecodeError:
            old = {}
    keep = {Path(os.path.realpath(Path(p).expanduser())): n for n, p in (old.get("projects") or {}).items()}
    projects = folder_names(folders or list(keep), keep)
    if path.is_file():
        path.with_suffix(".toml.bak").write_text(path.read_text())
    settings = {**DEFAULTS, **{k: old[k] for k in KEEP if k in old}}
    if claude_path:
        settings["claude_path"] = claude_path
    settings.update(overrides or {})
    lines = ["# AgentFlow helper (docs/adr/0016-mac-helper-installer.md). Lives only on this Mac.",
             f"server = {_toml_value(server.rstrip('/'))}"]
    lines += [f"{k} = {_toml_value(v)}" for k, v in settings.items()]
    lines += ["", "# The only folders Claude Code may work in. Name = what the phone/watch can pick.", "[projects]"]
    lines += [f"{_toml_value(n)} = {_toml_value(str(p))}" for n, p in projects.items()]
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    path.write_text("\n".join(lines) + "\n")
    config.load(path)          # same checks the helper runs at start
    return projects


def token_works(cfg: config.Config, client: httpx.Client | None = None) -> bool:
    if not cfg.token_file.is_file():
        return False
    c = client or httpx.Client(base_url=cfg.server, timeout=20)
    r = c.post("/v0/bridge/heartbeat", json={"projects": list(cfg.projects)},
               headers={"Authorization": f"Bearer {cfg.token()}"})
    return r.status_code == 200


def main(argv: list[str]) -> int:
    if argv[:1] == ["config"]:
        args, server, claude, folders = argv[1:], None, None, []
        while args:
            a = args.pop(0)
            if a == "--server":
                server = args.pop(0)
            elif a == "--claude":
                claude = args.pop(0)
            else:
                folders.append(Path(a))
        try:
            names = write_config(config.DEFAULT_PATH, server or "", folders, claude)
        except ValueError as e:
            print(e, file=sys.stderr)
            return 2
        print(", ".join(names))
        return 0
    cfg = config.load()
    if argv[:1] == ["dictation"] and argv[1:] in (["on"], ["off"]):
        write_config(config.DEFAULT_PATH, cfg.server, [], overrides={"dictation": argv[1] == "on"})
        return 0
    if argv[:1] == ["folders"]:
        print("\n".join(f"{n}: {p}" for n, p in cfg.projects.items()))
        return 0
    if argv[:1] == ["check"]:
        try:
            return 0 if token_works(cfg) else 1
        except httpx.HTTPError:
            return 3
    if argv[:1] == ["pair"] and len(argv) == 2:
        code_file = Path(argv[1])
        ok = pairing.pair(cfg.server, cfg.token_file, out=lambda *_: None,
                          on_code=lambda code: code_file.write_text(code))
        return 0 if ok else 1
    print(__doc__, file=sys.stderr)
    return 64


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
