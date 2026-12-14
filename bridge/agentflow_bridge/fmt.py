"""Short texts for the watch."""
from __future__ import annotations

import os
from typing import Any
from urllib.parse import urlparse

SUMMARY_PREFIX = "Summary:"


def clip(s: str, n: int) -> str:
    s = " ".join(str(s).split())
    return s if len(s) <= n else s[: n - 1].rstrip() + "…"


def _name(inp: dict[str, Any]) -> str:
    p = inp.get("file_path") or inp.get("path") or inp.get("notebook_path") or ""
    return os.path.basename(str(p)) or "a file"


# What the phone passes to the watch. Longer commands keep their start and their end: the watch's
# "Are you sure?" screen shows the end, where an appended "; rm -rf …" would be.
WATCH_CHARS = 120
_HALF = (WATCH_CHARS - 3) // 2
# The server accepts this much detail; the risk check reads all of it.
DETAIL_CHARS = 2000


def _path(inp: dict[str, Any]) -> str:
    p = str(inp.get("file_path") or inp.get("path") or inp.get("notebook_path") or "a file")
    home = os.path.expanduser("~")
    return "~" + p[len(home):] if p.startswith(home + "/") else p


def approval_title(tool: str, inp: dict[str, Any]) -> str:
    """What the watch shows: the real command or path, never Claude's own description of it
    (review 2026-12-12, F2: text in a repo could make a bad command read "Run the tests")."""
    if tool == "Bash":
        cmd = " ".join(str(inp.get("command") or "").split())
        if len(cmd) > WATCH_CHARS - 5:
            cmd = cmd[:_HALF - 5].rstrip() + " … " + cmd[-_HALF:].lstrip()
        return "Run: " + cmd
    if tool in ("Write", "Edit", "MultiEdit", "NotebookEdit"):
        return clip(f"Edit {_path(inp)}", WATCH_CHARS)
    if tool == "WebFetch":
        return clip(f"Open {urlparse(str(inp.get('url', ''))).netloc or 'a web page'}", 60)
    if tool == "WebSearch":
        return clip(f"Search the web: {inp.get('query', '')}", 60)
    return clip(f"Use {tool}", 60)


def approval_detail(tool: str, inp: dict[str, Any]) -> str:
    """The whole request, for the server's risk check (it was cut at 300 characters, F3)."""
    if tool == "Bash":
        return clip(inp.get("command", ""), DETAIL_CHARS)
    if "file_path" in inp:
        return clip(inp["file_path"], DETAIL_CHARS)
    if "url" in inp:
        return clip(inp["url"], DETAIL_CHARS)
    return clip(str(inp), DETAIL_CHARS)


def progress_step(tool: str, inp: dict[str, Any]) -> str:
    if tool == "Read":
        return clip(f"Reading {_name(inp)}", 60)
    if tool in ("Write", "Edit", "MultiEdit", "NotebookEdit"):
        return clip(f"Editing {_name(inp)}", 60)
    if tool in ("Grep", "Glob"):
        return "Searching files"
    if tool == "Bash":
        return clip(f"Running: {inp.get('description') or inp.get('command', '')}", 60)
    if tool in ("WebFetch", "WebSearch"):
        return "Looking on the web"
    if tool == "TodoWrite":
        return "Planning"
    return clip(f"Using {tool}", 60)


def split_summary(result: str) -> tuple[str, str]:
    """(summary for the watch, full answer). The prompt asks Claude Code to end with
    "Summary: ...". Falls back to the first sentence."""
    lines = (result or "").rstrip().splitlines()
    for i in range(len(lines) - 1, -1, -1):
        line = lines[i].strip().lstrip("*_").strip()
        if line.lower().startswith(SUMMARY_PREFIX.lower()):
            summary = line[len(SUMMARY_PREFIX):].strip(" *_")
            answer = "\n".join(lines[:i] + lines[i + 1:]).strip()
            return clip(summary, 90), answer or summary
    text = (result or "").strip()
    first = text.split("\n", 1)[0].split(". ", 1)[0]
    return clip(first or "Done", 90), text or "Done"
