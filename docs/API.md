# API (v0 — Phase 0)

Machine-readable contract: [`protocol/openapi.v0.json`](../protocol/openapi.v0.json).
Regenerate after changing routes:
```bash
cd backend && uv run python -c "import json,tempfile;from pathlib import Path;from app.config import Settings;from app.main import create_app;from app.transcription import MockTranscriber;a=create_app(Settings(database_url='sqlite://',data_dir=Path(tempfile.mkdtemp())),MockTranscriber());Path('../protocol/openapi.v0.json').write_text(json.dumps(a.openapi(),indent=2))"
```
All endpoints except `/healthz` require `X-Forwarded-Proto: https` (set by the tunnel).
Authenticated endpoints need `Authorization: Bearer <token>`.

| Method & path | Auth | Body | Notes |
|---|---|---|---|
| `POST /v0/pairing/start` | — | `{device_label, device_model}` | → `{pairing_id, code, claim_secret, expires_in_s}` |
| `POST /v0/pairing/claim` | — | `{pairing_id, claim_secret}` | → `{status:"pending"}` or `{status:"paired", token, device_id}` (once) |
| `POST /v0/recordings` | audio:upload | `{source, container, codec, sample_rate, channels}` + `Idempotency-Key` header | → recording + limits |
| `PUT /v0/recordings/{id}/chunks/{seq}` | audio:upload | raw bytes | 409 on conflicting replay, 413 over limit |
| `POST /v0/recordings/{id}/chunks/{seq}/b64` | audio:upload | `{data: base64}` | fallback |
| `POST /v0/recordings/{id}/complete` | audio:upload | `{chunk_count, total_bytes?, client_duration_s?, client_meta?}` | → `{status, transcript, duration_s, …}`; 409 missing chunks, 422 invalid audio, 502 STT failure (retryable) |
| `GET /v0/recordings/{id}` | audio:upload | — | status poll |
| `POST /v0/recordings/{id}/ack` | audio:upload | — | client has stored the transcript → server erases the text, keeps metadata (ADR 0007); idempotent; 409 if not completed. Responses include `transcript_erased` |
| `POST /v0/tasks` | agent:ask | `{agent:"claude", prompt, recording_id?}` + `Idempotency-Key` header | → task `{id, status, summary, answer, error, model, is_mock, erased}`; 413 prompt > 4000 chars, 429 over 60/hour (ADR 0008) |
| `GET /v0/tasks/{id}` | agent:ask | — | status poll: queued → running → completed / failed / cancelled |
| `POST /v0/tasks/{id}/cancel` | agent:ask | — | queued/running → cancelled; a late answer is dropped |
| `POST /v0/tasks/{id}/ack` | agent:ask | — | client stored the answer → server erases prompt and answer; 409 if not finished |
| `POST /v0/diagnostics/echo` | diagnostics | raw bytes (≤256 KB) | → `{received_bytes, sha256, …}` |
| `POST /v0/diagnostics/echo-b64` | diagnostics | `{data}` | |
| `POST /v0/diagnostics/report` | diagnostics | JSON object ≤32 KB | stored in audit log |

Supported formats: `ogg/opus`, `wav/lpcm` (watch), `m4a/aac` (phone).

## Claude Code tasks and the desktop bridge (Phase 4, ADR 0009)
- `POST /v0/tasks` with `{"agent": "claude_code", "prompt", "project"}`. 503 `mac_offline` when no bridge heartbeat in 60 s; 422 for a folder the bridge didn't list. Without `project`, the first folder.
- `GET /v0/tasks/projects` → `{online, projects}`: the folders Claude Code may use on this account's Mac, first = default (scope `agent:ask`, ADR 0027). The phone matches "Claude Code in <folder>, …" against them.
- `GET /v0/tasks/{id}` adds `project`, `step` (latest progress line), `cost_usd`, and `approval {id, tool, title, detail, expires_in_s}` while Claude Code waits for permission. Unanswered approvals are denied after 300 s (`limits.approval_ttl_s`; 120 s before ADR 0027).
- `POST /v0/tasks/{id}/approvals/{aid}` `{"decision": "allow" | "deny"}` (scope `agent:ask`). Repeating the same answer is fine; a different answer, or one after expiry, returns 409.
- Bridge only (scope `bridge:run`): `POST /v0/bridge/heartbeat`, `POST /v0/bridge/claim` (long-poll, 204 when idle), `GET /v0/bridge/tasks/{id}`, `POST /v0/bridge/tasks/{id}/progress`, `POST /v0/bridge/tasks/{id}/approvals`, `GET /v0/bridge/approvals/{aid}` (long-poll), `POST /v0/bridge/tasks/{id}/finish`.

