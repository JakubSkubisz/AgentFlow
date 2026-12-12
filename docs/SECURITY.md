# Security

## Implemented (Phase 0)
| Control | Where |
|---|---|
| HTTPS only — backend on 127.0.0.1, TLS at Tailscale Funnel (ADR 0005; Cloudflare quick tunnel as fallback), `X-Forwarded-Proto: https` required | `security.require_https`, `scripts/run-backend.sh` |
| Device pairing: 6-digit code + per-request claim secret; confirmed server-side only (CLI), 5 min TTL, token delivered once | `api/pairing.py` |
| Scoped bearer tokens (`audio:upload`, `diagnostics`), SHA-256 hashed at rest, 30-day expiry, revocation per device | `security.py`, `cli revoke` |
| Per-device and per-IP (pairing) rate limits | `RateLimiter` |
| Idempotent recording creation (`Idempotency-Key`) | `api/recordings.py` |
| Chunk replay protection: identical replay accepted, conflicting replay rejected (sha256) | `_store_chunk` |
| Upload limits: 64 KB/chunk, 512 chunks, 2 MB total, 60 s duration | `config.Limits` |
| Cross-device isolation (404 on others' recordings) | `_own` |
| Raw audio deleted after transcription (default) / on validation failure; `purge-stale` for abandoned uploads | `complete`, `cli purge-stale` |
| Transcript text erased on the server once the phone acknowledges it; unacknowledged text erased after 24 h (`AGENTFLOW_TRANSCRIPT_RETENTION_HOURS`); metadata kept, audit row per erasure (ADR 0007) | `POST /v0/recordings/{id}/ack`, `purge_old_transcripts` |
| Agent tasks need scope `agent:ask` (granted per device); idempotent create; ≤4000-char prompts; 60 tasks/hour/device; prompt and answer erased on ack or after 24 h; audit rows carry sizes, never text (ADR 0008) | `api/tasks.py`, `cli grant` |
| No Claude credential on the server in production (`AGENTFLOW_AGENT=bridge`, ADR 0010): Ask Claude runs in the user's own Claude Code on their Mac (no tools), or straight from the phone with the user's own API key, kept only in the iPhone Keychain and sent only to api.anthropic.com. The server's own credential (`AGENTFLOW_AGENT=claude`) is for developer testing only | `api/tasks.py`, `ClaudeAccess.swift` |
| Claude Code tasks run in the user's own, unmodified Claude Code on their Mac, signed in by the user (ADR 0009). AgentFlow never handles a Claude credential. Folder allowlist only on the Mac (no home or `/`); `--restricted` (user allow rules not loaded, file tools confined, bypass refused); no MCP; deny rules for sudo, git push, `rm -rf /*`, `curl … \| sh`; $1 and 40-turn caps; 15 min timeout. Every other permission prompt goes to the watch through the PermissionRequest hook and waits; deny on expiry (120 s), cancel or error. Bridge token has only `bridge:run`; phones can't claim, the bridge can't create or approve | `bridge/`, `api/bridge.py`, `cli bridge-token` |
| Transcript cleanup (ADR 0011): original never changed, tidied copy stored apart and erased with it; a cleanup that changes numbers or adds, drops or swaps words is discarded; the user sees the cleaned text before sending. Word list ≤50×40 chars, erased with the transcript. Type on Mac pastes one line only (never presses Return) and can be turned off on the Mac | `cleanup.py`, `dictate.py` |
| Accounts, devices and approvals (ADR 0012): 6-digit email codes (hashed, single use, 10 min, 5 tries, 3 per address per 10 min); devices added by typing their code on the signed-in phone and removed there (tokens revoked at once); token rotation with a 5-minute grace; risky commands need "Are you sure?" (enforced by the server: 409 without `sure`) or are blocked; Always allow only for exact, plain, non-risky commands in one folder, as native Claude Code allow rules (deny rules still win) | `api/accounts.py`, `risk.py`, `pairing.py` |
| Audit log of pairing, revocation, uploads, failures, diagnostics, agent tasks | `AuditLog` |
| API keys server-side only (`backend/.env`, gitignored); none in watch binaries | `.gitignore`, `Api.mc` |
| Garmin developer key outside repo (`~/.garmin/`) | `.gitignore` |

## Known gaps (scheduled)
- Rate limiter is in-memory, single process (fine for Phase 0).
- Accounts (ADR 0012): email-code sign-in (address stored only as a peppered SHA-256; set AGENTFLOW_EMAIL_PEPPER in production); every device, task, bridge and Always rule is scoped to one account. Email sending is mock until a Resend domain is verified.
- No per-account daily cap on transcription yet (developer's OpenAI key): needed before a public launch.
- The watch's own token (Track A direct uploads) isn't rotated yet.
- The Funnel URL is public and stable (ADR 0005); pairing (confirmed on the Mac) + tokens are the only gate. Security checks re-run on the Funnel URL: 20/20 (S2).
