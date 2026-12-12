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
]
_RX = re.compile("|".join(_RISKY_BASH), re.IGNORECASE)


def is_risky(tool: str, detail: str) -> bool:
    if tool == "Bash":
        return bool(_RX.search(detail or ""))
    # Edits inside the folder are already allowed by Claude Code (acceptEdits); anything
    # else that reaches the watch (e.g. a write outside the folder) is treated as risky.
    return tool not in ("Read", "Glob", "Grep")


def always_rule(tool: str, detail: str) -> str | None:
    """The exact Claude Code allow rule for 'Always allow', or None if not offered."""
    cmd = (detail or "").strip()
    if tool != "Bash" or is_risky(tool, cmd) or not cmd or len(cmd) > 200:
        return None
    if any(c in cmd for c in "\n\r*()`$;&|<>"):
        return None      # only plain single commands: nothing a pattern could stretch
    return f"Bash({cmd})"
