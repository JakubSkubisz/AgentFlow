# HANDOFF: AgentFlow

Last updated: **2026-12-13, 22:09 CST**. Read this with `CLAUDE.md`, which has the standing rules.
This file has the current state, what is waiting on the user, how to run everything, and what to
do next. The history is in git (`git log`) and in the ADRs (`docs/adr/0001`–`0027`).

- Repo: https://github.com/JakubSkubisz/AgentFlow (private), branch `main`. The user is fine with
  commits and pushes to `main`; no PRs unless asked.
- Local path: `/Users/skubi/AgentFlow`
- Hardware: **Forerunner 265** (no microphone: the iPhone records) and an **iPhone 15 Pro Max**
  (UDID `00008130-000974C414F8001C`), plus this Mac.
- The user isn't a developer. Give short, numbered, physical steps (which button, which file).

AgentFlow turns a Garmin watch into a voice remote for AI. You press START on the watch and speak;
the iPhone records and transcribes. You check the text on the watch, then save it as a thought or
send it to Claude, Claude Code on the Mac, Notion, Type on Mac, or iPhone Reminders. Everything
below was built between 2026-12-10 and 12-13.

---

## 1. Waiting on the user (start here)

1. **WA-2 re-test (walk away, approval while AgentFlow is closed).** Do it in the daytime with the
   phone **locked**:
   - say "Ask Claude Code to delete hello.txt", START, then BACK twice;
   - wait up to a minute;
   - did the watch buzz ("Claude Code needs your OK")?
   - did Garmin's "open AgentFlow?" prompt appear (possibly ~30 s later)?
   Afterwards pull the phone log (§4) and look for `asked the watch to open AgentFlow (try 1|2)`.
   On 2026-12-13 at 22:02 both failed (see §3). The phone now retries the open request once after
   30 s.
2. **Still to test on hardware:**
   - WA-4: START on Working → "Stop it?" → START stops the task; BACK keeps it going. Use a task
     that takes a while, for example "write a 500-word story into story.txt".
   - RM-3: Reminders not allowed → the watch says how to fix it, and the phone's thought offers
     "Add to Reminders".
3. **Tonight's evening digest:** check it ran at 21:01 on 12-14 (§4 "Evening digest"). Risk: it may
   get 401 again (see §3).
4. **The iPhone app stops opening Dec 17, ~11 PM CST.** It uses a free 7-day signing profile, and
   reinstalling before then does not extend it. Afterwards: rebuild and reinstall (§5), or get the
   $99 Apple Developer account.
5. **Armed-mic endurance (owed since 12-11):**
   - 30–60 min with the phone locked: battery before and after, then a watch recording;
   - a phone call, then a watch recording;
   - music playing while recording.
6. **Track A (Phase 0 still owed):** buy a Forerunner 570 (recommended) or 970 to test recording
   on the watch's own mic. Blocked until then.

## 2. What exists and how verified

Labels: **hw** = verified on hardware, **sim** = simulator only, **mock** = unit test. The evidence
is in `docs/TECHNICAL_VALIDATION.md` (IDs in brackets).

