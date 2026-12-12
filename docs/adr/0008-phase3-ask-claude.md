# ADR 0008: Phase 3 starts with "Ask Claude", before Phase 2

- Status: accepted. The user asked for Phase 3 on 2026-12-12 ("lets work on phase 3"), which makes it an approved exception to the phase order, as ADR 0002 was.
- Context:
  - Phase 2 (transcript cleanup) is not done.
  - The watch's Ask flow was a timed preview with sample data.
  - The roadmap's Phase 3 is a provider-independent agent adapter with task states, with Claude as the first provider.

## Decision
- **Ask Claude is real.** On the watch, Review → Ask → Claude does the following:
  1. The phone sends the **original transcript**, unchanged, to `POST /v0/tasks`. Phase 2 cleanup doesn't exist yet, so nothing can change the user's intent.
  2. The server asks Claude.
  3. The watch shows a short answer of about 90 characters at most.
  4. The full Markdown answer is stored in the Thought's `result` on the phone.
- **Ask Claude Code stays a labelled preview** until the desktop bridge (Phase 4).
- **Adapter** (`backend/app/agents/`):
  - `Agent.run(prompt) -> AgentResult(summary, answer, provider, model, is_mock)` or `AgentError(public message)`.
  - Providers: `ClaudeAgent`, and `MockAgent`, which is labelled `[MOCK]` and used in tests.
  - Task states: queued → running → completed | failed | cancelled; awaiting_approval is reserved for Phase 4.
  - A bounded worker pool runs the tasks (2 workers).
  - Tasks cut off by a restart are marked failed at startup.
- **Claude call:**
  - One Messages API request with the official `anthropic` Python SDK.
  - Model `claude-opus-5-5`, effort `low` (spoken questions are chat-like), set with `AGENTFLOW_CLAUDE_MODEL` / `AGENTFLOW_CLAUDE_EFFORT`.
  - Structured output: `{watch, answer}`.
  - Server-side refusal fallback (`fallbacks: "default"`).
  - SDK retries: 2. Timeout: 60 s.
  - Claude has no tools. It is told it cannot take actions, so a request like "remind me…" gets written help instead.
- **Credentials (server only, never in watch or phone binaries):**
  - Preferred: a Claude Console browser sign-in (`ant auth login`). No key is created or stored in the repo.
  - Alternative: `ANTHROPIC_API_KEY` in `backend/.env`, which is gitignored.
  - A claude.ai Pro/Max chat subscription can't be used for API calls. Phase 4's bridge will use the Mac's own Claude Code login for Claude Code tasks.
- **Security:**
  - New scope `agent:ask`. New pairings get it; existing devices get it only with `agentflow-admin.sh grant <device> agent:ask`. On 2026-12-12 only the iPhone was granted it, because the watch never calls the server for Ask.
  - Idempotency key: a retried create returns the same task and never runs, or bills, a second time.
  - Limits: prompt ≤ 4000 characters; 60 tasks per hour per device (cost guard); the general per-minute limiter also applies.
  - Devices are isolated from each other (404).
  - Every task is audited: created / completed / failed / cancelled / erased. Audit rows carry sizes, never text.
- **Privacy (as ADR 0007):**
  - The phone acknowledges the answer (`POST /v0/tasks/{id}/ack`), and the server erases the prompt, summary and answer.
  - Unacknowledged text is erased after the transcript retention window (24 h).
  - The admin `tasks` command never prints text.
- **Bounded waits:**
  - The phone polls for at most 90 s and gives up after 5 failed polls in a row; then it cancels the task and tells the watch.
  - The watch gives up at 100 s.
  - Back on the watch cancels the task, and a late answer is dropped.

## Consequences
- The text of a question now goes to Anthropic (in addition to the audio going to OpenAI). This belongs in the privacy notice before anyone else uses the app.
- Phase 2 still has to come before any cleaned text is sent anywhere, and the original transcript stays the one that is sent.
- Answers cost money per request. The hourly cap is a guard, not a budget.
