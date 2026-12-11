# ADR 0001 — Phase 0 audio transport

Date: 2026-12-10 · Status: accepted (pending hardware results)

## Context
- `Toybox.Audio.Capture` (API 6.0.3) delivers audio as `onData(ByteArray)` windows.
  Defaults, max window, cadence and duration limits are undocumented.
- `makeWebRequest` accepts `:body as String or ByteArray`; request content-type
  constants exist only for JSON and URL-encoded. Raw binary upload is plausible but unverified.
- Requests travel over BLE via the Garmin Connect phone app (or Wi-Fi/LTE where available);
  parallelism is "limited".
- User's watch (FR265) is not on the Audio API device list.

## Decision
1. Primary: bounded chunked upload of each capture window, one request in flight,
   ≤2 retries per chunk, queue cap 8, idempotent chunk PUTs (sha256 replay check).
2. Comparison: single request after stop (≤60 KB).
3. Fallback A: base64-in-JSON chunks.
4. Fallback B: `transmit()` to an iOS companion app that uploads over HTTPS.
5. Run Track B (FR265 + iPhone mic) in parallel so end-to-end voice→transcript can be
   validated on owned hardware while a supported watch is acquired.

## Consequences
- Backend must tolerate unknown framing (WAV header repair, raw LPCM wrapping).
- If BLE throughput cannot keep up with Opus @16 kHz in real time, switch to
  upload-after-stop with a bounded clip length.