| Feature | ADR | State |
|---|---|---|
| Watch START → iPhone mic → transcription → text on the watch (Track B) | 0001, 0003 | hw (B0–B2, P1-1..4) |
| Watch app UI: Home, Recording, Review (Send / Save / Redo), errors, settings, pairing | 0002, 0023 | hw on FR265; FR265S/FR970/FR570 sim |
| Armed mic: the phone records with the screen locked; 0.5 s of pre-roll | 0003 | hw (AM-1) |
| Thoughts library on the phone, offline queue, server forgets transcripts after ack | 0004, 0006, 0007 | hw (OQ-1, PRIV-1) |
| Cleanup (kept apart from the original), word list, Type on Mac | 0011 | hw (P2-1, P2-2) |
| Transcription `gpt-transcribe` on the developer's OpenAI key; daily cap 30 min | 0013, 0014 | hw |
| Ask Claude on the user's own Claude: plan via the Mac (ASK-2 ✅), own API key (ASK-3 **pending**) | 0008, 0010 | hw / pending |
| Claude Code from the watch via the Mac helper; approvals on the watch, showing the full command | 0009, 0012, 0024 | hw (CC-1, P5-1..3) |
| Accounts (email code, mock mailer), devices, token rotation, risky commands, Always allow | 0012 | hw |
| Mac menu-bar app `AgentFlow.app` (runs the helper, login item); MH-2 panel test **pending** | 0016, 0017 | hw (MH-1) |
| Phone webhooks (signed, queued) | 0018 | hw, but only to the dev test receiver |
| Notion pages from the phone | 0019 | hw (NO-1) |
| MCP server for AI apps; Sync Thoughts (opt-in); phone-approved sign-in with a 6-digit code | 0020 | hw (MC-1 claude.ai, MC-2 Claude Code) |
| Voice routing ("Notion, …", "Ask Claude Code to …"); Review confirms first | 0021 | hw (VR-1); 33/33 mock |
| AI apps add notes (opt-in) and search by meaning | 0022 | hw (AN-1, NS-1) |
| Answers to Notion | 0022 | built, **off; the user doesn't want it now** |
| Review fixes F1–F7, one-press Redo with a safety net | 0024 | hw (RT-1..4) |
| **Evening digest:** scheduled Claude task at 21:01 → one "Evening digest · …" note (Tasks / Ideas / Questions) | 0025 | real run (DG-1), repeat-run rule ✅ |
| **Reminders:** "Remind me to … at 5" → Review shows when → START → iPhone reminder, alert buzzes the watch | 0026 | hw (RM-1, RM-2); 54/54 mock; RM-3 pending |
| **Walk away:** BACK leaves a task running; Home "Claude Code working" (DOWN shows it); START → "Stop it?"; phone re-shows a waiting approval or a missed answer when AgentFlow opens; approvals last 300 s; "Claude Code in <folder>, …" | 0027 | hw (WA-1, WA-3); **WA-2 partial**; WA-4 pending; screens sim (WA-S) |
| Native watch-mic capture (Track A) | 0001, 0003 | ⏳ needs FR570/970 |

## 3. Open issues and risks

- **Garmin's open-app prompt is refused on the FR265.** `openAppRequest` returned
  `Failure_PromptNotDisplayed` both times, about 3 s after AgentFlow closed (hardware, 12-13).
  The SDK only says the watch "chose not to display a message prompt". A retry after 30 s was added
  but is not tested yet. If WA-2 still fails, consider a Connect IQ background service
  (`Background.registerForPhoneAppMessageEvent` + `Background.requestApplicationWake`, both
  documented, FR265 listed, not used yet). That needs research and an ADR.
- **The iPhone notification didn't reach the watch at 22:02.** The reminder alert at 21:59 did.
  Suspects: the watch's bedtime quiet mode from 22:00, or the phone being unlocked in hand. That
  is the point of the daytime re-test.
- **Claude Code's AgentFlow sign-in.** Access tokens last 1 h and refresh tokens 30 days
  (`backend/app/oauth.py`). On 12-12 Claude Code didn't refresh: it got 401 and stopped, so the
  12-13 21:01 digest failed. The user signed in again at ~21:30 (`/mcp` → agentflow → Reconnect,
  6-digit code approved on the phone). If tomorrow's digest fails with 401 again, check the server
  log for `POST /token` (refresh) calls from Claude Code.
- **The server runs only while the session that started it is alive** (a background task). When
  it's down, the watch, phone, digest and AI apps all fail. A launchd job would fix this; not done.
- **Lost on a restart:**
  - server memory: pending MCP sign-in approvals, auth codes, Notion connect flows;
  - phone memory: walk-away state (a waiting approval, a missed answer). The server keeps the
    approval itself, and the phone's poll picks it up again.
