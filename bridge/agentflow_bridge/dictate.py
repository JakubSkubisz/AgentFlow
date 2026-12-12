"""Dictate into the Mac (Phase 2, ADR 0011): put the user's words where the cursor is.

The text is copied to the clipboard (`pbcopy`) and pasted with Cmd+V through System Events
(`osascript`), which needs the Accessibility permission for the app running the bridge.
Without it the words stay on the clipboard and the watch says so. The text is joined into
one line and Return is never pressed, so dictating into a terminal can't run anything."""
from __future__ import annotations

import asyncio
import logging
import os
import secrets
from pathlib import Path

log = logging.getLogger("agentflow.bridge")

PASTE = 'tell application "System Events" to keystroke "v" using command down'


def one_line(text: str) -> str:
    return " ".join(text.split())


async def _run(*cmd: str, stdin: bytes | None = None) -> int:
    p = await asyncio.create_subprocess_exec(*cmd, stdin=asyncio.subprocess.PIPE,
                                             stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.PIPE)
    try:
        async with asyncio.timeout(10):
            _, err = await p.communicate(stdin)
    except TimeoutError:
        p.kill()
        await p.wait()
        return -1
    if p.returncode and err:
        # macOS's reason, e.g. "not allowed to send keystrokes" (Accessibility) or
        # "Not authorized to send Apple events" (Automation). Never contains the dictated text.
        log.warning("%s refused: %s", cmd[0], err.decode(errors="replace").strip()[:200])
    return p.returncode


APP_DIR = Path("~/.agentflow").expanduser()


async def _app_paste(wait_s: float = 3.0) -> str | None:
    """Ask the AgentFlow menu-bar app to press ⌘V (ADR 0017). macOS gives the Accessibility
    permission to the app, not to this helper, so the app does the keystroke. Returns 'typed',
    'denied', or None when no app answers (the helper was started from Terminal)."""
    if not os.environ.get("AGENTFLOW_PARENT_PID"):
        return None
    nonce = secrets.token_hex(8)
    req, res = APP_DIR / "paste-request", APP_DIR / "paste-result"
    res.unlink(missing_ok=True)
    fd = os.open(req, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write(nonce)
    for _ in range(int(wait_s / 0.1)):
        await asyncio.sleep(0.1)
        try:
            got = res.read_text().split()
        except OSError:
            continue
        if len(got) == 2 and got[0] == nonce:
            res.unlink(missing_ok=True)
            return got[1]
    req.unlink(missing_ok=True)
    return None


async def type_at_cursor(text: str) -> str:
    """'typed' | 'copied' (paste not allowed) | 'failed'."""
    line = one_line(text)
    if not line or await _run("pbcopy", stdin=line.encode()) != 0:
        return "failed"
    by_app = await _app_paste()
    if by_app == "typed":
        return "typed"
    if by_app == "denied":
        log.warning("AgentFlow app isn't allowed to type (Accessibility)")
        return "copied"
    return "typed" if await _run("osascript", "-e", PASTE) == 0 else "copied"
