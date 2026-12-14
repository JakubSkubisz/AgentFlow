"""Which permission prompts count as risky (Phase 5, ADR 0012).

Risky prompts get a second "Are you sure?" on the watch, or are refused outright if the
user chose that on the phone, and can never be "always allowed". Deliberately broad:
a false alarm costs one extra press."""
from __future__ import annotations

import re

_RISKY_BASH = [
    r"\brm\b", r"\brmdir\b", r"\bunlink\b", r"\bshred\b", r"\btruncate\b", r"\bdd\b", r"\bmkfs",
    r"\bsudo\b", r"\bsu\b", r"\bchmod\b", r"\bchown\b", r"\bkill(all)?\b", r"\bpkill\b",
    r"\bgit\s+(push|reset|clean|rebase|filter-branch|filter-repo|reflog|gc|restore|stash\s+(drop|clear))\b",
    r"\bgit\s+checkout\s+(--|\.)", r"\bgit\s+branch\s+-[dD]\b", r"\bgit\s+tag\s+-d\b",
    r"--force\b", r"\s-f\b", r"--hard\b", r"\bnpm\s+publish\b", r"\bpip\s+uninstall\b",
    r"\bbrew\s+uninstall\b", r"\bdocker\s+(rm|rmi|system\s+prune|volume\s+rm)\b",
    r"\bdrop\s+(table|database)\b", r"\bdelete\s+from\b",
    r"\b(curl|wget)\b.*\|\s*(sh|bash|zsh|python)", r"\beval\b", r"(^|[^>])>\s*[^>&\s]",
    r"\bmv\b", r"\bfind\b.*-delete\b", r"\bxargs\b", r"\bcrontab\b", r"\blaunchctl\b",
    r"\bssh\b", r"\bscp\b", r"\brsync\b.*--delete",
    # Review 2026-12-12 (F3): forms the first list missed.
    r"\bgit\b.*\s(push|reset|clean|rebase|filter-branch|filter-repo|reflog|gc|restore)\b",   # git -C dir push
    r"\bgh\s+(repo\s+(delete|archive|rename|edit)|release\s+delete|pr\s+merge|secret|api)\b",
    r"\bterraform\s+(apply|destroy|import|state)\b", r"\bkubectl\s+(delete|apply|drain|scale|exec)\b",
    r"\bhelm\s+(install|upgrade|uninstall|delete)\b", r"\bdocker\s+(push|login)\b",
    r"\b(cargo|yarn|pnpm|twine|poetry|gem|flit|hatch)\s+publish\b", r"\b(npm|yarn|pnpm)\s+(unpublish|deprecate)\b",
    r"\bcurl\b.*\s(-T|--upload-file|-d|--data[\w-]*|-F|--form|-X\s*(POST|PUT|DELETE|PATCH))\b",
    r"\bwget\b.*--(post|method|body)", r"\b(nc|ncat|netcat|socat|telnet|ftp|sftp)\b",
    r"\bsecurity\s+(find|dump|delete|export|add)", r"\bosascript\b", r"\bdefaults\s+(write|delete)\b",
    r"Library/(LaunchAgents|LaunchDaemons)", r"\b(tccutil|csrutil|spctl|pmset|networksetup|scutil|diskutil)\b",
    r"(\.env\b|id_rsa|id_ed25519|\.ssh/|\.aws/|\.netrc|\.npmrc|\.pypirc|credentials|keychain)",
    r"\b(bash|sh|zsh)\s+-c\b",
    # Inline code is fine for "print(2+2)" but not for code that deletes, writes or talks to the network.
    r"\b(python3?|node|perl|ruby|osascript|deno|bun)\s+(-c|-e|--eval)\b.*"
    r"(rmtree|remove|unlink|rename|system|subprocess|popen|exec|spawn|socket|urllib|requests|http|fetch|"
    r"write|open\(|chmod|kill)",
]
# The first approval screen fits about this much of a command. Anything longer counts as risky, so
# it always gets the "Are you sure?" screen, which shows the end of it: together they show it all.
WATCH_CHARS = 56
_RX = re.compile("|".join(_RISKY_BASH), re.IGNORECASE)
# Commands the bridge always sends to the watch (bridge/agentflow_bridge/runner.py ASK_RULES).
_ASKED_ALWAYS = {"rm", "rmdir", "mv", "cp", "sed", "find", "xargs"}


def is_risky(tool: str, detail: str) -> bool:
    if tool == "Bash":
        d = detail or ""
        # Too long to read on the watch, or cut short on the way here: never "just a quick OK".
        return len(d) > WATCH_CHARS or d.endswith("…") or bool(_RX.search(d))
    # Edits inside the folder are already allowed by Claude Code (acceptEdits); anything
    # else that reaches the watch (e.g. a write outside the folder) is treated as risky.
    return tool not in ("Read", "Glob", "Grep")


def always_rule(tool: str, detail: str) -> str | None:
    """The exact Claude Code allow rule for 'Always allow', or None if not offered."""
    cmd = (detail or "").strip()
    if tool != "Bash" or is_risky(tool, cmd) or not cmd or len(cmd) > 200:
        return None
    if any(c in cmd for c in "\n\r*()`$;&|<>\"'\\"):
        return None      # only plain single commands: nothing a pattern could stretch (ADR 0012: no quotes)
    if cmd.split()[0] in _ASKED_ALWAYS:
        return None      # the bridge's ask rules beat allow rules, so "Always" could never take effect
    return f"Bash({cmd})"
