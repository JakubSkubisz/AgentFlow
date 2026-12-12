"""Dictate into the Mac (Phase 2, ADR 0011): put the user's words where the cursor is.

The text is copied to the clipboard (`pbcopy`) and pasted with Cmd+V through System Events
(`osascript`), which needs the Accessibility permission for the app running the bridge.
Without it the words stay on the clipboard and the watch says so. The text is joined into
one line and Return is never pressed, so dictating into a terminal can't run anything."""
from __future__ import annotations

import asyncio

PASTE = 'tell application "System Events" to keystroke "v" using command down'


def one_line(text: str) -> str:
    return " ".join(text.split())


async def _run(*cmd: str, stdin: bytes | None = None) -> int:
    p = await asyncio.create_subprocess_exec(*cmd, stdin=asyncio.subprocess.PIPE,
                                             stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.DEVNULL)
    try:
        async with asyncio.timeout(10):
            await p.communicate(stdin)
    except TimeoutError:
        p.kill()
        await p.wait()
        return -1
    return p.returncode


async def type_at_cursor(text: str) -> str:
    """'typed' | 'copied' (paste not allowed) | 'failed'."""
    line = one_line(text)
    if not line or await _run("pbcopy", stdin=line.encode()) != 0:
        return "failed"
    return "typed" if await _run("osascript", "-e", PASTE) == 0 else "copied"
