# Roadmap

Each phase starts only after the previous phase's acceptance criteria are met or the user approves an exception.

| Phase | Scope | Status |
|---|---|---|
| 0 | Hardware & audio transport validation (Track A native capture, Track B FR265 + iPhone) | Track B ✅ verified on hardware; Track A blocked on supported watch |
| 1 | Native Garmin app foundation: 9 screens, dark UI, touch + buttons, unsupported-hardware handling | **in progress** (exception approved, ADR 0002) |
| 2 | Transcription & intelligent dictation (cleanup with original preserved) | — |
| 3 | Claude integration: provider-independent adapter, task states queued→completed/failed/cancelled | — |
| 4 | Claude Code desktop bridge (Agent SDK, project allowlist, approvals relay) | — |
| 5 | Approvals, auth hardening (user accounts, token rotation, approval expiry) | — |
| 6 | Physical device testing, performance, beta release / Connect IQ Store | — |

## Phase 0 remaining work
- [x] User: install Python 3.12, uv, ffmpeg, cloudflared (backend suite green on 3.12)
- [x] Connect IQ SDK 9.3.1 installed; JDK 21 installed; developer key generated in ~/.garmin
- [x] Forerunner device files downloaded (FR265 = CIQ 5.2.0)
- [x] User: create backend/.env with OPENAI_API_KEY
- [x] Compile both probes (capture-probe: vivoactive6/venux1/fenix847mm; remote-probe test-compiled)
- [x] remote-probe builds for fr265/fr265s; capture-probe for fr570/fr970
- [x] FR265 transport benchmark (T1–T2)
- [x] Build ios/CompanionProbe on Connect IQ iOS SDK 1.8.0 (builds + launches in simulator)
- [x] Run CompanionProbe on the iPhone with the FR265 (B0–B2, S1)
- [ ] Acquire supported watch; run A1–A7
- [ ] Go/no-go review

## Phase 1 acceptance criteria
- [x] `garmin/agentflow` builds without warnings for fr265, fr265s, fr570 (42/47), fr970.
- [x] All nine screens implemented, dark, readable on 416×416 round; checked in the simulator (*simulator only*, docs/images/phase1-screens-fr265-simulator.png).
- [ ] Every action reachable by buttons **and** by touch on touch devices.
- [ ] Voice loop driven through the screens on hardware (FR265 + iPhone): Home → Recording → Processing → Review, 10 runs without a crash. *(2/10 done, P1-1)*
- [ ] Recording screen appears only after the phone confirms it is recording (fixes first-word clipping); haptic cue where supported.
- [ ] Clear errors for: phone disconnected, phone app not open, server unreachable, timeout. No unbounded waits.
- [ ] Unsupported hardware handled: devices without phone link or touch get a usable layout or a clear message.
- [ ] Screens 5–8 visibly marked "Preview" until real agents exist (Phase 3–4).
