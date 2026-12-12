"""python -m agentflow_bridge  (scripts/run-bridge.sh)"""
from __future__ import annotations

import asyncio
import logging
import sys

import httpx

from . import config
from .api import Server
from .runner import TaskRun

log = logging.getLogger("agentflow.bridge")
HEARTBEAT_S = 20


async def heartbeat(server: Server, names: list[str]) -> None:
    while True:
        try:
            await server.heartbeat(names)
        except Exception as e:
            log.warning("heartbeat failed: %s", e)
        await asyncio.sleep(HEARTBEAT_S)


async def main() -> int:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s")
    cfg = config.load()
    server = Server(cfg.server, cfg.token())
    names = list(cfg.projects)
    log.info("bridge up: server %s, folders %s, model %s, cap $%g/task",
             cfg.server, ", ".join(f"{n}={p}" for n, p in cfg.projects.items()), cfg.model, cfg.max_budget_usd)
    hb = asyncio.create_task(heartbeat(server, names))
    backoff = 1.0
    try:
        while True:
            try:
                task = await server.claim()
                backoff = 1.0
            except httpx.HTTPStatusError as e:
                if e.response.status_code in (401, 403):
                    log.error("server refused the bridge token (%s); reissue it", e.response.status_code)
                    return 2
                log.warning("claim failed: %s", e)
                task = None
                await asyncio.sleep(backoff)
                backoff = min(backoff * 2, 60)
            except httpx.HTTPError as e:
                log.warning("server unreachable: %s", e)
                await asyncio.sleep(backoff)
                backoff = min(backoff * 2, 60)
                continue
            if task:
                log.info("task %s: claimed (folder %s)", task["id"][:8], task.get("project"))
                await TaskRun(cfg, server, task).run()
                log.info("task %s: done", task["id"][:8])
    finally:
        hb.cancel()
        await server.close()


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
