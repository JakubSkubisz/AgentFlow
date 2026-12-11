# HANDOFF — AgentFlow, Phase 0 (for the next Claude session)

Read this file and `CLAUDE.md` first. `CLAUDE.md` holds the standing rules; this file holds
the current state and the next tasks. The approved Phase 0 plan is summarized here and
mirrored in `docs/` (acceptance criteria are in `docs/TESTING.md`).

Repo: https://github.com/JakubSkubisz/AgentFlow (private), branch `main`.
Local path: `/Users/skubi/AgentFlow`.

---

## 1. What the user wants
AgentFlow turns a Garmin watch into a voice interface for AI agents (Claude first).
Work is phased, and **Phase 0 must be proven on real hardware before Phase 1 starts**:

> Record audio → send the real bytes to an HTTPS backend → rebuild the audio → get a valid transcript.

The user wants incremental work, verified facts only, and no invented APIs. Ask before
moving to a new phase.

## 2. Key facts established (verified from official docs, 2026-12-10)
- **Audio capture:** `Toybox.Audio.Capture`, since **API 6.0.3**, permission `AudioInput`, **foreground only**.
  - Error `CAPTURE_ERR_BACKGROUNDED` occurs if the app is backgrounded.
  - Callbacks: `onData(ByteArray)`, `onError`, `onComplete`.
  - Functions: `initializeAudioCapture(callbacks, settings)`, `start`, `stop`, `isFormatSupported`, `getSupportedFilters`.
  - Formats: WAV/OGG × LPCM (16-bit)/Opus × 8–44.1 kHz × mono/stereo.
  - Defaults, maximum window size, `onData` cadence and maximum duration are **undocumented**. They must be measured on hardware.
- **The user's Forerunner 265 is NOT on the Audio device list**, so it cannot capture audio.
  - Supported devices include the Forerunner 570/970/170/70, the fenix 8/9 families, Venu 4/X1, vivoactive 6, Enduro 3/4 and others (see `docs/GARMIN_COMPATIBILITY.md`).
- **Uploads:** `Communications.makeWebRequest` documents `:body as String or ByteArray`.
  - Only the JSON and URL-encoded request content-type constants exist.
  - Raw binary upload with a string `Content-Type: application/octet-stream` header is **unverified**. That is what the FR265 benchmark tests.
  - Requests go over Wi-Fi, or over BLE through the Garmin Connect phone app.
- **Claude Code (later phases):** use the Claude Agent SDK (`claude-agent-sdk`: `can_use_tool`, hooks, `resume`).
  - Existing interactive sessions are controllable only through official Remote Control. Do not try to hijack them.