- **Before anyone else uses it:**
  - encrypt synced thoughts at rest (they're plain in SQLite);
  - a privacy notice (audio and synced text go to OpenAI);
  - host the server somewhere other than this Mac;
  - a Resend domain plus `AGENTFLOW_EMAIL_PEPPER` (email codes are mock);
  - the $99 Apple account.
- **Simulator gallery builds no longer transmit** (ping/away/seen are skipped in GALLERY, TOUR and
  AD builds). A macOS pop-up appeared during a gallery run that still sent them; the user closed it.

## 4. Running it

**Server** (FastAPI on 127.0.0.1:8000, public through Tailscale Funnel):
```bash
cd /Users/skubi/AgentFlow && AGENTFLOW_DEV_WEBHOOK_INBOX=1 scripts/run-backend.sh
```
- Start it as a background task. It has no auto-reload, so **restart it after any server change**.
- The dev flag only enables the webhook test receiver.
- Check it:
  ```bash
  curl -s https://skubis-macbook-pro.tailc338d3.ts.net/healthz
  ```
- If the public address fails: make sure Tailscale is connected (menu bar), then run:
  ```bash
  scripts/tunnel.sh funnel
  ```
  The Tailscale CLI is `/Applications/Tailscale.app/Contents/MacOS/Tailscale`.
- `backend/.env` (gitignored) holds `OPENAI_API_KEY`, `NOTION_CLIENT_ID`/`SECRET` and
  `AGENTFLOW_PUBLIC_URL`. **Never print or stage it.** After every commit,
  `git status --short | grep -c '\.env'` must be 0.
- Database: `backend/data/agentflow.db`. Read it with `sqlite3 -readonly`. **Never print thought
  text**: count rows, compare, or check `like` patterns only.

**Mac helper:** the menu-bar app `/Applications/AgentFlow.app` (a login item) runs the bridge that
drives the user's own `claude` CLI. Never run `scripts/run-bridge.sh` alongside it.
- Config: `~/.agentflow/bridge.toml`, with one folder, `sandbox` = `~/AgentFlow-Sandbox`
  (`task_timeout_s` 900, $1 cap per task).
- Permission mode is acceptEdits: new files in the folder don't ask. `rm`/`mv`/`cp`/`sed` and
  other shell commands do ask, and the approval goes to the watch.
- The server log shows `bridge/heartbeat` lines while it's connected.

**Phone:** every install closes the app, so the user opens AgentFlow on the iPhone once afterwards
(it re-arms the mic and reconnects to the watch).
- Pull its diagnostics log over USB:
  ```bash
  xcrun devicectl device copy from --device 00008130-000974C414F8001C --domain-type appDataContainer --domain-identifier dev.agentflow.companionprobe --source "Library/Application Support/diagnostics.log" --destination /tmp/diag.log
  ```

**Evening digest** (ADR 0025, `docs/EVENING_DIGEST.md`):
- A Claude app scheduled task, `agentflow-evening-digest`, cron `0 21 * * *`. Its prompt is in
  `~/.claude/scheduled-tasks/agentflow-evening-digest/SKILL.md`.
- It needs the Mac awake, the Claude app open, the server running, Sync Thoughts on, and "Let AI
  apps add notes" on (both are on).
- Check runs with the scheduled-tasks tools (`list_task_runs`).
- On 401: `/mcp` → **agentflow** (the "User" entry, not the "Custom connector") → Reconnect →
  approve the code on the phone under Setup → AI apps (MCP).
- Change the prompt only when the user asks. Keep the copy in `docs/EVENING_DIGEST.md` in step.

**Admin** (`scripts/agentflow-admin.sh`):
- `devices`
- `revoke <id>`
- `pair-confirm <code>`
- `tasks` (status and timing, never text)
- `recordings`
- `reports`
- `purge-stale`
- `bridge-token`

## 5. Build, install, test

**Tests:**
- Backend (112 passed):
  ```bash
  cd backend && uv run --group dev pytest -q
  ```
- Bridge (29 passed):
  ```bash
  cd bridge && uv run --group dev pytest -q
  ```
- Voice routing (33/33): `scripts/test-voice-route.sh`
- Reminder phrases (54/54): `scripts/test-reminder-parse.sh`
- Security checks against the live server:
  ```bash
  python3 -I scripts/security-check.py https://skubis-macbook-pro.tailc338d3.ts.net
  ```

**Watch app.** Build all four devices; JDK 21 is needed on PATH:
```bash
export PATH=/opt/homebrew/opt/openjdk@21/bin:$PATH; for d in fr265 fr265s fr970 fr57042mm; do scripts/build-watch.sh agentflow $d https://skubis-macbook-pro.tailc338d3.ts.net; done
```
- Then copy `build/agentflow-fr265.prg` to `~/Desktop/AGENTFLOW-NEW-APP.prg`; that's the only file
  the user sideloads.
- The current Desktop copy is from 2026-12-13 21:51.

**Layout check** after any watch UI change:
```bash
scripts/watch-gallery.sh <out dir> fr265 fr265s
```
- It screenshots all 25 gallery screens in the simulator.
- `swift scripts/watch-gallery/sheet.swift <dir> <out.png>` makes a contact sheet.
- The gallery **overwrites `build/agentflow-<dev>.prg`**, so rebuild the normal builds afterwards.
  Never sideload a gallery or tour build.

**iPhone app:**
```bash
cd ios/CompanionProbe && xcodebuild -project CompanionProbe.xcodeproj -scheme CompanionProbe -destination 'platform=iOS,id=00008130-000974C414F8001C' -configuration Debug -derivedDataPath /tmp/afdd -allowProvisioningUpdates AGENTFLOW_SERVER_URL=https://skubis-macbook-pro.tailc338d3.ts.net build
```
```bash
xcrun devicectl device install app --device 00008130-000974C414F8001C /tmp/afdd/Build/Products/Debug-iphoneos/CompanionProbe.app
```
- The phone must be unlocked.
- It's signed with free personal team `J48W6UD673`.
- New Swift files are picked up automatically (synchronized groups).

**API contract.** After an endpoint change, regenerate `protocol/openapi.v0.json` with the command
in `docs/API.md`.

## 6. Lessons from hardware (don't rediscover)

**Sideloading the watch app:**
- Use OpenMTP → `GARMIN/APPS`.
- Quit Garmin Express **and Brave** first; both grab the watch's USB connection.
- Close OpenMTP before unplugging.
- The watch says "<App name> has been installed". Check the name.
- Replacing a `.prg` can wipe that app's storage. If requests fail afterwards, pair again (watch
  Settings → Watch pairing) and revoke the stale device.
