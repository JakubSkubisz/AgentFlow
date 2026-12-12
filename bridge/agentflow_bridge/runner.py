"""Runs one Claude Code task with the Claude Agent SDK (ADR 0009).

Permissions use Claude Code's own system, never bypassed: mode acceptEdits (file edits
inside the task's folder run freely, as the user chose), everything else that Claude
Code would ask about goes to can_use_tool, which relays the prompt to the user's watch
and waits for Allow / Deny. No answer within the server's window = deny."""
from __future__ import annotations

import asyncio
import logging
import time
from typing import Any, Callable

from claude_agent_sdk import (
    AssistantMessage,
    ClaudeAgentOptions,
    ClaudeSDKClient,
    PermissionResultAllow,
    PermissionResultDeny,
    ResultMessage,
    ToolUseBlock,
)

from . import fmt
from .config import Config
from .credentials import NoCredentials, claude_env

log = logging.getLogger("agentflow.bridge")

APPEND_PROMPT = """You are being driven from AgentFlow: the user spoke this request into their \
Garmin watch, so it is a speech-to-text transcript that may contain small recognition errors. \
They can't see your work while you go; each command that needs permission is shown on the \
watch as a short line for Allow / Deny, so keep commands focused and well described. \
Stay inside the current folder. When you finish, reply with a brief report, and make its \
last line exactly "Summary: " followed by at most 10 words for the watch screen."""

# Never allowed, whatever the user taps (Claude Code deny rules apply in every mode).
DENY_RULES = ["Bash(sudo *)", "Bash(git push *)", "Bash(rm -rf /*)", "Bash(curl * | sh*)"]

STEP_EVERY_S = 2.0


class TaskRun:
    def __init__(self, cfg: Config, server, task: dict[str, Any],
                 client_factory: Callable[..., Any] = ClaudeSDKClient, env_factory=claude_env):
        self.cfg, self.server, self.task = cfg, server, task
        self.tid: str = task["id"]
        self._client_factory = client_factory
        self._env_factory = env_factory
        self.denied: str | None = None
        self.cancelled = False
        self._last_step = 0.0

    async def can_use_tool(self, tool: str, inp: dict[str, Any], ctx) -> Any:
        title, detail = fmt.approval_title(tool, inp), fmt.approval_detail(tool, inp)
        aid = await self.server.request_approval(self.tid, tool, title, detail)
        if aid is None:
            self.cancelled = True
            return PermissionResultDeny(message="The task was cancelled.", interrupt=True)
        log.info("task %s: approval %s requested (%s)", self.tid[:8], aid[:8], tool)
        decision = await self.server.wait_approval(aid)
        log.info("task %s: approval %s %s", self.tid[:8], aid[:8], decision)
        if decision == "allowed":
            return PermissionResultAllow(updated_input=inp)
        if decision == "cancelled":
            self.cancelled = True
            return PermissionResultDeny(message="The task was cancelled.", interrupt=True)
        self.denied = title
        why = "denied it on their watch" if decision == "denied" else "didn't answer in time"
        return PermissionResultDeny(message=f"The user {why}. Stop here.", interrupt=True)

    def options(self, cwd, env) -> ClaudeAgentOptions:
        return ClaudeAgentOptions(
            cwd=str(cwd),
            model=self.cfg.model,
            permission_mode="acceptEdits",
            can_use_tool=self.can_use_tool,
            disallowed_tools=DENY_RULES,
            setting_sources=[],          # the user's own allow rules must not skip the watch
            system_prompt={"type": "preset", "preset": "claude_code", "append": APPEND_PROMPT},
            max_turns=self.cfg.max_turns,
            max_budget_usd=self.cfg.max_budget_usd,
            env=env,
        )

    async def _step(self, client, tool: str, inp: dict[str, Any]) -> None:
        now = time.monotonic()
        if now - self._last_step < STEP_EVERY_S:
            return
        self._last_step = now
        try:
            if await self.server.progress(self.tid, fmt.progress_step(tool, inp)) == "cancelled":
                self.cancelled = True
                await client.interrupt()
        except Exception as e:     # progress is best effort
            log.warning("task %s: progress failed: %s", self.tid[:8], e)

    async def run(self) -> None:
        cwd = self.cfg.projects.get(self.task.get("project") or "")
        if cwd is None:
            await self.server.finish(self.tid, ok=False, error="That folder isn't allowed on the Mac.")
            return
        try:
            env = self._env_factory()
        except NoCredentials as e:
            log.warning("task %s: %s", self.tid[:8], e)
            await self.server.finish(self.tid, ok=False, error="Claude sign-in needed on the Mac.")
            return
        result: ResultMessage | None = None
        try:
            async with asyncio.timeout(self.cfg.task_timeout_s):
                async with self._client_factory(options=self.options(cwd, env)) as client:
                    await client.query(self.task["prompt"])
                    async for m in client.receive_response():
                        if isinstance(m, AssistantMessage):
                            for b in m.content:
                                if isinstance(b, ToolUseBlock):
                                    await self._step(client, b.name, b.input)
                        elif isinstance(m, ResultMessage):
                            result = m
        except TimeoutError:
            await self.server.finish(self.tid, ok=False, error="Took too long. Stopped.",
                                     cost_usd=getattr(result, "total_cost_usd", None), model=self.cfg.model)
            return
        except Exception as e:
            log.exception("task %s: Claude Code failed", self.tid[:8])
            await self.server.finish(self.tid, ok=False, error=fmt.clip(f"Claude Code failed: {type(e).__name__}", 120))
            return
        await self.report(result)

    async def report(self, r: ResultMessage | None) -> None:
        cost = getattr(r, "total_cost_usd", None)
        if self.cancelled:
            await self.server.finish(self.tid, ok=False, error="Cancelled.", cost_usd=cost, model=self.cfg.model)
            return
        if self.denied:
            await self.server.finish(self.tid, ok=False, error=fmt.clip(f"Stopped: you denied “{self.denied}”", 120),
                                     cost_usd=cost, model=self.cfg.model)
            return
        if r is None:
            await self.server.finish(self.tid, ok=False, error="Claude Code stopped without a result.")
            return
        if r.subtype == "success" and not r.is_error:
            summary, answer = fmt.split_summary(r.result or "")
            await self.server.finish(self.tid, ok=True, summary=summary, answer=answer,
                                     cost_usd=cost, model=self.cfg.model)
            return
        reasons = {
            "error_max_turns": "Stopped: too many steps.",
            "error_max_budget_usd": f"Stopped at the ${self.cfg.max_budget_usd:g} limit.",
        }
        err = reasons.get(r.subtype, "Claude Code stopped with an error.")
        if r.api_error_status in (401, 403):
            err = "Claude sign-in on the Mac was refused."
        await self.server.finish(self.tid, ok=False, error=err, cost_usd=cost, model=self.cfg.model)
