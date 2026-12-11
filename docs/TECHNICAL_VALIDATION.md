# Technical validation log

Every row states how it was verified. Only **hardware** rows count toward Phase 0 acceptance.

## Environment
| Item | Value |
|---|---|
| Dev machine | macOS 27.2.1, Apple M6 |
| Connect IQ SDK | not installed yet (target 9.3.1) |
| Watches | Forerunner 265 (owned; fw 29.05, system CIQ 6.0.4 per CIQ_LOG, app API level 5.2.0 per DeviceSettings.monkeyVersion, part 006-B4257-00) · supported capture watch: not yet acquired |
| Phone | iPhone (iOS version: TBD) · Garmin Connect version: TBD |

## Research findings (documentation, 2026-12-10)
| # | Question | Finding | Source |
|---|---|---|---|
| R1 | Audio capture API | `Toybox.Audio.Capture`, API 6.0.3, permission `AudioInput`, foreground only | API docs |
| R2 | Formats | WAV/OGG × LPCM(16-bit)/Opus × 8–44.1 kHz × mono/stereo; validity per device via `isFormatSupported` | API docs |
| R3 | Callback | `onData(ByteArray)` up to window size; `onError`; `onComplete` | API docs |
| R4 | Binary upload | `makeWebRequest :body` accepts ByteArray; no binary request content-type constant | API docs |
| R5 | Transport path | Wi-Fi or phone over BLE (Garmin Connect); LTE on some devices | API docs |
| R6 | Background | temporal events ≥5 min, exit data ~8 KB; capture backgrounded → error | API docs |
| R7 | FR265 | not on Audio device list → no native capture | API docs |
| R8 | Claude Code control | Agent SDK owns its sessions (`can_use_tool`, hooks, resume); existing interactive sessions only via official Remote Control | code.claude.com docs |