- **Not yet read:** the Connect IQ "Audio" core-topic guide (https://developer.garmin.com/connect-iq/core-topics/audio/). The page renders client-side, so fetch tools return only the site navigation. Read it in a browser if possible.

## 3. User decisions
| Decision | Choice |
|---|---|
| Hardware owned | Forerunner 265 + iPhone |
| Strategy | **Both tracks in parallel.** Track A: native capture on a supported watch (purchase pending; FR570 recommended, FR970 is the alternative). Track B: the FR265 acts as push-to-talk and the iPhone microphone records through an iOS companion app |
| Backend hosting | Local FastAPI on the Mac + Cloudflare Tunnel (HTTPS) |
| Speech-to-text | OpenAI Whisper API, key held only on the server |
| GitHub | Private repo, already pushed |

## 4. What exists now (commit e3551a4 + this file)
- **`backend/`** — FastAPI, SQLAlchemy, SQLite.
  - Pairing: the watch shows a 6-digit code; it is confirmed with the server CLI.
  - Tokens: hashed, scoped, expiring and revocable.
  - Chunked upload: `POST /v0/recordings` → `PUT …/chunks/{seq}` (raw) or `…/b64` → `POST …/complete`.
  - Processing: WAV header repair, ffprobe/ffmpeg validation, Whisper or Mock transcriber, raw audio deleted after transcription.
  - Diagnostics endpoints: `echo`, `echo-b64`, `report`.
  - Also: rate limiting, audit log, admin CLI (`app/cli.py`), and a Dockerfile.
  - **Tests: 22 pass, 1 skipped.** The skip is the OGG/Opus round-trip test, which needs ffmpeg.
  - These runs used a temporary Python 3.9 venv because 3.12 was not installed. The code avoids 3.10+ syntax, but `pyproject.toml` targets 3.12.
- **`garmin/common/`** — Shared Monkey C: `Api.mc` (request helpers), `Pairing.mc`, `Log.mc`, `LogView.mc`, the launcher icon, and the `serverUrl` setting.
- **`garmin/remote-probe/`** (FR265):
  - Transport benchmark sending synthetic ByteArrays of 1–64 KB, 20 runs per size, in raw or base64 mode. Results are posted to `/v0/diagnostics/report`.
  - Track B push-to-talk via `Communications.transmit()`, plus a handler for phone messages.
- **`garmin/capture-probe/`** (supported watch):
  - Format matrix (A1).
  - Recorder with bounded chunked upload (queue ≤8, ≤2 retries, 30 s cap), a single-shot mode, vibration, timer UI, and metrics in `client_meta`.
- **NEITHER GARMIN APP HAS BEEN COMPILED.** The SDK was not installed. Expect compiler and type-checker fixes.
  - Product IDs in `manifest.xml` (`fr265`, `fr265s`, `fr970`) are guesses. Verify them against the SDK `Devices/` folder.
- **`docs/`** — ARCHITECTURE, ROADMAP, GARMIN_COMPATIBILITY (device table still TODO), SECURITY, TESTING (hardware procedure + 10 scripted phrases), TECHNICAL_VALIDATION (results log), API, and `adr/0001`.
- **`protocol/openapi.v0.json`** — generated contract. Regenerate it after any route change (command in `docs/API.md`).
- **`ios/`** — README only. **The companion app has not been built.**

## 5. Environment status (last checked)
- Installed: Homebrew, git, Docker, Node, Xcode, Java, `gh` (logged in as JakubSkubisz), and VS Code. VS Code's `code` command is not on PATH, which is fine.
- Missing at last check: Python 3.12, uv, ffmpeg, cloudflared, the Connect IQ SDK, the Monkey C extension + developer key, and `backend/.env`.
- The user asked to install these themselves; an automated `brew install` was blocked earlier. Verify before assuming:
  ```bash
  for t in python3.12 uv ffmpeg cloudflared monkeyc; do printf "%-12s " $t; command -v $t >/dev/null && echo yes || echo no; done
  ls ~/Library/Application\ Support/Garmin/ConnectIQ
  ```

## 6. Next tasks, in order
1. **Confirm the toolchain.** If something is missing, give the user the exact command; don't silently work around it.
2. **Backend on 3.12:**
   ```bash
   cd backend && uv run --group dev pytest -q
   ```
   All tests should pass, including the ffmpeg Opus round-trip.
3. **Compile both probes:**
   ```bash
   monkeyc -f garmin/remote-probe/monkey.jungle -d fr265 -o build/remote-probe.prg -y ~/.garmin/developer_key.der
   monkeyc -f garmin/capture-probe/monkey.jungle -d <supported-id> -o build/capture-probe.prg -y ~/.garmin/developer_key.der
   ```
   - The `-d` value must be the exact product ID from the SDK's device list.
   - Fix all errors and warnings using only documented APIs.
   - Add `build/` to `.gitignore`.
4. **Fill in the device table in `docs/GARMIN_COMPATIBILITY.md`.** Read each device's `compiler.json` in the SDK for its product ID, API level, app memory limit and display.
   - If the FR265's API level is below 6.0.3, raw `:body` is probably unavailable there. Document this, and rely on the b64 benchmark for that device.
5. **Run in the simulator** (label results *simulator only*): pairing, the benchmark against a local backend, and the capture-probe UI.
6. **FR265 hardware run** (needs the user):
   - Start the backend and tunnel with `scripts/run-backend.sh` and `scripts/tunnel.sh`.
   - Put the tunnel URL into the app settings.
   - Sideload the `.prg` file. macOS needs an MTP tool such as OpenMTP, so confirm the method with the user.
   - Pair the watch, then run Bench raw and Bench b64.
   - Pull results with `scripts/agentflow-admin.sh reports` and log them in `docs/TECHNICAL_VALIDATION.md` as T1/T2.
7. **Track B iOS companion app:**
   - First read Garmin's official Connect IQ Mobile SDK for iOS (docs + sample).
   - Then build `ios/CompanionProbe`: AVAudioRecorder m4a/AAC 16 kHz mono → the `/v0/recordings` protocol with `source:"phone"` → send the transcript back to the watch.
   - The message schema is in `garmin/remote-probe/source/PhoneLink.mc`.
8. **Track A**, once the supported watch arrives: run tests A1–A7 from `docs/TESTING.md`.
9. **Go/no-go review with the user** before Phase 1.

## 7. Rules that must not slip
- Results are labelled **verified on hardware**, **simulator only**, or **mock**. Only hardware counts toward acceptance.
- Never invent Garmin, iOS or Claude APIs. Cite docs in `docs/GARMIN_COMPATIBILITY.md` or in an ADR.
- No secrets in Git: `.env`, `*.der` and `*.pem` are gitignored. The developer key lives in `~/.garmin/`. The OpenAI key exists only in `backend/.env`.
- Raw audio is deleted after transcription unless `AGENTFLOW_KEEP_AUDIO=true` is set to collect validation evidence.
- Retries and memory use stay bounded. The backend binds only to 127.0.0.1.
- Don't push or open PRs unless the user asks. Don't start Phase 1 without approval.
- Record each significant decision as a new ADR in `docs/adr/`, and update `docs/TECHNICAL_VALIDATION.md` and `docs/ROADMAP.md` as work completes.
