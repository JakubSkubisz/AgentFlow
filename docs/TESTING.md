# Testing

## Result labels (mandatory)
- **verified on hardware** — physical watch, real network path, real transcription.
- **simulator only** — Connect IQ simulator; never counts toward acceptance.
- **mock** — automated tests with `MockTranscriber` / in-memory DB.

## Automated (mock)
```bash
cd backend && uv run --group dev pytest -q
```
Covers pairing, token hashing/expiry/revocation, HTTPS enforcement, rate limiting,
idempotency, chunk replay/conflict, missing chunks, size limits, base64 fallback,
cross-device isolation, WAV header repair, raw-audio deletion, audit rows. The OGG/Opus
round-trip test runs only when ffmpeg is installed.

## Hardware procedure
Prep: backend running, tunnel URL set in the app settings (Garmin Connect app → device →
Connect IQ apps → probe → Settings), watch paired, Wi-Fi off on the watch unless testing Wi-Fi.
Create an empty `GARMIN/APPS/LOGS/<APPNAME>.TXT` to capture console logs.

Sideload: build `.prg` → copy to `GARMIN/APPS/` over USB (macOS needs an MTP tool).

### FR265 — remote-probe
| ID | Test | Record |
|---|---|---|
| T1 | MENU → Bench raw | per-size ok/20, avg/max ms, error codes (`agentflow-admin.sh reports`) |
| T2 | MENU → Bench b64 | same, for comparison |
| T3 | Bench with phone Bluetooth toggled mid-run | error codes, recovery |
| B1 | PTT with companion app (when built) | stop→transcript RTT, transcript accuracy |

### Supported watch — capture-probe
| ID | Test | Record |
|---|---|---|
| A1 | MENU → Format matrix | supported list + filters |
| A2 | 5 s and 15 s clips, Opus and WAV, window 1/2/4/8/16 KB | `recordings` output: bytes, duration vs client_duration_s, ffprobe |
| A3 | 10 scripted phrases (below), quiet room | transcript, WER |
| A4 | 10 consecutive runs | mem_peak/mem_total, crashes |
| A5 | 15 s clip | stop→transcript ms |
| A6 | NREC on/off; single vs chunked; leave app mid-recording | onError codes, behaviour |
| A7 | Replay token after revoke; check audio deleted | 401; no chunks / no kept files |

### Scripted phrases (A3)
1. Open the AgentFlow repository and run the backend tests.
2. Summarize the last three commits on the main branch.
3. Create a new branch called feature slash audio capture.
4. What is the status of my current Claude Code task?
5. Approve the pending request to edit the README file.
6. Reject the deployment and explain why it failed.
7. Add a unit test for the pairing endpoint with an expired code.
8. Remind me to review the pull request tomorrow at nine.
9. Rename the variable total bytes to received bytes everywhere.
10. Cancel the running task and send me a short summary.

WER is computed against these reference strings (case and punctuation normalised).
