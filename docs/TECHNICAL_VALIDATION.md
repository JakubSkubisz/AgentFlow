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
| T2a | FR265 base64-in-JSON bench, via iPhone/Garmin Connect | FR265 fw 29.05, CIQ 5.2.0 | **hardware** | **1 KB 20/20 (~0.28 s each), 4 KB 20/20 (~0.65 s), 8 KB 20/20 (~1.1 s)**, all byte counts verified server-side. App crashed (IQ!) building the 16 KB payload. **CIQ_LOG confirms 'Watchdog Tripped Error - Code Executed Too Long' at Benchmark.mc:47 (`_payload` byte loop)**, a test-code bug; payload builder fixed, rerun pending. Lesson: no per-byte loops over KB-sized buffers in Monkey C | 2026-12-11 |
| A1–A7 | Capture track | | hardware | blocked: no supported watch | |
| B1 | FR265 + iPhone mic | | hardware | blocked: companion app not built | |

## Phase 0 acceptance status
Not met. See plan §7 for criteria (mirrored in docs/TESTING.md).
