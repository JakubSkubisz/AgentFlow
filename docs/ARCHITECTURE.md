# Architecture

## Phase 0 (current)
```
Track A  [Supported watch: capture-probe] --makeWebRequest (HTTPS via Garmin Connect iOS / Wi-Fi)--+
Track B  [FR265: remote-probe] --transmit() BLE--> [iPhone companion] --HTTPS--------------------+
                                                                                                v
                                     [Tailscale Funnel, TLS]   --> [FastAPI @127.0.0.1:8000]
                                                                   ├─ pairing / tokens (SQLite)
                                                                   ├─ chunk store -> reassembly -> ffprobe validation
                                                                   ├─ Transcriber (Whisper | Mock)
                                                                   └─ audit log
```

### Upload protocol
1. `POST /v0/recordings` (Idempotency-Key) → recording id + limits.
2. `PUT /v0/recordings/{id}/chunks/{seq}` — each `onData` ByteArray, one in flight,
   ≤2 retries. `…/b64` JSON variant exists in case raw bodies fail on some firmware.
3. `POST /v0/recordings/{id}/complete` — server checks chunk set and byte count,
   reassembles, normalises WAV headers, validates (structure + ffprobe/ffmpeg decode),
   transcribes, deletes raw audio, returns transcript.

Why chunked: the watch holds only the current window, never the whole clip, so memory
is bounded regardless of duration. Single-request mode exists for comparison.

### Backend modules
| Module | Responsibility |
|---|---|
| `app/security.py` | token issue/verify (SHA-256 hashed), scopes, revoke, rate limiter, HTTPS check, audit |
| `app/audio.py` | assembly, WAV normalisation, structural + ffprobe validation |
| `app/transcription.py` | `Transcriber` protocol; `WhisperTranscriber`, `MockTranscriber` |
| `app/api/*` | pairing, recordings, diagnostics routers |
| `app/cli.py` | server-side admin (pair confirm, revoke, purge, evidence dump) |

## Target architecture (later phases, unchanged from the product brief)
Watch app → backend → transcription + optional cleanup (original kept) → agent
adapter interface (create/status/follow-up/cancel/result/approvals) → Claude provider
→ desktop bridge (Claude Agent SDK, outbound authenticated connection, project allowlist,
`can_use_tool` / PermissionRequest hooks forwarding approvals to the watch).

## Decisions
- [ADR 0001 — Phase 0 transport](adr/0001-phase0-transport.md)
