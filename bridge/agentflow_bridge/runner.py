"""Runs one task with the user's own, unmodified Claude Code (ADR 0009).

`claude -p` runs in the task's allowlisted folder, signed in however the user signed it
in (Pro/Max plan or their own API key; AgentFlow never touches the credential). Claude
Code's own permission system decides, never bypassed: mode acceptEdits (file edits in the
folder run freely, as the user chose); anything else Claude Code would ask about goes to
a PermissionRequest hook (hook.py), which hands it to this process over a private Unix
socket; we relay it to the watch and wait. No answer within the server's window = deny.

--restricted: the user's own settings and allow rules are not loaded (so they can't skip
the watch), file tools are confined to the folder, bypassPermissions is refused.
--strict-mcp-config with no config: no MCP servers or connectors."""
from __future__ import annotations

import asyncio
import json
import logging
import os
import shlex
import shutil
import sys
import tempfile
import time
from pathlib import Path
from typing import Any, Optional

from . import claude_cli, dictate, fmt, hook, status
from .config import Config

log = logging.getLogger("agentflow.bridge")

APPEND_PROMPT = """You are being driven from AgentFlow: the user spoke this request into their \
Garmin watch, so it is a speech-to-text transcript that may contain small recognition errors. \
They can't see your work while you go; each command that needs permission is shown on the \
watch as a short line for Allow / Deny, so keep commands focused and well described. \
Stay inside the current folder. When you finish, reply with a brief report, and make its \
last line exactly "Summary: " followed by at most 10 words for the watch screen."""

# Ask Claude (ADR 0010): a plain question, no tools, structured answer for watch + phone.
ASK_PROMPT = """The user spoke this question into their Garmin watch; it is a speech-to-text \
transcript that may contain small recognition errors. Answer it. watch: the answer in at most \
12 words for a small watch screen. answer: the full answer in Markdown, concise. You cannot \
take actions; if asked to, say what the user could do."""
ASK_SCHEMA = {"type": "object", "properties": {"watch": {"type": "string"}, "answer": {"type": "string"}},
              "required": ["watch", "answer"], "additionalProperties": False}
ASK_BUDGET_USD = 0.25
ASK_TIMEOUT_S = 120

TOOLS = "Read,Edit,Write,Glob,Grep,Bash"
# Never allowed, whatever the user taps (deny rules come before every other check).
DENY_RULES = ["Bash(sudo *)", "Bash(git push *)", "Bash(rm -rf /*)", "Bash(curl * | sh*)"]
# acceptEdits also auto-approves rm, rmdir, mv, cp, mkdir, touch and sed inside the folder
# (Claude Code docs, permission modes). These "ask" rules send the ones that delete, move or
# overwrite back through the PermissionRequest hook to the watch (Phase 5, ADR 0012).
# Claude Code checks ask rules before allow rules, so an Always rule can't skip them.
ASK_RULES = ["Bash(rm *)", "Bash(rmdir *)", "Bash(mv *)", "Bash(cp *)", "Bash(sed *)",
             "Bash(find *-delete*)", "Bash(find *-exec*)", "Bash(xargs *)"]
HOOK_TIMEOUT_S = 300
STEP_EVERY_S = 2.0
LINE_LIMIT = 16 * 1024 * 1024


