# AgentFlow

Voice-first control of AI agents from a Garmin watch — no extra hardware.

> **Status: Phase 0 (feasibility).** Nothing here is a product yet. The goal is to
> prove *watch audio → HTTPS backend → reconstructed audio → transcript* on real
> hardware. See [docs/TECHNICAL_VALIDATION.md](docs/TECHNICAL_VALIDATION.md).

## Layout
| Path | What |
|---|---|
| `backend/` | FastAPI: pairing, chunked audio upload, validation, Whisper transcription |
| `garmin/capture-probe/` | Track A — native mic capture (Audio.Capture, API 6.0.3) on supported watches |
| `garmin/remote-probe/` | Track B — FR265 push-to-talk remote + transport benchmark |
| `garmin/common/` | Shared Monkey C (API client, pairing, log view) and resources |
| `ios/` | Track B iPhone companion (pending — see ios/README.md) |
| `protocol/` | Versioned API contract (`openapi.v0.json`) |
| `bridge/`, `adapters/` | Placeholders for Phase 3–4 |
| `docs/` | Architecture, roadmap, compatibility, security, testing, validation, API |

## Quick start (backend)
```bash
brew install python@3.12 uv ffmpeg cloudflared
cp backend/.env.example backend/.env   # add OPENAI_API_KEY
cd backend && uv run --group dev pytest -q
../scripts/run-backend.sh      # terminal 1
../scripts/tunnel.sh           # terminal 2 — copy the https URL into the watch app settings
```
Then on the watch: MENU → Pair; confirm on the server with
`scripts/agentflow-admin.sh pair-confirm <code>`.

See [docs/TESTING.md](docs/TESTING.md) for the full hardware procedure.