## Phase 2: cleanup, word list, Type on Mac (ADR 0011)
- `POST /v0/recordings` accepts `vocabulary`: up to 50 strings of 1–40 characters, used as spelling hints and erased with the transcript.
- Recording responses add `cleaned` (a tidied copy, or null) and `cleanup` (`cleaned` | `unchanged` | `rejected` | `failed`). `transcript` is always the original.
- `POST /v0/tasks` accepts `"agent": "dictate"`: the user's bridge pastes the text at the Mac's cursor. Returns 503 `mac_offline` if no bridge is connected.

## Phase 5: accounts and approvals (ADR 0012)
- `POST /v0/auth/email/start` `{email}` → `{"sent": true}` (always). Returns 429 when rate limited.
- `POST /v0/auth/email/verify` `{email, code, device_label, device_model}` → `{account_id, device_id, token, token_ttl_days, new_account}`.
  - Errors: 401 `wrong_code`, 410 `code_expired`, 429 `too_many_tries`.
  - An optional pre-account `Authorization` header moves that phone's earlier devices into the account.
- `GET /v0/account` (scope `account:manage`) → `{account_id, risky_mode, devices[], allow_rules[]}`.
- `PUT /v0/account/settings` `{risky_mode: confirm|block}`.
- `DELETE /v0/account/devices/{id}`, `DELETE /v0/account/allow-rules/{id}`.
- `POST /v0/pairing/start` now takes an optional `kind: watch|mac`. `POST /v0/pairing/confirm` `{code}` is called by the signed-in phone and returns `{kind, label}`.
- `POST /v0/tokens/rotate` → `{token, token_ttl_days}`. The old token stops after 5 minutes.
- Approvals in a task view add `risky` and `can_always`.
- `POST /v0/tasks/{id}/approvals/{aid}` takes `decision: allow|deny|always` and `sure: bool`.
  - Returns 409 `confirm_risky` for a risky allow without `sure`.
  - Returns 422 `always_not_offered` when Always isn't offered for that prompt.
- Bridge: `claim` adds `allow` (exact rules for that folder). An approval can come back `blocked`.

## Daily speech-to-text limit (ADR 0014)
- `POST /v0/recordings` and `POST /v0/recordings/{id}/complete` may return 429 `{"detail": {"code": "daily_limit", "used_minutes", "limit_minutes"}}`. On complete, the upload is kept, so it can be retried later.
- `GET /v0/account` adds `transcription: {used_minutes, limit_minutes, window_hours: 24}`.

## Webhooks from the phone (ADR 0018)
- The iPhone POSTs to the user's own HTTPS address. Signing follows Standard Webhooks:
  `webhook-id`, `webhook-timestamp`, `webhook-signature: v1,…`.
- Body: `{"type": "thought.saved" | "agent.result" | "test", "timestamp", "data", "text"}`.
- Dev-only receiver: `POST /v0/dev/webhook-test`. It returns 404 unless `AGENTFLOW_DEV_WEBHOOK_INBOX=1` and logs only the delivery's shape.

## Connect Notion (ADR 0019)
- `POST /v0/integrations/notion/start` (account scope) → `{authorize_url}`
- `GET /v0/integrations/notion/callback` → 302 to `agentflow://notion?handoff=…` or `?error=expired|declined|failed`
- `POST /v0/integrations/notion/claim {handoff}` → `{access_token, refresh_token, workspace_name, workspace_id, bot_id}` (once, same device)
- `POST /v0/integrations/notion/refresh {refresh_token}` → the same fields
- Without `NOTION_CLIENT_ID` and `NOTION_CLIENT_SECRET`: 503 `notion_not_configured`.

## MCP server and Sync Thoughts (ADR 0020)
- AI apps: `POST /mcp` (Streamable HTTP; tools `search_thoughts` (meaning + words, ADR 0022), `recent_thoughts`, `get_thought`, `add_thought` (opt-in, ADR 0022)), plus OAuth: `/authorize`, `/token`, `/register`, `/revoke`, `/.well-known/oauth-authorization-server`, `/.well-known/oauth-protected-resource/mcp`.
- Approval page: `GET /oauth/approve?req=…` shows a 6-digit code; `GET /oauth/approve/status?req=…`.
- Phone (account scope):
  - `GET|PUT /v0/sync {on}` (GET also returns `ai_notes`)
  - `PUT /v0/sync/ai-notes {on}` (409 `sync_off` when sync is off)
  - `GET /v0/thoughts/inbox` (notes AI apps added, not yet on the phone)
  - `POST /v0/thoughts/inbox/ack {ids}` (at most 50)
  - `PUT|DELETE /v0/thoughts/{uuid}` (`destination`: note, claude, claude_code, mac, notion or reminder, ADR 0026)
  - `POST /v0/mcp/lookup {code}`
  - `POST /v0/mcp/decide {approval_id, allow}`
  - `GET /v0/mcp/apps`
  - `DELETE /v0/mcp/apps/{client_id}`