class TaskRun:
    def __init__(self, cfg: Config, server, task: dict[str, Any], claude: Optional[Path] = None,
                 typer=dictate.type_at_cursor):
        self.cfg, self.server, self.task = cfg, server, task
        self.tid: str = task["id"]
        self.claude = claude
        self.denied: Optional[str] = None
        self.cancelled = False
        self.model: Optional[str] = cfg.model
        self._last_step = 0.0
        self._ask_lock = asyncio.Lock()   # one prompt on the watch at a time
        self._proc: Optional[asyncio.subprocess.Process] = None
        self.ask = task.get("agent") == "claude"     # Ask Claude, not a Claude Code task
        self._typer = typer

    # -- permission prompts (from hook.py) --------------------------------------------

    async def decide(self, tool: str, inp: dict[str, Any]) -> dict[str, str]:
        async with self._ask_lock:
            if self.cancelled or self.denied:
                return {"behavior": "deny", "message": "The task is stopping."}
            title, detail = fmt.approval_title(tool, inp), fmt.approval_detail(tool, inp)
            aid = await self.server.request_approval(self.tid, tool, title, detail)
            if aid is None:
                self.cancelled = True
                return {"behavior": "deny", "message": "The task was cancelled."}
            log.info("task %s: approval %s requested (%s)", self.tid[:8], aid[:8], tool)
            status.approval(title)
            try:
                decision = await self.server.wait_approval(aid)
            finally:
                status.approval(None)
            log.info("task %s: approval %s %s", self.tid[:8], aid[:8], decision)
            if decision == "allowed":
                return {"behavior": "allow"}
            if decision == "cancelled":
                self.cancelled = True
                return {"behavior": "deny", "message": "The task was cancelled."}
            self.denied = title
            if decision == "blocked":
                return {"behavior": "deny", "message": "The user's settings block risky commands from the "
                        "watch. Don't run it; stop here and say what you would have run."}
            why = "denied it on their watch" if decision == "denied" else "didn't answer in time"
            return {"behavior": "deny", "message": f"The user {why}. Stop here."}

    async def _on_hook(self, reader: asyncio.StreamReader, writer: asyncio.StreamWriter) -> None:
        reply = {"behavior": "deny", "message": "Bad request."}
        try:
            req = json.loads(await reader.readline())
            reply = await self.decide(str(req.get("tool_name", "")), req.get("tool_input") or {})
        except Exception as e:
            log.warning("task %s: permission relay failed: %s", self.tid[:8], e)
            reply = {"behavior": "deny", "message": "AgentFlow couldn't reach the watch. Stop here."}
        finally:
            try:
                writer.write(json.dumps(reply).encode() + b"\n")
                await writer.drain()
                writer.close()
            except Exception:
                pass

    # -- the Claude Code process -------------------------------------------------------

    def ask_args(self) -> list[str]:
        a = [str(self.claude), "-p", "--output-format", "stream-json", "--verbose", "--restricted",
             "--tools", "", "--strict-mcp-config", "--no-session-persistence", "--max-turns", "3",
             "--max-budget-usd", f"{ASK_BUDGET_USD:g}", "--effort", "low",
             "--system-prompt", ASK_PROMPT, "--json-schema", json.dumps(ASK_SCHEMA)]
        if self.cfg.model:
            a += ["--model", self.cfg.model]
        return a

    def allow_rules(self) -> list[str]:
        rules = self.task.get("allow") or []
        return [r for r in rules if isinstance(r, str) and r.startswith("Bash(") and r.endswith(")")
                and len(r) <= 210 and not any(c in r[5:-1] for c in "\n\r*()`$;&|<>")][:50]

    def args(self, sock: str) -> list[str]:
        hook_cmd = f"{shlex.quote(sys.executable)} {shlex.quote(hook.__file__)} {shlex.quote(sock)}"
        settings = {
            # allow: exact commands the user chose "Always allow" for in this folder (Phase 5).
            # Claude Code applies deny rules before allow rules, so DENY_RULES still win.
            "permissions": {"deny": DENY_RULES, "ask": ASK_RULES, "allow": self.allow_rules()},
            "hooks": {"PermissionRequest": [{"matcher": "*", "hooks": [
                {"type": "command", "command": hook_cmd, "timeout": HOOK_TIMEOUT_S}]}]},
        }
        a = [str(self.claude), "-p", "--output-format", "stream-json", "--verbose",
             "--permission-mode", "acceptEdits", "--restricted", "--tools", TOOLS,
             "--strict-mcp-config", "--settings", json.dumps(settings),
             "--no-session-persistence", "--max-turns", str(self.cfg.max_turns),
             "--max-budget-usd", f"{self.cfg.max_budget_usd:g}",
             "--append-system-prompt", APPEND_PROMPT]
        if self.cfg.model:
            a += ["--model", self.cfg.model]
        return a

    async def _step(self, tool: str, inp: dict[str, Any]) -> None:
        now = time.monotonic()
        if now - self._last_step < STEP_EVERY_S:
            return
        self._last_step = now
        status.step(fmt.progress_step(tool, inp))
        try:
            if await self.server.progress(self.tid, fmt.progress_step(tool, inp)) == "cancelled":
                self.cancelled = True
                self._stop()
        except Exception as e:     # progress is best effort
            log.warning("task %s: progress failed: %s", self.tid[:8], e)

    def _stop(self) -> None:
        if self._proc and self._proc.returncode is None:
            self._proc.terminate()

    async def _end(self) -> None:
        """Stop Claude Code and wait for it to exit (kill after 5 s)."""
        if not self._proc or self._proc.returncode is not None:
            return
        self._proc.terminate()
        try:
            async with asyncio.timeout(5):
                await self._proc.wait()
        except TimeoutError:
            self._proc.kill()
            await self._proc.wait()

    async def _read(self, proc) -> tuple[Optional[dict], str]:
        result: Optional[dict] = None
        async def drain_err() -> str:
            tail = b""
            async for line in proc.stderr:
                tail = (tail + line)[-4000:]
            return tail.decode(errors="replace")
        err_task = asyncio.create_task(drain_err())
        async for raw in proc.stdout:
            try:
                ev = json.loads(raw)
            except ValueError:
                continue
            kind = ev.get("type")
            if kind == "system" and ev.get("subtype") == "init":
                self.model = ev.get("model") or self.model
                src = ev.get("apiKeySource")
                log.info("task %s: Claude Code started, model %s, billed to %s", self.tid[:8], self.model,
                         "the signed-in Claude plan" if src in (None, "none") else f"API key ({src})")
            elif kind == "assistant":
                for b in (ev.get("message") or {}).get("content") or []:
                    if isinstance(b, dict) and b.get("type") == "tool_use":
                        await self._step(b.get("name", ""), b.get("input") or {})
            elif kind == "result":
                result = ev
        await proc.wait()
        return result, await err_task

    async def dictate(self) -> None:
        """Type on Mac: no Claude involved."""
        if not self.cfg.dictation:
            await self.server.finish(self.tid, ok=False, error="Typing on this Mac is turned off.")
            return
        how = await self._typer(self.task["prompt"])
        log.info("task %s: dictation %s", self.tid[:8], how)
        if how == "typed":
            await self.server.finish(self.tid, ok=True, summary="Typed on your Mac",
                                     answer="Typed at the cursor on your Mac.")
        elif how == "copied":
            await self.server.finish(self.tid, ok=True, summary="Copied on Mac. Press ⌘V",
                                     answer="Copied to the Mac's clipboard. Allow Accessibility for the bridge "
                                            "(System Settings → Privacy & Security → Accessibility) to type automatically.")
        else:
            await self.server.finish(self.tid, ok=False, error="Couldn't type on the Mac.")

    async def run(self) -> None:
        if self.task.get("agent") == "dictate":
            await self.dictate()
            return
        tmp = tempfile.mkdtemp(prefix="af-")          # mode 0700: only this user
        cwd = Path(tmp) if self.ask else self.cfg.projects.get(self.task.get("project") or "")
        if cwd is None:
            shutil.rmtree(tmp, ignore_errors=True)
            await self.server.finish(self.tid, ok=False, error="That folder isn't allowed on the Mac.")
            return
        self.claude = self.claude or claude_cli.find(self.cfg.claude_path)
        if self.claude is None:
            log.warning("task %s: %s", self.tid[:8], claude_cli.INSTALL_HINT)
            shutil.rmtree(tmp, ignore_errors=True)
            await self.server.finish(self.tid, ok=False, error="Claude Code isn't installed on the Mac.")
            return
        sock = os.path.join(tmp, "s")
        relay = await asyncio.start_unix_server(self._on_hook, path=sock)
        result: Optional[dict] = None
        err = ""
        try:
            self._proc = await asyncio.create_subprocess_exec(
                *(self.ask_args() if self.ask else self.args(sock)), cwd=str(cwd), stdin=asyncio.subprocess.PIPE,
                stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE, limit=LINE_LIMIT)
            self._proc.stdin.write(self.task["prompt"].encode())   # stdin: never parsed as flags
            await self._proc.stdin.drain()
            self._proc.stdin.close()
            async with asyncio.timeout(ASK_TIMEOUT_S if self.ask else self.cfg.task_timeout_s):
                result, err = await self._read(self._proc)
        except TimeoutError:
            await self._end()
            await self.server.finish(self.tid, ok=False, error="Took too long. Stopped.", model=self.model)
            return
        except Exception as e:
            await self._end()
            log.exception("task %s: Claude Code failed", self.tid[:8])
            await self.server.finish(self.tid, ok=False, error=fmt.clip(f"Claude Code failed: {type(e).__name__}", 120))
            return
        finally:
            relay.close()
            shutil.rmtree(tmp, ignore_errors=True)
        await self.report(result, err)

    async def report(self, r: Optional[dict], stderr: str = "") -> None:
        cost = (r or {}).get("total_cost_usd")
        done = dict(cost_usd=cost, model=self.model)
        if self.cancelled:
            await self.server.finish(self.tid, ok=False, error="Cancelled.", **done)
            return
        if self.denied:
            await self.server.finish(self.tid, ok=False, error=fmt.clip(f"Stopped: you denied “{self.denied}”", 120), **done)
            return
        text = str((r or {}).get("result") or "")
        if r is None or r.get("is_error") or r.get("subtype") != "success":
            sub = (r or {}).get("subtype", "")
            reasons = {
                "error_max_turns": "Stopped: too many steps.",
                "error_max_budget_usd": f"Stopped at the ${ASK_BUDGET_USD if self.ask else self.cfg.max_budget_usd:g} limit.",
            }
            err = reasons.get(sub, "Claude Code stopped with an error.")
            blob = (text + " " + stderr).lower()
            if (r or {}).get("api_error_status") in (401, 403) or "/login" in blob or "not logged in" in blob:
                err = "Claude Code isn't signed in on the Mac."
            elif r is None:
                log.warning("task %s: no result; stderr: %s", self.tid[:8], fmt.clip(stderr, 300))
                err = "Claude Code stopped without a result."
            await self.server.finish(self.tid, ok=False, error=err, **done)
            return
        so = r.get("structured_output")
        if self.ask and isinstance(so, dict) and so.get("answer"):
            await self.server.finish(self.tid, ok=True, summary=fmt.clip(so.get("watch") or so["answer"], 90),
                                     answer=so["answer"], **done)
            return
        summary, answer = fmt.split_summary(text)
        await self.server.finish(self.tid, ok=True, summary=summary, answer=answer, **done)
