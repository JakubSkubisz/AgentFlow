# HANDOFF — AgentFlow (for the next session)

Read this file and `CLAUDE.md` first. `CLAUDE.md` has the standing rules; this file has the
current state and the next tasks. Last updated: 2026-12-13, night (digest, reminders, walk-away
built). **Section 0000 is the newest state; read it first.**

- Repo: https://github.com/JakubSkubisz/AgentFlow (private), branch `main`
- Local path: `/Users/skubi/AgentFlow`

---

## 0000. Newest: digest, reminders, walk-away (2026-12-13, night)

The user picked three features from the "what else" list. All three are built. None is tested on
hardware yet.

| Feature | ADR | State |
|---|---|---|
| **Evening digest:** a Claude app scheduled task at 9:01 PM puts the day's thoughts into Tasks / Ideas / Questions and adds one note "Evening digest · …" via MCP | 0025, docs/EVENING_DIGEST.md | Task `agentflow-evening-digest`. The first run (21:01) failed: Claude Code's sign-in had expired and it never refreshed (401). The user signed in again, and DG-1 passed (3 tasks). Two runs a minute apart saved the same digest twice; one copy was deleted, and the prompt now skips a repeat run on the same day. If it fails again with 401: `/mcp` → agentflow → Reconnect. |
| **Reminders:** "Remind me to call Sam at 5" → Review shows "Reminder / Call Sam / today 5:00 PM" → START sets an iPhone reminder (EventKit), whose alert mirrors to the watch | 0026 | Phrase tests 54/54 (`scripts/test-reminder-parse.sh`). Gallery OK on fr265/fr265s. Server accepts `reminder`. |
| **Walk away:** BACK on Working leaves (task keeps running); START → "Stop it?"; Home shows "Claude Code working", DOWN shows it; the phone re-shows a waiting approval / missed answer when AgentFlow opens, and calls `openAppRequest` + iPhone notification when the watch is away; approvals last 300 s; "Claude Code in <folder>, …" picks the Mac folder | 0027 | Voice tests 33/33, backend 112, builds clean. All 25 gallery screens checked on fr265/fr265s (**simulator only**). The Working screen's one-line hint was clipped by the round edge, so the timer moved next to the name ("Claude Code · 1:15") and the hints became two lines ("Back: leave" / "Start: stop"). Gallery builds no longer transmit (a macOS pop-up stalled an earlier gallery run; the user closed it). |

Hardware (2026-12-13, ~22:00): RM-1, RM-2, WA-1 and WA-3 **PASS**. WA-2 is **partial**. With AgentFlow closed, Garmin's open-app prompt was refused (`Failure_PromptNotDisplayed`), and the iPhone notification didn't reach the watch at 22:02 (bedtime quiet mode or an unlocked phone are suspected). Reopening AgentFlow showed the approval correctly. The phone now retries the open request once after 30 s. Re-test in the daytime with the phone locked. WA-4 (Stop) and RM-3 (Reminders not allowed) are still to test.

## 00. Whole-system review (2026-12-12, late)

**2026-12-13: Fix-first F1–F7 done in code** (status at the end of the table in docs/REVIEW-2026-12-12.md;
ADR 0024). Backend 110 passed, bridge 29 passed. Watch builds fr265/fr265s/fr970/fr570 clean, and the
gallery layout was checked. Hardware re-test the same evening: PASS (TECHNICAL_VALIDATION RT-1 to RT-4). Redo then became one press with a safety net on the phone, also PASS on hardware: after DOWN,
then BACK while it records again, the first thought stays in Thoughts. Fix-first F1–F7 are done
and verified. F8, the free signing, remains: the phone app stops opening Dec 17 ~11 PM CST.
Five reviewers walked real scenarios through watch, phone, Mac, backend and product:
**docs/REVIEW-2026-12-12.md**. Start with its "Fix first" table (F1–F8, all re-checked in code),
then the workflow list. Nothing was changed by the review itself.

