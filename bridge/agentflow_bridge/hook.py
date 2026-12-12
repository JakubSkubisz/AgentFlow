"""Claude Code PermissionRequest hook (ADR 0009). Standard library only.

Claude Code runs this, with the event JSON on stdin, whenever it would ask the user for
permission. It hands the request to the bridge over a private Unix socket (the bridge
relays it to the watch and waits), then prints Claude Code's documented decision object.
Anything unexpected, including no answer, is a deny: the hook can only fail closed.

Usage (set by the bridge in --settings): python hook.py <socket path>"""
from __future__ import annotations

import json
import socket
import sys

WAIT_S = 280  # under the hook timeout the bridge sets (300 s); the server expires prompts at 120 s


def decision(behavior: str, message: str = "") -> dict:
    d: dict = {"behavior": behavior}
    if behavior == "deny":
        d.update(message=message or "Not approved.", interrupt=True)
    return {"hookSpecificOutput": {"hookEventName": "PermissionRequest", "decision": d}}


def ask_bridge(sock_path: str, event: dict) -> dict:
    req = {"tool_name": event.get("tool_name", ""), "tool_input": event.get("tool_input") or {}}
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(WAIT_S)
        s.connect(sock_path)
        s.sendall(json.dumps(req).encode() + b"\n")
        buf = b""
        while not buf.endswith(b"\n"):
            chunk = s.recv(4096)
            if not chunk:
                break
            buf += chunk
    return json.loads(buf or b"{}")


def main(argv: list[str]) -> int:
    try:
        event = json.load(sys.stdin)
        reply = ask_bridge(argv[1], event)
        if reply.get("behavior") == "allow":
            out = decision("allow")
        else:
            out = decision("deny", str(reply.get("message", "")))
    except Exception as e:  # fail closed
        out = decision("deny", f"AgentFlow couldn't reach the watch ({type(e).__name__}). Stop here.")
    print(json.dumps(out))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
