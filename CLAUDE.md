# AgentFlow — persistent project instructions

AgentFlow turns existing Garmin watches into voice-first controllers for AI agents
(Claude first). Monorepo: Garmin apps (Monkey C), FastAPI backend, desktop bridge
for Claude Code (later), shared protocol, provider-independent agent adapters.

## Current phase
**Phase 0 — hardware & audio transport validation.** Do not start Phase 1 work
until docs/TECHNICAL_VALIDATION.md shows the Phase 0 acceptance criteria met, or
the user explicitly approves an exception.

## Hard constraints
- Garmin + Claude only. No WHOOP / Apple Watch / Wear OS.
- Never invent undocumented APIs. Every Garmin API used must be in the official
  Connect IQ API docs; cite it in docs/GARMIN_COMPATIBILITY.md.
- Hardware truth: simulator or mocked results are **never** "validated". Label
  every result *verified on hardware*, *simulator only*, or *mock*.
- Test hardware: Forerunner 265 (no Audio.Capture support — not on the API device
  list) + iPhone. Native capture needs a supported watch (FR570/970 planned).
- Recording is foreground-only (`CAPTURE_ERR_BACKGROUNDED`).
- Do not remote-control arbitrary interactive Claude Code sessions; the bridge
  owns sessions it starts via the Claude Agent SDK. Never bypass native permission
  prompts; no unrestricted remote shell.

## Security (mandatory from day one)
- No provider API keys, tokens or Garmin signing keys in binaries or Git
  (`.gitignore` blocks `.env`, `*.der`, `*.pem`). Developer key lives in `~/.garmin/`.
- HTTPS only; backend binds to 127.0.0.1 and is exposed through the tunnel.
- Device pairing → per-device scoped bearer tokens, stored hashed, expiring, revocable.
- Size limits, rate limits, idempotency keys, chunk replay detection, audit log.
- Raw audio deleted after transcription by default (`AGENTFLOW_KEEP_AUDIO` only for validation evidence).
- Original transcript is kept separate from any cleaned text; cleanup must never silently change intent.

## Standards
- Small modules, dependency injection (`create_app(settings, transcriber)`), mock
  providers clearly labelled (`MockTranscriber` output starts with `[MOCK]`).
- Bounded retries only (watch: ≤2 per chunk). Bounded memory (watch: chunk queue ≤8).
- Every significant decision gets an ADR in docs/adr/.
- Python 3.12, FastAPI, SQLAlchemy 2, SQLite, pytest. Monkey C via Connect IQ SDK.

## Commands
- Backend tests: `cd backend && uv run --group dev pytest -q`
- Run backend: `scripts/run-backend.sh`; tunnel: `scripts/tunnel.sh`
- Admin: `scripts/agentflow-admin.sh pair-confirm <code> | devices | revoke <id> | recordings | reports | purge-stale`
- Build watch app: `monkeyc -f garmin/<probe>/monkey.jungle -d <device> -o build/<probe>.prg -y ~/.garmin/developer_key.der`
- Regenerate API contract: see docs/API.md

## Handoff
Current state and next tasks: see HANDOFF.md.