## 000. Business model (user's direction, 2026-12-12 — not built yet, needs an ADR)
- **Garmin app: free.** The only paid part is a subscription in the **iPhone app** (Apple in-app purchase).
- **Pricing:** $39/year (auto-renewing, 7-day free trial), no monthly plan. **$80 "Founder Lifetime"**
  (one-time non-consumable purchase) for the first ~500 buyers / the beta, then raise lifetime to ~$99–129.
- Same fair-use limit (daily recording cap, ADR 0014) for annual and lifetime.
- Suggested split (to confirm): free = watch capture + Thoughts library + ~10 recordings/day + Ask Claude
  (user's own Claude); paid = unlimited recordings, Claude Code with watch approvals, Notion / webhooks /
  Type on Mac, AI apps searching and adding thoughts (MCP).
- Economics checked: ~$0.0015/recording transcription → heavy user (20/day) ≈ $11/yr; Apple keeps 15%
  (Small Business Program) → ~$33/yr net per annual user, ~$68 once per lifetime buyer.
- Before selling: the "Fix first" list in docs/REVIEW-2026-12-12.md (F1–F7 done and verified
  2026-12-13), the Apple review test of the always-armed background mic (biggest go/no-go risk),
  the server off the Mac, and a privacy notice.
- **Apple review test: on hold, user's decision 2026-12-13, until they're ready to sell.** It isn't
  needed for their own use: developer builds aren't reviewed. Keep "Arm mic for the watch" on, since
  every watch without a mic (FR265) records through it while the phone is locked. Without it, the
  phone app must be open on screen. Until the $99 account exists, re-sign the free build weekly:
  the current one stops opening Dec 17, ~11 PM CST.
- Apple Watch: not now. Anthropic shipped a free official Claude Apple Watch app on 2026-12-01; only
  Claude Code control + capture-to-memory would be worth adding later (would change the "Garmin only" rule in CLAUDE.md).

## 0. Latest: integrations finished (2026-12-12, evening)

The integrations plan the user chose is **done**: phone webhooks → Notion → MCP server → voice
routing. Granola was **dropped** by the user. Each piece has an ADR and a row in
`docs/TECHNICAL_VALIDATION.md`.

| Piece | ADR | Result |
|---|---|---|
| Phone webhooks (Standard Webhooks, signed, queued on the phone) | 0018 | WH-1 ✅ hardware; only the dev test receiver so far |
| Notion (OAuth through the server, pages from the phone, "Also save notes") | 0019 | NO-1 ✅ hardware |
| MCP server at `<public URL>/mcp`, opt-in Sync Thoughts, phone-approved OAuth (6-digit code) | 0020 | MC-1 ✅ claude.ai, MC-2 ✅ Claude Code 2.1.346 |
| Voice routing ("Notion, …", "Ask Claude Code to …"); Review confirms before sending | 0021 | VR-1 ✅ hardware |
| AI apps add notes (MCP `add_thought`, opt-in, 50/day) | 0022 | AN-1 ✅ claude.ai + phone |
| Search by meaning (OpenAI `text-embedding-3-small`, 512 dims, labelled strong/possible) | 0022 | NS-1 ✅ claude.ai, after one fix |
| Answers to Notion (switch, off by default) | 0022 | built, **untested: the user doesn't want it for now**. Leave it off; don't push it |
| Watch cleanup: one-at-a-time "Send to" picker, full approval command, shared layout; Preview screens removed | 0023 | WL-1 ✅ FR265 (user); FR265S simulator only |

**Running state:**
- **Backend:** started as
  ```bash
  AGENTFLOW_DEV_WEBHOOK_INBOX=1 scripts/run-backend.sh
  ```
  - The dev flag only enables the webhook test receiver at `/v0/dev/webhook-test`.
  - `backend/.env` holds `AGENTFLOW_PUBLIC_URL=https://skubis-macbook-pro.tailc338d3.ts.net`; the MCP server only exists when it's set.
  - It also holds `OPENAI_API_KEY` and `NOTION_CLIENT_ID` / `NOTION_CLIENT_SECRET`. **Never print or stage them.**
  - Embeddings default to `openai`. Set `AGENTFLOW_EMBEDDINGS=off` for word-only search.
- **Installed:** the iPhone app and watch app were installed 2026-12-12. The free-team phone build expires **Dec 17, ~11 PM CST** (profile ExpirationDate 2026-12-18T05:00:36Z, read from the installed build on 2026-12-13). Reinstalling before then does NOT extend it: Xcode reuses the same 7-day profile until it runs out. Rebuild and reinstall after it expires, or use the $99 account.
- **Connected AI apps** (iPhone → Setup → Integrations → AI apps): claude.ai, reconnected once, so an older "Claude" entry may still be listed and can be removed; and Claude Code, from a test folder whose registration was removed.
- **Sync Thoughts and Let AI apps add notes:** both **on** for the user's account.

**Important things to know:**
- **claude.ai caches the tool list.** After adding or renaming an MCP tool, the user must disconnect and reconnect the connector (Settings → Connectors → AgentFlow). Changing a tool's behaviour or results doesn't need that.
- **In-memory state:** pending MCP approvals, auth codes and Notion connect flows live in memory. A server restart drops any connection in progress; tokens and clients are in the DB and survive.
- **Privacy, owed before anyone else uses the server:**
  - Synced thoughts and their meaning vectors sit **unencrypted** in SQLite, so they need encryption at rest.
  - A **privacy notice** is needed: audio goes to OpenAI for transcription, and synced text goes to OpenAI for search.
- **Personal data:** the user's transcripts are private. When debugging, count rows and compare scores, never print thought text (as done for NS-1).
- **Watch layout check:** `scripts/watch-gallery.sh <out dir> [devices]` screenshots every screen in the simulator (`Gallery.mc`, `AGENTFLOW_GALLERY=1`). `swift scripts/watch-gallery/sheet.swift <dir> <out.png>` makes a contact sheet. Run it after any watch UI change. Never sideload a gallery or tour build.
- **Voice routing phrases:** run the test with
  ```bash
  scripts/test-voice-route.sh
  ```
  It covers 20 phrases. Add a case there whenever the matcher changes.
- **Using AgentFlow from Claude Code in any project:**
  ```bash
  claude mcp add --transport http --scope user agentflow https://skubis-macbook-pro.tailc338d3.ts.net/mcp
  ```
  Then approve it on the phone.

**What we can continue with:** the user picks; this order is only a suggestion.
1. **Slack webhook for real**, about 15 min: create a Slack incoming webhook and paste it into AgentFlow → Webhook. Notes and answers then land in a channel. Webhooks have only reached the dev receiver so far.
2. **Encrypt synced thoughts** at rest, plus a short privacy notice. Needed before any other user.
3. **Codex with the MCP server.** Same steps as MC-2. ChatGPT needs a Business/Enterprise plan for custom connectors.
4. **Going public:**
   - hosting instead of the Mac;
   - a Resend domain and `AGENTFLOW_EMAIL_PEPPER` (email codes are mock until then);
   - the Apple Developer ID ($99/yr) for the iPhone app and the Mac app.
5. **Track A:** buy an FR570 or FR970 to test recording on the watch itself. This is still owed for Phase 0.
6. **Still pending from earlier:**
   - ASK-3: Ask Claude with the user's own API key;
   - MH-2: the Mac menu-bar app panel;
   - armed-mode endurance tests (battery while locked, phone call, music);
   - Claude Code refusing cleanly when the Mac is offline.
7. **On hold, per the user:** Phase 6 (store and TestFlight), the Apple review test of the armed mic
   (2026-12-13, until ready to sell), the Live Activity, and answers to Notion.

## 1. Where things stand

| Area | State |
|---|---|
| Phase 0, Track B (FR265 button + iPhone mic) | ✅ verified on hardware |
| Phase 0, Track A (native capture on the watch) | ⏳ blocked: needs a Forerunner 570 (recommended) or 970 |
| Phase 1, watch app UI | ✅ all acceptance criteria met 2026-12-11, under a **user-approved exception** (docs/adr/0002-phase1-exception.md) |

The full evidence is in `docs/TECHNICAL_VALIDATION.md`: rows T1–T2, B0–B2, S1 and P1-1 to P1-4.

**Hardware results:**
- **FR265 uploads (T1, T2):**
  - Raw ByteArray bodies fail on-watch with `-200`, so this device must send base64 inside JSON.
  - Base64 works up to 16 KB per request, at about 9 KB/s.
  - 32 KB fails with `-102` (Bluetooth request too large).
- **Track B (B0–B2):** watch START → iPhone records → HTTPS → OpenAI transcription → text back on the watch.
  - 9 of 10 scripted phrases correct, word error rate 2.5%.
  - About 0.9 s of server time per recording.
  - The one miss was a clipped first word.
- **Security (S1):** 20/20 checks pass against the live tunnel. Rerun with `python3 -I scripts/security-check.py <https-url>`.
- **New AgentFlow watch app (P1-1):** the full voice loop works through the new screens on the FR265 (2 runs). The user confirmed:
  - the buzz, the Listening screen, and Review with Send/Redo;
  - the preview screens;
  - Allow needing two presses.

- **Phase 1 closed (P1-2 to P1-4, 2026-12-11):**
  - 10/10 runs without a crash, 8/8 scripted phrases word for word.
  - First word kept ("Send a message to Sam…"), so B2 #6 is fixed.
  - Error screens verified on hardware: app closed, Bluetooth off, server down, 30 s timeout, link lost mid-recording.
  - Full flow works by touch alone and by buttons alone.
  - FR265S and FR970 screen sizes checked in the simulator only.
- **Not yet on the user's watch:** the shrink-to-fit error text fix. The phone app's plain-language errors are installed, but the new wording hasn't been seen on the watch.

- **Built and verified on hardware 2026-12-11/12** (TECHNICAL_VALIDATION AM-1, S2, H-1, TL-1):
  - **Armed mode:** the iPhone mic runs in the background, so the watch works with the phone locked or another app open.
    - On by default; the app arms itself whenever it opens.
    - 0.5 s of pre-roll, kept only in memory.
  - **Stable URL:** https://skubis-macbook-pro.tailc338d3.ts.net via Tailscale Funnel (ADR 0005). Security checks 20/20 on it.
  - **Buzz patterns:** `Haptics.mc`, plus Settings → Test buzzes.
  - **Thoughts library:** the iPhone app's "Thoughts" tab. On-phone only, no backend sync yet.

## 2. What the user wants next

Still owed by the user (armed mode endurance, ROADMAP ADR 0003 list):
- 30–60 min locked: battery % before/after, then a watch recording.
- A phone call, then a watch recording, then reopen the app (should re-arm).
- Music playing while recording (optional).

Done 2026-12-12 (verified on hardware):
- Offline queue (ADR 0006, OQ-1).
- Save · Ask · Redo on the watch.
- Latency cut to 2.3–3.8 s (LAT-1).
- Persistent diagnostics log on the phone. Pull it over USB:
  ```bash
  xcrun devicectl device copy from --device 00008130-000974C414F8001C --domain-type appDataContainer --domain-identifier dev.agentflow.companionprobe --source "Library/Application Support/diagnostics.log" --destination /tmp/diag.log
  ```
- Every phone-app install closes the app. Tell the user to reopen it so the mic re-arms.

**Privacy, decided 2026-12-12 (ADR 0007, verified PRIV-1):**
- No backend sync of Thoughts. Thoughts stay on the phone.
- The server erases each transcript once the phone acknowledges it (`POST /v0/recordings/{id}/ack`), or after 24 h at most.
- SQLite runs with `secure_delete` on.
- All earlier transcripts were erased.
- Sync, if ever added: opt-in, ideally end-to-end encrypted.
- **Still owed before others use the app:** a privacy notice saying the audio goes to OpenAI for transcription.

**Phase 3, Ask Claude: built and verified on hardware 2026-12-12 (ADR 0008, ASK-1).** The server is signed in to Claude with `ant auth login` (Console, "skubi's Individual Org"); the sign-in renews itself but runs out after some weeks: `ant auth status`, then `ant auth login` again.
- Server: `backend/app/agents/` (adapter, `ClaudeAgent` with `claude-opus-5-5` at effort low, `MockAgent`, task runner) and `backend/app/api/tasks.py`. Scope `agent:ask`, already granted to the iPhone.
- Phone: `askClaude` in `Coordinator.swift` (create task, poll ≤90 s, store answer in `result`, ack). Thoughts shows "Claude's answer".
- Watch: `AskViews.mc` ("Thinking" screen, answer screen). Claude Code is still a preview.
- The user's claude.ai Pro/Max chat subscription can't serve API calls from our server. Claude Code tasks (Phase 4) use the user's own Claude Code sign-in instead.

**Phase 4, Claude Code from the watch: built and verified on hardware 2026-12-12 (ADR 0009, CC-1).**
- Direction (user, 2026-12-12): every user brings their own Claude (Pro/Max plan or API key); the developer pays no model costs.
- Bridge (`bridge/`, `scripts/run-bridge.sh`) runs on the Mac and drives the user's own `claude` CLI (`claude -p`, `--restricted`, acceptEdits). Permission prompts reach the watch through the PermissionRequest hook (`bridge/agentflow_bridge/hook.py`). Never automate approvals.
- Config `~/.agentflow/bridge.toml` (folder `sandbox` = `~/AgentFlow-Sandbox`, $1 cap); token `~/.agentflow/bridge-token` (0600), made with `agentflow-admin.sh bridge-token`.
- Needs Claude Code installed and signed in on the Mac (`curl -fsSL https://claude.ai/install.sh | bash`, then `claude` once). The bridge log says at startup whether it's signed in.
- Phone: `askAgent` in `Coordinator.swift` (Claude and Claude Code, approvals forwarded, notification). Watch: Working screen with live step, `AskApprovalView` (press twice to Allow, Back denies).
- Phone app reinstalled 2026-12-12 (free-team profile expires Dec 17, ~11 PM CST; see above). Watch app sideloaded the same day.
- If the public URL fails: Tailscale had disconnected on 2026-12-12; `Tailscale up` then `scripts/tunnel.sh funnel` fixed it.
- `scripts/agentflow-admin.sh tasks` shows recent tasks (status and timing, never text).

Next build steps after that:
0. **Phase 5 built (ADR 0012):** accounts by email code (mock mailer until a Resend domain is set: the code is in the server log as [MOCK]); devices added and removed on the phone (watch: Settings → Watch pairing; Mac: `scripts/pair-mac.sh`); token rotation; risky commands (Are you sure? / block); Always allow → native Claude Code allow rules. Verified on hardware 2026-12-12 (P5-1..3). Before a public launch: Resend domain, AGENTFLOW_EMAIL_PEPPER, hosting. Daily transcription cap done (ADR 0014, 30 min/24 h).
0. **Phase 2 built (ADR 0011):** OpenAI cleanup (`gpt-6-luna`) kept apart from the original with an intent guard; watch Review shows "Cleaned up"; Setup → Word list; watch "Type on Mac" (bridge pastes at the cursor; needs Accessibility for the app running the bridge, else it copies). Verified on hardware 2026-12-12 (P2-1, P2-2). Transcription moved to `gpt-transcribe` (ADR 0013), with the word list sent as `keywords`.
0. **Ask Claude on the user's own Claude (ADR 0010):** onboarding on the phone chooses Claude plan (through the Mac) or API key (phone-direct, Keychain). Server default `AGENTFLOW_AGENT=bridge` never calls Claude. ASK-2 (plan) verified on hardware 2026-12-12; ASK-3 (API key) pending.
1. **Transcription stays on the developer's OpenAI key** (user decision 2026-12-12: cheap, ~$0.0015 per recording). Claude costs are all on each user's own account.
3. **Live Activity** "Armed" badge on the lock screen: **on hold** (the user said 2026-12-12). Needs a widget extension target.

**Starting the next session:**
1. Start the backend:
   ```bash
   scripts/run-backend.sh
   ```
2. Check the Funnel URL answers (§3).
3. Ask the user to open CompanionProbe once so it re-arms.

Nothing needs rebuilding unless code changes.

Still undecided by the user:
- **Hold-to-talk** (hold START, release to stop), like the Pebble Index 01 ring.
- **Track A:** once an FR570/970 is bought.
- **Armed-mode endurance tests:** battery over 30–60 min locked, a phone call, music.

### Decided: microphone source by device (docs/adr/0003-mic-source-by-device.md)
The user chose this on 2026-12-11: watches **with** a mic use it, and watches **without** one use the iPhone mic. Nothing is built yet.

- **Auto-detect at runtime:**
  - `(Toybox has :Audio) && (Audio has :Capture)` plus `isFormatSupported` → **WatchMic**. Uploads go through Garmin Connect, so the AgentFlow iPhone app isn't needed.
  - Otherwise → **PhoneMic** (the FR265 today).
  - Settings → Microphone offers Auto / Watch / iPhone.
- **PhoneMic, so the app doesn't have to stay open:**
  1. **Armed mode — build first.**
     - Arm once in the iPhone app; the session keeps running in the background and only the START→stop slice is uploaded.
     - About 0.5 s of pre-roll should fix the clipped first word.
     - A Live Activity shows the mic is armed.
     - New watch error: "Phone mic not armed. Open the iPhone app."
  2. **Push to Talk experiment.**
     - `requestBeginTransmitting` after a CoreBluetooth event may start the mic from the background.
     - Unverified with Connect IQ messages. Probably needs the paid Apple Developer Program.
  3. **Desk mode — later.** START calls the Mac backend through Garmin Connect, and the Mac records with its own mic.
- **Ruled out:** `AudioRecordingIntent` (Shortcuts, Action Button). It can't start recording from the background.

### Decided: one iPhone app for all watches, with a Thoughts library (docs/adr/0004-one-app-thoughts-library.md)
- **Watches with a mic also go through the AgentFlow iPhone app.**
  - Audio chunks travel over `Communications.transmit`.
  - The watch buffers while the phone is out of reach.
  - Garmin Connect `makeWebRequest` is the fallback.
- **Every capture is saved** in the app's library, Pebble-style: search, filters, export, offline queue with auto-retry.
- **Watch actions:** default is "save as a thought"; sending to Claude or Claude Code is the Ask action.
- **Not measured yet:** `transmit` throughput and reliability for audio. Test on an FR570/970 before relying on it.

## 3. Starting a test session (stable URL since 2026-12-11, ADR 0005)

The server's public address is now fixed: **https://skubis-macbook-pro.tailc338d3.ts.net** (Tailscale Funnel).
Both apps have it built in, so a new session needs **no rebuild and no re-pairing**.

1. Start the backend as a background task:
   ```bash
   scripts/run-backend.sh
   ```
2. The Funnel normally comes back by itself (it was started with `--bg` and survives reboots). Check it:
   ```bash
   curl -s https://skubis-macbook-pro.tailc338d3.ts.net/healthz
   ```
   - If that fails, make sure Tailscale is running and connected (menu bar icon), then run `scripts/tunnel.sh funnel`.
   - The Tailscale CLI is at `/Applications/Tailscale.app/Contents/MacOS/Tailscale`.
   - Turn it off with `scripts/tunnel.sh funnel-off`.
   - Fallback if Tailscale is unavailable: `scripts/tunnel.sh` (Cloudflare quick tunnel, random URL, which means rebuilding both apps as below).
3. The Mac must stay awake (lid open) while testing.

**Rebuilding (only when code changes):**
```bash
scripts/build-watch.sh agentflow fr265 https://skubis-macbook-pro.tailc338d3.ts.net
```
- This writes `build/agentflow-fr265.prg`. Copy it to `~/Desktop/AGENTFLOW-NEW-APP.prg` so the user can't pick the wrong file.
- Sideloading a new `.prg` wipes the watch app's storage, so the watch must pair again.

```bash
cd ios/CompanionProbe && xcodebuild -project CompanionProbe.xcodeproj -scheme CompanionProbe -destination 'id=00008130-000974C414F8001C' -configuration Debug -derivedDataPath /tmp/afdd -allowProvisioningUpdates AGENTFLOW_SERVER_URL=https://skubis-macbook-pro.tailc338d3.ts.net build
```
```bash
xcrun devicectl device install app --device 00008130-000974C414F8001C /tmp/afdd/Build/Products/Debug-iphoneos/CompanionProbe.app
```
- After a rebuild with a different URL, the phone app switches to it by itself; a URL typed by hand is kept otherwise.
- Installing kills the running app, so the user must open it once to re-arm the mic.
- The iPhone app is signed with a **free personal team** (team `J48W6UD673`). It **expires 7 days after install**, so rebuild and reinstall when it stops opening.

**Admin:**
```bash
scripts/agentflow-admin.sh devices
```
```bash
scripts/agentflow-admin.sh pair-confirm <code>
```
```bash
scripts/agentflow-admin.sh reports
```
```bash
scripts/agentflow-admin.sh purge-stale
```
- One stale `uploading` recording is left over from the security test. Run `purge-stale` to clear it.

## 4. Practical lessons from hardware (do not rediscover)

- **Sideloading on macOS:** OpenMTP → `GARMIN/APPS`.
  - **Quit Garmin Express** first; it grabs the USB connection.
  - **Quit Brave** too: it held the watch's USB connection and blocked OpenMTP.
  - Close OpenMTP before unplugging.
  - The watch confirms with "<App name> has been installed". **Check the name.** The user once copied the old probe by mistake.
- **Old probe builds** were moved to `build/probes/` so they can't be confused with the product app.
  - The probe was deleted from the watch. Restore it only for transport benchmarks.
- **Replacing a `.prg` wipes that app's Storage**, so a watch token is lost and the app must pair again. Revoke the stale device afterwards.
- **Watch crash logs:** `GARMIN/APPS/LOGS/CIQ_LOG.YML` (or `.BAK`). Ask the user to copy it into `build/`.
- **Monkey C:** no per-byte loops over KB-sized buffers. That tripped the watchdog.
- **Garmin error codes seen:** `-104` = phone not connected over BLE. `-200` = raw body rejected. `-102` = request too large.
- **Simulator screenshots:**
  - Launch with `monkeydo build/<app>.prg fr265`.
  - Find the window ID with a small CoreGraphics Swift script.
  - Capture with `screencapture -x -o -l <id>`. Screen-recording permission has been granted.
  - Use a **tour build** (`AGENTFLOW_TOUR=1 scripts/build-watch.sh agentflow fr265 <url>`) to step through every screen. **Never sideload a tour build.**
  - The latest sheet is `docs/images/phase1-screens-fr265-simulator.png`.
- **Do not trust the API from memory.** Garmin's official API docs are local at `$(cat ~/Library/Application\ Support/Garmin/ConnectIQ/current-sdk.cfg)doc/Toybox/`. Check every API there.
- **monkeyc needs JDK 21** on PATH: `/opt/homebrew/opt/openjdk@21/bin`. `scripts/build-watch.sh` sets this.

## 5. Code map

- **`garmin/agentflow/`** — the product app. App ID `7f629b48…8b20`. Targets fr265, fr265s, fr570 42/47 and fr970; builds with 0 warnings.
  - `AgentFlowApp.mc`: app entry point and the `Nav` module.
  - `Session.mc`: state machine. Every state has a timeout: start 6 s, result 30 s, recording cap 31 s.
  - `PhoneMic.mc`: the mic source (Track B). Native capture should implement the same `start`/`stop`/`cancel`/`readyError`/`name`.
  - `Theme.mc`: colours, text, pills, icons, buzz.
  - `VoiceViews.mc`: Home, Recording, Transcribing, Review (with voice-route "To Notion"), Saved, Error, short-recording check.
  - `AskViews.mc`: Send to picker, Working, Claude Code approval, Answer. All real; the Preview screens were removed (ADR 0023).
  - `Gallery.mc`: simulator-only layout gallery, gated by `BuildConfig.GALLERY`.
  - `SettingsViews.mc`: Settings menu and watch pairing.
  - `Tour.mc`: simulator-only tour, gated by `BuildConfig.TOUR`.
- **Phone ↔ watch messages:**
  - Watch → phone: `{"cmd": start|stop|cancel|ping}`.
  - Phone → watch: `{"type": state|transcript|error, "text": …}`. The state texts the watch acts on are `recording` and `transcribing`.
- **`garmin/common/`** — `Api.mc`, `Pairing.mc` (with `status` and `listener`), `Log.mc`, `LogView.mc`, and `config/BuildConfig.mc`. The build script replaces `BuildConfig.mc` with the URL and tour flag; the repo copy stays empty and false.
- **`garmin/remote-probe/`, `garmin/capture-probe/`** — Phase 0 test tools.
- **`ios/CompanionProbe/`** — SwiftUI app on the Connect IQ iOS SDK 1.8.0.
  - Talks to both watch app IDs and replies to whichever sent the message.
  - Records AAC 16 kHz mono with a 30 s cap; reaching the cap triggers an upload.
  - Handles `cancel`.
  - The server URL comes from the `AGENTFLOW_SERVER_URL` build setting.
- **`backend/`** — FastAPI, SQLAlchemy, SQLite. 107 tests pass (as of 2026-12-12):
  ```bash
  cd backend && uv run --group dev pytest -q
  ```
  - Transcription uses `gpt-transcribe` (ADR 0013). The key is only in `backend/.env`. **Never print or stage it.**
- **`scripts/`** — `run-backend.sh`, `tunnel.sh`, `agentflow-admin.sh`, `build-watch.sh`, `security-check.py`.

## 6. Rules that must not slip

- Label every result **verified on hardware**, **simulator only**, or **mock**. Only hardware counts.
- AI apps get only what the user turns on: Sync Thoughts and Let AI apps add notes are both opt-in, and apps can never change or delete. Never automate Claude Code permission approvals.
- Never invent APIs. Check them against the local SDK docs and cite them.
- No secrets in Git (`.env`, `*.der`, `*.pem`). The developer key lives in `~/.garmin/`.
- Raw audio is deleted after transcription. Retries and memory stay bounded. The backend binds to 127.0.0.1.
- Record each significant decision as an ADR. Update `docs/TECHNICAL_VALIDATION.md` and `docs/ROADMAP.md` as work completes.
- The user is fine with commits and pushes to `main` as work completes. No PRs unless asked.
- The user isn't a developer: give step-by-step physical instructions (which button, which file) and keep them short.


## AgentFlow for Mac, menu-bar app (ADR 0017, 2026-12-12)
- `scripts/build-mac-app.sh <server>` builds `build/AgentFlow.app`, installed in /Applications. It runs the helper as a child process and is a login item. It replaces pair-mac.sh, run-bridge.sh and the ADR 0016 installer for users.
- Developer scripts still work, but never run them alongside the app: the app refuses to start a second helper.
- MH-2 pending: the panel, a live task, Type on Mac permissions, folder buttons.
- 2026-12-13: if the helper stops or the server can't be reached, the app now retries by itself
  (5 s doubling to 60 s, for up to a day). Before, a failed check waited for "Try again", and the Mac
  stayed offline after it woke while the server was down (seen on hardware: helper ended at 19:39
  on wake, cause not in the logs). Each rebuild is ad hoc signed, so macOS may ask again for
  Accessibility (Type on Mac).
