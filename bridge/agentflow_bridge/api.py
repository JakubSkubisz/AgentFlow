"""The bridge's HTTPS client for the AgentFlow server (bridge:run scope only)."""
from __future__ import annotations

from typing import Any, Optional

import httpx


class Server:
    def __init__(self, base: str, token: str, client: Optional[httpx.AsyncClient] = None):
        self._c = client or httpx.AsyncClient(
            base_url=base, headers={"Authorization": f"Bearer {token}"}, timeout=httpx.Timeout(40.0, connect=10.0))

    def use_token(self, token: str) -> None:
        self._c.headers["Authorization"] = f"Bearer {token}"

    async def rotate(self) -> str:
        return (await self._post("/v0/tokens/rotate")).json()["token"]

    async def close(self) -> None:
        await self._c.aclose()

    async def _post(self, path: str, body: Optional[dict] = None) -> httpx.Response:
        r = await self._c.post(path, json=body or {})
        r.raise_for_status()
        return r

    async def heartbeat(self, projects: list[str]) -> None:
        await self._post("/v0/bridge/heartbeat", {"projects": projects})

    async def claim(self) -> Optional[dict[str, Any]]:
        r = await self._post("/v0/bridge/claim")
        return None if r.status_code == 204 else r.json()

    async def status(self, task_id: str) -> str:
        r = await self._c.get(f"/v0/bridge/tasks/{task_id}")
        r.raise_for_status()
        return r.json()["status"]

    async def progress(self, task_id: str, step: str) -> str:
        return (await self._post(f"/v0/bridge/tasks/{task_id}/progress", {"step": step})).json()["status"]

    async def request_approval(self, task_id: str, tool: str, title: str, detail: str) -> Optional[str]:
        """Approval id, or None when the task already ended (cancelled)."""
        r = await self._c.post(f"/v0/bridge/tasks/{task_id}/approvals",
                               json={"tool": tool, "title": title, "detail": detail})
        if r.status_code == 409:
            return None
        r.raise_for_status()
        return r.json()["id"]   # a "blocked" one answers at once through wait_approval

    async def wait_approval(self, approval_id: str) -> str:
        """Long-polls until the user decides: allowed | denied | expired | cancelled | blocked."""
        while True:
            r = await self._c.get(f"/v0/bridge/approvals/{approval_id}")
            r.raise_for_status()
            st = r.json()["status"]
            if st != "pending":
                return st

    async def finish(self, task_id: str, **body: Any) -> None:
        self.last_finish = body          # for the menu-bar status (status.py)
        await self._post(f"/v0/bridge/tasks/{task_id}/finish", body)
