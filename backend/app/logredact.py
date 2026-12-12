"""Keep OAuth codes and handoffs out of the request log (ADR 0019).

uvicorn's access log prints the full path with its query string; for the Notion callback that
would include the one-time `code` and `state`. This filter drops the query from those lines."""
from __future__ import annotations

import logging

SENSITIVE_PREFIXES = ("/v0/integrations/notion/callback",)


class RedactQuery(logging.Filter):
    def filter(self, record: logging.LogRecord) -> bool:
        args = record.args
        if isinstance(args, tuple) and len(args) >= 3 and isinstance(args[2], str):
            path = args[2]
            if path.startswith(SENSITIVE_PREFIXES) and "?" in path:
                record.args = args[:2] + (path.split("?", 1)[0] + "?…",) + args[3:]
        return True


def install() -> None:
    log = logging.getLogger("uvicorn.access")
    if not any(isinstance(f, RedactQuery) for f in log.filters):
        log.addFilter(RedactQuery())