## Results
| ID | Test | Device / FW | Method | Result | Date |
|---|---|---|---|---|---|
| M1 | Backend pytest suite (22 tests) | — | mock | pass (OGG test skipped: no ffmpeg; Python 3.9 venv) | 2026-12-10 |
| M2 | Backend pytest suite (23 tests) on Python 3.12.16 + ffmpeg | — | mock (local ffmpeg, mock STT) | pass, incl. OGG/Opus round-trip | 2026-12-10 |
| M3 | Real STT through full backend pipeline: macOS `say` phrase → Opus 16 kHz (2.83 s, 5,875 B) → 3 chunks → reassembly → ffprobe → OpenAI | Mac (no watch) | **synthetic speech, real API** | whisper-1 1.90 s, gpt-4o-mini-transcribe 1.03 s, gpt-transcribe 1.44 s; all three transcripts exact. Default set to gpt-4o-mini-transcribe | 2026-12-10 |
| T1 | FR265 raw ByteArray bench (`:body` ByteArray + `Content-Type: application/octet-stream`), via iPhone/Garmin Connect | FR265 fw 29.05, CIQ 5.2.0 | **hardware** | **FAIL as expected: 1 KB 0/20, all `-200` INVALID_HTTP_HEADER_FIELDS_IN_REQUEST**; rejected on-watch, nothing reached the server; peak mem 17 KB / 764 KB. ⇒ CIQ 5.2 devices must use base64-in-JSON | 2026-12-11 |
| T2 | FR265 base64-in-JSON bench, 20 reps per size, via iPhone/Garmin Connect (BLE) | FR265 fw 29.05 | **hardware** | **PASS up to 16 KB**: 1 KB 20/20 avg 0.33 s · 4 KB 20/20 avg 0.67 s · 8 KB 20/20 avg 0.97 s · **16 KB 20/20 avg 1.80 s (max 1.97 s), about 9.1 KB/s payload**. **32 KB 0/20, all `-102` BLE_REQUEST_TOO_LARGE** (about 44 KB on the wire after base64). Peak app memory 50 KB / 764 KB. Byte counts verified server-side | 2026-12-11 |
| T2-note | First b64 run crashed at 16 KB | FR265 | hardware | CIQ_LOG: 'Watchdog Tripped Error - Code Executed Too Long' at Benchmark.mc:47 (byte-by-byte fill loop, a test-code bug). Fixed by building payloads with native ByteArray ops | 2026-12-11 |
| B0 | iPhone-only recording → HTTPS chunk upload → assemble → ffprobe → OpenAI STT | iPhone 15 Pro Max, CompanionProbe (free personal team) | **hardware** | **PASS**: transcript "Test 1 2 3 Test 1 2 3" (gpt-4o-mini-transcribe, is_mock=false); AAC 16 kHz mono 36 KB, ffprobe ok, no problems; duration 3.84 s server vs 3.73 s client (±0.5 s ✅); about 1.7 s from create to transcript; chunks deleted after STT | 2026-12-11 |
| B1 | FR265 START button → transmit() → iPhone records (phone mic) → HTTPS → STT | FR265 fw 29.05 + iPhone 15 Pro Max | **hardware** (watch trigger user-reported) | **PASS (trigger + transcription)**: two watch-triggered clips, "One, two, three. Yes, one, two, three. Hello." (3.84 s server / 3.66 s client) and "Hello, one two three, hello, one two three." (4.16 s / 4.00 s); upload-create → transcript 1.2–1.5 s; chunks deleted. **Transcript displayed on the watch (user-confirmed), so the full loop watch → phone → server → STT → watch works.** Bug found and fixed: iOS 30 s cap stopped silently (duration reported 0), commit 75fff93 | 2026-12-11 |
| B2 | Track B accuracy: 10 scripted phrases (docs/TESTING.md), each triggered by FR265 START, iPhone mic, quiet room | FR265 + iPhone 15 Pro Max, gpt-4o-mini-transcribe | **hardware** | **PASS: 9/10 semantically correct, WER 2.5% (2/81 words, after normalizing numerals and "gonna")** (targets ≥9/10, WER ≤15%). Misses: #4 "Start a new task" came back as "Create a new task" (same intent, possibly misread); **#6 lost its first word "Send"**, likely clipped because the phone mic starts after the BLE start message. Upload-create → transcript avg 0.86 s (0.65–1.13 s). All ffprobe ok; durations within 0.2 s of client; chunks deleted. One stray 1.6 s empty clip (accidental press) | 2026-12-11 |
| S1 | Security checks against the live HTTPS tunnel (`scripts/security-check.py <url>`, throwaway device, revoked afterwards) | backend + Cloudflare quick tunnel | **live server** (no watch involved) | **20/20 PASS**: pairing (wrong secret 404, pending until confirmed, single claim 410); auth (no or forged token 401, plain HTTP 400); idempotent create; identical chunk retry 200, conflicting replay 409, oversized chunk 413; expired token 401; per-device rate limit 429; revoked token 401; audit rows written; no raw audio left in DB or on disk for completed recordings | 2026-12-11 |
| P1-1 | AgentFlow watch app (Phase 1 UI) voice loop on hardware: Home → Starting → buzz → Listening → Transcribing → Review → Send → preview screens 5–8 | FR265 fw 29.05 + iPhone 15 Pro Max | **hardware** (screen behaviour user-confirmed) | **PASS (2 runs)**: "Hello, hello, one, two, three." (5.76 s server / 5.61 s client, 1.7 s server time) and "Yes, hello, hello. One, two, three." (4.16 s / 4.01 s, 1.4 s); user confirmed buzz, Listening screen, Review with Send/Redo, preview flow and two-press Allow all worked. Still owed for Phase 1: 10-run stability, first-word check ("Send a message to Sam…"), error paths on hardware | 2026-12-11 |
| P1-2 | Phase 1 stability, first-word check and an error path on hardware: 8 more scripted phrases through the AgentFlow app (Home → Listening → Review → Back), then START with CompanionProbe closed | FR265 fw 29.05 + iPhone 15 Pro Max | **hardware** (transcripts from the server DB; screens user-reported) | **PASS**: 8/8 completed, 8/8 transcripts match the script word for word (formatting only: "10", "9", "'checkout-redesign'"), no crash. With P1-1 that is **10/10 runs**. **First word kept:** "Send a message to Sam saying I'm running 10 minutes late." (fixes B2 #6, which clipped "Send"). Clips 6.1–8.1 s; server time from upload start to transcript 0.6–2.0 s (median ≈1.0 s). Raw audio: 0 files left in backend/data. Error path: CompanionProbe closed → START → "Phone didn't respond" screen (user-reported). Not yet tried on hardware: Bluetooth off, server down | 2026-12-11 |
| P1-3 | Phase 1 error paths and touch on hardware | FR265 fw 29.05 + iPhone 15 Pro Max | **hardware** (screens user-reported) | **PASS**: (1) iPhone Bluetooth off → START → "Phone not connected" screen. (2) Backend stopped, tunnel up → record → error screen 1–2 s into Transcribing, showing "Upload: HTTP 502" (too technical; phone app now maps errors to plain words, e.g. "Server not reachable. Is your computer on?", detail kept in the phone log; new wording not yet seen on the watch). (3) Full loop by touch only (mic, stop, Send, Claude Code, Allow ×2): all worked. Not tried on hardware: the 30 s result timeout | 2026-12-11 |
| P1-4 | Phase 1 timeouts and mid-recording link loss on hardware | FR265 fw 29.05 + iPhone 15 Pro Max | **hardware** (screens user-reported; stand-in server on 127.0.0.1:8000 that accepts and never answers) | **PASS**: (1) Server never answers → watch shows "No transcript" after ≈30 s (Session RESULT_TIMEOUT_MS); phone log shows "The request timed out" (URLSession 30 s). (2) iPhone Bluetooth off during recording → START to stop → watch shows "Couldn't reach your phone" at once; phone log FAILURE_DEVICE_NOT_AVAILABLE when it tried to reply. No hang on either side | 2026-12-11 |
| AM-1 | PhoneMic armed mode (ADR 0003): mic armed once in CompanionProbe, then watch START→stop with (1) the iPhone locked and (2) another app (Safari) in front | FR265 fw 29.05 + iPhone 15 Pro Max | **hardware** (transcripts from the server DB) | **PASS (2/2)**: locked → "Send a message to Sam, saying I'm running 10 minutes late." (8.45 s incl. 0.5 s pre-roll; first word kept); other app in front → "Hey Claude, I really appreciate what you're doing." (5.63 s). Upload start→transcript 1.5–1.6 s. 0 audio files left on the server. Not yet tested: 30 min locked, incoming call / re-arm, battery per hour, music playing | 2026-12-11 |
| S2 | Security checks on the stable Tailscale Funnel URL (ADR 0005) | Mac → https://skubis-macbook-pro.tailc338d3.ts.net | **live server** (`scripts/security-check.py`) | **PASS 20/20**. Funnel sets `X-Forwarded-Proto: https` (request via Funnel reaches the token check, 401; direct unmarked request rejected, 400 https_required). Certificate: Let's Encrypt, valid to 2027-03-11, renewed by Tailscale. **End to end on hardware:** FR265 + iPhone (locked, armed) through the Funnel URL → "Hello, 1 2 3, hello." (5.38 s, 1.5 s upload→transcript), 0 audio files left | 2026-12-11 |
| A1–A7 | Capture track | | hardware | blocked: no supported watch | |
| B1 | FR265 + iPhone mic | | hardware | blocked: companion app not built | |

## Findings so far
- **CIQ 5.2 devices (FR265):** raw ByteArray bodies are rejected on-watch (`-200`), so base64-in-JSON is required.
- **Max BLE request size via iPhone:** between about 22 KB (OK) and about 44 KB (`-102`) on the wire. Use **≤ 16 KB raw payload per request**.
- **Throughput:** about 9 KB/s sustained at 16 KB requests. Opus 16 kbps speech needs about 2 KB/s, so there is **about 4.5× headroom** for real-time chunked upload.
- **Monkey C:** avoid per-byte loops over KB-sized buffers (watchdog).

- **Track B limits:** the iPhone app must be open in the foreground with the phone unlocked (iOS blocks starting the mic from the background; untested workarounds). Start latency can clip the first word: add a "listening" cue on the watch only after the phone confirms it's recording (the `state: recording` message) and/or a short pre-roll.

## Phase 0 acceptance status
Not met. See plan §7 for criteria (mirrored in docs/TESTING.md).