- Watch crash logs: `GARMIN/APPS/LOGS/CIQ_LOG.YML`.

**Garmin error codes seen:**
- `-104`: phone not connected over Bluetooth.
- `-200`: raw body rejected; the FR265 must send base64 in JSON.
- `-102`: request too large (a body of 32 KB or more).

**Watch ↔ phone:**
- `away` does reach the phone when AgentFlow closes.
- `registerForPhoneAppMessages` hands a just-opened app the messages sent while it was closed, so
  the watch ignores messages until Home has shown once.

**Phone:**
- When the phone is locked, a sync can arrive minutes late. The phone's retry delivers it (seen
  with a reminder result: 2.5 min).

**Claude Code:**
- acceptEdits allows new files without asking. To test approvals, ask for a delete (`rm`).

**Round screens:**
- One-line hints of about 24 characters or more get clipped at the bottom edge (Working screen, fixed
  12-13). Check new hints in the gallery.

**Monkey C:**
- No per-byte loops over KB-sized buffers; they tripped the watchdog.

**APIs:**
- Never trust an API from memory. Garmin's docs are local, at
  `$(cat ~/Library/Application\ Support/Garmin/ConnectIQ/current-sdk.cfg)doc/Toybox/`, and every
  API used is cited in `docs/GARMIN_COMPATIBILITY.md`.
- The iOS Connect IQ SDK headers are under
  `/tmp/afdd/SourcePackages/checkouts/connectiq-companion-app-sdk-ios/` after a build.

**Claude.ai and tool lists:**
- claude.ai caches the MCP tool list. After adding or renaming a tool, disconnect and reconnect
  the connector.

## 7. Code map

- **`garmin/agentflow/source/`**: the watch app (app ID `7f629b48…8b20`; fr265, fr265s, fr570
  42/47, fr970).
  - `Session.mc`: the state machine, with timeouts on every state. Walk-away state: `bgAgent` and
    `_opened`.
  - `PhoneMic.mc`: the iPhone-mic source. **Its header comment is the full watch ↔ phone message
    list.**
  - `VoiceViews.mc`: Home, Recording, Review, Saved, Error.
  - `AskViews.mc`: Send to, Working, Stop it?, approval, answer.
  - `AgentFlowApp.mc`: entry point and `Nav`.
  - `Theme.mc`: colours and layout helpers.
  - `SettingsViews.mc`: Settings and watch pairing.
  - `Gallery.mc` / `Tour.mc`: simulator only.
  - Shared code is in `garmin/common/`. The build script generates `BuildConfig.mc` (URL, GALLERY,
    TOUR, AD flags).
