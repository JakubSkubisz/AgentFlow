# Roadmap

Each phase starts only after the previous phase's acceptance criteria are met or the user approves an exception.

| Phase | Scope | Status |
|---|---|---|
| 0 | Hardware & audio transport validation (Track A native capture, Track B FR265 + iPhone) | **in progress** |
| 1 | Native Garmin app foundation: 9 screens, dark UI, touch + buttons, unsupported-hardware handling | — |
| 2 | Transcription & intelligent dictation (cleanup with original preserved) | — |
| 3 | Claude integration: provider-independent adapter, task states queued→completed/failed/cancelled | — |
| 4 | Claude Code desktop bridge (Agent SDK, project allowlist, approvals relay) | — |
| 5 | Approvals, auth hardening (user accounts, token rotation, approval expiry) | — |
| 6 | Physical device testing, performance, beta release / Connect IQ Store | — |

## Phase 0 remaining work
- [x] User: install Python 3.12, uv, ffmpeg, cloudflared (backend suite green on 3.12)
- [ ] User: install Connect IQ SDK + Monkey C extension, generate developer key, create backend/.env
- [ ] Compile both probes; fix any compiler findings; fill GARMIN_COMPATIBILITY device table
- [ ] FR265 transport benchmark (T1–T3)
- [ ] Research Connect IQ iOS companion SDK; build ios/CompanionProbe (Track B)
- [ ] Acquire supported watch; run A1–A7
- [ ] Go/no-go review
