# Roadmap

Each phase starts only after the previous phase's acceptance criteria are met or the user approves an exception.

| Phase | Scope | Status |
|---|---|---|
| 0 | Hardware & audio transport validation (Track A native capture, Track B FR265 + iPhone) | Track B ✅ verified on hardware; Track A blocked on supported watch |
| 1 | Native Garmin app foundation: 9 screens, dark UI, touch + buttons, unsupported-hardware handling | ✅ criteria met 2026-12-11 (exception ADR 0002) |
| 2 | Transcription & intelligent dictation (cleanup with original preserved) | 🟡 Built 2026-12-12 (ADR 0011): OpenAI cleanup kept apart from the original with an intent guard, cleaned text shown on the watch before Ask, personal word list, Type on Mac. Tests: backend 66/66, bridge 20/20 (mock). Verified on hardware 2026-12-12 (P2-1 cleanup kept "at 3" while tidying repeats; P2-2 typed at the Mac cursor). |
| 3 | Claude integration: provider-independent adapter, task states queued→completed/failed/cancelled | 🟡 Ask Claude built 2026-12-12, before Phase 2 (exception, ADR 0008): adapter, tasks API, phone + watch flow; tests 48/48 (mock + fake client). Verified on hardware 2026-12-12 (ASK-1: watch answer, 2.4 s at Claude, server erased the text 0.5 s later). Ask Claude Code stays a preview until Phase 4. |
| 4 | Claude Code desktop bridge (user's own Claude Code, project allowlist, approvals relay) | 🟡 Built 2026-12-12 (ADR 0009): server tasks + approvals, bridge driving the user's own `claude` CLI (Pro/Max or own key; developer pays nothing), approvals via the PermissionRequest hook, phone and watch screens. Tests: backend 56/56, bridge 15/15 (mock). Verified on hardware 2026-12-12 (CC-1: approved on the watch, 23 s, ~$0.02 on the user's Max plan). |
| 5 | Approvals, auth hardening (user accounts, token rotation, approval expiry) | 🟡 Built 2026-12-12 (ADR 0012): email-code accounts (address never stored), devices added and removed from the phone, token rotation, risky commands ("Are you sure?" or blocked), Always allow as native Claude Code rules. Backend 76/76, bridge 24/24 (mock). Email sending is mock until a Resend domain exists. Verified on hardware 2026-12-12: sign-in, devices list, risky "Are you sure?", Always allow (P5-1..3). |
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
- [x] Every action reachable by buttons **and** by touch on touch devices. *(P1-3)*
- [x] Voice loop driven through the screens on hardware (FR265 + iPhone): Home → Recording → Processing → Review, 10 runs without a crash. *(10/10, P1-1 + P1-2)*
- [x] Recording screen appears only after the phone confirms it is recording (fixes first-word clipping); haptic cue where supported. *(first word kept, P1-2)*
- [x] Clear errors for: phone disconnected, phone app not open, server unreachable, timeout. No unbounded waits. *(all on hardware: P1-2, P1-3, P1-4)*
- [x] Unsupported hardware handled: devices without phone link or touch get a usable layout or a clear message. *(No phone link → "Phone not connected" screen, hardware P1-3. Every action works by buttons alone, hardware P1-3. Screen sizes 360 (fr265s) and 454 (fr970) checked in the simulator only: docs/images/phase1-screens-fr265s-simulator.png, …-fr970-simulator.png; long error text now shrinks to fit instead of cutting off. Watches not in the manifest cannot install the app.)*
- [x] Screens 5–8 visibly marked "Preview" until real agents exist (Phase 3–4). *(seen on hardware P1-1 and on all three simulator sheets)*

## Microphone source by device (ADR 0003)
Decided 2026-12-11: watches with a mic use it, and watches without one use the iPhone mic. Every item still needs hardware verification.

- [ ] **Mic interface:** split `PhoneMic` and a new `WatchMic` behind the `Session.mc` interface. Auto-detect `Audio.Capture`; add Settings → Microphone (Auto / Watch / iPhone).
- [ ] **PhoneMic armed mode:** *(built 2026-12-11, `ios/CompanionProbe/CompanionProbe/ArmedMic.swift`; locked phone and other app in front verified on hardware, AM-1)*
  - [x] background audio session (`audio` background mode, mixes with other audio);
  - [ ] Live Activity showing it is armed (needs a widget extension target);
  - [x] upload only the START→stop slice, with 0.5 s of pre-roll held in memory only;
  - [x] an "armed / not armed" state in the iPhone app (switch, remembered across launches; **on by default**: the app arms itself every time it opens, user choice 2026-12-11);
  - [x] re-arm after interruptions: automatic when the interruption ends if iOS allows it, else when the app is next opened (on-screen note; no push notification yet);
  - [ ] later, maybe: "tap to arm" notification when the watch presses START while not armed (the user chose to wait; unverified whether iOS wakes a suspended app for the watch message);
  - [x] watch error "Phone mic not armed. Open the iPhone app." (sent by the phone when it is awake but not armed) and "Phone mic was interrupted. Try again." (a call during a recording).
- [ ] **Hardware tests for armed mode (FR265 + iPhone):**
  - phone locked for 30 min;
  - incoming call;
  - first-word check;
  - battery cost per hour.
- [ ] **Push to Talk experiment:** does a Connect IQ message start `requestBeginTransmitting` while the app is backgrounded or suspended? Needs the paid Apple Developer Program. Record the result in TECHNICAL_VALIDATION.
- [ ] **WatchMic (Track A, needs FR570/970):**
  - run A1–A7;
  - send audio chunks to the iPhone app with `Communications.transmit` and measure chunk size, throughput, memory and link drops (ADR 0004);
  - buffer on the watch while the phone is out of reach;
  - fallback: `makeWebRequest` to the backend, then measure upload limits on CIQ 6.0.3 (raw `ByteArray` vs base64).
- [ ] **Desk mode** (with the Mac dictation helper): START → Mac backend → Mac mic.

## One app and a Thoughts library (ADR 0004)
Decided 2026-12-11: every watch connects to the AgentFlow iPhone app, which keeps every capture, as Pebble's app does.

- [ ] **Library data model:** time, source, original transcript, cleaned text, destination (note / Claude / Claude Code), status, result. Stored on the phone and synced to the Mac backend. *(On-phone part built 2026-12-11: SwiftData `Thought` in `ios/CompanionProbe/CompanionProbe/Thought.swift`; every finished capture is saved, empty ones skipped, interrupted ones marked failed. Sync to the backend not started.)*
- [x] **Library screen:** list, search, filters (destination, status), pin, delete, share/export as text or Markdown. *(Built 2026-12-11, `ThoughtsView.swift`, "Thoughts" tab; captures appear on hardware, TL-1.)*
- [x] **Offline queue:** save first, transcribe and send when online; bounded automatic retries; "N waiting" shown in the app and on the watch. *(Built 2026-12-12, ADR 0006, `UploadQueue.swift`; verified on hardware, OQ-1.)*
- [x] **Two actions on the watch:** default = save as a thought; Ask = send to Claude or Claude Code (Review choice or the mode switch). *(Built 2026-12-12: Review shows Save (START) · Ask (UP) · Redo (DOWN); the phone records the destination; Ask is still a preview until Phase 3. Verified on hardware, OQ-1.)*
- [ ] **Fallback sync:** captures that reach the backend directly (Garmin Connect path) appear in the library.
- [ ] **Decision:** keep raw audio for replay or re-transcription, or not (idea #19, needs an ADR).

## Ideas from wearable research (2026-12-11)
These are **proposals only**: nothing here is built or verified, and each item still goes through the normal phase gate.
Items marked ⚠️ conflict with a rule in `CLAUDE.md` and need a user decision and an ADR first.

**Why this matters:** none of the products reviewed lets you approve Claude Code actions from a watch.
- Sandbar's Claude Code example leaves permission prompts at the keyboard.
- Claude for Apple Watch (December 2026) is chat only.
- Happy, Cursor and Codex let you approve from the phone, not the wrist.

Approving agent actions from the wrist, away from the desk, is AgentFlow's opening.

### Next (fits Phases 1–3)
| # | Idea | Inspired by | Phase | Notes |
|---|---|---|---|---|
| 1 | ❌ *Dropped 2026-12-12 by the user: holding a button on a watch is awkward; press START to start and stop (ADR 0015).* **Hold-to-talk:** hold START to record, release to send, no lock mode | Pebble Index 01, Sandbar Stream | 1 | Already offered in HANDOFF. The mic is live only while held, which is also the privacy story. Keep tap-start/tap-stop as an option for long dictation; Claude Code `/voice` offers both. |
| 2 | **Mode switch:** UP/DOWN on Home picks Ask Claude · Claude Code · Dictate to Mac | Stream swipe (Dictation/Chat); Pebble double-press-hold | 1 (UI), 3 (wiring) | Show the active mode on Home. Use physical buttons: reviewers criticise gestures that get misread (Even Realities R1 ring). |
| 3 | **Haptic vocabulary:** distinct patterns for saved, started, ready to talk, needs approval (strong), done (soft), error. Add a Settings → Test haptics screen | Stream haptics; Claude Code Remote Control ("needs action" vs "FYI") | 1 | Forerunners run one fixed duty cycle (Attention docs), so vary the count and length of buzzes, not their strength. ✅ **Built 2026-12-11** (`Haptics.mc`, Settings → Test buzzes): listening 1 short, ready 2 short, approval 3 short, done 1 long, error 2 long; all five felt on the FR265 (H-1). |
| 4 | ✅ *Built 2026-12-12 (ADR 0015); verified on hardware (SG-1).* **Short-utterance guard:** transcripts under 3 words always need an explicit Send | Claude Code `/voice` | 2 | Stops sends from stray presses; B2 recorded one 1.6 s empty clip. |
| 5 | **Personal word list, context hints and cleanup level:** pass a word list and the project name and git branch to transcription; offer casual → formal cleanup | Stream Dictionary and Tone; Claude Code `/voice` | 2 | The original transcript stays separate from the cleaned text (`CLAUDE.md`). |
| 6 | **Route by spoken name:** "Claude Code, …" picks the agent. The watch shows the target before Send and confirms "Sent to Claude Code" | Stream folders; Pebble community `ring-router` | 3 | Falls back to the default agent. Never sends without Review. |
| 7 | **Offline queue with automatic retry:** show "N waiting" on the watch and phone | Stream makes you resend by hand; Pebble delayed-note bug (mobileapp #448) | 2–3 | Bounded queue and retries, as the existing rules require. |
| 8 | **Stable, outbound-only connection:** a named Cloudflare tunnel or Tailscale instead of a quick tunnel | Stream and Pebble bridges; `pebble-agent-gateway` | 2 | Fixes the URL that changes every session and forces a rebuild of both apps (HANDOFF §3). The backend still binds to 127.0.0.1. ✅ **Done 2026-12-11: Tailscale Funnel (ADR 0005).** |

### Later (Phases 3–5)
| # | Idea | Inspired by | Phase | Notes |
|---|---|---|---|---|
| 9 | **Approvals on the wrist for Claude Code sessions the bridge starts:** the Agent SDK `can_use_tool` / PermissionRequest hook waits until the watch answers. Show a short request ID, the tool name and a preview of about 200 characters. The first answer, watch or desk, wins; on expiry the default is Deny | `claude-watch`; Claude Code permission relay (Channels); Remote Control | 4–5 | Fits `CLAUDE.md`: the bridge owns the sessions it starts, and native prompts are relayed, never bypassed. ⚠️ Relaying prompts from *existing interactive* sessions (Channels or Remote Control) would break the "do not remote-control arbitrary interactive sessions" rule. Needs a user decision and an ADR. |
| 10 | **Allow once / Always allow / Show details** on approvals | Claude for Apple Watch (third-party report) | 5 | "Always allow" writes a scoped allow rule on the Mac. Never offered for dangerous tools. |
| 11 | **Presence-aware buzzing:** no buzz while the Mac is unlocked and in use | Remote Control `CLAUDE_CLIENT_PRESENCE_FILE` | 4 | Mac side only. |
| 12 | **Signed ingest:** HMAC with a timestamp window, dedupe by interaction ID, re-confirm commands older than about 5 minutes, and report each task as done, failed, partial or unknown | Stream webhook; `DaveLinger/ring-router` | 5 | Extends the existing idempotency keys and replay detection. |
| 13 | **Dictate into the Mac:** a menu-bar helper types the transcript at the cursor using the Accessibility permission, and copies it to the clipboard if typing fails | Stream Universal Dictation | 2–3 (new component) | New Mac app. Stream has no clipboard fallback. Words appearing as you speak is a later step. |
| 14 | **Spoken answers:** read "What did Claude say?" through earbuds or the phone when the reply is too long for the watch | Stream Chat; Happy voice calls | 3 | Optional; text stays the default. |
| 15 | **Status at a glance:** a Connect IQ glance and an iPhone Live Activity for running tasks | Cursor for iOS (Live Activities) | 3–4 | |
| 16 | **AgentFlow MCP server:** lets Claude search your voice tasks and results | Stream MCP; Pebble actions exposed as MCP tools | 4+ | Read-only first. |

### Track A follow-ups (need an FR570 or FR970)
| # | Idea | Inspired by | Phase | Notes |
|---|---|---|---|---|
| 17 | **Capture on the watch, sync later:** record with `Audio.Capture`, keep a bounded buffer, upload when the phone link returns | Pebble Index 01 (stores about 5 minutes on the ring and syncs when in range) | A | The phone only receives Bluetooth data, so the iOS rule against starting the mic in the background stops mattering. Capture itself is foreground-only (`CAPTURE_ERR_BACKGROUNDED`). Measure transfer on hardware first. |
| 18 | **Highlight press:** a press during a long recording marks the key instruction for cleanup | Plaud NotePin S | A / 2 | |

### Needs a decision
| # | Idea | Inspired by | Phase | Notes |
|---|---|---|---|---|
| 19 | ⚠️ **Keep raw audio briefly** so Redo can re-transcribe without speaking again; delete it on Send or after N minutes | Pebble keeps raw audio | 2 | Conflicts with "raw audio deleted after transcription by default". Needs a user decision and an ADR. |
| 20 | **Hands-free start:** Garmin Phone Assistant → Siri → an AgentFlow shortcut | Garmin Phone Assistant | ? | Untested: it isn't known whether Siri shortcuts run through Garmin's relay. Garmin stays the only watch platform. |

### Sources
- Sandbar: [Universal Dictation](https://support.sandbar.com/hc/en-us/articles/55221835967124-What-is-Universal-Dictation), [haptics](https://support.sandbar.com/hc/en-us/articles/52159343428116-Understand-your-Ring-s-haptics), [Claude Code bridge](https://support.sandbar.com/hc/en-us/articles/56309941572884-Connect-Stream-to-Claude-Code), [webhook](https://support.sandbar.com/hc/en-us/articles/55372315664404-Set-up-Stream-Webhook), [MCP](https://support.sandbar.com/hc/en-us/articles/55221918505492-Set-up-Stream-MCP)
- Pebble: [Index 01](https://repebble.com/index), [Index 01 getting started](https://help.repebble.com/en/articles/15434751-index-01-getting-started-guide), [open-source app](https://github.com/coredevices/mobileapp), [ring-router](https://github.com/DaveLinger/ring-router), [pebble-agent-gateway](https://github.com/sarfata/pebble-agent-gateway)
- Coding agents: [Claude Code Remote Control](https://code.claude.com/docs/en/remote-control), [Claude Code voice dictation](https://code.claude.com/docs/en/voice-dictation), [Channels permission relay](https://www.agentpatterns.ai/tools/claude/channels-permission-relay/index.md), [claude-watch](https://github.com/shobhit99/claude-watch), [Happy](https://github.com/slopus/happy), [Cursor for iOS](https://cursor.com/blog/ios-mobile-app)
- Other: [Claude for Apple Watch](https://techcrunch.com/2026/12/01/you-can-now-use-claude-by-talking-to-your-apple-watch/), [Plaud NotePin S](https://www.engadget.com/ai/plauds-latest-ai-wearable-has-a-button-for-flagging-key-moments-170000172.html), [Even Realities G2 review](https://engadget.com/2288658/even-realities-g2-smart-glasses-review)
