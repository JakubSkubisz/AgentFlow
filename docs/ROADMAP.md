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
- [x] Connect IQ SDK 9.3.1 installed; JDK 21 installed; developer key generated in ~/.garmin
- [ ] User: download fr265/fr570/fr970 device files in SDK Manager; create backend/.env
- [x] Compile both probes (capture-probe: vivoactive6/venux1/fenix847mm; remote-probe test-compiled)
- [ ] Compile remote-probe for fr265 once device file is installed
- [ ] FR265 transport benchmark (T1–T3)
- [x] Build ios/CompanionProbe on Connect IQ iOS SDK 1.8.0 (builds + launches in simulator)
- [ ] Run CompanionProbe on the iPhone with the FR265 (B1)
- [ ] Acquire supported watch; run A1–A7
- [ ] Go/no-go review