- **`ios/CompanionProbe/CompanionProbe/`**: the iPhone app (SwiftUI, Connect IQ iOS SDK).
  - `Coordinator.swift`: watch messages, recording, routing, ask Claude / Claude Code, approvals,
    reminders, walk-away state.
  - `VoiceRoute.swift`: voice routing and folder names.
  - `ReminderParse.swift`: spoken times → date.
  - `Reminders.swift`: EventKit.
  - `WatchLink.swift`: the Connect IQ link, including `openApp`.
  - `Notifier.swift`: local notifications.
  - `ThoughtSync.swift`, `Webhooks.swift`, `Notion*.swift`, `IntegrationsView.swift` (AI apps).
  - `BackendClient.swift`, `DiagLog.swift`.
- **`backend/app/`**: FastAPI.
  - `api/`: recordings, tasks (including `GET /v0/tasks/projects`), bridge, mcp, accounts.
  - `mcp_app.py`: MCP tools.
  - `oauth.py`: AI-app sign-in.
  - `config.py`: limits (`approval_ttl_s` 300).
  - `agents/`.
- **`bridge/agentflow_bridge/`**: the Mac helper.
  - `runner.py`: the `claude -p` flags, ASK and DENY rules.
  - `hook.py`: the permission hook.
- **`mac-app/`**: the menu-bar app (`scripts/build-mac-app.sh`).
- **Docs:**
  - `docs/TECHNICAL_VALIDATION.md` (every test result);
  - `docs/API.md`;
  - `docs/GARMIN_COMPATIBILITY.md`;
  - `docs/REVIEW-2026-12-12.md` (whole-system review; F1–F7 done, F8 = signing);
  - `docs/EVENING_DIGEST.md`;
  - `docs/ROADMAP.md`;
  - `docs/adr/`.

## 8. User decisions to remember

**Platform:**
- Garmin + Claude only. Apple Watch is not for now. Anthropic has a free official Claude Apple
  Watch app; only Claude Code control plus capture-to-memory might be worth adding later, and that
  would change CLAUDE.md.
- Phase 1 work started under an approved exception (ADR 0002). Track A is still owed.
- Microphone by device: watches with a mic use it; watches without one use the iPhone (ADR 0003).
  One iPhone app serves all watches (ADR 0004).

**Costs:**
- Each user brings their own Claude (plan via the Mac, or an API key). The developer pays no model
  costs.
- Transcription stays on the developer's OpenAI key (about $0.0015 per recording).

**Business model** (not built; needs an ADR):
- Garmin app free; iPhone subscription $39/yr with a 7-day trial; $80 Founder Lifetime for the
  first ~500 buyers; no monthly plan.
- The Apple review test of the always-armed mic is **on hold until the user is ready to sell**.

**On hold or dropped:**
- On hold: Phase 6 (store and TestFlight), the Live Activity, answers to Notion.
- Dropped: Granola.
- Undecided: hold-to-talk.

**Feature defaults (12-13):**
- Digest at 9 PM, saved to Thoughts.
- Approvals wait 5 min.
- BACK leaves a task running; START then confirm stops it; DOWN on Home shows it.
- Folder by voice: "Claude Code in <folder>, …".

## 9. Rules that must not slip

- Label every result **hardware**, **simulator only** or **mock**. Only hardware counts as
  validated.
- Never invent APIs. Check the local SDK docs and cite them.
- Never automate Claude Code permission approvals, and never approve OS prompts for the user.
- AI apps only get what the user turns on (Sync, AI notes). They can never change or delete.
- No secrets in Git (`.env`, `*.der`, `*.pem`). The developer key lives in `~/.garmin/`.
- Raw audio is deleted after transcription. The original transcript is kept apart from cleaned
  text.
- Retries and memory stay bounded (watch: at most 2 retries; the open-app request: at most 2
  tries).
- The backend binds to 127.0.0.1.
- Every significant decision gets an ADR. Update `docs/TECHNICAL_VALIDATION.md` with every test.

## 10. Suggested next work (the user picks)

1. Act on the WA-2 re-test. If the open-app prompt stays refused, research the background-service
   route in §3 (ADR first).
2. A real Slack webhook (about 15 min: an incoming webhook pasted into AgentFlow → Webhook).
3. Keep the server running without a Claude session (launchd), so the digest and the watch don't
   depend on one.
4. Encrypt synced thoughts, and write the privacy notice.
5. ASK-3 (Ask Claude with your own API key) and MH-2 (the menu-bar app panel).
6. Going public: hosting, Resend, the Apple Developer ID. Then the business model ADR and the
   in-app purchase.
7. Track A once an FR570/970 arrives.
